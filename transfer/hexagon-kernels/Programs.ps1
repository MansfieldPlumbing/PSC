#requires -Version 7.4
# Many calls as one program: which call must wait for which, who runs what, and the code that goes through the lists on the chip.
#
# The matrix unit takes one thread, copies between VTCM and ordinary memory another, and vector kernels as many as the chip has vector contexts, four on V73. A plan is
# made ahead of time: each thread has a list of its own, and waits only where it needs what another thread makes. On the chip nothing is decided, and no lock is taken.
#
# Load Kernels.ps1 first, for StepList.

enum ProgramUnit { Matrix; Copy; Vector }

# Some bytes of one of the program's memories, which are numbered from 1.
class ProgramSpan {
    [int]$Memory; [long]$At; [long]$Bytes
    ProgramSpan([int]$memory,[long]$at,[long]$bytes){ if($memory -lt 1 -or $memory -gt 6 -or $at -lt 0 -or $bytes -lt 1){ throw [ArgumentOutOfRangeException]::new('memory') }; $this.Memory=$memory; $this.At=$at; $this.Bytes=$bytes }
}

# One call of a routine. Values holds up to six arguments, r0 up; Memories says for each which memory it is an offset into, or 0 for a plain number.
class ProgramCall {
    [ProgramUnit]$Unit; [long]$Routine; [int[]]$Memories; [long[]]$Values; [ProgramSpan[]]$Reads; [ProgramSpan[]]$Writes; [double]$Cost
    # routine: how far its first instruction is from the place that the threads' records name; cost: in any unit, the same one for all calls
    ProgramCall([ProgramUnit]$unit,[long]$routine,[int[]]$memories,[long[]]$values,[ProgramSpan[]]$reads,[ProgramSpan[]]$writes,[double]$cost){
        if($memories.Length -ne $values.Length -or $values.Length -gt 6){ throw [ArgumentException]::new('A call has up to six arguments, each with its memory.') }
        foreach($m in $memories){ if($m -lt 0 -or $m -gt 7){ throw [ArgumentOutOfRangeException]::new('memories') } }
        $this.Unit=$unit; $this.Routine=$routine; $this.Memories=$memories; $this.Values=$values; $this.Reads=$reads; $this.Writes=$writes; $this.Cost=$cost
    }
}

# An entry of a thread's list. Call: which call, and Count, its place in the order of starts. Wait: until thread Of has said Count. Tell: thread Of, which is this one, says Count.
enum ProgramEntryKind { Call; Wait; Tell }
class ProgramEntry {
    [ProgramEntryKind]$Kind; [int]$Of; [int]$Count
    ProgramEntry([ProgramEntryKind]$kind,[int]$of,[int]$count){ $this.Kind=$kind; $this.Of=$of; $this.Count=$count }
}

class ProgramPlan {
    [ProgramCall[]]$Calls
    [int[][]]$Before                                                     # for each call the earlier ones that it waits for
    [int[]]$Thread                                                       # who runs it: 0 the matrix unit's thread, then the vector threads, then the copies
    [double[]]$Start; [double[]]$End                                     # when, by the costs
    [Collections.Generic.List[ProgramEntry][]]$Lists
    [int]$Waits
    [int]$Turn                                                           # what a further run of the same lists adds to every count
    static [int]$Progress=7                                              # the memory where threads say how far they are: 128 bytes each

    # Two calls keep their order if one writes what the other reads or writes. Bytes are watched 128 at a time.
    static [int[][]] Order([ProgramCall[]]$calls){
        $wrote=[Collections.Generic.Dictionary[long,int]]::new(); $read=[Collections.Generic.Dictionary[long,Collections.Generic.List[int]]]::new(); $all=[int[][]]::new($calls.Length)
        for([int]$i=0;$i -lt $calls.Length;$i++){
            $need=[Collections.Generic.SortedSet[int]]::new(); [int]$last=-1; [Collections.Generic.List[int]]$readers=$null
            foreach($s in $calls[$i].Reads){ [long]$base=[long]$s.Memory -shl 48; for([long]$c=($s.At -shr 7);$c -le (($s.At+$s.Bytes-1) -shr 7);$c++){
                if($wrote.TryGetValue($base+$c,[ref]$last)){ $null=$need.Add($last) }
                if(!$read.TryGetValue($base+$c,[ref]$readers)){ $readers=[Collections.Generic.List[int]]::new(); $read[$base+$c]=$readers }; $readers.Add($i) } }
            foreach($s in $calls[$i].Writes){ [long]$base=[long]$s.Memory -shl 48; for([long]$c=($s.At -shr 7);$c -le (($s.At+$s.Bytes-1) -shr 7);$c++){
                if($wrote.TryGetValue($base+$c,[ref]$last)){ $null=$need.Add($last) }
                if($read.TryGetValue($base+$c,[ref]$readers)){ $need.UnionWith($readers); $readers.Clear() }; $wrote[$base+$c]=$i } }
            $null=$need.Remove($i); $all[$i]=[Linq.Enumerable]::ToArray($need)
        }
        return $all
    }

