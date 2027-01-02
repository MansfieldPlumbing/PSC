# A call's files for one of Bonsai 2.5 27B's layers, as PowerML's experiments/ring-stream/RingStream.Check.Host.ps1 reads them, and the same call in QEMU held against the committed digests. PSC compiles it with Records.ps1 and ../ProgramRunner.ps1.
# check-in.bin and check-tables.bin are the first and the second buffer, check-run.txt names the library and the buffers' sizes, and check-expected.bin has what the phone has to give: 128 bytes for every step and hand, 16 of them eight times.
class BonsaiFixture {
    static [double[]] Numbers([string]$path) { [byte[]]$b = [IO.File]::ReadAllBytes($path); [float[]]$v = [float[]]::new([int]($b.Length / 4)); [Buffer]::BlockCopy($b, 0, $v, 0, $b.Length); return [BonsaiPlain]::Wide($v) }
    # lines of a file with digests that begin so; each ends in step, hand and digest
    static [void] Expected([string]$out, [string]$csv, [string]$begins, [int]$digests, [bool]$timed) {
        [byte[]]$made = [byte[]]::new(512 * $digests); [int]$found = 0; [string]$path = [IO.Path]::Combine($out, 'check-expected.bin'); if (!$timed -and [IO.File]::Exists($csv)) {
            foreach ($line in [IO.File]::ReadAllLines($csv)) { if (!$line.StartsWith($begins, [StringComparison]::Ordinal)) { continue }; [string[]]$rest = $line.Substring($begins.Length).Split(','); [byte[]]$d = [Convert]::FromHexString($rest[2]); [int]$at = 512 * [int]::Parse($rest[0]) + 128 * [int]::Parse($rest[1]); for ([int]$n = 0; $n -lt 8; $n++) { $d.CopyTo($made, $at + 16 * $n) }; $found++ }
        }
        if ($found -or $timed) { [IO.File]::WriteAllBytes($path, $made) } elseif ([IO.File]::Exists($path)) { [IO.File]::Delete($path) }
    }
    static [string] Hash([byte[]]$b) { return [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($b)) }
    static [string] Write([string]$out, [byte[]]$in, [byte[]]$all, [string]$library, [long]$outputBytes) {
        $null = [IO.Directory]::CreateDirectory($out); [IO.File]::WriteAllBytes([IO.Path]::Combine($out, 'check-in.bin'), $in); [IO.File]::WriteAllBytes([IO.Path]::Combine($out, 'check-tables.bin'), $all); [IO.File]::WriteAllText([IO.Path]::Combine($out, 'check-run.txt'), "$library $($in.Length) $($all.Length) $outputBytes")
        return "$library; input SHA-256 $([BonsaiFixture]::Hash($in)), given $([BonsaiFixture]::Hash($all))"
    }

