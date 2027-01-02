# The feed-forward half for 256 rows a call: FeedLine.Program.ps1's line of work, with x in main memory and only eight slices of its columns in fast memory. PSC compiles it behind FeedLine.Program.ps1 (README.md).
#
# x1 comes in and x2 goes out by strips (../Strips.ps1): 80 strips of 64 columns, in a strip all rows of the pass, 64 int32 each, 2^-20. So a strip is one plain copy. x comes in whole once, for its norm, where the sums and products stand
# afterwards. Then a strip comes in for each of down's four rounds, gets the round's sums added and goes out again, to where x2 belongs. Two tiles of down are the 64 columns of a strip.
# Down's codes have five rooms and not nine, so down goes in rounds of four pieces, the last of five, and each round runs after gate and up of the piece that follows it. The matrix unit walks through a round's pieces from room to room,
# so a round's pieces stand in the record in the order of their rooms, and the record isn't the one of the other line: FeedSlices::Record makes this one out of that one.
class FeedSlices {
    static [int] $Rooms = 5; static [int] $Strips = 80; static [int] $Turns = 320; static [int] $Slots = 8; static [int] $WorkBytes = 61440
    # the pieces of a round in the order of their rooms, the first one's room, and the piece after whose gate and up the round runs
    static [int[][]] Rounds() { return [int[][]]@([int[]]@(0, 1, 2, 3), [int[]]@(5, 6, 7, 4), [int[]]@(8, 9, 10, 11), [int[]]@(13, 14, 15, 16, 12)) }
    static [int] First([int] $round) { if ($round -eq 1) { return 1 }; return 0 }
    static [int] After([int] $round) { return [Math]::Min(16, 4 * $round + 4) }
    static [int] Room([int] $piece) { if ($piece -lt 5) { return $piece }; if ($piece -lt 8) { return $piece - 4 }; if ($piece -lt 12) { return $piece - 8 }; if ($piece -eq 12) { return 4 }; return $piece - 13 }
    static [int] StripBytes([int] $groups) { return 16384 * $groups }
    # Fast memory. What the matrix unit reads or writes lies in one page of 4 MiB each; its weights and its codes may lie in different ones. X is there until all rows have codes and lies over the sums, the products, the slices,
    # down's codes and the end of the tiles as bytes, so no tile is made before that.
    static [hashtable] Map([int] $groups, [int] $places, [int] $bytes, [int] $ring, [long] $vtcm) {
        [hashtable] $m = @{ Ring = 0; RingBytes = 87040; PlaceBytes = 40960 * $groups; WorkBytes = [FeedSlices]::WorkBytes; SliceBytes = [FeedSlices]::StripBytes($groups) }; [int] $at = $ring * [int]$m.RingBytes
        $m.Codes = $at; $at += $groups * [LineCall]::CodeBytes; $m.Small = $at; $at += [LineCall]::SmallBytes; $m.Tables = $at; $at += $bytes * [LineCall]::Tables; $m.Rests = $at; $at += 16384
        $m.Work = $at; $at += 4 * [int]$m.WorkBytes; [int] $kept = $at; $m.Bytes = $at; $at += $bytes * [LineCall]::TileBytes; $m.Planes = $at; $at += $places * [int]$m.PlaceBytes
        $m.Product = $at; $at += 2 * $groups * 262144; $m.Slices = $at; $at += [FeedSlices]::Slots * [int]$m.SliceBytes; [int] $inner_ = [FeedSlices]::Rooms * $groups * [LineCall]::PieceBytes
        if (($at -shr 22) -ne (($at + $inner_ - 1) -shr 22)) { $at = ($at + 4194303) -band -4194304 }; $m.Inner = $at; $at += $inner_; $m.End = $at; $m.X = [int]($vtcm - $groups * [LineCall]::XBytes)
        if ([int]$m.X -lt $kept) { throw "x for its norm would lie over what is in use: it begins at $([int]$m.X), and that ends at $kept." }; return $m
    }
    # as LineCall::Batches_. Of a strip of gate and up: the piece, 256 times the eighth of it, 65,536 times the piece's room. Of two tiles of down: which slice of the 320, 65,536 times the round's first room, and 2^24 for every other round
    static [int[][]] Batches_() {
        [Collections.Generic.List[int[]]] $made = [Collections.Generic.List[int[]]]::new(); [int[][]] $rounds_ = [FeedSlices]::Rounds(); [int] $b = 0; [int] $jobs_ = 0
        for ([int] $s = 0; $s -lt 17; $s++) {
            for ([int] $c = 0; $c -lt 8; $c++) { $jobs_ += 8; [int] $need = 640; if ($s -gt 1) { $need = 1024 + 4 * ($s - 2) }; $made.Add([int[]]@($jobs_, 0, ($s + 256 * $c + 65536 * [FeedSlices]::Room($s)), $need)) }
            if ($s -eq [FeedSlices]::After($b)) { for ([int] $t = 0; $t -lt 80; $t++) { $jobs_ += 2; $made.Add([int[]]@($jobs_, $rounds_[$b].Length, (80 * $b + $t + 65536 * [FeedSlices]::First($b) + 16777216 * ($b -band 1)), (1152 + 4 * $b))) }; $b++ }
        }
        return $made.ToArray()
    }
    static [int[]] Jobs_() {
        [Collections.Generic.List[int]] $made = [Collections.Generic.List[int]]::new(); [int] $n = 0; foreach ($one in [FeedSlices]::Batches_()) { [int] $from = $made.Count; while ($made.Count -lt $one[0]) { $made.Add($n + 65536 * ($made.Count - $from) + 16777216 * $one[1]) }; $n++ }
        return $made.ToArray()
    }
    static [void] Words([int[]] $from, [byte[]] $to, [int] $at) { [Buffer]::BlockCopy($from, 0, $to, $at, 4 * $from.Length) }
    # A layer's record for this program out of the one that LineCall's order has: the same tiles, every byte of them, and down's grains with other neighbours. $at: where the record begins in both
    static [byte[]] Record([byte[]] $given, [int] $at) {
        [byte[]] $made = [byte[]]$given.Clone(); [int[]] $old = [LineCall]::Jobs_(); [int[][]] $batches = [LineCall]::Batches_(); [int[]] $gateAt = [int[]]::new(1088); [int[]] $downAt = [int[]]::new(2720); [int[]] $downOf = [int[]]::new(2720); [int] $g = 0; [int] $from = $at + [LineCall]::Stream
        for ([int] $n = 0; $n -lt $old.Length; $n++) {
            [int] $pieces = $old[$n] -shr 24; if (!$pieces) { $gateAt[$g] = $from; $g++ }
            else { [int[]] $batch = $batches[$old[$n] -band 65535]; [int] $tile = ($batch[2] -band 65535) + (($old[$n] -shr 16) -band 255); [int] $first_ = [FeedCall]::Blocks()[[int](($batch[3] - 1152) / 4)][0]; for ([int] $k = 0; $k -lt $pieces; $k++) { $downAt[160 * ($first_ + $k) + $tile] = $from; $downOf[160 * ($first_ + $k) + $tile] = $pieces } }
            $from += [LineCall]::JobBytes($pieces)
        }
        [int[]] $jobs_ = [FeedSlices]::Jobs_(); [FeedSlices]::Words($jobs_, $made, $at + [LineCall]::JobsAt); [int[][]] $mine = [FeedSlices]::Batches_(); for ([int] $n = 0; $n -lt $mine.Length; $n++) { [FeedSlices]::Words($mine[$n], $made, $at + [LineCall]::BatchesAt + 16 * $n) }
        [int] $to = $at + [LineCall]::Stream; $g = 0
        for ([int] $n = 0; $n -lt $jobs_.Length; $n++) {
            [int] $pieces = $jobs_[$n] -shr 24; if (!$pieces) { [Buffer]::BlockCopy($given, $gateAt[$g], $made, $to, [LineCall]::JobBytes(0)); $g++ }
            else {
                # a tile of n pieces: all their 2-bit weights, 8,192 bytes each, then all their scales, then all their output tables, 256 bytes each
                [int[]] $batch = $mine[$jobs_[$n] -band 65535]; [int] $slice = $batch[2] -band 65535; [int] $tile = 2 * ($slice % 80) + (($jobs_[$n] -shr 16) -band 255); [int[]] $order = [FeedSlices]::Rounds()[[int][Math]::Floor($slice / 80.0)]
                for ([int] $k = 0; $k -lt $pieces; $k++) {
                    [int] $q = 160 * $order[$k] + $tile; [int] $many = $downOf[$q]; [int] $in = [FeedSlices]::In($order[$k]); [int] $tileAt = $downAt[$q]
                    [Buffer]::BlockCopy($given, $tileAt + 8192 * $in, $made, $to + 8192 * $k, 8192); [Buffer]::BlockCopy($given, $tileAt + 8192 * $many + 256 * $in, $made, $to + 8192 * $pieces + 256 * $k, 256); [Buffer]::BlockCopy($given, $tileAt + 8448 * $many + 256 * $in, $made, $to + 8448 * $pieces + 256 * $k, 256)
                }
            }
            $to += [LineCall]::JobBytes($pieces)
        }
        if ($to -ne $from) { throw 'The two records differ in length.' }; return $made
    }
    # which piece of its block a piece is in the other line's order
    static [int] In([int] $piece) { foreach ($one in [FeedCall]::Blocks()) { if ($piece -ge $one[0] -and $piece -lt $one[0] + $one[1]) { return $piece - $one[0] } }; throw 'There are 17 pieces.' }
    # rows of 5,120 int32, one behind the other, to strips, and back
    static [void] Turn([byte[]] $from, [int] $at, [byte[]] $to, [int] $toAt, [int] $rows, [bool] $back) {
        for ([int] $r = 0; $r -lt $rows; $r++) { for ([int] $s = 0; $s -lt 80; $s++) { [int] $row = 20480 * $r + 256 * $s; [int] $strip = 256 * ($rows * $s + $r); if ($back) { [Buffer]::BlockCopy($from, $at + $strip, $to, $toAt + $row, 256) } else { [Buffer]::BlockCopy($from, $at + $row, $to, $toAt + $strip, 256) } } }
    }
}