    # Whoever is free takes the earliest call that can start, and none further than look calls past the first one that isn't done, so that fast memory isn't asked for early.
    static [ProgramPlan] Create([ProgramCall[]]$calls,[int]$vectors,[int]$look){
        if($vectors -lt 1 -or $look -lt 1){ throw [ArgumentOutOfRangeException]::new('vectors') }
        $p=[ProgramPlan]::new(); $p.Calls=$calls; $p.Before=[ProgramPlan]::Order($calls); [int]$n=$calls.Length; [int]$threads=$vectors+2; $p.Turn=$n+1
        $p.Thread=[int[]]::new($n); $p.Start=[double[]]::new($n); $p.End=[double[]]::new($n); $left=[int[]]::new($n); $after=[Collections.Generic.List[int][]]::new($n); $done=[bool[]]::new($n)
        for([int]$i=0;$i -lt $n;$i++){ $after[$i]=[Collections.Generic.List[int]]::new(); $left[$i]=$p.Before[$i].Length; foreach($j in $p.Before[$i]){ $after[$j].Add($i) } }
        $ready=[Collections.Generic.PriorityQueue[int,int][]]@(foreach($u in 0..2){ ,[Collections.Generic.PriorityQueue[int,int]]::new() }); $busy=[Collections.Generic.PriorityQueue[int,double]]::new()
        $idle=[Collections.Generic.Stack[int][]]@(foreach($u in 0..2){ ,[Collections.Generic.Stack[int]]::new() }); $idle[0].Push(0); $idle[1].Push($threads-1); for([int]$t=$vectors;$t -ge 1;$t--){ $idle[2].Push($t) }
        for([int]$i=0;$i -lt $n;$i++){ if(!$left[$i]){ $ready[[int]$calls[$i].Unit].Enqueue($i,$i) } }
        $rank=[int[]]::new($n); $order=[Collections.Generic.List[int]]::new(); [double]$now=0; [int]$low=0
        while($true){
            foreach($u in 0..2){ while($idle[$u].Count -and $ready[$u].Count -and $ready[$u].Peek() -lt $low+$look){
                [int]$i=$ready[$u].Dequeue(); $p.Thread[$i]=$idle[$u].Pop(); $p.Start[$i]=$now; $p.End[$i]=$now+$calls[$i].Cost; $order.Add($i); $rank[$i]=$order.Count; $busy.Enqueue($i,$p.End[$i]) } }
            if(!$busy.Count){ break }
            [int]$i=$busy.Dequeue(); $now=$p.End[$i]; $done[$i]=$true; $idle[[int]$calls[$i].Unit].Push($p.Thread[$i]); while($low -lt $n -and $done[$low]){ $low++ }
            foreach($j in $after[$i]){ if(!(--$left[$j])){ $ready[[int]$calls[$j].Unit].Enqueue($j,$j) } }
        }
        # The lists. A thread that waited for another one's count knows everything that one did before it, and does not ask again.
        $first=[Collections.Generic.List[ProgramEntry][]]::new($threads); $p.Lists=[Collections.Generic.List[ProgramEntry][]]::new($threads); $know=[int[,]]::new($threads,$threads); $asked=[Collections.Generic.HashSet[int]]::new()
        for([int]$t=0;$t -lt $threads;$t++){ $first[$t]=[Collections.Generic.List[ProgramEntry]]::new(); $p.Lists[$t]=[Collections.Generic.List[ProgramEntry]]::new() }
        foreach($i in $order){ [int]$t=$p.Thread[$i]; $want=[int[]]::new($threads)
            foreach($j in $p.Before[$i]){ [int]$of=$p.Thread[$j]; if($of -ne $t){ $want[$of]=[Math]::Max($want[$of],$rank[$j]) } }
            for([int]$of=0;$of -lt $threads;$of++){ if($want[$of] -gt $know[$t,$of]){ $know[$t,$of]=$want[$of]; $null=$asked.Add($want[$of]); $first[$t].Add([ProgramEntry]::new('Wait',$of,$want[$of])); $p.Waits++ } }
            $first[$t].Add([ProgramEntry]::new('Call',$i,$rank[$i])) }
        for([int]$t=0;$t -lt $threads;$t++){
            foreach($e in $first[$t]){ $p.Lists[$t].Add($e); if($e.Kind -eq 'Call' -and $asked.Contains($e.Count)){ $p.Lists[$t].Add([ProgramEntry]::new('Tell',$t,$e.Count)) } }
            # At the end all wait for all, so that the lists can start again.
            $p.Lists[$t].Add([ProgramEntry]::new('Tell',$t,$p.Turn)); for([int]$of=0;$of -lt $threads;$of++){ if($of -ne $t){ $p.Lists[$t].Add([ProgramEntry]::new('Wait',$of,$p.Turn)) } } }
        return $p
    }

