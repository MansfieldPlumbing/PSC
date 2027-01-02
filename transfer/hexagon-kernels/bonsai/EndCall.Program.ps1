# From what Bonsai's last layer gives to the likeliest next tokens, in one call: final norm, output table, penalty, the K likeliest of 248,320, for 1 to 4 rows. PSC compiles it behind AttentionCall.Program.ps1 (README.md); PowerML's
# experiments/bonsai-ends/README.md, "The end in one call", has why it is made so.
#
# Roles as there: the first thread owns the matrix unit and the copies, four hands do the rest. Each hand first takes one row through the norm to codes. Then it owns a quarter of the
# tokens, 1,940 tiles of 32: the tiles come by turns, hand 0's first, so a hand's tokens come in order, and each 1,024 go against its list of the likeliest as soon as they are there.
# So the sums of the table are never kept, and weights that are as large as three layers' need 2.4 MB of fast memory.
class EndCall {
    static [int] $Outputs = 248320; static [int] $Tiles = 7760; static [int] $Sets = 40; static [int] $Ring = 8; static [int] $RingBytes = 43648; static [int] $PlaneBytes = 163840; static [int] $Quarter = 62080
    static [hashtable] Fast() { return @{ Ring = 0; Planes = 352256; Codes = 1662976; Small = 1990656; X = 2002944; Said = 2084864; Work = 2116096; End = 2378240 } }
    static [hashtable] Small() { return @{ Numbers = 0; Columns = 1024; Gains = 2048; End = 12288 } }
    # what goes in: four rows of x, a bit for each token that was written before (by hands: 61 vectors a quarter), whether digests are wanted, how many rows are, and from 16 on each row's penalty
    static [int] $XBytes = 81920; static [int] $SaidBytes = 31232; static [int] $InBytes = 113280; static [int] $Stream = 12288
    # what comes out, behind the digests: the rows' lists, 256 bytes each, and then for each row what 1 in its sums is worth and the penalty in that unit
    static [int] $Lists = 45056
    static [int] OutBytes() { return [AttentionCall]::Stacks(7) }
    static [int] GivenBytes() { return [EndCall]::Stream + [EndCall]::Tiles * [EndCall]::RingBytes }
    static [int] Said([int]$token) { return 62464 * [int][Math]::Floor([double]$token / 62080.0) + $token % 62080 }
}

