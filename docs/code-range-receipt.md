# Linked code range receipts

`PSC.ps1 -Mode Link` returns a `PscCoffImage` receipt. Its `Sha256` identifies
the emitted image and its `CodeSymbols` describe the linked code symbols.
`ResolveCode(imagePath, rva)` verifies the file's SHA-256 before resolving an
RVA. It returns a `PscCoffCodeLocation` with `Symbol` and `Offset`, or null
when no symbol covers that RVA. An identity mismatch or invalid RVA fails.

Unwind-backed ranges include their start and exclude their end. Symbols without
an unwind range match only their exact entry RVA. A receipt does not establish
the load address of a running image, provide PDB information, or unwind a
stack. The caller must establish the module identity and convert an address to
an RVA. The `ResolveCode(rva)` overload uses the receipt alone and requires
the caller to establish image identity separately.

The existing `Write-CoffImage` linker produces the receipt from its resolved
symbols, retained contributions and emitted `.pdata` table. This extends the
canonical linker receipt without adding a second object-file or image parser.

Run `./scripts/Test-CodeRangeReceipt.ps1` to exercise linking, range boundaries,
exact-only symbols, and rejection of a different image using locally generated
COFF fixtures.
