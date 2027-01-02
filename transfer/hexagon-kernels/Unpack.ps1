# The scales of ternary weights into the weights: 2-bit codes and a byte of scale for each output and set of 128 inputs in, bytes out that the matrix unit takes as weight.sm.
# The unit can then add up all inputs of a row before its sums are read, where a scale for each 128 inputs asks for a reading every 128. Exact.
# Needs PSC's HexagonExecution faculty (StepList). README.md, "Scales inside the weights".
class UnpackKernels {
    # weight.sm takes 00 to 7F as 0 to 127 and 80 to FF as -1 to -128. For an odd m, 80 or m, and with 7F, 0 or FE, is therefore m, 0 or -m to the unit: one step for a number. So a scale is an odd number from 1 to 127.
    static [byte] Scale([int]$m){if($m -lt 1 -or $m -gt 127 -or !($m -band 1)){throw 'A scale is an odd number from 1 to 127.'};return [byte](128 -bor $m)}
    static [int] Number([byte]$b){if($b -gt 127){return 127-[int]$b};return [int]$b}
    # What a code (0, 1, 3 for 0, 1, -1) leaves of its scale: a vector for vlut32 by the lowest two bits of a byte, and one by the next two.
    static [byte[]] Table(){
        [byte[]]$made=[byte[]]::new(256);[byte[]]$left=[byte[]]@(0,0x7F,0,0xFE)
        for([int]$n=0;$n -lt 16;$n++){$made[2*$n]=$left[$n -band 3];$made[128+2*$n]=$left[$n -shr 2]}
        return $made
    }
    # A grain is 8 sets of 128 inputs for the same 32 outputs; grains lie one behind the other in all three.
    # r0 = codes, 1,024 bytes a set, in the unit's order of weight.c   r1 = scales, 32 bytes a set, four sets a vector: byte 4 o + (set % 4), as Scale makes them   r2 = Table
    # r3 = weights, 4,096 bytes a set: vector v of a set holds inputs 4 v to 4 v + 3, a word for each output   r5 = grains.   All at 128. The 128 bytes behind the scales are read and not used.
    # A pipelined loop: each packet stores a vector and has a look-up, and what is made is used two packets later at the earliest.
    # $Pair: a step of 32 inputs, 1,024 bytes, every 2,048 bytes, for passes of 64 outputs: two tiles' steps by turns, each tile by a call of its own, the second's r3 1,024 bytes further.
    static [hashtable[]] Unpack([string]$Name){return [UnpackKernels]::Unpack($Name,$false)}
    static [hashtable[]] Unpack([string]$Name,[bool]$Pair){
        # with $Pair eight addresses, one for each vector of a step
        [int[]]$to=[int[]]@(3,7,8,9,10,11,12,13);[StepList]$k=[StepList]::new($Name);$k.Enter();if($Pair){$k.Imm(4,2048);$k.Steps.Add(@{Op='set-by';s=4});for([int]$n=1;$n -lt 8;$n++){$k.I('addi',$to[$n],3,128*$n)}}
        $k.Load('vload',31,2,0);$k.Load('vload',29,2,128);$k.Imm(4,0x0F0F0F0F);$k.R2('vsplat',30,4);$k.Imm(4,4);$k.Imm(6,0);$k.I('asl-i',5,5,1);$k.I('addi',5,5,-1)
        # Packets of four sets: 8 vectors of codes a set, four packets each. Four scales' vectors: v20 to v23.
        [Collections.Generic.List[hashtable][]]$body=[Collections.Generic.List[hashtable][]]::new(128);for([int]$n=0;$n -lt 128;$n++){$body[$n]=[Collections.Generic.List[hashtable]]::new()}
        for([int]$p=0;$p -lt 32;$p++){
            [int]$at=4*$p;[int]$by=20+($p -shr 3)
            [UnpackKernels]::Put($body,$at,@{Op='vload-post';d=0;s=0;i=1})
            [UnpackKernels]::Put($body,$at+2,@{Op='vand';d=1;s=0;t=30});[UnpackKernels]::Put($body,$at+3,@{Op='vlsr-uw';d=2;s=0;t=4});[UnpackKernels]::Put($body,$at+5,@{Op='vand';d=3;s=2;t=30})
            for([int]$q=0;$q -lt 4;$q++){
                [int]$from=1;if($q -gt 1){$from=3};[int]$table=31-2*($q -band 1)
                [UnpackKernels]::Put($body,$at+5+$q,@{Op='vlut32';d=(4+$q);s=$from;v=$table;x=6})
                [UnpackKernels]::Put($body,$at+7+$q,@{Op='vand';d=(8+$q);s=(4+$q);t=$by})
                [hashtable]$store=@{Op='vstore-post';t=(8+$q);s=3;i=1};if($Pair){$store=@{Op='vstore-by';t=(8+$q);s=$to[($at+$q) -band 7]}};[UnpackKernels]::Put($body,$at+9+$q,$store)
            }
        }
        # The first four sets' scales.
        $k.Steps.Add(@{Op='vload-post';d=24;s=1;i=1});[UnpackKernels]::Halves($k);[UnpackKernels]::First($k)
        [UnpackKernels]::Emit($k,$body,$true);$k.Steps.Add(@{Op='loop0-r';s=5;Label="$($Name)_four"});$k.Label('four');[UnpackKernels]::First($k);[UnpackKernels]::Emit($k,$body,$false);$k.Op('endloop0')
        for([int]$n=0;$n -lt 13;$n++){[UnpackKernels]::Packet($k,$body[$n],2)}
        $k.Leave();return $k.Steps.ToArray()
    }
    hidden static [void] Halves([StepList]$k){$k.Steps.Add(@{Op='vshuffe-b';d=25;s=24;t=24;Pack=1});$k.Steps.Add(@{Op='vshuffo-b';d=26;s=24;t=24})}
    hidden static [void] First([StepList]$k){$k.Steps.Add(@{Op='vshuffe-h';d=20;s=25;t=25;Pack=1});$k.Steps.Add(@{Op='vshuffo-h';d=22;s=25;t=25;Pack=1});$k.Steps.Add(@{Op='vshuffe-h';d=21;s=26;t=26})}
    hidden static [void] Put([Collections.Generic.List[hashtable][]]$body,[int]$at,[hashtable]$step){if($at -ge 128){$at-=128;$step.Late=$true};$body[$at].Add($step)}
    # A packet's steps: all of them, 1 without what belongs to the four sets before, or 2 only that.
    hidden static [void] Packet([StepList]$k,[Collections.Generic.List[hashtable]]$steps,[int]$which){
        [Collections.Generic.List[hashtable]]$all=[Collections.Generic.List[hashtable]]::new();[Collections.Generic.List[hashtable]]$memory=[Collections.Generic.List[hashtable]]::new()
        foreach($step in $steps){
            [bool]$late=$step.ContainsKey('Late');if(($which -eq 1 -and $late) -or ($which -eq 2 -and !$late)){continue};[hashtable]$one=$step.Clone();$one.Remove('Late')
            if([string]$one.Op -ceq 'vload-post'){$memory.Insert(0,$one)}elseif([string]$one.Op -ceq 'vstore-post' -or [string]$one.Op -ceq 'vstore-by'){$memory.Add($one)}else{$all.Add($one)}
        }
        $all.AddRange($memory);if($all.Count -gt 4){throw 'More than four steps in a packet.'};for([int]$i=0;$i -lt $all.Count-1;$i++){$all[$i].Pack=1};foreach($one in $all){$k.Steps.Add($one)}
    }
    # The four sets, with two packets in between that make the last one's scales and the next four's.
    hidden static [void] Emit([StepList]$k,[Collections.Generic.List[hashtable][]]$body,[bool]$first){
        [int]$which=0;if($first){$which=1}
        for([int]$n=0;$n -lt 128;$n++){
            [UnpackKernels]::Packet($k,$body[$n],$which)
            if($n -eq 23){$k.Steps.Add(@{Op='vshuffo-h';d=23;s=26;t=26;Pack=1});$k.Steps.Add(@{Op='vload-post';d=24;s=1;i=1})}
            if($n -eq 55){[UnpackKernels]::Halves($k)}
        }
    }
}
