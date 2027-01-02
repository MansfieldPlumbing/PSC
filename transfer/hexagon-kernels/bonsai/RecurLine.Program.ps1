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
    # the 16-bit codes' small table (ShortKernels::Table), whose first 256 bytes nobody reads, so it begins that much inside the coefficients before it; and where the mean size of the gains is, behind their top
    static [int] $Shorts = 505856; static [int] $ShortBytes = 2048; static [int] $Share = 8
    static [int] $Recur = 22528000
    static [int] Given() { return [TablesCall]::Recur + 31872 }
    # The recurrence's rooms stand where x does, and the matrix unit reads them. Each of its tiles starts on a 2,048-byte line and no read's 4,096-byte window passes a 4 MB page
    # of fast memory, so x starts on a 4,096-byte line, or on the next page where its 1,310,720 bytes a group would reach over one. Left where the map puts it, 256 bytes off,
    # the phone stopped on the first tile that stood over the 4 MB line (recurone, Jan 2). QEMU's stand-in takes any address.
    static [void] Align([hashtable] $m, [int] $groups) {
        [int] $page = 4194304; [int] $bytes = [Math]::Max($groups * [TablesCall]::XBytes, [RecurCall]::Rooms()); [int] $at = ([int] $m.X + 4095) -band -4096; [int] $end = $at + $bytes - 1
        if (($at -shr 22) -ne ($end -shr 22)) { $at = (($at -shr 22) + 1) * $page }
        $m.X = $at; $m.Work = $at + $bytes; $m.End = [int] $m.Work + 4 * [int] $m.WorkBytes
    }
    # The same for the blocks of finished rows, where the unit reads queries, keys and values: if they reach over a page, it ends where a block does. Before Align, which moves what stands behind them
    static [void] AlignBlocks([hashtable] $m, [int] $slots) {
        [int] $page = 4194304; [int] $long = [int] $m.SlotBytes; [int] $at = ([int] $m.Slots + 4095) -band -4096; if (($at -shr 22) -ne (($at + $slots * $long - 1) -shr 22)) { [int] $end = (($at -shr 22) + 1) * $page; $at = $end - $long * [int][Math]::Floor([double]($end - $at) / $long) }
        $m.Slots = $at; $m.X = $at + $slots * $long
    }
    # Fast memory for $groups of 64 rows, $places for sums, $bytes for tiles as bytes, $ring for pairs of 2-bit tiles and $slots for blocks of finished rows, all powers of two
    static [hashtable] Map([int] $groups, [int] $places, [int] $bytes, [int] $ring, [int] $slots) {
        [hashtable] $m = @{ Ring = 0; PlaceBytes = 6144 * $groups; RecordBytes = 768 + 8192 * $groups; SlotBytes = [TablesCall]::BlockBytes * $groups; WorkBytes = 61440 }; [int] $at = $ring * [TablesCall]::PairBytes
        $m.Bytes = $at; $at += $bytes * [TablesCall]::TileBytes; $m.Planes = $at; $at += $places * [int]$m.PlaceBytes; $m.Codes = $at; $at += $groups * [TablesCall]::CodeBytes; $m.Small = $at; $at += [TablesCall]::SmallBytes; $m.Shorts = $at; $at += [TablesCall]::ShortBytes; $m.Coefs = $at; $at += $places * [TablesCall]::Coefs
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
    # a hand's room. Matrices of 64 by 128 are 2 by 4 tiles, those of 128 by 64 are 4 by 2, triangles three tiles, the tables 4 by 4. From One to Reads everything stands twice, $Twin bytes apart: a hand makes the next value head ready while the
    # unit works on the last. The errors and deltas are only the unit's, so there is one place for them, behind the four rooms. And what the processor reads number by number stands in its cached memory (InRoom): C, Record, Sums, Roots
    # Keys, queries and values stay in the block, 4,096 bytes for each 64 rows to the next 32 columns and 2,048 to the next 32 rows, and what the keys and queries are times P stands the same way, so with 128 rows one fills the other's gaps
    static [int] $Turned = 0; static [int] $KK = 0x4000; static [int] $QK = 0x5800; static [int] $R = 0x7000; static [int] $Tables = 0x8800
    static [int] $One = 0x20800; static [int] $RQ = 0x21000; static [int] $Y = 0x22800; static [int] $Fade = 0x24000; static [int] $PK = 0x24800; static [int] $KR = 0x2C800; static [int] $Reads = 0x30800; static [int] $Twin = 0x14000
    static [int] $RoomBytes = 0x49000; static [int] $Shared = 0x400000; static [int] $E = 0x400000; static [int] $D = 0x404000; static [int] $SharedBytes = 0x8000; static [int] $Block = 0x600000
    static [int] PQ([int]$groups) { return [RecurCall]::PK + ($groups -gt 1 ? 4096 : 16384) }
    static [int] $Cached = 0x500000; static [int] $C = 0x500000; static [int] $Record = 0x502000; static [int] $Sums = 0x503000; static [int] $Roots = 0x503100; static [int] $Carries = 0x503E00
    static [int] Rooms() { return 4 * [RecurCall]::RoomBytes + [RecurCall]::SharedBytes }
    static [int] $Table = 32768; static [int] $Output = 11776; static [int] $CachedBytes = 131072
}

