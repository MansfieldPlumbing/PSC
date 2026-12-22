# PSC

A single-file compiler and semantic development environment for typed PowerShell and SM source.

Open a PowerShell file, follow calls between declarations and inspect the selected operations. PSC can compile supported source into managed assemblies and has separate native compilation paths.

## Start in PowerShell

Use PowerShell 7.7 on .NET 11 and Git. From the repository root, keep one API object in your runspace.

~~~powershell
$psc = & ./PSC.ps1 -Mode Api
$psc.Describe('Compile').Parameters.Name
$psc.Find('Get-SmaGraph').Pull(1) | Select-Object Name, Line
$doc = $psc.OpenDocument($psc.Script)
$doc.Query('Declaration', 'SessionPrompt', 'PscApi', 1)[0].Target
~~~

## Follow a call

Save these functions as **Curves.ps1** in a scratch directory. The first evaluates a linear Bézier curve from 0 to 10. The second calls it at the midpoint.

~~~powershell
function Bezier([double]$t) { 10.0 * $t }
function Evaluate { Bezier 0.5 }
~~~

Run `$psc.EnterSession($false)` from PowerShell. Enter these lines at the PSC prompt, substituting the actual file path.

~~~text
Project "/path/to/Curves.ps1"
Evaluate\Bezier
Callers
..
Callees
Read
Exit
~~~

The prompt changes to `Curves\Evaluate\Bezier>`. Entering `Bezier` directly reaches the same declaration. Use `..` to retrace your route. Tab completes bound destinations. Use `?` for context and `Diagnostics` for findings. The explicit `PS` escape executes host commands.

### Keep the objects

Use the same file from PowerShell. Replace the example path below. The last expression returns True because both routes reach the same unit.

~~~powershell
$project = $psc.EnterProject('/path/to/Curves.ps1')
$caller = $psc.SelectUnit('Evaluate')
$curve = $psc.SelectUnit('Bezier')
$psc.Visit($caller)
$reached = $psc.Follow($caller.Callees()[0], $false)
$psc.Breadcrumbs() | Select-Object Name, File, Line
[object]::ReferenceEquals($curve, $reached)
~~~

Opening a project builds a semantic graph, including embedded source discovery. Interactive lint starts as **Unexamined**. Use `Lint` or `$psc.LintProject()` to run it once for the current snapshot. Check `$project.LintStatus()` before interpreting an empty list. Direct semantic index refresh and audits still run lint eagerly. Large files can take minutes. Reopening the same path reuses the snapshot. After edits call `$psc.RefreshProject()` and reselect units. An unresolved site has no bound destination. Inspect its Reason before drawing conclusions.

### Compose an STS contract

ScriptType (STS) describes operations and their signatures. Use the two retained functions above with a trusted runtime built from the same compiler revision. The build writes files into a new directory. Contract inspection does not execute the selected functions or prove that their bodies compile.

~~~powershell
$directory = Join-Path $PWD ("build/sts-" + [guid]::NewGuid())
& ./PSC.ps1 -Mode BuildRuntime -RuntimeDirectory $directory
$runtime = $psc.OpenRuntime($directory)
try {
    $shape = $runtime.Compose($project, 'Curves', @($curve, $caller))
    $shape.Members | Select-Object Name, ParameterNames
} finally {
    $runtime.Close()
}
~~~

Call `$psc.CloseSession()` when finished, even if you skipped the runtime build. The standalone runtime above has its own lifetime.

## Compilation paths

| Path | Input and limits |
|---|---|
| Managed | Compile emits assemblies for supported source. Some require runtime dependencies. |
| Windows native | Compile with -Native requires an entry point and the pinned Windows NativeAOT toolchain. |
| Direct native | NativeCil accepts restricted scalar CIL methods. Successful IR analysis alone does not establish target eligibility. |

Use `$psc.Guide()` for the detailed language reference and [AGENTS.md](AGENTS.md) for contribution instructions.

## What's new

