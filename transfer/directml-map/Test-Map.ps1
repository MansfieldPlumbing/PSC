#requires -Version 7.4
# Checks that the tables join, that the two kept graphs are taken whole on every target, that a call is read back from memory as it was written,
# and that ../hexagon-kernels' kernels do the jobs kernels.csv gives them with other tables.
#   pwsh -NoProfile -File transfer/directml-map/Test-Map.ps1
# Ends with 2, not 0, without qemu-hexagon (8.2 or later): then the last part is NOT checked. That part also runs hexagon-kernels' own test.
param([string]$Psc=(Join-Path $PSScriptRoot '../../PSC.ps1'),[switch]$TablesOnly)
$ErrorActionPreference='Stop'; Set-StrictMode -Version Latest
. (Join-Path $PSScriptRoot 'Map.ps1')
$script:wrong=0
function Test-That([bool]$Holds,[string]$What){ if(!$Holds){ $script:wrong++ }; "$($Holds ? 'PASS' : 'FAIL') $What" }
$map=[DmlMap]::Open($PSScriptRoot)

# --- The tables join.
$names=[Collections.Generic.HashSet[string]]::new(); [bool]$once=$true; foreach($one in $map.Lowerings){ $once=$names.Add($one.Lowering) -and $once }
Test-That $once "$($map.Lowerings.Length) lowerings, each named once"
Test-That (@($map.Steps.Keys | Where-Object { !$names.Contains($_) }).Count -eq 0) "$(($map.Steps.Values | Measure-Object -Property Count -Sum).Sum) steps, each part of a lowering"
$taken=[Collections.Generic.HashSet[string]]::new([string[]]$map.Lowerings.Takes)
Test-That (@($map.Lowerings | Where-Object { $_.Op -lt 0 -and !$map.Patterns.ContainsKey($_.Takes) }).Count -eq 0 -and @($map.Patterns.Keys | Where-Object { !$taken.Contains($_) }).Count -eq 0) "$($map.Patterns.Count) groups of calls, each taken by a lowering"
Test-That (@($map.Patterns.Values | ForEach-Object { $_ } | Where-Object { !$map.Operators.ContainsKey($_.Op) }).Count -eq 0) 'every call of a group is a DirectML operator'
$lacks=[Collections.Generic.List[string]]::new(); $used=[Collections.Generic.HashSet[string]]::new()
foreach($way in $map.Lowerings){ if($map.Steps.ContainsKey($way.Lowering)){ foreach($step in $map.Steps[$way.Lowering]){ $null=$used.Add($step.Kernel); foreach($chip in $map.Targets){ if($chip.Family -eq $way.Family -and !$map.Kernel($step.Kernel,$chip)){ $lacks.Add("$($step.Kernel) on $($chip.Target)") } } } } }
Test-That ($lacks.Count -eq 0) "every step has a kernel on each of the $($map.Targets.Length) targets $($lacks -join ', ')"
Test-That (@($map.Kernels | Where-Object { !$used.Contains($_.Kernel) }).Count -eq 0) "$($map.Kernels.Length) kernels, each used by a step"
Test-That (@($map.Kernels | Where-Object { $_.Status -in 'Working','OnRecord','BeingBuilt' -and !$_.Checked }).Count -eq 0) 'every kernel that exists says what that rests on'

# --- Every call of the kept graphs is taken once, by something, on every target.
foreach($model in 'StableDiffusion','Demucs'){
    $calls=$map.Graph($model)
    foreach($chip in $map.Targets){
        $plan=$map.Plan($calls,$chip.Target); $seen=[Collections.Generic.HashSet[string]]::new(); [int]$many=0
        foreach($step in $plan){ foreach($one in $step.Calls){ $many++; $null=$seen.Add("$($one.Graph) $($one.Node)") } }
        $sum=$map.Count($plan)[-1]
        Test-That ($many -eq $calls.Length -and $seen.Count -eq $calls.Length -and $sum.Unknown -eq 0 -and @($plan | Where-Object { $_.Fit.StartsWith('DOES NOT') }).Count -eq 0) ('{0} on {1}: {2:N0} calls, each once, in {3:N0} steps; {4:N0} ready' -f $model,$chip.Target,$many,$plan.Length,($sum.Free+$sum.Working+$sum.OnRecord))
    }
}

