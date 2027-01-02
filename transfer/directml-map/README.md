# DirectML calls on Hexagon, Adreno, SPIR-V and DirectX 12

Tables that say what each DirectML call of a model becomes on another chip, a lookup that reads them, and two real graphs to try it on. Write a model once against DirectML, then ask which kernels it needs elsewhere, which of them exist and which are missing.

**A row says that a kernel fits a call's shape and layout. Demucs has run whole in a simulator with these kernels, chained by hand and not by this lookup. An earlier build of it ran on a OnePlus 11 on December 25, 2026, with the same numbers.**

## Use it

```powershell
. ./transfer/directml-map/Map.ps1
$map = [DmlMap]::Open("$PWD/transfer/directml-map")
$plan = $map.Plan($map.Graph('Demucs'), 'hexagon-v73-8mb')
$map.Count($plan) | Format-Table                  # calls by status, for each graph and in all
$map.Missing($plan) | Format-Table                # the shortest list of kernels that closes the gaps, most useful first
$plan[0].Kernels; $plan[0].Does; $plan[0].Fit     # one step: its kernels in order, what each does, and whether it fits in fast memory
$map.Plan($map.Read($graph, 'mine'), 'spirv')     # a graph that a program has just described to DirectML
```

`Read` takes the calls from the operator descriptions in memory, by the offsets in `fields.csv`, so it works for all 178 operators. It needs a graph object shaped like the one in `StableDiffusion.ps1` and `Demucs.ps1`: `Nodes`, `Inputs` and `Outputs`.

## What it says today

The kept graphs are Stable Diffusion 1.5 (six graphs, 2,010 calls) and Demucs v4 with six stems (one graph, 1,551 calls). Together they use 22 operators.

| Target | Model | Calls | Ready | Once the half-built kernels are done | To write |
|---|---|---:|---:|---:|---:|
| Hexagon V73, 8 or 4 MB | Stable Diffusion | 2,010 | 2,010 | 2,010 | 0 |
| Hexagon V73, 8 or 4 MB | Demucs | 1,551 | 1,551 | 1,551 | 0 |
| SPIR-V | Stable Diffusion | 2,010 | 2,010 | 2,010 | 0 |
| SPIR-V | Demucs | 1,551 | 1,551 | 1,551 | 0 |
| DirectX 12, shaders of our own | Stable Diffusion | 2,010 | 302 | 1,080 | 930 |
| DirectX 12, shaders of our own | Demucs | 1,551 | 75 | 793 | 758 |
| Adreno 740, no Vulkan | both | 3,561 | 0 | 3,561 | 0 |

"Ready" is calls that need no work, calls whose kernels passed a check in the simulator or on a CPU, and calls whose kernels a repository records as running on real hardware. For Hexagon that is 261, 2,459 and 841. For SPIR-V all 3,561 passed a check on a processor, and none has run on a GPU.

**An Adreno with Vulkan is the `spirv` target,** and has every call. `adreno-740` is the road without Vulkan. There the shaders exist as the chip's own code, because Mesa's compiler for it takes all of them, but nothing hands that code to the driver yet. So its calls count as half built.

The matrix unit's part of `matrix-taps` and `live-weights` was checked on a stand-in, not on Qualcomm's simulator, and not one by one on a phone.

On Windows any call can stay with DirectML. The DirectX 12 rows are for replacing it where a shader of our own is faster. A graphics driver may also have kernels of its own, called meta commands, that DirectML uses by itself. They are not in the tables, because which ones exist has to be asked on each card.

## What DirectML really did

`measured.csv` keeps the forms of a call that DirectML refused or got wrong, where, and with which version.

| Form | What happens | Use instead | In the kept graphs |
|---|---|---|---:|
| SOFTMAX with sizes N,1,1,W | refused with 0x80070057 on a Radeon Pro V340L, DirectML 1.15.4 | the same bytes as 1,1,N,W | 56 |
| one operator gives a and b, such as SPLIT; then a sigmoid(b) | gives b sigmoid(b), without an error: on that card, on a P2000 and on Microsoft's software renderer. DirectML 1.8.2, 1.10.1 and 1.12.1 are right; 1.13.1, 1.14.2, 1.15.0, 1.15.4 and 1.15.6 are wrong | two SLICEs | 48 |

