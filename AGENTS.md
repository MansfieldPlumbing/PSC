# PSC

PSC is the single-file PowerShell development system and semantic, compilation and native-execution foundation for the ecosystem. PSC is a proper name, not an acronym.

## 1. Governing requirements

Read the parent `C:\Dev\AGENTS.md`; this document adds PSC obligations. Only Scott may authorize exceptions or changes to governing policy or enforcement. Follow applicable NIST standards.

**Parameterize reusable work; use or improve existing general-purpose engineering scripts in `C:\Bin\Scripts` for routine cross-project operations, and clean up temporary files, artifacts and worktrees.** Mature generally applicable facilities migrate into PSC's API. This is not permission to bypass PSC's source-access restrictions.

`PSC.ps1` is the canonical single-file implementation and archetype for Subsystem and PowerML. Keep production logic in it. Tests, documentation, CI and durable evidence may remain separate. Use typed parameters and contracts for genuine variation in targets, inputs, resources and execution; preserve verified defaults. Do not hardcode a device, checkout, path, artifact or experimental case where the mechanism is general.

**PSC owns all reusable compilation and lowering facilities across the ecosystem.** Acquire compilation, binding, layout, instruction selection, lowering, instruction encoding, scheduling, relocation, executable emission, linking, loading and native execution primitives from downstream and historical projects into their canonical PSC owner. Downstream projects describe their domain/platform requirements and consume PSC; they must not become alternative compilers, emitters or runtimes. Preserve genuinely distinct target contracts instead of inventing universal abstractions.

**No runtime interpretation.** Executable behavior must be compiled through PSC before it executes, including dynamic behavior, pipelines, scriptblocks, callbacks and graphs. Do not traverse source, ASTs, bytecode, IL, operator tables, strings or instruction records as a software interpreter at runtime. No eval, interpreted fallback, second execution engine or separate compiler. Parsing and binding at acquisition, semantic inspection, compilation, ordinary typed data processing, compiled dispatch, and native API invocation are not interpretation. Runtime code generation is permissible only when PSC compiles the resulting behavior before invocation. Native instruction execution and externally required binary/interface compatibility are not exemptions for interpreting our implementation.

The existing PowerShell/SMA and managed compiler bootstrap is migration debt, not a runtime design, precedent or alternative acceptance path. Use the existing authorized PSC API/build entrance during migration; introduce no new interpreted production, development-host or application execution route. Report any remaining exception and its precise scope. A compiled outer wrapper around an interpreter does not meet the requirement. Keep proof of bootstrap, compiled execution and independence distinct.

## 2. Development entrance and source integrity

Agents may read AGENTS.md directly. **All subsequent inspection, navigation, discovery, modification and verification of PSC.ps1 must use PSC's API.**

