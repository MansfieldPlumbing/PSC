<#
.SYNOPSIS
Measures what DirectML does on a graphics card, one operator at a time, from the outside: speed, answers and memory.
.DESCRIPTION
Takes every kind of operator that Stable Diffusion 1.5 and Demucs use, at sizes those two really have, and runs each one:
  half     16-bit numbers, 16-bit sums allowed, the driver's own kernels allowed. This is how StableDiffusion.ps1 runs.
  half-own the same with the driver's kernels (meta commands) off, so only DirectML's own shaders
  half-32  16-bit numbers, 16-bit sums not allowed
  full-16  32-bit numbers, 16-bit sums allowed
  full     32-bit numbers and sums. The other four are compared with its answers.
First of all it checks that the card is steady: the same 139 operators back to back for ten seconds, with no pauses, compared bit for bit with
the answer it gave with a pause after each. If they differ it stops, because nothing measured on such a card can be trusted. It looks again at
the end. Unsteady answers come from the card, its clocks, its voltage or its cooling, not from the program that asks.
Then it tries a form of a call that a V340L refused (SOFTMAX with sizes N,1,1,W) and one that DirectML gets wrong on every card tried so far
(SPLIT, then one half times the sigmoid of the other), beside the forms to use instead, against answers that it works out itself. Then it joins more and more operators into one graph and looks for the
length where the answers stop agreeing with the same operators run one by one.
Last it times one compiled graph against the same steps one by one. Times are read from the card's own clock.

DirectML is used only through its documented functions. Its file is not opened, its shaders are not read, and nothing is patched.
Nothing is installed and no settings change.

IF SOMETHING GOES WRONG: small work comes first, each piece of work stays far under the two seconds that Windows allows, and every result is
written as soon as it is known. Run the same command again and it carries on where it stopped. A test that was running when the computer
went down is left out the next time; -Again tries it once more.
.EXAMPLE
pwsh -ExecutionPolicy Bypass -File .\Measure-DirectML.ps1
.EXAMPLE
pwsh -ExecutionPolicy Bypass -File .\Measure-DirectML.ps1 -ListCards
.EXAMPLE
pwsh -ExecutionPolicy Bypass -File .\Measure-DirectML.ps1 -AdapterIndex 1 -Clock "core held at 300 MHz"
.EXAMPLE
pwsh -ExecutionPolicy Bypass -File .\Measure-DirectML.ps1 -AdapterIndex 2 -Only GEMM,CONVOLUTION
.PARAMETER AdapterIndex
Which card, by the number that -ListCards shows. A V340L shows up as two. Left out, it takes the one with the most memory.
.PARAMETER ListCards
Shows the cards and stops.
.PARAMETER Only
Only these parts: forms, joined, operators, graph, or names of operators such as GEMM.
.PARAMETER Rounds
How many timed runs of each test, after the ones that don't count. The middle one is what gets reported.
.PARAMETER SaveTo
The one results file. Left out: directml-results-card<number>.csv beside this script.
.PARAMETER Clock
The clocks and power table the card runs at, in your own words, such as "core held at 300 MHz". Windows doesn't tell this script, and a time
means little without them. It is kept with the results, and results at other clocks need another -SaveTo.
.PARAMETER Again
Also repeat tests that failed or were running when the last run stopped.
.PARAMETER Trace
Also writes down every DirectML and Direct3D 12 call that this script makes, with sizes, flags and times, in a second file ending in
-trace.csv, and names each operator on the card's command lists. It is slower, so take the times from a run without it.
.NOTES
RECORDING WITH PIX, beside -Trace:
  1. In PIX, choose Launch Win32. Path: where pwsh.exe is. Arguments: -File <this script> -Trace -Only GEMM -SaveTo <a new file>
  2. Leave "For GPU Capture" unticked, launch, and press Start Timing Capture.
  3. When the script ends, the recording opens. The lanes of the graphics queue show each hand-over and each piece of work, and the
     events named "GEMM ..." say which operator it was. The Doing column of the trace file has the same names in the same order.
Use a timing capture, not a GPU capture: a GPU capture also stores the shaders that DirectML hands to the driver, and this study
leaves those alone.