# --- What DirectML got wrong is found in the kept graphs, and not where the form was changed as measured.csv says.
Test-That (@($map.Measured | Where-Object { $_.Takes -ne 'graph' -and $_.Op -lt 0 -and !$map.Patterns.ContainsKey($_.Takes) -or !$_.Where -or !$_.DirectML -or !$_.From -or $_.Sure -notin 'measured','unconfirmed' }).Count -eq 0) "$($map.Measured.Length) measured forms, each with where, DirectML, source and how sure it is"
$all=@($map.Trouble($map.Graph('StableDiffusion')))+@($map.Trouble($map.Graph('Demucs'))); $by=$all | Group-Object { $_.What.Form } -AsHashTable -AsString
Test-That ($by['softmax-many-first'].Count -eq 56 -and $by['gate-by-split'].Count -eq 48) "found in the kept graphs: $($by['softmax-many-first'].Count) softmaxes and $($by['gate-by-split'].Count) gates"
$safe=$map.Graph('Demucs') | Where-Object Op -eq 48; foreach($one in $safe){ foreach($size in $one.In[0],$one.Out[0]){ $size[2]=$size[0]; $size[0]=1 }; $one.From[0].Kind='i' }
Test-That ($map.Trouble($safe).Length -eq 0) "none of $($safe.Count) softmaxes is found once its sizes are 1,1,N,W"

# --- A call is read back from memory as DirectML would see it: a product with a scale, whose second input is a weight, and a strided copy with a scale and bias.
class HeldSpec { [uint32]$DataType=1; [uint32[]]$Sizes; [uint32[]]$Strides; HeldSpec([uint32[]]$Sizes,[uint32[]]$Strides){ $this.Sizes=$Sizes; $this.Strides=$Strides } }
class HeldInput { [HeldSpec]$Spec; [int]$GraphInputIndex=-1; [int]$ProducerNodeIndex=-1; [int]$ProducerOutputIndex=0 }
class HeldNode { [int]$Index; [uint32]$OpType; [IntPtr]$OpDescPtr; [HeldInput[]]$Inputs; [HeldSpec[]]$Outputs }
class HeldFeed { [string]$Name; [bool]$OwnedByDml; HeldFeed([string]$Name,[bool]$Owned){ $this.Name=$Name; $this.OwnedByDml=$Owned } }
class HeldGraph { [HeldNode[]]$Nodes; [HeldFeed[]]$Inputs; [HeldInput[]]$Outputs }
$memory=[Runtime.InteropServices.Marshal]::AllocHGlobal(256); [Runtime.InteropServices.Marshal]::Copy([byte[]]::new(256),0,$memory,256)
try{
    $words=[ordered]@{0=1;8=1;24=1;36=1;40=[BitConverter]::SingleToInt32Bits(0.125);96=1;104=1;128=[BitConverter]::SingleToInt32Bits(2);132=[BitConverter]::SingleToInt32Bits(-0.5)}
    foreach($one in $words.GetEnumerator()){ [Runtime.InteropServices.Marshal]::WriteInt32($memory,[int]$one.Key,[int]$one.Value) }; [Runtime.InteropServices.Marshal]::WriteIntPtr($memory,112,[IntPtr]::Add($memory,128))
    $graph=[HeldGraph]::new(); $graph.Inputs=[HeldFeed]::new('x',$false),[HeldFeed]::new('w',$true)
    $x=[HeldInput]::new(); $x.GraphInputIndex=0; $x.Spec=[HeldSpec]::new((1,1,77,64),$null); $w=[HeldInput]::new(); $w.GraphInputIndex=1; $w.Spec=[HeldSpec]::new((1,1,32,64),$null)
    $first=[HeldNode]::new(); $first.OpType=54; $first.OpDescPtr=$memory; $first.Inputs=$x,$w; $first.Outputs=[HeldSpec]::new((1,1,77,32),$null)
    $y=[HeldInput]::new(); $y.ProducerNodeIndex=0; $y.Spec=[HeldSpec]::new((1,4,77,8),(2464,8,32,1)); $second=[HeldNode]::new(); $second.Index=1; $second.OpType=1; $second.OpDescPtr=[IntPtr]::Add($memory,96); $second.Inputs=@($y); $second.Outputs=[HeldSpec]::new((1,4,77,8),$null)
    $end=[HeldInput]::new(); $end.ProducerNodeIndex=1; $graph.Nodes=$first,$second; $graph.Outputs=@($end)
    $read=$map.Read($graph,'made up'); $one,$two=$read
    Test-That ($one.Name -eq 'GEMM' -and "$($one.From)" -eq 'i0 w1' -and "$($one.Role)" -eq 'ATensor BTensor' -and $one.Settings['TransA'] -eq '0' -and $one.Settings['TransB'] -eq '1' -and $one.Settings['Alpha'] -eq '0.125') "read from memory: $($one.Name) of $($one.From) with Alpha $($one.Settings['Alpha'])"
    Test-That ($two.Name -eq 'ELEMENT_WISE_IDENTITY' -and "$($two.From)" -eq 'n0.0' -and $two.Settings['ScaleBias'] -eq '2,-0.5' -and "$($two.Ends)" -eq '0' -and "$($two.Strides[0])" -eq '2464 8 32 1') "read from memory: $($two.Name) of $($two.From) with ScaleBias $($two.Settings['ScaleBias'])"
    $plan=$map.Plan($read,'hexagon-v73-8mb'); Test-That ($plan[0].Lowering -eq 'linear-no-bias' -and $plan[1].Status -eq 'Unknown') "planned: $($plan[0].Lowering), and a scale that nothing takes is $($plan[1].Status), not Free"
}finally{ [Runtime.InteropServices.Marshal]::FreeHGlobal($memory) }
if($script:wrong){ throw "$($script:wrong) checks of the tables failed." }
if($TablesOnly){ Write-Warning 'The kernels were NOT checked.'; exit 2 }

