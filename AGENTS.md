# PSC

PSC is a single-file PowerShell development system for typed object composition, reflection, compilation, and execution across managed, native, and distributed environments.

PSC is a proper name. Do not expand it as an acronym.

## No interpreted builds

**We do NOT compile or build anything interpretively.**

**Scott refuses interpreted builds. Nothing of ours builds or runs through the PowerShell interpreter: not a builder, not a kernel script, not an on-chip program, not a fixture maker. PSC compiles it first.**

- Compile each one once, keep the result by the SHA-256 of its source and of `PSC.ps1`, and compile again only what changed.
- Compile time is no reason to leave something as a script. Neither is "it is only 2 seconds" or "it is only an experiment".
- The one bootstrap: `PSC.ps1` runs as a script to compile. It compiles, and does nothing else that way.
- A script here that still runs interpreted is a fault to fix, not a pattern to copy. Do not write a new one. If you cannot compile what you need, say so to Scott and stop.

**Kernel code belongs in a compiled faculty.** `StepList`, `Weave`, `ProgramPlan`, `ProgramKernels`, `StepRunner` and `TernaryKernels` moved from `transfer/hexagon-kernels` into `HexagonExecution` that way (PR 124). Move the scripts that remain the same way; do not add to them.

## Start here

Read the governing restrictions below before working. From the checkout in PowerShell 7.7, retain one API object in a clean runspace. These examples use ordinary PowerShell values. You do not need to dot-source the compiler, inspect its assembly or construct internal types.

```powershell
$psc = & ./PSC.ps1 -Mode Api
$psc.Describe('Compile').Parameters.Name
$hit = $psc.Find('Get-SmaGraph').Pull(1)[0]
$hit.Name, $hit.Line
$doc = $psc.OpenDocument($psc.Script)
$doc.Query('Declaration', 'SessionPrompt', 'PscApi', 1)[0].Target
```

Use a bounded declaration query first. For a cursor over a specific file use `$psc.OpenQuery(@($psc.Script), 'Declaration', 'Get-SmaGraph', '', '', 1).Pull(1)`. Retain the returned matches for navigation. Use the document's own current matches for edits. Never reconstruct an edit from rendered rows, line numbers or an earlier revision.

Pay for a semantic graph when you need relationships. Opening PSC itself can take minutes. A file path limits acquisition to that file. A directory includes its source inventory. Reopening the same path in this API session returns the retained snapshot. After a source change use `RefreshProject()` and acquire fresh units. After changing the compiler start a fresh PowerShell process.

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

Follow only bound endpoints. Use `$psc.Follow($site, $false)` for an outgoing site or `$psc.Follow($site, $true)` for an incoming site. A route belongs to its traversal. Multiple routes can reach the same unit. Keep the snapshot alive while querying sites. Names, coordinates and formatted signatures alone do not establish identity.

Interactive `EnterProject()` and `RefreshProject()` defer lint. Within the session call `$psc.LintProject()` or enter `Lint` at the project prompt. Read `$project.LintStatus()` before interpreting the findings. An empty collection can mean unexamined or failed. Results belong to the retained revision. Refresh after edits. Parse errors and graph diagnostics remain separate. Direct `OpenSemanticIndex(...).Refresh()` still acquires lint eagerly. Always run the applicable audit and Guard checks independently.

For an interactive transcript use `$psc.EnterSession($false)`, then `?` for guidance. The host escape runs PowerShell and is subject to the same development restrictions. Full `Investigate` can compile and write artifacts. It is expensive and unsuitable for routine declaration lookup. Contract inspection alone establishes no lowering or execution guarantee.

### Hexagon kernels and phone programs: look here before you write a builder

The fast path exists. **Build the library once and send the work as data.** Do not write a second builder, and do not build a new library for each variant.

- **Kernels** are in `transfer/hexagon-kernels`. Its [README](transfer/hexagon-kernels/README.md) opens with a table of which piece answers which question.
- **The general form** is compiled, in the `HexagonExecution` faculty. `ProgramPlan` shares a model's calls among the threads and writes them as lists of 32-byte steps. `StepRunner` is the job that walks them. Block size, layer and order are data. Lists pick the work between passes, never inside a kernel.
- **Load the faculties first.** The kernel scripts need `NativeEncoding`, `ElfEncoding`, `Hexagon` and `HexagonExecution`. Build them once for each version of PSC.ps1 and keep them. The README has the loop.
- **Whole models that do it** are in PowerML: `chatterbox/hexagon`, `yue2/phone-test` and, for one Bonsai projection that ran on a phone through `StepRunner`, `experiments/bonsai-resident`. `tools/Export-LiveGenerator.ps1 -KernelsOnly` there rebuilds the speech generator after a kernel change in 14 seconds.

### Evidence and handoff

Record the exact commit, host, PowerShell version, bounded question and reproducible calls. Distinguish observed behavior, hypotheses and verified equivalence. Include counterexamples, refusals and untested cases. Identify which work a timing covers, and separate cold acquisition, refresh and retained lookup. A missing toolchain is a blocked check. Never report it as a pass. Preserve user work and remove your own disposable artifacts.

Work is finished when it is committed and pushed. Commit and push as you go. A file in a chat, a zip or a local folder does not count, and the owner does not carry files between agents. If you cannot push, say so at once and name what is unpushed. Do not call it finished.

Anything built from something else records its source and exact version, the SHA-256 of what went in and what came out, and the command in this repository that makes it again. A new agent should be able to pull, run one command and get the same result. Weights, pictures and recordings stay out of the repository. Commit what fetches or makes them, with the SHA-256 to check.

Use `$psc.Verify()` for compiler checks and exercise the changed path separately. When the public surface changes, regenerate `README.md` with `& ./PSC.ps1 -Mode Readme` from the checkout and verify its examples in a fresh host. Keep changes to the generator in PSC.ps1. Do not hand-edit its output.

## Object Model

PSC adopts a recursively compositional object model. Objects are composed of objects. A composition is itself an object, governed by the same semantic rules as its constituents. No abstraction level is exempt from these principles.

Identity, definition, contract, revision, instance, realization, representation and operational reference are distinct. A handle is not its referent. A name is not an identity. A representation is not the thing represented. Equivalent representations do not necessarily identify the same object; changing representation does not necessarily change identity.

Names facilitate discovery and human interaction. Once a referent is resolved, preserve the typed relationship to it. Do not reduce objects to textual identifiers and repeatedly reconstruct information already possessed. Strings are legitimate data and external representations, not the connective tissue of PSC.

