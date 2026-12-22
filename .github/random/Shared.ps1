# Shared by the random-program tests. Everything random comes from the seed, so a seed is enough to repeat a failure.
Set-StrictMode -Version 3
$ErrorActionPreference = 'Stop'

class Outcome {
    [string]$Test
    [int]$Seed
    [int]$Compared
    [int]$Known          # differences from PowerShell that are intended
    [string]$Failure     # empty when everything agreed
    [string]$Program     # the failing program
}

class Finished { [int]$Code; [string]$Output; [string]$Problem; [bool]$TimedOut }

function Set-Seed([int]$seed) { $script:Random = [Random]::new($seed) }
function Get-Roll { $script:Random.NextDouble() }
# Both ends are included.
function Get-Between([int]$low, [int]$high) { $script:Random.Next($low, $high + 1) }
function Get-Pick([object[]]$from) { $from[$script:Random.Next($from.Length)] }

function Invoke-Program([string]$path, [string[]]$arguments, [string]$typed, [int]$seconds) {
    $start = [Diagnostics.ProcessStartInfo]::new($path)
    foreach ($argument in $arguments) { $start.ArgumentList.Add($argument) }
    $start.RedirectStandardInput = $start.RedirectStandardOutput = $start.RedirectStandardError = $true
    $start.StandardInputEncoding = $start.StandardOutputEncoding = $start.StandardErrorEncoding = [Text.UTF8Encoding]::new($false)
    $process = [Diagnostics.Process]::Start($start)
    try {
        $output = $process.StandardOutput.ReadToEndAsync(); $problem = $process.StandardError.ReadToEndAsync()
        # A program that has already stopped no longer reads; its exit code tells the story.
        try { $process.StandardInput.Write($typed); $process.StandardInput.Close() } catch [IO.IOException] { $null = $_ }
        $late = !$process.WaitForExit($seconds * 1000)
        if ($late) { $process.Kill($true); $process.WaitForExit() }
        [Finished]@{ Code = $process.ExitCode; Output = $output.Result; Problem = $problem.Result; TimedOut = $late }
    } finally { $process.Dispose() }
}

# The first line where two outputs part, with the lines before it.
function Get-FirstDifference([string]$leftName, [string]$left, [string]$rightName, [string]$right) {
    $a = $left.Split("`n"); $b = $right.Split("`n")
    for ($i = 0; $i -lt [Math]::Max($a.Length, $b.Length); $i++) {
        $x = if ($i -lt $a.Length) { $a[$i] } else { '<end>' }; $y = if ($i -lt $b.Length) { $b[$i] } else { '<end>' }
        if ($x -cne $y) {
            $before = if ($i) { $a[[Math]::Max(0, $i - 3)..($i - 1)] -join "`n" } else { '' }
            return "line $($i + 1)`n$leftName`: $x`n$rightName`: $y`nbefore it:`n$before"
        }
    }
    ''
}

class Session { [string[]]$Definitions; [string[]]$Lines }

# Leaves out one line at a time for as long as the session still fails, so what is reported is short.
function Get-ShortSession([string]$test, [int]$seed, [Session]$session, [string]$prompt, [string]$folder) {
    $clock = [Diagnostics.Stopwatch]::StartNew()
    # A session that hangs is slow to shorten, so there is a limit.
    for ($i = $session.Lines.Length - 1; $i -ge 0 -and $clock.Elapsed.TotalMinutes -lt 1; $i--) {
        # The lines that create the variables stay: PSC> refuses a whole line over a missing one, PowerShell only when it gets there.
        if ($session.Lines[$i].StartsWith('[')) { continue }
        $kept = @(for ($k = 0; $k -lt $session.Lines.Length; $k++) { if ($k -ne $i) { $session.Lines[$k] } })
        $shorter = [Session]@{ Definitions = $session.Definitions; Lines = $kept }
        $again = Compare-Session "$test-short" $seed @($shorter) $prompt $folder $false
        if ($again.Failure -and !$again.Failure.StartsWith('PowerShell ran')) { $session = $shorter }
    }
    $session
}

