# What stands before Bonsai's first layer, in one call: up to 128 tokens go in, and their rows out of the embedding come out as x, in parts of 2^-20. PSC compiles it behind ../StepProgram.ps1 (README.md).
#
# No matrix unit and no copies: a row is 1,152 bytes of the table, and three of PSC's kernels make x of it, EndKernels' TokenRow and TokenEnd around HeadKernels' RowTurn. Four hands take the rows by turns, each in a room of its own in fast memory, and
# write x where the next layer's copies fetch it. The answer is exact, rounded once, so a phone run is held against the numbers themselves.
class TokenCall {
    static [int] $Rows = 128; static [int] $Tokens = 248320; static [int] $RowBytes = 1152; static [int] $XAt = 4096; static [int] $XBytes = 2621440; static [int] $RoomBytes = 20480
    # what goes in: 128 tokens, and at 512 how many of them are wanted
    static [int] $InBytes = 640
    # What stays mapped: the transform's signs, 640 bytes, in the room of one row, and then the table, each row as EndKernels.TokenRow takes it
    static [int] GivenBytes() { return [TokenCall]::RowBytes * (1 + [TokenCall]::Tokens) }
    static [int] RowAt([int]$token) { return [TokenCall]::RowBytes * (1 + $token) }
    # what comes out: the record, x from 4,096 on, and the hands' stacks
    static [int] Stacks([int]$n) { return [TokenCall]::XAt + [TokenCall]::XBytes + 8192 * $n }
    static [int] OutBytes() { return [TokenCall]::Stacks(4) }
}

