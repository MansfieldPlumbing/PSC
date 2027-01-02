# The files of the front's call (TokenCall.Program.ps1), as PowerML's experiments/ring-stream/RingStream.Check.Host.ps1 reads them, and the same call in QEMU. PSC compiles it behind Records.ps1, Fixtures.ps1 and Ends.Arithmetic.ps1.
# What has to come out is made by exact arithmetic on the PC, never by the program: each number rounded once.

# A part of the table to the chip's packing. Each row has a power of two of its own
class TokenThread {
    [int]$First; [int]$End; [byte[]]$Raw; [byte[]]$Given; [string]$Fault = ''
    [void] Go() {
        [int]$n = $this.End - $this.First; if (!$n) { return }; [sbyte[]]$t = [sbyte[]]::new(5120 * $n); [BonsaiPlain]::Codes($this.Raw, 40, $t, 0, $n); [double[]]$s = [BonsaiPlain]::Scales($this.Raw, 40 * $n); [int[]]$least = [int[]]::new($n); $null = [BonsaiPlain]::Least($s, 40, $least)
        for ([int]$r = 0; $r -lt $n; $r++) { [EndsPlain]::Pack($t, $s, $r, $least[$r], $this.Given, [TokenCall]::RowAt($this.First + $r)) }
    }
    static [void] Begin([object]$given) { [TokenThread]$one = [TokenThread]$given; try { $one.Go() } catch [Exception] { $one.Fault = $_.Exception.Message } }
    # 1,120 bytes a row in the file. A file is read by one thread, $many rows for each at a time
    static [void] Table([TensorModel]$file, [byte[]]$given, [int]$threads) {
        [Tensor]$words = $file.Find('model.language_model.embed_tokens.weight'); if ([int]$words.Dimensions[0] -ne [TokenCall]::Tokens) { throw 'The embedding has another number of tokens.' }; [Threading.ParameterizedThreadStart]$begin = [TokenThread]::Begin; [int]$many = 4096
        for ([int]$from = 0; $from -lt [TokenCall]::Tokens; $from += $many * $threads) {
            [TokenThread[]]$each = [TokenThread[]]::new($threads); [Threading.Thread[]]$others = [Threading.Thread[]]::new($threads)
            for ([int]$n = 0; $n -lt $threads; $n++) { [TokenThread]$one = [TokenThread]::new(); $one.First = [Math]::Min([TokenCall]::Tokens, $from + $many * $n); $one.End = [Math]::Min([TokenCall]::Tokens, $one.First + $many); $one.Given = $given; if ($one.End -gt $one.First) { $one.Raw = $words.Bytes(1120L * $one.First, 1120 * ($one.End - $one.First)) }; $each[$n] = $one; $others[$n] = [Threading.Thread]::new($begin); $others[$n].Start($one) }
            for ([int]$n = 0; $n -lt $threads; $n++) { $others[$n].Join() }; for ([int]$n = 0; $n -lt $threads; $n++) { if ($each[$n].Fault) { throw $each[$n].Fault } }
        }
    }
}

