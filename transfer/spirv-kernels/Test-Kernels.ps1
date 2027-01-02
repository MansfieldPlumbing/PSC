#requires -Version 7.4
# Checks the SPIR-V kernels on this machine's Vulkan, with the calls that Stable Diffusion 1.5 and Demucs really make, at their real sizes.
#   pwsh -NoProfile -File transfer/spirv-kernels/Test-Kernels.ps1 [-Chip 1] [-All] [-Repeat 3]
# Answers are worked out here in double precision, at 16 places of each output, the corners among them. Calls of more than 1.5 billion products are
# left out and counted, because a processor takes minutes for them; -All runs them too. -Repeat runs each call again and wants the same bits back.
# ../directml-graph/Test-DirectML.ps1 -Vulkan is the other half: small calls, every number compared, and all of them joined in one graph.
# Ends with 2, not 0, where there is no Vulkan: then only the plans are checked. spirv-val checks the shaders where it is installed.
param([int]$Chip=-1,[switch]$All,[int]$Repeat=1,[string]$Only)
$ErrorActionPreference='Stop'; Set-StrictMode -Version Latest
. (Join-Path $PSScriptRoot '../directml-graph/DirectML.ps1'); . (Join-Path $PSScriptRoot 'Kernels.ps1'); . (Join-Path $PSScriptRoot 'Vulkan.ps1')
$script:wrong=0
function Test-That([bool]$Holds,[string]$What){ if(!$Holds){ $script:wrong++ }; "$($Holds ? 'PASS' : 'FAIL') $What" }
$map=[DmlMap]::Open((Join-Path $PSScriptRoot '../directml-map'))

# Inputs are one block of random numbers over and over, each input from another start. So a test can say what stands anywhere without keeping it.
class Feed {
    static [int]$Many=1048573; static [double[]]$Signed; static [double[]]$Above; static [Collections.Generic.Dictionary[string,byte[]]]$Blocks=[Collections.Generic.Dictionary[string,byte[]]]::new()
    static [void] Fill(){
        $dice=[Random]::new(5); [Feed]::Signed=[double[]]::new([Feed]::Many); [Feed]::Above=[double[]]::new([Feed]::Many); $wide=@{ f=[float[]]::new([Feed]::Many); a=[float[]]::new([Feed]::Many) }; $half=@{ f=[uint16[]]::new([Feed]::Many); a=[uint16[]]::new([Feed]::Many) }
        for([int]$i=0;$i -lt [Feed]::Many;$i++){ $v=[Half](0.125+1.875*$dice.NextDouble()); $wide.a[$i]=[float]$v; $half.a[$i]=[BitConverter]::HalfToUInt16Bits($v); [Feed]::Above[$i]=[double]$v; if($i -band 1 -xor ($i -shr 3 -band 1)){ $v=-$v }; $wide.f[$i]=[float]$v; $half.f[$i]=[BitConverter]::HalfToUInt16Bits($v); [Feed]::Signed[$i]=[double]$v }
        foreach($k in 'f','a'){ foreach($type in 1,2){ $from=$type -eq 1 ? $wide[$k] : $half[$k]; $bytes=[byte[]]::new([Buffer]::ByteLength($from)); [Buffer]::BlockCopy($from,0,$bytes,0,$bytes.Length); [Feed]::Blocks["$k $type"]=$bytes } }
    }
    static [long] Start([int]$Input){ return 104729L*$Input }
    static [byte[]] Bytes([bool]$Positive,[int]$Type,[int]$Input,[long]$Count){
        $block=[Feed]::Blocks["$($Positive ? 'a' : 'f') $Type"]; [int]$each=$Type -eq 1 ? 4 : 2; $all=[byte[]]::new($each*$Count); [long]$to=0; [long]$from=$each*[Feed]::Start($Input)
        while($to -lt $all.Length){ [long]$part=[Math]::Min($block.Length-$from,$all.Length-$to); [Array]::Copy($block,$from,$all,$to,$part); $to+=$part; $from=0 }; return $all
    }
}
[Feed]::Fill()

