# The files of the end's call (EndCall.Program.ps1), as PowerML's experiments/ring-stream/RingStream.Check.Host.ps1 reads them, and the same call in QEMU held against the committed bytes and against exact arithmetic. PSC compiles it behind Records.ps1,
# Fixtures.ps1 and Ends.Arithmetic.ps1.
#
# The rows are the last ones of what layer 3 gives in PowerML's layer reference, so that no whole model has to run on the PC first: the words that come out mean nothing, and every step is the same.

# made-up tiles on many threads
class EndThread {
    [int]$Me; [int]$Of; [byte[]]$Given; [string]$Fault = ''
    static [void] Begin([object]$given) { [EndThread]$one = [EndThread]$given; try { [EndsPlain]::Made([uint32]2463534242, $one.Given, [EndCall]::Stream, [EndCall]::Tiles, [EndCall]::Sets, $one.Me, $one.Of) } catch [Exception] { $one.Fault = $_.Exception.Message } }
    static [void] Run([byte[]]$given, [int]$threads) {
        [Threading.ParameterizedThreadStart]$begin = [EndThread]::Begin; [EndThread[]]$each = [EndThread[]]::new($threads); [Threading.Thread[]]$others = [Threading.Thread[]]::new($threads)
        for ([int]$n = 0; $n -lt $threads; $n++) { [EndThread]$one = [EndThread]::new(); $one.Me = $n; $one.Of = $threads; $one.Given = $given; $each[$n] = $one; $others[$n] = [Threading.Thread]::new($begin); $others[$n].Start($one) }
        for ([int]$n = 0; $n -lt $threads; $n++) { $others[$n].Join() }; for ([int]$n = 0; $n -lt $threads; $n++) { if ($each[$n].Fault) { throw $each[$n].Fault } }
    }
}

