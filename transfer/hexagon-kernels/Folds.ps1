# The step behind the matrix unit when it multiplies ternary weights: sums of 128 products, each times its output's step, added up. Exact.
# Needs PSC's HexagonExecution faculty (StepList). README.md, "Ternary weights".
#
# The matrix unit can go on only when there is room for its next output, so this step has to keep up with it. FoldPlanes is a pipelined loop: each packet has one
# vector load, one shuffle and nearly each a multiply that fills both multiply pipes, and none writes more than four vectors. What is loaded or shuffled is used two
# packets later at the earliest.
class FoldKernels {
    # N[row, o] = seed[o] + sum over groups g of  c[g, o] p[g, row, o],  int32 that wraps around, for sets of 16 rows and 32 outputs.
    # p: the matrix unit's sum of 128 products, 16 bits with a sign, as :after.ub leaves 64 rows in two tiles of bytes: byte 128 (row / 4) + 4 o + row % 4 of the low
    #    tile, and the same of the high one, 2,048 bytes behind it; 4,096 bytes a group.
    # c: int16, two groups a vector: number 2 o + (g % 2). An output's steps over their common power of two.
    # r0 = p of the first of the rows   r1 = c, 64 bytes a group, at 128   r2 = seed, 32 int32   r3 = N, 128 bytes a row   r4 = groups, even, 4 or more   r5 = sets of 16 rows
    # The 128 bytes behind c are read and not used.
    # Every address at 128. A thread that takes some of the rows gets r0 + 32 row and r3 + 128 row.
    # Apart: N's rows stand r6 bytes apart and not 128, so that a row of all outputs can lie in one piece, as GateKernels wants it.
    static [hashtable[]] FoldPlanes([string]$Name){return [FoldKernels]::FoldPlanes($Name,$false,$false,$false)}
    static [hashtable[]] FoldPlanes([string]$Name,[bool]$Apart){return [FoldKernels]::FoldPlanes($Name,$Apart,$false,$false)}
    # One set of 16 rows of r5 tiles one behind the other, 32 outputs further each: p 4,096 r4 bytes apart, and behind a tile's c its seed, then the next tile's c, so 64 r4 + 128 bytes apart. r2 is not needed.
    static [hashtable[]] FoldTiles([string]$Name){return [FoldKernels]::FoldPlanes($Name,$true,$true,$false)}
    # FoldTiles that goes on: what stands at r3 is taken up as the sums' start, with each tile's seed on top, and stored back. For a row's sums that are made in strips of columns, one call a strip after the first.
    static [hashtable[]] FoldTilesOn([string]$Name){return [FoldKernels]::FoldPlanes($Name,$true,$true,$false,$true)}
    # The same sums, not stored but added:  x[row, o] += (4 N S[row] / 2^31 + half) >> shift,  x int32 at r3, its rows r6 bytes apart.  r7 = what IntoScales made, r8 = its shift.
    static [hashtable[]] FoldInto([string]$Name){return [FoldKernels]::FoldPlanes($Name,$true,$true,$true)}
    # r0 = what 1 in N is worth in x for each of 16 rows, positive floats   r1 = one float that goes with all of them   r2 = 17 vectors at 128: each row's S, and half.  r0 back: the shift, one for all 16 rows.
    # N to 2^29. Products up to 2 fit, a larger one counts as 2.
    static [hashtable[]] IntoScales([string]$Name){
        [StepList]$k=[StepList]::new($Name);$k.Enter();$k.Float(3,0.25);$k.R3('sfmpy',1,1,3);$k.Imm(4,0)
        for([int]$r=0;$r -lt 16;$r++){$k.Load('load',5,0,4*$r);$k.R3('sfmpy',5,5,1);$k.R3('max',4,4,5)}
        $k.I('lsr-i',4,4,23);$k.Imm(5,126);$k.R3('sub',4,5,4);$k.Imm(5,1);$k.R3('max',4,4,5);$k.Imm(5,30);$k.R3('min',4,4,5);$k.I('addi',6,4,31);$k.I('asl-i',6,6,23);$k.Imm(5,0x3F800000);$k.R3('add',6,6,5)
        for([int]$r=0;$r -lt 16;$r++){$k.Load('load',5,0,4*$r);$k.R3('sfmpy',5,5,1);$k.R3('sfmpy',5,5,6);$k.R2('conv-sf2w-chop',5,5);$k.R2('vsplat',0,5);$k.Store('vstore',0,2,0);$k.I('addi',2,2,128)}
        $k.Imm(5,1);$k.I('addi',6,4,-1);$k.R2('vsplat',0,5);$k.R3('vasl-w',0,0,6);$k.Store('vstore',0,2,0);$k.I('addi',0,4,0);$k.Leave()
        return $k.Steps.ToArray()
    }
    # One tile's sums over several pieces of eight sets, where each piece's sums are worth something else in each row, added to 16 rows of x:  x[row, o] += (sum over pieces of  N S[piece, row] >> 16) >> shift[row], to the left where shift is below 0.
    # Eight rows at a time, so that a piece's sums and those of all pieces stay in registers, one piece's end stands beside the next one's start, and x is read and written once.
    # r0 = p, as in FoldPlanes, the sets one behind the other   r1 = for each piece its c, 512 bytes, and its seed, 128   r3 = x, int32   r6 = bytes from row to row   r7 = PieceScales' table
    # N over all the pieces below 2^31; what goes over that in x does so in x itself.
    static [hashtable[]] FoldPieces([string]$Name,[int]$Pieces){
        [StepList]$k=[StepList]::new($Name);$k.Enter();$k.I('addi',9,0,0);$k.I('addi',10,0,2048);$k.I('addi',12,7,0);
        $k.I('addi',16,3,0);for([int]$r=17;$r -lt 24;$r++){$k.R3('add',$r,($r-1),6)};$k.I('asl-i',24,6,3);$k.Imm(4,2);$k.Loop(1,4,'half');$k.I('addi',11,1,0);$k.I('addi',13,9,256);$k.I('addi',14,10,256);$k.I('addi',15,12,1024)
        [Weave]$w=[Weave]::new();[int[]]$all=[int[]]::new(8);[int[]]$order=[int[]]@(0,2,1,3)
        for([int]$piece=0;$piece -lt $Pieces;$piece++){
            [int[]]$sum=[int[]]::new(4);[int[]]$steps=[int[]]::new(2)
            for([int]$g=0;$g -lt 8;$g++){
                [int]$c=-1;if(!($g -band 1)){$c=$w.Load(11,(640*$piece+64*$g))}
                if($c -ge 0){$steps[0]=$w.R3('vshuffe-h',$c,$c);$steps[1]=$w.R3('vshuffo-h',$c,$c)};[int]$by=$steps[$g -band 1]
                for([int]$q=0;$q -lt 2;$q++){
                    [int]$at=4096*(8*$piece+$g)+128*$q;[int]$low=$w.Load(9,$at);[int]$high=$w.Load(10,$at)
                    foreach($odd in [int[]]@(0,1)){
                        [string]$op='vshuffe-b';if($odd){$op='vshuffo-b'};[int]$wide=$w.R3($op,$high,$low);[int]$n=2*$q+$odd
                        if($g){$w.More('vmpy-acc-ww-h-h',$sum[$n],$wide,$by)}else{$sum[$n]=$w.R3('vmpy-ww-h-h',$wide,$by)}
                    }
                }
            }
            [int]$seed=$w.Load(11,(640*$piece+512))
            for([int]$r=0;$r -lt 8;$r++){
                [int]$from=$order[$r -band 3];[int]$n=$sum[2*($r -shr 2)+($from -shr 1)]+($from -band 1);[int]$one=$w.R3('vmpye-w-uh',$w.R3('vadd-w',$n,$seed),$w.Load(12,(2048*$piece+128*$r)))
                if($piece){$all[$r]=$w.R3('vadd-w',$all[$r],$one)}else{$all[$r]=$one}
            }
        }
        for([int]$r=0;$r -lt 8;$r++){$w.Store($w.R3('vadd-w',$w.R3('vasr-wv',$all[$r],$w.Load(12,(2048*$Pieces+128*$r))),$w.Load((16+$r),0)),(16+$r),0)}
        [StepList]$made=[StepList]::new($Name);$w.Into($made,[VectorKernels]::Range(0,31));[hashtable]$stands=@{9=0;10=0;11=0;12=0}
        foreach($step in $made.Steps){
            if([string]$step.Op -ceq 'vload' -and $stands.ContainsKey([int]$step.s)){
                [int]$far=[int]$step.Offset-[int]$stands[[int]$step.s];if($far -lt -1024 -or $far -gt 896){$k.I('addi',[int]$step.s,[int]$step.s,$far);$stands[[int]$step.s]=[int]$stands[[int]$step.s]+$far;$far=0};$step.Offset=$far
            };$k.Steps.Add($step)
        }
        $k.I('addi',9,13,0);$k.I('addi',10,14,0);$k.I('addi',12,15,0);for([int]$r=16;$r -lt 24;$r++){$k.R3('add',$r,$r,24)};$k.Op('endloop1');$k.Leave()
        return $k.Steps.ToArray()
    }
    # r0 = what 1 in N is worth in x, positive floats, 64 bytes for each piece, a float for each of 16 rows   r1 = one float that goes with all of them   r2 = table: a vector for each piece and row, then one for each row's shift   r4 = pieces
    # Each row has a power of two of its own, so that a row of small numbers beside one of large ones loses nothing: its largest S is 32,768 or more. Worth up to 4; more counts as 4.
    static [hashtable[]] PieceScales([string]$Name){
        [StepList]$k=[StepList]::new($Name);$k.Enter();$k.Float(13,0.5);$k.Imm(14,16);$k.Loop(1,14,'row')
        $k.I('addi',9,0,0);$k.Imm(8,0);$k.Loop(0,4,'most');$k.Load('load',5,9,0);$k.R3('sfmpy',5,5,1);$k.R3('max',8,8,5);$k.I('addi',9,9,64);$k.Op('endloop0')
        # largest = m 2^(e - 127), m from 1 to 2; S = worth 2^(14 + shift), and shift = 128 - e, so that the largest S is m 2^15
        $k.I('lsr-i',8,8,23);$k.Imm(5,128);$k.R3('sub',7,5,8);$k.Imm(5,0);$k.R3('max',7,7,5);$k.Imm(5,31);$k.R3('min',7,7,5);$k.I('addi',11,7,-2);$k.I('addi',6,7,(127+14));$k.I('asl-i',6,6,23);$k.Imm(12,65535)
        $k.I('addi',9,0,0);$k.I('addi',10,2,0);$k.Loop(0,4,'each');$k.Load('load',5,9,0);$k.R3('sfmpy',5,5,1);$k.R3('sfmpy',5,5,6);$k.R3('sfadd',5,5,13);$k.R2('conv-sf2w-chop',5,5);$k.R3('min',5,5,12);$k.R2('vsplat',0,5);$k.Store('vstore',0,10,0);$k.I('addi',10,10,2048);$k.I('addi',9,9,64);$k.Op('endloop0');$k.R2('vsplat',0,11);$k.Store('vstore',0,10,0)
        $k.I('addi',0,0,4);$k.I('addi',2,2,128);$k.Op('endloop1');$k.Leave()
        return $k.Steps.ToArray()
    }
    static [hashtable[]] FoldPlanes([string]$Name,[bool]$Apart,[bool]$Tiles,[bool]$Into){return [FoldKernels]::FoldPlanes($Name,$Apart,$Tiles,$Into,$false)}
    static [hashtable[]] FoldPlanes([string]$Name,[bool]$Apart,[bool]$Tiles,[bool]$Into,[bool]$On){
        [StepList]$k=[StepList]::new($Name)
        $k.Enter();if($Into){$k.I('addi',16,7,1024);$k.I('addi',17,8,0);$k.I('addi',8,7,2048);$k.Load('vload',28,8,0)};if($Tiles){$k.I('asl-i',12,4,12);$k.I('asl-i',13,4,6);$k.R3('add',2,1,13);$k.I('addi',13,13,128)};$k.I('lsr-i',4,4,1);$k.I('addi',4,4,-1)
        if($Apart){$k.I('addi',11,6,0);$k.I('addi',8,3,0)}else{$k.I('addi',8,3,1024)}
        $k.Imm(9,4096)
        $k.Loop(1,5,'rows');$k.Load('vload',27,2,0)
        # Packets of a pair of groups, 18 apart. Group A's loads begin in packet 0 and group B's in packet 9; what a pair still has to do after packet 17 stands in
        # packets 0 to 4 of the next. The steps of the next pair are loaded in packet 13.
        [Collections.Generic.List[hashtable][]]$body=[Collections.Generic.List[hashtable][]]::new(18)
        for([int]$n=0;$n -lt 18;$n++){$body[$n]=[Collections.Generic.List[hashtable]]::new()}
        for([int]$g=0;$g -lt 2;$g++){
            for([int]$q=0;$q -lt 4;$q++){
                [int]$at=9*$g+2*$q;if($q -gt 1){$at++}                                                  # 0, 2, 5, 7: low bytes, then the high ones
                [int]$raw=16+2*($q -band 1);[int]$wide=20+2*($q -band 1)
                [int]$make=9*$g+([int[]]@(3,5,8,10))[$q];[int]$add=$make+2
                [FoldKernels]::Put($body,$at,@{Op='vload';d=$raw;s=6;Offset=128*$q},0)
                [FoldKernels]::Put($body,$at+1,@{Op='vload';d=($raw+1);s=7;Offset=128*$q},0)
                [FoldKernels]::Put($body,$make,@{Op='vshuffe-b';d=$wide;s=($raw+1);t=$raw},0);[FoldKernels]::Put($body,$make+1,@{Op='vshuffo-b';d=($wide+1);s=($raw+1);t=$raw},0)
                [FoldKernels]::Put($body,$add,@{Op='vmpy-acc-ww-h-h';d=(4*$q);s=$wide;t=(24+$g)},1);[FoldKernels]::Put($body,$add+1,@{Op='vmpy-acc-ww-h-h';d=(4*$q+2);s=($wide+1);t=(24+$g)},1)
            }
            [FoldKernels]::Put($body,9*$g+7,@{Op='add';d=6;s=6;t=9},0);[FoldKernels]::Put($body,9*$g+9,@{Op='add';d=7;s=7;t=9},0)
        }
        [FoldKernels]::Put($body,13,@{Op='vload';d=26;s=10;Offset=0},0);[FoldKernels]::Put($body,13,@{Op='addi';d=10;s=10;i=128},0)
        [FoldKernels]::Put($body,16,@{Op='vshuffe-h';d=24;s=26;t=26},0);[FoldKernels]::Put($body,7,@{Op='vshuffo-h';d=25;s=26;t=26},0)
        # Before the first pair: its steps, and the seed in all 16 sums.
        $k.I('addi',6,0,0);$k.I('addi',7,0,2048);$k.I('addi',10,1,128)
        [int]$sum=0
        # Going on: a row's sums a packet, each with the seed added in the packet after it.
        if($On){
            $k.I('addi',14,3,0);[int[]]$rows16=[int[]]@(0,2,1,3)
            for([int]$n=0;$n -lt 18;$n++){
                [Collections.Generic.List[hashtable]]$one=[Collections.Generic.List[hashtable]]::new()
                if($n -eq 0){$one.Add(@{Op='vload';d=26;s=1;Offset=0})}
                if($n -eq 3){$one.Add(@{Op='vshuffe-h';d=24;s=26;t=26})}
                if($n -ge 1 -and $n -le 16){[int]$v=$n-1;$one.Add(@{Op='vload';d=(4*($v -shr 2)+$rows16[$v -band 3]);s=14;Offset=0});$one.Add(@{Op='add';d=14;s=14;t=11})}
                if($n -ge 2){[int]$v=$n-2;[int]$at=4*($v -shr 2)+$rows16[$v -band 3];$one.Add(@{Op='vadd-w';d=$at;s=$at;t=27})}
                [FoldKernels]::Packet($k,$one)
            }
        }
        for([int]$n=0;$n -lt 5 -and !$On;$n++){
            [Collections.Generic.List[hashtable]]$one=[Collections.Generic.List[hashtable]]::new()
            if($n -eq 0){$one.Add(@{Op='vload';d=26;s=1;Offset=0})}
            if($n -eq 2){$one.Add(@{Op='vshuffe-h';d=24;s=26;t=26})}
            while($one.Count -lt 4 -and $sum -lt 16){$one.Add(@{Op='vor';d=$sum;s=27;t=27});$sum++}
            [FoldKernels]::Packet($k,$one)
        }
        # The first pair without what an earlier one would leave, all others, and what the last one leaves.
        $k.Steps.Add(@{Op='loop0-r';s=4;Label="$($Name)_pairs"})
        [FoldKernels]::Emit($k,$body,0,18,$true)
        $k.Label('pairs');[FoldKernels]::Emit($k,$body,0,18,$false);$k.Op('endloop0')
        for([int]$n=0;$n -lt 5;$n++){
            [Collections.Generic.List[hashtable]]$one=[Collections.Generic.List[hashtable]]::new()
            foreach($step in $body[$n]){if($step.Late){$one.Add($step)}}
            if($one.Count){[FoldKernels]::Packet($k,$one)}
        }
        [int[]]$order=[int[]]@(0,2,1,3)
        # Three packets a row, seven rows' steps under way at most: S, N times 4, both halves of the product, half, x, the sum, and back.
        if($Into){
            [Collections.Generic.List[hashtable][]]$tail=[Collections.Generic.List[hashtable][]]::new(55);for([int]$n=0;$n -lt 55;$n++){$tail[$n]=[Collections.Generic.List[hashtable]]::new()};$k.I('addi',14,3,0);$k.I('addi',15,3,0);$k.Imm(8,2)
            for([int]$v=0;$v -lt 16;$v++){
                [int]$t=3*$v;[int]$from=4*($v -shr 2)+$order[$v -band 3];[int]$by=16+($v -band 1);[int]$p=18+($v -band 1)
                $tail[$t].Add(@{Op='vload';d=$by;s=16;Offset=128*$v-1024});$tail[$t+1].Add(@{Op='vasl-w';d=$from;s=$from;t=8})
                $tail[$t+3].Add(@{Op='vmpye-w-uh';d=$p;s=$from;t=$by});$tail[$t+4].Insert(0,@{Op='vmpyo-acc-w-h-rnd-sat-shift';d=$p;s=$from;t=$by});$tail[$t+5].Add(@{Op='vadd-w';d=$p;s=$p;t=28})
                $tail[$t+7].Add(@{Op='vload';d=20;s=14;Offset=0});$tail[$t+7].Add(@{Op='add';d=14;s=14;t=11});$tail[$t+8].Insert(0,@{Op='vasr-w-acc';d=20;s=$p;t=17});$tail[$t+9].Add(@{Op='vstore';t=20;s=15;Offset=0});$tail[$t+9].Add(@{Op='add';d=15;s=15;t=11})
            }
            for([int]$n=0;$n -lt 55;$n++){if($tail[$n].Count){[FoldKernels]::Packet($k,$tail[$n])}}
        } else {for([int]$v=0;$v -lt 16;$v++){
            [int]$from=4*($v -shr 2)+$order[$v -band 3]
            if($Apart){$k.Steps.Add(@{Op='add';d=8;s=8;t=11;Pack=1});$k.Store('vstore',$from,8,0)}else{$k.Store('vstore',$from,8,128*$v-1024)}
        }}
        if($Tiles){$k.R3('add',0,0,12);$k.R3('add',1,1,13);$k.R3('add',2,2,13);$k.I('addi',3,3,128);$k.I('addi',8,3,0)}else{$k.I('addi',0,0,512);if(!$Apart){$k.I('addi',8,8,2048)}};$k.Op('endloop1');$k.Leave()
        return $k.Steps.ToArray()
    }
    # A step into a packet of the loop. After packet 17 it belongs to the pair before: Late.
    static [void] Put([Collections.Generic.List[hashtable][]]$body,[int]$at,[hashtable]$step,[int]$first){
        if($at -ge 18){$at-=18;$step.Late=$true}
        if($first){$body[$at].Insert(0,$step)}else{$body[$at].Add($step)}
    }
    # The steps in one packet: multiplies first, then what goes anywhere, a load, a store, as the four slots want them.
    static [void] Packet([StepList]$k,[Collections.Generic.List[hashtable]]$steps){
        [Collections.Generic.List[hashtable]]$loads=[Collections.Generic.List[hashtable]]::new();[Collections.Generic.List[hashtable]]$all=[Collections.Generic.List[hashtable]]::new()
        foreach($step in $steps){[hashtable]$one=$step.Clone();$one.Remove('Late');if([string]$one.Op -ceq 'vload'){$loads.Insert(0,$one)}elseif([string]$one.Op -ceq 'vstore'){$loads.Add($one)}else{$all.Add($one)}}
        $all.AddRange($loads);if($all.Count -gt 4){throw 'More than four steps in a packet.'}
        for([int]$i=0;$i -lt $all.Count-1;$i++){$all[$i].Pack=1}
        foreach($one in $all){$k.Steps.Add($one)}
    }
    static [void] Emit([StepList]$k,[Collections.Generic.List[hashtable][]]$body,[int]$from,[int]$to,[bool]$alone){
        for([int]$n=$from;$n -lt $to;$n++){
            [Collections.Generic.List[hashtable]]$one=[Collections.Generic.List[hashtable]]::new()
            foreach($step in $body[$n]){if(!($alone -and $step.Late)){$one.Add($step)}}
            [FoldKernels]::Packet($k,$one)
        }
    }
}
# What comes between two passes of the matrix unit in a gated feed forward: SiLU of one product times the other. Needs StepList and Weave.
class GateKernels {
    # tanh(t / 2) in Q15 for t from 0 to 16: 64 parabolas of width 1/4, a + f (b + f c) with f from 0 to 1. Three tables of 128 bytes for vlut16.
    static [byte[]] SiluTable(){
        [byte[]]$made=[byte[]]::new(384)
        for([int]$n=0;$n -lt 64;$n++){
            [double]$a=[Math]::Tanh($n/8.0);[double]$m=[Math]::Tanh(($n+0.5)/8.0);[double]$b=[Math]::Tanh(($n+1.0)/8.0)
            [double]$bend=2.0*($a+$b-2.0*$m);[int]$at=4*$n;if($n -ge 32){$at=4*($n-32)+2}
            [int[]]$three=[int[]]@([Math]::Min(32767,[int][Math]::Round(32768.0*$a)),[int][Math]::Round(32768.0*($b-$a-$bend)),[int][Math]::Round(32768.0*$bend))
            for([int]$q=0;$q -lt 3;$q++){$made[128*$q+$at]=[byte]($three[$q] -band 255);$made[128*$q+$at+1]=[byte](($three[$q] -shr 8) -band 255)}
        }
        return $made
    }
    # 128 columns of a row: g at r12, u at r13, h to r9. v31 and v30 what g is multiplied by and its limit, v29 32,767, v26 to v28 the table, r{five} and the next the shifts. Returns the 32 lanes' largest |h|, if it is asked for.
    hidden static [int] SiluSet([Weave]$w,[int[]]$part4,[int]$five,[bool]$peak){
        [int[]]$n=[int[]]::new(4);[int[]]$size=[int[]]::new(4);[int[]]$high=[int[]]::new(4);[int[]]$low=[int[]]::new(4)
        for([int]$i=0;$i -lt 4;$i++){
            $n[$i]=$w.Load(12,128*$i);$size[$i]=$w.R3('vabs-w',$n[$i],0)
            [int]$t=$w.R3('vmin-w',$w.R3('vmpyo-w-h-rnd',$size[$i],31),30)
            $high[$i]=$w.By('vasl-w',$t,$five);$low[$i]=$w.By('vasl-w',$t,($five+1))
        }
        [int]$top=$w.R3('vshuffo-h',$high[1],$high[0]);[int]$piece=$w.R3('vshuffo-b',$w.R3('vshuffo-h',$high[3],$high[2]),$top)
        [int[]]$look=[int[]]::new(3)
        for([int]$q=0;$q -lt 3;$q++){
            $look[$q]=$w.New()
            for([int]$part=0;$part -lt 4;$part++){
                [string]$op='vlut16';[int[]]$reads=[int[]]@($piece);if($part){$op='vlut16-or';$reads=[int[]]@($look[$q],$piece)}
                $w.Add(@{Op=$op;d=$look[$q];s=$piece;v=(26+$q);x=$part4[$part]},$look[$q],$reads)
                [WeaveStep]$one=$w.Steps.get_Item($w.Steps.Count-1);$one.Pair=$true;$one.Pipes=2;$one.Kind=[WeaveKind]::Shift       # it takes the shift pipe too
            }
        }
        [int]$most=-1
        for([int]$q=0;$q -lt 2;$q++){
            [int]$f=$w.R3('vand',$w.R3('vshuffo-h',$low[2*$q+1],$low[2*$q]),29)
            [int]$rise=$w.R3('vadd-h',$look[1]+$q,$w.R3('vmpy-h-rnd-sat',$f,$look[2]+$q))
            [int]$reach=$w.R3('vadd-h-sat',$look[0]+$q,$w.R3('vmpy-h-rnd-sat',$f,$rise))
            for([int]$i=2*$q;$i -lt 2*$q+2;$i++){
                [int]$part=0
                # even halves are the first 32 columns', and that multiply gives half
                if($i -band 1){$part=$w.R3('vmpyo-w-h-rnd',$size[$i],$reach)}else{[int]$half=$w.R3('vmpye-w-uh',$size[$i],$reach);$part=$w.R3('vadd-w',$half,$half)}
                [int]$twice=$w.R3('vadd-w',$n[$i],$part);[int]$u=$w.Load(13,128*$i)
                [int]$h=$w.R3('vmpye-w-uh',$twice,$u);$w.More('vmpyo-acc-w-h-rnd-sat-shift',$h,$twice,$u)
                $w.Store($h,9,128*$i);if(!$peak){continue};[int]$a=$w.R3('vabs-w',$h,0);if($most -lt 0){$most=$a}else{$most=$w.R3('vmax-w',$most,$a)}
            }
        }
        return $most
    }
    # What SiluTimes works out for each row before it starts, for 16 rows at once, because a feed forward comes back to the same rows with new columns.
    # r0 = 16 floats, one for each row   r1 = a float that goes with all of them: together the value of 1 in g   r2 = 16 times 256 bytes at 128, and 128 bytes behind them
    static [hashtable[]] SiluScales([string]$Name){
        [StepList]$k=[StepList]::new($Name);$k.Enter();$k.I('addi',8,2,4096);$k.Imm(9,16);$k.Loop(0,9,'row');$k.Load('load',4,0,0);$k.R3('sfmpy',4,4,1)
        $k.I('lsr-i',5,4,23);$k.I('addi',5,5,-100);$k.Imm(6,8388607);$k.R3('and',4,4,6);$k.Imm(6,8388864);$k.R3('add',4,4,6);$k.I('lsr-i',4,4,9);$k.Imm(6,32767);$k.R3('min',4,4,6)
        $k.I('asl-i',4,4,16);$k.Imm(6,0);$k.R3('sub',7,6,5);$k.R3('max',7,7,6);$k.R3('max',5,5,6);$k.R2('vsplat',31,4);$k.R3('vasr-w',31,31,7);$k.Imm(6,1073741823);$k.R2('vsplat',30,6);$k.R3('vlsr-uw',30,30,5)
        $k.Store('vstore',31,2,0);$k.Store('vstore',30,2,128);$k.Store('store',5,8,0);$k.I('addi',6,5,7);$k.Store('store',6,8,4);$k.I('addi',0,0,4);$k.I('addi',2,2,256);$k.I('addi',8,8,8);$k.Op('endloop0');$k.Leave()
        return $k.Steps.ToArray()
    }
    # h = SiLU(g) u as SiluTimes, the same bytes, for 128 columns of 16 rows: a product's sums are taken up as soon as there are enough for a set.
    # r0 = the first row's g, 512 bytes, and its u behind it   r1 = bytes from row to row there   r2 = SiluScales'   r3 = h   r4 = bytes from row to row of h   r5 = SiluTable
    static [hashtable[]] SiluRows([string]$Name){
        [StepList]$k=[StepList]::new($Name);$k.Enter();$k.I('addi',12,0,0);$k.I('addi',13,0,512);$k.I('addi',9,3,0);$k.I('addi',16,1,0);$k.I('addi',17,4,0);$k.I('addi',18,2,0);$k.I('addi',19,2,4096)
        for([int]$q=0;$q -lt 3;$q++){$k.Load('vload',(26+$q),5,128*$q)};$k.Imm(6,32767);$k.R2('vsplat-h',29,6);[int[]]$part4=[int[]]@(0,1,3,4);for([int]$q=0;$q -lt 4;$q++){$k.Imm($part4[$q],$q)};$k.Imm(7,16);$k.Loop(0,7,'row');$k.Load('load-d',6,19,0)
        $k.Load('vload',31,18,0);$k.Load('vload',30,18,128)
        [Weave]$w=[Weave]::new();$null=[GateKernels]::SiluSet($w,$part4,6,$false);[int[]]$free=[int[]]::new(26);for([int]$i=0;$i -lt 26;$i++){$free[$i]=$i};$w.Into($k,$free)
        $k.R3('add',12,12,16);$k.R3('add',13,13,16);$k.R3('add',9,9,17);$k.I('addi',18,18,256);$k.I('addi',19,19,8);$k.Op('endloop0');$k.Leave()
        return $k.Steps.ToArray()
    }
    # h = SiLU(g) u,  one row, 128 columns at a time. g and u are whole numbers of up to 30 bits with a sign: the fold's N, each with one unit for all its columns.
    # With T = tanh(|g| / 2), SiLU(g) = (g + |g| T) / 2. Only T is rounded to 16 bits, never g, so small g come out as well as large ones.
    # r0 = g   r1 = u   r2 = record: 0 sets of 128 columns, 4 the value of 1 in g, float; 128 gets the 32 lanes' largest |h|; 256 SiluTable   r3 = h, int32: SiLU(g) u / 2^30 of their units
    static [hashtable[]] SiluTimes([string]$Name){
        [StepList]$k=[StepList]::new($Name)
        $k.Enter();$k.Load('load',15,2,0);$k.Load('load',4,2,4)
        # |g| 2^27 = |N| M 2^-15 2^p, M the mantissa in 15 bits. r5 = p - 1, 0 or more; what is missing below that comes off M.
        $k.I('lsr-i',5,4,23);$k.I('addi',5,5,-100);$k.Imm(6,8388607);$k.R3('and',4,4,6);$k.Imm(6,8388864);$k.R3('add',4,4,6);$k.I('lsr-i',4,4,9);$k.Imm(6,32767);$k.R3('min',4,4,6)
        $k.I('asl-i',4,4,16);$k.Imm(6,0);$k.R3('sub',7,6,5);$k.R3('max',7,7,6);$k.R3('max',5,5,6);$k.R2('vsplat',31,4);$k.R3('vasr-w',31,31,7)
        $k.Imm(6,1073741823);$k.R2('vsplat',30,6);$k.R3('vlsr-uw',30,30,5);$k.Imm(6,32767);$k.R2('vsplat-h',29,6);for([int]$q=0;$q -lt 3;$q++){$k.Load('vload',26+$q,2,256+128*$q)}
        $k.R3('vxor',25,25,25);$k.I('addi',6,5,7);$k.I('addi',12,0,0);$k.I('addi',13,1,0);$k.I('addi',9,3,0)
        [int[]]$part4=[int[]]@(0,1,3,4);for([int]$q=0;$q -lt 4;$q++){$k.Imm($part4[$q],$q)}                       # a lookup takes r0 to r7
        $k.Loop(0,15,'set')
        [Weave]$w=[Weave]::new();[int]$most=[GateKernels]::SiluSet($w,$part4,5,$true)
        $w.Add(@{Op='vmax-w';d=25;s=25;t=$most},-1,[int[]]@($most))
        [int[]]$free=[int[]]::new(25);for([int]$i=0;$i -lt 25;$i++){$free[$i]=$i}
        $w.Into($k,$free)
        $k.I('addi',12,12,512);$k.I('addi',13,13,512);$k.I('addi',9,9,512);$k.Op('endloop0')
        $k.Store('vstore',25,2,128);$k.Leave()
        return $k.Steps.ToArray()
    }
}