# The program: $Groups times 64 rows, $Places for sums, $Bytes for tiles as bytes, $Ring for pairs of 2-bit tiles, $Slots for blocks of finished rows. With Recurrence it goes on through the recurrence; without, the finished rows are what goes
# out. Stepped, for the simulator: the unit's thread runs the recurrence's jobs by the phone's own steps, and a routine that takes what those left in the registers stands in place of each of the unit's words.
class RecurLineProgram : LineProgram {
    [int]$Places; [int]$Bytes; [int]$Ring; [int]$Slots; [bool]$Recurrence; [bool]$Stepped; [hashtable]$Fast; [hashtable]$Counters; [hashtable]$Chain; [int]$Tiles_; [int]$Fours; [int]$Rooms; [int]$Share; [int]$Units; [long]$ValuesAt; [long]$HalfAt; [int[]]$Stands
    # What the processor itself reads number by number stands in ordinary memory, where it has a cache, and not in fast memory: -C, a head's own numbers, the rows' factors, and all keeps and rates. 16,384 bytes a hand, and then 65,536 for the last
    [long]$CachedAt
    # For a call that goes on with them in fast memory: as halves, 1,024 columns of 64 rows after another, two rows a vector, behind the hands' rooms. Left in ordinary memory for a copy to fetch, they would have to be written back first: copies read past the cache
    [bool]$Stays
    # For a layer behind another one in the same call. Held: x already stands at Fast.X; it goes out to where the input has it, past the cache, because out_proj needs it again and the recurrence's rooms take its place here
    [bool]$Held
    # InPlace: the kept rows and the 48 tables are read and written at one place behind what was given, as many pages of 4,096 bytes behind its first as the sixth of x's words says. What stands there is what stands behind x without
    # it: the kept rows' unit at byte 16, the rows from 128 on, the tables behind them. A head's tables are read once, by the hand that writes the new ones at its end, so one place is enough
    [bool]$InPlace
    # x to codes in 16 bits (ShortKernels::RowNorm), as the feed-forward half and the attention layers do it, in place of RowThrough's 32: fewer than half the steps. The weights' inputs then stand in Column's order (RecurrentRecord::TablesOf)
    [bool]$Brief = $true
    # Strips, for a call over 256 rows, as AttentionLineProgram's: r20 is the first of 128 rows in main memory, where x stands by strips of 64 columns with 256 rows each, 65,536 bytes, and its words are WordsAt behind r20. Only with InPlace
    [bool]$Strips; static [int] $WordsAt = 5242880; static [int] $StripsAt = 8192; [int]$WordsFrom
    # a measurement: what a hand spends in each part of a head (rc_head's Lap), in ticks, twelve words from 32 on behind each hand's in the record; word 0 is when it last looked
    [bool]$Laps
    RecurLineProgram([int]$Groups, [int]$Places, [int]$Bytes, [int]$Ring, [int]$Slots, [long]$VtcmBytes, [bool]$Recurrence, [bool]$Emulate, [bool]$Stall, [bool]$Late, [bool]$Stepped) : base($Emulate, $Stall, $Late, $false, $false) {
        $this.Groups = $Groups; $this.Places = $Places; $this.Bytes = $Bytes; $this.Ring = $Ring; $this.Slots = $Slots; $this.Recurrence = $Recurrence; $this.Stepped = $Stepped
        $this.Fast = [TablesCall]::Map($Groups, $Places, $Bytes, $Ring, $Slots); if ($Recurrence) { [TablesCall]::AlignBlocks($this.Fast, $Slots); [TablesCall]::Align($this.Fast, $Groups) }; if ([int]$this.Fast.End -gt $VtcmBytes) { throw "$Groups times 64 rows, $Places places, $Bytes tiles, $Ring pairs and $Slots blocks take $([int]$this.Fast.End) bytes of fast memory." }
        $this.Tiles_ = [TablesCall]::Tiles; $this.Fours = 4 * $Groups; $this.Rooms = [TablesCall]::Stacks(7); $this.Share = $this.Rooms + 16384; $this.Units = $this.Share + 4096; $this.StandAt = [TablesCall]::Stacks(6); $this.ValuesAt = [TablesCall]::Output()
        $this.LongAt = $this.ValuesAt + ($Recurrence ? 1572864 * $Groups + 1572864 : [TablesCall]::Blocks * [int]$this.Fast.SlotBytes); $this.HalfAt = $this.LongAt + 16384; $this.CachedAt = $this.LongAt + 32768
        $this.Words = @{ Ticks = 1024; Quit = 176; Layer = 180; Unit = 184; Started = 256; Tail = 260; Head = 264; Finish = 268; Ahead = 272; Wants = 392; KeptUnit = 396; AskAt = 424; Ends = 440; Stood = 444; Multiplied = 512; Given = 640; Threads = 768; About = 832; Hands = 1280; Mine = 1792; Fed = 1984; Why = 448; Input = 464; Short = 472; Rows = 476; Cleared = 704; Descriptors = 2048 }
        # counters that several threads raise, $Share bytes into the output: tickets for the first codes, tiles to make and to finish, blocks to use; pairs that are here; sets of 16 rows with codes; then for each place the tile that is there as bytes, and how
        # often its sums were taken; for each block its finished tiles; for each slot how often it was used; whether the rows' factors are there; for each 1,024 of out_proj's inputs the key heads that are finished (one or two such pieces have a part of a key head's three value heads); and what the unit needs for 16 tiles
        $this.Counters = @{ First = 0; Make = 128; Finish = 256; Use = 384; Arrived = 512; Coded = 640; Made = 768; Places = 896; Done = 1024; Used = 1152; Scaled = 1280; Faded = 1408; Ended = 1536; Asks = 1664; Pieces = 1792; Next = 3072 }
        $this.Chain = @{ Tiles = 2 * $Ring; Small = 2 * $Ring; X = 2 * $Ring + 1; Kept = 2 * $Ring + 4 * $Groups + 1; Dense = 2 * $Ring + 4 * $Groups + 2; Shorts = 2 * $Ring + 4 * $Groups + 8 }
        $this.Room = @{ Times = 0; Record = 384; General = 640; Digest = 1920; Limit = 2048; Stack = 2052; Base = 2056; Began = 2060; Look = 2068; Ahead = 2072 }; $this.Own = @{ Turned = 0; Codes = 20480 }
        $this.Numbers = @{ Gains = [TablesCall]::Numbers; Share = [TablesCall]::Numbers + [TablesCall]::Share; One = [TablesCall]::Numbers + 4; Taps = [TablesCall]::Numbers + 16; Unit = [TablesCall]::Numbers + 20 }
        # every place that the matrix unit touches; of a hand's room all tiles, and of each the 4,096 bytes that a read of half floats may reach over
        [int]$line = 2048; $this.Matrix('The tiles as bytes', [int]$this.Fast.Bytes, $line, $Bytes * 80, $line); $this.Matrix('The sums', [int]$this.Fast.Planes, $line, $Places * 3 * $Groups, $line); $this.Matrix('The codes', [int]$this.Fast.Codes, $line, $Groups * 160, $line)
        if ($Recurrence) { for ([int]$n = 0; $n -lt $Slots; $n++) { $this.Matrix("Block $n's queries, keys and values", [int]$this.Fast.Slots + $n * [int]$this.Fast.SlotBytes, $line, 80 * $Groups, 2 * $line) }; $this.Matrix("The recurrence's rooms", [int]$this.Fast.X, $line, [RecurCall]::Rooms() -shr 11, 2 * $line) }
    }
    [void] Build() {
        if ($this.Strips) { if (!$this.InPlace -or $this.Held -or !$this.Brief) { throw 'Strips go with InPlace and Brief, and not with Held.' }; $this.Own.Row = 40960; $this.WordsFrom = [RecurLineProgram]::WordsAt } else { $this.WordsFrom = $this.Groups * [TablesCall]::XBytes }
        $this.Thread(); $this.FeederThread(); $this.Hand(); $this.AddSendPart(); $this.AddSettlePart(); $this.AddClaimParts(); $this.Line(); $this.Unit(); $this.Feeder(); $this.AddDigestParts(); if ($this.Recurrence) { $this.HeadParts(); $this.Serve(); $this.HalfStandParts() }
        if ($this.Emulate) { $this.AddStandParts(); $this.LongStandIns() }; $this.Kernels()
    }
    [long] OutputBytes() { if ($this.Recurrence) { return $this.CachedAt + [RecurCall]::CachedBytes }; return $this.LongAt + ($this.Emulate ? 32768 : 0) }
    # a counter goes up by one, r1 is what it is then
    [void] Bump([int]$offset) { $this.Put(0, 26, $offset); $this.Call('bump') }
    # r{d} = the address of word r{n} of a counter's list
    [void] Word([int]$d, [int]$n, [int]$list) { $this.Left($d, $n, 2); $this.Put(15, 26, $list); $this.Sum($d, $d, 15) }
    # r1 above 0 if place r16 % $Places was emptied of the tile before r16 there. r2, r3, r14 and r15 are lost
    [void] Emptied([string]$no) { $this.And(2, 16, $this.Places - 1); $this.Word(2, 2, [int]$this.Counters.Places); $this.Get(2, 2, 0); $this.Right(3, 16, [int][Math]::Log2($this.Places)); $this.IfMore(3, 2, $no) }
    # one piece of a tile's inputs, $pairs of sets; then the three planes of its sums out, each with its output table
    [void] TileAdds([int]$count, [string]$name) { $this.K.Loop(0, $count, $name); for ([int]$b = 0; $b -le 7; $b++) { $this.With(10, 2048); $this.With(12, 1024); $this.K.Steps.Add(@{ Op = 'mxmpy-w4a8-cm'; s = 10; t = 11; u = 12; v = 13 }); $this.Multiplies += 1 }; $this.K.Op('endloop0') }
    [void] TileRead() { foreach ($table in [int[]]@(15, 8, 7)) { $this.With(9, $table -eq 7 ? 2048 : 2048 * $this.Groups); $this.K.Steps.Add(@{ Op = ($table -eq 7 ? 'mxmem-after-ub' : 'mxmem-after-retain-ub'); s = 9; t = 28 }); $this.K.Steps.Add(@{ Op = 'bias-mxmem2'; s = $table }) } }
    [void] Stay([long]$VtcmBytes) {
        $this.Stays = $true; [hashtable]$m = $this.Fast; $m.Heads = [int]$m.X + [RecurCall]::Rooms(); $m.Work = [Math]::Max([int]$m.Heads + $this.Groups * [RecurCall]::TableBytes / 2, [int]$m.X + $this.Groups * [TablesCall]::XBytes); $m.End = [int]$m.Work + 4 * [int]$m.WorkBytes
        if ([int]$m.End -gt $VtcmBytes) { throw "With the heads' numbers it takes $([int]$m.End) bytes of fast memory." }
    }
    hidden [void] Thread() {
        # ======== the first thread. r18 fast memory, r20 input, r21 what was given, r23 record, r26 the counters
        $this.Begins(); $this.K.Steps.Add(@{ Op = 'hwticks'; d = 0 }); $this.K.Store('store-d', 0, 23, 0); $this.Put(26, 23, $this.Share)
        $this.Imm(0, 0); $this.Keep(0, 23, 44); for ([int]$n = 0; $n -le 9; $n++) { $this.Keep(0, 23, [int]$this.Words.Ticks + 4 * $n) }; foreach ($name in [string[]]@('Quit', 'Started', 'Tail', 'Head', 'Finish', 'Multiplied', 'Given', 'Fed', 'Why', 'Cleared', 'Rows')) { $this.Keep(0, 23, [int]$this.Words[$name]) }; for ([int]$hand = 0; $hand -le 3; $hand++) { foreach ($o in [int[]]@(12, 16, 20, 24, 84, 88)) { $this.Keep(0, 23, [int]$this.Words.Hands + 128 * $hand + $o) }; if ($this.Laps) { for ([int]$o = 32; $o -lt 80; $o += 4) { $this.Keep(0, 23, [int]$this.Words.Hands + 128 * $hand + $o) } } }
        $this.Mov(1, 26); $this.Imm(2, 1024); $this.K.Loop(0, 2, 'wipe'); $this.Keep(0, 1, 0); $this.Mov(1, 1, 4); $this.K.Op('endloop0'); $this.Imm(0, 3); $this.Put(1, 26, [int]$this.Counters.Make); $this.Keep(0, 1, 0)
        $this.Put(1, 20, $this.WordsFrom); $this.Get(3, 1, 4); $this.Keep(3, 23, [int]$this.Words.Wants); $this.Get(3, 1, 8); $this.Keep(3, 23, [int]$this.Words.Layer); $this.Get(3, 1, 16); $this.Keep(3, 23, [int]$this.Words.KeptUnit); if ($this.Recurrence) { $this.Get(3, 1, 24); $this.IfMoreThan(3, 64 * $this.Groups - 1, 'all_count'); $this.Goto('some_count'); $this.Label('all_count'); $this.Imm(3, 0); $this.Label('some_count'); $this.Keep(3, 23, [int]$this.Words.Short) }; $this.Get(5, 1, 12); $this.IfMoreThan(5, 0, 'told'); $this.Imm(5, 4); $this.Label('told'); $this.Keep(5, 23, [int]$this.Words.Ahead)
        $this.Put(21, 21, 4096); $this.Get(5, 21, [TablesCall]::Numbers + 124); $this.IfIs(5, [TablesCall]::Magic, 'known'); $this.Imm(0, 3); $this.Keep(0, 23, 44); $this.K.Leave(); $this.Label('known')
        if ($this.InPlace) { [int]$x_ = $this.Groups * [TablesCall]::XBytes; $this.Put(1, 20, $this.WordsFrom); $this.Get(5, 1, 20); $this.Left(5, 5, 12); $this.Sum(5, 5, 21); $this.Get(3, 5, 16); $this.Keep(3, 23, [int]$this.Words.KeptUnit); $this.Put(5, 5, -$x_); $this.Keep(5, 23, [int]$this.Words.Input) }
        elseif ($this.Recurrence) { $this.Keep(20, 23, [int]$this.Words.Input) }
        if ($this.Emulate) { $this.Imm(0, 0x50F00); $this.Put(1, 23, [TablesCall]::Stacks(5)); for ([int]$r = 2; $r -le 5; $r++) { $this.Imm($r, 0) }; $this.Imm(6, 220); $this.System(1); $this.Mov(1, 0); $this.IfMoreThan(1, 0, 'engine_made'); $this.Goto('engine'); $this.Label('engine_made') }
        if (!$this.Early) { $this.Lock($false) }
        for ([int]$w = 0; $w -le 4; $w++) {
            $top = $w -eq 4 ? 6 : $w + 1; $begin = $w -eq 4 ? 'feeder_' : 'hand'; $this.Put(7, 23, [int]$this.Words.Mine + 32 * $w); $this.Keep(18, 7, 0); $this.Keep(21, 7, 4); $this.Keep(23, 7, 8); if ($w -eq 4) { $this.Keep(20, 7, 12) } else { $this.Imm(1, $w); $this.Keep(1, 7, 12) }
            if ($this.Emulate) { $this.Imm(0, 0x50F00); $this.Put(1, 23, [TablesCall]::Stacks($top)); for ([int]$r = 2; $r -le 5; $r++) { $this.Imm($r, 0) }; $this.Imm(6, 220); $this.Tell(); $this.System(1); $this.Mov(1, 0); $this.IfMoreThan(1, 0, "made$w"); $this.Put(0, 23, [int]$this.Words.Mine + 32 * $w); $this.Goto($begin); $this.Label("made$w") }
            else {
                $this.Put(1, 23, [int]$this.Words.About + 32 * $w); $this.Imm(5, 0); foreach ($o in [int[]]@(0, 4, 8, 12)) { $this.Keep(5, 1, $o) }; $this.Imm(5, 0x007F0000L); $this.Keep(5, 1, 16); $this.Imm(5, 0xFFFEFF00L); $this.Keep(5, 1, 20); $this.Imm(5, 8192); $this.Keep(5, 1, 24); $this.Put(5, 23, ([TablesCall]::Stacks($top)) - 8192); $this.Keep(5, 1, 28); $this.Tell()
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
        $this.Label('feeder_'); $this.K.Steps.Add(@{ Op = 'allocframe'; Bytes = 16 }); $this.Mov(16, 0); $this.Get(18, 16, 0); $this.Get(21, 16, 4); $this.Get(23, 16, 8); $this.Get(20, 16, 12); $this.Put(26, 23, $this.Share)
        if ($this.Brief) { $this.Put(10, 21, [TablesCall]::Shorts); $this.Put(11, 18, [int]$this.Fast.Shorts); $this.Send([int]$this.Chain.Shorts, [TablesCall]::ShortBytes) }
        $this.Mov(10, 21); $this.Put(11, 18, [int]$this.Fast.Small); $this.Send([int]$this.Chain.Small, [TablesCall]::SmallBytes)
        if ($this.Strips) { $this.SendStrips('x_comes', [int]$this.Fast.X, [RecurLineProgram]::StripsAt, $false) }
        # x 16 rows at a time, so that the hands begin with the first while the others are on their way
        if (!$this.Held -and !$this.Strips) { [int]$some = [TablesCall]::XBytes / 4; for ([int]$q = 0; $q -lt $this.Fours; $q++) { $this.Put(10, 20, $q * $some); $this.Put(11, 18, [int]$this.Fast.X + $q * $some); $this.Send([int]$this.Chain.X + $q, $some) } }
         if ($this.InPlace) { $this.Get(10, 23, [int]$this.Words.Input); $this.Put(10, 10, $this.Groups * [TablesCall]::XBytes + 128) } else { $this.Put(10, 20, $this.Groups * [TablesCall]::XBytes + 128) }; $this.Put(11, 18, [int]$this.Fast.Kept); $this.Send([int]$this.Chain.Kept, [TablesCall]::KeptBytes)
        # copies go one after the other, so x is out before fade's and rate's weights are here, and no room is used before those two
        if ($this.Held) { for ([int]$g = 0; $g -le $this.Groups - 1; $g++) { $this.Put(10, 18, [int]$this.Fast.X + $g * [TablesCall]::XBytes); $this.Put(11, 20, $g * [TablesCall]::XBytes); $this.Send([int]$this.Chain.X + $g, [TablesCall]::XBytes) } }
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
        $this.Label('leave'); if ($this.Recurrence -and !$this.Emulate) { $this.K.Steps.Add(@{ Op = 'dmwait'; d = 0 }) }; $this.Put(1, 19, [int]$this.Room.Limit); $this.Get(29, 1, 4); $this.Lock($false); $this.Tell(); $this.Imm(1, 1); $this.Keep(1, 22, 12)
        if ($this.Emulate) { $this.Imm(0, 0); $this.Imm(6, 93); $this.System(1) } else { $this.Imm(0, 0); $this.Import('qurt_thread_exit') }
    }
    hidden [void] Line() {
        # x to the norm's codes, 16 rows at a time; the hand that makes the last ones also makes the rows' factors for the three kinds of tiles
        $this.Open('line_start', 'Group'); $this.K.Enter(); $this.Label('starting'); $this.Bump([int]$this.Counters.First); $this.Mov(25, 1, -1); $this.IfMoreThan(25, $this.Fours - 1, 'started'); [string]$rows_ = $this.Look(); $this.Get(2, 23, [int]$this.Words.Rows); $this.IfMore(2, 25, $rows_); $this.Or('started'); $this.Right(24, 25, 2); $this.And(20, 25, 3)
            $this.Imm(2, [BitConverter]::SingleToInt32Bits([float][Math]::Pow(2, -20))); $this.Put(4, 19, [int]$this.Room.General); for ([int]$i = 0; $i -le 15; $i++) { $this.Keep(2, 4, 4 * $i) }
            $this.Times(14, 25, $this.Strips ? 4096 : 327680); $this.Put(0, 18, [int]$this.Fast.X); $this.Sum(0, 0, 14); $this.Put(1, 18, [int]$this.Fast.Small + [TablesCall]::Gains); $this.Times(14, 24, [TablesCall]::CodeBytes); $this.Put(2, 18, [int]$this.Fast.Codes); $this.Sum(2, 2, 14); $this.Left(14, 20, 9); $this.Sum(2, 2, 14); $this.Put(3, 23, $this.Units); $this.Left(14, 25, 6); $this.Sum(3, 3, 14); $this.Number(5, 'Gains'); if ($this.Brief) { $this.Number(6, 'Share') }; $this.Call($this.Strips ? 'codes_strips' : 'codes_5120')
            $this.Tell(); $this.Bump([int]$this.Counters.Coded); $this.IfMoreThan(1, $this.Fours - 1, 'factors'); $this.Goto('starting')
            $this.Label('factors'); $this.Imm(16, 0); $this.Put(17, 18, [int]$this.Fast.Records)
            $this.Label('kind'); $this.Put(1, 18, [int]$this.Fast.Small + [TablesCall]::Silu); for ([int]$q = 0; $q -le 2; $q++) { $this.K.Load('vload', $q, 1, 128 * $q); $this.K.Store('vstore', $q, 17, 128 * $q) }
            $this.Left(2, 16, 2); $this.Put(15, 21, [int]$this.Numbers.One); $this.Sum(15, 15, 2); $this.Get(1, 15, 0); $this.Get(4, 15, [int]$this.Numbers.Unit - [int]$this.Numbers.One); $this.Imm(3, 0); $this.Get(6, 23, [int]$this.Words.KeptUnit); $this.IfMoreThan(16, 0, 'no_taps'); $this.Number(3, 'Taps'); $this.Label('no_taps'); if ($this.Recurrence) { $this.IfMoreThan(16, 1, 'plain_kind'); $this.Imm(4, -26); $this.Label('plain_kind') }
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
            # straight to the unit's tiles of half floats: 32 columns' rows one behind the other, and values at 256 times their size. The filter's weights, which every tile has anew, make room for themselves
            if ($this.Recurrence) { $this.And(7, 25, 3); $this.Times(7, 7, 4096 * $this.Groups - 128); $this.Sum(3, 3, 7); $this.Mov(8, 1, 256); $this.Imm(7, -26); $this.IfMoreThan(27, 1, 'at_256'); $this.Goto('to_tiles'); $this.Label('at_256'); $this.Imm(7, -18); $this.Label('to_tiles')
                # a block that ends early: what the next one's filter needs is not its last three rows
                $this.Get(9, 23, [int]$this.Words.Short); $this.IfMoreThan(9, 0, 'ends_early'); $this.Call('row_tiles'); $this.Goto('tile_done'); $this.Label('ends_early'); $this.Keep(8, 19, [int]$this.Room.General); $this.Keep(4, 19, [int]$this.Room.General + 4); $this.Mov(8, 9); $this.Near(9, [int]$this.Own.Turned); $this.Call('row_three')
                $this.Get(8, 19, [int]$this.Room.General); $this.Call('row_tiles'); $this.Get(1, 19, [int]$this.Room.General + 4); $this.Near(0, [int]$this.Own.Turned); for ([int]$q = 0; $q -lt 3; $q++) { $this.K.Load('vload', $q, 0, 128 * $q); $this.K.Store('vstore', $q, 1, 128 * $q) } } else { $this.Call('tile_taps') }; $this.Goto('tile_done')
            $this.Label('of_a_gate'); $this.Put(2, 2, [int]$this.Fast.RecordBytes); if ($this.Recurrence) { $this.And(7, 25, 3); $this.Times(7, 7, 4096 * $this.Groups - 128); $this.Sum(3, 3, 7); $this.Imm(7, -26); $this.Call('tile_gate') } else { $this.Call('tile_silu') }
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
            if ($this.InPlace) { $this.Get(1, 23, [int]$this.Words.Input); $this.Put(1, 1, $this.Groups * [TablesCall]::XBytes); $this.Get(3, 23, [int]$this.Words.Unit); $this.Keep(3, 1, 16); $this.Mov(1, 1, 128) } else { $this.Put(1, 23, 8192) }; $this.Mov(2, 24); $this.Imm(3, [TablesCall]::KeptBytes / 128); $this.K.Loop(0, 3, 'kept_row'); $this.K.Load('vload', 0, 2, 0); $this.K.Store('vstore', 0, 1, 0); $this.Mov(1, 1, 128); $this.Mov(2, 2, 128); $this.K.Op('endloop0')
            # the next call's copy reads past the cache
            if ($this.InPlace -and !$this.Emulate) { $this.Put(1, 1, -[TablesCall]::KeptBytes); $this.Imm(3, [TablesCall]::KeptBytes / 64); $this.K.Loop(0, 3, 'kept_clean'); $this.K.Steps.Add(@{ Op = 'dccleana'; s = 1 }); $this.Mov(1, 1, 64); $this.K.Op('endloop0'); $this.K.Op('syncht') }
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
            $this.Label('tend'); $this.Sum(25, 24, 19); $this.Sum(25, 25, 17); $this.Call('pump'); $this.IfMoreThan(22, $this.Fours + 1, 'clear'); $this.IfMoreThan(22, $this.Fours, 'dense'); $this.IfMoreThan(22, 0, 'x_rows')
            $this.Put(1, 23, [int]$this.Words.Descriptors + 64 * [int]$this.Chain.Small); $this.Done(2, 1); $this.IfMoreThan(2, 0, 'give'); $this.Goto('clear'); $this.Label('give'); $this.Tell(); $this.Imm(1, 1); $this.Keep(1, 23, [int]$this.Words.Given); $this.Imm(22, 1); if ($this.Held) { $this.Imm(22, $this.Fours + 1); $this.Imm(1, $this.Fours); $this.Keep(1, 23, [int]$this.Words.Rows); $this.Goto('clear') }
            if ($this.Strips) { $this.Label('x_rows'); $this.Put(1, 23, [RecurLineProgram]::StripsAt + 128 * 79); $this.Done(2, 1); $this.IfMoreThan(2, 0, 'x_rows_here'); $this.Goto('clear'); $this.Label('x_rows_here'); $this.Tell(); $this.Imm(22, $this.Fours + 1); $this.Imm(1, $this.Fours); $this.Keep(1, 23, [int]$this.Words.Rows); $this.Goto('clear') }
            else { $this.Label('x_rows'); $this.Put(1, 23, [int]$this.Words.Descriptors + 64 * ([int]$this.Chain.X - 1)); $this.Left(2, 22, 6); $this.Sum(1, 1, 2); $this.Done(2, 1); $this.IfMoreThan(2, 0, 'x_rows_here'); $this.Goto('clear'); $this.Label('x_rows_here'); $this.Tell(); $this.Keep(22, 23, [int]$this.Words.Rows); $this.Mov(22, 22, 1); $this.IfMoreThan(22, $this.Fours, 'clear'); $this.Goto('x_rows') }
            $this.Label('dense'); $this.Put(1, 23, [int]$this.Words.Descriptors + 64 * ([int]$this.Chain.Dense + 5)); $this.Done(2, 1); $this.IfMoreThan(2, 0, 'dense_here'); $this.Goto('clear'); $this.Label('dense_here'); $this.Tell(); $this.Put(1, 26, [int]$this.Counters.Made); for ([int]$t = 1; $t -le 3; $t++) { $this.Imm(2, $t); $this.Keep(2, 1, 4 * $t - 4) }; $this.Imm(22, $this.Fours + 2)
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
        if ($this.Brief) { if ($this.Strips) { $this.AddStripCodes([int]$this.Fast.Shorts) } else { $this.AddCodesParts([int]$this.Fast.Shorts, $false) }; return }
        # The row kernel's scratch is cached memory, where the heads' own will be: it takes numbers out of vectors there
        # 16 rows of x to the matrix unit's codes, as in ../bonsai-feed/Line.Program.ps1. r0 the first of them, int32   r1 gains   r2 where its rows stand in the first tile   r3 steps   r4 what 1 is worth in each row   r5 the gains' top
        $this.Open('codes_5120', 'Plain'); $this.K.Enter(); $this.Mov(24, 0); $this.Mov(25, 1); $this.Mov(26, 2); $this.Mov(27, 3); $this.Mov(17, 4); $this.Put(2, 19, [int]$this.Room.Times); $this.Imm(1, 80); $this.Keep(1, 2, 0); $this.K.Float(1, 1e-6); $this.Keep(1, 2, 8); $this.K.Float(1, 1 / 5120); $this.Keep(1, 2, 12); $this.Keep(5, 2, 16); $this.Imm(1, 1); $this.Keep(1, 2, 20)
            $this.Put(3, 19, [int]$this.Room.Record); $this.Imm(1, 40); $this.Keep(1, 3, 0); $this.Mov(1, 2, 24); $this.Keep(1, 3, 4); $this.Imm(16, 0)
            $this.Label('row'); $this.Get(1, 17, 0); $this.Put(2, 19, [int]$this.Room.Times); $this.Keep(1, 2, 4); $this.Put(5, 19, [int]$this.Room.Record); $this.Keep(27, 5, 8); $this.Mov(0, 24); $this.Mov(1, 25); if ($this.Recurrence) { $this.K.R3('sub', 3, 22, 23); $this.Mov(3, 3, -[int]$this.Words.Hands); $this.Times(3, 3, 160); $this.Put(14, 23, $this.CachedAt); $this.Sum(3, 3, 14) } else { $this.Near(3, [int]$this.Own.Turned) }; $this.Imm(4, 3); $this.K.R3('and', 4, 16, 4); $this.Times(4, 4, 5120); $this.Near(6, [int]$this.Own.Codes); $this.Sum(4, 4, 6); $this.Call('row_through')
            $this.Imm(1, 3); $this.K.R3('and', 1, 16, 1); $this.IfIs(1, 3, 'row_tile'); $this.Goto('row_on'); $this.Label('row_tile'); $this.Near(0, [int]$this.Own.Codes); $this.Mov(1, 26); $this.Imm(2, 40); $this.Imm(3, 5120); $this.Call('tile_codes'); $this.Mov(26, 26, 128)
            $this.Label('row_on'); $this.Put(24, 24, 20480); $this.Mov(17, 17, 4); $this.Mov(27, 27, 4); $this.Mov(16, 16, 1); $this.IfMoreThan(16, 15, 'rows_done'); $this.Goto('row'); $this.Label('rows_done'); $this.K.Leave(); $this.Close()
    }
    # r{d} = this hand's or hand r{of}'s room
    [void] HandRoom([int]$d, [int]$of) { $this.Times($d, $of, [RecurCall]::RoomBytes); $this.Put(15, 18, [int]$this.Fast.X); $this.Sum($d, $d, 15) }
    [void] Sizes() { $this.Sizes(8192) }
    [void] Sizes([int]$down) { $this.Imm(4, 2048); $this.Imm(5, $down) }
    # r{d} = where this head's 64 rows of the block's eighth stand; r17 the block's rows, r25 the 64 rows
    [void] BlockRows([int]$d, [int]$eighth) { $this.Left($d, 25, 15); $this.Sum($d, $d, 17); $this.Put($d, $d, 32768 * $this.Groups * $eighth) }
    # r{d} = which of 48 the value head is: r27 the key head, r16 which of its three
    # the same for the tiles that stand in the block, and in r4 and r5 how far apart they are
    [void] BlockTiles([int]$d, [int]$eighth) { $this.Left($d, 25, 12); $this.Sum($d, $d, 17); $this.Put($d, $d, 32768 * $this.Groups * $eighth); $this.Imm(4, 4096 * $this.Groups); $this.Imm(5, 2048) }
    [void] WhichHead([int]$d) { $this.Times($d, 27, 3); $this.Sum($d, $d, 16) }
    # r{d} = where a part of the hand's room stands; r22 the hand's ordinary memory, if it has any
    [void] Lap([int]$n) {
        if (!$this.Laps) { return }; $this.Clock(); $this.Left(13, 20, 7); $this.Put(14, 23, [int]$this.Words.Hands + 32); $this.Sum(14, 14, 13); $this.Get(13, 14, 0); $this.Keep(12, 14, 0); $this.K.R3('sub', 12, 12, 13); $this.Get(13, 14, 4 * $n); $this.Sum(12, 12, 13); $this.Keep(12, 14, 4 * $n)
    }
    # The 48 tables come and go by the engine, which every thread has one of, while the hand works on the head's keys and queries. The room still has the tables of the head that used it last, $Slots before this one: first those go out, then this
    # head's come in, and the last user of a room takes its own out. So no hand waits for another's copy, and none comes back to the room before they are out. Descriptors stand in the hand's ordinary memory, those of one head and of the next
    # by turns. $what: 0 the last user's out, 1 this head's in, 2 this head's out. For the simulator the hand copies
    [void] Carry([int]$what) {
        [int]$long = 3 * [RecurCall]::Table; $this.Times(1, 27, $long); if (!$what) { $this.Put(1, 1, -$this.Slots * $long) }
        if ($what -eq 1 -or $this.InPlace) { $this.Get(2, 23, [int]$this.Words.Input); $this.Put(2, 2, $this.Groups * [TablesCall]::XBytes + 128 + [TablesCall]::KeptBytes) } else { $this.Put(2, 23, $this.ValuesAt + 6 * $this.Groups * [RecurCall]::HeadBytes) }; $this.Sum(1, 1, 2); $this.Put(0, 24, [RecurCall]::Tables)
        if ($what -ne 1) { $this.Mov(2, 0); $this.Mov(0, 1); $this.Mov(1, 2) }
        if ($this.Emulate) { $this.Imm(2, $long / 128); $this.Call('rc_copy'); return }
        $this.Put(5, 22, [RecurCall]::Carries - [RecurCall]::Cached - 64); $this.Get(7, 5, 0); $this.K.R3('sub', 4, 7, 23); $this.Mov(4, 4, -[int]$this.Words.Hands); $this.Left(4, 4, 7); $this.Put(5, 23, $this.CachedAt + [RecurCall]::Carries - [RecurCall]::Cached + 64 * $what); $this.Sum(4, 4, 5)
        $this.Get(5, 7, 84); $this.And(5, 5, 1); $this.Left(5, 5, 8); $this.Sum(4, 4, 5); $this.Imm(3, $long); $this.Call('rc_send')
    }
    # a value head's part of its own numbers: keeps and rates, R, its rows, and what the keys and queries are times P and R
    [void] Ready([int]$head) {
        [int]$twin = [RecurCall]::Twin * ($head -band 1); $this.Imm(16, $head)
        $this.WhichHead(0); $this.Left(0, 0, 2); $this.Left(1, 25, 15); $this.Sum(0, 0, 1); $this.Put(1, 23, $this.CachedAt + 65536 + 128); $this.Sum(0, 0, 1); $this.Put(1, 0, 192); $this.InRoom(2, [RecurCall]::Record); $this.Call('rc_record')
        $this.InRoom(0, [RecurCall]::Record); $this.Put(1, 24, [RecurCall]::R); $this.Put(2, 21, [TablesCall]::Recur); $this.Call('rc_chain'); $this.Lap(5)
        foreach ($one in [int[][]]@([int[]]@(1, [RecurCall]::PK, 768), [int[]]@(0, [RecurCall]::PQ($this.Groups), 896))) { $this.BlockTiles(0, $one[0]); $this.Put(1, 24, $one[1] + $twin); $this.InRoom(2, [RecurCall]::Record + $one[2]); $this.Call('rc_scale') }; $this.Lap(7)
        $this.Put(0, 24, [RecurCall]::Turned); $this.Put(1, 24, [RecurCall]::KR + $twin); $this.Put(2, 24, [RecurCall]::R); $this.Sizes(4096); $this.Call('rc_last')
        $this.InRoom(2, [RecurCall]::Record + 896 + 124); $this.Get(1, 2, 0); $this.Right(1, 1, 16); $this.Times(1, 1, 65537); $this.Put(0, 24, [RecurCall]::Fade + $twin); $this.Put(2, 21, [TablesCall]::Recur); $this.Call('rc_diagonal'); $this.Lap(8)
    }
    # and what also takes the unit's products of keys and queries
    [void] Solved([int]$head) {
        [int]$twin = [RecurCall]::Twin * ($head -band 1); $this.Put(0, 24, [RecurCall]::KK); $this.Put(1, 24, [RecurCall]::QK); $this.Put(2, 24, [RecurCall]::R); $this.Put(3, 24, [RecurCall]::RQ + $twin); $this.InRoom(4, [RecurCall]::C); $this.InRoom(5, [RecurCall]::Record + 1152); $this.Put(6, 24, [RecurCall]::Y + $twin + 2048); $this.Call('rc_mix'); $this.Lap(5)
        $this.InRoom(0, [RecurCall]::C); $this.Put(1, 24, [RecurCall]::Y + $twin); $this.Put(2, 21, [TablesCall]::Recur); $this.Call('rc_solve'); $this.Put(0, 24, [RecurCall]::Y + $twin); $this.Mov(1, 0); $this.InRoom(2, [RecurCall]::Record + 1024); $this.Call('rc_weigh'); $this.Lap(6)
    }
    # a value head's reads to where the next matrix wants them: 1,024 columns of all rows after another
    [void] Finished([int]$head) {
        [int]$reads = [RecurCall]::Reads + [RecurCall]::Twin * ($head -band 1); $this.Imm(16, $head)
        $this.Put(0, 24, $reads); $this.InRoom(1, [RecurCall]::Sums); $this.Sizes(); $this.Call('rc_squares'); $this.InRoom(0, [RecurCall]::Sums); $this.InRoom(1, [RecurCall]::Roots); $this.K.Float(2, 1.0 / 128); $this.K.Float(3, 65536 * 1.28e-4); $this.K.Float(4, 1); $this.Call('rc_roots')
        if ($this.Stays) { $this.WhichHead(8); $this.Right(9, 8, 3); $this.Times(9, 9, $this.Groups); $this.Sum(9, 9, 25); $this.Left(9, 9, 17); $this.And(2, 8, 7); $this.Left(2, 2, 9); $this.Sum(2, 2, 9); $this.Put(9, 18, [int]$this.Fast.Heads); $this.Sum(2, 2, 9) }
        else { $this.WhichHead(8); $this.Right(9, 8, 3); $this.Times(9, 9, $this.Groups); $this.Sum(9, 9, 25); $this.Times(9, 9, [RecurCall]::HeadBytes); $this.And(2, 8, 7); $this.Left(2, 2, 9); $this.Sum(2, 2, 9); $this.Put(9, 23, $this.ValuesAt); $this.Sum(2, 2, 9) }
        $this.Left(7, 8, 9); $this.Sum(7, 7, 21); $this.Put(7, 7, [TablesCall]::Recur + [RecurCall]::Gains); $this.BlockTiles(1, 5); $this.Times(8, 16, 32768 * $this.Groups); $this.Sum(1, 1, 8); $this.Put(0, 24, $reads); $this.Imm(3, 4096); $this.Sizes(); $this.Imm(8, 4096 * $this.Groups); $this.K.Float(9, 8192); $this.InRoom(6, [RecurCall]::Roots); $this.Call($this.Stays ? 'rc_stay' : 'rc_finish'); $this.Lap(10)
    }
    [void] InRoom([int]$d, [int]$what) {
        if ($what -ge [RecurCall]::Cached) { $this.Put($d, 22, $what - [RecurCall]::Cached) } else { $this.Put($d, 24, $what) }
    }
    # a hand asks the unit for its key head's products ($job 1), or for those of value head $job - 2; and waits until they are there
    [void] AskAt([int]$d) { $this.Left(2, 20, 1); $this.Put($d, 26, [int]$this.Counters.Asks); $this.Sum($d, $d, 2) }
    [void] Ask([int]$job) { $this.Tell(); $this.Left(1, 25, 8); $this.Mov(1, 1, $job); $this.AskAt(3); $this.K.Store('store-h', 1, 3, 0) }
    [void] Await() { [string]$to = $this.Look(); $this.AskAt(3); $this.K.Load('load-ub', 2, 3, 0); $this.IfIs(2, 0, $to); $this.Or('rc_out') }
    # goes to $to if a hand has asked for something. r0 to r2 are lost
    [void] Asked([string]$to) { $this.K.Load('load-d', 0, 26, [int]$this.Counters.Asks); $this.K.R3('or', 2, 0, 1); $this.IfMoreThan(2, 0, $to) }
    hidden [void] HeadParts() {
        # r0 = to, r1 = from, r2 = vectors, a multiple of 4
        $this.Open('rc_copy', 'Group'); $this.Right(2, 2, 2); $this.K.Loop(0, 2, 'rc_four'); for ([int]$q = 0; $q -le 3; $q++) { $this.K.Load('vload', $q, 1, 128 * $q) }; for ([int]$q = 0; $q -le 3; $q++) { $this.K.Store('vstore', $q, 0, 128 * $q) }; $this.Put(0, 0, 512); $this.Put(1, 1, 512); $this.K.Op('endloop0'); $this.K.Op('return'); $this.Close()
        # r4 = a descriptor, r1 = from, r0 = to, r3 = bytes, r7 = the hand's words, whose 88 is the last descriptor it has sent. Past the cache on both ends, and not before the copy ahead of it is done, because that one reads the room that this one fills
        if (!$this.Emulate) {
            $this.Open('rc_send', 'Plain'); $this.Imm(5, 0); $this.Keep(5, 4, 0); $this.Imm(5, 0x70000000L); $this.K.R3('or', 3, 3, 5); $this.Keep(3, 4, 4); $this.Keep(1, 4, 8); $this.Keep(0, 4, 12); $this.K.Steps.Add(@{ Op = 'dccleana'; s = 4 }); $this.K.Op('syncht'); $this.K.Steps.Add(@{ Op = 'release-at'; s = 4 })
            $this.Get(5, 7, 88); $this.Keep(4, 7, 88); $this.IfIs(5, 0, 'rc_begin'); $this.K.Steps.Add(@{ Op = 'dmlink'; s = 5; t = 4 }); $this.K.Steps.Add(@{ Op = 'dmpoll'; d = 0 }); $this.K.Op('return'); $this.Label('rc_begin'); $this.K.Steps.Add(@{ Op = 'dmstart'; s = 4 }); $this.K.Op('return'); $this.Close()
        }
        # fade's and rate's rows to keeps and rates. r0 = the first block's rows
        $this.Open('rc_first', 'Group'); $this.K.Steps.Add(@{ Op = 'allocframe'; Bytes = 8 }); $this.Put(0, 0, 7 * 32768 * $this.Groups); $this.Put(1, 23, $this.CachedAt + 65536); $this.Put(2, 21, [TablesCall]::Recur); $this.Put(3, 2, [RecurCall]::Layer); $this.Imm(5, 64 * $this.Groups); $this.Call('rc_fades')
            # rows behind the last that counts keep everything and write nothing: keeps of 1, rates of 0
            $this.Get(3, 23, [int]$this.Words.Short); $this.IfMoreThan(3, 0, 'rc_early'); $this.Goto('rc_whole'); $this.Label('rc_early'); $this.Put(1, 23, $this.CachedAt + 65536 + 128); $this.Left(2, 3, 9); $this.Sum(1, 1, 2); $this.K.Float(4, 1); $this.Imm(5, 0); $this.Label('rc_still'); $this.Imm(2, 48); $this.K.Loop(0, 2, 'rc_forty'); $this.Keep(4, 1, 0); $this.Keep(5, 1, 192); $this.Mov(1, 1, 4); $this.K.Op('endloop0')
            $this.Put(1, 1, 512 - 192); $this.Mov(3, 3, 1); $this.Imm(2, 64 * $this.Groups); $this.IfMore(2, 3, 'rc_still'); $this.Label('rc_whole')
            $this.Tell(); $this.Imm(1, 1); $this.Put(2, 26, [int]$this.Counters.Faded); $this.Keep(1, 2, 0); $this.K.Op('dealloc-return'); $this.Close()
        # a key head and its three value heads, all rows. r0 = the block less 1, r1 = its rows. r16 value head, r17 rows, r24 room, r25 64 rows, r27 key head
        $this.Open('rc_head', 'Group'); $this.K.Enter(); $this.Mov(27, 0); $this.Mov(17, 1); $this.HandRoom(24, 20)
            $this.Mov(7, 22); $this.Left(22, 20, 14); $this.Put(1, 23, $this.CachedAt); $this.Sum(22, 22, 1); if (!$this.Emulate) { $this.Put(5, 22, [RecurCall]::Carries - [RecurCall]::Cached - 64); $this.Keep(7, 5, 0); $this.Get(5, 7, 84); $this.Mov(5, 5, 1); $this.Keep(5, 7, 84) }; $this.Lap(11); if ($this.Laps) { $this.Keep(13, 14, 44) } # the time before a head counts for nothing
            foreach ($twin in [int[]]@(0, 1)) { $this.Put(0, 24, [RecurCall]::One + [RecurCall]::Twin * $twin); $this.Imm(1, 0x3C003C00); $this.Put(2, 21, [TablesCall]::Recur); $this.Call('rc_diagonal') }
            $this.IfMoreThan(27, $this.Slots - 1, 'rc_used'); $this.Goto('rc_new'); $this.Label('rc_used'); $this.Carry(0); $this.Label('rc_new'); $this.Carry(1)
            $this.Imm(25, 0); $this.Label('rc_rows')
            foreach ($eighth in [int[]]@(0, 1)) {
                $this.BlockTiles(0, $eighth); $this.InRoom(1, [RecurCall]::Sums); $this.Call('rc_squares'); $this.InRoom(0, [RecurCall]::Sums); $this.InRoom(1, [RecurCall]::Roots); $this.K.Float(2, 1); $this.K.Float(3, 1e-6); $this.K.Float(4, 1); $this.Call('rc_roots')
                $this.BlockTiles(0, $eighth); $this.Mov(1, 0); $this.InRoom(2, [RecurCall]::Roots); $this.Call('rc_scale')
            }
            $this.Lap(2); $this.BlockTiles(0, 1); $this.Put(1, 24, [RecurCall]::Turned); $this.Imm(6, 2048); $this.Imm(7, 4096); $this.Call('rc_turn'); $this.Lap(3); $this.Ask(1)
            # the unit has one thing of this hand's at a time. What a value head needs is made ready while the unit works on what was asked before
            $this.Ready(0); $this.Await(); $this.Lap(4); $this.Solved(0)
            # the tables must be here now; with the second 64 rows they are
            if (!$this.Emulate) { $this.IfMoreThan(25, 0, 'rc_carried'); $this.K.Steps.Add(@{ Op = 'dmwait'; d = 0 }); $this.Label('rc_carried'); $this.Lap(1) }; $this.Ask(2)
            foreach ($next in [int[]]@(1, 2)) { $this.Ready($next); $this.Solved($next); $this.Await(); $this.Lap(9); $this.Ask(2 + $next); $this.Finished($next - 1) }
            $this.Await(); $this.Lap(9); $this.Finished(2)
            $this.Mov(25, 25, 1); $this.IfMoreThan(25, $this.Groups - 1, 'rc_all'); $this.Goto('rc_rows'); $this.Label('rc_all')
            $this.IfMoreThan(27, [TablesCall]::Blocks - 2 - $this.Slots, 'rc_last_user'); $this.Goto('rc_gone'); $this.Label('rc_last_user'); $this.Tell(); $this.Carry(2); $this.Label('rc_gone'); $this.Lap(1); $this.Tell()
            if ($this.Stays) { $this.Times(3, 27, 3); $this.Right(2, 3, 3); $this.Mov(3, 3, 2); $this.Right(25, 3, 3); $this.Mov(16, 2); $this.Left(0, 16, 7); $this.Put(1, 26, [int]$this.Counters.Pieces); $this.Sum(0, 0, 1); $this.Call('bump'); $this.IfMore(25, 16, 'rc_two'); $this.Goto('rc_one'); $this.Label('rc_two'); $this.Left(0, 25, 7); $this.Put(1, 26, [int]$this.Counters.Pieces); $this.Sum(0, 0, 1); $this.Call('bump'); $this.Label('rc_one') }
            $this.Bump([int]$this.Counters.Ended); $this.Label('rc_out'); $this.K.Leave(); $this.Close()
        $this.Kernel('rc_fades', 'Lanes', [RecurrenceKernels]::Fades('rc_fades')); $this.Kernel('rc_squares', 'Lanes', [RecurrenceKernels]::Squares('rc_squares')); $this.Kernel('rc_roots', 'Lanes', [RecurrenceKernels]::Roots('rc_roots')); $this.Kernel('rc_scale', 'Lanes', [RecurrenceKernels]::Scale('rc_scale')); $this.Kernel('rc_turn', 'Lanes', [RecurrenceKernels]::Turn('rc_turn')); $this.Kernel('rc_record', 'Lanes', [RecurrenceKernels]::Record('rc_record')); $this.Kernel('rc_chain', 'Lanes', [RecurrenceKernels]::Chain('rc_chain')); $this.Kernel('rc_mix', 'Lanes', [RecurrenceKernels]::Mix('rc_mix')); $this.Kernel('rc_solve', 'Lanes', [RecurrenceKernels]::Solve('rc_solve')); $this.Kernel('rc_weigh', 'Lanes', [RecurrenceKernels]::Weigh('rc_weigh')); $this.Kernel('rc_last', 'Lanes', [RecurrenceKernels]::Last('rc_last')); $this.Kernel('rc_diagonal', 'Lanes', [RecurrenceKernels]::Diagonal('rc_diagonal')); if ($this.Stays) { $this.Kernel('rc_stay', 'Lanes', [RecurrenceKernels]::Gated('rc_stay')) } else { $this.Kernel('rc_finish', 'Lanes', [RecurrenceKernels]::GatedWholes('rc_finish')) };
    }
    # ---- the matrix unit's side: what the hands have asked for, the first thread's, between two ternary tiles. r17 a hand, r24 its room, r25 the table
    # a tile's place in a triangle, in a matrix of 64 by 128, in one of 128 by 64
    static [int] Low([int]$r, [int]$c) { return 2048 * ($r + $c) }
    static [int] Wide([int]$r, [int]$c) { return 8192 * $r + 2048 * $c }
    static [int] Tall([int]$r, [int]$c) { return 4096 * $r + 2048 * $c }
    # Addresses go on from where they stand if that is near
    # a tile of what stands as in the block
    [int] Across([int]$r, [int]$c) { return 2048 * $r + 4096 * $this.Groups * $c }
    # where each register stands, and from which one that is counted
    [void] Forget() { $this.Stands = [int[]]::new(64); [Array]::Fill($this.Stands, -1) }
    [void] Point([int]$r, [int]$base_, [int]$offset) {
        [int]$was = $this.Stands[$r]; if ($this.Stands[32 + $r] -ne $base_) { $was = -1; $this.Stands[32 + $r] = $base_ }; $this.Stands[$r] = $offset; [int]$by = $offset - $was
        if ($was -ge 0 -and [Math]::Abs($by) -lt 32000) { if ($by) { $this.Mov($r, $r, $by) } } else { $this.Put($r, $base_, $offset) }
    }
    # sum += tile of $act by tile of $by; then out. $kept: the second, or what goes out, is the table's
    [void] Product([int]$act, [int]$by) { $this.Product($act, $by, $false) }
    # r10 and r12 (r5 for a table of state, r3 for what all hands share) stand on two tiles, whose products are added. What is counted from RecurCall's Block on stands in the block, r27
    [void] Product([int]$act, [int]$by, [bool]$kept) {
        [int]$from = 24; if ($act -ge [RecurCall]::Block) { $from = 27; $act -= [RecurCall]::Block }; [int]$u = 12; [int]$to = 24; if ($kept) { $u = 5; $to = 25 } elseif ($by -ge [RecurCall]::Block) { $to = 27; $by -= [RecurCall]::Block } elseif ($by -ge [RecurCall]::Shared) { $u = 3; $to = 22; $by -= [RecurCall]::Shared }
        if ($this.Emulate -and !$this.Stepped) { $this.Put(10, $from, $act); $this.Put(12, $to, $by); $this.Call('half_add'); return }
        $this.Point(10, $from, $act); $this.Point($u, $to, $by)
        if ($this.Stepped) { $this.Call("touch_add$u"); return }; $this.K.Steps.Add(@{ Op = 'hmx-pair'; Act = 'act-hf-single'; s = 10; t = 11; Wt = 'wt-hf'; u = $u; v = 13 })
    }
    [void] OutTile([int]$to) { $this.OutTile($to, $false) }
    [void] OutTile([int]$to, [bool]$kept) {
        [int]$s = $kept ? 6 : 9; [int]$base_ = $kept ? 25 : 24; if ($to -ge [RecurCall]::Shared) { $s = 8; $base_ = 22; $to -= [RecurCall]::Shared }; if ($this.Emulate -and !$this.Stepped) { $this.Put(9, $base_, $to); $this.Call('half_out'); return }
        $this.Point($s, $base_, $to); if ($this.Stepped) { $this.Call("touch_out$s"); return }; $this.K.Steps.Add(@{ Op = 'mxmem-after-hf'; s = $s; t = 28 })
    }
    # what was written before has landed when this is back
    [void] Landed([int]$s) { if (!$this.Emulate -or $this.Stepped) { $this.Get(1, $s, 0) } }
    hidden [void] Serve() {
        $this.Open('serve', 'Group'); $this.K.Enter(); $this.Since(); $this.Call('settle'); $this.Put(22, 18, [int]$this.Fast.X + 4 * [RecurCall]::RoomBytes); $this.Imm(17, 0); if (!$this.Emulate -or $this.Stepped) { $this.Imm(11, 4094); $this.Imm(13, 2047); $this.Imm(28, 0); $this.Put(7, 18, [int]$this.Fast.Small + [RecurCall]::Output) }; if (!$this.Emulate) { $this.K.Op('mxclracc.hf'); $this.K.Steps.Add(@{ Op = 'bias-mxmem2'; s = 7 }) }
            $this.Label('rc_hand'); $this.Left(1, 17, 1); $this.Put(2, 26, [int]$this.Counters.Asks); $this.Sum(1, 1, 2); $this.K.Load('load-ub', 2, 1, 0); $this.IfMoreThan(2, 0, 'rc_asked'); $this.Goto('rc_next')
            $this.Label('rc_asked'); $this.K.Load('load-ub', 3, 1, 1); $this.Left(3, 3, 12); $this.Times(27, 17, [int]$this.Fast.SlotBytes); $this.Sum(27, 27, 3); $this.Put(3, 18, [int]$this.Fast.Slots); $this.Sum(27, 27, 3); $this.HandRoom(24, 17); $this.IfMoreThan(2, 1, 'rc_table'); $this.Forget()
            foreach ($one in [int[][]]@([int[]]@((32768 * $this.Groups), [RecurCall]::KK), [int[]]@(0, [RecurCall]::QK))) { foreach ($at in [int[][]]@([int[]]@(0, 0), [int[]]@(1, 0), [int[]]@(1, 1))) { for ([int]$i = 0; $i -le 3; $i++) { $this.Product([RecurCall]::Block + $one[0] + $this.Across($at[0], $i), [RecurCall]::Turned + [RecurLineProgram]::Tall($i, $at[1])) }; $this.OutTile($one[1] + [RecurLineProgram]::Low($at[0], $at[1])) } }
            $this.Landed(9); $this.Goto('rc_done')
            $this.Label('rc_table'); $this.And(1, 2, 1); $this.Times(1, 1, [RecurCall]::Twin); $this.Mov(2, 2, -2); $this.Times(3, 2, 32768 * $this.Groups); $this.Sum(27, 27, 3); $this.Left(2, 2, 15); $this.Put(25, 24, [RecurCall]::Tables); $this.Sum(25, 25, 2); $this.Sum(24, 24, 1); $this.Forget()
            # the errors of 32 rows, their deltas, and then the next 32 rows', whose errors take the first deltas in
            foreach ($r in [int[]]@(0, 1)) {
                for ([int]$c = 0; $c -le 3; $c++) { $this.Product([RecurCall]::One, [RecurCall]::Block + 65536 * $this.Groups + $this.Across($r, $c)); for ([int]$i = 0; $i -le 3; $i++) { $this.Product([RecurCall]::PK + $this.Across($r, $i), [RecurLineProgram]::Wide($i, $c), $true) }; if ($r) { $this.Product([RecurCall]::Y + [RecurLineProgram]::Low(1, 0), [RecurCall]::D + [RecurLineProgram]::Wide(0, $c)) }; $this.OutTile([RecurCall]::E + [RecurLineProgram]::Wide($r, $c)) }; $this.Landed(8)
                for ([int]$c = 0; $c -le 3; $c++) { $this.Product([RecurCall]::Y + [RecurLineProgram]::Low($r, $r), [RecurCall]::E + [RecurLineProgram]::Wide($r, $c)); $this.OutTile([RecurCall]::D + [RecurLineProgram]::Wide($r, $c)) }; $this.Landed(8)
            }
            foreach ($r in [int[]]@(0, 1)) { for ([int]$c = 0; $c -le 3; $c++) { for ([int]$i = 0; $i -le 3; $i++) { $this.Product([RecurCall]::PQ($this.Groups) + $this.Across($r, $i), [RecurLineProgram]::Wide($i, $c), $true) }; for ([int]$i = 0; $i -le $r; $i++) { $this.Product([RecurCall]::RQ + [RecurLineProgram]::Low($r, $i), [RecurCall]::D + [RecurLineProgram]::Wide($i, $c)) }; $this.OutTile([RecurCall]::Reads + [RecurLineProgram]::Wide($r, $c)) } }; $this.Landed(9)
            for ([int]$r = 0; $r -le 3; $r++) { for ([int]$c = 0; $c -le 3; $c++) { $this.Product([RecurCall]::Fade, [RecurLineProgram]::Wide($r, $c), $true); foreach ($i in [int[]]@(0, 1)) { $this.Product([RecurCall]::KR + [RecurLineProgram]::Tall($r, $i), [RecurCall]::D + [RecurLineProgram]::Wide($i, $c)) }; $this.OutTile([RecurLineProgram]::Wide($r, $c), $true) } }; $this.Landed(6)
            $this.Label('rc_done'); $this.Tell(); $this.Imm(1, 0); $this.Left(2, 17, 1); $this.Put(3, 26, [int]$this.Counters.Asks); $this.Sum(3, 3, 2); $this.K.Store('store-h', 1, 3, 0)
            $this.Label('rc_next'); $this.Mov(17, 17, 1); $this.IfMoreThan(17, 3, 'rc_served'); $this.Goto('rc_hand'); $this.Label('rc_served'); $this.Spent([int]$this.Words.Ticks + 24); $this.K.Leave(); $this.Close()
    }
    hidden [void] HalfStandParts() {
        if (!$this.Emulate) { return }
        # Stepped: the phone's own steps of 'serve' run, and in place of each of the unit's words a routine that does the same from the registers those steps set, and leaves all of them as it found them
        if ($this.Stepped) {
            foreach ($from in [int[]]@(12, 5, 3, 9, 6, 8)) {
                [bool]$adds = $from -in 12, 5, 3; [string]$into = $adds ? 'half_add' : 'half_out'
                $this.Open("touch_$($adds ? 'add' : 'out')$from", 'Plain'); $this.K.Steps.Add(@{ Op = 'allocframe'; Bytes = 8 }); $this.Put(14, 23, $this.HalfAt + 12288); for ([int]$n = 0; $n -le 13; $n++) { $this.Keep($n, 14, 4 * $n) }; if ($adds -and $from -ne 12) { $this.Mov(12, $from) }; if (!$adds -and $from -ne 9) { $this.Mov(9, $from) }; $this.Call($into); $this.Put(14, 23, $this.HalfAt + 12288); for ([int]$n = 0; $n -le 13; $n++) { $this.Get($n, 14, 4 * $n) }; $this.K.Op('dealloc-return'); $this.Close()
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
        $this.Kernel('make', 'Group', [UnpackKernels]::Unpack('make')); if (!$this.Brief) { $this.Kernel('row_through', 'Group', [HeadKernels]::RowThrough('row_through')) } else { $this.Kernel('row_norm', 'Group', [ShortKernels]::RowNorm('row_norm')); if ($this.Strips) { $this.Kernel('strip_row', 'Group', [StripKernels]::Row('strip_row', 32768)) } }; $this.Kernel('tile_codes', 'Group', [HeadKernels]::TileCodes('tile_codes')); $this.Kernel('tap_scales', 'Group', [TapKernels]::Scales('tap_scales'))
        # loops whose turns overlap stand in packets already
        if ($this.Recurrence) { $this.Kernel('row_tiles', 'Plain', [RowTiles]::Tile('row_tiles')); $this.Kernel('tile_gate', 'Plain', [RowTiles]::Tile('tile_gate', $false)); $this.Kernel('row_three', 'Group', [RowTiles]::Three('row_three')) } else { $this.Kernel('tile_taps', 'Plain', [TapKernels]::Tile('tile_taps', $true, $true, 512)); $this.Kernel('tile_silu', 'Plain', [TapKernels]::Tile('tile_silu', $false, $true, 512)) }; $this.Kernel('tile_plain', 'Plain', [TapKernels]::Tile('tile_plain', $false, $false, 512))
    }
}
