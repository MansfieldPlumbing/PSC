# Static TypeScript acquisition experiment

Gemini's PowerShell translator and TypeScript Surface conformance specimen were preserved from Subsystem commit `b02c1d5a51e21daf98c285b6705620952eba9495`. This is transferred research evidence. The translator has its own transitional type descriptors and emits PowerShell declarations for PSC; it is not an STS acquisition implementation or a general TypeScript compiler. The application does not depend on the translator.

From PSC in PowerShell 7.7, with a sibling Subsystem checkout containing the Surface declarations:

```powershell
& ./transfer/static-typescript/Test-StaticTsSurface.ps1
```

Specify `-WorkspacePath` for an alternative Subsystem checkout. The test checks 12 rejected constructs, deterministic CoreLib-only IL, pointer interaction, viewport culling and scroll clamping. In the next acquisition pass, retain the language syntax at the boundary, resolve types and member contracts through STS, and reuse PSC lowering. Retire the donor descriptor machinery as those operations become available.
