# Hexagon V73 vector kernels, and how others do it

Nine HVX kernels for models that are not speech, written for PSC's Hexagon faculty and checked against the exact answer. With them, recipes for attention and for a convolution too large for VTCM, and a report on what other open source projects do on Hexagon.

**None of this has run on a phone.** The checks ran in QEMU's V73 user mode. It counts packets, not cycles, and has no matrix unit, no VTCM and no DMA. Packet counts say where work is wasted. They don't say how fast a kernel is.

## Which piece answers which question

| Question | Go to |
|---|---|
| How do I compute a real FFT, or its inverse, without floating point? | `[VectorKernels]::RealFft` in [Kernels.ps1](Kernels.ps1) |
| How do I do softmax on 16-bit scores? | `SoftmaxDown` if you can choose the layout, `SoftmaxRows` if you can't |
| How do I multiply two live tensors for attention? | [Attention](#attention-with-two-live-inputs) below, then techniques.md section 1 |
| How do I do GELU without floating point? | `Gelu`, with `GeluTable` |
| LayerNorm of 16-bit rows? | `LayerNorm` |
| Group norm, GLU, layer scale and the residual in one pass? | `NormGlu`, with `SigmoidTable` |
| Rows into channels? | `Transpose` |
| `y = a x + b z + c` for each channel, saturated? | `ScaleAdd` |
| A convolution doesn't fit in VTCM. What now? | [A dilated convolution in tiles](#a-dilated-convolution-in-tiles) below, then techniques.md sections 6 and 7 |
| Dilation, stride, transposed convolution on the matrix unit? | techniques.md section 6 |
| 16-bit results from a matrix unit that writes bytes? | techniques.md section 8 |
| DMA, threads, clocks, one session from an Android app? | techniques.md sections 9, 10 and 11 |
| Which vector operations does PSC still issue alone? | [What PSC could still gain](#what-psc-could-still-gain) below |
| How do I run a kernel with no phone and no SDK? | `Invoke-Kernel` in [Test-Kernels.ps1](Test-Kernels.ps1) |

## The kernels

A kernel is a static method that returns step tables. `[HexagonStep]::FromTables` makes them typed steps. The first argument is a name for its labels, so that several can stand in one library. Sizes that change the code are parameters; the others are numbers in a record that the kernel reads at run time. Each method's comment has its registers and its record.

| Kernel | Parameters | Exactness, made-up data | Exactness, real activations | Packets |
|---|---|---:|---:|---:|
| `RealFft`, inverse | points, 128 to 16,384 | 131 dB at 4,096 points | 106.7 dB, and 93 dB or better in the finished sound | 175,802 for 32 transforms of 4,096 |
| `RealFft`, forward | points, 128 to 16,384 | 135 dB at 4,096 points | 123.8 dB | 167,634 for 32 transforms of 4,096 |
| `NormGlu` | blocks of 32 channels | 74.6 dB | 57 to 72 dB over 48 norms | 26 to 35 for 64 outputs |
| `LayerNorm` | none, sizes in the record | 69.7 dB | 63.9 dB | 34.7 a vector at 384 channels |
| `SoftmaxRows` | none, sizes in the record | 59.3 dB | 48.2 dB | 33.5 a vector at 1,344 keys |
| `SoftmaxDown` | none, sizes in the record | 70.1 dB | 66.2 dB | 11.1 a vector at 1,344 keys |
| `Gelu` | none, size in the record | 85.2 dB over all 65,536 inputs | 68.3 dB | 12.5 a vector |
| `Transpose` | none, sizes in the record | exact | exact | 6.4 a vector |
| `ScaleAdd` | none, sizes in the record | 110.6 dB | not measured alone | 12.7 a vector |

- **Exactness** is signal against error, from the same rounded input in double precision. "Real activations" are those of a public music separation model, Demucs v4, on a song.
- A vector is 128 bytes, 64 numbers of 16 bits. Short rows cost more for each vector, because each row has work of its own: with 96 channels `LayerNorm` takes 65.4.
- The FFT was run at every size from 128 to 16,384 points, both ways: 125 to 150 dB. The test runs three of them.
- LLVM 18's V73 assembler accepts every packet of all nine.
- Packets are from PSC with all four groups of its planner (`HexagonPacketOptions.Groups` = 15) and the issue records that #85 added. Before #85 the inverse FFT took 257,210.

### Tensor order

Tiles of 32 rows, each made of blocks of 32 channels: 2,048 bytes a block, unsigned 16-bit with 32,768 for zero, two rows a vector. Word lane `j` is channel `j`, with the even row in its low half and the odd row in its high half. It is the order that the matrix unit reads and writes as two byte planes. The FFT has an order of its own, 32 signals side by side.

## Run the test

```powershell
pwsh -NoProfile -File transfer/hexagon-kernels/Test-Kernels.ps1
```

It needs PowerShell 7.4 and `qemu-hexagon` 8.2 or later (`qemu-user` on Debian and Ubuntu), and no SDK, compiler or phone. PSC builds its Hexagon faculty the first time, which takes a minute or two; after that the test takes a few seconds. Without QEMU it only checks that every kernel makes legal words, says so, and ends with 2.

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

**Not checked:** the real matrix instructions for a product with live weights, and what it costs to lay live weights out.

## A dilated convolution in tiles

A residual layer of 48 channels by 85,995 rows: convolution with kernel 3 and dilation 2, norm, GELU, convolution with kernel 1, norm with GLU, scale, residual. In one piece it needs far more than 8 MB. In 42 tiles its kernels touch **1.13 MB** at any time.

- **Tiles of 64 blocks of 32 rows** (2,048 rows). The convolution reads one block more on either side, which covers any dilation up to 32 for kernel 3.
- **A norm over all rows is two passes.** The first makes the convolution and each tile's sums and puts the result back in ordinary memory. When every tile is done, the sums become one gain and offset for each channel. The second pass applies them.
- **Rows past the end must be blank** after every convolution, or the sums are wrong and the next convolution reads rubbish.
- The second norm's sums need the first norm's result, so there are three passes over the tiles in all.

Result: 72.7 dB after the dilated convolution, 64.8 dB at the end of the layer. The convolutions and the numbers between the passes were stood in for by C, as above, and so were the copies that DMA would do.

## What PSC could still gain

Seen while packing these kernels. Nothing here has been changed.

- **No issue kind for permutes.** `vshuff`, `valign`, `valign-imm`, `vdeal-h`, `vlut16` and `vlut16-or` stand alone in a packet, and nothing moves past them. `Transpose` is made almost entirely of them.
- **`vsplat-h`** stands alone although `vsplat` doesn't.
- **Scalar floating point** (`sfadd`, `sfsub`, `sfmpy`, the conversions, `sfinvsqrta`) and the starts of loops stand alone.
- **Shifts by a vector of words** (`vasr-wv`, `vlsr-wv`, `vasl-wv`) have no issue record either. They were not needed here and so were not tried.

## Files

| File | |
|---|---|
| [Kernels.ps1](Kernels.ps1) | `StepList`, which writes steps, and `VectorKernels` |
| [Test-Kernels.ps1](Test-Kernels.ps1) | Builds the kernels with PSC, writes a small Hexagon program around each, runs it and compares |
| [techniques.md](techniques.md) | What eight open source projects and a paper do, with their commits and licences. Says what was read, what was calculated and what is a guess |

The kernels were written from published mathematics, from Kokoroku's kernels and from `techniques.md`. The other projects' sources were not opened by whoever wrote them.
