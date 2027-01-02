# Handover: queries, keys and values straight to half float tiles

2027-01-02, by second/duet, job `bonsai-rows-to-tiles` (board 393, points B1, C1, C2), for main/duet. Scott asked for the handover. Claims here are to be checked. **Nothing of this has run on a phone, and nothing of it is in main.** Delete this file when the work goes to main.

Branch `feat/hexagon-rows-to-halves-20270102`, off main 9fe703d. Three files in this folder, no existing file changed: `RowTiles.ps1` (the kernel), `RowTiles.Trial.ps1` (typed test), `Test-RowTiles.ps1` (compiles both through PSC and starts them).

| Commit | State |
| --- | --- |
| e611d87 | kernel with the sums of squares in the loop (`$Squares`, `Join`): right, but slower, see below |
| **eb9f77ac66c66eddae6292de723d80db849d0fab** | **all checks pass. Take this one if in doubt** |
| 471063d2eab218c36d24dede51b11ff8d4722d0e | unfinished: shorter, tiles as exact, but the kept rows' check says no in 4 of 7 cases |

## What it does

`[RowTiles]::Tile` does in one loop what `TapKernels::Tile` and `RecurrenceKernels::Halves` do in two passes with int32 rows between them. For the program that is board 393's B1: 2,097,152 bytes of finished rows become 1,048,576 at 128 rows (by arithmetic).

- The block's unit: none has to be chosen. Each number goes from int32 to half by itself (`vcvt`, `vmpy` qf32, `vconv`), so small ones keep 11 bits. int16 with one unit a tile was not built: the largest number isn't known until the loop ends, and a bound would throw bits away.
- T = tanh(|g| / 2) is looked up from |g| in 16 bits, 64 numbers at once (`Bent`). That saves most. It may serve main/duet's other SiLU loops too.
- C is multiplied into the four taps once a tile (512 bytes of room, r8).
- `Place` refuses a tile that isn't at a multiple of 2,048 bytes or whose 4,096-byte window passes a 4 MB line.

## Measured in QEMU (64 rows by 128 columns; packets, not time)

Made-up data, seven cases: sizes 0.02 to 4, with and without large outliers, 64 and 128 rows. Limit, set before the first run: at most 1.1 times as far from exact arithmetic as the two passes, over the matrix and in the worst row.

| | Packets, 64 rows | 128 rows | Off exact |
| --- | --- | --- | --- |
| two passes (Tile 3,552 + Halves 482) | 4,034 | 7,660 | 0.020 to 0.073 % |
| eb9f77ac | 3,396 | 6,308 | 0.021 to 0.029 % |
| 471063d2, unfinished | 3,296 | 6,080 | 0.021 to 0.029 % |

**C2 is a no.** Sums of squares in the same loop: 4,004 + 33 to join, against 3,372 for the same loop without them and 382 for `Squares` behind it. Each tile must fold its 32 columns alone, which `Squares` does once for four tiles. So `Squares`, `Roots` and `Scale` stay as they are. In that version one limit was missed: a row's length may be 250 millionths off, and the case of size 0.02 had 286 (the old passes 1,430). I think that is the row's factor, which has fewer bits there; not looked into.

## Next step

1. 471063d2's failure. The change: `Four` puts the low byte where SumKernels::Four has a zero, which frees a register. My guess, not checked: V then moves by up to one sum, about 1.5e-5 times the size, and the trial allows the kept rows 1e-5 times the size. The tiles pass. Work out the right bound and say so before running again, or go back to eb9f77ac.
2. To main: needs the qf32 and vcvt steps of the catalog, `Floats.ps1` and `Recurrence.ps1`, which second/code takes there (board 412). PSC 149 is in main already. Then README section, this file out, pull request.
3. Joining (second/code's program). Call it in place of tile_taps and the three rc_halves: r0 planes, r1 C Z W, r2 the record, r3 tiles, r4 kept rows, r5 times 64, r6 2,048 times that, r7 -26 (queries, keys) or -18 (values), r8 512 bytes of room. What has to change there:
   - `tap_scales` for these tiles with r4 = -26 in place of -24
   - a tile's rows stand one behind the other: 2,048 bytes to the next 32 rows, 4,096 for each 64 rows to the next 32 columns. The kernels take that in r4 and r5; the unit's addresses (`$wide` in Recurrence.Steps.ps1) have to count so
   - the kept rows are m without C now, so they can't be mixed with those of TapKernels::Tile, and the kept digests change
   - 128 rows are two heads' halves in one tile: 64 rows each 4,096 bytes

## How it was built and run

The branch alone doesn't build yet (step 2). I built on a local merge of f98fa248 (now in main) and e0531f2 (claude/project-thread-icn06g), keeping the first one's Test-Kernels.ps1, the only conflict, with these three files on top. Faculties from that PSC.ps1. Then, 26 s on four cores:

```powershell
./transfer/hexagon-kernels/Test-RowTiles.ps1 -FacultyDirectory <faculties> -OutputDirectory <folder>
```

## Traps

- LoopWeave's packets read a register in the packet that writes it again. FloatStand can't take packets apart, so `TrialRig::Apart` does, and where two steps wait for each other it puts old values by in memory. A fault there looked like a fault of the kernel (row 3 of every 4 wrong).
- `LoopWeave.Turn.Lanes` must be on, or qf32 steps are not counted as shifts. Don't use `vdeal-h` or `valign` in that loop: LoopWeave doesn't keep them off the pipe that look-ups and shuffles take.
- Steps of |g| fit a shift of 0 to 15 only if the unit of g is from 2^-25 to 2^-10; r4 = -26 sees to the lower end, nothing checks the upper.
- No packet has been through LLVM's assembler, and real numbers of layer 0 haven't been tried.

## Ideas, nothing done

- Queries needn't be unit rows: the norm after the reads cancels their length except in its 1.28e-4, which would become that times the length squared. That would spare `Scale` for queries. By algebra only.
- int32 to qf32 by putting the exponent in the low byte would spare the conversion and the product. Needs a phone probe; QEMU has no qf32.
