# What Bonsai 2.5 27B's one-call programs are given: a layer's small tables and weights in the order in which its program reads them, each weight once, and the input. PSC compiles it with the programs, on its Safetensors reader
# and its kernels, and with the three files of plain arithmetic in PowerML (New-ProgramAssembly.ps1 -Records): experiments/bonsai-layer-reference/Layer.Arithmetic.ps1 (BonsaiPlain), and experiments/bonsai-attention's
# Attention.Arithmetic.ps1 (AttentionPlain) and AttentionCall.Arithmetic.ps1 (AttentionCallPlain).

# One of the checkpoint's ternary matrices: a step for each 128 weights, and the weights as -1, 0 and 1
class BonsaiMatrix {
    [string]$Name; [int]$Outputs; [int]$Across; [byte[]]$Raw; [double[]]$S; [int[]]$Least; [int]$Unit; [sbyte[]]$T
    # for weights in 8 bits with the steps inside: each output's largest step, the length of its weights, its word for the unit and the scale in it, and what 1 is worth in the sums of each group of outputs that share a unit
    [double[]]$Top; [double[]]$Long; [int[]]$Words; [double[]]$Scales; [double[]]$One; [byte[]]$Signs; [int]$Sets
}

# A part of the work on many threads: with Job 0 a matrix' weights, 1 the lengths of its outputs, 2 tiles of 8-bit weights, 3 tiles with powers of two; and for the exact answer 4 a matrix times 64 rows, 5 what the 24 heads read
class RecordThread {
    [int]$Job; [int]$Me; [int]$Of; [BonsaiMatrix]$Matrix; [BonsaiMatrix[]]$All; [int[][]]$Work; [byte[]]$Given; [string]$Fault; [ExactLayer]$Exact
    [void] Go() {
        [BonsaiMatrix]$m = $this.Matrix; if ($this.Job -ge 4) { $this.Exact.Part($this.Job, $m, $this.Me, $this.Of); return }
        if ($this.Job -lt 2) {
            [int]$a = [int][Math]::Floor([double]$m.Outputs * $this.Me / $this.Of); [int]$b = [int][Math]::Floor([double]$m.Outputs * ($this.Me + 1) / $this.Of)
            if ($this.Job -eq 0) { [BonsaiPlain]::Codes($m.Raw, $m.Across, $m.T, $a, $b) } else { [AttentionCallPlain]::Lengths($m.T, $m.S, $m.Top, $m.Across, $m.Sets, $a, $b, $m.Long) }; return
        }
        for ([int]$i = $this.Me; $i -lt $this.Work.Length; $i += $this.Of) {
            [int[]]$one = $this.Work[$i]; $m = $this.All[$one[0]]
            if ($this.Job -eq 2) { [AttentionCallPlain]::ByteTile($m.T, $m.S, $m.Top, $m.Words, $m.Scales, $m.Across, $one[1], $one[2], $one[3], $one[4], $this.Given, $one[5], $one[6], $one[7], $true, $m.Signs) }
            else { [AttentionCallPlain]::Tile($m.T, $m.S, $m.Least, $m.Across, $one[1], $one[2], $one[3], $this.Given, $one[4], $one[5]) }
        }
    }
    static [void] Begin([object]$given) { [RecordThread]$one = [RecordThread]$given; try { $one.Go() } catch [Exception] { $one.Fault = $_.Exception.Message } }
    static [void] Run([int]$job, [int]$threads, [BonsaiMatrix]$matrix, [BonsaiMatrix[]]$all, [int[][]]$work, [byte[]]$given) { [RecordThread]::Run($job, $threads, $matrix, $all, $work, $given, $null) }
    static [void] Run([int]$job, [int]$threads, [BonsaiMatrix]$matrix, [BonsaiMatrix[]]$all, [int[][]]$work, [byte[]]$given, [ExactLayer]$exact) {
        [Threading.ParameterizedThreadStart]$begin = [RecordThread]::Begin; [RecordThread[]]$each = [RecordThread[]]::new($threads); [Threading.Thread[]]$others = [Threading.Thread[]]::new($threads)
        for ([int]$n = 0; $n -lt $threads; $n++) {
            [RecordThread]$one = [RecordThread]::new(); $one.Job = $job; $one.Me = $n; $one.Of = $threads; $one.Matrix = $matrix; $one.All = $all; $one.Work = $work; $one.Given = $given; $one.Exact = $exact; $one.Fault = ''; $each[$n] = $one
            $others[$n] = [Threading.Thread]::new($begin); $others[$n].Start($one)
        }
        for ([int]$n = 0; $n -lt $threads; $n++) { $others[$n].Join() }; for ([int]$n = 0; $n -lt $threads; $n++) { if ($each[$n].Fault) { throw $each[$n].Fault } }
    }
}