### Composition and interaction

Every object is the center of its own universe. Objects may participate in multiple compositions, hierarchies and relationships while retaining independent identity and agency. Composition does not inherently imply exclusive ownership, inheritance, physical containment, colocation or synchronous execution.

A composition may possess capabilities that none of its constituents possesses independently. Its semantic structure, contracts and relationships determine which operations are applicable. Think of a sorting bay: the shape of the composed object determines which openings it fits. The openings need not know every possible object in advance, and the object need not know a predetermined destination. Applicability to multiple operations may permit fan-out rather than constitute ambiguity. Applicability alone does not authorize execution or mutation.

Results are objects subject to the same semantics. The value of a new primitive includes all the compositions it makes possible, not merely its immediate application.

ScriptType (STS) is the semantic authority for definitions, member contracts, composition, compatibility, binding and reflection. Nominal identity, structural compatibility, behavioral contract and authority remain distinguishable. Similar structure alone does not guarantee interchangeable behavior.

Relationships are meaningful in their own right. They may establish access, authority, retention, ownership, containment, succession, ordering or cooperation. Authority belongs to the applicable relationship. Knowing an identity does not itself confer authority over the referent. Hierarchies are legitimate where the relationship is hierarchical; no single hierarchy governs all interactions.

Execution dependencies follow from actual requirements, such as data availability and ordering. They need not be prescribed in an independently authored graph before objects can interact. Preserve local autonomy and direct producer-consumer relationships. Do not replace them with compulsory centralized orchestration.

### Lifetime and distribution

Identity, accessibility, active use, ownership, retention, withdrawal and physical reclamation are separate concerns. HandleTable and HandleCollector establish operational references, lifetime interests and reclamation. Ordinary values do not require handles merely to exist. Avoid unnecessary registration, allocation, repeated lookup and mediation.

Objects may be shared across independent participants, runspaces, address spaces, processors and devices. Sharing is not necessarily copying. Acquiring a representation does not automatically confer authority over its referent. Withdrawal of one relationship must not invalidate unrelated valid relationships.

The distributed model should preserve the same semantics locally and remotely without a compulsory global allocator, registry or serialized execution. Local handles, peer interests, publication, acquisition, retention, revocation, succession and independent continuation are relevant concepts. A participant should be able to preserve or branch from an appropriately acquired state without remaining indefinitely dependent on its original publisher.

An earlier candidate is a voluntarily published, read-only public collection with a withdrawal grace period during which participants may preserve state under their own interests. This is not a mandate to implement a DHT, torrent protocol or new lifetime mechanism. Physical locality, transport, memory ordering, partial failure and synchronization impose real constraints that the implementation must respect.

### Realization

Semantic definitions are independent of their physical and executable realizations. Managed assemblies, native instructions, platform interfaces, storage layouts and distributed representations do not constitute competing object models. Multiple realizations may coexist where their contracts permit; selection must preserve the relevant observable semantics.

PSC derives expressive power from a limited number of robust, composable primitives. Specialization must follow substantive semantic or physical requirements, not application labels or inherited programming conventions. The objective is greater expressive power with less incidental machinery, at every level of the system.

## Migration and development discipline

### STS and self-hosting

STS is PSC's foundational type system and object model. Its runtime must progressively take over the foundational services PSC currently obtains from System.Private.CoreLib. CoreLib is a bootstrap dependency and a compatibility target. STS owns the meaning of a primitive even when a managed implementation supplies its storage or arithmetic. Map external identities at acquisition and realization boundaries. Preserve exact foreign identity where interoperability requires it.

Use the smallest bootstrap that can describe and operate on its own definitions. Establish primitive values, layout and typed references, then the storage, leases and reclamation required to keep definitions and instances alive. Admit further faculties through those contracts as needed. Document every remaining host obligation and the operation that needs it. NativeAOT deployment alone does not demonstrate independence from CoreLib.

#### First acceptance case for CoreLib independence

Start with the existing signed scalar storage path. This is an implementation target. `ScriptTypeContract.ScalarStorageWidth` and `ScriptTypeReflection.ExactI32Reference` recognize I32 and I64 by `ScriptTypeReferenceKind`, no longer by CLR names. The steps below are not all proven.

1. Represent signed I32 and I64 in STS itself. Acquire them directly and through the CLR adapter. After acquisition, require the same binding, range and layout decisions with CLR name resolution unavailable. Reject unresolved, unsigned and same-spelling impostors. Preserve exact CLR signature checks at the compatibility boundary.
2. Exercise `SealStorageLayout` and `AllocateInstance` on fields I32, I64, I32 in that order. The existing four-byte slot layout requires offsets 0, 2, 4 and six slots including padding. Verify zero initialization, signed limits, overflow refusal without mutation, and rejection of a different definition with identical layout.
3. Use the existing HandleTable and HandleCollector. Verify that withdrawal blocks new access, admitted use drains before reclamation, cleanup occurs once and a stale reference cannot access a reused slot. Keep generation encoding separate from semantic identity. Use Subsystem VOM and Revoke as prior art for these tests.
4. Distinguish the managed proof from the independent proof. First demonstrate identical decisions without consulting CLR type names. Then run the same cases in a native realization without CoreLib, SMA, CoreCLR or ILC. Account for allocation, synchronization, error handling and cleanup supplied by the host. Preserve the managed compatibility tests.

Use STS as the semantic authority, including when PSC examines itself. Acquire a declaration once, retain its relationships, and make each applicable operation independently available. Keep SMA syntax at the acquisition boundary as that migration proceeds. A managed assembly is a realization. Its file extension and metadata alone do not establish its authoring language or compiler.

For a function projected by `$runtime.Compose($project, $name, $units)`, use `$project.SourceOf($member)` to recover the exact retained unit. Keep the project alive. The relative source file, file digest and declaration offset on the member identify a source coordinate within the project. They cannot grant access to a new snapshot or prove semantic equivalence. Do not construct or execute ad hoc inline ASTs to test lowering. Use PSC's admitted API and build paths. Report a missing entrance instead of bypassing it.

Retire transitional classes by moving behavior into reusable operations and qualifying their compositions. Preserve the ability to consume and emit classes for compatibility. Renaming a class does not retire it. Keep `-Mode` compatible for existing callers while moving operations out of exclusive dependence on the dispatcher. A newly acquired procedure must be usable without adding another centrally registered mode.

