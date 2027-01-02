# The Walsh-Hadamard transform of 1,024 numbers in 16 bits, from int32 to the matrix unit's codes, without a load or a store between its ten stages: 1,024 halves are 16 vectors, and words would be 32.
# HeadKernels::RowThrough keeps 32 bits and gives the same bytes whatever the numbers are. Here each number is rounded once, before the first stage, and almost never again. Needs Rows.ps1.
class ShortKernels {
    # Which of 128 numbers stands at byte $at of 128 codes. Putting them in order costs a pass through the one pipe for that, and the matrix that takes the codes can have its inputs in the same order for nothing.
    static [int] Column([int]$at){return 32*($at -band 1)+64*($at -shr 6)+(($at -shr 1) -band 31)}
    static [void] Jump([StepList]$k,[string]$to){$k.R3('eq',0,0,0);$k.Steps.Add(@{Op='jump-p';u=0;Label="$($k.Name)_$to"})}
    static [void] JumpMore([StepList]$k,[int]$a,[int]$b,[string]$to){$k.Steps.Add(@{Op='gt';d=0;s=$a;t=$b});$k.Steps.Add(@{Op='jump-p';u=0;Label="$($k.Name)_$to"})}
    # Two vectors folded to one value each, by turns because each waits for itself: the largest lane of v{a} and, by $op, of v{b}, as RowKernels::Fold. v{t}, v{t+1} and r7 are lost
    static [void] Folds([StepList]$k,[string]$opA,[int]$a,[string]$opB,[int]$b,[int]$t,[int]$lane){
        for([int]$n=64;$n -ge $lane;$n=$n -shr 1){if($n -ge 8){$k.Imm(7,$n)};foreach($one in [int[][]]@([int[]]@($a,$t),[int[]]@($b,($t+1)))){if($n -lt 8){$k.Steps.Add(@{Op='valign-imm';d=$one[1];s=$one[0];t=$one[0];i=$n})}else{$k.Align($one[1],$one[0],$one[0],7)}};$k.R3($opA,$a,$a,$t);$k.R3($opB,$b,$b,($t+1))}
    }
    # For a largest sum of 128 n up to 128 n + 127, n from 32: m = 127 x 32,764 / (128 (n + 1)), rounded down, and 1 / m as a float. 256 times 8 bytes
    static [byte[]] Table(){
        [byte[]]$made=[byte[]]::new(2048);for([int]$n=32;$n -lt 256;$n++){[int]$m=[int][Math]::Floor(127.0*32764.0/(128.0*($n+1)));[BitConverter]::GetBytes($m).CopyTo($made,8*$n);[BitConverter]::GetBytes([float](1.0/$m)).CopyTo($made,8*$n+4)};return $made
    }
    # All ten stages on the row at r16, each number r6 places to the right first, out to r20, and the largest to r22: 32,767 or more where a sum has left 16 bits. $Safe halves at every stage, so that none can, and else
    # only the eighth does. A sum that left stays at the end of the range up to there, because of a + b and a - b one is at least as large as either; before the eighth that is looked at, and after it the same holds again.
    static [void] Stages([StepList]$k,[bool]$Safe){
        $k.R3('vxor',31,31,31);if(!$Safe){$k.R3('vxor',30,30,30)};[ShortKernels]::Turn($k,$Safe,$false,$false);[ShortKernels]::Ends($k,$Safe,$false)
    }
    # The stages alone: the largest at the end goes into v31, and into v30 before the eighth. $Norm multiplies x by its gains at r17 on the way, adds up the squares of 1/8 of x, which goes r2 places to the right for that,
    # in v28 and v29 and keeps its largest in v27; v26 is 4,096 in every half. $Far takes the upper half of x for the squares, and the products r15 places to the right first.
    static [void] Turn([StepList]$k,[bool]$Safe,[bool]$Norm,[bool]$Far){
        [string]$all=$Safe ? 'vavg-h-rnd' : 'vadd-h-sat';[string]$less=$Safe ? 'vnavg-h' : 'vsub-h-sat'
        $k.Imm(1,-2);$k.I('addi',10,16,1024);$k.Imm(4,3072);$k.R3('add',11,16,4);$k.I('addi',12,20,1024);if($Norm){$k.I('addi',13,17,1024)}
        [Weave]$w=[Weave]::WithLanes();$w.Longest=!$Norm;[int[]]$x=[int[]]::new(16);[int[]]$free=[int[]]::new(($Norm ? 26 : $Safe ? 31 : 30));for([int]$i=0;$i -lt $free.Length;$i++){$free[$i]=$i}
        for([int]$p=0;$p -lt 8;$p++){
            # two vectors of words in one of halves, by turns: lane 2 i + h is number 32 h + i. The first stage is between two such vectors, still in words unless it halves, and after each of six turns another bit of the lane's number is.
            [int[]]$all4=[int[]]::new(4);for([int]$n=0;$n -lt 4;$n++){[int]$base=10;[int]$at=512*$p+128*$n-1024;if($p -gt 3){$base=11;$at-=2048};$all4[$n]=$w.Load($base,$at)}
            if($Norm){for([int]$q=0;$q -lt 2;$q++){
                [int]$size=$w.New();if($Far){$size=$w.R3('vshuffo-h',$all4[2*$q+1],$all4[2*$q])}else{$w.Add(@{Op='vasr-h-ww-rnd-sat';d=$size;s=$all4[2*$q+1];v=$all4[2*$q];x=2},$size,[int[]]@($all4[2*$q+1],$all4[2*$q]))}
                [int]$small=$w.R3('vmpy-h-rnd-sat',$size,26);$size=$w.R3('vabs-h-sat',$size,0);$w.Add(@{Op='vmax-h';d=27;s=27;t=$size},-1,[int[]]@($size));$w.Add(@{Op='vmpy-acc-ww-h-h';d=28;s=$small;t=$small},-1,[int[]]@($small))
                [int]$gain=$w.Load(13,(256*$p+128*$q-1024));$all4[2*$q]=$w.R3('vmpyo-w-h-rnd',$all4[2*$q],$w.R3('vshuffe-h',$gain,$gain));$all4[2*$q+1]=$w.R3('vmpyo-w-h-rnd',$all4[2*$q+1],$gain)
                if($Far){$all4[2*$q]=$w.By('vasr-w',$all4[2*$q],15);$all4[2*$q+1]=$w.By('vasr-w',$all4[2*$q+1],15)}
            }}
            if(!$Safe){for([int]$h=0;$h -lt 2;$h++){[int]$a=$all4[$h];[int]$b=$all4[2+$h];$all4[$h]=$w.R3('vadd-w',$a,$b);$all4[2+$h]=$w.R3('vsub-w',$a,$b)}}
            [int[]]$y=[int[]]::new(2);for([int]$q=0;$q -lt 2;$q++){$y[$q]=$w.New();$w.Add(@{Op='vasr-h-ww-rnd-sat';d=$y[$q];s=$all4[2*$q+1];v=$all4[2*$q];x=6},$y[$q],[int[]]@($all4[2*$q+1],$all4[2*$q]))}
            [int]$low=$y[0];[int]$high=$y[1]
            for([int]$n=($Safe ? 0 : 1);$n -lt 7;$n++){
                [int]$a=$low;[int]$b=$high;if($n){$a=$w.New();$b=$a+1;$w.Add(@{Op='vshuff';d=$a;s=$high;t=$low;r=1},$a,[int[]]@($high,$low))}
                # with a norm the fifth stage halves too, so that x's products keep a place more; like the eighth it is looked at first
                [bool]$halve=$Norm -and $n -eq 4;if($halve){[int]$most=$w.R3('vmax-h',$w.R3('vabs-h-sat',$a,0),$w.R3('vabs-h-sat',$b,0));$w.Add(@{Op='vmax-h';d=30;s=30;t=$most},-1,[int[]]@($most))}
                $low=$w.R3(($halve ? 'vavg-h-rnd' : $all),$a,$b);$high=$w.R3(($halve ? 'vnavg-h' : $less),$a,$b)
            }
            if(!$Safe){[int]$most=$w.R3('vmax-h',$w.R3('vabs-h-sat',$low,0),$w.R3('vabs-h-sat',$high,0));$w.Add(@{Op='vmax-h';d=30;s=30;t=$most},-1,[int[]]@($most))}
            $w.Store($low,12,(256*$p-1024));$w.Store($high,12,(256*$p-896))
        }
        # the vectors wait in the scratch, so that the eight groups can overlap; then the last three stages, which go from vector to vector
        $w.Into($k,$free);$w=[Weave]::WithLanes();for([int]$n=0;$n -lt 16;$n++){$x[$n]=$w.Load(12,(128*$n-1024))}
        for([int]$d=2;$d -lt 16;$d*=2){for([int]$n=0;$n -lt 16;$n++){if($n -band $d){continue};[int]$a=$x[$n];[int]$b=$x[$n+$d];$x[$n]=$w.R3(($d -eq 2 ? 'vavg-h-rnd' : $all),$a,$b);$x[$n+$d]=$w.R3(($d -eq 2 ? 'vnavg-h' : $less),$a,$b)}}
        for([int]$n=0;$n -lt 16;$n++){$w.Store($x[$n],12,(128*$n-1024));$x[$n]=$w.R3('vabs-h-sat',$x[$n],0)}
        for([int]$n=8;$n -gt 0;$n=$n -shr 1){for([int]$q=0;$q -lt $n;$q++){$x[$q]=$w.R3('vmax-h',$x[2*$q],$x[2*$q+1])}}
        $w.Add(@{Op='vmax-h';d=31;s=31;t=$x[0]},-1,[int[]]@($x[0]))
        $w.Into($k,$free)
    }
    # The largest at the end in r22, and 32,768 there if one left 16 bits before the eighth stage. The largest up to there in r3. $Norm: also the sum of the squares over 128 in r14, and x's largest in r15
    static [void] Ends([StepList]$k,[bool]$Safe,[bool]$Norm){
        $k.I('addi',12,20,2048);$k.Imm(7,0);if(!$Safe){$k.R3('vshuffe-h',0,30,31);$k.R3('vshuffo-h',1,30,31);$k.R3('vmax-h',31,0,1)}
        if($Norm){
            $k.Imm(4,3);$k.R3('vasr-w',28,28,4);$k.R3('vasr-w',29,29,4);$k.R3('vadd-w',28,28,29);$k.R3('vshuffe-h',2,27,27);$k.R3('vshuffo-h',3,27,27);$k.R3('vmax-h',27,2,3);$k.Imm(7,64);$k.Align(2,28,28,7);$k.R3('vadd-w',28,28,2);$k.Imm(4,4);$k.R3('vasr-w',28,28,4)
            # the first turn of the sum is made, so it goes a turn ahead of the two others
            for([int]$n=64;$n -ge 4;$n=$n -shr 1){
                [int]$on=$n -shr 1;foreach($one in [int[][]]@([int[]]@(0,31,$n),[int[]]@(1,27,$n),[int[]]@(2,28,$on))){if($one[2] -ge 8){$k.Imm(($one[2] -eq $n ? 7 : 5),$one[2]);$k.Align($one[0],$one[1],$one[1],($one[2] -eq $n ? 7 : 5))}elseif($one[2] -eq 4){$k.Steps.Add(@{Op='valign-imm';d=$one[0];s=$one[1];t=$one[1];i=4})}}
                $k.R3('vmax-h',31,31,0);$k.R3('vmax-h',27,27,1);if($on -ge 4){$k.R3('vadd-w',28,28,2)}
            }
            $k.Store('vstore',28,12,128);$k.Store('vstore',27,12,256);$k.Load('load',14,12,128);$k.Load('load',15,12,256)
        }else{[RowKernels]::Fold($k,'vmax-h',31,0,($Safe ? 2 : 4))}
        $k.Imm(4,65535);$k.Imm(7,0);$k.Store('vstore',31,12,0);$k.Load('load',22,12,0);if(!$Safe){$k.I('lsr-i',3,22,16);$k.I('addi',5,3,-32766);$k.R3('max',5,5,7);$k.I('asl-i',5,5,15)};$k.R3('and',22,22,4);if(!$Safe){$k.R3('max',22,22,5)}
        if($Norm){$k.R3('and',15,15,4)}
    }
    # r26 = how many places the largest of all x, $Sets times 128, has to go to the right for 16 bits, below 0 if it may go to the left
    static [void] Places([StepList]$k,[string]$at,[int]$Sets){
        $k.I('addi',10,16,0);$k.R3('vxor',0,0,0);$k.Imm(5,$Sets);$k.Loop(0,5,$at);for([int]$q=0;$q -lt 4;$q++){$k.Load('vload',1,10,128*$q);$k.R2('vabs-w',1,1);$k.R3('vmax-w',0,0,1)};$k.I('addi',10,10,512);$k.Op('endloop0')
        [RowKernels]::Fold($k,'vmax-w',0,1,4);$k.Store('vstore',0,20,0);$k.Load('load',4,20,0);$k.R2('conv-w2sf',4,4);$k.I('lsr-i',4,4,23);$k.I('addi',26,4,-141)
    }
    # v31 = m in every half and r5 = 1 / m, for the largest r22 and the table at r23. Few is its part for a small largest and stands behind the kernel's end.
    hidden static [void] Step([StepList]$k){
        # m = 127 * 32,768 / largest, and a code is worth 32,768 / m sums, a sum 1 / 32 of x and all its places to the right; r21 is those as a float's exponent. The table has both, unless the largest is small
        $k.Imm(4,4096);[ShortKernels]::JumpMore($k,4,22,'few');$k.I('lsr-i',4,22,7);$k.I('asl-i',4,4,3);$k.R3('add',4,4,23);$k.Load('load-d',4,4,0)
        # one step nearer: m goes up by m times what 127 x 32,764 - m largest is of 2^22, and 1 / m with it
        $k.R3('mpyi',6,4,22);$k.Imm(7,4161028);$k.R3('sub',6,7,6);$k.R3('mpyi',6,6,4);$k.I('asr-i',6,6,22);$k.R3('add',4,4,6);$k.R2('vsplat-h',31,4);$k.R2('conv-w2sf',6,4);$k.R3('sfmpy',6,6,5);$k.Float(7,2);$k.R3('sfsub',6,7,6);$k.R3('sfmpy',5,5,6);$k.Label('steps')
    }
    hidden static [void] Few([StepList]$k){
        $k.Label('few');$k.Imm(4,128);$k.R3('max',22,22,4);[RowKernels]::ToByte($k,23,26,22,5,4);$k.R2('vsplat-h',31,23);$k.R2('conv-w2sf',6,23);[RowKernels]::Root($k,5,6,4);$k.R3('sfmpy',5,5,5);$k.Float(4,1);[ShortKernels]::Jump($k,'steps')
    }
    # 128 bytes of codes at r19 from each two vectors of halves behind r12, eight times
    hidden static [void] Codes([StepList]$k){
        [int[]]$free=[int[]]::new(31);for([int]$i=0;$i -lt 31;$i++){$free[$i]=$i}
        [Weave]$w=[Weave]::WithLanes();for([int]$n=0;$n -lt 8;$n++){$w.Store($w.R3('vshuffe-b',$w.R3('vmpy-h-rnd-sat',$w.Load(12,(256*$n-896)),31),$w.R3('vmpy-h-rnd-sat',$w.Load(12,(256*$n-1024)),31)),19,(128*$n))};$w.Into($k,$free)
    }
    # b = H x / 32 in codes of -127 to 127, with a step that takes the row's largest to 127.
    # r0 = x, 1,024 int32 below 2^30, which may be changed   r1 = what 1 in x is worth, float   r2 = where the value of a code goes, float   r3 = b, 1,024 bytes   r4 = 2,176 bytes of scratch   r5 = Table
    # How large the sums get isn't known before, only about: the largest of a quarter of x, and six times what noise of its mean size would give. By that x goes to the right, so that the sums stay just inside 16 bits. Rounding x costs a
    # sum about 5 in its last places, where a step is a hundred or more. What still leaves 16 bits goes one place further, and a row whose numbers agree with one of the sums is
    # done with a half at every stage.
    static [hashtable[]] RowShort([string]$Name){
        [StepList]$k=[StepList]::new($Name);$k.Enter();for([int]$n=0;$n -lt 5;$n++){$k.I('addi',16+$n,$n,0)};$k.I('addi',23,5,0)
        # the largest in v0, and the sum of sizes over 8 in v31, of eight vectors that stand in all parts of the row: a guess is enough here, since a sum that leaves 16 bits is seen
        $k.I('addi',10,16,1024);$k.Imm(4,3072);$k.R3('add',11,16,4);$k.R3('vxor',31,31,31);$k.Imm(6,3);[Weave]$w=[Weave]::WithLanes();[int[]]$m=[int[]]::new(8);[int[]]$some=[int[]]@(0,5,10,15,18,23,24,29)
        for([int]$q=0;$q -lt 8;$q++){[int]$n=$some[$q];[int]$base=10;[int]$at=128*$n-1024;if($n -gt 15){$base=11;$at=128*$n-3072};$m[$q]=$w.R3('vabs-w',$w.Load($base,$at),0);$w.Add(@{Op='vasr-w-acc';d=31;s=$m[$q];t=6},-1,[int[]]@($m[$q]))}
        for([int]$n=4;$n -gt 0;$n=$n -shr 1){for([int]$q=0;$q -lt $n;$q++){$m[$q]=$w.R3('vmax-w',$m[2*$q],$m[2*$q+1])}}
        $w.Add(@{Op='vor';d=0;s=$m[0];t=$m[0]},-1,[int[]]@($m[0]));[int[]]$free=[int[]]::new(30);for([int]$i=0;$i -lt 30;$i++){$free[$i]=$i+1};$w.Into($k,$free)
        $k.Imm(6,5);$k.R3('vasr-w',31,31,6);[ShortKernels]::Folds($k,'vmax-w',0,'vadd-w',31,1,4);$k.Store('vstore',0,20,0);$k.Store('vstore',31,20,128);$k.Load('load',4,20,0);$k.Load('load',5,20,128)
        # r5 is the mean size, less what its two shifts cut off. Noise of that size gives sums of 32 times as much, half of it after the eighth stage. r21 = how far x has to go to the right for its sums
        $k.R2('conv-w2sf',4,4);$k.R2('conv-w2sf',5,5);$k.Float(6,100);$k.R3('sfmpy',5,5,6);$k.R3('sfadd',5,4,5);$k.I('lsr-i',5,5,23);$k.I('addi',21,5,-141);$k.Imm(27,0);$k.Imm(26,0)
        # with few bits x goes in as it is, and a step still is at least 8 in the last places; below that it goes to the left first
        $k.Imm(4,-4);[ShortKernels]::JumpMore($k,4,21,'small');$k.Imm(4,0);$k.R3('max',21,21,4)
        $k.Label('again');$k.I('addi',5,21,-15);$k.Imm(4,0);[ShortKernels]::JumpMore($k,5,4,'large');$k.Label('ready');$k.I('addi',6,21,0);[ShortKernels]::Stages($k,$false)
        $k.Imm(4,32767);[ShortKernels]::JumpMore($k,4,22,'fits')
        # one place more is nearly always enough; r26 is 0 the first time
        $k.Imm(4,0);$k.Steps.Add(@{Op='eq';d=0;s=26;t=4});$k.I('addi',26,26,1);$k.I('addi',21,21,1);$k.Steps.Add(@{Op='jump-p';u=0;Label="$($k.Name)_again"});$k.I('addi',21,21,-1);[ShortKernels]::Jump($k,'safe')
        $k.Label('fits');$k.I('addi',21,21,138);$k.Label('found')
        $k.R3('add',21,21,27);$k.I('asl-i',21,21,23);[ShortKernels]::Step($k)
        $k.R3('sfmpy',6,5,21);$k.R3('sfmpy',6,6,17);$k.Store('store',6,18,0)
        $k.I('addi',12,20,1024);[ShortKernels]::Codes($k)
        $k.Leave()
        [ShortKernels]::Few($k)
        # a half at every stage is fine if the largest sum is a large part of what all numbers together could make. If it isn't, the row was just a little too large before.
        $k.Label('safe');[ShortKernels]::Places($k,'all',8);$k.Imm(4,0);[ShortKernels]::JumpMore($k,4,26,'little');$k.I('addi',6,26,0);[ShortKernels]::Stages($k,$true);$k.Imm(4,2047);[ShortKernels]::JumpMore($k,22,4,'agrees');$k.I('addi',21,21,1);[ShortKernels]::Jump($k,'again');$k.Label('agrees');$k.I('addi',21,26,147);[ShortKernels]::Jump($k,'found')
        $k.Label('small');[ShortKernels]::Places($k,'few_all',8);[ShortKernels]::Jump($k,'little')
        # The step to halves goes 0 to 15 places to the right. A row that needs more goes by the rest where it stands, and one that is small goes to the left; r27 is by how much to the right.
        foreach($one in [string[][]]@([string[]]@('large','vasr-w'),[string[]]@('little','vasl-w'))){
            $k.Label($one[0]);if($one[0] -eq 'little'){$k.Imm(4,0);$k.Imm(5,-15);$k.R3('max',5,26,5);$k.R3('min',5,5,4);$k.R3('add',27,27,5);$k.R3('sub',21,21,5);$k.R3('max',21,21,4);$k.R3('sub',5,4,5)}else{$k.R3('add',27,27,5);$k.Imm(21,15)}
            $k.I('addi',10,16,0);$k.Imm(6,32);$k.Loop(0,6,"$($one[0])_on");$k.Load('vload',0,10,0);$k.R3($one[1],0,0,5);$k.Store('vstore',0,10,0);$k.I('addi',10,10,128);$k.Op('endloop0');[ShortKernels]::Jump($k,'ready')
        }
        return $k.Steps.ToArray()
    }
    # A row of 5,120 for the matrix unit, each 1,024 turned on its own: b = H (x gains) / (32 RMS(x)) in codes, one step for all. Same sense as HeadKernels::RowThrough with a norm, in 16 bits from the first load on.
    # r0 = x, 5,120 int32 up to 2^30   r1 = gains, Q15 with the transform's signs, each 64 in the order of halves   r3 = 10,624 bytes of scratch   r4 = codes, 5,120 bytes, each 128 in the order of Column   r5 = Table   r6 = where the value of a code goes
    # r2 = record of floats: 0 the value of 1 in x, 4 what is added to the mean of squares, 8 the largest gain over 32, 12 a hundred times the gains' mean size over the largest; 16 and 20, whole
    # numbers, are 0 for the first of a few rows, and say how far this one went to the right: the next one's guess starts there, since large numbers stand in the same places of all rows.
    static [hashtable[]] RowNorm([string]$Name){
        [StepList]$k=[StepList]::new($Name);$k.Enter();foreach($one in [int[][]]@([int[]]@(16,0),[int[]]@(17,1),[int[]]@(18,2),[int[]]@(20,3),[int[]]@(19,4),[int[]]@(23,5),[int[]]@(24,6))){$k.I('addi',$one[0],$one[1],0)};$k.I('addi',27,0,0)
        # fifteen vectors from all parts of the row: their largest, and the sum of sizes over 16
        $k.R3('vxor',0,0,0);$k.R3('vxor',31,31,31);$k.I('addi',10,16,1024);$k.Imm(6,4);$k.Imm(8,4096);$k.Imm(5,5);$k.Loop(0,5,'some')
        [int[]]$some=[int[]]@(-5,1,6);for([int]$q=0;$q -lt 3;$q++){$k.Load('vload',(1+$q),10,(128*$some[$q]))};$k.R3('add',10,10,8);for([int]$q=0;$q -lt 3;$q++){$k.R2('vabs-w',(1+$q),(1+$q));$k.R3('vasr-w-acc',31,(1+$q),6)};$k.R3('vmax-w',1,1,2);$k.R3('vmax-w',0,0,3);$k.R3('vmax-w',0,0,1);$k.Op('endloop0')
        $k.Imm(6,5);$k.R3('vasr-w',31,31,6);[ShortKernels]::Folds($k,'vmax-w',0,'vadd-w',31,1,4);$k.Store('vstore',0,20,0);$k.Store('vstore',31,20,128);$k.Load('load',4,20,0);$k.Load('load',5,20,128)
        # r25 = how far x goes to the right to be squared, one place more than its largest has to or had to in the row before, since this looks at a part only; r21 = how far x times gains goes, and r9 the same as noise of its mean size would have it
        $k.R2('conv-w2sf',4,4);$k.R2('conv-w2sf',5,5);$k.Float(6,16.0/15.0);$k.Load('load',7,18,12);$k.R3('sfmpy',5,5,6);$k.R3('sfmpy',5,5,7);$k.I('lsr-i',4,4,23);$k.I('lsr-i',5,5,23);$k.I('addi',4,4,-141);$k.I('addi',9,5,-142);$k.Load('load',5,18,16);$k.Load('load',6,18,20)
        $k.Imm(7,0);$k.R3('max',25,4,5);$k.R3('add',21,9,6);$k.I('addi',25,25,1);$k.R3('max',25,25,7);$k.R3('max',21,21,7)
        $k.Label('again');$k.R3('vxor',31,31,31);$k.R3('vxor',30,30,30);$k.R3('vxor',27,27,27);$k.R3('vxor',28,28,28);$k.R3('vxor',29,29,29);$k.Imm(4,4096);$k.R2('vsplat-h',26,4);$k.I('addi',2,25,0);$k.I('addi',6,21,0);$k.Imm(4,15);$k.R3('max',5,21,25);[ShortKernels]::JumpMore($k,5,4,'far')
        foreach($far in [bool[]]@($false,$true)){
            [string]$tag=$far ? 'far' : 'near';if($far){$k.Label('far');$k.Imm(25,16);$k.Imm(7,1);$k.I('addi',15,21,-15);$k.R3('max',21,21,7);$k.R3('max',15,15,7);$k.R3('sub',6,21,15)}
            $k.Imm(5,5);$k.Loop(1,5,"$($tag)_block");[ShortKernels]::Turn($k,$false,$true,$far);$k.Imm(4,4096);$k.Imm(5,2048);$k.R3('add',16,16,4);$k.R3('add',17,17,5);$k.R3('add',20,20,5);$k.Op('endloop1')
            if(!$far){[ShortKernels]::Jump($k,'turned')}
        }
        $k.Label('turned');$k.I('addi',16,27,0);$k.Imm(4,-10240);$k.R3('add',17,17,4);$k.I('addi',20,20,-2048);[ShortKernels]::Ends($k,$false,$true);$k.Imm(4,-8192);$k.R3('add',20,20,4)
        $k.Imm(4,32767);[ShortKernels]::JumpMore($k,4,15,'holds');$k.Imm(4,15);[ShortKernels]::JumpMore($k,25,4,'holds');[ShortKernels]::Places($k,'largest',40);$k.I('addi',25,25,1);$k.R3('max',25,25,26);[ShortKernels]::Jump($k,'again')
        $k.Label('holds');$k.Imm(4,32767);[ShortKernels]::JumpMore($k,4,22,'fits');$k.I('addi',21,21,1);[ShortKernels]::Jump($k,'again')
        $k.Label('fits');$k.I('addi',16,24,0);$k.R2('conv-w2sf',4,15);$k.I('lsr-i',4,4,23);$k.I('addi',4,4,-141);$k.R3('add',4,4,25);$k.Imm(5,0);$k.R3('max',4,4,5);$k.Store('store',4,18,16)
        # one place less for the next row where that would have been enough
        $k.R3('sub',4,21,9);$k.R3('max',5,22,3);$k.I('addi',5,5,-10000);$k.I('asr-i',5,5,31);$k.R3('add',4,4,5);$k.Store('store',4,18,20);$k.I('asl-i',17,25,24);[ShortKernels]::Step($k)
        # the mean of squares: r14 has those of x / 2^(r25 + 3) over 128. Then the value of a code, 2^(17 + r21) / m sums
        $k.R2('conv-w2sf',6,14);$k.Load('load',7,18,0);$k.R3('sfmpy',6,6,7);$k.R3('sfmpy',6,6,7);$k.Float(8,8192.0/5120.0);$k.R3('add',4,17,8);$k.R3('sfmpy',6,6,4);$k.Load('load',8,18,4);$k.R3('sfadd',6,6,8);[RowKernels]::Root($k,8,6,4)
        $k.R3('sfmpy',5,5,8);$k.R3('sfmpy',5,5,7);$k.Load('load',7,18,8);$k.R3('sfmpy',5,5,7);$k.I('addi',4,21,144);$k.I('asl-i',4,4,23);$k.R3('sfmpy',5,5,4);$k.Store('store',5,16,0)
        $k.Imm(5,5);$k.Loop(1,5,'out');$k.I('addi',12,20,1024);[ShortKernels]::Codes($k);$k.Imm(4,2048);$k.R3('add',20,20,4);$k.I('addi',19,19,1024);$k.Op('endloop1');$k.Leave();[ShortKernels]::Few($k)
        return $k.Steps.ToArray()
    }
}