#>
#requires -Version 7.4
[CmdletBinding()]
param(
    [int] $AdapterIndex = -1,
    [switch] $ListCards,
    [string[]] $Only = @(),
    [ValidateRange(3, 1000)][int] $Rounds = 15,
    [string] $SaveTo = '',
    [string] $Clock = '',
    [switch] $Again,
    [switch] $Trace
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '../directml-graph/DirectML.ps1')
foreach ($part in 'Trace', 'Work', 'Checks') { . (Join-Path $PSScriptRoot "$part.ps1") }

# ==============================================================================
# Getting ready
# ==============================================================================

$Only = @($Only | ForEach-Object { $_.Split(',') } | ForEach-Object { $_.Trim() } | Where-Object { $_ })
$parts = @('forms', 'joined', 'operators', 'graph') + @(Import-Csv -LiteralPath (Join-Path $PSScriptRoot 'cases.csv') | ForEach-Object Kind | Select-Object -Unique)
foreach ($one in $Only) { if ($parts -notcontains $one) { throw "There is no part '$one'. There are $($parts -join ', ')." } }
if (-not $SaveTo -and $AdapterIndex -ge 0) { $SaveTo = Join-Path $PSScriptRoot "directml-results-card$AdapterIndex.csv" }
if ($Trace) {
    $tracePath = $SaveTo ? [System.IO.Path]::ChangeExtension($SaveTo, $null).TrimEnd('.') + '-trace.csv' : (Join-Path $PSScriptRoot 'directml-results-trace.csv')
    [CallTrace]::Open($tracePath)
}

if ($ListCards) { [D3D12Context]::Cards() | Format-Table Index, Name, @{ L = 'GB'; E = { [Math]::Round($_.DedicatedVramBytes / 1GB, 1) } }, @{ L = 'Software'; E = { $_.IsSoftware() } }; return }
$map = [DmlMap]::Open((Join-Path $PSScriptRoot '../directml-map')); $ctx = $Trace ? [D3D12Context]::new($AdapterIndex, [CallTrace]::new()) : [D3D12Context]::new($AdapterIndex)
if (-not $SaveTo) { $SaveTo = Join-Path $PSScriptRoot "directml-results-card$($ctx.AdapterInfo.Index).csv" }

$Ptr = [IntPtr]; $UInt = [uint]
function Read-Feature([int] $Feature, [int] $Bytes, [uint] $Ask = 0) {
    $p = $ctx.Arena.Alloc($Bytes); [NativeArena]::W32($p, 0, $Ask)
    if ([int]$ctx.Binder.CallCom($ctx.D3DDevice, 13, [int], [Type[]]@([int], $Ptr, $UInt), [object[]]@($Feature, $p, [uint]$Bytes)) -lt 0) { return $null }
    return $p
}
$model = 0; foreach ($ask in 0x66, 0x65, 0x64, 0x63, 0x62, 0x60) { $f = Read-Feature 7 4 $ask; if ($null -ne $f) { $model = [NativeArena]::R32($f, 0); break } }
$f = Read-Feature 23 12; $native16 = $null -ne $f -and [NativeArena]::R32($f, 8) -ne 0      # Native16BitShaderOpsSupported
$levels = $ctx.Arena.UInt32Array([uint[]]@(0x1000, 0x2000, 0x2100, 0x3000, 0x3100, 0x4000, 0x4100, 0x5000, 0x5100, 0x5200, 0x6000, 0x6100, 0x6200, 0x6300, 0x6400))
$ask = $ctx.Arena.Alloc(16); [NativeArena]::W32($ask, 0, 15); [NativeArena]::WP($ask, 8, $levels); $level = $ctx.Arena.Alloc(4)
$null = $ctx.Binder.CallCom($ctx.DmlDevice1, 7, [int], [Type[]]@([int], $UInt, $Ptr, $UInt, $Ptr), [object[]]@(1, [uint]16, $ask, [uint]4, $level))
$version = $ctx.Arena.Alloc(8); $driver = 'unknown'
if ([int]$ctx.Binder.CallCom($ctx.Adapter, 9, [int], [Type[]]@($Ptr, $Ptr), [object[]]@($ctx.Arena.Guid('54ec77fa-1377-44e6-8c32-88fd5f44c84c'), $version)) -ge 0) {
    $low = [NativeArena]::R32($version, 0); $high = [NativeArena]::R32($version, 4); $driver = "$($high -shr 16).$($high -band 65535).$($low -shr 16).$($low -band 65535)"
}
$file = [System.Diagnostics.Process]::GetCurrentProcess().Modules | Where-Object ModuleName -eq 'DirectML.dll' | Select-Object -First 1
$freq = $ctx.Arena.Alloc(8)
[NativeArena]::CheckHr([int]$ctx.Binder.CallCom($ctx.Queue, 16, [int], [Type[]]@($Ptr), [object[]]@($freq)), 'GetTimestampFrequency')
$tick = [double][NativeArena]::R64($freq, 0)

