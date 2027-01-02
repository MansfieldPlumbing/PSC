# The Walsh-Hadamard transform of 1,024 numbers in 16 bits, from int32 to the matrix unit's codes, without a load or a store between its ten stages: 1,024 halves are 16 vectors, and words would be 32.
# HeadKernels::RowThrough keeps 32 bits and gives the same bytes whatever the numbers are. Here each number is rounded once, before the first stage, and almost never again. Needs Rows.ps1.
class ShortKernels {
    # Which of 128 numbers stands at byte $at of 128 codes. Putting them in order costs a pass through the one pipe for that, and the matrix that takes the codes can have its inputs in the same order for nothing.
    static [int] Column([int]$at){return 32*($at -band 1)+64*($at -shr 6)+(($at -shr 1) -band 31)}
    static [void] Jump([StepList]$k,[string]$to){$k.R3('eq',0,0,0);$k.Steps.Add(@{Op='jump-p';u=0;Label="$($k.Name)_$to"})}
    static [void] JumpMore([StepList]$k,[int]$a,[int]$b,[string]$to){$k.Steps.Add(@{Op='gt';d=0;s=$a;t=$b});$k.Steps.Add(@{Op='jump-p';u=0;Label="$($k.Name)_$to"})}
    # Two vectors folded to one value each, by turns because each waits for itself: the largest lane of v{a} and, by $op, of v{b}, as RowKernels::Fold. v{t}, v{t+1} and r7 are lost
    static [void] Folds([StepList]$k,[string]$opA,[int]$a,[string]$opB,[int]$b,[int]$t,[int]$lane){
        for([int]$n=64;$n -ge $lane;$n=$n -shr 1){if($n -ge 8){$k.Imm(7,$n)};foreach($one in @($a,$t),@($b,($t+1))){if($n -lt 8){$k.Steps.Add(@{Op='valign-imm';d=$one[1];s=$one[0];t=$one[0];i=$n})}else{$k.Align($one[1],$one[0],$one[0],7)}};$k.R3($opA,$a,$a,$t);$k.R3($opB,$b,$b,($t+1))}
    }
    # For a largest sum of 128 n up to 128 n + 127, n from 32: m = 127 x 32,764 / (128 (n + 1)), rounded down, and 1 / m as a float. 256 times 8 bytes
    static [byte[]] Table(){
        [byte[]]$made=[byte[]]::new(2048);for([int]$n=32;$n -lt 256;$n++){[int]$m=[int][Math]::Floor(127.0*32764.0/(128.0*($n+1)));[BitConverter]::GetBytes($m).CopyTo($made,8*$n);[BitConverter]::GetBytes([float](1.0/$m)).CopyTo($made,8*$n+4)};return $made
    }
    # All ten stages on the row at r16, each number r6 places to the right first, out to r20, and the largest to r22: 32,767 or more where a sum has left 16 bits. $Safe halves at every stage, so that none can, and else
    # only the eighth does. A sum that left stays at the end of the range up to there, because of a + b and a - b one is at least as large as either; before the eighth that is looked at, and after it the same holds again.
    static [void] Stages([StepList]$k,[bool]$Safe){
        [string]$all=$Safe ? 'vavg-h-rnd' : 'vadd-h-sat';[string]$less=$Safe ? 'vnavg-h' : 'vsub-h-sat'
        $k.Imm(1,-2);$k.I('addi',10,16,1024);$k.Imm(4,3072);$k.R3('add',11,16,4);$k.I('addi',12,20,1024);$k.R3('vxor',31,31,31);if(!$Safe){$k.R3('vxor',30,30,30)}
        [Weave]$w=[Weave]::WithLanes();[int[]]$x=[int[]]::new(16);[int[]]$free=[int[]]::new(($Safe ? 31 : 30));for([int]$i=0;$i -lt $free.Length;$i++){$free[$i]=$i}
        for([int]$p=0;$p -lt 8;$p++){
            # two vectors of words in one of halves, by turns: lane 2 i + h is number 32 h + i. The first stage is between two such vectors, and after each of six turns another bit of the lane's number is.
            [int[]]$y=[int[]]::new(2);for([int]$q=0;$q -lt 2;$q++){
                [int[]]$two=[int[]]::new(2);for([int]$h=0;$h -lt 2;$h++){[int]$n=4*$p+2*$q+$h;[int]$base=10;[int]$at=128*$n-1024;if($n -ge 16){$base=11;$at=128*$n-3072};$two[$h]=$w.Load($base,$at)}
                $y[$q]=$w.New();$w.Add(@{Op='vasr-h-ww-rnd-sat';d=$y[$q];s=$two[1];v=$two[0];x=6},$y[$q],[int[]]@($two[1],$two[0]))
            }
            [int]$low=$y[0];[int]$high=$y[1]
            for([int]$n=0;$n -lt 7;$n++){
                [int]$a=$low;[int]$b=$high;if($n){$a=$w.New();$b=$a+1;$w.Add(@{Op='vshuff';d=$a;s=$high;t=$low;r=1},$a,[int[]]@($high,$low))}
                $low=$w.R3($all,$a,$b);$high=$w.R3($less,$a,$b)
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
        # the largest in r22, and 32,768 there if one left 16 bits before the eighth stage
        $k.I('addi',12,20,2048);if(!$Safe){$k.R3('vshuffe-h',0,30,31);$k.R3('vshuffo-h',1,30,31);$k.R3('vmax-h',31,0,1)};[RowKernels]::Fold($k,'vmax-h',31,0,($Safe ? 2 : 4));$k.Imm(4,65535);$k.Imm(7,0)
        $k.Store('vstore',31,12,0);$k.Load('load',22,12,0);if(!$Safe){$k.I('lsr-i',5,22,16);$k.I('addi',5,5,-32766);$k.R3('max',5,5,7);$k.I('asl-i',5,5,15)};$k.R3('and',22,22,4);if(!$Safe){$k.R3('max',22,22,5)}
    }
    # r26 = how many places the largest of all x has to go to the right for 16 bits, below 0 if it may go to the left
    static [void] Places([StepList]$k,[string]$at){
        $k.I('addi',10,16,0);$k.R3('vxor',0,0,0);$k.Imm(5,8);$k.Loop(0,5,$at);for([int]$q=0;$q -lt 4;$q++){$k.Load('vload',1,10,128*$q);$k.R2('vabs-w',1,1);$k.R3('vmax-w',0,0,1)};$k.I('addi',10,10,512);$k.Op('endloop0')
        [RowKernels]::Fold($k,'vmax-w',0,1,4);$k.Store('vstore',0,20,0);$k.Load('load',4,20,0);$k.R2('conv-w2sf',4,4);$k.I('lsr-i',4,4,23);$k.I('addi',26,4,-141)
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
        # m = 127 * 32,768 / largest, and a code is worth 32,768 / m sums, a sum 1 / 32 of x and all its places to the right; r21 is those as a float's exponent. The table has both, unless the largest is small
        $k.R3('add',21,21,27);$k.I('asl-i',21,21,23);$k.Imm(4,4096);[ShortKernels]::JumpMore($k,4,22,'few');$k.I('lsr-i',4,22,7);$k.I('asl-i',4,4,3);$k.R3('add',4,4,23);$k.Load('load-d',4,4,0)
        # one step nearer: m goes up by m times what 127 x 32,764 - m largest is of 2^22, and 1 / m with it
        $k.R3('mpyi',6,4,22);$k.Imm(7,4161028);$k.R3('sub',6,7,6);$k.R3('mpyi',6,6,4);$k.I('asr-i',6,6,22);$k.R3('add',4,4,6);$k.R2('vsplat-h',31,4);$k.R2('conv-w2sf',6,4);$k.R3('sfmpy',6,6,5);$k.Float(7,2);$k.R3('sfsub',6,7,6);$k.R3('sfmpy',5,5,6);$k.Label('steps')
        $k.R3('sfmpy',6,5,21);$k.R3('sfmpy',6,6,17);$k.Store('store',6,18,0)
        $free=[int[]]::new(31);for([int]$i=0;$i -lt 31;$i++){$free[$i]=$i}
        $k.I('addi',12,20,1024);$w=[Weave]::WithLanes();for([int]$n=0;$n -lt 8;$n++){$w.Store($w.R3('vshuffe-b',$w.R3('vmpy-h-rnd-sat',$w.Load(12,(256*$n-896)),31),$w.R3('vmpy-h-rnd-sat',$w.Load(12,(256*$n-1024)),31)),19,(128*$n))};$w.Into($k,$free)
        $k.Leave()
        $k.Label('few');$k.Imm(4,128);$k.R3('max',22,22,4);[RowKernels]::ToByte($k,23,26,22,5,4);$k.R2('vsplat-h',31,23);$k.R2('conv-w2sf',6,23);[RowKernels]::Root($k,5,6,4);$k.R3('sfmpy',5,5,5);$k.Float(4,1);[ShortKernels]::Jump($k,'steps')
        # a half at every stage is fine if the largest sum is a large part of what all numbers together could make. If it isn't, the row was just a little too large before.
        $k.Label('safe');[ShortKernels]::Places($k,'all');$k.Imm(4,0);[ShortKernels]::JumpMore($k,4,26,'little');$k.I('addi',6,26,0);[ShortKernels]::Stages($k,$true);$k.Imm(4,2047);[ShortKernels]::JumpMore($k,22,4,'agrees');$k.I('addi',21,21,1);[ShortKernels]::Jump($k,'again');$k.Label('agrees');$k.I('addi',21,26,147);[ShortKernels]::Jump($k,'found')
        $k.Label('small');[ShortKernels]::Places($k,'few_all');[ShortKernels]::Jump($k,'little')
        # The step to halves goes 0 to 15 places to the right. A row that needs more goes by the rest where it stands, and one that is small goes to the left; r27 is by how much to the right.
        foreach($one in @('large','vasr-w'),@('little','vasl-w')){
            $k.Label($one[0]);if($one[0] -eq 'little'){$k.Imm(4,0);$k.Imm(5,-15);$k.R3('max',5,26,5);$k.R3('min',5,5,4);$k.R3('add',27,27,5);$k.R3('sub',21,21,5);$k.R3('max',21,21,4);$k.R3('sub',5,4,5)}else{$k.R3('add',27,27,5);$k.Imm(21,15)}
            $k.I('addi',10,16,0);$k.Imm(6,32);$k.Loop(0,6,"$($one[0])_on");$k.Load('vload',0,10,0);$k.R3($one[1],0,0,5);$k.Store('vstore',0,10,0);$k.I('addi',10,10,128);$k.Op('endloop0');[ShortKernels]::Jump($k,'ready')
        }
        return $k.Steps.ToArray()
    }
}