# The halves in double precision, 64 rows at a time, for the answer that a program's is held against
class ExactLayer {
    [TensorModel]$File; [int]$Number; [int]$Threads; [double[]]$Across; [double[]]$Sums; [int]$Before; [int]$Room; [double[]]$Keys_; [double[]]$Values_; [double[]]$Asks; [double[]]$Gains; [double[]]$Turned; [double[]]$Shares; [double[]]$Read; [double[]]$E
    ExactLayer([TensorModel]$File, [int]$Number, [int]$Threads) { $this.File = $File; $this.Number = $Number; $this.Threads = $Threads }
    [void] Part([int]$job, [BonsaiMatrix]$m, [int]$me, [int]$of) {
        if ($job -eq 4) { [BonsaiPlain]::Ternary($m.T, $m.S, $m.Outputs, 128 * $m.Across, $this.Across, $this.Sums, [int][Math]::Floor([double]$m.Outputs * $me / $of), [int][Math]::Floor([double]$m.Outputs * ($me + 1) / $of)); return }
        for ([int]$h = $me; $h -lt 24; $h += $of) { [BonsaiPlain]::Look($h, $this.Asks, $this.Gains, $this.Keys_, $this.Values_, $this.Before, $this.Room, $this.Turned, $this.Shares, $this.Read, $this.E) }
    }
    [double[]] Times([string]$name, [double[]]$x) { [BonsaiMatrix]$m = [BonsaiRecord]::Matrix($this.File, $this.Number, $name, $this.Threads); $this.Across = [BonsaiPlain]::About($x); $this.Sums = [double[]]::new(64 * $m.Outputs); [RecordThread]::Run(4, $this.Threads, $m, $null, $null, $null, $this); return $this.Sums }
    [double[]] Norm([string]$name, [int]$width) { return [BonsaiPlain]::Wide($this.File.Find("model.language_model.layers.$($this.Number).$name.weight").Floats(0, $width)) }
    [double[]] Spin([double[]]$x, [int]$width) { [byte[]]$t = $this.File.Find("signs.$width").Bytes(0, $width); [double[]]$signs = [double[]]::new($width); for ([int]$i = 0; $i -lt $width; $i++) { $signs[$i] = 1.0; if ($t[$i] -gt 127) { $signs[$i] = -1.0 } }; return [BonsaiPlain]::Spin($x, $signs) }
    # x to x1. The keys and values before these rows are in Keys_ and Values_, and these rows' own are added to them
    [double[]] Heads([double[]]$x, [int]$past) {
        $this.Before = $past; [double[]]$z = $this.Spin([BonsaiPlain]::Norm($x, $this.Norm('input_layernorm', 5120), 1.0 / 5120), 5120); [double[]]$new = $this.Times('self_attn.k_proj', $z); [double[]]$newValues = $this.Times('self_attn.v_proj', $z); $this.Asks = $this.Times('self_attn.q_proj', $z); [double[]]$keyGains = $this.Norm('self_attn.k_norm', 256)
        for ([int]$h = 0; $h -lt 4; $h++) { [BonsaiPlain]::Keep($h, $new, $keyGains, $past, $this.Room, $this.Keys_); [BonsaiPlain]::KeepValues($h, $newValues, $past, $this.Room, $this.Values_) }
        $this.Gains = $this.Norm('self_attn.q_norm', 256); $this.Turned = [double[]]::new(393216); $this.Shares = [double[]]::new(1536 * $this.Room); $this.Read = [double[]]::new(393216); $this.E = [double[]]::new(393216); [RecordThread]::Run(5, $this.Threads, $null, $null, $null, $null, $this)
        return [BonsaiPlain]::Plus($x, $this.Times('self_attn.o_proj', $this.Spin($this.E, 6144)))
    }
    # x1 to x2
    [double[]] Forward([double[]]$x1) {
        [double[]]$z = $this.Spin([BonsaiPlain]::Norm($x1, $this.Norm('post_attention_layernorm', 5120), 1.0 / 5120), 5120); [double[]]$gate = $this.Times('mlp.gate_proj', $z); [double[]]$up = $this.Times('mlp.up_proj', $z)
        return [BonsaiPlain]::Plus($x1, $this.Times('mlp.down_proj', $this.Spin([BonsaiPlain]::Gate($gate, $up), 17408)))
    }
}

