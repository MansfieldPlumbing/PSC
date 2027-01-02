# The files of a call over several of Bonsai 2.5 27B's layers (Layers.Program.ps1), as PowerML's experiments/ring-stream/RingStream.Check.Host.ps1 reads them, and the same call in QEMU held against exact arithmetic. PSC compiles it behind
# Fixtures.ps1, RecurrentFixtures.ps1 and the programs (New-FixtureAssembly.ps1 -Source).
# The reference's two blocks of 64 rows from the text's beginning: no kept rows, empty tables, no keys and values from before. x after the last layer is held against what the reference has there: x2 of that layer, or x of the next one.
class LayersFixture {
    # the reference's x behind layer $number, or nothing where it has none
    static [double[]] Behind([string]$values, [int]$number, [int]$block) {
        foreach ($name in [string[]]@("layer$number/block$block/exact/x2.f32", "layer$($number + 1)/block$block/exact/x.f32")) { [string]$path = [IO.Path]::Combine($values, $name); if ([IO.File]::Exists($path)) { return [BonsaiFixture]::Numbers($path) } }; return [double[]]::new(0)
    }
    # and x in front of it: its own, or x2 of the layer before
    static [double[]] Before([string]$values, [int]$number, [int]$block) { [string]$path = [IO.Path]::Combine($values, "layer$number/block$block/exact/x.f32"); if (![IO.File]::Exists($path)) { $path = [IO.Path]::Combine($values, "layer$($number - 1)/block$block/exact/x2.f32") }; return [BonsaiFixture]::Numbers($path) }
    static [string] Make([string]$weights, [string]$values, [string]$out, [int]$first, [int]$many, [int]$ahead, [int]$threads) {
        $null = [IO.Directory]::CreateDirectory($out); [string]$tables = [IO.Path]::Combine($out, 'check-tables.bin'); [LayersFile]::Write($weights, $tables, $first, $many, 512, $ahead, $threads); [byte[]]$in = [LayersFile]::Input(0, $false); [byte[]]$right = [byte[]]::new([LayersCall]::XBytes); [int]$half = [LayersCall]::XBytes / 2
        for ([int]$g = 0; $g -lt 2; $g++) { $null = [AttentionPlain]::PutNumbers([LayersFixture]::Before($values, $first, $g), 1048576.0, $in, $g * $half); [double[]]$want = [LayersFixture]::Behind($values, $first + $many - 1, $g); if ($want.Length) { $null = [AttentionPlain]::PutNumbers($want, 1048576.0, $right, $g * $half) } }
        [IO.File]::WriteAllBytes([IO.Path]::Combine($out, 'check-in.bin'), $in); [IO.File]::WriteAllBytes([IO.Path]::Combine($out, 'check-expected.bin'), $right); [long]$size = [IO.FileInfo]::new($tables).Length
        [IO.File]::WriteAllText([IO.Path]::Combine($out, 'check-run.txt'), "layers $($in.Length) $size $([LayersFile]::OutputBytes()) $([LayersCall]::XAt)"); [IO.FileStream]$read = [IO.File]::OpenRead($tables); [string]$hash = ''; try { $hash = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($read)) } finally { $read.Dispose() }
        return "layers; input SHA-256 $([BonsaiFixture]::Hash($in)), given $hash"
    }
}