class EndFixture {
    static [int] $Written = 42112   # the digests, the lists and the units: all that is compared, from byte 4,096 of the output on
    # A ternary table with one power of two for all its steps: a step is a whole number times 2^(Unit - 25), and a sum of the chip's is worth 2^(Unit - 25) times what a code is
    static [BonsaiMatrix] Table([TensorModel]$file, [string]$name, [int]$threads) {
        [Tensor]$t = $file.Find("$name.weight"); [BonsaiMatrix]$m = [BonsaiMatrix]::new(); $m.Name = $name; $m.Outputs = [int]$t.Dimensions[0]; $m.Across = [int]$t.Dimensions[1]; $m.Raw = [byte[]]::new([int]$t.Length); $m.Signs = [byte[]]::new(0)
        for ([long]$from = 0; $from -lt $t.Length; $from += 67108864L) { [int]$part = [int][Math]::Min(67108864L, $t.Length - $from); [Array]::Copy($t.Bytes($from, $part), 0L, $m.Raw, $from, [long]$part) }
        $m.S = [BonsaiPlain]::Scales($m.Raw, $m.Outputs * $m.Across); $m.Least = [int[]]::new($m.Outputs); $null = [BonsaiPlain]::Least($m.S, $m.Across, $m.Least); $m.Unit = $m.Least[0]; foreach ($one in $m.Least) { $m.Unit = [Math]::Min($m.Unit, $one) }; for ([int]$n = 0; $n -lt $m.Outputs; $n++) { $m.Least[$n] = $m.Unit }
        [double]$most = 0.0; foreach ($one in $m.S) { $most = [Math]::Max($most, $one) }; if ([Math]::ScaleB($most, 25 - $m.Unit) -gt 32767.0) { throw "The steps of $name do not fit 16 bits." }
        $m.T = [sbyte[]]::new([long]$m.Outputs * 128 * $m.Across); [RecordThread]::Run(0, $threads, $m, $null, $null, $null); $m.Raw = [byte[]]::new(0); return $m
    }
    # The small tables: the norm's largest gain as the kernel wants it, what 1 in a sum is worth over what a code is, the matrix unit's output columns, and the gains with the transform's signs
    static [void] Small([byte[]]$given, [double[]]$gains, [double[]]$signs, [int]$unit) {
        [hashtable]$s = [EndCall]::Small(); [double[]]$g = [double[]]::new(5120); [double]$top = 0.0; for ([int]$i = 0; $i -lt 5120; $i++) { $g[$i] = $gains[$i] * $signs[$i]; $top = [Math]::Max($top, [Math]::Abs($g[$i])) }; [AttentionPlain]::PutHalves($g, 32767 / $top, $given, [int]$s.Gains)
        [BonsaiRecord]::PutFloat($given, 0, $top * 32768 / 32767 / 32); [BonsaiRecord]::PutFloat($given, 4, [Math]::Pow(2, $unit - 25)); [int]$at = [int]$s.Columns; foreach ($e in [int[]]@(24, 16, 8, 1)) { for ([int]$column = 0; $column -lt 32; $column++) { [BonsaiRecord]::PutWord($given, $at + 4 * $column, $e -shl 10) }; $at += 256 }
    }
    static [double[]] Signs([TensorModel]$file) { [byte[]]$t = $file.Find('signs.5120').Bytes(0, 5120); [double[]]$made = [double[]]::new(5120); for ([int]$i = 0; $i -lt 5120; $i++) { $made[$i] = 1.0; if ($t[$i] -gt 127) { $made[$i] = -1.0 } }; return $made }
    static [double[]] Gains([TensorModel]$file) { return [BonsaiPlain]::Wide($file.Find('model.language_model.norm.weight').Floats(0, 5120)) }
    # What stays mapped: the small tables and the tiles in the order in which the program takes them
    static [byte[]] Given([TensorModel]$file, [int]$threads) {
        [byte[]]$made = [byte[]]::new([EndCall]::GivenBytes()); [BonsaiMatrix]$m = [EndFixture]::Table($file, 'lm_head', $threads); [EndFixture]::Small($made, [EndFixture]::Gains($file), [EndFixture]::Signs($file), $m.Unit); [int[][]]$work = [int[][]]::new([EndCall]::Tiles)
        for ([int]$k = 0; $k -lt $work.Length; $k++) { [int]$at = [EndCall]::Stream + [EndCall]::RingBytes * $k; $work[$k] = [int[]]@(0, ([EndCall]::Quarter * ($k -band 3) + 32 * ($k -shr 2)), 0, [EndCall]::Sets, $at, ($at + 1024 * [EndCall]::Sets)) }
        [RecordThread]::Run(3, $threads, $null, [BonsaiMatrix[]]@($m), $work, $made); return $made
    }
    # What changes from call to call: rows of x in parts of 2^-20, every seventh token of the first 7,000 as written before, and a penalty of 1.5
    static [byte[]] Input([byte[]]$x, [int]$first, [int]$rows, [bool]$timed) {
        [byte[]]$made = [byte[]]::new([EndCall]::InBytes); [Buffer]::BlockCopy($x, 20480 * $first, $made, 0, 20480 * $rows); for ([int]$n = 0; $n -lt 1000; $n++) { [EndsPlain]::Bit([EndCall]::Said(7 * $n), $made, [EndCall]::XBytes) }
        [int]$at = [EndCall]::XBytes + [EndCall]::SaidBytes; [int]$want = 1; if ($timed) { $want = 0 }; [BonsaiRecord]::PutWord($made, $at, $want); [BonsaiRecord]::PutWord($made, $at + 4, $rows); for ([int]$r = 0; $r -lt 4; $r++) { [BonsaiRecord]::PutFloat($made, $at + 16 + 4 * $r, 1.5) }; return $made
    }
    static [byte[]] Rows([string]$values) { [byte[]]$made = [byte[]]::new(1310720); $null = [AttentionPlain]::PutNumbers([BonsaiFixture]::Numbers([IO.Path]::Combine($values, 'layer3/block0/exact/x2.f32')), 1048576.0, $made, 0); return $made }
    # Weights, gains, signs and a row made up from fixed numbers, in the real sizes, for a phone far from the weights
    static [byte[][]] MadeUp([bool]$timed, [int]$threads) {
        [Random]$random = [Random]::new(20270101); [double[]]$gains = [double[]]::new(5120); [double[]]$signs = [double[]]::new(5120); for ([int]$i = 0; $i -lt 5120; $i++) { $gains[$i] = 0.5 + 1.5 * $random.NextDouble(); $signs[$i] = -1.0; if ($random.Next(2)) { $signs[$i] = 1.0 } }
        [byte[]]$given = [byte[]]::new([EndCall]::GivenBytes()); [EndFixture]::Small($given, $gains, $signs, 5); [EndThread]::Run($given, $threads); [byte[]]$x = [byte[]]::new(20480); for ([int]$i = 0; $i -lt 5120; $i++) { [BonsaiRecord]::PutWord($x, 4 * $i, $random.Next(-4194304, 4194305)) }
        [byte[][]]$made = [byte[][]]::new(2); $made[0] = [EndFixture]::Input($x, 0, 1, $timed); $made[1] = $given; return $made
    }
    # what the phone has to give, from the committed file's lines: rows, what, where, bytes. $what is 1, 4 or made; a timed call asks for no digests, and its lists are still compared
    static [byte[]] Expected([string]$csv, [string]$what, [bool]$timed) {
        [byte[]]$made = [byte[]]::new([EndFixture]::Written); [int]$found = 0
        foreach ($line in [IO.File]::ReadAllLines($csv)) { [string[]]$one = $line.Split(','); if ($one[0] -cne $what -or ($timed -and $one[1] -ceq 'digest')) { continue }; [Convert]::FromHexString($one[3]).CopyTo($made, [int]::Parse($one[2])); $found++ }; if (!$found) { throw "$csv has nothing for $what." }; return $made
    }
    # $rows 1 or 4; 0 for what is made up
    static [string] Write([string]$weights, [string]$values, [string]$out, [string]$csv, [int]$rows, [bool]$timed, [int]$threads) {
        [byte[]]$in = $null; [byte[]]$given = $null; [string]$what = "$rows"; if (!$rows) { $what = 'made'; [byte[][]]$both = [EndFixture]::MadeUp($timed, $threads); $in = $both[0]; $given = $both[1] }
        else { [TensorModel]$file = [Safetensors]::Open($weights); $given = [EndFixture]::Given($file, $threads); $file.Close(); $in = [EndFixture]::Input([EndFixture]::Rows($values), 60, $rows, $timed) }
        [string]$said = [BonsaiFixture]::Write($out, $in, $given, 'endcall', [EndCall]::OutBytes()); if ($csv) { [IO.File]::WriteAllBytes([IO.Path]::Combine($out, 'check-expected.bin'), [EndFixture]::Expected($csv, $what, $timed)) }; return $said
    }
}

