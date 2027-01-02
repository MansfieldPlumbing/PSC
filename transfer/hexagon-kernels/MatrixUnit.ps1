#requires -Version 7.4
# A stand-in for the matrix unit, in PowerShell. No open simulator has one: QEMU stops at the first of its instructions. This runs the steps of a kernel
# from PSC's HexagonMatrixBuilder on an array of bytes and does what Kokoroku's kernels, which have run on a phone, rely on:
#   mxclracc              empties 64 positions (32 rows, the low and the high byte of each halfword) by 64 outputs of 32-bit sums
#   hmx-pair              act-ub-single and wt-b-deep: adds, at every position, 32 inputs (unsigned bytes) times a 2,048-byte panel of weights (signed bytes).
#                         Rows start anywhere in a tile and go on in the next one, which is r{t}'s distance away.
#   bias-mxmem2           takes a column table: 32 words with a half-precision scale at bit 0, then 32 offsets, int32
#   mxmem-after-(retain-)(sat-)ub   writes 32 outputs as a tile of bytes: (sum + offset) scale / 2^9, rounded down, cut to 0 .. 255 or its low byte.
#                         Without retain it goes on to the next 32 outputs.
# It is a reading of those kernels, not of Qualcomm's documents, and was not compared with their simulator or a phone. Only power of two scales work.
# It has no cycles, no packets and no fast memory. On a phone a matrix read that goes from one page of fast memory into another can stop the program,
# so Multiply refuses it. Memory[0] stands for the start of a page of Page bytes, 4 MiB; 0 turns the check off.
class MatrixUnit {
    [byte[]]$Memory; [long[]]$R=[long[]]::new(32); [int]$Multiplies; [int]$Stores; [long]$Page=4194304
    hidden [int[]]$Sum=[int[]]::new(4096); hidden [int[]]$Places=[int[]]::new(32); hidden [int[]]$Offsets=[int[]]::new(32); hidden [int]$Half; hidden [bool]$P0
    MatrixUnit([byte[]]$Memory){ $this.Memory=$Memory }
    # Calls a kernel: r0 to r5 are Arguments, addresses are places in Memory.
    [void] Call([object]$Catalog,[object[]]$Steps,[long[]]$Arguments){
        $names=@{}; for([int]$n=0;$n -lt $Steps.Length;$n++){ if($Steps[$n].Op -eq $Catalog.LabelMark){ $names[$Steps[$n].Name]=$n } }
        for([int]$n=0;$n -lt $Arguments.Length;$n++){ $this.R[$n]=$Arguments[$n] }
        for([int]$at=0;$at -lt $Steps.Length;$at++){ $s=$Steps[$at]; if($s.Op -eq $Catalog.LabelMark){ continue }
            switch -CaseSensitive ($Catalog.All[$s.Op].Name){
                'imm'{ $this.R[$s.d]=$s.i -band 0xFFFFFFFFL } 'lo'{ $this.R[$s.x]=($this.R[$s.x] -band 0xFFFF0000L) -bor $s.i } 'hi'{ $this.R[$s.x]=($this.R[$s.x] -band 0xFFFFL) -bor ($s.i -shl 16) }
                'addi'{ $this.R[$s.d]=($this.R[$s.s]+$s.i) -band 0xFFFFFFFFL } 'add'{ $this.R[$s.d]=($this.R[$s.s]+$this.R[$s.t]) -band 0xFFFFFFFFL }
                'gtu'{ $this.P0=$this.R[$s.s] -gt $this.R[$s.t] } 'jump-p'{ if($this.P0){ $at=$names[$s.Label] } } 'return'{ return }
                'mxclracc'{ [Array]::Clear($this.Sum); $this.Half=0 }
                'bias-mxmem2'{ [Buffer]::BlockCopy($this.Memory,[int]$this.R[$s.s],$this.Places,0,128); [Buffer]::BlockCopy($this.Memory,[int]$this.R[$s.s]+128,$this.Offsets,0,128) }
                'hmx-pair'{ $this.Multiply($this.R[$s.s],$this.R[$s.t],$this.R[$s.u]) }
                'mxmem-after-sat-ub'{ $this.Write($this.R[$s.s],$true,$false) } 'mxmem-after-ub'{ $this.Write($this.R[$s.s],$false,$false) }
                'mxmem-after-retain-sat-ub'{ $this.Write($this.R[$s.s],$true,$true) } 'mxmem-after-retain-ub'{ $this.Write($this.R[$s.s],$false,$true) }
                default{ throw "The stand-in does not know $($Catalog.All[$s.Op].Name)." }
            }
        }
    }
    hidden [void] Multiply([long]$Rows,[long]$Next,[long]$Panel){
        [int]$first=$Rows -band -2048L; [int]$row=2*(($Rows -shr 7) -band 15)+(($Rows -shr 1) -band 1); [int]$tile=$Next -band -2048L; [int]$from=$Panel -band -2048L; [byte[]]$m=$this.Memory; [int[]]$a=$this.Sum
        if($this.Page -and $row -and [Math]::Floor($first/$this.Page) -ne [Math]::Floor(($first+$tile)/$this.Page)){ throw "A matrix read goes over a page boundary: from the tile at $first, row $row, into the one at $($first+$tile). Pages have $($this.Page) bytes." }
        [int[]]$w=[int[]]::new(2048); for([int]$i=0;$i -lt 32;$i++){ for([int]$o=0;$o -lt 64;$o++){ [int]$v=$m[$from+1024*($o -shr 5)+128*($i -shr 2)+4*($o -band 31)+($i -band 3)]; if($v -gt 127){ $v-=256 }; $w[64*$i+$o]=$v } }
        for([int]$y=0;$y -lt 32;$y++){ [int]$q=$y+$row; [int]$base=$first+($q -shr 5)*$tile+128*(($q -band 31) -shr 1)+2*($q -band 1)
            for([int]$b=0;$b -lt 2;$b++){ [int]$to=64*(2*$y+$b)
                for([int]$i=0;$i -lt 32;$i++){ [int]$x=$m[$base+$b+4*$i]; if($x -eq 0){ continue }; [int]$k=64*$i; for([int]$o=0;$o -lt 64;$o++){ $a[$to+$o]+=$x*$w[$k+$o] } } } }
        $this.Multiplies++
    }
    hidden [void] Write([long]$Tile,[bool]$Cut,[bool]$Keep){
        [int[]]$down=[int[]]::new(32); for([int]$c=0;$c -lt 32;$c++){ [int]$scale=$this.Places[$c]; if($scale -band 0x3FF -or $scale -lt 0x400 -or $scale -gt 0x7800){ throw "A scale of 0x$($scale.ToString('X')) is not a power of two that this knows." }; $down[$c]=24-($scale -shr 10) }
        for([int]$p=0;$p -lt 64;$p++){ for([int]$c=0;$c -lt 32;$c++){ [long]$v=[long]$this.Sum[64*$p+32*$this.Half+$c]+$this.Offsets[$c]; $v=$down[$c] -ge 0 ? $v -shr $down[$c] : $v -shl -$down[$c]
            $this.Memory[$Tile+128*($p -shr 2)+4*$c+($p -band 3)]=[byte]($Cut ? [Math]::Clamp($v,0L,255L) : $v -band 255L) } }
        if(!$Keep){ $this.Half=1-$this.Half }; $this.Stores++
    }
}