[Compare the development baseline with main](https://github.com/MansfieldPlumbing/PSC/compare/000a538ccc2bf865adb5469abcba9c10ad0b8765...main) to see the commits and source changes since the interactive project work began.

## Runtime faculties

| Faculty | Direct dependencies |
|---|---|
| HandleTable | — |
| DiscoveryMechanisms | — |
| ScriptType | HandleTable |
| PrimitiveConversion | HandleTable, ScriptType |
| ObjectDispatch | HandleTable, DiscoveryMechanisms, ScriptType |
| NativeEncoding | — |
| ElfEncoding | — |
| PacketIssue | — |
| AndroidInterop | — |
| Surface | — |
| AndroidSurface | Surface |
| PieceTable | — |
| ZipArchive | — |
| Adb | — |

<details>
<summary>All 33 CLI modes, parameters and dispatcher calls</summary>

| Mode | Parameters | Calls |
|---|---|---|
| Api |  | Get-PscApi |
| Edit | SourcePath |  |
| UnCollate | SourcePath, TreeDirectory | New-PscSourceTree |
| Collate | OutputPath, TreeDirectory | Write-PscSourceTree |
| Status | SourcePath, TreeDirectory | Read-PscSourceTree |
| Diff | SourcePath, TreeDirectory | Compare-PscSourceTree |
| BuildFaculty | ContractInputsPath, ContractPaths, ContractReferences, Faculty, RuntimeDirectory | Build-PscFaculty, Read-PscContractInputs |
| BuildRuntime | CompilerRuntimeDirectory, ContractInputsPath, ContractPaths, ContractReferences, RuntimeDirectory | Build-PscRuntime |
| Query | QueryKind, QueryLiteral, QueryName, QueryOwner, QueryOwnerHandle, QueryPath, QuerySpace, QueryTake |  |
| PowerShell | ArchivePath | Get-PinnedPowerShell |
| Compile | ClassName, ClassNames, DeclarationsOnly, Deterministic, EntryPoint, FixedParameters, FixedParametersPath, LeasedStructuralContracts, MethodNames, Native, OutputPath, Program, RuntimeDirectory, SourceAst, SourcePath, StaticData, StructuralBindings, StructuralThunks, Subsystem | ConvertTo-PscLeasedStructuralSource, Export-NativeImage, Invoke-PscCompile, New-PscStructuralThunkSource, Read-PowerShellSource, Read-PscApplicationSource |
| Expression | MethodAst | ConvertTo-TypedExpression |
| AnalyzeCilIr | AssemblyPath, ClassName, MetadataOnly, MethodNames | Import-PscCilAssembly |
| VerifyNativeLeaf | AssemblyPath, NativeBorrowedCell, NativeFloatArguments, NativeFrameBytes, NativeIntegerArguments, NativeReturnKind, RuntimeDirectory | Test-PscX64LeafAbi |
| NativeCil | AssemblyPath, ClassName, Deterministic, EntryPoint, MetadataOnly, MethodNames, NativeBorrowedCell, OutputPath | Import-PscCilAssembly |
| ImportCilIr | AssemblyPath, ClassName, Deterministic, MethodNames, OutputPath | Import-PscCilAssembly |
| ImportCil | AssemblyPath, ClassName, Deterministic, MethodNames, OutputPath | Import-PscCilAssembly |
| Inspect | AssemblyPath, ClassName, MethodNames | Test-LoweredAssembly |
| Capability |  | Get-LoweringCapability |
| Graph | GraphInventoryOnly, ProjectPath, SemanticIndex | Get-SmaGraph, Get-SmaSourceFiles |
| Lint | LintEdit, LintFiles, LintObjects | Edit-SmaLintFinding, Get-Projects, Get-SmaLint |
| Guard | AgainstPath, CheckerHash, ExpectedGitSha256, ExpectedRunnerSha256, LintFiles | Assert-PscRunnerIdentity, Assert-PscStandaloneGitContext, Read-PscCommittedSource, Resolve-PscGitExecutable, Test-PscCandidateGuard, Test-SmaGuard |
| Profile |  | Invoke-SmaProfile |
| Report | ProfilePath | Get-SmaReport, Get-SmaUnits |
| Verify |  | Test-SmaGraph |
| Conform | AgainstPath, CheckerHash, DevelopmentOnly, ExpectedBaselineSha256, ExpectedGitSha256, ExpectedHostSha256, ExpectedRunnerSha256, ExpectedRuntimeSha256, SourcePath | Invoke-PscConformance |
| VerifyConformance | AssessmentReport, DevelopmentOnly, ExpectedBaselineSha256, ExpectedGitSha256, ExpectedHostSha256, ExpectedRunnerSha256, ExpectedRuntimeSha256, SourcePath | Test-PscConformanceInputs |
| Consolidate | OutputPath, SourcePath | ConvertTo-PscSingleScript |
| Investigate | InvestigatePath | Invoke-PscInvestigation |
| Records | SourceAst | Get-PscRecord |
| Run | RunParameters, SourceAst, SourcePath | Invoke-PscRun |
| Readme |  | ConvertTo-Readme, Get-PscApi |
| Link | DefaultLibrary, EntrySymbol, LibraryDirectory, LinkInput, LinkMerge, NoDefaultLibrary, OutputPath, ResolveOnly, StackReserve, Subsystem | Resolve-CoffLink, Write-CoffImage |

</details>

_Generated by PSC.ps1 -Mode Readme. Edit the generator in PSC.ps1 and regenerate this file._
