# Runs a program of one call (StepProgram.ps1) in QEMU's user mode: an ELF file with the program, fast memory full of noise, the input and what was given, and a beginning that calls it and writes out what it made. PSC compiles it with StepProgram.ps1.
# It needs a program made for QEMU ($Emulate): stand-ins for the matrix unit and the copies, and Linux threads. It says whether the numbers are right, and nothing about time.
class ProgramRunner {
    [string]$Folder; [string]$Qemu; [int]$Seconds; [uint32]$Noise; [int]$CodeBytes; [double]$Took
    # what fast memory has at the beginning at byte StandingAt, in place of noise; or nothing
    [byte[]]$Standing = [byte[]]::new(0); [int]$StandingAt
    ProgramRunner([string]$Folder, [string]$Qemu, [int]$Seconds, [uint32]$Noise) { $this.Folder = $Folder; $this.Qemu = $Qemu; $this.Seconds = $Seconds; $this.Noise = $Noise }
    static [void] Fill([byte[]]$m, [uint32]$seed) { [uint32]$h = $seed; for ([int]$i = 0; $i -lt $m.Length; $i++) { $h = $h -bxor ($h -shl 13); $h = $h -bxor ($h -shr 17); $h = $h -bxor ($h -shl 5); $m[$i] = [byte]($h -band 255) } }
    static [void] Half([byte[]]$m, [int]$at, [int]$value) { $m[$at] = [byte]($value -band 255); $m[$at + 1] = [byte](($value -shr 8) -band 255) }
    static [void] Word([byte[]]$m, [int]$at, [long]$value) { for ([int]$i = 0; $i -lt 4; $i++) { $m[$at + $i] = [byte](($value -shr (8 * $i)) -band 255) } }
    # r18 fast memory, r20 the input, r21 what was given, from a page in, r23 the output of $outBytes. Gives the first $kept bytes of the output, and behind them what was given from $backAt on.
    [byte[]] Run([StepProgram]$program, [byte[]]$in, [byte[]]$given, [int]$outBytes, [int]$kept, [int]$backAt) {
        [long]$codeAt = 0x100000; [long]$fast = 0x10000000; [long]$inAt = 0x20000000; [long]$givenAt = 0x30000000; [long]$outAt = 0x40000000; if ($given.Length -gt 0x0FF00000) { $outAt = 0x80000000L }; [HexagonCatalog]$catalog = [HexagonCatalog]::V73(); [StepList]$s = [StepList]::new('start')
        $s.Imm(29, $outAt + $outBytes + 65536); $s.Imm(18, $fast); $s.Imm(20, $inAt); $s.Imm(21, $givenAt); $s.Imm(23, $outAt); $s.Steps.Add(@{ Op = 'call-direct'; Label = 'connected_job' })
        for ([int]$n = 0; $n -lt 2; $n++) { [long]$at = $outAt; [long]$many = $kept; if ($n) { $at = $givenAt + 4096 + $backAt; $many = $given.Length - $backAt }; $s.Imm(6, 64); $s.Imm(0, 1); $s.Imm(1, $at); $s.Imm(2, $many); $s.Steps.Add(@{ Op = 'trap0'; i = 1 }) }
        $s.Imm(6, 94); $s.Imm(0, 0); $s.Steps.Add(@{ Op = 'trap0'; i = 1 }); [int]$head_ = $s.Steps.Count; $s.Steps.AddRange($program.K.Steps)
        [Collections.Generic.List[HexagonStep]]$all = [Collections.Generic.List[HexagonStep]]::new(); [hashtable[]]$first = $s.Steps.ToArray(); $all.AddRange([HexagonStep]::FromTables($catalog, $first))
        foreach ($part in $program.Parts) { [hashtable[]]$steps = [hashtable[]]$part.Steps; [HexagonStep[]]$list = [HexagonStep]::FromTables($catalog, $steps); if ([string]$part.Mode -ceq 'Group') { $list = [HexagonPackets]::Group($catalog, $list, [HexagonPacketOptions]::Create(4, 63, $true)) }; $all.AddRange($list) }
        [HexagonStep[]]$whole = $all.ToArray(); $layout = [HexagonLayout]::Create($catalog, $whole)
        # where a thread begins, as PhoneLibrary fills it in: the distance from its add-pc, which the next two steps hold. Programs for QEMU start theirs themselves; the crew's trial asks for them as on the phone
        if ($program.Wired.Count) {
            foreach ($one in $program.Wired) { [int]$n = $head_ + [int]$one.At; [long]$distance = [long]$layout.Labels.get_Item([string]$one.To) - [long]$layout.At[$n]; $first[$n + 1]['i'] = $distance -band 65535L; $first[$n + 2]['i'] = ($distance -shr 16) -band 65535L }
            [HexagonStep[]]$again = [HexagonStep]::FromTables($catalog, $first); $again.CopyTo($whole, 0); $layout = [HexagonLayout]::Create($catalog, $whole)
        }
        [byte[]]$code = [byte[]]::new([int]$layout.Size); [HexagonEncoder]::Encode([HexagonEncoder]::Create($catalog), $whole, $layout, 0L, [Collections.Generic.Dictionary[string, long]]::new(), $code, 0)
        # 32 bits, for machine 164: code, fast memory, input, given behind 4,096 bytes of a header, and room for the output
        [byte[]]$memory = [byte[]]::new(8388608); [ProgramRunner]::Fill($memory, $this.Noise); if ($this.Standing.Length) { $this.Standing.CopyTo($memory, $this.StandingAt) }; [byte[]]$head = [byte[]]::new(65536); [byte[]]$mark = [byte[]]@(0x7F, 0x45, 0x4C, 0x46, 1, 1, 1); $mark.CopyTo($head, 0)
        [ProgramRunner]::Half($head, 16, 2); [ProgramRunner]::Half($head, 18, 164); [ProgramRunner]::Half($head, 40, 52); [ProgramRunner]::Half($head, 42, 32); [ProgramRunner]::Half($head, 44, 5); [ProgramRunner]::Word($head, 20, 1); [ProgramRunner]::Word($head, 24, $codeAt); [ProgramRunner]::Word($head, 28, 52); [ProgramRunner]::Word($head, 36, 0x73)
        [string]$file = [IO.Path]::Combine($this.Folder, "run-$([Environment]::ProcessId)-$($this.Noise)"); [IO.FileStream]$stream = [IO.File]::Create($file); [int]$entry = 52; [long]$from = 65536; [byte[][]]$pieces = [byte[][]]::new(5); $pieces[0] = $code; $pieces[1] = $memory; $pieces[2] = $in; $pieces[3] = $given; $pieces[4] = [byte[]]::new(0)
        [long[]]$places = [long[]]@($codeAt, $fast, $inAt, ($givenAt + 4096), $outAt); try {
            for ([int]$n = 0; $n -lt 5; $n++) {
                # the given starts a page into its 64 KB
                [long]$skip = $places[$n] % 65536; [long]$more = 0; if ($n -eq 4) { $more = $outBytes + 131072 }; [long]$flags = 6; if ($n -eq 0) { $flags = 5 }; $stream.Position = $from + $skip; $stream.Write($pieces[$n], 0, $pieces[$n].Length)
                foreach ($value in [long[]]@(1, ($from + $skip), $places[$n], $places[$n], $pieces[$n].Length, ($pieces[$n].Length + $more), $flags, 65536)) { [ProgramRunner]::Word($head, $entry, $value); $entry += 4 }; $from = ($from + $skip + $pieces[$n].Length + 65535) -band -65536
            }
            $stream.Position = 0; $stream.Write($head, 0, $head.Length)
        } finally { $stream.Dispose() }
        [IO.File]::SetUnixFileMode($file, [IO.UnixFileMode]448); [Diagnostics.Stopwatch]$clock = [Diagnostics.Stopwatch]::StartNew(); [IO.MemoryStream]$said = [IO.MemoryStream]::new()
        try {
            [Diagnostics.ProcessStartInfo]$info = [Diagnostics.ProcessStartInfo]::new($this.Qemu); $info.ArgumentList.Add('-cpu'); $info.ArgumentList.Add('v73'); $info.ArgumentList.Add($file); $info.RedirectStandardOutput = $true; [Diagnostics.Process]$process = [Diagnostics.Process]::Start($info)
            [Threading.Tasks.Task]$copying = $process.StandardOutput.BaseStream.CopyToAsync($said); if (!$process.WaitForExit(1000 * $this.Seconds)) { $process.Kill($true); throw "The program was still running after $($this.Seconds) s." }; $copying.Wait(); if ($process.ExitCode) { throw "The program ended with $($process.ExitCode)." }
        } finally { [IO.File]::Delete($file) }
        $this.CodeBytes = $code.Length; $this.Took = $clock.Elapsed.TotalSeconds; if ($said.Length -ne [long]$kept + $given.Length - $backAt) { throw "The program wrote $($said.Length) bytes." }; return $said.ToArray()
    }
}
