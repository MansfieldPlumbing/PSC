#requires -Version 7.4
# The job that goes through lists of steps on several threads of the Hexagon chip. One copy for every model: a model brings its lists, its routines and its places.
# Steps come from Programs.ps1 or from a model's own planner. Needs StepList of Kernels.ps1. README.md says how a job is put together; Test-Kernels.ps1 -Runner checks it.
#
# A step is eight words: which memory each argument is in (three bits each), the routine, six arguments.
#   Memories: 0 none, a plain number; 1 what is given; 2 the tensors' room outside fast memory; 3 fast memory; 4 records; 5 the job's page
# A routine may use r0 to r15, r28 and all vectors, as any kernel here does. Four routines are the job's own:
#   mark  r0 bytes into this turn's times: writes the clock there        tell  r0 a thread's progress, r1 how far it is now
#   wait  r0 a thread's progress, r1 how far it must be; below 0 is an earlier turn's
#   copy  to r0 from r1, r2 bytes; r3 times (0 is once), r4 bytes further on in the one and r5 in the other each time
# How many rows of a tensor a step works on is the list's matter. So one list can carry a block of rows through every layer, to read a prompt, and another list a single row, to write:
# each is a phase, with turns of its own, and the threads go from one to the next without leaving the job.
#
# The page: 0 and 8 start and end, 44 how it ended: 1 all of it done, 2 given up. 128 times thread + 1: how far that thread is. 1024 and on: 128 bytes about each thread (8 its
# times, 12 done, 16 its number, 20 the page, 24 for join, 28 QuRT's number for it, 32 what QuRT said, 36 to 60 where it is or why it left, 64 what QuRT is asked for, 120 phases left, 124 this
# one's line among the phases). 1000 and 1008 the chip's own clock before and after, 1016 the ticks when Once was through. 2048 the six
# places, 2112 not 0 once a thread has given up, 2176 the phases. 4096 and on: each turn's times, Row bytes a thread, the last four of them the ticks spent waiting; then 4 KB for the copies'
# descriptors, for the one thread that copies; then the threads' stacks; at Head the answer and the tensors, at Small the records. A model can keep up to Own bytes for itself between 4096 and the times.

# Every thread's list, how often they go through it, and what a time through adds to how far a thread is: at least the highest count in the lists.
class StepPhase {
    [long[]]$At; [int[]]$Count; [int]$Turns; [int]$Adds
    StepPhase([long[]]$at,[int[]]$count,[int]$turns,[int]$adds){ $this.At=$at; $this.Count=$count; $this.Turns=$turns; $this.Adds=$adds }
}

class StepRunner : StepList {
    static [int]$About=1024; static [int]$Places=2048; static [int]$Quit=2112; static [int]$Table=2176; static [int]$Stack=16384; static [int]$Second=19200000
    [int]$Threads; [StepPhase[]]$Phases; [int]$Row; [int]$Ticks; [int]$Chain; [int]$Stacks; [long]$Head; [long]$Small
    # How many of the chip's 19.2 million ticks a second a thread waits for another before all of them leave. 0: for ever.
    [long]$Patience
    # Linux threads in place of QuRT's, plain copies in place of the DMA, packets in place of ticks, for QEMU.
    [bool]$Emulate
    # The first thread drives the matrix unit, the last one copies, and those between have the vectors. Without the matrix unit the first one copies and all others have the vectors.
    [bool]$Matrix=$true
    # A list that the first thread goes through once, with the vectors, before the others start: where it is and how many steps.
    [long[]]$Once
    # A model's own routines: steps that begin at labels whole_ and the name, and the names. Own: bytes of the page that they keep to themselves; word 24 of the six places is theirs too.
    [hashtable[]]$More=@(); [string[]]$MoreNames=@(); [int]$Own
    [string[]]$Routines; [uint32[]]$Where; hidden [Collections.Generic.List[hashtable]]$Far=[Collections.Generic.List[hashtable]]::new()