# What stands at a place of an output, by the definition of the operator and nothing shared with the kernels.
class Answer {
    [object]$Call; [bool]$Positive; [double[]]$Pool; [long[][]]$Steps; [long[][]]$Sizes; [Collections.Generic.Dictionary[string,double[]]]$Rows=[Collections.Generic.Dictionary[string,double[]]]::new(); [int[]]$Picks
    Answer([object]$Call){      # a DmlCall, which this file cannot name before Map.ps1 is loaded
        $this.Call=$Call; $this.Positive=$Call.Op -eq 29; $this.Pool=$this.Positive ? [Feed]::Above : [Feed]::Signed; $this.Steps=[long[][]]::new($Call.In.Length); $this.Sizes=$Call.In
        for([int]$k=0;$k -lt $Call.In.Length;$k++){ $have=$k -lt $Call.Strides.Length ? $Call.Strides[$k] : $null; if($null -eq $have){ $have=[long[]]::new($Call.In[$k].Length); [long]$run=1; for([int]$a=$have.Length-1;$a -ge 0;$a--){ $have[$a]=$run; $run*=$Call.In[$k][$a] } }; $this.Steps[$k]=$have }
    }
    [double] In([int]$k,[long]$At){ return $this.Pool[($At+[Feed]::Start($k)) % [Feed]::Many] }
    [double] In([int]$k,[long]$n,[long]$c,[long]$h,[long]$w){ $s=$this.Steps[$k]; return $this.Pool[($n*$s[0]+$c*$s[1]+$h*$s[2]+$w*$s[3]+[Feed]::Start($k)) % [Feed]::Many] }
    [double] Setting([string]$Name){ return [double]::Parse($this.Call.Settings[$Name],[cultureinfo]::InvariantCulture) }
    [long[]] List([string]$Name){ return [long[]]$this.Call.Settings[$Name].Split(',') }
    static [double] Erf([double]$x){ if([Math]::Abs($x) -gt 4){ return [Math]::Sign($x) }; [double]$sum=$x;[double]$term=$x; for([int]$n=1;$n -lt 80;$n++){ $term*=-$x*$x/$n; $sum+=$term/(2*$n+1) }; return 2/[Math]::Sqrt([Math]::PI)*$sum }
    [double] At([int]$Output,[long[]]$p){
        [long]$n=$p[0];[long]$c=$p[1];[long]$h=$p[2];[long]$w=$p[3]; $op=$this.Call.Op; $s=$this.Call.Settings; [double]$x=0; [double]$sum=0
        if($op -in 4,10,24,30){ $a=$this.In(0,$n,$c,$h,$w); $b=$this.In(1,$n,$c,$h,$w); if($op -eq 4){ return $a+$b }; if($op -eq 30){ return $a-$b }; if($op -eq 24){ return $a*$b }; return $a/$b }
        if($op -in 1,29,40,44,47,51,81){
            $x=$this.In(0,$n,$c,$h,$w); if($s.ContainsKey('ScaleBias')){ $both=$s['ScaleBias'].Split(','); $x=$x*[double]::Parse($both[0],[cultureinfo]::InvariantCulture)+[double]::Parse($both[1],[cultureinfo]::InvariantCulture) }
            if($op -eq 29){ return [Math]::Sqrt($x) }; if($op -eq 40){ return $this.Setting('Alpha')*$x+$this.Setting('Beta') }; if($op -eq 44){ return [Math]::Max($x,0) }; if($op -eq 47){ return 1/(1+[Math]::Exp(-$x)) }; if($op -eq 51){ return [Math]::Tanh($x) }; if($op -eq 81){ return [Answer]::Erf($x) }; return $x
        }
        if($op -eq 60){ $from=$this.List('Offsets'); $by=$this.List('Strides'); return $this.In(0,$from[0]+$n*$by[0],$from[1]+$c*$by[1],$from[2]+$h*$by[2],$from[3]+$w*$by[3]) }
        if($op -eq 62){ $q=[long[]]$p.Clone(); [int]$axis=$s['Axis']; for([int]$k=0;$k -lt $Output;$k++){ $q[$axis]+=$this.Call.Out[$k][$axis] }; return $this.In(0,$q[0],$q[1],$q[2],$q[3]) }
        if($op -eq 63){ $q=[long[]]$p.Clone(); [int]$axis=$s['Axis']; [int]$k=0; while($q[$axis] -ge $this.Sizes[$k][$axis]){ $q[$axis]-=$this.Sizes[$k++][$axis] }; return $this.In($k,$q[0],$q[1],$q[2],$q[3]) }
        if($op -eq 64){
            $from=$this.List('StartPadding'); [int]$mode=$s['PaddingMode']; $q=[long[]]::new(4)
            for([int]$a=0;$a -lt 4;$a++){ [long]$i=$p[$a]-$from[$a]; [long]$size=$this.Sizes[0][$a]; if($i -lt 0 -or $i -ge $size){ if($mode -eq 0){ return $this.Setting('PaddingValue') }; if($mode -eq 1){ $i=[Math]::Clamp($i,0,$size-1) }elseif($mode -eq 2){ $i=$i -lt 0 ? -$i : 2*($size-1)-$i }else{ $i=$i -lt 0 ? -1-$i : 2*$size-1-$i } }; $q[$a]=$i }; return $this.In(0,$q[0],$q[1],$q[2],$q[3])
        }
        if($op -eq 66){ $by=$this.List('ScaleSize'); return $this.In(0,$n,$c,[Math]::Floor($h/$by[0]),[Math]::Floor($w/$by[1])) }
        if($op -eq 67){ $q=[long[]]$p.Clone(); [int]$axis=$s['Axis']; [long]$pick=$this.Picks[$p[$axis]]; $q[$axis]=$pick -lt 0 ? $pick+$this.Sizes[0][$axis] : $pick; return $this.In(0,$q[0],$q[1],$q[2],$q[3]) }
        if($op -eq 54){
            [bool]$ta=$s['TransA'] -eq '1'; [bool]$tb=$s['TransB'] -eq '1'; [long]$inner=$this.Sizes[0][$ta ? 2 : 3]; $sa=$this.Steps[0]; $sb=$this.Steps[1]; [long]$a=$n*$sa[0]+$c*$sa[1]+$h*$sa[$ta ? 3 : 2]+[Feed]::Start(0); [long]$b=$n*$sb[0]+$c*$sb[1]+$w*$sb[$tb ? 2 : 3]+[Feed]::Start(1); [long]$ia=$sa[$ta ? 2 : 3]; [long]$ib=$sb[$tb ? 3 : 2]; $v=$this.Pool; [int]$size=[Feed]::Many
            for([long]$k=0;$k -lt $inner;$k++){ $sum+=$v[$a % $size]*$v[$b % $size]; $a+=$ia; $b+=$ib }; $sum*=$this.Setting('Alpha'); if($this.Sizes.Length -gt 2){ $sum+=$this.Setting('Beta')*$this.In(2,$n,$c,$h,$w) }; return $sum
        }
        if($op -eq 53){
            $sizeX=$this.Sizes[0]; $sizeW=$this.Sizes[1]; $by=$this.List('Strides'); $far=$this.List('Dilations'); $pad=$this.List('StartPadding'); [long]$groups=$s['GroupCount']; [long]$gi=$sizeX[1]/$groups; [long]$go=$this.Call.Out[0][1]/$groups; [long]$g=[Math]::Floor($c/$go); [bool]$back=$s['Direction'] -eq '1'; $v=$this.Pool; [int]$size=[Feed]::Many; [long]$plane=$sizeX[2]*$sizeX[3]; [long]$taps=$sizeW[2]*$sizeW[3]
            for([long]$u=0;$u -lt $sizeW[2];$u++){ for([long]$t=0;$t -lt $sizeW[3];$t++){
                [long]$i=0;[long]$j=0
                if($back){ $i=$h+$pad[0]-$u*$far[0]; $j=$w+$pad[1]-$t*$far[1]; if($i -lt 0 -or $j -lt 0 -or $i % $by[0] -or $j % $by[1]){ continue }; $i/=$by[0]; $j/=$by[1] }else{ $i=$h*$by[0]+$u*$far[0]-$pad[0]; $j=$w*$by[1]+$t*$far[1]-$pad[1]; if($i -lt 0 -or $j -lt 0){ continue } }
                if($i -ge $sizeX[2] -or $j -ge $sizeX[3]){ continue }
                [long]$a=($n*$sizeX[1]+$g*$gi)*$plane+$i*$sizeX[3]+$j+[Feed]::Start(0); [long]$b=($back ? $g*$gi*$go+$c%$go : $c*$gi)*$taps+$u*$sizeW[3]+$t+[Feed]::Start(1); [long]$ib=$back ? $go*$taps : $taps
                for([long]$k=0;$k -lt $gi;$k++){ $sum+=$v[$a % $size]*$v[$b % $size]; $a+=$plane; $b+=$ib }
            } }
            if($this.Sizes.Length -gt 2){ $sum+=$this.In(2,$c) }; return $sum
        }
        if($op -eq 48){ $from=$this.Steps[0]; [long]$row=$n*$from[0]+$c*$from[1]+$h*$from[2]; $top=$this.Whole($row,$this.Sizes[0][3],3); return [Math]::Exp($this.In(0,$row+$w))/$top[0] }
        if($op -eq 55){
            $axes=$this.List('Axes'); [long]$many=1; foreach($axis in $axes){ $many*=$this.Sizes[0][$axis] }; $q=[long[]]$p.Clone(); [double]$most=-1e300;[double]$least=1e300;[double]$squares=0; $v=$this.Pool; [int]$size=[Feed]::Many
            if($axes.Length -eq 1){ $from=$this.Steps[0]; [long]$at=$n*$from[0]+$c*$from[1]+$h*$from[2]+$w*$from[3]+[Feed]::Start(0); [long]$by=$from[$axes[0]]; for([long]$i=0;$i -lt $many;$i++){ $x=$v[$at % $size]; $at+=$by; $sum+=$x; $squares+=$x*$x; if($x -gt $most){ $most=$x }; if($x -lt $least){ $least=$x } } }
            else{ for([long]$i=0;$i -lt $many;$i++){ [long]$rest=$i; for([int]$k=$axes.Length-1;$k -ge 0;$k--){ [long]$wide=$this.Sizes[0][$axes[$k]]; $q[$axes[$k]]=$rest % $wide; $rest=[Math]::Floor($rest/$wide) }; $x=$this.In(0,$q[0],$q[1],$q[2],$q[3]); $sum+=$x; $squares+=$x*$x; if($x -gt $most){ $most=$x }; if($x -lt $least){ $least=$x } } }
            switch([int]$s['Function']){ 2 { return $sum/$many } 7 { return $most } 8 { return $least } 10 { return $sum } 11 { return $squares } }
        }
        if($op -eq 115){
            $axes=$this.List('Axes'); [long]$length=1; foreach($axis in $axes){ $length*=$this.Sizes[0][$axis] }; $from=$this.Steps[0]; [long]$at=$n*$from[0]+$c*$from[1]+$h*$from[2]+$w; [long]$row=$at-$at%$length; $about=$this.Whole($row,$length,1); $x=$this.In(0,$at)-$about[0]; if($s['NormalizeVariance'] -ne '0'){ $x/=[Math]::Sqrt($about[1]+$this.Setting('Epsilon')) }
            for([int]$k=1;$k -lt $this.Sizes.Length;$k++){ $z=$this.Sizes[$k]; $y=$this.In($k,($z[0] -eq 1 ? 0 : $n),($z[1] -eq 1 ? 0 : $c),($z[2] -eq 1 ? 0 : $h),($z[3] -eq 1 ? 0 : $w)); $x=$this.Call.Role[$k] -eq 'ScaleTensor' ? $x*$y : $x+$y }; return $x
        }
        throw "no answer for operator $op"
    }
    # Of a whole row, kept for the next place in it: its mean and variance, or the sum of its powers of e.
    [double[]] Whole([long]$Row,[long]$Length,[int]$What){
        $have=$null; if($this.Rows.TryGetValue("$Row",[ref]$have)){ return $have }; [double]$sum=0;[double]$squares=0; $v=$this.Pool; [int]$size=[Feed]::Many; [long]$at=$Row+[Feed]::Start(0)
        if($What -eq 3){ for([long]$i=0;$i -lt $Length;$i++){ $sum+=[Math]::Exp($v[$at++ % $size]) } }else{ for([long]$i=0;$i -lt $Length;$i++){ [double]$x=$v[$at++ % $size]; $sum+=$x; $squares+=$x*$x }; $sum/=$Length; $squares=$squares/$Length-$sum*$sum }
        $have=[double[]]@($sum,$squares); $this.Rows["$Row"]=$have; return $have
    }
}
function Get-Work([DmlCall]$c){ [double]$n=[DmlCall]::Many($c.Out[0]); switch($c.Op){ 53 { $w=$c.In[1]; return ($c.Settings['Direction'] -eq '1' ? [DmlCall]::Many($c.In[0])*$w[1]*$w[2]*$w[3] : $n*$w[1]*$w[2]*$w[3]) } 54 { return $n*($c.Settings['TransA'] -eq '1' ? $c.In[0][2] : $c.In[0][3]) } }; return $n }
# Runs one call and says how far it is off, as a part of the numbers' size; or NaN where a repeat gave other bits.
function Measure-Call([DmlCall]$c){
    $answer=[Answer]::new($c); $in=[byte[][]]::new($c.In.Length); [int]$each=$c.Type -eq 1 ? 4 : 2
    for([int]$k=0;$k -lt $in.Length;$k++){
        if($c.Op -eq 67 -and $k -eq 1){ $dice=[Random]::new(9); [int]$rows=$c.In[0][[int]$c.Settings["Axis"]]; $answer.Picks=[int[]]@(1..[DmlCall]::Many($c.In[1]) | ForEach-Object { $dice.Next(-$rows,$rows) }); $in[$k]=[byte[]]::new(4*$answer.Picks.Length); [Buffer]::BlockCopy($answer.Picks,0,$in[$k],0,$in[$k].Length); continue }
        [long]$last=0; for([int]$a=0;$a -lt $c.In[$k].Length;$a++){ $last+=($c.In[$k][$a]-1)*$answer.Steps[$k][$a] }; $in[$k]=[Feed]::Bytes($answer.Positive,$c.Type,$k,$last+1)
    }
    $plan=[SpirvKernels]::Plan($c); $bytes=[long[]]@($c.Out | ForEach-Object { $each*[DmlCall]::Many($_) }); $got=$device.Once($plan,$in,$bytes); for([int]$k=1;$k -lt $Repeat;$k++){ $again=$device.Once($plan,$in,$bytes); for([int]$o=0;$o -lt $got.Length;$o++){ if(![Linq.Enumerable]::SequenceEqual[byte]($got[$o],$again[$o])){ return [double]::NaN } } }
    [double]$signal=0;[double]$noise=0; $dice=[Random]::new(3)
    for([int]$o=0;$o -lt $c.Out.Length;$o++){ $size=$c.Out[$o]; for([int]$try=0;$try -lt 16;$try++){
        $place=[long[]]::new(4); [long]$at=0; for([int]$a=0;$a -lt 4;$a++){ $place[$a]=$try -eq 0 ? 0 : $try -eq 1 ? $size[$a]-1 : $try -eq 2 -and $a -eq 3 ? $size[$a]-1 : $dice.NextInt64($size[$a]); $at=$at*$size[$a]+$place[$a] }
        [double]$want=$answer.At($o,$place); [double]$have=$c.Type -eq 1 ? [BitConverter]::ToSingle($got[$o],4*$at) : [double][BitConverter]::ToHalf($got[$o],2*$at); $signal+=$want*$want; $noise+=($have-$want)*($have-$want)
    } }
    return $signal ? [Math]::Sqrt($noise/$signal) : [Math]::Sqrt($noise)
}