# Types every session at PSC> and runs it in PowerShell, and compares what each line printed.
function Compare-Session([string]$test, [int]$seed, [Session[]]$sessions, [string]$prompt, [string]$folder, [bool]$shorten = $true) {
    $outcome = [Outcome]@{ Test = $test; Seed = $seed }
    $script = [Collections.Generic.List[string]]::new()
    foreach ($session in $sessions) { $script.AddRange($session.Definitions) }
    $script.Add('Set-StrictMode -Version 3'); $script.Add('$ErrorActionPreference = ''Stop''')
    for ($n = 0; $n -lt $sessions.Length; $n++) {
        $script.Add("function Session$n {")
        foreach ($line in $sessions[$n].Lines) { $script.Add("try{ $line }catch{ [Console]::WriteLine('ERR' + `$_.FullyQualifiedErrorId) }`n[Console]::WriteLine('=-=')") }
        $script.Add("}`nSession$n | ForEach-Object { if(`$null -ne `$_){ [Console]::WriteLine([string]`$_) } }; [Console]::WriteLine('=====')")
    }
    $file = Join-Path $folder "$test$seed.ps1"
    [IO.File]::WriteAllText($file, $script -join "`n")
    $reference = Invoke-Program ([Environment]::ProcessPath) @('-NoProfile', '-File', $file) '' 300
    $expected = $reference.Output.Split("=====`n")
    if ($expected.Length -ne $sessions.Length + 1) {
        $outcome.Failure = "PowerShell ran $($expected.Length - 1) of $($sessions.Length) sessions, so the test itself is wrong: $($reference.Problem)"
        return $outcome
    }
    for ($n = 0; $n -lt $sessions.Length; $n++) {
        $session = $sessions[$n]
        $typed = ($session.Definitions -join "`n") + "`nWrite-Host '=-='`n" + (($session.Lines | ForEach-Object { "$_`nWrite-Host '=-='`n" }) -join '')
        $run = Invoke-Program $prompt @() $typed 20
        $answers = $run.Output.Replace('PSC> ', '').Split("=-=`n"); $wanted = $expected[$n].Split("=-=`n"); $why = ''
        if ($run.TimedOut -or $run.Code) { $why = if ($run.TimedOut) { 'PSC> did not finish in 20 seconds.' } else { "PSC> stopped with exit code $($run.Code)." } }
        elseif ($answers[0].Contains("`n  ")) { $why = "PSC> refused a definition:`n$($answers[0])" }
        else {
            for ($i = 0; $i -lt $session.Lines.Length; $i++) {
                $outcome.Compared++
                $ours = if ($i + 1 -lt $answers.Length) { $answers[$i + 1] } else { '<nothing>' }
                if ($ours -ceq $wanted[$i]) { continue }
                # A stopped line prints its reason, then the line, then ^^^ under the part that stopped, both two spaces in.
                $oursLines = $ours.Split("`n"); $mark = -1
                for ($k = 2; $k -lt $oursLines.Length; $k++) { $under = $oursLines[$k].Trim(); if ($under -and !$under.Trim([char]'^') -and $oursLines[$k].StartsWith('  ')) { $mark = $k - 1; break } }
                $reason = if ($mark -gt 0) { $oursLines[$mark - 1] } else { '' }
                $wantedLines = $wanted[$i].Split("`n")
                if ($mark -gt 0 -and $wantedLines.Length -ge 2 -and $wantedLines[-2].StartsWith('ERR')) {
                    # Both stopped. What they printed before that has to agree.
                    if ((@($oursLines | Select-Object -First ($mark - 1)) -join "`n") -ceq (@($wantedLines | Select-Object -SkipLast 2) -join "`n")) {
                        # Without its variable, PSC> refuses a later line as a whole and PowerShell only fails when it gets there.
                        if ($session.Lines[$i].StartsWith('[')) { break }
                        continue
                    }
                }
                # Intended: PSC> refuses a result that does not fit, where PowerShell turns it into a double, and it limits depth.
                # The two have different values from here on, so the rest of the session says nothing.
                if ($reason.Contains('does not fit') -or $reason.Contains('too deeply') -or $reason.Contains('has no value yet')) { $outcome.Known++; break }
                $why = "line: $($session.Lines[$i])`nPSC>:`n$ours`nPowerShell:`n$($wanted[$i])"
                break
            }
        }
        if ($why) {
            if ($shorten) {
                $short = Get-ShortSession $test $seed $session $prompt $folder
                $why = (Compare-Session "$test-short" $seed @($short) $prompt $folder $false).Failure; $session = $short
            }
            $outcome.Failure = if ($shorten) { "session $n, shortened. $why" } else { $why }
            $outcome.Program = (@($session.Definitions) + $session.Lines) -join "`n"
            return $outcome
        }
    }
    [IO.File]::Delete($file)
    $outcome
}
