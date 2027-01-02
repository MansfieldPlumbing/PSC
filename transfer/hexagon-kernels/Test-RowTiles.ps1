#requires -Version 7.4
<#
.SYNOPSIS
Checks RowTiles in QEMU's V73 user mode against exact arithmetic and the three passes it replaces, and counts packets for both. PSC compiles the kernels and the trial first; this script only starts them.
.DESCRIPTION
Limits, set before the first run: over a matrix, and in its worst row, the new tiles are at most 1.1 times as far from exact as the old ones; a row's length is at most 250 millionths off (a half float is rounded by up to 488).
-FacultyDirectory has NativeEncoding, ElfEncoding, Hexagon and HexagonExecution as PSC built them from -Psc; without it they are built, once for each PSC.ps1. Needs qemu-hexagon 8.2 or later; without it nothing is checked, and that is no pass.
#>
param([string]$Psc = (Join-Path $PSScriptRoot '../../PSC.ps1'), [string]$Qemu = 'qemu-hexagon', [string]$FacultyDirectory, [string]$OutputDirectory = (Join-Path ([IO.Path]::GetTempPath()) 'psc-hexagon-kernels'))
$ErrorActionPreference = 'Stop'; $Psc = (Resolve-Path -LiteralPath $Psc).Path; $Qemu = (Get-Command $Qemu -CommandType Application | Select-Object -First 1).Source
$faculties = 'NativeEncoding', 'ElfEncoding', 'Hexagon', 'HexagonExecution'
if (!$FacultyDirectory) {
    $FacultyDirectory = Join-Path $OutputDirectory (Get-FileHash -LiteralPath $Psc).Hash.Substring(0, 16); $null = New-Item -ItemType Directory -Force -Path $FacultyDirectory
    foreach ($one in $faculties) { if (!(Test-Path -LiteralPath "$FacultyDirectory/$one.dll")) { $null = & (Get-Process -Id $PID).Path -NoProfile -File $Psc -Mode BuildFaculty -Faculty $one -RuntimeDirectory $FacultyDirectory; if ($LASTEXITCODE) { throw "PSC did not build $one." } } }
}
$known = @($faculties | ForEach-Object { (Resolve-Path -LiteralPath "$FacultyDirectory/$_.dll").Path })
$dll = & "$PSScriptRoot/New-TypedAssembly.ps1" -Psc $Psc -Name RowTiles -Source ('Kernels', 'Layouts', 'Rows', 'Folds', 'Pairs', 'Sums', 'Loops', 'Taps', 'Floats', 'Recurrence', 'RowTiles', 'RowTiles.Trial' | ForEach-Object { "$PSScriptRoot/$_.ps1" }) -Reference $known -OutputDirectory $OutputDirectory
foreach ($one in $known + $dll) { $null = [Reflection.Assembly]::LoadFrom($one) }
$rig = [TrialRig]::Create($Qemu, (Join-Path $OutputDirectory "row-tiles-$PID")); $failed = 0
# what, times 64 rows, size, tail, unit of the old int32 rows, what 1 of them is worth in the tiles, seed
$cases = @(@('queries', 1, 0.3, 1, -24, -24, 1), @('keys, with a tail', 1, 1.0, 8, -24, -24, 2), @('small ones', 1, 0.02, 4, -24, -24, 3), @('large ones', 1, 4.0, 4, -24, -24, 4), @('values', 1, 1.0, 6, -24, -16, 5), @('queries', 2, 0.5, 4, -24, -24, 6), @('values', 2, 0.3, 4, -24, -16, 7))
try { foreach ($one in $cases) { $said = [RowTilesTrial]::Matrix($rig, $one[0], $one[1], $one[2], $one[3], $one[4], $one[5], $one[6], 1.1, 250e-6); if ($said -notlike 'PASS*') { $failed++ }; $said } } finally { Remove-Item -LiteralPath $rig.File -ErrorAction Ignore }
# the addresses that a builder may not take
$wrong = 0; foreach ($one in @(0L, $true), @(2048L, $true), @(0x341900L, $false), @(0x3FC000L, $false), @(0x3FF800L, $false), @(0x400000L, $true)) { $taken = $true; try { foreach ($tile in 0..3) { $null = [RowTiles]::Place($one[0], 1, $tile) } } catch { $taken = $false }; if ($taken -ne $one[1]) { $wrong++ } }
if ($wrong) { $failed++; "FAIL $wrong of 6 addresses" } else { 'PASS six addresses, three of them refused' }
if ($failed) { throw "$failed checks failed." }
