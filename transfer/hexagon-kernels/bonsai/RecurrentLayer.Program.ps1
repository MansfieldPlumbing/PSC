# A whole recurrent layer of Bonsai 2.5 27B in one call, or its attention half: the tables and the recurrence (RecurLine.Program.ps1), out_proj on what they left (OutLine.Program.ps1), and the feed-forward half behind it
# (FeedLine.Program.ps1). One after the other, each with its own threads and its own map of fast memory; the heads' numbers stay there for out_proj, and x1 for the feed-forward half. Running them into each other is not done.
# PSC compiles it behind those files and ../JoinedProgram.ps1 (README.md).
#
# Buffers: 1: as the recurrence's: x, its words, the filter's three rows, the 48 tables. 2, from 4,096: the recurrence's record, from Given() out_proj's, and from GivenFeed() the arena of the feed-forward half. 4: the recurrence's output (its
# record, the digests, what goes on to out_proj, the 48 tables), from Second() out_proj's (its record, digests, and from 8,192 x1, or nothing where the feed-forward half follows), and from Third() the feed-forward half's (its record, digests, and from 22,528 or 8,192 on as its own file says, x2).
# The record's words are ../JoinedProgram.ps1's: 44 is the last stage's that ran, 176 tells which wait gave up in it, 48 which stage that was, 1 to 3, words 52, 56 and 60 at how many ticks since the beginning each ended, 0 and 8 the whole call's.
class RecurrentLayer {
    static [int] Given() { return ([TablesCall]::Given() + 4095) -band -4096 }
    static [int] GivenFeed() { return ([RecurrentLayer]::Given() + [OutCall]::Given() + 4095) -band -4096 }
    static [int] Second([int]$groups, [bool]$emulate) { return ([TablesCall]::Output() + [RecurCall]::TableBytes * ($groups + 1) + 32768 + [RecurCall]::CachedBytes + 4095) -band -4096 }
    static [int] Third([int]$groups, [bool]$emulate) { return ([RecurrentLayer]::Second($groups, $emulate) + [OutCall]::Output($groups) + ($emulate ? 65536 : 0) + 4095) -band -4096 }
    # x1's place in fast memory: right behind what the feed-forward half keeps below it
    static [int] XAt([int]$groups) { [hashtable]$m = [LineCall]::MapAround($groups, 4, 8, 4, 4194304); return ([int]$m.Into + 4 * $groups * 24576 + 4095) -band -4096 }
    static [int] InputBytes([int]$groups) { return $groups * [TablesCall]::XBytes + 128 + [TablesCall]::KeptBytes + [RecurCall]::TableBytes }
}
class RecurrentLayerProgram : JoinedProgram {
    [int]$Groups; [bool]$Whole; [bool]$Stepped; [long]$VtcmBytes; [long]$Written; [long]$Used; [bool]$Laps
    # the matrix unit does the feed-forward half's transform too (FeedLineProgram.Transform). Set it before Build
    [bool]$Turned
    # For several layers in one call (RecurLineProgram): x stands in fast memory already, at XFrom, which Build sets; and the kept rows and tables have one place behind what was given, for reading and for writing
    [bool]$Held; [bool]$InPlace; [long]$XFrom
    # $Whole: with the feed-forward half; $Deep is that half's (two tiles at once)
    RecurrentLayerProgram([int]$Groups, [bool]$Whole, [bool]$Deep, [long]$VtcmBytes, [bool]$Emulate, [bool]$Stepped) : base($Emulate) { $this.Groups = $Groups; $this.Whole = $Whole; $this.Stepped = $Stepped; $this.Apart = $Deep ? 1 : 0; $this.VtcmBytes = $VtcmBytes }
    [long] OutputBytes() { return $this.Written }
    [void] Build() {
        [int]$second = [RecurrentLayer]::Second($this.Groups, $this.Emulate); [int]$third = [RecurrentLayer]::Third($this.Groups, $this.Emulate)
        [RecurLineProgram]$a = [RecurLineProgram]::new($this.Groups, 32, 8, 4, 4, $this.VtcmBytes, $true, $this.Emulate, $false, $false, $this.Stepped); $a.Pause = $this.Pause; $a.Laps = $this.Laps; $a.Held = $this.Held; $a.InPlace = $this.InPlace; $a.Stay($this.VtcmBytes); $a.Build(); $this.XFrom = [long]$a.Fast.X; if ($a.OutputBytes() -gt $second) { throw "The recurrence writes $($a.OutputBytes()) bytes, and out_proj begins at $second." }
        [OutLineProgram]$b = [OutLineProgram]::new($this.Groups, 4, 8, 4, $this.VtcmBytes, [TablesCall]::Output() - $second, $this.Emulate, $false, $false); $b.Pause = $this.Pause; $b.Onward = $this.Whole; $b.Before = [long]$a.Share + [long]$a.Counters.Pieces - $second; $b.Inside([long]$a.Fast.Heads, [RecurrentLayer]::XAt($this.Groups), $this.VtcmBytes); $b.Build(); $this.Written = $second + $b.OutputBytes(); if ($this.Whole -and $this.Written -gt $third) { throw "out_proj writes up to $($this.Written), and the feed-forward half begins at $third." }
        $this.Used = [Math]::Max([long]$a.Fast.End, [long]$b.Fast.End); $this.Take($a, 't_'); $this.Take($b, 'o_')
        if ($this.Whole) { [FeedLineProgram]$c = [FeedLineProgram]::new($this.Groups, 4, 8, 4, $this.VtcmBytes, $this.Emulate, $false, $false, $false, $this.Apart -eq 1); $c.Pause = $this.Pause; $c.Inside([long]$b.Fast.X, $this.VtcmBytes); if ($this.Turned) { $c.Transform($this.VtcmBytes) }; $c.Build(); $this.Used = [Math]::Max($this.Used, [long]$c.Fast.End); $this.Written = $third + [LineCall]::Output($this.Groups) + ($this.Emulate ? 65536 : 0); $this.Take($c, 'f_') }
        # the call itself. r20 the input, r21 what is given, r23 the output
        $this.Begin(); $this.Run('t_'); $this.After(0, 1); $this.IfIs(1, 1, 'second'); $this.K.Leave()
        # words 96 and 100 (the wrapper writes its clock to 64 to 79): where the second and the third stage's own records begin, with their ticks
        $this.Label('second'); $this.Imm(1, $second); $this.Keep(1, 23, 96); $this.Put(21, 21, [RecurrentLayer]::Given()); $this.Put(23, 23, $second); $this.Run('o_'); $this.After($second, 2)
        if ($this.Whole) {
            $this.IfIs(1, 1, 'third'); $this.K.Leave()
            # the words that the feed-forward half looks for behind x: digests, the layer, tiles ahead. They go where out_proj's stacks were
            [int]$rows = $this.Groups * [TablesCall]::XBytes; $this.Label('third'); $this.Imm(1, $third); $this.Keep(1, 23, 100); $this.Put(21, 21, [RecurrentLayer]::GivenFeed() - [RecurrentLayer]::Given()); $this.Put(2, 20, $rows); $this.Put(20, 23, $second + 8192); $this.Put(3, 20, $rows)
            foreach ($o in [int[]]@(4, 8, 12)) { $this.Get(4, 2, $o); $this.Keep(4, 3, $o) }; $this.Put(23, 23, $third); $this.Run('f_'); $this.After($third, 3)
        }
        $this.Finish()
    }
}