    # room: bytes from Head to the records. row: 8 for each mark and 8 more. set: Patience, Emulate, Matrix, Once, More, MoreNames, Own, where they aren't as above.
    StepRunner([int]$threads,[StepPhase[]]$phases,[int]$row,[long]$room,[Collections.IDictionary]$set) : base('whole'){
        foreach($k in $set.Keys){ if($k -cnotin 'Patience','Emulate','Matrix','Once','More','MoreNames','Own'){ throw "A runner has no $k to set." }; $this.$k=$set[$k] }
        if($threads -lt 1 -or $threads -gt 6){ throw [ArgumentOutOfRangeException]::new('threads') }
        if(!$phases.Length -or [StepRunner]::Table+112*$phases.Length -gt 4096){ throw 'The page holds the lists of 1 to 17 phases.' }
        foreach($p in $phases){ if($p.At.Length -ne $threads -or $p.Count.Length -ne $threads -or $p.Turns -lt 1 -or $p.Count -lt 1){ throw 'A phase has a list for each thread, and one turn or more.' } }
        $this.Threads=$threads; $this.Phases=$phases; $this.Row=$row; [int]$turns=0; foreach($p in $phases){ $turns+=$p.Turns }; $this.Ticks=(4096+$this.Own+127) -band -128
        $this.Chain=($this.Ticks+$row*($threads*$turns+($this.Once ? 1 : 0))+4095) -band -4096; $this.Stacks=$this.Chain+4096; $this.Head=$this.Stacks+[StepRunner]::Stack*($threads-1); $this.Small=$this.Head+$room
    }

    # The job in a few lines of text, to keep beside its library, and back: what Explain needs later, in another session.
    [string] Write(){
        $l=[Collections.Generic.List[string]]::new(); $l.Add("Threads=$($this.Threads)"); $l.Add("Row=$($this.Row)"); $l.Add("Room=$($this.Small-$this.Head)"); $l.Add("Patience=$($this.Patience)"); $l.Add("Emulate=$([int]$this.Emulate)"); $l.Add("Matrix=$([int]$this.Matrix)"); $l.Add("Own=$($this.Own)"); if($this.Once){ $l.Add("Once=$($this.Once -join ',')") }
        foreach($p in $this.Phases){ $l.Add("Phase=$($p.Turns) $($p.Adds) $($p.At -join ',') $($p.Count -join ',')") }; for([int]$i=0;$i -lt $this.Where.Length;$i++){ $l.Add("Routine=$($this.Where[$i]) $($this.Routines[$i])") }; return $l -join "`n" }
    static [StepRunner] Read([string]$text){
        $one=@{}; $list=[Collections.Generic.List[StepPhase]]::new(); $names=[Collections.Generic.List[string]]::new(); $spots=[Collections.Generic.List[uint32]]::new()
        foreach($line in $text.Split("`n")){ $k,$v=$line.Trim().Split('=',2); if($k -ceq 'Phase'){ $w=$v.Split(' '); $list.Add([StepPhase]::new([long[]]$w[2].Split(','),[int[]]$w[3].Split(','),[int]$w[0],[int]$w[1])) }elseif($k -ceq 'Routine'){ $w=$v.Split(' ',2); $spots.Add([uint32]$w[0]); $names.Add($w[1]) }elseif($k -ceq 'Once'){ $one.Once=[long[]]$v.Split(',') }elseif($k){ $one[$k]=[long]$v } }
        $made=[StepRunner]::new([int]$one.Threads,$list.ToArray(),[int]$one.Row,$one.Room,@{Patience=$one.Patience;Emulate=[bool]$one.Emulate;Matrix=[bool]$one.Matrix;Own=[int]$one.Own;Once=$one.Once}); $made.Routines=$names.ToArray(); $made.Where=$spots.ToArray(); return $made }

    # ---- Small words
    hidden [void] Set([int]$r,[int]$v){ $this.Steps.Add(@{Op='imm';d=$r;i=$v}) }
    hidden [void] Place([int]$r,[int]$base,[long]$offset){ $this.Imm($r,$offset); $this.R3('add',$r,$base,$r) }
    hidden [void] If([int]$p,[string]$to){ $this.Steps.Add(@{Op='jump-p';u=$p;Label="whole_$to"}) }
    hidden [void] Jump([string]$to){ $this.R3('eq',0,0,0); $this.If(0,$to) }
    hidden [void] Unless0([int]$r,[string]$to){ $this.Set(0,0); $this.R3('gtu',0,$r,0); $this.If(0,$to) }      # r0 is lost
    hidden [void] Trap([int]$n){ $this.Steps.Add(@{Op='trap0';i=$n}) }
    hidden [void] Pause([int]$n){ if($this.Emulate){ $this.Imm(6,124); $this.Trap(1) }else{ $this.Steps.Add(@{Op='pause';i=$n}) } }
    hidden [void] Vectors([bool]$take){ $this.Set(0,$take ? 1 : 3); $this.Set(5,0); $this.Trap(0x55) }            # QuRT's lock on the vector registers
    hidden [void] Import([string]$name){ $this.Steps.Add(@{Op='got-call';Import=$name;d=14}) }
    hidden [void] Call([int]$r){ $this.Steps.Add(@{Op='callr';s=$r}) }
    hidden [void] Clock([int]$r){ $this.Steps.Add(@{Op='hwticks';d=$r}) }
    # Where a label stands, once Link knows it. r15 is lost.
    hidden [void] Address([int]$r,[string]$to){
        $low=@{Op='lo';x=$r;i=0}; $high=@{Op='hi';x=$r;i=0}; $pc=@{Op='add-pc';d=15;i=0}; foreach($one in $pc,$low,$high){ $this.Steps.Add($one) }; $this.R3('add',$r,$r,15); $this.Far.Add(@{Pc=$pc;Low=$low;High=$high;To="whole_$to"}) }
    hidden [void] Keep([int]$bytes){ $this.Steps.Add(@{Op='allocframe';Bytes=$bytes}); foreach($k in 0..5){ $this.Store('store-d',16+2*$k,29,8*$k) } }
    hidden [void] Body(){ $this.Address(14,'body'); $this.Call(14) }