# The record: words 0 and 8 the call's ticks, 44 how it ended, 176 which token was not one of the table's, one more than its row. Ticks from 1,024: until the hands are made, each hand's own four, and from there to their end.
# $Slow, with $Emulate: hand 2 sleeps before each row.
class TokenCallProgram : StepProgram {
    [hashtable]$Fast; [bool]$Slow
    TokenCallProgram([bool]$Emulate, [bool]$Slow) : base($Emulate, $false, $false) {
        $this.Slow = $Slow; $this.Fast = @{ Rooms = 0; End = 4 * [TokenCall]::RoomBytes }; $this.Words = @{ Quit = 176; Threads = 768; About = 832; Ticks = 1024; Hands = 1280; Mine = 1792 }
    }
    # QuRT gives r0 and more back changed, and in QEMU there is no QuRT: there the registers that a call may change are filled with what can't be used. The first phone run died of one that the program kept over it (r1, in a hand's last steps)
    [void] Lock([bool]$take) { ([StepProgram]$this).Lock($take); if ($this.Emulate) { for ([int]$r = 0; $r -lt 16; $r++) { $this.Imm($r, 0x7E570000L + $r) } } }
    [void] Build() {
        $this.First(); $this.Hand()
        $this.Kernel('token_row', 'Group', [EndKernels]::TokenRow('token_row')); $this.Kernel('row_turn', 'Group', [HeadKernels]::RowTurn('row_turn')); $this.Kernel('token_end', 'Group', [EndKernels]::TokenEnd('token_end'))
    }
    hidden [void] First() {
        # ======== the first thread. r18 fast memory, r20 input, r21 given, r23 record
        $this.K.Steps.Add(@{ Op = 'label'; Name = 'connected_job' }); $this.K.Enter(); $this.K.Steps.Add(@{ Op = 'hwticks'; d = 0 }); $this.K.Store('store-d', 0, 23, 0); $this.Mov(24, 0)
        $this.Imm(0, 0); $this.Keep(0, 23, 44); $this.Keep(0, 23, [int]$this.Words.Quit); for ([int]$n = 0; $n -lt 10; $n++) { $this.Keep(0, 23, [int]$this.Words.Ticks + 4 * $n) }; for ([int]$w = 0; $w -lt 4; $w++) { $this.Keep(0, 23, [int]$this.Words.Hands + 128 * $w) }
        $this.Put(21, 21, 4096); $this.Lock($false)
        for ([int]$w = 0; $w -lt 4; $w++) {
            $this.Put(7, 23, [int]$this.Words.Mine + 32 * $w); $this.Keep(18, 7, 0); $this.Keep(21, 7, 4); $this.Keep(23, 7, 8); $this.Imm(1, $w); $this.Keep(1, 7, 12); $this.Keep(20, 7, 16)
            if ($this.Emulate) { $this.Imm(0, 0x50F00); $this.Put(1, 23, [TokenCall]::Stacks($w + 1)); for ([int]$r = 2; $r -le 5; $r++) { $this.Imm($r, 0) }; $this.Imm(6, 220); $this.Tell(); $this.System(1); $this.Mov(1, 0); $this.IfMoreThan(1, 0, "made$w"); $this.Put(0, 23, [int]$this.Words.Mine + 32 * $w); $this.Goto('hand'); $this.Label("made$w") }
            else {
                $this.Put(1, 23, [int]$this.Words.About + 32 * $w); $this.Imm(5, 0); foreach ($o in [int[]]@(0, 4, 8, 12)) { $this.Keep(5, 1, $o) }; $this.Imm(5, 0x007F0000L); $this.Keep(5, 1, 16); $this.Imm(5, 0xFFFEFF00L); $this.Keep(5, 1, 20); $this.Imm(5, 8192); $this.Keep(5, 1, 24); $this.Put(5, 23, [TokenCall]::Stacks($w)); $this.Keep(5, 1, 28); $this.Tell()
                $this.Put(0, 23, [int]$this.Words.Threads + 4 * $w); $this.Mov(3, 7); $this.Far(2, 'hand'); $this.Import('qurt_thread_create')
            }
        }
        $this.Clock(); $this.Mov(25, 12); $this.K.R3('sub', 1, 25, 24); $this.Keep(1, 23, [int]$this.Words.Ticks)
        if ($this.Emulate) { for ([int]$w = 0; $w -lt 4; $w++) { $this.Label("stay$w"); $this.Breathe(); $this.Get(2, 23, [int]$this.Words.Hands + 128 * $w); $this.IfMoreThan(2, 0, "went$w"); $this.Goto("stay$w"); $this.Label("went$w") } }
        else { for ([int]$w = 0; $w -lt 4; $w++) { $this.Get(0, 23, [int]$this.Words.Threads + 4 * $w); $this.Put(1, 23, 788); $this.Import('qurt_thread_join') } }
        $this.Lock($true); $this.Clock(); $this.K.R3('sub', 1, 12, 25); $this.Keep(1, 23, [int]$this.Words.Ticks + 20)
        $this.K.Steps.Add(@{ Op = 'hwticks'; d = 0 }); $this.K.Store('store-d', 0, 23, 8); $this.Get(1, 23, [int]$this.Words.Quit); $this.Imm(0, 2); $this.IfMoreThan(1, 0, 'told'); $this.Imm(0, 1); $this.Label('told'); $this.Keep(0, 23, 44); $this.K.Leave()
    }
    hidden [void] Hand() {
        # ======== a hand. r16 its row, r17 where the token's row stands, r18 fast memory, r19 its room, r20 which one it is, r21 input, r22 its stack, r23 record, r24 given, r25 how many rows, r26 when it began
        $this.Label('hand'); $this.K.Steps.Add(@{ Op = 'allocframe'; Bytes = 16 }); $this.Mov(22, 29); $this.Mov(16, 0); $this.Lock($true); $this.Get(18, 16, 0); $this.Get(24, 16, 4); $this.Get(23, 16, 8); $this.Get(20, 16, 12); $this.Get(21, 16, 16); $this.Clock(); $this.Mov(26, 12)
        $this.Times(19, 20, [TokenCall]::RoomBytes); $this.Sum(19, 19, 18); $this.Get(25, 21, 512); $this.Mov(16, 20)
        $this.Label('row'); $this.IfMore(25, 16, 'wanted'); $this.Goto('leave'); $this.Label('wanted')
        if ($this.Slow) { $this.IfIs(20, 2, 'doze'); $this.Goto('awake'); $this.Label('doze'); $this.Imm(27, 50); $this.Label('dozing'); $this.Breathe(); $this.Mov(27, 27, -1); $this.IfMoreThan(27, 0, 'dozing'); $this.Label('awake') }
        # a number that is no token would read outside of what is mapped
        $this.Token(17, 16, 0); $this.Imm(14, [TokenCall]::Tokens); $this.K.R3('gtu', 0, 14, 17); $this.K.Steps.Add(@{ Op = 'jump-p'; u = 0; Label = 'call_known' }); $this.Mov(1, 16, 1); $this.Keep(1, 23, [int]$this.Words.Quit); $this.Goto('leave'); $this.Label('known'); $this.Row(17)
        # the next token's 1,152 bytes are on their way while this one is made; an unknown one is only found in its turn, and asking for it reads nothing
        $this.Mov(1, 16, 4); $this.IfMore(25, 1, 'ahead'); $this.Goto('alone'); $this.Label('ahead'); $this.Token(4, 1, 0); $this.Imm(14, [TokenCall]::Tokens); $this.K.R3('gtu', 0, 14, 4); $this.K.Steps.Add(@{ Op = 'jump-p'; u = 0; Label = 'call_fetch' }); $this.Goto('alone')
        $this.Label('fetch'); $this.Row(4); $this.Imm(2, (128 -shl 16) -bor 9); $this.Imm(3, 128); $this.K.Steps.Add(@{ Op = 'l2fetch'; s = 4; t = 2 }); $this.Label('alone')
        $this.Mov(0, 17); $this.Mov(1, 19); $this.Call('token_row'); $this.Mov(0, 19); $this.Imm(1, 5); $this.Call('row_turn')
        $this.Mov(0, 19); $this.Mov(1, 24); $this.Mov(2, 17); $this.Times(3, 16, 20480); $this.Put(15, 23, [TokenCall]::XAt); $this.Sum(3, 3, 15); $this.Call('token_end'); $this.Mov(16, 16, 4); $this.Goto('row')
        $this.Label('leave'); $this.Mov(29, 22); $this.Clock(); $this.K.R3('sub', 12, 12, 26); $this.Left(1, 20, 2); $this.Sum(1, 1, 23); $this.Keep(12, 1, [int]$this.Words.Ticks + 4)
        $this.Lock($false); $this.Tell(); $this.Left(1, 20, 7); $this.Put(2, 23, [int]$this.Words.Hands); $this.Sum(1, 1, 2); $this.Imm(2, 1); $this.Keep(2, 1, 0); $this.Imm(0, 0); if ($this.Emulate) { $this.Imm(6, 93); $this.System(1) } else { $this.Import('qurt_thread_exit') }
    }
    # r{d} the token of row r{row}; then where its row of the table stands
    hidden [void] Token([int]$d, [int]$row, [int]$more) { $this.Left(15, $row, 2); $this.Sum(15, 15, 21); $this.Get($d, 15, $more) }
    hidden [void] Row([int]$r) { $this.Mov($r, $r, 1); $this.Times($r, $r, [TokenCall]::RowBytes); $this.Sum($r, $r, 24) }
}
