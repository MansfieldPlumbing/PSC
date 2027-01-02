# The attention half of a recurrent layer of Bonsai 2.5 27B up to out_proj, as one line of work: queries, keys and values (10,240 outputs) with their filter down the rows and SiLU, the gate z (6,144) with its SiLU, the two small matrices
# for fade and rate (48 each), for 64, 128 or 192 rows, and then the recurrence itself, 64 rows of a head at once by ../Recurrence.ps1. Its measurements are in PowerML's experiments/bonsai-recur-tables/README.md.
# PSC compiles it with ../StepProgram.ps1 and ../LineProgram.ps1 (README.md). The form is FeedLine.Program.ps1's: copies bring 2-bit weights, hands turn them into bytes with the scales inside, the matrix unit adds up whole rows and does
# nothing else, a feeder asks for copies and says what the unit may begin, four hands take what is ready.
#
# A tile is 32 outputs by 40 sets of 128 inputs. Tiles 0 to 2 are fade and rate, whose weights come as bytes. Then 16 key heads, 32 tiles each: its queries and its keys (4 and 4), its three value heads (12), their gates (12). So with
# m = tile + 29 the block is m / 32 (0 for fade and rate), and m % 32 says which eighth of the block, 128 columns, and which 32 of those.
class TablesCall {
    static [int] $Magic = 0x4C425452; static [int] $XBytes = 1310720; static [int] $CodeBytes = 327680; static [int] $Tiles = 515; static [int] $Blocks = 17; static [int] $KeptBytes = 122880; static [int] $BlockBytes = 262144; static [int] $Digests = 5
    # what is given: small tables; fade's and rate's tiles as bytes, each with its coefficients; then pairs of tiles: 2-bit weights, scales, coefficients (C, Z and the four taps, a vector each)
    static [int] $Numbers = 0; static [int] $Silu = 128; static [int] $Masks = 512; static [int] $Columns = 768; static [int] $Gains = 1536; static [int] $SmallBytes = 12288; static [int] $Dense = 12288; static [int] $TileBytes = 163840; static [int] $Coefs = 768
    static [int] $Stream = 507904; static [int] $Codes = 40960; static [int] $Scales = 1280; static [int] $PairBytes = 86016
    static [int] $Recur = 22528000
    static [int] Given() { return [TablesCall]::Recur + 31872 }
    # The recurrence's rooms stand where x does, and the matrix unit reads them. Each of its tiles starts on a 2,048-byte line and no read's 4,096-byte window passes a 4 MB page
    # of fast memory, so x starts on a 4,096-byte line, or on the next page where its 1,310,720 bytes a group would reach over one. Left where the map puts it, 256 bytes off,
    # the phone stopped on the first tile that stood over the 4 MB line (recurone, Jan 2). QEMU's stand-in takes any address.
    static [void] Align([hashtable] $m, [int] $groups) {
        [int] $page = 4194304; [int] $bytes = $groups * [TablesCall]::XBytes; [int] $at = ([int] $m.X + 4095) -band -4096; [int] $end = $at + $bytes - 1
        if (($at -shr 22) -ne ($end -shr 22)) { $at = (($at -shr 22) + 1) * $page }
        $m.X = $at; $m.Work = $at + $bytes; $m.End = [int] $m.Work + 4 * [int] $m.WorkBytes
    }
    # The same for the blocks of finished rows, where the unit reads queries, keys and values from them: if they reach over a page, it ends where a block does, behind gates that the unit does not read. Before Align, which moves what stands behind them
    static [void] AlignBlocks([hashtable] $m, [int] $slots) {
        [int] $page = 4194304; [int] $bytes = [int] $m.SlotBytes; [int] $at = ([int] $m.Slots + 4095) -band -4096; if (($at -shr 22) -ne (($at + $slots * $bytes - 1) -shr 22)) { $at = (($at -shr 22) + 1) * $page - $bytes * [int][Math]::Floor([double]((($at -shr 22) + 1) * $page - $at) / $bytes) }
        $m.Slots = $at; $m.X = $at + $slots * $bytes
    }
    # Fast memory for $groups of 64 rows, $places for sums, $bytes for tiles as bytes, $ring for pairs of 2-bit tiles and $slots for blocks of finished rows, all powers of two
    static [hashtable] Map([int] $groups, [int] $places, [int] $bytes, [int] $ring, [int] $slots) {
        [hashtable] $m = @{ Ring = 0; PlaceBytes = 6144 * $groups; RecordBytes = 768 + 8192 * $groups; SlotBytes = [TablesCall]::BlockBytes * $groups; WorkBytes = 40960 }; [int] $at = $ring * [TablesCall]::PairBytes
        $m.Bytes = $at; $at += $bytes * [TablesCall]::TileBytes; $m.Planes = $at; $at += $places * [int]$m.PlaceBytes; $m.Codes = $at; $at += $groups * [TablesCall]::CodeBytes; $m.Small = $at; $at += [TablesCall]::SmallBytes; $m.Coefs = $at; $at += $places * [TablesCall]::Coefs
        $m.Records = $at; $at += 3 * [int]$m.RecordBytes; $m.Kept = $at; $at += [TablesCall]::KeptBytes; $m.Slots = $at; $at += $slots * [int]$m.SlotBytes; $m.X = $at; $at += $groups * [TablesCall]::XBytes; $m.Work = $at; $at += 4 * [int]$m.WorkBytes; $m.End = $at; return $m
    }
    # how far into the output stack $n reaches, 1 to 4 the hands', 5 the engine's for the simulator, 6 the feeder's, 7 the first thread's; where what goes on begins
    static [int] Stacks([int] $n) { return 131072 + 8192 * $n }
    static [int] Output() { return [TablesCall]::Stacks(7) + 16384 + 4096 + 4096 }
}

# The recurrence, whose kernels' head (../Recurrence.ps1) says what is computed and in which order. A hand that finds a block's rows finished takes its key head and the three value heads of it, for all rows. The matrix unit does two kinds of
# jobs in between its ternary tiles, tiles of 32 by 32 half floats all of them:
#   for a key head and 64 rows: K K' and Q K' (24 products)          for a value head: E = V - (P o K) S,  D = X E,  reads = (P o Q) S + (R o Q K') D,  S = P[63] S + K' (R[63] o D) (144 products)
# The first block of rows has fade and rate; the keeps and rates of all heads come from there before any head begins. Where x stood in fast memory there is room by then: nobody reads x after its codes.
class RecurCall {
    # what is given behind the weights: RecurrenceKernels' constants; Fades' nine vectors; for each column what 1 of its side numbers is worth, its gain and its sign in it
    static [int] $Layer = 6144; static [int] $Gains = 7296; static [int] $GivenBytes = 31872
    static [int] $TableBytes = 1572864; static [int] $HeadBytes = 262144
    # a hand's room. Matrices of 64 by 128 are 2 by 4 tiles, those of 128 by 64 are 4 by 2, triangles three tiles, the tables 4 by 4
    static [int] $K = 0; static [int] $Q = 0x4000; static [int] $Turned = 0x8000; static [int] $KK = 0xC000; static [int] $QK = 0xD800; static [int] $R = 0xF000; static [int] $RQ = 0x10800; static [int] $Y = 0x12000; static [int] $C = 0x13800; static [int] $Record = 0x15800
    static [int] $V = 0x16000; static [int] $PK = 0x1A000; static [int] $PQ = 0x1E000; static [int] $KR = 0x22000; static [int] $E = 0x26000; static [int] $D = 0x2A000; static [int] $Reads = 0x2E000; static [int] $Fade = 0x32000; static [int] $Sums = 0x32800; static [int] $Roots = 0x32900
    static [int] $One = 0x33000; static [int] $Tables = 0x34000; static [int] $RoomBytes = 0x4C000
    static [int] $Table = 32768; static [int] $Output = 11776; static [int] $CachedBytes = 131072
}

