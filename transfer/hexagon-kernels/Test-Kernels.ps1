#requires -Version 7.4
# Checks every kernel of Kernels.ps1 against the exact answer in double precision, and says what it cost.
#   pwsh -NoProfile -File transfer/hexagon-kernels/Test-Kernels.ps1
# The kernels run in QEMU's user mode (qemu-hexagon -cpu v73, version 8.2 or later), in a small Linux program that PSC's own encoder writes. QEMU
# counts packets, not cycles, and knows no matrix unit, no VTCM and no DMA. Without QEMU the exactness is not checked; that is said, and is no pass.
param([string]$Psc=(Join-Path $PSScriptRoot '../../PSC.ps1'),[string]$Qemu='qemu-hexagon',[string]$Runtime=(Join-Path ([IO.Path]::GetTempPath()) 'psc-hexagon-kernels'))
$ErrorActionPreference='Stop'
# PSC compiles its Hexagon faculty once for each PSC.ps1.
$Psc=(Resolve-Path -LiteralPath $Psc).Path; $folder=Join-Path $Runtime (Get-FileHash -LiteralPath $Psc).Hash.Substring(0,16)
foreach($faculty in 'NativeEncoding','ElfEncoding','Hexagon'){
    if(!(Test-Path -LiteralPath "$folder/$faculty.dll")){ $null=New-Item -ItemType Directory -Force -Path $folder; $null=& (Get-Process -Id $PID).Path -NoProfile -File $Psc -Mode BuildFaculty -Faculty $faculty -RuntimeDirectory $folder; if($LASTEXITCODE){ throw "PSC did not build $faculty." } }
    $library=[Reflection.Assembly]::LoadFrom((Resolve-Path -LiteralPath "$folder/$faculty.dll").Path)
}
. (Join-Path $PSScriptRoot 'Kernels.ps1')
[type]$step=$library.GetType('HexagonStep',$true);[type]$packets=$library.GetType('HexagonPackets',$true);[type]$option=$library.GetType('HexagonPacketOptions',$true);[type]$layoutOf=$library.GetType('HexagonLayout',$true);[type]$encoder=$library.GetType('HexagonEncoder',$true)
$catalog=$library.GetType('HexagonCatalog',$true)::V73(); $encoding=$encoder::Create($catalog)
# Groups 1, 2, 4 and 8: also the vector operations that a build must ask for, and scalar loads, stores, compares and jumps.
function Get-Code([hashtable[]]$Steps,[switch]$Plain){
    $list=$step::FromTables($catalog,[object[]]$Steps); if(!$Plain){ $list=$packets::Group($catalog,$list,$option::Create(4,15,$true)) }
    $layout=$layoutOf::Create($catalog,$list); $image=[byte[]]::new($layout.Size); $encoder::Encode($encoding,$list,$layout,0L,[Collections.Generic.Dictionary[string,long]]::new(),$image,0); ,$image
}
# A program: calls the kernel with the addresses of its data, writes QEMU's three counters and the data back, and ends.
function Invoke-Kernel([hashtable[]]$Steps,[byte[][]]$Data){
    [long]$codeAt=0x100000; [long]$dataAt=0x1000000; $at=[Collections.Generic.List[long]]::new(); [long]$end=$dataAt+128
    foreach($one in $Data){ $at.Add($end); $end+=($one.Length+127) -band -128 }
    $s=[StepList]::new('start'); [int[]]$count=@(); [int]$stack=[int]($end+65536); $words=@{}
    $s.Imm(29,$stack); $s.Imm(16,$dataAt)
    $read={ param([int]$place) foreach($n in 0..2){ $words[$s.Steps.Count]=[uint32]@(0x6A14C000L,0x6A15C000L,0x6A16C000L)[$n]; $s.I('imm',0,0,0); $s.Store('store',0,16,$place+4*$n) } }
    foreach($n in 0..($at.Count-1)){ $s.Imm(20+$n,$at[$n]) }
    & $read 0
    foreach($n in 0..($at.Count-1)){ $s.I('addi',$n,20+$n,0) }
    $s.Imm(14,$codeAt+4096); $s.Steps.Add(@{Op='callr';s=14})
    & $read 12
    $s.Imm(6,64); $s.Imm(0,1); $s.Imm(1,$dataAt); $s.Imm(2,$end-$dataAt); $words[$s.Steps.Count]=[uint32]0x5400C004L; $s.I('imm',0,0,0)     # write
    $s.Imm(6,94); $s.Imm(0,0); $words[$s.Steps.Count]=[uint32]0x5400C004L; $s.I('imm',0,0,0)                                                   # exit
    foreach($one in $s.Steps){ if($one.Op -ceq 'imm'){ $one.Remove('s') } }
    $start=Get-Code $s.Steps.ToArray() -Plain; foreach($n in $words.Keys){ [BitConverter]::GetBytes($words[$n]).CopyTo($start,4*$n) }
    # The parts stand in the file at multiples of 64 KB, QEMU's page for this processor.
    $code=Get-Code $Steps; [int]$codeBytes=4096+$code.Length; [int]$dataFile=(65536+$codeBytes+65535) -band -65536; $image=[byte[]]::new($dataFile+($end-$dataAt))
    # ELF: 32-bit, little end first, a program for machine 164 with two parts to load.
    [byte[]](0x7F,0x45,0x4C,0x46,1,1,1) | ForEach-Object -Begin { $n=0 } { $image[$n++]=$_ }
    foreach($pair in @(16,2),@(18,164),@(40,52),@(42,32),@(44,2)){ [BitConverter]::GetBytes([uint16]$pair[1]).CopyTo($image,$pair[0]) }
    foreach($pair in @(20,1),@(24,$codeAt),@(28,52),@(36,0x73)){ [BitConverter]::GetBytes([uint32]$pair[1]).CopyTo($image,$pair[0]) }
    $part=52; foreach($one in @(1,65536,$codeAt,$codeAt,$codeBytes,$codeBytes,5,65536),@(1,$dataFile,$dataAt,$dataAt,($end-$dataAt),($end-$dataAt+131072),6,65536)){ foreach($value in $one){ [BitConverter]::GetBytes([uint32]$value).CopyTo($image,$part); $part+=4 } }
    $start.CopyTo($image,65536); $code.CopyTo($image,65536+4096); foreach($n in 0..($Data.Length-1)){ $Data[$n].CopyTo($image,[int]($dataFile+$at[$n]-$dataAt)) }
    $file=Join-Path $folder "run-$PID"; [IO.File]::WriteAllBytes($file,$image); if(!$IsWindows){ [IO.File]::SetUnixFileMode($file,'UserRead,UserWrite,UserExecute') }
    try{
        $info=[Diagnostics.ProcessStartInfo]::new($Qemu,[string[]]@('-cpu','v73',$file)); $info.RedirectStandardOutput=$true; $process=[Diagnostics.Process]::Start($info)
        $said=[IO.MemoryStream]::new(); $process.StandardOutput.BaseStream.CopyTo($said); $process.WaitForExit(); if($process.ExitCode){ throw "The program ended with $($process.ExitCode)." }
    }finally{ Remove-Item -LiteralPath $file -ErrorAction Ignore }
    [byte[]]$all=$said.ToArray(); if($all.Length -ne $end-$dataAt){ throw 'The program did not write all of its data.' }
    $back=[byte[][]]::new($Data.Length); foreach($n in 0..($Data.Length-1)){ $back[$n]=[byte[]]::new($Data[$n].Length); [Buffer]::BlockCopy($all,[int]($at[$n]-$dataAt),$back[$n],0,$back[$n].Length) }
    $tick=[int[]]::new(6); [Buffer]::BlockCopy($all,0,$tick,0,24); [pscustomobject]@{Data=$back;Packets=$tick[3]-$tick[0]-7;Instructions=$tick[4]-$tick[1]-7}
}
# Tile order: rows by channels to bytes and back.
function ConvertTo-Tiles([double[,]]$X){
    [int]$rows=$X.GetLength(0);[int]$channels=$X.GetLength(1);[int]$blocks=($channels+31) -shr 5;[int]$tiles=($rows+31) -shr 5;$out=[uint16[]]::new(1024*$tiles*$blocks);[Array]::Fill($out,[uint16]32768)
    for([int]$r=0;$r -lt $rows;$r++){ for([int]$c=0;$c -lt $channels;$c++){ $out[1024*(($r -shr 5)*$blocks+($c -shr 5))+64*(($r -band 31) -shr 1)+2*($c -band 31)+($r -band 1)]=[uint16]([Math]::Clamp([Math]::Round($X[$r,$c]),-32768,32767)+32768) } }
    $bytes=[byte[]]::new(2*$out.Length);[Buffer]::BlockCopy($out,0,$bytes,0,$bytes.Length);,$bytes
}
function ConvertFrom-Tiles([byte[]]$Bytes,[int]$Rows,[int]$Channels,[int]$Bias=32768){
    [int]$blocks=($Channels+31) -shr 5;$in=[uint16[]]::new($Bytes.Length/2);[Buffer]::BlockCopy($Bytes,0,$in,0,$Bytes.Length);$x=[double[,]]::new($Rows,$Channels)
    for([int]$r=0;$r -lt $Rows;$r++){ for([int]$c=0;$c -lt $Channels;$c++){ [int]$v=$in[1024*(($r -shr 5)*$blocks+($c -shr 5))+64*(($r -band 31) -shr 1)+2*($c -band 31)+($r -band 1)]; $x[$r,$c]=$v-$Bias } }
    ,$x
}
function New-Bytes([int]$Length,[object[]]$Words){ $b=[byte[]]::new($Length);foreach($one in $Words){ [BitConverter]::GetBytes($one[1]).CopyTo($b,$one[0]) };,$b }
$random=[Random]::new(73); function Get-Normal{ [Math]::Sqrt(-2*[Math]::Log(1-$random.NextDouble()))*[Math]::Cos(2*[Math]::PI*$random.NextDouble()) }
$script:failed=0
function Write-Result([string]$Name,[double]$Signal,[double]$Noise,[double]$Least,$Run,[double]$Units,[string]$Unit){
    [double]$db=$Noise -eq 0 ? 999 : 10*[Math]::Log10($Signal/$Noise); if($db -lt $Least){ $script:failed++ }
    '{0} {1,-34} {2,6:0.0} dB (at least {3}), {4:0.0} packets and {5:0.0} instructions a {6}' -f ($db -lt $Least ? 'FAIL' : 'PASS'),$Name,$db,$Least,($Run.Packets/$Units),($Run.Instructions/$Units),$Unit
}
$has=Get-Command $Qemu -CommandType Application -ErrorAction Ignore; $has=[bool]$has
if(!$has){
    foreach($steps in @([VectorKernels]::RealFft('k',4096,$false),[VectorKernels]::RealFft('k',4096,$true),[VectorKernels]::NormGlu('k',2),[VectorKernels]::LayerNorm('k'),[VectorKernels]::SoftmaxRows('k'),[VectorKernels]::SoftmaxDown('k'),[VectorKernels]::Transpose('k'),[VectorKernels]::Gelu('k'),[VectorKernels]::ScaleAdd('k'))){ $null=Get-Code $steps }
    Write-Warning "$Qemu is not here. Every kernel makes legal words, but whether they are right was NOT checked."; exit 2
}
# --- FFT, sizes 128 to 4,096: 32 random signals, checked in two of them against a plain transform in double precision.
function Get-Transform([double[]]$Re,[double[]]$Im,[int]$Sign){
    [int]$n=$Re.Length;[int]$bits=[Math]::Log2($n);$a=[double[]]::new($n);$b=[double[]]::new($n)
    for([int]$k=0;$k -lt $n;$k++){ [int]$back=0;for([int]$q=0;$q -lt $bits;$q++){ if($k -band (1 -shl $q)){ $back=$back -bor (1 -shl ($bits-1-$q)) } };$a[$back]=$Re[$k];$b[$back]=$Im[$k] }
    for([int]$h=1;$h -lt $n;$h*=2){ for([int]$k=0;$k -lt $h;$k++){ [double]$w=$Sign*[Math]::PI*$k/$h;[double]$c=[Math]::Cos($w);[double]$s=[Math]::Sin($w)
        for([int]$i=$k;$i -lt $n;$i+=2*$h){ [int]$j=$i+$h;[double]$x=$a[$j]*$c-$b[$j]*$s;[double]$y=$a[$j]*$s+$b[$j]*$c;$a[$j]=$a[$i]-$x;$b[$j]=$b[$i]-$y;$a[$i]+=$x;$b[$i]+=$y } } }
    ,@($a,$b)
}
foreach($points in 128,512,4096){ [int]$m=$points/2
    $bins=[int[]]::new(64*($m+1));for([int]$k=0;$k -le $m;$k++){ for([int]$c=0;$c -lt 64;$c++){ if($c -ge 32 -and ($k -eq 0 -or $k -eq $m)){ continue };$bins[64*$k+$c]=[int]($random.NextDouble()*5e8-2.5e8) } }
    $x=[byte[]]::new(4*$bins.Length);[Buffer]::BlockCopy($bins,0,$x,0,$x.Length)
    $run=Invoke-Kernel ([VectorKernels]::RealFft('fft',$points,$false)) @($x,[byte[]]::new(128*$points+256),[VectorKernels]::RealFftTable($points,$false));$y=[int[]]::new(32*$points);[Buffer]::BlockCopy($run.Data[1],0,$y,0,4*$y.Length);[double]$signal=0;[double]$noise=0
    foreach($lane in 0,31){ $re=[double[]]::new($points);$im=[double[]]::new($points);for([int]$k=0;$k -le $m;$k++){ $re[$k]=$bins[64*$k+$lane];$im[$k]=$bins[64*$k+32+$lane];if($k -gt 0 -and $k -lt $m){ $re[$points-$k]=$re[$k];$im[$points-$k]=-$im[$k] } }
        $exact=(Get-Transform $re $im 1)[0];for([int]$n=0;$n -lt $points;$n++){ [double]$e=$exact[$n]/$points;$signal+=$e*$e;$noise+=($y[32*$n+$lane]-$e)*($y[32*$n+$lane]-$e) } }
    Write-Result "inverse real FFT, $points" $signal $noise 100 $run ($points*32/1024) '1,024 samples'
    $in=[int[]]::new(32*$points);for([int]$n=0;$n -lt $in.Length;$n++){ $in[$n]=[int]($random.NextDouble()*1e9-5e8) };$x=[byte[]]::new(4*$in.Length);[Buffer]::BlockCopy($in,0,$x,0,$x.Length)
    $run=Invoke-Kernel ([VectorKernels]::RealFft('fft',$points,$true)) @($x,[byte[]]::new(128*$points+256),[VectorKernels]::RealFftTable($points,$true));$y=[int[]]::new(64*($m+1));[Buffer]::BlockCopy($run.Data[1],0,$y,0,4*$y.Length);$signal=0;$noise=0
    foreach($lane in 0,31){ $re=[double[]]::new($points);for([int]$n=0;$n -lt $points;$n++){ $re[$n]=$in[32*$n+$lane] };$exact=Get-Transform $re ([double[]]::new($points)) -1
        for([int]$k=0;$k -le $m;$k++){ foreach($part in 0,1){ [double]$e=$exact[$part][$k]/$m;[double]$d=$y[64*$k+32*$part+$lane]-$e;$signal+=$e*$e;$noise+=$d*$d } } }
    Write-Result "forward real FFT, $points" $signal $noise 100 $run ($points*32/1024) '1,024 samples'
}
# --- LayerNorm: 64 rows of 96 channels with means and spreads of their own.
[int]$rows=64;[int]$channels=96;$x=[double[,]]::new($rows,$channels);for([int]$r=0;$r -lt $rows;$r++){ [double]$mean=4000*(Get-Normal);[double]$spread=500+4000*$random.NextDouble();for([int]$c=0;$c -lt $channels;$c++){ $x[$r,$c]=[Math]::Clamp([Math]::Round($mean+$spread*(Get-Normal)),-32768,32767) } }
$gain=[int[]]::new($channels);$offset=[int[]]::new($channels);$record=[byte[]]::new(256+256*3);(New-Bytes 20 @(@(0,2),@(4,3),@(8,[float](1/$channels)),@(12,[float]1),@(16,10))).CopyTo($record,0)
for([int]$c=0;$c -lt $channels;$c++){ $gain[$c]=$random.Next(1500,3500);$offset[$c]=$random.Next(-500000,500000);foreach($half in 0,2){ [BitConverter]::GetBytes([int16]$gain[$c]).CopyTo($record,256+256*($c -shr 5)+4*($c -band 31)+$half) };[BitConverter]::GetBytes([int]($offset[$c]+512)).CopyTo($record,256+256*($c -shr 5)+128+4*($c -band 31)) }
$in=ConvertTo-Tiles $x;$run=Invoke-Kernel ([VectorKernels]::LayerNorm('norm')) @($in,[byte[]]::new($in.Length),$record);$y=ConvertFrom-Tiles $run.Data[1] $rows $channels;[double]$signal=0;[double]$noise=0
for([int]$r=0;$r -lt $rows;$r++){ [double]$sum=0;[double]$square=0;for([int]$c=0;$c -lt $channels;$c++){ $sum+=$x[$r,$c];$square+=$x[$r,$c]*$x[$r,$c] };[double]$mean=$sum/$channels;[double]$sigma=[Math]::Sqrt($square/$channels-$mean*$mean+1)
    for([int]$c=0;$c -lt $channels;$c++){ [double]$e=[Math]::Clamp((1024*($x[$r,$c]-$mean)/$sigma*$gain[$c]+$offset[$c])/1024,-32768,32767);$signal+=$e*$e;$noise+=($y[$r,$c]-$e)*($y[$r,$c]-$e) } }