# $Few tokens a row come out. How many of the four rows are wanted stands in the input; the others cost nothing behind the fold, which makes four at once.
# $Slow, with $Emulate: hand 2 sleeps at every 64th tile, so that the other threads run ahead of it until all places are taken.
class EndCallProgram : AttentionCallProgram {
    [bool]$Slow; [int]$Few; [hashtable]$Mark_; [int]$InEnd
    EndCallProgram([bool]$Emulate, [bool]$Stall, [bool]$Late, [bool]$Slow, [int]$Few) : base('half', $Emulate, $Stall, $Late) {
        if ($Few -lt 1 -or $Few -gt 32) { throw 'A list has room for 32 tokens.' }; $this.Slow = $Slow; $this.Few = $Few; $this.Fast = [EndCall]::Fast(); $this.Small = [EndCall]::Small(); $this.InEnd = [EndCall]::XBytes + [EndCall]::SaidBytes
        # a hand's room besides: sums of one set of 1,024 tokens for four rows where the turned row stood, lists, marks, and a record for each row
        # all behind what the attention layer's hands keep in their first 4,096 bytes, of which the norm's records and the digest are used here
        if ([int]$this.Room.State -ne 4096 -or [int]$this.Words.Mine + 128 -gt [int]$this.Words.Descriptors -or [int]$this.Chain.End -lt 19) { throw 'The attention layer''s rooms have changed.' }
        $this.Own = @{ Turned = 4096; Codes = 28672 }; $this.Mark_ = @{ Sums = 4096; Lists = 34816; Marks = 35840; Rows = 35968; Unit = 36224; Wanted = 36232 }
        $this.Matrix('The table''s bytes', [int]$this.Fast.Planes, 2048, [int]([EndCall]::Ring * [EndCall]::PlaneBytes / 2048), 2048); $this.Matrix('The rows'' codes', [int]$this.Fast.Codes, 2048, 160, 2048)
    }
    [void] Build() {
        $this.EndThread(); $this.EndHand()
        $this.AddSendPart(); $this.AddSettlePart(); $this.AddDigestParts(); if ($this.Emulate) { $this.AddStandParts(); $this.FewRows() }
        $this.Kernel('row_through', 'Group', [HeadKernels]::RowThrough('row_through')); $this.Kernel('tile_codes', 'Group', [HeadKernels]::TileCodes('tile_codes')); $this.Ask()
        $this.Kernel('mark', 'Group', [EndKernels]::Mark('mark')); $this.Kernel('pick', 'Group', [EndKernels]::Pick('pick')); $this.Kernel('join', 'Group', [EndKernels]::Join('join')); $this.Kernel('fold_four', 'Plain', [OneRowKernels]::FoldFour('fold_four'))
    }
    # only the first four rows are looked at here, so the routine that stands in for the matrix unit makes only those
    hidden [void] FewRows() {
        [int]$found = 0; foreach ($part in $this.Parts) { if ([string]$part.Name -cne 'stand') { continue }; foreach ($step in [hashtable[]]$part.Steps) { if ([string]$step.Op -ceq 'lo' -and [int]$step.x -eq 4 -and [int]$step.i -eq 16) { $step.i = 1; $found++ } } }
        if ($found -ne 1) { throw 'The stand-in for the matrix unit has changed.' }
    }
    # what stands between these two belongs to row $r, and is left out if it isn't wanted
    hidden [int] Wanted([int]$r) { if (!$r) { return -1 }; [int]$n = $this.Turn; $this.Turn = $n + 1; $this.Put(2, 19, [int]$this.Mark_.Wanted); $this.Get(2, 2, 0); $this.IfMoreThan(2, $r, "row$n"); $this.Goto("none$n"); $this.Label("row$n"); return $n }
    hidden [void] Unwanted([int]$n) { if ($n -ge 0) { $this.Label("none$n") } }

