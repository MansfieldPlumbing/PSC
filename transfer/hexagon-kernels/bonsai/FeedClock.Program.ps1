# How long a hand's kernels take on the phone, with one, two and four hands at it at the same time, and with the matrix unit standing still or multiplying beside them. The threads, the clocks that are asked for, fast memory and the data are
# FeedLine.Program.ps1's, 128 rows with 64 outputs a pass; the hands then go through a list of cases in place of the line. PSC compiles it behind FeedLine.Program.ps1.
# The output has from byte 4,096 on, for each case, ticks of 19.2 MHz as 4 words for one hand, 4 for two and 4 for four. The input's fourth word 1: the unit works all the time, 2: it stands still.
class FeedClockProgram : FeedLineProgram {
    # what is called how often in one measurement
    static [string[]] $Names = @('make', 'silu', 'codes_1024', 'add_five', 'stores', 'loads', 'looks', 'sums', 'scalars', 'back_fast', 'back_cached', 'one_fast'); static [int[]] $Times = @(24, 64, 12, 24, 24, 24, 24, 24, 24, 8, 8, 8)
    FeedClockProgram([bool]$Emulate) : base(2, 4, 8, 4, 8388608L, $Emulate, $false, $false, $false, $true) { }
    # all four hands have got here
    hidden [void] Meet([int]$n) { $this.Bump([int]$this.Counters.First + 1408); [string]$to = $this.Look(); $this.Get(2, 26, [int]$this.Counters.First + 1408); $this.IfMoreThan(2, 4 * $n + 3, $to); $this.Or('leave') }
    hidden [void] Work() { $this.Call('line_start'); $this.Call('clock') }
    # what the kernel gets, as the line gives it: r20 the hand, 16 rows of the first 64
    hidden [void] Given([string]$name) {
        if ($name -ceq 'make' -or $name -ceq 'stores' -or $name -ceq 'loads' -or $name -ceq 'back_fast' -or $name -ceq 'back_cached' -or $name -ceq 'one_fast') {
            $this.Times(0, 20, [int]$this.Fast.RingBytes); $this.Sum(0, 0, 18); $this.Times(3, 20, 2 * [LineCall]::TileBytes); $this.Put(4, 18, [int]$this.Fast.Bytes); $this.Sum(3, 3, 4); $this.Put(1, 0, 5 * [LineCall]::Codes); $this.Put(2, 18, [int]$this.Fast.Small + [LineCall]::Signed); $this.Imm(5, 5); return
        }
        $this.Imm(24, 0); $this.Mov(25, 20)
        if ($name -ceq 'silu') { $this.Put(0, 18, [int]$this.Fast.Planes); $this.Left(1, 20, 9); $this.Sum(0, 0, 1); $this.Scales(1); $this.Put(2, 18, [int]$this.Fast.Small + [int]$this.Small.Silu); $this.Rows(3, [int]$this.Fast.Product + $this.Groups * 262144, 4096); $this.Put(5, 18, [int]$this.Fast.Rests) }
        elseif ($name -ceq 'codes_1024') { $this.Rows(0, [int]$this.Fast.Product, 4096); $this.Coded(2, [int]$this.Fast.Inner, [LineCall]::Rooms * [LineCall]::PieceBytes); $this.Pieces(3); $this.Worth(4, 2) }
        elseif ($name -ceq 'add_five') { $this.Put(0, 18, [int]$this.Fast.Planes); $this.Left(1, 20, 9); $this.Sum(0, 0, 1); $this.Rows(3, [int]$this.Fast.Product + $this.Groups * 262144, 20480); $this.Put(1, 18, [int]$this.Fast.Into); $this.Times(4, 25, 24576); $this.Sum(1, 1, 4); $this.Imm(6, 0); $this.Put(2, 18, [int]$this.Fast.Rests); $this.Put(7, 18, [int]$this.Fast.Rests + 256) }
    }
    # 1,280 vectors stored, 1,280 read, and as many packets that touch no memory: a look-up and an AND, two sums, or scalar steps alone. Then 1,280 numbers that come back from the vector unit through memory, which the row kernels do a few times a
    # row: a vector stored and its first word read, in fast memory or on the stack, and a word read from fast memory with nothing stored
    hidden [void] Loops() {
        foreach ($name in [string[]]@('stores', 'loads', 'looks', 'sums', 'scalars', 'back_fast', 'back_cached', 'one_fast')) {
            $this.Open($name, 'Group'); $this.Imm(4, 128); $this.Imm(6, 1); $this.K.R2('vsplat', 0, 4); $this.K.R2('vsplat', 1, 4); $this.K.R2('vsplat', 9, 4); $this.Mov(7, 0); if ($name -ceq 'back_cached') { $this.Put(3, 29, -640); $this.Imm(8, -128); $this.K.R3('and', 3, 3, 8) }; $this.Imm(8, 320); $this.K.Loop(0, 8, "$($name)_four")
            for ([int]$n = 0; $n -lt 4; $n++) {
                if ($name -ceq 'stores') { $this.K.Store('vstore', 0, 3, 128 * $n) } elseif ($name -ceq 'loads') { $this.K.Load('vload', 2 + $n, 7, 128 * $n) }
                elseif ($name -ceq 'looks') { $this.K.Steps.Add(@{ Op = 'vlut32-nm'; d = 2 + $n; s = 0; v = 1; x = 6 }); $this.K.R3('vand', 10 + $n, 9, 1) }
                elseif ($name.StartsWith('back')) { $this.K.Store('vstore', 0, 3, 128 * $n); $this.Get(2, 3, 128 * $n); $this.K.R3('add', 10, 10, 2) } elseif ($name -ceq 'one_fast') { $this.Get(2, 3, 128 * $n); $this.K.R3('add', 10, 10, 2) }
                elseif ($name -ceq 'sums') { $this.K.R3('vadd-h', 2 + $n, 0, 1); $this.K.R3('vadd-h', 10 + $n, 9, 1) } else { $this.K.R3('add', 10 + $n, 4, 6); $this.K.R3('add', 2, 4, 6) }
            }
            if ($name -ceq 'stores') { $this.Mov(3, 3, 512) } elseif ($name -ceq 'loads') { $this.Mov(7, 7, 128) }; $this.K.Op('endloop0'); $this.K.Op('return'); $this.Close()
        }
    }
    hidden [void] Clocked() {
        $this.Open('clock', 'Group'); $this.K.Enter(); [int]$met = 0; [int]$to = 4096
        # numbers as the products are: the first 1,024 columns of this hand's rows of x
        $this.Left(1, 20, 4); $this.Times(0, 1, 20480); $this.Put(2, 18, [int]$this.Fast.X); $this.Sum(0, 0, 2); $this.Left(3, 20, 16); $this.Put(2, 18, [int]$this.Fast.Product); $this.Sum(3, 3, 2); $this.Imm(4, 16); $this.K.Loop(1, 4, 'rows_over'); $this.Imm(5, 32); $this.K.Loop(0, 5, 'row_over')
        $this.K.Load('vload', 0, 0, 0); $this.K.Store('vstore', 0, 3, 0); $this.Mov(0, 0, 128); $this.Mov(3, 3, 128); $this.K.Op('endloop0'); $this.Put(0, 0, 16384); $this.K.Op('endloop1')
        for ([int]$c = 0; $c -lt [FeedClockProgram]::Names.Length; $c++) {
            [string]$name = [FeedClockProgram]::Names[$c]
            foreach ($team in [int[]]@(1, 2, 4)) {
                $this.Meet($met); $met++; if ($team -lt 4) { $this.IfMoreThan(20, $team - 1, "idle_$($c)_$team") }
                $this.Clock(); $this.Keep(12, 19, [int]$this.Room.Began); $this.Imm(27, [FeedClockProgram]::Times[$c]); $this.Label("again_$($c)_$team"); $this.Given($name); $this.Call($name); $this.Mov(27, 27, -1); $this.IfMoreThan(27, 0, "again_$($c)_$team")
                $this.Clock(); $this.Get(13, 19, [int]$this.Room.Began); $this.K.R3('sub', 12, 12, 13); if ($this.Emulate) { $this.Imm(12, [FeedClockProgram]::Times[$c]) }; $this.Left(1, 20, 2); $this.Put(2, 23, $to); $this.Sum(1, 1, 2); $this.Keep(12, 1, 0); $this.Label("idle_$($c)_$team"); $to += 16
            }
        }
        $this.Meet($met); $this.K.Leave(); $this.Close(); $this.Loops()
    }
    hidden [void] Unit() {
        # beside the hands: two tiles of bytes after the other, as the line multiplies them, until the hands are through
        $this.Open('matrix', 'Group'); $this.K.Enter(); $this.Put(1, 18, [int]$this.Fast.Planes + 4096); $this.Keep(1, 23, [int]$this.Words.Ends); [int]$all = 4 * (3 * [FeedClockProgram]::Names.Length + 1); $this.Imm(16, 0); $this.Get(2, 23, [int]$this.Words.Ahead); $this.IfIs(2, 1, 'beside')
            [string]$to = $this.Look(); $this.Get(2, 26, [int]$this.Counters.First + 1408); $this.IfMoreThan(2, $all - 1, $to); $this.Or('stopped'); $this.Goto('stopped')
            $this.Label('beside'); $this.Constants(); if (!$this.Emulate) { $this.K.Op('mxclracc') }
            $this.Label('job'); $this.And(1, 16, 6); $this.Times(12, 1, [LineCall]::TileBytes); $this.Put(2, 18, [int]$this.Fast.Bytes); $this.Sum(12, 12, 2); $this.Put(9, 18, [int]$this.Fast.Planes + 2 * [int]$this.Fast.PlaceBytes); $this.Put(20, 9, 4096); $this.Put(27, 18, [int]$this.Fast.Codes); $this.Imm(25, [LineCall]::CodeBytes); $this.Imm(5, 8 * [LineCall]::Planes); $this.Imm(2, 1); $this.Imm(0, 20)
            $this.Times(8, 1, [LineCall]::Tables); $this.Put(1, 18, [int]$this.Fast.Tables); $this.Sum(8, 8, 1); $this.DeepTiles([LineCall]::Tables); $this.Mov(16, 16, 2); $this.Keep(16, 23, [int]$this.Words.Multiplied); $this.Get(2, 26, [int]$this.Counters.First + 1408); $this.IfMoreThan(2, $all - 1, 'over_now'); $this.Goto('job'); $this.Label('over_now'); $this.Call('settle')
            $this.Label('stopped'); $this.K.Leave(); $this.Close()
    }
    hidden [void] Feeder() {
        # x and the small tables are all that comes
        $this.Open('feeder', 'Group'); $this.K.Enter(); foreach ($one in [int[]]@([int]$this.Chain.X, ([int]$this.Chain.X + 1), [int]$this.Chain.Small)) { [string]$to = $this.Look(); $this.Put(1, 23, [int]$this.Words.Descriptors + $this.Apart * $one); $this.Done(2, 1); $this.IfMoreThan(2, 0, $to); $this.Or('fed_up') }
        $this.Tell(); $this.Imm(1, 1); $this.Keep(1, 23, [int]$this.Words.Given); $this.Label('fed_up'); $this.K.Leave(); $this.Close(); $this.Clocked()
    }
}
