# The files of a call for one of Bonsai 2.5 27B's recurrent layers, as PowerML's experiments/ring-stream/RingStream.Check.Host.ps1 reads them, and the same call in QEMU held against exact arithmetic. PSC compiles it behind Fixtures.ps1, the programs
# and RecurrentRecords.ps1 (New-FixtureAssembly.ps1 -Source).
# $part: tables (the matrices before the recurrence), recur (and the recurrence), out (out_proj alone, on the reference's heads), half (recur and out_proj in one call), layer (and the feed-forward half).
class RecurrentFixture {
    static [string] Name([string]$part, [int]$groups) { [string[]]$names = [string[]]@('one', 'two', 'three'); return $part + $names[$groups - 1] }
    static [double[]] Block([string]$values, [int]$number, [int]$g, [string]$name) { return [BonsaiFixture]::Numbers([IO.Path]::Combine($values, "layer$number/block$($g -band 1)/exact/$name.f32")) }
    # where the part's own answer stands in the output: what check-run.txt says after the buffers' sizes, and what check-expected.bin is held against
    static [int] From([string]$part, [int]$groups, [bool]$emulate) {
        if ($part -ceq 'recur') { return [TablesCall]::Output() }; if ($part -ceq 'half') { return [RecurrentLayer]::Second($groups, $emulate) + 8192 }; if ($part -ceq 'layer') { return [RecurrentLayer]::Third($groups, $emulate) + 8192 }; return 0
    }
    # a library takes an output that is larger than it asks for, so one fixture serves it with and without a crew of threads
    static [long] WithCrew([long]$bytes) { return (($bytes + 4095) -band -4096) + [JoinedProgram]::CrewRoom(5) }
    static [long] OutputBytes([string]$part, [int]$groups) {
        if ($part -ceq 'out') { return [OutCall]::Output($groups) }; if ($part -ceq 'half') { return [RecurrentFixture]::WithCrew([RecurrentLayer]::Second($groups, $false) + [OutCall]::Output($groups)) }; if ($part -ceq 'layer') { return [RecurrentFixture]::WithCrew([RecurrentLayer]::Third($groups, $false) + [LineCall]::Output($groups)) }
        if ($part -ceq 'recur') { return [TablesCall]::Output() + [RecurCall]::TableBytes * ($groups + 1) + 32768 + [RecurCall]::CachedBytes }; return [TablesCall]::Output() + [TablesCall]::Blocks * [TablesCall]::BlockBytes * $groups
    }
    static [byte[]] Given([TensorModel]$file, [int]$number, [string]$part, [int]$threads) {
        if ($part -ceq 'out') { return [RecurrentRecord]::OutOf($file, $number, $threads) }; [byte[]]$first = [RecurrentRecord]::TablesOf($file, $number, $threads); if ($part -ceq 'tables' -or $part -ceq 'recur') { return $first }
        [byte[]]$second = [RecurrentRecord]::OutOf($file, $number, $threads); [int]$size = [RecurrentLayer]::Given() + $second.Length; if ($part -ceq 'layer') { $size = [RecurrentLayer]::GivenFeed() + 4096 + [LineCall]::Record() }; [byte[]]$all = [byte[]]::new($size); $first.CopyTo($all, 0); $second.CopyTo($all, [RecurrentLayer]::Given())
        if ($part -ceq 'layer') {
            [byte[]]$third = [BonsaiRecord]::FeedLineOf($file, $number, $threads); [byte[]]$head = [byte[]]::new(4096); [BonsaiRecord]::ArenaHead($head, [int[]]@($number), $third.Length, [int[]]@([LineCall]::JobsAt, [LineCall]::Stream, [FeedCall]::Tiles, [FeedCall]::SmallBytes))
            $head.CopyTo($all, [RecurrentLayer]::GivenFeed()); $third.CopyTo($all, [RecurrentLayer]::GivenFeed() + 4096)
        }
        return $all
    }
    # The reference's two blocks by turns, from the text's beginning: no kept rows, empty tables. $timed asks for no digests, so that the call's ticks are the work's own. $expected is a folder with the digests of the tables and of out_proj alone, or empty
    static [string] Make([string]$weights, [string]$values, [string]$out, [string]$expected, [int]$number, [int]$groups, [string]$part, [int]$ahead, [bool]$timed, [bool]$everything, [int]$threads) {
        [TensorModel]$file = [Safetensors]::Open($weights); [byte[]]$given = [RecurrentFixture]::Given($file, $number, $part, $threads); [byte[]]$turn = $file.Find('signs.6144').Bytes(0, 6144); $file.Close()
        [int]$x = [TablesCall]::XBytes; [int]$words = $groups * $x; [int]$size = $words + 128 + [TablesCall]::KeptBytes; if ($part -ceq 'out') { $words += $groups * [OutCall]::EBytes; $size = $words + 128 } elseif ($part -cne 'tables') { $size += [RecurCall]::TableBytes }
        [byte[]]$in = [byte[]]::new($size); for ([int]$g = 0; $g -lt $groups; $g++) { $null = [AttentionPlain]::PutNumbers([RecurrentFixture]::Block($values, $number, $g, 'x'), 1048576.0, $in, $g * $x) }
        [int]$want = 1; if ($everything) { $want = 2 }; if ($timed) { $want = 0 }; [BonsaiRecord]::PutWord($in, $words + 4, $want); [BonsaiRecord]::PutWord($in, $words + 8, $number); [BonsaiRecord]::PutWord($in, $words + 12, $ahead); [BonsaiRecord]::PutWord($in, $words + 16, -24); if ($part -ceq 'out') { [RecurrentFixture]::PutHeads($in, $values, $turn, $number, $groups) }
        [string]$library = [RecurrentFixture]::Name($part, $groups); [string]$said = [BonsaiFixture]::Write($out, $in, $given, $library, [RecurrentFixture]::OutputBytes($part, $groups)); [int]$from = [RecurrentFixture]::From($part, $groups, $false); if ($from) { [IO.File]::AppendAllText([IO.Path]::Combine($out, 'check-run.txt'), " $from") }
        [string]$path = [IO.Path]::Combine($out, 'check-expected.bin'); if (!$from) {
            # digests: 128 bytes for every block of finished rows, 16 of them eight times
            [int]$digests = [TablesCall]::Digests; [string]$csv = 'Tables.Expected.csv'; if ($part -ceq 'out') { $digests = [OutCall]::Digests; $csv = 'Out.Expected.csv' }; [byte[]]$made = [byte[]]::new(512 * $digests); [int]$found = 0
            if ($expected -and !$timed) { foreach ($line in [IO.File]::ReadAllLines([IO.Path]::Combine($expected, $csv))) { if (!$line.StartsWith("$number,$groups,", [StringComparison]::Ordinal)) { continue }; [string[]]$each = $line.Split(','); [byte[]]$d = [Convert]::FromHexString($each[3]); for ([int]$n = 0; $n -lt 8; $n++) { $d.CopyTo($made, 128 * [int]::Parse($each[2]) + 16 * $n) }; $found++ } }
            if ($found -or $timed) { [IO.File]::WriteAllBytes($path, $made) } elseif ([IO.File]::Exists($path)) { [IO.File]::Delete($path) }; return $said
        }
        # numbers: the host says how far off exact arithmetic they are
        [byte[]]$right = [byte[]]::new($groups * $x); if ($part -ceq 'recur') {
            $right = [byte[]]::new([RecurCall]::TableBytes * ($groups + 1)); for ([int]$g = 0; $g -lt $groups; $g++) { [RecurrentPlain]::PutHeads([RecurrentFixture]::Block($values, $number, $g, 'e'), $turn, $right, 0, $g, $groups) }; [RecurrentPlain]::PutTables([RecurrentFixture]::Block($values, $number, $groups - 1, 'state'), $right, [RecurCall]::TableBytes * $groups)
        } else { [string]$name = 'x1'; if ($part -ceq 'layer') { $name = 'x2' }; for ([int]$g = 0; $g -lt $groups; $g++) { $null = [AttentionPlain]::PutNumbers([RecurrentFixture]::Block($values, $number, $g, $name), 1048576.0, $right, $g * $x) } }
        [IO.File]::WriteAllBytes($path, $right); return $said
    }
    # the reference's heads as the recurrence hands them on, 1,024 columns of all rows after another, in the unit in which the largest has 28 bits
    static [void] PutHeads([byte[]]$in, [string]$values, [byte[]]$turn, [int]$number, [int]$groups) {
        [double[][]]$heads = [double[][]]::new($groups); [double]$top = 0.0; for ([int]$g = 0; $g -lt $groups; $g++) { $heads[$g] = [RecurrentFixture]::Block($values, $number, $g, 'e'); foreach ($v in $heads[$g]) { $top = [Math]::Max($top, [Math]::Abs($v)) } }; [int]$places = 27 - [Math]::ILogB($top)
        [int]$to = $groups * [OutCall]::XBytes; [BonsaiRecord]::PutFloat($in, $to + $groups * [OutCall]::EBytes + 16, [Math]::ScaleB(1.0, -$places)); [double[]]$some = [double[]]::new(65536); [double]$unit = [Math]::ScaleB(1.0, $places)
        for ([int]$g = 0; $g -lt $groups; $g++) { for ([int]$p = 0; $p -lt 6; $p++) {
            for ([int]$r = 0; $r -lt 64; $r++) { for ([int]$c = 0; $c -lt 1024; $c++) { [double]$one = $heads[$g][6144 * $r + 1024 * $p + $c]; if ($turn[1024 * $p + $c] -gt 127) { $one = -$one }; $some[1024 * $r + $c] = $one } }; $null = [AttentionPlain]::PutNumbers($some, $unit, $in, $to + 262144 * ($groups * $p + $g))
        } }
    }
}

