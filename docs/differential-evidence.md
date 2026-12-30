# Differential evidence

The PSC API exposes `FirstDifference(expected, actual, path)`, `Probe(lowered, reference, arguments)` and `Replay(reproducer)`. Use the API returned by `./PSC.ps1 -Mode Api`.

`FirstDifference` reports the first mismatch in array order, with its path, kind, and exact expected and actual representations. Floating-point values are represented by their bits, including signed zero and NaN payloads. Decimal bits and UTF-16 string code units are preserved. Array types and lengths are checked before elements.

`Probe` invokes two closed static methods with the same parameter types on independent copies of the inputs. It records the existing `PscRelation`, the first difference in exceptions or results, and then the first difference in post-call arguments. The two mutation fields also show whether each method changed its own arguments, even when both changed them identically. The existing `Compare` behavior is unchanged. Elapsed milliseconds are observations and can vary between runs.

`Relation` describes the returned values or whether each method threw. It can be `Equal` when the arguments changed differently, or `BothThrew` when exception messages differ. Inspect `Difference` and the mutation fields for the full evidence.

The reproducer retains the methods, module identities, metadata tokens, exact typed inputs and an invariant input description. `Arguments()` returns a fresh copy. `Replay` checks method and input identity before invoking again. The retained methods must remain available in the current process. The text description alone is not a portable executable reproducer.

Supported inputs and results are immutable primitive values, enums, decimals, strings, null, and zero-based one-dimensional arrays of those values. Arrays are limited to 4096 elements per array and 32 levels. Aliased and cyclic arrays, pointer values, and other objects are rejected so copying cannot silently change their meaning. Methods must not rely on shared global state or external effects. The probe runs synchronously and supplies no hard timeout or process isolation. Existing timed `Invoke` can stop waiting for a task, but does not terminate the underlying call.

Run `./scripts/Test-DifferentialEvidence.ps1` for the file-backed fixture tests. They compile both fixture methods through PSC and cover numerical bits, nested differences, exceptions, mutations, replay, equality and unsupported values. They verify the evidence mechanism, with no independent PowerShell-versus-PSC lowering parity claim.
