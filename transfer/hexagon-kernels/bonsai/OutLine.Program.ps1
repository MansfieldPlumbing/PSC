# The matrix behind a recurrent layer's recurrence, out_proj, as one line of work: 6,144 numbers a row, whose signs are in them already, to codes, a step for each 1,024, 5,120 outputs, added to x. Its measurements are in PowerML's
# experiments/bonsai-recur-tables/README.md. PSC compiles it with ../StepProgram.ps1 and ../LineProgram.ps1 (README.md). The form and most of the code are FeedLine.Program.ps1's "down": copies bring 2-bit weights, hands turn them into
# bytes, the matrix unit gives sums of 1,024 inputs in 16 bits, hands add them to the rows.
#
# A job is 32 outputs by 24 sets of 128 inputs, one half of them. Four jobs are a batch, what a hand adds to 16 rows in one go: two tiles with inputs 0 to 3,071, which are the first eight key heads' values, then the same two with the others.
# So each row of x is read and written once.
class OutCall {
    static [int] $Magic = 0x4C54554F; static [int] $XBytes = 1310720; static [int] $EBytes = 1572864; static [int] $CodeBytes = 393216; static [int] $PieceBytes = 65536; static [int] $Jobs = 320; static [int] $Batches = 80; static [int] $Digests = 2
    # what is given: numbers, a table for the 2 bits, then the jobs: 2-bit weights, scales, and for each 1,024 inputs the matrix unit's output table for the low one of two planes
    static [int] $Numbers = 0; static [int] $Masks = 256; static [int] $Short = 1024; static [int] $SmallBytes = 4096; static [int] $Stream = 4096; static [int] $Codes = 24576; static [int] $Scales = 768; static [int] $JobBytes = 26112
    # in fast memory: a job's weights as bytes, its output tables, and 64 rows of a batch's sums
    static [int] $TileBytes = 98304; static [int] $Tables = 1536; static [int] $SumBytes = 49152
    # what the sums are worth in each 16 rows, 256 bytes, between the digests and x1: a hand reads them number by number, and from fast memory each would take it 47 ns
    static [int] $IntoAt = 5120
    static [int] Given() { return [OutCall]::Stream + [OutCall]::Jobs * [OutCall]::JobBytes }
    # Fast memory for $groups of 64 rows; $places for batches of sums, $bytes for jobs as bytes and $ring for two jobs of 2 bits each, all powers of two
    static [hashtable] Map([int] $groups, [int] $places, [int] $bytes, [int] $ring) {
        [hashtable] $m = @{ Ring = 0; RingBytes = 2 * [OutCall]::JobBytes; PlaceBytes = [OutCall]::SumBytes * $groups; WorkBytes = 40960 }; [int] $at = $ring * [int]$m.RingBytes
        $m.Bytes = $at; $at += $bytes * [OutCall]::TileBytes; $m.Inner = $at; $at += $groups * [OutCall]::CodeBytes; $m.Planes = $at; $at += $places * [int]$m.PlaceBytes; $m.Small = $at; $at += [OutCall]::SmallBytes; $m.Tables = $at; $at += $bytes * [OutCall]::Tables
        $m.Rests = $at; $at += 16384; $m.E = $at; $at += $groups * [OutCall]::EBytes; $m.X = $at; $at += $groups * [OutCall]::XBytes; $m.Work = $at; $at += 4 * [int]$m.WorkBytes; $m.End = $at; return $m
    }
    # how far into the output stack $n reaches, 1 to 4 the hands', 5 the engine's for the simulator, 6 the feeder's, 7 the first thread's; and all of the output
    static [int] Stacks([int] $groups, [int] $n) { return 8192 + $groups * [OutCall]::XBytes + 8192 * $n }
    static [int] Output([int] $groups) { return ([OutCall]::ScratchAt($groups) + 4 * 2176 + 4095) -band -4096 }
    # four hands' scratch for the row kernel, 2,176 bytes each: it takes numbers out of vectors there, so it is cached memory too
    static [int] ScratchAt([int] $groups) { return [OutCall]::Stacks($groups, 7) + 20480 + 128 + 4 * $groups * 640 }
}