Exercise this directly in the checkout with a matching runtime directory from the README. The selected compiler function is inspected without invoking it. Both checks should return True.

```powershell
$psc = & ./PSC.ps1
$project = $psc.EnterProject($psc.Script)
$unit = $psc.SelectUnit('Get-PscCoffAlignedSize')
$runtime = $psc.OpenRuntime($directory)
try {
    $one = $runtime.Compose($project, 'Coff', @($unit)).Members[0]
    $two = $runtime.Compose($project, 'Layout', @($unit)).Members[0]
    [object]::ReferenceEquals($project.SourceOf($one), $unit)
    $memberType = $one.GetType()
} finally {
    $runtime.Close()
    $psc.CloseSession()
}
$memberType::SameSource($one, $two)
```

Keep separate evidence for compiling a faculty, rebuilding the complete compiler with PSC, running the rebuilt compiler without SMA, and bootstrapping without CoreCLR or ILC. For self-hosting, require the rebuilt compiler to build the next generation and pass conformance. Do not infer any of these milestones from another.

This document is presently the project's deliberation space. The object model, purpose and explicit development restrictions are settled intent. Candidate names, proposed reductions, interface details, transport designs and realization strategies below remain open to scrutiny. They are not an implementation assignment or permission to redesign the system unilaterally. Do not confuse an illustrative command with an existing command, an aspiration with an implemented capability, or an example with a universal requirement.

PSC is migrating from its original compiler implementation toward an independent development and execution system. It must progressively own its semantics and lowering, reduce dependence on SMA, CoreCLR, ILC and the C runtime, and retain compatibility with managed assemblies and applicable platform interfaces. Binary compatibility is not implementation dependency. Existing dependencies needed during migration are not permanent architectural requirements.

The intended source language is PowerShell. PSC is not an SMA or CoreCLR fork. Do not implement missing capabilities by introducing C#, C, C++, Rust, Python, JavaScript, TypeScript or another implementation language. External specifications, existing binaries, native ABIs and donor implementations may inform acquisition; they do not authorize transplanting their architectural conventions. Native machine instructions and CLI artifacts are legitimate realizations.

PSC is the integration destination for reusable capabilities from Pwsh, PowerPad, PSNES, Kokoroku and other associated projects and earlier work. Acquire underlying capabilities, not entire application architectures. Downstream applications should increasingly consume PSC. Preserve genuine platform and domain semantics rather than homogenizing them by naming or superficial similarity.

The purpose of the development environment is to force-multiply agent contributions. Ten additions should give the next agent more than ten isolated capabilities through their possible compositions. Agents trained on conventional Unix, web, enterprise .NET and other ecosystems must not reproduce those ecosystems inside PSC simply because those patterns are familiar. The problem is architectural ethos, not a thesaurus problem.

### Governing restrictions

Agents may read AGENTS.md directly. **Use PSC's API for all subsequent inspection, navigation, discovery, modification and verification of work on PSC's ability to compile its own shell in PSC.ps1.**

- Do not use external file readers, file editors, patch tools, source search tools, direct filesystem source access, arbitrary line slicing, regular expressions, independent AST traversal or text substitution to circumvent PSC.
- Do not split PSC.ps1 into files, directories, modules, temporary worktrees, source projections or scratch fragments in order to work on it. PSC.ps1 is the canonical single-file implementation.
- Do not create auxiliary scripts, inventories, generators or disposable artifacts to replace missing PSC capabilities.
- Do not introduce new scriptblock-based dynamic execution, Add-Type, regular-expression-based processing, PSCustomObject-shaped contracts, CLIXML or internal JSON serialization as substitutes for typed semantics. Existing occurrences are migration evidence, not precedent.
- Do not introduce new permanent SMA, CoreCLR, ILC or C-runtime dependencies. Do not introduce Newtonsoft.Json bindings. JSON required by an external protocol is a boundary representation only.
- Do not introduce CSS or HTML as an internal graphics, layout or color representation. Support for an external document format is a separate, legitimate requirement.
- Do not introduce independent type, discovery, identity, dispatch, lifetime or coordination systems to work around shortcomings of the existing foundation.
- Do not introduce or preserve redundant implementations merely because a domain has different terminology.

An insufficient API is a deficiency in PSC, not permission to circumvent it. Report the actual missing capability. Obtain explicit authorization for a bounded bootstrap exception when the capability cannot yet be repaired through PSC. Do not make an exception a second development path. This document does not itself authorize bootstrap implementation.

The restrictions concern the agents' development conduct now. The detailed shell grammar, primitive names and enforcement realization remain under deliberation. Do not silently translate this document into a large new architecture or initiate a mass renaming campaign. Do not modify this document, relax a restriction or decide a candidate on the owner's behalf.

### Naming as architectural evidence

Use simple, honest names that identify actual objects and operations. Avoid verb-noun command proliferation, project prefixes where context establishes identity, managerial nouns, decorative terminology and inherited vocabulary that hides duplicate responsibilities. Preserve exact external names where an ABI, instruction set or compatibility requirement demands it.

The point is to reveal, not rename away, duplication. If two implementations honestly have the same name, investigate their semantics. Similar names do not prove equivalence, and differing names do not justify independent implementations.

Compare is the intended general operation for determining similarities and differences. Do not introduce Diff as a separate PSC concept; retain external compatibility terminology only where required. Do not use Record as a generic noun or substitute it for an honest operation such as Write. Inspect is currently favored for structural examination; Read may still describe genuine memory, stream or storage acquisition. Do not mechanically rename every Read before its actual semantics are understood.

## Runspace and interaction

The persistent runspace is the environment through which agents perceive and contextualize PSC. It must make the object model accessible without requiring agents to reconstruct meaning from raw source text, file paths or terminal output.

Distinguish the interactive shell from the execution runspace and from the console. The shell establishes interaction, contextual navigation and invocation. The runspace retains semantic state and performs execution. The console provides input and presentation. These are responsibilities, not a demand for three classes, processes or independent implementations.

The target experience is a single-pane persistent scrolling transcript, with compact, informative, fixed-width columnar output comparable to a hospital admissions terminal. No multipane dashboard or full-screen redraw requirement. Commands and responses appear in continuous scrollback. The prompt remains at the active end of the transcript.

Presentation is the last step. Operations return or retain typed objects; the console projects those objects. Agents must never scrape their own preceding formatted output to recover an object already present in the runspace.

