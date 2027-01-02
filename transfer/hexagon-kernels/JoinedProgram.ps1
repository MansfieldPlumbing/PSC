# Several programs (StepProgram.ps1) one after the other in one call, each with its own threads and its own map of fast memory. Their labels get a prefix each, so that they can stand in one library.
# PSC compiles it behind StepProgram.ps1. The naming and the far jumps are RecurrentLayer.Program.ps1's, which had them first.
class JoinedProgram : StepProgram {
    # the call's own record: word 44 is the last part's that ran, 176 which wait gave up in it, 48 which part that was, 1 and up, and from 52 on at how many ticks since the beginning each one ended; words 0 and 8 are the whole call's ticks
    static [int] $PartAt = 48
    [Collections.Generic.List[hashtable]]$Jobs_ = [Collections.Generic.List[hashtable]]::new(); [Collections.Generic.List[hashtable]]$Starts_ = [Collections.Generic.List[hashtable]]::new()
    JoinedProgram([bool]$Emulate) : base($Emulate, $false, $false) { }
    # ONE CREW OF THREADS for the whole call. Without it each part makes its own threads and waits until they have left, 35 us for five on the phone, and a block of 128 rows has 176 parts. With CrewMany the call makes that many threads once (Hire),
    # and they wait between two parts. The parts stay as they are: where they ask QuRT for a thread, for its end or to leave, they call the three routines of CrewParts. Set CrewMany before Take, in the programs inside this one too.
    # CrewAt: where the crew's memory begins in the call's output, CrewBytes(many) bytes: 16,384 a thread on such a line, with its words (0 how many jobs it was given, 4 how many are done, 8 the stack where a job begins, 12 leave, 16 has left,
    # 32 and 40 a job's start and word, by turns), QuRT's words, and its stack. A thread can be given its next job while it's still at the last one:
    # a thread's number, as a part keeps it, is its place in the crew and eight times which of its jobs it was, and the wait for it ends with that job. So a part can begin before the one in front of it is joined, but not two before.
    # Word 88 of the call's record: the crew's first line; 92 how many of it have a job of the part that runs. Word 104 of each part's own record: the call's record, which its first thread finds in r22.
    [int]$CrewMany; [long]$CrewAt; static [int] $CrewLine = 88; static [int] $CrewHired = 92; static [int] $CrewWord = 104; static [int] $CrewBytes = 16384
    static [long] CrewRoom([int]$many) { return [JoinedProgram]::CrewBytes * ($many + 1) }
    hidden static [string] CrewCall([string]$import) { if ($import -ceq 'qurt_thread_create') { return 'call_crew_give' }; if ($import -ceq 'qurt_thread_join') { return 'call_crew_done' }; if ($import -ceq 'qurt_thread_exit') { return 'call_crew_out' }; return '' }
    # the crew is made; r23 the call's record. r16 and r17 are lost
    [void] Hire() {
        $this.Put(1, 23, $this.CrewAt + [JoinedProgram]::CrewBytes - 1); $this.Imm(2, -[JoinedProgram]::CrewBytes); $this.K.R3('and', 16, 1, 2); $this.Keep(16, 23, [JoinedProgram]::CrewLine); $this.Imm(1, 0); $this.Keep(1, 23, [JoinedProgram]::CrewHired); $this.Mov(17, 16)
        for ([int]$n = 0; $n -lt $this.CrewMany; $n++) {
            $this.Imm(1, 0); for ([int]$o = 0; $o -lt 128; $o += 4) { $this.Keep(1, 17, $o) }
            if ($this.Emulate) { $this.Imm(0, 0x50F00); $this.Put(1, 17, [JoinedProgram]::CrewBytes - 256); for ([int]$r = 2; $r -le 5; $r++) { $this.Imm($r, 0) }; $this.Imm(6, 220); $this.Tell(); $this.System(1); $this.Mov(1, 0); $this.IfMoreThan(1, 0, "hired$n"); $this.Mov(0, 17); $this.Goto('crew_member'); $this.Label("hired$n") }
            else { $this.Imm(1, 0x007F0000L); $this.Keep(1, 17, 80); $this.Imm(1, 0xFFFEFF00L); $this.Keep(1, 17, 84); $this.Imm(1, [JoinedProgram]::CrewBytes - 512); $this.Keep(1, 17, 88); $this.Put(1, 17, 256); $this.Keep(1, 17, 92); $this.Tell(); $this.Mov(0, 17, 48); $this.Mov(1, 17, 64); $this.Mov(3, 17); $this.Far(2, 'crew_member'); $this.Import('qurt_thread_create') }
            $this.Put(17, 17, [JoinedProgram]::CrewBytes)
        }
        $this.Goto('crew_made')
        # a thread of the crew, r16 its line; r17 how often it has looked. A job begins with its word in r0, as QuRT gives it, and ends by crew_out, from wherever its stack stands then
        $this.Label('crew_member'); $this.Mov(16, 0); $this.Keep(29, 16, 8); $this.Imm(17, 0)
            $this.Label('crew_look'); $this.Get(1, 16, 0); $this.Get(2, 16, 4); $this.IfMore(1, 2, 'crew_go'); $this.Get(1, 16, 12); $this.IfMoreThan(1, 0, 'crew_leave'); $this.Mov(17, 17, 1); $this.IfMoreThan(17, 134217728, 'crew_leave'); $this.Breathe(); $this.Goto('crew_look')
            $this.Label('crew_go'); $this.Tell(); $this.Imm(3, 1); $this.K.R3('and', 2, 2, 3); $this.Left(2, 2, 3); $this.Sum(2, 2, 16); $this.Get(3, 2, 32); $this.Get(0, 2, 36); $this.K.Steps.Add(@{ Op = 'callr'; s = 3 })
            $this.Label('crew_out'); $this.Imm(1, -[JoinedProgram]::CrewBytes); $this.K.R3('and', 16, 29, 1); $this.Get(29, 16, 8); $this.Imm(17, 0); $this.Tell(); $this.Get(1, 16, 4); $this.Mov(1, 1, 1); $this.Keep(1, 16, 4); $this.Goto('crew_look')
            $this.Label('crew_leave'); $this.Tell(); $this.Imm(1, 1); $this.Keep(1, 16, 16); $this.Imm(0, 0); if ($this.Emulate) { $this.Imm(6, 93); $this.System(1) } else { $this.Import('qurt_thread_exit') }
        $this.Label('crew_made')
    }
    # the crew leaves, at the end of the call: r23 the call's record. r16 and r17 are lost
    [void] Dismiss() {
        $this.Get(16, 23, [JoinedProgram]::CrewLine); $this.Tell(); for ([int]$n = 0; $n -lt $this.CrewMany; $n++) { $this.Put(2, 16, [JoinedProgram]::CrewBytes * $n); $this.Imm(1, 1); $this.Keep(1, 2, 12) }; $this.Mov(17, 16)
        for ([int]$n = 0; $n -lt $this.CrewMany; $n++) {
            if ($this.Emulate) { $this.Label("crew_stays$n"); $this.Breathe(); $this.Get(1, 17, 16); $this.IfMoreThan(1, 0, "crew_left$n"); $this.Goto("crew_stays$n"); $this.Label("crew_left$n") } else { $this.Get(0, 17, 48); $this.Mov(1, 17, 52); $this.Import('qurt_thread_join') }
            $this.Put(17, 17, [JoinedProgram]::CrewBytes)
        }
    }
    # What a part's first thread calls, r23 the part's record. crew_give: as qurt_thread_create, r0 where the thread's number goes, r2 its start, r3 its word. crew_done: as qurt_thread_join, r0 the number; it waits as long as a part's own waits do, and
    # then says so in word 176 and lets the thread be
    [void] CrewParts() {
        $this.Open('crew_give', 'Plain'); $this.Get(4, 23, [JoinedProgram]::CrewWord); $this.Get(5, 4, [JoinedProgram]::CrewLine); $this.Get(6, 4, [JoinedProgram]::CrewHired); $this.Mov(7, 6, 1); $this.Keep(7, 4, [JoinedProgram]::CrewHired); $this.IfMoreThan(6, $this.CrewMany - 1, 'crew_again'); $this.Goto('crew_first'); $this.Label('crew_again'); $this.Mov(6, 6, -$this.CrewMany); $this.Label('crew_first'); $this.Left(7, 6, 14); $this.Sum(7, 7, 5)
            $this.Get(8, 7, 0); $this.Imm(9, 1); $this.K.R3('and', 9, 8, 9); $this.Left(9, 9, 3); $this.Sum(9, 9, 7); $this.Keep(2, 9, 32); $this.Keep(3, 9, 36); $this.Mov(8, 8, 1); $this.Left(9, 8, 3); $this.Sum(9, 9, 6); $this.Keep(9, 0, 0); $this.Tell(); $this.Keep(8, 7, 0); $this.Imm(0, 0); $this.K.Op('return'); $this.Close()
        $this.Open('crew_done', 'Plain'); $this.K.Enter(); $this.Get(4, 23, [JoinedProgram]::CrewWord); $this.Get(5, 4, [JoinedProgram]::CrewLine); $this.Get(1, 4, [JoinedProgram]::CrewHired); $this.Mov(1, 1, -1); $this.Keep(1, 4, [JoinedProgram]::CrewHired); $this.K.I('lsr-i', 18, 0, 3); $this.Imm(1, 7); $this.K.R3('and', 16, 0, 1); $this.Left(16, 16, 14); $this.Sum(16, 16, 5); $this.Imm(17, 0)
            $this.Label('crew_busy'); $this.Get(2, 16, 4); $this.IfMore(18, 2, 'crew_still'); $this.Goto('crew_free'); $this.Label('crew_still'); $this.Mov(17, 17, 1); $this.IfMoreThan(17, 33554432, 'crew_lost'); $this.Breathe(); $this.Goto('crew_busy')
            $this.Label('crew_lost'); $this.Imm(1, 98); $this.Keep(1, 23, 176); $this.Label('crew_free'); $this.Tell(); $this.Imm(0, 0); $this.K.Leave(); $this.Close()
    }
    # A part that makes its own threads, made ready for the crew: its first thread puts the call's record, r22 when it begins, into its own, where nothing else may stand
    hidden [hashtable[]] Crewed([StepProgram]$made) {
        [Collections.Generic.List[hashtable]]$steps = [Collections.Generic.List[hashtable]]::new([hashtable[]]$made.K.Steps.ToArray()); [int]$gives = 0; [int]$uses = 0
        foreach ($step in $steps) { if ([string]$step.Op -ceq 'got-call' -and [string]$step.Import -ceq 'qurt_thread_create') { $gives++ }; if ($step.ContainsKey('Offset') -and [int]$step.Offset -eq [JoinedProgram]::CrewWord -and $step.ContainsKey('s') -and [int]$step.s -eq 23) { $uses++ } }
        foreach ($part in $made.Parts) { foreach ($step in [hashtable[]]$part.Steps) { if ($step.ContainsKey('Offset') -and [int]$step.Offset -eq [JoinedProgram]::CrewWord -and $step.ContainsKey('s') -and [int]$step.s -eq 23) { $uses++ } } }
        if (!$gives) { return $steps.ToArray() }; if ($gives -gt $this.CrewMany) { throw "A part wants $gives threads, and the crew has $($this.CrewMany)." }; if ($uses) { throw "A part uses word $([JoinedProgram]::CrewWord) of its record." }
        if ([string]$steps[0].Op -cne 'label') { throw 'A part does not begin with its label.' }; [StepList]$one = [StepList]::new('crew'); $one.Store('store', 22, 23, [JoinedProgram]::CrewWord); $steps.Insert(1, $one.Steps[0]); return $steps.ToArray()
    }
    # the call begins: r20 the input, r21 what is given, r23 the output; each part keeps r16 to r27
    [void] Begin() { $this.K.Steps.Add(@{ Op = 'label'; Name = 'connected_job' }); $this.K.Enter() }
    [void] Run([string]$by) { $this.K.Steps.Add(@{ Op = 'call-direct'; Label = "${by}connected_job" }) }
    [void] Finish() { $this.K.Leave(); [int]$head = $this.K.Steps.Count; foreach ($one in $this.Starts_) { $one.At = [int]$one.At + $head; $this.Wired.Add($one) }; $this.K.Steps.AddRange($this.Jobs_) }
    # back to the call's own record, $from bytes before the part's: how the part ended, which one it was, and the time. r1 is how it ended
    [void] After([int]$from, [int]$part) { $this.Get(1, 23, 44); $this.Get(2, 23, 176); if ($from) { $this.Put(23, 23, 0 - $from); $this.Keep(1, 23, 44); $this.Keep(2, 23, 176) }; $this.Imm(2, $part); $this.Keep(2, 23, [JoinedProgram]::PartAt); $this.K.Steps.Add(@{ Op = 'hwticks'; d = 2 }); $this.K.Store('store-d', 2, 23, 8); $this.Get(4, 23, 0); $this.K.R3('sub', 2, 2, 4); $this.Keep(2, 23, [JoinedProgram]::PartAt + 4 * $part) }
    # a program into this one: every label of it gets $by in front
    [void] Take([StepProgram]$made, [string]$by) {
        [Collections.Generic.HashSet[string]]$names = [Collections.Generic.HashSet[string]]::new(); [JoinedProgram]::Names($made.K.Steps.ToArray(), $names); foreach ($part in $made.Parts) { [JoinedProgram]::Names([hashtable[]]$part.Steps, $names) }
        [hashtable[]]$job = $made.K.Steps.ToArray(); if ($this.CrewMany -and $made -isnot [JoinedProgram]) { $job = $this.Crewed($made) }; [int]$more = $job.Length - $made.K.Steps.Count
        [int]$from = $this.Jobs_.Count + $more; foreach ($one in $made.Wired) { [string]$to = [string]$one.To; if ($names.Contains($to)) { $to = $by + $to }; [int]$at = [int]$one.At + $from; $this.Starts_.Add(@{ At = $at; To = $to }) }
        [string]$own = $by + 'job'; $this.Jobs_.AddRange([JoinedProgram]::Renamed($job, $by, $names, $own, $this.CrewMany -gt 0))
        foreach ($part in $made.Parts) { [string]$name = $by + [string]$part.Name; [Collections.Generic.List[hashtable]]$list = [JoinedProgram]::Renamed([hashtable[]]$part.Steps, $by, $names, $name, $this.CrewMany -gt 0); [hashtable[]]$steps = $list.ToArray(); [string]$mode = [string]$part.Mode; $this.Parts.Add(@{ Name = $name; Mode = $mode; Steps = $steps }) }
        $this.Multiplies += $made.Multiplies
    }
    static [void] Names([hashtable[]]$steps, [Collections.Generic.HashSet[string]]$names) { foreach ($step in $steps) { if ([string]$step.Op -ceq 'label') { [void]$names.Add([string]$step.Name) } } }
    # A conditional branch reaches 64 KB, and a program's routines and its job jump to each other, which in one library is too far for some. Each such jump goes by a call, which reaches 8 MB, from a place at the end of its own routine.
    # Nothing that is jumped to this way returns (the engine of the stand-ins, and a thread's way out), so what a call leaves in r31 doesn't matter.
    static [Collections.Generic.List[hashtable]] Renamed([hashtable[]]$steps, [string]$by, [Collections.Generic.HashSet[string]]$names, [string]$own, [bool]$crew) {
        [Collections.Generic.HashSet[string]]$inside = [Collections.Generic.HashSet[string]]::new(); [JoinedProgram]::Names($steps, $inside); [Collections.Generic.List[string]]$far = [Collections.Generic.List[string]]::new(); [Collections.Generic.List[hashtable]]$out = [Collections.Generic.List[hashtable]]::new()
        foreach ($step in $steps) {
            [hashtable]$one = [hashtable]$step.Clone(); if ($crew -and [string]$one.Op -ceq 'got-call') { [string]$routine = [JoinedProgram]::CrewCall([string]$one.Import); if ($routine) { $out.Add(@{ Op = 'call-direct'; Label = $routine }); continue } }
            if ($one.ContainsKey('Name')) { [string]$name = [string]$one.Name; if ($names.Contains($name)) { $one.Name = "$by$name" } }
            if ($one.ContainsKey('Label')) { [string]$to = [string]$one.Label; if ([string]$one.Op -ceq 'jump-p' -and !$inside.Contains($to)) { if (!$far.Contains($to)) { $far.Add($to) }; $one.Label = "${own}_to_$to" } elseif ($names.Contains($to)) { $one.Label = "$by$to" } }; $out.Add($one)
        }
        foreach ($to in $far) { $out.Add(@{ Op = 'label'; Name = "${own}_to_$to" }); $out.Add(@{ Op = 'call-direct'; Label = "$by$to" }) }; return $out
    }
}