# The program: $Groups times 64 rows, $Places for batches of sums, $Bytes for jobs as bytes, $Ring for two jobs of 2 bits each. $Behind, for a call that RecurLine.Program.ps1 has begun (RecurrentLayer.Program.ps1): the heads' numbers stand that
# many bytes from the record, in 2^-23, and the input is x and then the words.
class OutLineProgram : LineProgram {
    [int]$Places; [int]$Bytes; [int]$Ring; [long]$Behind; [hashtable]$Fast; [hashtable]$Counters; [hashtable]$Chain; [int]$Jobs; [int]$Fours; [int]$Items; [int]$Log; [int]$Rooms; [int]$Share; [int]$Units; [int]$WorthsAt
    # For a call that goes on with x1: it stays in fast memory, and its place in the output stays empty
    [bool]$Onward
    # the heads' numbers stand in fast memory already, as halves, where the recurrence left them
    [bool]$InFast
    # How far from the record the recurrence counts, for each 1,024 inputs, 128 bytes apart, the key heads that are finished (RecurLineProgram's Pieces); 0: they all are. Codes of 1,024 begin when its heads are there
    [long]$HeadsAt
    # Strips, for a call over 256 rows, as RecurLineProgram's: r20 is the first of 128 rows in main memory, by strips, and x1 goes back to where x stood. Only with the heads in fast memory. Words 1224 and 1228: x1 was sent off, and is there
    [bool]$Strips; static [int] $StripsAt = 8192
    OutLineProgram([int]$Groups, [int]$Places, [int]$Bytes, [int]$Ring, [long]$VtcmBytes, [long]$Behind, [bool]$Emulate, [bool]$Stall, [bool]$Late) : base($Emulate, $Stall, $Late, $false, $false) {
        $this.Groups = $Groups; $this.Places = $Places; $this.Bytes = $Bytes; $this.Ring = $Ring; $this.Behind = $Behind
        $this.Fast = [OutCall]::Map($Groups, $Places, $Bytes, $Ring); if ([int]$this.Fast.End -gt $VtcmBytes) { throw "$Groups times 64 rows, $Places places, $Bytes jobs and $Ring batches take $([int]$this.Fast.End) bytes of fast memory." }
        $this.Jobs = [OutCall]::Jobs; $this.Fours = 4 * $Groups; $this.Items = [OutCall]::Batches * $this.Fours; $this.Log = [int][Math]::Log2($this.Fours)
        $this.Rooms = [OutCall]::Stacks($Groups, 7); $this.Share = $this.Rooms + 16384; $this.Units = $this.Share + 4096; $this.WorthsAt = $this.Units + 128; $this.StandAt = [OutCall]::Stacks($Groups, 6); $this.LongAt = [OutCall]::Output($Groups)
        $this.Words = @{ Ticks = 1024; Quit = 176; Layer = 180; Started = 256; Tail = 260; Head = 264; Finish = 268; Wants = 392; AskAt = 424; Ends = 440; Stood = 444; Multiplied = 512; Given = 640; Threads = 768; About = 832; Hands = 1280; Mine = 1792; Fed = 1984; Why = 448; Ahead = 272; Cleared = 704; Here = 476; Descriptors = 2048 }
        # counters that several threads raise, and from Next on what the unit needs for 16 jobs, 16 bytes each, $Share bytes into the output: tickets for the codes, jobs to make and answers to finish; batches that are here; for each job that it is there as
        # bytes, for each place what was added, for each half the sets of 16 rows with codes, in each half for each set of 16 rows the pieces, and for each set the halves
        $this.Counters = @{ Turn = 0; Make = 128; Finish = 256; Arrived = 512; Made = 768; Places = 896; Blocks = 1152; InBlock = 1280; Next = 3072 }
        $this.Chain = @{ Tiles = 2 * $Ring; X = 2 * $Ring; E = 2 * $Ring + $Groups; Small = 2 * $Ring + 2 * $Groups }
        $this.Room = @{ Times = 0; Record = 384; General = 640; Digest = 1920; Limit = 2048; Stack = 2052; Base = 2056; Began = 2060; Look = 2068; Ahead = 2072 }; $this.Own = @{ Codes = 20480; Wholes = 28672 }
        [int]$line = 2048; $this.Matrix('The jobs as bytes', [int]$this.Fast.Bytes, $line, $Bytes * 48, $line); $this.Matrix('The sums', [int]$this.Fast.Planes, $line, $Places * 24 * $Groups, $line); $this.Matrix('The codes', [int]$this.Fast.Inner, $line, $Groups * 192, $line)
    }
    # The heads' numbers stand in halves $e bytes into fast memory, and x goes $x bytes in
    # The hands' rooms go below x too: so only x itself stands where the recurrence's last heads are still being worked on, and only the sums' places, behind the codes, are what the feed-forward half's first tiles must leave alone
    [void] Inside([long]$e, [long]$x, [long]$VtcmBytes) {
        $this.InFast = $true; [hashtable]$m = $this.Fast; if ([int]$m.E -gt $x) { throw "What goes below x takes $([int]$m.E) bytes, and x is at $x." }; $m.Work = [int]$m.E; $m.E = $e; if ([int]$m.Work + 4 * [int]$m.WorkBytes -gt $x) { throw "The hands' rooms reach to $([int]$m.Work + 4 * [int]$m.WorkBytes), and x is at $x." }; $m.X = $x; $m.End = $x + $this.Groups * [OutCall]::XBytes
        if ([int]$m.End -gt $e) { throw "x reaches to $([int]$m.End), and the heads' numbers begin at $e." }; $m.End = $e + $this.Groups * [OutCall]::EBytes / 2; if ([int]$m.End -gt $VtcmBytes) { throw "It takes $([int]$m.End) bytes of fast memory." }
    }
    [void] Build() {
        if ($this.Strips) { if (!$this.InFast) { throw 'Strips go with the heads in fast memory.' }; $this.Onward = $true; $this.Words.OutSent = 1224; $this.Words.OutGone = 1228; $this.Counters.Added = 1664 }
        $this.Thread(); $this.FeederThread(); $this.Hand(); $this.AddSendPart(); $this.AddSettlePart(); $this.AddClaimParts(); $this.Line(); $this.Unit(); $this.Feeder(); $this.AddDigestParts(); if ($this.Emulate) { $this.AddStandParts(); $this.AddByteStandParts() }; $this.Kernels()
    }
    [long] OutputBytes() { return [OutCall]::Output($this.Groups) + ($this.Emulate ? 16384 : 0) }
    [void] Bump([int]$offset) { $this.Put(0, 26, $offset); $this.Call('bump') }
    [void] Pieces([int]$d) { $this.Put($d, 23, $this.WorthsAt); $this.Times(14, 25, 640); $this.Sum($d, $d, 14) }
    [void] Whose() { $this.Right(24, 25, 2); $this.And(20, 25, 3) }
    [void] Slice([int]$g) { $this.Imm(24, $g); $this.Put(25, 20, 4 * $g) }
    hidden [void] Thread() {
        # ======== the first thread. r18 fast memory, r20 input, r21 what was given, r23 record, r26 the counters
        $this.Begins(); $this.K.Steps.Add(@{ Op = 'hwticks'; d = 0 }); $this.K.Store('store-d', 0, 23, 0); $this.Put(26, 23, $this.Share)
        $this.Imm(0, 0); $this.Keep(0, 23, 44); for ([int]$n = 0; $n -le 9; $n++) { $this.Keep(0, 23, [int]$this.Words.Ticks + 4 * $n) }; foreach ($name in [string[]]@('Quit', 'Started', 'Tail', 'Head', 'Finish', 'Multiplied', 'Given', 'Fed', 'Why', 'Cleared', 'Here')) { $this.Keep(0, 23, [int]$this.Words[$name]) }; if ($this.Strips) { foreach ($name in [string[]]@('OutSent', 'OutGone')) { $this.Keep(0, 23, [int]$this.Words[$name]) } }; for ([int]$hand = 0; $hand -le 3; $hand++) { foreach ($o in [int[]]@(12, 16, 20, 24)) { $this.Keep(0, 23, [int]$this.Words.Hands + 128 * $hand + $o) } }
        $this.Mov(1, 26); $this.Imm(2, 1024); $this.K.Loop(0, 2, 'wipe'); $this.Keep(0, 1, 0); $this.Mov(1, 1, 4); $this.K.Op('endloop0')
        $this.Put(1, 20, $this.Strips ? [RecurLineProgram]::WordsAt : $this.Groups * ([OutCall]::XBytes + ($this.Behind -ne 0 ? 0 : [OutCall]::EBytes))); $this.Get(3, 1, 4); $this.Keep(3, 23, [int]$this.Words.Wants); $this.Get(3, 1, 8); $this.Keep(3, 23, [int]$this.Words.Layer); $this.Get(5, 1, 12); $this.IfMoreThan(5, 0, 'told'); $this.Imm(5, 4); $this.Label('told'); $this.Keep(5, 23, [int]$this.Words.Ahead); if ($this.Behind -ne 0) { $this.Imm(2, [BitConverter]::SingleToInt32Bits([float][Math]::ScaleB(1, -23))) } else { $this.Get(2, 1, 16) }; $this.Put(1, 23, $this.Units); for ([int]$i = 0; $i -le 15; $i++) { $this.Keep(2, 1, 4 * $i) }
        $this.Put(21, 21, 4096); $this.Get(5, 21, [OutCall]::Numbers + 124); $this.IfIs(5, [OutCall]::Magic, 'known'); $this.Imm(0, 3); $this.Keep(0, 23, 44); $this.K.Leave(); $this.Label('known')
        if ($this.Emulate) { $this.Imm(0, 0x50F00); $this.Put(1, 23, [OutCall]::Stacks($this.Groups, 5)); for ([int]$r = 2; $r -le 5; $r++) { $this.Imm($r, 0) }; $this.Imm(6, 220); $this.System(1); $this.Mov(1, 0); $this.IfMoreThan(1, 0, 'engine_made'); $this.Goto('engine'); $this.Label('engine_made') }
        if (!$this.Early) { $this.Lock($false) }
        # the four hands, and as the fifth the feeder
        for ([int]$w = 0; $w -le 4; $w++) {
            $top = $w -eq 4 ? 6 : $w + 1; $begin = $w -eq 4 ? 'feeder_' : 'hand'; $this.Put(7, 23, [int]$this.Words.Mine + 32 * $w); $this.Keep(18, 7, 0); $this.Keep(21, 7, 4); $this.Keep(23, 7, 8); if ($w -eq 4) { $this.Keep(20, 7, 12) } else { $this.Imm(1, $w); $this.Keep(1, 7, 12) }
            if ($this.Emulate) { $this.Imm(0, 0x50F00); $this.Put(1, 23, [OutCall]::Stacks($this.Groups, $top)); for ([int]$r = 2; $r -le 5; $r++) { $this.Imm($r, 0) }; $this.Imm(6, 220); $this.Tell(); $this.System(1); $this.Mov(1, 0); $this.IfMoreThan(1, 0, "made$w"); $this.Put(0, 23, [int]$this.Words.Mine + 32 * $w); $this.Goto($begin); $this.Label("made$w") }
            else {
                $this.Put(1, 23, [int]$this.Words.About + 32 * $w); $this.Imm(5, 0); foreach ($o in [int[]]@(0, 4, 8, 12)) { $this.Keep(5, 1, $o) }; $this.Imm(5, 0x007F0000L); $this.Keep(5, 1, 16); $this.Imm(5, 0xFFFEFF00L); $this.Keep(5, 1, 20); $this.Imm(5, 8192); $this.Keep(5, 1, 24); $this.Put(5, 23, ([OutCall]::Stacks($this.Groups, $top)) - 8192); $this.Keep(5, 1, 28); $this.Tell()
                $this.Put(0, 23, [int]$this.Words.Threads + 4 * $w); $this.Mov(3, 7); $this.Far(2, $begin); $this.Import('qurt_thread_create')
            }
        }
        $this.Began($this.Share); $this.Opened(); $this.Since(); [string]$to = $this.Look(); $this.Get(2, 23, [int]$this.Words.Given); $this.IfMoreThan(2, 0, $to); $this.Or('over'); $this.Spent([int]$this.Words.Ticks + 0)
        $this.Next(); $this.Call('matrix'); $this.Since(); $this.Label('over')
        if ($this.Emulate) { for ([int]$w = 0; $w -le 4; $w++) { $this.Label("stay$w"); $this.Breathe(); $this.Get(2, 23, $w -eq 4 ? [int]$this.Words.Fed : [int]$this.Words.Hands + 128 * $w + 12); $this.IfMoreThan(2, 0, "went$w"); $this.Goto("stay$w"); $this.Label("went$w") }; $this.Imm(2, 1); $this.Keep(2, 23, [int]$this.Words.Finish); $this.Label('engine_wait'); $this.Breathe(); $this.Get(2, 23, [int]$this.Words.Finish); $this.IfMoreThan(2, 1, 'engine_gone'); $this.Goto('engine_wait'); $this.Label('engine_gone') }
        else { for ([int]$w = 0; $w -le 4; $w++) { $this.Get(0, 23, [int]$this.Words.Threads + 4 * $w); $this.Put(1, 23, 788); $this.Import('qurt_thread_join') } }
        if (!$this.Stall) { $this.Spent([int]$this.Words.Ticks + 20) }; if (!$this.Ahead) { $this.Lock($true) }; $this.Closing()
        $this.K.Steps.Add(@{ Op = 'hwticks'; d = 0 }); $this.K.Store('store-d', 0, 23, 8); $this.Get(1, 23, [int]$this.Words.Quit); $this.Imm(0, 1); $this.Imm(14, 0); $this.K.R3('eq', 0, 1, 14); $this.K.Steps.Add(@{ Op = 'jump-p'; u = 0; Label = 'call_fine' }); $this.Imm(0, 2); $this.Keep(0, 23, 44); $this.K.Leave(); $this.Label('fine'); $this.Imm(0, 1); $this.Keep(0, 23, 44); $this.K.Leave()
    }
    hidden [void] FeederThread() {
        # ======== the feeder. r18 fast memory, r20 input, r21 given, r23 record, r26 the counters
        $this.Label('feeder_'); $this.K.Steps.Add(@{ Op = 'allocframe'; Bytes = 16 }); $this.Mov(16, 0); $this.Get(18, 16, 0); $this.Get(21, 16, 4); $this.Get(23, 16, 8); $this.Get(20, 16, 12); $this.Put(26, 23, $this.Share); $this.Gate()
        # x is only added to, so in a call that has the heads in fast memory it comes behind the first weights (feeder), and nobody waits for it at the beginning
        if (!$this.InFast) { for ([int]$g = 0; $g -le $this.Groups - 1; $g++) { $this.Put(10, 20, $g * [OutCall]::XBytes); $this.Put(11, 18, [int]$this.Fast.X + $g * [OutCall]::XBytes); $this.Send([int]$this.Chain.X + $g, [OutCall]::XBytes) } }
        if (!$this.InFast) { for ([int]$g = 0; $g -le $this.Groups - 1; $g++) { if ($this.Behind -ne 0) { $this.Put(10, 23, $this.Behind + $g * [OutCall]::EBytes) } else { $this.Put(10, 20, $this.Groups * [OutCall]::XBytes + $g * [OutCall]::EBytes) }; $this.Put(11, 18, [int]$this.Fast.E + $g * [OutCall]::EBytes); $this.Send([int]$this.Chain.E + $g, [OutCall]::EBytes) } }
        $this.Mov(10, 21); $this.Put(11, 18, [int]$this.Fast.Small); $this.Send([int]$this.Chain.Small, [OutCall]::SmallBytes)
        $this.Imm(24, 0); $this.Imm(19, 0); $this.Put(1, 21, [OutCall]::Stream); $this.Keep(1, 23, [int]$this.Words.AskAt); $this.Call('feeder')
        if (!$this.Emulate) { $this.K.Steps.Add(@{ Op = 'dmwait'; d = 0 }) }; $this.Tell(); $this.Imm(1, 1); $this.Keep(1, 23, [int]$this.Words.Fed); if ($this.Emulate) { $this.Imm(0, 0); $this.Imm(6, 93); $this.System(1) } else { $this.Imm(0, 0); $this.Import('qurt_thread_exit') }
    }
    hidden [void] Hand() {
        # ======== a hand. r18 fast memory, r19 its room, r21 given, r22 its words (12 gone; ticks 16 making tiles, 20 finishing answers), r23 record, r26 the counters
        $this.Label('hand'); $this.K.Steps.Add(@{ Op = 'allocframe'; Bytes = 16 }); $this.Mov(16, 0); $this.Lock($true); $this.Get(18, 16, 0); $this.Get(21, 16, 4); $this.Get(23, 16, 8); $this.Get(20, 16, 12); $this.Put(26, 23, $this.Share)
        $this.Left(1, 20, 12); $this.Put(19, 23, $this.Rooms); $this.Sum(19, 19, 1); $this.Left(1, 20, 7); $this.Put(22, 23, [int]$this.Words.Hands); $this.Sum(22, 22, 1); $this.Put(1, 19, [int]$this.Room.Limit); $this.Keep(29, 1, 4); $this.Times(2, 20, [int]$this.Fast.WorkBytes); $this.Put(3, 18, [int]$this.Fast.Work); $this.Sum(2, 2, 3); $this.Keep(2, 1, 8)
        [string]$to = $this.Look(); $this.Get(2, 23, [int]$this.Words.Given); $this.IfMoreThan(2, 0, $to); $this.Or('leave')
        $this.Call('line'); $this.Call('line_end')
        $this.Label('leave'); $this.Put(1, 19, [int]$this.Room.Limit); $this.Get(29, 1, 4); $this.Lock($false); $this.Tell(); $this.Imm(1, 1); $this.Keep(1, 22, 12)
        if ($this.Emulate) { $this.Imm(0, 0); $this.Imm(6, 93); $this.System(1) } else { $this.Imm(0, 0); $this.Import('qurt_thread_exit') }
    }
    hidden [void] Line() {
        # What next? The matrix unit must not run dry, so first a job, if fewer than the input's fourth word are ahead of it, the ones being made included; then codes; then the oldest answer; then a job if there is room. r27 how often nothing was there
        $this.Open('line', 'Group'); $this.K.Enter(); $this.Get(2, 23, [int]$this.Words.Ahead); $this.Keep(2, 19, [int]$this.Room.Ahead); $this.Label('next'); $this.Imm(27, 0)
            $this.Label('look'); $this.Get(2, 23, [int]$this.Words.Multiplied); $this.Get(3, 26, [int]$this.Counters.Make); $this.Get(1, 19, [int]$this.Room.Ahead); $this.Sum(2, 2, 1); $this.IfMore(2, 3, 'short'); $this.Goto('enough'); $this.Label('short'); $this.Call('make_one'); $this.IfMoreThan(1, 0, 'made_one')
            $this.Label('enough'); $this.Call('turn_one'); $this.IfMoreThan(1, 0, 'turned_one'); $this.Call('finish_one'); $this.IfMoreThan(1, 0, 'finished_one'); $this.Call('make_one'); $this.IfMoreThan(1, 0, 'made_one')
            $this.Get(2, 26, [int]$this.Counters.Finish); $this.IfMoreThan(2, $this.Items - 1, 'line_done'); $this.Get(7, 23, [int]$this.Words.Quit); $this.IfMoreThan(7, 0, 'leave')
            if (!$this.Emulate -or $this.Stall) { $this.Mov(27, 27, 1); $this.Imm(14, $this.Stall ? 300000 : 33554432); $this.K.R3('gt', 0, 14, 27); $this.K.Steps.Add(@{ Op = 'jump-p'; u = 0; Label = 'call_patient' }); $this.Imm(7, 99); $this.Keep(7, 23, [int]$this.Words.Quit); $this.Label('patient') }; $this.Breathe(); $this.Goto('look')
            foreach ($o in [int[]]@(16, 20, 24)) { $this.Label($o -eq 16 ? 'made_one' : $o -eq 20 ? 'finished_one' : 'turned_one'); $this.Clock(); $this.Get(13, 19, [int]$this.Room.Began); $this.K.R3('sub', 12, 12, 13); $this.Get(13, 22, $o); $this.Sum(12, 12, 13); $this.Keep(12, 22, $o); $this.Goto('next') }
            $this.Label('line_done'); $this.K.Leave(); $this.Close()
        # the next 16 rows of 1,024 to codes: r1 = 1, otherwise 0. r16 the piece, and with the last one of a half what its sums are worth in these rows
        $this.Open('turn_one', 'Group'); $this.K.Enter(); $this.Get(16, 26, [int]$this.Counters.Turn); $this.IfMoreThan(16, 6 * $this.Fours - 1, 'none_turned')
            # three or four key heads have a part in 1,024 inputs: 3, 4, 3 and again
            if ($this.HeadsAt) { $this.Right(3, 16, $this.Log); $this.Left(2, 3, 7); $this.Put(1, 23, $this.HeadsAt); $this.Sum(2, 2, 1); $this.Get(2, 2, 0); $this.Imm(1, 4); $this.IfIs(3, 1, 'of_four'); $this.IfIs(3, 4, 'of_four'); $this.Imm(1, 3); $this.Label('of_four'); $this.IfMore(1, 2, 'none_turned') }
            $this.Put(0, 26, [int]$this.Counters.Turn); $this.Mov(2, 16); $this.Call('claim'); $this.IfMoreThan(1, 0, 'turning'); $this.Label('none_turned'); $this.Imm(1, 0); $this.K.Leave()
            $this.Label('turning'); $this.Clock(); $this.Keep(12, 19, [int]$this.Room.Began); $this.And(25, 16, $this.Fours - 1); $this.Right(16, 16, $this.Log); $this.Whose(); $this.Times(0, 16, 64 * $this.Groups * ($this.InFast ? 2048 : 4096)); $this.Put(1, 18, [int]$this.Fast.E); $this.Sum(0, 0, 1); $this.Left(1, 25, $this.InFast ? 15 : 16); $this.Sum(0, 0, 1); $this.Coded(2, [int]$this.Fast.Inner, [OutCall]::CodeBytes); $this.Left(3, 16, 16); $this.Sum(2, 2, 3); $this.Left(4, 16, 6); $this.Pieces(3); $this.Sum(3, 3, 4); $this.Put(4, 23, $this.Units); $this.Call('codes_1024'); $this.Tell()
            foreach ($b in [int[]]@(0, 1)) {
                if (!$b) { $this.IfMoreThan(16, 2, 'other_half') } else { $this.Label('other_half') }
                $this.Put(0, 26, [int]$this.Counters.InBlock + 64 * $b); $this.Left(1, 25, 2); $this.Sum(0, 0, 1); $this.Call('bump'); $this.IfIs(1, 3, "whole$b"); $this.Goto('turned'); $this.Label("whole$b")
                $this.Put(0, 26, [int]$this.Counters.InBlock + 128); $this.Left(1, 25, 2); $this.Sum(0, 0, 1); $this.Call('bump'); $this.IfIs(1, 2, "both$b"); $this.Goto("told$b"); $this.Label("both$b")
                $this.Pieces(0); $this.Put(1, 21, [OutCall]::Numbers); $this.Get(1, 1, 0); $this.Put(2, 23, [OutCall]::IntoAt); $this.Left(3, 25, 8); $this.Sum(2, 2, 3); $this.Mov(6, 2, 192); $this.Imm(3, 12); $this.Imm(4, 6); $this.Imm(5, 23); $this.Imm(7, -15); $this.Call('whole'); $this.Label("told$b"); $this.Tell(); $this.Bump([int]$this.Counters.Blocks + 4 * $b); $this.Goto('turned')
            }
            $this.Label('turned'); $this.Imm(1, 1); $this.K.Leave(); $this.Close()
        # the next job to bytes, if it is here and a place is free: r1 = 1, otherwise 0
        $this.Open('make_one', 'Group'); $this.K.Enter(); $this.Get(16, 26, [int]$this.Counters.Make); $this.IfMoreThan(16, $this.Jobs - 1, 'none_made'); $this.Get(2, 23, [int]$this.Words.Multiplied); $this.Mov(2, 2, $this.Bytes); $this.IfMore(2, 16, 'has_place'); $this.Goto('none_made')
            $this.Label('has_place'); $this.Right(17, 16, 1); $this.Get(2, 26, [int]$this.Counters.Arrived); $this.IfMore(2, 17, 'has_come'); $this.Goto('none_made'); $this.Label('has_come'); $this.Put(0, 26, [int]$this.Counters.Make); $this.Mov(2, 16); $this.Call('claim'); $this.IfMoreThan(1, 0, 'making'); $this.Label('none_made'); $this.Imm(1, 0); $this.K.Leave()
            $this.Label('making'); $this.Clock(); $this.Keep(12, 19, [int]$this.Room.Began); $this.And(1, 17, $this.Ring - 1); $this.Times(24, 1, [int]$this.Fast.RingBytes); $this.Sum(24, 24, 18); $this.And(1, 16, 1); $this.Times(1, 1, [OutCall]::JobBytes); $this.Sum(24, 24, 1)
            $this.Mov(0, 24); $this.Put(1, 24, [OutCall]::Codes); $this.And(3, 16, $this.Bytes - 1); $this.Times(3, 3, [OutCall]::TileBytes); $this.Put(4, 18, [int]$this.Fast.Bytes); $this.Sum(3, 3, 4); $this.Put(2, 18, [int]$this.Fast.Small + [OutCall]::Masks); $this.Imm(5, 3); $this.Call('make')
            # the unit's output tables, the low planes' as they come and the high planes' behind them, 8 places further down. The hands' part of the words goes where the answers will need it, because the tile's place is used again before:
            # the rest of each output's scale, twice, and how much finer its numbers are
            $this.Put(1, 24, [OutCall]::Codes + [OutCall]::Scales); $this.And(2, 16, $this.Bytes - 1); $this.Times(2, 2, [OutCall]::Tables); $this.Put(3, 18, [int]$this.Fast.Tables); $this.Sum(2, 2, 3); $this.Imm(4, [HalfKernels]::Above()); $this.K.R2('vsplat', 2, 4); $this.Imm(4, 31744); $this.K.R2('vsplat', 3, 4)
            $this.K.Load('vload', 0, 1, 0); $this.K.R3('vshuffo-h', 4, 0, 0); $this.Imm(4, 1023); $this.K.R2('vsplat', 5, 4); $this.K.R3('vand', 5, 0, 5); $this.Right(3, 17, 1); $this.And(3, 3, 15); $this.Left(3, 3, 10); $this.Put(4, 18, [int]$this.Fast.Rests); $this.Sum(3, 3, 4); $this.And(4, 16, 1); $this.Left(4, 4, 7); $this.Sum(3, 3, 4); $this.K.Store('vstore', 4, 3, 0)
            $this.K.Store('vstore', 5, 3, 256); $this.Imm(27, 3)
            $this.K.Loop(0, 27, 'tables'); $this.K.Load('vload', 0, 1, 0); $this.K.R3('vand', 0, 0, 3); $this.K.Load('vload', 1, 1, 128); $this.K.Store('vstore', 0, 2, 0); $this.K.Store('vstore', 1, 2, 128); $this.K.R3('vsub-w', 0, 0, 2); $this.K.Store('vstore', 0, 2, 256); $this.K.Store('vstore', 1, 2, 384); $this.Mov(1, 1, 256); $this.Mov(2, 2, 512); $this.K.Op('endloop0')
            $this.Tell(); $this.And(1, 16, 15); $this.Left(1, 1, 2); $this.Put(2, 26, [int]$this.Counters.Made); $this.Sum(1, 1, 2); $this.Mov(2, 16, 1); $this.Keep(2, 1, 0); $this.Imm(1, 1); $this.K.Leave(); $this.Close()
        # the oldest answer that nobody has, 16 rows of a batch, two tiles, if the matrix unit is through with it: r1 = 1, otherwise 0
        $this.Open('finish_one', 'Group'); $this.K.Enter(); $this.Get(16, 26, [int]$this.Counters.Finish); $this.IfMoreThan(16, $this.Items - 1, 'none_finished'); $this.Right(17, 16, $this.Log); $this.Left(1, 17, 2); $this.Mov(1, 1, 4); $this.Get(2, 23, [int]$this.Words.Multiplied); $this.IfMore(1, 2, 'none_finished'); if ($this.InFast) { $this.Get(2, 23, [int]$this.Words.Here); $this.IfIs(2, 0, 'none_finished') }
            $this.Put(0, 26, [int]$this.Counters.Finish); $this.Mov(2, 16); $this.Call('claim'); $this.IfMoreThan(1, 0, 'finishing'); $this.Label('none_finished'); $this.Imm(1, 0); $this.K.Leave()
            $this.Label('finishing'); $this.Clock(); $this.Keep(12, 19, [int]$this.Room.Began); $this.And(25, 16, $this.Fours - 1); $this.Whose(); $this.And(1, 17, $this.Places - 1); $this.Times(1, 1, [int]$this.Fast.PlaceBytes); $this.Put(0, 18, [int]$this.Fast.Planes); $this.Sum(0, 0, 1); $this.Times(1, 24, [OutCall]::SumBytes); $this.Sum(0, 0, 1); $this.Left(1, 20, 9); $this.Sum(0, 0, 1)
            $this.Put(1, 23, [OutCall]::IntoAt); $this.Left(2, 25, 8); $this.Sum(1, 1, 2)
            $this.Rows(3, [int]$this.Fast.X, $this.Strips ? 256 : 20480); $this.Left(4, 17, $this.Strips ? 15 : 8); $this.Sum(3, 3, 4); $this.Get(6, 1, 192); $this.And(2, 17, 15); $this.Left(2, 2, 10); $this.Put(4, 18, [int]$this.Fast.Rests); $this.Sum(2, 2, 4); $this.Mov(7, 2, 256); $this.Call('add_six'); $this.Tell(); if ($this.Strips) { $this.Bump([int]$this.Counters.Added) }; $this.And(1, 17, $this.Places - 1); $this.Left(1, 1, 2); $this.Put(0, 26, [int]$this.Counters.Places); $this.Sum(0, 0, 1); $this.Call('bump'); $this.Imm(1, 1); $this.K.Leave(); $this.Close()
        # when all answers are in: x out, and digests: 0 the codes, 1 x
        $this.Open('line_end', 'Group'); $this.K.Enter(); if ($this.Ahead) { $this.Get(1, 23, [int]$this.Words.Wants); $this.IfIs(1, 0, 'leave') }; [int]$all = $this.Fours * ([OutCall]::Batches / $this.Places); for ([int]$p = 0; $p -lt $this.Places; $p++) { [string]$to = $this.Look(); $this.Get(2, 26, [int]$this.Counters.Places + 4 * $p); $this.IfMoreThan(2, $all - 1, $to); $this.Or('leave') }
            $this.Call('digest_new'); for ([int]$g = 0; $g -lt $this.Groups; $g++) { $this.Slice($g); $this.Coded(0, [int]$this.Fast.Inner, [OutCall]::CodeBytes); $this.Piece(192, 4, 2048) }; $this.Imm(0, 0); $this.Call('digest_out')
            $this.Call('digest_new'); for ([int]$g = 0; $g -lt $this.Groups; $g++) { $this.Slice($g); $this.Rows(0, [int]$this.Fast.X, 20480); $this.Piece(1, 2560, 0) }; $this.Imm(0, 1); $this.Call('digest_out')
            if (!$this.Onward) { for ([int]$g = 0; $g -le $this.Groups - 1; $g++) { $this.Put(25, 20, 4 * $g); $this.Rows(0, [int]$this.Fast.X, 20480); $this.Times(14, 25, 16 * 20480); $this.Put(3, 23, 8192); $this.Sum(3, 3, 14); $this.Imm(2, 2560); $this.K.Loop(0, 2, "out$g"); $this.K.Load('vload', 0, 0, 0); $this.K.Store('vstore', 0, 3, 0); $this.Mov(0, 0, 128); $this.Mov(3, 3, 128); $this.K.Op('endloop0') } }
            $this.K.Leave(); $this.Close()
    }
    # r12 a job's weights, r9 its place for sums, r27 the codes, r14 the output tables; for each 64 rows the sums of three times 1,024 inputs go out as two planes of bytes each, with the output's scale in them
    [void] JobTiles() {
        if ($this.Emulate) {
            $this.Imm(0, 4); $this.Imm(2, 3); $this.Imm(5, [OutCall]::SumBytes); $this.Imm(25, [OutCall]::CodeBytes); $this.Put(7, 23, $this.LongAt); foreach ($one in [int[][]]@([int[]]@(0, 0), [int[]]@(2, 4), [int[]]@(12, 8), [int[]]@(9, 12), [int[]]@(5, 16), [int[]]@(14, 44))) { $this.Keep($one[0], 7, $one[1]) }; $this.Call('settle')
            for ([int]$g = 0; $g -le $this.Groups - 1; $g++) {
                $this.Put(7, 23, $this.LongAt); $this.Get(1, 7, 4); $this.Keep(1, 7, 20); $this.Get(1, 7, 44); $this.Keep(1, 7, 40); $this.Get(1, 7, 8); $this.Keep(1, 7, 24); $this.Get(1, 7, 12); if ($g) { $this.Get(2, 7, 16); $this.Sum(1, 1, 2); $this.Keep(1, 7, 12); $this.Sum(27, 27, 25) }; $this.Keep(1, 7, 28); $this.Keep(27, 7, 32)
                $this.Label("byte_span$g"); $this.Put(7, 23, $this.LongAt); $this.Get(1, 7, 0); $this.Left(1, 1, 1); $this.Keep(1, 7, 36); $this.Call('byte_zero'); $this.Label("byte_set$g"); $this.Put(7, 23, $this.LongAt); $this.Get(10, 7, 32); $this.Get(12, 7, 24); $this.Call('byte_set'); $this.Put(7, 23, $this.LongAt); $this.Get(1, 7, 32); $this.Put(1, 1, 8192); $this.Keep(1, 7, 32); $this.Get(1, 7, 24); $this.Put(1, 1, 4096); $this.Keep(1, 7, 24); $this.Get(1, 7, 36); $this.Mov(1, 1, -1); $this.Keep(1, 7, 36); $this.IfMoreThan(1, 0, "byte_set$g")
                $this.Call('byte_out'); $this.Put(7, 23, $this.LongAt); $this.Get(1, 7, 20); $this.Mov(1, 1, -1); $this.Keep(1, 7, 20); $this.IfMoreThan(1, 0, "byte_span$g")
            }; $this.Put(7, 23, $this.LongAt); $this.Get(9, 7, 28); return
        }
        # Written as weight.n; ProgramLibrary.Make, given 0xF1, makes weight.sm of it, whose bytes 00 to 7F are 0 to 127 and 80 to FF -1 to -128. Every step of an address stands in the packet of the instruction that used it
        $this.Mov(4, 12); $this.Mov(3, 9); $this.Imm(6, 4); $this.Mov(7, 14); $this.Table(7)
        # eight sets, then the job before is told, and the rest
        $this.Mov(10, 27); $this.ByteAdds(6, 'byte_first', 0); $this.Get(1, 23, [int]$this.Words.Ends); $this.Get(0, 1, -2048); $this.Get(0, 1, -4096); $this.Tell(); $this.Keep(16, 23, [int]$this.Words.Multiplied); $this.ByteRead(); $this.Imm(1, 2); $this.K.Loop(1, 1, 'byte_span'); $this.Take(7); $this.ByteAdds(6, 'byte_adds', 7); $this.ByteRead(); $this.K.Op('endloop1')
        for ([int]$g = 1; $g -lt $this.Groups; $g++) { $this.Put(27, 27, [OutCall]::CodeBytes); $this.Put(3, 3, [OutCall]::SumBytes); $this.Mov(10, 27); $this.Mov(12, 4); $this.Mov(9, 3); $this.Mov(7, 14); $this.Imm(1, 3); $this.K.Loop(1, 1, "byte_span$g"); $this.Take(7); $this.ByteAdds(6, "byte_adds$g", 7); $this.ByteRead(); $this.K.Op('endloop1') }
    }
    hidden [void] Unit() {
        # The matrix unit's jobs. r16 jobs done, r19 jobs that the feeder has cleared, as last seen. That a job's sums are there is told while the next one runs; before the thread waits, it tells. Waits are timed by what was missing
        $this.Open('matrix', 'Group'); $this.K.Enter(); $this.Imm(16, 0); $this.Imm(19, 0); $this.Put(1, 18, [int]$this.Fast.Planes + 4096); $this.Keep(1, 23, [int]$this.Words.Ends); $this.Constants(); if (!$this.Emulate) { $this.K.Op('mxclracc') }
            $this.Label('job'); $this.IfMore(19, 16, 'cleared'); $this.Get(19, 23, [int]$this.Words.Cleared); $this.IfMore(19, 16, 'cleared')
            $this.Since(); $this.Call('settle'); $this.Get(17, 23, [int]$this.Words.Why); [string]$to = $this.Look(); $this.Get(19, 23, [int]$this.Words.Cleared); $this.IfMore(19, 16, $to); $this.Or('stopped'); $this.Clock(); $this.Keep(12, 23, 500); $this.Get(13, 23, 412); $this.K.R3('sub', 12, 12, 13); $this.Sum(14, 17, 23); $this.Get(13, 14, [int]$this.Words.Ticks); $this.Sum(12, 12, 13); $this.Keep(12, 14, [int]$this.Words.Ticks); $this.Constants()
            $this.Label('cleared'); $this.And(1, 16, 15); $this.Left(1, 1, 4); $this.Put(2, 26, [int]$this.Counters.Next); $this.Sum(1, 1, 2); $this.Get(12, 1, 0); $this.Get(9, 1, 4); $this.Get(27, 1, 8); $this.Get(14, 1, 12)
            $this.JobTiles(); $this.Keep(9, 23, [int]$this.Words.Ends); $this.Mov(16, 16, 1); $this.IfMoreThan(16, $this.Jobs - 1, 'last'); $this.Goto('job'); $this.Label('last'); $this.Since(); $this.Call('settle'); $this.Label('stopped'); $this.K.Leave(); $this.Close()
    }
    hidden [void] Feeder() {
        # Copies, and the jobs that may begin: a job must be bytes, its batch's place empty, and the codes of its half there. r24 batches asked for, r19 batches here, r17 jobs cleared, r27 how often nothing moved
        $this.Open('feeder', 'Group'); $this.K.Enter(); $this.Imm(24, 0); $this.Imm(19, 0); $this.Imm(17, 0); $this.Imm(27, 0); $this.Imm(22, 0)
            $this.Label('tend'); $this.Sum(25, 24, 19); $this.Sum(25, 25, 17); $this.Call('pump')
            if ($this.InFast) {
                $this.IfMoreThan(22, 1, 'x_done'); $this.IfMoreThan(22, 0, 'x_asked'); if ($this.Early) { $this.PriorHands(2); $this.IfMoreThan(2, 0, 'x_may'); $this.Goto('x_done'); $this.Label('x_may') }; if ($this.Strips) { $this.SendStrips('x_comes', [int]$this.Fast.X, [OutLineProgram]::StripsAt, $false) } else { for ([int]$g = 0; $g -le $this.Groups - 1; $g++) { $this.Put(10, 20, $g * [OutCall]::XBytes); $this.Put(11, 18, [int]$this.Fast.X + $g * [OutCall]::XBytes); $this.Send([int]$this.Chain.X + $g, [OutCall]::XBytes) } }; $this.Imm(22, 1)
                $this.Label('x_asked'); $this.Put(1, 23, $this.Strips ? [OutLineProgram]::StripsAt + 128 * 79 : [int]$this.Words.Descriptors + 64 * ([int]$this.Chain.X + $this.Groups - 1)); $this.Done(2, 1); $this.IfMoreThan(2, 0, 'x_came'); $this.Goto('x_done'); $this.Label('x_came'); $this.Tell(); $this.Imm(1, 1); $this.Keep(1, 23, [int]$this.Words.Here); $this.Imm(22, 2); $this.Label('x_done')
            }
            # x1 back to main memory, when all sums are in it; and the feeder may leave when it is there
            if ($this.Strips) {
                $this.Get(2, 23, [int]$this.Words.OutSent); $this.IfMoreThan(2, 0, 'out_sent'); $this.Get(2, 26, [int]$this.Counters.Added); $this.IfMoreThan(2, $this.Items - 1, 'out_now'); $this.Goto('out_looked'); $this.Label('out_now'); $this.Tell(); $this.Imm(2, 1); $this.Keep(2, 23, [int]$this.Words.OutSent); $this.SendStrips('x_goes', [int]$this.Fast.X, [OutLineProgram]::StripsAt + 128 * 80, $true)
                $this.Label('out_sent'); $this.Get(2, 23, [int]$this.Words.OutGone); $this.IfMoreThan(2, 0, 'out_looked'); $this.Put(1, 23, [OutLineProgram]::StripsAt + 128 * 159); $this.Done(2, 1); $this.IfMoreThan(2, 0, 'out_there'); $this.Goto('out_looked'); $this.Label('out_there'); $this.Tell(); $this.Imm(1, 1); $this.Keep(1, 23, [int]$this.Words.OutGone); $this.Label('out_looked')
            }
             $this.Get(2, 23, [int]$this.Words.Given); $this.IfMoreThan(2, 0, 'clear'); $this.Put(1, 23, [int]$this.Words.Descriptors + 64 * [int]$this.Chain.Small); $this.Done(2, 1); $this.IfMoreThan(2, 0, 'give'); $this.Goto('clear'); $this.Label('give'); $this.Tell(); $this.Imm(1, 1); $this.Keep(1, 23, [int]$this.Words.Given)
            $this.Label('clear'); $this.IfMoreThan(17, $this.Jobs - 1, 'tended'); $this.Imm(7, 4); $this.And(1, 17, 15); $this.Left(1, 1, 2); $this.Put(2, 26, [int]$this.Counters.Made); $this.Sum(1, 1, 2); $this.Get(2, 1, 0); $this.IfMore(2, 17, 'clear_tile'); $this.Goto('not_yet')
            $this.Label('clear_tile'); $this.Imm(7, 8); $this.Right(16, 17, 2); $this.And(2, 16, $this.Places - 1); $this.Times(9, 2, [int]$this.Fast.PlaceBytes); $this.Put(3, 18, [int]$this.Fast.Planes); $this.Sum(9, 9, 3); $this.Left(2, 2, 2); $this.Put(3, 26, [int]$this.Counters.Places); $this.Sum(2, 2, 3); $this.Get(2, 2, 0); $this.Right(3, 16, [int][Math]::Log2($this.Places)); $this.Times(3, 3, $this.Fours); $this.IfMore(3, 2, 'not_yet')
            $this.Imm(7, 12); $this.Put(6, 18, [int]$this.Fast.Inner); $this.Put(2, 26, [int]$this.Counters.Blocks); $this.And(3, 17, 2); $this.IfMoreThan(3, 0, 'clear_second'); $this.Goto('clear_half'); $this.Label('clear_second'); $this.Put(6, 6, 3 * [OutCall]::PieceBytes); $this.Mov(2, 2, 4); $this.Label('clear_half'); $this.Get(2, 2, 0); $this.IfMoreThan(2, $this.Fours - 1, 'clear_codes'); $this.Goto('not_yet')
            $this.Label('clear_codes'); $this.And(8, 17, 15); $this.Left(8, 8, 4); $this.Put(2, 26, [int]$this.Counters.Next); $this.Sum(8, 8, 2); $this.And(3, 17, $this.Bytes - 1); $this.Times(1, 3, [OutCall]::TileBytes); $this.Put(2, 18, [int]$this.Fast.Bytes); $this.Sum(1, 1, 2); $this.Keep(1, 8, 0); $this.Times(1, 3, [OutCall]::Tables); $this.Put(2, 18, [int]$this.Fast.Tables); $this.Sum(1, 1, 2); $this.Keep(1, 8, 12)
            $this.And(3, 17, 1); $this.Times(3, 3, [OutCall]::SumBytes / 2); $this.Sum(9, 9, 3); $this.And(3, 17, 2); $this.Times(3, 3, [OutCall]::SumBytes / 8); $this.Sum(9, 9, 3); $this.Keep(9, 8, 4); $this.Keep(6, 8, 8); $this.Tell(); $this.Mov(17, 17, 1); $this.Keep(17, 23, [int]$this.Words.Cleared); $this.Goto('clear')
            $this.Label('not_yet'); $this.Keep(7, 23, [int]$this.Words.Why)
            $this.Label('tended'); $this.Get(7, 23, [int]$this.Words.Quit); $this.IfMoreThan(7, 0, 'fed_up'); $this.IfMoreThan(17, $this.Jobs - 1, 'all_cleared'); $this.Goto('tend_on'); $this.Label('all_cleared'); if ($this.Strips) { $this.Get(2, 23, [int]$this.Words.OutGone); $this.IfIs(2, 0, 'tend_on') }; $this.IfMoreThan(19, $this.Jobs / 2 - 1, 'fed_up')
            $this.Label('tend_on'); $this.Sum(1, 24, 19); $this.Sum(1, 1, 17); $this.Mov(27, 27, 1); $this.IfMore(1, 25, 'moved'); $this.Goto('still'); $this.Label('moved'); $this.Imm(27, 0); $this.Label('still')
            if (!$this.Emulate -or $this.Stall) { $this.Imm(14, $this.Stall ? 300000 : 33554432); $this.K.R3('gt', 0, 14, 27); $this.K.Steps.Add(@{ Op = 'jump-p'; u = 0; Label = 'call_calm' }); $this.Imm(7, 98); $this.Keep(7, 23, [int]$this.Words.Quit); $this.Label('calm') }; $this.Breathe(); $this.Goto('tend')
            $this.Label('fed_up'); $this.K.Leave(); $this.Close()
        # Weights as far ahead as there are places: one is free once both tiles of the batch that was there are bytes. And which batches are here, for the hands; only this thread looks at the descriptors.
        $this.Open('pump', 'Group'); $this.K.Steps.Add(@{ Op = 'allocframe'; Bytes = 8 }); $this.Label('weigh'); $this.IfMoreThan(24, $this.Jobs / 2 - 1, 'weighed'); $this.Mov(5, 24, -$this.Ring); $this.Imm(14, 0); $this.K.R3('gt', 0, 14, 5); $this.K.Steps.Add(@{ Op = 'jump-p'; u = 0; Label = 'call_ask_batch' })
            $this.Left(5, 5, 1); $this.Put(4, 26, [int]$this.Counters.Made); $this.And(3, 5, 15); $this.Left(3, 3, 2); $this.Sum(3, 3, 4); $this.Get(1, 3, 0); $this.IfMore(1, 5, 'one_gone'); $this.Goto('weighed'); $this.Label('one_gone'); $this.Get(1, 3, 4); $this.Mov(5, 5, 1); $this.IfMore(1, 5, 'ask_batch'); $this.Goto('weighed')
            $this.Label('ask_batch'); $this.Imm(3, 2 * [OutCall]::JobBytes)
            $this.Get(10, 23, [int]$this.Words.AskAt); $this.Sum(5, 10, 3); $this.Keep(5, 23, [int]$this.Words.AskAt); $this.And(5, 24, $this.Ring - 1); $this.Times(11, 5, [int]$this.Fast.RingBytes); $this.Sum(11, 11, 18); $this.And(5, 24, [int]$this.Chain.Tiles - 1); $this.Left(5, 5, 6); $this.Put(1, 23, [int]$this.Words.Descriptors); $this.Sum(1, 1, 5); $this.Call('send'); $this.Mov(24, 24, 1); $this.Goto('weigh')
            $this.Label('weighed'); $this.IfMore(24, 19, 'awaited'); $this.K.Op('dealloc-return'); $this.Label('awaited'); $this.And(5, 19, [int]$this.Chain.Tiles - 1); $this.Left(5, 5, 6); $this.Put(1, 23, [int]$this.Words.Descriptors); $this.Sum(1, 1, 5); $this.Done(2, 1); $this.IfMoreThan(2, 0, 'arrived'); $this.K.Op('dealloc-return'); $this.Label('arrived'); $this.Mov(19, 19, 1); $this.Tell(); $this.Keep(19, 26, [int]$this.Counters.Arrived); $this.Goto('weighed'); $this.Close()
        # 16 rows of 1,024: the transform in 16 bits. The codes' order within 128 is ShortKernels::Column's, and the weights have it too. r0 the first row, int32   r2 where its rows stand in the first tile   r3 steps   r4 what 1 is worth in each row
        $this.Open('codes_1024', 'Group'); $this.K.Enter(); $this.Mov(24, 0); $this.Mov(26, 2); $this.Mov(27, 3); $this.Mov(17, 4); $this.Imm(16, 0)
            $this.Label('halves'); if ($this.InFast) { $this.And(1, 16, 1); $this.IfIs(1, 1, 'second_row'); $this.Mov(0, 24); $this.Near(1, [int]$this.Own.Wholes); $this.Call('wholes'); $this.Near(0, [int]$this.Own.Wholes); $this.Goto('row_here'); $this.Label('second_row'); $this.Near(0, [int]$this.Own.Wholes + 4096); $this.Mov(24, 24, -4096); $this.Label('row_here') } else { $this.Mov(0, 24) }; $this.Get(1, 17, 0); $this.Mov(2, 27); $this.And(3, 16, 3); $this.Left(3, 3, 10); $this.Near(4, [int]$this.Own.Codes); $this.Sum(3, 3, 4); $this.K.R3('sub', 4, 22, 23); $this.Mov(4, 4, -[int]$this.Words.Hands); $this.Times(4, 4, 17); $this.Put(14, 23, [OutCall]::ScratchAt($this.Groups)); $this.Sum(4, 4, 14); $this.Put(5, 21, [OutCall]::Short); $this.Call('row_short'); $this.And(1, 16, 3); $this.IfIs(1, 3, 'halves_tile'); $this.Goto('halves_on')
            $this.Label('halves_tile'); $this.Near(0, [int]$this.Own.Codes); $this.Mov(1, 26); $this.Imm(2, 8); $this.Imm(3, 1024); $this.Call('tile_codes'); $this.Mov(26, 26, 128); $this.Label('halves_on'); $this.Put(24, 24, 4096); $this.Mov(17, 17, 4); $this.Mov(27, 27, 4); $this.Mov(16, 16, 1); $this.IfMoreThan(16, 15, 'halves_done'); $this.Goto('halves'); $this.Label('halves_done'); $this.K.Leave(); $this.Close()
    }
    hidden [void] Kernels() {
        if ($this.InFast) { $this.Kernel('wholes', 'Lanes', [RecurrenceKernels]::Wholes('wholes')) }
        $this.Kernel('make', 'Group', [UnpackKernels]::Unpack('make')); $this.Kernel('row_short', 'Group', [ShortKernels]::RowShort('row_short')); $this.Kernel('tile_codes', 'Group', [HeadKernels]::TileCodes('tile_codes')); $this.Kernel('whole', 'Group', [HalfKernels]::Whole('whole')); $this.Kernel('add_six', 'Group', [HalfKernels]::Add('add_six', 6, 2, $this.Strips ? 256 : 20480))
    }
}