# Such a call in QEMU, whose stand-ins need more room for their output: the table is changed for it
class LayersCheck {
    [string]$Qemu = 'qemu-hexagon'; [int]$Seconds = 1500; [uint32]$Noise = 88675125; [bool]$Deep = $true; [bool]$Turned; [bool]$Early; [string]$Weights; [string]$Values; [byte[]]$All; [Collections.Generic.List[string]]$Said
    LayersCheck([string]$Weights, [string]$Values) { $this.Weights = $Weights; $this.Values = $Values; $this.Said = [Collections.Generic.List[string]]::new() }
    [string]$Ran; [int]$Kept
    # A call over the layers that $given's table names, with x behind every layer right behind the place for x. Gives the output up to there, and behind it what was given, as the call left it, if $state asks for it
    [byte[]] Run([string]$folder, [byte[]]$in, [byte[]]$given, [int]$groups, [bool]$state) {
        [int]$many = [BitConverter]::ToInt32($given, 4); [int]$first = [BitConverter]::ToInt32($given, 8); [int]$rows = [LayersCall]::RowsBytes($groups); [int]$from = [LayersCall]::OutputsOf($groups); $this.Kept = $from + $many * $rows; [int]$to = $this.Kept; [BonsaiRecord]::PutWord($given, 12, $from)
        for ([int]$n = 0; $n -lt $many; $n++) { [int]$e = [LayersCall]::Table + [LayersCall]::Entry * $n; [BonsaiRecord]::PutWord($given, $e + 12, $this.Kept) }; $to += [LayersCall]::Room($true, $groups)
        [LayersProgram]$program = [LayersProgram]::new(8388608, $true, $this.Deep, $this.Turned); $program.Strips = $groups -eq 4; $program.Early = $this.Early; $program.Build()
        # the float steps that QEMU doesn't know get a routine in their place, as in RecurrentFixtures.ps1
        [RecurrentCheck]$aside = [RecurrentCheck]::new($this.Weights, $this.Values); $aside.Output = $program.RecurrentBytes; foreach ($part_ in $program.Parts) {
            [hashtable[]]$own = [hashtable[]]$part_.Steps; if (([string]$part_.Name).EndsWith('row_tiles') -or ([string]$part_.Name).EndsWith('tile_gate')) { [hashtable[]]$apart = $aside.Spread($own); $part_.Steps = $apart } elseif ([string]$part_.Mode -ceq 'Lanes') { [hashtable[]]$lower = [FloatStand]::Lower($own); $part_.Steps = $lower; $part_.Mode = 'Group' }
        }
        [ProgramRunner]$runner = [ProgramRunner]::new($folder, $this.Qemu, $this.Seconds, $this.Noise); [byte[]]$made = $runner.Run($program, $in, $given, $to, $this.Kept, $state ? 0 : $given.Length)
        [int]$done = [BitConverter]::ToInt32($made, 44); [int]$ran_ = [BitConverter]::ToInt32($made, [JoinedProgram]::PartAt); if ($done -ne 1 -or $ran_ -ne $many) { throw "$ran_ of $many layers ran, done says $done, wait $([BitConverter]::ToInt32($made, 176))." }
        $this.Ran = "layers $first to $($first + $many - 1), $(64 * $groups) rows: $([int]$runner.Took) s in QEMU, $($runner.CodeBytes) bytes of program, $($program.Used) of fast memory"; return $made
    }
    # noise in the recurrent layers' states: the call has to empty them itself
    static [void] Noisy([byte[]]$given) { [int]$many = [BitConverter]::ToInt32($given, 4); for ([int]$n = 0; $n -lt $many; $n++) { [int]$e = [LayersCall]::Table + [LayersCall]::Entry * $n; if (![BitConverter]::ToInt32($given, $e)) { [byte[]]$noise_ = [byte[]]::new([LayersCall]::StateBytes()); [ProgramRunner]::Fill($noise_, 11); $noise_.CopyTo($given, [BitConverter]::ToInt32($given, $e + 4) + 4096 * [BitConverter]::ToInt32($given, $e + 148)) } } }
    [void] Call([string]$folder) {
        [byte[]]$in = [IO.File]::ReadAllBytes([IO.Path]::Combine($folder, 'check-in.bin')); [byte[]]$given = [IO.File]::ReadAllBytes([IO.Path]::Combine($folder, 'check-tables.bin')); [int]$many = [BitConverter]::ToInt32($given, 4); [int]$first = [BitConverter]::ToInt32($given, 8); [LayersCheck]::Noisy($given)
        $this.All = $this.Run($folder, $in, $given, 2, $false); $this.Said.Add($this.Ran); for ([int]$n = 0; $n -lt $many; $n++) { $this.Near($first + $n, [LayersCall]::OutputsAt + $n * [LayersCall]::XBytes) }; $this.Near($first + $many - 1, [LayersCall]::XAt)
    }
    # 256 rows in one call against the same rows in two calls of 128, the second from the state that the first left: the reference's 128 rows twice, at the text's beginning and behind themselves. x behind every layer, in all 256 rows; and the first 128 against the reference
    [void] Halves([string]$folder) {
        [byte[]]$in = [IO.File]::ReadAllBytes([IO.Path]::Combine($folder, 'check-in.bin')); [byte[]]$given = [IO.File]::ReadAllBytes([IO.Path]::Combine($folder, 'check-tables.bin')); [int]$many = [BitConverter]::ToInt32($given, 4); [int]$first = [BitConverter]::ToInt32($given, 8); [LayersCheck]::Noisy($given); [int]$x = [LayersCall]::XBytes
        [byte[]]$four = [LayersFile]::Input(0, $false, 4); [byte[]]$rows = [byte[]]::new(2 * $x); [Array]::Copy($in, 0, $rows, 0, $x); [Array]::Copy($in, 0, $rows, $x, $x); [FeedSlices]::Turn($rows, 0, $four, 0, 256, $false); [byte[]]$strips = [byte[]]$given.Clone(); [LayersFile]::Strip($strips)
        [byte[]]$one = $this.Run($folder, $in, $given, 2, $true); $this.Said.Add($this.Ran); [byte[]]$left = [byte[]]::new($given.Length); [Array]::Copy($one, $this.Kept, $left, 0, $left.Length); [byte[]]$next = [LayersFile]::Input(128, $false); [Array]::Copy($in, 0, $next, 0, $x); [byte[]]$two = $this.Run($folder, $next, $left, 2, $false)
        [byte[]]$all_ = $this.Run($folder, $four, $strips, 4, $false); $this.Said.Add($this.Ran); $this.All = [byte[]]::new([LayersCall]::OutputsAt + $many * $x)
        for ([int]$n = 0; $n -lt $many; $n++) {
            [byte[]]$both = [byte[]]::new(2 * $x); [FeedSlices]::Turn($all_, [LayersCall]::OutputsOf(4) + 2 * $x * $n, $both, 0, 256, $true); [int]$at = [LayersCall]::OutputsAt + $n * $x; [Array]::Copy($both, 0, $this.All, $at, $x); $this.Near($first + $n, $at); $this.Same($first, $n, 0, $one, $both); $this.Same($first, $n, 1, $two, $both)
        }
    }
    # The files of a phone call over 256 rows, from a folder that has the 128 rows' files (LayersFixture's Make): the same rows twice, by strips. x behind the last layer is expected as the call in QEMU leaves it, and where the reference has it, in rows 0 to 127, as the reference has it
    [void] Fixture256([string]$folder) {
        [byte[]]$in = [IO.File]::ReadAllBytes([IO.Path]::Combine($folder, 'check-in.bin')); [byte[]]$given = [IO.File]::ReadAllBytes([IO.Path]::Combine($folder, 'check-tables.bin')); [byte[]]$right = [IO.File]::ReadAllBytes([IO.Path]::Combine($folder, 'check-expected.bin')); [int]$many = [BitConverter]::ToInt32($given, 4); [int]$first = [BitConverter]::ToInt32($given, 8); [int]$x = [LayersCall]::XBytes
        [byte[]]$four = [LayersFile]::Input(0, $false, 4); [byte[]]$rows = [byte[]]::new(2 * $x); [Array]::Copy($in, 0, $rows, 0, $x); [Array]::Copy($in, 0, $rows, $x, $x); [FeedSlices]::Turn($rows, 0, $four, 0, 256, $false); [LayersFile]::Strip($given); [byte[]]$noisy = [byte[]]$given.Clone(); [LayersCheck]::Noisy($noisy)
        [byte[]]$made = $this.Run($folder, $four, $noisy, 4, $false); $this.Said.Add($this.Ran); [byte[]]$expected = [byte[]]::new(2 * $x); [FeedSlices]::Turn($made, [LayersCall]::XAt, $expected, 0, 256, $true)
        [int]$last = $first + $many - 1; [double[]]$ones = [double[]]::new(64); for ([int]$i = 0; $i -lt 64; $i++) { $ones[$i] = [Math]::Pow(2, -20) }
        for ([int]$g = 0; $g -lt 2; $g++) {
            [double[]]$want = [LayersFixture]::Behind($this.Values, $last, $g); if (!$want.Length) { throw "The reference has nothing behind layer $last." }; [double[]]$got = [AttentionPlain]::Numbers($expected, $g * $x / 2, 64, 5120, 20480, $ones); [double[]]$off = [BonsaiPlain]::Off($want, $got, 5120)
            [string]$line = "x behind layer $last, rows $(64 * $g) on: $((100 * $off[0]).ToString('0.000')) % off exact, the worst number $((100 * $off[1]).ToString('0.00')) % of its row's largest"; if ($off[0] -gt 0.03 -or $off[1] -gt 0.10) { throw "Too far from exact. $line" }; $this.Said.Add($line)
        }
        [Array]::Copy($right, 0, $expected, 0, $x); [byte[]]$strips = [byte[]]::new(2 * $x); [FeedSlices]::Turn($expected, 0, $strips, 0, 256, $false)
        [IO.File]::WriteAllBytes([IO.Path]::Combine($folder, 'check-in.bin'), $four); [IO.File]::WriteAllBytes([IO.Path]::Combine($folder, 'check-tables.bin'), $given); [IO.File]::WriteAllBytes([IO.Path]::Combine($folder, 'check-expected.bin'), $strips)
        [IO.File]::WriteAllText([IO.Path]::Combine($folder, 'check-run.txt'), "layers $($four.Length) $($given.Length) $([LayersFile]::OutputBytes(4)) $([LayersCall]::XAt)"); $this.Said.Add("layers, 256 rows; input SHA-256 $([BonsaiFixture]::Hash($four)), given $([BonsaiFixture]::Hash($given)), expected $([BonsaiFixture]::Hash($strips))")
    }
    # A block of which only the first rows are text, which is what writing runs (Bonsai.Writer.ps1): x behind the last layer in those rows against what a full block gives there. At the text's beginning, and behind a full block, from the state that it left. It reports and doesn't judge: in QEMU, layer 0, 127 rows are the same to the byte both times, and two single rows of the other cases differ (0.12 % and 0.0001 %)
    [void] Partial([string]$folder, [int[]]$counts) {
        [byte[]]$in = [IO.File]::ReadAllBytes([IO.Path]::Combine($folder, 'check-in.bin')); [byte[]]$given = [IO.File]::ReadAllBytes([IO.Path]::Combine($folder, 'check-tables.bin')); [LayersCheck]::Noisy($given); [int]$x = [LayersCall]::XBytes
        [byte[]]$full = $this.Run($folder, $in, $given, 2, $true); $this.Said.Add($this.Ran); [byte[]]$left = [byte[]]::new($given.Length); [Array]::Copy($full, $this.Kept, $left, 0, $left.Length); [byte[]]$next = [LayersFile]::Input(128, $false); [Array]::Copy($in, 0, $next, 0, $x); [byte[]]$behind = $this.Run($folder, $next, [byte[]]$left.Clone(), 2, $false)
        foreach ($count in $counts) {
            foreach ($case in 0, 1) {
                [byte[]]$short = [byte[]]$in.Clone(); [byte[]]$start = $given; [byte[]]$whole = $full; if ($case) { $short = [byte[]]$next.Clone(); $start = $left; $whole = $behind }
                [BonsaiRecord]::PutWord($short, $x + 24, $count); [byte[]]$made = $this.Run($folder, $short, [byte[]]$start.Clone(), 2, $false); [int]$wrong = 0; for ([int]$i = [LayersCall]::XAt; $i -lt [LayersCall]::XAt + 20480 * $count; $i++) { if ($made[$i] -ne $whole[$i]) { $wrong++ } }
                [double]$dd = 0.0; [double]$aa = 0.0; [string]$rowsOff = ''; [int]$offRows = 0; for ([int]$r = 0; $r -lt $count; $r++) { [double]$d = 0.0; for ([int]$i = 0; $i -lt 5120; $i++) { [double]$w = [BitConverter]::ToInt32($whole, [LayersCall]::XAt + 20480 * $r + 4 * $i); [double]$e = [BitConverter]::ToInt32($made, [LayersCall]::XAt + 20480 * $r + 4 * $i) - $w; $d += $e * $e; $aa += $w * $w }; $dd += $d; if ($d) { $offRows++; if ($offRows -le 6) { $rowsOff += " $r" } } }; [string]$line = "$count rows of text, $($case ? 'behind a block' : 'at the beginning'): $wrong of $(20480 * $count) bytes differ from the full block's, in $offRows rows (first:$rowsOff), $((100 * [Math]::Sqrt($dd / $aa)).ToString('0.00000')) % relative"; $this.Said.Add($line); [Console]::WriteLine($line)
            }
        }
    }
    hidden [void] Same([int]$first, [int]$n, [int]$half, [byte[]]$from, [byte[]]$both) {
        [int]$x = [LayersCall]::XBytes; [double[]]$ones = [double[]]::new(128); for ([int]$i = 0; $i -lt 128; $i++) { $ones[$i] = [Math]::Pow(2, -20) }
        [double[]]$want = [AttentionPlain]::Numbers($from, [LayersCall]::OutputsAt + $n * $x, 128, 5120, 20480, $ones); [double[]]$got = [AttentionPlain]::Numbers($both, $half * $x, 128, 5120, 20480, $ones); [double[]]$off = [BonsaiPlain]::Off($want, $got, 5120)
        [string]$line = "x behind layer $($first + $n), rows $(128 * $half) on, against 128 rows a call: $((100 * $off[0]).ToString('0.000')) % off, the worst number $((100 * $off[1]).ToString('0.00')) % of its row's largest"; if ($off[0] -gt 0.03 -or $off[1] -gt 0.10) { throw "Too far. $line" }; $this.Said.Add($line)
    }
    # x behind a layer, where the reference has it. The limits are the whole layer's own: 3 % relative RMS, and no number off by more than 10 % of its row's largest
    [void] Near([int]$number, [int]$at) {
        [double[]]$ones = [double[]]::new(64); for ([int]$i = 0; $i -lt 64; $i++) { $ones[$i] = [Math]::Pow(2, -20) }
        for ([int]$g = 0; $g -lt 2; $g++) {
            [double[]]$want = [LayersFixture]::Behind($this.Values, $number, $g); if (!$want.Length) { continue }; [double[]]$got = [AttentionPlain]::Numbers($this.All, $at + $g * [LayersCall]::XBytes / 2, 64, 5120, 20480, $ones); [double[]]$off = [BonsaiPlain]::Off($want, $got, 5120)
            [string]$line = "x behind layer $number, rows $(64 * $g) on: $((100 * $off[0]).ToString('0.000')) % off exact, the worst number $((100 * $off[1]).ToString('0.00')) % of its row's largest"; if ($off[0] -gt 0.03 -or $off[1] -gt 0.10) { throw "Too far from exact. $line" }; $this.Said.Add($line)
        }
    }
}
