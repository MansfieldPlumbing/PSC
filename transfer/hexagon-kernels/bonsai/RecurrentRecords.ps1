# What the programs of Bonsai 2.5 27B's 48 recurrent layers are given (RecurLine.Program.ps1, OutLine.Program.ps1, RecurrentLayer.Program.ps1): small tables and weights in the order in which they are read. PSC compiles it behind Records.ps1
# (New-FixtureAssembly.ps1 -Source).

# Plain whole numbers and doubles
class RecurrentPlain {
    static [void] PutWord([byte[]]$made, [int]$at, [int]$v) { for ([int]$b = 0; $b -lt 4; $b++) { $made[$at + $b] = [byte](($v -shr (8 * $b)) -band 255) } }
    # The coefficients behind a tile of 2-bit weights and scales: what is taken off a sum for the codes' 128, in 256 times the planes, whose lowest four bits the unit dropped (half of them on average)
    static [void] Less([byte[]]$made, [int]$at, [int]$scales, [int]$coefs) {
        [long[]]$sum = [long[]]::new(32)
        for ([int]$i = 0; $i -lt 40960; $i++) {
            [int]$g = $i -shr 10; [int]$o = ($i -band 127) -shr 2; [int]$part = $made[$scales + 128 * ($g -shr 2) + 4 * $o + ($g -band 3)] -band 127
            for ([int]$q = 0; $q -lt 4; $q++) { [int]$code = ([int]$made[$at + $i] -shr (2 * $q)) -band 3; if ($code -eq 1) { $sum[$o] += $part } elseif ($code -eq 3) { $sum[$o] -= $part } }
        }
        [RecurrentPlain]::Zero($sum, $made, $coefs)
    }
    static [void] Zero([long[]]$sum, [byte[]]$made, [int]$coefs) {
        for ([int]$o = 0; $o -lt 32; $o++) { [long]$z = 120 - 2048 * $sum[$o]; if ([Math]::Abs($z) -ge 2147483648L) { throw 'A tile''s weights add up to more than 32 bits hold.' }; [RecurrentPlain]::PutWord($made, $coefs + 128 + 4 * $o, [int]$z) }
    }
    # 32 rows of 5,120 numbers from row $first of w as bytes for weight.sm (00 to 7F are 0 to 127, 80 to FF -1 to -128), each in 127 parts of its largest, and their coefficients. Rows that aren't there are 0
    static [void] Dense([double[]]$w, [int]$rows, [int]$first, [double]$worth, [byte[]]$made, [int]$at, [int]$coefs, [bool]$turned) {
        [long[]]$sum = [long[]]::new(32)
        for ([int]$o = 0; $o -lt 32; $o++) {
            [int]$n = $first + $o; if ($n -ge $rows) { [RecurrentPlain]::PutWord($made, $coefs + 4 * $o, 1); continue }; [double]$top = 0.0; for ([int]$i = 0; $i -lt 5120; $i++) { $top = [Math]::Max($top, [Math]::Abs($w[5120 * $n + $i])) }
            for ([int]$i = 0; $i -lt 5120; $i++) { [int]$of = $i; if ($turned) { $of = ($i -band -128) + [ShortKernels]::Column($i -band 127) }; [int]$v = [int][Math]::Round($w[5120 * $n + $of] * 127.0 / $top); $sum[$o] += $v; [int]$b = $v; if ($v -lt 0) { $b = 127 - $v }; $made[$at + 128 * ($i -shr 2) + 4 * $o + ($i -band 3)] = [byte]$b }
            [int]$c = [int][Math]::Round($top * $worth); if ($c -lt 1 -or $c -gt 65535) { throw 'A coefficient does not fit 16 bits.' }; [RecurrentPlain]::PutWord($made, $coefs + 4 * $o, $c)
        }
        [RecurrentPlain]::Zero($sum, $made, $coefs)
    }
    # four weights of each of 32 channels from $first, oldest row first, in parts of 2^-$places, in the words' upper halves: a vector for each row
    static [void] Taps([double[]]$w, [int]$first, [int]$places, [byte[]]$made, [int]$at) {
        for ([int]$k = 0; $k -lt 4; $k++) { for ([int]$o = 0; $o -lt 32; $o++) { [int]$v = [int][Math]::Round([Math]::ScaleB($w[4 * ($first + $o) + $k], $places)); if ([Math]::Abs($v) -gt 32767) { throw 'A tap does not fit 16 bits.' }; [RecurrentPlain]::PutWord($made, $at + 128 * $k + 4 * $o, $v * 65536) } }
    }
    # the recurrence's answer as rows of 6,144 without out_proj's signs: 1,024 columns of all rows after another, whole numbers of 2^-23
    static [double[]] Heads([byte[]]$made, [int]$at, [int]$rows, [byte[]]$signs) {
        [double[]]$y = [double[]]::new($rows * 6144)
        for ([int]$r = 0; $r -lt $rows; $r++) { for ([int]$c = 0; $c -lt 6144; $c++) { [double]$v = [Math]::ScaleB([BitConverter]::ToInt32($made, $at + 4096 * ($rows * ($c -shr 10) + $r) + 4 * ($c -band 1023)), -23); if ($signs[$c] -gt 127) { $v = -$v }; $y[6144 * $r + $c] = $v } }
        return $y
    }
    # the same the other way: 64 rows, which are the $g-th of $groups times 64
    static [void] PutHeads([double[]]$y, [byte[]]$signs, [byte[]]$made, [int]$at, [int]$g, [int]$groups) {
        for ([int]$r = 0; $r -lt 64; $r++) { for ([int]$c = 0; $c -lt 6144; $c++) { [double]$v = [Math]::Round([Math]::ScaleB($y[6144 * $r + $c], 23)); if ($signs[$c] -gt 127) { $v = -$v }; [RecurrentPlain]::PutWord($made, $at + 4096 * (64 * ($groups * ($c -shr 10) + $g) + $r) + 4 * ($c -band 1023), [int]$v) } }
    }
    static [void] PutTables([double[]]$y, [byte[]]$made, [int]$at) {
        for ([int]$n = 0; $n -lt 786432; $n++) { [int]$r = ($n -shr 7) -band 127; [int]$c = $n -band 127; [double]$v = [Math]::Abs(256.0 * $y[$n]); [int]$h = 0; if ($v -lt 0.00006103515625) { $h = [int][Math]::Round([Math]::ScaleB($v, 24)) } else { [int]$e = [Math]::ILogB($v); $h = 1024 * ($e + 14) + [int][Math]::Round([Math]::ScaleB($v, 10 - $e)) }; if ($y[$n] -lt 0) { $h += 32768 }; [int]$to = $at + 32768 * ($n -shr 14) + 8192 * ($r -shr 5) + 2048 * ($c -shr 5) + 128 * (($r -band 31) -shr 1) + 4 * ($c -band 31) + 2 * ($r -band 1); $made[$to] = [byte]($h -band 255); $made[$to + 1] = [byte]($h -shr 8) }
    }
    # 48 tables of 128 keys by 128 values from tiles of 32 by 32 half floats, which hold them at 256 times their size
    static [double[]] Tables([byte[]]$made, [int]$at) {
        [double[]]$y = [double[]]::new(786432)
        for ([int]$n = 0; $n -lt 786432; $n++) {
            [int]$r = ($n -shr 7) -band 127; [int]$c = $n -band 127; [int]$to = $at + 32768 * ($n -shr 14) + 8192 * ($r -shr 5) + 2048 * ($c -shr 5) + 128 * (($r -band 31) -shr 1) + 4 * ($c -band 31) + 2 * ($r -band 1)
            [int]$h = [int]$made[$to] + 256 * [int]$made[$to + 1]; [int]$e = ($h -shr 10) -band 31; [int]$m = $h -band 1023; [double]$v = 0.0; if ($e -eq 0) { $v = [Math]::ScaleB([double]$m, -32) } else { $v = [Math]::ScaleB([double]($m + 1024), $e - 33) }; if ($h -gt 32767) { $v = -$v }; $y[$n] = $v
        }
        return $y
    }
    # relative RMS of a against b
    static [double[]] Off([double[]]$a, [double[]]$b) { [double]$d = 0.0; [double]$all = 0.0; for ([int]$i = 0; $i -lt $a.Length; $i++) { $d += ($a[$i] - $b[$i]) * ($a[$i] - $b[$i]); $all += $b[$i] * $b[$i] }; return [double[]]@($d, $all) }
}

