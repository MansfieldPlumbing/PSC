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
        [Collections.Generic.List[byte[]]]$given = [Collections.Generic.List[byte[]]]::new(); [string]$aside = [IO.Path]::Combine($out, 'aside'); [byte[]]$head = [byte[]]::new([LayersCall]::HeadBytes); [byte[]]$in = [byte[]]::new([LayersCall]::InputBytes); [long]$size = $head.Length; [long]$to = [LayersCall]::OutputsAt
        [BonsaiRecord]::PutWord($head, 0, 0x5259414C); [BonsaiRecord]::PutWord($head, 4, $many); [BonsaiRecord]::PutWord($head, 8, $first)
        for ([int]$n = $first; $n -lt $first + $many; $n++) {
            [int]$kind = [LayersCall]::Kind($n); [int]$e = [LayersCall]::Table + [LayersCall]::Entry * ($n - $first); [BonsaiRecord]::PutWord($head, $e, $kind); [BonsaiRecord]::PutWord($head, $e + 4, [int]$size); [BonsaiRecord]::PutWord($head, $e + 12, [int]$to); $to += [LayersCall]::OutputBytes($kind, $false)
            if ($kind) {
                # its own program's files: the words behind x and the cache behind the weights are as this program wants them
                $null = [BonsaiFixture]::Attention($weights, $values, $aside, '', $n, [int[]]::new(0), 0, 0, 'layer', $ahead, $true, 0, 512, $threads); [byte[]]$its = [IO.File]::ReadAllBytes([IO.Path]::Combine($aside, 'check-tables.bin')); $given.Add($its); [byte[]]$in_ = [IO.File]::ReadAllBytes([IO.Path]::Combine($aside, 'check-in.bin'))
                [Array]::Copy($in_, [LayersCall]::XBytes, $head, $e + 128, 128); [Array]::Copy($in_, [LayersCall]::XBytes + 128, $in, [LayersCall]::XBytes + 128, 32768); [IO.Directory]::Delete($aside, $true); $size += ($its.Length + 4095) -band -4096
            } else {
                # its record, and its state from the next page on: nothing before the text's beginning
                [TensorModel]$file = [Safetensors]::Open($weights); [byte[]]$record = [RecurrentFixture]::Given($file, $n, 'layer', $threads); $file.Close(); [int]$state = ($record.Length + 4095) -band -4096; [byte[]]$all_ = [byte[]]::new($state + [LayersCall]::StateBytes()); $record.CopyTo($all_, 0); [BonsaiRecord]::PutWord($all_, $state + 16, -24); $given.Add($all_)
                [BonsaiRecord]::PutWord($head, $e + 136, $n); [BonsaiRecord]::PutWord($head, $e + 140, $ahead); [BonsaiRecord]::PutWord($head, $e + 148, $state -shr 12); $size += ($all_.Length + 4095) -band -4096
            }
        }
        [byte[]]$all = [byte[]]::new($size); $head.CopyTo($all, 0); for ([int]$n = 0; $n -lt $many; $n++) { $given[$n].CopyTo($all, [BitConverter]::ToInt32($head, [LayersCall]::Table + [LayersCall]::Entry * $n + 4)) }
        [byte[]]$right = [byte[]]::new([LayersCall]::XBytes)
        for ([int]$g = 0; $g -lt 2; $g++) { [int]$half = [LayersCall]::XBytes / 2; $null = [AttentionPlain]::PutNumbers([LayersFixture]::Before($values, $first, $g), 1048576.0, $in, $g * $half); [double[]]$want = [LayersFixture]::Behind($values, $first + $many - 1, $g); if ($want.Length) { $null = [AttentionPlain]::PutNumbers($want, 1048576.0, $right, $g * $half) } }
        [string]$said = [BonsaiFixture]::Write($out, $in, $all, 'layers', $to); [IO.File]::AppendAllText([IO.Path]::Combine($out, 'check-run.txt'), " $([LayersCall]::XAt)"); [IO.File]::WriteAllBytes([IO.Path]::Combine($out, 'check-expected.bin'), $right); return $said
    }
}

