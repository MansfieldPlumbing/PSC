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
function Erf($X){ $z=[Math]::Abs($X); $t=1/(1+0.3275911*$z); $e=1-((((1.061405429*$t-1.453152027)*$t+1.421413741)*$t-0.284496736)*$t+0.254829592)*$t*[Math]::Exp(-$z*$z); $X -lt 0 ? -$e : $e }
function Gel($v){ $v*0.5*(1+(Erf ($v/[Math]::Sqrt(2)))) }
function Four($f){ [ordered]@{ 'a f(b) (right)'={ param($a,$b) $a*(& $f $b) }.GetNewClosure(); 'b f(b)'={ param($a,$b) $b*(& $f $b) }.GetNewClosure(); 'a f(a)'={ param($a,$b) $a*(& $f $a) }.GetNewClosure() } }
$one=@{}
$rules=[ordered]@{
  'sigmoid'=@{ G={ param($g,$t) $g.Sigmoid($t) }; F={ param($v) 1/(1+[Math]::Exp(-$v)) } }
  'tanh'=@{ G={ param($g,$t) $g.Tanh($t) }; F={ param($v) [Math]::Tanh($v) } }
  'relu'=@{ G={ param($g,$t) $g.Relu($t) }; F={ param($v) [Math]::Max(0.0,$v) } }
  'line 2b+1'=@{ G={ param($g,$t) $g.LinearScale($t,2,1) }; F={ param($v) 2*$v+1 } }
  'root of b+3'=@{ G={ param($g,$t) $g.SquareRoot($t,1,3) }; F={ param($v) [Math]::Sqrt($v+3) } }
  'sigmoid of 1.7b'=@{ G={ param($g,$t) $g.Sigmoid($g.LinearScale($t,1.7,0)) }; F={ param($v) 1/(1+[Math]::Exp(-1.7*$v)) } }
  'gelu as erf'=@{ G={ param($g,$t) $g.Gelu($t) }; F={ param($v) $z=[Math]::Abs($v)/[Math]::Sqrt(2); $q=1/(1+0.3275911*$z); $e=1-((((1.061405429*$q-1.453152027)*$q+1.421413741)*$q-0.284496736)*$q+0.254829592)*$q*[Math]::Exp(-$z*$z); $v*0.5*(1+($v -lt 0 ? -$e : $e)) } }
  'gelu own operator'=@{ G={ param($g,$t) $g.Call('ACTIVATION_GELU',[DmlTensorRef[]]@($t),[uint[][]]@(,$t.Spec.Sizes),@{})[0] }; F={ param($v) $z=[Math]::Abs($v)/[Math]::Sqrt(2); $q=1/(1+0.3275911*$z); $e=1-((((1.061405429*$q-1.453152027)*$q+1.421413741)*$q-0.284496736)*$q+0.254829592)*$q*[Math]::Exp(-$z*$z); $v*0.5*(1+($v -lt 0 ? -$e : $e)) } }
}
$s=[uint[]](1,8,6,10)
foreach($r in $rules.Keys){ $q=$rules[$r]
  Try-Form "a times $r, by split" $s 1 { param($g,$x) $t=$g.Split($x,2,1); $g.Mul($t[0],(& $q.G $g $t[1])) } (Four $q.F)
  Try-Form "a times $r, by slice" $s 1 { param($g,$x) $g.Mul($g.Slice($x,1,0,4),(& $q.G $g $g.Slice($x,1,4,4))) } (Four $q.F) }
$q=$rules['sigmoid']
Try-Form 'split, promised alignment 0' $s 1 { param($g,$x) $t=$g.Split($x,2,1); $m=$g.Mul($t[0],$g.Sigmoid($t[1])); foreach($n in $g.Nodes){ $fields=$g.Map.Fields[[int]$n.OpType]; foreach($f in $fields){ if($f.Kind -eq 'Tensor'){ $td=[NativeArena]::RP($n.OpDescPtr,$f.Offset); if($td -ne [IntPtr]::Zero){ [NativeArena]::W32([NativeArena]::RP($td,8),40,0) } }elseif($f.Kind -eq 'Tensors'){ $b=[NativeArena]::RP($n.OpDescPtr,$f.Offset); 0,1 | ForEach-Object { [NativeArena]::W32([NativeArena]::RP($b,16*$_+8),40,0) } } } }; $m } (Four $q.F)
Try-Form 'split, driver kernels off' $s 1 { param($g,$x) $g.ExecutionFlags=2; $t=$g.Split($x,2,1); $g.Mul($t[0],$g.Sigmoid($t[1])) } (Four $q.F)
Try-Form 'split, sum in place of product: a+sig(b)' $s 1 { param($g,$x) $t=$g.Split($x,2,1); $g.Add($t[0],$g.Sigmoid($t[1])) } ([ordered]@{ 'a+sig b (right)'={ param($a,$b) $a+1/(1+[Math]::Exp(-$b)) }; 'b+sig b'={ param($a,$b) $b+1/(1+[Math]::Exp(-$b)) } })
Try-Form 'split, copy of a only, a*sig(b)' $s 1 { param($g,$x) $t=$g.Split($x,2,1); $g.Mul($g.Permute($t[0],$t[0].Spec.Sizes,$null),$g.Sigmoid($t[1])) } (Four $q.F)
Try-Form 'unequal halves: 3 and 5 channels cut to 3' ([uint[]](1,6,6,10)) 1 { param($g,$x) $o=[uint[][]]@([uint[]](1,3,6,10),[uint[]](1,1,6,10),[uint[]](1,2,6,10)); $t=$g.Call('SPLIT',[DmlTensorRef[]]@($x),$o,@{Axis=1}); $g.Mul($t[0],$g.Sigmoid($g.Join([DmlTensorRef[]]@($t[1],$t[2]),1))) } (Four $q.F)
