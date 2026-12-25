#requires -Version 7.4
# Checks the graph builder in two parts.
#   Descriptions: every different call of the map's kept graphs is written again and read back from memory. Needs no graphics card.
#   Answers: each method runs in DirectML and is compared with sums done here, one operator to a graph and then all joined. Needs Windows.
#     pwsh -NoProfile -File transfer/directml-graph/Test-DirectML.ps1 [-Software] [-AdapterIndex 1]
# -Software takes Microsoft's software renderer, which every Windows has. Without a number the card with the most memory is taken.
# -Vulkan runs the same graphs, with the same answers to reach, by ../spirv-kernels instead of DirectML: on Windows, Linux or a phone.
# Ends with 2, not 0, where there is no DirectML: then the answers are NOT checked.
param([int]$AdapterIndex=-1,[switch]$Software,[switch]$Vulkan)
$ErrorActionPreference='Stop'; Set-StrictMode -Version Latest
. (Join-Path $PSScriptRoot 'DirectML.ps1')
$script:wrong=0
function Test-That([bool]$Holds,[string]$What){ if(!$Holds){ $script:wrong++ }; "$($Holds ? 'PASS' : 'FAIL') $What" }
$map=[DmlMap]::Open((Join-Path $PSScriptRoot '../directml-map'))