$card = "$($ctx.AdapterInfo.Name), number $($ctx.AdapterInfo.Index), driver $driver, DirectML $($file ? $file.FileVersionInfo.ProductVersion : 'unknown'), feature level $('{0:X}' -f [NativeArena]::R32($level, 0)), shader model $($model -shr 4).$($model -band 15), native 16-bit $($native16 ? 'yes' : 'no'), $([System.Runtime.InteropServices.RuntimeInformation]::OSDescription), clocks: $($Clock ? $Clock : 'not given')"
Write-Host $card
if (-not $Clock) { Write-Host 'Say what the card runs at with -Clock "core held at 300 MHz", or whatever it is. The times mean little without it.' }
$results = [ResultFile]::new($SaveTo)
$before = $null
if ($results.Last.TryGetValue('card|', [ref] $before) -and $before.Note -ne $card) { throw "$SaveTo has results of another card, driver, DirectML or clocks: $($before.Note). Give another -SaveTo." }
if ($before -and ($results.Last.Keys -notcontains 'steady|at the start' -or $results.Status('steady', 'at the end') -eq 'failed' -or ($results.Status('steady', 'at the start') -eq 'failed' -and ($results.Last.Values | Where-Object { $_.Test -notin 'card', 'steady' -and $_.Status -eq 'ok' })))) { throw "$SaveTo has results from a time when the card was not known to be steady. Give another -SaveTo, or move that file away." }
if (-not $before) { $results.Write(@{ Test = 'card'; Status = 'ok'; Note = $card }) } else { Write-Host 'Carrying on from the last run.' }

$numbers = [MadeUpNumbers]::new()
$speed = @{}            # work done in a millisecond by the last test of its sort, to foresee how long the next one takes
$heavy = 'CONVOLUTION', 'GEMM'

function Want([string] $Part, [string] $Kind = '') { return $Only.Count -eq 0 -or $Only -contains $Part -or ($Kind -and $Only -contains $Kind) }
function Get-Median([double[]] $Values) { $s = @($Values | Sort-Object); $m = $s.Count -shr 1; if ($s.Count % 2) { return $s[$m] }; return ($s[$m - 1] + $s[$m]) / 2 }

# What an earlier run said about this test, unless its shape has changed since.
function Get-Status([hashtable] $About, [string] $Way) { $row = $null; if ($results.Last.TryGetValue("$($About.Test)|$Way", [ref] $row) -and $row.Shape -eq $About.Shape) { return $row.Status }; return '' }

# How far one answer is from another: 0 is the same, 0.01 is one percent, endless when a number is NaN or endless, -1 when all are zero.
function Get-Difference([byte[]] $Want, [uint] $WantType, [byte[]] $Got, [uint] $GotType) {
    $a = $WantType -eq 1 ? 4 : 2; $b = $GotType -eq 1 ? 4 : 2; $n = [int][Math]::Min($Want.Length / $a, $Got.Length / $b); $signal = 0.0; $noise = 0.0; $step = [Math]::Max(1, [int][Math]::Floor($n / 20000))
    for ($i = 0; $i -lt $n; $i += $step) {
        $x = [double]($a -eq 4 ? [BitConverter]::ToSingle($Want, 4 * $i) : [BitConverter]::ToHalf($Want, 2 * $i)); $y = [double]($b -eq 4 ? [BitConverter]::ToSingle($Got, 4 * $i) : [BitConverter]::ToHalf($Got, 2 * $i))
        if (-not ([double]::IsFinite($x) -and [double]::IsFinite($y))) { return [double]::PositiveInfinity }
        $signal += $x * $x; $noise += ($x - $y) * ($x - $y)
    }
    if ($signal -eq 0) { return $noise -eq 0 ? -1 : [double]::PositiveInfinity }
    return [Math]::Sqrt($noise / $signal)
}
function Compare-Answers([byte[]] $Want, [uint] $WantType, [byte[]] $Got, [uint] $GotType) {
    $off = Get-Difference $Want $WantType $Got $GotType
    return $off -eq 0 ? 'the same' : ($off -lt 0 ? 'all zeros' : ([double]::IsFinite($off) ? ('off by {0:P3}' -f $off) : 'not finite'))
}