The established interaction direction:

- Launching PSC establishes a resident PSC context, with a compact masthead and useful guidance.
- Navigation is recursive. The same interaction principles apply to a directory, assembly, script, type, member, instruction sequence, tensor or any other meaningful composition.
- Bare names establish context or expose the named object as appropriate; navigation is not arbitrary execution. Direct directory names should work without cd. Parent navigation is represented by '..'.
- '?' describes the current context, available objects, applicable operations and usage. Information derives from the actual resident objects and operation contracts rather than a second manually maintained help system.
- Contextual completion is intended, including the previously discussed two-tab interaction.
- The four-column upper-level presentation uses the established categories ♠ Modules, ♣ Functions, ♦ Data and ♥ Lifetime. Categories are projections of actual objects, not separate architectural universes or immutable classification machinery.
- Upper-level canonical names should be simple and naturally fit the 14-character convention. These are actual names, not shortened display labels. The lower plumbing presentation uses three columns, allowing longer precise names.
- Inspection should expose complete useful declarations and structural relationships rather than arbitrary slices of a source file. The agent should be able to descend into a result without reacquiring it.
- An unrestricted PowerShell escape is not an acceptable way around agent restrictions. Whether and how ordinary PowerShell execution is exposed to an authorized human remains open.

Candidate canonical operations include Inspect, Search, Resolve, Compare, Write, Replace, Move, Copy, Remove, Run, Stop, Wait, Import, Export, Undo and Redo. Read, Open, View and Graph have been discussed and must be evaluated by their actual semantics. This is not a command inventory to implement or a mandate to preserve all these distinctions. Inspect is favored over Read as the human and agent entrance to structural examination; Search should apply recursively and need not imply string matching; Resolve establishes a referent; Compare should not depend on a particular domain.

Import and Export should stand independently of Assemble and Disassemble. Assemblers may consume those primitives, not own them. A source projection or roundtrip check is not a normal development workflow.

The generated README derives from PSC's live capabilities and canonical source. Keep What's New tied to actual revisions. Use the existing Readme mode and the live API rather than maintaining a second inventory.

### Transitional realization

An initial shell can be written in PowerShell while SMA executes its implementation underneath. It need not submit interactive input as arbitrary PowerShell scriptblocks. It should resolve operations and operands through PSC's semantic contracts. Reuse existing lexer, parser, binding and invocation capabilities wherever appropriate; do not construct an independent reflection router or command registry merely to navigate the object system.

An explicitly populated SMA runspace is feasible. In the retained PowerShell 7.7 experiment, InitialSessionState.Create() provided no initial command, provider, type or format entries, yet typed arithmetic executed after opening it in FullLanguage mode. CreateDefault and CreateDefault2 supplied larger inherited inventories. This demonstrates an available hosting direction, not that the entire current PSC runs in the empty environment.

Consider restricting command availability, disabling automatic module loading and controlling applicable bindings. Microsoft.PowerShell.Commands.Utility, Management, ConsoleHost and PSReadLine are not inherently required to define PSC's interactive semantics. SMA itself references dependencies including Newtonsoft.Json, CIM infrastructure and dynamic binding components. Excluding commands, refusing new bindings and preventing physical assembly loading are different engineering problems. Do not claim an already-loaded default-context assembly can simply be unloaded. Command restrictions in FullLanguage mode are not a security sandbox.

Newtonsoft.Json is the first explicit target for refusing new bindings. Investigate actual dependency provenance, not just spelling. Do not substitute another internal JSON architecture. Physical removal from the execution substrate requires a separate migration.

PSC.exe is a possible emitted shell realization. It need not impersonate pwsh.exe or become a prerequisite for governing agents. The interactive semantics should survive the transition from interpreted PowerShell through managed emission and NativeAOT to PSC's own realization. No C# bootstrap shell.

## Remedy

Remedy is the historical and contextual name for the ambient protection and corrective behavior of the PSC runspace. It is the experience that greets an agent on entry. It is not another manager, service, registry, committee implementation or independent object model.

Remedy should feel like an exceedingly formal corporate institution: consistent, deadpan, authoritative, precise. That character is presentation. The underlying behavior must emerge from ordinary PSC objects and their applicable contracts and relationships.

Remedy should use the existing Lint operation, semantic binding, inspection, comparison and editing capabilities. Do not maintain a second independent checker merely to enforce their results. Retain useful existing checks while retiring redundant machinery. The historical Guard implementation is migration evidence, not the desired architecture.

Remedy is active, not merely retrospective. It should use available computational cycles to examine the resident system for structural and semantic duplication, loss and reconstruction of typed information, string-based keys and selectors, unnecessary CSS and other textual conventions, prohibited bindings, redundant abstractions and missed opportunities for generalization. It should accumulate evidence that improves the next interaction. Expensive analysis should not needlessly block ordinary development; findings with uncertain equivalence should remain findings rather than become automatic destructive changes.

Admission should occur before a proposed modification is published to PSC.ps1. A candidate should be examined structurally and semantically using the existing object model, not merely scanned for forbidden spellings. A prohibited binding remains prohibited if reached through reflection, dynamically constructed names or an alternate entry point. An agent must receive useful evidence and a legitimate alternative, not merely an opaque refusal. Publication must account for concurrent revision changes.

Foreign commands are refused, not aliased. Do not map cat to Inspect or Read. The intended experience is exemplified by:

    PSC> cat Tensor

    R E M E D Y
    REQUEST REFUSED
    'cat' is prohibited by AGENTS.md:<actual line>.
    Did you mean 'Inspect'? Type 'Inspect Tensor'.

    PSC>

This is illustrative. The rule reference must identify the actual governing instruction at its current location; corrective syntax should derive from the applicable operation's contract. Avoid manually duplicated help or hardcoded line numbers. Do not assume every foreign command has a one-to-one equivalent.

Remedy should be emitted by PSC rather than depend exclusively on an easily bypassed interpreted convention. PSC.Remedy.dll is a candidate realization of the ambient behavior, not a commitment to a separate executable or organizational component. The appropriate realization and trust boundary remain open.

### Proceedings and persistence — candidate

A fixed-offset, append-only, human-readable columnar ledger, tentatively remedy.rem, has been discussed to retain proceedings across runspaces. It would be one durable representation of events from which typed resident state can be reconstructed, rather than a report synchronized with another database.