# The program: $Groups times 64 rows, $Places for sums, $Bytes for tiles as bytes, $Ring for pairs of 2-bit tiles, $Slots for blocks of finished rows. With Recurrence it goes on through the recurrence; without, the finished rows are what goes
# out. Stepped, for the simulator: the unit's thread runs the recurrence's jobs by the phone's own steps, and a routine that takes what those left in the registers stands in place of each of the unit's words.
class RecurLineProgram : LineProgram {
    [int]$Places; [int]$Bytes; [int]$Ring; [int]$Slots; [bool]$Recurrence; [bool]$Stepped; [hashtable]$Fast; [hashtable]$Counters; [hashtable]$Chain; [int]$Tiles_; [int]$Fours; [int]$Rooms; [int]$Share; [int]$Units; [long]$ValuesAt; [long]$HalfAt; [int[]]$Stands
    # For a call that goes on with the heads (RecurrentLayer.Program.ps1): the copies read memory past the cache, where a hand's rows may still be, so each hand writes its own lines of this many bytes back. 0: the heads leave the call, and the call's end does it
    [int]$Clean
    # What the processor itself reads number by number stands in ordinary memory, where it has a cache, and not in fast memory: -C, a head's own numbers, the rows' factors, and all keeps and rates. 16,384 bytes a hand, and then 65,536 for the last
    [bool]$Cached; [long]$CachedAt
    # Queries, keys and values go from the unit's sums straight to its tiles of half floats (../RowTiles.ps1), and it reads them in the block: 4,096 bytes for each 64 rows to the next 32 columns, 2,048 to the next 32 rows. Kept rows are then RowTiles'
    [bool]$Direct
    # For the simulator, which has no cache: in place of that the hands copy the same lines so many bytes on, and the next stage reads there. A line that was forgotten is missing in its numbers
    [long]$Shadow
    RecurLineProgram([int]$Groups, [int]$Places, [int]$Bytes, [int]$Ring, [int]$Slots, [long]$VtcmBytes, [bool]$Recurrence, [bool]$Emulate, [bool]$Stall, [bool]$Late, [bool]$Stepped) : base($Emulate, $Stall, $Late, $false, $false) {
        $this.Groups = $Groups; $this.Places = $Places; $this.Bytes = $Bytes; $this.Ring = $Ring; $this.Slots = $Slots; $this.Recurrence = $Recurrence; $this.Stepped = $Stepped
        $this.Fast = [TablesCall]::Map($Groups, $Places, $Bytes, $Ring, $Slots); if ($Recurrence) { [TablesCall]::Align($this.Fast, $Groups) }; if ([int]$this.Fast.End -gt $VtcmBytes) { throw "$Groups times 64 rows, $Places places, $Bytes tiles, $Ring pairs and $Slots blocks take $([int]$this.Fast.End) bytes of fast memory." }
        $this.Tiles_ = [TablesCall]::Tiles; $this.Fours = 4 * $Groups; $this.Rooms = [TablesCall]::Stacks(7); $this.Share = $this.Rooms + 16384; $this.Units = $this.Share + 4096; $this.StandAt = [TablesCall]::Stacks(6); $this.ValuesAt = [TablesCall]::Output()
        $this.LongAt = $this.ValuesAt + ($Recurrence ? 1572864 * $Groups + 1572864 : [TablesCall]::Blocks * [int]$this.Fast.SlotBytes); $this.HalfAt = $this.LongAt + 16384; $this.CachedAt = $this.LongAt + 32768
        $this.Words = @{ Ticks = 1024; Quit = 176; Layer = 180; Unit = 184; Started = 256; Tail = 260; Head = 264; Finish = 268; Ahead = 272; Wants = 392; KeptUnit = 396; AskAt = 424; Ends = 440; Stood = 444; Multiplied = 512; Given = 640; Threads = 768; About = 832; Hands = 1280; Mine = 1792; Fed = 1984; Why = 448; Input = 464; Cleared = 704; Descriptors = 2048 }
        # counters that several threads raise, $Share bytes into the output: tickets for the first codes, tiles to make and to finish, blocks to use; pairs that are here; sets of 16 rows with codes; then for each place the tile that is there as bytes, and how
        # often its sums were taken; for each block its finished tiles; for each slot how often it was used; whether the rows' factors are there; and what the unit needs for 16 tiles
        $this.Counters = @{ First = 0; Make = 128; Finish = 256; Use = 384; Arrived = 512; Coded = 640; Made = 768; Places = 896; Done = 1024; Used = 1152; Scaled = 1280; Faded = 1408; Ended = 1536; Asks = 1664; Next = 3072 }
        $this.Chain = @{ Tiles = 2 * $Ring; X = 2 * $Ring; Small = 2 * $Ring + $Groups; Kept = 2 * $Ring + $Groups + 1; Dense = 2 * $Ring + $Groups + 2 }
        $this.Room = @{ Times = 0; Record = 384; General = 640; Digest = 1920; Limit = 2048; Stack = 2052; Base = 2056; Began = 2060; Look = 2068; Ahead = 2072 }; $this.Own = @{ Turned = 0; Codes = 20480 }
        $this.Numbers = @{ Gains = [TablesCall]::Numbers; One = [TablesCall]::Numbers + 4; Taps = [TablesCall]::Numbers + 16; Unit = [TablesCall]::Numbers + 20 }
        $this.Places_()
    }
    # After Direct is set, which has the blocks elsewhere
    [void] SetDirect() {
        $this.Direct = $true; $this.Fast = [TablesCall]::Map($this.Groups, $this.Places, $this.Bytes, $this.Ring, $this.Slots); [TablesCall]::AlignBlocks($this.Fast, $this.Slots); [TablesCall]::Align($this.Fast, $this.Groups); if ([int]$this.Fast.End -gt 8388608) { throw 'With its blocks on the unit''s lines the recurrence does not fit in fast memory.' }; $this.Places_()
        [int]$rows = 32768 * $this.Groups; for ([int]$n = 0; $n -lt $this.Slots; $n++) { $this.Matrix("Block $n", [int]$this.Fast.Slots + $n * [int]$this.Fast.SlotBytes, 2048, 5 * $rows / 2048, 4096) }
    }
    hidden [void] Places_() {
        # every place that the matrix unit touches; of a hand's room all tiles, and of each the 4,096 bytes that a read of half floats may reach over
        [int]$line = 2048; $this.Matrix('The tiles as bytes', [int]$this.Fast.Bytes, $line, $this.Bytes * 80, $line); $this.Matrix('The sums', [int]$this.Fast.Planes, $line, $this.Places * 3 * $this.Groups, $line); $this.Matrix('The codes', [int]$this.Fast.Codes, $line, $this.Groups * 160, $line)
        if ($this.Recurrence) { for ([int]$w = 0; $w -lt 4; $w++) { $this.Matrix("The recurrence's room $w", [int]$this.Fast.X + $w * 327680 * $this.Groups, $line, 152, 2 * $line) } }
    }
    [void] Build() {
        $this.Thread(); $this.FeederThread(); $this.Hand(); $this.AddSendPart(); $this.AddSettlePart(); $this.AddClaimParts(); $this.Line(); $this.Unit(); $this.Feeder(); $this.AddDigestParts(); if ($this.Recurrence) { $this.HeadParts(); $this.Serve(); $this.HalfStandParts() }
        if ($this.Emulate) { $this.AddStandParts(); $this.LongStandIns() }; $this.Kernels()
    }
    [long] OutputBytes() { if ($this.Cached -and $this.Recurrence) { return $this.CachedAt + [RecurCall]::CachedBytes }; return $this.LongAt + ($this.Emulate ? 32768 : 0) }
    # a counter goes up by one, r1 is what it is then
    [void] Bump([int]$offset) { $this.Put(0, 26, $offset); $this.Call('bump') }
    # r{d} = the address of word r{n} of a counter's list
    [void] Word([int]$d, [int]$n, [int]$list) { $this.Left($d, $n, 2); $this.Put(15, 26, $list); $this.Sum($d, $d, 15) }
    # r1 above 0 if place r16 % $Places was emptied of the tile before r16 there. r2, r3, r14 and r15 are lost
    [void] Emptied([string]$no) { $this.And(2, 16, $this.Places - 1); $this.Word(2, 2, [int]$this.Counters.Places); $this.Get(2, 2, 0); $this.Right(3, 16, [int][Math]::Log2($this.Places)); $this.IfMore(3, 2, $no) }
    # one piece of a tile's inputs, $pairs of sets; then the three planes of its sums out, each with its output table
    [void] TileAdds([int]$count, [string]$name) { $this.K.Loop(0, $count, $name); for ([int]$b = 0; $b -le 7; $b++) { $this.With(10, 2048); $this.With(12, 1024); $this.K.Steps.Add(@{ Op = 'mxmpy-w4a8-cm'; s = 10; t = 11; u = 12; v = 13 }); $this.Multiplies += 1 }; $this.K.Op('endloop0') }
    [void] TileRead() { foreach ($table in [int[]]@(15, 8, 7)) { $this.With(9, $table -eq 7 ? 2048 : 2048 * $this.Groups); $this.K.Steps.Add(@{ Op = ($table -eq 7 ? 'mxmem-after-ub' : 'mxmem-after-retain-ub'); s = 9; t = 28 }); $this.K.Steps.Add(@{ Op = 'bias-mxmem2'; s = $table }) } }
    hidden [void] Thread() {
        # ======== the first thread. r18 fast memory, r20 input, r21 what was given, r23 record, r26 the counters
        $this.K.Steps.Add(@{ Op = 'label'; Name = 'connected_job' }); $this.K.Enter(); $this.K.Steps.Add(@{ Op = 'hwticks'; d = 0 }); $this.K.Store('store-d', 0, 23, 0); $this.Put(26, 23, $this.Share)
        $this.Imm(0, 0); $this.Keep(0, 23, 44); for ([int]$n = 0; $n -le 9; $n++) { $this.Keep(0, 23, [int]$this.Words.Ticks + 4 * $n) }; foreach ($name in [string[]]@('Quit', 'Started', 'Tail', 'Head', 'Finish', 'Multiplied', 'Given', 'Fed', 'Why', 'Cleared')) { $this.Keep(0, 23, [int]$this.Words[$name]) }; for ([int]$hand = 0; $hand -le 3; $hand++) { foreach ($o in [int[]]@(12, 16, 20, 24)) { $this.Keep(0, 23, [int]$this.Words.Hands + 128 * $hand + $o) } }
        $this.Mov(1, 26); $this.Imm(2, 1024); $this.K.Loop(0, 2, 'wipe'); $this.Keep(0, 1, 0); $this.Mov(1, 1, 4); $this.K.Op('endloop0'); $this.Imm(0, 3); $this.Put(1, 26, [int]$this.Counters.Make); $this.Keep(0, 1, 0)
        $this.Put(1, 20, $this.Groups * [TablesCall]::XBytes); $this.Get(3, 1, 4); $this.Keep(3, 23, [int]$this.Words.Wants); $this.Get(3, 1, 8); $this.Keep(3, 23, [int]$this.Words.Layer); $this.Get(3, 1, 16); $this.Keep(3, 23, [int]$this.Words.KeptUnit); $this.Get(5, 1, 12); $this.IfMoreThan(5, 0, 'told'); $this.Imm(5, 4); $this.Label('told'); $this.Keep(5, 23, [int]$this.Words.Ahead)
        $this.Put(21, 21, 4096); $this.Get(5, 21, [TablesCall]::Numbers + 124); $this.IfIs(5, [TablesCall]::Magic, 'known'); $this.Imm(0, 3); $this.Keep(0, 23, 44); $this.K.Leave(); $this.Label('known')
        if ($this.Recurrence) { $this.Keep(20, 23, [int]$this.Words.Input) }
        if ($this.Emulate) { $this.Imm(0, 0x50F00); $this.Put(1, 23, [TablesCall]::Stacks(5)); for ([int]$r = 2; $r -le 5; $r++) { $this.Imm($r, 0) }; $this.Imm(6, 220); $this.System(1); $this.Mov(1, 0); $this.IfMoreThan(1, 0, 'engine_made'); $this.Goto('engine'); $this.Label('engine_made') }
        $this.Lock($false)
        for ([int]$w = 0; $w -le 4; $w++) {
            $top = $w -eq 4 ? 6 : $w + 1; $begin = $w -eq 4 ? 'feeder_' : 'hand'; $this.Put(7, 23, [int]$this.Words.Mine + 32 * $w); $this.Keep(18, 7, 0); $this.Keep(21, 7, 4); $this.Keep(23, 7, 8); if ($w -eq 4) { $this.Keep(20, 7, 12) } else { $this.Imm(1, $w); $this.Keep(1, 7, 12) }
            if ($this.Emulate) { $this.Imm(0, 0x50F00); $this.Put(1, 23, [TablesCall]::Stacks($top)); for ([int]$r = 2; $r -le 5; $r++) { $this.Imm($r, 0) }; $this.Imm(6, 220); $this.Tell(); $this.System(1); $this.Mov(1, 0); $this.IfMoreThan(1, 0, "made$w"); $this.Put(0, 23, [int]$this.Words.Mine + 32 * $w); $this.Goto($begin); $this.Label("made$w") }
            else {
                $this.Put(1, 23, [int]$this.Words.About + 32 * $w); $this.Imm(5, 0); foreach ($o in [int[]]@(0, 4, 8, 12)) { $this.Keep(5, 1, $o) }; $this.Imm(5, 0x007F0000L); $this.Keep(5, 1, 16); $this.Imm(5, 0xFFFEFF00L); $this.Keep(5, 1, 20); $this.Imm(5, 8192); $this.Keep(5, 1, 24); $this.Put(5, 23, ([TablesCall]::Stacks($top)) - 8192); $this.Keep(5, 1, 28); $this.Tell()
                $this.Put(0, 23, [int]$this.Words.Threads + 4 * $w); $this.Mov(3, 7); $this.Far(2, $begin); $this.Import('qurt_thread_create')
            }
        }
        $this.Opened(); $this.Since(); [string]$to = $this.Look(); $this.Get(2, 23, [int]$this.Words.Given); $this.IfMoreThan(2, 0, $to); $this.Or('over'); $this.Spent([int]$this.Words.Ticks + 0)
        $this.Call('matrix'); $this.Since(); $this.Label('over')
        if ($this.Emulate) { for ([int]$w = 0; $w -le 4; $w++) { $this.Label("stay$w"); $this.Breathe(); $this.Get(2, 23, $w -eq 4 ? [int]$this.Words.Fed : [int]$this.Words.Hands + 128 * $w + 12); $this.IfMoreThan(2, 0, "went$w"); $this.Goto("stay$w"); $this.Label("went$w") }; $this.Imm(2, 1); $this.Keep(2, 23, [int]$this.Words.Finish); $this.Label('engine_wait'); $this.Breathe(); $this.Get(2, 23, [int]$this.Words.Finish); $this.IfMoreThan(2, 1, 'engine_gone'); $this.Goto('engine_wait'); $this.Label('engine_gone') }
        else { for ([int]$w = 0; $w -le 4; $w++) { $this.Get(0, 23, [int]$this.Words.Threads + 4 * $w); $this.Put(1, 23, 788); $this.Import('qurt_thread_join') } }
        if (!$this.Stall) { $this.Spent([int]$this.Words.Ticks + 20) }; $this.Lock($true); $this.Closing()
        $this.K.Steps.Add(@{ Op = 'hwticks'; d = 0 }); $this.K.Store('store-d', 0, 23, 8); $this.Get(1, 23, [int]$this.Words.Quit); $this.Imm(0, 1); $this.Imm(14, 0); $this.K.R3('eq', 0, 1, 14); $this.K.Steps.Add(@{ Op = 'jump-p'; u = 0; Label = 'call_fine' }); $this.Imm(0, 2); $this.Keep(0, 23, 44); $this.K.Leave(); $this.Label('fine'); $this.Imm(0, 1); $this.Keep(0, 23, 44); $this.K.Leave()
    }
    hidden [void] FeederThread() {
        # ======== the feeder. r18 fast memory, r20 input, r21 given, r23 record, r26 the counters
        $this.Label('feeder_'); $this.K.Steps.Add(@{ Op = 'allocframe'; Bytes = 16 }); $this.Mov(16, 0); $this.Get(18, 16, 0); $this.Get(21, 16, 4); $this.Get(23, 16, 8); $this.Get(20, 16, 12); $this.Put(26, 23, $this.Share)
        for ([int]$g = 0; $g -le $this.Groups - 1; $g++) { $this.Put(10, 20, $g * [TablesCall]::XBytes); $this.Put(11, 18, [int]$this.Fast.X + $g * [TablesCall]::XBytes); $this.Send([int]$this.Chain.X + $g, [TablesCall]::XBytes) }
        $this.Mov(10, 21); $this.Put(11, 18, [int]$this.Fast.Small); $this.Send([int]$this.Chain.Small, [TablesCall]::SmallBytes); $this.Put(10, 20, $this.Groups * [TablesCall]::XBytes + 128); $this.Put(11, 18, [int]$this.Fast.Kept); $this.Send([int]$this.Chain.Kept, [TablesCall]::KeptBytes)
        for ([int]$t = 0; $t -le 2; $t++) {
            $from_ = [TablesCall]::Dense + $t * ([TablesCall]::TileBytes + [TablesCall]::Coefs); $this.Put(10, 21, $from_ + [TablesCall]::TileBytes); $this.Put(11, 18, [int]$this.Fast.Coefs + $t * [TablesCall]::Coefs); $this.Send([int]$this.Chain.Dense + 2 * $t, [TablesCall]::Coefs)
            $this.Put(10, 21, $from_); $this.Put(11, 18, [int]$this.Fast.Bytes + $t * [TablesCall]::TileBytes); $this.Send([int]$this.Chain.Dense + 2 * $t + 1, [TablesCall]::TileBytes)
        }
        $this.Put(1, 21, [TablesCall]::Stream); $this.Keep(1, 23, [int]$this.Words.AskAt); $this.Call('feeder')
        if (!$this.Emulate) { $this.K.Steps.Add(@{ Op = 'dmwait'; d = 0 }) }; $this.Tell(); $this.Imm(1, 1); $this.Keep(1, 23, [int]$this.Words.Fed); if ($this.Emulate) { $this.Imm(0, 0); $this.Imm(6, 93); $this.System(1) } else { $this.Imm(0, 0); $this.Import('qurt_thread_exit') }
    }
    hidden [void] Hand() {
        # ======== a hand. r18 fast memory, r19 its room, r21 given, r22 its words (12 gone; ticks 16 making tiles, 20 finishing them, 24 using blocks), r23 record, r26 the counters
        $this.Label('hand'); $this.K.Steps.Add(@{ Op = 'allocframe'; Bytes = 16 }); $this.Mov(16, 0); $this.Lock($true); $this.Get(18, 16, 0); $this.Get(21, 16, 4); $this.Get(23, 16, 8); $this.Get(20, 16, 12); $this.Put(26, 23, $this.Share)
        $this.Left(1, 20, 12); $this.Put(19, 23, $this.Rooms); $this.Sum(19, 19, 1); $this.Left(1, 20, 7); $this.Put(22, 23, [int]$this.Words.Hands); $this.Sum(22, 22, 1); $this.Put(1, 19, [int]$this.Room.Limit); $this.Keep(29, 1, 4); $this.Times(2, 20, [int]$this.Fast.WorkBytes); $this.Put(3, 18, [int]$this.Fast.Work); $this.Sum(2, 2, 3); $this.Keep(2, 1, 8)
        [string]$to = $this.Look(); $this.Get(2, 23, [int]$this.Words.Given); $this.IfMoreThan(2, 0, $to); $this.Or('leave')
        $this.Call('line_start'); $this.Call('line')
        $this.Label('leave'); $this.Put(1, 19, [int]$this.Room.Limit); $this.Get(29, 1, 4); $this.Lock($false); $this.Tell(); $this.Imm(1, 1); $this.Keep(1, 22, 12)
        if ($this.Emulate) { $this.Imm(0, 0); $this.Imm(6, 93); $this.System(1) } else { $this.Imm(0, 0); $this.Import('qurt_thread_exit') }
    }
    hidden [void] Line() {
        # x to the norm's codes, 16 rows at a time; the hand that makes the last ones also makes the rows' factors for the three kinds of tiles
        $this.Open('line_start', 'Group'); $this.K.Enter(); $this.Label('starting'); $this.Bump([int]$this.Counters.First); $this.Mov(25, 1, -1); $this.IfMoreThan(25, $this.Fours - 1, 'started'); $this.Right(24, 25, 2); $this.And(20, 25, 3)
            $this.Imm(2, [BitConverter]::SingleToInt32Bits([float][Math]::Pow(2, -20))); $this.Put(4, 19, [int]$this.Room.General); for ([int]$i = 0; $i -le 15; $i++) { $this.Keep(2, 4, 4 * $i) }
            $this.Times(14, 25, 327680); $this.Put(0, 18, [int]$this.Fast.X); $this.Sum(0, 0, 14); $this.Put(1, 18, [int]$this.Fast.Small + [TablesCall]::Gains); $this.Times(14, 24, [TablesCall]::CodeBytes); $this.Put(2, 18, [int]$this.Fast.Codes); $this.Sum(2, 2, 14); $this.Left(14, 20, 9); $this.Sum(2, 2, 14); $this.Put(3, 23, $this.Units); $this.Left(14, 25, 6); $this.Sum(3, 3, 14); $this.Number(5, 'Gains'); $this.Call('codes_5120')
            $this.Tell(); $this.Bump([int]$this.Counters.Coded); $this.IfMoreThan(1, $this.Fours - 1, 'factors'); $this.Goto('starting')
            $this.Label('factors'); $this.Imm(16, 0); $this.Put(17, 18, [int]$this.Fast.Records)
            $this.Label('kind'); $this.Put(1, 18, [int]$this.Fast.Small + [TablesCall]::Silu); for ([int]$q = 0; $q -le 2; $q++) { $this.K.Load('vload', $q, 1, 128 * $q); $this.K.Store('vstore', $q, 17, 128 * $q) }
            $this.Left(2, 16, 2); $this.Put(15, 21, [int]$this.Numbers.One); $this.Sum(15, 15, 2); $this.Get(1, 15, 0); $this.Get(4, 15, [int]$this.Numbers.Unit - [int]$this.Numbers.One); $this.Imm(3, 0); $this.Get(6, 23, [int]$this.Words.KeptUnit); $this.IfMoreThan(16, 0, 'no_taps'); $this.Number(3, 'Taps'); if ($this.Direct) { $this.Imm(4, -26) }; $this.Label('no_taps')
            $this.Put(0, 23, $this.Units); $this.Mov(2, 17); $this.Imm(5, 64 * $this.Groups); $this.Call('tap_scales'); $this.IfMoreThan(16, 0, 'not_kept'); $this.Keep(0, 23, [int]$this.Words.Unit); $this.Label('not_kept'); $this.Put(17, 17, [int]$this.Fast.RecordBytes); $this.Mov(16, 16, 1); $this.IfMoreThan(16, 2, 'scaled'); $this.Goto('kind')
            $this.Label('scaled'); $this.Tell(); $this.Imm(1, 1); $this.Put(2, 26, [int]$this.Counters.Scaled); $this.Keep(1, 2, 0); $this.Goto('starting'); $this.Label('started'); $this.K.Leave(); $this.Close()
        # What next? The matrix unit must not run dry, so first a tile, if fewer than the input's fourth word are ahead of it, the ones being made included; then a block whose rows are all there; then the oldest sums; then a tile if there is room
        $this.Open('line', 'Group'); $this.K.Enter(); $this.Get(2, 23, [int]$this.Words.Ahead); $this.Keep(2, 19, [int]$this.Room.Ahead); $this.Label('next'); $this.Imm(27, 0)
            $this.Label('look'); $this.Get(2, 23, [int]$this.Words.Multiplied); $this.Get(3, 26, [int]$this.Counters.Make); $this.Get(1, 19, [int]$this.Room.Ahead); $this.Sum(2, 2, 1); $this.IfMore(2, 3, 'short'); $this.Goto('enough'); $this.Label('short'); $this.Call('make_one'); $this.IfMoreThan(1, 0, 'made_one')
            $this.Label('enough'); $this.Call('use_one'); $this.IfMoreThan(1, 0, 'used_one'); $this.Call('finish_one'); $this.IfMoreThan(1, 0, 'finished_one'); $this.Call('make_one'); $this.IfMoreThan(1, 0, 'made_one')
            $this.Get(2, 26, [int]$this.Counters.Use); $this.IfMoreThan(2, [TablesCall]::Blocks - 1, 'line_done'); $this.Get(7, 23, [int]$this.Words.Quit); $this.IfMoreThan(7, 0, 'leave')
            if (!$this.Emulate -or $this.Stall) { $this.Mov(27, 27, 1); $this.Imm(14, $this.Stall ? 300000 : 33554432); $this.K.R3('gt', 0, 14, 27); $this.K.Steps.Add(@{ Op = 'jump-p'; u = 0; Label = 'call_patient' }); $this.Imm(7, 99); $this.Keep(7, 23, [int]$this.Words.Quit); $this.Label('patient') }; $this.Breathe(); $this.Goto('look')
            foreach ($o in [int[]]@(16, 20, 24)) { $this.Label($o -eq 16 ? 'made_one' : $o -eq 20 ? 'finished_one' : 'used_one'); $this.Clock(); $this.Get(13, 19, [int]$this.Room.Began); $this.K.R3('sub', 12, 12, 13); $this.Get(13, 22, $o); $this.Sum(12, 12, 13); $this.Keep(12, 22, $o); $this.Goto('next') }
            $this.Label('line_done'); $this.K.Leave(); $this.Close()
        # the next tile to bytes, if it is here and a place is free for it and for its coefficients: r1 = 1, otherwise 0
        $this.Open('make_one', 'Group'); $this.K.Enter(); $this.Get(16, 26, [int]$this.Counters.Make); $this.IfMoreThan(16, $this.Tiles_ - 1, 'none_made'); $this.Get(2, 23, [int]$this.Words.Multiplied); $this.Mov(2, 2, $this.Bytes); $this.IfMore(2, 16, 'has_place'); $this.Goto('none_made')
            $this.Label('has_place'); $this.Mov(17, 16, -3); $this.Right(17, 17, 1); $this.Get(2, 26, [int]$this.Counters.Arrived); $this.IfMore(2, 17, 'has_come'); $this.Goto('none_made'); $this.Label('has_come'); $this.Emptied('none_made'); $this.Put(0, 26, [int]$this.Counters.Make); $this.Mov(2, 16); $this.Call('claim'); $this.IfMoreThan(1, 0, 'making'); $this.Label('none_made'); $this.Imm(1, 0); $this.K.Leave()
            $this.Label('making'); $this.Clock(); $this.Keep(12, 19, [int]$this.Room.Began); $this.And(1, 17, $this.Ring - 1); $this.Times(24, 1, [TablesCall]::PairBytes); $this.Sum(24, 24, 18); $this.Mov(1, 16, -3); $this.And(1, 1, 1); $this.Times(1, 1, [TablesCall]::PairBytes / 2); $this.Sum(24, 24, 1)
            $this.Mov(0, 24); $this.Put(1, 24, [TablesCall]::Codes); $this.And(3, 16, $this.Bytes - 1); $this.Times(3, 3, [TablesCall]::TileBytes); $this.Put(4, 18, [int]$this.Fast.Bytes); $this.Sum(3, 3, 4); $this.Put(2, 18, [int]$this.Fast.Small + [TablesCall]::Masks); $this.Imm(5, 5); $this.Call('make')
            $this.Put(1, 24, [TablesCall]::Codes + [TablesCall]::Scales); $this.And(2, 16, $this.Places - 1); $this.Times(2, 2, [TablesCall]::Coefs); $this.Put(3, 18, [int]$this.Fast.Coefs); $this.Sum(2, 2, 3); for ([int]$q = 0; $q -le 5; $q++) { $this.K.Load('vload', $q, 1, 128 * $q); $this.K.Store('vstore', $q, 2, 128 * $q) }
            $this.Tell(); $this.And(1, 16, 15); $this.Word(2, 1, [int]$this.Counters.Made); $this.Mov(1, 16, 1); $this.Keep(1, 2, 0); $this.Imm(1, 1); $this.K.Leave(); $this.Close()
        # the oldest sums that nobody has, all rows of a tile, if the matrix unit is through with them and their block has a slot: r1 = 1, otherwise 0
        $this.Open('finish_one', 'Group'); $this.K.Enter(); $this.Get(16, 26, [int]$this.Counters.Finish); $this.IfMoreThan(16, $this.Tiles_ - 1, 'none_finished'); $this.Get(2, 23, [int]$this.Words.Multiplied); $this.IfMore(2, 16, 'has_sums'); $this.Goto('none_finished')
            $this.Label('has_sums'); $this.Get(2, 26, [int]$this.Counters.Scaled); $this.IfMoreThan(2, 0, 'has_factors'); $this.Goto('none_finished'); $this.Label('has_factors'); $this.Mov(17, 16, 29); $this.Right(24, 17, 5); $this.And(25, 17, 31); $this.And(2, 24, $this.Slots - 1); $this.Word(2, 2, [int]$this.Counters.Used); $this.Get(2, 2, 0); $this.Right(3, 24, [int][Math]::Log2($this.Slots)); $this.IfMore(3, 2, 'none_finished')
            $this.Put(0, 26, [int]$this.Counters.Finish); $this.Mov(2, 16); $this.Call('claim'); $this.IfMoreThan(1, 0, 'finishing'); $this.Label('none_finished'); $this.Imm(1, 0); $this.K.Leave()
            # r24 the block, r25 the tile in it, r27 its eighth, r17 its place
            $this.Label('finishing'); $this.Clock(); $this.Keep(12, 19, [int]$this.Room.Began); $this.And(17, 16, $this.Places - 1); $this.Right(27, 25, 2); $this.Times(0, 17, [int]$this.Fast.PlaceBytes); $this.Put(1, 18, [int]$this.Fast.Planes); $this.Sum(0, 0, 1); $this.Times(1, 17, [TablesCall]::Coefs); $this.Put(2, 18, [int]$this.Fast.Coefs); $this.Sum(1, 1, 2)
            $this.And(3, 24, $this.Slots - 1); $this.Times(3, 3, [int]$this.Fast.SlotBytes); $this.Times(2, 27, 32768 * $this.Groups); $this.Sum(3, 3, 2); $this.And(2, 25, 3); $this.Left(2, 2, 7); $this.Sum(3, 3, 2); $this.Put(2, 18, [int]$this.Fast.Slots); $this.Sum(3, 3, 2); $this.Put(2, 18, [int]$this.Fast.Records); $this.Imm(5, $this.Groups); $this.Imm(6, 2048 * $this.Groups)
            $this.IfMoreThan(24, 0, 'of_a_head'); $this.Put(2, 2, 2 * [int]$this.Fast.RecordBytes); $this.Call('tile_plain'); $this.Goto('tile_done')
            $this.Label('of_a_head'); $this.IfMoreThan(27, 4, 'of_a_gate')
            # which 32 of the 10,240 these are: queries, keys and three values of 128 stand 16 heads apart, the values three to a head
            $this.Mov(7, 24, -1); $this.And(4, 25, 3); $this.IfMoreThan(27, 1, 'of_a_value'); $this.Left(7, 7, 2); $this.Sum(4, 4, 7); $this.Left(7, 27, 6); $this.Sum(4, 4, 7); $this.Goto('of_known'); $this.Label('of_a_value'); $this.Times(7, 7, 3); $this.Sum(7, 7, 27); $this.Mov(7, 7, -2); $this.Left(7, 7, 2); $this.Sum(4, 4, 7); $this.Mov(4, 4, 128)
            $this.Label('of_known'); $this.Times(4, 4, 384); $this.Put(7, 18, [int]$this.Fast.Kept); $this.Sum(4, 4, 7)
            # straight to tiles: 32 columns' rows one behind the other, and values at 256 times their size. The filter's weights, which every tile has anew, make room for themselves
            if ($this.Direct) { $this.And(7, 25, 3); $this.Times(7, 7, 4096 * $this.Groups - 128); $this.Sum(3, 3, 7); $this.Mov(8, 1, 256); $this.Imm(7, -26); $this.IfMoreThan(27, 1, 'at_256'); $this.Goto('to_tiles'); $this.Label('at_256'); $this.Imm(7, -18); $this.Label('to_tiles'); $this.Call('row_tiles') } else { $this.Call('tile_taps') }; $this.Goto('tile_done')
            $this.Label('of_a_gate'); $this.Put(2, 2, [int]$this.Fast.RecordBytes); $this.Call('tile_silu')
            $this.Label('tile_done'); $this.Tell(); $this.Word(0, 17, [int]$this.Counters.Places); $this.Call('bump'); $this.Word(0, 24, [int]$this.Counters.Done); $this.Call('bump'); $this.Imm(1, 1); $this.K.Leave(); $this.Close()
        # the oldest block whose rows are all there: here only its digest, and its rows to the output if the input asks for them. The recurrence is to take its place. r1 = 1, otherwise 0
        $this.Open('use_one', 'Group'); $this.K.Enter(); $this.Get(16, 26, [int]$this.Counters.Use); $this.IfMoreThan(16, [TablesCall]::Blocks - 1, 'none_used'); $this.Word(2, 16, [int]$this.Counters.Done); $this.Get(2, 2, 0); $this.Imm(3, 32); $this.IfMoreThan(16, 0, 'whole_block'); $this.Imm(3, 3); $this.Label('whole_block'); $this.IfMore(3, 2, 'none_used')
            if ($this.Recurrence) { $this.IfMoreThan(16, 0, 'of_heads'); $this.Goto('may_use'); $this.Label('of_heads'); $this.Get(2, 26, [int]$this.Counters.Faded); $this.IfMoreThan(2, 0, 'may_use'); $this.Goto('none_used'); $this.Label('may_use') }
            $this.Put(0, 26, [int]$this.Counters.Use); $this.Mov(2, 16); $this.Call('claim'); $this.IfMoreThan(1, 0, 'using'); $this.Label('none_used'); $this.Imm(1, 0); $this.K.Leave()
            $this.Label('using'); $this.Clock(); $this.Keep(12, 19, [int]$this.Room.Began); $this.And(17, 16, $this.Slots - 1); $this.Times(24, 17, [int]$this.Fast.SlotBytes); $this.Put(1, 18, [int]$this.Fast.Slots); $this.Sum(24, 24, 1); $this.Call('digest_new'); $this.Mov(0, 24); $this.Imm(1, 1); $this.Imm(2, [int]$this.Fast.SlotBytes / 128); $this.Imm(3, 0); $this.IfMoreThan(16, 0, 'of_block'); $this.Put(0, 24, 7 * 32768 * $this.Groups + 128); $this.Imm(1, 64 * $this.Groups); $this.Imm(2, 3); $this.Imm(3, 512)
            $this.Label('of_block'); $this.Call('digest'); $this.Right(0, 16, 2); $this.And(20, 16, 3); $this.Call('digest_out')
            if ($this.Recurrence) { $this.Mov(1, 24); $this.IfMoreThan(16, 0, 'heads'); $this.Mov(0, 24); $this.Call('rc_first'); $this.Goto('no_values'); $this.Label('heads'); $this.Mov(0, 16, -1); $this.Call('rc_head'); $this.Label('no_values') }
            else { $this.Get(1, 23, [int]$this.Words.Wants); $this.IfMoreThan(1, 1, 'values'); $this.Goto('no_values'); $this.Label('values'); $this.Times(2, 16, [int]$this.Fast.SlotBytes); $this.Put(1, 23, $this.ValuesAt); $this.Sum(1, 1, 2); $this.Mov(2, 24); $this.Imm(3, [int]$this.Fast.SlotBytes / 128); $this.K.Loop(0, 3, 'values_out'); $this.K.Load('vload', 0, 2, 0); $this.K.Store('vstore', 0, 1, 0); $this.Mov(1, 1, 128); $this.Mov(2, 2, 128); $this.K.Op('endloop0'); $this.Label('no_values') }
            # with the last one also the three rows that the next block of rows needs
            $this.IfIs(16, [TablesCall]::Blocks - 1, 'kept_out'); $this.Goto('used'); $this.Label('kept_out'); $this.Call('digest_new'); $this.Put(24, 18, [int]$this.Fast.Kept); $this.Mov(0, 24); $this.Imm(1, 1); $this.Imm(2, [TablesCall]::KeptBytes / 128); $this.Imm(3, 0); $this.Call('digest'); $this.Imm(0, 4); $this.Imm(20, 1); $this.Call('digest_out')
            $this.Put(1, 23, 8192); $this.Mov(2, 24); $this.Imm(3, [TablesCall]::KeptBytes / 128); $this.K.Loop(0, 3, 'kept_row'); $this.K.Load('vload', 0, 2, 0); $this.K.Store('vstore', 0, 1, 0); $this.Mov(1, 1, 128); $this.Mov(2, 2, 128); $this.K.Op('endloop0')
            $this.Label('used'); $this.Tell(); $this.Word(0, 17, [int]$this.Counters.Used); $this.Call('bump'); $this.Imm(1, 1); $this.K.Leave(); $this.Close()
    }
    # A tile for all rows: r12 its bytes, r9 its place for sums. Of a place the low bytes of all rows stand first, then the middle ones, then the high ones
    [void] ByteTile() {
        if ($this.Emulate) {
            $this.Put(7, 23, $this.LongAt); $this.Keep(12, 7, 0); $this.Keep(9, 7, 4); $this.Call('settle')
            for ([int]$g = 0; $g -le $this.Groups - 1; $g++) {
                $this.Put(7, 23, $this.LongAt); $this.Get(1, 7, 0); $this.Keep(1, 7, 24); $this.Get(1, 7, 4); $this.Put(1, 1, 2048 * $g); $this.Keep(1, 7, 28); $this.Put(1, 18, [int]$this.Fast.Codes + $g * [TablesCall]::CodeBytes); $this.Keep(1, 7, 32); $this.Imm(1, 40); $this.Keep(1, 7, 36); $this.Call('byte_zero')
                $this.Label("byte_set$g"); $this.Put(7, 23, $this.LongAt); $this.Get(10, 7, 32); $this.Get(12, 7, 24); $this.Call('byte_set'); $this.Put(7, 23, $this.LongAt); $this.Get(1, 7, 32); $this.Put(1, 1, 8192); $this.Keep(1, 7, 32); $this.Get(1, 7, 24); $this.Put(1, 1, 4096); $this.Keep(1, 7, 24); $this.Get(1, 7, 36); $this.Mov(1, 1, -1); $this.Keep(1, 7, 36); $this.IfMoreThan(1, 0, "byte_set$g"); $this.Call('byte_out')
            }; $this.Put(7, 23, $this.LongAt); $this.Get(9, 7, 4); $this.Put(9, 9, [int]$this.Fast.PlaceBytes); return
        }
        # Written as weight.n; ProgramLibrary.Make, given 0xF1, makes weight.sm of it. Every step of an address stands in the packet of the instruction that used it
        # eight sets, then the tile before is told, and the rest; the other groups' rows; r9 ends behind the last place written
        $this.Mov(4, 12); $this.Mov(3, 9); $this.Mov(10, 27); $this.Imm(0, 4); $this.TileAdds(0, 'byte_first'); $this.Get(1, 23, [int]$this.Words.Ends); $this.Get(0, 1, -2048); $this.Get(0, 1, -4096); $this.Tell(); $this.Keep(16, 23, [int]$this.Words.Multiplied); $this.Imm(0, 16); $this.TileAdds(0, 'byte_rest'); $this.TileRead()
        for ([int]$g = 1; $g -lt $this.Groups; $g++) { $this.Mov(3, 3, 2048); $this.Mov(9, 3); $this.Mov(12, 4); $this.Mov(10, 19 + $g); $this.Imm(0, 20); $this.TileAdds(0, "byte_adds$g"); $this.TileRead() }
    }
    # what stays in registers from tile to tile; whatever waits takes some of them
    [void] TileConstants() { if (!$this.Emulate) { $this.Imm(11, 31); $this.Imm(13, 896); $this.Imm(28, 0); $this.Put(7, 18, [int]$this.Fast.Small + [TablesCall]::Columns); $this.Mov(15, 7, 256); $this.Mov(8, 7, 512); $this.Put(27, 18, [int]$this.Fast.Codes); for ([int]$g = 1; $g -lt $this.Groups; $g++) { $this.Put(19 + $g, 18, [int]$this.Fast.Codes + $g * [TablesCall]::CodeBytes) } } }
    hidden [void] Unit() {
        # The matrix unit's tiles. r16 tiles done, r19 tiles that the feeder has cleared, as last seen. That a tile's sums are there is told while the next one runs; before the thread waits, it tells. Waits are timed by what was missing
        $this.Open('matrix', 'Group'); $this.K.Enter(); $this.Imm(16, 0); $this.Imm(19, 0); $this.Put(1, 18, [int]$this.Fast.Planes + 4096); $this.Keep(1, 23, [int]$this.Words.Ends); $this.TileConstants(); if (!$this.Emulate) { $this.K.Op('mxclracc'); $this.K.Steps.Add(@{ Op = 'bias-mxmem2'; s = 7 }) }
            $this.Label('job'); if ($this.Recurrence) { $this.Asked('serving') }; $this.IfMore(19, 16, 'cleared'); $this.Get(19, 23, [int]$this.Words.Cleared); $this.IfMore(19, 16, 'cleared')
            $this.Since(); $this.Call('settle'); $this.Get(17, 23, [int]$this.Words.Why); [string]$to = $this.Look(); if ($this.Recurrence) { $this.Asked($to) }; $this.Get(19, 23, [int]$this.Words.Cleared); $this.IfMore(19, 16, $to); $this.Or('stopped'); $this.Clock(); $this.Keep(12, 23, 500); $this.Get(13, 23, 412); $this.K.R3('sub', 12, 12, 13); $this.Sum(14, 17, 23); $this.Get(13, 14, [int]$this.Words.Ticks); $this.Sum(12, 12, 13); $this.Keep(12, 14, [int]$this.Words.Ticks); $this.TileConstants(); if ($this.Recurrence) { $this.Goto('job') }
            $this.Label('cleared'); $this.And(1, 16, 15); $this.Left(1, 1, 3); $this.Put(2, 26, [int]$this.Counters.Next); $this.Sum(1, 1, 2); $this.Get(12, 1, 0); $this.Get(9, 1, 4)
            $this.ByteTile(); $this.Keep(9, 23, [int]$this.Words.Ends); $this.Mov(16, 16, 1); $this.IfMoreThan(16, $this.Tiles_ - 1, 'last'); $this.Goto('job'); $this.Label('last'); $this.Since(); $this.Call('settle')
            # what the hands still ask for, until every head is through
            if ($this.Recurrence) { $this.Goto('rest'); $this.Label('serving'); $this.Call('serve'); $this.TileConstants(); if (!$this.Emulate) { $this.K.Op('mxclracc'); $this.K.Steps.Add(@{ Op = 'bias-mxmem2'; s = 7 }) }; $this.IfMoreThan(16, $this.Tiles_ - 1, 'rest'); $this.Goto('job'); $this.Label('rest'); [string]$to = $this.Look(); $this.Asked($to); $this.Get(2, 26, [int]$this.Counters.Ended); $this.IfMoreThan(2, [TablesCall]::Blocks - 2, $to); $this.Or('stopped'); $this.Get(2, 26, [int]$this.Counters.Ended); $this.IfMoreThan(2, [TablesCall]::Blocks - 2, 'stopped'); $this.Goto('serving') }
            $this.Label('stopped'); $this.K.Leave(); $this.Close()
    }
    hidden [void] Feeder() {
        # Copies, and the tiles that may begin: a tile must be bytes, its place for sums empty, and the codes there. r24 pairs asked for, r19 pairs here, r17 tiles cleared, r22 what is still to be told (1 the hands may start, 2 fade and rate are here), r27 how often nothing moved
        $this.Open('feeder', 'Group'); $this.K.Enter(); $this.Imm(24, 0); $this.Imm(19, 0); $this.Imm(17, 0); $this.Imm(27, 0); $this.Imm(22, 0)
            $this.Label('tend'); $this.Sum(25, 24, 19); $this.Sum(25, 25, 17); $this.Call('pump'); $this.IfMoreThan(22, 1, 'clear'); $this.IfMoreThan(22, 0, 'dense')
            $this.Put(1, 23, [int]$this.Words.Descriptors + 64 * [int]$this.Chain.Small); $this.Done(2, 1); $this.IfMoreThan(2, 0, 'give'); $this.Goto('clear'); $this.Label('give'); $this.Tell(); $this.Imm(1, 1); $this.Keep(1, 23, [int]$this.Words.Given); $this.Imm(22, 1); $this.Goto('clear')
            $this.Label('dense'); $this.Put(1, 23, [int]$this.Words.Descriptors + 64 * ([int]$this.Chain.Dense + 5)); $this.Done(2, 1); $this.IfMoreThan(2, 0, 'dense_here'); $this.Goto('clear'); $this.Label('dense_here'); $this.Tell(); $this.Put(1, 26, [int]$this.Counters.Made); for ([int]$t = 1; $t -le 3; $t++) { $this.Imm(2, $t); $this.Keep(2, 1, 4 * $t - 4) }; $this.Imm(22, 2)
            $this.Label('clear'); $this.IfMoreThan(17, $this.Tiles_ - 1, 'tended'); $this.Mov(16, 17); $this.Imm(7, 4); $this.And(1, 16, 15); $this.Word(1, 1, [int]$this.Counters.Made); $this.Get(2, 1, 0); $this.IfMore(2, 16, 'clear_tile'); $this.Goto('not_yet')
            $this.Label('clear_tile'); $this.Imm(7, 8); $this.Emptied('not_yet'); $this.Imm(7, 12); $this.Get(2, 26, [int]$this.Counters.Coded); $this.IfMoreThan(2, $this.Fours - 1, 'clear_codes'); $this.Goto('not_yet')
            $this.Label('clear_codes'); $this.And(8, 16, 15); $this.Left(8, 8, 3); $this.Put(2, 26, [int]$this.Counters.Next); $this.Sum(8, 8, 2); $this.And(1, 16, $this.Bytes - 1); $this.Times(1, 1, [TablesCall]::TileBytes); $this.Put(2, 18, [int]$this.Fast.Bytes); $this.Sum(1, 1, 2); $this.Keep(1, 8, 0); $this.And(1, 16, $this.Places - 1); $this.Times(1, 1, [int]$this.Fast.PlaceBytes); $this.Put(2, 18, [int]$this.Fast.Planes); $this.Sum(1, 1, 2); $this.Keep(1, 8, 4); $this.Tell(); $this.Mov(17, 17, 1); $this.Keep(17, 23, [int]$this.Words.Cleared); $this.Goto('clear')
            $this.Label('not_yet'); $this.Keep(7, 23, [int]$this.Words.Why)
            $this.Label('tended'); $this.Get(7, 23, [int]$this.Words.Quit); $this.IfMoreThan(7, 0, 'fed_up'); $this.IfMoreThan(17, $this.Tiles_ - 1, 'fed_up'); $this.Sum(1, 24, 19); $this.Sum(1, 1, 17); $this.Mov(27, 27, 1); $this.IfMore(1, 25, 'moved'); $this.Goto('still'); $this.Label('moved'); $this.Imm(27, 0); $this.Label('still')
            if (!$this.Emulate -or $this.Stall) { $this.Imm(14, $this.Stall ? 300000 : 33554432); $this.K.R3('gt', 0, 14, 27); $this.K.Steps.Add(@{ Op = 'jump-p'; u = 0; Label = 'call_calm' }); $this.Imm(7, 98); $this.Keep(7, 23, [int]$this.Words.Quit); $this.Label('calm') }; $this.Breathe(); $this.Goto('tend')
            $this.Label('fed_up'); $this.K.Leave(); $this.Close()
        # Weights as far ahead as there are places: one is free once both tiles of the pair that was there are bytes. And which pairs are here, for the hands; only this thread looks at the descriptors
        $this.Open('pump', 'Group'); $this.K.Steps.Add(@{ Op = 'allocframe'; Bytes = 8 }); $this.Label('weigh'); $this.IfMoreThan(24, 255, 'weighed'); $this.Mov(5, 24, -$this.Ring); $this.Imm(14, 0); $this.K.R3('gt', 0, 14, 5); $this.K.Steps.Add(@{ Op = 'jump-p'; u = 0; Label = 'call_ask_pair' })
            $this.Left(5, 5, 1); foreach ($n in [int[]]@(3, 4)) { $this.Mov(4, 5, $n); $this.And(3, 4, 15); $this.Word(3, 3, [int]$this.Counters.Made); $this.Get(1, 3, 0); $this.IfMore(1, 4, "one_gone$n"); $this.Goto('weighed'); $this.Label("one_gone$n") }
            $this.Label('ask_pair'); $this.Get(10, 23, [int]$this.Words.AskAt); $this.Imm(3, [TablesCall]::PairBytes); $this.Sum(5, 10, 3); $this.Keep(5, 23, [int]$this.Words.AskAt); $this.And(5, 24, $this.Ring - 1); $this.Times(11, 5, [TablesCall]::PairBytes); $this.Sum(11, 11, 18); $this.And(5, 24, [int]$this.Chain.Tiles - 1); $this.Left(5, 5, 6); $this.Put(1, 23, [int]$this.Words.Descriptors); $this.Sum(1, 1, 5); $this.Call('send'); $this.Mov(24, 24, 1); $this.Goto('weigh')
            $this.Label('weighed'); $this.IfMore(24, 19, 'awaited'); $this.K.Op('dealloc-return'); $this.Label('awaited'); $this.And(5, 19, [int]$this.Chain.Tiles - 1); $this.Left(5, 5, 6); $this.Put(1, 23, [int]$this.Words.Descriptors); $this.Sum(1, 1, 5); $this.Done(2, 1); $this.IfMoreThan(2, 0, 'arrived'); $this.K.Op('dealloc-return'); $this.Label('arrived'); $this.Mov(19, 19, 1); $this.Tell(); $this.Keep(19, 26, [int]$this.Counters.Arrived); $this.Goto('weighed'); $this.Close()
        # 16 rows of x to the matrix unit's codes, as in ../bonsai-feed/Line.Program.ps1. r0 the first of them, int32   r1 gains   r2 where its rows stand in the first tile   r3 steps   r4 what 1 is worth in each row   r5 the gains' top
        $this.Open('codes_5120', 'Plain'); $this.K.Enter(); $this.Mov(24, 0); $this.Mov(25, 1); $this.Mov(26, 2); $this.Mov(27, 3); $this.Mov(17, 4); $this.Put(2, 19, [int]$this.Room.Times); $this.Imm(1, 80); $this.Keep(1, 2, 0); $this.K.Float(1, 1e-6); $this.Keep(1, 2, 8); $this.K.Float(1, 1 / 5120); $this.Keep(1, 2, 12); $this.Keep(5, 2, 16); $this.Imm(1, 1); $this.Keep(1, 2, 20)
            $this.Put(3, 19, [int]$this.Room.Record); $this.Imm(1, 40); $this.Keep(1, 3, 0); $this.Mov(1, 2, 24); $this.Keep(1, 3, 4); $this.Imm(16, 0)
            $this.Label('row'); $this.Get(1, 17, 0); $this.Put(2, 19, [int]$this.Room.Times); $this.Keep(1, 2, 4); $this.Put(5, 19, [int]$this.Room.Record); $this.Keep(27, 5, 8); $this.Mov(0, 24); $this.Mov(1, 25); $this.Near(3, [int]$this.Own.Turned); $this.Imm(4, 3); $this.K.R3('and', 4, 16, 4); $this.Times(4, 4, 5120); $this.Near(6, [int]$this.Own.Codes); $this.Sum(4, 4, 6); $this.Call('row_through')
            $this.Imm(1, 3); $this.K.R3('and', 1, 16, 1); $this.IfIs(1, 3, 'row_tile'); $this.Goto('row_on'); $this.Label('row_tile'); $this.Near(0, [int]$this.Own.Codes); $this.Mov(1, 26); $this.Imm(2, 40); $this.Imm(3, 5120); $this.Call('tile_codes'); $this.Mov(26, 26, 128)
            $this.Label('row_on'); $this.Put(24, 24, 20480); $this.Mov(17, 17, 4); $this.Mov(27, 27, 4); $this.Mov(16, 16, 1); $this.IfMoreThan(16, 15, 'rows_done'); $this.Goto('row'); $this.Label('rows_done'); $this.K.Leave(); $this.Close()
    }
    # r{d} = this hand's or hand r{of}'s room
    [void] HandRoom([int]$d, [int]$of) { $this.Times($d, $of, 327680 * $this.Groups); $this.Put(15, 18, [int]$this.Fast.X); $this.Sum($d, $d, 15) }
    [void] Sizes() { $this.Sizes(8192) }
    [void] Sizes([int]$down) { $this.Imm(4, 2048); $this.Imm(5, $down) }
    # r{d} = where this head's 64 rows of the block's eighth stand; r17 the block's rows, r25 the 64 rows
    [void] BlockRows([int]$d, [int]$eighth) { $this.Left($d, 25, 15); $this.Sum($d, $d, 17); $this.Put($d, $d, 32768 * $this.Groups * $eighth) }
    # the same for tiles that stand in the block, and how far apart they are there
    [void] BlockTiles([int]$d, [int]$eighth) { $this.Left($d, 25, 12); $this.Sum($d, $d, 17); $this.Put($d, $d, 32768 * $this.Groups * $eighth); $this.Imm(4, 4096 * $this.Groups); $this.Imm(5, 2048) }
    # r{d} = which of 48 the value head is: r27 the key head, r16 which of its three
    [void] WhichHead([int]$d) { $this.Times($d, 27, 3); $this.Sum($d, $d, 16) }
    # r{d} = where a part of the hand's room stands; r22 the hand's ordinary memory, if it has any
    [void] InRoom([int]$d, [int]$what) {
        if (!$this.Cached) { $this.Put($d, 24, $what); return }; if ($what -ge [RecurCall]::C -and $what -lt [RecurCall]::V) { $this.Put($d, 22, $what - [RecurCall]::C) } elseif ($what -eq [RecurCall]::Sums -or $what -eq [RecurCall]::Roots) { $this.Put($d, 22, $what - [RecurCall]::Sums + 12288) } else { $this.Put($d, 24, $what) }
    }
    # a hand asks the unit for its key head's products ($keys), or for those of value head r16, and waits for them
    [void] AskAt([int]$d) { $this.Left(2, 20, 1); $this.Put($d, 26, [int]$this.Counters.Asks); $this.Sum($d, $d, 2) }
    [void] Ask([bool]$keys) { $this.Tell(); if ($keys) { $this.Imm(1, 1) } else { $this.Mov(1, 16, 2) }; if ($this.Direct) { $this.Left(2, 25, 8); $this.Sum(1, 1, 2) }; $this.AskAt(3); $this.K.Store('store-h', 1, 3, 0); [string]$to = $this.Look(); $this.AskAt(3); $this.K.Load('load-ub', 2, 3, 0); $this.IfIs(2, 0, $to); $this.Or('rc_out') }
    # goes to $to if a hand has asked for something. r0 to r2 are lost
    [void] Asked([string]$to) { $this.K.Load('load-d', 0, 26, [int]$this.Counters.Asks); $this.K.R3('or', 2, 0, 1); $this.IfMoreThan(2, 0, $to) }
    hidden [void] HeadParts() {
        # r0 = to, r1 = from, r2 = vectors, a multiple of 4
        $this.Open('rc_copy', 'Group'); $this.Right(2, 2, 2); $this.K.Loop(0, 2, 'rc_four'); for ([int]$q = 0; $q -le 3; $q++) { $this.K.Load('vload', $q, 1, 128 * $q) }; for ([int]$q = 0; $q -le 3; $q++) { $this.K.Store('vstore', $q, 0, 128 * $q) }; $this.Put(0, 0, 512); $this.Put(1, 1, 512); $this.K.Op('endloop0'); $this.K.Op('return'); $this.Close()
        # fade's and rate's rows to keeps and rates. r0 = the first block's rows
        $this.Open('rc_first', 'Group'); $this.K.Steps.Add(@{ Op = 'allocframe'; Bytes = 8 }); $this.Put(0, 0, 7 * 32768 * $this.Groups); if ($this.Cached) { $this.Put(1, 23, $this.CachedAt + 65536) } else { $this.Put(1, 18, [int]$this.Fast.Work) }; $this.Put(2, 21, [TablesCall]::Recur); $this.Put(3, 2, [RecurCall]::Layer); $this.Imm(5, 64 * $this.Groups); $this.Call('rc_fades')
            $this.Tell(); $this.Imm(1, 1); $this.Put(2, 26, [int]$this.Counters.Faded); $this.Keep(1, 2, 0); $this.K.Op('dealloc-return'); $this.Close()
        # a key head and its three value heads, all rows. r0 = the block less 1, r1 = its rows. r16 value head, r17 rows, r24 room, r25 64 rows, r27 key head
        $this.Open('rc_head', 'Group'); $this.K.Enter(); $this.Mov(27, 0); $this.Mov(17, 1); $this.HandRoom(24, 20); [int]$tables_ = [RecurCall]::Tables
            if ($this.Cached) { $this.Left(22, 20, 14); $this.Put(1, 23, $this.CachedAt); $this.Sum(22, 22, 1) }
            $this.Put(0, 24, [RecurCall]::One); $this.Imm(1, 0x3C003C00); $this.Put(2, 21, [TablesCall]::Recur); $this.Call('rc_diagonal')
            $this.Times(1, 27, 3 * [RecurCall]::Table); $this.Get(2, 23, [int]$this.Words.Input); $this.Sum(1, 1, 2); $this.Put(1, 1, $this.Groups * [TablesCall]::XBytes + 128 + [TablesCall]::KeptBytes); $this.Put(0, 24, $tables_); $this.Imm(2, 3 * [RecurCall]::Table / 128); $this.Call('rc_copy')
            $this.Imm(25, 0); $this.Label('rc_rows')
            foreach ($eighth in [int[]]@(0, 1)) {
                [int]$these = $eighth ? [RecurCall]::K : [RecurCall]::Q
                if ($this.Direct) { $this.BlockTiles(0, $eighth) } else { $this.BlockRows(0, $eighth); $this.Put(1, 24, $these); $this.K.Float(2, [Math]::Pow(2, -24)); $this.Imm(3, 2); $this.Sizes(); $this.Call('rc_halves'); $this.Put(0, 24, $these) }
                $this.InRoom(1, [RecurCall]::Sums); if (!$this.Direct) { $this.Sizes() }; $this.Call('rc_squares'); $this.InRoom(0, [RecurCall]::Sums); $this.InRoom(1, [RecurCall]::Roots); $this.K.Float(2, 1); $this.K.Float(3, 1e-6); $this.K.Float(4, 1); $this.Call('rc_roots')
                if ($this.Direct) { $this.BlockTiles(0, $eighth) } else { $this.Put(0, 24, $these) }; $this.Mov(1, 0); $this.InRoom(2, [RecurCall]::Roots); if (!$this.Direct) { $this.Sizes() }; $this.Call('rc_scale')
            }
            if ($this.Direct) { $this.BlockTiles(0, 1) } else { $this.Put(0, 24, [RecurCall]::K) }; $this.Put(1, 24, [RecurCall]::Turned); if (!$this.Direct) { $this.Sizes() }; $this.Imm(6, 2048); $this.Imm(7, 4096); $this.Call('rc_turn'); $this.Ask($true)
            $this.Imm(16, 0); $this.Label('rc_value')
            $this.WhichHead(0); $this.Left(0, 0, 2); $this.Left(1, 25, 15); $this.Sum(0, 0, 1); if ($this.Cached) { $this.Put(1, 23, $this.CachedAt + 65536 + 128) } else { $this.Put(1, 18, [int]$this.Fast.Work + 128) }; $this.Sum(0, 0, 1); $this.Put(1, 0, 192); $this.InRoom(2, [RecurCall]::Record); $this.Call('rc_record')
            $this.InRoom(0, [RecurCall]::Record); $this.Put(1, 24, [RecurCall]::R); $this.Put(2, 21, [TablesCall]::Recur); $this.Call('rc_chain')
            [int[]]$five = [int[]]@([RecurCall]::KK, [RecurCall]::QK, [RecurCall]::R, [RecurCall]::RQ, [RecurCall]::C); for ([int]$n = 0; $n -lt 5; $n++) { $this.InRoom($n, $five[$n]) }; $this.InRoom(5, [RecurCall]::Record + 1152); $this.Call('rc_mix')
            $this.InRoom(0, [RecurCall]::C); $this.Put(1, 24, [RecurCall]::Y); $this.Put(2, 21, [TablesCall]::Recur); $this.Call('rc_solve'); $this.Put(0, 24, [RecurCall]::Y); $this.Mov(1, 0); $this.InRoom(2, [RecurCall]::Record + 1024); $this.Call('rc_weigh')
            if (!$this.Direct) { $this.BlockRows(0, 2); $this.Times(1, 16, 32768 * $this.Groups); $this.Sum(0, 0, 1); $this.Put(1, 24, [RecurCall]::V); $this.K.Float(2, [Math]::Pow(2, -16)); $this.Imm(3, 2); $this.Sizes(); $this.Call('rc_halves') }
            foreach ($one in [int[][]]@([int[]]@([RecurCall]::K, $this.Faded($false), 768, 1), [int[]]@([RecurCall]::Q, $this.Faded($true), 896, 0))) { if ($this.Direct) { $this.BlockTiles(0, $one[3]) } else { $this.Put(0, 24, $one[0]) }; $this.Put(1, 24, $one[1]); $this.InRoom(2, [RecurCall]::Record + $one[2]); if (!$this.Direct) { $this.Sizes() }; $this.Call('rc_scale') }
            $this.Put(0, 24, [RecurCall]::Turned); $this.Put(1, 24, [RecurCall]::KR); $this.Put(2, 24, [RecurCall]::R); $this.Sizes(4096); $this.Call('rc_last')
            $this.InRoom(2, [RecurCall]::Record + 896 + 124); $this.Get(1, 2, 0); $this.Right(1, 1, 16); $this.Times(1, 1, 65537); $this.Put(0, 24, [RecurCall]::Fade); $this.Put(2, 21, [TablesCall]::Recur); $this.Call('rc_diagonal'); $this.Ask($false)
            $this.Put(0, 24, [RecurCall]::Reads); $this.InRoom(1, [RecurCall]::Sums); $this.Sizes(); $this.Call('rc_squares'); $this.InRoom(0, [RecurCall]::Sums); $this.InRoom(1, [RecurCall]::Roots); $this.K.Float(2, 1.0 / 128); $this.K.Float(3, 65536 * 1.28e-4); $this.K.Float(4, 4096); $this.Call('rc_roots')
            # to where the next matrix wants it: 1,024 columns of all rows after another
            $this.WhichHead(8); $this.Right(9, 8, 3); $this.Times(9, 9, $this.Groups); $this.Sum(9, 9, 25); $this.Times(9, 9, [RecurCall]::HeadBytes); $this.And(2, 8, 7); $this.Left(2, 2, 9); $this.Sum(2, 2, 9); $this.Put(9, 23, $this.ValuesAt); $this.Sum(2, 2, 9)
            $this.Left(7, 8, 9); $this.Sum(7, 7, 21); $this.Put(7, 7, [TablesCall]::Recur + [RecurCall]::Gains); $this.BlockRows(1, 5); $this.Times(8, 16, 32768 * $this.Groups); $this.Sum(1, 1, 8); $this.Put(0, 24, [RecurCall]::Reads); $this.Imm(3, 4096); $this.Sizes(); $this.InRoom(6, [RecurCall]::Roots); $this.Call('rc_finish')
            if ($this.Clean -and (!$this.Emulate -or $this.Shadow)) {
                $this.WhichHead(8); $this.Right(9, 8, 3); $this.Times(9, 9, $this.Groups); $this.Sum(9, 9, 25); $this.Times(9, 9, [RecurCall]::HeadBytes); $this.And(2, 8, 7); $this.Left(2, 2, 9); $this.Sum(2, 2, 9); $this.Put(9, 23, $this.ValuesAt); $this.Sum(2, 2, 9); $this.Imm(3, 64); $this.K.Loop(0, 3, 'rc_clean')
                if ($this.Shadow) { $this.Put(3, 2, $this.Shadow); for ([int]$n = 0; $n -lt 4; $n++) { $this.K.Load('vload', 0, 2, 128 * $n); $this.K.Store('vstore', 0, 3, 128 * $n) }; $this.Mov(2, 2, 512) }
                else { for ([int]$n = 0; $n -lt 512; $n += $this.Clean) { $this.K.Steps.Add(@{ Op = 'dccleana'; s = 2 }); $this.Mov(2, 2, $this.Clean) } }; $this.Mov(2, 2, 4096 - 512); $this.K.Op('endloop0')
            }
            $this.Mov(16, 16, 1); $this.IfMoreThan(16, 2, 'rc_heads'); $this.Goto('rc_value'); $this.Label('rc_heads'); $this.Mov(25, 25, 1); $this.IfMoreThan(25, $this.Groups - 1, 'rc_all'); $this.Goto('rc_rows'); $this.Label('rc_all')
            $this.Times(0, 27, 3 * [RecurCall]::Table); $this.Put(2, 23, $this.ValuesAt + 6 * $this.Groups * [RecurCall]::HeadBytes); $this.Sum(0, 0, 2); $this.Put(1, 24, $tables_); $this.Imm(2, 3 * [RecurCall]::Table / 128); $this.Call('rc_copy'); $this.Tell(); $this.Bump([int]$this.Counters.Ended); $this.Label('rc_out'); $this.K.Leave(); $this.Close()
        $this.Kernel('rc_fades', 'Lanes', [RecurrenceKernels]::Fades('rc_fades')); if (!$this.Direct) { $this.Kernel('rc_halves', 'Lanes', [RecurrenceKernels]::Halves('rc_halves')) }; $this.Kernel('rc_squares', 'Lanes', [RecurrenceKernels]::Squares('rc_squares')); $this.Kernel('rc_roots', 'Lanes', [RecurrenceKernels]::Roots('rc_roots')); $this.Kernel('rc_scale', 'Lanes', [RecurrenceKernels]::Scale('rc_scale')); $this.Kernel('rc_turn', 'Lanes', [RecurrenceKernels]::Turn('rc_turn')); $this.Kernel('rc_record', 'Lanes', [RecurrenceKernels]::Record('rc_record')); $this.Kernel('rc_chain', 'Lanes', [RecurrenceKernels]::Chain('rc_chain')); $this.Kernel('rc_mix', 'Lanes', [RecurrenceKernels]::Mix('rc_mix')); $this.Kernel('rc_solve', 'Lanes', [RecurrenceKernels]::Solve('rc_solve')); $this.Kernel('rc_weigh', 'Lanes', [RecurrenceKernels]::Weigh('rc_weigh')); $this.Kernel('rc_last', 'Lanes', [RecurrenceKernels]::Last('rc_last')); $this.Kernel('rc_diagonal', 'Lanes', [RecurrenceKernels]::Diagonal('rc_diagonal')); $this.Kernel('rc_finish', 'Lanes', [RecurrenceKernels]::Finish('rc_finish'));
    }
    # ---- the matrix unit's side: what the hands have asked for, the first thread's, between two ternary tiles. r17 a hand, r24 its room, r25 the table
    # a tile's place in a triangle, in a matrix of 64 by 128, in one of 128 by 64
    static [int] Low([int]$r, [int]$c) { return 2048 * ($r + $c) }
    static [int] Wide([int]$r, [int]$c) { return 8192 * $r + 2048 * $c }
    static [int] Tall([int]$r, [int]$c) { return 4096 * $r + 2048 * $c }
    # keys and queries times the keeps from the first row on. Direct: as far apart as in the block, so for 128 rows one fills the other's gaps
    [int] Faded([bool]$queries) { if (!$queries) { return [RecurCall]::PK }; if ($this.Direct -and $this.Groups -gt 1) { return [RecurCall]::PK + 4096 }; return [RecurCall]::PQ }
    [int] Across([int]$r, [int]$c) { if ($this.Direct) { return 2048 * $r + 4096 * $this.Groups * $c }; return [RecurLineProgram]::Wide($r, $c) }
    # Addresses go on from where they stand if that is near
    [void] Forget() { $this.Stands = [int[]]::new(64); [Array]::Fill($this.Stands, -1) }
    [void] Point([int]$r, [int]$base_, [int]$offset) { [int]$was = $this.Stands[$r]; if ($this.Stands[32 + $r] -ne $base_) { $was = -1; $this.Stands[32 + $r] = $base_ }; $this.Stands[$r] = $offset; [int]$by = $offset - $was; if ($was -ge 0 -and [Math]::Abs($by) -lt 32000) { if ($by) { $this.Mov($r, $r, $by) } } else { $this.Put($r, $base_, $offset) } }
    # sum += tile of $act by tile of $by; then out. $kept: the second, or what goes out, is the table's
    [void] Product([int]$act, [int]$by) { $this.Product($act, $by, $false, 24, 24) }
    [void] Product([int]$act, [int]$by, [bool]$kept) { $this.Product($act, $by, $kept, 24, ($kept ? 25 : 24)) }
    # r{from}, r{to}: where each is counted from, r24 the room, r25 the table, r27 the block
    [void] Product([int]$act, [int]$by, [bool]$kept, [int]$from, [int]$to) {
        if ($this.Emulate -and !$this.Stepped) { $this.Put(10, $from, $act); $this.Put(12, $to, $by); $this.Call('half_add'); return }
        [int]$u = $kept ? 5 : 12; $this.Point(10, $from, $act); $this.Point($u, $to, $by)
        if ($this.Stepped) { $this.Call("touch_add$u"); return }; $this.K.Steps.Add(@{ Op = 'hmx-pair'; Act = 'act-hf-single'; s = 10; t = 11; Wt = 'wt-hf'; u = $u; v = 13 })
    }
    [void] OutTile([int]$to) { $this.OutTile($to, $false) }
    [void] OutTile([int]$to, [bool]$kept) { if ($this.Emulate -and !$this.Stepped) { $this.Put(9, $kept ? 25 : 24, $to); $this.Call('half_out'); return }; [int]$s = $kept ? 6 : 9; $this.Point($s, $kept ? 25 : 24, $to); if ($this.Stepped) { $this.Call("touch_out$s"); return }; $this.K.Steps.Add(@{ Op = 'mxmem-after-hf'; s = $s; t = 28 }) }
    # what was written before has landed when this is back
    [void] Landed() { $this.Landed($false) }
    [void] Landed([bool]$kept) { if (!$this.Emulate -or $this.Stepped) { $this.Get(1, $kept ? 6 : 9, 0) } }
    hidden [void] Serve() {
        $this.Open('serve', 'Group'); $this.K.Enter(); $this.Since(); $this.Call('settle'); $this.Imm(17, 0); if (!$this.Emulate -or $this.Stepped) { $this.Imm(11, 4094); $this.Imm(13, 2047); $this.Imm(28, 0); $this.Put(7, 18, [int]$this.Fast.Small + [RecurCall]::Output) }; if (!$this.Emulate) { $this.K.Op('mxclracc.hf'); $this.K.Steps.Add(@{ Op = 'bias-mxmem2'; s = 7 }) }
            $this.Label('rc_hand'); $this.Left(1, 17, 1); $this.Put(2, 26, [int]$this.Counters.Asks); $this.Sum(1, 1, 2); $this.K.Load('load-ub', 2, 1, 0); $this.IfMoreThan(2, 0, 'rc_asked'); $this.Goto('rc_next')
            $this.Label('rc_asked'); if ($this.Direct) { $this.K.Load('load-ub', 3, 1, 1); $this.Left(3, 3, 12); $this.Times(27, 17, [int]$this.Fast.SlotBytes); $this.Sum(27, 27, 3); $this.Put(3, 18, [int]$this.Fast.Slots); $this.Sum(27, 27, 3) }; $this.HandRoom(24, 17); $this.IfMoreThan(2, 1, 'rc_table'); $this.Forget()
            [int]$keys = [RecurCall]::K; [int]$queries = [RecurCall]::Q; [int]$from = 24; if ($this.Direct) { $keys = 32768 * $this.Groups; $queries = 0; $from = 27 }
            foreach ($one in [int[][]]@([int[]]@($keys, [RecurCall]::KK), [int[]]@($queries, [RecurCall]::QK))) { foreach ($at in [int[][]]@([int[]]@(0, 0), [int[]]@(1, 0), [int[]]@(1, 1))) { for ([int]$i = 0; $i -le 3; $i++) { $this.Product($one[0] + $this.Across($at[0], $i), [RecurCall]::Turned + [RecurLineProgram]::Tall($i, $at[1]), $false, $from, 24) }; $this.OutTile($one[1] + [RecurLineProgram]::Low($at[0], $at[1])) } }
            $this.Landed(); $this.Goto('rc_done')
            $this.Label('rc_table'); $this.Mov(2, 2, -2); if ($this.Direct) { $this.Times(3, 2, 32768 * $this.Groups); $this.Sum(27, 27, 3) }; $this.Left(2, 2, 15); $this.Put(25, 24, [RecurCall]::Tables); $this.Sum(25, 25, 2); $this.Forget()
            foreach ($r in [int[]]@(0, 1)) { for ([int]$c = 0; $c -le 3; $c++) { if ($this.Direct) { $this.Product([RecurCall]::One, 65536 * $this.Groups + $this.Across($r, $c), $false, 24, 27) } else { $this.Product([RecurCall]::One, [RecurCall]::V + [RecurLineProgram]::Wide($r, $c)) }; for ([int]$i = 0; $i -le 3; $i++) { $this.Product($this.Faded($false) + $this.Across($r, $i), [RecurLineProgram]::Wide($i, $c), $true) }; $this.OutTile([RecurCall]::E + [RecurLineProgram]::Wide($r, $c)) } }; $this.Landed()
            foreach ($r in [int[]]@(0, 1)) { for ([int]$c = 0; $c -le 3; $c++) { for ([int]$i = 0; $i -le $r; $i++) { $this.Product([RecurCall]::Y + [RecurLineProgram]::Low($r, $i), [RecurCall]::E + [RecurLineProgram]::Wide($i, $c)) }; $this.OutTile([RecurCall]::D + [RecurLineProgram]::Wide($r, $c)) } }; $this.Landed()
            foreach ($r in [int[]]@(0, 1)) { for ([int]$c = 0; $c -le 3; $c++) { for ([int]$i = 0; $i -le 3; $i++) { $this.Product($this.Faded($true) + $this.Across($r, $i), [RecurLineProgram]::Wide($i, $c), $true) }; for ([int]$i = 0; $i -le $r; $i++) { $this.Product([RecurCall]::RQ + [RecurLineProgram]::Low($r, $i), [RecurCall]::D + [RecurLineProgram]::Wide($i, $c)) }; $this.OutTile([RecurCall]::Reads + [RecurLineProgram]::Wide($r, $c)) } }; $this.Landed()
            for ([int]$r = 0; $r -le 3; $r++) { for ([int]$c = 0; $c -le 3; $c++) { $this.Product([RecurCall]::Fade, [RecurLineProgram]::Wide($r, $c), $true); foreach ($i in [int[]]@(0, 1)) { $this.Product([RecurCall]::KR + [RecurLineProgram]::Tall($r, $i), [RecurCall]::D + [RecurLineProgram]::Wide($i, $c)) }; $this.OutTile([RecurLineProgram]::Wide($r, $c), $true) } }; $this.Landed($true)
            $this.Label('rc_done'); $this.Tell(); $this.Imm(1, 0); $this.Left(2, 17, 1); $this.Put(3, 26, [int]$this.Counters.Asks); $this.Sum(3, 3, 2); $this.K.Store('store-h', 1, 3, 0)
            $this.Label('rc_next'); $this.Mov(17, 17, 1); $this.IfMoreThan(17, 3, 'rc_served'); $this.Goto('rc_hand'); $this.Label('rc_served'); $this.Spent([int]$this.Words.Ticks + 24); $this.K.Leave(); $this.Close()
    }
    hidden [void] HalfStandParts() {
        if (!$this.Emulate) { return }
        # Stepped: the phone's own steps of 'serve' run, and in place of each of the unit's words a routine that does the same from the registers those steps set, and leaves all of them as it found them
        if ($this.Stepped) {
            foreach ($from in [int[]]@(12, 5, 9, 6)) {
                [bool]$adds = $from -eq 12 -or $from -eq 5; [string]$into = $adds ? 'half_add' : 'half_out'
                $this.Open("touch_$($adds ? 'add' : 'out')$from", 'Plain'); $this.K.Steps.Add(@{ Op = 'allocframe'; Bytes = 8 }); $this.Put(14, 23, $this.HalfAt + 12288); for ([int]$n = 0; $n -le 13; $n++) { $this.Keep($n, 14, 4 * $n) }; if ($from -eq 5) { $this.Mov(12, 5) }; if ($from -eq 6) { $this.Mov(9, 6) }; $this.Call($into); $this.Put(14, 23, $this.HalfAt + 12288); for ([int]$n = 0; $n -le 13; $n++) { $this.Get($n, 14, 4 * $n) }; $this.K.Op('dealloc-return'); $this.Close()
            }
        }
        # its stand-in: the sums as floats at $halfAt, the two tiles as floats behind them
        $this.Open('half_open', 'Plain'); $this.Mov(2, 0); $this.Imm(10, 16); $this.K.Loop(1, 10, 'half_two'); $this.Imm(11, 32); $this.K.Loop(0, 11, 'half_one'); foreach ($b in [int[]]@(0, 1)) { [FloatStand]::LoadHalf($this.K, 3, 2 * $b); [FloatStand]::Wide($this.K, 3); $this.Keep(3, 1, 128 * $b) }; $this.Mov(2, 2, 4); $this.Mov(1, 1, 4); $this.K.Op('endloop0'); $this.Mov(1, 1, 128); $this.K.Op('endloop1'); $this.K.Op('return'); $this.Close()
        $this.Open('half_add', 'Plain'); $this.K.Steps.Add(@{ Op = 'allocframe'; Bytes = 8 }); $this.Mov(0, 10); $this.Put(1, 23, $this.HalfAt + 4096); $this.Call('half_open'); $this.Mov(0, 12); $this.Put(1, 23, $this.HalfAt + 8192); $this.Call('half_open'); $this.Put(7, 23, $this.HalfAt); $this.Put(8, 23, $this.HalfAt + 4096); $this.Imm(13, 32)
            $this.Label('half_row'); $this.Put(9, 23, $this.HalfAt + 8192); $this.Imm(4, 32); $this.K.Loop(1, 4, 'half_in'); $this.Get(3, 8, 0); $this.Mov(8, 8, 4); $this.Mov(6, 7); $this.Imm(5, 32); $this.K.Loop(0, 5, 'half_over'); $this.Get(1, 9, 0); $this.K.R3('sfmpy', 1, 3, 1); $this.Get(2, 6, 0); $this.K.R3('sfadd', 2, 2, 1); $this.Keep(2, 6, 0); $this.Mov(9, 9, 4); $this.Mov(6, 6, 4); $this.K.Op('endloop0'); $this.K.Op('endloop1')
            $this.Mov(7, 7, 128); $this.Mov(13, 13, -1); $this.IfMoreThan(13, 0, 'half_row'); $this.K.Op('dealloc-return'); $this.Close()
        $this.Open('half_out', 'Plain'); $this.Put(1, 23, $this.HalfAt); $this.Imm(10, 16); $this.K.Loop(1, 10, 'half_rows'); $this.Imm(11, 32); $this.K.Loop(0, 11, 'half_round'); foreach ($b in [int[]]@(0, 1)) { $this.Get(3, 1, 128 * $b); [FloatStand]::Half($this.K); $this.K.Store('store-h', 3, 9, 2 * $b); $this.Imm(3, 0); $this.Keep(3, 1, 128 * $b) }; $this.Mov(9, 9, 4); $this.Mov(1, 1, 4); $this.K.Op('endloop0'); $this.Mov(1, 1, 128); $this.K.Op('endloop1'); $this.K.Op('return'); $this.Close()
    }
    hidden [void] LongStandIns() {
        # the matrix unit's stand-in for bytes, as the line's: 16 times four rows of 32 int32 at 128 behind $longAt
        $this.Open('byte_zero', 'Group'); $this.Put(1, 23, $this.LongAt + 128); $this.Imm(2, 64); $this.K.R3('vxor', 0, 0, 0); $this.K.Loop(0, 2, 'byte_clear'); $this.K.Store('vstore', 0, 1, 0); $this.Mov(1, 1, 128); $this.K.Op('endloop0'); $this.K.Op('return'); $this.Close()
        $this.Open('byte_set', 'Group'); $this.Put(3, 23, $this.LongAt + 128); $this.Mov(5, 10); $this.Imm(4, 0x80808080L); $this.K.R2('vsplat', 31, 4); $this.Imm(10, 7); $this.Imm(13, 0x01010101); $this.Imm(4, 16); $this.K.Loop(1, 4, 'byte_rows')
            for ([int]$r = 0; $r -le 3; $r++) { $this.K.Load('vload', (8 + $r), 3, (128 * $r)) }; $this.Mov(1, 12); $this.Mov(2, 5); $this.Imm(4, 4); $this.K.R3('vxor', 24, 24, 24); $this.K.Loop(0, 4, 'byte_blocks'); $this.K.Load('vload', 16, 2, 0); $this.K.R3('vrmpy-acc-uw-ub-ub', 24, 16, 13)
            for ([int]$i = 0; $i -le 7; $i++) { $this.K.Load('vload', 16, 1, 128 * $i); $this.K.R3('vand', 17, 16, 31); $this.K.R3('vlsr-uw', 18, 17, 10); $this.K.R3('vsub-w', 17, 17, 18); $this.K.R3('vxor', 16, 16, 17); $this.K.R3('vxor', 16, 16, 31); for ([int]$r = 0; $r -le 3; $r++) { $this.Get(11, 2, 32 * $r + 4 * $i); $this.K.R3('vrmpy-acc-uw-ub-ub', (8 + $r), 16, 11) } }; $this.Put(1, 1, 1024); $this.Put(2, 2, 2048); $this.K.Op('endloop0')
            # less 128 times the codes' sum, which the weights' 128 added: eight lanes a row
            $this.Put(1, 23, $this.StandAt); $this.K.Store('vstore', 24, 1, 0); for ([int]$r = 0; $r -le 3; $r++) { $this.Get(2, 1, 32 * $r); for ([int]$i = 1; $i -le 7; $i++) { $this.Get(6, 1, 32 * $r + 4 * $i); $this.Sum(2, 2, 6) }; $this.Left(2, 2, 7); $this.K.R2('vsplat', 16, 2); $this.K.R3('vsub-w', (8 + $r), (8 + $r), 16); $this.K.Store('vstore', (8 + $r), 3, (128 * $r)) }
            $this.Mov(3, 3, 512); $this.Mov(5, 5, 128); $this.K.Op('endloop1'); $this.K.Op('return'); $this.Close()
        $this.Open('byte_out', 'Group'); $this.Put(5, 23, $this.LongAt); $this.Get(1, 5, 28); $this.Put(2, 1, 2048 * $this.Groups); $this.Put(4, 1, 4096 * $this.Groups); $this.Put(3, 23, $this.LongAt + 128); $this.Imm(7, 4); $this.Imm(6, 16); $this.K.Loop(0, 6, 'byte_planes')
            for ([int]$r = 0; $r -le 3; $r++) { $this.K.Load('vload', $r, 3, (128 * $r)); $this.K.R3('vlsr-uw', $r, $r, 7) }; $this.K.R3('vshuffe-b', 4, 1, 0); $this.K.R3('vshuffo-b', 5, 1, 0); $this.K.R3('vshuffe-b', 6, 3, 2); $this.K.R3('vshuffo-b', 7, 3, 2)
            $this.K.R3('vshuffe-h', 8, 6, 4); $this.K.R3('vshuffe-h', 9, 7, 5); $this.K.R3('vshuffo-h', 10, 6, 4); $this.K.Store('vstore', 8, 1, 0); $this.K.Store('vstore', 9, 2, 0); $this.K.Store('vstore', 10, 4, 0); foreach ($p in [int[]]@(1, 2, 4)) { $this.Mov($p, $p, 128) }; $this.Mov(3, 3, 512); $this.K.Op('endloop0'); $this.K.Op('return'); $this.Close()
    }
    hidden [void] Kernels() {
        $this.Kernel('make', 'Group', [UnpackKernels]::Unpack('make')); $this.Kernel('row_through', 'Group', [HeadKernels]::RowThrough('row_through')); $this.Kernel('tile_codes', 'Group', [HeadKernels]::TileCodes('tile_codes')); $this.Kernel('tap_scales', 'Group', [TapKernels]::Scales('tap_scales'))
        # loops whose turns overlap stand in packets already
        if ($this.Direct) { $this.Kernel('row_tiles', 'Plain', [RowTiles]::Tile('row_tiles')) } else { $this.Kernel('tile_taps', 'Plain', [TapKernels]::Tile('tile_taps', $true, $true, 512)) }; $this.Kernel('tile_silu', 'Plain', [TapKernels]::Tile('tile_silu', $false, $true, 512)); $this.Kernel('tile_plain', 'Plain', [TapKernels]::Tile('tile_plain', $false, $false, 512))
    }
}
