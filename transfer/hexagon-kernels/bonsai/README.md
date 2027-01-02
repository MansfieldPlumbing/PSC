# Bonsai 2.5 27B's layers, each half in one call

Typed programs for a phone's Hexagon V73: one call of a library does a whole half of a layer, with six threads and the matrix unit. PSC compiles the sources, and nothing here runs as a script.

- **[AttentionCall.Program.ps1](AttentionCall.Program.ps1)**: any of the 16 full attention layers, 64 rows, with the keys and values that were kept (`AttentionCall`, `AttentionCallProgram`).
- **[AttentionLine.Program.ps1](AttentionLine.Program.ps1)**: the attention half of the same 16 layers as one line of work, 128 rows (`AttentionLine`, `AttentionLineProgram`).
- **[FeedLine.Program.ps1](FeedLine.Program.ps1)**: the feed-forward half of any of the 64 layers as one line of work, 64 or 128 rows, with 32 or 64 outputs a pass (`LineCall`, `FeedLineProgram`; sizes in [FeedCall.ps1](FeedCall.ps1)). `Transform()` before `Build()` also gives the unit the transform between gate times up and down ([Turns.ps1](../Turns.ps1)); in QEMU only so far.
- **[EndCall.Program.ps1](EndCall.Program.ps1)**: what comes behind the last layer, for one to four rows: the final norm, the table of 248,320 words, a penalty on words written before, and the 20 likeliest (`EndCall`, `EndCallProgram`). Its files and its check are [Ends.Fixtures.ps1](Ends.Fixtures.ps1)'s. Not run on a phone yet.
- **[Bonsai.Host.ps1](Bonsai.Host.ps1)**: the run of the whole model in the app's .NET, from tokens to the next word, with [Arena.ps1](Arena.ps1), which shares memory with child processes, and [Arena.Program.ps1](Arena.Program.ps1), the arm64 program they run. It compiles against `LayersFile` from `Layers.Record.ps1`. [Arena.Stand.ps1](Arena.Stand.ps1) stands in for FastRPC on a computer. PowerML's `experiments/bonsai-host` builds and tests it. No phone has run it yet.
- **[FeedSlices.Program.ps1](FeedSlices.Program.ps1)**: the same half for 256 rows. x stays in main memory as 80 strips of 64 columns, and only eight of them are in fast memory at a time (`FeedSlices`, `FeedSlicesProgram`).
- **[RecurLine.Program.ps1](RecurLine.Program.ps1)**: the 48 recurrent layers up to out_proj: the matrices before the recurrence, and the recurrence itself (`TablesCall`, `RecurCall`, `RecurLineProgram`).
- **[OutLine.Program.ps1](OutLine.Program.ps1)**: out_proj behind it (`OutCall`, `OutLineProgram`).
- **[RecurrentLayer.Program.ps1](RecurrentLayer.Program.ps1)**: those two in one call, or a whole recurrent layer with the feed-forward half behind them, 64 or 128 rows (`RecurrentLayer`, `RecurrentLayerProgram`, on [JoinedProgram.ps1](../JoinedProgram.ps1)). What one part leaves for the next stays in fast memory: the heads' numbers as half floats, and `x1`.
- **[AttentionLayer.Program.ps1](AttentionLayer.Program.ps1)**: a whole full-attention layer in one call, 128 rows, those two lines one behind the other (`AttentionLayer`, `AttentionLayerProgram`, on [JoinedProgram.ps1](../JoinedProgram.ps1)). `x1` stays in fast memory between them, so there is no copy and no cache to clean. Right in QEMU for layer 3, 0.16 to 0.18 % off exact; exact on the phone on January 2, 5.734 ms with no earlier positions and 8.048 with 1,024.
- **[Layers.Program.ps1](Layers.Program.ps1)**: several whole layers of both kinds back to back in one call, 128 rows, a layer being an entry in a table (`LayersCall`, `LayersProgram`), right on the phone for layers 0 to 3, 22.28 ms; `Strips` is the same for 256 rows, so far for full-attention layers and in QEMU only; [Layers.Fixtures.ps1](Layers.Fixtures.ps1) has its files and its check in QEMU. Both are compiled with `-Source`, behind the recurrent layer's files, as PowerML's experiments/bonsai-layers does.
- **[FeedClock.Program.ps1](FeedClock.Program.ps1)**: a measurement, not a part of the model: the line's threads and data, with one, two and four hands timing each vector kernel, and plain stores, loads and sums, in place of the line (`FeedClockProgram`). It runs to its end in QEMU, which says nothing about time; it has not run on a phone.
- **[New-ProgramAssembly.ps1](New-ProgramAssembly.ps1)**: compiles them and what they stand on, once for each state of the sources and of PSC.ps1.