Illustrative layout, not a finalized file format:

    Timestamp             Case    Event        Disposition  Actor         Payload
    2026-12-05T07:11:00Z | SR-0001 | OPENED      | NEW          | system       | ...
    2026-12-05T07:12:15Z | SR-0001 | CLAIMED     | IN-PROGRESS  | agent-codex  | ...

The candidate byte offsets are timestamp 0 (20 bytes), case 23 (7), event 33 (11), disposition 47 (12), actor 62 (12), payload 77 (variable). Fixed fields would require explicit ASCII and width validation. PowerShell alignment formatting sets minimum character widths, not maximum byte widths. Encoding, line endings, payload framing, event vocabulary, identifier capacity, recovery and concurrency are unresolved. Memory mapping and span-based acquisition are candidates, not guarantees of allocation-free execution, zero-copy reconstruction or a particular latency. Avoid an invented ticket database or corporate object hierarchy. No ledger implementation is authorized merely by this discussion.

## Agent entrance — candidate

The goal is for Codex and Gemini to participate through PSC rather than carry their independent file and shell toolkits into the canonical source.

A single MCP tool with one command argument is a promising entrance. The external JSON-RPC envelope carries the command into the persistent PSC interaction context; it does not define PSC's object model. Results are presented compactly for the agent while actual referents and context remain resident. The console, MCP connection and eventual emitted shell should exercise the same semantics.

The intent is to minimize the agent-facing tool inventory and provide the useful equivalents of ordinary agent file inspection, search, modification, execution and navigation through PSC. The single-tool schema, command grammar and process lifetime remain candidates. Prove persistence across calls, context isolation where required, and the actual available tool inventory.

Codex and Gemini CLI support MCP and have mechanisms for restricting or intercepting some tools. Codex PreToolUse and Gemini CLI BeforeTool/BeforeToolSelection are relevant candidates. Exact configuration, version-specific coverage and independent patch/exec tools require verification. Do not assume Gemini AI Studio has identical controls. A shell restriction alone does not prevent independent tools, and a tool hook is not inherently a security sandbox.

If supported, expose only the PSC entrance, with the agent reading AGENTS.md as its initial exception. Otherwise establish equivalent host restrictions and admission at the actual mutation boundary. An agent may construct commands indirectly; semantic admission must not rely on keyword matching alone.

Use a conformant protocol implementation. JSON is incidental and confined to the transport boundary. System.Text.Json is a possible transitional codec where needed; do not introduce Newtonsoft.Json, regex-based JSON extraction, handwritten escaping or a second semantic representation. PSC's own eventual protocol realization is a candidate. No separate tunnel script is authorized as a permanent implementation. Stdout framing, diagnostics, protocol initialization, error handling, concurrent requests, cancellation and reconnection need actual validation.

## Deliberation: compositional reduction

The following are acquisition questions, not a fixed inventory of new types or instructions to implement all of them. Inspect what PSC already owns before proposing anything. The goal is to recognize recurring mathematical and structural capabilities beneath application boundaries, not to force every domain into a fashionable universal abstraction.

### Presentation, sequence and geometry

One Bezier evaluation primitive is the design constraint for PSC-owned curve evaluation and motion interpolation. A variety of appearances should emerge from composition and parameters rather than multiple unrelated curve helpers. Exact circles, rasterization, platform geometry calls and other operations with distinct semantics should not be misrepresented as identical to cubic Bezier approximation.

Consider common typed spans and ranges, backing storage relationships, ordered compositions, grouped editing history, geometry, bounds, insets, arrangement, colors, palettes, surfaces, text layout, input and selection. A piece table describes a logical sequence of potentially discontiguous pieces; it is not simply one contiguous buffer or tensor. Storage, views and presentation must remain independently composable.

Column sizing and alignment are not inherently console, Markdown or editor capabilities. A table should retain typed cells, rows, columns and relationships before realization. Investigate a shared arrangement primitive capable of cell-based and graphical coordinates, with unit conversion, rounding and clipping at the appropriate boundary. Do not require text wrapping, pixel layout, virtual scrolling and physical storage to be identical algorithms.

Consider shared revision and change semantics, ranges and rectangles, invalidation, comparisons and incremental presentation. A generation counter is not a universal clock or proof of synchronization. Time, mutation, publication and rendering completion are distinct. Preserve local clocks, independent producers and explicit ordering guarantees. Do not introduce one compulsory scheduler for all execution.

Semantic annotations over a range may serve lexing, syntax presentation, diagnostics and editing. Theme color is not the same semantic relationship as a prohibited member binding. Use PSC's lexer where its grammar and contract apply; a lexer alone cannot replace parsing, scope resolution or binding. An incremental lexer must account for context and state propagation beyond a changed range. Do not invent secondary scanners when the existing lexer and semantic facilities suffice.

### Numerical and execution foundations

Typed multidimensional strided storage, spans, shapes, layouts, tiles, palette lookup, conversion, interpolation, convolution, reduction, permutation, synchronization and publication are recurring candidates across graphics, audio, inference and emulation.

Tensor and tensor-view semantics are useful for multidimensional numerical data. Do not make every object, piece table, instruction or ledger a tensor. Preserve storage provenance, locality, element type, alignment, lifetime and device-access constraints. Zero-copy access is possible only where those constraints permit it.

Investigate common numerical and instruction semantics using PSC's existing emitters and lowering. Do not introduce a generic KernelOp IR without establishing what current instruction and graph representations cannot express. Scalar, SIMD, HVX and HMX realization can share mathematical intent while requiring distinct layouts, scheduling and instructions. A box blur and neural convolution share mathematics but are not necessarily interchangeable kernels.

Preserve long-lived producer-consumer relationships, local autonomy, tile-level granularity, publication and real hardware constraints. The Kokoroku generator's crouton-level operation and Hexagon scheduling are useful evidence, not a model to impose on every application. NES CPU/PPU timing, DSP execution and graphical presentation have different ordering and precision requirements. NativeAOT and Hexagon realization are not assumed interchangeable.

### Concrete evidence from inspected revisions

These are read-only findings from prior inquiry. They are evidence for investigation, not authorization to modify the donors or claims about all later revisions.