Write-Result 'LayerNorm' $signal $noise 60 $run ($rows*$channels/64) 'vector'
# --- Softmax, both ways, from the same scores: 32 queries, 256 keys, some flat and some sharp.
[int]$keys=256;$score=[double[,]]::new(32,$keys);$side=[double[,]]::new($keys,32);for([int]$r=0;$r -lt 32;$r++){ [double]$spread=0.5+$r/8;for([int]$c=0;$c -lt $keys;$c++){ $score[$r,$c]=[Math]::Clamp([Math]::Round(512*$spread*(Get-Normal)),-32768,32767);$side[$c,$r]=$score[$r,$c] } }
$exact=[double[,]]::new(32,$keys);for([int]$r=0;$r -lt 32;$r++){ [double]$sum=0;for([int]$c=0;$c -lt $keys;$c++){ $exact[$r,$c]=[Math]::Pow(2,$score[$r,$c]/512);$sum+=$exact[$r,$c] };for([int]$c=0;$c -lt $keys;$c++){ $exact[$r,$c]/=$sum } }
$in=ConvertTo-Tiles $score;$run=Invoke-Kernel ([VectorKernels]::SoftmaxRows('softmax')) @($in,[byte[]]::new($in.Length),(New-Bytes 256 @(@(0,1),@(4,8))));$bytes=$run.Data[1];$signal=0;$noise=0;$y=ConvertFrom-Tiles $bytes 32 $keys 32768
for([int]$r=0;$r -lt 32;$r++){ for([int]$c=0;$c -lt $keys;$c++){ [double]$d=$y[$r,$c]/32768-$exact[$r,$c];$signal+=$exact[$r,$c]*$exact[$r,$c];$noise+=$d*$d } };Write-Result 'softmax along the rows' $signal $noise 48 $run (32*$keys/64) 'vector'
$in=ConvertTo-Tiles $side;$run=Invoke-Kernel ([VectorKernels]::SoftmaxDown('softmax')) @($in,[byte[]]::new($in.Length),(New-Bytes 256 @(@(0,8),@(4,[float]1))),[byte[]]::new(128));$power=[int16[]]::new($in.Length/2);[Buffer]::BlockCopy($run.Data[1],0,$power,0,$in.Length);$share=[int[]]::new(32);[Buffer]::BlockCopy($run.Data[3],0,$share,0,128);$signal=0;$noise=0
for([int]$c=0;$c -lt $keys;$c++){ for([int]$r=0;$r -lt 32;$r++){ [double]$p=$power[1024*($c -shr 5)+64*(($c -band 31) -shr 1)+2*$r+($c -band 1)]*[double]$share[$r]/2147483648;[double]$d=$p-$exact[$r,$c];$signal+=$exact[$r,$c]*$exact[$r,$c];$noise+=$d*$d } };Write-Result 'softmax down the lanes' $signal $noise 60 $run (32*$keys/64) 'vector'
# --- Transpose: 64 rows by 96 channels, exactly.
$x=[double[,]]::new(64,96);for([int]$r=0;$r -lt 64;$r++){ for([int]$c=0;$c -lt 96;$c++){ $x[$r,$c]=$random.Next(-32768,32768) } };$in=ConvertTo-Tiles $x
$run=Invoke-Kernel ([VectorKernels]::Transpose('turn')) @($in,[byte[]]::new($in.Length),(New-Bytes 128 @(@(0,2),@(4,3),@(8,6144),@(12,2048),@(16,2048),@(20,4096))));$y=ConvertFrom-Tiles $run.Data[1] 96 64;$noise=0;for([int]$r=0;$r -lt 64;$r++){ for([int]$c=0;$c -lt 96;$c++){ $noise+=[Math]::Abs($y[$c,$r]-$x[$r,$c]) } };Write-Result 'transpose (999 is exact)' 1 $noise 999 $run (64*96/64) 'vector'
# --- GELU: all 65,536 inputs. The exact answer needs the normal distribution, by a series for small numbers and a continued fraction for large ones.
function Get-Tail([double]$t){ if($t -lt 3){ [double]$term=$t;[double]$sum=$t;for([int]$n=1;$n -lt 60;$n++){ $term*=-$t*$t/(2*$n);$sum+=$term/(2*$n+1) };return 0.5-$sum/[Math]::Sqrt(2*[Math]::PI) };[double]$f=0;for([int]$n=60;$n -gt 0;$n--){ $f=$n/($t+$f) };return [Math]::Exp(-$t*$t/2)/([Math]::Sqrt(2*[Math]::PI)*($t+$f)) }
$in=[byte[]]::new(131072);$u=[uint16[]]::new(65536);for([int]$n=0;$n -lt 65536;$n++){ $u[$n]=$n };[Buffer]::BlockCopy($u,0,$in,0,131072);$record=[byte[]]::new(384);[BitConverter]::GetBytes(64).CopyTo($record,0);[VectorKernels]::GeluTable().CopyTo($record,128)
$run=Invoke-Kernel ([VectorKernels]::Gelu('gelu')) @($in,[byte[]]::new(131072),$record);[Buffer]::BlockCopy($run.Data[1],0,$u,0,131072);$signal=0;$noise=0;[double]$worst=0
for([int]$n=0;$n -lt 65536;$n++){ [double]$v=($n-32768)/2048;if([Math]::Abs($v) -ge 7.99){ continue };[double]$e=[Math]::Max($v,0)-[Math]::Abs($v)*(Get-Tail ([Math]::Abs($v)));[double]$d=($u[$n]-32768)/4096-$e;$signal+=$e*$e;$noise+=$d*$d;$worst=[Math]::Max($worst,[Math]::Abs($d)) }
Write-Result ('GELU, worst {0:0.00000}' -f $worst) $signal $noise 75 $run 1024 'vector'
# --- Scale and add, and norm with GLU: 64 rows of 48 channels in blocks of 64.
[int]$channels=64;$x=[double[,]]::new(64,$channels);$z=[double[,]]::new(64,$channels);for([int]$r=0;$r -lt 64;$r++){ for([int]$c=0;$c -lt $channels;$c++){ $x[$r,$c]=[Math]::Round([Math]::Clamp(6000*(Get-Normal),-32000,32000));$z[$r,$c]=[Math]::Round([Math]::Clamp(6000*(Get-Normal),-32000,32000)) } }
$record=[byte[]]::new(128+512*2);(New-Bytes 12 @(@(0,2),@(4,2),@(8,14))).CopyTo($record,0);$g=[int[,]]::new(3,$channels);for([int]$c=0;$c -lt $channels;$c++){ $g[0,$c]=$random.Next(-16000,16000);$g[1,$c]=$random.Next(4000,16000);$g[2,$c]=$random.Next(-9000000,9000000);[int]$at=128+512*($c -shr 5)+4*($c -band 31);foreach($half in 0,2){ foreach($which in 0,1){ [BitConverter]::GetBytes([int16]$g[$which,$c]).CopyTo($record,$at+128*$which+$half) } };[BitConverter]::GetBytes([int]($g[2,$c]+8192)).CopyTo($record,$at+256) }
$a=ConvertTo-Tiles $x;$b=ConvertTo-Tiles $z;$run=Invoke-Kernel ([VectorKernels]::ScaleAdd('add')) @($a,$b,$record,[byte[]]::new($a.Length));$y=ConvertFrom-Tiles $run.Data[3] 64 $channels;$signal=0;$noise=0
for([int]$r=0;$r -lt 64;$r++){ for([int]$c=0;$c -lt $channels;$c++){ [double]$e=[Math]::Clamp(($x[$r,$c]*$g[0,$c]+$z[$r,$c]*$g[1,$c]+$g[2,$c])/16384,-32768,32767);$signal+=$e*$e;$noise+=($y[$r,$c]-$e)*($y[$r,$c]-$e) } };Write-Result 'scale and add' $signal $noise 80 $run (64*$channels/64) 'vector'
$wide=[double[,]]::new(64,128);for([int]$r=0;$r -lt 64;$r++){ for([int]$c=0;$c -lt 128;$c++){ $wide[$r,$c]=[Math]::Round([Math]::Clamp(6000*(Get-Normal),-32000,32000)) } };$record=[byte[]]::new(384+512*2);(New-Bytes 20 @(@(0,2),@(4,14),@(8,15),@(12,14),@(16,8192))).CopyTo($record,0);[VectorKernels]::SigmoidTable().CopyTo($record,128);$g=[int[,]]::new(4,64)
for([int]$c=0;$c -lt 64;$c++){ $g[0,$c]=$random.Next(-16000,16000);$g[1,$c]=$random.Next(-9000000,9000000);$g[2,$c]=$random.Next(8000,24000);$g[3,$c]=$random.Next(-90000000,90000000);[int]$at=384+512*($c -shr 5)+4*($c -band 31);foreach($half in 0,2){ foreach($which in 0,2){ [BitConverter]::GetBytes([int16]$g[$which,$c]).CopyTo($record,$at+128*$which+$half) } };[BitConverter]::GetBytes([int]($g[1,$c]+8192)).CopyTo($record,$at+128);[BitConverter]::GetBytes([int]($g[3,$c]+16384)).CopyTo($record,$at+384) }
$a=ConvertTo-Tiles $wide;$run=Invoke-Kernel ([VectorKernels]::NormGlu('glu',2)) @($a,$b,$record);$y=ConvertFrom-Tiles $run.Data[1] 64 64;$signal=0;$noise=0
for([int]$r=0;$r -lt 64;$r++){ for([int]$c=0;$c -lt 64;$c++){ [double]$value=($wide[$r,$c]*$g[0,$c]+$g[1,$c])/16384;[double]$gate=($wide[$r,(64+$c)]*$g[2,$c]+$g[3,$c])/32768/4096;[double]$e=2*$value/(1+[Math]::Exp(-$gate));[double]$total=[Math]::Clamp($z[$r,$c]+$e,-32768,32767);[double]$d=$y[$r,$c]-$total;$signal+=$total*$total;$noise+=$d*$d } };Write-Result 'norm, GLU, scale and add' $signal $noise 60 $run (64*64/64) '64 outputs'
if($script:failed){ throw "$($script:failed) kernels are not exact enough." }
