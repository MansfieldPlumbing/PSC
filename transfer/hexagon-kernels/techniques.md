# How open source projects use Hexagon: techniques

What eight public projects and one paper do on Hexagon's vector and matrix units, in plain English. Sections 1 to 5: attention, softmax, exponentials, GELU, LayerNorm, V73 against newer chips. Sections 6 to 12: convolution and tiling, 16-bit results, DMA, threads, the phone session, clocks and testing. Written December 24, 2026.

**This is one half of a clean room.** One reader opened the projects' sources and wrote this. Whoever builds from it works from this text only and leaves the sources closed, because some are under GPL. It has no code, no comments and no names from inside the projects. Worked examples use Demucs v4, a public music separation model whose attention has 8 heads of 48 channels over 1,344 and 2,688 positions.

**Most of it has not been tried here.** The section "Tried since" says which parts have been.

## Who read what

- **Reader:** wrote no kernels, and took nothing from the sources into this repository.
- **What is here:** methods, layouts, orders of work, hardware behaviour and measured figures, in the reader's own words. No code, no comments, no internal names, no constant tables. Every polynomial coefficient below was fitted by the reader for this report.
- **Marks:** **[read]** = seen in the project's source or its own notes. **[paper]** = from a published paper. **[calc]** = worked out or simulated by the reader. **[infer]** = the reader's judgement, not checked on a device.

| Project | Commit | Licence | Read for |
|---|---|---|---|
| llama.cpp, Hexagon backend (LC) | b3c4781 | MIT | attention, softmax, exp, GELU, norms, convolution, DMA, threads, session, clocks |
| Kengine (KE), image and music models on phones, v73 to v81 | 721b7ec | GPL-3.0 | attention, softmax, GELU, norms, image and audio decoders (convolution), DMA, session start |
| benzene (BZ), vision models on a v75 board | 93c6aa5 | MIT | attention, softmax, GELU table, norms, convolution, 8-bit results, session, its 700 line speed study |
| hexlib (HL), v75, mostly simulator | 11e6599 | MIT | softmax and norm kernels and their result sheets |
| hexkernels (HK), simulator | 9468abd | Apache-2.0 | 16-bit integer softmax, fp16 GELU |
| hexrt (HR), Snapdragon X, v73 | c5a4ebc | Apache-2.0 | status notes and voice benchmark report |
| roar (RO), speech to text app, v75 | a73eee6 | MIT | how an Android app carries and starts the DSP library. Its matrix unit helper file was not opened, because it was written from the Qualcomm manual named below |
| hexagon-v73-npu-llm (NL), 7+ Gen 3 tablet, v73, 4 MB VTCM | c272703 | MIT | device notes only |
| Paper: arXiv 2509.23324, attention on phone NPUs (P1) | v1 | public paper | exp table, speeds |

**Left out on purpose:**
- **Qualcomm's HMX manual.** It is on the public web, but its terms allow internal use only and bar using it to develop AI or software products. The reader opened a summary of it, saw those terms, and used nothing from it. Every matrix unit fact here was seen in an open source project.
- **htp-ops-lib**, the code behind P1: no licence, so only the paper was used. LC says its first matrix tile helpers came from there.
- Hexagon SDK files, and anything that needs the SDK's licence.

## The short answer

1. **Demucs's attention fits in VTCM one head at a time, uncut.** At 2688 x 2688 a head needs about 1.0 MB for Q, K and V in half precision, plus 172 KB for each row of score tiles. The running-maximum methods that language models need can be skipped. [calc]
2. **Swap the roles so softmax runs down the lanes.** Feed K as the activations and Q as the weights. Each lane is then one query, no sum has to cross lanes, and the matrix unit can do the final division for free while it writes its result. BZ does this. It is the arrangement to build first. [read, then infer]
3. **Fold log2(e) into the 1/sqrt(d) scale,** so softmax needs 2^x and not e^x. LC's attention, KE, BZ and P1 all do it. [read]
4. **A cubic is enough for 2^x.** A better polynomial changes nothing you can measure, because the 16-bit scores are the limit. [calc]
5. **GELU: use max(x, 0) minus a small even hump.** The hump is one table read, or a few cubic pieces. [read, calc]
6. **Half precision should work on v73.** P1 ran it on the 8 Gen 2, and NL runs the matrix unit on a 4 MB v73 chip. One project avoids it on the 8s Gen 3, on weak evidence: see "One claim about the 8s Gen 3" in section 1. A one-tile check at start-up settles it cheaply. [read, paper]
7. **Let the load address do dilation and stride,** and keep DMA rows under 64 KB on v73. Both are in sections 6 and 8. [read]
8. **Joining byte planes needs about two or three packets for 64 values, not eight,** if it is folded into the next pass. [calc]

## Tried since

Checked with `Test-Kernels.ps1` or with real activations, in QEMU's V73 user mode. That counts packets, not time, and has no matrix unit, so matrix steps were stood in for by the same whole-number sums in C.

