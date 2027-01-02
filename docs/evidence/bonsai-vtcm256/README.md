# Bonsai 256-token VTCM allocation experiment

This is a static allocation check, not an implementation or an execution test. It considers a hypothetical recurrent stage with 256 rows of int32 residual state resident in 8 MiB of VTCM and three workers processing 64 rows. It checks the proposed offsets, capacity, sequential nonoverlap, and selected HMX alignment and 4 MiB page constraints. It does not establish that the scheduler can use one ring, one tile, one sum slot and one finished block, that the stated regions cover every access, or that a three-worker program preserves recurrence, numerical behavior or performance. No device program is produced.

The declarations are copied without modification from PSC PR 173 head `299419ab836e4fae28bc7e9b4f9220a62692cea6`, file `transfer/hexagon-kernels/bonsai/RecurLine.Program.ps1`, Git blob `6fd6b35913f8c8f74c5b808b5a6621a95d3e6244`, SHA-256 `04875B1B9A158FFA7BF74D2EE9D52CCDC8BD3DB397CC9034A472CA9849109693`. `ExtractDeclarations.ps1` checks that digest before extracting `TablesCall` and `RecurCall`; these are compiled together with `LayoutCheck.ps1`. The 3-worker arrangement is hypothetical: the existing program uses four workers and has not been changed. Descriptors are not allocated by this check.

From this directory in PowerShell 7.4 or later, using PSC at the repository root and a .NET runtime compatible with the PowerShell used to compile:

```powershell
git fetch origin refs/pull/173/head:refs/remotes/origin/pr/173
git cat-file blob 6fd6b35913f8c8f74c5b808b5a6621a95d3e6244 > RecurLine.PR173.ps1
& ../../../PSC.ps1 -Mode Compile -SourcePath ./ExtractDeclarations.ps1 -Program -OutputPath ./ExtractDeclarations.dll -Deterministic
dotnet ./ExtractDeclarations.dll
& ../../../PSC.ps1 -Mode Compile -SourcePath ./PR173Layout.ps1 -Program -OutputPath ./PR173Layout.dll -Deterministic
dotnet ./PR173Layout.dll
```

The first executable is a PSC-compiled test-only source extractor, not the existing interpreted assembly builder. If `dotnet` cannot find the compiler host's matching runtime, use `dotnet exec` with that host's compatible runtime configuration and dependency manifest. Generated source and binaries are local evidence and must not be committed. Expected high-water mark: 8,155,136 bytes, leaving 233,472 bytes. The full PR-head program/faculty assembly and the out-projection and feed stages remain to be validated.

`earlier-probe/LayoutProbe.ps1` is the first form of the check, against an assembly built before PR 173's last sizes; `LayoutCheck.ps1` supersedes it. Nothing here was run on a device.
