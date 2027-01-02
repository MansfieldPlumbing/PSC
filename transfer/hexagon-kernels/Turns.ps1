# The Walsh-Hadamard transform of 1,024 numbers a row on the matrix unit, for what goes into the next matrix as codes. A whole matrix of +1 and -1 is 1,024 multiplies of 32 by 32 for each byte of the numbers, which the unit does while it would
# wait; on the vector unit the same is the largest step behind a matrix. Hands only put each row into one step of its own and into two planes of bytes, as the unit takes its inputs, and the unit's answer is already the next matrix' input.
# Needs Rows.ps1, Short.ps1 and Loops.ps1.
#
# A number is v, 14 bits: v mod 64 in one tile, and v / 64 + 128 in the next, whose weights are 64 times as large. Each row's step is taken from its root mean square, which the transform keeps, so that a code's is 32 and nothing has to be known of
# the sums before: 256 for v. The largest number of 1,024 is 32 times the root mean square at most, which is 8,192. So no number is cut off, and a code above 127 is one that is four times the root mean square.
class TurnKernels {
    # The unit's weights, in two's complement for passes of 64 outputs: for input tiles 2 m and 2 m + 1, each its low and its high plane, and output tiles 2 a and 2 a + 1, 8,192 bytes, and the same with the other sign, which is for an odd number of
    # ones in a and m. Input 32 m + i is number n. An output is the sum that ShortKernels::Column names for its place, as the next matrix' weights have them.
    static [int] $WeightBytes = 16384
    static [int] Ones([int]$n){[int]$many=0;while($n){$many+=$n -band 1;$n=$n -shr 1};return $many}
    static [byte[]] Weights(){
        [byte[]]$made=[byte[]]::new(16384);for([int]$sign=0;$sign -lt 2;$sign++){for([int]$tile=0;$tile -lt 4;$tile++){for([int]$out=0;$out -lt 2;$out++){for([int]$o=0;$o -lt 32;$o++){for([int]$i=0;$i -lt 32;$i++){
            [int]$odd=($sign+[TurnKernels]::Ones([ShortKernels]::Column(32*$out+$o) -band (32*($tile -shr 1)+$i))) -band 1;[int]$w=1;if($tile -band 1){$w=64};if($odd){$w=-$w}
            $made[8192*$sign+2048*$tile+1024*$out+128*($i -shr 2)+4*$o+($i -band 3)]=[byte]($w -band 255)
        }}}}};return $made
    }
    # The unit's output tables, 256 bytes each: for the first tile of outputs, whose first is the sum of all numbers and has what was added to the high planes, and for all others. A code is sum / 256, rounded, plus 128. Split rounds a quarter up
    # at a half, which makes a number an eighth too large on average, and the sum of 1,024 of them 128.
    static [byte[]] Outputs(){
        [byte[]]$made=[byte[]]::new(512);for([int]$t=0;$t -lt 2;$t++){for([int]$o=0;$o -lt 32;$o++){
            [int]$off=32768+128;if($t+$o -eq 0){$off-=8388608+128};[BitConverter]::GetBytes([int]16384).CopyTo($made,256*$t+4*$o);[BitConverter]::GetBytes($off).CopyTo($made,256*$t+128+4*$o)
        }};return $made
    }
    # Both tables, made on the chip, because that takes less than a copy. r0 = 16,896 bytes   r1 = 512 bytes of scratch
    static [hashtable[]] Tables([string]$Name){
        [StepList]$k=[StepList]::new($Name)
        # which outputs turn the sign: for each of four inputs side by side, for an odd set of four and for the second of two, and for the second input tile
        for([int]$o=0;$o -lt 32;$o++){
            [long]$four=0;for([int]$i=0;$i -lt 4;$i++){if([TurnKernels]::Ones(($o -shr 1) -band $i) -band 1){$four+=255L -shl (8*$i)}};[long[]]$words=[long[]]@($four,(4294967295L*(($o -shr 3) -band 1)),(4294967295L*(($o -shr 4) -band 1)),(4294967295L*($o -band 1)))
            for([int]$n=0;$n -lt 4;$n++){$k.Imm(4,$words[$n]);$k.Store('store',4,1,128*$n+4*$o)}
        }
        for([int]$n=0;$n -lt 4;$n++){$k.Load('vload',$n,1,128*$n)};$k.Imm(4,0x01010101);$k.R2('vsplat',4,4);$k.Imm(4,0x80808080L);$k.R2('vsplat',5,4);$k.Imm(4,0x40404040);$k.R2('vsplat',6,4);$k.Imm(4,4294967295L);$k.R2('vsplat',7,4);$k.R3('vxor',8,8,8);$k.I('addi',2,0,0)
        for([int]$sign=0;$sign -lt 2;$sign++){for([int]$tile=0;$tile -lt 4;$tile++){for([int]$out=0;$out -lt 2;$out++){for([int]$i=0;$i -lt 8;$i++){
            $k.R3('vxor',9,0,(($sign+($out -band ($i -shr 2))) -band 1 ? 7 : 8));if($i -band 1){$k.R3('vxor',9,9,1)};if($i -band 2){$k.R3('vxor',9,9,2)};if($tile -shr 1){$k.R3('vxor',9,9,3)}
            if($tile -band 1){$k.R3('vand',9,9,5);$k.R3('vor',9,9,6)}else{$k.R3('vor',9,9,4)};$k.Store('vstore',9,2,0);$k.I('addi',2,2,128)
        }}}}
        $k.Imm(4,16384);$k.R2('vsplat',9,4);$k.Imm(4,32896);$k.R2('vsplat',10,4);for([int]$t=0;$t -lt 2;$t++){$k.Store('vstore',9,2,256*$t);$k.Store('vstore',10,2,256*$t+128)};$k.Imm(4,32896-8388608-128);$k.Store('store',4,2,128);$k.Op('return');return $k.Steps.ToArray()
    }
    # Four rows of 1,024 int32, 4,096 bytes apart, to the two planes of 32 tiles of 64 rows by 32 inputs, a tile's low one first.
    # r0 = rows   r1 = where they stand in the first tile, 128 bytes for four   r2 = 512 bytes of scratch   r3 = floats, what 1 is worth in each row   r4 = where what a code is worth goes
    static [hashtable[]] Split([string]$Name){
        [StepList]$k=[StepList]::new($Name);$k.Enter();for([int]$n=0;$n -lt 5;$n++){$k.I('addi',16+$n,$n,0)}
        # A label stands behind every woven loop, because the packer would otherwise take the loop's last step out of its packet and put it into the next one.
        # the sum of squares of each row in 4,096ths, which holds 2^26 and is fine enough for a mean of 2^12
        $k.Imm(6,12);$k.I('addi',21,16,0);$k.Imm(26,4096);$k.I('addi',23,18,0);$k.Imm(22,2);$k.Loop(1,22,'pairs')
        for([int]$r=0;$r -lt 2;$r++){
            $k.R3('vxor',28+2*$r,28+2*$r,28+2*$r);$k.R3('vxor',29+2*$r,29+2*$r,29+2*$r);$k.Imm(9,16);$k.I('addi',8,21,0);$k.R3('add',21,21,26)
            [LoopWeave]$loop=[LoopWeave]::new();$loop.Stream(8,256);[Weave]$w=$loop.Turn;[int]$a=$w.Load(8,0);[int]$b=$w.Load(8,128);[int]$n=$w.New();$w.Add(@{Op='vasr-h-ww-rnd-sat';d=$n;s=$b;v=$a;x=6},$n,[int[]]@($b,$a))
            $w.Add(@{Op='vmpy-acc-ww-h-h';d=(28+2*$r);s=$n;t=$n},-1,[int[]]@($n));$loop.Into($k,9,8,[VectorKernels]::Range(0,20),"squares$r");$k.Label("squares_over$r");$k.R3('vadd-w',28+2*$r,28+2*$r,29+2*$r)
        }
        [ShortKernels]::Folds($k,'vadd-w',28,'vadd-w',30,26,4);$k.Store('vstore',28,23,0);$k.Store('vstore',30,23,128);$k.I('addi',23,23,256);$k.Op('endloop1')
        # a row's numbers go over their mean and times 1,024, as q 2^-31 and places
        $k.Float(21,4);$k.Imm(23,128)
        for([int]$r=0;$r -lt 4;$r++){
            $k.Load('load',5,18,128*$r);$k.R3('max',5,5,23);$k.R2('conv-w2sf',5,5);$k.I('addi',8,5,0);[RowKernels]::Root($k,6,5,7);$k.Load('load',9,19,4*$r);$k.R3('sfmpy',8,8,6);$k.R3('sfmpy',9,9,21);$k.R3('sfmpy',8,8,9);$k.Store('store',8,20,4*$r)
            $k.Float(7,8);$k.R3('sfmpy',6,6,7);[RowKernels]::Split($k,6,$r,7);$k.R2('vsplat',20+$r,6)
        }
        $k.Imm(4,0x3F3F3F3F);$k.R2('vsplat',28,4);$k.Imm(4,0x80808080L);$k.R2('vsplat',29,4);$k.Imm(4,0x00020002);$k.R2('vsplat',31,4);$k.Imm(5,2);$k.Imm(4,4096);$k.I('addi',8,16,0);for([int]$r=1;$r -lt 4;$r++){$k.R3('add',8+$r,7+$r,4)};$k.Imm(4,2048);$k.I('addi',12,17,0);for([int]$r=1;$r -lt 4;$r++){$k.R3('add',12+$r,11+$r,4)}
        $k.Imm(6,16);[LoopWeave]$planes=[LoopWeave]::new();$planes.Turn.Lanes=$true;for([int]$r=0;$r -lt 4;$r++){$planes.Stream(8+$r,256);$planes.Stream(12+$r,8192)};[Weave]$t=$planes.Turn;[int[]]$four=[int[]]::new(4)
        for([int]$r=0;$r -lt 4;$r++){
            [int]$p=$t.R3('vmpyo-w-h-rnd',$t.Load(8+$r,0),20+$r);[int]$q=$t.R3('vmpyo-w-h-rnd',$t.Load(8+$r,128),20+$r);$four[$r]=$t.New();$t.Add(@{Op='vasr-h-ww-rnd-sat';d=$four[$r];s=$q;v=$p;x=$r},$four[$r],[int[]]@($q,$p));$four[$r]=$t.R3('vadd-h',$four[$r],31)
        }
        [int]$low=$t.R3('vshuffe-b',$four[1],$four[0]);[int]$lower=$t.R3('vshuffe-b',$four[3],$four[2]);[int]$high=$t.R3('vshuffo-b',$four[1],$four[0]);[int]$higher=$t.R3('vshuffo-b',$four[3],$four[2])
        [string[]]$ops=[string[]]@('vshuffe-h','vshuffo-h');for([int]$n=0;$n -lt 2;$n++){$t.Store($t.R3('vand',$t.By('vlsr-uw',$t.R3($ops[$n],$lower,$low),5),28),12+2*$n,0);$t.Store($t.R3('vxor',$t.R3($ops[$n],$higher,$high),29),13+2*$n,0)}
        [int[]]$free=[int[]]::new(25);for([int]$n=0;$n -lt 20;$n++){$free[$n]=$n};for([int]$n=0;$n -lt 4;$n++){$free[20+$n]=24+$n};$free[24]=30;$planes.Into($k,6,8,$free,'planes');$k.Label('planes_over');$k.Leave();return $k.Steps.ToArray()
    }
}
