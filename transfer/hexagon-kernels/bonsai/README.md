# Bonsai 2.5 27B's layers, each half in one call

Typed programs for a phone's Hexagon V73: one call of a library does a whole half of a layer, with six threads and the matrix unit. PSC compiles the sources, and nothing here runs as a script.

- **[AttentionCall.Program.ps1](AttentionCall.Program.ps1)**: any of the 16 full attention layers, 64 rows, with the keys and values that were kept (`AttentionCall`, `AttentionCallProgram`).
- **[AttentionLine.Program.ps1](AttentionLine.Program.ps1)**: the attention half of the same 16 layers as one line of work, 128 rows (`AttentionLine`, `AttentionLineProgram`).
- **[FeedLine.Program.ps1](FeedLine.Program.ps1)**: the feed-forward half of any of the 64 layers as one line of work, 64 or 128 rows, with 32 or 64 outputs a pass (`LineCall`, `FeedLineProgram`; sizes in [FeedCall.ps1](FeedCall.ps1)).
- **[New-ProgramAssembly.ps1](New-ProgramAssembly.ps1)**: compiles them and what they stand on, once for each state of the sources and of PSC.ps1.

What they stand on is one folder up, and is there for other models too: [StepProgram.ps1](../StepProgram.ps1), [LineProgram.ps1](../LineProgram.ps1) and [ProgramLibrary.ps1](../ProgramLibrary.ps1).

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

**Not run on a phone:** the attention half as a line; compiled, it gives 64CF90BA, the repaired file again. Nor the attention program as today's PSC.ps1 packs it. Its packing from January 1 is exact there on layer 3 (5.9 ms), and the compiled source gives that file too when PSC.ps1 A41FF567 packs it. Other layers have only run in the simulator. How the fixtures are made and what they compare with is in PowerML, `experiments/bonsai-attention` and `experiments/bonsai-feed`.