    # ---- The job, from label connected_job on. Before it stands what gives r18 fast memory, r21 what is given and r23 the page; with Emulate it is called with r0, r1 and r5 as these.
    [hashtable[]] Job(){
        $this.Steps.Clear(); $this.Far.Clear(); [int]$n=$this.Threads; $first=$this.Phases[0]
        $this.Steps.Add(@{Op='label';Name='connected_job'}); $this.Keep(64)
        if($this.Emulate){ $this.I('addi',18,0,0); $this.I('addi',21,1,0); $this.I('addi',23,5,0) }
        $this.Clock(0); $this.Store('store-d',0,23,0)        # what calls the job wants its start and end in the page's first 16 bytes, and keeps things of its own in the 112 after
        $this.I('addi',1,23,128); $this.Imm(2,$this.Stacks/8-16); $this.Set(4,0); $this.Set(5,0); $this.Loop(0,2,'clear'); $this.Store('store-d',4,1,0); $this.I('addi',1,1,8); $this.Op('endloop0')
        $this.Place(16,23,[StepRunner]::Places); $this.Set(0,0); $this.Store('store',0,16,0); $this.Store('store',21,16,4); $this.Place(1,23,$this.Head); $this.Store('store',1,16,8); $this.Store('store',18,16,12); $this.Place(1,23,$this.Small); $this.Store('store',1,16,16); $this.Store('store',23,16,20)
        [int]$turns=0; foreach($p in $this.Phases){ $turns+=$p.Turns }; [int[]]$who=@(0..($n-1))+@(if($this.Once){ 6 })
        foreach($t in $who){ [bool]$single=$t -eq 6; [int]$k=0
            $this.Place(16,23,[StepRunner]::About+128*$t); $this.Place(1,23,$this.Ticks+$this.Row*($single ? $n*$turns : $t)); $this.Store('store',1,16,8); $this.Imm(1,$t); $this.Store('store',1,16,16); $this.Store('store',23,16,20)
            $this.Imm(1,$single ? 1 : $this.Phases.Length); $this.Store('store',1,16,120); $this.Place(1,23,[StepRunner]::Table+16*$t*$this.Phases.Length); $this.Store('store',1,16,124); $this.I('addi',16,1,0)
            foreach($p in ($single ? @([StepPhase]::new([long[]]$this.Once[0],[int[]]$this.Once[1],1,0)) : $this.Phases)){ [int]$i=$single ? 0 : $t
                $this.Place(1,21,$p.At[$i]); $this.Store('store',1,16,$k); $k+=4; foreach($v in $p.Count[$i],$p.Turns,$p.Adds){ $this.Imm(1,$v); $this.Store('store',1,16,$k); $k+=4 }; $this.I('addi',16,16,16); $k=0 } }
        if(!$this.Emulate){ $this.Steps.Add(@{Op='upcycle';d=0}); $this.Store('store-d',0,23,1000) }; $this.Op('syncht')
        if($this.Once){ $this.Place(0,23,[StepRunner]::About+768); $this.Body(); $this.Clock(0); $this.Store('store-d',0,23,1016); $this.Op('syncht') }
        if($n -gt 1){
            if(!$this.Emulate){ $this.Vectors($false) }                 # this thread leaves the vectors to the others
            for([int]$t=1;$t -lt $n;$t++){ $this.Place(16,23,[StepRunner]::About+128*$t); [string]$entry=$this.Matrix -and $t -eq $n-1 ? 'plain' : 'vector'
                if($this.Emulate){ $this.Imm(0,0x50F00); $this.Place(1,23,$this.Stacks+[StepRunner]::Stack*$t-256); foreach($r in 2..5){ $this.Set($r,0) }; $this.Imm(6,220); $this.Trap(1); $this.I('addi',1,0,0); $this.Unless0(1,"made_$t"); $this.I('addi',0,16,0); $this.Address(14,$entry); $this.Call(14); $this.Label("made_$t") }
                else{ $this.I('addi',1,16,64); $this.Imm(0,0x007F0000L); $this.Store('store',0,1,16); $this.Imm(0,0xFFFEFF00L); $this.Store('store',0,1,20); $this.Imm(0,[StepRunner]::Stack); $this.Store('store',0,1,24); $this.Place(0,23,$this.Stacks+[StepRunner]::Stack*($t-1)); $this.Store('store',0,1,28); $this.Op('syncht')
                    $this.I('addi',0,16,28); $this.I('addi',1,16,64); $this.Address(2,$entry); $this.I('addi',3,16,0); $this.Import('qurt_thread_create'); $this.Store('store',0,16,32) } } }
        $this.Place(0,23,[StepRunner]::About); $this.Body()
        if($n -gt 1){
            for([int]$t=1;$t -lt $n;$t++){ $this.Place(16,23,[StepRunner]::About+128*$t); $this.Label("join_$t"); $this.Load('load',1,16,12); $this.Unless0(1,"joined_$t"); $this.Pause(128); $this.Jump("join_$t"); $this.Label("joined_$t")
                if(!$this.Emulate){ $this.Load('load',0,16,28); $this.I('addi',1,16,24); $this.Import('qurt_thread_join') } }
            if(!$this.Emulate){ $this.Vectors($true) } }
        if(!$this.Emulate){ if(!$this.Matrix){ $this.Steps.Add(@{Op='dmwait';d=0}) }; $this.Steps.Add(@{Op='upcycle';d=0}); $this.Store('store-d',0,23,1008) }
        $this.Clock(0); $this.Store('store-d',0,23,8); if($this.Patience){ $this.Place(1,23,[StepRunner]::Quit); $this.Load('load',0,1,0); $this.I('addi',0,0,1) }else{ $this.Set(0,1) }; $this.Store('store',0,23,44); $this.Leave()
        if($n -gt 1){ foreach($kind in 'vector','plain'){ [bool]$lock=!$this.Emulate -and $kind -ceq 'vector'
            $this.Label($kind); $this.Steps.Add(@{Op='allocframe';Bytes=16}); $this.I('addi',16,0,0); if($lock){ $this.Vectors($true) }
            $this.I('addi',0,16,0); $this.Body(); if($lock){ $this.Vectors($false) }
            $this.Op('syncht'); $this.Set(1,1); $this.Store('store',1,16,12); $this.Set(0,0); if($this.Emulate){ $this.Imm(6,93); $this.Trap(1) }else{ $this.Import('qurt_thread_exit') } } }
        $this.Walk(); $this.Jobs(); foreach($one in $this.More){ $this.Steps.Add($one) }; return $this.Steps.ToArray()
    }

