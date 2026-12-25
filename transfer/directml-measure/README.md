# What a graphics card does with DirectML

`Measure-DirectML.ps1` runs the operators that Stable Diffusion 1.5 and Demucs really call, at sizes those two really have, and writes down times, answers and memory. Times are read from the card's own clock.

```powershell
pwsh -NoProfile -File transfer/directml-measure/Measure-DirectML.ps1 -ListCards
pwsh -NoProfile -File transfer/directml-measure/Measure-DirectML.ps1 -AdapterIndex 1 -Clock "core held at 300 MHz"
```

It writes one file, `directml-results-card<number>.csv`, and changes nothing else. If the computer goes down, run the same command again and it carries on after the test that was running.

| Question | Part, for `-Only` |
|---|---|
| **Is the card steady?** The same 139 operators back to back for ten seconds, compared bit for bit with the answer it gave when it paused after each. If they differ, it stops: nothing measured on such a card can be trusted. It looks again at the end. | always |
| Which forms of a call go wrong? SOFTMAX with sizes N,1,1,W, and SPLIT with a sigmoid gate, beside the forms to use instead, against answers worked out in PowerShell | `forms` |
| How long may one graph be before its answers go wrong? Finds the first operator that breaks it | `joined` |
| What are the driver's own kernels worth, 16-bit numbers, and 16-bit sums? | `operators`, or names such as `GEMM` |
| What is one compiled graph worth, against the same steps one by one? | `graph` |

- **`-Clock`** is for the clocks and the power table, in your own words. Windows doesn't tell a script, and a time means little without them.
- **`-Trace`** writes every DirectML and Direct3D 12 call to a second file. The help in the script says how to line it up with PIX.
- **DirectML itself stays closed.** It is used through its documented functions. Its file is not opened, its shaders are not read or saved, and nothing is patched.

Why the first check is there: on December 24, 2026 a Radeon Pro V340L with raised clocks gave different answers to the same work whenever there was no pause between pieces. Held at 300 MHz it was right, every time.

## Checked

On a stand-in for the card, with real sums: every part gives the right answers. Made to be unsteady, to refuse the softmax, to mix up the halves or to break long graphs, it is caught each time. The `DirectML` workflow runs the steadiness check, `joined` and one operator on Windows with Microsoft's software renderer whenever these folders change.

Not checked: a real card with this version, and PIX. `cases.csv` holds 55 calls from the map's two kept graphs, up to 20 billion multiply-adds each.

The owner's shaders beside DirectML, and the test for packed 16-bit math, need HLSL and stay outside PSC.