class BonsaiRecord {
    # How many of a kept value's 16 bits stand behind the point, layer 3 first: the largest number that fits is 32,767 over 2 to that, and a larger one is kept as that
    static [int[]] $ValueBits = [int[]]@(10, 9, 9, 9, 9, 9, 8, 8, 8, 8, 8, 8, 8, 7, 6, 6)
    static [int] Bits([int]$number) { return [BonsaiRecord]::ValueBits[$number -shr 2] }

    # A matrix with its powers of two. Attention: each output has its own, and Align takes them to the largest. Feed forward: one for the whole matrix, the smallest, so that there is nothing to align; the steps still fit 16 bits
    static [BonsaiMatrix] Matrix([TensorModel]$file, [int]$number, [string]$name, [int]$threads) {
        [Tensor]$t = $file.Find("model.language_model.layers.$number.$name.weight"); [BonsaiMatrix]$m = [BonsaiMatrix]::new(); $m.Name = $name; $m.Outputs = [int]$t.Dimensions[0]; $m.Across = [int]$t.Dimensions[1]; $m.Raw = $t.Bytes(0, [int]$t.Length)
        $m.S = [BonsaiPlain]::Scales($m.Raw, $m.Outputs * $m.Across); $m.Least = [int[]]::new($m.Outputs); $null = [BonsaiPlain]::Least($m.S, $m.Across, $m.Least); [int]$low = $m.Least[0]; [int]$high = $m.Least[0]
        for ([int]$n = 0; $n -lt $m.Outputs; $n++) { $low = [Math]::Min($low, $m.Least[$n]); $high = [Math]::Max($high, $m.Least[$n]) }
        $m.Unit = $high; if ($name.StartsWith('mlp.')) { $m.Unit = $low; for ([int]$n = 0; $n -lt $m.Outputs; $n++) { $m.Least[$n] = $low } }; $m.Signs = [byte[]]::new(0)
        $m.T = [sbyte[]]::new([long]$m.Outputs * 128 * $m.Across); [RecordThread]::Run(0, $threads, $m, $null, $null, $null); return $m
    }
    # Gains of 16 bits with the signs of their inputs, and the largest; $share also says the mean over the largest, in hundredths
    static [double] Gains([TensorModel]$file, [string]$name, [int]$width, [bool]$signs, [byte[]]$given, [int]$at, [double[]]$share) {
        [double[]]$g = [double[]]::new($width); for ([int]$i = 0; $i -lt $width; $i++) { $g[$i] = 1.0 }; if ($name) { $g = [BonsaiPlain]::Wide($file.Find($name).Floats(0, $width)) }
        [double]$top = 0.0; [double]$sum = 0.0; for ([int]$i = 0; $i -lt $width; $i++) { [double]$size = [Math]::Abs($g[$i]); $top = [Math]::Max($top, $size); $sum += $size }; if ($share.Length) { $share[0] = 100 * ($sum / $width) / $top }
        if ($signs) { [byte[]]$t = $file.Find("signs.$width").Bytes(0, $width); for ([int]$i = 0; $i -lt $width; $i++) { if ($t[$i] -gt 127) { $g[$i] = -$g[$i] } } }
        [AttentionPlain]::PutHalves($g, 32767 / $top, $given, $at); return $top
    }
    static [void] PutFloat([byte[]]$given, [int]$at, [double]$value) { [BitConverter]::GetBytes([BitConverter]::SingleToInt32Bits([float]$value)).CopyTo($given, $at) }
    static [void] PutWord([byte[]]$given, [int]$at, [int]$value) { [BitConverter]::GetBytes($value).CopyTo($given, $at) }
    static [void] CheckHeads([int]$number, [double]$ask, [double]$key) {
        # a key's or a query's number is never above 16 times the largest gain, and a score never above 256 times both: below 64 and 2,048 the programs' fixed units hold whatever comes in
        if (16 * [Math]::Max($ask, $key) -ge 64 -or 256 * $ask * $key -ge 2048) { throw "Layer ${number}: the gains of queries and keys are too large for the program's units." }
    }
    # A sum times its output's largest step is what 16 bits have to hold, and it isn't larger than the length of the codes times the length of the weights. Codes have a root mean square of about 28. What is larger than $far allows stays at the end of
    # the range. Groups of $share outputs have a unit of their own. Half of the range is for the rest of a scale, 1/2 to 1, which the hands multiply by. With $finer an output with shorter weights gets numbers that are 2, 4, ... times as fine: the hands
    # add them with a shift for each output.
    static [void] Halves([BonsaiMatrix]$m, [int]$sets, [int]$share, [double[]]$far, [bool]$finer, [int]$threads) {
        $m.Sets = $sets; $m.Top = [double[]]::new($m.Outputs); $null = [AttentionCallPlain]::Tops($m.S, $m.Across, $m.Top); $m.Long = [double[]]::new($m.Outputs); [RecordThread]::Run(1, $threads, $m, $null, $null, $null)
        $m.Words = [int[]]::new($m.Outputs); $m.Scales = [double[]]::new($m.Outputs); [int]$units = [int]($m.Outputs / $share); $m.One = [double[]]::new($units)
        for ([int]$h = 0; $h -lt $units; $h++) {
            [double]$longest = 0.0; for ([int]$n = $h * $share; $n -lt ($h + 1) * $share; $n++) { $longest = [Math]::Max($longest, $m.Long[$n]) }; [double]$of = $far[$h % $far.Length]; [double]$worth = 16383 / ($of * [Math]::Sqrt(128.0 * $sets) * $longest); $m.One[$h] = 1.0 / (127 * $worth)
            for ([int]$n = $h * $share; $n -lt ($h + 1) * $share; $n++) { $m.Words[$n] = [HalfKernels]::Word($m.Top[$n] * $worth, $of * [Math]::Sqrt(128.0 * $sets) * $m.Long[$n] / $m.Top[$n], $finer); $m.Scales[$n] = [HalfKernels]::Scale($m.Words[$n]) }
        }
    }

