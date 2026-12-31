# Windows security event evidence

The `SecurityEvents` faculty reads the local Windows Defender and Code Integrity Operational logs. Build it with `./PSC.ps1 -Mode BuildFaculty -Faculty SecurityEvents -RuntimeDirectory <directory>`. Load the emitted `SecurityEvents.dll` through the existing faculty loading mechanism. The exported types are `PscSecurityEvent`, `PscSecuritySource`, and `PscSecurityEventSubscription`.

## Reading events

`PscSecurityEventSubscription.Open(source, includeExisting)` creates a local read-only subscription. Source is `Defender` or `CodeIntegrity`. With `includeExisting` set, the subscription starts at the oldest matching record. Without it, the subscription receives future records. `Read()` returns one typed record or null when the available records have been drained. Drain reads through null before waiting. `Wait(milliseconds)` waits at most 5,000 milliseconds for a signal and returns immediately after a successful read until a read reports an empty queue. Close the subscription in a finally block. Reads and close are serialized, and closing twice is safe. A failed event close retains the handle for the next Read, Wait or Close. A failed subscription or signal close retains that handle for a retry, and the signal remains owned until the subscription closes.

The overload with a third boolean explicitly permits sensitive fields. The default projection omits computer names, paths, process names, threat names, and free-form descriptions. Recognized English action names are admitted verbatim from the event. Unknown or localized action names require the sensitive projection. Event identifiers and numeric status fields remain visible. Treat all evidence as potentially sensitive.

Subscriptions use fixed local channels and event IDs. Access can fail when a channel is unavailable, disabled, or restricted. PSC does not change protection settings, enable logging, elevate privileges, or access remote logs. A missing record does not establish that an action did not occur.

## Interpretation and correlation

Defender 1116 records detection, 1117 records an action, 1118 records an action failure, and 1119 records a critical action failure. An action can be Allow. An action ID alone does not establish successful remediation. Preserve the reported status and error codes alongside the action ID and name.

Code Integrity 3076 is an audit event, 3077 is an enforced block, 3089 carries signature information, and 3099 records a policy load. A signature record can be associated with a 3076 or 3077 record through the same ActivityID. The event versions and numeric fields are retained. Missing numeric fields are -1 and undecodable fields are -2. The event's status fields retain their 32-bit bit patterns.

`PscSecurityEvent.Correlates(left, right)` requires matching source and machine tokens. For Defender it requires a nonempty matching Detection ID and a detection/action pair. For Code Integrity it requires a nonempty matching ActivityID and a decision/signature pair. Threat ID and timestamps alone never establish a relationship. Machine tokens use a random key for the loaded faculty and cannot be compared across independent loads or processes. Correlation links records, not a specific PSC operation or causal attribution.

`PscSecurityEvent.FromXml(xml)` parses a supplied event with the same default projection. The overload with a boolean allows the sensitive projection. XML size and nesting are bounded and DTDs and nested data fields are prohibited. Field names are matched without case and duplicates are rejected. Supplied XML is not authenticated. Unsupported providers and IDs are rejected.

See Microsoft's [Defender event reference](https://learn.microsoft.com/en-us/defender-endpoint/troubleshoot-microsoft-defender-antivirus) and [App Control event reference](https://learn.microsoft.com/en-us/windows/security/application-security/application-control/app-control-for-business/operations/event-id-explanations).

## Verification and reuse

Run `./scripts/Test-SecurityEvents.ps1` for compiled host-only synthetic XML, projection, correlation, status and lifetime checks. On Windows x64, `-Live` also opens read-only subscriptions and samples up to five existing records per channel. Live access depends on host policy and available records. The test does not generate detections or change security settings.

PSC owns the event reader. It extends the preserved Defender subscription experiment with fixed source selection, bounded decoding, explicit ownership, redaction and correlation. The donor is the uncommitted `PscDefenderEvent` and `PscDefenderSubscription` in the Defender events worktree based on `010036c`. Its worktree remains untouched. A targeted PowerShell source search for Windows event APIs and provider names across 24 distinct worktree commits found no tracked matches. The main revisions were PSC `5ea5576`, PowerML `15c0c09`, Subsystem `41596a8`, and Subsystem-Research `c0c38e2`. That search does not establish absence of every equivalent mechanism.
