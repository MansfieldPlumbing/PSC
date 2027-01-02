# PSC: PowerShell Contracts

PowerShell is not C. A contract is all you need.

A single-file compiler and semantic development environment for typed PowerShell and SM source.

Open a PowerShell file, follow calls between declarations and inspect the selected operations. PSC can compile supported source into managed assemblies and has separate native compilation paths.

## Run a .NET assembly without .NET

This is a native program on Linux x64. Neither PowerShell nor CoreCLR runs in it. Microsoft's C# compiler made the assembly, PSC's own reader reads it, STS holds its types and PSC compiles its methods.

~~~text
PSC> Add-Type -Path 'net/Acme.dll'
PSC> $c=[Acme.Counter]::new(5)
PSC> $c.Add(10)
15
PSC> $c.Name='Scott'
PSC> $c.Greet('psc')
Hello psc from Scott
~~~

Native `psc` builds it with `Save-Program 'Start-Runspace' 'PSC.ps1' 'runspace'`. With `runspace.exe` for the name it is a Windows program.

- **Assemblies:** classes, interfaces, generics, exceptions, delegates, LINQ, async and threads, with the code of .NET's own libraries.
- **PowerShell:** pipelines, script blocks, functions, classes that build on others, `catch` by type, switch, files, CSV and other programs. `runspace script.ps1 -Name value` runs a script file, and `-Command` a text.

CI runs the same lines in PowerShell and wants the same answers. Whatever stays out is named with its reason, and a method that is not ready says so when it is called.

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

## The native prompt

psc is PSC's prompt and compiler as one native program. It reads a typed subset of PowerShell and writes x64 programs for Linux and Windows. It builds itself from PSC.ps1.

PowerShell builds the first one, which takes several minutes. From the repository root on Linux:

~~~powershell
$build = Join-Path $PWD 'build/native'
$null = New-Item -ItemType Directory -Force $build
foreach ($faculty in 'HandleTable', 'ScriptType', 'NativeEncoding', 'ElfEncoding') {
    $null = & ./PSC.ps1 -Mode BuildFaculty -Faculty $faculty -RuntimeDirectory $build
}
& ./PSC.ps1 -Mode NativeCil -AssemblyPath "$PWD/PSC.ps1" -MethodNames Start-NativePrompt -EntryPoint Start-NativePrompt -OutputPath "$build/psc" -RuntimeDirectory $build
~~~

On Windows, run the same commands with `psc.exe` as the output name.

Save this as **hello.ps1**:

~~~powershell
function Get-Square {
    [OutputType([int])]
    param([int]$n)
    return $n * $n
}
function Start-Hello {
    [OutputType([int])]
    param()
    [Console]::WriteLine("The square of 7 is $(Get-Square 7).")
    return 0
}
~~~

Start psc in the directory that holds hello.ps1 and PSC.ps1, and enter:

~~~text
6*7
Save-Program 'Start-Hello' 'hello.ps1' 'hello'
Save-Program 'Start-Hello' 'hello.ps1' 'hello.exe'
Save-Program 'Start-NativePrompt' 'PSC.ps1' 'psc-next'
~~~

The first line answers 42. The others write a Linux program, a Windows program and the next psc. The entry function takes nothing and returns an int, which becomes the exit code. A name that ends in `.exe` is written for Windows. More source files may follow the name of the program, and what the first file lacks comes from them.

- **It has:** functions, classes with static members and several methods of one name, enums, arrays, text, lists, dictionaries, sets, `try`, exceptions, `[type]` values, `[Action]` and `[Func[...]]` for methods, and checks for overflow, null and array bounds. HandleTable and HandleCollector compile with it as they stand in PSC.ps1.
- **Programs that it saves do not have yet:** script blocks, pipelines, base classes, `catch` for one kind of exception, threads, calls to Windows functions declared in source, and the other modes of PSC.ps1. PowerPad does not compile with it yet. The runspace above has most of these at its prompt.

CI builds psc with psc three times on Linux and three times on Windows. Every one must be the same, byte for byte, and the Windows program written on Linux must equal the one written on Windows.

## Hexagon programs, the fast way

Build the phone library once and send the work as data. `ProgramPlan` shares a model's calls among the chip's threads and writes them as lists of 32-byte steps. `StepRunner` is the job that walks the lists. Both are compiled, in the HexagonExecution faculty, so another input, layer or block size is new data and not a new library.

Look in [transfer/hexagon-kernels](transfer/hexagon-kernels/README.md) before writing a kernel or a builder. It opens with a table of which piece answers which question. [PowerML](https://github.com/MansfieldPlumbing/PowerML) has whole models that run from lists.

## Compilation paths

| Path | Input and limits |
|---|---|
| Managed | Compile emits assemblies for supported source. Some require runtime dependencies. |
| Windows native | Compile with -Native requires an entry point and the pinned Windows NativeAOT toolchain. |
| Direct native | NativeCil turns a typed subset of PowerShell into x64 programs for Linux and Windows without ILC. It builds the first psc. |
| Native prompt | psc compiles the same subset by itself, for either system. It needs neither PowerShell nor .NET. |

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
| Hexagon | NativeEncoding, ElfEncoding |
| HexagonExecution | Hexagon |
| AndroidInterop | — |
| D3D12Diagnostics | — |
| EtwDiagnostics | — |
| DumpDiagnostics | HandleTable |
| Surface | — |
| AndroidSurface | Surface |
| Terminal | — |
| PieceTable | — |
| ZipArchive | — |
| ApkSigning | Sha256, Rsa |
| BinaryXml | — |
| Dex | — |
| AndroidSpeech | — |
| AndroidSpeechPeer | Dex |
| Sha256 | — |
| Rsa | Sha256 |
| ByteSource | Sha256 |
| Protobuf | HandleTable, ScriptType, Sha256, ByteSource |
| Tensor | HandleTable, ScriptType, Sha256, ByteSource |
| Onnx | HandleTable, ScriptType, Sha256, ByteSource, Protobuf, Tensor |
| Json | Sha256, ByteSource |
| Safetensors | HandleTable, ScriptType, Sha256, ByteSource, Tensor, Json |
| Gguf | HandleTable, ScriptType, Sha256, ByteSource, Tensor |
| Settings | — |
| SettingsReader | Settings |
| DefenderEvents | — |
| D3D12Compute | — |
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
| NativeCil | AssemblyPath, ClassName, Deterministic, EntryPoint, MetadataOnly, MethodNames, NativeBorrowedCell, NativeTarget, OutputPath | Import-PscCilAssembly |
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