# A tile of the matrices before the recurrence on many threads: 2-bit weights in the plain order, with what its codes' 128 comes to taken off, and for queries, keys and values the filter's four weights behind it
class RecurrentThread {
    [int]$Me; [int]$Of; [BonsaiMatrix[]]$All; [int[][]]$Work; [double[]]$Taps; [int]$Places; [byte[]]$Given; [bool]$Brief; [string]$Fault
    [void] Go() {
        for ([int]$i = $this.Me; $i -lt $this.Work.Length; $i += $this.Of) {
            [int[]]$one = $this.Work[$i]; [BonsaiMatrix]$m = $this.All[$one[0]]; [int]$at = $one[2]; [int]$scales = $at + [TablesCall]::Codes; [int]$coefs = $scales + [TablesCall]::Scales
            [AttentionCallPlain]::ByteTile($m.T, $m.S, $m.Top, $m.Words, $m.Scales, $m.Across, $one[1], 0, 40, 40, $this.Given, $at, $scales, $coefs, $this.Brief, $m.Signs); [RecurrentPlain]::Less($this.Given, $at, $scales, $coefs)
            if ($one[0] -eq 0) { [RecurrentPlain]::Taps($this.Taps, $one[1], $this.Places, $this.Given, $coefs + 256) }
        }
    }
    static [void] Begin([object]$given) { [RecurrentThread]$one = [RecurrentThread]$given; try { $one.Go() } catch [Exception] { $one.Fault = $_.Exception.Message } }
    static [void] Run([int]$threads, [BonsaiMatrix[]]$all, [int[][]]$work, [double[]]$taps, [int]$places, [byte[]]$given, [bool]$brief) {
        [Threading.ParameterizedThreadStart]$begin = [RecurrentThread]::Begin; [RecurrentThread[]]$each = [RecurrentThread[]]::new($threads); [Threading.Thread[]]$others = [Threading.Thread[]]::new($threads)
        for ([int]$n = 0; $n -lt $threads; $n++) { [RecurrentThread]$one = [RecurrentThread]::new(); $one.Me = $n; $one.Of = $threads; $one.All = $all; $one.Work = $work; $one.Taps = $taps; $one.Places = $places; $one.Given = $given; $one.Brief = $brief; $one.Fault = ''; $each[$n] = $one; $others[$n] = [Threading.Thread]::new($begin); $others[$n].Start($one) }
        for ([int]$n = 0; $n -lt $threads; $n++) { $others[$n].Join() }; for ([int]$n = 0; $n -lt $threads; $n++) { if ($each[$n].Fault) { throw $each[$n].Fault } }
    }
}

