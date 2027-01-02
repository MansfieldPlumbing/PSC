# Windows ETW diagnostics

PSC owns the `EtwDiagnostics` faculty. Build it using `./PSC.ps1 -Mode BuildFaculty -Faculty EtwDiagnostics -RuntimeDirectory <directory>`. The returned SHA-256 identifies `EtwDiagnostics.dll`. The native imports and callback require PSC compilation.

## Session lifecycle

`PscEtwSession.Open()` registers a unique provider and starts a private in-process logger. It writes a bounded, sequential ETL file in a newly created temporary directory. Private loggers do not support real-time delivery. `Emit(kind, value, activity, related)` writes a typed numeric event with a QPC timestamp. An empty related GUID means no parent. A session accepts at most 4,096 events and limits the file to 4 MB.

`Finish()` stops the owned session, reads its finite ETL through a synchronous native callback, and returns copied typed records and loss counters. The callback retains no native record pointers. `Dispose()` stops an unfinished session, unregisters the provider, and removes the owned temporary output. A stop failure reports the unique session name and preserves the output for diagnosis. Use `try` and `finally` to dispose the owner even when emission or reading fails. Sessions are Windows x64 only and may be denied by host policy or privileges. PSC does not elevate privileges, change tracing permissions, or control existing sessions.

```powershell
$build = & ./PSC.ps1 -Mode BuildFaculty -Faculty EtwDiagnostics -RuntimeDirectory $runtimeDirectory
$assembly = [Reflection.Assembly]::LoadFrom((Join-Path $runtimeDirectory 'EtwDiagnostics.dll'))
$sessionType = $assembly.GetType('PscEtwSession', $true)
$session = $sessionType::Open()
try {
    $activity = [Guid]::NewGuid()
    $session.Emit(1, 42, $activity, [Guid]::Empty)
    $capture = $session.Finish()
    $capture.Records
} finally {
    $session.Dispose()
}
```

The provider identity is unique to each session. Timestamp values use the host QPC clock when requested by the trace and the capture reports its frequency. Consumers should check loss and rejection counts before interpreting a capture. Event payloads contain only the fixed numeric schema and activity identifiers.

## Verification

Run `./scripts/Test-EtwDiagnostics.ps1` for compiled host checks. On Windows x64, run `./scripts/Test-EtwDiagnostics.ps1 -Capture` to start and stop a private self-provider session and verify correlated records. The capture requires permission to create a private in-process logger. Tests do not enable kernel or global tracing.

The native layouts were checked against Windows SDK 10.0.26100.0 `evntrace.h`, `evntcons.h`, `evntprov.h`, and `wmistr.h`. Microsoft documents [private logger sessions](https://learn.microsoft.com/en-us/windows/win32/etw/configuring-and-starting-a-private-logger-session) and [event consumption](https://learn.microsoft.com/en-us/windows/win32/etw/consuming-events).
