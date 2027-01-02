# DirectML's operators as SPIR-V shaders

Write a graph once with [the DirectML graph builder](../directml-graph/README.md) and run it on any chip with Vulkan 1.1: a phone, a PC, or a machine with no graphics card at all. The shaders are written from PowerShell as SPIR-V words, so there is no shader compiler, no GLSL and no SDK.

**Every call of Stable Diffusion 1.5 and Demucs has a shader here, and the answers are right on Vulkan run by a processor. Nothing here has run on a GPU, and no speed was measured.**

## Use it

```powershell
. transfer/directml-graph/DirectML.ps1; . transfer/spirv-kernels/Kernels.ps1; . transfer/spirv-kernels/Vulkan.ps1
$map = [DmlMap]::Open("$PWD/transfer/directml-map")
$paper = [D3D12Context][Runtime.CompilerServices.RuntimeHelpers]::GetUninitializedObject([D3D12Context]); $paper.Arena = [NativeArena]::new()   # a graph needs somewhere to write, and no card

$g = [DmlGraph]::new($paper, $map); $x = $g.Input('x', (1, 1, 2, 4), 1); $g.Outputs.Add($g.SoftmaxLast($x))
$feed = [Collections.Generic.Dictionary[string,byte[]]]::new(); $feed['x'] = [byte[]]::new(32); $weights = [Collections.Generic.Dictionary[string,byte[]]]::new()
$chip = [VulkanDevice]::new(-1); $run = [VulkanGraph]::new($chip, $g, $weights); $run.Run($feed)
[BitConverter]::ToSingle($run.ReadOutput(0), 0)                              # 0.25
$run.Dispose(); $chip.Dispose()

$plan = [SpirvKernels]::Plan($map.Graph('Demucs')[0]); "$($plan.Steps)"       # what one call becomes
[IO.File]::WriteAllBytes("$PWD/pad.spv", $plan.Steps[0].Kernel.Words())       # its shader
```

A call that no shader takes is refused, and the message says what to write instead.

## The shaders

Tensors lie as DirectML has them, in 32 or 16-bit floats. Sums are always 32-bit. Sizes and strides are push constants, so one shader serves every shape.

| Shader | DirectML's operators | On Adreno 740 |
|---|---|---:|
| `matmul` | GEMM, and CONVOLUTION with a 1 by 1 filter | 783 to 1,141 instructions |
| `conv`, `conv-back` | CONVOLUTION, forward and transposed, with groups | 921 to 1,142 |
| `binary` | ADD, SUBTRACT, MULTIPLY, DIVIDE | 43 to 50; 240 to 247 with strides |
| `unary` | SIGMOID, RELU, TANH, ERF, SQRT, LINEAR, IDENTITY with a scale | 44 to 84 |
| `norm-rows`; `norm-sums`, `norm-join`, `norm-apply` | MEAN_VARIANCE_NORMALIZATION1 over up to 4,096 numbers; over more | 110 to 386 |
| `softmax` | ACTIVATION_SOFTMAX | 190 to 202 |
| `reduce` | REDUCE: average, sum, squares, largest, smallest | 181 |
| `copy`, `pad`, `upsample`, `gather` | IDENTITY, SLICE, SPLIT, JOIN; PADDING; UPSAMPLE_2D; GATHER | 186 to 295 |

The last column is what Mesa 25.2.8's own compiler for the chip made of the 43 shaders that the two models use, on a PC and with no phone. It shows that the chip takes them all, 16-bit ones too. It says nothing about time.

Three choices that matter:

- **A thread makes 16 results at once** in `matmul` and `conv`. That takes 8 reads for 16 products instead of 32.
- **Tensors that lie in order skip the division.** A GPU has no instruction for dividing whole numbers, and finding a place on four axes takes three of them.
- **Long sums go in parts**, so that they keep their digits: 256 numbers at a time in `reduce`, 4,096 in a norm, where each part keeps its own mean.

## Check it

```powershell
pwsh -NoProfile -File transfer/directml-graph/Test-DirectML.ps1 -Vulkan    # the 35 cases that DirectML itself has to pass, alone and joined
pwsh -NoProfile -File transfer/spirv-kernels/Test-Kernels.ps1              # the models' calls at their real sizes, and other forms
```

Both take a chip's number, `-AdapterIndex` and `-Chip`. With `-Repeat 3` the second runs each call three times and wants the same bits.

On December 25, 2026, on Ubuntu 24.04 with Mesa 25.2.8's software renderer:

- 35 of 35 cases right, in 32 and 16 bits, alone and in one graph of 58 operators.
- All 694 different calls of the two models right at their own sizes, 16 places of each output, against sums in double precision. The worst is off by 0.0001% in 32 bits and 0.04% in 16. The 64 longest need `-All`.
- 22 forms that the models don't use, such as groups, mirrored edges and long sums.
- `spirv-val` accepts every shader, and Khronos' validation layer finds nothing wrong in `Vulkan.ps1`.

## Not checked

- **Any GPU.** `Test-Kernels.ps1` is the first thing to run on one.
- Speed. `Vulkan.ps1` is for being right: every buffer has memory of its own, and each step waits for the one before.
- A whole model, joined.

## Not written

Fused activations, a filter turned round (`Mode` 0), bilinear `UPSAMPLE_2D`, norms over axes that aren't the last, and the operators that neither model uses. For groups of calls that would be one shader, such as a GELU, there is nothing yet: each call is its own step.