    # The attention programs. $part is whole, half, feed, line or layer, the last two for 128 rows; $past how many positions came before, kept from the reference's numbers, its two blocks by turns; $front layers that lie in front, each with room for its own cache. $valueBits 0 is the
    # layer's own. $timed asks for no digests, so that the call's ticks are its own: it is then held against zeros, which says nothing about the answer.
    static [string] Attention([string]$weights, [string]$values, [string]$out, [string]$csv, [int]$number, [int[]]$front, [int]$block, [int]$past, [string]$part, [int]$ahead, [bool]$timed, [int]$valueBits, [int]$positions, [int]$threads) {
        [bool]$layer = $part -ceq 'layer'; [bool]$line = $layer -or $part -ceq 'line'; if ($layer -and $front.Length) { throw 'A whole layer in one call has no other layer in front.' }; [int]$rows = 64; if ($line) { $rows = 128 }; if ($past % $rows -or $past + $rows -gt $positions) { throw "A block starts at a multiple of $rows and ends within the positions." }; if ($number % 4 -ne 3) { throw 'Only every fourth layer, from 3 on, has full attention.' }
        [int]$recordBytes = 0; [int]$tiles = [AttentionLine]::Jobs; if ($line) { $recordBytes = [AttentionLine]::RecordBytes() } else { $recordBytes = [int][AttentionCall]::Record($part); $tiles = 0; foreach ($one in [AttentionCall]::Passes($part)) { $tiles += [int]$one[2] } }
        [int]$chunks = [int][Math]::Ceiling($positions / 128.0); [int]$cacheBytes = 4 * $chunks * [AttentionCall]::ChunkBytes; [int[]]$layers = [int[]]::new($front.Length + 1); $front.CopyTo($layers, 0); $layers[$front.Length] = $number
        [int]$cacheAt = 4096 + $layers.Length * $recordBytes + $front.Length * $cacheBytes; if ($layer) { $cacheAt = [AttentionLayer]::Kept() }; [byte[]]$all = [byte[]]::new($cacheAt + $cacheBytes); [int[]]$about = [int[]]@([AttentionCall]::Tiles, [AttentionCall]::Stream, $tiles, [AttentionCall]::Tiles); if ($line) { $about = [int[]]@(0, [AttentionLine]::Stream, $tiles, [AttentionLine]::Stream) }
        [BonsaiRecord]::ArenaHead($all, $layers, $recordBytes, $about); [TensorModel]$file = [Safetensors]::Open($weights); [int]$bits = $valueBits; if (!$bits) { $bits = [BonsaiRecord]::Bits($number) }
        for ([int]$i = 0; $i -lt $layers.Length; $i++) { [int]$its = [BonsaiRecord]::Bits($layers[$i]); if ($i -eq $front.Length) { $its = $bits }; if ($line) { [BonsaiRecord]::AttentionLineOf($file, $layers[$i], $its, $threads).CopyTo($all, 4096 + $i * $recordBytes) } else { [BonsaiRecord]::AttentionOf($file, $layers[$i], $part, $its, $threads).CopyTo($all, 4096 + $i * $recordBytes) } }
        if ($layer) { [byte[]]$half_ = [BonsaiRecord]::FeedLineOf($file, $number, $threads); [byte[]]$arena_ = [byte[]]::new(4096 + $half_.Length); $half_.CopyTo($arena_, 4096); [BonsaiRecord]::ArenaHead($arena_, [int[]]@($number), $half_.Length, [int[]]@([LineCall]::JobsAt, [LineCall]::Stream, [FeedCall]::Tiles, [FeedCall]::SmallBytes)); $arena_.CopyTo($all, [AttentionLayer]::Feed()) }
        [string]$from = [IO.Path]::Combine($values, "layer$number"); if ($past) {
            [int]$room = 128 * $chunks; [double[]]$keptKeys = [double[]]::new(1024 * $room); [double[]]$keptValues = [double[]]::new(1024 * $room); [double[]]$gains = [BonsaiPlain]::Wide($file.Find("model.language_model.layers.$number.self_attn.k_norm.weight").Floats(0, 256))
            [double[][]]$of = [double[][]]::new(4); for ([int]$n = 0; $n -lt 2; $n++) { $of[2 * $n] = [BonsaiFixture]::Numbers([IO.Path]::Combine($from, "block$n/exact/keys.f32")); $of[2 * $n + 1] = [BonsaiFixture]::Numbers([IO.Path]::Combine($from, "block$n/exact/values.f32")) }
            for ([int]$at = 0; $at -lt $past; $at += 64) { [int]$which = 2 * (($at -shr 6) -band 1); for ([int]$head = 0; $head -lt 4; $head++) { [BonsaiPlain]::Keep($head, $of[$which], $gains, $at, $room, $keptKeys); [BonsaiPlain]::KeepValues($head, $of[$which + 1], $at, $room, $keptValues) } }
            [AttentionCallPlain]::Cache($keptKeys, $keptValues, $room, $past, [Math]::Pow(2, $bits), $all, $cacheAt)
        }
        # the input: x in parts of 2^-20, how many positions there are, whether the digests are wanted, which layer, where its cache is and its room, tiles to keep ahead, and the positions' angles
        $file.Close(); [int]$x = [AttentionCall]::XBytes; [int]$xs = $x; if ($line) { $xs = 2 * $x }; [byte[]]$in = [byte[]]::new($xs + 128 + 256 * $rows); [string]$name = 'x'; if ($part -ceq 'feed') { $name = 'x1' }; [int]$want = 1; if ($timed) { $want = 0 }
        for ([int]$i = 0; $i * $x -lt $xs; $i++) { [int]$n = $block; if ($line) { $n = $i }; $null = [AttentionPlain]::PutNumbers([BonsaiFixture]::Numbers([IO.Path]::Combine($from, "block$n/exact/$name.f32")), 1048576.0, $in, $i * $x) }
        [int]$to = $xs; foreach ($word in [int[]]@($past, $want, $number, [int]($cacheAt / 4096), $chunks, $ahead)) { [BonsaiRecord]::PutWord($in, $to, $word); $to += 4 }
        for ([int]$r = 0; $r -lt $rows; $r++) { for ([int]$i = 0; $i -lt 32; $i++) {
            [double]$turn = [Math]::Pow(1e7, -$i / 32.0) * ($past + $r); [int]$cos = [int][Math]::Round(32767 * [Math]::Cos($turn)); [int]$sin = [int][Math]::Round(32767 * [Math]::Sin($turn)); $to = $xs + 128 + 256 * $r + 4 * $i
            [BonsaiRecord]::PutWord($in, $to, ($cos -band 65535) -bor ($cos -shl 16)); [BonsaiRecord]::PutWord($in, $to + 128, ((-$sin) -band 65535) -bor ($sin -shl 16))
        } }
        [string]$library = 'attnline'; [int]$digests = [AttentionLine]::Digests; [long]$output = [AttentionLine]::Output(); if ($layer) { $library = 'attnlayer'; $digests = [AttentionLayer]::Digests; $output = [AttentionLayer]::Output($false) }; if (!$line) { $digests = [AttentionCall]::Digests; $output = [AttentionCall]::Output(); $library = 'attncall'; if ($part -ceq 'half') { $library = 'attnhalf' } elseif ($part -ceq 'feed') { $library = 'attnfeed' } }
        [string]$said = [BonsaiFixture]::Write($out, $in, $all, $library, $output); [BonsaiFixture]::Expected($out, $csv, "$part,$number,$block,$past,", $digests, $timed); return $said
    }
    # The feed-forward half as a line, for $groups times 64 rows, the reference's two blocks by turns
    static [string] Feed([string]$weights, [string]$values, [string]$out, [string]$csv, [int]$number, [int]$groups, [bool]$deep, [int]$ahead, [bool]$timed, [int]$threads) { return [BonsaiFixture]::Feed($weights, $values, $out, $csv, $number, $groups, ($deep ? 'deep' : ''), $ahead, $timed, $threads) }
    # $form: nothing for 32 outputs a pass, deep for 64, turn for those with the transform of gate times up on the matrix unit too. All are given the same
    static [string] Feed([string]$weights, [string]$values, [string]$out, [string]$csv, [int]$number, [int]$groups, [string]$form, [int]$ahead, [bool]$timed, [int]$threads) {
        [TensorModel]$file = [Safetensors]::Open($weights); [byte[]]$record = [BonsaiRecord]::FeedLineOf($file, $number, $threads); $file.Close(); [byte[]]$all = [byte[]]::new(4096 + $record.Length); $record.CopyTo($all, 4096); [BonsaiRecord]::ArenaHead($all, [int[]]@($number), $record.Length, [int[]]@([LineCall]::JobsAt, [LineCall]::Stream, [FeedCall]::Tiles, [FeedCall]::SmallBytes))
        [int]$x = [FeedCall]::XBytes; [byte[]]$in = [byte[]]::new($groups * $x + 128); for ([int]$g = 0; $g -lt $groups; $g++) { $null = [AttentionPlain]::PutNumbers([BonsaiFixture]::Numbers([IO.Path]::Combine($values, "layer$number/block$($g -band 1)/exact/x1.f32")), 1048576.0, $in, $g * $x) }
        [int]$want = 1; if ($timed) { $want = 0 }; [BonsaiRecord]::PutWord($in, $groups * $x + 4, $want); [BonsaiRecord]::PutWord($in, $groups * $x + 8, $number); [BonsaiRecord]::PutWord($in, $groups * $x + 12, $ahead); [string[]]$names = [string[]]@('one', 'two', 'three', 'four'); [string]$library = "${form}line$($names[$groups - 1])"
        [string]$said = [BonsaiFixture]::Write($out, $in, $all, $library, [LineCall]::Output($groups)); [BonsaiFixture]::Expected($out, $csv, "$number,$groups,", [LineCall]::Digests, $timed); return $said
    }
    # The same for FeedSlices.Program.ps1's line: x1 in strips, and the weights in its own order
    static [string] Slices([string]$weights, [string]$values, [string]$out, [string]$csv, [int]$number, [int]$groups, [int]$ahead, [bool]$timed, [int]$threads) {
        $null = [BonsaiFixture]::Feed($weights, $values, $out, '', $number, $groups, $true, $ahead, $timed, $threads); [string]$inAt = [IO.Path]::Combine($out, 'check-in.bin'); [byte[]]$rows = [IO.File]::ReadAllBytes($inAt); [byte[]]$in = [byte[]]$rows.Clone(); [FeedSlices]::Turn($rows, 0, $in, 0, 64 * $groups, $false)
        [byte[]]$all = [FeedSlices]::Record([IO.File]::ReadAllBytes([IO.Path]::Combine($out, 'check-tables.bin')), 4096); [string[]]$names = [string[]]@('one', 'two', 'three', 'four')
        [string]$said = [BonsaiFixture]::Write($out, $in, $all, "slices$($names[$groups - 1])", [LineCall]::Output($groups)); [BonsaiFixture]::Expected($out, $csv, "$number,$groups,", [LineCall]::Digests, $timed); return $said
    }
}