# One test: make the piece, time it, compare its answers, write the line. What it is about to do is on disk before it does it.
function Measure-Piece([hashtable] $About, [string] $Way, [double] $Cost, [string] $Sort, [scriptblock] $Make, [scriptblock] $Check) {
    $was = Get-Status $About $Way; $name = "$($About.Kind) $($About.Shape) $Way"
    if ($was -eq 'ok' -or $was -eq 'left out') { return }
    if ($was -and -not $Again) { Write-Host "  $name`: $($was -eq 'failed' ? 'failed' : 'was running when the last run stopped'), so left out. -Again tries it."; return }
    $row = $About.Clone(); $row.Way = $Way
    if ($speed.ContainsKey($Sort) -and $Cost / $speed[$Sort] -gt 1000) {
        $row.Status = 'left out'; $row.Note = 'would take about {0:N1} s, too near the two seconds that Windows allows' -f ($Cost / $speed[$Sort] / 1000); $results.Write($row); Write-Host "  $name`: $($row.Note)"; return
    }
    [CallTrace]::Doing = $name; $row.Status = 'running'; $results.Write($row); $piece = $null; $work = $null
    try {
        $piece = & $Make
        $work = [TimedWork]::new($ctx, @($piece), 1, $false, @($name)); $null = $work.Run($tick, $false); $once = $work.Run($tick, $false); $work.Dispose(); $work = $null
        $times = [int][Math]::Clamp([Math]::Ceiling(2 / [Math]::Max(0.001, $once)), 1, 64)
        $work = [TimedWork]::new($ctx, @($piece), $times, $false, @($name)); $rounds = $once -gt 200 ? 5 : $Rounds
        for ($r = -2; $r -lt $rounds; $r++) { $null = $work.Run($tick, $r -ge 0) }
        $ms = Get-Median $work.Card; $span = $work.Card | Measure-Object -Minimum -Maximum; if ($ms -gt 0.2) { $speed[$Sort] = $Cost / $ms }      # smaller ones are mostly the cost of starting
        $row.Milliseconds = $ms; $row.Fastest = [double]$span.Minimum; $row.Slowest = [double]$span.Maximum; $row.ByClock = [double](Get-Median $work.Wall); $row.Repeats = $times
        if ($About['Macs']) { $row.GigaMacs = [double]($About.Macs / $ms / 1e6) }
        $needs = [DmlGraph]::new($ctx, $map).QueryBindingProperties($piece.CompiledOp)
        $row.Temporary = $needs.TemporaryBytes; $row.Persistent = $needs.PersistentBytes; $row.Descriptors = $needs.RequiredDescriptors
        if ($Check) { $row.Answers = & $Check $piece }
        $row.Status = 'ok'; $results.Write($row)
        Write-Host ('  {0,-92}{1,10:N3} ms  {2}' -f $name, $ms, $row.Answers)
    } catch [CardGone] {
        $row.Status = 'stopped'; $row.Note = $_.Exception.Message; $results.Write($row); throw
    } catch {
        $why = $_.Exception.Message; $row.Status = 'failed'; $row.Note = $why
        try { [TimedWork]::StillThere($ctx) } catch { $row.Status = 'stopped'; $row.Note = $_.Exception.Message; $results.Write($row); throw }
        $results.Write($row); Write-Host "  $name`: $why"
    }
    if ($work) { $work.Dispose() }; if ($piece) { $piece.Dispose() }
}