class FeedSlicesProgram : FeedLineProgram {
    [hashtable]$Slice_; [int]$SliceAt
    # The base is made for 64 rows, which always fit, and everything that hangs on their number is set again here
    FeedSlicesProgram([int]$Groups, [long]$VtcmBytes, [bool]$Emulate, [bool]$Stall, [bool]$Late, [bool]$Touch) : base(1, 4, 8, 4, $VtcmBytes, $Emulate, $Stall, $Late, $Touch, $true) {
        $this.Groups = $Groups; $this.Fast = [FeedSlices]::Map($Groups, $this.Places, $this.Bytes, $this.Ring, $VtcmBytes); if ([int]$this.Fast.End -gt $VtcmBytes) { throw "$Groups times 64 rows take $([int]$this.Fast.End) bytes of fast memory." }
        $this.Fours = 4 * $Groups; $this.Items = [LineCall]::Batches * $this.Fours; $this.Rooms = [LineCall]::Stacks($Groups, 7); $this.Share = $this.Rooms + 16384; $this.Units = $this.Share + 4096; $this.ScalesAt = $this.Rooms + 32768; $this.WorthsAt = $this.ScalesAt + $this.Fours * 4352
        $this.StandAt = [LineCall]::Stacks($Groups, 6); $this.LongAt = [LineCall]::Output($Groups); $this.Chain = @{ Tiles = 2 * $this.Ring; X = 2 * $this.Ring; Small = 2 * $this.Ring + $Groups }; $this.Own = @{ Turned = 0; Codes = 20480; Turned1 = 0; Codes1 = 20480; Row = 40960 }
        # Beside the counters of the other line: Slid, for each slot how often 16 rows of a slice got their sums; Here, slices that have come in, all in all. The rest is the feeder's own: slices asked for, sent out and gone, where the next ones
        # stand in x, all four added up, and where x1 is. Their descriptors stand behind the digests, eight for coming in and eight for going out.
        $this.Slice_ = @{ Slid = 2688; Here = 2816; Ask = 2944; Sent = 2948; Gone = 2952; AskOff = 2956; SentOff = 2960; Sum = 2964; Input = 2968 }; $this.SliceAt = 6144
        [int]$page = 2048; [int]$slice = [int]$this.Fast.PlaceBytes; $this.Matrix('The tiles as bytes', [int]$this.Fast.Bytes, $page, $this.Bytes * 80, $page); $this.Matrix('The sums', [int]$this.Fast.Planes, $page, [int]($this.Places * $slice / $page), $page); $this.Matrix('The codes of x', [int]$this.Fast.Codes, $page, $Groups * 160, $page); $this.Matrix('The codes for down', [int]$this.Fast.Inner, $page, $Groups * [FeedSlices]::Rooms * 32, $page)
    }
    hidden [void] Without([string[]]$names) { foreach ($name in $names) { [int]$at = -1; for ([int]$n = 0; $n -lt $this.Parts.Count; $n++) { if ([string]$this.Parts[$n].Name -ceq $name) { $at = $n } }; if ($at -lt 0) { throw "There is no part $name." }; $this.Parts.RemoveAt($at) } }
    [void] Build() {
        $this.Thread(); $this.SliceFeederThread(); $this.Hand(); $this.AddSendPart(); $this.AddSettlePart(); $this.Account(); $this.AddClaimParts(); $this.Line(); $this.Without([string[]]@('line_start', 'finish_one', 'line_end')); $this.SliceLine(); $this.Unit(); $this.Feeder(); $this.Without([string[]]@('feeder')); $this.SliceFeeder()
        $this.Kernels(); $this.Without([string[]]@('codes_5120', 'add_four', 'add_five')); $this.SliceKernels()
    }
    hidden [void] SliceFeederThread() {
        # ======== the feeder. r18 fast memory, r20 input, r21 given, r23 record, r26 the counters
        $this.Label('feeder_'); $this.K.Steps.Add(@{ Op = 'allocframe'; Bytes = 16 }); $this.Mov(16, 0); $this.Get(18, 16, 0); $this.Get(21, 16, 4); $this.Get(23, 16, 8); $this.Get(20, 16, 12); $this.Put(26, 23, $this.Share); $this.Keep(20, 26, [int]$this.Slice_.Input)
        # a record in the other line's order has gate and up there: 97 says so
        $this.Put(1, 21, [LineCall]::BatchesAt + 16 * 40); $this.Get(1, 1, 4); $this.IfIs(1, 4, 'ours'); $this.Imm(7, 97); $this.Keep(7, 23, [int]$this.Words.Quit); $this.Label('ours')
        for ([int]$g = 0; $g -lt $this.Groups; $g++) { $this.Put(10, 20, $g * [LineCall]::XBytes); $this.Put(11, 18, [int]$this.Fast.X + $g * [LineCall]::XBytes); $this.Send([int]$this.Chain.X + $g, [LineCall]::XBytes) }
        $this.Mov(10, 21); $this.Put(11, 18, [int]$this.Fast.Small); $this.Send([int]$this.Chain.Small, [LineCall]::SmallBytes)
        $this.Put(1, 21, [LineCall]::Stream); $this.Keep(1, 23, [int]$this.Words.AskAt); $this.Call('feeder')
        $this.Imm(0, 0); if (!$this.Emulate) { $this.K.Steps.Add(@{ Op = 'dmwait'; d = 0 }) }; $this.Keep(0, 23, [int]$this.Words.Engine); $this.Tell(); $this.Imm(1, 1); $this.Keep(1, 23, [int]$this.Words.Fed); if ($this.Emulate) { $this.Imm(0, 0); $this.Imm(6, 93); $this.System(1) } else { $this.Imm(0, 0); $this.Import('qurt_thread_exit') }
    }
    # where a round's numbers for 16 rows stand, what down's sums are worth: r{d}, from r25 and the half at r{half}. In the record, so in cached memory: a hand loads them one by one, and a single load out of fast memory takes 47 ns on the phone
    hidden [void] Half([int]$d, [int]$half) { $this.Left(14, 25, 9); $this.Put($d, 23, $this.Units + 3072); $this.Sum($d, $d, 14); $this.Left(14, $half, 8); $this.Sum($d, $d, 14) }
    hidden [void] SliceLine() {
        # x to the norm's codes, and what a code is worth in the products of gate and up. Nobody goes on before all rows have theirs, because x lies over what comes next
        $this.Open('line_start', 'Group'); $this.K.Enter(); $this.Label('starting'); $this.Bump([int]$this.Counters.First); $this.Mov(25, 1, -1); $this.IfMoreThan(25, $this.Fours - 1, 'started'); $this.Whose()
            $this.Imm(2, [BitConverter]::SingleToInt32Bits([float][Math]::Pow(2, -20))); $this.Worth(1, 2); for ([int]$i = 0; $i -le 15; $i++) { $this.Keep(2, 1, 4 * $i) }
            $this.Left(14, 25, 12); $this.Put(0, 18, [int]$this.Fast.X); $this.Sum(0, 0, 14); $this.Put(1, 18, [int]$this.Fast.Small + [int]$this.Small.Gains); $this.Coded(2, [int]$this.Fast.Codes, [LineCall]::CodeBytes); $this.Worth(3, 0); $this.Worth(4, 2); $this.Number(5, 'Gains'); $this.Number(6, 'Share'); $this.Call('codes_strips'); $this.Worth(0, 0); $this.Number(1, 'GateUnit'); $this.Scales(2); $this.Call('units')
            $this.Worth(1, 0); $this.Worth(2, 1); $this.Number(3, 'InnerUnit'); for ([int]$i = 0; $i -le 15; $i++) { $this.Get(4, 1, 4 * $i); $this.K.R3('sfmpy', 4, 4, 4); $this.K.R3('sfmpy', 4, 4, 3); $this.Keep(4, 2, 4 * $i) }
            $this.Tell(); $this.Bump([int]$this.Counters.Coded); $this.Goto('starting'); $this.Label('started'); [string]$to = $this.Look(); $this.Get(2, 26, [int]$this.Counters.Coded); $this.IfMoreThan(2, $this.Fours - 1, $to); $this.Or('leave'); $this.K.Leave(); $this.Close()
        # the oldest answer that nobody has, 16 rows of a batch, if the matrix unit is through with it and, for down, its slice of x is here: r1 = 1, otherwise 0
        $this.Open('finish_one', 'Group'); $this.K.Enter(); $this.Get(16, 26, [int]$this.Counters.Finish); $this.IfMoreThan(16, $this.Items - 1, 'none_finished'); if ($this.Groups -ne 3) { $this.Right(17, 16, [int][Math]::Log2($this.Fours)) } else { $this.Times(17, 16, 10923); $this.Right(17, 17, 17) }; $this.Left(1, 17, 4); $this.Put(27, 21, [LineCall]::BatchesAt); $this.Sum(27, 27, 1); $this.Get(1, 27, 0); $this.Get(2, 23, [int]$this.Words.Multiplied)
            $this.IfMore(1, 2, 'none_finished'); $this.Get(1, 27, 4); $this.IfMoreThan(1, 0, 'needs_x'); $this.Goto('has_x'); $this.Label('needs_x'); $this.Get(1, 27, 8); $this.And(1, 1, 65535); $this.Get(2, 26, [int]$this.Slice_.Here); $this.IfMore(2, 1, 'has_x'); $this.Goto('none_finished')
            $this.Label('has_x'); $this.Put(0, 26, [int]$this.Counters.Finish); $this.Mov(2, 16); $this.Call('claim'); $this.IfMoreThan(1, 0, 'finishing'); $this.Label('none_finished'); $this.Imm(1, 0); $this.K.Leave()
            # r22 the batch's sums, r27 what it is of
            $this.Label('finishing'); $this.Clock(); $this.Keep(12, 19, [int]$this.Room.Began); $this.Times(1, 17, $this.Fours); $this.K.R3('sub', 25, 16, 1); $this.Whose(); $this.And(1, 17, $this.Places - 1); $this.Times(1, 1, [int]$this.Fast.PlaceBytes); $this.Put(22, 18, [int]$this.Fast.Planes); $this.Sum(22, 22, 1)
            $this.Left(1, 20, 9); $this.Sum(22, 22, 1); $this.Get(1, 27, 4); $this.Get(27, 27, 8); $this.IfMoreThan(1, 4, 'into_five'); $this.IfMoreThan(1, 3, 'into_four')
            # a strip: 128 columns of gate and of up, and their product
            $this.Times(1, 24, 8 * [LineCall]::Planes); $this.Sum(0, 22, 1); $this.Scales(1); $this.Put(2, 18, [int]$this.Fast.Small + [int]$this.Small.Silu); $this.Rows(3, [int]$this.Fast.Product, 4096); $this.Right(4, 27, 8); $this.And(4, 4, 7); $this.Left(4, 4, 9); $this.Sum(3, 3, 4); $this.And(4, 27, 1); $this.Times(4, 4, $this.Groups * 262144); $this.Sum(3, 3, 4); $this.And(5, 17, 15); $this.Left(5, 5, 10); $this.Put(4, 18, [int]$this.Fast.Rests); $this.Sum(5, 5, 4); $this.Call('silu')
            $this.Tell(); $this.And(1, 17, $this.Places - 1); $this.Left(1, 1, 2); $this.Put(0, 26, [int]$this.Counters.Places); $this.Sum(0, 0, 1); $this.Call('bump'); $this.And(16, 27, 255); $this.Left(1, 16, 6); $this.Put(0, 26, [int]$this.Counters.Strips); $this.Sum(0, 0, 1); $this.Left(1, 25, 2); $this.Sum(0, 0, 1); $this.Call('bump'); $this.IfIs(1, 8, 'turn'); $this.Goto('finished')
            # the last strip of a piece: 16 rows of 1,024 to codes, piece r16 in room r17. A round whose pieces all have codes: what they are worth, in the order of the rooms
            $this.Label('turn'); $this.Right(17, 27, 16); $this.Rows(0, [int]$this.Fast.Product, 4096); $this.And(1, 16, 1); $this.Times(1, 1, $this.Groups * 262144); $this.Sum(0, 0, 1)
            $this.Coded(2, [int]$this.Fast.Inner, [FeedSlices]::Rooms * [LineCall]::PieceBytes); $this.Left(3, 17, 16); $this.Sum(2, 2, 3); $this.Left(4, 17, 6); $this.Pieces(3); $this.Sum(3, 3, 4); $this.Worth(4, 1); $this.Call('codes_1024'); $this.Tell(); $this.Left(1, 16, 2); $this.Put(0, 26, [int]$this.Counters.Turned); $this.Sum(0, 0, 1); $this.Call('bump')
            for ([int]$b = 0; $b -le 3; $b++) {
                [int]$many = [FeedSlices]::Rounds()[$b].Length; if ($b -lt 3) { $this.IfMoreThan(16, 4 * $b + 3, "behind$b") }
                $this.Put(0, 26, [int]$this.Counters.InBlock + 64 * $b); $this.Left(1, 25, 2); $this.Sum(0, 0, 1); $this.Call('bump'); $this.IfIs(1, $many, "whole$b"); $this.Goto('finished'); $this.Label("whole$b")
                $this.Pieces(0); $this.Mov(0, 0, 64 * [FeedSlices]::First($b)); $this.Number(1, 'DownUnit'); $this.Imm(3, $b -band 1); $this.Half(2, 3); $this.Mov(6, 2, 192); $this.Imm(3, 12); $this.Imm(4, $many); $this.Imm(5, 23); $this.Imm(7, -15); $this.Call('whole'); $this.Tell(); $this.Bump([int]$this.Counters.Blocks + 4 * $b); $this.Goto('finished'); if ($b -lt 3) { $this.Label("behind$b") }
            }
            # two tiles of down, into their slice of x. r27 which one, 65,536 times its round's first room, and 2^24 for the second half of what the sums are worth
            foreach ($many in [int[]]@(5, 4)) {
                [string]$name = $many -eq 5 ? 'five' : 'four'
                $this.Label("into_$name"); $this.Times(1, 24, 2 * $many * [LineCall]::Planes); $this.Sum(0, 22, 1); $this.And(4, 27, [FeedSlices]::Slots - 1); $this.Times(4, 4, [int]$this.Fast.SliceBytes); $this.Put(3, 18, [int]$this.Fast.Slices); $this.Sum(3, 3, 4); $this.Left(4, 25, 12); $this.Sum(3, 3, 4); $this.Right(4, 27, 24); $this.Half(1, 4)
                $this.Get(6, 1, 192); $this.And(2, 17, 15); $this.Left(2, 2, 10); $this.Put(4, 18, [int]$this.Fast.Rests); $this.Sum(2, 2, 4); $this.Mov(7, 2, 256); $this.Call("add_$name"); $this.Tell(); $this.And(1, 17, $this.Places - 1); $this.Left(1, 1, 2); $this.Put(0, 26, [int]$this.Counters.Places); $this.Sum(0, 0, 1); $this.Call('bump')
                $this.And(1, 27, [FeedSlices]::Slots - 1); $this.Left(1, 1, 2); $this.Put(0, 26, [int]$this.Slice_.Slid); $this.Sum(0, 0, 1); $this.Call('bump'); $this.Goto('finished')
            }
            $this.Label('finished'); $this.Imm(1, 1); $this.K.Leave(); $this.Close()
        # when all answers are in: digests, if they are asked for, of what is there: 0 x1's codes, 1 the last round's codes, 2 x2, strip by strip, out of main memory as the copies left it
        $this.Open('line_end', 'Group'); $this.K.Enter(); for ([int]$p = 0; $p -le ($this.Places - 1); $p++) { [int]$all = $this.Fours * [int][Math]::Ceiling(([LineCall]::Batches - $p) / [double]$this.Places); [string]$to = $this.Look(); $this.Get(2, 26, [int]$this.Counters.Places + 4 * $p); $this.IfMoreThan(2, $all - 1, $to); $this.Or('leave') }
            $this.Get(1, 23, [int]$this.Words.Wants); $this.IfMoreThan(1, 0, 'wanted'); $this.K.Leave(); $this.Label('wanted'); $to = $this.Look(); $this.Get(2, 26, [int]$this.Slice_.Gone); $this.IfMoreThan(2, [FeedSlices]::Turns - 1, $to); $this.Or('leave')
            $this.Call('digest_new'); for ([int]$g = 0; $g -lt $this.Groups; $g++) { $this.Slice($g); $this.Coded(0, [int]$this.Fast.Codes, [LineCall]::CodeBytes); $this.Piece(160, 4, 2048) }; $this.Imm(0, 0); $this.Call('digest_out'); $this.Call('digest_new'); for ([int]$g = 0; $g -lt $this.Groups; $g++) { $this.Slice($g); $this.Coded(0, [int]$this.Fast.Inner, [FeedSlices]::Rooms * [LineCall]::PieceBytes); $this.Piece([FeedSlices]::Rooms * 32, 4, 2048) }; $this.Imm(0, 1); $this.Call('digest_out'); $this.Call('digest_new')
            for ([int]$g = 0; $g -lt $this.Groups; $g++) {
                $this.Slice($g); $this.Left(14, 25, 12); $this.Put(24, 23, 8192); $this.Sum(24, 24, 14)
                # the engine writes past the cache, so what it may hold of these lines goes first
                if (!$this.Emulate) { $this.Mov(1, 24); $this.Imm(4, [int]$this.Fast.SliceBytes - 4096); $this.Imm(2, 80); $this.K.Loop(1, 2, "stale$g"); $this.Imm(3, 128); $this.K.Loop(0, 3, "stale_line$g"); $this.K.Steps.Add(@{ Op = 'dcinva'; s = 1 }); $this.Mov(1, 1, 32); $this.K.Op('endloop0'); $this.Sum(1, 1, 4); $this.K.Op('endloop1'); $this.Tell() }
                $this.Mov(0, 24); $this.Piece(32, 80, [int]$this.Fast.SliceBytes)
            }; $this.Imm(0, 2); $this.Call('digest_out'); $this.K.Leave(); $this.Close()
        # LineProgram's codes_5120 for rows in strips: each row comes into one piece first
        $this.Open('codes_strips', 'Plain'); $this.K.Enter(); $this.Mov(24, 0); $this.Mov(25, 1); $this.Mov(26, 2); $this.Mov(27, 3); $this.Mov(17, 4); $this.Put(2, 19, [int]$this.Room.Times); $this.K.Float(1, 1e-6); $this.Keep(1, 2, 4); $this.Keep(5, 2, 8); $this.Keep(6, 2, 12); $this.Imm(1, 0); $this.Keep(1, 2, 16); $this.Keep(1, 2, 20); $this.Imm(16, 0)
            $this.Label('strips_row'); $this.Mov(0, 24); $this.Near(1, [int]$this.Own.Row); $this.Imm(2, [FeedSlices]::Strips); $this.Call('strip_row')
            $this.Get(1, 17, 0); $this.Put(2, 19, [int]$this.Room.Times); $this.Keep(1, 2, 0); $this.Near(0, [int]$this.Own.Row); $this.Mov(1, 25); $this.Near(3, [int]$this.Own.Turned); $this.And(4, 16, 3); $this.Times(4, 4, 5120); $this.Near(6, [int]$this.Own.Codes); $this.Sum(4, 4, 6); $this.Put(5, 18, [int]$this.Fast.Small + [int]$this.Small.Columns); $this.Mov(6, 27); $this.Call('row_norm')
            $this.And(1, 16, 3); $this.IfIs(1, 3, 'strips_tile'); $this.Goto('strips_on'); $this.Label('strips_tile'); $this.Near(0, [int]$this.Own.Codes); $this.Mov(1, 26); $this.Imm(2, 40); $this.Imm(3, 5120); $this.Call('tile_codes'); $this.Mov(26, 26, 128)
            $this.Label('strips_on'); $this.Mov(24, 24, 256); $this.Mov(17, 17, 4); $this.Mov(27, 27, 4); $this.Mov(16, 16, 1); $this.IfMoreThan(16, 15, 'strips_done'); $this.Goto('strips_row'); $this.Label('strips_done'); $this.K.Leave(); $this.Close()
    }
    hidden [void] SliceFeeder() {
        # FeedLineProgram's feeder, with five rooms for down's codes, and the slices looked after in every turn. It ends when the last slice is out
        $this.Open('feeder', 'Group'); $this.K.Enter(); $this.Imm(24, 0); $this.Imm(19, 0); $this.Imm(17, 0); $this.Imm(27, 0); $this.Put(22, 21, [LineCall]::JobsAt)
            $this.Label('tend'); $this.Sum(25, 24, 19); $this.Sum(25, 25, 17); $this.Get(1, 26, [int]$this.Slice_.Sum); $this.Sum(25, 25, 1); $this.Call('pump'); $this.Call('slices'); $this.Get(2, 23, [int]$this.Words.Given); $this.IfMoreThan(2, 0, 'clear'); $this.Put(1, 23, [int]$this.Words.Descriptors + $this.Apart * [int]$this.Chain.Small); $this.Done(2, 1); $this.IfMoreThan(2, 0, 'give'); $this.Goto('clear'); $this.Label('give'); $this.Tell(); $this.Imm(1, 1); $this.Keep(1, 23, [int]$this.Words.Given)
            $this.Label('clear'); $this.IfMoreThan(17, $this.Jobs - 1, 'tended'); $this.Imm(7, 4); $this.And(1, 17, 15); $this.Left(1, 1, 2); $this.Put(2, 26, [int]$this.Counters.Made); $this.Sum(1, 1, 2); $this.Get(2, 1, 0); $this.IfMore(2, 17, 'clear_tile'); $this.Goto('not_yet')
            $this.Label('clear_tile'); $this.Imm(7, 8); $this.Get(20, 22, 0); $this.And(16, 20, 65535); $this.And(2, 16, $this.Places - 1); $this.Times(9, 2, [int]$this.Fast.PlaceBytes); $this.Put(3, 18, [int]$this.Fast.Planes); $this.Sum(9, 9, 3); $this.Left(2, 2, 2); $this.Put(3, 26, [int]$this.Counters.Places); $this.Sum(2, 2, 3); $this.Get(2, 2, 0); $this.Right(3, 16, [int][Math]::Log2($this.Places)); $this.Times(3, 3, $this.Fours); $this.IfMore(3, 2, 'not_yet')
            $this.Imm(7, 12); $this.Left(1, 16, 4); $this.Put(2, 21, [LineCall]::BatchesAt); $this.Sum(16, 1, 2); $this.Get(2, 16, 12); $this.Sum(2, 2, 26); $this.Get(2, 2, 0); $this.IfMoreThan(2, $this.Fours - 1, 'clear_codes'); $this.Goto('not_yet')
            # r8 the job's words: weights, sums, codes, from one 64 rows' codes and sums to the next's, readouts a tile, pairs of sets for each, output tables
            $this.Label('clear_codes'); $this.And(8, 17, 15); $this.Left(8, 8, 5); $this.Put(2, 26, [int]$this.Counters.Next); $this.Sum(8, 8, 2); $this.And(1, 17, $this.Bytes - 1); $this.Times(1, 1, [LineCall]::TileBytes); $this.Put(2, 18, [int]$this.Fast.Bytes); $this.Sum(1, 1, 2); $this.Keep(1, 8, 0); $this.And(1, 17, $this.Bytes - 1); $this.Times(1, 1, [LineCall]::Tables); $this.Put(2, 18, [int]$this.Fast.Tables); $this.Sum(1, 1, 2); $this.Keep(1, 8, 28); $this.Right(3, 20, 16); $this.And(3, 3, 255); $this.Right(2, 20, 24); $this.IfMoreThan(2, 0, 'clear_down')
            $this.Imm(2, 1); $this.Imm(0, 20); $this.Put(1, 18, [int]$this.Fast.Codes); $this.Imm(5, 8 * [LineCall]::Planes); $this.Imm(4, [LineCall]::Planes); $this.Imm(6, [LineCall]::CodeBytes); $this.Goto('clear_known')
            $this.Label('clear_down'); $this.Imm(0, 4); $this.Get(1, 16, 8); $this.Right(1, 1, 16); $this.And(1, 1, 255); $this.Left(1, 1, 16); $this.Put(4, 18, [int]$this.Fast.Inner); $this.Sum(1, 1, 4); $this.Imm(6, [FeedSlices]::Rooms * [LineCall]::PieceBytes); $this.Times(4, 2, [LineCall]::Planes); $this.Left(5, 4, 1)
            $this.Label('clear_known'); $this.K.R3('mpyi', 3, 3, 4); $this.Sum(9, 9, 3); foreach ($one in [int[][]]@([int[]]@(9, 4), [int[]]@(1, 8), [int[]]@(6, 12), [int[]]@(5, 16), [int[]]@(2, 20), [int[]]@(0, 24))) { $this.Keep($one[0], 8, $one[1]) }; $this.Tell(); $this.Mov(17, 17, 1); $this.Mov(22, 22, 4); $this.Keep(17, 23, [int]$this.Words.Cleared); $this.Goto('clear')
            $this.Label('not_yet'); $this.Keep(7, 23, [int]$this.Words.Why)
            $this.Label('tended'); $this.Get(7, 23, [int]$this.Words.Quit); $this.IfMoreThan(7, 0, 'fed_up'); $this.Get(1, 26, [int]$this.Slice_.Gone); $this.IfMoreThan(1, [FeedSlices]::Turns - 1, 'fed_up')
            $this.Sum(1, 24, 19); $this.Sum(1, 1, 17); $this.Get(2, 26, [int]$this.Slice_.Sum); $this.Sum(1, 1, 2); $this.Mov(27, 27, 1); $this.IfMore(1, 25, 'moved'); $this.Goto('still'); $this.Label('moved'); $this.Imm(27, 0); $this.Label('still')
            if (!$this.Emulate -or $this.Stall) { $this.Imm(14, $this.Stall ? 300000 : 33554432); $this.K.R3('gt', 0, 14, 27); $this.K.Steps.Add(@{ Op = 'jump-p'; u = 0; Label = 'call_calm' }); $this.Imm(7, 98); $this.Keep(7, 23, [int]$this.Words.Quit); $this.Label('calm') }; $this.Breathe(); $this.Goto('tend')
            $this.Label('fed_up'); $this.K.Leave(); $this.Close()
        # The slices of x, each a strip, 320 in all. First those that have come in, for the hands; then the ones whose 4 x $Groups times 16 rows all have their sums go out; then those that are out leave their slot; and the next ones come in, the
        # first 80 from x1 and the others from where the round before has put them. A slot is free once its slice is out, so a strip is always out before it comes in again. All of it only by this thread, and counts are told after what they count.
        $this.Open('slices', 'Group'); $this.K.Steps.Add(@{ Op = 'allocframe'; Bytes = 8 })
            $this.Label('slice_in'); $this.Get(2, 26, [int]$this.Slice_.Ask); $this.Get(3, 26, [int]$this.Slice_.Here); $this.IfMore(2, 3, 'slice_look'); $this.Goto('slice_out'); $this.Label('slice_look'); $this.Descriptor(3, 0); $this.Done(2, 1); $this.IfMoreThan(2, 0, 'slice_here'); $this.Goto('slice_out')
            $this.Label('slice_here'); $this.Tell(); $this.Mov(3, 3, 1); $this.Keep(3, 26, [int]$this.Slice_.Here); $this.Goto('slice_in')
            $this.Label('slice_out'); $this.Get(3, 26, [int]$this.Slice_.Sent); $this.IfMoreThan(3, [FeedSlices]::Turns - 1, 'slice_gone'); $this.And(4, 3, [FeedSlices]::Slots - 1); $this.Left(4, 4, 2); $this.Put(5, 26, [int]$this.Slice_.Slid); $this.Sum(4, 4, 5); $this.Get(4, 4, 0); $this.Mov(4, 4, 1); $this.Right(5, 3, 3); $this.Mov(5, 5, 1); $this.Times(5, 5, $this.Fours); $this.IfMore(4, 5, 'slice_full'); $this.Goto('slice_gone')
            $this.Label('slice_full'); $this.Tell(); $this.Slot(10, 3); $this.Next(11, [int]$this.Slice_.SentOff, 'sent'); $this.Put(2, 23, 8192); $this.Sum(11, 11, 2); $this.Descriptor(3, [FeedSlices]::Slots); $this.Mov(3, 3, 1); $this.Keep(3, 26, [int]$this.Slice_.Sent); $this.Imm(3, [int]$this.Fast.SliceBytes); $this.Call('send'); $this.Goto('slice_out')
            $this.Label('slice_gone'); $this.Get(2, 26, [int]$this.Slice_.Sent); $this.Get(3, 26, [int]$this.Slice_.Gone); $this.IfMore(2, 3, 'slice_left'); $this.Goto('slice_ask'); $this.Label('slice_left'); $this.Descriptor(3, [FeedSlices]::Slots); $this.Done(2, 1); $this.IfMoreThan(2, 0, 'slice_free'); $this.Goto('slice_ask')
            $this.Label('slice_free'); $this.Tell(); $this.Mov(3, 3, 1); $this.Keep(3, 26, [int]$this.Slice_.Gone); $this.Goto('slice_gone')
            $this.Label('slice_ask'); $this.Get(3, 26, [int]$this.Slice_.Ask); $this.IfMoreThan(3, [FeedSlices]::Turns - 1, 'slice_done'); $this.Get(4, 26, [int]$this.Slice_.Gone); $this.Mov(4, 4, [FeedSlices]::Slots); $this.IfMore(4, 3, 'slice_room'); $this.Goto('slice_done'); $this.Label('slice_room'); $this.Get(4, 26, [int]$this.Counters.Coded); $this.IfMoreThan(4, $this.Fours - 1, 'slice_go'); $this.Goto('slice_done')
            $this.Label('slice_go'); $this.Tell(); $this.Next(10, [int]$this.Slice_.AskOff, 'asked'); $this.Put(2, 23, 8192); $this.IfMoreThan(3, [FeedSlices]::Strips - 1, 'slice_again')
            # x1's. Where the strip will go out to, a word is read now, so that the page is known before the engine gets there, which has no thread to find it for it; and it doesn't stay in the cache
            $this.Sum(4, 10, 2); $this.Get(5, 4, 0); if (!$this.Emulate) { $this.K.Steps.Add(@{ Op = 'dcinva'; s = 4 }) }; $this.Get(2, 26, [int]$this.Slice_.Input)
            $this.Label('slice_again'); $this.Sum(10, 10, 2); $this.Slot(11, 3); $this.Descriptor(3, 0); $this.Mov(3, 3, 1); $this.Keep(3, 26, [int]$this.Slice_.Ask); $this.Imm(3, [int]$this.Fast.SliceBytes); $this.Call('send'); $this.Goto('slice_ask')
            $this.Label('slice_done'); $this.Get(2, 26, [int]$this.Slice_.Here); foreach ($name in [string[]]@('Ask', 'Sent', 'Gone')) { $this.Get(3, 26, [int]$this.Slice_[$name]); $this.Sum(2, 2, 3) }; $this.Keep(2, 26, [int]$this.Slice_.Sum); $this.K.Op('dealloc-return'); $this.Close()
    }
    # r1 = the descriptor of slice r{n}, $from 0 for coming in and 8 for going out; r{d} = its slot; r{d} = how far into x the next strip stands, and the word at $word goes on to the one after it, round and round
    hidden [void] Descriptor([int]$n, [int]$from) { $this.And(1, $n, [FeedSlices]::Slots - 1); $this.Left(1, 1, 7); $this.Put(14, 23, $this.SliceAt + 128 * $from); $this.Sum(1, 1, 14) }
    hidden [void] Slot([int]$d, [int]$n) { $this.And($d, $n, [FeedSlices]::Slots - 1); $this.Times($d, $d, [int]$this.Fast.SliceBytes); $this.Put(14, 18, [int]$this.Fast.Slices); $this.Sum($d, $d, 14) }
    hidden [void] Next([int]$d, [int]$word, [string]$name) { $this.Get($d, 26, $word); $this.Put(4, $d, [int]$this.Fast.SliceBytes); $this.IfIs(4, [FeedSlices]::Strips * [int]$this.Fast.SliceBytes, "${name}_over"); $this.Goto("${name}_on"); $this.Label("${name}_over"); $this.Imm(4, 0); $this.Label("${name}_on"); $this.Keep(4, 26, $word) }
    hidden [void] SliceKernels() { $this.Kernel('strip_row', 'Group', [StripKernels]::Row('strip_row', [int]$this.Fast.SliceBytes)); $this.Kernel('add_four', 'Group', [HalfKernels]::Add('add_four', 4, 2, 256)); $this.Kernel('add_five', 'Group', [HalfKernels]::Add('add_five', 5, 2, 256)) }
}