| Claim | Result |
|---|---|
| Swapped attention (arrangement B) | **Holds.** Built in 16-bit integers. Softmax for a whole layer fell from 7.55 to 2.51 million packets, and the layer came out closer to the reference (67.4 against 64.3 dB). README.md has the recipe |
| Integer split of the exponent, cubic power | **Holds.** 66 to 70 dB on real and made-up scores. Coefficients of its own |
| Softmax in 6 to 9 packets a vector | **Not reached.** 11.1 with 1,344 keys, including the pass for the maximum. The sums and stores cost more than the count assumed |
| GELU as max(x, 0) minus a small hump | **Holds.** 64 straight pieces by `vlut16` in place of cubic pieces or `vgather`: worst error 0.00031, 12.5 packets a vector, no VTCM |
| One pass for mean and variance in 16-bit integers | **Holds.** 32-bit partial sums are exact |
| Two Newton steps are enough for 1/sqrt | Three used. It is once a row and doesn't show |
| Dilation by reading rows at an offset (way B) with a one-tile halo | **The arithmetic holds** in tiles of 64: 72.7 dB on a dilation 2 convolution of 85,995 frames. The matrix unit itself wasn't run |
| Everything on DMA, threads, clocks, sessions and speed | Not checked claim by claim. Whole programs have since run on a phone with copies and six threads: see the top of README.md |

## 1. Attention: a matrix product with two live inputs

### The tile, as four projects use it [read: LC, KE, BZ]

- A half precision tile is 32 x 32 values, 2 KB, 16 vectors, aligned to 2 KB, in VTCM.
- **Activation tile:** each vector holds two neighbouring rows, interleaved value by value, first pair in the first vector. Even lanes are the upper row, odd lanes the lower, and lanes 2c and 2c+1 are column c.
- **Weight tile:** the same memory pattern, where "row" means input channel and "column" means output channel. So two neighbouring input channels sit side by side for each output.
- Tiles that run along the inner (summed) dimension are stored back to back. One load can then take a run of them ("deep" loads). LC and BZ go up to **32 tiles, 1,024 inner values, for each load**. KE stops at 16.
- The accumulator keeps adding until the result is converted, so a longer inner dimension is several loads and one store.
- Before the store, a 256 byte block gives each output column its own scale. With 1.0 and zeros it just converts.

### What each of the two products needs

| Product | Activations | Weights | Work to lay out the live weights |
|---|---|---|---|
| Usual scores, Q times K transposed | Q, rows interleaved in pairs | K transposed | A real transpose |
| Usual output, P times V | softmax output, already in tile form | V, keys as input channels | Only the row-pair interleave, the same as an activation |
| Swapped scores, K times Q transposed | K, rows interleaved in pairs | Q transposed | A real transpose, of Q |
| Swapped output, V transposed times P transposed | V transposed | softmax output, already in tile form | A real transpose of V, and one on the way out |

**The transpose is cheap because pairs move together** [read: LC, KE, BZ]. Two neighbouring inner values stay side by side, so each row is 32-bit items, not 16-bit. Transposing 32 rows of 32 such items is five rounds of `vshuff` between vector pairs, with the distance doubling each round. That fills two tiles from 32 full vectors.

- Do it in registers. LC and KE both use shuffles as the main path and keep `vscatter` as the fallback. Scatter needs a release and a read back before another thread or the matrix unit may look at the result.
- With shuffles, KE still puts a `syncht` between the vector writes and the matrix read on another thread.
- From tile form (rows already interleaved), split the pairs again before the shuffles, or reorder pairs inside the 2 x 2 groups at the end.
- LC and KE spread this over the vector threads: each takes a range of key tiles.

### Which arrangement

**A. Usual way (LC, KE).** For each group of 32 queries: scores, softmax on the vector unit, then P times V.
- Good: K and V are laid out once for each head, then every query group is matrix work and softmax.
- Bad: a query's scores run across lanes. The maximum and the sum both need folding across lanes, for two queries that share each vector.

**B. Swapped (BZ).** Queries become the columns.
- Good: each vector of scores holds 32 queries for two keys. Maximum and sum run straight down, with no folding until one last step that joins two halves. **The 1/sum for each query goes into the output scale of the second product, so the vector unit never multiplies the probabilities by it.**
- Bad: V must be transposed as well, and the result comes out as value channels by queries and needs one transpose back. For Demucs that is 2 tiles for every 32 queries, against 84 tiles of softmax. [calc]
- **The reader would build B.** [infer]

**C. Running softmax over key blocks (LC).** Keys are taken in blocks that fit. For each query it keeps the largest score so far and the running sum. When a block raises the maximum, the old output is multiplied by 2^(old maximum minus new). LC does that rescale on the matrix unit: the 32 factors go on the diagonal of an otherwise empty tile, and "diagonal times old output" goes into the accumulator just before "new probabilities times V".
- Needed when keys don't fit in VTCM. Demucs's do, even on a 4 MB chip, so skip it. [calc]
- KE's other way for long inputs: a first pass over all blocks finds each row's maximum, then a second adds up. Exact, but the scores are computed twice.

### Sizes for Demucs [calc]

Eight heads of 48 channels, padded to 64 (two tiles).

| | 2688 keys | 1344 keys |
|---|---:|---:|
| Key tiles | 84 | 42 |
| K, V, each, one head | 344 KB | 172 KB |
| Scores for 32 queries | 172 KB (84 tiles) | 86 KB |
| Loads along the keys in the second product | 3 of 28 tiles | 2 (20 and 22) |

- Padding 48 to 64 wastes a quarter of the first product.
- All ten attention layers come to about 1.3 million tile products a chunk. P1 measured 12 TFLOPS in half precision on v75, about 184 million tile products a second, so roughly 7 ms. No v73 half precision figure was found.
- That leaves softmax as the long side. KE says the same of its own models on v73.

### Order of work [read: KE, BZ, LC]

