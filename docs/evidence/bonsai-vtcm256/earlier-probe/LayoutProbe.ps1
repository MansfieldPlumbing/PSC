using assembly './BonsaiRecurrent.dll'

# A proposed allocation only. It does not run or prove a three-worker schedule.
[hashtable]$map = [TablesCall]::Map(1, 1, 1, 1, 1)
[string[]]$names = @('x', 'ring', 'bytes', 'planes', 'codes', 'small', 'shorts', 'coefs', 'records', 'kept', 'slots', 'rooms', 'heads', 'work')
# The cached assembly predates PR 173's ShortBytes and WorkBytes changes;
# 2048 and 61440 are read from that PR's source, not from the assembly.
[int[]]$sizes = [int[]]::new(14)
$sizes[0] = 4 * [LineCall]::XBytes
$sizes[1] = [TablesCall]::PairBytes
$sizes[2] = [TablesCall]::TileBytes
$sizes[3] = [int]$map.PlaceBytes
$sizes[4] = [TablesCall]::CodeBytes
$sizes[5] = [TablesCall]::SmallBytes
$sizes[6] = 2048
$sizes[7] = [TablesCall]::Coefs
$sizes[8] = 3 * [int]$map.RecordBytes
$sizes[9] = [TablesCall]::KeptBytes
$sizes[10] = [int]$map.SlotBytes
$sizes[11] = 3 * [RecurCall]::RoomBytes + [RecurCall]::SharedBytes
$sizes[12] = [RecurCall]::TableBytes / 2
$sizes[13] = 3 * 61440
[int[]]$expected = @(0, 5242880, 5328896, 5492736, 5498880, 5826560, 5838848, 5840896, 5841664, 5868544, 5992448, 6254592, 7184384, 7970816)
[int[]]$hmx = @(0, 0, 1, 1, 1, 0, 0, 0, 0, 0, 1, 1, 0, 0)
[int]$at = 0
[Console]::WriteLine('Cached work size: ' + [int]$map.WorkBytes + '; PR 173 source assumption: 61440')
for ([int]$i = 0; $i -lt $names.Length; $i++) {
    if ($i -eq 10 -or $i -eq 11) { $at = ($at + 4095) -band -4096 }
    if ($at -ne $expected[$i]) { throw 'Proposed offset differs from the checked map.' }
    [int]$end = $at + $sizes[$i]
    if ($sizes[$i] -le 0 -or $end -gt 8388608) { throw 'Invalid or out-of-range allocation.' }
    if ($hmx[$i] -ne 0) {
        if (($at % 2048) -ne 0 -or ($at -shr 22) -ne (($end - 1) -shr 22)) { throw 'HMX alignment or page boundary violation.' }
    }
    [Console]::WriteLine($names[$i] + ': [' + $at + ', ' + $end + ')')
    $at = $end
}
if ($at -ne 8155136) { throw 'Unexpected high-water mark.' }
[Console]::WriteLine('PASS: allocation high-water 8155136; schedule and numerical semantics unverified')
