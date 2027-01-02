# Queries, keys and values of a recurrence from the matrix unit's three planes straight to its tiles of half floats, in one loop: what TapKernels::Tile and RecurrenceKernels::Halves do in two
# passes with int32 rows between them. Needs PSC's HexagonExecution faculty (StepList, Weave), Folds.ps1, Sums.ps1 and Loops.ps1; the record comes from TapKernels::Scales. README.md, "Rows straight to tiles".
class RowTiles {
    # where everything of a matrix of $Times 64 rows by 128 stands, from $At in fast memory: its four tiles of 32 outputs, $Times 4,096 bytes each. The matrix unit wants a tile to begin at a multiple of 2,048 bytes, and what it reads
    # from there, 4,096 bytes at most, in one page of 4 MB. A builder asks here, and is told no.
    static [long] Place([long]$At,[int]$Times,[int]$Tile){
        [long]$from=$At+4096L*$Times*$Tile
        for([int]$n=0;$n -lt 2*$Times;$n++){
            [long]$one=$from+2048L*$n;if($one%2048L){throw "A tile for the matrix unit can not begin at $one, which is no multiple of 2,048."}
            if([Math]::Floor([double]$one/4194304) -ne [Math]::Floor([double]($one+4095)/4194304)){throw "What the matrix unit reads at $one would pass a page of 4 MB."}
        }
        return $from
    }
    # A tile's 32 outputs, all its rows. With V = 256 times the unit's three planes as SumKernels::Four joins them, for row r and output o; whole numbers, every rounding written down here:
    #   m[r] = (V + Z[o]) S[r] >> 16,   U[k, o] = W[k, o] C[o] >> 16, its upper half,   g[r] = the sum over k = 0 to 3 of  m[r - 3 + k] U[k, o] / 2^15, each product rounded by itself
    #   y[r] = g + |g| T,  T = tanh(half of |g|'s value),   and y as a half float: 2 SiLU(g), rounded once.  |g| stays below 2^30.
    # That is TapKernels::Tile with the output's own factor in the taps, which spares a product for each number, and with T from |g| in steps of 2^-10, 16 and more as 16, so that 64 numbers find it at once in place of 32. Both move y by less than
    # the half float's own rounding. No unit has to be chosen for a tile: a number goes from int32 to half by itself, so small ones keep their 11 bits. Above 65,504 it is too large, and under 2^-14 it loses bits: r7's choice.
    # r0 = the planes, r6 bytes apart   r1 = C, Z and the four taps W   r2 = TapKernels::Scales' record, with SiluTable in the first 384 bytes, made with r4 = -26 there; the unit of its g, 2^(r0 + r3) in what it gives back and was given, is 2^-10 at most
    # r3 = the tiles: 2,048 bytes for 32 rows, one behind the other; number (r, c) is half 64 (r >> 1) + 2 c + (r & 1).   r4 = m of the three rows before, in a unit of their own, and back come the last three's: this m, without C, so not TapKernels' rows
    # r5 = times 64 rows   r7 = log2 of what 2^-26 of SiLU(g) is to be worth in the halves: -26 as it is, -18 for 256 times that   r8 = 512 bytes of room at 128
    static [hashtable[]] Tile([string]$Name){return [RowTiles]::Tile($Name,$true)}
    # without $Taps for a gate: g[r] = m[r] C >> 16, and r1's taps, r4 and r8 aren't looked at
    static [hashtable[]] Tile([string]$Name,[bool]$Taps){
        [StepList]$k=[StepList]::new($Name);$k.Enter();for([int]$q=0;$q -lt 3;$q++){$k.Load('vload',(26+$q),2,128*$q)}
        $k.I('addi',9,0,0);$k.R3('add',12,0,6);$k.R3('add',13,12,6);$k.I('addi',15,8,0);$k.I('addi',8,2,[TapKernels]::Rows);$k.I('addi',14,4,0);$k.I('asl-i',25,5,4);$k.I('addi',10,3,0)
        $k.Load('load',17,2,392);$k.Load('load',18,2,400);$k.Load('load',19,2,404);$k.Imm(20,17);$k.R3('sub',6,20,17);$k.R3('add',18,18,7);$k.I('addi',18,18,127);$k.I('asl-i',18,18,23);$k.R2('vsplat',31,18)
        $k.Imm(7,0x3FFF3FFF);$k.R2('vsplat',30,7);$k.Imm(7,0x7FFF7FFF);$k.R2('vsplat',29,7);$k.R3('vxor',25,25,25);$k.Load('vload',24,1,0);$k.Load('vload',23,1,128)
        if($Taps){
        $k.Imm(7,32768);$k.R2('vsplat',5,7);for([int]$q=0;$q -lt 4;$q++){$k.Load('vload',(1+$q),1,256+128*$q);$k.R3('vmpye-w-uh',(1+$q),(1+$q),24);$k.R3('vadd-w',(1+$q),(1+$q),5);$k.Store('vstore',(1+$q),15,128*$q)}
        $k.R2('vsplat',0,19);for([int]$q=0;$q -lt 3;$q++){$k.Load('vload',(1+$q),14,128*$q);$k.R3('vasr-wv',(1+$q),(1+$q),0);$k.Store('vstore',(1+$q),14,128*$q)}
        }
        [int[]]$part4=[int[]]@(0,1,3,4);for([int]$q=0;$q -lt 4;$q++){$k.Imm($part4[$q],$q)};$k.Imm(7,7)                                       # look-ups take r0 to r7
        # four rows a turn
        [LoopWeave]$loop=[LoopWeave]::new();$loop.Turn.Lanes=$true;$loop.Stream(9,128);$loop.Stream(12,128);$loop.Stream(13,128);$loop.Stream(8,512);$loop.Stream(10,256);[Weave]$w=$loop.Turn;[int[]]$m=[int[]]::new(7);[int[]]$g=[int[]]::new(4)
        [int[]]$four=[SumKernels]::Four($w,$w.Load(9,0),$w.Load(12,0),$w.Load(13,0),25);for([int]$r=0;$r -lt 4;$r++){$m[3+$r]=$w.R3('vmpye-w-uh',$w.R3('vadd-w',$four[$r],23),$w.Load(8,128*$r))}
        if(!$Taps){for([int]$r=0;$r -lt 4;$r++){$g[$r]=$w.R3('vmpye-w-uh',$m[3+$r],24)}}else{
        for([int]$q=0;$q -lt 3;$q++){$m[$q]=$loop.Before($m[4+$q],14,128*$q);$w.Store($m[4+$q],14,128*$q)}
        for([int]$q=0;$q -lt 4;$q++){[int]$by=$w.Load(15,128*$q);for([int]$r=0;$r -lt 4;$r++){[int]$one=$w.R3('vmpyo-w-h-rnd',$m[$r+$q],$by);if($q){$one=$w.R3('vadd-w',$g[$r],$one)};$g[$r]=$one}}
        }
        [int[]]$bent=[RowTiles]::Bent($w,$g,$part4)
        for([int]$q=0;$q -lt 2;$q++){
            [int]$a=[RowTiles]::One($w,'vcvt-sf-w',$bent[2*$q]);[int]$b=[RowTiles]::One($w,'vcvt-sf-w',$bent[2*$q+1]);[int]$wide=$w.New()
            $w.Add(@{Op='vmpy-sf-qf32';d=$wide;s=$a;t=31},$wide,[int[]]@($a));$w.Steps.get_Item($w.Steps.Count-1).Pair=$true;$w.Add(@{Op='vmpy-sf-qf32';d=($wide+1);s=$b;t=31},$wide,[int[]]@($wide,$b));$w.Store([RowTiles]::One($w,'vconv-qf32-hf',$wide),10,128*$q)
        }
        $loop.Into($k,25,16,[RowTiles]::Up(0,22),'turn');$k.Leave();return $k.Steps.ToArray()
    }
    # For a block whose last rows don't count: m of the three rows that end with row r8 - 1, as Tile would leave it if they were its last. r8 at least 3.
    # r0, r1, r2, r6 as Tile's, and r0 to r7 stay as they are   r9 = three vectors
    static [hashtable[]] Three([string]$Name){
        [StepList]$k=[StepList]::new($Name);$k.I('addi',8,8,-3);$k.Load('vload',23,1,128);$k.Imm(10,255);$k.R2('vsplat',22,10);$k.Imm(14,3);$k.Loop(0,14,'row')
        $k.I('lsr-i',10,8,2);$k.I('asl-i',10,10,7);$k.R3('add',10,10,0);$k.Imm(11,3);$k.R3('and',11,11,8);$k.I('asl-i',11,11,3)
        for([int]$q=0;$q -lt 3;$q++){if($q){$k.R3('add',10,10,6)};$k.Load('vload',(1+$q),10,0);$k.R3('vlsr-uw',(1+$q),(1+$q),11);$k.R3('vand',(1+$q),(1+$q),22);$k.Imm(12,8*($q+1));$k.R3('vasl-w',(1+$q),(1+$q),12)}
        $k.R3('vor',1,1,2);$k.R3('vor',1,1,3);$k.R3('vadd-w',1,1,23);$k.I('asl-i',12,8,7);$k.R3('add',12,12,2);$k.I('addi',12,12,[TapKernels]::Rows);$k.Load('vload',4,12,0);$k.R3('vmpye-w-uh',1,1,4);$k.Store('vstore',1,9,0)
        $k.I('addi',9,9,128);$k.I('addi',8,8,1);$k.Op('endloop0');$k.Op('return');return $k.Steps.ToArray()
    }
    hidden static [int[]] Up([int]$from,[int]$to){[int[]]$made=[int[]]::new($to-$from+1);for([int]$i=0;$i -lt $made.Length;$i++){$made[$i]=$from+$i};return $made}
    hidden static [int] One([Weave]$w,[string]$op,[int]$a){[int]$d=$w.New();$w.Add(@{Op=$op;d=$d;s=$a},$d,[int[]]@($a));return $d}
    # g + |g| T for four vectors. v30 16,383 and v29 32,767 in halves, v26 to v28 the table, r6 the shift that makes |g| steps of 2^-10, r7 seven.
    hidden static [int[]] Bent([Weave]$w,[int[]]$n,[int[]]$part4){
        [int[]]$size=[int[]]::new(2);[int[]]$made=[int[]]::new(4);[int[]]$look=[int[]]::new(3)
        for([int]$q=0;$q -lt 2;$q++){[int]$near=$w.New();$w.Add(@{Op='vasr-h-ww-rnd-sat';d=$near;s=$n[2*$q+1];v=$n[2*$q];x=6},$near,[int[]]@($n[2*$q+1],$n[2*$q]));$size[$q]=$w.R3('vmin-h',[RowTiles]::One($w,'vabs-h-sat',$near),30)}
        [int]$piece=$w.R3('vshuffo-b',$size[1],$size[0])
        for([int]$q=2;$q -ge 0;$q--){
            $look[$q]=$w.New()
            for([int]$part=0;$part -lt 4;$part++){[string]$op='vlut16';[int[]]$reads=[int[]]@($piece);if($part){$op='vlut16-or';$reads=[int[]]@($look[$q],$piece)};$w.Add(@{Op=$op;d=$look[$q];s=$piece;v=(26+$q);x=$part4[$part]},$look[$q],$reads)}
        }
        for([int]$q=0;$q -lt 2;$q++){
            [int]$f=$w.R3('vand',$w.By('vasl-h',$size[$q],7),29);[int]$rise=$w.R3('vadd-h',$look[1]+$q,$w.R3('vmpy-h-rnd-sat',$f,$look[2]+$q));[int]$reach=$w.R3('vadd-h-sat',$look[0]+$q,$w.R3('vmpy-h-rnd-sat',$f,$rise))
            # even halves are the first row's of the two, and that multiply gives half
            [int]$half=$w.R3('vmpye-w-uh',[RowTiles]::One($w,'vabs-w',$n[2*$q]),$reach);$made[2*$q]=$w.R3('vadd-w',$n[2*$q],$w.R3('vadd-w',$half,$half));$made[2*$q+1]=$w.R3('vadd-w',$n[2*$q+1],$w.R3('vmpyo-w-h-rnd',[RowTiles]::One($w,'vabs-w',$n[2*$q+1]),$reach))
        }
        return $made
    }
}
