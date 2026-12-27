# PSC inquiry transfer

> Dated record, December 20, 2026: a handoff between branches, not the current state. Start at [AGENTS.md](../AGENTS.md), and use each repository's main.

All three repositories are under MansfieldPlumbing. The implementation branch in each is `codex/inquiry-transfer`. This separate PSC handoff branch adds results only.

| Repository | Starting commit | Qualified head |
|---|---|---|
| PSC | 5555ab1364dce473bd74e5f36da0a6837be087b2 | 8afdcd218642aa23d1a4dd2d3dd4a953dd2a731b |
| Pwsh | 2e92689e7d28c4b590ecda4f0ca0df4c3b8da641 | f568b0bef53f0cda6f0a1256d0a9034295675ac2 |
| ProceduralLearning | ade2951291018b8e4b3318d0507bae81060252f9 | 281a62591a2e3c48d93009a76724317863491293 |

## Reproduce in a new directory

Use Git and PowerShell 7.7.0 on .NET 11. The qualification host ran Windows 10 x64. Use a clean Git environment. The original host required clearing inherited GIT_CONFIG_* overrides in child processes for verification and Guard. Full native checks may require the external toolchain listed below.

~~~powershell
foreach ($repo in 'PSC','Pwsh','ProceduralLearning') {
    git clone --single-branch -b codex/inquiry-transfer "https://github.com/MansfieldPlumbing/$repo.git" $repo
    if ($LASTEXITCODE) { throw "Clone failed for $repo" }
    git -C $repo rev-parse HEAD
}
$compiler = (Resolve-Path ./PSC/PSC.ps1).Path
$runtime = Join-Path $PWD runtime
pwsh -NoProfile -File $compiler -Mode BuildRuntime -RuntimeDirectory $runtime
if ($LASTEXITCODE) { throw 'Runtime build failed' }
pwsh -NoProfile -File $compiler -Mode BuildFaculty -Faculty DiscoveryMechanisms -RuntimeDirectory ./ProceduralLearning/build
if ($LASTEXITCODE) { throw 'Discovery faculty build failed' }
pwsh -NoProfile -File ./ProceduralLearning/student/Test-ProvidenceSupport.ps1
pwsh -NoProfile -File ./ProceduralLearning/student/Test-ProvidenceEvidence.ps1 -Compiler $compiler -RuntimeDirectory $runtime
pwsh -NoProfile -File ./Pwsh/tools/Test-PscContracts.ps1 -PscPath $compiler -RuntimeDirectory $runtime
pwsh -NoProfile -File ./Pwsh/tools/Test-PscArchiveInquiry.ps1 -PscPath $compiler -RuntimeDirectory $runtime
pwsh -NoProfile -File ./Pwsh/tools/Test-PscNavigation.ps1 -PscPath $compiler
pwsh -NoProfile -File ./Pwsh/tools/Test-PscProjectLint.ps1 -PscPath $compiler
Set-Location PSC
$p = & ./PSC.ps1 -Mode Api
$p.Verify()
$p.Lint(@($p.Script)) | Group-Object Rule
pwsh -NoProfile -File ./PSC.ps1 -Mode Guard -LintFiles ./PSC.ps1
~~~

Check each test's exit code. Guard is expected to fail. No private corpus is needed for these fixtures. Build the runtime from the exact PSC checkout. Opening the previous revision's runtime correctly refused a source identity mismatch.

## Evidence and migration boundary

* The STS receipts cover PSC aafdec7c25ec279ebdc20afcc69ca24e56a97e9e with Pwsh 2b96f17c5176c6551f5125bfbf7610d29a467ef9. At the starting revision ManagedKind failed persisted enum result validation. AcquireManaged fills the retained reference at acquisition while keeping signature checks. Tests cover cleared managed names, offsets 0/2/4 in six slots, signed limits, overflow without mutation, distinct definitions, lease drain, generation reuse and one counted resource cleanup. They do not instrument unmanaged free or concurrent races.
* PSC c864217 and ProceduralLearning f70df8c move supplier withdrawal and restoration support into DiscoveryMechanisms. Providence resolves archived keys to typed origins, retains scheduling and still owns its broader derivation and reconsideration logic. Missing suppliers or unsupported cycles cannot justify a capability. The public consumer branch is migration evidence. Its original archive and other investigative operations have not been retired.
* Support.txt and Evidence.txt cover different paths. Providence reloads its own history with live observations. PSC separately restores a compiled static graph containing text, binary payloads, shared source objects, alternative interpretations and supersession. IgnoreDataMember excludes a lease. The producer passes a trusted SHA-256 separately. Reading the root executes a managed initializer. Do not accept an unknown image on the strength of its self-reported hash.
* The runtime Restore operation takes the retained project, declarations with the root first, public static field name, image bytes and trusted digest. It checks selected field-only contracts and skips private static RVA chunks used to realize arrays. Digest, truncation, missing definition, wrong root and stale selection tests left the resident object intact. Field compatibility alone cannot establish semantic identity. A rejected image can leave a managed assembly loaded. Application invariants and current evidence remain the consumer's responsibility.
* Exact agreement on two distinct sampling owners qualifies a projection in the fixture. One counterexample defeats it. UTF-8 byte length agreed with UTF-16 length on ASCII, failed on café, and the alternative predicted one unit for 朝. Reads depend on caller-supplied live observations and suppliers. The tests are sequential and confer no compiler binding authority.
* ArchiveInquiry.txt separates one incompatible overload and one insufficiently supported overload from the independent failure of the known API receiver to lower nested ZIP declarations. Pwsh still maintains its archive selection.

## Open checks

Verify4.txt contains 65 passing checks. Lint.txt compares 336 findings with multiplicity against aafdec7. Guard rejected both revisions. GuardComparison.txt shows the remaining location shifts after removing primary line numbers. The checker hash stayed FF79FBDC179F38DC5342507B65C15C4E56740AAE5D85062F254DF80E4CF5E044.

NativeCil refused ScriptTypeContract.ScalarStorageWidth and HandleTable.AllocateStorage on source-owned types. HandleTable.Slot hit conv.ovf.u8 and Generation hit shr.un. Metadata-only import refused unsigned scalars. Independent native storage and self-hosting remain unqualified. The ignored local NativeAOT directory contained ilc-11.0.0, ilc-build-11.0.0, nativeaot-win-x64-11.0.0, msvc-14.51.36231 and windows-sdk-lib-10.0.26100.0. Provision those separately to reproduce the pinned Windows native checks.

Generated binaries, local bundles, host paths and raw machine-specific logs are excluded. The tests generate their temporary fixtures themselves. The private speech bank was unavailable. Kokoroku was untouched.