# A recurrent fixture's call in QEMU
class RecurrentCheck {
    [string]$Qemu = 'qemu-hexagon'; [int]$Seconds = 280; [uint32]$Noise = 88675124; [bool]$Stepped; [bool]$Stall; [bool]$Late; [bool]$Deep = $true; [bool]$Turned; [bool]$Held; [bool]$InPlace; [bool]$Early; [long]$XFrom; [int]$Begin; [int]$Count; [bool]$Laps; [string]$Values; [byte[]]$Turn
    [string]$Part; [int]$Groups; [int]$Number; [int]$First; [long]$Output; [byte[]]$In; [byte[]]$Given; [byte[]]$All; [Collections.Generic.List[string]]$Said
    # $weights only for the signs that out_proj's inputs have; $values is the reference's folder
    RecurrentCheck([string]$weights, [string]$Values) { [TensorModel]$file = [Safetensors]::Open($weights); $this.Turn = $file.Find('signs.6144').Bytes(0, 6144); $file.Close(); $this.Values = $Values; $this.Said = [Collections.Generic.List[string]]::new() }
    [int] Word([int]$at) { return [BitConverter]::ToInt32($this.All, $at) }
    [StepProgram] Program() {
        if ($this.Part -ceq 'out') { [OutLineProgram]$a = [OutLineProgram]::new($this.Groups, 4, 8, 4, 8388608, 0, $true, $this.Stall, $this.Late); $a.Build(); $this.Output = $a.OutputBytes(); return $a }
        if ($this.Part -ceq 'half' -or $this.Part -ceq 'layer') { [RecurrentLayerProgram]$b = [RecurrentLayerProgram]::new($this.Groups, ($this.Part -ceq 'layer'), $this.Deep, 8388608, $true, $this.Stepped); $b.Laps = $this.Laps; $b.Turned = $this.Turned; $b.Held = $this.Held; $b.InPlace = $this.InPlace; $b.Early = $this.Early; $b.Build(); $this.XFrom = $b.XFrom; $this.Output = $b.OutputBytes(); return $b }
        [RecurLineProgram]$c = [RecurLineProgram]::new($this.Groups, 32, 8, 4, 4, 8388608, ($this.Part -ceq 'recur'), $true, $this.Stall, $this.Late, $this.Stepped); $c.Laps = $this.Laps; $c.Held = $this.Held; $c.InPlace = $this.InPlace; $c.Build(); $this.XFrom = [long]$c.Fast.X; $this.Output = $c.OutputBytes(); return $c
    }
    # $before is an earlier call's output, whose tables and kept rows this call goes on from, with the reference's other block; or empty
    [void] Call([string]$folder, [byte[]]$before) {
        [string[]]$about = [IO.File]::ReadAllText([IO.Path]::Combine($folder, 'check-run.txt')).Split(' '); [string]$library = $about[0]; foreach ($one in [string[]]@('tables', 'recur', 'out', 'half', 'layer')) { if ($library.StartsWith($one)) { $this.Part = $one } }; $this.Groups = 1; if ($library.EndsWith('two')) { $this.Groups = 2 } elseif ($library.EndsWith('three')) { $this.Groups = 3 }
        $this.In = [IO.File]::ReadAllBytes([IO.Path]::Combine($folder, 'check-in.bin')); $this.Given = [IO.File]::ReadAllBytes([IO.Path]::Combine($folder, 'check-tables.bin')); [int]$x = [TablesCall]::XBytes; [int]$words = $this.Groups * $x; if ($this.Part -ceq 'out') { $words += $this.Groups * [OutCall]::EBytes }; $this.Number = [BitConverter]::ToInt32($this.In, $words + 8); $this.First = 0
        # $Count rows from $Begin on and then rows that don't count, which are the block's own in another order. An earlier call's state, if there is one, as it stands
        if ($this.Count) {
            [byte[]]$all_ = [byte[]]$this.In.Clone(); for ([int]$r = 0; $r -lt 64 * $this.Groups; $r++) { [int]$of = $this.Begin + $r; if ($r -ge $this.Count) { $of = (64 * $this.Groups + 7 - $r) % (64 * $this.Groups) }; [Array]::Copy($all_, 20480 * $of, $this.In, 20480 * $r, 20480) }; [ProgramRunner]::Word($this.In, $words + 24, $this.Count)
            if ($before.Length) { [Array]::Copy($before, 184, $this.In, $words + 16, 4); [Array]::Copy($before, 8192, $this.In, $words + 128, [TablesCall]::KeptBytes); [Array]::Copy($before, [TablesCall]::Output() + [RecurCall]::TableBytes * $this.Groups, $this.In, $words + 128 + [TablesCall]::KeptBytes, [RecurCall]::TableBytes) }
        } elseif ($before.Length) {
            $this.First = 1; $null = [AttentionPlain]::PutNumbers([RecurrentFixture]::Block($this.Values, $this.Number, 1, 'x'), 1048576.0, $this.In, 0); [Array]::Copy($before, 184, $this.In, $words + 16, 4); [Array]::Copy($before, 8192, $this.In, $words + 128, [TablesCall]::KeptBytes)
            [Array]::Copy($before, [TablesCall]::Output() + [RecurCall]::TableBytes * $this.Groups, $this.In, $words + 128 + [TablesCall]::KeptBytes, [RecurCall]::TableBytes)
        }
        [StepProgram]$program = $this.Program(); [int]$output_ = [int]$this.Output; [int]$kept = $output_; if ($this.Part -ceq 'out') { $kept = 8192 + $this.Groups * $x }
        # the float steps that QEMU doesn't know get a routine in their place
        foreach ($part_ in $program.Parts) {
            [string]$mode = [string]$part_.Mode; [string]$name = [string]$part_.Name; [hashtable[]]$own = [hashtable[]]$part_.Steps
            if ($name.EndsWith('row_tiles') -or $name.EndsWith('tile_gate')) { [hashtable[]]$apart = $this.Spread($own); $part_.Steps = $apart } elseif ($mode -ceq 'Lanes') { [hashtable[]]$lower = [FloatStand]::Lower($own); $part_.Steps = $lower; $part_.Mode = 'Group' }
        }
        [ProgramRunner]$runner = [ProgramRunner]::new($folder, $this.Qemu, $this.Seconds, $this.Noise); [byte[]]$in_ = $this.In; [byte[]]$given_ = $this.Given; [int]$state = [int]$this.Given.Length
        # x stands in fast memory and the input has noise in its place
        if ($this.Held) { $in_ = [byte[]]$this.In.Clone(); $runner.Standing = [byte[]]::new($words); [Array]::Copy($this.In, $runner.Standing, $words); $runner.StandingAt = [int]$this.XFrom; [byte[]]$noise_ = [byte[]]::new($words); [ProgramRunner]::Fill($noise_, 7); $noise_.CopyTo($in_, 0) }
        # the state stands behind what was given and comes back from there; the output gets it where the other form writes it, for what follows here
        [int]$long = 128 + [TablesCall]::KeptBytes + [RecurCall]::TableBytes; if ($this.InPlace) { $state = ($state + 4095) -band -4096; $given_ = [byte[]]::new($state + $long); $this.Given.CopyTo($given_, 0); [Array]::Copy($in_, $words, $given_, $state, $long); if (!$this.Held) { $in_ = [byte[]]$this.In.Clone() }; [byte[]]$gone = [byte[]]::new($long - 20); [ProgramRunner]::Fill($gone, 9); $gone.CopyTo($in_, $words + 20); [ProgramRunner]::Word($in_, $words + 20, $state -shr 12) }
        $this.All = $runner.Run($program, $in_, $given_, $output_, $kept, $state); if ($this.InPlace) { [Array]::Copy($this.All, $kept + 16, $this.All, 184, 4); [Array]::Copy($this.All, $kept + 128, $this.All, 8192, [TablesCall]::KeptBytes); [Array]::Copy($this.All, $kept + 128 + [TablesCall]::KeptBytes, $this.All, [TablesCall]::Output() + [RecurCall]::TableBytes * $this.Groups, [RecurCall]::TableBytes) }; [int]$done = $this.Word(44); [int]$right = 1; if ($this.Stall) { $right = 2 }
        if ($done -ne $right) { throw "${library}: done says $done and not $right, wait $($this.Word(176)), stage $($this.Word(48))." }; $this.Said.Add("$library, layer $($this.Number): $([int]$runner.Took) s in QEMU, $($runner.CodeBytes) bytes of program"); if ($this.Stall) { $this.Said.Add("the copies stopped, wait $($this.Word(176)) gave up, and all threads left") }
    }
    # RowTiles' loop stands in packets, in which float steps can't be taken apart. ../RowTiles.Trial.ps1 puts its steps one after the other and needs a room of 2,048 bytes for that: here one for each thread, behind the first thread's stack.
    # r19 is a hand's room, 4,096 bytes from the one before, and the kernel leaves r22 and r23 alone
    [hashtable[]] Spread([hashtable[]]$steps) {
        [StepList]$k = [StepList]::new('spread'); [bool]$begun = $false; [long]$low = 0; foreach ($one in [FloatStand]::Lower([TrialRig]::Apart($steps))) {
            if (!$begun -and [string]$one.Op -ceq 'vload') { $begun = $true; $k.R3('sub', 22, 19, 23); $k.Imm(27, [TablesCall]::Stacks(7)); $k.R3('sub', 22, 22, 27); $k.I('lsr-i', 22, 22, 1); $k.Imm(27, (($this.Output + 127) -band -128) + 81920); $k.R3('add', 22, 22, 27); $k.R3('add', 22, 22, 23) }
            [string]$op = [string]$one.Op; if ($op -ceq 'lo' -and [int]$one.x -eq 27) { $low = [long]$one.i } elseif ($op -ceq 'hi' -and [int]$one.x -eq 27) { $k.I('addi', 27, 22, [int](65536 * [long]$one.i + $low - [TrialRig]::Room)) } else { $k.Steps.Add($one) }
        }; return $k.Steps.ToArray()
    }
    # 128 rows in two calls of a program for 128: $many rows and then the others, each call filled up with rows that don't count. The tables have to be the reference's after all 128, and the heads' rows that count its rows
    [void] Apart([string]$folder, [int]$many) {
        [byte[]]$none = [byte[]]::new(0); $this.Begin = 0; $this.Count = $many; $this.Call($folder, $none); [byte[]]$left_ = $this.All; [double[]]$one = [RecurrentPlain]::Heads($left_, [TablesCall]::Output(), 128, $this.Turn)
        $this.Begin = $many; $this.Count = 128 - $many; $this.Call($folder, $left_); [double[]]$two = [RecurrentPlain]::Heads($this.All, [TablesCall]::Output(), 128, $this.Turn); [double[]]$got = [double[]]::new(128 * 6144); [double[]]$want = [double[]]::new(128 * 6144)
        [Array]::Copy($one, $got, 6144 * $many); [Array]::Copy($two, 0, $got, 6144 * $many, 6144 * (128 - $many)); for ([int]$n = 0; $n -lt 2; $n++) { [RecurrentFixture]::Block($this.Values, $this.Number, $n, 'e').CopyTo($want, 393216 * $n) }; $this.First = 0
        $this.Judge("the heads of $many rows and $(128 - $many)", $got, $want, $this.Limit('e', $false, 0, 2, 0.01)); $this.Judge('the tables after both', [RecurrentPlain]::Tables($this.All, [TablesCall]::Output() + 2 * [RecurCall]::TableBytes), [RecurrentFixture]::Block($this.Values, $this.Number, 1, 'state'), $this.Limit('state', $false, 1, 1, 0.01))
    }
    # relative RMS of what the call made against exact arithmetic on the reference's numbers, all its rows. Limits, set before the first program ran: 1 %, and for what a whole layer adds 3 %. In layers behind the first, codes of 8 bits alone
    # cost up to 1.4 %, which is the reference's coded set; so the limit is one and a half times that where that is more. This was set after the first look at those layers
    [double] Limit([string]$name, [bool]$added, [int]$from, [int]$many, [double]$limit) {
        [double]$of = 0; [double]$off = 0; for ([int]$n = $from; $n -lt $from + $many; $n++) {
            [double[]]$exact = [RecurrentFixture]::Block($this.Values, $this.Number, $n, $name); [double[]]$coded = [BonsaiFixture]::Numbers([IO.Path]::Combine($this.Values, "layer$($this.Number)/block$($n -band 1)/coded/$name.f32")); [double[]]$x = [double[]]::new($exact.Length); if ($added) { $x = [RecurrentFixture]::Block($this.Values, $this.Number, $n, 'x') }
            for ([int]$i = 0; $i -lt $exact.Length; $i++) { [double]$one = $exact[$i] - $x[$i]; $of += $one * $one; $one = $coded[$i] - $exact[$i]; $off += $one * $one }
        }
        return [Math]::Max($limit, 1.5 * [Math]::Sqrt($off / $of))
    }
    [void] Near() {
        [int]$g = $this.Groups; if ($this.Part -ceq 'tables') { throw 'The tables alone have digests only.' }; [int]$at = [RecurrentFixture]::From($this.Part, $g, $true); if ($this.Part -ceq 'out') { $at = 8192 }; [int]$rows = 64 * $g
        if ($this.Part -cne 'out') {
            if ($this.Part -ceq 'recur') { [double[]]$heads = [RecurrentPlain]::Heads($this.All, [TablesCall]::Output(), $rows, $this.Turn); [double[]]$want = [double[]]::new($heads.Length); for ([int]$n = 0; $n -lt $g; $n++) { [RecurrentFixture]::Block($this.Values, $this.Number, $n + $this.First, 'e').CopyTo($want, 393216 * $n) }; $this.Judge('the heads', $heads, $want, $this.Limit('e', $false, $this.First, $g, 0.01)) }
            $this.Judge('the tables', [RecurrentPlain]::Tables($this.All, [TablesCall]::Output() + [RecurCall]::TableBytes * $g), [RecurrentFixture]::Block($this.Values, $this.Number, $this.First + $g - 1, 'state'), $this.Limit('state', $false, ($this.First + $g - 1), 1, 0.01))
        }
        if ($this.Part -ceq 'recur') { return }; if ($this.Part -ceq 'layer') { $this.Rows('x2', $at, 0.03) } else { $this.Rows('x1', $at, 0.01) }
    }
    [void] Rows([string]$name, [int]$at, [double]$limit) {
        [int]$many = 327680 * $this.Groups; [double[]]$got = [double[]]::new($many); [double[]]$want = [double[]]::new($many); [double[]]$adds = [double[]]::new($many); [double[]]$wanted = [double[]]::new($many)
        for ([int]$n = 0; $n -lt $this.Groups; $n++) { [RecurrentFixture]::Block($this.Values, $this.Number, $n + $this.First, $name).CopyTo($want, 327680 * $n) }
        for ([int]$i = 0; $i -lt $many; $i++) { [double]$was = [Math]::ScaleB([BitConverter]::ToInt32($this.In, 4 * $i), -20); $got[$i] = [Math]::ScaleB([BitConverter]::ToInt32($this.All, $at + 4 * $i), -20); $adds[$i] = $got[$i] - $was; $wanted[$i] = $want[$i] - $was }
        $this.Judge($name, $got, $want, $limit); $this.Judge("what $name has more than x", $adds, $wanted, $this.Limit($name, $true, $this.First, $this.Groups, $limit))
    }
    [void] Judge([string]$what, [double[]]$got, [double[]]$want, [double]$limit) { [double[]]$off = [RecurrentPlain]::Off($got, $want); [double]$is = [Math]::Sqrt($off[0] / $off[1]); [string]$line = "$what`: $((100 * $is).ToString('0.000')) % off exact"; if (!($is -le $limit)) { throw "Too far from exact. $line" }; $this.Said.Add($line) }
    # the digests of the tables' blocks or of out_proj's hands against the committed file
    [void] Hold([string]$expected) {
        [string]$csv = 'Tables.Expected.csv'; [int]$many = 18; if ($this.Part -ceq 'out') { $csv = 'Out.Expected.csv'; $many = 8 }; [int]$found = 0
        foreach ($line in [IO.File]::ReadAllLines([IO.Path]::Combine($expected, $csv))) { if (!$line.StartsWith("$($this.Number),$($this.Groups),", [StringComparison]::Ordinal)) { continue }; [string[]]$each = $line.Split(','); [string]$is = [Convert]::ToHexString($this.All, 4096 + 128 * [int]::Parse($each[2]), 16); if ($is -cne $each[3]) { throw "Block $($each[2]): $is, and $($each[3]) is committed." }; $found++ }
        if ($found -ne $many) { throw "$found digests are committed, not $many." }; $this.Said.Add("the same $found digests as committed")
    }
}