# A fixture's call in QEMU, and what it is held against
class BonsaiCheck {
    [string]$Qemu = 'qemu-hexagon'; [int]$Seconds = 280; [uint32]$Noise = 88675123; [int]$Threads; [bool]$Deep; [bool]$Touch; [bool]$Stall; [bool]$Late; [bool]$Turned; [bool]$Early
    # of the last call: what it is, its output, and what was given from the cache on, as the program left it
    [string]$Library; [string]$Part; [int]$Groups; [int]$First; [int]$Digests; [int]$CacheAt; [byte[]]$In; [byte[]]$Given; [byte[]]$All; [Collections.Generic.List[string]]$Said
    BonsaiCheck([int]$Threads) { $this.Threads = $Threads; $this.Said = [Collections.Generic.List[string]]::new() }
    [int] Word([int]$at) { return [BitConverter]::ToInt32($this.All, $at) }
    # $cache takes the place of the keys and values that the fixture has, or is empty
    [void] Call([string]$folder, [byte[]]$cache) {
        [string[]]$about = [IO.File]::ReadAllText([IO.Path]::Combine($folder, 'check-run.txt')).Split(' '); $this.Library = $about[0]; $this.In = [IO.File]::ReadAllBytes([IO.Path]::Combine($folder, 'check-in.bin')); $this.Given = [IO.File]::ReadAllBytes([IO.Path]::Combine($folder, 'check-tables.bin'))
        [StepProgram]$program = $null; $this.Digests = [LineCall]::Digests; $this.Part = ''; $this.Groups = 1; [int]$output = [int]::Parse($about[3])
        if ($this.Library -ceq 'attnline') { $this.Part = 'line'; $this.Groups = 2; [AttentionLineProgram]$heads = [AttentionLineProgram]::new(8388608, $true, $this.Stall, $this.Late, $this.Touch, $this.Deep); $heads.Build(); $program = $heads; $this.First = [AttentionLine]::Stacks(0); $this.Digests = [AttentionLine]::Digests; $output += 16384 }
        elseif ($this.Library -ceq 'attnlayer') { $this.Part = 'layer'; $this.Groups = 2; [AttentionLayerProgram]$both = [AttentionLayerProgram]::new(8388608, $true, $this.Deep, 8, $this.Turned, 0, $this.Early); $both.Build(); $program = $both; $this.First = [AttentionLayer]::Second($true) + [LineCall]::Stacks(2, 0); $this.Digests = [AttentionLayer]::Digests; $output = [AttentionLayer]::Output($true) }
        elseif ($this.Library.StartsWith('attn')) { $this.Part = 'whole'; if ($this.Library -ceq 'attnhalf') { $this.Part = 'half' } elseif ($this.Library -ceq 'attnfeed') { $this.Part = 'feed' }; [AttentionCallProgram]$layer = [AttentionCallProgram]::new($this.Part, $true, $this.Stall, $this.Late); $layer.Build(); $program = $layer; $this.First = [AttentionCall]::Stacks(0); $this.Digests = [AttentionCall]::Digests }
        else { if ($this.Library.StartsWith('turn')) { $this.Turned = $true; $this.Deep = $true }; if ($this.Library.EndsWith('two')) { $this.Groups = 2 } elseif ($this.Library.EndsWith('three')) { $this.Groups = 3 } elseif ($this.Library.EndsWith('four')) { $this.Groups = 4 }; $output += 16384; $this.First = [LineCall]::Stacks($this.Groups, 0)
            if ($this.Library.StartsWith('slices')) { [FeedSlicesProgram]$strips = [FeedSlicesProgram]::new($this.Groups, 8388608, $true, $this.Stall, $this.Late, $this.Touch); $strips.Build(); $program = $strips } else { [FeedLineProgram]$feed = [FeedLineProgram]::new($this.Groups, 4, 8, 4, 8388608, $true, $this.Stall, $this.Late, $this.Touch, $this.Deep); if ($this.Turned) { $feed.Transform(8388608) }; $feed.Build(); $program = $feed } }
        $this.CacheAt = $this.Given.Length; if ($this.Part) { $this.CacheAt = 4096 * [BitConverter]::ToInt32($this.In, $this.Groups * [FeedCall]::XBytes + 12) }; if ($cache.Length) { $cache.CopyTo($this.Given, $this.CacheAt) }
        [ProgramRunner]$runner = [ProgramRunner]::new($folder, $this.Qemu, $this.Seconds, $this.Noise); $this.All = $runner.Run($program, $this.In, $this.Given, $output, $this.First, $this.CacheAt); [int]$done = $this.Word(44); [int]$right = 1; if ($this.Stall) { $right = 2 }
        if ($done -ne $right) { throw "$($this.Library): done says $done and not $right, wait $($this.Word(176))." }; $this.Said.Add("$($this.Library), layer $($this.Word(180)): $([int]$runner.Took) s in QEMU, $($runner.CodeBytes) bytes of program"); if ($this.Stall) { $this.Said.Add("the copies stopped, wait $($this.Word(176)) gave up, and all threads left") }
        # x in strips: to rows, for whoever compares
        if ($this.Library.StartsWith('slices')) { [int]$x = $this.Groups * [FeedCall]::XBytes; [byte[]]$rows = [byte[]]$this.In.Clone(); [FeedSlices]::Turn($rows, 0, $this.In, 0, 64 * $this.Groups, $true); $rows = [byte[]]$this.All.Clone(); [FeedSlices]::Turn($rows, $this.First - $x, $this.All, $this.First - $x, 64 * $this.Groups, $true) }
    }
    [byte[]] Cache() { [byte[]]$made = [byte[]]::new($this.All.Length - $this.First); [Array]::Copy($this.All, $this.First, $made, 0, $made.Length); return $made }
    # the digests as lines of step, hand and digest, as the committed files have them behind what says which call it was
    [string[]] Lines() {
        [Collections.Generic.List[string]]$made = [Collections.Generic.List[string]]::new()
        for ([int]$n = 0; $n -lt 4 * $this.Digests; $n++) { [int]$some = 0; for ([int]$i = 0; $i -lt 128; $i++) { $some = $some -bor $this.All[4096 + 128 * $n + $i] }; if ($some) { $made.Add("$($n -shr 2),$($n -band 3),$([Convert]::ToHexString($this.All, 4096 + 128 * $n, 16))") } }; return $made.ToArray()
    }
    # against the lines of a committed file that begin so; with $write they take their place there
    [void] Hold([string]$csv, [string]$begins, [bool]$write) {
        [string[]]$is = $this.Lines(); [Collections.Generic.List[string]]$was = [Collections.Generic.List[string]]::new(); [Collections.Generic.List[string]]$rest = [Collections.Generic.List[string]]::new(); foreach ($line in [IO.File]::ReadAllLines($csv)) { if ($line.StartsWith($begins, [StringComparison]::Ordinal)) { $was.Add($line.Substring($begins.Length)) } else { $rest.Add($line) } }
        if ($write) { foreach ($line in $is) { $rest.Add($begins + $line) }; [IO.File]::WriteAllLines($csv, $rest.ToArray()); $this.Said.Add("$($is.Length) digests written"); return }
        if ($was.Count -ne $is.Length) { throw "$($this.Library): $($is.Length) digests, and $($was.Count) are committed." }; for ([int]$n = 0; $n -lt $is.Length; $n++) { if ($is[$n] -cne $was[$n]) { throw "$($this.Library): not the committed digest, $($is[$n]) for $($was[$n])" } }; $this.Said.Add("the same $($is.Length) digests as committed")
    }
    # Every 64 rows against exact arithmetic on the same input. $exact has the keys and values from before. Limits, set before the first program ran: 3 % relative RMS, and no number off by more than 10 % of its row's largest
    [void] Near([ExactLayer]$exact, [int]$past) {
        [int]$x = [FeedCall]::XBytes; [int]$to = $this.First - $this.Groups * $x; [double[]]$ones = [double[]]::new(64); for ([int]$i = 0; $i -lt 64; $i++) { $ones[$i] = [Math]::Pow(2, -20) }; if ($this.Word(180) -ne $exact.Number) { throw "The program ran layer $($this.Word(180)), not $($exact.Number)." }
        for ([int]$g = 0; $g -lt $this.Groups; $g++) {
            [double[]]$from = [AttentionPlain]::Numbers($this.In, $g * $x, 64, 5120, 20480, $ones); [double[]]$want = $from; if ($this.Part -and $this.Part -cne 'feed') { $want = $exact.Heads($want, $past + 64 * $g) }; if (!$this.Part -or $this.Part -ceq 'whole' -or $this.Part -ceq 'layer' -or $this.Part -ceq 'feed') { $want = $exact.Forward($want) }
            [double[]]$got = [AttentionPlain]::Numbers($this.All, $to + $g * $x, 64, 5120, 20480, $ones); [double[]]$minus = [double[]]::new($from.Length); for ([int]$i = 0; $i -lt $from.Length; $i++) { $minus[$i] = -$from[$i] }; [double[]]$adds = [BonsaiPlain]::Off([BonsaiPlain]::Plus($want, $minus), [BonsaiPlain]::Plus($got, $minus), 5120)
            $this.Judge("rows $(64 * $g) on, $past before", $want, $got, 5120, "; $((100 * $adds[0]).ToString('0.00')) % of what the call adds")
        }
    }
    [void] Judge([string]$what, [double[]]$want, [double[]]$got, [int]$width, [string]$more) {
        [double[]]$off = [BonsaiPlain]::Off($want, $got, $width); [string]$line = "$what`: $((100 * $off[0]).ToString('0.000')) % off exact, the worst number $((100 * $off[1]).ToString('0.00')) % of its row's largest$more"; if ($off[0] -gt 0.03 -or $off[1] -gt 0.10) { throw "Too far from exact. $line" }; $this.Said.Add($line)
    }
    # the keys and values that the fixture had, as the exact layer wants them
    [ExactLayer] Exact([TensorModel]$file) {
        [int]$number = $this.Word(180); [ExactLayer]$made = [ExactLayer]::new($file, $number, $this.Threads); if (!$this.Part -or $this.Part -ceq 'feed') { return $made }; [int]$behind = $this.Groups * [FeedCall]::XBytes; $made.Room = 128 * [BitConverter]::ToInt32($this.In, $behind + 16)
        $made.Keys_ = [double[]]::new(1024 * $made.Room); $made.Values_ = [double[]]::new(1024 * $made.Room); [AttentionCallPlain]::Kept($this.Given, $this.CacheAt, $made.Room, $this.Past(), [Math]::Pow(2, [BonsaiRecord]::Bits($number)), $made.Keys_, $made.Values_); return $made
    }
    [int] Past() { if ($this.Part) { return [BitConverter]::ToInt32($this.In, $this.Groups * [FeedCall]::XBytes) }; return 0 }
    # Blocks in a row, each on nothing but what the program itself left, from a cache full of noise, against the exact layer on exact keys and values; and then what was kept. $part is line, layer, half or whole
    [void] Chain([string]$weights, [string]$values, [string]$folder, [int]$number, [string]$part, [int]$blocks) {
        [TensorModel]$file = [Safetensors]::Open($weights); [int]$rows = 64; if ($part -ceq 'line' -or $part -ceq 'layer') { $rows = 128 }; [ExactLayer]$exact = [ExactLayer]::new($file, $number, $this.Threads); $exact.Room = 512; $exact.Keys_ = [double[]]::new(524288); $exact.Values_ = [double[]]::new(524288); [byte[]]$held = [byte[]]::new(2097152); [ProgramRunner]::Fill($held, 521288629)
        for ([int]$n = 0; $n -lt $blocks; $n++) { $null = [BonsaiFixture]::Attention($weights, $values, $folder, '', $number, [int[]]::new(0), ($n -band 1), $rows * $n, $part, 0, $false, 0, 512, $this.Threads); $this.Call($folder, $held); $this.Near($exact, $rows * $n); $held = $this.Cache() }
        [double[]]$keys = [double[]]::new(524288); [double[]]$values_ = [double[]]::new(524288); [AttentionCallPlain]::Kept($held, 0, 512, $rows * $blocks, [Math]::Pow(2, [BonsaiRecord]::Bits($number)), $keys, $values_); $this.Judge('the keys that were kept', $exact.Keys_, $keys, 256, ''); $this.Judge('the values that were kept', $exact.Values_, $values_, 256, ''); $file.Close()
    }
}