    # A thread's work. r16 next step, r17 ticks spent waiting, r18 about this thread, r19 the code, r20 what earlier turns add to how far a thread is, r21 its list, r22 where this turn's times
    # go, r23 how many steps, r24 the copies' descriptors, r25 turns left, r26 steps left, r27 the six places.
    hidden [void] Walk(){
        $this.Label('body'); $this.Keep(64); $this.I('addi',18,0,0); $this.Label('here'); $this.Steps.Add(@{Op='add-pc';d=19;i=0})
        $this.Load('load',27,18,20); $this.Place(24,27,$this.Chain); $this.I('addi',27,27,[StepRunner]::Places); $this.Load('load',22,18,8); $this.Set(20,0)
        $this.Label('phase'); $this.Load('load',12,18,124); $this.Load('load',21,12,0); $this.Load('load',23,12,4); $this.Load('load',25,12,8)
        $this.Label('turn'); $this.Set(17,0); $this.I('addi',16,21,0); $this.I('addi',26,23,0)
        $this.Label('step'); if($this.Patience){ $this.Store('store',16,18,60) }; $this.Load('load',12,16,0); $this.Load('load',14,16,4); $this.Set(13,7)
        foreach($a in 0..5){ $this.Load('load',$a,16,8+4*$a); if($a){ $this.I('lsr-i',8,12,3*$a) }else{ $this.I('addi',8,12,0) }; $this.R3('and',8,8,13); $this.I('asl-i',8,8,2); $this.R3('add',8,8,27); $this.Load('load',9,8,0); $this.R3('add',$a,$a,9) }
        $this.I('addi',16,16,32); $this.R3('add',14,14,19); $this.Call(14); $this.I('addi',26,26,-1); $this.Unless0(26,'step')
        $this.Store('store',17,22,$this.Row-4); $this.Load('load',12,18,124); $this.Load('load',0,12,12); $this.R3('add',20,20,0)
        $this.Imm(0,$this.Row*$this.Threads); $this.R3('add',22,22,0); $this.I('addi',25,25,-1); $this.Unless0(25,'turn')
        $this.Load('load',12,18,124); $this.I('addi',12,12,16); $this.Store('store',12,18,124); $this.Load('load',1,18,120); $this.I('addi',1,1,-1); $this.Store('store',1,18,120); $this.Unless0(1,'phase')
        if($this.Patience){ $this.Label('leave') }; $this.Leave()
    }