1. Vector threads lay out K, V and Q for one head.
2. The matrix unit makes the scores for query group 0.
3. From then on three things overlap: softmax on group n by the vector threads, the output product for group n-1, and the scores for group n+1, both on the matrix unit. Three score buffers in rotation are enough (KE). LC uses two of everything.
4. When the matrix unit's owner thread is done early, it helps with softmax instead of waiting (KE).
5. Softmax work is handed out by a shared counter in small pieces, a pair of rows at a time, so a slow thread holds up nobody (KE).

### What went wrong for others [read]

- **Matrix output ran past its buffer.** KE saw about one block in 400 come out slightly wrong, because the store wrote beyond the buffer and touched the scores that softmax was working on. A gap of two tiles between score buffers cured it (0 in 2,000).
- **Odd numbers of tiles in the second product.** KE got results up to 80% off when keys were split into loads of 1 or 13 tiles, and now picks even counts. BZ and LC use other load settings and show no such limit. For 1344 keys, use 20 and 22 rather than 21 and 21 until it is tested.
- **Overflow before the division.** Unnormalised probabilities times V can pass 65,504, the half precision limit, with thousands of keys. KE hit it at 4,224 keys. v73 saturates silently, v79 and later give infinity. Scale down in the output block. Arrangement B avoids it, because the division happens there.
- **Scores past the range.** On v79 and later they come out infinite and "infinity minus infinity" spoils the row. v73 saturates at 65,504.
- **Moving one value from a vector to a scalar register stalls the pipeline.** KE saved 8 ms a block by never doing it in the row sums. LC bans it in inner loops.

### If half precision is not usable: the 8-bit way [read: KE, LC]

KE runs attention this way on chips that fail its half precision check. LC uses 8-bit products as its fast path on every chip.

**One claim about the 8s Gen 3, not a fact.** KE's README lists the 8s Gen 3 (SM8635) and the 8s Gen 4 as v73 chips on its "8-bit only" path, and says that some chips give wrong half precision products.

- **What the evidence is:** KE multiplies one 32 x 32 tile of small numbers at start-up, tries twice, and marks the chip if the error is over 10%. So it is a measurement and it concerns one plain matrix product. KE names no phone, firmware, build or error size, and the README doesn't say that the 8s Gen 3 result came from this check.
- **What speaks against it:** NL saw infinite results from matrix products on another 4 MB v73 chip (7+ Gen 3) and it was a software mistake in how LC scaled its inputs, since fixed. HR ran a speech model with half precision weights on a v73 laptop chip and got the same word error rate as on the CPU (2.5%), though it doesn't say which products ran in half precision.
- **What to do:** plan the chip as v73 with 4 MB of VTCM. Run the one-tile check there once and write the answer down.

The 8-bit way itself:

1. Each query row gets its own scale and becomes unsigned bytes around 128. Activation tiles are then 64 rows by 32 channels, 2 KB.
2. K transposed gets one scale for each key and becomes signed bytes. Weight tiles are 1 KB and group **four** inner channels, not two.
3. Before that, both sides go through the same fixed 32-point rotation built from plus and minus signs (a Walsh-Hadamard transform with some signs flipped). Products are unchanged, but single large values are spread out, so 8 bits lose less.
4. The sums come out as a high and a low byte plane. The vector unit joins them, multiplies by the two scales, and softmax runs as usual in half precision.
5. Probabilities become unsigned bytes with zero at 0, scaled so that the row's largest is 255. The row sum is applied after the second product.

Step 5 costs the most accuracy, see the 8-bit row in the table below.

## 2. Softmax and 2^x

### Method all of them share [read: LC, KE, BZ; paper: P1]

1. Multiply the scores by log2(e)/sqrt(d) while the matrix unit converts them. That costs nothing.
2. Find each query's maximum and subtract it. Everything is now 0 or below.
3. Split t = n + f into a whole part and a fraction.
4. 2^f by a short polynomial, then add n to the exponent bits.
5. Clamp t at the bottom first, or the exponent goes negative and wraps to garbage.
6. Sum in **32 bits**, take one reciprocal for each query, multiply.

**A shortcut from BZ:** the maximum need not be subtracted exactly. Round it to a whole number, add one, and take that off the exponent n, as an integer. The probabilities are then 1.4 to 2.8 times too small for a whole query, and dividing by the sum puts that right. It saves the float subtraction for every score. [read]

### Splitting t without leaving 16-bit integers [read: KE; also LC on v81]

A half precision number with 10 added to its exponent is 1,024 times larger. Convert that to a 16-bit integer and the result is t in fixed point with 10 fraction bits. The low 10 bits are f, and the rest is n, already sitting where half precision keeps its exponent. The polynomial then runs in 16-bit fixed point (`vmpy` with rounding and saturation), and its result is the mantissa. Adding the two parts gives the finished half precision number, with no conversions in between.

- Three multiplies for a cubic, about 15 vector operations in all for 64 scores, by the reader's count, without the sum.
- **This suits Demucs well:** if the scores are already 16-bit integers with 10 fraction bits, the first two steps disappear and nothing needs floating point. It can then be checked in the integer-only simulator. [infer]

### How accurate does 2^f have to be? [calc]

Best fits by the reader, constant term held at exactly 1, largest relative error:

| Degree | f from 0 to 1 | Coefficients of f, f^2, ... | f from -0.5 to 0.5 | Coefficients of f, f^2, ... |
|---|---:|---|---:|---|
| 2 | 0.21% | 0.66596, 0.32993 | 0.20% | 0.70294, 0.23986 |
| 3 | 0.0086% | 0.69512, 0.22764, 0.07707 | 0.010% | 0.69328, 0.24221, 0.05501 |
| 4 | 0.0003% | 0.693045, 0.241280, 0.052242, 0.013427 | 0.0003% | 0.693124, 0.240241, 0.055906, 0.009583 |