    # The lists as [ProgramKernels]::Walk reads them, 32 bytes an entry: three bits an argument for its memory, the routine, six values. wait and tell: where those two routines are.
    [byte[][]] Encode([long]$wait,[long]$tell){
        $all=[byte[][]]::new($this.Lists.Length)
        for([int]$t=0;$t -lt $all.Length;$t++){ $words=[uint32[]]::new(8*$this.Lists[$t].Count); [int]$at=0
            foreach($e in $this.Lists[$t]){
                if($e.Kind -eq 'Call'){ $c=$this.Calls[$e.Of]; [long]$routine=$c.Routine; $memories=$c.Memories; $values=$c.Values }
                else{ [long]$routine=$e.Kind -eq 'Wait' ? $wait : $tell; $memories=[int[]]([ProgramPlan]::Progress,0); $values=[long[]]((128*$e.Of),$e.Count) }
                [uint32]$which=0; for([int]$q=0;$q -lt $values.Length;$q++){ $which=$which -bor ([uint32]$memories[$q] -shl (3*$q)); $words[$at+2+$q]=[uint32]($values[$q] -band 0xFFFFFFFFL) }
                $words[$at]=$which; $words[$at+1]=[uint32]($routine -band 0xFFFFFFFFL); $at+=8 }
            $all[$t]=[byte[]]::new(4*$words.Length); [Buffer]::BlockCopy($words,0,$all[$t],0,$all[$t].Length) }
        return $all
    }
}

class ProgramKernels {
    # Goes through a thread's list. The thread itself, its stack and its right to the vector or matrix unit are the caller's.
    # r0 = the thread's record: 0 its list, 4 entries, 8 where the memories are: eight addresses, the first one 0, 12 the place that routines are counted from, 16 how many runs,
    #   20 what a run adds to the counts. Set every thread's 128 bytes of progress to 0 before the first run.
    # A routine may use r0 to r15, r28 and all vectors, as any kernel here does. r20 is what earlier runs added, for Wait and Tell.
    static [hashtable[]] Walk([string]$Name){
        $k=[StepList]::new($Name); $k.Enter(); $k.I('addi',18,0,0); $k.Load('load',21,18,0); $k.Load('load',23,18,4); $k.Load('load',27,18,8); $k.Load('load',19,18,12); $k.Load('load',25,18,16); $k.Load('load',24,18,20); $k.Imm(20,0)
        $k.Label('run'); $k.I('addi',16,21,0); $k.I('addi',26,23,0)
        $k.Label('entry'); $k.Load('load',12,16,0); $k.Load('load',14,16,4); $k.Imm(13,7)
        foreach($a in 0..5){ $k.Load('load',$a,16,8+4*$a); if($a){ $k.I('lsr-i',8,12,3*$a) }else{ $k.I('addi',8,12,0) }; $k.R3('and',8,8,13); $k.I('asl-i',8,8,2); $k.R3('add',8,8,27); $k.Load('load',9,8,0); $k.R3('add',$a,$a,9) }
        $k.I('addi',16,16,32); $k.R3('add',14,14,19); $k.Steps.Add(@{Op='callr';s=14}); $k.Until(26,'entry')
        $k.R3('add',20,20,24); $k.Until(25,'run'); $k.Leave(); return $k.Steps.ToArray()
    }
    # r0 = a thread's progress, r1 = how far it is now. Everything that this thread wrote is there before the count is.
    static [hashtable[]] Tell([string]$Name){ $k=[StepList]::new($Name); $k.R3('add',1,1,20); $k.Op('syncht'); $k.Store('store',1,0,0); $k.Op('return'); return $k.Steps.ToArray() }
    # r0 = another thread's progress, r1 = how far it must be. Rest: what to do between two looks; it may use r0 to r7. On the chip that is a pause.
    static [hashtable[]] Wait([string]$Name,[hashtable[]]$Rest){
        $k=[StepList]::new($Name); $k.R3('add',9,1,20); $k.I('addi',8,0,0); $k.Label('look'); $k.Load('load',2,8,0); $k.R3('gtu',0,9,2); $k.Steps.Add(@{Op='jump-p';u=0;Label="${Name}_rest"}); $k.Op('syncht'); $k.Op('return')
        $k.Label('rest'); $k.Steps.AddRange($Rest); $k.R3('eq',0,8,8); $k.Steps.Add(@{Op='jump-p';u=0;Label="${Name}_look"}); return $k.Steps.ToArray()
    }
    static [hashtable[]] Wait([string]$Name){ return [ProgramKernels]::Wait($Name,[hashtable[]]@(,@{Op='pause';i=16})) }
    # r0 = to, r1 = from, r2 = vectors. For what the chip's DMA doesn't take, and for a simulator without one.
    static [hashtable[]] CopyVectors([string]$Name){ $k=[StepList]::new($Name); $k.Loop(0,2,'vector'); $k.Load('vload',0,1,0); $k.Store('vstore',0,0,0); $k.I('addi',1,1,128); $k.I('addi',0,0,128); $k.Op('endloop0'); $k.Op('return'); return $k.Steps.ToArray() }
}