# --- Descriptions. The context has memory and nothing else.
$paper=[D3D12Context][Runtime.CompilerServices.RuntimeHelpers]::GetUninitializedObject([D3D12Context]); $paper.Arena=[NativeArena]::new()
[int]$many=0;[int]$other=0; $kinds=[Collections.Generic.HashSet[string]]::new(); $seen=[Collections.Generic.HashSet[string]]::new()
foreach($call in @($map.Graph('StableDiffusion'))+@($map.Graph('Demucs'))){
    $shape=@($call.In | ForEach-Object { $_ -join 'x' }) -join ' '; $settings=@($call.Settings.GetEnumerator() | ForEach-Object { "$($_.Key)=$($_.Value)" }) -join ';'
    if(!$seen.Add("$($call.Op) $($call.Role) $shape $(@($call.Strides | ForEach-Object { $_ -join 'x' }) -join ' ') $settings")){ continue }
    $g=[DmlGraph]::new($paper,$map); $fields=@($map.Fields[$call.Op] | Where-Object Role -eq 'Input'); $inputs=[Collections.Generic.List[DmlTensorRef]]::new(); [int]$next=0
    # an optional input that this call leaves out is $null here
    foreach($field in $fields){ if($field.Kind -eq 'Tensor' -and $call.Role -notcontains $field.Field){ $inputs.Add($null); continue }; do{
        $type=$field.Field -eq 'IndicesTensor' ? 3 : $call.Type; $x=$g.Input("in$next",[uint[]]$call.In[$next],$type); if($next -lt $call.Strides.Length -and $call.Strides[$next]){ $x=$g.See($x,[uint[]]$call.In[$next],[uint[]]$call.Strides[$next]) }; $inputs.Add($x); $next++ }while($field.Kind -eq 'Tensors' -and $next -lt $call.In.Length) }
    $given=@{}; foreach($one in $call.Settings.GetEnumerator()){ $given[$one.Key]=$one.Value.Contains(',') ? $one.Value.Split(',') : $one.Value }
    foreach($field in $map.Fields[$call.Op]){ if($field.CountField){ $given.Remove($field.CountField) } }      # Call works these out
    $sizes=[uint[][]]::new($call.Out.Length); for([int]$k=0;$k -lt $sizes.Length;$k++){ $sizes[$k]=[uint[]]$call.Out[$k] }
    $null=$g.Call($call.Name,$inputs.ToArray(),$sizes,$given,[uint]$call.Type); $read=$map.Read($g,'again')[0]; $many++; $null=$kinds.Add($call.Name)
    $again=@($read.Settings.GetEnumerator() | ForEach-Object { "$($_.Key)=$($_.Value)" }) -join ';'
    if($again -ne $settings -or ($read.Role -join ' ') -ne ($call.Role -join ' ') -or (@($read.In | ForEach-Object { $_ -join 'x' }) -join ' ') -ne $shape){ if($other++ -lt 5){ "     $($call.Name): $settings $($call.Role) became $again $($read.Role)" } }
}
Test-That ($other -eq 0) "$many different calls of $($kinds.Count) kinds, written and read back as they were"
$g=[DmlGraph]::new($paper,$map); $x=$g.Input('x',(1,8,4,4),1); $y=$g.GroupNorm($x,2,'w','b',1e-5); $z=$g.Normalize($x,$null,$x,[uint[]]@(3),1e-5)
Test-That ("$($g.Nodes[0].Slots)" -eq '0' -and "$($g.Nodes[3].Slots)" -eq '0 2') 'an input that is left out keeps its place, so the next one is still the offset'
foreach($bad in @{ N='SLICE'; S=@{ Offsets=0,0; Sizes=1,1 }; W='needs Strides' },@{ N='ACTIVATION_RELU'; S=@{ Alpha=1 }; W='has no Alpha' },@{ N='RELU'; S=@{}; W='no operator' }){
    [string]$said=''; try{ $null=$g.Call($bad.N,[DmlTensorRef[]]@($x),[uint[][]]@(,[uint[]]@(1,8,4,4)),$bad.S) }catch{ $said=$_.Exception.Message }; Test-That $said.Contains($bad.W) "refused: $said"
}
$halves=[uint[][]]@([uint[]]@(1,4,4,4),[uint[]]@(1,4,4,4)); [string]$said=''
$g=[DmlGraph]::new($paper,$map); $two=$g.Call('SPLIT',[DmlTensorRef[]]@($g.Input('x',(1,8,4,4),1)),$halves,@{ Axis=1 }); $null=$g.Mul($g.Sigmoid($two[1]),$two[0]); try{ $g.CheckGates() }catch{ $said=$_.Exception.Message }
Test-That $said.Contains('mixes the two up') "refused: $said"
$g=[DmlGraph]::new($paper,$map); $x=$g.Input('x',(1,8,4,4),1); $two=$g.Split($x,2,1); $null=$g.Mul($two[0],$g.Sigmoid($two[1])); $null=$g.Silu($two[0]); $two=$g.Call('SPLIT',[DmlTensorRef[]]@($x),$halves,@{ Axis=1 }); $null=$g.Mul($two[0],$g.Tanh($two[1])); $g.CheckGates()
Test-That $true 'not refused: the same gate by Split, x times its own sigmoid, and SPLIT with tanh'
if(!$Vulkan){ $paper.Arena.Dispose() }
if($script:wrong){ throw "$($script:wrong) checks of the descriptions failed." }

# --- Answers.
if($Vulkan){
    foreach($one in 'Kernels.ps1','Vulkan.ps1'){ . (Join-Path $PSScriptRoot "../spirv-kernels/$one") }; $chip=[VulkanDevice]::new($AdapterIndex); $ctx=$paper; $with="Vulkan $($chip.Chip.Version)"; $on=$chip.Chip.Name
}else{
    if(!$IsWindows){ Write-Warning 'DirectML is part of Windows. The answers were NOT checked.'; exit 2 }
    $cards=[D3D12Context]::Cards(); foreach($one in $cards){ "     $($one.Index)  $($one.Name)$($one.IsSoftware() ? ', software' : '')" }
    if($Software){ $AdapterIndex=($cards | Where-Object { $_.IsSoftware() } | Select-Object -First 1).Index }
    $ctx=[D3D12Context]::new($AdapterIndex); $on=$ctx.AdapterInfo.Name
    $file=[Diagnostics.Process]::GetCurrentProcess().Modules | Where-Object ModuleName -eq 'DirectML.dll' | Select-Object -First 1; $with="DirectML $($file ? $file.FileVersionInfo.ProductVersion : 'unknown')"
}
function New-Run([DmlGraph]$Graph,[Collections.Generic.Dictionary[string,byte[]]]$Weights){ return $Vulkan ? [VulkanGraph]::new($chip,$Graph,$Weights) : $Graph.Compile($Weights) }
"On $on with $with, $([Runtime.InteropServices.RuntimeInformation]::OSDescription), PowerShell $($PSVersionTable.PSVersion)"

