# Defender admission handoff

## Status

This is a documentation-only handoff based on main at
`010036c8fb3e5ae13fe4dc05ba23926cfc12d271`. It does not implement or
validate the requested guardrails.

The unverified work is commit `5233e28c7601e3877edf78db3dcc50738ce58afa`.
It is in the history of main and in none of its files: to look at it, run
`git show 5233e28`. Its test driver was not committed. The event reader that
stood uncommitted beside it is now the `DefenderEvents` faculty. A later
reader for Code Integrity too, `SecurityEvents`, left only its page and test
(`git show b0fc55e`); its code was never pushed.

## Evidence and limits

A safe native self-host baseline was exercised on Windows with PowerShell
7.7.0 at the main revision above. The native prompt was emitted through
successive generations and the final arithmetic check returned 42. The
second through fourth generations had SHA-256
`2D20FD5FD014844348DE84A6DB8240D0BD00BF797398E6BAB204BDF816050B72`.
This establishes the baseline only. It does not establish that the WIP
preserves native emission or self-hosting.

A real antivirus block occurred during isolated testing. Additional
detections were observed in the same period. The precise attribution and
relationship between the detections remain uncertain. Stop the affected
operation and preserve the evidence. Do not rerun the blocked test,
change Defender settings or exclusions, or attempt to bypass the block.

The event reader now compiles, and its parsing has a test. Subscription behavior, error
handling, resource cleanup and emitted-host compatibility remain open.

## Remaining acceptance

- Establish automatic, typed acquisition of actual security failures and
  retain the operation, target, revision, time interval and acquisition
  provenance. Distinguish incomplete or ambiguous evidence from a match.
- Verify event ordering, identity, permission failures, unavailable
  evidence and allowed outcomes without triggering a detection.
- Demonstrate durable admission enforcement across concurrent writers,
  unrelated targets, restarts and linked worktrees. Verify narrowly
  authorized correction and restoration, and confirm that noncritical
  operations retain their intended scope.
- Verify the canonical source through the PSC API, then verify native
  emission and self-hosting against the pinned baseline. Distinguish
  synthetic evidence from actual platform evidence.
- Review the full change and applicable source and secret checks before
  integration. Record exact results and unresolved limitations.

## Publication constraint

The existing Verify workflow runs on pull requests and pushes to main.
Its Defender and prompt jobs change Defender preferences, and the Defender
job uses a deliberate test sample. Do not initiate those jobs for this
work while that constraint remains. Do not bypass required checks to
merge. A non-main branch push does not trigger the workflows currently
defined for push events. Pull request and main integration remain pending
a safe, authorized verification path.