# A compiled operator with its numbers in place, ready to be timed.
function New-Piece([DmlGraph] $Graph, [byte[][]] $Data) {
    $weights = [System.Collections.Generic.Dictionary[string, byte[]]]::new(); $feed = [System.Collections.Generic.Dictionary[string, byte[]]]::new()
    foreach ($def in $Graph.Inputs) { if ($def.OwnedByDml) { $weights[$def.WeightKey] = $Data[$def.Index] } else { $feed[$def.Name] = $Data[$def.Index] } }
    $piece = $Graph.Compile($weights)
    if ([CallTrace]::On) { $t = [System.Text.Encoding]::Unicode.GetBytes("$([CallTrace]::Doing)`0"); $q = $ctx.Arena.Alloc($t.Length); [System.Runtime.InteropServices.Marshal]::Copy($t, 0, $q, $t.Length); $null = $ctx.Binder.CallCom($piece.CompiledOp, 6, [int], [Type[]]@($Ptr), [object[]]@($q)) }
    $piece.Run($feed)
    return $piece
}

# ==============================================================================
# The operators
# ==============================================================================

$ways = [ordered]@{ 'full' = 1, 0; 'full-16' = 1, 1; 'half' = 2, 1; 'half-own' = 2, 3; 'half-32' = 2, 0 }      # type of the numbers, DirectML's flags
$script:reference = $null
$unsteady = @'

