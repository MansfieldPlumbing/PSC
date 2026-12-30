# Windows D3D12 diagnostics

PSC owns the `D3D12Diagnostics` faculty. Build it from `PSC.ps1` using `-Mode BuildFaculty -Faculty D3D12Diagnostics -RuntimeDirectory <directory>`. The returned SHA-256 identifies the emitted `D3D12Diagnostics.dll`. The faculty contains `PscD3D12DiagnosticOptions`, `PscD3D12Device`, and typed evidence records. Native call stubs require PSC compilation before use.

## Process requirements

Use a fresh Windows x64 process before any code creates a D3D12 device. Enabling the debug layer after device creation can remove the existing device. PSC's configuration gate covers this compiled faculty instance. Other assemblies, runspaces with separately loaded faculties, and external libraries must coordinate device creation with the caller. Start a new process to change settings.

Set `DebugLayer`, `GpuValidation`, and `Dred` explicitly. GPU validation requires the debug layer. All options default to false. `PscD3D12Device.Open` accepts an adapter pointer and a feature level. A zero adapter requests the Windows default adapter and does not establish its physical identity. The returned owner holds one device reference. `DeviceAddress()` is borrowed and remains valid only while the owner is alive and undisposed. Coordinate access and disposal with the caller. Always call `Dispose()` when finished.

`Capture(maximumMessages)` returns typed evidence. The message limit is 1–4096. Status fields distinguish unavailable data from a device that has not been removed. DRED uses the base interface, with bounded breadcrumb and allocation lists and no DRED 1.1 breadcrumb context strings. Native pointers are copied into managed evidence before the interfaces are released. Capture does not force device removal.

## Verification

Run `./scripts/Test-D3D12Diagnostics.ps1` for the host checks. On Windows x64, run `./scripts/Test-D3D12Diagnostics.ps1 -Device` in a fresh process to exercise device creation and InfoQueue. Add `-GpuValidation` to exercise GPU validation when the Windows Graphics Tools debug layer is installed. These checks do not establish hardware identity, execute a GPU workload, or verify removed-device DRED output. The host checks run in the Windows verification job without requiring a GPU.

The COM identifiers, vtable positions and Windows x64 layouts were checked against the Windows SDK 10.0.26100.0 headers `d3d12.h` and `d3d12sdklayers.h`. See Microsoft's [debug layer guidance](https://learn.microsoft.com/en-us/windows/win32/direct3d12/using-d3d12-debug-layer-gpu-based-validation) and [DRED guidance](https://learn.microsoft.com/en-us/windows/win32/direct3d12/use-dred).
