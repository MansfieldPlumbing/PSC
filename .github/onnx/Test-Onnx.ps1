#requires -Version 7.7
# The Protobuf and Onnx faculties on models that this script writes byte by byte, with a writer of its own. What it asks
# above all: does a model come back as the same bytes, and is everything that the file says still there?
# Directory holds HandleTable, ScriptType, Sha256, ByteSource, Protobuf, Tensor and Onnx from BuildFaculty.
param([Parameter(Mandatory)][string] $Directory)
$ErrorActionPreference = 'Stop'
foreach ($name in 'HandleTable', 'ScriptType', 'Sha256', 'ByteSource', 'Protobuf', 'Tensor', 'Onnx') { $null = [Reflection.Assembly]::LoadFrom([IO.Path]::GetFullPath([IO.Path]::Combine($Directory, "$name.dll"))) }
$work = [IO.Directory]::CreateTempSubdirectory('psc-onnx-').FullName
$script:count = 0
function Assert([bool] $right, [string] $what) { if (!$right) { throw "FAIL $what" }; $script:count++; "PASS $what" }
function Get-Refusal([scriptblock] $try) { try { $null = & $try; return '' } catch { return $_.Exception.GetBaseException().GetType().Name } }

# The writer: bytes as lists, so that a message is the sum of its fields.
function V([long] $n) { do { $b = $n -band 127; $n = ($n -shr 7) -band 0x1FFFFFFFFFFFFFF; if ($n) { $b = $b -bor 128 }; [byte] $b } while ($n) }
function N([int] $field, [long] $n) { V ($field * 8); V $n }
function D([int] $field, $bytes) { $all = @(foreach ($one in $bytes) { $one }); V ($field * 8 + 2); V $all.Count; $all }
function T([int] $field, [string] $text) { D $field ([Text.Encoding]::UTF8.GetBytes($text)) }
function Shape($sizes) { foreach ($size in $sizes) { if ($size -is [string]) { D 1 (T 2 $size) } else { D 1 (N 1 $size) } } }
function Info([string] $name, [int] $element, $sizes) { T 1 $name; D 2 (D 1 $(N 1 $element; D 2 (Shape $sizes))) }
function Node([string] $operator, [string[]] $in, [string[]] $out, [string] $name) { foreach ($i in $in) { T 1 $i }; foreach ($o in $out) { T 2 $o }; if ($name) { T 3 $name }; T 4 $operator }
function Save([string] $name, $bytes) { $path = [IO.Path]::Combine($work, "$name.onnx"); [IO.File]::WriteAllBytes($path, [byte[]] @($bytes)); $path }
function Get-Again($message) { $stream = [IO.MemoryStream]::new(); $message.Write($stream); , $stream.ToArray() }
function Test-Same([byte[]] $a, [byte[]] $b) { [Convert]::ToHexString($a) -ceq [Convert]::ToHexString($b) }

