#requires -Version 7.7
# The Safetensors and Gguf faculties, and the model that they share with Onnx, on files that this script writes byte by
# byte. What it asks above all: is everything there that the file says, are the numbers right, and is a file that lies
# about itself refused before anything is read or made on its word?
# Directory holds HandleTable, ScriptType, Sha256, ByteSource, Tensor, Json, Safetensors, Gguf, Protobuf and Onnx from BuildFaculty.
param([Parameter(Mandatory)][string] $Directory)
$ErrorActionPreference = 'Stop'
foreach ($name in 'HandleTable', 'ScriptType', 'Sha256', 'ByteSource', 'Tensor', 'Json', 'Safetensors', 'Gguf', 'Protobuf', 'Onnx') { $null = [Reflection.Assembly]::LoadFrom([IO.Path]::GetFullPath([IO.Path]::Combine($Directory, "$name.dll"))) }
$work = [IO.Directory]::CreateTempSubdirectory('psc-models-').FullName
$script:count = 0
function Assert([bool] $right, [string] $what) { if (!$right) { throw "FAIL $what" }; $script:count++; "PASS $what" }
function Get-Refusal([scriptblock] $try) { try { $null = & $try; return '' } catch { $why = $_.Exception.GetBaseException(); return $why.GetType().Name + ': ' + $why.Message } }
function Test-Same($a, $b) { [Linq.Enumerable]::SequenceEqual([byte[]] @($a), [byte[]] @($b)) }
function Join-Bytes { $all = [Collections.Generic.List[byte]]::new(); foreach ($one in $args) { $all.AddRange([byte[]] @($one)) }; , $all.ToArray() }
function U8([ulong] $n) { , [BitConverter]::GetBytes($n) }
function U4([uint] $n) { , [BitConverter]::GetBytes($n) }
function Get-Utf8([string] $text) { , [Text.Encoding]::UTF8.GetBytes($text) }
function Read-Over([type] $format, [byte[]] $bytes) { $format::Read([ByteSource]::Over($bytes)) }