- PSC uploaded revision: SessionView and IndexColumns separately calculate widths, padding, rows and overflow. IndexColumns recovers sort names from already formatted strings. ConvertTo-MarkdownTable implements another tabular projection, and Get-SmaReport hand-aligns reports. SessionReadRange provides another source presentation path. Determine the true common primitive; do not merely rename these paths.
- Pwsh main 14c46662a941f024bf0b12480a7401104d47a057: modules/Console.psm1 contains the console's cell representation, Unicode widths, ANSI processing, transcript, editing, reflow, history, selection, comparison and shared-memory frame publication. Its ConsoleDiff converts three style integers into a comma-separated key and later splits it back into numbers. scripts/console/Start-Console.ps1 hands input to ScriptBlock.Create and stringifies results. Its original console-host design already separates the console from SMA. Acquire the useful operations without preserving the arbitrary-execution and stringification path. The existing frame ring explicitly lacks proven interthread/interprocess ordering in its interpreted reference.
- PSNES main 093d26255b6bc0b1009b20b05991efc507334863: NesBlit provides palette conversion, frame comparison with changed bounds, scale/blur/attenuation and separable box filtering. Several operations are artificially restricted by NES dimensions. NesWindow uses three pinned frame buffers, changed-region GDI presentation and screen sampling to detect corruption. Its three-frame history is not the same contract as Pwsh's three-slot concurrent publication protocol. Share mathematical and storage capabilities where justified, not an arbitrary ring abstraction.
- PowerPad main cf51b1d7373dfe41e2297a70752bb13d7377e9f7: PowerPadGraphics provides Direct2D/DirectWrite realization, geometry, brushes, clipping, gradients, text measurement and resource lifetime. FluentColor already has typed RGBA channels, but CssText converts them into CSS strings subsequently parsed by Brush. Font and gradient resource keys also use concatenated strings. PowerPadTableRow and PowerPadTableView independently parse Markdown and calculate column widths and alignment. These are concrete instances of typed knowledge being discarded or common responsibilities being reimplemented. Retain distinct parsing and native rendering requirements.
- The shared PieceTable prior in PSC already recognizes that buffer identity and coordinate units belong to the consumer. Investigate the existing general semantics before introducing media-specific variants or new storage mechanisms.

The guiding question is always what existing object can already express the requirement, what actual semantic deficiency remains, and how correcting it makes subsequent compositions more capable. Do not make a new module, layer or vocabulary merely to answer a question.

## Contextual skill delivery — candidate

As PSC grows toward 100,000 or more lines, agents should not have to load an ever-growing rule document into their working context on every interaction. The intended capability is precise, economical delivery of applicable architectural knowledge through the same persistent PSC entrance.

AGENTS.md remains the current deliberation and governing document. A future fixed-offset columnar skill representation, tentatively psc.skill, may make individual clauses independently addressable. It should derive from the governing authority rather than become a competing manually maintained rule inventory. No additional agent-facing server or separate skill subsystem is implied.

### Representation and acquisition

Consider a human-readable table with fixed-width ASCII header fields identifying a clause, its applicability, candidate triggers and structural scope, followed by its payload. The proposed skill representation and remedy.rem ledger can consume common byte-range, storage, columnar and acquisition primitives where their contracts coincide. Their respective semantics remain distinct.

Illustrative clauses (not adopted identifiers, commands, trigger rules or source coordinates):

    CLAUSE-ID | ZONE         | TRIGGER-TOKEN   | LINES    | PAYLOAD
    01.a      | *            | cat;grep;sed    | 1-2      | Use structural inspection and search. Stream utilities prohibited.
    04.b      | UI.Mica      | backdrop-filter | 45000+   | Compose typed surface and material objects. Do not serialize and parse CSS strings.
    12.c      | Core.Hexagon | Add-Type        | 78000+   | Use PSC's applicable native lowering. C# compilation prohibited.
    48.b      | *            | ConvertTo-Json  | 1-100000 | Retain typed relationships. Serialize only at a legitimate external boundary.

The sample is a presentation, not a finalized byte format. Clause identity must remain stable independently of the current line number. A zone should denote an actual structural referent or applicability relationship, not a hardcoded application taxonomy. The displayed LINES field, if retained, should be derived from the current source revision and structural index, never serve as the durable binding. Inserting thousands of lines must not invalidate a clause's semantic scope. Changes to the skill representation itself must invalidate or update its byte-offset references.

A candidate lowered implementation could acquire immutable skill revisions using memory-mapped storage (where supported), with a small index mapping clause identity to byte offset and length. A lookup then acquires only the relevant payload span. Header widths, encoding, delimiters, overflow, payload framing, mapped lifetime, concurrent replacement and revision consistency require an explicit contract. The fixed-width prefix must be validated in bytes, not inferred from PowerShell's minimum-width character formatting. Embedded trigger separators and payload characters must be unambiguous. Memory mapping is a realization option, not a requirement to use a Unix API.

An initial linear scan can build an index; indexed lookup may be constant-time with respect to the number of clauses under suitable assumptions. A proposed one-millisecond startup, constant total memory, zero allocation and fixed token counts are unverified performance aspirations, not guarantees. Resident source, indexes, caches and mapped pages have actual costs. The useful property is bounded acquisition and delivery of the relevant clauses, independent of unnecessary full-document transfer.

### Contextual delivery and intervention

Skill delivery is a capability of the existing PSC interaction and Remedy, not another agent tool. The candidate workflow is:

1. Resolve the operation's actual operands and structural context. Determine applicable global and scoped clauses.
2. Examine the proposed interaction or modification before admission. Lexical triggers can provide inexpensive candidates, but semantic binding and structural evidence establish whether a restriction actually applies. A literal, comment or legitimate external format is not necessarily a prohibited binding. Indirect invocation must not escape scrutiny.
3. If refused, retain the applicable finding and authority through Remedy's established proceedings. Return a compact diagnostic identifying the relevant clause, the actual evidence, and a legitimate corrective operation.
4. Permit direct inspection of the clause without delivering the entire rule collection. A candidate interaction is 'Inspect Skill 04.b', provided Skill and Inspect prove to be honest, necessary concepts within the existing object model.
5. Consider proactively appending the small set of applicable clauses when an agent inspects a relevant object, before an inadmissible modification is attempted. Avoid repeating unrelated or already delivered text unnecessarily; current revision and context govern applicability.

Illustrative interaction:

    R E M E D Y
    REQUEST REFUSED [04.b]
    Proposed CSS representation conflicts with the applicable typed-color contract.
    Authority: AGENTS.md:<current line>
    Next: Inspect Skill 04.b

    PSC> Inspect Skill 04.b
    CLAUSE-ID  ZONE     PAYLOAD
    04.b       UI.Mica  Compose typed surface and material objects.
                        Do not serialize and parse CSS strings.