STOPPED. This card gives different answers to the same work, so no time or answer from it can be trusted.
That is the card, not DirectML and not this script. If it runs with a power table, clock or voltage of your own, put the original back,
restart the computer and run this again. If it still happens then, look at its cooling and its power supply.
'@
try {
    if (-not (Test-Steady 'at the start')) { Write-Host $unsteady; if ($Trace) { [CallTrace]::On = $false; [CallTrace]::File.Dispose() }; exit 2 }
    if (Want 'forms') { Test-Forms }

    $cases = [System.Collections.Generic.List[OperatorCase]]::new(); $k = 0; foreach ($row in Import-Csv -LiteralPath (Join-Path $PSScriptRoot 'cases.csv')) { $cases.Add([OperatorCase]::Read($row, ++$k)) }
    # and one large product that is nothing but sums
    $cases.Add([OperatorCase]::Read(@{ Op = 54; Kind = 'GEMM'; Type = 1; Role = 'ATensor BTensor'; Holds = 'dd'; In = '1x1x2048x2048 1x1x2048x2048'; Strides = ' '; Out = '1x1x2048x2048'; Settings = 'TransA=0;TransB=1;Alpha=0.02;Beta=0'; Count = 0; Macs = 8589934592; Model = 'made up' }, 0))
    Write-Host "`nOperators, smallest first"
    foreach ($case in $cases | Sort-Object { $_.Macs ? 1 : 0 }, { $_.Macs ? $_.Macs : $_.Elements() }) {
        if (-not (Want 'operators' $case.Kind)) { continue }
        $about = @{ Test = "operator-$($case.Id)"; Kind = $case.Kind; Shape = $case.Shape(); Calls = $case.Count ? "$($case.Count) in $($case.Model)" : $case.Model; Macs = $case.Macs }
        $script:reference = $null
        foreach ($way in $ways.Keys) {
            $type = [uint]$ways[$way][0]; $flags = [uint]$ways[$way][1]
            $make = {
                $g = $case.Graph($ctx, $map, $type, $flags); $data = [byte[][]]::new($g.Inputs.Count)
                for ($i = 0; $i -lt $data.Length; $i++) { $data[$i] = $case.Numbers($i, $numbers, $g.Inputs[$i].Spec) }
                New-Piece $g $data
            }
            $check = {
                param($piece)
                if ($way -eq 'full') { $script:reference = $piece.ReadOutput(0); return 'the measure' }
                if (-not $script:reference) { $nowType = $type; $nowFlags = $flags; $type = [uint]1; $flags = [uint]0; $r = & $make; $script:reference = $r.ReadOutput(0); $r.Dispose(); $type = $nowType; $flags = $nowFlags }
                Compare-Answers $script:reference 1 $piece.ReadOutput(0) $type
            }
            Measure-Piece $about $way ($case.Macs ? $case.Macs : $case.Elements()) ($case.Macs ? "macs-$type" : "elements-$type") $make $check
        }
    }

    if (Want 'joined') { Test-Joined }

    # ==============================================================================
    # One compiled graph against the same steps
    # ==============================================================================

    $about = @{ Test = 'graph'; Kind = 'U-Net, two stages'; Shape = '1x4x64x64, gate by SLICE' }
    if ((Want 'graph') -and (Get-Status $about 'empty lists') -ne 'ok') {
        Write-Host "`nOne compiled graph against the same steps: the first two stages of Stable Diffusion 1.5's U-Net at 512 x 512"
        [CallTrace]::Doing = 'graph'
        if ((Get-Status $about 'one graph') -in '', 'ok' -or $Again) { try {
            $graph = [UnetPiece]::Build($ctx, $map, 64, 2); $weights, $feed = New-UnetNumbers $graph 2
            $results.Write($about + @{ Way = 'one graph'; Status = 'running' }); $whole = @{}
            foreach ($flags in 1, 3) { $graph.ExecutionFlags = $flags; $whole[$flags] = $graph.Compile($weights); $whole[$flags].Run($feed) }
            Write-Host "  Compiling its $($graph.Nodes.Count) operators one by one ..."
            $single = New-SinglePieces $graph $weights 1 $feed; $names = [string[]]@($graph.Nodes | ForEach-Object { "operator $($_.OpType)" }); $last = $graph.Outputs[0]
            $four = [ordered]@{
                'one graph' = [TimedWork]::new($ctx, @($whole[1]), 1, $false, @('one graph')); 'one graph, own kernels' = [TimedWork]::new($ctx, @($whole[3]), 1, $false, @('one graph, own kernels'))
                'one by one, at once' = [TimedWork]::new($ctx, $single, 1, $false, $names); 'one by one, waiting' = [TimedWork]::new($ctx, $single, 1, $true, $names)
                'empty lists' = [TimedWork]::new($ctx, [CompiledDmlGraph[]]::new($single.Length), 1, $true, @('empty'))
            }
            for ($r = -2; $r -lt $Rounds; $r++) { foreach ($w in $four.Values) { $null = $w.Run($tick, $r -ge 0) } }
            $want = $single[$last.ProducerNodeIndex].ReadOutput($last.ProducerOutputIndex)            # one by one is the measure: joined graphs have gone wrong on a V340L
            foreach ($name in $four.Keys) {
                $w = $four[$name]; $span = $w.Card | Measure-Object -Minimum -Maximum; $row = $about + @{ Way = $name; Status = 'ok'; Milliseconds = Get-Median $w.Card; Fastest = [double]$span.Minimum; Slowest = [double]$span.Maximum; ByClock = Get-Median $w.Wall; Repeats = 1; Answers = '' }
                if ($name -like 'one graph*') { $made = $whole[$name -eq 'one graph' ? 1 : 3]; $needs = $graph.QueryBindingProperties($made.CompiledOp); $row.Temporary = $needs.TemporaryBytes; $row.Persistent = $needs.PersistentBytes; $row.Descriptors = $needs.RequiredDescriptors; $row.Answers = Compare-Answers $want 2 $made.ReadOutput(0) 2 }
                elseif ($name -like 'one by*') { $row.Answers = 'the measure' }
                $results.Write($row); Write-Host ('  {0,-30}{1,10:N2} ms on the card {2,10:N2} ms by the clock  {3}' -f $name, $row.Milliseconds, $row.ByClock, $row.Answers); $w.Dispose()
            }
        } catch [CardGone] { throw } catch {
            $why = $_.Exception.Message; $results.Write($about + @{ Way = 'one graph'; Status = 'failed'; Note = $why }); [TimedWork]::StillThere($ctx); Write-Host "  $why"
        } } else { Write-Host '  It failed or was running when the last run stopped, so it is left out. -Again tries it.' }
    }
    if (-not (Test-Steady 'at the end')) { Write-Host "`nDON'T USE THESE RESULTS: the card was steady at the start and isn't any more, so some of them may be wrong. $SaveTo is marked so." }
} catch [CardGone] {
    Write-Host "`nStopped: $($_.Exception.Message)."
    Write-Host "What was measured is in $SaveTo. Run the same command again and it carries on after the test that was running."
    if ($Trace) { [CallTrace]::On = $false; [CallTrace]::File.Dispose() }
    exit 1
}

