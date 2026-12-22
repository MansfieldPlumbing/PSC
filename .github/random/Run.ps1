# Runs one random-program test over many seeds, as many at a time as the machine has processors.
# Prints one line when everything agrees, and the seed with its failing program when something does not.
param(
    [Parameter(Mandatory)][ValidateSet('PromptClasses', 'PromptFunctions', 'NativeClasses')][string]$Test,
    [Parameter(Mandatory)][int]$FirstSeed, [Parameter(Mandatory)][int]$Seeds, [Parameter(Mandatory)][int]$Count,
    [Parameter(Mandatory)][string]$Compiler, [string]$Prompt, [Parameter(Mandatory)][string]$Folder
)
$ErrorActionPreference = 'Stop'
$here = $PSScriptRoot; $clock = [Diagnostics.Stopwatch]::StartNew()
$results = @($FirstSeed..($FirstSeed + $Seeds - 1) | ForEach-Object -ThrottleLimit ([Environment]::ProcessorCount) -Parallel {
    $seed = $_; $folder = $using:Folder
    try {
        if ($using:Test -cne 'NativeClasses') { & "$using:here/$using:Test.ps1" -Seed $seed -Count $using:Count -Prompt $using:Prompt -Folder $folder }
        # Odd seeds are also compared with PowerShell; even seeds add what only .NET can answer.
        else { & "$using:here/NativeClasses.ps1" -Seed $seed -Count $using:Count -Hard:($seed % 2 -eq 0) -Compiler $using:Compiler -Folder $folder }
    } catch { [ordered]@{ Test = $using:Test; Seed = $seed; Compared = 0; Known = 0; Failure = "The test itself failed: $($_.Exception.Message)"; Program = $_.ScriptStackTrace } }
})
$failed = @($results | Where-Object { $_.Failure } | Sort-Object { $_.Seed })
$lines = 0; $known = 0; foreach ($result in $results) { $lines += $result.Compared; $known += $result.Known }
$what = @{ PromptClasses = 'Random classes typed at PSC>'; PromptFunctions = 'Random functions typed at PSC>'; NativeClasses = 'Random classes compiled by NativeCil' }[$Test]
$report = [Collections.Generic.List[string]]::new()
$report.Add("$what`: $($Seeds - $failed.Length) of $Seeds seeds agree ($FirstSeed to $($FirstSeed + $Seeds - 1), $Count programs each, $lines lines compared, $known known differences, $([int]$clock.Elapsed.TotalMinutes) minutes).")
foreach ($result in $failed | Select-Object -First 3) {
    $fence = '```'
    $report.Add("`n**$($result.Test), seed $($result.Seed)**`n${fence}text`n$($result.Failure)`n$fence")
    if ($result.Program) { $report.Add("${fence}powershell`n$($result.Program)`n$fence") }
}
if ($failed.Length -gt 3) { $report.Add("`nAlso failing, not shown: seeds $(@($failed | Select-Object -Skip 3 | ForEach-Object { $_.Seed }) -join ', ').") }
if ($results.Length -ne $Seeds) { $report.Add("`nOnly $($results.Length) of $Seeds seeds gave a result.") }
$report -join "`n"
if ($env:GITHUB_STEP_SUMMARY) { $report -join "`n" | Out-File $env:GITHUB_STEP_SUMMARY -Append }
if ($failed.Length -or $results.Length -ne $Seeds) { exit 1 }