# --- The kernels, in QEMU. Test-Kernels.ps1 brings Invoke-Kernel, the tile order and VectorKernels; without QEMU it ends the run with 2.
Set-StrictMode -Off
. (Join-Path $PSScriptRoot '../hexagon-kernels/Test-Kernels.ps1') -Psc $Psc
. (Join-Path $PSScriptRoot 'Tables.ps1')
function Write-Worst([string]$Name,[double]$Worst,[double]$Most,$Run,[double]$Vectors){ if($Worst -gt $Most){ $script:wrong++ }; '{0} {1,-34} worst {2:0.00000} (at most {3}), {4:0.0} packets a vector' -f ($Worst -gt $Most ? 'FAIL' : 'PASS'),$Name,$Worst,$Most,($Run.Packets/$Vectors) }
# SiLU and QuickGELU: all 65,536 inputs.
$in=[byte[]]::new(131072); $u=[uint16[]]::new(65536)
foreach($case in @(1.0,12.0,'SiLU, with Gelu'),@(1.702,6.0,'QuickGELU, with Gelu')){
    [double]$gain=$case[0]; [double]$unit=8192/$case[1]; for([int]$n=0;$n -lt 65536;$n++){ $u[$n]=$n }; [Buffer]::BlockCopy($u,0,$in,0,131072)
    $record=[byte[]]::new(384); [BitConverter]::GetBytes(64).CopyTo($record,0); [KernelTables]::Swish($gain,$case[1]).CopyTo($record,128)
    $run=Invoke-Kernel ([VectorKernels]::Gelu('swish')) @($in,[byte[]]::new(131072),$record); [Buffer]::BlockCopy($run.Data[1],0,$u,0,131072); [double]$worst=0
    for([int]$n=0;$n -lt 65536;$n++){ [double]$v=($n-32768)/$unit; [double]$exact=[Math]::Min($v/(1+[Math]::Exp(-$gain*$v)),32767/(2*$unit)); $worst=[Math]::Max($worst,[Math]::Abs(($u[$n]-32768)/(2*$unit)-$exact)) }
    Write-Worst $case[2] $worst 0.002 $run 1024
}
# A plain gate, a product of two live tensors and tanh, with NormGlu: gains of 1, no offsets, nothing to add to.
$wide=[double[,]]::new(64,128); for([int]$r=0;$r -lt 64;$r++){ for([int]$c=0;$c -lt 128;$c++){ $wide[$r,$c]=$random.Next(-32768,32768) } }; $in=ConvertTo-Tiles $wide; $blank=ConvertTo-Tiles ([double[,]]::new(64,64))
foreach($case in 'gate','product','tanh'){
    $record=[byte[]]::new(384+512*2); (New-Bytes 20 @(@(0,2),@(4,14),@(8,14),@(12,15),@(16,16384))).CopyTo($record,0)
    $table=if($case -eq 'gate'){ [VectorKernels]::SigmoidTable() }elseif($case -eq 'product'){ [KernelTables]::Line() }else{ [KernelTables]::Tanh() }; $table.CopyTo($record,128)
    for([int]$c=0;$c -lt 64;$c++){ [int]$at=384+512*($c -shr 5)+4*($c -band 31); foreach($half in 0,2){ if($case -ne 'tanh'){ [BitConverter]::GetBytes([int16]16384).CopyTo($record,$at+$half) }; [BitConverter]::GetBytes([int16]16384).CopyTo($record,$at+256+$half) }
        [BitConverter]::GetBytes([int]($case -eq 'tanh' ? (32767 -shl 14)+8192 : 8192)).CopyTo($record,$at+128); [BitConverter]::GetBytes([int]8192).CopyTo($record,$at+384) }
    $run=Invoke-Kernel ([VectorKernels]::NormGlu('glu',2)) @($in,$blank,$record); $y=ConvertFrom-Tiles $run.Data[1] 64 64; [double]$worst=0
    for([int]$r=0;$r -lt 64;$r++){ for([int]$c=0;$c -lt 64;$c++){ [double]$a=$wide[$r,$c]; [double]$b=$wide[$r,(64+$c)]; [double]$exact=if($case -eq 'gate'){ $a/(1+[Math]::Exp(-$b/4096)) }elseif($case -eq 'product'){ $a*$b/32768 }else{ 32767*[Math]::Tanh($b/8192) }; $worst=[Math]::Max($worst,[Math]::Abs($y[$r,$c]-$exact)/32768) } }
    Write-Worst "$case, with NormGlu" $worst ($case -eq 'product' ? 0.00005 : 0.002) $run 64
}
if($script:wrong){ throw "$($script:wrong) kernels are not exact enough." }
