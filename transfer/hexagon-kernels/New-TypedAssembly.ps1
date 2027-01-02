#requires -Version 7.4
<#
.SYNOPSIS
Compiles files of typed PowerShell classes into one assembly with PSC, and gives its path. The sources never run as scripts: PSC reads them, and callers load the assembly.
.DESCRIPTION
The pattern is PowerML's experiments/bonsai-resident/New-BonsaiGateNativeAssembly.ps1. The assembly is kept in -OutputDirectory as <Name>-<key>.dll; the key is the SHA-256 of the sources, the references and PSC.ps1, so only what changed
compiles again.
PSC.ps1 has classes of its own with the names of its faculties' (StepList, Weave, HexagonStep), and a source that just says [StepList] would be bound to those. So every type of a reference gets its assembly's name here before PSC
reads it: [StepList, HexagonExecution]. The sources stay as they are. A base class keeps its bare name, because its place in the class line takes no other.
-Reference: assemblies that the sources use, each after those that it uses itself. A caller that has loaded one already must have loaded that same file.
.EXAMPLE
./transfer/hexagon-kernels/New-TypedAssembly.ps1 -Psc ./PSC.ps1 -Name Lines -Source ./Steps.ps1, ./Line.ps1 -Reference (Get-Item ../faculties/*.dll) -OutputDirectory ../build
#>
param([Parameter(Mandatory)][string]$Psc, [Parameter(Mandatory)][string]$Name, [Parameter(Mandatory)][string[]]$Source, [Parameter(Mandatory)][string[]]$Reference, [Parameter(Mandatory)][string]$OutputDirectory)
$ErrorActionPreference = 'Stop'; $Psc = (Resolve-Path -LiteralPath $Psc).Path; $OutputDirectory = (New-Item -ItemType Directory -Force -Path $OutputDirectory).FullName
$text = ($Source | ForEach-Object { "# ======== $(Split-Path -Leaf $_)`n" + [IO.File]::ReadAllText((Resolve-Path -LiteralPath $_).Path) }) -join "`n"; $known = @($Reference | ForEach-Object { (Resolve-Path -LiteralPath $_).Path })
$key = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes((@((Get-FileHash -LiteralPath $Psc).Hash) + @($known | ForEach-Object { (Get-FileHash -LiteralPath $_).Hash }) + $text + [IO.File]::ReadAllText($PSCommandPath)) -join ' '))).Substring(0, 16)
$assembly = Join-Path $OutputDirectory "$Name-$key.dll"; if (Test-Path -LiteralPath $assembly) { return $assembly }
# which assembly each type of the references stands in
$home_ = [Collections.Generic.Dictionary[string, string]]::new([StringComparer]::OrdinalIgnoreCase); foreach ($one in $known) { $loaded = [Reflection.Assembly]::LoadFrom($one); foreach ($type in $loaded.GetExportedTypes()) { $null = $home_.TryAdd($type.Name, $loaded.GetName().Name) } }
$tokens = $null; $errors = $null; $ast = [Management.Automation.Language.Parser]::ParseInput($text, [ref]$tokens, [ref]$errors); $wrong = @($errors | Where-Object ErrorId -ne 'TypeNotFound'); if ($wrong) { throw "$($wrong[0].Extent.StartLineNumber): $($wrong[0].Message)" }
$classes = @($ast.FindAll({ param($n) $n -is [Management.Automation.Language.TypeDefinitionAst] }, $false).Name); foreach ($one in $classes) { $null = $home_.Remove($one) }
function Get-Leaf($type) { if ($type -is [Management.Automation.Language.ArrayTypeName]) { Get-Leaf $type.ElementType } elseif ($type -is [Management.Automation.Language.TypeName]) { $type.FullName } }
# a type on its own, [T] or [T[]]; and one inside a generic, which needs brackets of its own
$edits = [Collections.Generic.SortedDictionary[int, object]]::new()
function Add-Name($type, [bool]$inside) {
    if ($type -is [Management.Automation.Language.GenericTypeName]) { foreach ($one in $type.GenericArguments) { Add-Name $one $true }; return }
    if ($type -is [Management.Automation.Language.ArrayTypeName] -and $type.ElementType -is [Management.Automation.Language.GenericTypeName]) { Add-Name $type.ElementType $inside; return }
    $leaf = Get-Leaf $type; $where = $null; if (!$leaf -or $type.AssemblyName -or !$home_.TryGetValue($leaf, [ref]$where)) { return }; $edits[$type.Extent.StartOffset] = @($type.Extent.EndOffset, ($inside ? "[$($type.Extent.Text), $where]" : "$($type.Extent.Text), $where"))
}
foreach ($node in $ast.FindAll({ param($n) $n -is [Management.Automation.Language.TypeExpressionAst] -or ($n -is [Management.Automation.Language.TypeConstraintAst] -and $n.Parent -isnot [Management.Automation.Language.TypeDefinitionAst]) }, $true)) { Add-Name $node.TypeName $false }
$made = [Text.StringBuilder]::new(); $at = 0; foreach ($one in $edits.GetEnumerator()) { $null = $made.Append($text, $at, $one.Key - $at).Append($one.Value[1]); $at = $one.Value[0] }; $null = $made.Append($text, $at, $text.Length - $at)
# in a folder of its own first: a build that stops halfway, or two at once, leave nothing half made behind
$making = (New-Item -ItemType Directory -Force -Path (Join-Path $OutputDirectory "making-$key-$PID")).FullName; $file = Join-Path $making "$Name.ps1"; [IO.File]::WriteAllText($file, $made.ToString())
$null = & $Psc -Mode Compile -SourcePath $file -ClassName $classes[0] -ClassNames $classes -Deterministic -OutputPath (Join-Path $making "$Name.dll")
if (!(Test-Path -LiteralPath (Join-Path $making "$Name.dll"))) { throw "PSC did not make $Name." }
try { [IO.File]::Move((Join-Path $making "$Name.dll"), $assembly) } catch [IO.IOException] { if (!(Test-Path -LiteralPath $assembly)) { throw } }
Remove-Item -LiteralPath $making -Recurse; $assembly