    # The job's own routines
    hidden [void] Jobs(){
        $this.Label('mark'); $this.R3('add',2,22,0); $this.Clock(0); $this.Store('store-d',0,2,0); $this.Op('return')
        $this.Label('tell'); $this.R3('add',1,1,20); $this.Op('syncht'); $this.Store('store',1,0,0); $this.Op('return')
        $this.Label('wait'); $this.R3('add',1,1,20); $this.Load('load',2,0,0); $this.R3('gt',0,1,2); $this.If(0,'long'); $this.Op('return')
        $this.Label('long'); $this.I('addi',8,0,0); $this.I('addi',9,1,0); $this.Clock(10)
        $this.Label('more'); $this.Pause(16); $this.Load('load',2,8,0); $this.R3('gt',0,9,2); $this.If(0,$this.Patience ? 'yet' : 'more'); $this.Clock(0); $this.R3('sub',0,0,10); $this.R3('add',17,17,0); $this.Op('syncht'); $this.Op('return')
        if($this.Patience){
            # Not there yet. A thread leaves when another has given up, or when it has waited long enough itself, and says why at 36: 1 it gave up, 2 another did. 40 its next step, 44 whom it
            # waited for, 48 how far that one had to be, 52 how far it was, 56 turns left.
            $this.Label('yet'); $this.Set(4,2); $this.Load('load',3,27,[StepRunner]::Quit-[StepRunner]::Places); $this.Unless0(3,'quit')
            $this.Clock(0); $this.R3('sub',0,0,10); $this.Imm(3,$this.Patience); $this.R3('gtu',0,3,0); $this.If(0,'more'); $this.Set(4,1); $this.Store('store',4,27,[StepRunner]::Quit-[StepRunner]::Places)
            $this.Label('quit'); $this.Store('store',4,18,36); $this.Store('store',16,18,40); $this.Store('store',8,18,44); $this.Store('store',9,18,48); $this.Store('store',2,18,52); $this.Store('store',25,18,56); $this.Jump('leave') }
        $this.Label('copy')
        if($this.Emulate){ $this.I('addi',6,1,0); $this.I('addi',7,0,0); $this.I('addi',9,3,0)
            $this.Label('piece'); $this.I('addi',8,6,0); $this.I('addi',10,7,0); $this.I('lsr-i',11,2,7); $this.Loop(0,11,'one'); $this.Load('vload',0,8,0); $this.Store('vstore',0,10,0); $this.I('addi',8,8,128); $this.I('addi',10,10,128); $this.Op('endloop0')
            $this.R3('add',6,6,4); $this.R3('add',7,7,5); $this.Set(0,1); $this.R3('gtu',0,9,0); $this.I('addi',9,9,-1); $this.If(0,'piece'); $this.Op('return'); return }
        if($this.Threads -eq 1){ $this.Op('syncht') }
        # The chip's DMA. A descriptor is 16 bytes: next, bytes (24 bits) with both bypass bits, from, to; the start and link sequence is llama.cpp's (ggml-hexagon/htp/dma-queue.h, ad21565).
        # Many pieces: a descriptor each, 32 bytes apart, each linked behind the one before while the engine is already at work, so there is one wait for all.
        $this.Set(8,1); $this.R3('gtu',0,3,8); $this.If(0,'pieces'); $this.Jump('single')
        $this.Label('pieces'); $this.Imm(7,0x30000000L); $this.R3('or',7,2,7); $this.Set(9,0); $this.I('addi',6,24,0); $this.Describe(6,9,7,1,0); $this.Steps.Add(@{Op='release-at';s=6}); $this.Steps.Add(@{Op='dmstart';s=6})
        $this.I('addi',3,3,-1); $this.Loop(0,3,'link'); $this.I('addi',8,6,32); $this.R3('add',1,1,4); $this.R3('add',0,0,5); $this.Describe(8,9,7,1,0)
        $this.Steps.Add(@{Op='release-at';s=8}); $this.Steps.Add(@{Op='dmlink';s=6;t=8}); $this.I('addi',6,8,0); $this.Op('endloop0'); $this.Steps.Add(@{Op='dmwait';d=0}); $this.Op('return')
        # One piece: two descriptors with half of it each, since one can say 16 MB at most.
        $this.Label('single'); $this.I('addi',3,2,0); $this.I('addi',2,0,0); $this.I('addi',0,24,0); $this.I('lsr-i',4,3,1); $this.R3('sub',5,3,4); $this.Imm(7,0x30000000L); $this.Set(6,0); $this.Store('store',6,0,0)
        $this.R3('or',6,4,7); $this.Store('store',6,0,4); $this.Store('store',1,0,8); $this.Store('store',2,0,12); $this.Set(6,0); $this.Store('store',6,0,32); $this.R3('or',6,5,7); $this.Store('store',6,0,36); $this.R3('add',6,1,4); $this.Store('store',6,0,40); $this.R3('add',6,2,4); $this.Store('store',6,0,44)
        $this.Steps.Add(@{Op='release-at';s=0}); $this.Steps.Add(@{Op='dmstart';s=0}); $this.I('addi',6,0,32); $this.Steps.Add(@{Op='release-at';s=6}); $this.Steps.Add(@{Op='dmlink';s=0;t=6}); $this.Steps.Add(@{Op='dmwait';d=0}); $this.Op('return')
    }
    hidden [void] Describe([int]$at,[int]$next,[int]$size,[int]$from,[int]$to){ $this.Store('store',$next,$at,0); $this.Store('store',$size,$at,4); $this.Store('store',$from,$at,8); $this.Store('store',$to,$at,12) }

