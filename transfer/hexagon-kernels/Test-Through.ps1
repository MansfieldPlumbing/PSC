#requires -Version 7.4
<#
.SYNOPSIS
Checks Through.ps1, a gate that is multiplied in as it is made, in QEMU against double precision and beside today's way, and counts packets. Compiled by PSC first. No phone.
.DESCRIPTION
QEMU counts packets, not cycles, and has no qf32: Floats.ps1's stand-ins run in its place, so a phone's last places will differ. Ends with 1 if anything fails.
.EXAMPLE
./transfer/hexagon-kernels/Test-Through.ps1 -FacultyDirectory ../faculties
#>
param([string]$Psc = (Join-Path $PSScriptRoot '../../PSC.ps1'), [Parameter(Mandatory)][string]$FacultyDirectory, [string]$Qemu = 'qemu-hexagon', [string]$OutputDirectory = (Join-Path ([IO.Path]::GetTempPath()) 'psc-hexagon-kernels'))
$ErrorActionPreference = 'Stop'; $faculties = @('NativeEncoding', 'ElfEncoding', 'Hexagon', 'HexagonExecution' | ForEach-Object { (Resolve-Path -LiteralPath (Join-Path $FacultyDirectory "$_.dll")).Path }); $null = New-Item -ItemType Directory -Force $OutputDirectory
$kernels = & "$PSScriptRoot/New-KernelAssembly.ps1" -Psc $Psc -FacultyDirectory $FacultyDirectory -OutputDirectory $OutputDirectory
$trial = & "$PSScriptRoot/New-TypedAssembly.ps1" -Psc $Psc -Name Through -Source "$PSScriptRoot/Through.ps1", "$PSScriptRoot/Through.Trial.ps1" -Reference ($faculties + $kernels) -OutputDirectory $OutputDirectory
foreach ($file in $faculties + $kernels) { $null = [Reflection.Assembly]::LoadFrom((Resolve-Path -LiteralPath $file).Path) }
$run = [Reflection.Assembly]::LoadFrom($trial).GetType('ThroughTrial', $true)::new($Qemu, (Join-Path $OutputDirectory "through-$PID"))
foreach ($rows in 64, 128) { $run.Check($rows, 11 + $rows, 3.0, 60); $run.Check($rows, 12 + $rows, 1.0, 55) }
$run.Said; if ($run.Bad) { exit 1 }
