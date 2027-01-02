# Several programs (StepProgram.ps1) one after the other in one call, each with its own threads and its own map of fast memory. Their labels get a prefix each, so that they can stand in one library.
# PSC compiles it behind StepProgram.ps1. The naming and the far jumps are RecurrentLayer.Program.ps1's, which had them first.
class JoinedProgram : StepProgram {
    # the call's own record: word 44 is the last part's that ran, 176 which wait gave up in it, 48 which part that was, 1 and up, and from 52 on at how many ticks since the beginning each one ended; words 0 and 8 are the whole call's ticks
    static [int] $PartAt = 48
    [Collections.Generic.List[hashtable]]$Jobs_ = [Collections.Generic.List[hashtable]]::new(); [Collections.Generic.List[hashtable]]$Starts_ = [Collections.Generic.List[hashtable]]::new()
    JoinedProgram([bool]$Emulate) : base($Emulate, $false, $false) { }
    # the call begins: r20 the input, r21 what is given, r23 the output; each part keeps r16 to r27
    [void] Begin() { $this.K.Steps.Add(@{ Op = 'label'; Name = 'connected_job' }); $this.K.Enter() }
    [void] Run([string]$by) { $this.K.Steps.Add(@{ Op = 'call-direct'; Label = "${by}connected_job" }) }
    [void] Finish() { $this.K.Leave(); [int]$head = $this.K.Steps.Count; foreach ($one in $this.Starts_) { $one.At = [int]$one.At + $head; $this.Wired.Add($one) }; $this.K.Steps.AddRange($this.Jobs_) }
    # back to the call's own record, $from bytes before the part's: how the part ended, which one it was, and the time. r1 is how it ended
    [void] After([int]$from, [int]$part) { $this.Get(1, 23, 44); $this.Get(2, 23, 176); if ($from) { $this.Put(23, 23, 0 - $from); $this.Keep(1, 23, 44); $this.Keep(2, 23, 176) }; $this.Imm(2, $part); $this.Keep(2, 23, [JoinedProgram]::PartAt); $this.K.Steps.Add(@{ Op = 'hwticks'; d = 2 }); $this.K.Store('store-d', 2, 23, 8); $this.Get(4, 23, 0); $this.K.R3('sub', 2, 2, 4); $this.Keep(2, 23, [JoinedProgram]::PartAt + 4 * $part) }
    # a program into this one: every label of it gets $by in front
    [void] Take([StepProgram]$made, [string]$by) {
        [Collections.Generic.HashSet[string]]$names = [Collections.Generic.HashSet[string]]::new(); [JoinedProgram]::Names($made.K.Steps.ToArray(), $names); foreach ($part in $made.Parts) { [JoinedProgram]::Names([hashtable[]]$part.Steps, $names) }
        [int]$from = $this.Jobs_.Count; foreach ($one in $made.Wired) { [string]$to = [string]$one.To; if ($names.Contains($to)) { $to = $by + $to }; [int]$at = [int]$one.At + $from; $this.Starts_.Add(@{ At = $at; To = $to }) }
        [string]$own = $by + 'job'; $this.Jobs_.AddRange([JoinedProgram]::Renamed($made.K.Steps.ToArray(), $by, $names, $own))
        foreach ($part in $made.Parts) { [string]$name = $by + [string]$part.Name; [Collections.Generic.List[hashtable]]$list = [JoinedProgram]::Renamed([hashtable[]]$part.Steps, $by, $names, $name); [hashtable[]]$steps = $list.ToArray(); [string]$mode = [string]$part.Mode; $this.Parts.Add(@{ Name = $name; Mode = $mode; Steps = $steps }) }
        $this.Multiplies += $made.Multiplies
    }
    static [void] Names([hashtable[]]$steps, [Collections.Generic.HashSet[string]]$names) { foreach ($step in $steps) { if ([string]$step.Op -ceq 'label') { [void]$names.Add([string]$step.Name) } } }
    # A conditional branch reaches 64 KB, and a program's routines and its job jump to each other, which in one library is too far for some. Each such jump goes by a call, which reaches 8 MB, from a place at the end of its own routine.
    # Nothing that is jumped to this way returns (the engine of the stand-ins, and a thread's way out), so what a call leaves in r31 doesn't matter.
    static [Collections.Generic.List[hashtable]] Renamed([hashtable[]]$steps, [string]$by, [Collections.Generic.HashSet[string]]$names, [string]$own) {
        [Collections.Generic.HashSet[string]]$inside = [Collections.Generic.HashSet[string]]::new(); [JoinedProgram]::Names($steps, $inside); [Collections.Generic.List[string]]$far = [Collections.Generic.List[string]]::new(); [Collections.Generic.List[hashtable]]$out = [Collections.Generic.List[hashtable]]::new()
        foreach ($step in $steps) {
            [hashtable]$one = [hashtable]$step.Clone(); if ($one.ContainsKey('Name')) { [string]$name = [string]$one.Name; if ($names.Contains($name)) { $one.Name = "$by$name" } }
            if ($one.ContainsKey('Label')) { [string]$to = [string]$one.Label; if ([string]$one.Op -ceq 'jump-p' -and !$inside.Contains($to)) { if (!$far.Contains($to)) { $far.Add($to) }; $one.Label = "${own}_to_$to" } elseif ($names.Contains($to)) { $one.Label = "$by$to" } }; $out.Add($one)
        }
        foreach ($to in $far) { $out.Add(@{ Op = 'label'; Name = "${own}_to_$to" }); $out.Add(@{ Op = 'call-direct'; Label = "$by$to" }) }; return $out
    }
}