try {
    # SHA-256 a piece at a time against .NET.
    $right = $true
    foreach ($length in 0, 1, 55, 56, 63, 64, 65, 119, 120, 128, 1000, 1048576, 1048577) {
        $bytes = [byte[]]::new($length); [Random]::new($length).NextBytes($bytes)
        $wanted = [Security.Cryptography.SHA256]::HashData($bytes)
        $right = $right -and (Test-Same ([PscSha256]::Hash($bytes)) $wanted) -and (Test-Same ([ByteSource]::Sha256([ByteSource]::Over($bytes))) $wanted)
    }
    Assert $right 'SHA-256 of a source is that of .NET, for 13 lengths'

    # A model that says something in every corner, with fields from a later time at each level.
    $w = [BitConverter]::GetBytes([float] 1.5) + [BitConverter]::GetBytes([float] -2.0)
    $node = @(Node 'Gemm' @('x', 'w', '') @('m') 'first'; D 5 $(T 1 'axis'; N 3 -1; N 20 2); D 5 $(T 1 'list'; D 8 $(V 3; V -4); N 20 7); T 6 'why it is here'; D 9 $(T 1 'from'; T 2 'layer.0'); D 90 @(1, 2, 3))
    $then = @(D 1 (Node 'Add' @('m', 'w') @('t') ''); T 2 'then'; D 12 (Info 't' 1 @()))
    $else = @(D 1 (Node 'Neg' @('m') @('t') ''); T 2 'else'; D 12 (Info 't' 1 @()))
    $if = @(Node 'If' @('c') @('y') 'choice'; D 5 $(T 1 'then_branch'; D 6 $then; N 20 5); D 5 $(T 1 'else_branch'; D 6 $else; N 20 5))
    $call = @(Node 'Twice' @('y') @('z') 'call'; T 7 'mine')
    $graph = @(D 1 $node; D 1 $if; D 1 $call; T 2 'main'
        D 5 $(N 1 2; N 2 1; T 8 'w'; D 9 $w; T 12 'weights'); D 5 $(N 1 0; N 2 10; T 8 'nothing'; D 9 @())
        T 10 'a graph'; D 11 (Info 'x' 1 @('batch', 2)); D 11 (Info 'c' 9 @()); D 12 (Info 'z' 1 @('batch', 2)); D 13 (Info 'm' 1 @('batch', 2)); N 91 7)
    $function = @(T 1 'Twice'; T 4 'a'; T 5 'b'; D 7 (Node 'Add' @('a', 'a') @('b') ''); D 9 (N 2 17); T 10 'mine')
    $model = @(N 1 8; T 2 'maker'; T 3 ''; N 5 0; T 6 'a model'; D 7 $graph; D 8 (N 2 17); D 8 $(T 1 'mine'; N 2 1); D 14 $(T 1 'licence'; T 2 'none'); D 25 $function; D 92 @(9))
    $path = Save 'whole' $model
    $m = [OnnxModel]::Open($path); $o = $m.Object
    Assert (Test-Same (Get-Again $o) ([IO.File]::ReadAllBytes($path))) 'a model comes back byte for byte'
    Assert ($o.Unknown().Length -eq 3 -and ($o.Unknown().Number -join ' ') -ceq '90 91 92') 'fields that no contract knows are kept, at every level'
    Assert ($o.Number($o.Field('ir_version'), -1) -eq 8 -and $o.Text($o.Field('producer_name')) -ceq 'maker' -and $o.Text($o.Field('doc_string')) -ceq 'a model') 'who made it, with what and why'
    Assert ($o.Has($o.Field('producer_version')) -and $o.Has($o.Field('model_version')) -and !$o.Has($o.Field('domain')) -and $null -eq $o.Last($o.Field('domain'))) 'an empty text and a zero that the file has are not the same as nothing'
    $entry = $o.Objects($o.Field('metadata_props'))[0]
    Assert ($entry.Text($entry.Field('key')) -ceq 'licence' -and $entry.Text($entry.Field('value')) -ceq 'none') 'metadata'
    $g = $m.Graph
    Assert ($g.Faults.Count -eq 0 -and $g.Nodes.Length -eq 3 -and (($g.Nodes | ForEach-Object ToString) -join ', ') -ceq 'Gemm first, If choice, Twice call') 'nodes in their order'
    $first = $g.Nodes[0]
    Assert ($first.Domain -ceq 'ai.onnx' -and $first.Version -eq 17 -and $g.Nodes[2].Version -eq 1 -and $first.Inputs.Length -eq 3 -and $null -eq $first.Inputs[2]) 'operator sets, and an input that is left out'
    $axis = $first.Attribute('axis'); $list = $first.Attribute('list')
    Assert ($axis.Number($axis.Field('i'), 0) -eq -1 -and ($list.Numbers($list.Field('ints')) -join ' ') -ceq '3 -4') 'numbers below zero'
    Assert ($first.Object.Text($first.Object.Field('doc_string')) -ceq 'why it is here') 'what a node says of itself'
    $body = $g.Nodes[1].Bodies[0]
    Assert ($g.Nodes[1].Bodies.Count -eq 2 -and [object]::ReferenceEquals($body.Nodes[0].Inputs[0], $g.Find('m')) -and $g.Find('m').Users.Count -eq 2 -and [object]::ReferenceEquals($g.Find('m').Maker, $first)) 'a body uses the values around it'
    Assert ([object]::ReferenceEquals($g.Nodes[2].Function, $m.Functions[0]) -and $m.Functions[0].Nodes[0].Version -eq 17 -and $m.Graphs().Length -eq 4) 'a function of the model is what a node calls'

    # On ScriptType: types, and where each thing comes from.
    $member = $first.Member()
    Assert ([ScriptTypeMember]::Tooltip($member).StartsWith('[F32[batch,2]] Gemm([F32[batch,2]] $x, [F32[2]] $w, [none]', [StringComparison]::Ordinal)) 'a node is an operation with typed parameters'
    $all = [IO.File]::ReadAllBytes($path); $nodeBytes = [byte[]] $node
    Assert (Test-Same ([byte[]] $all[$member.SourceOffset..($member.SourceOffset + $nodeBytes.Length - 1)]) $nodeBytes) 'a node says at which byte it stands'
    Assert ((Test-Same $member.SourceSha256 ([Security.Cryptography.SHA256]::HashData($all))) -and $member.SourceFile -ceq $path) 'and in which file, by path and SHA-256'
    $contract = $g.Contract()
    Assert ($contract.Name -ceq 'main' -and @($contract.Members | Where-Object Operation).Count -eq 3 -and [ScriptTypeMember]::SameSource($contract.Members[-3], $member)) 'a graph is a contract'
    $half = $g.Find('nothing').Tensor
    Assert ($half.Element.Name -ceq 'FLOAT16' -and [ScriptTypeReference]::Same($half.Type.Reference, [OnnxTensor]::Of($half.Object).Type.Reference) -and ![ScriptTypeReference]::Same($half.Element.Type, [OnnxSchema]::ElementOf(1).Type)) 'a FLOAT16 is itself and no F32'
    Assert ($half.Raw() -and $half.Size() -eq 0 -and $half.Count() -eq 0) 'a tensor of nothing that has raw data'
    Assert ([BitConverter]::ToSingle($g.Find('w').Tensor.Bytes(4, 4), 0) -eq -2.0) 'a part of a tensor'
    $copy = [IO.Path]::Combine($work, 'copy.onnx'); $m.Save($copy)
    Assert (Test-Same ([IO.File]::ReadAllBytes($copy)) $all) 'Save writes the same file'
    Assert ((Get-Refusal { $m.Save($path) }) -ceq 'IOException' -and (Test-Same ([IO.File]::ReadAllBytes($path)) $all)) 'and never over the one it reads from'
    $m.Close()

    # Spellings that protobuf allows and nobody has to write.
    $odd = @{
        'numbers spelled longer than they have to be' = $model + @(8, 0x88, 0x80, 0) + @(0xA8, 0, 5) + @(0x32, 0x83, 0x80, 0, 100, 111, 99)
        'a number with more than 64 bits' = $model + @(40) + @(0xFF) * 9 + @(0x7F)
        'groups in groups' = $model + @(V (77 * 8 + 3); N 1 5; V (9 * 8 + 3); V (9 * 8 + 4); V (77 * 8 + 4))
        'a known field in another form' = $model + @(D 1 @(1, 2))
        'numbers of four and eight bytes that are unknown' = $model + @(V (80 * 8 + 1); 1..8; V (81 * 8 + 5); 1..4)
    }
    foreach ($what in $odd.Keys) {
        $bytes = [byte[]] $odd[$what]
        Assert (Test-Same (Get-Again ([OnnxModel]::Read([ByteSource]::Over($bytes)).Object)) $bytes) $what
    }
    $loose = [OnnxTensor]::Of([ProtobufObject]::Read([OnnxSchema]::Known.Tensor, [ByteSource]::Over([byte[]] @(N 1 3; N 2 1; V (4 * 8 + 5); [BitConverter]::GetBytes([float] 1.5); D 4 $w))))
    Assert ((($loose.Object.Numbers($loose.Object.Field('float_data')) | ForEach-Object { [BitConverter]::Int32BitsToSingle([BitConverter]::ToInt32([BitConverter]::GetBytes($_), 0)) }) -join ' ') -ceq '1.5 1.5 -2') 'numbers packed and one by one in the same field'
    Assert ([OnnxSchema]::ElementOf(99).Name -ceq 'element 99' -and [OnnxSchema]::ElementOf(99).Type.Kind -eq [ScriptTypeReferenceKind]::Unresolved) 'an element from a later time stays unresolved'

    # Numbers beside the model.
    [IO.File]::WriteAllBytes([IO.Path]::Combine($work, 'w.bin'), [byte[]] (@(0) * 4 + $w))
    function Beside([string] $location, [string] $offset, [string] $length) { $t = @(N 1 2; N 2 1; T 8 'w'; D 13 $(T 1 'location'; T 2 $location); D 13 $(T 1 'offset'; T 2 $offset); D 13 $(T 1 'length'; T 2 $length); N 14 1); $opened = [OnnxModel]::Open((Save ([guid]::NewGuid()) (D 7 (D 5 $t)))); try { , $opened.Graph.Tensors[0].Bytes(0, 8) } finally { $opened.Close() } }
    Assert (Test-Same (Beside 'w.bin' '4' '8') $w) 'a tensor in a file of its own'
    Assert ((Get-Refusal { Beside 'w.bin' '4' '80' }) -ceq 'InvalidDataException') 'that is as long as the model says'
    foreach ($location in '../w.bin', 'a/../../w.bin', [IO.Path]::Combine($work, 'w.bin')) { Assert ((Get-Refusal { Beside $location '4' '8' }) -ceq 'InvalidDataException') "and stands in the model's directory: $($location.Replace($work, '<full path>'))" }

    # Cut anywhere, a model is refused or, where a field ends, read as what is left. Nothing else happens.
    $refused = 0; $kept = 0; $bytes = [byte[]] $model
    for ($length = 0; $length -lt $bytes.Length; $length++) {
        $part = [byte[]]::new($length); [Array]::Copy($bytes, $part, $length)
        try { if (!(Test-Same (Get-Again ([ProtobufObject]::Read([OnnxSchema]::Known.Model, [ByteSource]::Over($part)))) $part)) { throw 'changed' }; $kept++ }
        catch { if ($_.Exception.GetBaseException() -isnot [IO.InvalidDataException]) { throw }; $refused++ }
    }
    Assert ($kept -eq 11 -and $refused -eq $bytes.Length - 11) "$($bytes.Length) lengths of a model: $refused refused, $kept ends of a field"
    $deep = @(); for ($i = 0; $i -lt 60; $i++) { $deep = @(D 1 (D 5 (D 6 $deep))) }
    Assert ((Get-Refusal { [ProtobufObject]::Read([OnnxSchema]::Known.Model, [ByteSource]::Over([byte[]] @(D 7 $deep))) }) -ceq 'InvalidDataException') 'messages more than 100 deep are refused'

    # A tensor of 64 MB stays in its file.
    $big = [IO.Path]::Combine($work, 'big.onnx'); $size = 67108864
    $tensor = [byte[]] @(N 1 ($size / 4); N 2 1; T 8 'big'; V (9 * 8 + 2); V $size); $front = [byte[]] @(V (5 * 8 + 2); V ($tensor.Length + $size); $tensor); $front = [byte[]] @(V (7 * 8 + 2); V ($front.Length + $size); $front)
    $file = [IO.File]::Create($big); $file.Write($front); $file.SetLength($front.Length + $size); $file.Dispose()
    $before = [GC]::GetAllocatedBytesForCurrentThread(); $m = [OnnxModel]::Open($big); $last = $m.Graph.Tensors[0].Bytes($size - 4, 4); $used = [GC]::GetAllocatedBytesForCurrentThread() - $before; $m.Close()
    Assert ($last.Length -eq 4 -and $used -lt 1048576) 'a tensor of 64 MB is read by its place, with less than 1 MB of memory'
    "$script:count checks passed"
} finally { [IO.Directory]::Delete($work, $true) }