# --- Every call of the kept graphs gets a plan that any Vulkan 1.1 takes.
$kernels=[Collections.Generic.Dictionary[string,SpirvKernel]]::new([StringComparer]::Ordinal); $different=[Collections.Specialized.OrderedDictionary]::new(); [int]$calls=0; [int]$steps=0; $over=[Collections.Generic.List[string]]::new()
foreach($call in @($map.Graph('StableDiffusion'))+@($map.Graph('Demucs'))){
    $plan=[SpirvKernels]::Plan($call); $calls++; foreach($step in $plan.Steps){ $steps++; $kernels["$($step.Kernel)"]=$step.Kernel; if($step.GroupsX -gt 65535 -or $step.GroupsY -gt 65535 -or $step.Numbers.Length -gt 128 -or $step.Buffers.Length -gt 4){ $over.Add("$($call.Name) $($call.Node): $step") } }
    $key="$($call.Op) $($call.Type) $(@($call.In | ForEach-Object { $_ -join 'x' }) -join ' ') $(@($call.Strides | ForEach-Object { $_ -join 'x' }) -join ' ') $(@($call.Out | ForEach-Object { $_ -join 'x' }) -join ' ') $(@($call.Settings.GetEnumerator() | ForEach-Object { "$($_.Key)=$($_.Value)" }) -join ';')"; if(!$different.Contains($key)){ $different.Add($key,$call) }
}
Test-That ($over.Count -eq 0) "$($calls.ToString('N0')) calls become $($steps.ToString('N0')) steps of $($kernels.Count) shaders, within 128 bytes of numbers, 4 buffers and 65,535 groups $($over -join '; ')"