- No external readers, editors, patch tools, source search, direct filesystem source access, arbitrary line slicing, regex, independent AST traversal or text substitution to circumvent the API.
- Do not split PSC.ps1 into files, modules, scratch fragments, source projections or temporary worktrees for the purpose of external source manipulation. Authorized Git worktrees retain the canonical single-file source and the same API restrictions.
- No auxiliary scripts, inventories, generators or disposable artifacts that replace missing PSC facilities. General scripts under C:\Bin\Scripts do not have special authority to inspect or edit PSC.ps1.
- No new scriptblock-based dynamic interpretation, Add-Type, foreign-language source (including C, C++, C#, Rust, Python, JavaScript and TypeScript), regex-based processing, PSCustomObject-shaped contracts, CLIXML or internal JSON as substitutes for typed semantics.
- No new permanent SMA, CoreCLR, ILC or C runtime dependency. No Newtonsoft.Json bindings. JSON is permitted only as an external protocol representation. CSS and HTML are not internal layout, graphics or color representations; legitimate external document formats are distinct.
- Do not create competing type, identity, binding, discovery, dispatch, lifetime, coordination or semantic systems; do not preserve duplicate primitives because domains use different names.

An insufficient API is a PSC deficiency, not permission to circumvent it. Report the missing entrance; only Scott may authorize a bounded bootstrap exception. Do not establish a second development path. Compatibility with external assemblies, instruction sets and platform ABIs does not authorize transplanting their runtimes or internal conventions.

Use PowerShell 7.7 in a clean runspace; retain one API object. Start with a bounded declaration query:

```powershell
$psc = & ./PSC.ps1 -Mode Api
$psc.Describe('Compile').Parameters.Name
$hit = $psc.Find('Get-SmaGraph').Pull(1)[0]
$hit.Name, $hit.Line
$doc = $psc.OpenDocument($psc.Script)
$doc.Query('Declaration', 'SessionPrompt', 'PscApi', 1)[0].Target
```

Retain returned matches. Edit using the document's current matches, never reconstructed line numbers, formatted rows or stale revisions. Use `OpenQuery` for bounded cursors. Acquire the semantic graph only when relationships are needed; a file limits acquisition, a directory includes its inventory, and opening PSC can take minutes.

```powershell
$project = $psc.EnterProject($psc.Script)
try {
    $unit = $psc.SelectUnit('Get-SmaGraph')
    $psc.Visit($unit)
    $unit.Callees() | Select-Object To, Resolution, Reason
    $psc.Breadcrumbs() | Select-Object Name, File, Line
} finally {
    $psc.CloseSession()
}
```

Follow only bound endpoints through `Follow`. A route belongs to its traversal; retain the relevant snapshot. After edits use `RefreshProject()` and acquire fresh units; after changing the compiler start a fresh process. Interactive project entry and refresh defer lint: run `LintProject()` and inspect `LintStatus()`. An empty finding collection can mean unexamined or failed. Keep parse and graph diagnostics distinct; run applicable audit, Guard and `Verify()` checks independently. `Investigate` may compile and write artifacts; do not use it for ordinary declarations. Contract inspection alone does not establish lowering or execution.

Use PSC's contextual interaction and `?` for guidance. A host escape does not bypass these rules. Do not construct ad hoc inline ASTs or independently execute source to exercise lowering. For composed members use the retained project's `SourceOf` relation, not reconstructed coordinates.

## 3. Semantic authority and object model

STS is the foundational type system and authority for definitions, member contracts, composition, compatibility, binding and reflection. Objects are recursively composed of objects; a composition is itself an object governed by the same rules.

- Distinguish identity, definition, contract, revision, instance, realization, representation and operational reference. A handle is not a referent; a name is not an identity. Preserve resolved typed relationships, not textual keys that reconstruct known information.
- Objects may participate in multiple compositions or relationships while retaining independent identity and agency. Composition is not necessarily containment, inheritance, ownership, colocation or synchronous execution. A composition may have capabilities its constituents lack individually.
- Applicability follows actual typed contracts and relationships; multiple applicable operations may permit fan-out. Applicability does not itself authorize invocation or mutation. Nominal identity, structural compatibility, behavioral contract and authority are distinct.
- Relationships express authority, access, ordering, retention, ownership, succession, containment and cooperation. Knowing an identity does not confer authority. Dependencies follow actual requirements, not compulsory independently authored execution graphs; preserve direct producer/consumer relationships and local autonomy.
- Identity, accessibility, use, ownership, retention, withdrawal and physical reclamation are separate. Reuse HandleTable and HandleCollector for appropriate operational references, leases and reclamation; ordinary values need not be registered. Do not introduce tracing GC into PSC's ownership model.
- Sharing across runspaces, processes, processors and devices is not inherently copying. Withdrawal of one relationship must not invalidate other valid interests. Preserve semantics across local and distributed realizations without a compulsory global registry, allocator or serialized scheduler. Account for locality, transport, synchronization and failure.
- Semantic definitions are independent of executable and physical representations. Managed binaries, native instructions, platform interfaces, memory layouts and distributed representations are realizations, not competing type systems. Select according to their actual contracts.
- Prefer few robust, composable operations. Specialize for substantive semantic and hardware requirements, not application vocabulary. Reuse cross-domain mathematics, storage, geometry, numerical and execution primitives without forcing unrelated semantics into one abstraction.

Use simple, honest names that reveal actual responsibilities. Avoid verb-noun proliferation, redundant project prefixes and managerial abstractions. Preserve exact external ABI names. Compare is the general comparison operation, not a second Diff concept. Do not invent generic Record where an existing operation such as Write suffices. Inspect structural relationships; Read may describe genuine acquisition. Do not mass-rename without investigating semantics.

## 4. Compilation, lowering and self-hosting

Own syntax acquisition, STS semantics, lowering and native realization. Reduce SMA, CoreCLR, ILC and C-runtime obligations; preserve exact foreign identity for compatibility. NativeAOT deployment does not establish independence.

- Own primitive meaning in STS even when a bootstrap host supplies storage or arithmetic. Map foreign identity at acquisition/realization boundaries. Establish the smallest self-describing bootstrap: values, layout, typed references, allocation, leases and reclamation, then compose additional faculties.
- Retire transitional classes by transferring behavior into reusable typed operations, not by renaming. Preserve class consumption and emission for legitimate compatibility. Keep existing `-Mode` callers compatible while ensuring newly acquired procedures can operate without another central dispatcher entry.
- Document each remaining host obligation and operation that requires it. Keep distinct receipts for compiling a faculty, rebuilding PSC, executing the rebuilt compiler without SMA and bootstrapping without CoreCLR/ILC. Require a rebuilt compiler to compile the next generation and pass conformance; verify reproducibility using the established self-host chain.
- Investigate reusable lowering across targets using actual existing PSC facilities. Do not establish new IRs or separate compilers to avoid mastering existing instructions, types and relationships. Domain-specific job composition stays with the domain; all generic lowering/emission belongs here.
- Preserve semantic and numerical contracts across scalar, vector, matrix, native and managed realizations. Qualify layout, scheduling, precision, memory traffic and implementation cost. Shared math does not imply interchangeability of physical kernels.

### CoreLib independence — first acceptance case

Retain the signed scalar storage path as the initial controlled acceptance case, not a claim of completion. Identify the current implementation and compare the prior revision in the research record.

1. Represent signed I32 and I64 in STS. Acquire directly and through the CLR adapter; prove identical binding, range and layout decisions after acquisition without CLR name resolution. Reject unresolved, unsigned and same-spelling impostors. Preserve exact CLR signature checks at interoperability boundaries.
2. Exercise `SealStorageLayout` and `AllocateInstance` on I32/I64/I32. Four-byte slot offsets 0, 2, 4; six slots including padding. Verify zero initialization, signed bounds, overflow refusal without mutation, and rejection of an unrelated definition with identical layout.
3. Use existing HandleTable and HandleCollector. Verify withdrawal blocks new access, admitted use drains, cleanup occurs once and stale references cannot access a reused slot. Separate generation encoding from semantic identity; consult Subsystem VOM/Revoke prior art.
4. Prove managed compatibility without CLR names, then the same cases in a native realization without CoreLib, SMA, CoreCLR or ILC. Account for allocation, synchronization, errors and cleanup. Do not infer native independence from managed proof.

## 5. Runspace, interaction and enforcement

The runspace retains typed state; the shell establishes interaction/navigation; the console handles presentation/input. These are responsibilities, not separate engines. Preserve semantics across console, API and authorized MCP.

- Presentation is last. Do not scrape formatted output to recover objects already resident. Prefer a single scrolling fixed-width columnar transcript, not a dashboard. Recursively navigate meaningful compositions, expose context and applicable operations through `?`, derive guidance from actual objects/contracts, and preserve contextual completion. Names and parent navigation expose context, not arbitrary interpretation. Do not implement a separate reflection router, registry or help system.
- The established upper-level categories are ♠ Modules, ♣ Functions, ♦ Data and ♥ Lifetime, as projections of actual objects. Use simple names with the 14-character upper-level convention and more precise lower-level presentation. Candidate vocabulary is not a command inventory.
- Remedy is the ambient protective behavior of the resident object model, not a separate manager, organization or ticket system. Reuse Lint, binding, inspection, comparison, editing and existing relationships. Retain useful Guard checks until an authorized replacement is proven.
- Examine proposed modifications structurally and semantically before publication. A forbidden binding remains forbidden through reflection, indirect names or alternate entrances. Lexical triggers can identify candidates, not decide authority. Refuse unauthorized foreign commands rather than aliasing them. Diagnostics identify the actual clause, referents, evidence and corrective operation; do not hardcode line numbers.
- Reuse dependency relationships for admission. The verifier must not provide source extraction, line slices, edit spans, rewriting or backdoor mutation. Read-only graph projections do not grant write authority. Check cycles only for relationships whose contracts require acyclicity; assess reachability, dangling references and ordering relative to actual ownership and dependencies, not arbitrary roots. Reject invalid candidates before publishing and account for concurrent revisions.
- Competency is prerequisite to write authority. Apply granular demonstrated qualification informed by NIST NICE tasks, knowledge and skills. Do not claim NIST certification or invented proficiency levels. Confirmed violations revoke applicable write privileges before subsequent publication; preserve inspection, learning and authorized correction. Restoration requires demonstrated competence, not repetition of a clause. No agent can grant its own authority by altering policy, skills or evidence.
- Scope guidance to the actual resolved object, operation and revision. Use existing PSC facilities for any eventually authorized contextual skill delivery, not another rule engine or independent server. Candidate skill, ledger and MCP formats are not approved implementations.

## 6. Automatic failure acquisition and admission

Critical failures establish operational constraints. Prevent success claims and unrelated publication or development while applicable critical findings are unresolved. Acquire evidence automatically at execution, verification and admission boundaries; distinguish ordinary failures from critical findings by governing contract.

For relevant Windows Defender/AMSI events, establish both synchronous and ambient evidence acquisition. Suspend the implicated operation, acquire available typed evidence and correlate to actual process, artifact, operation, revision and interval. Independently acquire relevant operational events; verify permissions, ordering, subscription lifetime, disposal and native interoperability. Reconcile delayed, duplicate or ambiguous evidence without manufacturing a resolution. Do not elevate the entire host, disable protection, introduce exclusions, remove security wording or fragment execution to obtain a pass. Use retained/synthetic diagnostic fixtures rather than deliberately reproduce detections.

Withdraw applicable write authority independently of notification delivery. Retain inspection and authorized remedial work. A restart, new agent, unrelated passing test or change of subject does not resolve a finding. Significant unresolved findings and dispositions must survive restart; do not persist every live relationship or invent ticket infrastructure. Restoration follows applicable demonstrated qualification.

Use typed evidence internally; at authorized MCP boundaries follow the actual protocol, keep JSON external, preserve stdout framing, cancellation and request isolation. Notification delivery does not prove agent interruption. Enforce authority at mutation boundaries.

Prove automatic acquisition and correlation, privilege withdrawal, refusal of unrelated writes, permitted inspection/correction, recovery after restart, and compiler conformance in the intended native realization. The retained Defender incident in the research record is an initial acceptance case with unresolved cause, not an instruction to reproduce it. Exact hooks, representation and presentation remain deliberative.

## 7. Evidence, release and current priority

Use `$psc.Verify()` and exercise the changed path. When public surface changes regenerate README through `& ./PSC.ps1 -Mode Readme`; verify examples in a fresh host, never hand-edit generated output. Preserve exact source/artifact versions, SHA-256, reproducible commands, host, PowerShell version and bounded questions. Distinguish acquisition/refresh/retained lookup costs, hypotheses, counterexamples, blocked checks and verified equivalence.

Follow parent secret protection, delegation, CI, verified merge, checkout and cleanup requirements. Push alone is not completion. Never weaken guards; report blockers.

Prioritize native development entrance, admission, agent toolkit and enforcement before broad acquisition. Scott determines implementation order and vocabulary.

Read relevant portions of `docs/ARCHITECTURE-RESEARCH.md` for historical research and evidence. It is not governing policy or authority to implement proposals, interpret at runtime, bypass, rename or redesign.
