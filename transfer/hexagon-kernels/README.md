# Hexagon V73 vector kernels, and how others do it

HVX kernels for models that are not speech, written for PSC's Hexagon faculty and checked against the exact answer: transforms, activations, norms, attention, the 16-bit matrix step with everything around it, and the ways from sound and spectra to the matrix unit's tiles and back. With them, recipes for attention and for a convolution too large for VTCM, and a report on what other open source projects do on Hexagon.

**What has run on a phone, as of January 1, 2027.** All on one OnePlus 11 (SM8550), as parts of whole programs. The logs are in PowerML's main.

- **Demucs v4 with six stems, and Chatterbox's vocoder**, December 25: the simulator's numbers exactly, on one thread and on six. Demucs was an earlier build, patched by hand to stay inside pages of fast memory (`docs/results/phone-page-fix-sm8550-20261225`).
- **YuE2's token writer**, made of the row kernels: every token right in 33 jobs, 54 tokens a second (`yue2/phone-test`).
- **Bonsai's ternary layers**, with `FoldPlanes`, `FoldInto`, `SiluRows`, `Pairs` and `Heads`: exact (`experiments/bonsai-feed` and `experiments/bonsai-attention`, with their times).

Not run on a phone: [OneRow.ps1](OneRow.ps1), [Ends.ps1](Ends.ps1), and whatever those programs don't use. Times there are for steps of a program, not for a kernel alone.

**The figures on this page are from the simulator.** The checks ran in QEMU's V73 user mode. It counts packets, not cycles, and has no matrix unit, no VTCM and no DMA. The matrix steps ran on a stand-in, [MatrixUnit.ps1](MatrixUnit.ps1). Packet counts say where work is wasted. They don't say how fast a kernel is.

## Which piece answers which question

