# Windows D3D12 diagnostics

PSC owns the `D3D12Diagnostics` faculty. Build it from `PSC.ps1` using `-Mode BuildFaculty -Faculty D3D12Diagnostics -RuntimeDirectory <directory>`. The returned SHA-256 identifies the emitted `D3D12Diagnostics.dll`. The faculty contains `PscD3D12DiagnosticOptions`, `PscD3D12Device`, and typed evidence records. Native call stubs require PSC compilation before use.

## Process requirements

Use a fresh Windows x64 process before any code creates a D3D12 device. Enabling the debug layer after device creation can remove the existing device. PSC's configuration gate covers this compiled faculty instance. Other assemblies, runspaces with separately loaded faculties, and external libraries must coordinate device creation with the caller. Start a new process to change settings.

Set `DebugLayer`, `GpuValidation`, and `Dred` explicitly. GPU validation requires the debug layer. All options default to false. `PscD3D12Device.Open` accepts an adapter pointer and a feature level. A zero adapter requests the Windows default adapter and does not establish its physical identity. The returned owner holds one device reference. `DeviceAddress()` is borrowed and remains valid only while the owner is alive and undisposed. Coordinate access and disposal with the caller. Always call `Dispose()` when finished.

`Capture(maximumMessages)` returns typed evidence. The message limit is 1–4096. `StoredMessages` counts stored messages, while `RetrievableMessages` counts messages visible through the current retrieval filter. Message indices use the latter count. Counts and retrieval are not an atomic snapshot of a queue modified by another caller. Status fields distinguish unavailable data from a device that has not been removed. DRED uses the base interface, with bounded breadcrumb and allocation lists and no DRED 1.1 breadcrumb context strings. Native pointers are copied into managed evidence before the interfaces are released. Capture does not force device removal.

Each breadcrumb retains up to 64 chronological operations around the reported completion point. The DRED history ring retains the last 65,536 operations. Overwritten entries are never used to identify a last completed operation. `HistoryOverwritten`, `HistoryTruncated`, `HasCompletionValue`, and `CompletionValid` distinguish missing, invalid, and incomplete evidence. An operation's completion flag is meaningful only when `CompletionKnown` is true.

`PscD3D12DispatchIdentity.Create` accepts a command-list debug marker, logical operation index, dispatch GUID, shader SHA-256, source revision (a 40- or 64-digit hexadecimal digest), and originating PSC operation name. The caller may pass these records to `evidence.Associate(identities)` after capture. Association requires one matching command-list name, an included logical index, and a dispatch opcode. Duplicate caller mappings are rejected and ambiguous names remain unassociated. This records the caller's mapping. It does not independently verify the shader, marker, source revision, command-list reuse, or dispatch identity. The workload must set unique names and retain its mapping when recording commands. No automatic PowerML instrumentation is provided by this faculty.

## Verification

Run `./scripts/Test-D3D12Diagnostics.ps1` for the host checks. On Windows x64, run `./scripts/Test-D3D12Diagnostics.ps1 -Device` in a fresh process to exercise device creation and InfoQueue. Add `-GpuValidation` to exercise GPU validation when the Windows Graphics Tools debug layer is installed. These checks do not establish hardware identity, execute a GPU workload, or verify removed-device DRED output. The host checks run in the Windows verification job without requiring a GPU.

The COM identifiers, vtable positions and Windows x64 layouts were checked against the Windows SDK 10.0.26100.0 headers `d3d12.h` and `d3d12sdklayers.h`. See Microsoft's [debug layer guidance](https://learn.microsoft.com/en-us/windows/win32/direct3d12/using-d3d12-debug-layer-gpu-based-validation) and [DRED guidance](https://learn.microsoft.com/en-us/windows/win32/direct3d12/use-dred).

## Timestamp queries and memory budgets

`PscD3D12Timing.Open(owner)` retains the device and creates a direct queue, command list, two timestamp queries, a readback buffer and a fence on node 0. Use `OpenNode(owner, node)` to select a linked-adapter node. Record the work to measure through the borrowed `CommandListAddress()` pointer. `Submit()` ends the second timestamp, resolves the queries, closes and executes the list, and signals the fence. Poll `TryRead()` until it returns a result. Dispose the session after completion. Disposal refuses to release submitted resources while their fence is pending. Coordinate recording, submission and disposal externally.

The caller must keep any resources referenced by its recorded commands alive until the fence completes. If signaling fails after execution, the session retains its resources until device removal because completion cannot be established. Disposal refuses while that condition remains.

The result contains raw GPU start and end ticks, queue frequency, elapsed seconds, and a GPU/CPU calibration pair. The CPU value is a Windows performance-counter tick and uses the existing PSC native clock rate. Calibration is approximate and can drift while the GPU is idle. The session owns a separate direct queue, so it measures only work recorded on its list. It does not measure work submitted elsewhere or include host setup and transfer time.

`PscD3D12Timing.ReadBudget(owner, node, segment)` resolves the device's adapter by LUID and queries `IDXGIAdapter3` for the specified node and segment. Segment 0 is local and 1 is nonlocal. Budget, current usage, available reservation and current reservation are bytes for the process. Values can change between calls.

Run `./scripts/Test-D3D12Timing.ps1` for host state checks. Add `-Device` in a fresh Windows x64 process to test an empty command list, timestamp readback, calibration and both budget segments. This is a functional smoke test and does not establish dispatch performance or hardware identity.