**The second one is narrow.** On the software renderer it happens with a sigmoid and a product, whichever half is the gate, whichever axis, and with the driver's kernels off. It does not happen with tanh, RELU, a square root, a scaled sigmoid or GELU in the sigmoid's place, with a sum in the product's, with two SPLITs, or with a copy between. Each half read alone is right. So the graph's wiring reaches DirectML as meant, and it looks as if DirectML has a shortcut for x sigmoid(x) that checks that both come from the same operator and not from the same output. Its own operator for x sigmoid(x), SWISH, came with 1.13. That is a conclusion from outside, reached twice apart; nobody looked inside DirectML, and Microsoft hasn't confirmed it.

**Two SLICEs are right** with every gate tried on 1.15.6: sigmoid, a scaled sigmoid, tanh, RELU, a line, a square root and GELU.

```powershell
$map.Trouble($map.Graph('Demucs')) | Group-Object { $_.What.Form }     # which calls of a graph take such a form
```

`Trouble` also takes a graph that a program has just described, through `Read`. The kept graphs are recordings from before this was known, so they still have the old forms.

## How the tables join

| File | One row is | Joined by |
|---|---|---|
| `operators.csv`, `fields.csv`, `enums.csv` | a DirectML operator, a field of its description with its offset, a named value | `Op` |
| `patterns.csv` | a call of a group that is one step elsewhere, such as the 15 calls that make up one norm, gate and add | `Pattern`, `Slot` |
| `lowerings.csv` | what takes one operator (`op:54`) or one group, on a family of targets, and when | `Takes`, `Family` |
| `steps.csv` | one kernel of a lowering, in order | `Lowering`, `Kernel` |
| `kernels.csv` | a kernel on a target: where it is, what it needs, what its status rests on | `Kernel`, `Target` |
| `targets.csv` | a chip and the road to it | `Target`, `Family` |
| `graphs/*.csv` | one call of a kept model: shapes, strides, settings and where its inputs come from | `Op` |
| `measured.csv` | a form of a call that DirectML refused or got wrong, and what to write instead | `Takes` |
| `formats.csv`, `layouts.csv`, `traps.csv`, `sources.csv` | for people: weight formats, tensor orders, 17 places where a word-for-word swap goes wrong, sources and licences | |

When a kernel is finished, change its `Status` in `kernels.csv`; every count follows. A target's row in `kernels.csv` names the target or its whole family.

- **Free**: nothing to do there. **Working**: its check passes. **OnRecord**: a repository records it running, and it was not repeated here.
- **BeingBuilt**: a part of it, or a stand-in, exists. **Planned**: nothing yet. **Unknown**: no lowering takes the call. In a step the worst of its kernels counts.

## What surprised

- **Layout is free on Hexagon.** Its tiles hold positions down and channels across, so 260 of the 262 permutes in the two models vanish.
- **Two kernels do seven jobs.** `NormGlu` with other gains or another table is a plain gate, a product of two live tensors, or any smooth function. `Gelu` with another table is SiLU or QuickGELU. `Tables.ps1` makes the tables and `Test-Map.ps1` checks each job.
- **Attention turns on its side,** so that softmax adds down the lanes. See [the kernels' README](../hexagon-kernels/README.md#attention-with-two-live-inputs).
- **DirectML's 4-bit type and `gemm_q4.hlsl` have the same byte order,** by DirectML's own page. GGUF's Q4_0 has another, so its files need reordering for either.

## Check it

```powershell
pwsh -NoProfile -File transfer/directml-map/Test-Map.ps1               # everything; needs qemu-hexagon 8.2 or later
pwsh -NoProfile -File transfer/directml-map/Test-Map.ps1 -TablesOnly   # the tables alone; ends with 2
```

Ran on December 24, 2026 on Ubuntu 24.04, PowerShell 7.7.0 and QEMU 8.2.2, at PSC `da12dce`, and again on December 25 with `measured.csv`: everything passed.

## Not checked

- Speed, on anything. Whether two kernels in a row agree on scales.
- The matrix unit, DMA and the phone: the simulator has none of them.
- The DirectX 12 shaders, which Subsystem-Research records as running on a PC's card.
- Operator numbers above 149. They are counted from Microsoft's page, and neither model uses them.