class RecurrentRecord {
    static [void] Check([int]$number) { if ($number % 4 -eq 3) { throw "Layer $number has full attention." } }
    static [double[]] Numbers([TensorModel]$file, [int]$number, [string]$name, [int]$count) { return [BonsaiPlain]::Wide($file.Find("model.language_model.layers.$number.$name").Floats(0, $count)) }
    static [int] Bits([double[]]$tops) { [double]$most = 0.0; foreach ($one in $tops) { $most = [Math]::Max($most, $one) }; return [int][Math]::Floor([Math]::Log2(65535.0 / $most)) }

    # RecurLine.Program.ps1's, [TablesCall]::Given() bytes: the matrices before the recurrence, and what the recurrence needs
    static [byte[]] TablesOf([TensorModel]$file, [int]$number, [int]$threads) { return [RecurrentRecord]::TablesOf($file, $number, $threads, $true) }
    # $brief: for codes that the 16-bit kernel makes (RecurLineProgram.Brief)
    static [byte[]] TablesOf([TensorModel]$file, [int]$number, [int]$threads, [bool]$brief) {
        [RecurrentRecord]::Check($number); [double[]]$share_ = [double[]]::new(1); [byte[]]$given = [byte[]]::new([TablesCall]::Given()); [int]$numbers = [TablesCall]::Numbers; [double[]]$none = [double[]]::new(0)
        [double]$top = [BonsaiRecord]::Gains($file, "model.language_model.layers.$number.input_layernorm.weight", 5120, $true, $given, [TablesCall]::Gains, $share_); [BonsaiRecord]::PutFloat($given, $numbers + [TablesCall]::Share, $share_[0]); if ($brief) { [Array]::Copy([ShortKernels]::Table(), 256, $given, [TablesCall]::Shorts + 256, [TablesCall]::ShortBytes - 256) }; [BonsaiRecord]::PutFloat($given, $numbers, $top * 32768 / 32767 / 32)
        [GateKernels]::SiluTable().CopyTo($given, [TablesCall]::Silu); [UnpackKernels]::Table().CopyTo($given, [TablesCall]::Masks); for ([int]$n = 0; $n -lt 3; $n++) { for ([int]$i = 0; $i -lt 32; $i++) { [BonsaiRecord]::PutWord($given, [TablesCall]::Columns + 256 * $n + 4 * $i, (20 - 8 * $n) -shl 10) } }
        # the recurrence: Fades' numbers for 48 keeps and 48 rates, and for each column of a head what 1 of its side numbers is worth, with its gain and out_proj's sign in it
        [int]$to = [TablesCall]::Recur; [RecurrenceKernels]::Constants().CopyTo($given, $to); [double[]]$speed = [RecurrentRecord]::Numbers($file, $number, 'linear_attn.A', 48); [double[]]$shift = [RecurrentRecord]::Numbers($file, $number, 'linear_attn.dt_bias', 48); [double[]]$gain = [RecurrentRecord]::Numbers($file, $number, 'linear_attn.norm.weight', 128); [byte[]]$turn = $file.Find('signs.6144').Bytes(0, 6144)
        [int]$layer = $to + [RecurCall]::Layer; for ([int]$i = 0; $i -lt 48; $i++) {
            if ($speed[$i] -ge 0) { throw 'A table would grow.' }; [BonsaiRecord]::PutWord($given, $layer + 4 * $i, [int][Math]::Round([Math]::ScaleB($shift[$i], 24))); [BonsaiRecord]::PutFloat($given, $layer + 384 + 4 * $i, [Math]::ScaleB(-$speed[$i] / [Math]::Log(2.0), 24)); [BonsaiRecord]::PutWord($given, $layer + 768 + 4 * $i, -1)
        }
        for ([int]$i = 0; $i -lt 6144; $i++) { [double]$v = [Math]::ScaleB($gain[$i -band 127], -13); if ($turn[$i] -gt 127) { $v = -$v }; [BonsaiRecord]::PutFloat($given, $to + [RecurCall]::Gains + 4 * $i, $v) }
        for ([int]$i = 0; $i -lt 32; $i++) { [BonsaiRecord]::PutWord($given, [RecurCall]::Output + 4 * $i, 0x3C00) }
        # fade and rate, turned as the rows are, so that they take the same codes
        [double[]]$fades = [RecurrentRecord]::Numbers($file, $number, 'linear_attn.in_proj_a.weight', 245760); [double[]]$rates = [RecurrentRecord]::Numbers($file, $number, 'linear_attn.in_proj_b.weight', 245760); [double[]]$dense = [double[]]::new(491520); $fades.CopyTo($dense, 0); $rates.CopyTo($dense, 245760)
        [byte[]]$t = $file.Find('signs.5120').Bytes(0, 5120); [double[]]$signs = [double[]]::new(5120); for ([int]$i = 0; $i -lt 5120; $i++) { $signs[$i] = 1.0; if ($t[$i] -gt 127) { $signs[$i] = -1.0 } }; $dense = [BonsaiPlain]::Spin($dense, $signs)
        [double[]]$tops = [double[]]::new(96); for ([int]$n = 0; $n -lt 96; $n++) { for ([int]$i = 0; $i -lt 5120; $i++) { $tops[$n] = [Math]::Max($tops[$n], [Math]::Abs($dense[5120 * $n + $i])) } }; [int]$b = [RecurrentRecord]::Bits($tops); [BonsaiRecord]::PutFloat($given, $numbers + 12, [Math]::ScaleB(1.0, 12 - $b) / 127)
        for ([int]$n = 0; $n -lt 3; $n++) { [int]$at = [TablesCall]::Dense + $n * ([TablesCall]::TileBytes + [TablesCall]::Coefs); [RecurrentPlain]::Dense($dense, 96, 32 * $n, [Math]::ScaleB(1.0, $b), $given, $at, $at + [TablesCall]::TileBytes, $brief) }
        # the filter's weights: 16 bits under one power of two
        [double[]]$taps = [RecurrentRecord]::Numbers($file, $number, 'linear_attn.conv1d.weight', [int]$file.Find("model.language_model.layers.$number.linear_attn.conv1d.weight").Count()); [double]$most = 0.0; foreach ($v in $taps) { $most = [Math]::Max($most, [Math]::Abs($v)) }; [int]$exponent = [Math]::ILogB($most * 32768 / 32767) + 1
        [BonsaiRecord]::PutWord($given, $numbers + 16, $exponent); foreach ($at in [int[]]@(20, 24, 28)) { [BonsaiRecord]::PutWord($given, $numbers + $at, -24) }; [BonsaiRecord]::PutWord($given, $numbers + 124, [TablesCall]::Magic)
        [BonsaiMatrix[]]$all = [BonsaiMatrix[]]::new(2); [string[]]$names = [string[]]@('linear_attn.in_proj_qkv', 'linear_attn.in_proj_z'); for ([int]$n = 0; $n -lt 2; $n++) {
            [BonsaiMatrix]$m = [BonsaiRecord]::Matrix($file, $number, $names[$n], $threads); $m.Top = [double[]]::new($m.Outputs); $null = [AttentionCallPlain]::Tops($m.S, $m.Across, $m.Top); $b = [RecurrentRecord]::Bits($m.Top); $m.Words = [int[]]::new($m.Outputs); $m.Scales = [double[]]::new($m.Outputs)
            for ([int]$i = 0; $i -lt $m.Outputs; $i++) { $m.Words[$i] = [int][Math]::Round([Math]::ScaleB($m.Top[$i], $b)); $m.Scales[$i] = 1.0 }; [BonsaiRecord]::PutFloat($given, $numbers + 4 + 4 * $n, [Math]::ScaleB(1.0, 12 - $b) / 127); $all[$n] = $m
        }
        # the tiles in the order in which they run
        [int[][]]$work = [int[][]]::new([TablesCall]::Tiles - 3); for ([int]$i = 0; $i -lt $work.Length; $i++) {
            [int]$m_ = $i + 32; [int]$head = ($m_ -shr 5) - 1; [int]$eighth = ($m_ -band 31) -shr 2; [int]$which = 0; [int]$tile = 4 * $head; if ($eighth -eq 1) { $tile += 64 } elseif ($eighth -gt 4) { $which = 1; $tile = 4 * (3 * $head + $eighth - 5) } elseif ($eighth -gt 1) { $tile = 128 + 4 * (3 * $head + $eighth - 2) }
            $work[$i] = [int[]]@($which, (32 * ($tile + ($m_ -band 3))), ([TablesCall]::Stream + $i * ([TablesCall]::PairBytes -shr 1)))
        }
        [RecurrentThread]::Run($threads, $all, $work, $taps, 15 - $exponent, $given, $brief); return $given
    }