# ==============================================================================
# What it says
# ==============================================================================

$all = @($results.Last.Values | Where-Object Status -eq 'ok')
function Get-Row([string] $Test, [string] $Way) { $row = $null; if ($results.Last.TryGetValue("$Test|$Way", [ref] $row) -and $row.Status -eq 'ok') { return $row } }
function Get-Gain([string] $Slow, [string] $Fast, [string[]] $Kinds) {      # over all sizes of these operators, the middle of slow / fast
    $r = foreach ($one in $all | Where-Object { $_.Test -like 'operator-*' -and $_.Way -eq $Fast -and $_.Kind -in $Kinds }) { $s = Get-Row $one.Test $Slow; if ($s) { [double]$s.Milliseconds / [Math]::Max(1e-9, [double]$one.Milliseconds) } }
    if ($r) { return Get-Median ([double[]]@($r)) }
}
Write-Host "`nHow many times as fast, middle of an operator's sizes"
Write-Host ('  {0,-30}{1,18}{2,16}{3,14}{4,26}' -f '', "driver's kernels", '16-bit numbers', '16-bit sums', 'the same, 32-bit numbers')
foreach ($kind in $all | Where-Object Test -like 'operator-*' | ForEach-Object Kind | Select-Object -Unique | Sort-Object { $_ -notin $heavy }, { $_ }) {
    $cells = foreach ($pairing in ('half-own', 'half'), ('full', 'half-32'), ('half-32', 'half'), ('full', 'full-16')) { $g = Get-Gain $pairing[0] $pairing[1] @($kind); $g ? ('{0:N2}x' -f $g) : '-' }
    Write-Host ('  {0,-30}{1,18}{2,16}{3,14}{4,26}' -f $kind, $cells[0], $cells[1], $cells[2], $cells[3])
}

$one = Get-Row 'graph' 'one graph'; $apart = Get-Row 'graph' 'one by one, waiting'; $empty = Get-Row 'graph' 'empty lists'; $together = Get-Row 'graph' 'one by one, at once'
if ($one -and $apart -and $empty -and $together) {
    Write-Host ("`nOne compiled graph is {0:N2} times as fast as the same steps with a wait after each, {1:N2} without this script's own cost of handing over, and {2:N2} when they are all handed over at once." -f `
        ([double]$apart.ByClock / [double]$one.ByClock), ([Math]::Max(1e-9, [double]$apart.ByClock - [double]$empty.ByClock) / [double]$one.ByClock), ([double]$together.ByClock / [double]$one.ByClock))
}
$checked = @($results.Last.Values | Where-Object { $_.Test -like 'form-*' -or $_.Test -eq 'joined' })
if ($checked) {
    Write-Host "`nForms of a call, and joined graphs"
    foreach ($group in $checked | Group-Object Kind) {
        $wrong = @($group.Group | Where-Object { $_.Status -ne 'ok' -or $_.Answers -notlike 'right*' })
        Write-Host ('  {0}: {1} of {2} right' -f $group.Name, ($group.Count - $wrong.Count), $group.Count)
        foreach ($one in $wrong) { Write-Host "    $($one.Shape) $($one.Way): $($one.Status -eq 'ok' ? $one.Answers : $one.Note)" }
    }
}
$bad = @($results.Last.Values | Where-Object Status -in 'failed', 'running', 'stopped')
if ($bad) { Write-Host "`nNot measured: $((@($bad | ForEach-Object { "$($_.Kind) $($_.Shape) $($_.Way) ($($_.Note ? $_.Note : $_.Status))" }) -join '; '))" }
if ($Trace) { [CallTrace]::On = $false; [CallTrace]::File.Dispose(); Write-Host "`nCalls: $tracePath" }
Write-Host "`nResults: $SaveTo"