    # ---- Putting it together. hexagon: PSC's Hexagon faculty; catalog: its V73. front: what Job gave, with whatever stands around it. routines: names, in the order that the lists number
    # them; kernels: one for each of them that isn't the job's own, packed. given: the bytes with the lists in them. A list names a routine by its number; here it gets its distance from the
    # place that r19 holds. Gives all steps and where they stand.
    [object[]] Link([Reflection.Assembly]$hexagon,[object]$catalog,[hashtable[]]$front,[string[]]$routines,[object[]]$kernels,[byte[]]$given){ return $this.Link($hexagon,$catalog,$front,$routines,$kernels,$given,0) }
    # once: how many steps of Once to give their distances, where jobs share one file of lists and another goes through more of them than this one.
    [object[]] Link([Reflection.Assembly]$hexagon,[object]$catalog,[hashtable[]]$front,[string[]]$routines,[object[]]$kernels,[byte[]]$given,[int]$once){
        [type]$step=$hexagon.GetType('HexagonStep',$true); [type]$layout=$hexagon.GetType('HexagonLayout',$true); $this.Routines=$routines
        $list=[Collections.Generic.List[hashtable]]::new($front); $labels=[string[]]::new($routines.Length); $tail=[Collections.Generic.List[object]]::new(); [int]$k=0
        for([int]$i=0;$i -lt $routines.Length;$i++){
            if($routines[$i] -cin 'mark','tell','wait','copy' -or $routines[$i] -cin $this.MoreNames){ $labels[$i]="whole_$($routines[$i])" }
            else{ $labels[$i]="body_$i"; $tail.AddRange([object[]]$step::FromTables($catalog,[object[]]@(,@{Op='label';Name="body_$i"}))); $tail.AddRange([object[]]$kernels[$k++]) } }
        if($k -ne $kernels.Length){ throw "The lists know $k kernels, and there are $($kernels.Length)." }
        # Addresses of labels: a name on each place that asks for one, then the distances.
        [int]$n=0; foreach($f in $this.Far){ [int]$at=$list.IndexOf($f.Pc); if($at -lt 0){ throw 'The front is not from this job.' }; $list.Insert($at,@{Op='label';Name="asks_$n"}); $n++ }
        $all=$null; $code=$null
        foreach($pass in 0,1){
            $made=[Collections.Generic.List[object]]::new(); $made.AddRange([object[]]$step::FromTables($catalog,[object[]]$list.ToArray())); $made.AddRange($tail); $all=[Array]::CreateInstance($step,$made.Count); for([int]$i=0;$i -lt $made.Count;$i++){ $all.SetValue($made[$i],$i) }
            $code=$layout::Create($catalog,$all); if($pass){ break }; $n=0
            foreach($f in $this.Far){ [long]$d=($code.Labels[$f.To]-$code.Labels["asks_$n"]) -band 0xFFFFFFFFL; $f.Low.i=$d -band 65535; $f.High.i=$d -shr 16; $n++ } }
        [long]$here=$code.Labels['whole_here']; $done=[Collections.Generic.HashSet[long]]::new(); $this.Where=[uint32[]]::new($labels.Length); for([int]$i=0;$i -lt $labels.Length;$i++){ $this.Where[$i]=[uint32](($code.Labels[$labels[$i]]-$here) -band 0xFFFFFFFFL) }
        [StepPhase[]]$lists=$this.Phases; if($this.Once){ $lists+=[StepPhase]::new([long[]]$this.Once[0],[int[]][Math]::Max($once,$this.Once[1]),1,0) }
        foreach($p in $lists){ for([int]$t=0;$t -lt $p.At.Length;$t++){ $words=[uint32[]]::new(8*$p.Count[$t]); [Buffer]::BlockCopy($given,$p.At[$t],$words,0,4*$words.Length); if(!$done.Add($p.At[$t])){ throw 'Two threads or phases share a list.' }
            for([int]$i=1;$i -lt $words.Length;$i+=8){ $words[$i]=$this.Where[[int]$words[$i]] }
            [Buffer]::BlockCopy($words,0,$given,$p.At[$t],4*$words.Length) } }
        return @($all,$code)
    }
    # The same as bytes to call at their start, for QEMU. It has no clock of the phone's, so the packets that a thread has run stand in for it.
    static [byte[]] Image([Reflection.Assembly]$hexagon,[object]$catalog,[object]$steps,[object]$code){
        [type]$encoder=$hexagon.GetType('HexagonEncoder',$true); $image=[byte[]]::new($code.Size); $encoder::Encode($encoder::Create($catalog),$steps,$code,0L,[Collections.Generic.Dictionary[string,long]]::new(),$image,0)
        for([int]$i=0;$i -lt $image.Length;$i+=4){ [long]$u=[BitConverter]::ToUInt32($image,$i); if(($u -band 0xFFFFFFE0L) -eq 0x681EC000L){ [BitConverter]::GetBytes([uint32]($u-0xA0000L)).CopyTo($image,$i) } }; return $image
    }