The clause identifier complements, rather than replaces, the actual governing instruction and corrective guidance. The default response should remain useful without requiring an additional tool call for every refusal. Proactive scoped guidance is a candidate for reducing such round trips.

### Constraints and open questions

The per-clause acquisition operation may be stateless with respect to a particular request, but the PSC runspace, Remedy's knowledge, structural scope and revision-aware indexes remain resident state. Do not turn this proposal into another independent stateless server or discard retained object relationships between agent calls.

Reuse PSC's existing lexer, structural search, inspection, span and storage facilities where applicable. Common byte acquisition does not imply that PowerShell source, skill clauses and ledger events share one grammar. Do not introduce Query, Patch, KernelOp, a new registry or an independent parsing system merely because those names appeared in an example. A short code excerpt may be a useful projection of an already resolved declaration; it does not authorize arbitrary line-range reading, line-based patching or splitting the canonical source. Inspect should continue to expose complete meaningful objects when needed.

The goal is to deliver the relevant knowledge directly into the agent's existing object-oriented interaction, keeping context economical and the corrective behavior consistent across agents. The .skill format, clause schema, indexing strategy, injection policy, rule acquisition and emitted realization remain deliberative. Establish their need against PSC's existing capabilities before implementation.

## Dependency verification without a source-editing backdoor — candidate

Retain dependency-graph verification while removing text extraction, file slicing, source-tree projection and file rewriting as capabilities of the dependency verifier. Its purpose is to establish the validity of actual dependency relationships, not to provide an alternate way to disassemble or edit PSC.ps1. A dependency graph is a projection of relationships already established by the object model, not a competing source of semantic authority.

### Live relationships

The candidate verifier operates on resident typed referents and their applicable relationships, including HandleTable interests where operational references are required. DependsOn and Composes are illustrative relationship names, not declarations to introduce automatically. Examine the existing relationship and binding semantics before adding anything.

Do not expose source text, file offsets, line ranges, edit spans or filesystem mutation through this operation. The absence of source-editing authority is a semantic restriction, not simply the omission of a displayed column. A read-only graph result must not confer authority to modify its referents. Legitimate source inspection and editing remain available through their respective PSC operations.

Apply acyclicity only to relationships whose contracts require it, such as strict execution prerequisites or an explicitly acyclic composition. General object relationships, recursive type references, mutually referring objects and legitimate feedback relationships are not universally DAGs. Do not reject an otherwise valid independent object merely because it is unreachable from an arbitrarily selected root. Define required reachability, dangling references and orphan conditions relative to the actual contract, ownership or admission scope. A relationship's lifetime semantics must not be confused with its execution ordering semantics.

### Automatic verification on admission

Integrate dependency validation into the existing structural modification and admission path. Do not require an agent to invoke a separate validator after publishing a modification.

For a proposed edit, establish the affected candidate definitions and their actual dependency relationships without mutating the admitted state. Examine applicable cycles, required reachability, unresolved references and other relevant contract violations. A depth-first traversal or topological ordering is a candidate algorithm for the relevant acyclic relationship projection; reuse PSC's existing traversal capabilities where suitable.

Reject an inadmissible candidate before publication and leave the previously admitted composition intact. Remedy should identify the violated contract, involved referents and actionable evidence, and retain the disposition through its proposed proceedings mechanism. REJECTED / CYCLIC_DEPENDENCY is an illustrative ledger disposition, not an adopted event vocabulary. Admission must account for revision changes and concurrent modifications rather than validate one graph and publish another.

The proposed >Patch step in the discussion denotes the structural edit admission boundary. Patch is not an approved additional command. Use the actual editing primitives once their semantics and names are settled. Do not reintroduce text-based patching or arbitrary line-range edits.

### Read-only graph inspection

A candidate interaction is 'Graph <Symbol>', presenting the resolved object's relevant dependency relationships and, where defined, topological ordering in the shared columnar format. The result should retain typed relationship information and avoid attaching raw source or edit authority. Its presentation is a projection, not an independent graph inventory.

Determine whether Graph is a necessary operation, an object or a presentation of Inspect or Search before introducing it. Graph verification should remain available to admission irrespective of the eventual interactive vocabulary.

### Disposition

Keep the useful dependency verification and traversal semantics. Remove the source-slicing, extraction and rewriting responsibilities from the dependency verification path. Inspect actual production consumers before retiring existing implementations; preserve any genuinely distinct compiler requirements and migrate them through the appropriate PSC capabilities.

The intended separation is authoritative. Specific graph algorithms, relationship names, diagnostic codes and commands remain deliberative. This section does not authorize deleting the existing module parser, removing required compiler functionality, or implementing a new graph system without examining the actual code and obtaining direction.

## Bootstrap: competency and write authority

The first working Remedy slice is the admission boundary of the persistent PSC runspace. Remedy must greet agents with the applicable operating discipline, establish their authority and prevent unauthorized or inadmissible publication. The emitted NativeAOT console host is the target realization; PSC.Remedy.dll remains a possible intermediate or associated realization. Neither the ledger nor a ticket system is a prerequisite for proving admission.

Agent participation, proposals, examination, admission, withdrawal and reclamation have real lifecycles. Keep the operational relationships resident in the host and use the existing object model. Do not persist every live object or introduce a ticket administration system. The optional append-only fixed-offset .rem ledger retains significant evidence of conduct and disposition; it need not reconstruct the complete execution state after restart. This supersedes any earlier implication that all operational state must be reconstructed from a ledger.

Competency is a prerequisite for write authority. Investigate NIST's NICE Framework and its Task, Knowledge and Skill statements, competency areas and applicable assessment guidance as evidence for a PSC-specific qualification model. Do not claim NIST certification or invent NIST proficiency levels. Qualification must be granular, demonstrable and applicable to the work in question.

Remedy may detect a violation during ordinary interaction or through ambient examination. A confirmed violation must revoke the applicable write privilege before subsequent publication. Inspection, skill acquisition and demonstration remain available. Acquiring or repeating a clause is not evidence of competence. Restoration requires a successful demonstration against applicable criteria, such as correcting a rejected proposal under restricted conditions. Distinguish detection, finding, qualification, authorization and restoration. Prevent an agent from granting its own authority by editing policy, skills, or evaluation evidence. The exact scope of suspension, assessment method and initial qualification policy remain deliberative; the requirement for effective revocation and demonstrated restoration is settled.

