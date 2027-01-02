# A gate that is never stored: the matrix unit's sums of 32 outputs become SiLU numbers of 16 bits in registers, and in the same loop they multiply numbers that stand in half floats. For a recurrence whose reads are normed first and then
# go through the gate (Recurrence.ps1). It takes the place of TapKernels::Tile without taps, its rows in memory, and the gate's part of RecurrenceKernels::Finish. Needs PSC's HexagonExecution faculty (StepList, Weave), Kernels.ps1, Sums.ps1, Halves.ps1 and Loops.ps1.
#
# For row r and output o, with V = 256 times the unit's three planes and the rows' factors S from TapKernels::Scales:
#   g = (((V + Z[o]) C[o] >> 16) S[r] >> 16) >> shift,  rounded, in 1,024ths and kept inside 16 bits: a gate of 32 and more stays at 32
#   h = (g + |g| T) / 2,  T = tanh(|g| / 2) in Q15 from HalfKernels::SiluTable
#   out[r, o] = (reads[r, o] F[r]) (h worth[o]),  halves and qf32, cut to a whole number
# A half has 11 bits, so each product is off by up to 1 part in 2,048.
class ThroughKernels {
    # a tile's numbers, 768 bytes at 128: C, Z and worth, a vector each, and SiluTable's three. worth[o] is a half that stands twice, for two rows: 2 times an output's gain gives whole numbers of 2^-23 if the reads times F are in 2^-12
    static [int] $TileBytes=768
    hidden static [WeaveStep] Last([Weave]$w){return $w.Steps.get_Item($w.Steps.Count-1)}
    # a step of the shifting pipe with one vector or a pair going in
    hidden static [int] Shifted([Weave]$w,[string]$op,[int]$a){[int]$d=$w.New();$w.Add(@{Op=$op;d=$d;s=$a},$d,[int[]]@($a));[ThroughKernels]::Last($w).Kind=[WeaveKind]::Shift;return $d}
    # two rows of halves times two rows of halves: a pair, the even halves' products first
    hidden static [int] Product([Weave]$w,[int]$a,[int]$b){[int]$d=$w.R3('vmpy-hf-qf32',$a,$b);[WeaveStep]$one=[ThroughKernels]::Last($w);$one.Pair=$true;$one.Kind=[WeaveKind]::Multiply;$one.Pipes=2;return $d}
    hidden static [int] Half([Weave]$w,[int]$a,[int]$b){return [ThroughKernels]::Shifted($w,'vconv-qf32-hf',[ThroughKernels]::Product($w,$a,$b))}
    # 64 rows of a tile's 32 outputs. Its steps stand in packets already (Plain)
    # r0 = the planes from the first of the rows on, r6 bytes apart: byte 128 (row / 4) + 4 o + row % 4   r1 = TileBytes as above   r2 = S, a vector for each row: Scales' record from Rows on   r5 = shift, 0 to 15: -10 less the unit that Scales gave back
    # r3 = out, int32 rows $Stride bytes apart   r4 = reads, two tiles of 32 rows one behind the other, number (r, o) is half 64 (r >> 1) + 2 o + (r & 1)   r7 = Spread's rows of F.   All but r3's rows at 128, and those too.
    static [hashtable[]] Tile([string]$Name,[int]$Stride){
        [StepList]$k=[StepList]::new($Name);$k.Enter();$k.I('addi',9,0,0);$k.R3('add',12,0,6);$k.R3('add',13,12,6);$k.I('addi',8,2,0);$k.I('addi',11,4,0);$k.I('addi',15,7,0)
        [int[]]$to=[int[]]@(10,16,17,18);$k.I('addi',10,3,0);$k.Imm(14,$Stride);for([int]$r=1;$r -lt 4;$r++){$k.R3('add',$to[$r],$to[$r-1],14)}
        for([int]$q=0;$q -lt 6;$q++){$k.Load('vload',(26+$q),1,128*$q)};$k.Imm(14,0x80808080L);$k.R2('vsplat',25,14);$k.R3('vxor',24,24,24);$k.Imm(14,8191);$k.R2('vsplat-h',23,14);$k.Imm(0,0);$k.Imm(1,1);$k.Imm(19,16)
        # four rows a turn
        [LoopWeave]$loop=[LoopWeave]::new();$loop.Stream(9,128);$loop.Stream(12,128);$loop.Stream(13,128);$loop.Stream(8,512);$loop.Stream(11,256);$loop.Stream(15,256);for([int]$r=0;$r -lt 4;$r++){$loop.Stream($to[$r],4*$Stride)};[Weave]$w=$loop.Turn
        [int[]]$four=[SumKernels]::Four($w,$w.Load(9,0),$w.Load(12,0),$w.Load(13,0),24);[int[]]$m=[int[]]::new(4);for([int]$r=0;$r -lt 4;$r++){$m[$r]=$w.R3('vmpye-w-uh',$w.R3('vmpye-w-uh',$w.R3('vadd-w',$four[$r],27),26),$w.Load(8,128*$r))}
        # two rows a vector from here, the first in the even halves, as the reads stand
        [int[]]$g=[int[]]::new(2);[int[]]$size=[int[]]::new(2);[int[]]$at=[int[]]::new(2)
        for([int]$h=0;$h -lt 2;$h++){$g[$h]=$w.New();$w.Add(@{Op='vasr-h-ww-rnd-sat';d=$g[$h];s=$m[2*$h+1];v=$m[2*$h];x=5},$g[$h],[int[]]@($m[2*$h+1],$m[2*$h]));$size[$h]=$w.R3('vabs-h-sat',$g[$h],0);$at[$h]=$w.R3('vmin-h',$size[$h],23)}
        [int]$piece=$w.R3('vshuffo-b',$at[1],$at[0]);[int[]]$look=[int[]]::new(3)
        for([int]$q=0;$q -lt 3;$q++){$look[$q]=$w.New();for([int]$part=0;$part -lt 2;$part++){
            [string]$op='vlut16';[int[]]$reads=[int[]]@($piece);if($part){$op='vlut16-or';$reads=[int[]]@($look[$q],$piece)}
            $w.Add(@{Op=$op;d=$look[$q];s=$piece;v=(29+$q);x=$part},$look[$q],$reads);[WeaveStep]$one=[ThroughKernels]::Last($w);$one.Pair=$true;$one.Pipes=2;$one.Kind=[WeaveKind]::Shift
        }}
        for([int]$h=0;$h -lt 2;$h++){
            [int]$f=$w.R3('vxor',$w.R3('vshuffe-b',$at[$h],24),25);[int]$tanh=$w.R3('vadd-h-sat',$look[0]+$h,$w.R3('vmpy-h-rnd-sat',$f,$w.R3('vadd-h',$look[1]+$h,$w.R3('vmpy-h-rnd-sat',$f,$look[2]+$h))))
            [int]$side=[ThroughKernels]::Half($w,[ThroughKernels]::Shifted($w,'vcvt-hf-h',$w.R3('vavg-h-rnd',$g[$h],$w.R3('vmpy-h-rnd-sat',$size[$h],$tanh))),28)
            [int]$made=[ThroughKernels]::Product($w,[ThroughKernels]::Half($w,$w.Load(11,128*$h),$w.Load(15,128*$h)),$side)
            for([int]$r=0;$r -lt 2;$r++){$w.Store([ThroughKernels]::Shifted($w,'vcvt-w-sf',[ThroughKernels]::Shifted($w,'vconv-qf32-sf',($made+$r))),$to[2*$h+$r],0)}
        }
        $loop.Into($k,19,16,[VectorKernels]::Range(0,22),'turn');$k.Leave();return $k.Steps.ToArray()
    }
    # 64 halves, a factor for each row, to 32 vectors: each has two rows' by turns, as Tile multiplies them in. Without a scalar load, which waits long in fast memory
    # r0 = the halves   r1 = 4,096 bytes
    static [hashtable[]] Spread([string]$Name){
        [StepList]$k=[StepList]::new($Name);$k.I('addi',5,1,2048);$k.I('addi',8,1,4096);for([int]$n=0;$n -lt 5;$n++){[int]$by=-4 -shl $n;[int[]]$in=[int[]]@(2,3,4,6,7);$k.Imm($in[$n],$by)}
        [Weave]$w=[Weave]::WithLanes();[int[]]$have=[int[]]@($w.Load(0,0))
        for([int]$n=0;$n -lt 5;$n++){[int[]]$in=[int[]]@(2,3,4,6,7);[int[]]$next=[int[]]::new(2*$have.Length);for([int]$i=0;$i -lt $have.Length;$i++){[int]$p=$w.New();$w.Add(@{Op='vshuff';d=$p;s=$have[$i];t=$have[$i];r=$in[$n]},$p,[int[]]@($have[$i]));$next[2*$i]=$p;$next[2*$i+1]=$p+1};$have=$next}
        for([int]$i=0;$i -lt 32;$i++){[int]$at=1;[int]$offset=128*$i;if($i -ge 24){$at=8;$offset-=4096}elseif($i -ge 8){$at=5;$offset-=2048};$w.Store($have[$i],$at,$offset)}
        $w.Into($k,[VectorKernels]::Range(0,31));$k.Op('return');return $k.Steps.ToArray()
    }
}