    # OutLine.Program.ps1's, [OutCall]::Given() bytes. Outputs, units and offsets are as the feed-forward line has them for its last matrix, whose sums of 1,024 inputs these are like
    static [byte[]] OutOf([TensorModel]$file, [int]$number, [int]$threads) {
        [RecurrentRecord]::Check($number); [byte[]]$given = [byte[]]::new([OutCall]::Given()); [ShortKernels]::Table().CopyTo($given, [OutCall]::Short); [UnpackKernels]::Table().CopyTo($given, [OutCall]::Masks)
        [BonsaiMatrix]$m = [BonsaiRecord]::Matrix($file, $number, 'linear_attn.out_proj', $threads); if ($m.Outputs -ne 5120 -or $m.Across -ne 48) { throw 'out_proj has another shape.' }; [BonsaiRecord]::Halves($m, 8, $m.Outputs, [double[]]@(45.0), $true, $threads)
        [BonsaiRecord]::PutFloat($given, [OutCall]::Numbers, $m.One[0] * 1048576); [BonsaiRecord]::PutWord($given, [OutCall]::Numbers + 124, [OutCall]::Magic); [int[][]]$work = [int[][]]::new([OutCall]::Jobs)
        for ([int]$i = 0; $i -lt $work.Length; $i++) { [int]$from = 12 * ($i -band 2); [int]$at = [OutCall]::Stream + $i * [OutCall]::JobBytes; $work[$i] = [int[]]@(0, (32 * (2 * ($i -shr 2) + ($i -band 1))), $from, 24, 8, $at, ($at + [OutCall]::Codes), ($at + [OutCall]::Codes + [OutCall]::Scales)) }
        [RecordThread]::Run(2, $threads, $null, [BonsaiMatrix[]]@($m), $work, $given); return $given
    }
}
