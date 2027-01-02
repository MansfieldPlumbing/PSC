# A whole recurrent layer of Bonsai 2.5 27B in one call, or its attention half: the tables and the recurrence (RecurLine.Program.ps1), out_proj on what they left (OutLine.Program.ps1), and the feed-forward half behind it
# (FeedLine.Program.ps1). Each has its own threads and its own map of fast memory; the heads' numbers stay there for out_proj, and x1 for the feed-forward half. They go one after the other, or with Early each begins while the one before still works.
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
    # Each stage begins while the last hands of the one before are still at work (LineProgram's Ahead): out_proj's weights come and its first codes are made behind the recurrence's last tile, and the feed-forward half's first tiles behind
    # out_proj's. Set it before Build
    [bool]$Early
    # One crew of threads for all three stages (JoinedProgram), for a call that is this layer and no more. In a longer call that one has the crew, and CrewMany says so here
    [bool]$Crew
    # $Whole: with the feed-forward half; $Deep is that half's (two tiles at once)
    RecurrentLayerProgram([int]$Groups, [bool]$Whole, [bool]$Deep, [long]$VtcmBytes, [bool]$Emulate, [bool]$Stepped) : base($Emulate) { $this.Groups = $Groups; $this.Whole = $Whole; $this.Stepped = $Stepped; $this.Apart = $Deep ? 1 : 0; $this.VtcmBytes = $VtcmBytes }
    [long] OutputBytes() { return $this.Written }
    [void] Build() {
        if ($this.Crew -and !$this.Emulate) { $this.CrewMany = 5 } else { $this.Crew = $false }
        [int]$second = [RecurrentLayer]::Second($this.Groups, $this.Emulate); [int]$third = [RecurrentLayer]::Third($this.Groups, $this.Emulate)
        [RecurLineProgram]$a = [RecurLineProgram]::new($this.Groups, 32, 8, 4, 4, $this.VtcmBytes, $true, $this.Emulate, $false, $false, $this.Stepped); $a.Pause = $this.Pause; $a.Laps = $this.Laps; $a.Held = $this.Held; $a.InPlace = $this.InPlace; $a.Stay($this.VtcmBytes); if ($this.Early) { $a.Ahead = 'begin_out' }; $a.Build(); $this.XFrom = [long]$a.Fast.X; if ($a.OutputBytes() -gt $second) { throw "The recurrence writes $($a.OutputBytes()) bytes, and out_proj begins at $second." }
        [OutLineProgram]$b = [OutLineProgram]::new($this.Groups, 4, 8, 4, $this.VtcmBytes, [TablesCall]::Output() - $second, $this.Emulate, $false, $false); $b.Pause = $this.Pause; $b.Onward = $this.Whole; $b.HeadsAt = [long]$a.Share + [long]$a.Counters.Pieces - $second; $b.Inside([long]$a.Fast.Heads, [RecurrentLayer]::XAt($this.Groups), $this.VtcmBytes); if ($this.Early) { $b.Early = $true; $b.Prior = -$second; $b.PriorJobs = [TablesCall]::Tiles; if ($this.Whole) { $b.Ahead = 'begin_feed' } }; $b.Build(); $this.Written = $second + $b.OutputBytes(); if ($this.Whole -and $this.Written -gt $third) { throw "out_proj writes up to $($this.Written), and the feed-forward half begins at $third." }
        $this.Used = [Math]::Max([long]$a.Fast.End, [long]$b.Fast.End); $this.Take($a, 't_'); $this.Take($b, 'o_')
        if ($this.Whole) { [FeedLineProgram]$c = [FeedLineProgram]::new($this.Groups, 4, 8, 4, $this.VtcmBytes, $this.Emulate, $false, $false, $false, $this.Apart -eq 1); $c.Pause = $this.Pause; $c.Inside([long]$b.Fast.X, $this.VtcmBytes); if ($this.Turned) { $c.Transform($this.VtcmBytes) }; if ($this.Early) { $c.Early = $true; $c.Prior = $second - $third; $c.PriorJobs = [OutCall]::Jobs; $c.PriorSums = $second - $third + $b.Share + [int]$b.Counters.Places; $c.PriorAll = $b.Fours * [OutCall]::Batches / $b.Places }; $c.Build(); $this.Used = [Math]::Max($this.Used, [long]$c.Fast.End); $this.Written = $third + [LineCall]::Output($this.Groups) + ($this.Emulate ? 65536 : 0); $this.Take($c, 'f_') }
        # the call itself. r20 the input, r21 what is given, r23 the output
        # words 88 and 92 of the record are the crew's, and r22 tells every stage where that record is
        if ($this.Crew) { $this.CrewAt = ($this.Written + 4095) -band -4096; $this.Written = $this.CrewAt + [JoinedProgram]::CrewRoom($this.CrewMany) }
        $this.Begin(); if ($this.Crew) { $this.Mov(22, 23); $this.Hire() }; if ($this.Early) { $this.Imm(1, 0); foreach ($o in [int[]]@($second, $third)) { if ($o -eq $second -or $this.Whole) { $this.Put(2, 23, $o); $this.Keep(1, 2, [LineProgram]::BegunWord) } } }; $this.Run('t_'); $this.After(0, 1); $this.IfIs(1, 1, 'second'); $this.Recall($second); $this.Gone(); $this.K.Leave()
        # words 96 and 100 (the wrapper writes its clock to 64 to 79): where the second and the third stage's own records begin, with their ticks
        $this.Label('second'); $this.Imm(1, $second); $this.Keep(1, 23, 96); $this.Put(21, 21, [RecurrentLayer]::Given()); $this.Put(23, 23, $second); $this.Run('o_'); $this.After($second, 2)
        if ($this.Whole) {
            $this.IfIs(1, 1, 'third'); $this.Recall($third); $this.Gone(); $this.K.Leave()
            $this.Label('third'); $this.Imm(1, $third); $this.Keep(1, 23, 100); $this.Put(21, 21, [RecurrentLayer]::GivenFeed() - [RecurrentLayer]::Given()); $this.Put(23, 23, $second); $this.ForFeed(); $this.Put(23, 23, $third - $second); $this.Run('f_'); $this.After($third, 3)
        }
        $this.Gone(); if ($this.Crew) { $this.CrewParts() }; $this.Finish()
        # what a stage's first thread calls before it goes to the unit: the next one's record and its threads. r18 fast memory, and r20, r21 (4,096 further than the stage was given) and r23 are the running stage's. They and r22, which has to be
        # the call's record where a crew works (JoinedProgram), are as they were when this is back
        if ($this.Early) {
            $this.Open('begin_out', 'Plain'); $this.K.Enter(); $this.Named(); $this.Put(21, 21, [RecurrentLayer]::Given() - 4096); $this.Put(23, 23, $second); $this.K.Steps.Add(@{ Op = 'call-direct'; Label = 'o_connected_early' }); $this.K.Leave(); $this.Close()
            if ($this.Whole) { $this.Open('begin_feed', 'Plain'); $this.K.Enter(); $this.Named(); $this.Put(21, 21, [RecurrentLayer]::GivenFeed() - [RecurrentLayer]::Given() - 4096); $this.ForFeed(); $this.Put(23, 23, $third - $second); $this.K.Steps.Add(@{ Op = 'call-direct'; Label = 'f_connected_early' }); $this.K.Leave(); $this.Close() }
        }
    }
    hidden [void] Gone() { if ($this.Crew) { $this.Dismiss() } }
    hidden [void] Named() { if ($this.CrewMany) { $this.Get(22, 23, [JoinedProgram]::CrewWord) } }
    # r20 from x to the words that the feed-forward half looks for behind it: digests, the layer, tiles ahead. They go where out_proj would leave x1, r23 its record
    hidden [void] ForFeed() {
        [int]$rows = $this.Groups * [TablesCall]::XBytes; $this.Put(2, 20, $rows); $this.Put(20, 23, 4096); $this.Put(3, 20, $rows); foreach ($o in [int[]]@(4, 8, 12)) { $this.Get(4, 2, $o); $this.Keep(4, 3, $o) }
    }
    # a stage gave up, and the next one, whose record is $at behind r23, may have been begun: its threads have to leave before the call is over
    hidden [void] Recall([int]$at) { $this.Recall($at, '') }
    hidden [void] Recall([int]$at, [string]$tag) {
        if (!$this.Early) { return }; $this.Put(23, 23, $at); $this.Get(1, 23, [LineProgram]::BegunWord); $this.IfIs(1, 0, "none_begun$tag$at"); $this.Imm(1, 97); $this.Keep(1, 23, 176); $this.Tell(); [string]$by = 'o_'; if ($at -ne [RecurrentLayer]::Second($this.Groups, $this.Emulate)) { $by = 'f_' }; $this.Run($by); $this.Label("none_begun$tag$at"); $this.Put(23, 23, -$at)
    }
}
# The same for 256 rows, with x in one place in main memory by strips (../Strips.ps1), as AttentionStripsProgram has it: the recurrence and out_proj on the first 128 rows, then on the others from the state that those left in place, and the
# feed-forward half on all of them (FeedSlices.Program.ps1). Each reads x there and leaves what it made of it there.
# Buffers: 1: x's place, 80 strips of 65,536 bytes; from RecurLineProgram's WordsAt the words as the recurrence's, the state's place among them, and room for the second 128 rows' 32,768 bytes on, which this writes. 2: as the 128 rows', but the
# feed-forward half's record in FeedSlices' order, and the state behind it. 4: as there. Words 48 to 60 of the record: which part ran last, 1 to 3 (the first 128 rows, the others, the feed-forward half), and their ends. A text that ends
# within the first 128 rows has no others, and the state stays as those left it.
class RecurrentStripsProgram : RecurrentLayerProgram {
    static [int] Output([bool]$emulate) { return [RecurrentLayer]::Third(2, $emulate) + [LineCall]::Output(4) + ($emulate ? 65536 : 0) }
    RecurrentStripsProgram([long]$VtcmBytes, [bool]$Emulate, [bool]$Stepped) : base(2, $true, $true, $VtcmBytes, $Emulate, $Stepped) { $this.InPlace = $true }
    [void] Build() {
        [int]$second = [RecurrentLayer]::Second(2, $this.Emulate); [int]$third = [RecurrentLayer]::Third(2, $this.Emulate); [int]$words_ = [RecurLineProgram]::WordsAt
        [RecurLineProgram]$a = [RecurLineProgram]::new(2, 32, 8, 4, 4, $this.VtcmBytes, $true, $this.Emulate, $false, $false, $this.Stepped); $a.Pause = $this.Pause; $a.Laps = $this.Laps; $a.InPlace = $true; $a.Strips = $true; $a.Stay($this.VtcmBytes); if ($this.Early) { $a.Ahead = 'begin_out' }; $a.Build(); if ($a.OutputBytes() -gt $second) { throw "The recurrence writes $($a.OutputBytes()) bytes, and out_proj begins at $second." }
        [OutLineProgram]$b = [OutLineProgram]::new(2, 4, 8, 4, $this.VtcmBytes, [TablesCall]::Output() - $second, $this.Emulate, $false, $false); $b.Pause = $this.Pause; $b.Strips = $true; $b.HeadsAt = [long]$a.Share + [long]$a.Counters.Pieces - $second; $b.Inside([long]$a.Fast.Heads, [RecurrentLayer]::XAt(2), $this.VtcmBytes); if ($this.Early) { $b.Early = $true; $b.Prior = -$second; $b.PriorJobs = [TablesCall]::Tiles }; $b.Build(); if ($second + $b.OutputBytes() -gt $third) { throw "out_proj writes up to $($second + $b.OutputBytes()), and the feed-forward half begins at $third." }
        [FeedSlicesProgram]$f = [FeedSlicesProgram]::new(4, $this.VtcmBytes, $this.Emulate, $false, $false, $false); $f.InPlace = $true; $f.Pause = $this.Pause; $f.Build()
        $this.Written = [RecurrentStripsProgram]::Output($this.Emulate); $this.Used = [Math]::Max([Math]::Max([long]$a.Fast.End, [long]$b.Fast.End), [long]$f.Fast.End); $this.Take($a, 't_'); $this.Take($b, 'o_'); $this.Take($f, 'f_')
        # r20 x's place, r21 what is given, r23 the output; r25 how many of the rows are text, 0 for all
        $this.Begin(); $this.Put(2, 20, $words_); $this.Get(25, 2, 24); $this.Put(3, 20, $words_ + 32768); foreach ($o in [int[]]@(0, 4, 8, 12, 16, 20)) { $this.Get(4, 2, $o); if (!$o) { $this.Mov(4, 4, 128) }; $this.Keep(4, 3, $o) }; $this.Imm(4, 0); $this.IfMoreThan(25, 128, 'some_more'); $this.Goto('all_more'); $this.Label('some_more'); $this.Mov(4, 25, -128); $this.Label('all_more'); $this.Keep(4, 3, 24)
        $this.Half(1); $this.IfIs(25, 0, 'others'); $this.IfMoreThan(25, 128, 'others'); $this.Goto('whole')
        # the call began when the first half did
        $this.Label('others'); $this.Get(16, 23, 0); $this.Get(17, 23, 4); $this.Get(19, 23, 52); $this.Put(20, 20, 32768); $this.Half(2); $this.Put(20, 20, -32768); $this.Keep(16, 23, 0); $this.Keep(17, 23, 4); $this.Keep(19, 23, 52); $this.Ended(2)
        $this.Label('whole'); $this.Put(21, 21, [RecurrentLayer]::GivenFeed()); $this.Put(23, 23, $third); $this.Run('f_'); $this.After($third, 3); $this.Finish()
        if ($this.Early) { $this.Open('begin_out', 'Plain'); $this.K.Enter(); $this.Named(); $this.Put(21, 21, [RecurrentLayer]::Given() - 4096); $this.Put(23, 23, $second); $this.K.Steps.Add(@{ Op = 'call-direct'; Label = 'o_connected_early' }); $this.K.Leave(); $this.Close() }
    }
    # the recurrence and out_proj on the 128 rows at r20, the $n-th; a call that goes wrong in them is over
    hidden [void] Half([int]$n) {
        [int]$second = [RecurrentLayer]::Second(2, $this.Emulate); if ($this.Early) { $this.Imm(1, 0); $this.Put(2, 23, $second); $this.Keep(1, 2, [LineProgram]::BegunWord) }; $this.Run('t_'); $this.After(0, $n); $this.IfIs(1, 1, "out$n"); $this.Recall($second, "$n"); $this.K.Leave()
        $this.Label("out$n"); $this.Put(21, 21, [RecurrentLayer]::Given()); $this.Put(23, 23, $second); $this.Run('o_'); $this.Put(21, 21, -[RecurrentLayer]::Given()); $this.After($second, $n); $this.IfIs(1, 1, "half$n"); $this.K.Leave(); $this.Label("half$n")
    }
    # at how many ticks since the call's beginning part $n ended: now
    hidden [void] Ended([int]$n) { $this.K.Steps.Add(@{ Op = 'hwticks'; d = 2 }); $this.K.Store('store-d', 2, 23, 8); $this.Get(4, 23, 0); $this.K.R3('sub', 2, 2, 4); $this.Keep(2, 23, [JoinedProgram]::PartAt + 4 * $n) }
}