- **[Records.ps1](Records.ps1)** and **[Fixtures.ps1](Fixtures.ps1)**: a layer's weights and tables in the order in which its program reads them, a call's files, and the same call in QEMU against the committed digests and against exact arithmetic (`BonsaiRecord`, `BonsaiFixture`, `BonsaiCheck`).
- **[RecurrentRecords.ps1](RecurrentRecords.ps1)** and **[RecurrentFixtures.ps1](RecurrentFixtures.ps1)**: the same for the recurrent layers (`RecurrentRecord`, `RecurrentFixture`, `RecurrentCheck`).
- **[New-FixtureAssembly.ps1](New-FixtureAssembly.ps1)**: compiles those, together with the programs.

The recurrent layers' files aren't in the two assemblies by themselves: give them as `-Source`, in the order above.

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

## The recurrent layers

**On the phone, January 2, 2027**, layer 0, one OnePlus 11: `recurone` DF292176 in 1.850 ms for 64 rows and `recurtwo` 29FD9CCD in 3.005 ms for 128, heads 0.24 % and tables 0.32 % off exact; out_proj exact against the simulator's digests in 0.609 and 1.007 ms. Those libraries had been built from scripts and repaired by hand. The compiled sources here give `recurone` and `recurtwo` byte for byte, with `$groups` 31 in `ProgramLibrary.Make`. out_proj comes out with other bytes, since the order of its transform's columns in `ShortKernels` has changed; in the simulator it gives the same digests.

**In the simulator, January 2, 2027**, compiled, layer 0: the 18 digests committed for the tables at 64 rows, and the 8 for out_proj at 64 and at 128. Relative RMS against exact arithmetic over all rows:

| One call | Rows | Heads | Tables | x1 | x2 |
|---|---|---|---|---|---|
| the attention half | 64 | 0.243 % | 0.319 % | 0.487 % | |
| the next 64 rows, on what that call left | 64 | 0.246 % | 0.318 % | 0.461 % | |
| the attention half | 128 | 0.245 % | 0.318 % | 0.474 % | |
| the whole layer | 64 | 0.243 % | 0.319 % | 0.487 % | 0.392 % |
| the whole layer | 128 | 0.245 % | 0.318 % | 0.474 % | 0.384 % |

**For several layers in one call** (`RecurrentLayerProgram`, set before `Build`): with `Held`, x stands in fast memory at `XFrom` already and the stage copies it out, because out_proj needs it again; with `InPlace`, the kept rows and the 48 tables are read and written at one place behind what was given. `Turned` gives the feed-forward half's transform to the matrix unit. In the simulator, layer 0, 128 rows, all three together: x2 0.385 % off exact, tables 0.454 %; and the next 64 rows, on the state that the call before left in place: x1 0.456 %. The last was wrong on the phone in the feed-forward line alone, and no faster, so it stays off; the other two have not run there yet.

**A prompt's last block** may be shorter: x's seventh word says how many of its rows count, 3 or more, and the rows behind them change nothing that the next block reads. 128 rows as 61 and 67, or as 3 and 125, each filled up with other rows, leave the same tables as 128 in one block, 0.45 % off exact, and the same heads, 0.27 %, in the simulator.

**More layers than the first** in the simulator, the whole layer on 128 rows of the reference, what x2 has more than x: layer 1 0.64 %, 2 0.98, 4 1.05, 10 1.19, 22 1.37, 30 1.46, 41 1.47, 50 1.26, 62 1.16 %. Codes of 8 bits alone cost 1.0 to 1.4 % in each half there.

**In one call, the cache matters, so nothing goes through it.** A copy reads past the cache what the hands have just written to ordinary memory. The first joined half on the phone, January 2, wrote half the heads' rows back and not the others: x1 was 4.1 to 4.5 % off and differed from call to call. With all rows written back it was right, 11 calls each, layer 0, 128 rows: the half 0.474 % off in 4.278 ms, the whole layer 0.382 % off in 8.441 ms. Now the heads' numbers and x1 stay in fast memory and there is nothing to write back; the whole layer then takes 7.071 ms on the phone, 0.382 % off, and 6.741 ms when a thread that waits looks every 255 cycles and not every 8 (`Pause`). What the processor reads number by number, a head's record, its small matrix and its factors, stands in ordinary memory, where it has a cache: the recurrence alone went from 3.007 to 2.052 ms on the phone with that.
