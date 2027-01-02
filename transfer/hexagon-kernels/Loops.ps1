# Loops whose turns overlap: a new turn begins every few packets, while the ones before it are still under way. Needs PSC's HexagonExecution faculty (StepList, Weave).
# Weave fills the packets of one turn and then waits for its last results; where a turn is a long chain of steps, most of its packets stay half empty. Here the steps of one turn are written down with Weave,
# and LoopWeave finds for each the packet, by the same rules (four steps and four pipes, two pipes of products, one shift or look-up, one access to memory, a result ready one packet later, or two for a
# product, a shift or a look-up), so that the same step of the next turn comes $Every packets behind it.
class LoopWeave {
    [Weave]$Turn=[Weave]::new()
    [Collections.Generic.List[int]]$Streams=[Collections.Generic.List[int]]::new()                                        # address registers, and how far each goes in a turn
    [Collections.Generic.List[int]]$Steps=[Collections.Generic.List[int]]::new()
    [Collections.Generic.List[int[]]]$Starts=[Collections.Generic.List[int[]]]::new()
    [int]$Every;[int]$Copies;[int]$Long;static [int] $Earlier=1048576
    hidden [int[]]$At;hidden [int[]]$Bump;hidden [int[]]$Room;hidden [bool]$Given
    # The packet of every step, by somebody who knows better: a turn every $every packets. Then the rules are theirs to keep, and addresses go on by themselves.
    [void] Fixed([int]$every_,[int[]]$at_){
        [int]$low=$at_[0];for([int]$i=0;$i -lt $at_.Length;$i++){$low=[Math]::Min($low,$at_[$i])};$this.Every=$every_;$this.Given=$true;$this.Bump=[int[]]::new(0);$this.At=[int[]]::new($at_.Length);$this.Long=0
        for([int]$i=0;$i -lt $at_.Length;$i++){$this.At[$i]=$at_[$i]-$low;$this.Long=[Math]::Max($this.Long,$this.At[$i]+1)}
    }
    # An address register that goes $by bytes further every turn. Offsets in the turn's loads and stores are as if it stood still in it.
    [void] Stream([int]$register,[int]$by){$this.Streams.Add($register);$this.Steps.Add($by)}
    # Value $v as the turn before left it. For the first turn it comes from memory, r{$at} + $offset.
    [int] Before([int]$v,[int]$at_,[int]$offset){$this.Starts.Add([int[]]@($v,$at_,$offset));return $v+[LoopWeave]::Earlier}
    hidden static [int] Over([int]$a,[int]$b){return [int][Math]::Ceiling([double]$a/$b)}
    hidden [int] Reads([WeaveStep]$w){if($w.Step.ContainsKey('s') -and $w.Kind -eq [WeaveKind]::Memory){return [int]$w.Step['s']};return -1}
    # How long step $b has to wait behind step $a of the same turn, or -1: a value, a value that is changed in place, or one place in memory.
    hidden [int] Wait([WeaveStep]$a,[WeaveStep]$b){
        [int]$wait=-1
        if($a.Writes -ge 100){for([int]$j=0;$j -lt $b.Reads.Length;$j++){if($b.Reads[$j] -ge 100 -and $b.Reads[$j] -lt [LoopWeave]::Earlier -and ($b.Reads[$j] -band -2) -eq $a.Writes){$wait=1;if($b.Writes -ne $a.Writes -and ($b.Kind -eq [WeaveKind]::Multiply -or $b.Kind -eq [WeaveKind]::Shift)){$wait=2}}}}
        return $wait
    }
    # The same when $b reads what the turn before's $a left: then it may also stand so many packets ahead.
    hidden [int] Late([WeaveStep]$a,[WeaveStep]$b){
        [int]$wait=-1;if($a.Writes -ge 100){for([int]$j=0;$j -lt $b.Reads.Length;$j++){if($b.Reads[$j] -ge [LoopWeave]::Earlier -and (($b.Reads[$j]-[LoopWeave]::Earlier) -band -2) -eq $a.Writes){$wait=1;if($b.Kind -eq [WeaveKind]::Multiply -or $b.Kind -eq [WeaveKind]::Shift){$wait=2}}}}
        return $wait
    }
    # Gives every step its packet. False if it doesn't go in so many packets.
    hidden [bool] Place([int]$every){
        [int]$n=$this.Turn.Steps.Count;$this.Every=$every;$this.At=[int[]]::new($n);[int[]]$have=[int[]]::new($every);[int[]]$pipes=[int[]]::new($every);[int[]]$products=[int[]]::new($every);[int[]]$shift=[int[]]::new($every);[int[]]$memory=[int[]]::new($every)
        # from the last step to the first, each as late as what needs it allows, so that values live short
        for([int]$i=$n-1;$i -ge 0;$i--){
            [WeaveStep]$w=$this.Turn.Steps.get_Item($i);[int]$last=[int]::MaxValue
            for([int]$e=$i+1;$e -lt $n;$e++){
                [WeaveStep]$next=$this.Turn.Steps.get_Item($e);[int]$wait=$this.Wait($w,$next);if($wait -ge 0){$last=[Math]::Min($last,$this.At[$e]-$wait)};$wait=$this.Late($w,$next);if($wait -ge 0){$last=[Math]::Min($last,$this.At[$e]+$every-$wait)}
            }
            if($last -eq [int]::MaxValue){$last=$every-1};[int]$to=$this.Slot($w,$last,$last-$every+1,$have,$pipes,$products,$shift,$memory);if($to -eq [int]::MinValue){return $false}
            $this.At[$i]=$to;[int]$p=(($to%$every)+$every)%$every;$have[$p]++;$pipes[$p]+=$w.Pipes;if($w.Kind -eq [WeaveKind]::Memory){$memory[$p]++}elseif($w.Kind -eq [WeaveKind]::Shift){$shift[$p]++}elseif($w.Kind -eq [WeaveKind]::Multiply){$products[$p]+=$w.Pipes}
        }
        [int]$low=$this.At[0];for([int]$i=0;$i -lt $n;$i++){$low=[Math]::Min($low,$this.At[$i])};$low-=(($low%$every)+$every)%$every;$this.Long=0
        for([int]$i=0;$i -lt $n;$i++){$this.At[$i]-=$low;$this.Long=[Math]::Max($this.Long,$this.At[$i]+1)}
        # the address registers go on where a packet has room and all their offsets reach
        $this.Bump=[int[]]::new($this.Streams.Count)
        for([int]$s=0;$s -lt $this.Streams.Count;$s++){
            [bool]$found=$false
            for([int]$b=0;$b -lt $this.Long -and !$found;$b++){
                if($have[$b%$every] -ge 4){continue};[bool]$fits=$true
                for([int]$i=0;$i -lt $n -and $fits;$i++){[WeaveStep]$w=$this.Turn.Steps.get_Item($i);if($this.Reads($w) -eq $this.Streams.get_Item($s)){[int]$offset=$this.Offset($w,$this.At[$i],$s,$b);$fits=$offset -ge -1024 -and $offset -le 896}}
                if($fits){$found=$true;$this.Bump[$s]=$b;$have[$b%$every]++}
            }
            if(!$found){return $false}
        }
        return $true
    }
    hidden [int] Offset([WeaveStep]$w,[int]$at_,[int]$stream,[int]$bump_){return [int]$w.Step['Offset']-$this.Steps.get_Item($stream)*[LoopWeave]::Over($at_-$bump_,$this.Every)}
    hidden [int] Slot([WeaveStep]$w,[int]$from,[int]$to,[int[]]$have,[int[]]$pipes,[int[]]$products,[int[]]$shift,[int[]]$memory){
        for([int]$t=$from;$t -ge $to;$t--){
            [int]$p=(($t%$this.Every)+$this.Every)%$this.Every;if($have[$p] -ge 4 -or $pipes[$p]+$w.Pipes -gt 4){continue}
            if($w.Kind -eq [WeaveKind]::Memory -and $memory[$p]){continue};if($w.Kind -eq [WeaveKind]::Shift -and $shift[$p]){continue};if($w.Kind -eq [WeaveKind]::Multiply -and $products[$p]+$w.Pipes -gt 2){continue}
            return $t
        }
        return [int]::MinValue
    }
    # Registers from the free ones for every value of $copies turns in a row, which then repeat. A value may take a register in the packet that reads it for the last time.
    hidden [bool] Registers([int]$copies_,[int[]]$free){
        [int]$size=$this.Turn.Next+2;[int]$round=$copies_*$this.Every;[int[]]$first=[int[]]::new($size);[int[]]$last=[int[]]::new($size);[bool[]]$wide=[bool[]]::new($size);for([int]$v=0;$v -lt $size;$v++){$first[$v]=-1}
        for([int]$i=0;$i -lt $this.Turn.Steps.Count;$i++){
            [WeaveStep]$w=$this.Turn.Steps.get_Item($i);[int]$t=$this.At[$i]
            for([int]$j=0;$j -lt $w.Reads.Length;$j++){[int]$v=$w.Reads[$j];[int]$to=$t;if($v -ge [LoopWeave]::Earlier){$v-=[LoopWeave]::Earlier;$to+=$this.Every};if($v -ge 100){$v=$v -band -2;$last[$v]=[Math]::Max($last[$v],$to)}}
            if($w.Writes -ge 100){if($first[$w.Writes] -lt 0){$first[$w.Writes]=$t};$first[$w.Writes]=[Math]::Min($first[$w.Writes],$t);$wide[$w.Writes]=$wide[$w.Writes] -or $w.Pair}
        }
        $this.Copies=$copies_;$this.Room=[int[]]::new($size*$copies_);[bool[]]$taken=[bool[]]::new(33*$round);[bool[]]$open=[bool[]]::new(33);for([int]$i=0;$i -lt $free.Length;$i++){$open[$free[$i]]=$true}
        # pairs first, then the longest lives
        for([int]$pass=0;$pass -lt 2;$pass++){for([int]$long_=$round;$long_ -gt 0;$long_--){for([int]$v=100;$v -lt $size;$v++){
            if($first[$v] -lt 0 -or $wide[$v] -ne ($pass -eq 0)){continue};[int]$lives=$last[$v]-$first[$v];if($lives -gt $round){return $false};if($lives -ne $long_){continue}
            for([int]$c=0;$c -lt $copies_;$c++){
                [int]$found=-1
                for([int]$r=0;$r -lt 32 -and $found -lt 0;$r++){
                    if(!$open[$r] -or ($wide[$v] -and (($r -band 1) -or !$open[$r+1]))){continue};[bool]$fits=$true
                    for([int]$t=1;$t -le $lives -and $fits;$t++){[int]$p=($first[$v]+$c*$this.Every+$t)%$round;$fits=!$taken[$r*$round+$p] -and !($wide[$v] -and $taken[($r+1)*$round+$p])}
                    if($fits){$found=$r}
                }
                if($found -lt 0){return $false};$this.Room[$size*$c+$v]=$found
                for([int]$t=1;$t -le $lives;$t++){[int]$p=($first[$v]+$c*$this.Every+$t)%$round;$taken[$found*$round+$p]=$true;if($wide[$v]){$taken[($found+1)*$round+$p]=$true}}
            }
        }}}
        return $true
    }
    # Writes the loop to k: r{times} turns, a multiple of $of, which is a power of two, and more than are under way at once. r{times} is lost. Register values of a turn from the free ones.
    [void] Into([StepList]$k,[int]$times,[int]$of,[int[]]$free,[string]$label){
        [int]$n=$this.Turn.Steps.Count;[int]$sum=0;[int]$shifts=0;[int]$products=0;[int]$memory=0;[int]$pipes=0
        for([int]$i=0;$i -lt $n;$i++){[WeaveStep]$w=$this.Turn.Steps.get_Item($i);$sum++;$pipes+=$w.Pipes;if($w.Kind -eq [WeaveKind]::Shift){$shifts++}elseif($w.Kind -eq [WeaveKind]::Multiply){$products+=$w.Pipes}elseif($w.Kind -eq [WeaveKind]::Memory){$memory++}}
        [int]$least=[Math]::Max([Math]::Max($shifts,$memory),[Math]::Max([LoopWeave]::Over($products,2),[LoopWeave]::Over($sum+$this.Streams.Count,4)));$least=[Math]::Max($least,[LoopWeave]::Over($pipes,4));[bool]$done=$false;if($this.Given){$done=$this.Registers(1,$free);$least=0}
        for([int]$every_=$least;$every_ -lt 4*$least -and !$done;$every_++){if($this.Place($every_)){for([int]$c=1;$c -le $of -and $c -le 4 -and !$done;$c*=2){$done=$this.Registers($c,$free)}}}
        if(!$done){throw 'No order of the turns fits the registers.'}
        # what is under way when the loop begins: as many turns as overlap, less one, and so many more that the rest is a multiple of the copies
        [int]$ahead=[LoopWeave]::Over($this.Long,$this.Every)-1;$ahead+=(($this.Copies-$ahead%$this.Copies)%$this.Copies);if($ahead -ge $of){throw 'More turns overlap than there are.'}
        for([int]$t=0;$t -lt $ahead*$this.Every;$t++){$this.Begin($k,$t);$this.Packet($k,$t,0,$ahead)};$this.Begin($k,$ahead*$this.Every)
        $k.I('addi',$times,$times,0-$ahead);[int]$places=[Numerics.BitOperations]::Log2([uint32]$this.Copies);if($places){$k.I('lsr-i',$times,$times,$places)}
        $k.Loop(0,$times,$label);for([int]$t=0;$t -lt $this.Copies*$this.Every;$t++){$this.Packet($k,$ahead*$this.Every+$t,0,1000000)};$k.Op('endloop0')
        # and what is under way when no new turn begins
        [int]$from=$ahead+$this.Copies;for([int]$t=0;$t -lt $this.Long-$this.Every;$t++){$this.Packet($k,$from*$this.Every+$t,0,$from)}
    }
    # What the turn before the first would have left, when its register is free for it.
    hidden [void] Begin([StepList]$k,[int]$t){
        foreach($one in $this.Starts){
            [int]$made=-1;for([int]$i=0;$i -lt $this.Turn.Steps.Count;$i++){if($this.Turn.Steps.get_Item($i).Writes -eq $one[0]){$made=$this.At[$i]}}
            if($t -eq [Math]::Max(0,$made+1-$this.Every)){$k.Load('vload',$this.Room[($this.Turn.Next+2)*($this.Copies-1)+$one[0]],$one[1],$one[2])}
        }
    }
    # Packet $t of the whole run, of the turns from $low to $high - 1. The address registers go on to the end, because the offsets of the last turns count on it.
    hidden [void] Packet([StepList]$k,[int]$t,[int]$low,[int]$high){
        [Collections.Generic.List[hashtable]]$loads=[Collections.Generic.List[hashtable]]::new();[Collections.Generic.List[hashtable]]$all=[Collections.Generic.List[hashtable]]::new();[int]$size=$this.Turn.Next+2
        for([int]$i=0;$i -lt $this.Turn.Steps.Count;$i++){
            [int]$away=$t-$this.At[$i];if($away -lt 0 -or $away%$this.Every){continue};[int]$turn_=[int]($away/$this.Every);if($turn_ -lt $low -or $turn_ -ge $high){continue}
            [WeaveStep]$w=$this.Turn.Steps.get_Item($i);[hashtable]$one=$w.Step.Clone();[int]$copy=$turn_%$this.Copies;[int]$old=($turn_+$this.Copies-1)%$this.Copies;[string[]]$fields=[string[]]@('d','s','t','v')
            for([int]$j=0;$j -lt 4;$j++){[string]$field=$fields[$j];if(!$one.ContainsKey($field) -or ($field -ceq 's' -and $w.Kind -eq [WeaveKind]::Memory)){continue};[int]$v=[int]$one[$field];[int]$c=$copy;if($v -ge [LoopWeave]::Earlier){$v-=[LoopWeave]::Earlier;$c=$old};if($v -ge 100){$one[$field]=$this.Room[$size*$c+($v -band -2)]+($v -band 1)}}
            if($w.Kind -eq [WeaveKind]::Memory){for([int]$s=0;$s -lt $this.Streams.Count;$s++){if($this.Streams.get_Item($s) -eq $this.Reads($w)){$one['Offset']=$this.Offset($w,$this.At[$i],$s,$this.Bump[$s])}};if(([string]$one.Op).StartsWith('vload')){$loads.Insert(0,$one)}else{$loads.Add($one)}}
            elseif($w.Kind -eq [WeaveKind]::Multiply){$all.Insert(0,$one)}else{$all.Add($one)}
        }
        for([int]$s=0;$s -lt $this.Streams.Count;$s++){[int]$away=$t-$this.Bump[$s];if($away -lt 0 -or $away%$this.Every){continue};[int]$turn_=[int]($away/$this.Every);if($turn_ -ge $low){$all.Add(@{Op='addi';d=$this.Streams.get_Item($s);s=$this.Streams.get_Item($s);i=$this.Steps.get_Item($s)})}}
        $all.AddRange($loads);for([int]$i=0;$i -lt $all.Count-1;$i++){$all.get_Item($i)['Pack']=1};foreach($one in $all){$k.Steps.Add($one)}
    }
}