    # AttentionLine.Program.ps1's, [AttentionLine]::RecordBytes(): small tables, and the jobs in the order in which they run, each its 2-bit weights, its sets' scales as bytes, and the unit's output tables
    static [byte[]] AttentionLineOf([TensorModel]$file, [int]$number, [int]$bits, [int]$threads) {
        [byte[]]$given = [byte[]]::new([AttentionLine]::RecordBytes()); [hashtable]$s = [AttentionLine]::Small(); [string]$layer = "model.language_model.layers.$number"; [double[]]$share = [double[]]::new(1); [double[]]$none = [double[]]::new(0)
        [double]$gains = [BonsaiRecord]::Gains($file, "$layer.input_layernorm.weight", 5120, $true, $given, [int]$s.Gains, $share); [double]$ask = [BonsaiRecord]::Gains($file, "$layer.self_attn.q_norm.weight", 256, $false, $given, [int]$s.AskGains, $none); [double]$key = [BonsaiRecord]::Gains($file, "$layer.self_attn.k_norm.weight", 256, $false, $given, [int]$s.KeyGains, $none)
        [BonsaiRecord]::CheckHeads($number, $ask, $key)
        [BonsaiMatrix]$k = [BonsaiRecord]::Matrix($file, $number, 'self_attn.k_proj', $threads); [BonsaiMatrix]$v = [BonsaiRecord]::Matrix($file, $number, 'self_attn.v_proj', $threads); [BonsaiMatrix]$q = [BonsaiRecord]::Matrix($file, $number, 'self_attn.q_proj', $threads); [BonsaiMatrix]$o = [BonsaiRecord]::Matrix($file, $number, 'self_attn.o_proj', $threads)
        # Queries and keys go over their root mean square, so each head of 256 outputs has a unit of its own, and so have the gates, every other 256 of q. Over the reference's 128 rows the 16 layers' sums used up to 12.2 of k's 20 and 9.9 of v's 20,
        # 8 of q's 16 and 4.8 of the gates' 12. For o as for the feed-forward half's last matrix.
        [BonsaiRecord]::Halves($k, 40, 256, [double[]]@(20.0), $false, $threads); [BonsaiRecord]::Halves($v, 40, $v.Outputs, [double[]]@(20.0), $false, $threads); [BonsaiRecord]::Halves($q, 40, 256, [double[]]@(16.0, 12.0), $false, $threads); [BonsaiRecord]::Halves($o, 8, $o.Outputs, [double[]]@(45.0), $true, $threads)
        # $Names' numbers; a query's or a key's number is worth 1 / 512
        [double[]]$numbers = [double[]]@(($gains * 32768 / 32767 / 32), $share[0], (1024 * $ask * 32768 / 32767), (1024 * $key * 32768 / 32767), ($v.One[0] * [Math]::Pow(2, $bits)), [Math]::Pow(2, -15 - $bits), ($o.One[0] * 1048576)); for ([int]$n = 0; $n -lt $numbers.Length; $n++) { [BonsaiRecord]::PutFloat($given, [int]$s.Numbers + 4 * $n, $numbers[$n]) }
        for ([int]$group = 0; $group -lt 4; $group++) { for ([int]$head = 0; $head -lt 6; $head++) { [BonsaiRecord]::PutFloat($given, [int]$s.Gates + 32 * $group + 4 * $head, 1024 * $q.One[2 * (6 * $group + $head) + 1]) } }
        [UnpackKernels]::Table().CopyTo($given, [int]$s.Masks); [TightKernels]::Table($false, $true).CopyTo($given, [int]$s.Signed); [PairKernels]::Columns().CopyTo($given, [int]$s.Columns); [ShortKernels]::Table().CopyTo($given, [int]$s.Shorts); [AttendKernels]::GateTable().CopyTo($given, [int]$s.Sigmoid)
        # the signs of o's inputs go into the gates' answers; o's inputs, and x's, stand in the order in which the 16-bit transform leaves them
        [byte[]]$t = $file.Find('signs.6144').Bytes(0, 6144); for ([int]$i = 0; $i -lt 6144; $i++) { [int]$sign = 2147450879; if ($t[$i] -gt 127) { $sign = -2147385343 }; [BonsaiRecord]::PutWord($given, [int]$s.Signs + 4 * $i, $sign) }
        [Collections.Generic.List[int[]]]$work = [Collections.Generic.List[int[]]]::new(); [int]$at = [AttentionLine]::Stream; foreach ($one in [int[][]]@([int[]]@(0, 32), [int[]]@(1, 32), [int[]]@(2, 384))) { for ([int]$i = 0; $i -lt $one[1]; $i++) { $work.Add([int[]]@($one[0], (32 * $i), 0, 40, 40, $at, ($at + 40960), ($at + 42240))); $at += [AttentionLine]::LongJob } }
        for ([int]$half = 0; $half -lt 2; $half++) { for ([int]$i = 0; $i -lt 160; $i++) { $work.Add([int[]]@(3, (32 * $i), (24 * $half), 24, 8, $at, ($at + 24576), ($at + 25344))); $at += [AttentionLine]::PieceJob } }
        [RecordThread]::Run(2, $threads, $null, [BonsaiMatrix[]]@($k, $v, $q, $o), $work.ToArray(), $given); return $given
    }

