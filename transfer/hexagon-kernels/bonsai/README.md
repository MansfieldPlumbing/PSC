# Bonsai 2.5 27B's layers, each half in one call

Typed programs for a phone's Hexagon V73: one call of a library does a whole half of a layer, with six threads and the matrix unit. PSC compiles the sources, and nothing here runs as a script.

- **[AttentionCall.Program.ps1](AttentionCall.Program.ps1)**: any of the 16 full attention layers, 64 rows, with the keys and values that were kept (`AttentionCall`, `AttentionCallProgram`).
- **[AttentionLine.Program.ps1](AttentionLine.Program.ps1)**: the attention half of the same 16 layers as one line of work, 128 rows (`AttentionLine`, `AttentionLineProgram`).
- **[FeedLine.Program.ps1](FeedLine.Program.ps1)**: the feed-forward half of any of the 64 layers as one line of work, 64 or 128 rows, with 32 or 64 outputs a pass (`LineCall`, `FeedLineProgram`; sizes in [FeedCall.ps1](FeedCall.ps1)). `Transform()` before `Build()` also gives the unit the transform between gate times up and down ([Turns.ps1](../Turns.ps1)); in QEMU only so far.
- **[EndCall.Program.ps1](EndCall.Program.ps1)**: what comes behind the last layer, for one to four rows: the final norm, the table of 248,320 words, a penalty on words written before, and the 20 likeliest (`EndCall`, `EndCallProgram`). Its files and its check are [Ends.Fixtures.ps1](Ends.Fixtures.ps1)'s. Not run on a phone yet.
- **[FeedSlices.Program.ps1](FeedSlices.Program.ps1)**: the same half for 256 rows. x stays in main memory as 80 strips of 64 columns, and only eight of them are in fast memory at a time (`FeedSlices`, `FeedSlicesProgram`).
- **[AttentionLayer.Program.ps1](AttentionLayer.Program.ps1)**: a whole full-attention layer in one call, 128 rows, those two lines one behind the other (`AttentionLayer`, `AttentionLayerProgram`, on [JoinedProgram.ps1](../JoinedProgram.ps1)). `x1` stays in fast memory between them, so there is no copy and no cache to clean. Right in QEMU for layer 3, 0.16 to 0.18 % off exact; not run on a phone.
- **[FeedClock.Program.ps1](FeedClock.Program.ps1)**: a measurement, not a part of the model: the line's threads and data, with one, two and four hands timing each vector kernel, and plain stores, loads and sums, in place of the line (`FeedClockProgram`). It runs to its end in QEMU, which says nothing about time; it has not run on a phone.
- **[New-ProgramAssembly.ps1](New-ProgramAssembly.ps1)**: compiles them and what they stand on, once for each state of the sources and of PSC.ps1.

- **[Records.ps1](Records.ps1)** and **[Fixtures.ps1](Fixtures.ps1)**: a layer's weights and tables in the order in which its program reads them, a call's files, and the same call in QEMU against the committed digests and against exact arithmetic (`BonsaiRecord`, `BonsaiFixture`, `BonsaiCheck`).
- **[New-FixtureAssembly.ps1](New-FixtureAssembly.ps1)**: compiles those, together with the programs.

What they stand on is one folder up, and is there for other models too: [StepProgram.ps1](../StepProgram.ps1), [LineProgram.ps1](../LineProgram.ps1), [JoinedProgram.ps1](../JoinedProgram.ps1), [ProgramLibrary.ps1](../ProgramLibrary.ps1), and [ProgramRunner.ps1](../ProgramRunner.ps1), which runs such a program in QEMU.

```powershell
$null = ./transfer/hexagon-kernels/bonsai/New-ProgramAssembly.ps1 -Psc ./PSC.ps1 -OutputDirectory ../build
$program = [FeedLineProgram]::new(2, 4, 8, 4, 8388608, $false, $false, $false, $false, $true); $program.Build()
$library = [ProgramLibrary]::Make($program, 'deeplinetwo', 2 * [LineCall]::XBytes + 128, 8192 + [LineCall]::Record(), [LineCall]::Output(2), 8388608, 0xF1)
```

**On the phone, January 2, 2027.** One OnePlus 11 (SM8550), layer 3, every answer exact against the simulator's digests. A bite is 32 output rows by 5,120 inputs for all tokens of the block; the half has 1,632 of them. Times include DMA and the vector threads' work.

| Library | Tokens | Outputs a pass | One call | One bite |
|---|---|---|---|---|
| `lineone` B54E420E | 64 | 32 | 2.562 ms | 1.57 µs |
| `deeplineone` EEA24684 | 64 | 64 | 2.661 ms | 1.63 µs |
| `linetwo` 711C852D | 128 | 32 | 3.928 ms | 2.41 µs |
| `deeplinetwo` 6D87E98F | 128 | 64 | 3.604 ms | 2.21 µs |

Those libraries had been built from scripts and repaired by hand. PSC.ps1 F3088FA0 and the compiled sources here give the same four files, byte for byte, in 0.3 s each.

**Not run on a phone:** the attention half as a line; compiled, it gives 64CF90BA, the repaired file again. Nor the attention program as today's PSC.ps1 packs it. Its packing from January 1 is exact there on layer 3 (5.9 ms), and the compiled source gives that file too when PSC.ps1 A41FF567 packs it. Other layers have only run in the simulator. The committed digests, and the short scripts that make fixtures and run the checks, are in PowerML, `experiments/bonsai-attention` and `experiments/bonsai-feed`.

**256 rows,** the same day and phone: `slicesfour` 3186417F, exact in 11 of 11 calls, 5.919 ms with 6 tiles kept ahead, 3.63 µs a bite. That is 1.81 µs for 128 tokens, 18 % less a token than `deeplinetwo`. The matrix unit works 4.1 of the 5.9 ms, and the vector threads set the pace. In the simulator it is 0.07 to 0.11 % off exact for layers 0 and 3, as the lines for 64 and 128 rows are, and 0.27 to 0.35 % for layers 42 and 63, with copies that come at once or late.

**In the simulator, January 2, 2027**, compiled: ten fixtures are the scripts' byte for byte, and every digest committed for layers 3 and 63 of the feed-forward line, and for layer 3 of the attention programs in eight calls, comes out again. The attention line is 0.10 to 0.15 % off exact with 0 to 1,920 positions before.
