#requires -Version 7.4
<#
.SYNOPSIS
Compiles the one-call programs of Bonsai 2.5 27B with PSC into BonsaiPrograms.dll, loads it with everything it stands on, and gives its path. Nobody runs the sources as scripts.
.DESCRIPTION
In it: ../StepProgram.ps1 and ../LineProgram.ps1 (what the programs are written with), the programs of this folder, and ../ProgramLibrary.ps1, which makes a phone library of a program. It stands on PSC's Hexagon faculties, on the kernels
(../New-KernelAssembly.ps1) and on ../PhoneWrapper.ps1. Each assembly is kept by the SHA-256 of its sources, its references and PSC.ps1, so only what changed compiles again: 17 to 33 s each on a 4-core Linux machine, then 0.3 s a library.
-FacultyDirectory: NativeEncoding, ElfEncoding, Hexagon and HexagonExecution as this PSC.ps1 built them. PowerML's experiments/ring-stream/Use-BuiltFaculties.ps1 makes them once for a PSC.ps1, where this looks for them by itself.
-Source: more files of typed classes, for a program that stands on these. PSC takes a base class only from the same compilation, so they are compiled behind the ones here, under the name -Name.
.EXAMPLE
$file = ./transfer/hexagon-kernels/bonsai/New-ProgramAssembly.ps1 -Psc ./PSC.ps1 -OutputDirectory ../build
#>
param([Parameter(Mandatory)][string]$Psc, [string[]]$Source = @(), [string]$Name = 'BonsaiPrograms', [string]$FacultyDirectory, [Parameter(Mandatory)][string]$OutputDirectory)
$ErrorActionPreference = 'Stop'; $Psc = (Resolve-Path -LiteralPath $Psc).Path; $kernels = Split-Path $PSScriptRoot
if (!$FacultyDirectory) { $FacultyDirectory = Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) "PowerML/faculties/$((Get-FileHash -LiteralPath $Psc).Hash)" }
$known = @('NativeEncoding', 'ElfEncoding', 'Hexagon', 'HexagonExecution' | ForEach-Object { Join-Path $FacultyDirectory "$_.dll" })
foreach ($one in $known) { if (!(Test-Path -LiteralPath $one)) { throw "$one is missing: build the Hexagon faculties of this PSC.ps1 first, with PowerML's experiments/ring-stream/Use-BuiltFaculties.ps1 or PSC.ps1 -Mode BuildFaculty." } }
$null = New-Item -ItemType Directory -Force -Path $OutputDirectory; $OutputDirectory = (Resolve-Path -LiteralPath $OutputDirectory).Path; $typed = "$kernels/New-TypedAssembly.ps1"
$parts = @((& "$kernels/New-KernelAssembly.ps1" -Psc $Psc -FacultyDirectory $FacultyDirectory -OutputDirectory $OutputDirectory), (& $typed -Psc $Psc -Name PhoneWrapper -Source "$kernels/PhoneWrapper.ps1" -Reference $known -OutputDirectory $OutputDirectory))
# One a line, so that two branches that each add a program merge
$sources = @(
    "$kernels/StepProgram.ps1"
    "$PSScriptRoot/AttentionCall.Program.ps1"
    "$PSScriptRoot/EndCall.Program.ps1"
    "$PSScriptRoot/TokenCall.Program.ps1"
    "$kernels/LineProgram.ps1"
    "$PSScriptRoot/FeedCall.ps1"
    "$PSScriptRoot/FeedLine.Program.ps1"
    "$PSScriptRoot/FeedSlices.Program.ps1"
    "$PSScriptRoot/AttentionLine.Program.ps1"
    "$kernels/JoinedProgram.ps1"
    "$PSScriptRoot/AttentionLayer.Program.ps1"
    "$kernels/ProgramLibrary.ps1"
) + $Source
$made = & $typed -Psc $Psc -Name $Name -Source $sources -Reference ($known + $parts) -OutputDirectory $OutputDirectory
foreach ($one in $known + $parts + $made) { [void][Reflection.Assembly]::LoadFrom($one) }; $made