The step between neighbouring half precision numbers is 0.05 to 0.1%, so a cubic is already finer. KE and BZ use cubics. LC's v73 path uses degree 6, which buys nothing here.

What reaches the output, simulated with 2,688 keys, 256 queries, 48 channels and random scores (not Demucs data), against double precision:

| Softmax | Mild scores | Medium | Sharp |
|---|---:|---:|---:|
| Half precision scores, exact exp | 92.9 dB | 52.4 dB | 56.0 dB |
| The same, probabilities made 2^8 larger | 92.9 | **65.6** | 56.3 |
| The same, but cubic | 92.8 | 65.7 | 56.3 |
| The same, but quadratic | 85.0 | 65.2 | 56.3 |
| Half precision used for the **sum** | **61.7** | 51.7 | 54.7 |
| 16-bit integer scores, 10 fraction bits, 15-bit result, cubic | **101.0** | 65.5 | **78.3** |
| 8-bit probabilities | 64.3 | **32.1** | 46.9 |

"Mild, medium, sharp" are normal scores with spreads of 1, 3 and 8.

- **Make the probabilities 2^8 or so too large, then take it out again.** Half precision runs out near 2^-14. With thousands of keys, many small shares add up, and dropping them costs 13 dB in the medium case. KE found this at 5,120 keys, where it doubled its attention error. KE stores them 2^8 too large. BZ works 2^12 too large and scales back before storing, which leans on numbers below 2^-14 surviving.
- **Integer scores win when scores are large,** because half precision loses fraction bits as numbers grow. After the subtraction the range must reach below -17, so that whatever is clamped comes out as zero. With 11 fraction bits it stops at -16, and values that should vanish pile up as the smallest number instead (28 dB in the sharp case).
- **Never sum in 16-bit float.** KE and HL both warn of it.

### Where the sum and the division can go [read]

| Way | Cost on the vector unit | Seen in |
|---|---|---|
| Sum with a widening multiply-add, multiply every probability by 1/sum | Highest | LC's plain softmax |
| Sum on the vector unit, apply 1/sum once to the finished output rows | Middle | LC and KE attention |
| **Let the matrix unit sum:** put a tile of ones beside V. The extra output column is the row sum, added at full accumulator width | Lowest for arrangement A. KE says the sum had been a third of softmax's work | KE |
| **1/sum in the output scale block** of the second product | Sum stays, division is free | BZ, arrangement B |

The ones column costs a whole extra tile column: half as much again on the second product when a head is 64 wide. KE has a switch to go back to vector sums for heads of 64, which is Demucs's size, for that reason. [read]

### Table instead of polynomial [paper: P1]

- After the subtraction every score is 0 or below, so only 32,768 of the 65,536 half precision inputs can occur. A table of 2-byte results is 64 KB, 0.8% of VTCM. Shift the input bits left by one, which drops the sign, and use them as the byte offset for `vgather`.
- P1 measured 1.26 to 2.19 times faster than 32-bit exp, and at most 1.60 times faster than a half precision polynomial.
- **What goes wrong:** `vgather` takes 24 to 48 packets to come back on v75, so several must be in flight. It also uses VTCM bandwidth that the matrix unit wants.
- KE and LC, which are newer, kept polynomials. With the integer split above, the polynomial is probably as fast. [infer]

### What it might cost [calc, infer]

A chunk has about 332 million scores, 5.2 million vectors of 64. KE's method is about 15 operations for the exponential, plus a load and a maximum in the first pass and a store. At two to three operations a packet that is **6 to 9 packets**, or 31 to 47 million for a chunk. Work on eight vectors at once, as KE and BZ do, because each step waits for the one before it.

### If something looks wrong

- Off by a factor for whole rows: the reciprocal. Two Newton steps from the usual bit-trick start leave 0.02% (KE), three leave float accuracy.
- An older version of LC's half precision 2^x had one wrong coefficient, off by 262% at some inputs. HL found it by comparing with a slow reference. The version read here has it fixed. Check every 16-bit input against a slow reference: there are only 65,536.

## 3. GELU

Demucs uses the exact form, x times the normal distribution's cumulative function.

### The even hump [read: BZ; maths standard]

For any x, GELU(x) = max(x, 0) - h(|x|), where h(a) = a times the normal tail beyond a. h is at most 0.170, at a = 0.752, and is gone soon after: 0.00013 at 4, 0.0000014 at 5. So a kernel needs only h, over a short range, for positive inputs. Relative error for large x comes for free, because max(x, 0) is exact.

### Ways to get h

| Way | Error in GELU | Cost for 64 values | Notes |
|---|---|---|---|
| **Table over every half precision magnitude, `vgather`** (BZ) | Rounding only | 1 gather, 1 maximum, 1 add | 64 KB in VTCM. The input bits shifted left once are the offset |
| **Same table for 16-bit integers** | 0.00005 with 32K entries over 0 to 6 | One multiply more, to bring x to the table's fixed scale | [calc] Nearest entry, no interpolation |
| **Cubic pieces with `vlut4` and `vmpa`** | See below | Integer only, no gather, no VTCM | [infer] LC uses these instructions for a reciprocal: four entries picked by the top two bits of the input, for each coefficient. Eight pieces take two lookups and a select |
| Tanh form, one odd polynomial in 32 bits (KE) | 0.00047, from the tanh form itself | About 20 operations for each half | Clamps at 4.5. Eight coefficients |
| Exact form by the classic rational fit with exp and reciprocal (LC) | About 0.0000001 | Highest: an exponential, a reciprocal and five more steps, twice | Abramowitz and Stegun 7.1.26. Use as the reference |
| x times sigmoid of 1.702 x (LC) | 0.020 | One sigmoid | **Too rough for audio** |