    # ---- On the PC, with no chip: can every thread get to the end? Before Link, while the lists name routines by number. Says who would wait for whom, or nothing if all is well.
    [string] Check([string[]]$routines,[byte[]]$given){
        [int]$wait=[Array]::IndexOf($routines,'wait'); [int]$tell=[Array]::IndexOf($routines,'tell'); $heard=[long[]]::new(8); [long]$before=0; [int]$which=0
        foreach($p in $this.Phases){ $which++; $lists=[uint32[][]]::new($this.Threads); $at=[int[]]::new($this.Threads)
            for([int]$t=0;$t -lt $this.Threads;$t++){ $lists[$t]=[uint32[]]::new(8*$p.Count[$t]); [Buffer]::BlockCopy($given,$p.At[$t],$lists[$t],0,4*$lists[$t].Length) }
            # Later turns are the first one again, since each adds the same to all counts; so one is enough, if no count is above what a turn adds.
            [bool]$moved=$true; while($moved){ $moved=$false
                for([int]$t=0;$t -lt $this.Threads;$t++){ $l=$lists[$t]
                    while($at[$t] -lt $p.Count[$t]){ [int]$i=8*$at[$t]; [int]$r=[int]$l[$i+1]
                        if($r -eq $wait -or $r -eq $tell){ [int]$of=[int]($l[$i+2]/128)-1; [long]$to=[BitConverter]::ToInt32([BitConverter]::GetBytes($l[$i+3]),0); if($to -gt $p.Adds){ return "Phase ${which}, thread $t, step $($at[$t]): it says $to, and a turn adds only $($p.Adds)." }
                            if($r -eq $tell){ if($of -ne $t){ return "Phase ${which}, thread $t, step $($at[$t]): it speaks for thread $of." }; if($before+$to -le $heard[$t]){ return "Phase ${which}, thread $t, step $($at[$t]): it says $to again, or goes back." }; $heard[$t]=$before+$to }
                            elseif($of -lt 0 -or $of -ge $this.Threads -or $heard[$of] -lt $before+$to){ break } }
                        $at[$t]++; $moved=$true } } }
            $stuck=[Collections.Generic.List[string]]::new()
            for([int]$t=0;$t -lt $this.Threads;$t++){ if($at[$t] -lt $p.Count[$t]){ [int]$i=8*$at[$t]; [int]$of=[int]($lists[$t][$i+2]/128)-1; $stuck.Add("thread $t stops at step $($at[$t]) of $($p.Count[$t]): it waits for thread $of to say $($lists[$t][$i+3]), which had said $($of -ge 0 -and $of -lt $this.Threads -and $heard[$of] -gt $before ? $heard[$of]-$before : 'nothing')") } }
            if($stuck.Count){ return "Phase ${which}: "+($stuck -join '; ')+'.' }
            $before+=$p.Adds*[long]$p.Turns; for([int]$t=0;$t -lt $this.Threads;$t++){ $heard[$t]=[Math]::Max($heard[$t],0) } }
        return ''
    }

