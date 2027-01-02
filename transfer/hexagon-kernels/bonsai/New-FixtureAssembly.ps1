#requires -Version 7.4
<#
.SYNOPSIS
Compiles what makes a Bonsai call's files and what runs such a call in QEMU into BonsaiFixtures.dll, loads it with everything it stands on, and gives its path. Nobody runs the sources as scripts.
.DESCRIPTION
In it: the programs (New-ProgramAssembly.ps1 has the same ones), ../ProgramRunner.ps1, Records.ps1 (a layer's small tables and weights), Fixtures.ps1 (BonsaiFixture makes the files, BonsaiCheck runs them and holds the answer against the committed digests
and against exact arithmetic), and the files of -Plain. Kept as New-ProgramAssembly.ps1 keeps its own: about 45 s the first time on a 4-core Linux machine, and then a fixture takes 1 to 3 s.
-Plain: PowerML's experiments/bonsai-layer-reference/Layer.Arithmetic.ps1, experiments/bonsai-attention/Attention.Arithmetic.ps1 and AttentionCall.Arithmetic.ps1, in this order.
-Source: more files of typed classes, compiled behind the ones here under the name -Name, as in New-ProgramAssembly.ps1: the recurrent layers' programs, records and fixtures.
-FacultyDirectory: the Hexagon faculties and the reader of Safetensors as this PSC.ps1 built them. PowerML's experiments/ring-stream/Use-BuiltFaculties.ps1 makes them once for a PSC.ps1, where this looks for them by itself.
Use one PowerShell process for this or for New-ProgramAssembly.ps1, not for both: both have the programs' classes.
.EXAMPLE
$null = ./transfer/hexagon-kernels/bonsai/New-FixtureAssembly.ps1 -Psc ./PSC.ps1 -Plain $three -OutputDirectory ../build; $check = [BonsaiCheck]::new(4); $check.Call('../build/call-line-0', [byte[]]@()); $check.Said
#>
param([Parameter(Mandatory)][string]$Psc, [Parameter(Mandatory)][string[]]$Plain, [string[]]$Source = @(), [string]$Name = 'BonsaiFixtures', [string]$FacultyDirectory, [Parameter(Mandatory)][string]$OutputDirectory)
$ErrorActionPreference = 'Stop'; $Psc = (Resolve-Path -LiteralPath $Psc).Path; $kernels = Split-Path $PSScriptRoot; $hash = (Get-FileHash -LiteralPath $Psc).Hash
if (!$FacultyDirectory) { $FacultyDirectory = Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) "PowerML/faculties/$hash" }
$known = @('NativeEncoding', 'ElfEncoding', 'Hexagon', 'HexagonExecution', 'HandleTable', 'ScriptType', 'Sha256', 'ByteSource', 'Tensor', 'Json', 'Safetensors' | ForEach-Object { Join-Path $FacultyDirectory "$_.dll" })
foreach ($one in $known) { if (!(Test-Path -LiteralPath $one)) { throw "$one is missing: build the faculties of this PSC.ps1 first, with PowerML's experiments/ring-stream/Use-BuiltFaculties.ps1 or PSC.ps1 -Mode BuildFaculty." } }
$null = New-Item -ItemType Directory -Force -Path $OutputDirectory; $OutputDirectory = (Resolve-Path -LiteralPath $OutputDirectory).Path
$parts = @(& "$kernels/New-KernelAssembly.ps1" -Psc $Psc -FacultyDirectory $FacultyDirectory -OutputDirectory $OutputDirectory)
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
    "$kernels/ProgramRunner.ps1"
) + $Plain + @(
    "$PSScriptRoot/Records.ps1"
    "$PSScriptRoot/Fixtures.ps1"
    "$PSScriptRoot/Ends.Arithmetic.ps1"
    "$PSScriptRoot/Ends.Fixtures.ps1"
    "$PSScriptRoot/Tokens.Fixtures.ps1"
) + $Source
$made = & "$kernels/New-TypedAssembly.ps1" -Psc $Psc -Name $Name -Source $sources -Reference ($known + $parts) -OutputDirectory $OutputDirectory
foreach ($one in $known + $parts + $made) { [void][Reflection.Assembly]::LoadFrom($one) }; $made