    hidden [void] EndThread() {
        # ======== the first thread. r16 tile, r18 fast memory, r20 input, r21 given, r23 record, r24 next tile to send
        $this.K.Steps.Add(@{ Op = 'label'; Name = 'connected_job' }); $this.K.Enter(); $this.K.Steps.Add(@{ Op = 'hwticks'; d = 0 }); $this.K.Store('store-d', 0, 23, 0)
        $this.Imm(0, 0); $this.Keep(0, 23, 44); for ([int]$n = 0; $n -lt 10; $n++) { $this.Keep(0, 23, [int]$this.Words.Ticks + 4 * $n) }; foreach ($name in [string[]]@('Quit', 'Started', 'Tail', 'Head', 'Finish', 'Multiplied', 'Given')) { $this.Keep(0, 23, [int]$this.Words[$name]) }
        for ([int]$w = 0; $w -lt 4; $w++) { foreach ($o in [int[]]@(0, 4, 12)) { $this.Keep(0, 23, [int]$this.Words.Hands + 128 * $w + $o) } }
        $this.Put(21, 21, 4096); $this.Put(1, 20, $this.InEnd); $this.Get(3, 1, 0); $this.Keep(3, 23, [int]$this.Words.Wants)
        if ($this.Emulate) { $this.Imm(0, 0x50F00); $this.Put(1, 23, [AttentionCall]::Stacks(5)); for ([int]$r = 2; $r -le 5; $r++) { $this.Imm($r, 0) }; $this.Imm(6, 220); $this.System(1); $this.Mov(1, 0); $this.IfMoreThan(1, 0, 'engine_made'); $this.Goto('engine'); $this.Label('engine_made') }
        $this.Mov(10, 20); $this.Put(11, 18, [int]$this.Fast.X); $this.Send(16, [EndCall]::XBytes); $this.Put(10, 20, [EndCall]::XBytes); $this.Put(11, 18, [int]$this.Fast.Said); $this.Send(17, [EndCall]::SaidBytes); $this.Mov(10, 21); $this.Put(11, 18, [int]$this.Fast.Small); $this.Send(18, [int]$this.Small.End)
        $this.Imm(24, 0); $this.Call('ask'); $this.Lock($false)
        for ([int]$w = 0; $w -lt 4; $w++) {
            $this.Put(7, 23, [int]$this.Words.Mine + 32 * $w); $this.Keep(18, 7, 0); $this.Keep(21, 7, 4); $this.Keep(23, 7, 8); $this.Imm(1, $w); $this.Keep(1, 7, 12); $this.Keep(20, 7, 16)
            if ($this.Emulate) { $this.Imm(0, 0x50F00); $this.Put(1, 23, [AttentionCall]::Stacks($w + 1)); for ([int]$r = 2; $r -le 5; $r++) { $this.Imm($r, 0) }; $this.Imm(6, 220); $this.Tell(); $this.System(1); $this.Mov(1, 0); $this.IfMoreThan(1, 0, "made$w"); $this.Put(0, 23, [int]$this.Words.Mine + 32 * $w); $this.Goto('hand'); $this.Label("made$w") }
            else {
                $this.Put(1, 23, [int]$this.Words.About + 32 * $w); $this.Imm(5, 0); foreach ($o in [int[]]@(0, 4, 8, 12)) { $this.Keep(5, 1, $o) }; $this.Imm(5, 0x007F0000L); $this.Keep(5, 1, 16); $this.Imm(5, 0xFFFEFF00L); $this.Keep(5, 1, 20); $this.Imm(5, 8192); $this.Keep(5, 1, 24); $this.Put(5, 23, [AttentionCall]::Stacks($w + 1) - 8192); $this.Keep(5, 1, 28); $this.Tell()
                $this.Put(0, 23, [int]$this.Words.Threads + 4 * $w); $this.Mov(3, 7); $this.Far(2, 'hand'); $this.Import('qurt_thread_create')
            }
        }
        $this.Opened(); $this.Since(); [string]$to = $this.Look(); $this.Put(1, 23, [int]$this.Words.Descriptors + 64 * 18); $this.Done(2, 1); $this.IfMoreThan(2, 0, $to); $this.Or('over'); $this.Tell(); $this.Imm(1, 1); $this.Keep(1, 23, [int]$this.Words.Given)
        $to = $this.Look(); $this.Get(2, 23, [int]$this.Words.Hands + 4); $this.IfMoreThan(2, 1, $to); $this.Or('over'); $this.Spent([int]$this.Words.Ticks + 0); $this.Imm(16, 0)
        # A place has to be free before the copy is looked at: until then the tile isn't asked for, and its descriptor still says that the copy of 16 tiles ago is done. r22 is what the hands were through with at the last look, and r19 how many
        # tiles have come. While both are ahead, nothing is waited for, and StepProgram's Tiles tells that a tile's sums are there while the next one runs; before a wait, settle does.
        $this.Imm(22, 0); $this.Imm(19, 0); $this.Put(1, 18, [int]$this.Fast.Planes + 4096); $this.Keep(1, 23, [int]$this.Words.Ends)
        $this.Label('tile'); $this.Call('ask'); $this.Mov(2, 22, [EndCall]::Ring); $this.IfMore(2, 16, 'room')
        $this.Since(); $this.Call('settle'); $to = $this.Look(); $this.Least(22, 0); $this.Mov(2, 22, [EndCall]::Ring); $this.IfMore(2, 16, $to); $this.Else(); $this.Call('ask'); $this.Or('over'); $this.Spent([int]$this.Words.Ticks + 8); $this.Call('ask'); $this.Label('room')
        # the newest tile first: copies end in the order of asking, so one look can answer for all that are on their way
        $this.IfMore(19, 16, 'weighty'); $this.Since(); $this.Call('settle'); $to = $this.Look(); $this.Mov(9, 24, -1); $this.Arrived(9); $this.IfMoreThan(2, 0, 'newest'); $this.Mov(9, 16); $this.Arrived(9); $this.IfMoreThan(2, 0, 'newest'); $this.Goto('none_yet')
        $this.Label('newest'); $this.Mov(19, 9, 1); $this.IfMore(19, 16, $to); $this.Label('none_yet'); $this.Else(); $this.Call('ask'); $this.Or('over'); $this.Spent([int]$this.Words.Ticks + 4); $this.Label('weighty')
        $this.Since(); $this.Put(4, 18, [int]$this.Fast.Codes); $this.Imm(3, 7); $this.K.R3('and', 9, 16, 3); $this.Times(12, 9, [EndCall]::RingBytes); $this.Sum(12, 12, 18); $this.Times(9, 9, [EndCall]::PlaneBytes); $this.Put(1, 18, [int]$this.Fast.Planes); $this.Sum(9, 9, 1); $this.Imm(0, [EndCall]::Sets); $this.Imm(1, 1)
        $this.Tiles(4, [int]$this.Fast.Small + [int]$this.Small.Columns); $this.Keep(9, 23, [int]$this.Words.Ends); $this.Mov(16, 16, 1); $this.Spent([int]$this.Words.Ticks + 16); $this.IfMoreThan(16, [EndCall]::Tiles - 1, 'last'); $this.Goto('tile'); $this.Label('last'); $this.Since(); $this.Call('settle')
        $this.Label('over')
        if ($this.Emulate) { for ([int]$w = 0; $w -lt 4; $w++) { $this.Label("stay$w"); $this.Breathe(); $this.Get(2, 23, [int]$this.Words.Hands + 128 * $w + 12); $this.IfMoreThan(2, 0, "went$w"); $this.Goto("stay$w"); $this.Label("went$w") }; $this.Imm(2, 1); $this.Keep(2, 23, [int]$this.Words.Finish); $this.Label('engine_wait'); $this.Breathe(); $this.Get(2, 23, [int]$this.Words.Finish); $this.IfMoreThan(2, 1, 'engine_gone'); $this.Goto('engine_wait'); $this.Label('engine_gone') }
        else { for ([int]$w = 0; $w -lt 4; $w++) { $this.Get(0, 23, [int]$this.Words.Threads + 4 * $w); $this.Put(1, 23, 788); $this.Import('qurt_thread_join') }; $this.K.Steps.Add(@{ Op = 'dmwait'; d = 0 }) }
        $this.Spent([int]$this.Words.Ticks + 20); $this.Lock($true); $this.Closing()
        $this.K.Steps.Add(@{ Op = 'hwticks'; d = 0 }); $this.K.Store('store-d', 0, 23, 8); $this.Get(1, 23, [int]$this.Words.Quit); $this.Imm(0, 1); $this.Imm(14, 0); $this.K.R3('eq', 0, 1, 14); $this.K.Steps.Add(@{ Op = 'jump-p'; u = 0; Label = 'call_fine' }); $this.Imm(0, 2); $this.Keep(0, 23, 44); $this.K.Leave(); $this.Label('fine'); $this.Imm(0, 1); $this.Keep(0, 23, 44); $this.K.Leave()
    }
    hidden [void] EndHand() {
        # ======== a hand. r16 its tile of all, r17 where in the set its 32 tokens stand, r18 fast memory, r19 its room, r20 which one it is, r21 input, r22 its words: 0 its next tile, 4 stage, 12 gone; r23 record, r24 set, r25 row
        $this.Label('hand'); $this.K.Steps.Add(@{ Op = 'allocframe'; Bytes = 16 }); $this.Mov(16, 0); $this.Lock($true); $this.Get(18, 16, 0); $this.Get(21, 16, 16); $this.Get(23, 16, 8); $this.Get(20, 16, 12)
        $this.Left(1, 20, 16); $this.Put(19, 18, [int]$this.Fast.Work); $this.Sum(19, 19, 1); $this.Left(1, 20, 7); $this.Put(22, 23, [int]$this.Words.Hands); $this.Sum(22, 22, 1); $this.Put(1, 19, [int]$this.Room.Limit); $this.Keep(29, 1, 4); $this.Keep(20, 22, 0)
        [string]$to = $this.Look(); $this.Get(2, 23, [int]$this.Words.Given); $this.IfMoreThan(2, 0, $to); $this.Or('leave')
        $this.Put(1, 21, $this.InEnd); $this.Get(1, 1, 4); $this.Put(2, 19, [int]$this.Mark_.Wanted); $this.Keep(1, 2, 0)
        # its row to codes
        $this.Put(16, 19, [int]$this.Room.Times); $this.Imm(1, 80); $this.Keep(1, 16, 0); $this.K.Float(1, [Math]::Pow(2, -20)); $this.Keep(1, 16, 4); $this.K.Float(1, 1e-6); $this.Keep(1, 16, 8); $this.K.Float(1, 1.0 / 5120); $this.Keep(1, 16, 12); $this.Put(1, 18, [int]$this.Fast.Small); $this.Get(1, 1, 0); $this.Keep(1, 16, 16); $this.Imm(1, 1); $this.Keep(1, 16, 20)
        $this.Times(0, 20, 20480); $this.Put(1, 18, [int]$this.Fast.X); $this.Sum(0, 0, 1); $this.Put(1, 18, [int]$this.Fast.Small + [int]$this.Small.Gains); $this.Mov(2, 16)
        $this.Put(5, 19, [int]$this.Room.Record); $this.Imm(4, 40); $this.Keep(4, 5, 0); $this.Mov(4, 16, 24); $this.Keep(4, 5, 4); $this.Put(4, 19, [int]$this.Mark_.Unit); $this.Keep(4, 5, 8); $this.Put(3, 19, [int]$this.Own.Turned); $this.Put(4, 19, [int]$this.Own.Codes); $this.Call('row_through')
        # what 1 in the row's sums is worth, and the penalty over that
        $this.Put(16, 19, [int]$this.Mark_.Unit); $this.Get(17, 16, 0); $this.Put(1, 18, [int]$this.Fast.Small); $this.Get(1, 1, 4); $this.K.R3('sfmpy', 17, 17, 1); $this.Keep(17, 16, 0); [RowKernels]::Root($this.K, 6, 17, 7); $this.K.R3('sfmpy', 6, 6, 6)
        $this.Put(1, 21, $this.InEnd + 16); $this.Left(2, 20, 2); $this.Sum(1, 1, 2); $this.Get(1, 1, 0); $this.K.R3('sfmpy', 6, 6, 1); $this.K.Float(1, 0.5); $this.K.R3('sfadd', 6, 6, 1); $this.K.R2('conv-sf2w-chop', 6, 6); $this.Keep(6, 16, 4); $this.Tell(); $this.Imm(1, 1); $this.Keep(1, 22, 4)
        $this.IfMoreThan(20, 0, 'coded')
        $to = $this.Look(); $this.Least(2, 4); $this.IfMoreThan(2, 0, $to); $this.Or('leave')
        $this.Put(0, 18, [int]$this.Fast.Work + [int]$this.Own.Codes); $this.Put(1, 18, [int]$this.Fast.Codes); $this.Imm(2, 40); $this.Imm(3, 65536); $this.Call('tile_codes')
        $this.Call('digest_new'); $this.Put(0, 18, [int]$this.Fast.Codes); $this.Piece(160, 1, 2048); $this.Imm(0, 0); $this.Call('digest_out'); $this.Tell(); $this.Imm(1, 2); $this.Keep(1, 22, 4)
        $this.Label('coded'); $this.K.R3('vxor', 0, 0, 0); $this.Put(1, 19, [int]$this.Mark_.Lists); for ([int]$v = 0; $v -lt 8; $v++) { $this.K.Store('vstore', 0, 1, 128 * $v) }
        for ([int]$r = 0; $r -lt 4; $r++) { $this.Put(1, 19, [int]$this.Mark_.Rows + 32 * $r); foreach ($pair in [int[][]]@([int[]]@(0, 1), [int[]]@(4, 512), [int[]]@(12, -1073741824), [int[]]@(16, $this.Few))) { $this.Imm(2, $pair[1]); $this.Keep(2, 1, $pair[0]) }; $this.Times(2, 20, [EndCall]::Quarter); $this.Keep(2, 1, 20) }
        $this.Call('digest_new'); $this.Mov(16, 20); $this.Imm(17, 0); $this.Imm(24, 0)
        $this.Label('mine'); $to = $this.Look(); $this.Get(2, 23, [int]$this.Words.Multiplied); $this.IfMore(2, 16, $to); $this.Or('leave')
        if ($this.Slow) { $this.IfIs(20, 2, 'sleepy'); $this.Goto('awake'); $this.Label('sleepy'); $this.Imm(3, 252); $this.K.R3('and', 3, 16, 3); $this.IfIs(3, 0, 'doze'); $this.Goto('awake'); $this.Label('doze'); $this.Imm(13, 2000); $this.Label('dozing'); $this.Keep(13, 19, 2096); $this.Breathe(); $this.Get(13, 19, 2096); $this.Mov(13, 13, -1); $this.IfMoreThan(13, 0, 'dozing'); $this.Label('awake') }
        # the penalties, now that every row has its own
        $this.IfMoreThan(16, 3, 'knows'); for ([int]$r = 0; $r -lt 4; $r++) { $this.Put(1, 18, [int]$this.Fast.Work + 65536 * $r + [int]$this.Mark_.Unit); $this.Get(1, 1, 4); $this.Put(2, 19, [int]$this.Mark_.Rows + 32 * $r); $this.Keep(1, 2, 8) }; $this.Label('knows')
        $this.Imm(2, 7); $this.K.R3('and', 2, 16, 2); $this.Times(0, 2, [EndCall]::PlaneBytes); $this.Put(1, 18, [int]$this.Fast.Planes); $this.Sum(0, 0, 1); $this.Times(1, 2, [EndCall]::RingBytes); $this.Sum(1, 1, 18); $this.Put(1, 1, 1024 * [EndCall]::Sets); $this.Put(2, 1, 64 * [EndCall]::Sets); $this.Left(3, 17, 9); $this.Put(4, 19, [int]$this.Mark_.Sums); $this.Sum(3, 3, 4); $this.Imm(4, [EndCall]::Sets); $this.Call('fold_four')
        $this.Tell(); $this.Mov(16, 16, 4); $this.Keep(16, 22, 0); $this.Mov(17, 17, 1); $this.IfMoreThan(17, 31, 'full'); $this.IfMoreThan(16, [EndCall]::Tiles - 1, 'short'); $this.Goto('mine')
        # the last set is not full
        $this.Label('short'); $this.Imm(1, -1073741824); $this.K.R2('vsplat', 0, 1); $this.Label('fill'); $this.Left(3, 17, 9); $this.Put(4, 19, [int]$this.Mark_.Sums); $this.Sum(3, 3, 4); for ([int]$v = 0; $v -lt 4; $v++) { $this.K.Store('vstore', 0, 3, 128 * $v) }; $this.Mov(17, 17, 1); $this.IfMoreThan(17, 31, 'full'); $this.Goto('fill')
        $this.Label('full'); $this.Put(0, 19, [int]$this.Mark_.Sums); $this.Imm(1, 1); $this.Imm(2, 128); $this.Imm(3, 0); $this.Call('digest')
        for ([int]$r = 0; $r -lt 4; $r++) {
            [int]$n = $this.Wanted($r); $this.Put(0, 19, [int]$this.Mark_.Sums + 128 * $r); $this.Times(1, 20, 61); $this.Sum(1, 1, 24); $this.Left(1, 1, 7); $this.Put(2, 18, [int]$this.Fast.Said); $this.Sum(1, 1, 2); $this.Put(2, 19, [int]$this.Mark_.Rows + 32 * $r); $this.Put(3, 19, [int]$this.Mark_.Marks); $this.Call('mark')
            $this.Put(0, 19, [int]$this.Mark_.Sums + 128 * $r); $this.Put(1, 19, [int]$this.Mark_.Marks); $this.Put(2, 19, [int]$this.Mark_.Rows + 32 * $r); $this.Put(3, 19, [int]$this.Mark_.Lists + 256 * $r); $this.Call('pick'); $this.Put(2, 19, [int]$this.Mark_.Rows + 32 * $r); $this.Get(1, 2, 20); $this.Put(1, 1, 1024); $this.Keep(1, 2, 20); $this.Unwanted($n)
        }
        $this.Mov(24, 24, 1); $this.Imm(17, 0); $this.IfMoreThan(16, [EndCall]::Tiles - 1, 'counted'); $this.Goto('mine')
        $this.Label('counted'); $this.Imm(0, 1); $this.Call('digest_out'); $this.Tell(); $this.Imm(1, 3); $this.Keep(1, 22, 4); $this.IfMoreThan(20, 0, 'leave')
        # hand 0 puts the four lists together
        $to = $this.Look(); $this.Least(2, 4); $this.IfMoreThan(2, 2, $to); $this.Or('leave')
        for ([int]$r = 0; $r -lt 4; $r++) {
            [int]$n = $this.Wanted($r); for ([int]$w = 1; $w -lt 4; $w++) { $this.Put(0, 18, [int]$this.Fast.Work + 65536 * $w + [int]$this.Mark_.Lists + 256 * $r); $this.Imm(1, $this.Few); $this.Put(3, 19, [int]$this.Mark_.Lists + 256 * $r); $this.Call('join') }
            $this.Put(0, 19, [int]$this.Mark_.Lists + 256 * $r); $this.Put(1, 23, [EndCall]::Lists + 256 * $r); foreach ($v in [int[]]@(0, 1)) { $this.K.Load('vload', 0, 0, 128 * $v); $this.K.Store('vstore', 0, 1, 128 * $v) }
            $this.Put(0, 18, [int]$this.Fast.Work + 65536 * $r + [int]$this.Mark_.Unit); $this.Put(1, 23, [EndCall]::Lists + 1024 + 8 * $r); foreach ($o in [int[]]@(0, 4)) { $this.Get(2, 0, $o); $this.Keep(2, 1, $o) }; $this.Unwanted($n)
        }
        $this.Label('leave'); $this.Put(1, 19, [int]$this.Room.Limit); $this.Get(29, 1, 4); $this.Lock($false); $this.Tell(); $this.Imm(1, 1); $this.Keep(1, 22, 12)
        if ($this.Emulate) { $this.Imm(0, 0); $this.Imm(6, 93); $this.System(1) } else { $this.Imm(0, 0); $this.Import('qurt_thread_exit') }
    }
    # r2: whether the copy of tile r{k} is done; r1, r3 and what Done takes are lost
    hidden [void] Arrived([int]$k) { $this.Imm(3, 15); $this.K.R3('and', 3, $k, 3); $this.Left(3, 3, 6); $this.Put(1, 23, [int]$this.Words.Descriptors); $this.Sum(1, 1, 3); $this.Done(2, 1) }
    # Weights as far ahead as there are places. Takes r24 as it stands and moves it on. Twice as many descriptors as places: with as many, a slow copying thread could find the descriptor that
    # it has just finished already filled in again, without the link to the next one, and wait for ever. It did, in QEMU, on a busy computer.
    hidden [void] Ask() {
        $this.Open('ask', 'Plain')
            $this.K.Steps.Add(@{ Op = 'allocframe'; Bytes = 8 }); $this.Label('asking'); $this.IfMoreThan(24, [EndCall]::Tiles - 1, 'asked'); $this.Least(4, 0); $this.Mov(4, 4, [EndCall]::Ring); $this.IfMore(4, 24, 'ask_tile'); $this.Goto('asked')
            $this.Label('ask_tile'); $this.Times(10, 24, [EndCall]::RingBytes); $this.Sum(10, 10, 21); $this.Put(10, 10, [EndCall]::Stream); $this.Imm(3, [EndCall]::RingBytes); $this.Imm(5, 7); $this.K.R3('and', 5, 24, 5); $this.Times(11, 5, [EndCall]::RingBytes); $this.Sum(11, 11, 18); $this.Imm(5, 15); $this.K.R3('and', 5, 24, 5); $this.Left(5, 5, 6); $this.Put(1, 23, [int]$this.Words.Descriptors); $this.Sum(1, 1, 5); $this.Call('send'); $this.Mov(24, 24, 1); $this.Goto('asking')
            $this.Label('asked'); $this.K.Op('dealloc-return'); $this.Close()
    }
}
