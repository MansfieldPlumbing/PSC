# A whole recurrent layer of Bonsai 2.5 27B in one call, or its attention half: the tables and the recurrence (RecurLine.Program.ps1), out_proj on what they left (OutLine.Program.ps1), and the feed-forward half behind it
# (FeedLine.Program.ps1). One after the other, each with its own threads and its own fast memory, so that nothing of the three changes. Running them into each other is not done.
# PSC compiles it behind those files (README.md).
#
# Buffers: 1: as the recurrence's: x, its words, the filter's three rows, the 48 tables. 2, from 4,096: the recurrence's record, from Given() out_proj's, and from GivenFeed() the arena of the feed-forward half. 4: the recurrence's output (its
# record, the digests, what goes on to out_proj, the 48 tables), from Second() out_proj's (its record, digests, and from 8,192 x1), and from Third() the feed-forward half's (its record, digests, and from 22,528 or 8,192 on as its own file says, x2).
# Record word 44 is the last stage's that ran, word 176 tells which wait gave up in it, word 48 which stage that was, 1 to 3, words 52, 56 and 60 at how many ticks since the beginning each stage ended, and words 0 and 8 are the whole call's ticks.
class RecurrentLayer {
    static [int] $Stage = 48
    static [int] Given() { return ([TablesCall]::Given() + 4095) -band -4096 }
    static [int] GivenFeed() { return ([RecurrentLayer]::Given() + [OutCall]::Given() + 4095) -band -4096 }
    static [int] Second([int]$groups, [bool]$emulate) { return ([TablesCall]::Output() + [RecurCall]::TableBytes * ($groups + 1) + 32768 + [RecurCall]::CachedBytes + 4095) -band -4096 }
    static [int] Third([int]$groups, [bool]$emulate) { return ([RecurrentLayer]::Second($groups, $emulate) + [OutCall]::Output($groups) + ($emulate ? 65536 : 0) + 4095) -band -4096 }
    static [int] InputBytes([int]$groups) { return $groups * [TablesCall]::XBytes + 128 + [TablesCall]::KeptBytes + [RecurCall]::TableBytes }
}
class RecurrentLayerProgram : StepProgram {
    [int]$Groups; [bool]$Whole; [bool]$Stepped; [long]$VtcmBytes; [long]$Written; [long]$Used; [int]$Clean = 32; [bool]$Cached; [bool]$Direct
    # $Whole: with the feed-forward half; $Deep is that half's (two tiles at once)
    RecurrentLayerProgram([int]$Groups, [bool]$Whole, [bool]$Deep, [long]$VtcmBytes, [bool]$Emulate, [bool]$Stepped) : base($Emulate, $false, $false) { $this.Groups = $Groups; $this.Whole = $Whole; $this.Stepped = $Stepped; $this.Apart = $Deep ? 1 : 0; $this.VtcmBytes = $VtcmBytes }
    [long] OutputBytes() { return $this.Written }
    [void] Build() {
        [int]$second = [RecurrentLayer]::Second($this.Groups, $this.Emulate); [int]$third = [RecurrentLayer]::Third($this.Groups, $this.Emulate)
        # the simulator's copies of what the hands write back: behind everything, the heads and then x1
        [long]$shadow = 0; [long]$shadow1 = 0; if ($this.Emulate) { [long]$end = ($third + [LineCall]::Output($this.Groups) + 65536 + 4095) -band -4096; $shadow = $end - [TablesCall]::Output(); $shadow1 = $end + $this.Groups * [OutCall]::EBytes - $second }
        [RecurLineProgram]$a = [RecurLineProgram]::new($this.Groups, 32, 8, 4, 4, $this.VtcmBytes, $true, $this.Emulate, $false, $false, $this.Stepped); $a.Clean = $this.Clean; $a.Shadow = $shadow; $a.Cached = $this.Cached; if ($this.Direct) { $a.SetDirect() }; $a.Build(); if ($a.OutputBytes() -gt $second) { throw "The recurrence writes $($a.OutputBytes()) bytes, and out_proj begins at $second." }
        [OutLineProgram]$b = [OutLineProgram]::new($this.Groups, 4, 8, 4, $this.VtcmBytes, [TablesCall]::Output() + $shadow - $second, $this.Emulate, $false, $false); if ($this.Whole) { $b.Clean = $this.Clean; if ($this.Emulate) { $b.Shadow = $shadow1 - 8192 } }; $b.Build(); $this.Written = $second + $b.OutputBytes(); if ($this.Whole -and $this.Written -gt $third) { throw "out_proj writes up to $($this.Written), and the feed-forward half begins at $third." }
        $this.Used = [Math]::Max([long]$a.Fast.End, [long]$b.Fast.End)
        [Collections.Generic.List[hashtable]]$jobs = [Collections.Generic.List[hashtable]]::new(); [Collections.Generic.List[hashtable]]$starts = [Collections.Generic.List[hashtable]]::new()
        $this.Take($a, 't_', $jobs, $starts); $this.Take($b, 'o_', $jobs, $starts)
        if ($this.Whole) { [FeedLineProgram]$c = [FeedLineProgram]::new($this.Groups, 4, 8, 4, $this.VtcmBytes, $this.Emulate, $false, $false, $false, $this.Apart -eq 1); $c.Build(); $this.Used = [Math]::Max($this.Used, [long]$c.Fast.End); $this.Written = $third + [LineCall]::Output($this.Groups) + ($this.Emulate ? 65536 : 0); $this.Take($c, 'f_', $jobs, $starts) }
        if ($this.Emulate) { $this.Written = $second + $shadow1 + $this.Groups * [OutCall]::XBytes + 4096 }
        # the call itself. r20 the input, r21 what is given, r23 the output; each stage keeps r16 to r27
        $this.K.Steps.Add(@{ Op = 'label'; Name = 'connected_job' }); $this.K.Enter(); $this.K.Steps.Add(@{ Op = 'call-direct'; Label = 't_connected_job' }); $this.Imm(1, 1); $this.Keep(1, 23, [RecurrentLayer]::Stage); $this.Clock(1); $this.Get(1, 23, 44); $this.IfIs(1, 1, 'second'); $this.K.Leave()
        $this.Label('second'); $this.Put(21, 21, [RecurrentLayer]::Given()); $this.Put(23, 23, $second); $this.K.Steps.Add(@{ Op = 'call-direct'; Label = 'o_connected_job' }); $this.After($second, 2)
        if ($this.Whole) {
            $this.IfIs(1, 1, 'third'); $this.K.Leave()
            # x1 stands where out_proj wrote it, and behind it, where that stage's stacks were, go the words that the feed-forward half looks for: digests, the layer, tiles ahead
            $this.Label('third'); $this.Put(21, 21, [RecurrentLayer]::GivenFeed() - [RecurrentLayer]::Given()); $this.Put(2, 20, $this.Groups * [TablesCall]::XBytes); $this.Put(20, 23, $second + ($this.Emulate ? $shadow1 : 8192)); $this.Put(3, 20, $this.Groups * [TablesCall]::XBytes)
            foreach ($o in [int[]]@(4, 8, 12)) { $this.Get(4, 2, $o); $this.Keep(4, 3, $o) }; $this.Put(23, 23, $third); $this.K.Steps.Add(@{ Op = 'call-direct'; Label = 'f_connected_job' }); $this.After($third, 3)
        }
        $this.K.Leave(); [int]$head = $this.K.Steps.Count; foreach ($one in $starts) { $one.At = [int]$one.At + $head; $this.Wired.Add($one) }; $this.K.Steps.AddRange($jobs)
    }
    # back to the call's own record: how the stage ended, which one it was, and the time
    hidden [void] After([int]$from, [int]$stage) { $this.Get(1, 23, 44); $this.Get(2, 23, 176); $this.Put(23, 23, 0 - $from); $this.Keep(1, 23, 44); $this.Keep(2, 23, 176); $this.Imm(2, $stage); $this.Keep(2, 23, [RecurrentLayer]::Stage); $this.Clock($stage) }
    hidden [void] Clock([int]$stage) { $this.K.Steps.Add(@{ Op = 'hwticks'; d = 2 }); $this.K.Store('store-d', 2, 23, 8); $this.Get(4, 23, 0); $this.K.R3('sub', 2, 2, 4); $this.Keep(2, 23, [RecurrentLayer]::Stage + 4 * $stage) }
    # A program into this one, every label of it under another name, so that several can stand in one library. $jobs its first thread's steps, $starts where its threads' starts stand
    hidden [void] Take([StepProgram]$made, [string]$by, [Collections.Generic.List[hashtable]]$jobs, [Collections.Generic.List[hashtable]]$starts) {
        [Collections.Generic.HashSet[string]]$names = [Collections.Generic.HashSet[string]]::new(); [RecurrentLayerProgram]::Names($made.K.Steps.ToArray(), $names); foreach ($part in $made.Parts) { [RecurrentLayerProgram]::Names([hashtable[]]$part.Steps, $names) }
        [int]$from = $jobs.Count; foreach ($one in $made.Wired) { [string]$to = [string]$one.To; if ($names.Contains($to)) { $to = $by + $to }; [int]$at = [int]$one.At + $from; $starts.Add(@{ At = $at; To = $to }) }
        [string]$own = $by + 'job'; $jobs.AddRange([RecurrentLayerProgram]::Renamed($made.K.Steps.ToArray(), $by, $names, $own))
        foreach ($part in $made.Parts) { [string]$name = $by + [string]$part.Name; [Collections.Generic.List[hashtable]]$list = [RecurrentLayerProgram]::Renamed([hashtable[]]$part.Steps, $by, $names, $name); [hashtable[]]$steps = $list.ToArray(); [string]$mode = [string]$part.Mode; $this.Parts.Add(@{ Name = $name; Mode = $mode; Steps = $steps }) }
        $this.Multiplies += $made.Multiplies
    }
    static [void] Names([hashtable[]]$steps, [Collections.Generic.HashSet[string]]$names) { foreach ($step in $steps) { if ([string]$step.Op -ceq 'label') { [void]$names.Add([string]$step.Name) } } }
    # A conditional branch reaches 64 KB, and a program's routines and its job jump to each other, which in one library is too far for some. Each such jump goes by a call, which reaches 8 MB, from a place at the end of its own routine.
    # Nothing that is jumped to this way returns (the engine of the stand-ins, and a thread's way out), so what a call leaves in r31 doesn't matter.
    static [Collections.Generic.List[hashtable]] Renamed([hashtable[]]$steps, [string]$by, [Collections.Generic.HashSet[string]]$names, [string]$own) {
        [Collections.Generic.HashSet[string]]$here = [Collections.Generic.HashSet[string]]::new(); [RecurrentLayerProgram]::Names($steps, $here); [Collections.Generic.List[string]]$far = [Collections.Generic.List[string]]::new(); [Collections.Generic.List[hashtable]]$out = [Collections.Generic.List[hashtable]]::new()
        foreach ($step in $steps) {
            [hashtable]$one = [hashtable]$step.Clone(); if ($one.ContainsKey('Name')) { [string]$name = [string]$one.Name; if ($names.Contains($name)) { $one.Name = "$by$name" } }
            if ($one.ContainsKey('Label')) { [string]$to = [string]$one.Label; if ([string]$one.Op -ceq 'jump-p' -and !$here.Contains($to)) { if (!$far.Contains($to)) { $far.Add($to) }; $one.Label = "${own}_to_$to" } elseif ($names.Contains($to)) { $one.Label = "$by$to" } }; $out.Add($one)
        }
        foreach ($to in $far) { $out.Add(@{ Op = 'label'; Name = "${own}_to_$to" }); $out.Add(@{ Op = 'call-direct'; Label = "$by$to" }) }; return $out
    }
}