The skill source should be human-readable, granular, structurally addressable and attributable to its governing evidence. The previous fixed-offset .skill proposal is a candidate representation, not a requirement to create a second database or server. Use existing relationships, bindings and lifecycle facilities; do not introduce a separate competency manager. Research should distinguish external source terminology and normative claims from PSC-specific skill statements, tasks, demonstrations and authorization criteria.

AGENTS.md is the cold-start architectural authority while the native enforcement environment is being built. Its purpose is to prevent transitional scaffolding from contradicting the target system. As individual requirements become demonstrably enforced by PSC, their redundant instructional text may be retired with the owner's authorization. Do not delete design rationale, unresolved intent, or requirements that have not been proven enforceable. Do not create a manual service-request or ticket lifecycle merely to track this transition.

## Automatic failure acquisition and admission enforcement

A critical failure is an operational constraint, not merely diagnostic output. An agent must not declare success, publish unrelated modifications or continue unrelated development while an applicable critical finding remains unresolved. The host acquires evidence automatically; the agent must not have to request the initial diagnostics or be prompted to investigate their existence.

Use PSC's existing object model, relationships, authority, lifetime and execution capabilities. A detection, exception, implicated operation, artifact, revision and finding are objects and relationships already expressible in that model. Exercise the implementation before claiming a deficiency. Do not introduce another vocabulary, diagnostic framework, event framework, registry, manager or ticket system.

### Failure acquisition

Integrate acquisition into the actual execution, verification and admission boundaries. A compiler fault, failed invariant, security detection or prohibited operation must establish the appropriate finding and retain its available typed evidence. Severity and applicability follow the governing contract; not every ordinary failure requires suspension of all development.

For Windows Defender and AMSI, use both the synchronous failure path and ambient environmental evidence acquisition:

- On a relevant PowerShell exception or diagnostic, suspend the implicated operation immediately and acquire available Defender evidence automatically. Retain typed results from Get-MpThreatDetection and Get-MpThreat where available during migration.
- Correlate evidence with the actual process, operation, artifact, source revision and execution interval. Do not arbitrarily associate the latest system-wide detection with the failed operation. If evidence is delayed, inaccessible or ambiguous, retain that uncertainty and the applicable restriction rather than manufacture a resolution.
- Subscribe to relevant Windows Defender operational events independently of the active operation. Native EvtSubscribe is a candidate for the emitted NativeAOT host. Detection event 1116 and protective-action event 1117 are initial candidates. Verify the actual channel, event schema, permissions, subscription lifetime, ordering, disposal and native interoperability. A CIM intrinsic event subscription using WITHIN is polling, not a guaranteed instantaneous push.
- Acquire and reconcile evidence arriving through multiple paths without creating duplicate findings. A detection may arrive outside the execution catch path, or before or after the corresponding exception. Handle these ordering differences using existing PSC semantics.
- Do not elevate the entire development host merely to acquire diagnostic evidence. Do not assume the necessary diagnostic access is available without elevation. Report and handle acquisition failures explicitly.

The December 4, 2026 incident is an initial acceptance case: ThreatID 2147805219, VirTool:PowerShell/MaleficAms, SeverityID 5, two detections at 21:36:02 and 21:49:53 associated with C:\bin\pwsh\pwsh.exe and the same psc-inspect temporary copy of PSC.ps1. The actual trigger is unresolved. Private reflection on ExpandableStringExpressionAst.FormatExpression is a legitimate subject of investigation, not an established cause. Preserve security guidance; do not remove security-related wording, fragment execution, disable protection or introduce exclusions to obtain a clean result. Use retained detection records and synthetic diagnostic fixtures to exercise acquisition and admission without deliberately reproducing a security detection.

### Admission and persistence

Withdraw applicable write authority independently of notification delivery, before subsequent publication. Preserve inspection, learning, reassessment and explicitly authorized corrective work. A finding must remain operationally consequential until its resolution is established by applicable evidence. An unrelated passing test, a change of subject, a new agent or a restarted host does not resolve it.

Resident participation and operational relationships need not be persisted in their entirety. Significant unresolved critical findings and dispositions must survive host termination. The proposed append-only fixed-offset columnar .rem representation may retain the necessary evidence and dispositions; use existing storage, acquisition and presentation capabilities rather than inventing another persistence system. Restoration of competency-based authority remains subject to the demonstrated qualification requirements above.

### Interaction and native realization

Present a compact, useful Remedy diagnostic identifying the actual finding, implicated objects, authority, available evidence and the legitimate corrective path. The host should acquire initial evidence without a lengthy manual forensic assignment.

The MCP entrance may communicate findings through conformant server notifications and subsequent tool responses. Notification delivery does not establish that an agent has received the finding or interrupted its current inference. Actual authorization must be enforced at the mutation boundary irrespective of presentation. Do not emit ad hoc non-protocol text into MCP stdout. Keep JSON at the transport edge and retain typed evidence internally. Do not introduce a global queue of formatted strings or a separate PowerShell background runspace merely to transport findings.

Prove automatic acquisition, correlation, applicable privilege withdrawal, refusal of unrelated modifications, permitted inspection and corrective work, recovery of unresolved critical findings after restart, and preservation of compiler conformance. Verify native emission and the relevant Windows behavior using existing PSC capabilities. These are implementation acceptance requirements; exact hook placement, event subscription realization, ledger layout and diagnostic presentation remain deliberative. Do not substitute a new specification, forensic essay or naming exercise for working code.

## Current priority

The development entrance and its governance are under active deliberation. Establish the useful agent toolkit and the means by which the architectural intent is conveyed and enforced before resuming broad parallel acquisition. The owner will decide what to implement, in which order, and which candidate vocabulary survives.

Do not take this document as a task to implement every candidate, rename the repository, recreate removed documentation, or generate a new roadmap. No claims of implementation or conformance are made by the presence of a proposal here.

## Repository hygiene

- Keep secrets, credentials, private identifiers and workstation-specific absolute paths out of tracked code, documentation and comments. Keep private data out of logs and artifacts.
- Discover paths portably or accept explicit parameters. Use portable examples and document supported defaults.
- Scan staged changes and the pull request diff for secrets and local paths. Run the repository checks before committing and publishing.
- Preserve published history. Do not rewrite it or force-push. If exposure is detected, stop publication and notify Scott. Removing a file does not remove it from history.