    # AttentionCall.Program.ps1's: its small tables, a line for each pass, and the tiles in batches
    static [byte[]] AttentionOf([TensorModel]$file, [int]$number, [string]$part, [int]$bits, [int]$threads) {
        [byte[]]$given = [byte[]]::new([AttentionCall]::Record($part)); [hashtable]$s = [AttentionCall]::Small(); [object[][]]$order = [AttentionCall]::Passes($part); [string]$layer = "model.language_model.layers.$number"; [hashtable]$units = @{}; [hashtable]$at_ = @{}; [Collections.Generic.List[BonsaiMatrix]]$list = [Collections.Generic.List[BonsaiMatrix]]::new()
        foreach ($one in $order) { [string]$name = [string]$one[0]; if (!$at_.ContainsKey($name)) { $at_[$name] = $list.Count; [BonsaiMatrix]$m = [BonsaiRecord]::Matrix($file, $number, $name, $threads); $list.Add($m); $units[$name] = $m.Unit - 25 } }
        foreach ($name in [string[]]@('self_attn.q_proj', 'self_attn.v_proj', 'self_attn.o_proj', 'mlp.gate_proj', 'mlp.up_proj', 'mlp.down_proj')) { if (!$units.ContainsKey($name)) { $units[$name] = 0 } }; [bool]$heads = $at_.ContainsKey('self_attn.q_proj')
        # the gains of both norms, and 1 with the signs of o's and down's inputs; without the heads only the feed forward's
        [double[]]$none = [double[]]::new(0); [double]$n1 = 1.0; [double]$e = 1.0; [double]$ask = 1.0; [double]$key = 1.0; if ($heads) {
            $n1 = [BonsaiRecord]::Gains($file, "$layer.input_layernorm.weight", 5120, $true, $given, [int]$s.N1, $none); $e = [BonsaiRecord]::Gains($file, '', 6144, $true, $given, [int]$s.E, $none)
            $ask = [BonsaiRecord]::Gains($file, "$layer.self_attn.q_norm.weight", 256, $false, $given, [int]$s.AskGains, $none); $key = [BonsaiRecord]::Gains($file, "$layer.self_attn.k_norm.weight", 256, $false, $given, [int]$s.KeyGains, $none); [BonsaiRecord]::CheckHeads($number, $ask, $key)
            [int[]]$places = [int[]]@([int]$s['Keys'], [int]$s['Values'], [int]$s.Asks, [int]$s.Joined); [string[]]$names = [string[]]@('self_attn.k_proj', 'self_attn.v_proj', 'self_attn.q_proj', 'self_attn.o_proj')
            for ([int]$w = 0; $w -lt 4; $w++) { [BonsaiMatrix]$m = $list[[int]$at_[$names[$w]]]; for ([int]$n = 0; $n -lt $m.Outputs; $n++) { [BonsaiRecord]::PutWord($given, $places[$w] + 4 * $n, $m.Unit - $m.Least[$n]) } }
        }
        [double]$n2 = [BonsaiRecord]::Gains($file, "$layer.post_attention_layernorm.weight", 5120, $true, $given, [int]$s.N2, $none); [double]$inner = [BonsaiRecord]::Gains($file, '', 17408, $true, $given, [int]$s.Inner, $none); [int]$gate = [int]$units['mlp.gate_proj']
        [double[]]$numbers = [double[]]@(($n1 * 32768 / 32767 / 32), ($n2 * 32768 / 32767 / 32), ($e * 32768 / 32767 / 32), ($inner * 32768 / 32767 / 32), (512 * $ask * 32768 / 32767), (512 * $key * 32768 / 32767), [Math]::Pow(2, [int]$units['self_attn.q_proj']), [Math]::Pow(2, $bits + [int]$units['self_attn.v_proj']), [Math]::Pow(2, -15 - $bits),
            [Math]::Pow(2, [int]$units['self_attn.o_proj'] + 20), [Math]::Pow(2, $gate), [Math]::Pow(2, $gate + [int]$units['mlp.up_proj'] + 30), [Math]::Pow(2, [int]$units['mlp.down_proj'] + 20)); for ([int]$n = 0; $n -lt $numbers.Length; $n++) { [BonsaiRecord]::PutFloat($given, 4 * $n, $numbers[$n]) }
        # the matrix unit's output columns: bytes 0 and 1 of a tile's sums, and for numbers by numbers byte 2 too
        [GateKernels]::SiluTable().CopyTo($given, [int]$s.Silu); [PairKernels]::Columns().CopyTo($given, [int]$s.Columns)
        # a pass's line, 4 bytes each: jobs, a batch's bytes, its weights' bytes, a job's bytes of steps and seeds, where the codes and N are, N's bytes from row to row, and sets a tile, tiles a job, the stage and which table of row numbers in 8 bits each
        [int]$to = [AttentionCall]::Stream; [int]$line = [AttentionCall]::Tiles; [Collections.Generic.List[int[]]]$work = [Collections.Generic.List[int[]]]::new()
        foreach ($one in $order) {
            [int]$count = [int]$one[2]; [int]$sets = [int]$one[4]; [int]$into = 0; if ($one.Length -gt 9) { $into = [int]$one[9] }; [int]$each = [AttentionCall]::Together($one); [int]$batch = 2 * $each; [int]$weights = 1024 * $sets * $batch; [int]$rest = 64 * $sets + 128
            foreach ($word in [int[]]@([int]($count / $each), ($weights + $batch * $rest), $weights, ($each * $rest), [int]$one[5], [int]$one[6], [int]$one[7], ($sets + ($each -shl 8) + ([int]$one[8] -shl 16) + ($into -shl 24)))) { [BonsaiRecord]::PutWord($given, $line, $word); $line += 4 }
            for ([int]$i = 0; $i -lt $count; $i++) { [int]$in = $i % $batch; $work.Add([int[]]@([int]$at_[[string]$one[0]], ([int]$one[1] + 32 * $i), [int]$one[3], $sets, ($to + 1024 * $sets * $in), ($to + $weights + $rest * $in))); if ($in -eq $batch - 1) { $to += $weights + $batch * $rest } }
        }
        [RecordThread]::Run(3, $threads, $null, $list.ToArray(), $work.ToArray(), $given); return $given
    }