Cubic pieces of equal width for h, worst error [calc]:

| Pieces | 0 to 4 | 0 to 5 | 0 to 6 |
|---|---:|---:|---:|
| 4 | 0.00027 | 0.00045 | 0.00046 |
| 8 | 0.00013 | 0.00006 | 0.00011 |
| 16 | 0.00013 | 0.000005 | 0.000009 |

Past the range, use h = 0. That alone is the 0.00013 in the "0 to 4" column. A 16-bit number that covers -8 to 8 moves in steps of 0.00024, so **eight cubic pieces over 0 to 5 are finer than the storage**.

- The tanh form differs from the exact one by up to 0.00047, at x near 2.7. That is about 66 dB below 1. Use the exact form's h. A table or pieces cost the same either way.
- Fuse GELU with the norm in front of it, as `NormGlu` in `Kernels.ps1` does for GLU: multiply by a run-time scale that brings x to the table's fixed scale, then h, then the maximum and the subtraction. [infer]
- `vgather` needs the table and the destination in VTCM, and the table inside the region it is told. Start several gathers before reading the first. BZ issues it straight into the output buffer, then adds max(x, 0) to what arrived.

## 4. LayerNorm and mean and variance

### Method [read: LC, KE, BZ, HL]

1. Sum x and x squared in 32 bits, across channels, for each frame.
2. Variance as mean of squares minus square of the mean (LC, KE), or a second pass over x minus the mean (BZ).
3. Add epsilon, one reciprocal square root for each frame, then multiply and add.

- **One pass or two?** Mean of squares minus squared mean loses digits when the mean is large against the spread. BZ takes the second pass. With 16-bit integers and exact 64-bit sums, as in Kokoroku's moments kernel, one pass has no such loss. [calc]
- **Reciprocal square root:** the usual bit-trick start, then Newton steps. After one step 0.17% is left, a scale error on the whole frame, and KE measured four times the error of half precision alone because of it. After two about 0.0005%. LC does three. It runs once a frame, so two or three cost nothing that shows.
- **Across lanes or down them?** Demucs's 26 LayerNorms run over 384 channels for each frame. In tile form a vector holds 2 frames by 32 channels, so the sum folds across lanes once a frame: five rotate-and-add steps (KE). If the data is stored with 32 or 64 frames side by side instead, sums run straight down 384 vectors and nothing folds. BZ has a version of that kind for small channel counts. [read, infer]
- **Do four row pairs at a time** in memory order, so that each 512 byte piece is read once (KE).
- **Write the result straight into the matrix unit's input tiles.** KE and LC both fuse the norm with the linear layer after it, so the normalised tensor never exists on its own.
- **Finish the horizontal sum in vector registers.** HL compared two kernels that differed mainly in this: rotate-and-add took 2,231 cycles, storing and adding in a scalar loop 10,498 (8 rows of 128, simulator).
- **Rounding on v73:** half precision arithmetic there goes through Qualcomm's internal format, which cuts low bits off instead of rounding. The small pull towards zero added up over a block to four times half precision's own error, until KE did products and sums in the 32-bit form and rounded once. For Demucs, 16-bit integers with rounding shifts avoid it. [read, infer]

## 5. v73 against newer chips

| | v73 | v79 and later |
|---|---|---|
| 32-bit float add and multiply | Only through the internal format, then a conversion | Direct |
| Too large for half precision | Saturates at 65,504 | Infinity |
| Internal-format values between instructions | May be carried and paired freely | Must be converted first, moving a register loses bits |
| Vector threads worth using (KE) | 4 | 7 or 8 |

Any figure from v75 or later in this report is a guide for v73, not a promise.

## 6. Convolution on the matrix unit

### Every project turns it into a matrix product [read: LC, KE, BZ]

- Rows are output positions (frames, or pixels). The inner size K is **taps x input channels**. Columns are output channels.
- Dilation, stride and padding change only which input positions fill K. The matrix loop never knows about them.
- So the whole question is how K gets filled. Three ways were seen.

