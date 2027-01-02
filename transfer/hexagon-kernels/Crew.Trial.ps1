# The crew of threads (JoinedProgram.ps1) tried by itself in QEMU, with Linux threads: two small parts, which ask for their threads as the line programs do on the phone, run by turns, each call of a part with other numbers.
# Every thread adds its own word to its own place of the output as often as it is called, and leaves from deeper in its stack than it began, as the hands do. PSC compiles it behind ProgramRunner.ps1.

# A part with $Many threads. r20 how much a thread adds, r23 its record: from 1,024 on a place of 16 bytes for each thread: what it has added so far, and its word; the threads' numbers from 768 on
class CrewStage : StepProgram {
    [int]$Many
    CrewStage([int]$Many) : base($true, $false, $false) {
        $this.Many = $Many; $this.Words = @{}; $this.K.Steps.Add(@{ Op = 'label'; Name = 'connected_job' }); $this.K.Enter(); $this.Imm(0, 0); $this.Keep(0, 23, 44); $this.Keep(0, 23, 176)
        for ([int]$w = 0; $w -lt $Many; $w++) { $this.Put(3, 23, 1024 + 16 * $w); $this.Put(1, 20, $w); $this.Keep(1, 3, 4); $this.Put(0, 23, 768 + 4 * $w); $this.Far(2, 'hand'); $this.Mov(1, 23); $this.Tell(); $this.Import('qurt_thread_create') }
        for ([int]$w = 0; $w -lt $Many; $w++) { $this.Get(0, 23, 768 + 4 * $w); $this.Put(1, 23, 788); $this.Import('qurt_thread_join') }
        $this.Imm(1, 1); $this.Get(2, 23, 176); $this.Sum(1, 1, 2); $this.Keep(1, 23, 44); $this.K.Leave()
        $this.Label('hand'); $this.K.Steps.Add(@{ Op = 'allocframe'; Bytes = 16 }); $this.Mov(16, 0); $this.K.Steps.Add(@{ Op = 'allocframe'; Bytes = 512 }); $this.Get(1, 16, 0); $this.Get(2, 16, 4); $this.Call('add_up'); $this.Tell(); $this.Keep(1, 16, 0); $this.Imm(0, 0); $this.Import('qurt_thread_exit')
        $this.Open('add_up', 'Plain'); $this.K.Enter(); $this.Imm(17, 200); $this.Label('wait_some'); $this.Mov(17, 17, -1); $this.IfMoreThan(17, 0, 'wait_some'); $this.Sum(1, 1, 2); $this.K.Leave(); $this.Close()
    }
}
# The call: $Rounds times a part of five threads and one of three, whose records stand at 65,536 and 131,072 of the output
class CrewCall : JoinedProgram {
    CrewCall([int]$Rounds) : base($true) {
        $this.CrewMany = 5; $this.CrewAt = 196608; [CrewStage]$a = [CrewStage]::new(5); $this.Take($a, 'a_'); [CrewStage]$b = [CrewStage]::new(3); $this.Take($b, 'b_')
        $this.Begin(); foreach ($at in [int[]]@(65536, 131072)) { $this.Put(1, 23, $at + 1024); $this.Imm(2, 0); for ([int]$o = 0; $o -lt 128; $o += 4) { $this.Keep(2, 1, $o) } }
        $this.Hire(); $this.Mov(22, 23); $this.Imm(19, 1); $this.Label('round'); foreach ($one in [string[]]@('a_', 'b_')) { $this.Put(23, 22, $one -ceq 'a_' ? 65536 : 131072); $this.Mov(20, 19); $this.Run($one); $this.Get(1, 23, 44); $this.Mov(23, 22); $this.Keep(1, 23, 44); $this.IfIs(1, 1, "$($one)right"); $this.Goto('gone'); $this.Label("$($one)right") }
        $this.Mov(19, 19, 1); $this.IfMoreThan(19, $Rounds, 'gone'); $this.Goto('round'); $this.Label('gone'); $this.Dismiss(); $this.CrewParts(); $this.Finish()
    }
}
class CrewTrial {
    static [string] Run([string]$folder, [string]$qemu, [int]$rounds) {
        [CrewCall]$program = [CrewCall]::new($rounds); [int]$size = 196608 + [int][JoinedProgram]::CrewRoom(5); [ProgramRunner]$runner = [ProgramRunner]::new($folder, $qemu, 100, 88675123); [byte[]]$all = $runner.Run($program, [byte[]]::new(128), [byte[]]::new(4096), $size, 196608, 4096)
        if ([BitConverter]::ToInt32($all, 44) -ne 1) { throw "The crew's call ended with $([BitConverter]::ToInt32($all, 44))." }; [int]$sum = $rounds * ($rounds + 1) / 2
        foreach ($part in [int[][]]@([int[]]@(65536, 5), [int[]]@(131072, 3))) { for ([int]$w = 0; $w -lt $part[1]; $w++) { [int]$is = [BitConverter]::ToInt32($all, $part[0] + 1024 + 16 * $w); if ($is -ne $sum + $rounds * $w) { throw "Thread $w of the part of $($part[1]) added up to $is and not to $($sum + $rounds * $w)." } } }
        if ([BitConverter]::ToInt32($all, [JoinedProgram]::CrewHired)) { throw 'Somebody of the crew is still counted as hired.' }; return "one crew of five threads, $(2 * $rounds) parts: every thread's sum is right, $($runner.Took.ToString('0.0')) s in QEMU"
    }
}
