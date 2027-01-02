# Sums that leave the matrix unit in 16 bits, as two planes of bytes: its output table takes an output's offset off and shifts by a power of two for that output. What is left of the output's own scale, 1/2 to 1, is one multiply in 16
# bits. The table can hold real scales too, but then a phone gives bytes that are off by one now and then, each plane on its own, and two such planes don't make a number.
# Needs Rows.ps1 and Folds.ps1.
#
# 64 rows by 32 outputs are two tiles of 2,048 bytes, the low bytes and then the high ones: byte 128 (row / 4) + 4 o + row % 4 of each. The number is high x 256 + low - 32,768, so the high plane can be read with :sat, and a
# sum that is too large stays at the end of the range. Two vectors of bytes, shuffled, are rows 0 and 2 of the four by turns, and rows 1 and 3, as halves: what a widening multiply takes apart again into whole rows.
class HalfKernels {
    # What the hands and the output table for the low plane need to know of an output, in one word: bits 10 to 14 are the table's, whose byte then is bits 0 to 7 of (sum + offset) 2^(e - 24). The plane above has a word $Above less.
    # Bits 16 to 31 are the rest of the scale in Q15, and bits 0 to 9 how much finer this output's numbers are than others', 0 to 8: $scale x 2^finer = 2^(e - 24) x rest. $Range: what a sum is at most, which has to fit 16 bits
    static [int] Above(){return 8192}
    static [int] Word([double]$scale,[double]$Range,[bool]$Finer){
        [int]$e=[int][Math]::Ceiling([Math]::Log2($scale));[int]$more=0
        if($Finer){$more=[Math]::Min(8,[int][Math]::Floor([Math]::Log2(32767.0/$Range))-$e)};if($more -lt 0){throw 'An output needs more than 16 bits.'}
        $e+=$more;[int]$rest=[Math]::Min(32767,[int][Math]::Round(32768.0*[Math]::ScaleB($scale,$more-$e)))
        # below half of it the rest loses bits for nothing
        while($rest -lt 16384 -and $more -lt 8){$more++;$rest=[Math]::Min(32767,[int][Math]::Round(32768.0*[Math]::ScaleB($scale,$more-$e)))}
        if($e+24 -lt 9 -or $e+24 -gt 30){throw "An output table has no scale $scale."};return 65536*$rest+1024*($e+24)+$more
    }
    static [double] Scale([int]$word){return [Math]::ScaleB(1.0,(($word -shr 10) -band 31)-24)}
    # Floats, 16 rows of $pieces, to whole numbers of 16 bits for the multiplies below, all with one shift: f r1 2^shift, the largest from 2^r3 up to twice that, and the shift r7 to r5.
    # r0 = f, 16 floats a piece   r1 = float   r2 = where they go: 8 bytes for four rows and a piece, rows 0, 2, 1, 3, the pieces one behind the other, then the next four rows   r3 = 8 to 14   r4 = pieces   r5, r7 = the largest shift and the smallest   r6 = where the shift goes
    static [hashtable[]] Whole([string]$Name){
        [StepList]$k=[StepList]::new($Name);$k.Enter();$k.I('addi',8,0,0);$k.Imm(9,0);$k.I('asl-i',10,4,4);$k.Loop(0,10,'most');$k.Load('load',11,8,0);$k.I('addi',8,8,4);$k.R3('max',9,9,11);$k.Op('endloop0')
        $k.R3('sfmpy',9,9,1);$k.I('lsr-i',9,9,23);$k.I('addi',3,3,127);$k.R3('sub',9,3,9);$k.R3('max',9,9,7);$k.R3('min',9,9,5);$k.Store('store',9,6,0)
        $k.I('asl-i',9,9,23);$k.Float(11,1);$k.R3('add',9,9,11);$k.R3('sfmpy',1,1,9);$k.Float(12,0.5);$k.Imm(13,32767);$k.I('asl-i',5,4,3);$k.Loop(0,4,'piece');$k.I('addi',8,2,0)
        for([int]$q=0;$q -lt 4;$q++){foreach($r in [int[]]@(0,2,1,3)){$k.Load('load',11,0,4*(4*$q+$r));$k.R3('sfmpy',11,11,1);$k.R3('sfadd',11,11,12);$k.R2('conv-sf2w-chop',11,11);$k.R3('min',11,11,13);$k.Store('store-h',11,8,2*([int]($r -band 1)*2+($r -shr 1)))};$k.R3('add',8,8,5)}
        $k.I('addi',0,0,64);$k.I('addi',2,2,8);$k.Op('endloop0');$k.Leave();return $k.Steps.ToArray()
    }
    # Rows 0 and 2 of four, and rows 1 and 3, as halves, times the rest of each output's scale
    hidden static [int[]] Two([Weave]$w,[int]$at,[int]$offset,[int]$top,[int]$rest){
        [int]$low=$w.Load($at,$offset);[int]$high=$w.R3('vxor',$w.Load($at,$offset+2048),$top);return [int[]]@($w.R3('vmpy-h-rnd-sat',$w.R3('vshuffe-b',$high,$low),$rest),$w.R3('vmpy-h-rnd-sat',$w.R3('vshuffo-b',$high,$low),$rest))
    }
    # x[row, o] += (sum over pieces of  N[piece, row, o] W[piece, row]) >> (shift + finer[o]),  int32, for 16 rows and $Tiles tiles of 32 outputs. The largest |N W| times pieces has to stay below 2^31. A shift below 0 goes to
    # the left. Finer: an output whose sums are small may have a table with a scale 2^finer times as large.
    # r0 = the unit's bytes from the first of the rows on, 4,096 bytes a piece, a tile's pieces and the tiles one behind the other   r1 = W, as Whole writes them   r2 = the rests, each output's in both halves of a word, 128 bytes a tile   r7 = finer, 32 int32 a tile   r3 = x, its rows $Stride bytes apart   r6 = shift
    static [hashtable[]] Add([string]$Name,[int]$Pieces,[int]$Tiles,[int]$Stride){
        [StepList]$k=[StepList]::new($Name);$k.Enter();$k.Imm(4,0x80808080L);$k.R2('vsplat',31,4);$k.R2('vsplat',0,6);for([int]$t=0;$t -lt $Tiles;$t++){$k.Load('vload',(28-$t),7,128*$t);$k.R3('vadd-w',(28-$t),(28-$t),0);$k.Load('vload',(28-$Tiles-$t),2,128*$t)};$k.I('addi',8,0,0);$k.I('addi',13,3,0);$k.Imm(4,4);$k.Loop(0,4,'four')
        for([int]$s=0;$s -lt $Pieces;$s++){$k.Load('load-d',(14+2*$s),1,8*$s)};$k.R2('vsplat',30,14);$k.R2('vsplat',29,15);$k.I('addi',9,8,0);$k.Imm(4,4096*$Pieces);for([int]$t=1;$t -lt $Tiles;$t++){$k.R3('add',9+$t,8+$t,4)};[int[]]$row=[int[]]@(11,12,24,25);if($Pieces -gt 5){$row=[int[]]@(11,12,26,27)};$k.I('addi',11,13,0);$k.Imm(4,$Stride);for([int]$r=1;$r -lt 4;$r++){$k.R3('add',$row[$r],$row[$r-1],4)}
        # the tiles by turns, piece by piece, and x last, so that no row of x waits in a register
        [Weave]$w=[Weave]::WithLanes();[int[]]$sum=[int[]]::new(2*$Tiles)
        for([int]$s=0;$s -lt $Pieces;$s++){for([int]$t=0;$t -lt $Tiles;$t++){
            [int[]]$two=[HalfKernels]::Two($w,(9+$t),4096*$s,31,(28-$Tiles-$t))
            for([int]$h=0;$h -lt 2;$h++){if(!$s){$sum[2*$t+$h]=$w.R3('vmpy-ww-h-h',$two[$h],(30-$h));continue};$w.Add(@{Op='vmpy-acc-ww-h-r';d=$sum[2*$t+$h];s=$two[$h];t=(14+2*$s+$h)},$sum[2*$t+$h],[int[]]@($sum[2*$t+$h],$two[$h]))}
        }}
        for([int]$t=0;$t -lt $Tiles;$t++){for([int]$r=0;$r -lt 4;$r++){$w.Store($w.R3('vadd-w',$w.Load($row[$r],128*$t),$w.R3('vasr-wv',($sum[2*$t+($r -band 1)]+($r -shr 1)),(28-$t))),$row[$r],128*$t)}}
        [StepList]$made=[StepList]::new($Name);$w.Into($made,[VectorKernels]::Range(0,(28-2*$Tiles)));[SumKernels]::Reach($k,$made,@{9=0;10=0})
        $k.I('addi',8,8,128);$k.I('addi',1,1,8*$Pieces);$k.Imm(4,4*$Stride);$k.R3('add',13,13,4);$k.Op('endloop0');$k.Leave();return $k.Steps.ToArray()
    }
    # tanh(t / 2) in Q15 for t from 0 to 8: 32 parabolas of width 1/4 around their middles, a + f (b + f c) with f from -1 to 1, the last one up to 1. Three tables for vlut16.
    static [byte[]] SiluTable(){
        [byte[]]$made=[byte[]]::new(384)
        for([int]$n=0;$n -lt 32;$n++){
            [double]$a=[Math]::Tanh($n/8.0);[double]$m=[Math]::Tanh(($n+0.5)/8.0);[double]$b=$n -eq 31 ? 1.0 : [Math]::Tanh(($n+1.0)/8.0)
            [int[]]$three=[int[]]@([int][Math]::Round(32767.0*$m),[int][Math]::Round(16384.0*($b-$a)),[int][Math]::Round(16384.0*($a+$b-2.0*$m)))
            for([int]$q=0;$q -lt 3;$q++){$made[128*$q+4*$n]=[byte]($three[$q] -band 255);$made[128*$q+4*$n+1]=[byte](($three[$q] -shr 8) -band 255)}
        }
        return $made
    }
    # What Silu multiplies g by, for 16 rows: f r1 2^shift from 2^14 up to twice that for the larger of two rows, and a shift of 0 to 15 for those two.
    # r0 = f, 16 floats   r1 = float: together what makes 1,024ths of g   r2 = 16 bytes for every four rows: rows 0, 2, 1, 3 in 16 bits, then the shifts of the first two and the last two
    static [hashtable[]] Units([string]$Name){
        [StepList]$k=[StepList]::new($Name);$k.Enter();$k.Float(12,0.5);$k.Imm(13,32767);$k.Float(14,1);$k.Imm(8,15);$k.Imm(3,0);$k.Imm(4,4);$k.Loop(0,4,'four')
        for([int]$h=0;$h -lt 2;$h++){
            $k.Load('load',9,0,4*$h);$k.Load('load',10,0,4*$h+8);$k.R3('sfmpy',9,9,1);$k.R3('sfmpy',10,10,1);$k.R3('max',11,9,10);$k.I('lsr-i',11,11,23);$k.Imm(5,141);$k.R3('sub',11,5,11);$k.R3('max',11,11,3);$k.R3('min',11,11,8);$k.Store('store',11,2,8+4*$h)
            $k.I('asl-i',11,11,23);$k.R3('add',11,11,14);foreach($r in [int[]]@(9,10)){$k.R3('sfmpy',$r,$r,11);$k.R3('sfadd',$r,$r,12);$k.R2('conv-sf2w-chop',$r,$r);$k.R3('min',$r,$r,13);$k.Store('store-h',$r,2,4*$h+2*($r-9))}
        }
        $k.I('addi',0,0,16);$k.I('addi',2,2,16);$k.Op('endloop0');$k.Leave();return $k.Steps.ToArray()
    }
    # h = SiLU(g) u,  int32, for 16 rows by 128 columns, g and u numbers of 16 bits from the unit. SiLU(g) = (g + |g| tanh(|g| / 2)) / 2, in g's unit.
    # r0 = the unit's bytes from the first of the rows on, 4,096 bytes a tile: four of g, four of u   r1 = what Units writes   r2 = SiluTable   r3 = h, its rows $Stride bytes apart   r5 = the rests of eight tiles, as for Add
    static [hashtable[]] Silu([string]$Name,[int]$Stride){
        [StepList]$k=[StepList]::new($Name);$k.Enter();$k.Imm(4,0x80808080L);$k.R2('vsplat',31,4);$k.R3('vxor',30,30,30);for([int]$q=0;$q -lt 3;$q++){$k.Load('vload',(27+$q),2,128*$q)};$k.Imm(4,8191);$k.R2('vsplat-h',26,4)
        $k.I('addi',8,0,0);$k.I('addi',13,3,0);$k.I('addi',12,1,0);$k.Imm(0,0);$k.Imm(1,1);$k.Imm(4,4);$k.Loop(0,4,'four')
        $k.Load('load-d',14,12,0);$k.Load('load',6,12,8);$k.Load('load',7,12,12);$k.R2('vsplat',25,14);$k.R2('vsplat',24,15);$k.I('addi',15,5,512);$k.I('addi',9,8,0);$k.Imm(4,16384);$k.R3('add',10,8,4);$k.I('addi',11,13,0)
        [Weave]$w=[Weave]::WithLanes();[hashtable]$stands=@{9=0;10=0;11=0}
        for([int]$t=0;$t -lt 4;$t++){
            if($t -eq 2){[StepList]$steps=[StepList]::new($Name);$w.Into($steps,[VectorKernels]::Range(0,23));[SumKernels]::Reach($k,$steps,$stands);$w=[Weave]::WithLanes()}
            [int[]]$g=[HalfKernels]::Two($w,9,4096*$t,31,$w.Load(5,128*$t));[int[]]$size=[int[]]::new(2);[int[]]$at=[int[]]::new(2)
            for([int]$h=0;$h -lt 2;$h++){
                $size[$h]=$w.R3('vabs-h-sat',$g[$h],0);[int]$wide=$w.R3('vmpy-ww-h-h',$size[$h],(25-$h))
                $at[$h]=$w.New();$w.Add(@{Op='vasr-h-ww-rnd-sat';d=$at[$h];s=($wide+1);v=$wide;x=(6+$h)},$at[$h],[int[]]@(($wide+1),$wide));$at[$h]=$w.R3('vmin-h',$at[$h],26)
            }
            [int]$piece=$w.R3('vshuffo-b',$at[1],$at[0]);[int[]]$look=[int[]]::new(3)
            for([int]$q=0;$q -lt 3;$q++){$look[$q]=$w.New();for([int]$part=0;$part -lt 2;$part++){
                [string]$op='vlut16';[int[]]$reads=[int[]]@($piece);if($part){$op='vlut16-or';$reads=[int[]]@($look[$q],$piece)}
                $w.Add(@{Op=$op;d=$look[$q];s=$piece;v=(27+$q);x=$part},$look[$q],$reads)
            }}
            [int[]]$u=[HalfKernels]::Two($w,10,4096*$t,31,$w.Load(15,128*$t))
            for([int]$h=0;$h -lt 2;$h++){
                [int]$f=$w.R3('vxor',$w.R3('vshuffe-b',$at[$h],30),31)
                [int]$tanh=$w.R3('vadd-h-sat',$look[0]+$h,$w.R3('vmpy-h-rnd-sat',$f,$w.R3('vadd-h',$look[1]+$h,$w.R3('vmpy-h-rnd-sat',$f,$look[2]+$h))))
                [int]$made=$w.R3('vmpy-ww-h-h',$w.R3('vavg-h-rnd',$g[$h],$w.R3('vmpy-h-rnd-sat',$size[$h],$tanh)),$u[$h])
                $w.Store($made,11,$Stride*$h+128*$t);$w.Store(($made+1),11,$Stride*($h+2)+128*$t)
            }
        }
        $steps=[StepList]::new($Name);$w.Into($steps,[VectorKernels]::Range(0,23));[SumKernels]::Reach($k,$steps,$stands)
        $k.I('addi',8,8,128);$k.I('addi',12,12,16);$k.Imm(4,4*$Stride);$k.R3('add',13,13,4);$k.Op('endloop0');$k.Leave();return $k.Steps.ToArray()
    }
}