# Four axes of plain numbers, and the sums done slowly.
class Block {
    [int[]]$Size; [double[]]$V
    Block([int[]]$Size){ $this.Size=$Size; $this.V=[double[]]::new($Size[0]*$Size[1]*$Size[2]*$Size[3]) }
    static [Block] Random([int[]]$Size,[int]$Seed){ $b=[Block]::new($Size); $dice=[Random]::new($Seed); for([int]$i=0;$i -lt $b.V.Length;$i++){ $b.V[$i]=[double][Half](4*$dice.NextDouble()-2) }; return $b }
    [int] At([int]$n,[int]$c,[int]$h,[int]$w){ return (($n*$this.Size[1]+$c)*$this.Size[2]+$h)*$this.Size[3]+$w }
    [byte[]] Bytes([int]$Type){ $o=[byte[]]::new((($Type -eq 1 ? 4 : 2)*$this.V.Length+3) -band -4); for([int]$i=0;$i -lt $this.V.Length;$i++){ if($Type -eq 1){ [BitConverter]::GetBytes([float]$this.V[$i]).CopyTo($o,4*$i) }else{ [BitConverter]::GetBytes([Half]$this.V[$i]).CopyTo($o,2*$i) } }; return $o }
    # Fills a block of this size from a rule: which number stands at n, c, h, w.
    static [Block] Of([int[]]$Size,[scriptblock]$Rule){ $made=[Block]::new($Size); [int]$place=0; for([int]$n=0;$n -lt $Size[0];$n++){ for([int]$c=0;$c -lt $Size[1];$c++){ for([int]$h=0;$h -lt $Size[2];$h++){ for([int]$w=0;$w -lt $Size[3];$w++){ $made.V[$place++]=[double](& $Rule $n $c $h $w) } } } }; return $made }
}
function Get-Sigmoid([double]$X){ return 1/(1+[Math]::Exp(-$X)) }
function Get-Erf([double]$X){ [double]$sum=$X;[double]$term=$X; for([int]$n=1;$n -lt 60;$n++){ $term*=-$X*$X/$n; $sum+=$term/(2*$n+1) }; return 2/[Math]::Sqrt([Math]::PI)*$sum }
function Get-Norm([Block]$X,[int]$Lines){ # each run of this many numbers to mean 0 and variance 1
    $o=[Block]::new($X.Size); for([int]$at=0;$at -lt $X.V.Length;$at+=$Lines){ [double]$m=0;[double]$v=0; for([int]$i=0;$i -lt $Lines;$i++){ $m+=$X.V[$at+$i]/$Lines }; for([int]$i=0;$i -lt $Lines;$i++){ $v+=[Math]::Pow($X.V[$at+$i]-$m,2)/$Lines }; for([int]$i=0;$i -lt $Lines;$i++){ $o.V[$at+$i]=($X.V[$at+$i]-$m)/[Math]::Sqrt($v+1e-5) } }; return $o
}
function Get-Product([Block]$A,[Block]$B,[bool]$TurnB,[double]$Alpha){ [int]$k=$A.Size[3]; return [Block]::Of(@($A.Size[0],$A.Size[1],$A.Size[2],($TurnB ? $B.Size[2] : $B.Size[3])),{ param($n,$c,$h,$w) [double]$s=0; for([int]$i=0;$i -lt $k;$i++){ $s+=$A.V[$A.At($n,$c,$h,$i)]*($TurnB ? $B.V[$B.At($n,$c,$w,$i)] : $B.V[$B.At($n,$c,$i,$w)]) }; $Alpha*$s }) }
function Get-Softmax([Block]$X){ $o=[Block]::new($X.Size); [int]$k=$X.Size[3]; for([int]$at=0;$at -lt $o.V.Length;$at+=$k){ [double]$s=0; for([int]$i=0;$i -lt $k;$i++){ $s+=[Math]::Exp($X.V[$at+$i]) }; for([int]$i=0;$i -lt $k;$i++){ $o.V[$at+$i]=[Math]::Exp($X.V[$at+$i])/$s } }; return $o }
# Every output number is a sum over the taps, or every input number is spread over them when it goes back.
function Get-Convolution([Block]$X,[Block]$W,[Block]$B,[int[]]$Stride,[int[]]$Dilation,[int[]]$Pads,[bool]$Back,[int[]]$Size){
    $o=[Block]::Of($Size,{ param($n,$c,$h,$w) $B ? $B.V[$c] : 0 }); [int]$from=$X.Size[1];[int]$to=$Size[1]; $small=$Back ? $X : $o; $large=$Back ? $o : $X
    for([int]$i=0;$i -lt $small.Size[2];$i++){ for([int]$j=0;$j -lt $small.Size[3];$j++){ for([int]$u=0;$u -lt $W.Size[2];$u++){ for([int]$v=0;$v -lt $W.Size[3];$v++){
        [int]$y=$i*$Stride[0]+$u*$Dilation[0]-$Pads[0];[int]$z=$j*$Stride[1]+$v*$Dilation[1]-$Pads[1]; if($y -lt 0 -or $z -lt 0 -or $y -ge $large.Size[2] -or $z -ge $large.Size[3]){ continue }
        for([int]$c=0;$c -lt $from;$c++){ for([int]$d=0;$d -lt $to;$d++){ if($Back){ $o.V[$o.At(0,$d,$y,$z)]+=$X.V[$X.At(0,$c,$i,$j)]*$W.V[$W.At($c,$d,$u,$v)] }else{ $o.V[$o.At(0,$d,$i,$j)]+=$X.V[$X.At(0,$c,$y,$z)]*$W.V[$W.At($d,$c,$u,$v)] } } }
    } } } }; return $o
}
$x=[Block]::Random((1,8,6,10),1); $y=[Block]::Random((1,8,6,10),2); $gain=[Block]::Random((1,8,1,1),3); $shift=[Block]::Random((1,8,1,1),4); $rows=[Block]::Random((1,4,7,16),5); $keys=[Block]::Random((1,4,9,16),6)
$line=[Block]::Random((1,1,1,10),7); $lineShift=[Block]::Random((1,1,1,10),8); $flat=[Block]::Random((1,1,12,32),9); $dense=[Block]::Random((1,1,20,32),10); $denseShift=[Block]::Random((1,1,1,20),11); $table=[Block]::Random((1,1,30,16),12)
$tap3=[Block]::Random((5,8,3,3),13); $bias5=[Block]::Random((1,5,1,1),14); $tapUneven=[Block]::Random((5,8,1,4),15); $tapBack=[Block]::Random((8,5,4,2),16)
$pick=17,0,29,4,4; $halfSizes=[uint[][]]@([uint[]]@(1,4,6,10),[uint[]]@(1,4,6,10))
$cases=[ordered]@{
    'Add'               = @{ G={ $g.Add($a.x,$a.y) }; W=[Block]::Of($x.Size,{ param($n,$c,$h,$w) $x.V[$x.At($n,$c,$h,$w)]+$y.V[$y.At($n,$c,$h,$w)] }) }
    'Add, repeated'     = @{ G={ $g.Add($a.x,$g.Weight('shift',(1,8,1,1),$type)) }; W=[Block]::Of($x.Size,{ param($n,$c,$h,$w) $x.V[$x.At($n,$c,$h,$w)]+$shift.V[$c] }) }
    'Subtract'          = @{ G={ $g.Subtract($a.x,$a.y) }; W=[Block]::Of($x.Size,{ param($n,$c,$h,$w) $x.V[$x.At($n,$c,$h,$w)]-$y.V[$y.At($n,$c,$h,$w)] }) }
    'Mul'               = @{ G={ $g.Mul($a.x,$a.y) }; W=[Block]::Of($x.Size,{ param($n,$c,$h,$w) $x.V[$x.At($n,$c,$h,$w)]*$y.V[$y.At($n,$c,$h,$w)] }) }
    'Divide'            = @{ G={ $g.Divide($a.x,$g.LinearScale($a.y,1,4)) }; W=[Block]::Of($x.Size,{ param($n,$c,$h,$w) $x.V[$x.At($n,$c,$h,$w)]/($y.V[$y.At($n,$c,$h,$w)]+4) }) }
    'Relu'              = @{ G={ $g.Relu($a.x) }; W=[Block]::Of($x.Size,{ param($n,$c,$h,$w) [Math]::Max(0.0,$x.V[$x.At($n,$c,$h,$w)]) }) }
    'Sigmoid'           = @{ G={ $g.Sigmoid($a.x) }; W=[Block]::Of($x.Size,{ param($n,$c,$h,$w) Get-Sigmoid $x.V[$x.At($n,$c,$h,$w)] }) }
    'Tanh'              = @{ G={ $g.Tanh($a.x) }; W=[Block]::Of($x.Size,{ param($n,$c,$h,$w) [Math]::Tanh($x.V[$x.At($n,$c,$h,$w)]) }) }
    'SquareRoot'        = @{ G={ $g.SquareRoot($a.x,0.5,3) }; W=[Block]::Of($x.Size,{ param($n,$c,$h,$w) [Math]::Sqrt($x.V[$x.At($n,$c,$h,$w)]/2+3) }) }
    'Silu'              = @{ G={ $g.Silu($a.x) }; W=[Block]::Of($x.Size,{ param($n,$c,$h,$w) [double]$v=$x.V[$x.At($n,$c,$h,$w)]; $v*(Get-Sigmoid $v) }) }
    'QuickGelu'         = @{ G={ $g.QuickGelu($a.x) }; W=[Block]::Of($x.Size,{ param($n,$c,$h,$w) [double]$v=$x.V[$x.At($n,$c,$h,$w)]; $v*(Get-Sigmoid (1.702*$v)) }) }
    'Gelu'              = @{ G={ $g.Gelu($a.x) }; W=[Block]::Of($x.Size,{ param($n,$c,$h,$w) [double]$v=$x.V[$x.At($n,$c,$h,$w)]; $v*(1+(Get-Erf ($v/[Math]::Sqrt(2))))/2 }) }
    'Transpose'         = @{ G={ $g.Transpose($a.x,(0,2,3,1)) }; W=[Block]::Of((1,6,10,8),{ param($n,$c,$h,$w) $x.V[$x.At($n,$w,$c,$h)] }) }
    'Slice'             = @{ G={ $g.Slice($a.x,2,1,4) }; W=[Block]::Of((1,8,4,10),{ param($n,$c,$h,$w) $x.V[$x.At($n,$c,($h+1),$w)] }) }
    'SPLIT, first'      = @{ G={ $g.Call('SPLIT',[DmlTensorRef[]]@($a.x),$halfSizes,@{ Axis=1 })[0] }; W=[Block]::Of((1,4,6,10),{ param($n,$c,$h,$w) $x.V[$x.At($n,$c,$h,$w)] }) }
    'SPLIT, second'     = @{ G={ $g.Call('SPLIT',[DmlTensorRef[]]@($a.x),$halfSizes,@{ Axis=1 })[1] }; W=[Block]::Of((1,4,6,10),{ param($n,$c,$h,$w) $x.V[$x.At($n,($c+4),$h,$w)] }) }
    'Gate by Split'     = @{ G={ $two=$g.Split($a.x,2,1); $g.Mul($two[0],$g.Sigmoid($two[1])) }; W=[Block]::Of((1,4,6,10),{ param($n,$c,$h,$w) $x.V[$x.At($n,$c,$h,$w)]*(Get-Sigmoid $x.V[$x.At($n,($c+4),$h,$w)]) }) }
    'SPLIT with GELU'   = @{ G={ $two=$g.Call('SPLIT',[DmlTensorRef[]]@($a.x),$halfSizes,@{ Axis=1 }); $g.Mul($two[0],$g.Gelu($two[1])) }; W=[Block]::Of((1,4,6,10),{ param($n,$c,$h,$w) [double]$v=$x.V[$x.At($n,($c+4),$h,$w)]; $x.V[$x.At($n,$c,$h,$w)]*$v*(1+(Get-Erf ($v/[Math]::Sqrt(2))))/2 }) }
    'GELU gate by Split' = @{ G={ $two=$g.Split($a.x,2,1); $g.Mul($two[0],$g.Gelu($two[1])) }; W=[Block]::Of((1,4,6,10),{ param($n,$c,$h,$w) [double]$v=$x.V[$x.At($n,($c+4),$h,$w)]; $x.V[$x.At($n,$c,$h,$w)]*$v*(1+(Get-Erf ($v/[Math]::Sqrt(2))))/2 }) }
    'Join'              = @{ G={ $g.Join([DmlTensorRef[]]@($a.x,$a.y),1) }; W=[Block]::Of((1,16,6,10),{ param($n,$c,$h,$w) $c -lt 8 ? $x.V[$x.At($n,$c,$h,$w)] : $y.V[$y.At($n,($c-8),$h,$w)] }) }
    'Pad, zeros'        = @{ G={ $g.Pad($a.x,3,2,1,0) }; W=[Block]::Of((1,8,6,13),{ param($n,$c,$h,$w) $w -ge 2 -and $w -lt 12 ? $x.V[$x.At($n,$c,$h,($w-2))] : 0 }) }
    'Pad, mirrored'     = @{ G={ $g.Pad($a.x,3,3,2,2) }; W=[Block]::Of((1,8,6,15),{ param($n,$c,$h,$w) [int]$at=[Math]::Abs($w-3); if($at -gt 9){ $at=18-$at }; $x.V[$x.At($n,$c,$h,$at)] }) }
    'Upsample2x'        = @{ G={ $g.Upsample2x($a.x) }; W=[Block]::Of((1,8,12,20),{ param($n,$c,$h,$w) $x.V[$x.At($n,$c,[Math]::Floor($h/2),[Math]::Floor($w/2))] }) }
    'Gather'            = @{ G={ $g.Gather($g.Weight('table',(1,1,30,16),$type),$a.pick,2,1) }; W=[Block]::Of((1,1,5,16),{ param($n,$c,$h,$w) $table.V[$table.At(0,0,$pick[$h],$w)] }) }
    'Mean'              = @{ G={ $g.Mean($a.x,3) }; W=[Block]::Of((1,8,6,1),{ param($n,$c,$h,$w) [double]$s=0; for([int]$i=0;$i -lt 10;$i++){ $s+=$x.V[$x.At($n,$c,$h,$i)]/10 }; $s }) }
    'SoftmaxLast'       = @{ G={ $g.SoftmaxLast($a.rows) }; W=(Get-Softmax $rows) }
    'LayerNorm'         = @{ G={ $g.LayerNorm($a.x,'line','lineShift',1e-5) }; W=$(($s=Get-Norm $x 10) ? [Block]::Of($x.Size,{ param($n,$c,$h,$w) $s.V[$s.At($n,$c,$h,$w)]*$line.V[$w]+$lineShift.V[$w] }) : $null) }
    'GroupNorm'         = @{ G={ $g.GroupNorm($a.x,2,'gain','shift',1e-5) }; W=$(($t=Get-Norm $x 240) ? [Block]::Of($x.Size,{ param($n,$c,$h,$w) $t.V[$t.At($n,$c,$h,$w)]*$gain.V[$c]+$shift.V[$c] }) : $null) }
    'Conv2d 3x3'        = @{ G={ $g.Conv2d($a.x,'tap3','bias5',8,5,3,1,1,1) }; W=(Get-Convolution $x $tap3 $bias5 (1,1) (1,1) (1,1,1,1) $false (1,5,6,10)) }
    'Conv2d, stride 2'  = @{ G={ $g.Conv2d($a.x,'tap3','',8,5,3,2,0,1) }; W=(Get-Convolution $x $tap3 $null (2,2) (1,1) (0,0,1,1) $false (1,5,3,5)) }
    'Convolve, uneven'  = @{ G={ $g.Convolve($a.x,'tapUneven','bias5',5,(1,4),(1,2),(1,2),(0,3,0,2),$false) }; W=(Get-Convolution $x $tapUneven $bias5 (1,2) (1,2) (0,3,0,2) $false (1,5,6,5)) }
    'Convolve, back'    = @{ G={ $g.Convolve($a.x,'tapBack','bias5',5,(4,2),(4,2),(1,1),(1,0,2,0),$true) }; W=(Get-Convolution $x $tapBack $bias5 (4,2) (1,1) (1,0,2,0) $true (1,5,21,20)) }
    'Gemm, two live'    = @{ G={ $g.Gemm($a.rows,$a.keys,$null,$false,$true,0.25,0) }; W=(Get-Product $rows $keys $true 0.25) }
    'Linear'            = @{ G={ $g.Linear($a.flat,'dense','denseShift',32,20) }; W=$(($p=Get-Product $flat $dense $true 1) ? [Block]::Of($p.Size,{ param($n,$c,$h,$w) $p.V[$p.At($n,$c,$h,$w)]+$denseShift.V[$w] }) : $null) }
    'softmax, then sum' = @{ G={ $g.Gemm($g.SoftmaxLast($g.Gemm($a.rows,$a.keys,$null,$false,$true,0.25,0)),$a.keys,$null,$false,$false,1,0) }; W=(Get-Product (Get-Softmax (Get-Product $rows $keys $true 0.25)) $keys $false 1) }
}
$live=[ordered]@{ x=$x; y=$y; rows=$rows; keys=$keys; flat=$flat }; $kept=@{ gain=$gain; shift=$shift; line=$line; lineShift=$lineShift; dense=$dense; denseShift=$denseShift; table=$table; tap3=$tap3; bias5=$bias5; tapUneven=$tapUneven; tapBack=$tapBack }
[byte[]]$picks=[byte[]]::new(20); [Buffer]::BlockCopy([uint[]]$pick,0,$picks,0,20)
foreach($type in 1,2){ foreach($flags in $Vulkan ? 0 : $type -eq 1 ? (0,2) : (1,3)){
    $weights=[Collections.Generic.Dictionary[string,byte[]]]::new(); foreach($one in $kept.GetEnumerator()){ $weights[$one.Key]=$one.Value.Bytes($type) }
    $feed=[Collections.Generic.Dictionary[string,byte[]]]::new(); foreach($one in $live.GetEnumerator()){ $feed[$one.Key]=$one.Value.Bytes($type) }; $feed['pick']=$picks
    function New-Graph { $g=[DmlGraph]::new($ctx,$map); $g.ExecutionFlags=$flags; $g }
    # Only the inputs that a rule names, because DirectML takes none that nothing reads.
    function New-Inputs([DmlGraph]$Graph,[string]$Rule){ $made=@{}; foreach($one in @($live.GetEnumerator() | ForEach-Object Key)+'pick'){ if($Rule.Contains("`$a.$one")){ $made[$one]=$one -eq 'pick' ? $Graph.Input($one,(1,1,1,5),3) : $Graph.Input($one,[uint[]]$live[$one].Size,$type) } }; return $made }
    [double]$most=$type -eq 1 ? 0.00002 : 0.004; $refused=[Collections.Generic.List[string]]::new(); $far=[Collections.Generic.List[string]]::new(); [double]$worst=0; $worstName=''
    function Get-Off([byte[]]$Got,[Block]$Want){ [double]$signal=0;[double]$noise=0; for([int]$i=0;$i -lt $Want.V.Length;$i++){ [double]$have=$type -eq 1 ? [BitConverter]::ToSingle($Got,4*$i) : [double][BitConverter]::ToHalf($Got,2*$i); $signal+=$Want.V[$i]*$Want.V[$i]; $noise+=($have-$Want.V[$i])*($have-$Want.V[$i]) }; return [Math]::Sqrt($noise/$signal) }
    foreach($name in $cases.Keys){
        $g=New-Graph; $a=New-Inputs $g "$($cases[$name].G)"
        try{ $out=& $cases[$name].G; $g.Outputs.Add($out); $run=New-Run $g $weights; $run.Run($feed); $got=$run.ReadOutput(0); $run.Dispose() }catch{ $refused.Add("$name ($($_.Exception.Message))"); continue }
        $want=$cases[$name].W; if("$($out.Spec.Sizes)" -ne "$($want.Size)"){ $far.Add("$name has sizes $($out.Spec.Sizes), not $($want.Size)"); continue }
        [double]$off=Get-Off $got $want; if(!($off -le $most)){ $far.Add("$name off by $($off.ToString('P3'))") }elseif($off -gt $worst){ $worst=$off; $worstName=$name }
    }
    $how="$($type -eq 1 ? 32 : 16)-bit$($Vulkan ? '' : ", driver's kernels $($flags -band 2 ? 'off' : 'allowed')")"; foreach($one in @($refused)+@($far)){ "     $one" }
    Test-That ($refused.Count+$far.Count -eq 0) "$how`: $($cases.Count-$refused.Count-$far.Count) of $($cases.Count) alone, worst $worstName at $($worst.ToString('P4'))"
    # All in one graph, which gives DirectML the most to plan and to reuse.
    $g=New-Graph; $a=New-Inputs $g "$($cases.Values.G)"
    foreach($name in $cases.Keys){ $g.Outputs.Add((& $cases[$name].G)) }; $run=New-Run $g $weights; $run.Run($feed); $far=[Collections.Generic.List[string]]::new(); [int]$k=0
    foreach($name in $cases.Keys){ [double]$off=Get-Off $run.ReadOutput($k++) $cases[$name].W; if(!($off -le $most)){ $far.Add("$name off by $($off.ToString('P3'))") } }; $run.Dispose()
    foreach($one in $far){ "     $one" }; Test-That ($far.Count -eq 0) "$how`: $($cases.Count-$far.Count) of $($cases.Count) in one graph of $($g.Nodes.Count) operators"
} }
if($Vulkan){ $chip.Dispose(); $paper.Arena.Dispose(); if($script:wrong){ throw "$($script:wrong) checks failed." }; exit 0 }
# The fault itself, which CheckGates keeps out. This only says what this DirectML does.
$type=1; $flags=0; $g=New-Graph; $g.AllowGates=$true; $two=$g.Call('SPLIT',[DmlTensorRef[]]@($g.Input('x',(1,8,6,10),1)),$halfSizes,@{ Axis=1 }); $g.Outputs.Add($g.Mul($two[0],$g.Sigmoid($two[1])))
$feed=[Collections.Generic.Dictionary[string,byte[]]]::new(); $feed['x']=$x.Bytes(1); $run=$g.Compile($weights); $run.Run($feed); $got=$run.ReadOutput(0); $run.Dispose()
$mixed=[Block]::Of((1,4,6,10),{ param($n,$c,$h,$w) [double]$v=$x.V[$x.At($n,($c+4),$h,$w)]; $v*(Get-Sigmoid $v) })
"NOTE One SPLIT, then a times sigmoid(b): this DirectML gives $((Get-Off $got $cases['Gate by Split'].W) -lt 0.00002 ? 'the right answer' : (Get-Off $got $mixed) -lt 0.00002 ? 'b times sigmoid(b)' : 'something else')"
$ctx.Dispose()
if($script:wrong){ throw "$($script:wrong) checks failed." }
