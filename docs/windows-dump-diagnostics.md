# Windows minidump diagnostics

PSC owns the `DumpDiagnostics` faculty and reuses the `HandleTable` process resource. Build it with `./PSC.ps1 -Mode BuildFaculty -Faculty DumpDiagnostics -RuntimeDirectory <directory>`. Build `HandleTable` into the same directory and load that assembly before `DumpDiagnostics.dll`. The latter references the former by assembly identity.

## Capture and ownership

`PscDumpDiagnostics.CaptureOwned(table, handle, path, limit)` accepts a live `HandleProcess` handle created through PSC's existing process owner. It pins the resource while DbgHelp captures the root process. It does not accept a PID or acquire another process. The caller supplies an absolute path on a local fixed drive and a limit from 64 KiB through 64 MiB.

The native callback enforces the limit while collecting a normal minidump in memory. PSC creates the output with `CREATE_NEW`, no sharing, and a protected DACL for the owner and SYSTEM. A partial output is deleted on failure when the operating system permits it. The returned evidence includes the process ID, output path, byte count and SHA-256. The caller owns retention and deletion of the completed dump. Dumps can contain sensitive process data.

The faculty serializes its own DbgHelp calls. DbgHelp is process-global and is not thread-safe. Applications using DbgHelp independently must coordinate those calls with capture. Windows x64 is required. Capture may fail under process access restrictions or host policy. No privileges are elevated and no system settings are changed. Full-memory dumps and arbitrary process capture are outside this API.

`CaptureOwned` takes a live snapshot and supplies no exception context. `CaptureCrashOwned(table, handle, path, limit, timeout)` explicitly attaches a debugger to the owned root and waits for an unhandled second-chance exception. It captures the exception record and x64 thread context in the dump, returns the thread ID, exception code and address, instruction pointer and stack pointer, and terminates the owned target while it is stopped at that exception. The target is also terminated if exception capture fails. The debugger does not attach to child processes.

Attach, event processing and detach run on one dedicated OS thread. The attach handshake has a 10-second wait bound. The caller's 100–60,000 millisecond timeout applies after the initial breakpoint, with a separate 16,384-event bound. On a wait timeout the debugger detaches from the live target. The first first-chance breakpoint during the attach handshake is treated as the debugger's initial breakpoint. An application that independently raises a breakpoint during this handshake can interfere with that assumption. DbgHelp receives a cooperative cancellation request after 60 seconds of dump writing. Native calls can outlast both that request and the event wait timeout. PSC retains the process lease and waits for the debugger thread to finish before releasing its resources. A detach failure is reported and the caller still owns the process job for cleanup.

The exception path requires a native x64 target and an x64 host. See Microsoft's [debugging events](https://learn.microsoft.com/en-us/windows/win32/debug/debugging-events) and [exception information](https://learn.microsoft.com/en-us/windows/win32/api/minidumpapiset/ns-minidumpapiset-minidump_exception_information) documentation.

## Local code locations

The PSC COFF linker receipt retains the output image SHA-256 and named code ranges. `ResolveCode(imagePath, rva)` verifies the image identity before resolving an RVA. A function with a matching x64 unwind entry uses its actual half-open range. A typed leaf without an unwind entry resolves only its exact entry address. Unknown addresses return no location.

This is local linker evidence for PSC-generated PE images. It does not load PDBs, fetch symbols, unwind a dump, identify an image's runtime load address, or resolve arbitrary external modules. A caller must establish the module identity and convert a virtual address to an RVA before resolving it.

## Verification

Run `./scripts/Test-DumpDiagnostics.ps1` for compiled callback bounds, lifetime, linked code ranges and image identity checks. On Windows x64, add `-Capture` to launch finite PSC-generated children under the existing job owner. The test verifies a normal dump, its protected DACL, refusal to overwrite it, timeout detachment, and a second-chance exception stream with matching registers. The test shuts down the owned job and removes its temporary files. The hosted test runs the host-only checks without capturing a process.

The native callback layout follows the Windows SDK `minidumpapiset.h` x64 declarations with four-byte packing. The dump is a diagnostic artifact and should be handled according to the process's data sensitivity. See Microsoft's [callback type documentation](https://learn.microsoft.com/en-us/windows/win32/api/minidumpapiset/ne-minidumpapiset-minidump_callback_type) for the I/O callback contract.

## Reuse check

The implementation extends PSC's `HandleProcess`, `PscNativeEncoding` and `Write-CoffImage`. The linker already owns the resolved symbols and sorted `.pdata` table. The dump faculty uses the existing process lease and cleanup path.

A targeted search for `MiniDumpWriteDump`, `SymFromAddr`, `SymInitialize`, `StackWalk64`, `MiniDumpCallback` and `MiniDumpNormal` in tracked PowerShell source found no matches in the inspected worktree commits. The main revisions were PSC `5ea5576`, PowerML `15c0c09`, Subsystem `41596a8` and Subsystem-Research `c0c38e2`. The PSC ETW base was `aa7b71a`. This search covers those names and files, not every possible implementation.
