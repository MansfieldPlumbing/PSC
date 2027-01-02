# DirectML graphs from PowerShell

Describe a graph of DirectML operators, let DirectML compile it, and run it on a graphics card. It needs Windows and nothing installed: no Python, no ONNX Runtime, no C#. It knows no model. Without Windows, [the SPIR-V kernels](../spirv-kernels/README.md) run the same graph.

The runtime under it is the owner's own, out of StableDiffusion.ps1 and Demucs.ps1. Both keep their copies, because each has to work as one file.

## Use it

```powershell
. transfer/directml-graph/DirectML.ps1
$map = [DmlMap]::Open("$PWD/transfer/directml-map")
[D3D12Context]::Cards() | Format-Table Index, Name, DedicatedVramBytes      # the numbers that the next line takes
$ctx = [D3D12Context]::new(-1)                                              # -1: the card with the most memory

$g = [DmlGraph]::new($ctx, $map)
$x = $g.Input('x', (1, 1, 2, 4), 1)                                         # sizes, and 1 for 32-bit or 2 for 16-bit
$y = $g.Linear($x, 'w', 'b', 4, 3)                                          # weights go by name
$g.Outputs.Add($g.SoftmaxLast($y))

$weights = [Collections.Generic.Dictionary[string,byte[]]]::new(); $feed = [Collections.Generic.Dictionary[string,byte[]]]::new()
$weights['w'] = [byte[]]::new(48); $weights['b'] = [byte[]]::new(12); $feed['x'] = [byte[]]::new(32)
$run = $g.Compile($weights); $run.Run($feed)
[BitConverter]::ToSingle($run.ReadOutput(0), 0)                             # 0.33333334
$run.Dispose(); $ctx.Dispose()
```

- **Any operator, by name.** `$g.Call('CUMULATIVE_SUMMATION', $x, $sizes, @{ Axis = 3; AxisDirection = 0; HasExclusiveSum = 0 })` takes the operators that [the map](../directml-map/README.md) has fields for, all up to number 156, with DirectML's own names for its settings. A wrong or missing setting is refused by name. `Add`, `Convolve`, `Gemm`, `LayerNorm` and the other methods are short ways to say the common ones.
- **`$g.Label`** is the step you are writing. An error from DirectML names it.
- **`$g.ExecutionFlags`**: 1 lets DirectML drop to 16 bits, 2 turns the driver's own kernels off.
- **Which calls does another chip have a kernel for?** `$map.Plan($map.Read($g, 'mine'), 'hexagon-v73-8mb')`.

## How it is made

| File | Holds |
|---|---|
| `Native.ps1` | calls into libraries and COM objects, and memory for descriptions |
| `Device.ps1` | `D3D12Context`: a card, its queue, buffers, copies and barriers |
| `Graph.ps1` | `DmlGraph` and `CompiledDmlGraph` |

There is one place that writes an operator's description: `Call`, from the offsets in the map's `fields.csv`. `$map.Read` reads descriptions back by the same table, for any program's graph.

Two things are done for you, both explained in [the map](../directml-map/README.md#what-directml-really-did):

- Softmax goes in with sizes 1,1,N,W, because a Radeon Pro V340L with DirectML 1.15.4 refuses N,1,1,W.
- `Split` cuts each part out with a SLICE. A graph that multiplies one output of an operator by the sigmoid of another is refused before it is compiled, because DirectML answers it wrongly and says nothing.

## Check it

```powershell
pwsh -NoProfile -File transfer/directml-graph/Test-DirectML.ps1              # on your card
pwsh -NoProfile -File transfer/directml-graph/Test-DirectML.ps1 -Software    # on Microsoft's software renderer
pwsh -NoProfile -File transfer/directml-graph/Test-DirectML.ps1 -Vulkan      # the same graphs by our own shaders, on any system with Vulkan
```

On December 25, 2026 the descriptions passed on Ubuntu 24.04: all 694 different calls of the two kept graphs come out as the scripts recorded them. The answers run on every pull request that touches these folders, on Windows Server 2025 with the software renderer; the numbers are on that run's page.

## Not checked

- A real card, by this test. The owner's scripts ran this runtime on a V340L; this version of it hasn't.
- Fused activations, `SCALAR_UNION` settings and recurrent networks: `Call` refuses to write those.
- Memory for descriptions is given back when the context is disposed, not before.