# Such a call in QEMU, whose stand-ins need more room for their output: the table is changed for it
class LayersCheck {
    [string]$Qemu = 'qemu-hexagon'; [int]$Seconds = 1500; [uint32]$Noise = 88675125; [bool]$Deep = $true; [bool]$Turned; [string]$Weights; [string]$Values; [byte[]]$All; [Collections.Generic.List[string]]$Said
    LayersCheck([string]$Weights, [string]$Values) { $this.Weights = $Weights; $this.Values = $Values; $this.Said = [Collections.Generic.List[string]]::new() }
    [void] Call([string]$folder) {
        [byte[]]$in = [IO.File]::ReadAllBytes([IO.Path]::Combine($folder, 'check-in.bin')); [byte[]]$given = [IO.File]::ReadAllBytes([IO.Path]::Combine($folder, 'check-tables.bin')); [int]$many = [BitConverter]::ToInt32($given, 4); [int]$first = [BitConverter]::ToInt32($given, 8)
        # x behind every layer stands right behind the place for x
        [int]$kept = [LayersCall]::OutputsAt + $many * [LayersCall]::XBytes; [int]$to = $kept; [BonsaiRecord]::PutWord($given, 12, [LayersCall]::OutputsAt)
        for ([int]$n = 0; $n -lt $many; $n++) { [int]$e = [LayersCall]::Table + [LayersCall]::Entry * $n; [BonsaiRecord]::PutWord($given, $e + 12, $to); $to += [LayersCall]::OutputBytes([BitConverter]::ToInt32($given, $e), $true) }
        # noise in the recurrent layers' states: the call has to empty them itself
        for ([int]$n = 0; $n -lt $many; $n++) { [int]$e = [LayersCall]::Table + [LayersCall]::Entry * $n; if (![BitConverter]::ToInt32($given, $e)) { [byte[]]$noise_ = [byte[]]::new([LayersCall]::StateBytes()); [ProgramRunner]::Fill($noise_, 11); $noise_.CopyTo($given, [BitConverter]::ToInt32($given, $e + 4) + 4096 * [BitConverter]::ToInt32($given, $e + 148)) } }
        [LayersProgram]$program = [LayersProgram]::new(8388608, $true, $this.Deep, $this.Turned); $program.Build()
        # the float steps that QEMU doesn't know get a routine in their place, as in RecurrentFixtures.ps1
        [RecurrentCheck]$aside = [RecurrentCheck]::new($this.Weights, $this.Values); $aside.Output = $program.RecurrentBytes; foreach ($part_ in $program.Parts) {
            [hashtable[]]$own = [hashtable[]]$part_.Steps; if (([string]$part_.Name).EndsWith('row_tiles')) { [hashtable[]]$apart = $aside.Spread($own); $part_.Steps = $apart } elseif ([string]$part_.Mode -ceq 'Lanes') { [hashtable[]]$lower = [FloatStand]::Lower($own); $part_.Steps = $lower; $part_.Mode = 'Group' }
        }
        [ProgramRunner]$runner = [ProgramRunner]::new($folder, $this.Qemu, $this.Seconds, $this.Noise); $this.All = $runner.Run($program, $in, $given, $to, $kept, $given.Length)
        [int]$done = [BitConverter]::ToInt32($this.All, 44); [int]$ran = [BitConverter]::ToInt32($this.All, [JoinedProgram]::PartAt); if ($done -ne 1 -or $ran -ne $many) { throw "$ran of $many layers ran, done says $done, wait $([BitConverter]::ToInt32($this.All, 176))." }
        $this.Said.Add("layers $first to $($first + $many - 1): $([int]$runner.Took) s in QEMU, $($runner.CodeBytes) bytes of program, $($program.Used) of fast memory"); for ([int]$n = 0; $n -lt $many; $n++) { $this.Near($first + $n, [LayersCall]::OutputsAt + $n * [LayersCall]::XBytes) }; $this.Near($first + $many - 1, [LayersCall]::XAt)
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