try {
    # Safetensors.
    function Get-Safe([string] $head, [byte[]] $data = @()) { $text = Get-Utf8 $head; , (Join-Bytes (U8 $text.Length) $text $data) }
    $data = Join-Bytes ([BitConverter]::GetBytes([float] 1.5)) ([BitConverter]::GetBytes([float] -2)) (0, 0x3C, 0, 0xC0, 0, 0x7C, 1, 0) (1, 2, 3)
    $head = '{"__metadata__":{"format":"pt","note":"a \"b\"\n\u732b \ud83d\ude00"}, "w" : {"dtype":"F32","shape":[1,2],"data_offsets":[0,8]},"none":{"dtype":"F32","shape":[0,3],"data_offsets":[8,8]},"h":{"dtype":"F16","shape":[4],"data_offsets":[8,16]},"n\u00e9":{"shape":[3,2],"data_offsets":[16,19],"dtype":"F4"}}   '
    $file = [IO.Path]::Combine($work, 'a.safetensors'); [IO.File]::WriteAllBytes($file, (Get-Safe $head $data))
    $m = [Safetensors]::Open($file)
    Assert (($m.Tensors -join '; ') -ceq "w F32[1,2]; none F32[0,3]; h F16[4]; n$([char] 0xE9) F4[3,2]" -and $m.Faults.Count -eq 0) 'the tensors of a safetensors file, in its order'
    Assert ($m.Entry('format').Text() -ceq 'pt' -and $m.Entry('note').Text() -ceq "a `"b`"`n$([char] 0x732B) $([char]::ConvertFromUtf32(0x1F600))") 'its metadata, with every kind of escape'
    [float[]]$halves = $m.Find('h').Floats(1, 3)
    Assert ($m.Find('w').Floats(0, 2)[0] -eq [float]1.5 -and $m.Find('w').Floats(0, 2)[1] -eq [float]-2 -and $halves[0] -eq [float]-2 -and [float]::IsPositiveInfinity($halves[1]) -and $halves[2] -eq [float]5.960464477539063e-8 -and $m.Find('none').Count() -eq 0 -and $null -eq $m.Find('W')) 'its numbers'
    Assert ((Test-Same $m.Find("n$([char] 0xE9)").Bytes(1, 2) (2, 3)) -and (Get-Refusal { $m.Find("n$([char] 0xE9)").Floats(0, 1) }).StartsWith('NotSupportedException') -and (Get-Refusal { $m.Find('w').Bytes(5, 4) }).StartsWith('ArgumentOutOfRangeException')) 'bytes of a type that is not unpacked, and nothing past the end'
    $all = [IO.File]::ReadAllBytes($file); $contract = $m.Contract(); $member = $contract.Members[2]
    Assert ($contract.Members.Length -eq 6 -and $contract.Members[0].Static -and $member.Name -ceq 'w' -and !$member.Static -and [Text.Encoding]::UTF8.GetString($all, $member.SourceOffset, 3) -ceq '"w"' -and (Test-Same $member.SourceSha256 ([Security.Cryptography.SHA256]::HashData($all)))) 'it is a contract, and each member says from which byte of which file it is'
    $m.Close()
    # Streaming writer: arbitrary names and metadata, scalar/empty shapes and a payload spanning the copy boundary.
    function New-Range([string] $name, [string] $dtype, [long[]] $shape, [byte[]] $bytes) {
        $tensor = [Tensor]::Create($null, $name, [TensorElement]::Of($dtype), $shape, 0)
        $tensor.Source = [ByteSource]::Over($bytes); $tensor.Start = 0; $tensor.Length = $bytes.LongLength
        return $tensor
    }
    [byte[]]$large = [byte[]]::new(1048593); [Random]::new(42).NextBytes($large)
    [Tensor]$w = New-Range "w`"\$([char]0x732B)$([char]::ConvertFromUtf32(0x1F600))`n" 'U8' @($large.Length) $large
    [Tensor]$scalar = New-Range 'scalar' 'F32' @() ([BitConverter]::GetBytes([float]1.5))
    [Tensor]$empty = New-Range 'empty' 'F16' @(0, 3) ([byte[]]::new(0))
    [ModelEntry[]]$meta = @([ModelEntry]::Say('format', 'pt', 0), [ModelEntry]::Say('note', "`"\`n$([char]0x732B)", 0))
    $output = [IO.MemoryStream]::new()
    try {
        [Safetensors]::Write($output, [Tensor[]]@($w, $scalar, $empty), $meta)
        Assert ($output.CanWrite -and $output.Length -gt $large.Length) 'stream stays open after writing'
        $read = [Safetensors]::Read([ByteSource]::Over($output.ToArray()))
        Assert ($read.Faults.Count -eq 0 -and $read.Tensors.Count -eq 3 -and $read.Entry('note').Text() -ceq $meta[1].Text()) 'writer round-trips metadata and escaped names'
        Assert ((Test-Same $read.Find($w.Name).Bytes(0, $large.Length) $large) -and $read.Find('scalar').Floats(0, 1)[0] -eq 1.5 -and $read.Find('empty').Count() -eq 0) 'writer preserves all bytes across chunks, scalars and empty tensors'
        $read.Close()
    } finally { $output.Dispose() }
    $output = [IO.MemoryStream]::new()
    try {
        Assert ((Get-Refusal { [Safetensors]::Write($output, [Tensor[]]@($w, $w)) }).StartsWith('ArgumentException') -and $output.Length -eq 0) 'duplicate names refused before writing'
        $bad = New-Range 'wrong' 'F32' @(2) ([byte[]]::new(4))
        Assert ((Get-Refusal { [Safetensors]::Write($output, [Tensor[]]@($bad)) }).StartsWith('ArgumentException') -and $output.Length -eq 0) 'wrong tensor length refused before writing'
        $reserved = New-Range '__metadata__' 'U8' @(1) ([byte[]]@(1))
        Assert ((Get-Refusal { [Safetensors]::Write($output, [Tensor[]]@($reserved)) }).StartsWith('ArgumentException') -and $output.Length -eq 0) 'reserved name refused before writing'
        $partial = New-Range 'partial' 'U4' @(1) ([byte[]]@(0))
        Assert ((Get-Refusal { [Safetensors]::Write($output, [Tensor[]]@($partial)) }).StartsWith('ArgumentException') -and $output.Length -eq 0) 'partial sub-byte tensor refused before writing'
        $badName = New-Range ([string][char]0xD800) 'U8' @(1) ([byte[]]@(1))
        Assert ((Get-Refusal { [Safetensors]::Write($output, [Tensor[]]@($badName)) }).StartsWith('EncoderFallbackException') -and $output.Length -eq 0) 'unpaired surrogate refused before writing'
    } finally { $output.Dispose() }
    function Get-One([string] $dtype, [string] $shape, [string] $offsets, [int] $size, [string] $more = '') { Get-Safe "{`"a`":{`"dtype`":`"$dtype`",`"shape`":$shape,`"data_offsets`":$offsets$more}}" ([byte[]]::new($size)) }
    $m = Read-Over ([Safetensors]) (Get-One 'F9' '[2]' '[0,5]' 5 ',"why":[1,{"x":null}]')
    Assert ($m.Faults.Count -eq 2 -and $m.Tensors[0].Element.Name -ceq 'F9' -and $m.Tensors[0].Type.Element.Kind -eq [ScriptTypeReferenceKind]::Unresolved -and $m.Tensors[0].Bytes(0, 5).Length -eq 5) 'a type and a word from a later time are named and kept'
    $lies = [ordered]@{
        'fewer bytes than the shape makes' = Get-One 'F32' '[2]' '[0,4]' 4
        'numbers past the file' = Get-One 'F32' '[2]' '[0,8]' 4
        'an end before the beginning' = Get-One 'F32' '[0]' '[4,0]' 4
        'more numbers than can be counted' = Get-One 'F32' '[4294967296,4294967296]' '[0,0]' 0
        'a direction below zero' = Get-One 'F32' '[-1]' '[0,4]' 4
        'a direction with a fraction' = Get-One 'F32' '[1.0]' '[0,4]' 4
        'a direction of more than 63 bits' = Get-One 'U8' '[9223372036854775808]' '[0,4]' 4
        'half a byte left over' = Get-One 'F4' '[3]' '[0,2]' 2
        'bytes of no tensor behind the last' = Get-One 'F32' '[1]' '[0,4]' 5
        'bytes of no tensor before the first' = Get-One 'F32' '[1]' '[1,5]' 5
        'tensors over each other' = Get-Safe '{"a":{"dtype":"U8","shape":[3],"data_offsets":[0,3]},"b":{"dtype":"U8","shape":[2],"data_offsets":[2,4]}}' ([byte[]]::new(4))
        'one name twice' = Get-Safe '{"a":{"dtype":"U8","shape":[1],"data_offsets":[0,1]},"\u0061":{"dtype":"U8","shape":[1],"data_offsets":[1,2]}}' ([byte[]]::new(2))
        'no type' = Get-Safe '{"a":{"shape":[1],"data_offsets":[0,1]}}' ([byte[]]::new(1))
        'metadata that is a number' = Get-Safe '{"__metadata__":{"a":1}}'
        'something behind the header' = Get-Safe '{} x'
        'half a sign' = Get-Safe '{"__metadata__":{"a":"\ud83d"}}'
        'a text that is no UTF-8' = Join-Bytes (U8 25) (Get-Utf8 '{"__metadata__":{"') 0xC3 (Get-Utf8 '":""}}')
        'a number with a zero in front' = Get-One 'U8' '[01]' '[0,1]' 1
        'arrays in arrays without end' = Get-Safe ('{"a":' + '[' * 200000)
        'a header longer than the file' = Join-Bytes (U8 100) (Get-Utf8 '{}')
        'a header of 2 to the 63 bytes' = Join-Bytes (U8 9223372036854775808) (Get-Utf8 '{}')
        'a header that is an array' = Get-Safe '[]'
        'seven bytes' = [byte[]]::new(7)
    }
    foreach ($what in $lies.Keys) { $why = Get-Refusal { Read-Over ([Safetensors]) $lies[$what] }; Assert ($why.StartsWith('InvalidDataException') -and $why.Contains(' at byte ')) "refused: $what" }
    $refused = 0
    for ($length = 0; $length -lt $all.Length; $length++) { if ((Get-Refusal { Read-Over ([Safetensors]) ([byte[]] $all[0..($length - 1)]) }).StartsWith('InvalidDataException')) { $refused++ } }
    Assert ($refused -eq $all.Length) "all $refused shorter lengths of the file are refused"

    # GGUF.
    function T([string] $text) { $bytes = Get-Utf8 $text; , (Join-Bytes (U8 $bytes.Length) $bytes) }
    function Entry([string] $name, [int] $kind, $value) { , (Join-Bytes (T $name) (U4 $kind) $value) }
    function Info([string] $name, [ulong[]] $sizes, [uint] $kind, [ulong] $offset) { $all = Join-Bytes (T $name) (U4 $sizes.Length); foreach ($size in $sizes) { $all = Join-Bytes $all (U8 $size) }; , (Join-Bytes $all (U4 $kind) (U8 $offset)) }
    function Get-Gguf($entries, $infos, [byte[]] $data = @(), [int] $align = 32, [uint] $version = 3) {
        $all = Join-Bytes (Get-Utf8 'GGUF') (U4 $version) (U8 $infos.Count) (U8 $entries.Count)
        foreach ($one in $entries) { $all = Join-Bytes $all $one }; foreach ($one in $infos) { $all = Join-Bytes $all $one }
        if ($infos.Count) { $all = Join-Bytes $all ([byte[]]::new((-$all.Length) -band ($align - 1))) $data }
        , $all
    }
    $words = Join-Bytes (U4 8) (U8 3) (T 'a') (T '') (T ([string] [char] 0x732B))
    $entries = @((Entry 'general.alignment' 4 (U4 16)), (Entry 'u8' 0 255), (Entry 'i8' 1 255), (Entry 'u16' 2 (255, 255)), (Entry 'i16' 3 (0, 128)), (Entry 'i32' 5 (U4 4294967295)), (Entry 'f32' 6 ([BitConverter]::GetBytes([float] 0.5))),
        (Entry 'yes' 7 1), (Entry 'text' 8 (T 'hi')), (Entry 'words' 9 $words), (Entry 'ints' 9 (Join-Bytes (U4 5) (U8 2) (U4 1) (U4 4294967294))), (Entry 'u64' 10 (U8 5)), (Entry 'i64' 11 (U8 18446744073709551615)), (Entry 'f64' 12 ([BitConverter]::GetBytes([double] 0.1))))
    # Blocks: a scale of 0.5 or 2 as an F16, then the numbers.
    $q4 = Join-Bytes (0, 0x38) (0..15 | ForEach-Object { $_ -bor ((15 - $_) -shl 4) }) (0, 0x40) (, [byte] 0x98 * 16)
    $q8 = Join-Bytes (0, 0x38) (0..31 | ForEach-Object { ($_ * 8 - 128) -band 255 })
    $half = [byte[]] (0, 0x3E, 0x80, 0xBF)
    $numbers = Join-Bytes $q4 ([byte[]]::new(12)) $q8 ([byte[]]::new(14)) $half ([byte[]]::new(12)) $half ([byte[]]::new(12)) ([byte[]]::new(20)) ([byte[]]::new(12))
    $infos = @((Info 'q4' (32, 2) 2 0), (Info 'q8' @(32) 8 48), (Info 'half' (1, 2) 1 96), (Info 'brain' (2, 1) 30 112), (Info 'five' @(32) 3 128))
    $file = [IO.Path]::Combine($work, 'a.gguf'); $good = Get-Gguf $entries $infos $numbers 16; [IO.File]::WriteAllBytes($file, $good)
    $m = [Gguf]::Open($file)
    Assert ($m.Form -ceq 'GGUF 3' -and $m.Faults.Count -eq 0 -and ($m.Tensors -join '; ') -ceq 'q4 Q4_0[2,32]; q8 Q8_0[32]; half F16[2,1]; brain BF16[1,2]; five Q4_1[32]') 'the tensors of a GGUF file, the last direction beside itself'
    Assert ((('u8', 'i8', 'u16', 'i16', 'i32', 'yes', 'u64', 'i64' | ForEach-Object { $m.Entry($_).Number() }) -join ' ') -ceq '255 -1 65535 -32768 -1 1 5 -1' -and $m.Entry('f32').Reals()[0] -eq 0.5 -and $m.Entry('f64').Reals()[0] -eq 0.1 -and $m.Entry('text').Text() -ceq 'hi') 'every type of entry'
    Assert (($m.Entry('words').Texts() -join '|') -ceq "a||$([char] 0x732B)" -and ($m.Entry('ints').Numbers() -join ' ') -ceq '1 -2' -and $m.Entry('words').Type.Spelling -ceq 'Text[]' -and (Get-Refusal { $m.Entry('words').Text() }).StartsWith('InvalidOperationException')) 'arrays of them, as a tokenizer has'
    $wanted = @(0..15 | ForEach-Object { ($_ - 8) * 0.5 }) + @(0..15 | ForEach-Object { (7 - $_) * 0.5 }) + @(0..15 | ForEach-Object { 0 }) + @(0..15 | ForEach-Object { 2 })
    Assert (($m.Find('q4').Floats(0, 64) -join ' ') -ceq ($wanted -join ' ') -and ($m.Find('q4').Floats(15, 34) -join ' ') -ceq ($wanted[15..48] -join ' ')) 'Q4_0, whole and from the middle of one block into the next'
    Assert (($m.Find('q8').Floats(0, 32) -join ' ') -ceq ((0..31 | ForEach-Object { ($_ * 8 - 128) * 0.5 }) -join ' ')) 'Q8_0'
    Assert (($m.Find('half').Floats(0, 2) -join ' ') -ceq '1.5 -1.875' -and ($m.Find('brain').Floats(0, 2) -join ' ') -ceq '0.125 -1') 'F16 and BF16 make other numbers of the same bytes'
    Assert ($m.Find('five').Bytes(0, 20).Length -eq 20 -and (Get-Refusal { $m.Find('five').Floats(0, 1) }).Contains('Q4_1')) 'a type that is not unpacked gives its bytes and says its name'
    $member = $m.Find('q8').Member()
    Assert ($member.ResultType -ceq 'Q8_0[32]' -and [Text.Encoding]::UTF8.GetString($good, $member.SourceOffset + 8, 2) -ceq 'q8' -and (Test-Same $member.SourceSha256 ([Security.Cryptography.SHA256]::HashData($good)))) 'a tensor says from which byte of which file it is'
    $m.Close()
    # Every bit pattern of an F16 against .NET's own.
    $bytes = [byte[]]::new(131072); for ($i = 0; $i -lt 65536; $i++) { $bytes[2 * $i] = $i -band 255; $bytes[2 * $i + 1] = $i -shr 8 }
    $floats = (Read-Over ([Gguf]) (Get-Gguf @() @(, (Info 'h' @(65536) 1 0)) $bytes)).Tensors[0].Floats(0, 65536); $wrong = 0
    for ($i = 0; $i -lt 65536; $i++) { $net = [float] [BitConverter]::Int16BitsToHalf([short] ($i -ge 32768 ? $i - 65536 : $i)); if ([BitConverter]::SingleToInt32Bits($floats[$i]) -ne [BitConverter]::SingleToInt32Bits($net) -and !([float]::IsNaN($net) -and [float]::IsNaN($floats[$i]))) { $wrong++ } }
    Assert ($wrong -eq 0) 'all 65536 numbers that an F16 can be'
    $m = Read-Over ([Gguf]) (Get-Gguf @(, (Entry 'split.count' 2 (3, 0))) @((Info 'a' @(1) 0 0), (Info 'later' @(3) 99 64), (Info 'gone' @(32) 4 32)) ([byte[]]::new(96)))
    Assert ($m.Faults.Count -eq 3 -and $m.Find('later').Element.Name -ceq 'type 99' -and $m.Find('gone').Element.Name -ceq 'Q4_2' -and (Get-Refusal { $m.Find('later').Bytes(0, 1) }).StartsWith('NotSupportedException') -and $m.Find('a').Bytes(0, 4).Length -eq 4) 'types that nobody here knows are named and never guessed, and one file of several says so'
    Assert ((Read-Over ([Gguf]) (Get-Gguf @() @((Info 'a' @(1) 0 0), (Info 'b' @(1) 0 64)) ([byte[]]::new(68)))).Faults[0].StartsWith('60 bytes belong to no tensor')) 'bytes that no tensor claims are told'
    Assert ((Read-Over ([Gguf]) (Get-Gguf @(, (Entry 'a' 0 7)) @() @() 32 2)).Form -ceq 'GGUF 2') 'version 2'

    $huge = 9223372036854775807; $one = @(, (Info 'a' @(4) 0 0)); $room = [byte[]]::new(32)
    $lies = [ordered]@{
        'more tensors than the file has room for' = Join-Bytes (Get-Utf8 'GGUF') (U4 3) (U8 $huge) (U8 0)
        'more entries than the file has room for' = Join-Bytes (Get-Utf8 'GGUF') (U4 3) (U8 0) (U8 18446744073709551615)
        'a name longer than the file' = Join-Bytes (Get-Utf8 'GGUF') (U4 3) (U8 0) (U8 1) (U8 $huge) (U8 0) (U8 0)
        'an array longer than the file' = Get-Gguf @(, (Entry 'a' 9 (Join-Bytes (U4 5) (U8 $huge) (U8 0)))) @()
        'an array of texts longer than the file' = Get-Gguf @(, (Entry 'a' 9 (Join-Bytes (U4 8) (U8 536870912) (U8 0)))) @()
        'an entry of an unknown type' = Get-Gguf @(, (Entry 'a' 13 (U8 0))) @()
        'a Bool of 2' = Get-Gguf @(, (Entry 'a' 7 2)) @()
        'one entry twice' = Get-Gguf @((Entry 'a' 0 1), (Entry 'a' 0 1)) @()
        'one tensor twice' = Get-Gguf @() @((Info 'a' @(1) 0 0), (Info 'a' @(1) 0 32)) ([byte[]]::new(64))
        'more directions than the file has room for' = Get-Gguf @() @(, (Join-Bytes (T 'a') (U4 4294967295) (U8 1) (U4 0) (U8 0))) $room
        'more numbers than can be counted' = Get-Gguf @() @(, (Info 'a' @(4294967296, 4294967296) 0 0)) $room
        'a direction below zero' = Get-Gguf @() @(, (Info 'a' @(18446744073709551615) 0 0)) $room
        'numbers past the file' = Get-Gguf @() @(, (Info 'a' @(9) 0 0)) $room
        'an offset past the file' = Get-Gguf @() @(, (Info 'a' @(1) 0 9223372036854775776)) $room
        'an offset beside the alignment' = Get-Gguf @() @(, (Info 'a' @(1) 0 4)) $room
        'tensors over each other' = Get-Gguf @() @((Info 'a' @(16) 0 0), (Info 'b' @(1) 0 32)) ([byte[]]::new(64))
        'a row that is no whole block' = Get-Gguf @() @(, (Info 'a' (16, 2) 2 0)) $room
        'an alignment of 0' = Get-Gguf @(, (Entry 'general.alignment' 4 (U4 0))) $one $room
        'an alignment of 24' = Get-Gguf @(, (Entry 'general.alignment' 4 (U4 24))) $one $room
        'an alignment that is a text' = Get-Gguf @(, (Entry 'general.alignment' 8 (T '32'))) $one $room
        'another kind of file' = Join-Bytes (Get-Utf8 'GGML') ([byte[]]::new(40))
    }
    foreach ($what in $lies.Keys) { $why = Get-Refusal { Read-Over ([Gguf]) $lies[$what] }; Assert ($why.StartsWith('InvalidDataException') -and $why.Contains(' at byte ')) "refused: $what" }
    foreach ($version in 0, 1, 4, 50331648) { Assert ((Get-Refusal { Read-Over ([Gguf]) (Get-Gguf @() @() @() 32 $version) }).StartsWith('NotSupportedException')) "named and not read: version $version" }
    Assert ((Get-Refusal { Read-Over ([Gguf]) (Get-Gguf @(, (Entry 'a' 9 (Join-Bytes (U4 9) (U8 1) (U4 0) (U8 0)))) @()) }).StartsWith('NotSupportedException')) 'named and not read: an array of arrays'
    # What stands behind the last tensor fills up to the alignment, and some writers leave it out.
    $refused = 0; $ends = $good.Length - 12
    for ($length = 0; $length -lt $ends; $length++) { if ((Get-Refusal { Read-Over ([Gguf]) ([byte[]] $good[0..($length - 1)]) }).StartsWith('InvalidDataException')) { $refused++ } }
    Assert ($refused -eq $ends -and (Read-Over ([Gguf]) ([byte[]] $good[0..($ends - 1)])).Tensors.Count -eq 5) "all $refused lengths that lack a number are refused"

    # ONNX comes to the same model, also where it spells its numbers one by one or keeps them beside the model.
    function V([long] $n) { do { $b = $n -band 127; $n = $n -shr 7; if ($n) { $b = $b -bor 128 }; [byte] $b } while ($n) }
    function N([int] $field, [long] $n) { V ($field * 8); V $n }
    function D([int] $field, $bytes) { $all = @($bytes); V ($field * 8 + 2); V $all.Count; $all }
    function S([int] $field, [string] $text) { D $field (Get-Utf8 $text) }
    [IO.File]::WriteAllBytes([IO.Path]::Combine($work, 'o.bin'), (Join-Bytes (9, 9) $data[0..7]))
    $model = @(D 7 @(D 5 @(N 1 2; N 2 1; S 8 'raw'; D 9 $data[0..7]); D 5 @(N 1 2; N 2 1; S 8 'said'; D 4 $data[0..7]); D 5 @(N 1 2; N 2 10; S 8 'half'; D 5 @(V 0x3C00; V 0xC000)); D 5 @(N 1 1; N 2 8; S 8 'text'; S 6 'x')
            D 5 @(N 1 2; N 2 1; S 8 'beside'; D 13 @(S 1 'location'; S 2 'o.bin'); D 13 @(S 1 'offset'; S 2 '2'); D 13 @(S 1 'length'; S 2 '8'); N 14 1); D 5 @(N 1 3; N 2 1; S 8 'short'; D 9 $data[0..7])); D 14 @(S 1 'k'; S 2 'v'))
    $file = [IO.Path]::Combine($work, 'a.onnx'); [IO.File]::WriteAllBytes($file, [byte[]] $model)
    $onnx = [OnnxModel]::Open($file); $m = $onnx.Model()
    Assert (($m.Tensors -join '; ') -ceq 'raw F32[2]; said F32[2]; half F16[2]; text Text[1]; beside F32[2]; short F32[3]' -and $m.Entry('k').Text() -ceq 'v') 'an ONNX model as the same thing'
    Assert ((('raw', 'said', 'beside' | ForEach-Object { $m.Find($_).Floats(0, 2) }) -join ' ') -ceq '1.5 -2 1.5 -2 1.5 -2' -and ($m.Find('half').Floats(0, 2) -join ' ') -ceq '1 -2') 'numbers raw, one by one and beside the model'
    Assert ($m.Faults.Count -eq 1 -and $m.Faults[0].StartsWith('Tensor short ') -and [object]::ReferenceEquals($m.Find('half').Element, [TensorElement]::Of('F16'))) 'a tensor that is too short is told, and an F16 is that of every format'
    $m.Close()

    # Files larger than an array or 32 bits. Only their ends are written, so they take no room.
    $size = 6442450944; $file = [IO.Path]::Combine($work, 'big'); $numbers = $size / 4
    foreach ($format in [Safetensors], [Gguf]) {
        $front = if ($format -eq [Gguf]) { Get-Gguf @() @(, (Info 'big' @($numbers) 0 0)) } else { Get-Safe "{`"big`":{`"dtype`":`"F32`",`"shape`":[$numbers],`"data_offsets`":[0,$size]}}" }
        $stream = [IO.File]::Create($file); $stream.Write($front); $stream.Position = $front.Length + $size - 4; $stream.Write([BitConverter]::GetBytes([float] 1.5)); $stream.Dispose()
        $before = [GC]::GetAllocatedBytesForCurrentThread(); $m = $format::Open($file); $last = $m.Tensors[0].Floats($numbers - 2, 2); $used = [GC]::GetAllocatedBytesForCurrentThread() - $before; $m.Close()
        Assert (($last -join ' ') -ceq '0 1.5' -and $used -lt 1048576) "the last number of a $($format.Name) tensor of 6 GB, with less than 1 MB of memory"
    }
    "$script:count checks passed"
} finally { [IO.Directory]::Delete($work, $true) }