| Question | Go to |
|---|---|
| How do I compute a real FFT, or its inverse, without floating point? | `[VectorKernels]::RealFft` in [Kernels.ps1](Kernels.ps1) |
| How do I do softmax on 16-bit scores? | `SoftmaxDown` if you can choose the layout, `SoftmaxRows` if you can't |
| My scores pass 64. Now what? | `SoftmaxDown` with `Doubles`: scores in larger steps |
| How do I multiply two live tensors for attention? | [Attention](#attention-with-two-live-inputs) below, then `LiveWeights`, `LiveTables` and `ShareNumbers` in [Matrix.ps1](Matrix.ps1), then techniques.md section 1 |
| How do I do GELU without floating point? | `Gelu`, with `GeluTable`; `GeluScaled` when the values are far larger or smaller than 1 |
| Snake or leaky ReLU, as in sound generators? | `Snake`, with `SnakeNumbers`; `LeakyRelu` |
| Mish? | `Mish`, with `MishTable` |
| LayerNorm of 16-bit rows? | `LayerNorm` |
| Group norm, GLU, layer scale and the residual in one pass? | `NormGlu`, with `SigmoidTable` |
| Where do a norm's gains and offsets come from? | `Moments`, then `NormNumbers`, in [Norms.ps1](Norms.ps1); `BackNumbers` undoes a norm |
| Rows into channels? | `Transpose` |
| How do I lay out an image, and scale it up or down? | [Pictures](#pictures) below, then `MapRows` in [Pictures.ps1](Pictures.ps1) |
| A group norm with real groups? | `MomentsApart`, `GroupNumbers`, then `ScaleAdd` |
| SiLU? | `GeluScaled` with `[PictureKernels]::SiluTable` |
| `y = a x + b z + c` for each channel, saturated? | `ScaleAdd` |
| A convolution doesn't fit in VTCM. What now? | [A dilated convolution in tiles](#a-dilated-convolution-in-tiles) below, then techniques.md sections 6 and 7 |
| Dilation, 3 by 3 images, any other taps? | [16 bits by 16 bits](#16-bits-by-16-bits-on-the-matrix-unit) below: the taps are data |
| Stride 4, or a transposed convolution? | `SplitPhases` or `JoinPhases` in [Layouts.ps1](Layouts.ps1), around a plain convolution. Any other stride up to 8: a convolution for each phase, then `JoinRows` |
| 16-bit results from a matrix unit that writes bytes? | `[MatrixNumbers]::Kernel`, then `JoinPlanes`, with `Fourth` where `FourthFits`; others' ways in techniques.md section 8 |
| Sound into a convolution or into an FFT, and back? | `StereoIn`, `FramesIn`, `FramesOut`, `PhasesOut`, `Pcm` |
| A spectrum as an image, and back? | `LinesIn`, `LinesOut` |
| Rows of a word table by their numbers? | `Gather` |
| x is too large for fast memory with so many rows. How do I take it in by columns? | [Strips.ps1](Strips.ps1): strips of 64 columns in main memory, each a plain copy, and `StripKernels::Row` where a whole row is needed |
| How do I write a whole network down as calls? | [A network, layer by layer](#a-network-layer-by-layer) below: `ProgramBuilder` in [Builder.ps1](Builder.ps1) |
| How do I share a model's calls between the chip's threads? | [Many calls as one program](#many-calls-as-one-program) below: `ProgramPlan` in [PSC's HexagonExecution faculty](../../PSC.ps1) |
| What stands between FastRPC's call and my job: power, fast memory, locks? | `[PhoneWrapper]::Front` and `[PhoneLibrary]::Create` in [PhoneWrapper.ps1](PhoneWrapper.ps1); compile it, don't run it |
| What runs those lists on the chip, and what if a thread hangs? | [The job that runs the lists](#the-job-that-runs-the-lists) below: `StepRunner` in [PSC's HexagonExecution faculty](../../PSC.ps1) |
| How do I run a language model, one token at a time? | [One row at a time](#one-row-at-a-time) below: `RowKernels` in [Rows.ps1](Rows.ps1) |
| How do I use GGUF's 4-bit weights? | `PanelRows`, then `NibbleRow`; `TableRow` or `HalfRow` for the table of tokens |
| Ternary weights with a step size for each 128, as in Prism's PTQ1_0? | [Ternary weights](#ternary-weights) below: `TernaryKernels` in [PSC's HexagonExecution faculty](../../PSC.ps1) |
| How do I get more vector steps into a packet? | `Weave` in [PSC's HexagonExecution faculty](../../PSC.ps1) orders straight-line steps and hands out their registers |
| A model of GPT-2's kind, with LayerNorm, offsets and heads of 64? | `PlainRowKernels` in [PlainRows.ps1](PlainRows.ps1), beside `RowKernels` |
| DMA, threads, clocks, one session from an Android app? | techniques.md sections 9, 10 and 11 |
| Which vector operations does PSC still issue alone? | [What PSC could still gain](#what-psc-could-still-gain) below |
| How do I run a kernel with no phone and no SDK? | `Invoke-Kernel` in [Test-Kernels.ps1](Test-Kernels.ps1); a matrix step with `[MatrixUnit]::Call` |

## The kernels

A kernel is a static method that returns step tables. `[HexagonStep]::FromTables` makes them typed steps. The first argument is a name for its labels, so that several can stand in one library. Sizes that change the code are parameters; the others are numbers in a record that the kernel reads at run time. Each method's comment has its registers and its record.

| Kernel | Parameters | Exactness, made-up data | Exactness, real activations | Packets |
|---|---|---:|---:|---:|
| `RealFft`, inverse | points, 128 to 16,384 | 131 dB at 4,096 points | 106.7 dB, and 93 dB or better in the finished sound | 175,802 for 32 transforms of 4,096 |
| `RealFft`, forward | points, 128 to 16,384 | 135 dB at 4,096 points | 123.8 dB | 167,634 for 32 transforms of 4,096 |
| `NormGlu` | blocks of 32 channels; tiles in the record or in r4 | 74.6 dB | 57 to 72 dB over 48 norms | 26 to 35 for 64 outputs |
| `LayerNorm` | none, sizes in the record | 69.7 dB | 63.9 dB | 34.7 a vector at 384 channels |
| `SoftmaxRows` | none, sizes in the record | 59.3 dB | 48.2 dB | 33.5 a vector at 1,344 keys |
| `SoftmaxDown` | none, sizes in the record | 70.1 dB | 66.2 dB | 11.1 a vector at 1,344 keys |
| `Gelu` | none, size in the record | 85.2 dB over all 65,536 inputs | 68.3 dB | 12.5 a vector |
| `Transpose` | none, sizes in the record | exact | exact | 6.4 a vector |
| `ScaleAdd` | tiles in the record or in r4 | 110.6 dB | not measured alone | 12.7 a vector |
| `GeluScaled` | none, sizes and scale in the record | within 3 steps of 65,536, for steps from 2^-13 to 2^-8 | not measured alone | 14.5 a vector |
| `Snake` | none, sizes and the bits of a turn in the record | 82 to 89 dB, with an `a` for each channel from 0.001 to 40 | not measured alone; see below | 16.4 a vector |
| `LeakyRelu` | none, size and slope in the record | within half a step | not measured alone | 3.2 a vector |
| `Mish` | none, sizes and scale in the record | 80 to 82 dB over all 65,536 inputs, steps from 2^-13 to 2^-9 | not measured alone | 19.0 a vector |
| `SoftmaxDown`, doubled | how many times | 68.4 dB, scores in steps twice as large | not measured alone | 0.3 a vector more |

And around the matrix unit, on made-up data. "Whole model" at the end of this page says what they did together on real ones.

| Kernel | Parameters | Exactness | Packets |
|---|---|---:|---:|
| `JoinPlanes`: a matrix step's bytes to 16 bits | with a scale for each lane, or not; the fourth product, or not | exact sum of the three windows, or of all four products | 8.0 a vector, 8.4 with scales; 0.7 more for the fourth |
| `LiveWeights`: a live tensor as weights, and its sums | none | exact, up to 32,639 | 5.8 a vector |
| `LiveTables`: the column tables of live weights | none | as the matrix step | 34 for 32 outputs |
| `ShareNumbers`: `gain / sum` of a softmax as a scale | none | 6 in 100,000 | 630 for 32 outputs |
| `Moments`: sums for a mean and a variance | blocks | exact | 6.3 a vector |
| `LinePeaks`: the largest value of each line, to choose its step from while running | none | exact | 3.7 a vector |
| `NormNumbers`: sums to gains and offsets | mean known, or not | gains 6 in 100,000, offsets 1 in 1,000,000 of the largest | 254 for 96 channels, 8 for each further block of sums |
| `Gather`: rows of a table in memory into tiles, by number | none | exact | 4.3 a vector |
| `BackNumbers`: the way back from a norm | none | 4 in 100,000 | 57 |
| `SplitPhases`, `JoinPhases`: every fourth row, and back | none | exact | 3.4 a vector |
| `JoinRows`: the phases of a transposed convolution to rows | phases, 2 to 8 | exact | 2.4 to 3.4 a vector |
| `CopyRow`: one even row over another, for a mirrored edge | none | exact | 12 a vector |
| `StereoIn`: sound to a convolution of kernel 8, stride 4 | none | exact | 40.9 for 64 samples |
| `PhasesOut`: a transposed one's result to sound | signals | exact | 5.9 to 7.9 a vector |
| `FramesIn`: 32 windowed frames for `RealFft` | points, hop | exact | 13.1 for 64 samples |
| `FramesOut`: window, overlap and add | points, hop | within 2 steps | 14.3 for 64 samples |
| `LinesIn`, `LinesOut`: spectrum lines to tiles, and back | a gain for each group of lines; signals, the first of them, and many lines in one call | within half a step | 10.6 and 6.0 a vector |
| `Pcm`: two branches added, to 16-bit stereo | none | within half a step | 16.3 for 64 numbers |
| `Fill`, `Zeros`, `BlankLines`, `BlankOdd`, `MoveHalves` | none | exact | 2 to 10 a vector |
| `StripKernels::Row`: a row of x out of strips of 64 columns, [Strips.ps1](Strips.ps1) | bytes from one strip to the next | exact | 1.3 a vector |
| `MapRows`: rows from anywhere to anywhere | none, a table in the record | exact | 8.6 a vector with 2 blocks, fewer with more |
| `SetRows`: some rows set to given numbers | none, a table in the record | exact | 9.9 a vector |
| `MomentsApart`: `Moments` of tiles that lie apart | none, sizes in the record | exact | 5.8 a vector |
| `GroupNumbers`: sums to gains and offsets, by groups of any size | none, sizes in the record | 68.9 dB after `ScaleAdd` | 56 a channel |
| `Product`: two tensors multiplied, a shift for each channel | none | exact | 11.9 a vector |
| `GeluScaled` with the table of SiLU | none, sizes and scale in the record | 71.9 and 81.6 dB, up to 4 and up to 8 | 14.8 a vector |

- **Exactness** is signal against error, from the same rounded input in double precision. "Real activations" are those of a public music separation model, Demucs v4, on a song.
- A vector is 128 bytes, 64 numbers of 16 bits. Short rows cost more for each vector, because each row has work of its own: with 96 channels `LayerNorm` takes 65.4.
- The FFT was run at every size from 128 to 16,384 points, both ways: 125 to 150 dB. The test runs three of them.
- LLVM 18's V73 assembler accepts every packet, 4,835 in 55 built forms of these kernels. That is with #91; the packer before it put a `vsplat` beside a multiply that needs both pipes, in `FramesOut`, and QEMU ran it all the same.
- `Snake`, `LeakyRelu`, `CopyRow` and seven forms of `JoinRows` came later and were checked in the same way: 1,587 packets, all accepted.
- Packets are from PSC with all four groups of its planner (`HexagonPacketOptions.Groups` = 15) and the issue records that #85 added. Before #85 the inverse FFT took 257,210.

### Snake with a small a

`snake(x) = x + sin(a x)^2 / a`. Written with a cosine, as `(1 - cos 2 a x) / (2 a)`, the figures go where `a x` is small: two numbers close to 1 are taken from each other, and the difference is then divided by `a`. With `a` around 0.01 that was 43 dB from exact. `Snake` takes the sine and squares it in 32 bits, which gives 82 dB there at nearly the same cost (16.4 packets a vector against 15.9). In the sound generator below, with 10,752 values of `a` from 0.0009 to 2.6, one residual layer rose from 28 to 42 dB with that change alone.

`Bits` says how many of a turn's 32 bits come after the point. 28 leaves 8 turns each way and held for all of those layers.

### Tensor order

Tiles of 32 rows, each made of blocks of 32 channels: 2,048 bytes a block, unsigned 16-bit with 32,768 for zero, two rows a vector. Word lane `j` is channel `j`, with the even row in its low half and the odd row in its high half. It is the order that the matrix unit reads and writes as two byte planes. The FFT has an order of its own, 32 signals side by side.

## Load the kernels

`StepList`, `Weave`, `ProgramPlan`, `ProgramKernels`, `StepRunner` and `TernaryKernels` are compiled, in PSC's HexagonExecution faculty. The scripts here use them as types, so the faculty has to be loaded before a script is:

```powershell
$folder='faculties'; $null=New-Item -ItemType Directory -Force $folder
foreach($faculty in 'NativeEncoding','ElfEncoding','Hexagon','HexagonExecution'){
    $null=& pwsh -NoProfile -File PSC.ps1 -Mode BuildFaculty -Faculty $faculty -RuntimeDirectory $folder      # once for each version of PSC.ps1
    $null=[Reflection.Assembly]::LoadFrom((Resolve-Path "$folder/$faculty.dll").Path)
}
. transfer/hexagon-kernels/Kernels.ps1
[VectorKernels]::Gelu('gelu').Count
```

Code written for the old files loses `Programs.ps1`, `Runner.ps1` and `Ternary.ps1` from its list of scripts, and gains the loop above. The names, their arguments and the bytes they make are the same: `Test-Kernels.ps1 -Digest` compares them.

## Run the test

```powershell
pwsh -NoProfile -File transfer/hexagon-kernels/Test-Kernels.ps1
```

It needs PowerShell 7.4 and `qemu-hexagon` 8.2 or later (`qemu-user` on Debian and Ubuntu), and no SDK, compiler or phone. PSC builds its Hexagon faculty the first time, which takes a minute or two; after that the test takes about two minutes. Without QEMU it only checks that every kernel makes legal words, says so, and ends with 2.

## Attention with two live inputs

Checked as part of one whole transformer layer: 1,344 rows, 8 heads of 48 channels, two LayerNorms, feed forward with GELU and a group norm at the end. Scales came from a different piece of the song than the one that was checked. **The matrix steps were stood in for** by C that does the same whole-number sums: 16-bit data by the high and low byte of 16-bit weights, into a wide sum, scaled and saturated to 16 bits.

| | The usual way | On its side |
|---|---:|---:|
| Scores | queries are rows, keys are weights | **keys are rows, queries are weights** |
| Softmax sums | across lanes | straight down them |
| Softmax packets for the layer | 7.55 million | **2.51 million** |
| End of the layer against the model | 64.3 dB | **67.4 dB** |
| The same with 8-bit weights | 50.2 dB | 50.3 dB |

The recipe on its side, for each head:

1. `Transpose` the values, so that their channels are rows and the keys are the inner size.
2. For 32 queries at a time, lay the queries out as weights and make the scores: keys by 32 queries, one block wide. The step's scale carries `1 / sqrt(d)`, `1 / ln 2` and 512, so the scores are base-2 logarithms with 512 for 1.
3. `SoftmaxDown` turns the scores into powers in place, and writes `gain / sum` for each query.
4. The powers are the weights of the second product, with the transposed values as rows. `gain / sum` goes in as that step's output scale, so the vector unit never divides.
5. `Transpose` the result back.

One group of 32 queries needs 42 blocks (86 KB) for its scores with 1,344 keys.

**Keep keys, values and weights at 16 bits.** With 8-bit weights the layer drops to about 50 dB, and 8-bit keys or values cost 5 to 20 dB inside the attention.

Laying the live weights out costs little: 5.8 packets a vector with `LiveWeights`, 34 for the tables of 32 outputs with `LiveTables`. `ShareNumbers` turns step 4's `gain / sum` into the matrix step's shift and a scale for `JoinPlanes`. Put together, a product of two live tensors is 67 to 69 dB from exact.

**Mind the largest score.** Some heads of Demucs reach 126 as base-2 logarithms. With 512 for 1 they are cut at 64, and those heads came out 23 dB worse. Give such heads 256 or 128 for 1 and let `SoftmaxDown` double them once the largest is taken off, where nothing can overflow.

**Not checked:** the real matrix instructions for a product with live weights.

## 16 bits by 16 bits on the matrix unit

The unit multiplies unsigned by signed bytes, and works on all 64 bytes of a channel's 32 rows at once. So one multiply by the weights' high bytes gives two of the four products and one by their low bytes the other two: **two multiplies, not four.** The three larger products leave as windows of 16 bits, six byte planes in all, and `JoinPlanes` adds them. The fourth, low bytes by low bytes, comes along unasked in the same planes.

1. `[MatrixNumbers]::Tables` splits weights and sets each output's scale. It does it ahead of time; `LiveWeights` and `LiveTables` do it as the model runs.
2. `[MatrixNumbers]::Kernel` is a `HexagonMatrixKernel`. Its taps are data, so kernel 1, a dilated kernel 3 and a 3 by 3 image are the same code: `[HexagonTap]::Line`, `[HexagonTap]::Image`.
3. `JoinPlanes` makes the 16-bit tiles.

**73 to 75 dB** for the three shapes in the test.

- **Scales go by output.** An output's step has to be at least 1/32 of its largest weight times the step of the input.
- **Leave room above.** The first window is cut at 16 bits before the other two are added, so a result past the end of the range can land a few hundred steps short of it.
- **Add the fourth product where it fits.** `JoinPlanes` does with `Fourth`, and `[MatrixNumbers]::FourthFits` says whether it may. It matters where rows are quiet or results have fine steps: 46.1 dB in the test and not 34.6. A whole model went from 36.0 to 39.0 dB on one input and from 39.2 to 42.4 on another. **It must be rounded:** cut off instead, it left half a step in every result, and that took back more than half of the gain.
- **Joining is dear.** In a whole model it is 30% of the vector packets. Whatever reads the tiles next could take the planes itself; that is not done here.

`MatrixUnit.ps1` stands in for the unit. It takes the steps that `HexagonMatrixBuilder` writes and does what Kokoroku's kernels rely on, which did run on a phone. On December 25, 2026 two whole models gave the same numbers on a OnePlus 11 as with a C copy of it. It refuses a read that goes from one 4 MiB page of fast memory into another, where a phone can stop; for that, `Memory[0]` has to stand for the start of a page. **It was not compared with Qualcomm's simulator**, and scales outside the ones that Kokoroku uses are an untested reading.

## Many calls as one program

A model is a few hundred thousand calls of a few dozen kernels. V73 runs four vector threads, one matrix unit and copies side by side, and deciding who does what while it runs costs time and locks. [PSC's HexagonExecution faculty](../../PSC.ps1) decides ahead of time.

1. Write each call as a `ProgramCall`: the unit it needs, its arguments, **the bytes it reads and writes**, and what it costs in any unit. A kernel's comment says which bytes; include its record and what it uses as scratch.
2. `[ProgramPlan]::Create` finds which calls must keep their order, and gives each thread a list of its own. Whoever is free takes the earliest call that can start, and none further ahead than a limit that you give, so that places in VTCM aren't asked for too early.
3. `Encode` writes the lists, 32 bytes an entry. `[ProgramKernels]::Walk` goes through one on the chip. It takes no lock: `Tell` writes how far a thread is, `Wait` looks at that number. A wait that an earlier one already covers is left out.

At the end of a run all threads wait for each other, so the same lists can run again. Starting the threads, their stacks and their right to the vector or matrix unit are the caller's.

- **In the test**, 200 random calls over 24 tensors on six threads leave the same bytes as one thread, twice over, and 50 random orders that the waits allow never run a call before what it needs. With some waits taken out, both checks fail.
- **In a model** of 375,000 calls the same method, written elsewhere, gave one thread's result to the last bit in QEMU. The costs put it at 3.6 times one thread's speed: 232 ms, not 838. **That is an estimate.** On a OnePlus 11 an earlier build of that model, Demucs, took 384 ms on six threads and 1,026 on one (December 25, 2026).
- **Split long vector calls** into a few of 2,000 packets or more. Four threads can't share one call, and the unsplit model came out 1.7 times slower by the costs.

## A program of one call

When a whole layer is one job with its own threads, queues and rooms, write it as a class on [StepProgram.ps1](StepProgram.ps1): `class MyLayer : StepProgram`, with a method that opens each thread and adds its steps. The base has the register helpers, labels and jumps, calls of kernels, queues, the
DMA sender and the matrix unit's reads, with stand-ins for QEMU. [LineProgram.ps1](LineProgram.ps1) adds what a line of work needs: 8-bit weights, 16-bit totals, rows on their way to codes. `[ProgramLibrary]::Make` in [ProgramLibrary.ps1](ProgramLibrary.ps1) puts the phone wrapper around it. [bonsai/](bonsai/README.md) has two
whole layers written so, and the script that compiles them.

- Compile the base together with your class: PSC takes a base class only from the same compilation.
- `Matrix(what, at, apart, many, reach)` stops the build when a place that the matrix unit touches is off a multiple of 2,048 bytes, or when a read goes over a 4 MiB page. The simulator can't show either.
- Between whole numbers `1 / $width` is a whole number: write `1.0 / $width`. And `$table.Keys`, `.Values` and `.Count` are the table's own members: write `$table['Keys']`.

## The job that runs the lists

`StepRunner` in [PSC's HexagonExecution faculty](../../PSC.ps1) is the whole job around the lists: it starts the threads, gives each its lock on the vector registers, walks the lists, copies by DMA, keeps the times and joins the
threads again. Models bring lists, kernels and sizes, and no job code of their own.

- **Phases.** A phase is a list for each thread and how many turns to go through it. How many rows a step works on is the list's matter, so one phase can carry a block of rows of a prompt through every layer
  and the next can write row by row, in the same job.
- **Before the chip.** `Check` goes through the lists on the PC, without an emulator, and says which thread would wait for whom if they could not all get to the end.
- **When a thread stalls.** With `Patience` a thread that waited so long, `[StepRunner]::Second` for one second, gives up, and all leave the job in the normal way. `Explain` reads the page that comes back and names the
  thread, its step, its routine and what it waited for. A kernel that never returns can't be stopped this way: the job waits for its thread, and only the PC's own time limit ends that.

`Test-Kernels.ps1 -Runner` runs a made-up program on one and six threads in QEMU against the same steps one after the other in PowerShell. QEMU has Linux threads, no DMA and no matrix unit.

**On a phone** it ran on December 31, 2026: one Bonsai gate projection on a OnePlus 11, six threads, 40 matrix calls and 53 DMA copies in one phase. The output was right in every call, first in two and then in 21 for each of six timing builds
(PowerML's `experiments/bonsai-resident` and `experiments/ring-stream`). Not run on a phone yet: more than one phase, and a whole model.

## A network, layer by layer

[Builder.ps1](Builder.ps1) writes those calls for you. A script goes through the layers and says what each one does to which tensor:

```powershell
$b=[ProgramBuilder]::new($library,8MB,2662KB,64,2)          # fast memory; weights in it; tile blocks in a byte plane; results that can wait
$y=$b.Tensor(2,2,$true)                                     # 64 rows of 64 channels in fast memory, blank tiles around them
$b.Convolution('first',$x,2,$weights,$bias,-5,5,$stepX,$stepY,$y); $stepZ=$b.Snake($y,$y,2,$a,$stepY,$stepZ)
$plan=[ProgramPlan]::Create($b.Calls.ToArray(),4,100)
```

It finds places in fast memory, copies weights in when they aren't there, cuts long vector work into parts for the threads, keeps each record once and notes the bytes that every call reads and writes. `Names` and `Routines` hold the kernels that the calls need; `Given` and `Records` are the bytes to send along.

- **In the test**: a dilated convolution, Snake, a sum, leaky ReLU and a transposed convolution, 33 calls in an order that the plan allows. 77.4 dB from the same network in floating point.
- **In a model**, the sound generator below: 16,439 calls and 2.8 MB of tensors in fast memory at most, the rest is weights and results on their way.

### Pages of fast memory

**The matrix unit names two tiles for every read, and both must lie in one page.** That holds also where the second one isn't used. A phone gave pages of 1 MB when none were asked for, and a model that read across one crashed there, which QEMU can't show. In one program 150 of 2,262 matrix steps did.

1. Ask for pages of 4 MB when you ask for fast memory, so that 8 MB is two pages.
2. Keep every tensor that the matrix unit reads inside one, with the tiles around it. The builder does, and throws where a step would read across.

## A dilated convolution in tiles

A residual layer of 48 channels by 85,995 rows: convolution with kernel 3 and dilation 2, norm, GELU, convolution with kernel 1, norm with GLU, scale, residual. In one piece it needs far more than 8 MB. In 42 tiles its kernels touch **1.13 MB** at any time.

- **Tiles of 64 blocks of 32 rows** (2,048 rows). The convolution reads one block more on either side, which covers any dilation up to 32 for kernel 3.
- **A norm over all rows is two passes.** The first makes the convolution and each tile's sums and puts the result back in ordinary memory. When every tile is done, the sums become one gain and offset for each channel. The second pass applies them.
- **Rows past the end must be blank** after every convolution, or the sums are wrong and the next convolution reads rubbish. That is `BlankLines`, and `BlankOdd` where the data end on an odd row.
- The second norm's sums need the first norm's result, so there are three passes over the tiles in all.

Result: 72.7 dB after the dilated convolution, 64.8 dB at the end of the layer. The convolutions and the numbers between the passes were stood in for by C, as above, and so were the copies that DMA would do.

## Pictures

A picture is one long line of rows here, so that the kernels above work on it as they are. Pixel (i, j) is row `i S + j` with `S` = width + 1: one blank row stands between lines, and `S + 1` blank rows before the first and after the last.

- **A 3 by 3 convolution is nine taps** at `y S + x` rows. Taps past the end of a line read the blank row, which is the zero padding that such networks have. `[HexagonTap]::Image` makes them.
- **`SetRows` blanks the blank rows again** after a norm, whose offsets would fill them. It also puts a mark into a row, which is how rows are kept out of attention: a large number in a channel that no head uses, where every query holds a negative one.
- **Scaling up by 2, and picking the phases of a stride of 2**, are `MapRows` with a table made ahead of time.
- **A group norm's groups needn't fit blocks.** With 320, 640 or 960 channels in 32 groups most of them don't. `GroupNumbers` works channel by channel, and every channel may have a step of its own, so two tensors joined side by side need no copy.
- **SiLU wants a step for each block of 32 channels**, not one for the tensor. In single layers of the network below that was worth 9 dB.
- **The last product of a gated layer wants a shift for each channel.** That is `Product`.

They were used on the U-Net of a public picture model, Stable Diffusion 1.5 for inpainting with a four-step LoRA: 46 layers, with every matrix step on the stand-in and the kernels in QEMU. Over a whole job of four steps at 512 by 512, noise at the output of a step was 57, 46, 45 and 37 dB below the 32-bit model's result, the errors of the steps before included. The finished picture was 39 dB from the 32-bit one where it was painted. That run added the matrix step's fourth product to every result, as `JoinPlanes` with `Fourth` does, but cut off where `JoinPlanes` rounds. The model's own code isn't here.

## A whole model

All of these ran in one chain, Demucs v4 with six stems: 7.8 seconds of stereo sound in, six stereo stems out, two branches of convolutions, a transformer of five layers in each, and both FFTs. Every step was one of these kernels, in QEMU, with a C copy of the stand-in for the matrix unit.

**31 dB from the floating-point model, over all six stems together**: 36 to 37 dB for drums, bass and vocals, 22 dB for "other", and 13 and 5 dB for guitar and piano, which hardly play in that song. 434 million packets and 5.6 million multiplies of the matrix unit. The code of the chain is the model's own and isn't here. What it taught:

- **A spectrum needs a step for each line.** The loudest and the quietest lines of that song differ by 18,000 times. One step for the whole tensor gave 16 dB after the first layer; one for each line gave 32.
- **Most tensors do well with one fixed step**, twice the largest value seen on other music.
- **A tensor's edge has to be blank and its inside written.** Zero bytes are -32,768, not zero.

## A sound generator

A second whole model: a public HiFi-GAN with Snake, a mel spectrogram and its source in, 18 numbers for each short transform out, 17.5 million weights. Three transposed convolutions of strides 8, 5 and 3 and twelve residual stacks of kernels 3, 7 and 11.

- **50 dB and 42.5 dB from the floating-point sound** in two recordings, with one fixed step for each channel, taken from ten others. With the fourth product the first one comes to 53 dB.
- **Every kernel works inside 8 MB.** One step up after another, in windows with the rows around that the convolutions reach. The most in use was 6.8 MB, and all 552,978 numbers are the same as with memory anywhere.
- 60.8 million vector packets and 3.14 million matrix multiplies for 5.1 s of sound.
- **A step for each channel costs nothing here**: the convolution's weights, Snake's numbers and `ScaleAdd` all have one for each channel anyway.

As above, those figures are from QEMU, with the stand-in for the matrix unit. On a OnePlus 11 it gave the same numbers, in 50.2 ms for 5.12 s of sound on six threads (December 25, 2026, best turn of one run, without the last inverse transform).

## One row at a time

The matrix unit works on 32 rows at once. A language model that writes a token has one row, so 31 of the 32 would be empty. `RowKernels` does that row on the vector unit alone, and a token then costs mostly the reading of the weights.

Numbers of a row are int32 with one scale for the whole row, held as a float. What goes into a matrix is int8, scaled anew each time so that the row's largest value is 127. Weights keep the numbers of GGUF's Q4_0, 4 bits and a scale for each block of 32, in another order. Keys and values are kept as bytes with a scale for each position.

| Kernel | Exactness | Packets |
|---|---|---:|
| `NibbleRow`: a row by 4-bit weights | exact | 16.9 for 2,048 weights |
| `PanelRows`: GGUF's Q4_0 rows to its panels, in as many bytes | numbers exact, scales rounded to 16 bits | 15.9 a block of 32 |
| `RowBytes`: a row to bytes, by a weight for each number, with an RMS norm or without | within 1 step of 127 | 46.1 for 64 numbers, 34.9 without |
| `GateBytes`: SiLU of a row times another row, to bytes | within 1 step of 127 | 49.2 for 64 numbers |
| `AddScaled`: `x += y f` | within 1 | 19.5 for 64 numbers |
| `HeadBytes`: heads of 128 to bytes, with norm and rotary positions or without | within 1 step of 127 | 182 a head, 143 without |
| `KeepKeys`, `KeepValues`, `KeepScales`: one position into the cache | exact | 109, 34 and 15 a head |
| `HeadScores`: two queries by a head's keys | exact | 64.7 for 32 positions |
| `Shares`: softmax, times the values' scales, to bytes | within 1 step of 255 | 85.0 for 64 positions |
| `HeadSum`: values by two rows of shares | a 24-bit scale's error | 17.2 for 8 positions |
| `TableRow`, `HalfRow`: a token's row out of a Q4_0 or half precision table | within 1 step of 2^-14 | 34.3 a block, 29.0 for 64 numbers |
| `NextPosition`, `FetchKept`, `Largest` | exact | small |
| `NormBytes`: LayerNorm of a row with gains and offsets, to bytes | within 1 step of 127 | 99.3 for 64 numbers |
| `GeluBytes`: GELU with tanh of a row, to bytes | within 1 step of 127 | 44.9 for 64 numbers |
| `SplitHeads`, `JoinHeads`: two heads of 64 on one of 128 | exact | 7.5 and 5.4 a head |
| `Inverse`: 1 / a factor, for the offsets behind a matrix | 1 in a million | 33 |

These need issue set 16, so ask for groups 31: it lets two products of bytes and a load of a register pair share a packet.

**On a real model.** A transformer of 1.4 billion weights (28 layers, 2,048 wide, 16 heads on 8, Q4_0) made of these kernels ran in QEMU, 12.5 million packets a token. Shared by four threads with a fifth that copies, it gives the same numbers as on one, bit for bit. Its choices were compared with the same model in 32-bit floating point: in the tests on a PC, bytes in place of 32-bit data cost a KL divergence of 0.005 on top of the 0.022 that the 4-bit weights cost. That model is YuE2's token writer. On a OnePlus 11 it writes 54 tokens a second, every one right (PowerML's `yue2/phone-test`).

Things to know:

- **Records hold addresses.** The kernels of a layer read counts, scales and sums that others wrote, so a record names where they are.
- **Weights have to arrive.** At 4.5 bits a weight, 1.4 billion of them are 793 MB a token. Copy them into VTCM ahead of use.
- **The largest number sets the scale.** A row of the model had a residual of 17,400 beside numbers near 1. RMS norms bring that back, and int32 has room for it.

## Ternary weights

For models whose weights are -1, 0 and 1 with a step size for each 128 inputs of each output, as Ternary Bonsai has them. The matrix unit reads 2-bit weights by itself, so a block of 64 tokens goes through it as bytes; what is left for the vector unit is here. Everything is exact in whole numbers.

| Kernel | Exactness | Packets |
|---|---|---:|
| `Unpack`: 28 bytes to the 32 that the matrix unit wants | exact | 0.8 for 128 weights |
| `TwinSteps`: a panel's steps, laid out for the next one | exact | 5 a panel of 32 by 256 |
| `AddSteps`: sums of 128 products times their steps, added up | exact, modulo 2^32 | 1.3 for 64 sums, and 160 a call |
| `Hadamard`: Walsh-Hadamard transform of 1,024 channels, in place | exact | 6.8 a vector of 32 numbers |
| `[FoldKernels]::FoldPlanes`: as `AddSteps`, for one thread's sets of 16 rows, from the matrix unit's output as it comes | exact, modulo 2^32 | 1.4 for 64 sums at 40 blocks, 1.2 at 136 |
| `[FoldKernels]::FoldTiles`: the same for several tiles one behind the other | exact, modulo 2^32 | 1.9 for 64 sums, five tiles of 8 blocks |
| `[FoldKernels]::FoldTilesOn`: the same, going on from the sums that stand there, for a row's sums made in strips of columns | exact, modulo 2^32 | 2.1 for 64 sums, five tiles of 8 blocks |
| `[FoldKernels]::FoldInto`, with `IntoScales`: the same, times a number of each row and added to rows of int32 | 0.75 of 1, at most 1 | 2.5 for 64 sums, five tiles of 8 blocks |
| `[FoldKernels]::FoldPieces` with `PieceScales`: one tile over several pieces of 1,024 inputs, each piece worth something else in each row, added to 16 rows | 1 part in 32,768 of the largest piece's | 108 for 32 outputs of 16 rows and a piece, five pieces a call |
| `[PairKernels]::Quads`: four rows of int16 to the matrix unit's bytes | exact | 62 for four rows of 256 |
| `[PairKernels]::Columns32`: 32 columns of int16, lying as rows of 256, to panels | exact | 31 a column |
| `[PairKernels]::Inputs4`: four rows of int32 times a number each, to panels where a row is an input | 0.75 of 1 | 55 a row of 256 |
| `[PairKernels]::Product` with `Less` and `Join`: 64 rows by 64 columns, int16 by int16 | exact, modulo 2^32 | 12.9 for 64 sums, and 13 a column once; the matrix unit's part on a stand-in |
| `[PairKernels]::Quads24`, and `Less`, `Product` and `Join` with a last argument `$true`: rows of 24 bits by columns of int16 | exact, modulo 2^32 | 38 for 4 rows of 64, and 13 to join 64 sums |
| `[RecurKernels]::Solve`: a gated recurrence's deltas over a block of rows, 128 columns, each row from those before it | exact against its own rounding; 143.8 dB from the same in double | 13,602 for 64 rows, 372 for 8 |
| `[RecurKernels]::Columns`: a state table of 128 columns of int32 to int16 columns with one scale, as `Columns32` reads them | exact; 88.5 dB back to the table | 2,942 a table |
| `[GateKernels]::SiluTimes`: SiLU of one row times another, int32 | 93 dB or better, from numbers up to 0.1 to numbers up to 60 | 24 for 64 numbers, and 40 a call |
| `[GateKernels]::SiluRows` with `SiluScales`: the same for 16 rows at once, 128 columns of gate beside 128 of up | the same bytes as `SiluTimes` | 53 for 128 columns of a row |

- **A panel** is 32 outputs by 256 inputs in 14 vectors, 1.75 bits a weight, as many as PTQ1_0 takes. The bytes have the same code (five weights in each). Only the places of the weights differ, chosen so that `Unpack` needs two lookups for each output vector. `Place` and `Weight` say where a weight goes.
- **Main memory is the limit**, so unpacking on the way pays: 28 bytes are read where 32 would be.
- **The steps are int16** here. PTQ1_0 has them in half precision; how to round them, and how much that costs a model, is not settled yet.
- The numbers going in are unsigned bytes to the matrix unit. An offset of 128 leaves a constant for each output, which can be made ahead of time.

- **`FoldPlanes`** in [Folds.ps1](Folds.ps1) is a pipelined loop: 18 packets for two blocks of 16 rows and 32 outputs, each with one vector load, and what is loaded or shuffled is used two packets later at the earliest. The steps stand as two blocks a vector, 64 bytes a block, so that they can come by DMA with the weights; a thread that reads them from main memory through the cache waits there. Its packets are laid by hand, so encode it as it is, without the packer. With `Apart`, the rows that it writes stand any distance apart, so that a row of all outputs lies in one piece, as `SiluTimes` wants it.
- **`FoldInto`** adds a tile's sums to the rows they belong to while they are still in registers, so a matrix whose products are only added to something needs no room for them. `IntoScales` makes its 16 row numbers and one shift for all of them; sums go up to 2^29, a row's number up to 2.
- **[Pairs.ps1](Pairs.ps1)** multiplies live numbers by live numbers on the matrix unit: queries by keys, shares by values, a recurrence's tables by its keys. Each int16 goes in as two bytes, rows without a sign and columns with one; three sums of the unit's come out as eight tiles of bytes, all of them whole, so the int32 is exact. 64 rows by 64 columns of 256 take the unit 32 multiplies and 16 stores.
- **`SiluTimes`** in the same file is for the feed forward between two passes: SiLU(g) = (g + |g| tanh(|g| / 2)) / 2, where only the tanh is rounded to 16 bits. g is never cut down to a fixed step, so small numbers come out as well as large ones, which `GateBytes` can't do. It wants one unit for all columns of a row: with one power of two for a whole matrix, Bonsai's steps fit int16 in all of its feed forwards.
- LLVM 18's V73 assembler accepts every packet of both.

On a OnePlus 11 these kernels gave exact numbers with the real matrix unit, in PowerML's `experiments/bonsai-feed` and `experiments/bonsai-attention`.

### One row at a time

Writing one token after another, a pass has one row, or a few with guessed tokens. The matrix unit takes as long for one row as for 64. [OneRow.ps1](OneRow.ps1) has both ways to the same whole numbers, for a tile of 32 outputs:

| Kernel | Exactness | Packets for 32 outputs by 5,120 inputs |
|---|---|---:|
| `RowTile`: one row by the vector unit alone, no matrix unit | exact, modulo 2^32 | 1,201 |
| `RowSums`: what `RowTile` takes away; once for a row and a matrix' inputs | exact | 750, not for each tile |
| `FoldFour`: the step behind the matrix unit for its first one to four rows | exact, modulo 2^32 | 147 |

- **One copy of the weights serves both.** In the matrix unit's own order the four bytes of a lane are four neighbouring inputs, and the same four for all 32 outputs, which is what `vrmpy` by a scalar register wants. Two bits are read as t + 2 after one `vxor`; each of the four fields is only masked out and keeps its factor of 1, 4, 16 or 64 in a sum of its own.
- **`RowTile` is near what its steps allow.** A vector of 512 weights takes 12 steps, which fill three packets: a load, a `vxor`, four masks, four multiplies, two loads of inputs. Sharing the input loads between two tiles would save about 8 %. A table look-up in place of the multiplies was not tried; it wants another order of the weights.
- **Four rows cost `FoldFour` what one does,** since it loads the same vectors. `RowTile` costs four times as much for four rows.
- LLVM 18's V73 assembler accepts every packet of the three. QEMU counts packets, not time; nothing here has run on a phone.

### Scales inside the weights

A scale for every 128 inputs means that the matrix unit's sums have to be read every 128 inputs, and the vector unit multiplies each of these readings. `UnpackKernels.Unpack` puts the scale into the weight instead: 2-bit codes and a byte of scale for each output and set go in, 8-bit weights for the unit come out. The unit can then add up a whole row before it is read once. What main memory sends stays small: 1,056 bytes for 32 outputs by 128 inputs, where the weights take 4,096.

With `$Pair` a step of 32 inputs goes to every second 1,024 bytes, so that two tiles of 32 outputs stand side by side for passes of 64 outputs (`weight:deep`). It costs the same.

**One AND makes a weight.** `weight.sm` reads the bytes 80 to FF as -1 to -128. So for an odd number m, 80 or m is a byte from which 7F leaves m, 0 leaves 0 and FE leaves -m. A table makes that mask from the code, and no step needs a predicate or a product. The price: scales are odd numbers from 1 to 127, 64 steps of an output's largest.

| Sets in one call | Packets a set |
|---|---|
| 8 | 37.4 |
| 40 | 33.9 |
| 136 | 33.3 |

**The same from 1.75 bits a weight.** `TightKernels` keeps three weights in a byte's lowest five bits, and of every five bytes the three bits above are three more such numbers. 128 weights are 27 bytes, and 28 with the scale, as many as PTQ1_0 takes; 2 bits a weight make 33. A look-up that takes only the lowest five bits gives a weight's mask at once, so there is one look-up, one AND and one store for each vector, as before. A number made of several bytes' upper bits is two shifts and one XOR, because `Codes` has worked the other bits' share into it. 40 sets take 33.4 packets a set, with `$Pair` 33.6. With `$Tight` off it takes the 2-bit codes instead, at the same 33.4.

**For passes of 64 outputs.** `weight.b:deep` gives 64 outputs a pass, which `weight.sm` doesn't, but it wants two's complement. With `$Signed` the look-up leaves 0, the scale or the lowest number there is, and the larger of that and -scale is the weight: one more step a vector. 40 sets take 38.2 packets a set from 2-bit codes (38.5 with `$Pair`) and 39.8 from 1.75 bits (40.0), exact. All counts are from the simulator.

A set is 32 vectors, and a thread stores one vector a packet, so 32 is the floor for any way to do it. QEMU counts packets, not time.

## Attention for a block of rows

[Heads.ps1](Heads.ps1) takes a block of rows through attention with heads of 256 numbers, several query heads to one head of keys and values, and a turn by position of the first 64 numbers only. Whole numbers throughout; a float only for what 1 is worth in a head or a row. Packets as QEMU counts them, no times.

| Kernel | What it does | Against double precision | Packets |
| --- | --- | --- | --- |
| `Queries` | RMS norm of a head, gains, turn by position; 16 bits | 66 dB | 144 a head |
| `KeepKey`, `KeepValue` | a position into the cache, in chunks of 128 | as the above and below | |
| `Look` | a query by a chunk: scores, softmax so far, read so far | 66 to 88 dB, 1 to 300 positions | 13.1 a position |
| `GateRead` | the read times the sigmoid of its gate | 95 dB | 136 a head |
| `RowTimes`, `RowTurn` | a row by gains and signs, with its norm, and its Walsh-Hadamard transform | 69 dB | 719 for 1,024 |
| `RowCodes`, `TileCodes` | the row to 8-bit codes, in the matrix unit's tiles | within 0.01 of a right rounding, exact | 52 for 128 |
| `RowThrough` | `RowTimes`, `RowTurn` and `RowCodes` in one call | the same bytes | 31 to 35 % fewer than the three calls |
| `AddRow` | what a matrix gave, by its unit, added to the row it came from | rounded once | 26 for 64 |

From the matrix unit's sums in 16 bits (`Halves.ps1`) without going through 32 bits, four rows at a time, in `Attend.ps1`: `Asks` is `Align` and `Queries` in one (58 dB, 34 packets a head where the two take 98 and more), `Inputs` takes values to the cache's panels (within half a step, 20 a head), and `Gates` is `GateRead` (within 0.6 / 4,096 of the whole, 54 a head instead of 112).

Between them, also there, the softmax for 16 rows by a chunk of 128 positions side by side: `Soften` takes their scores to shares and keeps each row's largest score, sum of powers and the share of what was there (at least 50.8 dB over three chunks, 32 packets a row, 43 where the rows see only part of the chunk, instead of 176), and `Reads` joins what the shares read and adds it to the reads before (54 a row, where `Join` and `Mix` take 108).

- **Only one chunk of the cache needs to be in fast memory.** Between chunks a query keeps its largest score, the sum of the powers and its read. A larger score scales both down by the same power. The read is a mean at every moment, so 32 bits always hold it.
- **Nothing is summed across a vector in `Look`.** Keys lie with 32 positions to a vector and values with 32 numbers to a vector, so each step is a multiply by one scalar register.

## A filter down the rows

A gated recurrence filters each channel over the last four rows before its SiLU. `TapKernels.Tile` does both for a tile of 32 outputs, straight from the matrix unit's three planes of a whole row's sums: what an output's sums are worth, what each row's codes are worth, four weights a channel, SiLU. All rows of the tile go through in one call, so no call waits for another one's rows; only the three rows before the block come in and its last three go out. `Tile` without the filter is the SiLU alone. `Scales` makes the rows' factors and the SiLU's numbers once for a block. Exact: the README's rule is the code's, `Test-Kernels.ps1` holds it to the last bit, and it is 90 dB and more from the same in real numbers.

**A transform on the matrix unit.** `TurnKernels` gives the Walsh-Hadamard transform of 1,024 numbers a row to the unit while it would wait: a hand puts each row into 14 bits by its own root mean square, in two planes of bytes, 149 packets a row where `RowShort` takes about 250 and the way into tiles more; the unit multiplies them by a matrix of ones and sixty-fours, 1,024 passes of 64 outputs for 64 rows, and what it writes is the next matrix' input as it stands. That works because its plain load (`act-ub-single`, Kokoro's) reads the order of bytes that it writes. A code's step is a 32nd of the root mean square, so a code is cut off above four times that. The test holds it to 0.75 of a step against double precision, with the unit worked out byte by byte in PowerShell. No phone has run it.

**Turns that overlap.** `Weave` fills the packets of one turn of a loop and then waits for the last results. A chain of products, a table look-up and more products is long and thin, so most of its packets stay half empty. `LoopWeave` ([Loops.ps1](Loops.ps1)) takes the same steps and starts a new turn every few packets, while the turns before are still under way: it places the steps from the last to the first, each as late as what needs it allows, gives registers to the values of up to four turns at once, and writes the turns that begin and end the loop.

| Four rows of 32 outputs a turn, 128 rows | Packets a row with `Weave` | with `LoopWeave` |
|---|---|---|
| filter and SiLU | 19.2 | 13.1 |
| SiLU alone | 14.4 | 9.3 |

LLVM 18 takes every packet. QEMU counts packets, not time; none of this has run on a phone. Code from `LoopWeave` is grouped as it stands (`-Plain` in the test): the packer must not join its packets with others.

## A recurrence in 64 rows

[Recurrence.ps1](Recurrence.ps1) is the gated recurrence of a hybrid model's linear attention: a table of 128 by 128 numbers a head that fades, learns a row at a time and is read after each. Taken row by row it is 64 small products that wait for each other. Here 64 rows become a few products of whole matrices, which the matrix unit does in halves:

- C = R o K K' below the diagonal, each column times its row's rate. R holds the products of the keeps between two rows.
- Y = (1 + C)^-1, a triangle of 64 by 64. `Solve` does it in whole numbers. No number of it is above 1, because a step of this recurrence never makes an error larger, so no unit has to be found on the way.
- D = (rates o Y) (V - (P o K) S), reads = (P o Q) S + (R o Q K') D, and the table after them is P[63] S + K' (R[63] o D).

So the vectors never touch the table, and nothing waits row by row but that triangle. The file's head says the same with the layouts; `Test-Kernels.ps1` runs the kernels in a program's order and holds them against the recurrence row by row in double precision: 61.7 dB for what goes on to the next matrix, 65.2 dB for the table.

| For a head and 64 rows | Packets |
|---|---|
| `Solve` | 2,667 |
| `Finish`: reads to unit length, gains, side numbers | 1,189 |
| `Halves`: values to tiles | 482 |
| `Chain`, `Record`, `Mix`, `Weigh`, `Last` | 1,675 |
| `Scale` twice, `Squares`, `Roots`, `Diagonal` | 1,064 |

Three heads share keys and queries, which take 2,900 more: units, and `Turn`. `Fades` makes the keeps and rates of all heads from their sums, 7,575.

These kernels use the vector unit's own floats, qf32, because a V73 phone has no others: `vadd.sf` and `vmpy.sf` assemble and give zeros there. QEMU has no qf32, so [Floats.ps1](Floats.ps1) puts a call to ordinary steps in the place of each. The packets are counted with whole-number steps that take the same places. Nothing of this has run on a phone.

### Rows straight to tiles

`[RowTiles]::Tile` in [RowTiles.ps1](RowTiles.ps1) goes from the matrix unit's three planes straight to its tiles of half floats: in one loop what `TapKernels::Tile` (output's factor, row's factor, four-tap filter, SiLU) and `Halves` do in two, with int32 rows between them. Each number becomes a half by itself, so no unit has to be chosen for a tile and small numbers keep 11 bits. `Place` refuses a tile that doesn't begin at a multiple of 2,048 bytes, or whose read would pass a page of 4 MB.

| For 64 rows by 128 outputs | Packets | Off exact |
|---|---|---|
| the two passes | 4,034 | 0.020 to 0.073 % |
| `RowTiles::Tile` | 3,396 | 0.021 to 0.029 % |

[Test-RowTiles.ps1](Test-RowTiles.ps1) checks seven made-up matrices in QEMU, 64 and 128 rows, against exact arithmetic and the two passes. Not run on a phone, and not tried with a model's own numbers yet. The three rows that it keeps for the next block have no output's factor in them, so they aren't `TapKernels`'. Sums of squares in the same loop were tried and cost more than `Squares` behind it.

## The two ends of a language model

[Ends.ps1](Ends.ps1) has what stands before the first layer and after the output table, for ternary tables whose rows are turned by a Walsh-Hadamard transform. Packets are QEMU's, for 32 numbers; nothing here has been timed on a phone.

| Kernel | Exactness | Packets |
|---|---|---:|
| `TokenRow`: a packed row of 5,120 weights times its 40 steps | exact | 3.4 |
| `TokenEnd`: after `RowTurn`, signs and one rounding | exact | 5.7 |
| `Mark`: a penalty on what was written before, and a mark on what reaches the K-th so far | exact | 6.0 |
| `Pick`: puts the marked ones into the list of the K likeliest, equal ones by their place | exact | 36 a marked one |
| `Join`: one thread's list into another's | exact | 10 to 63 a token |

- **A packed row** is 1,152 bytes: five weights a byte, 1,024 bytes for 5,120 of them, and a vector with the steps and the row's shift. A byte is a fraction of 256, and each multiplication by 3 brings out the next weight, so there is no table to look up in.
- **The likeliest tokens** come depth first: each 1,024 sums go against the list so far as soon as they are there, so the sums of the whole table are never kept. After a few sets hardly any sum reaches the list.
- **One bit a number** serves signs, tokens already written and marks alike: bit 31 - n of a lane is vector n's, so a shift makes a mask.

## What PSC could still gain

Seen while packing these kernels. Nothing here has been changed.

- **No issue kind for permutes.** `vshuff`, `valign`, `valign-imm`, `vdeal-h`, `vlut16` and `vlut16-or` stand alone in a packet, and nothing moves past them. `Transpose` is made almost entirely of them.
- **`vsplat-h`** stands alone although `vsplat` doesn't.
- **Scalar floating point** (`sfadd`, `sfsub`, `sfmpy`, the conversions, `sfinvsqrta`) and the starts of loops stand alone.
- **Shifts by a vector of words** (`vasr-wv`, `vlsr-wv`, `vasl-wv`) have no issue record either. They were not needed here and so were not tried.

## Files

| File | |
|---|---|
| [Kernels.ps1](Kernels.ps1) | `VectorKernels`, which uses PSC's `StepList` and `Weave` |
| [Matrix.ps1](Matrix.ps1) | `MatrixNumbers` and `MatrixKernels`: 16 by 16 bits, weights made ahead or live |
| [Norms.ps1](Norms.ps1) | `NormKernels`: a norm's sums and numbers |
| [Folds.ps1](Folds.ps1) | `FoldKernels`: the sums of a ternary layer times its steps, 128 inputs a step. `GateKernels`: SiLU of one row times another |
| [OneRow.ps1](OneRow.ps1) | `OneRowKernels`: one row times a ternary matrix, by vectors alone or behind the matrix unit |
| [Heads.ps1](Heads.ps1) | `HeadKernels`: attention for a block of rows, its cache, its gate, and a row's way to the matrix unit |
| [Unpack.ps1](Unpack.ps1) | `UnpackKernels`: 2-bit codes and a byte of scale for each 128 inputs to 8-bit weights |
| [Turns.ps1](Turns.ps1) | `TurnKernels`: the transform of 1,024 numbers a row on the matrix unit: two planes of bytes for it, and its tables |
| [Tight.ps1](Tight.ps1) | `TightKernels`: the same weights from 1.75 bits each, scales included |
| [Loops.ps1](Loops.ps1) | `LoopWeave`: loops whose turns overlap |
| [Taps.ps1](Taps.ps1) | `TapKernels`: a filter of four rows and its SiLU, for a tile of long sums |
| [Recurrence.ps1](Recurrence.ps1) | `RecurrenceKernels`: a gated recurrence with a table, 64 rows at once |
| [RowTiles.ps1](RowTiles.ps1) | `RowTiles`: its queries, keys and values from the matrix unit's planes to half float tiles in one loop |
| [Floats.ps1](Floats.ps1) | `FloatStand`: qf32 in QEMU, for tests |
| [Ends.ps1](Ends.ps1) | `EndKernels`: a token's row of a ternary table, and the likeliest tokens of an output table's sums |
| [Layouts.ps1](Layouts.ps1) | `LayoutKernels`: sound, spectra, phases, blanks |
| [Pictures.ps1](Pictures.ps1) | `PictureKernels`: row moves, group norms by groups, products, SiLU. Not run on a phone |
| [Rows.ps1](Rows.ps1) | `RowKernels`: one row at a time, for a language model |
| [PlainRows.ps1](PlainRows.ps1) | `PlainRowKernels`: LayerNorm, GELU and heads of 64 for one row, after `Rows.ps1` |
| [Builder.ps1](Builder.ps1) | `ProgramBuilder`: a network's layers written down as calls |
| [PSC.ps1](../../PSC.ps1) | `HexagonExecution`: step construction, vector scheduling, `ProgramPlan`, `ProgramKernels`, `StepRunner` and `TernaryKernels` |
| [MatrixUnit.ps1](MatrixUnit.ps1) | The stand-in for the matrix unit |
| [Test-Kernels.ps1](Test-Kernels.ps1) | Builds the kernels with PSC, writes a small Hexagon program around each, runs it and compares |
| [techniques.md](techniques.md) | What eight open source projects and a paper do, with their commits and licences. Says what was read, what was calculated and what is a guess |
| [StepProgram.ps1](StepProgram.ps1), [LineProgram.ps1](LineProgram.ps1) | `StepProgram`, `LineProgram`: what a program of one call is written with |
| [JoinedProgram.ps1](JoinedProgram.ps1) | `JoinedProgram`: several such programs one after the other in one call, each with its own threads and map of fast memory |
| [ProgramLibrary.ps1](ProgramLibrary.ps1) | `ProgramLibrary`: from such a program to a phone library |
| [ProgramRunner.ps1](ProgramRunner.ps1) | `ProgramRunner`: runs such a program in QEMU |
| [bonsai/](bonsai/README.md) | Bonsai 2.5 27B's full attention layers, recurrent layers and feed-forward halves as such programs |

The kernels were written from published mathematics, from Kokoroku's kernels and from `techniques.md`. The other projects' sources were not opened by whoever wrote them.