# A fixture's call in QEMU, and what it is held against
class EndCheck {
    [string]$Qemu = 'qemu-hexagon'; [int]$Seconds = 1500; [uint32]$Noise = 362436069; [int]$Threads; [bool]$Late; [bool]$Stall; [bool]$Slow; [byte[]]$In; [byte[]]$All; [int]$Rows; [Collections.Generic.List[string]]$Said
    EndCheck([int]$Threads) { $this.Threads = $Threads; $this.Said = [Collections.Generic.List[string]]::new() }
    [void] Call([string]$folder) {
        $this.In = [IO.File]::ReadAllBytes([IO.Path]::Combine($folder, 'check-in.bin')); [byte[]]$given = [IO.File]::ReadAllBytes([IO.Path]::Combine($folder, 'check-tables.bin')); $this.Rows = [BitConverter]::ToInt32($this.In, [EndCall]::XBytes + [EndCall]::SaidBytes + 4)
        [EndCallProgram]$program = [EndCallProgram]::new($true, $this.Stall, $this.Late, $this.Slow, 20); $program.Build(); [ProgramRunner]$runner = [ProgramRunner]::new($folder, $this.Qemu, $this.Seconds, $this.Noise); $this.All = $runner.Run($program, $this.In, $given, [EndCall]::OutBytes(), 4096 + [EndFixture]::Written, $given.Length)
        [int]$done = [BitConverter]::ToInt32($this.All, 44); [int]$quit = [BitConverter]::ToInt32($this.All, 176); [int]$right = 1; if ($this.Stall) { $right = 2 }; if ($done -ne $right) { throw "endcall: done says $done and not $right, wait $quit." }; $this.Said.Add("endcall, $($this.Rows) rows: $([int]$runner.Took) s in QEMU, $($runner.CodeBytes) bytes of program"); if ($this.Stall) { $this.Said.Add("the copies stopped, wait $quit gave up, and all threads left") }
    }
    # all bytes that are compared, those between the digests and the lists too, which stay zeros
    [void] Hold([string]$csv, [string]$what) {
        [byte[]]$want = [EndFixture]::Expected($csv, $what, $false); [int]$wrong = 0; [int]$first = -1; for ([int]$i = 0; $i -lt $want.Length; $i++) { if ($want[$i] -ne $this.All[4096 + $i]) { $wrong++; if ($first -lt 0) { $first = $i } } }; if ($wrong) { throw "endcall: $wrong of $($want.Length) bytes are not the committed ones, the first at $first." }; $this.Said.Add("the same $($want.Length) bytes as committed: digests, lists, penalties")
    }
    # The lists against the logits of exact arithmetic on the same rows. Limits, set before the first run as Test-Ends.ps1 had them: no number off by more than 10 % of its row's largest, and the likeliest word the same where the exact first is more
    # than 0.25 ahead of its second
    [void] Near([TensorModel]$file) {
        [double[]]$ones = [double[]]::new(64); for ([int]$i = 0; $i -lt 64; $i++) { $ones[$i] = [Math]::Pow(2, -20) }; [byte[]]$whole = [byte[]]::new(1310720); for ([int]$r = 0; $r -lt 64; $r++) { [Buffer]::BlockCopy($this.In, 20480 * ($r % $this.Rows), $whole, 20480 * $r, 20480) }
        [double[]]$z = [BonsaiPlain]::Spin([BonsaiPlain]::Norm([AttentionPlain]::Numbers($whole, 0, 64, 5120, 20480, $ones), [EndFixture]::Gains($file), 1.0 / 5120), [EndFixture]::Signs($file)); [ExactLayer]$exact = [ExactLayer]::new($file, 0, $this.Threads); [BonsaiMatrix]$m = [EndFixture]::Table($file, 'lm_head', $this.Threads)
        $exact.Across = [BonsaiPlain]::About($z); $exact.Sums = [double[]]::new(64 * $m.Outputs); [RecordThread]::Run(4, $this.Threads, $m, $null, $null, $null, $exact)
        for ([int]$r = 0; $r -lt $this.Rows; $r++) {
            [double]$most = 0.0; [int]$best = -1; [double]$top = -1e30; [double]$second = -1e30; for ([int]$i = 0; $i -lt $m.Outputs; $i++) { [double]$v = $exact.Sums[$r * $m.Outputs + $i]; $most = [Math]::Max($most, [Math]::Abs($v)); if ($i -lt 7000 -and $i % 7 -eq 0) { $v -= 1.5 }; if ($v -gt $top) { $second = $top; $top = $v; $best = $i } elseif ($v -gt $second) { $second = $v } }
            [double]$unit = [BitConverter]::ToSingle($this.All, [EndCall]::Lists + 1024 + 8 * $r); [double]$worst = 0.0; [int]$its = -1
            for ([int]$q = 0; $q -lt 20; $q++) { [long]$key = [BitConverter]::ToInt64($this.All, [EndCall]::Lists + 256 * $r + 8 * $q); [int]$place = [EndKernels]::KeyPlace($key); if (!$q) { $its = $place }; [double]$is = $exact.Sums[$r * $m.Outputs + $place]; if ($place -lt 7000 -and $place % 7 -eq 0) { $is -= 1.5 }; $worst = [Math]::Max($worst, [Math]::Abs([EndKernels]::KeySum($key) * $unit - $is) / $most) }
            [string]$line = "row $r`: the likeliest is token $its, exact $best, $(($top - $second).ToString('0.00')) ahead; its 20 logits are off by $((100 * $worst).ToString('0.00')) % of the row's largest at most"; if ($worst -gt 0.10 -or ($top - $second -gt 0.25 -and $its -ne $best)) { throw "Too far from exact. $line" }; $this.Said.Add($line)
        }
    }
}
