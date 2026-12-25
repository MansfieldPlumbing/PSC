# One table for what a program asks of its platform

One capability is one row: its honest name, and the calls that realize it on Windows, Android and Wayland, from window calls down to GPU and Hexagon kernels. A second file has the types of each call, so PSC can compile a binding straight from a row.

**On Linux, PSC compiled 193 calls from this table and the finished assemblies were read back. Two of them were also called. No Windows or Android call from here has run yet.**

## Use it

```powershell
. ./transfer/platform-bindings/Bindings.ps1
$table = [BindingTable]::Open("$PWD/transfer/platform-bindings")
$table.Find('Clipboard.Read').On['Android']                                    # the calls, each with its types
$table.Count('Windows'); $table.Unbound('Windows')                             # how far a platform is, and what lacks types
$table.Declare('Clipboard', 'Windows', @('Clipboard.Read')) > Clipboard.ps1    # a class for PSC
pwsh -NoProfile -File PSC.ps1 -Mode Compile -SourcePath Clipboard.ps1 -ClassName Clipboard -OutputPath Clipboard.dll

. ./transfer/directml-map/Map.ps1
$map = [DmlMap]::Open("$PWD/transfer/directml-map")
$table.Ways($map, 'Tensor.Softmax', 'hexagon-v73-8mb')                         # a tensor capability, and its kernels on a chip
```

## The files

| File | What it is |
|---|---|
| `PlatformBindings.psd1` | Subsystem's own table, byte for byte: 50 capabilities on three platforms. Change it there, then copy it here |
| `Compute.psd1` | 28 rows in the same shape: 6 for reaching a chip that computes (`Compute.*`) and 22 for the tensor operators of Stable Diffusion 1.5 and Demucs (`Tensor.*`) |
| `signatures.csv` | what a compiler needs to know about 236 of the calls, and where each was read |
| `Bindings.ps1` | the lookup and `Declare` |

`Compute.psd1` adds two prefixes to Subsystem's: `cdsp:` for the library through which Android apps reach the Hexagon chip, and `vulkan:`. Its tensor rows name DirectML's operator, `dml:SOFTMAX`. What that becomes on Hexagon, Adreno, SPIR-V or plain DirectX 12 depends on the shapes, so it stays in [the DirectML map](../directml-map/README.md), and `Ways` brings it over by the operator's name.

## What it covers

| Platform | Capabilities | with the types of every call | Calls | with types |
|---|---:|---:|---:|---:|
| Windows | 56 | 48 | 144 | 136 |
| Android | 56 | 55 | 94 | 93 |
| Wayland and Linux | 56 | 12 | 87 | 16 |

PowerPad has 115 `LibraryImport` lines. They are 112 different functions, and all 112 are here with the types PowerPad gives them: none is missing. Three lines repeat a function. 32 of the Windows calls are new to PowerPad: 14 in Subsystem's rows, marked `+` there, and 18 for Direct3D 12, DXGI and DirectML.

**Still without types:**

- **Windows, 8:** `IAudioClient::Initialize`, and seven Windows Runtime calls: torch, vibration, accelerometer, light sensor, toast, network state and screen capture.
- **Android, 1:** `ANativeActivity_onCreate`. The app exports it and Android calls it, so it is a function to write and not one to import.
- **Wayland and Linux, 71:** all 50 requests and events of the Wayland protocol, 9 desktop portal entries, 2 of xkbcommon, and 10 entries that name a service or a folder, such as `posix:netlink`, or a library outside libc.

## What PSC needs to compile a row

| Kind of call | What the row has to say | Where PSC stands |
|---|---|---|
| an export: `dll!Name`, `ndk:`, `posix:`, `cdsp:`, `vulkan:` | library, entry name, argument types, return type, whether it sets the last error | works today, through `LibraryImport` |
| a COM method: `dll!IName::Method` | its slot in the object's table, and the types | works today, through `UnmanagedCallConv`. The caller reads the address from the object at `Slot`, as PowerPad does |
| Java: `java:` | class, method, descriptor, static or not; three rows are constants, not calls | the types are here for all 45. `Declare` doesn't write them: a class for them has to find the class and method through the JNIEnv first |
| Wayland: `wl_surface.commit` | the request's number and the wire types of its arguments, from the protocol's XML | nothing yet. The XML could be turned into rows |
| a portal: `portal:` | D-Bus interface, method and argument signature | nothing yet |
| Windows Runtime: `winrt:` | interface id and slot, then as COM | types missing, the rest works as COM |

`signatures.csv` has a column for each fact in the first three lines. A row's `From` says where its types were read: PowerPad, Subsystem, Kokoroku, Microsoft's headers for Direct3D 12 and DirectML, MinGW-w64, the NDK, Khronos, glibc, or Android's public API list. Only names, types and numbers were taken, and no code. The libc rows are for 64-bit Linux.

## Open

This folder keeps a copy of Subsystem's table, and `Test-Bindings.ps1 -Subsystem` says when the two differ. One table with one home would be better. Which repository that is has not been decided.

## Check it

```powershell
pwsh -NoProfile -File transfer/platform-bindings/Test-Bindings.ps1 -PowerPad ../Powerpad/PowerPad.ps1 -Subsystem ../Subsystem
```

It checks the table, compares it with PowerPad's imports, compiles every capability that is fully typed for each platform, reads library, entry name, types and last-error flag back from the finished assembly, and on Linux calls `eventfd` and `write` through it. It takes about half a minute. Without `-PowerPad` and `-Subsystem` it leaves those two comparisons out and says so.

Last run on 2026-12-24, Linux x64, PowerShell 7.7.0: 9 passed. PowerPad `cf51b1d`, Subsystem table blob `f146057`.