| Way | How | Good for | Cost |
|---|---|---|---|
| **A. Copy the taps side by side** (KE, BZ, and most of LC) | For 32 output frames, write the tile of tap 1, then of tap 2, and so on | Anything: any dilation, stride, padding | Vector work and VTCM grow with the number of taps |
| **B. Slide over one copy** (LC) | Each frame is stored once. A matrix read may start at any of the 32 rows inside a tile and carries on into the next tile. Each tap is one read at a different start | Stride 1, any dilation. Several taps on many channels | One read instruction per tap and per 32 channels, instead of one long read of up to 32 tiles |
| **C. Swap the roles** (LC's general path) | The **kernel** goes in as activations and the **input** as weights | Input stored plane by plane, which is Demucs's native form | One shuffle for each two K rows, for each 32 frames |

**Way B in detail.** LC tries it first and falls back when stride isn't 1 or VTCM is too small.
- The address of the read holds the tile and the row inside it. Tap offsets are worked out once and the same short list serves every output tile.
- The halo costs little: (span of the taps in frames) / 32, plus one tile. For kernel 3 with dilation 2 that is one extra tile in front of a run of hundreds.
- It works only when the last frame of one tile is followed by the first frame of the next, so the run must be one unbroken line of tiles.
- For a picture, LC pads each line and lays the lines end to end, and a tap on another line is just a larger offset.
- When a line is short (under 64) and channels are few, it folds the taps along the line into the channel side.

**Way C in detail.** This may suit Demucs best, because nothing has to be transposed. [infer]
- A weight tile holds two inner rows interleaved, by 32 columns. If columns are frames, then one inner row is just 32 neighbouring frames of one input channel.
- So filling K means: for each channel and each tap, one unaligned vector load at (start + tap x dilation), and one shuffle to interleave two of them. **Dilation is only a different load address.** For stride, take every second or fourth value.
- The kernel tiles are made once and stay.
- The result comes out as 2 output channels by 32 frames in a vector. One deal gives planes again.
- With 8-bit data the same idea holds with four inner rows in place of two.

### Stride and transposed convolution [read: KE, BZ]

- **Stride:** make activation rows only for the output frames that are kept. KE's result matched "do every frame, then drop" bit for bit.
- **Transposed, kernel 2s, stride s** (Demucs: 8 and 4): split it into s separate products. Each has two taps, this frame and the one before, and its own weights. Then interleave the s results in time. KE's audio decoder does this for strides from 2 to 6.
- KE interleaves one value at a time in scalar code. Two vector shuffles do four phases better: phases 0 with 2 and 1 with 3, then those two results. [infer]
- Trimming at the ends is a shift of where the output starts, folded into the interleave.

### Padding and odd sizes [read]

- Pad K to 32 channels, never fall back to vectors for a narrow layer. HR padded a K of 9 up to 32 and swapped the roles, so that a first convolution could use the matrix unit: 248 ms became 2 ms. Padding attention lengths to a multiple of 32 made that product 11 times faster.
- Frames past the real end must be set to zero after **every** convolution, or the next one reads rubbish where the model expects zero padding (KE).
- The last tile usually has fewer than 32 real channels. LC tells the matrix unit to stop after the real ones, in steps of 8.

### Too wide for VTCM [read]

- Split K, not the output. KE cut a 9 tap layer with 960 to 2560 channels into three products of 3 taps and added them up. With all nine taps, one block of weights took 5.8 MB of VTCM with its double buffer. That left room for a single input tile, so all weights had to be fetched again 32 times.
- If two or more inner pieces are used, each piece adds into the same output.

## 7. Tiling when data doesn't fit VTCM

**None of these projects chains several layers through VTCM with halos.** Each layer reads from ordinary memory (DDR) and writes back to it, with DMA and vector work overlapped. That is worth knowing before building anything cleverer. [read: LC, KE, BZ]

- A 16.5 MB tensor takes 0.3 to 0.4 ms to move one way at 40 to 59 GB/s. If all of Demucs's 160 heavy steps moved 16 MB, that would be about 50 ms a chunk, mostly behind other work. [calc]

### The order of loops [read: LC, KE]

1. **Outside:** blocks of output channels. Their weights are laid out once and stay in VTCM.
2. **Inside:** chunks of output frames.
3. **Two buffers** for the input tiles and two for the results. While the matrix unit works on chunk n, vector threads unpack n - 1 and pack n + 1.
4. The very first chunk is packed alone and the very last unpacked alone.

If all weights fit, there is one outer turn and the input is packed once. If they don't, the input is packed again for each block, so take the largest weight block that still leaves room for a decent chunk.

### Picking the sizes [read: LC]

- LC works the plan out on the phone's CPU, before the call. It lists the plans that fit and takes the cheapest by a simple time formula. The DSP only follows it.
- **The costs LC measured on v81,** useful as a first guess: 71 ns to pack one tile, 89 ns for each DMA request plus 11 ns for each row in it, 7.6 microseconds for each chunk, 0.25 microseconds to unpack a tile.
- What follows from them: a chunk under about 100 tiles is mostly overhead, and short DMA rows waste the bus. A 256 byte row moves at about 23 GB/s, a 2 KB row at the full rate. [calc]
- LC caps a chunk at 512 tiles in way B and 64 in way C. It also tries chunk sizes that divide evenly among the threads.
- When a plan doesn't fit, shrink in this order: frames in a chunk, then output channels in a block, then the per-thread buffers.

### For Demucs [calc]

| Layer | Whole input | A chunk of 512 tiles | Halo |
|---|---:|---:|---|
| Time branch, first level: 85,995 frames | 2,688 tiles for each 32 channels, 5.5 MB in half precision | 16,384 frames, 1 MB a buffer | 1 or 2 tiles |
| Second level: 21,499 frames | 672 tiles, 1.4 MB | needs none for 32 channels | |
| Third and fourth | 168 and 42 tiles | none | |

So only the first time level, and the wide halves of the second, need chunks along time. The narrow tensor kept for the norm (6 channels) is small in any layout.

- **GroupNorm over the whole chunk:** KE takes a pass for the sums and a second to normalise, scale, shift and activate in one go. Each thread keeps its own sums in double precision and adds them at the end, under a lock that sleeps. A spinning lock can hang everybody there, because this system doesn't share time between threads of equal rank.
- **Both passes read from DDR.** Asking the cache for the next 8 KB ahead of time halved them in KE (1,327 to 664 ms for a large picture, v81).

## 8. Turning matrix results into 16-bit or float

The matrix unit adds in 32 bits but writes bytes (or half precision). Four ways were seen. [read]

| Way | Writes | Range planning | Seen in |
|---|---|---|---|
| **Two byte planes**, high and low, from one sum | 2 | Yes, a scale for each output channel | LC, KE |
| **Four byte planes**, the whole 32-bit sum | 4 | None | BZ |
| **One byte, clamped** | 1 | Yes | BZ, for 8-bit networks |
| **Half precision directly** | 1 | Only against overflow | LC, KE, BZ |

**How several planes come from one sum.** The store can either clear the sum or keep it. Store once with one output setting and keep, load the next setting, store again. Each setting shifts by 8 more bits.

**Choosing the scale for two planes (LC).**
1. For each output channel, add up the absolute values of its 8-bit weights. Times 127 (or 255 for data that starts at 0) that is the largest sum possible.
2. Take the smallest power of two that brings it into 16 bits. Nothing can overflow then, whatever the input.
3. Add half a step before the shift, so the cut rounds to nearest. Without it every value leans down.
4. The same added number also removes the offset of the unsigned input (128 x the sum of the weights) and centres the result at 32,768.
5. Remember the power of two for each channel and put it into the scale of the next step.

**Joining the planes** is a byte interleave of the high and low planes, which gives 16-bit values in order. No multiplication is needed.

- For 64 values: half an interleave, one flip of the top bit to make it signed, one multiply by a scale. With a load and a store that is about 5 instructions, 2 or 3 packets. [calc]
- **It can nearly vanish.** Leave out the flip and let the next pass subtract 32,768 with its mean. Multiply by one combined scale (power of two x norm x layer scale). Then only the interleave is left, as part of the norm or GELU pass. [infer]
- In tile order four frames share a vector, 32 channels each. Interleaved, that is two frames a vector. If the next step wants planes, way C above avoids the transpose.

**Half precision out (LC).** To be safe from overflow, take the largest weight of the output channel block times K, take the next power of two above it, and divide by that in the output setting. Multiply it back afterwards in 32 bits. LC needs this for any weights, KE only watches known trouble spots.

**Which to use for Demucs:** two planes for convolutions with known weights, as Kokoroku does. Four planes only where the range isn't known in advance. Half precision inside attention. [infer]

**Scales that are only known at run time (BZ).** For 8-bit input made from float data, BZ finds the largest magnitude of each input pixel once, in its own pass. Each output pixel's scale is then the largest among the pixels its taps touch, a few scalar comparisons. The big tile loop never searches for a maximum.

## 9. DMA

### The engine [read: LC, KE, BZ]

- Each vector thread has its own queue. A request is a small record in memory: a next pointer, sizes, flags, addresses. New records are linked to the last one (`dmlink`), and a poll (`dmpoll`) keeps the engine moving while you wait.
- Requests in a queue finish in order. LC leans on this: its buffers are passed around through the queue itself.
- **On v73 the two-dimensional form has 16-bit fields:** row length, number of rows and both strides stay at or below 65,535. From v75 the lengths and strides have 24 bits. A plain one-piece copy goes up to 16 MB on all of them.
- **This bites Demucs.** The first time level stored plane by plane has 171,990 bytes from one channel to the next, too far for one v73 request. Store that tensor in blocks (32 or 64 frames of all channels together), or send one plain request for each channel. The second level, 42,998 bytes, fits. [calc]
- Mark the VTCM side as going around the cache.

### Mistakes others made [read]

- **Reading the "done" flag from the cache.** The engine writes it in memory, the cache keeps the old line. KE's matrix unit started on weights that hadn't arrived. Throw the cache line away before each look.
- **Reading stale source data.** KE first let the engine read around the cache. Data the CPU had just written was still in a cache, and pictures changed from run to run. KE now reads the source through the cache. LC reads around it and cleans the cache by hand. Pick one rule and keep it.
- **Records on the stack.** The engine follows pointers after the function has returned. Keep records in fixed memory, 64 byte aligned.
- **Order of writes.** The record must be fully in memory before it is linked. All three use a release instruction on it first.
- **Page alignment (4 KB) for buffers in DDR.** It slowed a layer by 11% on v75, and DMA read time rose 63%. Align to 128 bytes and no more (BZ).

### Double buffering [read: LC]

1. Queue two empty output requests, which only carry the addresses of the two output buffers.
2. Queue the input for piece 1 and piece 2.
3. Loop: take a free output buffer from the queue, wait for the next input, compute, queue the output, queue the input for the piece after next into the buffer just used.
4. At the end wait for everything.

Every piece must push the same number of requests, or the order slips. Where there is nothing to load, push an empty one.

### When it pays [read: BZ, KE]

- For activations, copying into VTCM first loses for units up to 16 KB, breaks even at 24 to 64 KB, and gains above that. Below it, read from DDR with a cache prefetch.
- For weights it is always worth it, since the matrix unit needs VTCM anyway. On v73 it made KE's block 2.8% faster than copying with vectors. One copier was as good as two, because memory is the limit.
- The cache prefetch instruction also has a 16-bit stride. Long rows need the one-dimensional form (BZ).
- Speeds: over 60 GB/s by DMA on v75 against 26 for one vector thread (P1), 58.7 on a v73 laptop chip (HR). No figure for the 8 Gen 2 was found.

## 10. Threads, and matrix and vector work side by side

- **Vector threads on v73: four.** More than that only wait for each other (KE, BZ).
- **One thread owns the matrix unit** (LC, BZ). It takes jobs from a small ring. The lock belongs to the thread, so it must take the lock itself. In KE the main thread does this and also hands out vector work.
- **Finish the writes before saying "done".** LC waits for the matrix unit's stores to land (`syncht`) before it signals. Without it, vector threads could read old tiles.
- **How to wait depends on the chip.** On v73 KE found the system's own token cheaper than spinning. On v81 waking up took 40 microseconds and spinning won. Try both on the phone.
- **Hand out small pieces by a shared counter** rather than fixed shares. It evens out threads that get interrupted.
- **Give up the vector unit before sleeping** (LC). A sleeping thread that holds it blocks others.
- LC gives worker threads 16 KB of stack. Larger scratch lives elsewhere.
- Keep the thread pool alive between calls. The first use costs 0.6 to 1.4 ms (BZ).

**Who does what, for one convolution** [read, then infer for Demucs]

| Time | Matrix unit | Four vector threads | DMA |
|---|---|---|---|
| 1 | | Pack input 1 | Weights 1, input 2 |
| 2 | Chunk 1 | Pack input 2 | Weights 2, input 3 |
| 3 | Chunk 2 | Unpack 1 (with norm or GELU), pack 3 | Result 1 out, input 4 |

- Demucs is limited by vector work, and its matrix share is about a fifth of it. So the matrix unit will wait and that is fine. Don't spend VTCM on a third buffer to keep it busy. Spend it on longer vector runs.
- Let the thread that would idle start loading the **next** layer's weights. BZ gained 2.2% over a norm and the layer after it. Time the two layers together, because the norm alone looks slower.
- **Judge vector code by its vector packets,** not all packets. In BZ, 6% fewer packets with 3% more vector packets ran slower, as four threads share the vector hardware.

## 11. Keeping one session open from an Android app

### Getting in [read: LC, KE, RO]

1. The app's manifest names the vendor library `libcdsprpc.so` as a native library it uses, marked not required. Without that line Android won't lend it. No root and no signed DSP code is needed.
2. Ask for an **unsigned** session before opening it.
3. Put the DSP library in the app's assets, not beside its normal native libraries. On first start copy it to the app's private folder. RO writes a temporary file, checks its hash, then renames it, and repeats this after an app update.
4. Tell the RPC layer that folder, by its own call or by the search path variable set before the first load. KE adds the vendor's folders after it.
5. Open once, and keep the handle for the life of the engine.
6. Ask for the low latency mode on that handle.

### Keeping it warm [read]

- **Start call:** clocks, vector and matrix power, VTCM, thread pool. **Stop call:** all of it back.
- KE first did this in every call. The clock request alone cost about 0.28 ms, and mapping large scratch buffers for each call cost a third of 20 ms. Now scratch lives on the DSP side and clocks are asked for once.
- A bare round trip is 121 microseconds on a v73 laptop chip (HR). Demucs makes one call for each 5.85 s chunk, so call overhead isn't a concern. Setup inside the call is. [calc]
- LC goes further, with a command queue in shared memory. The DSP looks at it every 0.1 ms and gives up after 10 ms of nothing. Demucs doesn't need that.
- **Share VTCM politely.** LC takes it when work arrives and gives it back when idle. It also lowers its own claim after taking it, so that the system tells it when another app wants it, and it lets go between jobs. Between two chunks is the natural place.
- **Growing memory on the DSP stops everything** for 1 to 2.5 ms each time, since it has to ask Android (BZ). Reserve all of it at the start.
- **Address space is 4 GB for a session.** Several live sessions on one phone can also run out of room for big mappings (HR). Demucs's weights are small, so one mapping is enough.
- **Warm up once in the background** after loading, on silence, so the first song doesn't pay for it (RO).
- **Have a way back.** RO tries the DSP, then the GPU, then the CPU, and remembers when a route has crashed.

### Clocks and power [read: LC, KE, BZ]

| Setting | What they ask for |
|---|---|
| Kind of client | Compute |
| Core and memory bus | Lowest, highest and target all at the top step |
| Automatic scaling | Off (LC's burst mode, BZ). KE leaves it on in "performance" mode with the same limits |
| Sleep | Not allowed while working |
| Vector unit | Power on |
| Matrix unit | Power on. **On v73 it has no clock of its own** and follows the core |
| Matrix clock, v75 and later | A separate request, top step. KE notes that without it the unit runs at its slowest |

- LC also offers gentler steps. For a song of three minutes that takes about six seconds, burst is right. For a whole album, try one step down and watch the heat. [infer]
- Give the clocks back when the queue of songs is empty, not between chunks.
- Read the clock inside the call and log it with every timing. BZ got steady numbers only after locking it.

## 12. Testing without a phone

- **A lead for the matrix unit:** BZ contains a translator (MIT) that turns a finished v75 DSP library into a PC program, matrix unit and half precision vectors included. Its author says that all 11 of its models match the board bit for bit. QEMU can't do either. It was not tried, its v73 behaviour is unknown, and where its matrix unit knowledge came from isn't stated. To keep the clean room, run it as a black box and leave its source closed.
- Check a kernel in pieces against a slow reference: all 65,536 inputs for anything with one 16-bit input.
- Compare results bit for bit before comparing times (BZ). Several of its "faster" versions were different programs.
- Times move by 0.5 to 2% when only the memory addresses change (BZ). Don't chase differences that small.

## What wasn't found

- No open project runs Demucs, or any music separation, on Hexagon. KE's audio decoder is the closest relative.
- No half precision matrix speed for v73, and no DMA speed for the 8 Gen 2.
- No open project that keeps 16-bit activations through a whole convolution network on the matrix unit. Kokoroku is ahead there. HR's Kokoro vocoder uses 8-bit ones, and 16-bit only at the end, through Qualcomm's runtime.
- hexagon-mlir (BSD-3-Clause), XNNPACK and MNN were cloned but not read. They looked less useful than the projects above.