# --- Forms that the two models don't use.
$paper=[D3D12Context][Runtime.CompilerServices.RuntimeHelpers]::GetUninitializedObject([D3D12Context]); $paper.Arena=[NativeArena]::new()
function New-Call([string]$Name,[uint32[][]]$In,[uint32[][]]$Out,[hashtable]$Settings,[uint32]$Type=1,[int[]]$Skip=@()){
    $g=[DmlGraph]::new($paper,$map); $list=[Collections.Generic.List[DmlTensorRef]]::new(); [int]$k=0; foreach($size in $In){ if($Skip -contains $list.Count){ $list.Add($null) }; $list.Add($g.Input("in$k",$size,($Name -eq 'GATHER' -and $k -eq 1 ? 6 : $Type))); $k++ }
    $null=$g.Call($Name,$list.ToArray(),$Out,$Settings,$Type); return $map.Read($g,'other')[0]
}
$conv={ param($Stride,$Dilation,$Pads,$Groups,$Back) @{ Mode=1; Direction=$Back; Strides=$Stride; Dilations=$Dilation; StartPadding=$Pads[0..1]; EndPadding=$Pads[2..3]; OutputPadding=0,0; GroupCount=$Groups } }
$others=[ordered]@{
    'CONVOLUTION, 3 groups, 2 images'=New-Call 'CONVOLUTION' ((2,6,9,11),(9,2,3,3),(1,9,1,1)) (,(2,9,9,11)) (& $conv (1,1) (1,1) (1,1,1,1) 3 0)
    'CONVOLUTION, a filter for each channel'=New-Call 'CONVOLUTION' ((1,7,9,11),(7,1,3,5)) (,(1,7,4,7)) (& $conv (2,1) (1,1) (0,0,0,0) 7 0)
    'CONVOLUTION, 2 images, 5 channels, taps apart'=New-Call 'CONVOLUTION' ((2,3,12,13),(5,3,3,2),(1,5,1,1)) (,(2,5,8,5)) (& $conv (1,2) (3,4) (1,0,1,0) 1 0) 2
    'CONVOLUTION back, taps apart, 2 images'=New-Call 'CONVOLUTION' ((2,3,4,5),(3,6,3,2),(1,6,1,1)) (,(2,6,11,13)) (& $conv (2,3) (2,1) (0,1,0,0) 1 1)
    'CONVOLUTION back, 2 groups'=New-Call 'CONVOLUTION' ((1,4,5,6),(4,3,2,4)) (,(1,6,10,12)) (& $conv (2,2) (1,1) (0,1,0,1) 2 1)
    'GEMM, A turned, with a third'=New-Call 'GEMM' ((2,3,5,6),(2,3,5,7),(2,3,6,7)) (,(2,3,6,7)) @{ TransA=1; TransB=0; Alpha=0.5; Beta=-2 }
    'GEMM, both turned, 1 by 1'=New-Call 'GEMM' ((1,1,9,1),(1,1,1,9)) (,(1,1,1,1)) @{ TransA=1; TransB=1; Alpha=1; Beta=0 } 2
    'PADDING, edge'=New-Call 'PADDING' (,(2,3,4,5)) (,(4,3,9,9)) @{ PaddingMode=1; PaddingValue=0; StartPadding=1,0,3,2; EndPadding=1,0,2,2 }
    'PADDING, symmetric'=New-Call 'PADDING' (,(1,3,4,5)) (,(1,3,11,9)) @{ PaddingMode=3; PaddingValue=0; StartPadding=0,0,4,2; EndPadding=0,0,3,2 }
    'PADDING, a value on every side'=New-Call 'PADDING' (,(2,3,4,5)) (,(4,5,6,7)) @{ PaddingMode=0; PaddingValue=7.5; StartPadding=1,1,1,1; EndPadding=1,1,1,1 } 2
    'SLICE, every third'=New-Call 'SLICE' (,(2,9,8,10)) (,(1,3,4,3)) @{ Offsets=1,1,0,2; Sizes=1,3,4,3; Strides=1,3,2,3 } 2
    'SPLIT, three uneven parts'=New-Call 'SPLIT' (,(2,3,10,5)) ((2,3,1,5),(2,3,6,5),(2,3,3,5)) @{ Axis=2 }
    'UPSAMPLE_2D, 3 by 1'=New-Call 'UPSAMPLE_2D' (,(2,3,4,5)) (,(2,3,12,5)) @{ ScaleSize=3,1; InterpolationMode=0 }
    'GATHER along the first axis'=New-Call 'GATHER' ((6,2,3,5),(1,1,1,4)) (,(4,2,3,5)) @{ Axis=0; IndexDimensions=1 }
    'REDUCE, mean over three axes'=New-Call 'REDUCE' (,(3,5,40,300)) (,(3,1,1,1)) @{ Function=2; Axes=1,2,3 } 2
    'REDUCE, sum of 200,000'=New-Call 'REDUCE' (,(1,2,1,200000)) (,(1,2,1,1)) @{ Function=10; Axes=(,3) }
    'REDUCE, largest'=New-Call 'REDUCE' (,(2,3,700,5)) (,(2,3,1,5)) @{ Function=7; Axes=(,2) }
    'REDUCE, smallest'=New-Call 'REDUCE' (,(2,300,7,5)) (,(2,1,7,5)) @{ Function=8; Axes=(,1) }
    'REDUCE, squares'=New-Call 'REDUCE' (,(2,3,7,900)) (,(2,3,1,1)) @{ Function=11; Axes=2,3 }
    'NORMALIZATION1 of long rows, with scale and shift'=New-Call 'MEAN_VARIANCE_NORMALIZATION1' ((2,3,50,111),(1,3,1,1),(1,3,1,1)) (,(2,3,50,111)) @{ Axes=2,3; NormalizeVariance=1; Epsilon=1e-5 }
    'NORMALIZATION1, shift only, the mean only'=New-Call 'MEAN_VARIANCE_NORMALIZATION1' ((2,3,5,11),(2,1,1,1)) (,(2,3,5,11)) @{ Axes=1,2,3; NormalizeVariance=0; Epsilon=1e-5 } 1 (,1)
    'SOFTMAX of 1'=New-Call 'ACTIVATION_SOFTMAX' (,(1,1,3,1)) (,(1,1,3,1)) @{}
}
foreach($bad in @{ C=(New-Call 'CONVOLUTION' ((1,3,8,8),(3,3,3,3)) (,(1,3,8,8)) @{ Mode=0; Direction=0; Strides=1,1; Dilations=1,1; StartPadding=1,1; EndPadding=1,1; OutputPadding=0,0; GroupCount=1 }); W='turn the weights' },
    @{ C=(New-Call 'MEAN_VARIANCE_NORMALIZATION1' (,(1,3,8,8)) (,(1,3,8,8)) @{ Axes=1,3; NormalizeVariance=1; Epsilon=1e-5 }); W='without a gap' },@{ C=(New-Call 'CUMULATIVE_SUMMATION' (,(1,1,1,8)) (,(1,1,1,8)) @{ Axis=3; AxisDirection=0; HasExclusiveSum=0 }); W='No kernel here takes' }){
    [string]$said=''; try{ $null=[SpirvKernels]::Plan($bad.C) }catch [NotSupportedException]{ $said=$_.Exception.Message }; Test-That $said.Contains($bad.W) "refused: $said"
}
foreach($call in $others.Values){ foreach($step in [SpirvKernels]::Plan($call).Steps){ $kernels["$($step.Kernel)"]=$step.Kernel } }

