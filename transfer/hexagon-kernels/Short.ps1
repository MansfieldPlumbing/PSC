# The Walsh-Hadamard transform of 1,024 numbers in 16 bits, from int32 to the matrix unit's codes, without a load or a store between its ten stages: 1,024 halves are 16 vectors, and words would be 32.
# HeadKernels::RowThrough keeps 32 bits and gives the same bytes whatever the numbers are. Here each number is rounded once, before the first stage, and almost never again. Needs Rows.ps1.
class ShortKernels {
    # Which of 128 numbers stands at byte $at of 128 codes. Putting them in order costs a pass through the one pipe for that, and the matrix that takes the codes can have its inputs in the same order for nothing.
    static [int] Column([int]$at){return 64*($at -band 1)+32*(($at -shr 1) -band 1)+($at -shr 2)}
    static [void] Jump([StepList]$k,[string]$to){$k.R3('eq',0,0,0);$k.Steps.Add(@{Op='jump-p';u=0;Label="$($k.Name)_$to"})}
    static [void] JumpMore([StepList]$k,[int]$a,[int]$b,[string]$to){$k.Steps.Add(@{Op='gt';d=0;s=$a;t=$b});$k.Steps.Add(@{Op='jump-p';u=0;Label="$($k.Name)_$to"})}
    # All ten stages on the row at r16, each number r6 places to the right first, out to r20, and the largest to r22: 32,767 or more where a sum has left 16 bits. $Safe halves at every stage, so that none can, and else
    # only the eighth does. A sum that left stays at the end of the range up to there, because of a + b and a - b one is at least as large as either; before the eighth that is looked at, and after it the same holds again.
    static [void] Stages([StepList]$k,[bool]$Safe){
        [string]$all=$Safe ? 'vavg-h-rnd' : 'vadd-h-sat';[string]$less=$Safe ? 'vnavg-h' : 'vsub-h-sat'
        $k.Imm(1,-2);$k.I('addi',10,16,1024);$k.Imm(4,3072);$k.R3('add',11,16,4);$k.I('addi',12,20,1024);$k.R3('vxor',31,31,31);if(!$Safe){$k.R3('vxor',30,30,30)}
        [Weave]$w=[Weave]::new();[int[]]$x=[int[]]::new(16)
        for([int]$p=0;$p -lt 8;$p++){
            # two vectors of words in one of halves, by turns: lane 2 i + h is number 32 h + i. Turned seven times, a bit a stage, the lanes stand as before.
            [int[]]$y=[int[]]::new(2);for([int]$q=0;$q -lt 2;$q++){
                [int[]]$two=[int[]]::new(2);for([int]$h=0;$h -lt 2;$h++){[int]$n=4*$p+2*$q+$h;[int]$base=10;[int]$at=128*$n-1024;if($n -ge 16){$base=11;$at=128*$n-3072};$two[$h]=$w.Load($base,$at)}
                $y[$q]=$w.New();$w.Add(@{Op='vasr-h-ww-rnd-sat';d=$y[$q];s=$two[1];v=$two[0];x=6},$y[$q],[int[]]@($two[1],$two[0]))
            }
            [int]$low=$y[0];[int]$high=$y[1]
            for([int]$n=0;$n -lt 7;$n++){
                [int]$pair=$w.New();$w.Add(@{Op='vshuff';d=$pair;s=$high;t=$low;r=1},$pair,[int[]]@($high,$low));[WeaveStep]$one=$w.Steps.get_Item($w.Steps.Count-1);$one.Pair=$true;$one.Pipes=2;$one.Kind=[WeaveKind]::Shift
                $low=$w.R3($all,$pair,($pair+1));$high=$w.R3($less,$pair,($pair+1))
            }
            if(!$Safe){[int]$most=$w.R3('vmax-h',$w.R3('vabs-h-sat',$low,0),$w.R3('vabs-h-sat',$high,0));$w.Add(@{Op='vmax-h';d=30;s=30;t=$most},-1,[int[]]@($most))}
            $x[2*$p]=$low;$x[2*$p+1]=$high
        }
        for([int]$d=2;$d -lt 16;$d*=2){for([int]$n=0;$n -lt 16;$n++){if($n -band $d){continue};[int]$a=$x[$n];[int]$b=$x[$n+$d];$x[$n]=$w.R3(($d -eq 2 ? 'vavg-h-rnd' : $all),$a,$b);$x[$n+$d]=$w.R3(($d -eq 2 ? 'vnavg-h' : $less),$a,$b)}}
        for([int]$n=0;$n -lt 16;$n++){$w.Store($x[$n],12,(128*$n-1024));$x[$n]=$w.R3('vabs-h-sat',$x[$n],0)}
        for([int]$n=8;$n -gt 0;$n=$n -shr 1){for([int]$q=0;$q -lt $n;$q++){$x[$q]=$w.R3('vmax-h',$x[2*$q],$x[2*$q+1])}}
        $w.Add(@{Op='vmax-h';d=31;s=31;t=$x[0]},-1,[int[]]@($x[0]))
        [int[]]$free=[int[]]::new(($Safe ? 31 : 30));for([int]$i=0;$i -lt $free.Length;$i++){$free[$i]=$i};$w.Into($k,$free)
        # 32,767 in v30 is 1 over 32,766: that one 14 places up and twice itself is the end of the range again
        if(!$Safe){$k.Imm(4,32766);$k.R2('vsplat-h',0,4);$k.R3('vsub-h-sat',30,30,0);$k.R3('vxor',0,0,0);$k.R3('vmax-h',30,30,0);$k.Imm(4,14);$k.R3('vasl-h',30,30,4);$k.R3('vadd-h-sat',30,30,30);$k.R3('vmax-h',31,31,30)}
        [RowKernels]::Fold($k,'vmax-h',31,0,2);$k.Imm(4,2048);$k.R3('add',5,20,4);$k.Store('vstore',31,5,0);$k.Load('load',22,5,0);$k.Imm(4,65535);$k.R3('and',22,22,4)
    }
    # b = H x / 32 in codes of -127 to 127, with a step that takes the row's largest to 127.
    # r0 = x, 1,024 int32 below 2^30, which may be changed   r1 = what 1 in x is worth, float   r2 = where the value of a code goes, float   r3 = b, 1,024 bytes   r4 = 2,176 bytes of scratch
    # How large the sums get isn't known before, only about: the largest of x, and six times what noise of x's mean size would give. By that x goes to the right, so that the sums stay just inside 16 bits. Rounding x costs a
    # sum about 5 in its last places, where a step is a hundred or more. What still leaves 16 bits, a row whose numbers agree with one of the sums, is done again with a half at every stage.
    static [hashtable[]] RowShort([string]$Name){
        [StepList]$k=[StepList]::new($Name);$k.Enter();for([int]$n=0;$n -lt 5;$n++){$k.I('addi',16+$n,$n,0)}
        # the largest in v0, and the sum of sizes over 32 in v31
        $k.I('addi',10,16,512);$k.R3('vxor',0,0,0);$k.R3('vxor',31,31,31);$k.Imm(6,5);$k.Imm(5,4);$k.Loop(0,5,'peak');[Weave]$w=[Weave]::new();[int[]]$m=[int[]]::new(8)
        for([int]$q=0;$q -lt 8;$q++){$m[$q]=$w.R3('vabs-w',$w.Load(10,128*$q-512),0);$w.Add(@{Op='vasr-w-acc';d=31;s=$m[$q];t=6},-1,[int[]]@($m[$q]))};for([int]$n=4;$n -gt 0;$n=$n -shr 1){for([int]$q=0;$q -lt $n;$q++){$m[$q]=$w.R3('vmax-w',$m[2*$q],$m[2*$q+1])}}
        $w.Add(@{Op='vmax-w';d=0;s=0;t=$m[0]},-1,[int[]]@($m[0]));[int[]]$free=[int[]]::new(30);for([int]$i=0;$i -lt 30;$i++){$free[$i]=$i+1};$w.Into($k,$free);$k.Imm(4,1024);$k.R3('add',10,10,4);$k.Op('endloop0')
        $k.R3('vasr-w',31,31,6);[RowKernels]::Fold($k,'vmax-w',0,1,4);[RowKernels]::Fold($k,'vadd-w',31,1,4);$k.Store('vstore',0,20,0);$k.Store('vstore',31,20,128);$k.Load('load',4,20,0);$k.Load('load',5,20,128)
        # r5 is the mean size, less what its two shifts cut off. Noise of that size gives sums of 32 times as much, half of it after the eighth stage. r26 = how far x has to go for 16 bits, r21 = how far for its sums
        $k.R2('conv-w2sf',4,4);$k.R2('conv-w2sf',5,5);$k.Float(6,100);$k.R3('sfmpy',5,5,6);$k.R3('sfadd',5,4,5);$k.I('lsr-i',4,4,23);$k.I('lsr-i',5,5,23);$k.I('addi',26,4,-141);$k.I('addi',21,5,-141);$k.Imm(27,0)
        # with few bits x goes in as it is, and a step still is at least 8 in the last places; below that it goes to the left first
        $k.Imm(4,-4);[ShortKernels]::JumpMore($k,4,21,'little');$k.Imm(4,0);$k.R3('max',21,21,4)
        $k.Label('again');$k.I('addi',5,21,-15);$k.Imm(4,0);[ShortKernels]::JumpMore($k,5,4,'large');$k.Label('ready');$k.I('addi',6,21,0);[ShortKernels]::Stages($k,$false)
        $k.Imm(4,32767);[ShortKernels]::JumpMore($k,4,22,'fits');[ShortKernels]::Jump($k,'safe')
        $k.Label('fits');$k.I('addi',21,21,138);$k.Label('found')
        # m = 127 * 32,768 / largest, and a code is worth 32,768 / m sums, a sum 1 / 32 of x and all its places to the right; r21 is those as a float's exponent
        $k.Imm(4,128);$k.R3('max',22,22,4);[RowKernels]::ToByte($k,23,26,22,5,4);$k.R2('conv-w2sf',5,23);[RowKernels]::Root($k,6,5,4);$k.R3('sfmpy',6,6,6);$k.R3('add',4,21,27);$k.I('asl-i',4,4,23);$k.R3('sfmpy',6,6,4);$k.R3('sfmpy',6,6,17);$k.Store('store',6,18,0)
        $free=[int[]]::new(31);for([int]$i=0;$i -lt 31;$i++){$free[$i]=$i}
        $k.R2('vsplat-h',31,23);$k.I('addi',12,20,1024);$w=[Weave]::new();for([int]$n=0;$n -lt 8;$n++){$w.Store($w.R3('vshuffe-b',$w.R3('vmpy-h-rnd-sat',$w.Load(12,(256*$n-896)),31),$w.R3('vmpy-h-rnd-sat',$w.Load(12,(256*$n-1024)),31)),19,(128*$n))};$w.Into($k,$free)
        $k.Leave()
        # a half at every stage is fine if the largest sum is a large part of what all numbers together could make. If it isn't, the row was just a little too large before.
        $k.Label('safe');$k.Imm(4,0);[ShortKernels]::JumpMore($k,4,26,'little');$k.I('addi',6,26,0);[ShortKernels]::Stages($k,$true);$k.Imm(4,2047);[ShortKernels]::JumpMore($k,22,4,'agrees');$k.I('addi',21,21,1);[ShortKernels]::Jump($k,'again');$k.Label('agrees');$k.I('addi',21,26,147);[ShortKernels]::Jump($k,'found')
        # The step to halves goes 0 to 15 places to the right. A row that needs more goes by the rest where it stands, and one that is small goes to the left; r27 is by how much to the right.
        foreach($one in @('large','vasr-w'),@('little','vasl-w')){
            $k.Label($one[0]);if($one[0] -eq 'little'){$k.Imm(4,0);$k.Imm(5,-15);$k.R3('max',5,26,5);$k.R3('add',27,27,5);$k.R3('sub',21,21,5);$k.R3('max',21,21,4);$k.Imm(26,0);$k.R3('sub',5,4,5)}else{$k.R3('add',27,27,5);$k.Imm(21,15);$k.R3('sub',26,26,5)}
            $k.I('addi',10,16,0);$k.Imm(6,32);$k.Loop(0,6,"$($one[0])_on");$k.Load('vload',0,10,0);$k.R3($one[1],0,0,5);$k.Store('vstore',0,10,0);$k.I('addi',10,10,128);$k.Op('endloop0');[ShortKernels]::Jump($k,'ready')
        }
        return $k.Steps.ToArray()
    }
}
