#requires -Version 7.4
<#
.SYNOPSIS
Compiles the kernels of this folder into one assembly with PSC, and gives its path. Nothing here runs as a script: PSC reads the sources, and callers load the assembly.
.DESCRIPTION
Matrix.ps1 isn't in it yet: its tables of three dimensions don't compile. Ends.ps1 isn't either.
The pattern is PowerML's experiments/bonsai-resident/New-BonsaiGateNativeAssembly.ps1. The assembly is kept in -OutputDirectory under the SHA-256 of the sources, their names and PSC.ps1, so only what changed compiles again.
-FacultyDirectory has NativeEncoding, ElfEncoding, Hexagon and HexagonExecution as PSC built them (-Mode BuildFaculty). A caller that has loaded them already must have loaded those files.
.EXAMPLE
$file = ./transfer/hexagon-kernels/New-KernelAssembly.ps1 -Psc ./PSC.ps1 -FacultyDirectory ../faculties -OutputDirectory ../build
#>
param([Parameter(Mandatory)][string]$Psc, [Parameter(Mandatory)][string]$FacultyDirectory, [Parameter(Mandatory)][string]$OutputDirectory,
    [string[]]$Parts = @('Kernels', 'Layouts', 'Norms', 'Rows', 'PlainRows', 'Folds', 'OneRow', 'Heads', 'Pairs', 'Unpack', 'Sums', 'Short', 'Halves', 'Loops', 'Tight', 'Taps', 'Pictures', 'Attend'))
$ErrorActionPreference = 'Stop'; $Psc = (Resolve-Path -LiteralPath $Psc).Path; $OutputDirectory = (New-Item -ItemType Directory -Force -Path $OutputDirectory).FullName
$text = ($Parts | ForEach-Object { "# ======== $_.ps1`n" + [IO.File]::ReadAllText("$PSScriptRoot/$_.ps1") }) -join "`n"
$key = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes("$((Get-FileHash -LiteralPath $Psc).Hash) $text"))).Substring(0, 16)
$assembly = Join-Path $OutputDirectory "HexagonKernels-$key.dll"; if (Test-Path -LiteralPath $assembly) { return $assembly }
foreach ($name in 'NativeEncoding', 'ElfEncoding', 'Hexagon', 'HexagonExecution') { [void][Reflection.Assembly]::LoadFrom((Resolve-Path -LiteralPath (Join-Path $FacultyDirectory "$name.dll")).Path) }
$tokens = $null; $errors = $null; $ast = [Management.Automation.Language.Parser]::ParseInput($text, [ref]$tokens, [ref]$errors)
$classes = @($ast.FindAll({ param($n) $n -is [Management.Automation.Language.TypeDefinitionAst] }, $false).Name)
# in a folder of its own first: a build that stops halfway, or two at once, leave nothing half made behind
$making = (New-Item -ItemType Directory -Force -Path (Join-Path $OutputDirectory "making-$key-$PID")).FullName; $source = Join-Path $making 'HexagonKernels.ps1'; [IO.File]::WriteAllText($source, $text)
$null = & $Psc -Mode Compile -SourcePath $source -ClassName $classes[0] -ClassNames $classes -Deterministic -OutputPath (Join-Path $making 'HexagonKernels.dll')
if (!(Test-Path -LiteralPath (Join-Path $making 'HexagonKernels.dll'))) { throw 'PSC did not make the kernels'' assembly.' }
try { [IO.File]::Move((Join-Path $making 'HexagonKernels.dll'), $assembly) } catch [IO.IOException] { if (!(Test-Path -LiteralPath $assembly)) { throw } }
Remove-Item -LiteralPath $making -Recurse; $assembly