    # FeedLine.Program.ps1's, [LineCall]::Record(): tiles in the order in which they run, each with its 2-bit weights, its sets' scales as bytes, and its coefficients. Gate's and up's outputs share one unit for SiLU and the product: over four texts their sums
    # used up to 10.4 of 16, and up of layer 42 14.9. Down has sums that are nearly as large as both lengths allow, so there it's 45.
    static [byte[]] FeedLineOf([TensorModel]$file, [int]$number, [int]$threads) {
        [byte[]]$given = [byte[]]::new([LineCall]::Record()); [hashtable]$s = [FeedCall]::Small(); [string]$layer = "model.language_model.layers.$number"; [double[]]$share = [double[]]::new(1); [double[]]$none = [double[]]::new(0)
        [BonsaiMatrix]$gate = [BonsaiRecord]::Matrix($file, $number, 'mlp.gate_proj', $threads); [BonsaiMatrix]$up = [BonsaiRecord]::Matrix($file, $number, 'mlp.up_proj', $threads); [BonsaiMatrix]$down = [BonsaiRecord]::Matrix($file, $number, 'mlp.down_proj', $threads)
        [double]$gains = [BonsaiRecord]::Gains($file, "$layer.post_attention_layernorm.weight", 5120, $true, $given, [int]$s.Gains, $share); [double]$inner = [BonsaiRecord]::Gains($file, '', 17408, $true, $given, [int]$s.Inner, $none); [double]$far = 16.0; if ($number -eq 42) { $far = 24.0 }
        [BonsaiRecord]::Halves($gate, 40, $gate.Outputs, [double[]]@(16.0), $false, $threads); [BonsaiRecord]::Halves($up, 40, $up.Outputs, [double[]]@($far), $false, $threads); [BonsaiRecord]::Halves($down, 8, $down.Outputs, [double[]]@(45.0), $true, $threads)
        # [FeedCall]::Numbers: what 1 is worth in gate's sums, in the product and in down's, as the 16-bit forms want it
        [double[]]$numbers = [double[]]@(($gains * 32768 / 32767 / 32), ($inner * 32768 / 32767 / 32), ($gate.One[0] * 1024), ($gate.One[0] * $up.One[0]), ($down.One[0] * 1048576), $share[0]); for ([int]$n = 0; $n -lt $numbers.Length; $n++) { [BonsaiRecord]::PutFloat($given, [int]$s.Numbers + 4 * $n, $numbers[$n]) }
        [HalfKernels]::SiluTable().CopyTo($given, [int]$s.Silu); [ShortKernels]::Table().CopyTo($given, [int]$s.Columns); [UnpackKernels]::Table().CopyTo($given, [LineCall]::Masks); [TightKernels]::Table($false, $true).CopyTo($given, [LineCall]::Signed)
        [int[]]$jobs = [LineCall]::Jobs_(); [Buffer]::BlockCopy($jobs, 0, $given, [LineCall]::JobsAt, 4 * $jobs.Length); [int]$to = [LineCall]::BatchesAt; foreach ($one in [LineCall]::Batches_()) { [Buffer]::BlockCopy($one, 0, $given, $to, 16); $to += 16 }
        [object[][]]$order = [FeedCall]::Order(); [int]$at = [LineCall]::Stream; [int]$i = 0; [Collections.Generic.List[int[]]]$work = [Collections.Generic.List[int[]]]::new()
        foreach ($job in $jobs) {
            [int]$pieces = $job -shr 24; [object[]]$tile = $order[$i]; [int]$sets = 40; [int]$each = 40; if ($pieces) { $sets = 8 * $pieces; $each = 8; $i += $pieces } else { $i += 1 }; [string]$name = [string]$tile[0]; [int]$which = 2; if ($name -eq 'gate') { $which = 0 } elseif ($name -eq 'up') { $which = 1 }
            $work.Add([int[]]@($which, [int]$tile[1], [int]$tile[2], $sets, $each, $at, ($at + 1024 * $sets), ($at + 1056 * $sets))); $at += [LineCall]::JobBytes($pieces)
        }
        if ($i -ne $order.Length) { throw 'The jobs and the order differ.' }
        # the signs of down's inputs go into up's weights, and down's inputs stand in the order in which the 16-bit transform leaves them
        $up.Signs = $file.Find('signs.17408').Bytes(0, 17408); [RecordThread]::Run(2, $threads, $null, [BonsaiMatrix[]]@($gate, $up, $down), $work.ToArray(), $given); return $given
    }

    # The first 4,096 bytes of an arena that holds these layers one behind the other, each $bytes long: where each layer is, its kind, and the rest as $about has it, four words
    static [void] ArenaHead([byte[]]$given, [int[]]$numbers, [int]$bytes, [int[]]$about) {
        [int]$at = 0; foreach ($word in [int[]]@([AttentionCall]::Arena, 0, 1, $numbers.Length, (4096 + $numbers.Length * $bytes))) { [BonsaiRecord]::PutWord($given, $at, $word); $at += 4 }
        for ([int]$i = 0; $i -lt $numbers.Length; $i++) { [int]$kind = 0; if ($numbers[$i] % 4 -eq 3) { $kind = 1 }; $at = 128 + 32 * $i; foreach ($word in [int[]]@($numbers[$i], $kind, (4096 + $i * $bytes), $bytes, $about[0], $about[1], $about[2], $about[3])) { [BonsaiRecord]::PutWord($given, $at, $word); $at += 4 } }
    }
}