    # What came back in the page: nothing if all of it was done, or else which thread was where, the one that held the others up first. After Link, with
    # the bytes that it put the distances in.
    [string] Explain([byte[]]$page,[byte[]]$linked){
        [int]$end=[BitConverter]::ToInt32($page,44); if($end -eq 1){ return '' }
        $word={ param([int]$t,[int]$k) [BitConverter]::ToUInt32($page,[StepRunner]::About+128*$t+$k) }; [uint32]$given=[BitConverter]::ToUInt32($page,[StepRunner]::Places+4); [uint32]$from=& $word 0 20
        $step={ param([int]$t,[uint32]$next) for([int]$p=0;$p -lt $this.Phases.Length;$p++){ [long]$i=([long]$next-$given-$this.Phases[$p].At[$t])/32; if($i -ge 0 -and $i -lt $this.Phases[$p].Count[$t]){ return "step $i of $($this.Phases[$p].Count[$t])$($this.Phases.Length -gt 1 ? " in phase $($p+1)" : ''), $($this.Routines[[Array]::IndexOf($this.Where,[BitConverter]::ToUInt32($linked,[int]($this.Phases[$p].At[$t]+32*$i+4)))])" } }; 'a step in no list of its own' }
        [uint32]$alone=& $word 6 60; if($this.Once -and ![BitConverter]::ToInt64($page,1016)){ [long]$i=([long]$alone-$given-$this.Once[0])/32; return "The job stopped at step $i of $($this.Once[1]) of what is done once, before the other threads started." }
        $why=[int[]]::new($this.Threads); $on=[int[]]::new($this.Threads); $say=[string[]]::new($this.Threads)
        for([int]$t=0;$t -lt $this.Threads;$t++){ $why[$t]=[int](& $word $t 36); $on[$t]=-1
            if($why[$t]){ $on[$t]=[int](((& $word $t 44)-$from)/128)-1; $say[$t]="Thread $t left at $(& $step $t ((& $word $t 40)-32)): thread $($on[$t]) had to say $(& $word $t 48) and had said $(& $word $t 52)$($why[$t] -eq 1 ? "; it gave up after $([Math]::Round($this.Patience/[StepRunner]::Second,2)) s" : '')." }
            else{ $say[$t]="Thread $t was last at $(& $step $t (& $word $t 60))$((& $word $t 12) -or !$t ? '' : ', and has not come out of it')." } }
        # From the thread that gave up to the one it waited for, and on, until one that waited for nobody, or a ring.
        [int]$at=[Array]::IndexOf($why,1); $path=[Collections.Generic.List[int]]::new(); while($at -ge 0 -and $at -lt $this.Threads -and !$path.Contains($at)){ $path.Add($at); $at=$on[$at] }; $path.Reverse(); for([int]$t=0;$t -lt $this.Threads;$t++){ if(!$path.Contains($t)){ $path.Add($t) } }
        [string]$start=if($end -eq 2){ $at -ge 0 ? "Given up: the threads wait for each other in a ring." : 'Given up.' }else{ 'The job did not reach its end.' }; return (@($start)+@(foreach($t in $path){ $say[$t] })) -join "`n"
    }
}
