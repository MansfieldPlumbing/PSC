$ErrorActionPreference='Stop'; Set-StrictMode -Version Latest
. (Join-Path $PSScriptRoot 'DirectML.ps1')
$map=[DmlMap]::Open((Join-Path $PSScriptRoot '../directml-map')); $index=([D3D12Context]::Cards() | Where-Object { $_.IsSoftware() } | Select-Object -First 1).Index; $ctx=[D3D12Context]::new($index)
$none=[Collections.Generic.Dictionary[string,byte[]]]::new()
function Sig($v){ 1/(1+[Math]::Exp(-$v)) }
function Try-Form([string]$Name,[uint[]]$Size,[int]$Axis,[scriptblock]$Build,[Collections.IDictionary]$Want,[uint]$Type=1){
    $dice=[Random]::new(3); [int]$n=$Size[0]*$Size[1]*$Size[2]*$Size[3]; $v=[float[]]::new($n); for($i=0;$i -lt $n;$i++){ $v[$i]=4*$dice.NextDouble()-2 }; $bytes=[byte[]]::new(4*$n); [Buffer]::BlockCopy($v,0,$bytes,0,4*$n)
    $g=[DmlGraph]::new($ctx,$map); $x=$g.Input('x',$Size,$Type); foreach($o in @(& $Build $g $x)){ $g.Outputs.Add($o) }
    try{ $run=$g.Compile($none) }catch{ "$Name`: $($_.Exception.Message)"; return }
    $feed=[Collections.Generic.Dictionary[string,byte[]]]::new(); $feed['x']=$bytes; $run.Run($feed)
    [int]$inner=1; for($i=$Axis+1;$i -lt 4;$i++){ $inner*=$Size[$i] }; [int]$half=$Size[$Axis]/2*$inner; $text=@()
    for($k=0;$k -lt $g.Outputs.Count;$k++){
        $raw=$run.ReadOutput($k); $got=[float[]]::new($n/2); [Buffer]::BlockCopy($raw,0,$got,0,[Math]::Min($raw.Length,2*$n)); $hit=@()
        foreach($w in $Want.Keys){ $worst=0.0; for($at=0;$at -lt $n/2;$at++){ $from=[Math]::Floor($at/$half)*2*$half+$at%$half; $worst=[Math]::Max($worst,[Math]::Abs((& $Want[$w] $v[$from] $v[$from+$half])-$got[$at])) }; if($worst -lt 0.0001){ $hit+=$w } }
        $text+=$hit ? ($hit -join '/') : 'something else'
    }
    "$Name`: $($text -join ' | ')   ($($g.Nodes.Count) nodes, temporary $($run.TemporaryBytes))"; $run.Dispose()
}
$gates=[ordered]@{ 'a sig b (right)'={ param($a,$b) $a*(Sig $b) }; 'b sig b'={ param($a,$b) $b*(Sig $b) }; 'a sig a'={ param($a,$b) $a*(Sig $a) }; 'b sig a'={ param($a,$b) $b*(Sig $a) }; 'a'={ param($a,$b) $a }; 'b'={ param($a,$b) $b }; 'a b'={ param($a,$b) $a*$b }; 'a a'={ param($a,$b) $a*$a }; 'b b'={ param($a,$b) $b*$b }; 'a+b'={ param($a,$b) $a+$b }; 'b+b'={ param($a,$b) 2*$b };'a-b'={ param($a,$b) $a-$b };'b-a'={ param($a,$b) $b-$a };'0'={ param($a,$b) 0 } }
$s=[uint[]](1,8,6,10)
Try-Form 'split, both out' $s 1 { param($g,$x) $g.Split($x,2,1) } $gates
Try-Form 'slice, both out' $s 1 { param($g,$x) $g.Slice($x,1,0,4); $g.Slice($x,1,4,4) } $gates
Try-Form 'split, a*sig(b)' $s 1 { param($g,$x) $t=$g.Split($x,2,1); $g.Mul($t[0],$g.Sigmoid($t[1])) } $gates
Try-Form 'split, sig(b)*a' $s 1 { param($g,$x) $t=$g.Split($x,2,1); $g.Mul($g.Sigmoid($t[1]),$t[0]) } $gates
Try-Form 'split, b*sig(a)' $s 1 { param($g,$x) $t=$g.Split($x,2,1); $g.Mul($t[1],$g.Sigmoid($t[0])) } $gates
Try-Form 'split, a*b' $s 1 { param($g,$x) $t=$g.Split($x,2,1); $g.Mul($t[0],$t[1]) } $gates
Try-Form 'split, a+b' $s 1 { param($g,$x) $t=$g.Split($x,2,1); $g.Add($t[0],$t[1]) } $gates
Try-Form 'split, a-b' $s 1 { param($g,$x) $t=$g.Split($x,2,1); $g.Subtract($t[0],$t[1]) } $gates
Try-Form 'split, copies, a*sig(b)' $s 1 { param($g,$x) $t=$g.Split($x,2,1); $a=$g.Permute($t[0],$t[0].Spec.Sizes,$null); $b=$g.Permute($t[1],$t[1].Spec.Sizes,$null); $g.Mul($a,$g.Sigmoid($b)) } $gates
Try-Form 'split of a sum, a*sig(b)' $s 1 { param($g,$x) $t=$g.Split($g.LinearScale($x,1,0),2,1); $g.Mul($t[0],$g.Sigmoid($t[1])) } $gates
Try-Form 'split, a*sig(b), and a, b out' $s 1 { param($g,$x) $t=$g.Split($x,2,1); $g.Mul($t[0],$g.Sigmoid($t[1])); $t[0]; $t[1] } $gates
Try-Form 'split axis 3, a*sig(b)' ([uint[]](1,1,6,16)) 3 { param($g,$x) $t=$g.Split($x,2,3); $g.Mul($t[0],$g.Sigmoid($t[1])) } $gates
Try-Form 'split axis 2, a*sig(b)' ([uint[]](1,1,16,6)) 2 { param($g,$x) $t=$g.Split($x,2,2); $g.Mul($t[0],$g.Sigmoid($t[1])) } $gates
Try-Form 'split big, a*sig(b)' ([uint[]](1,16,64,64)) 1 { param($g,$x) $t=$g.Split($x,2,1); $g.Mul($t[0],$g.Sigmoid($t[1])) } $gates
Try-Form 'split, only the second' $s 1 { param($g,$x) $g.Split($x,2,1)[1] } $gates
Try-Form 'split, sig(b) alone' $s 1 { param($g,$x) $g.Sigmoid($g.Split($x,2,1)[1]) } ([ordered]@{ 'sig b (right)'={ param($a,$b) Sig $b }; 'sig a'={ param($a,$b) Sig $a } })
Try-Form 'split, sig(a) and sig(b)' $s 1 { param($g,$x) $t=$g.Split($x,2,1); $g.Sigmoid($t[0]); $g.Sigmoid($t[1]) } ([ordered]@{ 'sig b'={ param($a,$b) Sig $b }; 'sig a'={ param($a,$b) Sig $a } })
Try-Form 'split, a and sig(b)' $s 1 { param($g,$x) $t=$g.Split($x,2,1); $t[0]; $g.Sigmoid($t[1]) } ($gates+([ordered]@{ 'sig b'={ param($a,$b) Sig $b }; 'sig a'={ param($a,$b) Sig $a } }))
Try-Form 'two splits, a from one, b from the other' $s 1 { param($g,$x) $g.Mul($g.Split($x,2,1)[0],$g.Sigmoid($g.Split($x,2,1)[1])) } $gates
Try-Form 'split order b,a: a first added' $s 1 { param($g,$x) $t=$g.Split($x,2,1); $q=$g.Sigmoid($t[1]); $r=$g.LinearScale($t[0],1,0); $g.Mul($r,$q) } $gates
Try-Form 'split in 4, parts 0 and 2' $s 1 { param($g,$x) $t=$g.Split($x,4,1); $g.Join([DmlTensorRef[]]@($g.Mul($t[0],$g.Sigmoid($t[2])),$g.Mul($t[1],$g.Sigmoid($t[3]))),1) } $gates
Try-Form 'split with strides said, a*sig(b)' $s 1 { param($g,$x) $o=[uint[]](1,4,6,10); $st=[DmlGraph]::Packed($o); $p=$g.Ctx.Arena.Alloc(32); $specs=[DmlTensorSpec[]]@(0,1 | ForEach-Object { $q=[DmlGraph]::MakeSpec(1,0,$o,$st); $g.WriteTensorDescAt([IntPtr]::Add($p,16*$_),$q); $q }); $d=$g.Ctx.Arena.Alloc(32); [NativeArena]::WP($d,0,$g.AllocTensorDesc($x.Spec)); [NativeArena]::W32($d,8,2); [NativeArena]::WP($d,16,$p); [NativeArena]::W32($d,24,1); $t=$g.AddNode(62,$d,[DmlTensorRef[]]@($x),$specs); $g.Mul($t[0],$g.Sigmoid($t[1])) } $gates
Try-Form 'slice, a*sig(b)' $s 1 { param($g,$x) $g.Mul($g.Slice($x,1,0,4),$g.Sigmoid($g.Slice($x,1,4,4))) } $gates
