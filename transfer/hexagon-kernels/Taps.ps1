# A short filter down the rows and the SiLU behind it, for 32 outputs of a matrix whose sums come straight from the matrix unit: each channel's row and the three before it by the channel's own four weights.
# Needs PSC's HexagonExecution faculty (StepList, Weave), Folds.ps1, Sums.ps1 and Loops.ps1. README.md, "A filter down the rows".
class TapKernels {
    static [int] $Rows=768                                                                                                # where the rows' factors begin in the record
    # A tile's 32 outputs, all its rows; whole numbers, every rounding written down here. With V = 256 times the unit's three planes as SumKernels::Four joins them, for row r and output o:
    #   m[r] = ((V + Z[o]) C[o] >> 16) S[r] >> 16
    #   g[r] = the sum over k = 0 to 3 of  m[r - 3 + k] W[k, o] / 2^15,  each product rounded by itself
    #   y[r] = (g + |g| T) << up,  T = tanh(half of |g|'s value) in Q15 from GateKernels::SiluTable: SiLU(g) in a unit that Scales was given.  Without the taps g is m; without the SiLU y is 2 g << up, g in the same unit.  |g| stays below 2^30.
    # r0 = the planes, r6 bytes apart, each all rows one behind the other: byte 128 (row / 4) + 4 o + row % 4   r1 = for the tile, a vector each: C below 65,536, Z, then W[0] to W[3] in the words' upper halves, oldest first
    # r2 = Scales', with SiluTable in the first 384 bytes   r3 = y, its rows $Stride bytes apart   r5 = times 64 rows
    # r4 = 384 bytes: m of the three rows before the first, oldest first, in a unit of their own; back come the last three rows' m, in this block's.   All at 128.
    static [hashtable[]] Tile([string]$Name,[bool]$Taps,[bool]$Silu,[int]$Stride){
        [StepList]$k=[StepList]::new($Name);$k.Enter();for([int]$q=0;$q -lt 3;$q++){$k.Load('vload',(26+$q),2,128*$q)}
        $k.I('addi',9,0,0);$k.R3('add',12,0,6);$k.R3('add',13,12,6);$k.I('addi',8,2,[TapKernels]::Rows);$k.I('addi',15,1,0);$k.I('addi',14,4,0);$k.I('asl-i',25,5,4);$k.I('addi',10,3,0)
        $k.Load('load',16,2,392);$k.Load('load',17,2,396);$k.Load('load',18,2,400);$k.Load('load',19,2,404);$k.Load('vload',31,2,512);$k.Load('vload',30,2,640)
        $k.Imm(6,32767);$k.R2('vsplat-h',29,6);$k.R3('vxor',25,25,25);$k.Load('vload',24,15,0);$k.Load('vload',23,15,128)
        if($Taps){$k.R2('vsplat',0,19);for([int]$q=0;$q -lt 3;$q++){$k.Load('vload',(1+$q),14,128*$q);$k.R3('vasr-wv',(1+$q),(1+$q),0);$k.Store('vstore',(1+$q),14,128*$q)}}
        [int[]]$part4=[int[]]@(0,1,3,4);for([int]$q=0;$q -lt 4;$q++){$k.Imm($part4[$q],$q)}                              # a lookup takes r0 to r7
        # four rows a turn
        [LoopWeave]$loop=[LoopWeave]::new();$loop.Stream(9,128);$loop.Stream(12,128);$loop.Stream(13,128);$loop.Stream(8,512);$loop.Stream(10,4*$Stride);[Weave]$w=$loop.Turn;[int[]]$m=[int[]]::new(7);[int[]]$g=[int[]]::new(4)
        [int[]]$four=[SumKernels]::Four($w,$w.Load(9,0),$w.Load(12,0),$w.Load(13,0),25);for([int]$r=0;$r -lt 4;$r++){$m[3+$r]=$w.R3('vmpye-w-uh',$w.R3('vmpye-w-uh',$w.R3('vadd-w',$four[$r],23),24),$w.Load(8,128*$r))}
        if($Taps){
            for([int]$q=0;$q -lt 3;$q++){$m[$q]=$loop.Before($m[4+$q],14,128*$q);$w.Store($m[4+$q],14,128*$q)}
            for([int]$q=0;$q -lt 4;$q++){[int]$by=$w.Load(15,256+128*$q);for([int]$r=0;$r -lt 4;$r++){[int]$one=$w.R3('vmpyo-w-h-rnd',$m[$r+$q],$by);if($q){$one=$w.R3('vadd-w',$g[$r],$one)};$g[$r]=$one}}
        }else{for([int]$r=0;$r -lt 4;$r++){$g[$r]=$m[3+$r]}}
        [int[]]$bent=[int[]]::new(4);if($Silu){$bent=[TapKernels]::Bent($w,$g,$part4,16)}else{for([int]$r=0;$r -lt 4;$r++){$bent[$r]=$w.R3('vadd-w',$g[$r],$g[$r])}};for([int]$r=0;$r -lt 4;$r++){$w.Store($w.By('vasl-w',$bent[$r],18),10,$Stride*$r)}
        $loop.Into($k,25,16,[VectorKernels]::Range(0,22),'turn');$k.Leave();return $k.Steps.ToArray()
    }
    # g + |g| T for four vectors, twice their SiLU, as GateKernels::SiluSet makes it. v31 and v30 what |g| is multiplied by and its limit, v29 32,767, v26 to v28 the table, r{five} and the next the shifts.
    hidden static [int[]] Bent([Weave]$w,[int[]]$n,[int[]]$part4,[int]$five){
        [int[]]$size=[int[]]::new(4);[int[]]$high=[int[]]::new(4);[int[]]$low=[int[]]::new(4);[int[]]$made=[int[]]::new(4)
        for([int]$i=0;$i -lt 4;$i++){$size[$i]=$w.R3('vabs-w',$n[$i],0);[int]$t=$w.R3('vmin-w',$w.R3('vmpyo-w-h-rnd',$size[$i],31),30);$high[$i]=$w.By('vasl-w',$t,$five);$low[$i]=$w.By('vasl-w',$t,($five+1))}
        [int]$top=$w.R3('vshuffo-h',$high[1],$high[0]);[int]$piece=$w.R3('vshuffo-b',$w.R3('vshuffo-h',$high[3],$high[2]),$top);[int[]]$look=[int[]]::new(3)
        for([int]$q=2;$q -ge 0;$q--){
            $look[$q]=$w.New()
            for([int]$part=0;$part -lt 4;$part++){
                [string]$op='vlut16';[int[]]$reads=[int[]]@($piece);if($part){$op='vlut16-or';$reads=[int[]]@($look[$q],$piece)};$w.Add(@{Op=$op;d=$look[$q];s=$piece;v=(26+$q);x=$part4[$part]},$look[$q],$reads)
                [WeaveStep]$one=$w.Steps.get_Item($w.Steps.Count-1);$one.Pair=$true;$one.Pipes=2;$one.Kind=[WeaveKind]::Shift
            }
        }
        for([int]$q=0;$q -lt 2;$q++){
            [int]$f=$w.R3('vand',$w.R3('vshuffo-h',$low[2*$q+1],$low[2*$q]),29);[int]$rise=$w.R3('vadd-h',$look[1]+$q,$w.R3('vmpy-h-rnd-sat',$f,$look[2]+$q));[int]$reach=$w.R3('vadd-h-sat',$look[0]+$q,$w.R3('vmpy-h-rnd-sat',$f,$rise))
            # even halves are the first row's of the two, and that multiply gives half
            [int]$half=$w.R3('vmpye-w-uh',$w.R3('vabs-w',$n[2*$q],0),$reach);$made[2*$q]=$w.R3('vadd-w',$n[2*$q],$w.R3('vadd-w',$half,$half));$made[2*$q+1]=$w.R3('vadd-w',$n[2*$q+1],$w.R3('vmpyo-w-h-rnd',$w.R3('vabs-w',$n[2*$q+1],0),$reach))
        }
        return $made
    }
    # What Tile needs of a block of rows. Units are powers of two, and given as their exponents.
    # r0 = what a code of 1 is worth in each row, positive floats   r1 = what 1 in (V + Z) C / 65,536 is worth for a code of 1, a float   r2 = at 128: 768 bytes, the first 384 left alone, then a vector of S for each row
    # r3 = the taps' exponent: W is a weight's 2^(15 - r3)   r4 = y's unit   r5 = rows   r6 = the unit of the kept rows' m.   r0 back: the unit of this block's m: every S fits, and y's unit is not finer than g's.
    static [hashtable[]] Scales([string]$Name){
        [StepList]$k=[StepList]::new($Name);$k.Enter();$k.I('addi',16,0,0);$k.Imm(7,0);$k.Loop(0,5,'most');$k.Load('load',8,16,0);$k.I('addi',16,16,4);$k.R3('sfmpy',8,8,1);$k.R3('max',7,7,8);$k.Op('endloop0')
        $k.I('lsr-i',7,7,23);$k.I('addi',7,7,-126);$k.R3('sub',8,4,3);$k.I('addi',8,8,1);$k.R3('max',7,7,8)                                                                     # r7 the unit
        $k.Imm(8,143);$k.R3('sub',8,8,7);$k.I('asl-i',8,8,23);$k.R3('sfmpy',8,8,1);$k.I('addi',9,2,[TapKernels]::Rows);$k.Loop(0,5,'row')
        $k.Load('load',10,0,0);$k.I('addi',0,0,4);$k.R3('sfmpy',10,10,8);$k.R2('conv-sf2w-chop',10,10);$k.R2('vsplat',0,10);$k.Store('vstore',0,9,0);$k.I('addi',9,9,128);$k.Op('endloop0')
        # for the SiLU: p places, what |g| is multiplied by, and its limit; then y's places, and the kept rows'
        $k.R3('add',10,7,3);$k.I('addi',11,10,27);$k.Imm(12,0);$k.R3('sub',13,12,11);$k.R3('max',13,13,12);$k.R3('max',11,11,12);$k.Imm(14,1073741824);$k.R2('vsplat',0,14);$k.R3('vlsr-uw',0,0,13);$k.Store('vstore',0,2,512)
        $k.Imm(14,1073741823);$k.R2('vsplat',0,14);$k.R3('vlsr-uw',0,0,11);$k.Store('vstore',0,2,640);$k.Store('store',11,2,392);$k.I('addi',11,11,7);$k.Store('store',11,2,396);$k.R3('sub',10,10,4);$k.I('addi',10,10,-1);$k.Store('store',10,2,400)
        $k.R3('sub',6,7,6);$k.Imm(8,31);$k.R3('min',6,6,8);$k.Imm(8,-31);$k.R3('max',6,6,8);$k.Store('store',6,2,404);$k.I('addi',0,7,0);$k.Leave();return $k.Steps.ToArray()
    }
}