# --- The shaders are what the standard wants.
if(Get-Command spirv-val -CommandType Application -ErrorAction Ignore){
    $file=[IO.Path]::GetTempFileName(); $faults=[Collections.Generic.List[string]]::new()
    try{ foreach($kernel in $kernels.Values){ [IO.File]::WriteAllBytes($file,$kernel.Words()); $said=& spirv-val --target-env vulkan1.1 $file 2>&1; if($LASTEXITCODE){ $faults.Add("$kernel`: $said") } } }finally{ [IO.File]::Delete($file) }
    Test-That ($faults.Count -eq 0) "Khronos' spirv-val accepts all $($kernels.Count) shaders $($faults -join '; ')"
}else{ 'NOTE spirv-val is not installed, so nothing but this chip''s driver has looked at the shaders.' }

if(![VulkanDevice]::Find()){ Write-Warning 'There is no Vulkan here. The answers were NOT checked.'; if($script:wrong){ throw "$($script:wrong) checks failed." }; exit 2 }
$device=[VulkanDevice]::new($Chip); foreach($one in $device.Chips()){ "     $($one.Index)  $($one.Name), Vulkan $($one.Version)" }; "On $($device.Chip.Name)"
function Get-Most([DmlCall]$c){ return $c.Type -eq 1 ? 0.00001 : 0.001 }      # of a 16-bit float, 0.0005 is lost by rounding alone
foreach($name in $others.Keys){ if($Only -and $name -notlike "*$Only*"){ continue }; [double]$off=Measure-Call $others[$name]; Test-That ($off -le (Get-Most $others[$name])) ('{0}, off by {1:0.000000}' -f $name,$off) }
$groups=$different.Values | Group-Object Name,Type | Sort-Object Name; [int]$skipped=0
foreach($group in $groups){
    $name="$($group.Group[0].Name), $($group.Group[0].Type -eq 1 ? 32 : 16)-bit"; if($Only -and $name -notlike "*$Only*"){ continue }; [double]$worst=0; [int]$right=0; [int]$run=0; $far=[Collections.Generic.List[string]]::new(); $clock=[Diagnostics.Stopwatch]::StartNew()
    foreach($call in $group.Group){ if(!$All -and (Get-Work $call) -gt 1.5e9){ $skipped++; continue }; [double]$off=Measure-Call $call; $run++; if($off -le (Get-Most $call)){ $right++; $worst=[Math]::Max($worst,$off) }else{ $far.Add("$($call.Graph) $($call.Node) off by $off") } }
    if($run){ Test-That ($right -eq $run) ('{0}: {1} of {2} at the models'' own sizes, worst off by {3:0.000000}, {4:0} s {5}' -f $name,$right,$run,$worst,$clock.Elapsed.TotalSeconds,(@($far | Select-Object -First 4) -join '; ')) }
}
if($skipped){ "NOTE $skipped of $($different.Count) different calls were left out as too long. -All runs them." }
$device.Dispose(); $paper.Arena.Dispose(); if($script:wrong){ throw "$($script:wrong) checks failed." }