class TokenFixture {
    # 128 tokens from all over the table, its first and its last among them, and one twice
    static [int[]] Tokens() { [Random]$random = [Random]::new(20270102); [int[]]$made = [int[]]::new([TokenCall]::Rows); for ([int]$n = 0; $n -lt $made.Length; $n++) { $made[$n] = $random.Next([TokenCall]::Tokens) }; $made[0] = 0; $made[1] = [TokenCall]::Tokens - 1; $made[6] = $made[5]; return $made }
    static [byte[]] Given([TensorModel]$file, [int]$threads) { [byte[]]$made = [byte[]]::new([TokenCall]::GivenBytes()); [EndsPlain]::Bits([EndFixture]::Signs($file), $made, 0); [TokenThread]::Table($file, $made, $threads); return $made }
    static [byte[]] Input([int[]]$tokens, [int]$rows) { [byte[]]$made = [byte[]]::new([TokenCall]::InBytes); [Buffer]::BlockCopy($tokens, 0, $made, 0, 4 * $tokens.Length); [BonsaiRecord]::PutWord($made, 512, $rows); return $made }
    # the exact x of the first $rows tokens; the other rows stay zeros. And it against the layer reference's embedding, which goes another way: no number may be off by more than the rounding
    static [byte[]] Expected([TensorModel]$file, [int[]]$tokens, [int]$rows) {
        [Tensor]$words = $file.Find('model.language_model.embed_tokens.weight'); [byte[]]$raw = [byte[]]::new(1120 * $rows); for ([int]$r = 0; $r -lt $rows; $r++) { $words.Bytes(1120L * $tokens[$r], 1120).CopyTo($raw, 1120 * $r) }
        [sbyte[]]$t = [sbyte[]]::new(5120 * $rows); [BonsaiPlain]::Codes($raw, 40, $t, 0, $rows); [double[]]$s = [BonsaiPlain]::Scales($raw, 40 * $rows); [int[]]$least = [int[]]::new($rows); $null = [BonsaiPlain]::Least($s, 40, $least); [double[]]$signs = [EndFixture]::Signs($file); [int[]]$x = [int[]]::new([TokenCall]::Rows * 5120)
        for ([int]$r = 0; $r -lt $rows; $r++) { [EndsPlain]::Token($t, $s, $r, $least[$r], $signs, $x, 5120 * $r) }
        # it takes 64 rows at a time
        for ([int]$from = 0; $from -lt $rows; $from += 64) {
            [int]$n = [Math]::Min(64, $rows - $from); [sbyte[]]$codes = [sbyte[]]::new(327680); [double[]]$steps = [double[]]::new(2560); [Array]::Copy($t, 5120 * $from, $codes, 0, 5120 * $n); [Array]::Copy($s, 40 * $from, $steps, 0, 40 * $n); [double[]]$other = [BonsaiPlain]::Embed($codes, $steps, $signs)
            for ([int]$i = 0; $i -lt 5120 * $n; $i++) { if ([Math]::Abs($other[$i] * 1048576 - $x[5120 * $from + $i]) -gt 0.51) { throw "The two ways to the embedding differ at row $from, number $i." } }
        }
        [byte[]]$made = [byte[]]::new([TokenCall]::XBytes); [Buffer]::BlockCopy($x, 0, $made, 0, $made.Length); return $made
    }
    static [string] Write([string]$weights, [string]$out, [int]$rows, [int]$threads) {
        [TensorModel]$file = [Safetensors]::Open($weights); [int[]]$tokens = [TokenFixture]::Tokens(); [byte[]]$given = [TokenFixture]::Given($file, $threads); [byte[]]$want = [TokenFixture]::Expected($file, $tokens, $rows); $file.Close()
        [string]$said = [BonsaiFixture]::Write($out, [TokenFixture]::Input($tokens, $rows), $given, 'tokencall', [TokenCall]::OutBytes()); [IO.File]::WriteAllBytes([IO.Path]::Combine($out, 'check-expected.bin'), $want); return "$said, x $([BonsaiFixture]::Hash($want))"
    }
}

# A fixture's call in QEMU. With $Unknown a number that is no token stands in row 9: the call has to end with 2 and say so
class TokenCheck {
    [string]$Qemu = 'qemu-hexagon'; [int]$Seconds = 300; [uint32]$Noise = 362436069; [bool]$Slow; [Collections.Generic.List[string]]$Said
    TokenCheck() { $this.Said = [Collections.Generic.List[string]]::new() }
    [void] Call([string]$folder, [int]$unknown) {
        [byte[]]$in = [IO.File]::ReadAllBytes([IO.Path]::Combine($folder, 'check-in.bin')); [byte[]]$given = [IO.File]::ReadAllBytes([IO.Path]::Combine($folder, 'check-tables.bin')); [byte[]]$want = [IO.File]::ReadAllBytes([IO.Path]::Combine($folder, 'check-expected.bin')); if ($unknown) { [BonsaiRecord]::PutWord($in, 36, $unknown) }
        [TokenCallProgram]$program = [TokenCallProgram]::new($true, $this.Slow); $program.Build(); [ProgramRunner]$runner = [ProgramRunner]::new($folder, $this.Qemu, $this.Seconds, $this.Noise); [byte[]]$all = $runner.Run($program, $in, $given, [TokenCall]::OutBytes(), 4096 + $want.Length, $given.Length)
        [int]$done = [BitConverter]::ToInt32($all, 44); [int]$quit = [BitConverter]::ToInt32($all, 176); if ($unknown) { if ($done -ne 2 -or $quit -ne 10) { throw "tokencall: an unknown token gave done $done, word 176 $quit." }; $this.Said.Add("token $unknown, which the table doesn't have: the call says so, row 9"); return }; if ($done -ne 1 -or $quit) { throw "tokencall: done says $done, word 176 $quit." }
        [int]$wrong = 0; for ([int]$i = 0; $i -lt $want.Length; $i++) { if ($want[$i] -ne $all[4096 + $i]) { $wrong++ } }; if ($wrong) { throw "tokencall: $wrong of $($want.Length) bytes are not the exact ones." }
        $this.Said.Add("tokencall, $([BitConverter]::ToInt32($in, 512)) tokens: $($runner.Took.ToString('0.0')) s in QEMU, $($runner.CodeBytes) bytes of program, all $($want.Length) bytes of x exact")
    }
}
