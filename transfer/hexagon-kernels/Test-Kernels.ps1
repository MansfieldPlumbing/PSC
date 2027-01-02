#requires -Version 7.4
# Checks every kernel of Kernels.ps1, Layouts.ps1, Norms.ps1, Matrix.ps1, Folds.ps1, OneRow.ps1, Heads.ps1, Pairs.ps1, Ends.ps1, Unpack.ps1, Sums.ps1, Short.ps1, Halves.ps1, Loops.ps1, Turns.ps1, Tight.ps1, Taps.ps1, Pictures.ps1, Attend.ps1, Floats.ps1, Recurrence.ps1 and Recur.ps1 against the exact answer in double precision, and says what it cost.
#   pwsh -NoProfile -File transfer/hexagon-kernels/Test-Kernels.ps1
# The kernels run in QEMU's user mode (qemu-hexagon -cpu v73, version 8.2 or later), in a small Linux program that PSC's own encoder writes. QEMU
# counts packets, not cycles, and knows no matrix unit, no VTCM and no DMA; the matrix
# steps run in MatrixUnit.ps1 instead. Without QEMU the exactness is not checked; that is said, and is no pass.
# -Runner checks StepRunner alone, the job that goes through lists of steps on several threads.
# -Digest writes a line for every program that goes to QEMU, its SHA-256 and its length, and with -Runner also for the job's form for a phone, which QEMU can't run. -Original is a
# folder with the scripts that StepList, Weave, ProgramPlan, ProgramKernels, StepRunner and TernaryKernels came from. Two runs, with and without it, give the same lines
# if the faculty makes the same bytes:
#   git worktree add ../before f289ae5; pwsh -NoProfile -File transfer/hexagon-kernels/Test-Kernels.ps1 -Psc ../before/PSC.ps1 -Original ../before/transfer/hexagon-kernels -Digest before.txt
param([string]$Psc=(Join-Path $PSScriptRoot '../../PSC.ps1'),[string]$Qemu='qemu-hexagon',[string]$Runtime=(Join-Path ([IO.Path]::GetTempPath()) 'psc-hexagon-kernels'),[switch]$Runner,[string]$Digest,[string]$Original)
$ErrorActionPreference='Stop'
# PSC compiles its Hexagon faculty once for each PSC.ps1.
$Psc=(Resolve-Path -LiteralPath $Psc).Path; $folder=Join-Path $Runtime (Get-FileHash -LiteralPath $Psc).Hash.Substring(0,16)
foreach($faculty in @('NativeEncoding','ElfEncoding','Hexagon')+@(if(!$Original){ 'HexagonExecution' })){
    if(!(Test-Path -LiteralPath "$folder/$faculty.dll")){ $null=New-Item -ItemType Directory -Force -Path $folder; $null=& (Get-Process -Id $PID).Path -NoProfile -File $Psc -Mode BuildFaculty -Faculty $faculty -RuntimeDirectory $folder; if($LASTEXITCODE){ throw "PSC did not build $faculty." } }
    $loaded=[Reflection.Assembly]::LoadFrom((Resolve-Path -LiteralPath "$folder/$faculty.dll").Path)
    if($faculty -ceq 'Hexagon'){ $library=$loaded }
}
if(!$Original){ [void][Reflection.Assembly]::LoadFrom((& "$PSScriptRoot/New-KernelAssembly.ps1" -Psc $Psc -FacultyDirectory $folder -OutputDirectory $folder)) }   # compiled by PSC, kept by the sources' SHA-256
foreach($part in $Original ? ('Kernels','Layouts','Norms','Matrix','MatrixUnit','Programs','Builder','Rows','PlainRows','Ternary','Runner') : ('Matrix','MatrixUnit','Builder','Ends')){ . (Join-Path ($Original ? (Resolve-Path -LiteralPath $Original).Path : $PSScriptRoot) "$part.ps1") }
$script:made=0; if($Digest){ $Digest=$ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Digest); [IO.File]::WriteAllText($Digest,'') }
function Write-Digest([string]$Name,[byte[]]$Bytes){ if($Digest){ $script:made++; [IO.File]::AppendAllText($Digest,"$([Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($Bytes))) $($Bytes.Length) $($script:made) $Name`n") } }
[type]$step=$library.GetType('HexagonStep',$true);[type]$packets=$library.GetType('HexagonPackets',$true);[type]$option=$library.GetType('HexagonPacketOptions',$true);[type]$layoutOf=$library.GetType('HexagonLayout',$true);[type]$encoder=$library.GetType('HexagonEncoder',$true)
$catalog=$library.GetType('HexagonCatalog',$true)::V73(); $encoding=$encoder::Create($catalog)
# Groups 1, 2, 4 and 8: also the vector operations that a build must ask for, and scalar loads, stores, compares and jumps. Rows.ps1 also asks for 16, products of bytes, and Short.ps1 and Halves.ps1 for 32, the steps that move lanes, which also lets a store stand beside a load.
$script:groups=15
function Get-Code([hashtable[]]$Steps,[switch]$Plain,[int]$Groups=$script:groups){
    $list=$step::FromTables($catalog,[object[]]$Steps); if(!$Plain){ $list=$packets::Group($catalog,$list,$option::Create(4,$Groups,$true)) }
    $layout=$layoutOf::Create($catalog,$list); $image=[byte[]]::new($layout.Size); $encoder::Encode($encoding,$list,$layout,0L,[Collections.Generic.Dictionary[string,long]]::new(),$image,0); ,$image
}
# A program: calls the kernel with the addresses of its data in r0 up, writes QEMU's three counters and the data back, and ends.
# With At it says itself what r0 up hold: a number, or @(which data, bytes into them).
function Invoke-Kernel([hashtable[]]$Steps,[byte[][]]$Data,[object[]]$At,[byte[]]$Code){
    [long]$codeAt=0x100000; [long]$dataAt=0x1000000; $place=[Collections.Generic.List[long]]::new(); [long]$end=$dataAt+128
    foreach($one in $Data){ $place.Add($end); $end+=($one.Length+127) -band -128 }
    $s=[StepList]::new('start'); [int[]]$count=@(); [int]$stack=[int]($end+65536); $words=@{}
    $s.Imm(29,$stack); $s.Imm(16,$dataAt)
    $read={ param([int]$where) foreach($n in 0..2){ $words[$s.Steps.Count]=[uint32]@(0x6A14C000L,0x6A15C000L,0x6A16C000L)[$n]; $s.I('imm',0,0,0); $s.Store('store',0,16,$where+4*$n) } }
    $given=[Collections.Generic.List[long]]::new(); if($At){ foreach($one in $At){ $given.Add($one -is [array] ? $place[$one[0]]+$one[1] : $one) } }else{ $given.AddRange($place) }
    foreach($n in 0..($given.Count-1)){ $s.Imm(20+$n,$given[$n]) }
    & $read 0
    foreach($n in 0..($given.Count-1)){ $s.I('addi',$n,20+$n,0) }
    $s.Imm(14,$codeAt+4096); $s.Steps.Add(@{Op='callr';s=14})
    & $read 12
    $s.Imm(6,64); $s.Imm(0,1); $s.Imm(1,$dataAt); $s.Imm(2,$end-$dataAt); $words[$s.Steps.Count]=[uint32]0x5400C004L; $s.I('imm',0,0,0)     # write
    $s.Imm(6,94); $s.Imm(0,0); $words[$s.Steps.Count]=[uint32]0x5400C004L; $s.I('imm',0,0,0)                                                   # exit
    foreach($one in $s.Steps){ if($one.Op -ceq 'imm'){ $one.Remove('s') } }
    $start=Get-Code $s.Steps.ToArray() -Plain; foreach($n in $words.Keys){ [BitConverter]::GetBytes($words[$n]).CopyTo($start,4*$n) }
    # The parts stand in the file at multiples of 64 KB, QEMU's page for this processor.
    if(!$Code){ $Code=Get-Code $Steps }; [int]$codeBytes=4096+$code.Length; [int]$dataFile=(65536+$codeBytes+65535) -band -65536; $image=[byte[]]::new($dataFile+($end-$dataAt))
    # ELF: 32-bit, little end first, a program for machine 164 with two parts to load.
    [byte[]](0x7F,0x45,0x4C,0x46,1,1,1) | ForEach-Object -Begin { $n=0 } { $image[$n++]=$_ }
    foreach($pair in @(16,2),@(18,164),@(40,52),@(42,32),@(44,2)){ [BitConverter]::GetBytes([uint16]$pair[1]).CopyTo($image,$pair[0]) }
    foreach($pair in @(20,1),@(24,$codeAt),@(28,52),@(36,0x73)){ [BitConverter]::GetBytes([uint32]$pair[1]).CopyTo($image,$pair[0]) }
    $part=52; foreach($one in @(1,65536,$codeAt,$codeAt,$codeBytes,$codeBytes,5,65536),@(1,$dataFile,$dataAt,$dataAt,($end-$dataAt),($end-$dataAt+131072),6,65536)){ foreach($value in $one){ [BitConverter]::GetBytes([uint32]$value).CopyTo($image,$part); $part+=4 } }
    $start.CopyTo($image,65536); $code.CopyTo($image,65536+4096); foreach($n in 0..($Data.Length-1)){ $Data[$n].CopyTo($image,[int]($dataFile+$place[$n]-$dataAt)) }
    Write-Digest 'program' $image; $file=Join-Path $folder "run-$PID"; [IO.File]::WriteAllBytes($file,$image); if(!$IsWindows){ [IO.File]::SetUnixFileMode($file,'UserRead,UserWrite,UserExecute') }
    try{
        $info=[Diagnostics.ProcessStartInfo]::new($Qemu,[string[]]@('-cpu','v73',$file)); $info.RedirectStandardOutput=$true; $process=[Diagnostics.Process]::Start($info)
        $said=[IO.MemoryStream]::new(); $process.StandardOutput.BaseStream.CopyTo($said); $process.WaitForExit(); if($process.ExitCode){ throw "The program ended with $($process.ExitCode)." }
    }finally{ Remove-Item -LiteralPath $file -ErrorAction Ignore }
    [byte[]]$all=$said.ToArray(); if($all.Length -ne $end-$dataAt){ throw 'The program did not write all of its data.' }
    $back=[byte[][]]::new($Data.Length); foreach($n in 0..($Data.Length-1)){ $back[$n]=[byte[]]::new($Data[$n].Length); [Buffer]::BlockCopy($all,[int]($place[$n]-$dataAt),$back[$n],0,$back[$n].Length) }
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
function At([byte[][]]$Data){ [long]$end=0x1000000+128;foreach($one in $Data){ $end;$end+=($one.Length+127) -band -128 } }
function New-Bytes([int]$Length,[object[]]$Words){ $b=[byte[]]::new($Length);foreach($one in $Words){ [BitConverter]::GetBytes($one[1]).CopyTo($b,$one[0]) };,$b }
$random=[Random]::new(73); function Get-Normal{ [Math]::Sqrt(-2*[Math]::Log(1-$random.NextDouble()))*[Math]::Cos(2*[Math]::PI*$random.NextDouble()) }
$script:failed=0
function Write-Result([string]$Name,[double]$Signal,[double]$Noise,[double]$Least,$Run,[double]$Units,[string]$Unit){
    [double]$db=$Noise -eq 0 ? 999 : 10*[Math]::Log10($Signal/$Noise); if($db -lt $Least){ $script:failed++ }
    '{0} {1,-34} {2,6:0.0} dB (at least {3}), {4:0.0} packets and {5:0.0} instructions a {6}' -f ($db -lt $Least ? 'FAIL' : 'PASS'),$Name,$db,$Least,($Run.Packets/$Units),($Run.Instructions/$Units),$Unit
}
# How far the worst number is from the exact one, in steps. Most 0 asks for the same bytes.
function Write-Worst([string]$Name,[double]$Worst,[double]$Most,$Run,[double]$Units,[string]$Unit){
    if($Worst -gt $Most){ $script:failed++ }
    '{0} {1,-34} {2,9} (at most {3}), {4:0.0} packets and {5:0.0} instructions a {6}' -f ($Worst -gt $Most ? 'FAIL' : 'PASS'),$Name,($Worst -eq 0 ? 'exact' : '{0:0.00} off' -f $Worst),$Most,($Run.Packets/$Units),($Run.Instructions/$Units),$Unit
}
function Get-Ints([byte[]]$Bytes){ $x=[int[]]::new($Bytes.Length/4);[Buffer]::BlockCopy($Bytes,0,$x,0,$Bytes.Length);,$x }
function Get-Bytes([Array]$Numbers){ $b=[byte[]]::new([Buffer]::ByteLength($Numbers));[Buffer]::BlockCopy($Numbers,0,$b,0,$b.Length);,$b }
function New-Rows([int]$Rows,[int]$Channels,[int]$Largest){ $x=[double[,]]::new($Rows,$Channels);for([int]$r=0;$r -lt $Rows;$r++){ for([int]$c=0;$c -lt $Channels;$c++){ $x[$r,$c]=$random.Next(-$Largest,$Largest) } };,$x }
function Get-Differences([byte[]]$Got,[double[,]]$Want){ $y=ConvertFrom-Tiles $Got $Want.GetLength(0) $Want.GetLength(1);[double]$worst=0;for([int]$r=0;$r -lt $Want.GetLength(0);$r++){ for([int]$c=0;$c -lt $Want.GetLength(1);$c++){ $worst=[Math]::Max($worst,[Math]::Abs($y[$r,$c]-$Want[$r,$c])) } };$worst }
# A loop's start with an add behind it in its packet, and a jump that stands second in its packet, whose distance counts from the packet: the loop goes round five times and the jump skips both adds.
$s=[StepList]::new('second'); $s.Imm(1,5); $s.Imm(2,0); $s.Imm(3,0); $s.Steps.Add(@{Op='loop0-r';s=1;Label='second_round';Pack=1}); $s.I('addi',3,3,1); $s.Label('round'); $s.I('addi',2,2,1); $s.Op('endloop0')
$s.Imm(4,0); $s.R3('eq',0,4,4); $s.Steps.Add(@{Op='addi';d=3;s=3;i=1;Pack=1}); $s.Steps.Add(@{Op='jump-p';u=0;Label='second_past'}); $s.I('addi',4,4,1); $s.I('addi',4,4,1); $s.Label('past'); foreach($r in 2,3,4){ $s.Store('store',$r,0,4*($r-2)) }; $s.Op('return')
$run=Invoke-Kernel $s.Steps.ToArray() @(,[byte[]]::new(128)) -Code (Get-Code $s.Steps.ToArray() -Plain); $got=Get-Ints $run.Data[0]
Write-Worst 'a loop and a jump in packets' ([Math]::Abs($got[0]-5)+[Math]::Abs($got[1]-2)+$got[2]) 0 $run 1 'run'
# The other way round the processor does something else or nothing: the encoder has to refuse it.
$said=''; try{ $null=Get-Code @(@{Op='addi';d=3;s=3;i=1;Pack=1},@{Op='loop0-r';s=1;Label='round'},@{Op='label';Name='round'},@{Op='endloop0'}) -Plain }catch{ $said="$_" }
if($said -notmatch 'first in its packet'){ throw "A loop start behind another instruction was not refused: $said" }; 'PASS a loop start behind another instruction is refused'
# --- The stand-in refuses a matrix read over a page boundary, and only that: the last tile of a page alone, and two tiles on one side, are right. Needs no QEMU.
& {
$unit=[MatrixUnit]::new([byte[]]::new(4194304+8192));[int]$last=4194304-2048;[int]$wrong=0
foreach($case in @(($last+128),2048,$true),@($last,2048,$false),@(($last-2048+128),2048,$false),@((4194304+128),2048,$false),@((4194304-8192+128),8192,$true)){
    $said='';try{ $unit.Multiply($case[0],$case[1],0) }catch{ $said="$_" };if(($said -match 'page boundary') -ne $case[2] -or ($said -and !$case[2])){ $wrong++ } }
$unit.Page=0;$unit.Multiply($last+128,2048,0);if($wrong){ throw "$wrong of 5 page boundary cases are wrong." }
'PASS matrix reads over a page boundary, 5 cases'
}
$has=Get-Command $Qemu -CommandType Application -ErrorAction Ignore; $has=[bool]$has
if(!$has){
    foreach($steps in @([VectorKernels]::RealFft('k',4096,$false),[VectorKernels]::RealFft('k',4096,$true),[VectorKernels]::NormGlu('k',2),[VectorKernels]::NormGlu('k',2,$true),[VectorKernels]::LayerNorm('k'),[VectorKernels]::SoftmaxRows('k'),[VectorKernels]::SoftmaxDown('k'),[VectorKernels]::Transpose('k'),[VectorKernels]::Gelu('k'),[VectorKernels]::ScaleAdd('k'),[VectorKernels]::Mish('k'),[PlainRowKernels]::NormBytes('k'),[PlainRowKernels]::GeluBytes('k'),[PlainRowKernels]::Inverse('k'),[PlainRowKernels]::SplitHeads('k'),[PlainRowKernels]::JoinHeads('k'),[VectorKernels]::ScaleAdd('k',$true),[VectorKernels]::GeluScaled('k'),[VectorKernels]::Snake('k'),[VectorKernels]::LeakyRelu('k'),[LayoutKernels]::Fill('k'),[LayoutKernels]::BlankLines('k'),[LayoutKernels]::BlankOdd('k'),[LayoutKernels]::Zeros('k'),[LayoutKernels]::MoveHalves('k'),
        [LayoutKernels]::SplitPhases('k'),[LayoutKernels]::JoinPhases('k'),[LayoutKernels]::StereoIn('k'),[LayoutKernels]::FramesIn('k',4096,1024),[LayoutKernels]::LinesIn('k'),[LayoutKernels]::LinesOut('k',4),[LayoutKernels]::LinesOut('k',4,0,$true),[LayoutKernels]::LinesIn('k',$true),[LayoutKernels]::FramesOut('k',4096,1024),[LayoutKernels]::PhasesOut('k',4),[LayoutKernels]::Pcm('k'),[LayoutKernels]::JoinRows('k',2),[LayoutKernels]::JoinRows('k',5),[LayoutKernels]::JoinRows('k',8),[LayoutKernels]::CopyRow('k'),
        [TernaryKernels]::Unpack('k'),[TernaryKernels]::TwinSteps('k'),[TernaryKernels]::AddSteps('k'),[TernaryKernels]::Hadamard('k'),[FoldKernels]::FoldPlanes('k'),[GateKernels]::SiluTimes('k'),[OneRowKernels]::RowSums('k'),[OneRowKernels]::RowTile('k'),[OneRowKernels]::FoldFour('k'),[HeadKernels]::Align('k'),[HeadKernels]::Queries('k'),[HeadKernels]::KeepKey('k'),[HeadKernels]::KeepKeys('k'),[HeadKernels]::KeepValue('k'),[HeadKernels]::Look('k'),[HeadKernels]::GateRead('k'),[HeadKernels]::RowTimes('k'),[HeadKernels]::RowTurn('k'),[HeadKernels]::RowCodes('k'),[HeadKernels]::TileCodes('k'),[HeadKernels]::AddRow('k'),[NormKernels]::Moments('k',2),[NormKernels]::LinePeaks('k'),[NormKernels]::ShiftRecord('k'),[NormKernels]::NormNumbers('k',$false),[NormKernels]::NormNumbers('k',$true),[NormKernels]::BackNumbers('k'),[MatrixKernels]::JoinPlanes('k',$false),[MatrixKernels]::JoinPlanes('k',$true),[MatrixKernels]::JoinPlanes('k',$false,$true),[MatrixKernels]::JoinPlanes('k',$true,$true),[MatrixKernels]::LiveWeights('k'),[MatrixKernels]::LiveTables('k'),[MatrixKernels]::ShareNumbers('k'),[ProgramKernels]::Walk('k'),[ProgramKernels]::Tell('k'),[ProgramKernels]::Wait('k'),[ProgramKernels]::CopyVectors('k'))){ Write-Digest 'kernel' (Get-Code $steps) }
    if(!$Original){ foreach($steps in @([LayoutKernels]::Gather('k'),[PictureKernels]::MapRows('k'),[PictureKernels]::SetRows('k'),[PictureKernels]::MomentsApart('k'),[PictureKernels]::GroupNumbers('k'),[PictureKernels]::Product('k'))){ Write-Digest 'kernel' (Get-Code $steps) } }
    Write-Warning "$Qemu is not here. Every kernel makes legal words, but whether they are right was NOT checked."; exit 2
}
# --- StepRunner: lists of steps on several threads. A made-up program, each result needing the ones before it, against the same steps one after the other in PowerShell.
# mix: r0 = 2 r1 + r2, r3 rows of 32 numbers.
function New-Toy([int]$Seed,[int]$Rows,[int]$Count){ $r=[Random]::new($Seed); [long]$size=128*$Rows; $todo=[Collections.Generic.List[long[]]]::new()
    [ProgramCall[]]$calls=for([int]$i=0;$i -lt $Count;$i++){ [long]$d=1024*$r.Next(24); [long]$a=1024*$r.Next(24); [long]$b=1024*$r.Next(24); [bool]$copy=$i%5 -eq 4; if($copy -and $a -eq $d){ $a=1024*(($d/1024+1)%24) }; $writes=[ProgramSpan[]]@([ProgramSpan]::new(2,$d,$size)); $todo.Add([long[]]([int]$copy,$d,$a,$b,$Rows))
        if($copy){ [ProgramCall]::new('Copy',3,[int[]](2,2,0,0,0,0),[long[]]($Rows -eq 1 ? ($d,$a,128,0,0,0) : ($d,$a,128,$Rows,128,128)),[ProgramSpan[]]@([ProgramSpan]::new(2,$a,$size)),$writes,2) }else{ [ProgramCall]::new(($i%7 ? 'Vector' : 'Matrix'),4,[int[]](2,2,2,0),[long[]]($d,$a,$b,$Rows),[ProgramSpan[]]@([ProgramSpan]::new(2,$a,$size),[ProgramSpan]::new(2,$b,$size)),$writes,1) } }
    @{Calls=$calls;Plan=[ProgramPlan]::Create($calls,4,400);Todo=$todo} }
# A list for each thread, or one for all. A thread's progress stands 128 bytes further in the page than its number says, and the page is memory 5 here.
function Get-ToyLists($Toy,[int]$Threads){ $plan=$Toy.Plan
    if($Threads -eq 1){ $plan=[ProgramPlan]::new(); $plan.Calls=$Toy.Calls; $l=[Collections.Generic.List[ProgramEntry]]::new(); for([int]$i=0;$i -lt $Toy.Calls.Length;$i++){ $l.Add([ProgramEntry]::new('Call',$i,$i+1)) }; $plan.Lists=[Collections.Generic.List[ProgramEntry][]]@(,$l) }
    $all=$plan.Encode(1,2); foreach($b in $all){ for([int]$i=0;$i -lt $b.Length;$i+=32){ if([BitConverter]::ToInt32($b,$i+4) -in 1,2){ [BitConverter]::GetBytes([uint32]5).CopyTo($b,$i); [BitConverter]::GetBytes([int]([BitConverter]::ToInt32($b,$i+8)+128)).CopyTo($b,$i+8) } } }; ,$all }
function Invoke-Toy($Toy,[uint32[]]$X){ foreach($c in $Toy.Todo){ for([int]$i=0;$i -lt 32*$c[4];$i++){ [long]$a=$X[$c[2]/4+$i]; $X[$c[1]/4+$i]=[uint32](($c[0] ? $a : 2*$a+$X[$c[3]/4+$i]) -band 0xFFFFFFFFL) } } }
function Test-Runner([string]$Name,[object[]]$Programs,[int[]]$Turns,[int]$Threads,[long]$Patience,[scriptblock]$Break,[string]$Expect,$Once,[switch]$Phone){
    $given=[IO.MemoryStream]::new(); $phases=for([int]$p=0;$p -lt $Programs.Length;$p++){ $at=[long[]]::new($Threads); $count=[int[]]::new($Threads); $lists=Get-ToyLists $Programs[$p] $Threads; for([int]$t=0;$t -lt $Threads;$t++){ $at[$t]=$given.Length; $count[$t]=$lists[$t].Length/32; $given.Write($lists[$t]) }; [StepPhase]::new($at,$count,$Turns[$p],$Programs[$p].Plan.Turn) }
    $set=@{Patience=$Patience;Emulate=!$Phone}; if($Once){ $alone=(Get-ToyLists $Once 1)[0]; $set.Once=[long[]]($given.Length,($alone.Length/32)); $given.Write($alone); $set.Matrix=$false; $set.Own=300 }; [byte[]]$lists=$given.ToArray(); [int]$tensors=24; [string[]]$names='mark','wait','tell','copy','mix'
    $k=[StepList]::new($Once ? 'whole' : 'mix'); if($Once){ $k.Label('mix') }; $k.Loop(0,3,'row'); $k.Load('vload',0,1,0); $k.Load('vload',1,2,0); $k.R3('vadd-w',0,0,0); $k.R3('vadd-w',0,0,1); $k.Store('vstore',0,0,0); foreach($r in 0..2){ $k.I('addi',$r,$r,128) }; $k.Op('endloop0'); $k.Op('return'); if($Once){ $set.More=$k.Steps.ToArray(); $set.MoreNames=@('mix') }
    $job=[StepRunner]::new($Threads,[StepPhase[]]@($phases),64,1024*$tensors,$set); if($Break){ & $Break $lists $job }
    [string]$ahead=$job.Check($names,$lists)
    $kernel=if(!$Once){ ,@(,$packets::Group($catalog,$step::FromTables($catalog,[object[]]$k.Steps.ToArray()),$option::Create(4,15,$true))) }else{ ,@() }; $all,$code=$job.Link($library,$catalog,$job.Job(),$names,$kernel,$lists)
    if($Phone){ $image=[byte[]]::new($code.Size); $got=[Collections.Generic.Dictionary[string,long]]::new(); foreach($one in 'qurt_thread_create','qurt_thread_join','qurt_thread_exit'){ $got.Add($one,0x20000+4*$got.Count) }
        $encoder::Encode($encoding,$all,$code,0L,$got,$image,0); Write-Digest "phone's job, $Name" $image; Write-Digest 'its lists' $lists; Write-Digest 'its text' ([Text.Encoding]::UTF8.GetBytes($job.Write()+$ahead)); return }
    # Tensors hold noise at first; they stand in the page, and the page comes back with them. QEMU's page for this processor is 64 KB; the job needs 128 bytes.
    $x=[uint32[]]::new(256*$tensors); $random2=[Random]::new(5); for([int]$i=0;$i -lt $x.Length;$i++){ $x[$i]=[uint32]$random2.NextInt64(4294967296L) }; $page=[byte[]]::new($job.Small+128); [Buffer]::BlockCopy($x,0,$page,$job.Head,4*$x.Length)
    $data=@([byte[]]::new(128),$lists,$page); $a=At $data; $clock=[Diagnostics.Stopwatch]::StartNew(); $run=Invoke-Kernel $null $data @($a[0],$a[1],0,0,0,$a[2]) ([StepRunner]::Image($library,$catalog,$all,$code)); [byte[]]$page=$run.Data[2]; [string]$said=[StepRunner]::Read($job.Write()).Explain($page,$lists)
    if($Once){ Invoke-Toy $Once $x }; for([int]$p=0;$p -lt $Programs.Length;$p++){ foreach($n in 1..$Turns[$p]){ Invoke-Toy $Programs[$p] $x } }; [int]$wrong=0; for([int]$i=0;$i -lt $x.Length;$i++){ if([BitConverter]::ToUInt32($page,$job.Head+4*$i) -ne $x[$i]){ $wrong++ } }
    [bool]$good=$Expect ? ($ahead -and $said -match $Expect -and $page[44] -eq 2) : (!$wrong -and !$ahead -and !$said); if(!$good){ $script:failed++ }
    '{0} {1}: {2} ({3:0.0} s)' -f ($good ? 'PASS' : 'FAIL'),$Name,($Expect ? "`n     ahead: $ahead`n     after: $($said.Replace("`n","`n            "))" : $wrong ? "$wrong numbers of $($x.Length) differ; $ahead $said" : 'every number the same'),$clock.Elapsed.TotalSeconds
}
if($Runner){
    $block=New-Toy 1 8 200; $single=New-Toy 2 1 150
    Test-Runner 'one thread' @($block) @(2) 1 0; Test-Runner 'six threads, three turns' @($block) @(3) 6 0; Test-Runner 'six threads that wait a limited time' @($block) @(3) 6 ([StepRunner]::Second)
    Test-Runner 'two turns of blocks of eight rows, then five of single rows' @($block,$single) @(2,5) 6 ([StepRunner]::Second); Test-Runner 'the same on one thread' @($block,$single) @(2,5) 1 ([StepRunner]::Second)
    Test-Runner 'something once, then two phases, with a routine of the model''s own' @($block,$single) @(2,5) 6 ([StepRunner]::Second) $null '' (New-Toy 3 4 40)
    # Thread 2 never says how far it is in the second phase. The others must leave, and the page must name it.
    Test-Runner 'a count that is never said' @($block,$single) @(2,5) 6 2000000 { param([byte[]]$lists,$job) $p=$job.Phases[1]; for([int]$i=0;$i -lt $p.Count[2];$i++){ [int]$at=$p.At[2]+32*$i; if([BitConverter]::ToInt32($lists,$at+4) -eq 2){ [byte[]]::new(12).CopyTo($lists,$at) } } } 'thread 2 had to say'
    if($Digest){ foreach($n in 1,2,6){ foreach($wait in 0L,[long][StepRunner]::Second){ Test-Runner "$n threads, patience $wait" @($block,$single) @(2,5) $n $wait -Phone; Test-Runner "$n threads, patience $wait, something once" @($block,$single) @(2,5) $n $wait $null '' (New-Toy 3 4 40) -Phone } } }
    if($script:failed){ throw "$($script:failed) checks of the runner failed." }; return
}
# --- Ternary weights: panels to 2 bits, sums of blocks times their steps, and the turn of 1,024 channels. All exact.
& {
$before=$script:groups; $script:groups=31; [int]$panels=6; $t=[byte[]]::new(8192*$panels); for([int]$i=0;$i -lt $t.Length;$i++){ $t[$i]=$random.Next(3) }; $p=[byte[]]::new(1792*$panels); $random.NextBytes($p); $want=[byte[]]::new(2048*$panels)
$of=[int[]]::new(64); for([int]$n=0;$n -lt 13;$n++){ for([int]$g=0;$g -lt 5;$g++){ [int]$x=[TernaryKernels]::Place($n,$g); if($x -ge 0){ $of[$x]=5*$n+$g+1 } } }; if($of -contains 0){ throw 'A weight has no place in a panel.' }
for([int]$q=0;$q -lt $panels;$q++){ $digit=[int[]]::new(8320); [Array]::Fill($digit,1)
    for([int]$v=0;$v -lt 16;$v++){ for([int]$b=0;$b -lt 128;$b++){ for([int]$j=0;$j -lt 4;$j++){ $w=[TernaryKernels]::Weight($v,$b,$j); [int]$z=$t[8192*$q+4096*$w[0]+128*$w[1]+$w[2]]; [int]$at=2048*$q+128*$v+$b; $want[$at]=$want[$at] -bor ((3,0,1)[$z] -shl (2*$j)); [int]$o=$of[4*$v+$j]-1; $digit[640*[Math]::Floor($o/5)+5*$b+$o%5]=$z } } }
    for([int]$n=0;$n -lt 13;$n++){ for([int]$b=0;$b -lt 128;$b++){ [int]$x=0; for([int]$g=0;$g -lt 5;$g++){ $x=3*$x+$digit[640*$n+5*$b+$g] }; $p[1792*$q+128*$n+$b]=[Math]::Ceiling(256*$x/243) } } }
$run=Invoke-Kernel ([TernaryKernels]::Unpack('k')) @($p,[byte[]]::new(2048*$panels),[byte[]]::new(128*$panels),[TernaryKernels]::Tables()) @(@(0,0),@(1,0),$panels,@(2,0),@(3,0))
[int]$worst=0; for([int]$i=0;$i -lt $want.Length;$i++){ $worst=[Math]::Max($worst,[Math]::Abs($want[$i]-$run.Data[1][$i])) }; for([int]$q=0;$q -lt $panels;$q++){ for([int]$i=0;$i -lt 128;$i++){ $worst=[Math]::Max($worst,[Math]::Abs($p[1792*$q+1664+$i]-$run.Data[2][128*$q+$i])) } }
Write-Worst 'ternary weights to 2 bits' $worst 0 $run (64*$panels) '128 weights'
[int]$blocks=24; $steps=[int16[]]::new(32*$blocks); for([int]$i=0;$i -lt $steps.Length;$i++){ $steps[$i]=$random.Next(-32768,32768) }; $lo=[byte[]]::new(2048*$blocks); $hi=[byte[]]::new(2048*$blocks); $y=[int[]]::new(2048); for([int]$i=0;$i -lt 2048;$i++){ $y[$i]=$random.Next() }; $sum=[long[]]$y
for([int]$b=0;$b -lt $blocks;$b++){ for([int]$r=0;$r -lt 64;$r++){ for([int]$o=0;$o -lt 32;$o++){ [int]$x=$random.Next(-32640,32641); [int]$at=2048*$b+128*($r -shr 2)+4*$o+($r -band 3); $lo[$at]=$x -band 255; $hi[$at]=($x -shr 8) -band 255; $sum[32*$r+$o]+=[long]$x*$steps[64*($b -shr 1)+2*$o+($b -band 1)] } } }
$twin=Invoke-Kernel ([TernaryKernels]::TwinSteps('k')) @((Get-Bytes $steps),[byte[]]::new(128*$blocks)) @(@(0,0),@(1,0),($blocks/2))
$run=Invoke-Kernel ([TernaryKernels]::AddSteps('k')) @($lo,$hi,$twin.Data[1],(Get-Bytes $y)) @(@(0,0),@(1,0),@(2,0),@(3,0),($blocks/4)); $got=Get-Ints $run.Data[3]; $worst=0; for([int]$i=0;$i -lt 2048;$i++){ if(($got[$i] -band 0xFFFFFFFFL) -ne ($sum[$i] -band 0xFFFFFFFFL)){ $worst++ } }
Write-Worst 'blocks times their steps' $worst 0 $run (32*$blocks) '64 sums'
$in=[int[]]::new(32768); for([int]$i=0;$i -lt $in.Length;$i++){ $in[$i]=$random.Next(-2097152,2097152) }; $y=[int[]]$in.Clone()
for([int]$h=1;$h -lt 1024;$h*=2){ for([int]$n=0;$n -lt 1024;$n++){ if($n -band $h){ continue }; for([int]$r=0;$r -lt 32;$r++){ [int]$a=$y[32*$n+$r]; [int]$b=$y[32*($n+$h)+$r]; $y[32*$n+$r]=$a+$b; $y[32*($n+$h)+$r]=$a-$b } } }
$run=Invoke-Kernel ([TernaryKernels]::Hadamard('k')) @(,(Get-Bytes $in)); $got=Get-Ints $run.Data[0]; $worst=0; for([int]$i=0;$i -lt $y.Length;$i++){ $worst=[Math]::Max($worst,[Math]::Abs([long]$got[$i]-$y[$i])) }
Write-Worst 'Hadamard, 1,024 channels' $worst 0 $run 1024 'vector'
# The same sums for one thread's 16 rows of the 64, from the matrix unit's output with low and high bytes by turns, and with steps of the size that Bonsai's have. The other rows stay as they are.
foreach($shape in @(4,0),@(40,16),@(48,48),@(136,32)){ [int]$blocks=$shape[0]; [int]$from=$shape[1]
$steps=[int16[]]::new(32*$blocks+64); for([int]$i=0;$i -lt 32*$blocks;$i++){ $steps[$i]=$blocks -eq 4 ? $random.Next(-32768,32768) : $random.Next(17000) }; $seed=[int[]]::new(32); for([int]$i=0;$i -lt 32;$i++){ $seed[$i]=$random.Next() }; $p=[byte[]]::new(4096*$blocks); $sum=[long[]]::new(2048)
for([int]$b=0;$b -lt $blocks;$b++){ for([int]$r=0;$r -lt 64;$r++){ for([int]$o=0;$o -lt 32;$o++){ [int]$x=$random.Next(-32640,32641); [int]$at=4096*$b+128*($r -shr 2)+4*$o+($r -band 3); $p[$at]=$x -band 255; $p[$at+2048]=($x -shr 8) -band 255; if(($r -shr 4) -eq ($from -shr 4)){ $sum[32*$r+$o]+=[long]$x*$steps[64*($b -shr 1)+2*$o+($b -band 1)] } } } }
for([int]$r=$from;$r -lt $from+16;$r++){ for([int]$o=0;$o -lt 32;$o++){ $sum[32*$r+$o]+=$seed[$o] } }
$run=Invoke-Kernel $null @($p,(Get-Bytes $steps),(Get-Bytes $seed),[byte[]]::new(8192)) @(@(0,(32*$from)),@(1,0),@(2,0),@(3,(128*$from)),$blocks,1) (Get-Code ([FoldKernels]::FoldPlanes('k')) -Plain); $got=Get-Ints $run.Data[3]; $worst=0; for([int]$i=0;$i -lt 2048;$i++){ if(($got[$i] -band 0xFFFFFFFFL) -ne ($sum[$i] -band 0xFFFFFFFFL)){ $worst++ } }
Write-Worst "a thread's fold, $blocks blocks" $worst 0 $run (8*$blocks) '64 sums'
$run=Invoke-Kernel $null @($p,(Get-Bytes $steps),(Get-Bytes $seed),[byte[]]::new(8192)) @(@(0,(32*$from)),@(1,0),@(2,0),@(3,0),$blocks,1,512) (Get-Code ([FoldKernels]::FoldPlanes('k',$true)) -Plain); $got=Get-Ints $run.Data[3]; $worst=0; for([int]$i=0;$i -lt 2048;$i++){ [long]$is=($i -band 127) -lt 32 ? $sum[32*($from+($i -shr 7))+($i -band 127)] : 0; if(($got[$i] -band 0xFFFFFFFFL) -ne ($is -band 0xFFFFFFFFL)){ $worst++ } }
Write-Worst "the same with its rows apart" $worst 0 $run (8*$blocks) '64 sums'
}
# Five tiles of eight blocks in one call are the five calls.
$p=[byte[]]::new(5*32768); $random.NextBytes($p); $steps=[byte[]]::new(5*640+128); $random.NextBytes($steps); $want=[byte[]]::new(16*640)
for([int]$t=0;$t -lt 5;$t++){ $run=Invoke-Kernel $null @($p,$steps,$want) @(@(0,(32768*$t+512)),@(1,(640*$t)),@(1,(640*$t+512)),@(2,(128*$t)),8,1,640) (Get-Code ([FoldKernels]::FoldPlanes('k',$true)) -Plain); $want=$run.Data[2] }
$run=Invoke-Kernel $null @($p,$steps,[byte[]]::new(16*640)) @(@(0,512),@(1,0),@(1,0),@(2,0),8,5,640) (Get-Code ([FoldKernels]::FoldTiles('k')) -Plain); [int]$worst=0; for([int]$i=0;$i -lt $want.Length;$i++){ if($want[$i] -ne $run.Data[2][$i]){ $worst++ } }; Write-Worst "a thread's fold of five tiles in one call" $worst 0 $run 320 '64 sums'
# The same going on from those sums: every one has to come out twice, modulo 2^32.
$first=Get-Ints $run.Data[2]; $run=Invoke-Kernel $null @($p,$steps,$run.Data[2]) @(@(0,512),@(1,0),@(1,0),@(2,0),8,5,640) (Get-Code ([FoldKernels]::FoldTilesOn('k')) -Plain); $on=Get-Ints $run.Data[2]; [int]$worst=0; for([int]$i=0;$i -lt $on.Length;$i++){ if((([long]2*$first[$i]-$on[$i]) -band 0xFFFFFFFFL) -ne 0){ $worst++ } }; Write-Worst 'the same fold, going on from sums that are there' $worst 0 $run 320 '64 sums'
# The same sums times a number of their row, added to what is there: within 1 of plain arithmetic. The rows' numbers lie as far apart as a model's do.
$steps=[byte[]]::new(5*640+128); for([int]$t=0;$t -lt 5;$t++){ for([int]$i=0;$i -lt 256;$i++){ [BitConverter]::GetBytes([int16]$random.Next(1500)).CopyTo($steps,640*$t+2*$i) }; for([int]$i=0;$i -lt 32;$i++){ [BitConverter]::GetBytes($random.Next(-1048576,1048576)).CopyTo($steps,640*$t+512+4*$i) } }
foreach($most in 0.002,0.4,1.9){ $of=[float[]]::new(16); for([int]$r=0;$r -lt 16;$r++){ $of[$r]=$most*($r -eq 5 ? 1 : 0.05+0.9*$random.NextDouble())/4 }; $ofBytes=[byte[]]::new(128); [Buffer]::BlockCopy($of,0,$ofBytes,0,64)
$table=Invoke-Kernel ([FoldKernels]::IntoScales('k')) @($ofBytes,[byte[]]::new(2176)) @(@(0,0),[BitConverter]::SingleToInt32Bits([float]4),@(1,0)); [int]$shift=[Numerics.BitOperations]::TrailingZeroCount([uint32](Get-Ints $table.Data[1])[512])+1
$sums=[byte[]]::new(16*640); for([int]$t=0;$t -lt 5;$t++){ $run=Invoke-Kernel $null @($p,$steps,$sums) @(@(0,(32768*$t+512)),@(1,(640*$t)),@(1,(640*$t+512)),@(2,(128*$t)),8,1,640) (Get-Code ([FoldKernels]::FoldPlanes('k',$true)) -Plain); $sums=$run.Data[2] }; $sums=Get-Ints $sums
$rowsOf=[int[]]::new(2560); for([int]$i=0;$i -lt 2560;$i++){ $rowsOf[$i]=$random.Next(-1000000,1000000) }
$run=Invoke-Kernel $null @($p,$steps,(Get-Bytes $rowsOf),$table.Data[1]) @(@(0,512),@(1,0),@(1,0),@(2,0),8,5,640,@(3,0),$shift) (Get-Code ([FoldKernels]::FoldInto('k')) -Plain); $got=Get-Ints $run.Data[2]; [double]$worst=0; for([int]$i=0;$i -lt 2560;$i++){ $worst=[Math]::Max($worst,[Math]::Abs($got[$i]-($rowsOf[$i]+4.0*[double]$of[[int][Math]::Floor($i/160)]*$sums[$i]))) }
Write-Worst "the five tiles' sums times up to $most, added to rows" $worst 1 $run 320 '64 sums' }
# One tile's sums over four and five pieces, each worth something else in each row
foreach($pieces in 4,5){
[byte[]]$planes=[byte[]]::new(32768*$pieces); $random.NextBytes($planes); for([int]$g=0;$g -lt 8*$pieces;$g++){ for([int]$i=2048;$i -lt 4096;$i++){ $planes[4096*$g+$i]=$random.Next(-63,64) -band 255 } }
$cs=[int16[]]::new(320*$pieces); $pieceSeed=[int[]]::new(32*$pieces); for([int]$i=0;$i -lt $cs.Length;$i++){ $cs[$i]=$random.Next(0,2200) }; $csBytes=Get-Bytes $cs; for([int]$n=0;$n -lt $pieces;$n++){ for([int]$o=0;$o -lt 32;$o++){ $pieceSeed[32*$n+$o]=$random.Next(-90000000,90000000); [BitConverter]::GetBytes($pieceSeed[32*$n+$o]).CopyTo($csBytes,640*$n+512+4*$o) } }
$worth=[float[]]::new(16*$pieces); for([int]$i=0;$i -lt $worth.Length;$i++){ $worth[$i]=[float]((0.39,0.02,0.0004,0.000003)[($i -band 15) -shr 2]*(1+9*$random.NextDouble())) }; $worthBytes=[byte[]]::new(4*$worth.Length); [Buffer]::BlockCopy($worth,0,$worthBytes,0,$worthBytes.Length)
$table=Invoke-Kernel ([FoldKernels]::PieceScales('k')) @($worthBytes,[byte[]]::new(2048*$pieces+2048)) @(@(0,0),[BitConverter]::SingleToInt32Bits([float]1),@(1,0),0,$pieces)
$xs=[int[]]::new(1024); for([int]$i=0;$i -lt 1024;$i++){ $xs[$i]=$random.Next(-1000000,1000000) }; $run=Invoke-Kernel $null @($planes,$csBytes,(Get-Bytes $xs),$table.Data[1]) @(@(0,512),@(1,0),0,@(2,0),0,0,256,@(3,0)) (Get-Code ([FoldKernels]::FoldPieces('k',$pieces))); $got=Get-Ints $run.Data[2]; [double]$worst=0
for([int]$r=0;$r -lt 16;$r++){ [double]$largest=0; for([int]$n=0;$n -lt $pieces;$n++){ $largest=[Math]::Max($largest,3e8*$worth[16*$n+$r]/32768) }; for([int]$o=0;$o -lt 32;$o++){ [double]$exact=$xs[64*$r+$o]; for([int]$n=0;$n -lt $pieces;$n++){ [long]$sum=$pieceSeed[32*$n+$o]; for([int]$g=0;$g -lt 8;$g++){ [int]$at=4096*(8*$n+$g)+512+128*($r -shr 2)+4*$o+($r -band 3); [int]$p16=$planes[$at]+256*$planes[$at+2048]; if($p16 -gt 32767){ $p16-=65536 }; $sum+=[long]$p16*$cs[320*$n+64*($g -shr 1)+2*$o+($g -band 1)] }; $exact+=[double]$worth[16*$n+$r]*$sum }; $worst=[Math]::Max($worst,([Math]::Abs($exact-$got[64*$r+$o])-$pieces)/[Math]::Max(1.0,$largest)) } }
Write-Worst "a tile's $pieces pieces, added to rows" $worst 1 $run $pieces '16 rows by 32 of a piece' }
# Sums that the matrix unit has added up over 1,024 inputs or a whole row, as three planes of bytes: four tiles for gate and up, in one span or five, and for down over four and five pieces
function New-Planes([int[]]$Sums){ $made=[byte[]]::new(6144*$Sums.Length/2048); for([int]$t=0;$t -lt $Sums.Length/2048;$t++){ for([int]$r=0;$r -lt 64;$r++){ for([int]$o=0;$o -lt 32;$o++){ [int]$v=$Sums[2048*$t+32*$r+$o]; [int]$at=6144*$t+128*($r -shr 2)+4*$o+($r -band 3); for([int]$b=0;$b -lt 3;$b++){ $made[$at+2048*$b]=($v -shr (8*$b)) -band 255 } } } }; ,$made }
foreach($spans in 1,5){ [int]$most=1305600/$spans; $sums=[int[]]::new(8192*$spans); for([int]$i=0;$i -lt $sums.Length;$i++){ $sums[$i]=$i -lt 64 ? ($i -band 1 ? -$most : $most) : $random.Next(-$most,$most+1) }
$cs=[int[]]::new(128*($spans+1)); for([int]$t=0;$t -lt 4;$t++){ for([int]$n=0;$n -le $spans;$n++){ for([int]$o=0;$o -lt 32;$o++){ $cs[32*($t*($spans+1)+$n)+$o]=$n -eq $spans ? $random.Next(-90000000,90000000) : $random.Next(20000,65536) } } }
$run=Invoke-Kernel ([SumKernels]::Spans('k',$spans,1024)) @((New-Planes $sums),(Get-Bytes $cs),[byte[]]::new(16384)) @(@(0,512),@(1,0),0,@(2,0),0,4); $got=Get-Ints $run.Data[2]; [double]$worst=0
for([int]$t=0;$t -lt 4;$t++){ for([int]$r=0;$r -lt 16;$r++){ for([int]$o=0;$o -lt 32;$o++){ [double]$exact=$cs[32*($t*($spans+1)+$spans)+$o]; for([int]$n=0;$n -lt $spans;$n++){ $exact+=[double]$sums[2048*($t*$spans+$n)+32*($r+16)+$o]*$cs[32*($t*($spans+1)+$n)+$o]/256 }; $worst=[Math]::Max($worst,[Math]::Abs($exact-$got[256*$r+32*$t+$o])) } } }
Write-Worst "long sums, $spans spans" $worst $spans $run 4 '16 rows by 32' }
foreach($pieces in 4,5){ $sums=[int[]]::new(8192*$pieces); for([int]$i=0;$i -lt $sums.Length;$i++){ $sums[$i]=$random.Next(-130000,130001) }; $cs=[int[]]::new(256*$pieces); for([int]$n=0;$n -lt 4*$pieces;$n++){ for([int]$o=0;$o -lt 32;$o++){ $cs[64*$n+$o]=$random.Next(20000,65536); $cs[64*$n+32+$o]=$random.Next(-9000000,9000000) } }
$worth=[float[]]::new(16*$pieces); for([int]$i=0;$i -lt $worth.Length;$i++){ $worth[$i]=[float]((0.39,0.02,0.0004,0.000003)[($i -band 15) -shr 2]*(1+9*$random.NextDouble())) }; $worthBytes=[byte[]]::new(4*$worth.Length); [Buffer]::BlockCopy($worth,0,$worthBytes,0,$worthBytes.Length)
$table=Invoke-Kernel ([FoldKernels]::PieceScales('k')) @($worthBytes,[byte[]]::new(2048*$pieces+2048)) @(@(0,0),[BitConverter]::SingleToInt32Bits([float]1),@(1,0),0,$pieces)
$xs=[int[]]::new(2048); for([int]$i=0;$i -lt 2048;$i++){ $xs[$i]=$random.Next(-1000000,1000000) }; $run=Invoke-Kernel ([SumKernels]::Pieces('k',$pieces,512)) @((New-Planes $sums),(Get-Bytes $cs),(Get-Bytes $xs),$table.Data[1]) @(@(0,512),@(1,0),0,@(2,0),0,4,0,@(3,0)); $got=Get-Ints $run.Data[2]; [double]$worst=0
for([int]$r=0;$r -lt 16;$r++){ [double]$largest=1; for([int]$n=0;$n -lt $pieces;$n++){ $largest=[Math]::Max($largest,3e7*$worth[16*$n+$r]/32768) }; for([int]$t=0;$t -lt 4;$t++){ for([int]$o=0;$o -lt 32;$o++){ [double]$exact=$xs[128*$r+32*$t+$o]; for([int]$n=0;$n -lt $pieces;$n++){ [int]$at=64*($t*$pieces+$n)+$o; $exact+=$worth[16*$n+$r]*([double]$sums[2048*($t*$pieces+$n)+32*($r+16)+$o]*$cs[$at]/256+$cs[$at+32]) }; $worst=[Math]::Max($worst,([Math]::Abs($exact-$got[128*$r+32*$t+$o])-4*$pieces)/$largest) } } }
Write-Worst "long sums of $pieces pieces, added to rows" $worst 1 $run (4*$pieces) '16 rows by 32 of a piece' }
# A filter down the rows and its SiLU for a tile's 128 rows of long sums, and the same without the filter, as its own rules say; and how near that is to SiLU of the real numbers
function New-RowPlanes([int[]]$Sums){ [int]$rows=$Sums.Length/32; $made=[byte[]]::new(96*$rows); for([int]$r=0;$r -lt $rows;$r++){ for([int]$o=0;$o -lt 32;$o++){ [int]$at=128*($r -shr 2)+4*$o+($r -band 3); for([int]$b=0;$b -lt 3;$b++){ $made[$at+32*$rows*$b]=($Sums[32*$r+$o] -shr (8*$b)) -band 255 } } }; ,$made }
& { $random=[Random]::new(89); foreach($taps in $true,$false){ foreach($size_ in 3.0,0.2,0){ [bool]$bend=$size_ -ne 0; if(!$bend){ $size_=1.0 }
$sums=[int[]]::new(4096); for([int]$i=0;$i -lt 4096;$i++){ $sums[$i]=[int](140000*(Get-Normal)) }; $tile=[int[]]::new(192); $before=[int[]]::new(96); $worth=[float[]]::new(128); $w=[double[]]::new(128)
for([int]$o=0;$o -lt 32;$o++){ $tile[$o]=$random.Next(9000,65536); $tile[32+$o]=256*$random.Next(-90000,90001); foreach($q in 0..3){ [int]$v=$random.Next(-32767,32768); $w[32*$q+$o]=$v/16384.0; $tile[64+32*$q+$o]=$v -shl 16 } }
for([int]$r=0;$r -lt 128;$r++){ $worth[$r]=[float]($size_*(0.2+0.8*$random.NextDouble())) }; for([int]$i=0;$i -lt 96;$i++){ $before[$i]=$random.Next(-30000000,30000000) }
$worthBytes=[byte[]]::new(512); [Buffer]::BlockCopy($worth,0,$worthBytes,0,512); $given=[byte[]]::new(17152); $silu=[GateKernels]::SiluTable(); $silu.CopyTo($given,0); [float]$one=[float]6e-8; [int]$exponent=$taps ? 1 : 0
$table=Invoke-Kernel ([TapKernels]::Scales('k')) @($worthBytes,$given) @(@(0,0),[BitConverter]::SingleToInt32Bits($one),@(1,0),$exponent,-24,128,-22); $record=$table.Data[1]; $factors=[int[]]::new(4096); [Buffer]::BlockCopy($record,768,$factors,0,16384)
$top=($worth|Measure-Object -Maximum).Maximum*[double]$one; $unit=[Math]::Max(1+[Math]::Floor([Math]::Log2($top)),-23-$exponent); [double]$gOne=[Math]::ScaleB(1,$unit+$exponent)
$run=Invoke-Kernel $null @((New-RowPlanes $sums),(Get-Bytes $tile),$record,[byte[]]::new(65536),(Get-Bytes $before)) @(@(0,0),@(1,0),@(2,0),@(3,0),@(4,0),2,4096) (Get-Code ([TapKernels]::Tile('k',$taps,$bend,512)) -Plain); $got=Get-Ints $run.Data[3]; $last=Get-Ints $run.Data[4]
[int]$kept=$unit+22; $m=[long[]]::new(4192); $real=[double[]]::new(4192); for([int]$i=0;$i -lt 96;$i++){ $m[$i]=$kept -lt 0 ? [long]$before[$i] -shl -$kept : $before[$i] -shr $kept; $real[$i]=[Math]::ScaleB($before[$i],-22) }
for([int]$r=0;$r -lt 128;$r++){ for([int]$o=0;$o -lt 32;$o++){ [long]$v=256L*$sums[32*$r+$o]+$tile[32+$o]; $m[96+32*$r+$o]=((($v*$tile[$o]) -shr 16)*$factors[32*$r]) -shr 16; $real[96+32*$r+$o]=$v*[double]$tile[$o]/65536*$worth[$r]*$one } }
[double]$worst=0;[double]$signal=0;[double]$noise=0; $f0,$limit,$p,$null,$up=@(512,640,392,396,400).ForEach({ [BitConverter]::ToInt32($record,$_) })
for([int]$r=0;$r -lt 128;$r++){ for([int]$o=0;$o -lt 32;$o++){
    [long]$g=0;[double]$x=0; if($taps){ for([int]$q=0;$q -lt 4;$q++){ $g+=(($m[32*($r+$q)+$o]*($tile[64+32*$q+$o] -shr 16)) + 16384) -shr 15; $x+=$real[32*($r+$q)+$o]*$w[32*$q+$o] } }else{ $g=$m[96+32*$r+$o]; $x=$real[96+32*$r+$o] }
    [long]$size=[Math]::Abs($g); [long]$t=[Math]::Min(($size*($f0 -shr 16)+16384) -shr 15,$limit); [int]$piece=(($t -shl $p) -shr 24) -band 255; [int]$f=(($t -shl ($p+7)) -shr 16) -band 32767
    $at=$piece -lt 32 ? 4*$piece : 4*($piece-32)+2; $a,$b,$c=@(0,128,256).ForEach({ [int][BitConverter]::ToInt16($silu,$_+$at) }); $rise=$b+(($f*$c+16384) -shr 15); $reach=[Math]::Min(32767,$a+(($f*$rise+16384) -shr 15))
    [long]$part=$bend ? ($r -band 1) ? ($size*$reach+16384) -shr 15 : 2*(($size*$reach) -shr 16) : $g; $worst=[Math]::Max($worst,[Math]::Abs((($g+$part) -shl $up)-$got[128*$r+$o]))
    [double]$exact=$bend ? $x/(1+[Math]::Exp(-$x)) : $x; $signal+=$exact*$exact; $noise+=[Math]::Pow($exact-[Math]::ScaleB($got[128*$r+$o],-24),2)
} }; if($taps){ for([int]$i=0;$i -lt 96;$i++){ $worst=[Math]::Max($worst,[Math]::Abs($m[4096+$i]-$last[$i])) } }; $worst=[Math]::Max($worst,[Math]::Abs($unit+$exponent+23-$up))
Write-Worst "a tile's rows$($taps ? ', filtered' : '')$($bend ? ', and SiLU' : '')" $worst 0 $run 128 '32 numbers'; Write-Result '  against the real numbers' $signal $noise 65 $run 128 '32 numbers' }} }
$before63=$script:groups; $script:groups=63
# RowShort: 1,024 numbers to codes in 16 bits, against the transform in double precision. Like noise, like a product of gate and up, one number alone, all alike, small ones and nothing. At most 0.6 of a step off, where rounding alone is 0.5.
$short=Get-Code ([ShortKernels]::RowShort('k')); foreach($kind in 'noise','products','one','alike','small','nothing'){
    $xs=[int[]]::new(1024); for([int]$i=0;$i -lt 1024;$i++){ [double]$one=0; for([int]$n=0;$n -lt 12;$n++){ $one+=$random.NextDouble() }; $one-=6; $xs[$i]=switch($kind){ 'noise' { [int](100000000*$one) } 'products' { [int](30000000*$one*[Math]::Max(-0.2,$random.NextDouble()*4-2.8)) } 'one' { $i -eq 300 ? 900000000 : [int](100000*$one) } 'alike' { 500000000+[int](100000*$one) } 'small' { [int](20*$one) } 'nothing' { 0 } } }
    $ys=[double[]]::new(1024); for([int]$i=0;$i -lt 1024;$i++){ $ys[$i]=$xs[$i]/32.0 }; for([int]$half=1;$half -lt 1024;$half*=2){ for([int]$from=0;$from -lt 1024;$from+=2*$half){ for([int]$i=$from;$i -lt $from+$half;$i++){ [double]$a=$ys[$i];[double]$b=$ys[$i+$half];$ys[$i]=$a+$b;$ys[$i+$half]=$a-$b } } }
    $run=Invoke-Kernel $null @((Get-Bytes $xs),[byte[]]::new(128),[byte[]]::new(1024),[byte[]]::new(2176),[ShortKernels]::Table()) @(@(0,0),[BitConverter]::SingleToInt32Bits([float]1),@(1,0),@(2,0),@(3,0),@(4,0)) $short
    [double]$worth=[BitConverter]::ToSingle($run.Data[1],0); [double]$worst=0; [double]$most=0; for([int]$at=0;$at -lt 1024;$at++){ [int]$code=$run.Data[2][$at]; if($code -gt 127){ $code-=256 }; $most=[Math]::Max($most,[Math]::Abs($code)); $worst=[Math]::Max($worst,[Math]::Abs($ys[128*($at -shr 7)+[ShortKernels]::Column($at -band 127)]-$code*$worth)/$worth) }
    Write-Worst "a row of 1,024 in 16 bits, $kind (largest code $most)" $worst 0.6 $run 1 'row' }
# TurnKernels: the same transform as 1,024 multiplies of the matrix unit, its tables and its table of outputs taken byte by byte as the unit does. Four rows of different kinds, and the step that Split says each has. Codes that the unit cuts off at 127 count as what they are: 127 at least.
$turnCode=Get-Code ([TurnKernels]::Split('k')); $turnWeights=[TurnKernels]::Weights(); $turnOut=[TurnKernels]::Outputs()
$run=Invoke-Kernel ([TurnKernels]::Tables('k')) @([byte[]]::new(16896),[byte[]]::new(512)) @(@(0,0),@(1,0)); [byte[]]$both=$turnWeights+$turnOut; [int]$wrong=0; for([int]$i=0;$i -lt 16896;$i++){ if($run.Data[0][$i] -ne $both[$i]){ $wrong++ } }; Write-Worst 'bytes wrong in the matrix unit''s tables for a row of 1,024' $wrong 0 $run 1 'set'
foreach($kinds in @('noise','one','products','small'),@('nothing','products','noise','alike')){
    $xs=[int[]]::new(4096); foreach($r in 0..3){ for([int]$i=0;$i -lt 1024;$i++){ [double]$one=0; for([int]$n=0;$n -lt 12;$n++){ $one+=$random.NextDouble() }; $one-=6; $xs[1024*$r+$i]=switch($kinds[$r]){ 'noise' { [int](900000*$one*($i -lt 512 ? 1 : 2)) } 'products' { [int](300000*$one*[Math]::Max(-0.2,$random.NextDouble()*4-2.8)) } 'one' { $i -eq 300 ? 60000000 : [int](10000*$one) } 'alike' { 5000000+[int](1000*$one) } 'small' { [int](9000*$one) } 'nothing' { 0 } } } }
    $units=[byte[]]::new(16); foreach($r in 0..3){ [BitConverter]::GetBytes([float]1).CopyTo($units,4*$r) }
    $run=Invoke-Kernel $null @((Get-Bytes $xs),[byte[]]::new(131072),[byte[]]::new(512),$units,[byte[]]::new(16)) @(@(0,0),@(1,0),@(2,0),@(3,0),@(4,0)) $turnCode; $planes=$run.Data[1]
    foreach($r in 0..3){
        $ys=[double[]]::new(1024); for([int]$i=0;$i -lt 1024;$i++){ $ys[$i]=$xs[1024*$r+$i]/32.0 }; for([int]$half=1;$half -lt 1024;$half*=2){ for([int]$from=0;$from -lt 1024;$from+=2*$half){ for([int]$i=$from;$i -lt $from+$half;$i++){ [double]$a=$ys[$i];[double]$b=$ys[$i+$half];$ys[$i]=$a+$b;$ys[$i+$half]=$a-$b } } }
        [double]$worth=[BitConverter]::ToSingle($run.Data[4],4*$r); [double]$worst=0; [int]$most=0
        foreach($k in 0..1023){ if($k -gt 40 -and $k%7){ continue }; [int]$t=$k -shr 5; [int]$o=$k -band 31; [double]$true_=$ys[($k -band -128)+[ShortKernels]::Column($k -band 127)]; [int]$sum=0
            for([int]$in=0;$in -lt 64;$in++){ [int]$m=$in -shr 2; [int]$at=8192*([TurnKernels]::Ones(($t -shr 1) -band $m) -band 1)+2048*($in -band 3)+1024*($t -band 1); [int]$from=2048*$in; for([int]$i=0;$i -lt 32;$i++){ [int]$w=$turnWeights[$at+128*($i -shr 2)+4*$o+($i -band 3)]; if($w -gt 127){ $w-=256 }; $sum+=$w*$planes[$from+4*$i+$r] } }
            [int]$table=$t ? 256 : 0; [int]$code=[Math]::Clamp(($sum+[BitConverter]::ToInt32($turnOut,$table+128+4*$o)) -shr (24-([BitConverter]::ToInt32($turnOut,$table+4*$o) -shr 10)),0,255)-128; $most=[Math]::Max($most,[Math]::Abs($code)); if([Math]::Abs($code) -ge 127 -and [Math]::Abs($true_) -ge 126*$worth -and $code*$true_ -gt 0){ continue }; $worst=[Math]::Max($worst,[Math]::Abs($true_-$code*$worth)/$worth) }
        Write-Worst "a row of 1,024 on the matrix unit, $($kinds[$r]) (largest code $most)" $worst 0.75 $run 4 'row'
        if($kinds[$r] -ne 'nothing'){ [double]$all=0; foreach($y in $ys){ $all+=$y*$y }; Write-Worst "  what a code is worth there, against a 32nd of the root mean square" ([Math]::Abs($worth*32/[Math]::Sqrt($all/1024)-1)) 0.01 $run 4 'row' }
    } }
# Sums in 16 bits, two planes of bytes: down's pieces added to x, and SiLU of gate times up, against double precision from where a sum has been rounded to 16 bits with its output's scale
function Get-Rests([int]$Outputs){ $x=[int[]]::new($Outputs); for([int]$i=0;$i -lt $Outputs;$i++){ $x[$i]=$i -eq 0 ? 32767 : $random.Next(16384,32768) }; ,$x }
function New-Halves2([int[]]$Numbers){ $made=[byte[]]::new(4096*$Numbers.Length/2048); for([int]$t=0;$t -lt $Numbers.Length/2048;$t++){ for([int]$r=0;$r -lt 64;$r++){ for([int]$o=0;$o -lt 32;$o++){ [int]$v=$Numbers[2048*$t+32*$r+$o]+32768; [int]$at=4096*$t+128*($r -shr 2)+4*$o+($r -band 3); $made[$at]=$v -band 255; $made[$at+2048]=$v -shr 8 } } }; ,$made }
foreach($case in @(4,1),@(5,1),@(5,100000)){ $pieces,$large=$case; $ns=[int[]]::new(4096*$pieces); for([int]$i=0;$i -lt $ns.Length;$i++){ $ns[$i]=$i -lt 2048 ? ($i -band 1 ? -32768 : 32767) : $random.Next(-32768,32768) }
$worths=[float[]]::new(16*$pieces); for([int]$i=0;$i -lt $worths.Length;$i++){ $worths[$i]=[float](0.39*$large*(1+2*$random.NextDouble())) }; $worthsBytes=[byte[]]::new(4*$worths.Length); [Buffer]::BlockCopy($worths,0,$worthsBytes,0,$worthsBytes.Length)
$whole=Invoke-Kernel ([HalfKernels]::Whole('k')) @($worthsBytes,[byte[]]::new(256)) @(@(0,0),[BitConverter]::SingleToInt32Bits([float]1),@(1,0),12,$pieces,31,@(1,192),-15); [int]$shifted=[BitConverter]::ToInt32($whole.Data[1],192); [double]$worst=0
for([int]$n=0;$n -lt $pieces;$n++){ for([int]$r=0;$r -lt 16;$r++){ [int]$at=8*($pieces*($r -shr 2)+$n)+2*((0,2,1,3)[$r -band 3]); $worst=[Math]::Max($worst,[Math]::Abs([BitConverter]::ToInt16($whole.Data[1],$at)-[Math]::ScaleB([double]$worths[16*$n+$r],$shifted))) } }
Write-Worst "what 16 rows of $pieces pieces are multiplied by, as whole numbers" $worst 0.51 $whole $pieces 'piece'
$xs=[int[]]::new(1024); for([int]$i=0;$i -lt 1024;$i++){ $xs[$i]=$random.Next(-1000000,1000000) }; if($large -gt 1){ for([int]$i=0;$i -lt $ns.Length;$i++){ $ns[$i]=$ns[$i] -shr 7 } }; $rests=Get-Rests 64; $twice=[int[]]$rests.ForEach({ 65537*$_ }); $finer=[int[]]::new(64); for([int]$i=0;$i -lt 64;$i++){ $finer[$i]=$random.Next(0,8) }; $run=Invoke-Kernel ([HalfKernels]::Add('k',$pieces,2,256)) @((New-Halves2 $ns),$whole.Data[1],(Get-Bytes $xs),(Get-Bytes $finer),(Get-Bytes $twice)) @(@(0,512),@(1,0),@(4,0),@(2,0),0,0,$shifted,@(3,0)); $got=Get-Ints $run.Data[2]; [double]$worst=0
for([int]$r=0;$r -lt 16;$r++){ for([int]$t=0;$t -lt 2;$t++){ for([int]$o=0;$o -lt 32;$o++){ [double]$exact=$xs[64*$r+32*$t+$o]; for([int]$n=0;$n -lt $pieces;$n++){ $exact+=[Math]::ScaleB([double]$worths[16*$n+$r]*[Math]::Floor($ns[2048*($t*$pieces+$n)+32*($r+16)+$o]*$rests[32*$t+$o]/32768.0+0.5),-$finer[32*$t+$o]) }; $worst=[Math]::Max($worst,([Math]::Abs($exact-$got[64*$r+32*$t+$o])-1)/([Math]::ScaleB(1.0,-$finer[32*$t+$o])*$large*$pieces*($large -gt 1 ? 256 : 32768)*1.2/4096)) } } }
Write-Worst "16-bit sums of $pieces pieces$($large -gt 1 ? ', worth much' : ''), added to rows" $worst 1 $run (2*$pieces) '16 rows by 32 of a piece' }
$gs=[int[]]::new(16384); for([int]$i=0;$i -lt 16384;$i++){ $gs[$i]=$i -lt 8 ? (-32768,32767,0,1,-1,16384,-16384,2)[$i] : ($i -lt 8192 ? [Math]::Clamp([int](3000*(Get-Normal)),-32768,32767) : $random.Next(-32768,32768)) }
$unit=[float[]]::new(16); for([int]$r=0;$r -lt 16;$r++){ $unit[$r]=[float]((0.0003,0.001,0.00002,0.004)[$r -shr 2]*(1+$random.NextDouble())) }; $unitBytes=[byte[]]::new(64); [Buffer]::BlockCopy($unit,0,$unitBytes,0,64)
$whole=Invoke-Kernel ([HalfKernels]::Units('k')) @($unitBytes,[byte[]]::new(128)) @(@(0,0),[BitConverter]::SingleToInt32Bits([float]1024),@(1,0))
$rests=Get-Rests 256; $twice=[int[]]$rests.ForEach({ 65537*$_ }); $run=Invoke-Kernel ([HalfKernels]::Silu('k',512)) @((New-Halves2 $gs),$whole.Data[1],[HalfKernels]::SiluTable(),[byte[]]::new(8192),(Get-Bytes $twice)) @(@(0,0),@(1,0),@(2,0),@(3,0),0,@(4,0)); $got=Get-Ints $run.Data[3]; [double]$worst=0
for([int]$r=0;$r -lt 16;$r++){ for([int]$c=0;$c -lt 128;$c++){ [int]$n=2048*($c -shr 5)+32*$r+($c -band 31); [double]$whole_=[Math]::Round($gs[$n]*$rests[$c]/32768.0); [double]$g=$whole_*[double]$unit[$r]; [double]$tall=$whole_/(1+[Math]::Exp(-$g)); [double]$u=[Math]::Round($gs[8192+$n]*$rests[128+$c]/32768.0); $worst=[Math]::Max($worst,([Math]::Abs($tall*$u-$got[128*$r+$c])/[Math]::Max(1.0,[Math]::Abs($u))-1)/[Math]::Max(1.0,[Math]::Abs([double]$gs[$n])*0.0005)) } }
Write-Worst 'SiLU of a 16-bit sum times another' $worst 1 $run 16 'row of 128'
$script:groups=$before63
# Rows of int16 by columns of int16 on the matrix unit's stand-in: 64 queries of 256 by 64 keys, as scores; 64 rows of shares by 64 positions' values, as reads. Exact, modulo 2^32.
$pairRandom=[Random]::new(7); function New-Halves([int]$count,[int]$least,[int]$most){ $made=[int16[]]::new($count); for([int]$i=0;$i -lt $count;$i++){ $made[$i]=$pairRandom.Next($least,$most+1) }; if($count -gt 300){ for([int]$i=0;$i -lt 256;$i++){ $made[$i]=$i -band 1 ? $least : $most } }; ,$made }
function Invoke-Product([byte[]]$Rows,[byte[]]$By,[int[]]$From,[int[]]$At,[int]$RowPlane,[int]$ByPlane,[bool]$Long){ $memory=[byte[]]::new(2097152); $Rows.CopyTo($memory,0); $By.CopyTo($memory,524288); [PairKernels]::Columns().CopyTo($memory,1048576); $unit=[MatrixUnit]::new($memory); $null=$unit.Call($catalog,$step::FromTables($catalog,[object[]][PairKernels]::Product('p',$From,$At,$RowPlane,$ByPlane,$Long)),[long[]]@(0,524288,1572864,1048576)); ,$memory[1572864..1609727] }
$asks=New-Halves 16384 -32640 32639; $kept=New-Halves 16384 -32768 32639
$run=Invoke-Kernel ([PairKernels]::Quads('k')) @((Get-Bytes $asks),[byte[]]::new(32768)) @(@(0,0),512,@(1,0),16384,4,16,0x00800080,0x80008000L); $rowTiles=$run.Data[1]; Write-Worst 'four rows of 256 to bytes' 0 0 $run 16 'four rows'
$halfPanels=[byte[]]::new(32768); foreach($half in 0,1){ $run=Invoke-Kernel ([PairKernels]::Columns32('k')) @((Get-Bytes ([int16[]]$kept[(8192*$half)..(8192*$half+8191)])),$halfPanels) @(@(0,0),@(1,(1024*$half)),512,16384); $halfPanels=$run.Data[1] }; Write-Worst '32 columns of 256 to half panels' 0 0 $run 32 'column'
$less=[byte[]]::new(256); foreach($half in 0,1){ $run=Invoke-Kernel ([PairKernels]::Less('k')) @($halfPanels,$less) @(@(0,(1024*$half)),16384,8,@(1,(128*$half))); $less=$run.Data[1] }; Write-Worst 'what 32 columns take off' 0 0 $run 32 'column'
$tiles=Invoke-Product $rowTiles $halfPanels (0..7).ForEach({ 2048*$_ }) (0..7).ForEach({ 2048*$_ }) 16384 16384
$run=Invoke-Kernel ([PairKernels]::Join('k')) @($tiles,[byte[]]::new(16384),$less) @(@(0,0),@(1,0),256,@(2,0),2,16,128); $got=Get-Ints $run.Data[1]; [int]$wrong=0
for([int]$r=0;$r -lt 64;$r++){ for([int]$o=0;$o -lt 64;$o++){ [long]$sum=0; for([int]$i=0;$i -lt 256;$i++){ $sum+=[long]$asks[256*$r+$i]*$kept[256*$o+$i] }; if(($got[64*$r+$o] -band 0xFFFFFFFFL) -ne ($sum -band 0xFFFFFFFFL)){ $wrong++ } } }; Write-Worst '64 rows by 64 columns of 256, joined' $wrong 0 $run 64 '64 sums'
$shares=New-Halves 4096 0 32767; $unitOf=[float[]]@(0.7,0.01,0.33,0.999); $wide=[int[]]::new(16384); for([int]$i=0;$i -lt 16384;$i++){ $wide[$i]=$pairRandom.Next(-40000,40000) }
$run=Invoke-Kernel ([PairKernels]::Quads('k')) @((Get-Bytes $shares),[byte[]]::new(8192)) @(@(0,0),128,@(1,0),4096,1,16,0,0); $rowTiles=$run.Data[1]; $halfPanels=[byte[]]::new(32768); $unitBytes=[byte[]]::new(128); [Buffer]::BlockCopy($unitOf,0,$unitBytes,0,16)
for([int]$q=0;$q -lt 16;$q++){ $run=Invoke-Kernel ([PairKernels]::Inputs4('k')) @((Get-Bytes ([int[]]$wide[(1024*$q)..(1024*$q+1023)])),$halfPanels,$unitBytes) @(@(0,0),1024,@(1,(2048*($q -shr 3)+128*($q -band 7))),16384,4,@(2,0)); $halfPanels=$run.Data[1] }; [double]$worst=0; $there=[int[]]::new(16384)
for([int]$q=0;$q -lt 64;$q++){ for([int]$o=0;$o -lt 256;$o++){ [int]$at=2048*($q -shr 5)+4096*($o -shr 6)+1024*(($o -shr 5) -band 1)+128*(($q -band 31) -shr 2)+4*($o -band 31)+($q -band 3); $there[256*$q+$o]=256*[int](($halfPanels[16384+$at] -bxor 128)-128)+(($halfPanels[$at] -bxor 128)-128); $worst=[Math]::Max($worst,[Math]::Abs($there[256*$q+$o]-[Math]::Clamp([double]$wide[256*$q+$o]*$unitOf[$q -band 3],-32768.0,32639.0))) } }; Write-Worst 'four rows of int32 into panels' $worst 1 $run 4 'row'
[int]$wrong=0; $offsets=[byte[]]::new(128); for([int]$i=0;$i -lt 32;$i++){ [BitConverter]::GetBytes([int]-8388608).CopyTo($offsets,4*$i) }; foreach($set in 0,3){
$tiles=Invoke-Product $rowTiles $halfPanels @(0,2048) @((4096*$set),(4096*$set+2048)) 4096 16384; $run=Invoke-Kernel ([PairKernels]::Join('k')) @($tiles,[byte[]]::new(16384),$offsets) @(@(0,0),@(1,0),256,@(2,0),2,16,0); $got=Get-Ints $run.Data[1]
# a vector's shares are of positions 0, 32, 1, 33, ...
for([int]$r=0;$r -lt 64;$r++){ for([int]$o=0;$o -lt 64;$o++){ [long]$sum=0; for([int]$at_=0;$at_ -lt 64;$at_++){ $sum+=[long]$shares[64*$r+2*($at_ -band 31)+($at_ -shr 5)]*$there[256*$at_+64*$set+$o] }; if(($got[64*$r+$o] -band 0xFFFFFFFFL) -ne ($sum -band 0xFFFFFFFFL)){ $wrong++ } } } }; Write-Worst '64 rows of shares by 64 positions by 128 of their outputs' $wrong 0 $run 64 '64 sums'
# The same with rows of 24 bits: 64 of them by 64 columns of 64
$longs=[int[]]::new(4096); for([int]$i=0;$i -lt 4096;$i++){ $longs[$i]=$i -lt 128 ? ($i -band 1 ? -8421504 : 8355711) : $pairRandom.Next(-8421504,8355712) }; $halves=[int16[]]::new(16384); for([int]$i=0;$i -lt 16384;$i++){ if(($i -band 255) -lt 64){ $halves[$i]=$i -band 1 ? 32639 : ($i -lt 1024 ? -32768 : $pairRandom.Next(-32768,32640)) } }
$run=Invoke-Kernel ([PairKernels]::Quads24('k')) @((Get-Bytes $longs),[byte[]]::new(12288)) @(@(0,0),256,@(1,0),4096,1,16); $rowTiles=$run.Data[1]; Write-Worst 'four rows of 64 numbers of 24 bits to bytes' 0 0 $run 16 'four rows'
$halfPanels=[byte[]]::new(32768); foreach($half in 0,1){ $run=Invoke-Kernel ([PairKernels]::Columns32('k')) @((Get-Bytes ([int16[]]$halves[(8192*$half)..(8192*$half+8191)])),$halfPanels) @(@(0,0),@(1,(1024*$half)),512,16384); $halfPanels=$run.Data[1] }
$less=[byte[]]::new(256); foreach($half in 0,1){ $run=Invoke-Kernel ([PairKernels]::Less('k',$true)) @($halfPanels,$less) @(@(0,(1024*$half)),16384,2,@(1,(128*$half))); $less=$run.Data[1] }
$tiles=Invoke-Product $rowTiles $halfPanels @(0,2048) @(0,2048) 4096 16384 $true; $run=Invoke-Kernel ([PairKernels]::Join('k',$true)) @($tiles,[byte[]]::new(16384),$less) @(@(0,0),@(1,0),256,@(2,0),2,16,128); $got=Get-Ints $run.Data[1]; [int]$wrong=0
for([int]$r=0;$r -lt 64;$r++){ for([int]$o=0;$o -lt 64;$o++){ [long]$sum=0; for([int]$i=0;$i -lt 64;$i++){ $sum+=[long]$longs[64*$r+$i]*$halves[256*$o+$i] }; if(($got[64*$r+$o] -band 0xFFFFFFFFL) -ne ($sum -band 0xFFFFFFFFL)){ $wrong++ } } }; Write-Worst '64 rows of 24 bits by 64 columns of 64, joined' $wrong 0 $run 64 '64 sums'
# One row times a tile of a ternary matrix: the vector unit straight from the 2-bit weights, and the fold behind the matrix unit when only its first four rows hold anything.
foreach($blocks in 4,40,136){
[int]$rowWidth=128*$blocks; $rowBytes=[byte[]]::new($rowWidth); $rowOf=[int[]]::new($rowWidth); for([int]$i=0;$i -lt $rowWidth;$i++){ $rowOf[$i]=$blocks -eq 4 ? 127*(1-2*$random.Next(2)) : $random.Next(-127,128); $rowBytes[$i]=$rowOf[$i] -band 255 }
$steps=[int16[]]::new(32*$blocks+64); for([int]$i=0;$i -lt 32*$blocks;$i++){ $steps[$i]=$blocks -eq 4 ? $random.Next(-32768,32768) : $random.Next(17000) }; $packedOf=[byte[]]::new(1024*$blocks); $p=[byte[]]::new(4096*$blocks); $rowSum=[long[]]::new(32); $offOf=[long[]]::new(32); $partOf=[int[]]::new(32); $shiftOf=[int[]]::new(32)
for([int]$b=0;$b -lt $blocks;$b++){ [Array]::Clear($partOf); [Array]::Clear($shiftOf)
    for([int]$v=0;$v -lt 8;$v++){ for([int]$byteAt=0;$byteAt -lt 128;$byteAt++){ [int]$byteOf=0; for([int]$j=0;$j -lt 4;$j++){ $placeOf=[TernaryKernels]::Weight($v,$byteAt,$j); [int]$weightOf=$blocks -eq 4 ? $random.Next(-2,2) : $random.Next(-1,2); $byteOf=$byteOf -bor (($weightOf -band 3) -shl (2*$j)); $partOf[$placeOf[1]]+=$weightOf*$rowOf[128*$b+$placeOf[2]]; $shiftOf[$placeOf[1]]+=128*$weightOf }; $packedOf[1024*$b+128*$v+$byteAt]=$byteOf } }
    for([int]$o=0;$o -lt 32;$o++){ [long]$stepOf=$steps[64*($b -shr 1)+2*$o+($b -band 1)]; $rowSum[$o]+=$stepOf*$partOf[$o]; $offOf[$o]-=$stepOf*$shiftOf[$o]; [int]$planeIs=$partOf[$o]+$shiftOf[$o]; $p[4096*$b+4*$o]=$planeIs -band 255; $p[4096*$b+2048+4*$o]=($planeIs -shr 8) -band 255 } }
$totals=Invoke-Kernel $null @($rowBytes,[byte[]]::new(64*$blocks)) @(@(0,0),@(1,0),($blocks/2)) (Get-Code ([OneRowKernels]::RowSums('k')))
$run=Invoke-Kernel $null @($packedOf,$rowBytes,$totals.Data[1],(Get-Bytes $steps),[byte[]]::new(128)) @(@(0,0),@(1,0),@(2,0),@(3,0),($blocks/2),@(4,0)) (Get-Code ([OneRowKernels]::RowTile('k')) -Plain); $got=Get-Ints $run.Data[4]; $worst=0; for([int]$o=0;$o -lt 32;$o++){ if(($got[$o] -band 0xFFFFFFFFL) -ne ($rowSum[$o] -band 0xFFFFFFFFL)){ $worst++ } }
Write-Worst "one row times 32 outputs, $blocks blocks" $worst 0 $run $blocks '4,096 weights'
Write-Worst '  twice the sums of its inputs, once a row' 0 0 $totals $blocks '128 inputs'
if($blocks -ne 4){ $seed=[int[]]::new(32); for([int]$o=0;$o -lt 32;$o++){ $seed[$o]=[int]$offOf[$o] }
$run=Invoke-Kernel $null @($p,(Get-Bytes $steps),(Get-Bytes $seed),[byte[]]::new(512)) @(@(0,0),@(1,0),@(2,0),@(3,0),$blocks) (Get-Code ([OneRowKernels]::FoldFour('k')) -Plain); $got=Get-Ints $run.Data[3]; $worst=0; for([int]$i=0;$i -lt 128;$i++){ if($got[$i] -ne ($i -lt 32 ? $rowSum[$i] : $seed[$i -band 31])){ $worst++ } }
Write-Worst "the same row behind the matrix unit, $blocks blocks" $worst 0 $run $blocks '4,096 weights' } }

# --- Attention on heads of 256 for a block of rows: one head's queries, keys and values from the fold's numbers, the cache, and a query by 300 positions in three chunks. Against double precision.
$script:groups=31; $headRandom=[Random]::new(3)
function ConvertTo-Halves([double[]]$Numbers){ $y=[int16[]]::new($Numbers.Length); for([int]$i=0;$i -lt $y.Length;$i++){ [int]$p=$i -band 63; $y[($i -band -64)+2*($p -band 31)+($p -shr 5)]=[int16][Math]::Round($Numbers[$i]) }; ,$y }
function Get-Turned([double[]]$Numbers,[double[]]$Gains,[int]$Position){ [double]$squares=0; foreach($one in $Numbers){ $squares+=$one*$one }; $y=[double[]]::new(256); for([int]$i=0;$i -lt 256;$i++){ $y[$i]=$Numbers[$i]*$Gains[$i]/[Math]::Sqrt($squares/256) }
    for([int]$i=0;$i -lt 32;$i++){ [double]$turn=[Math]::Pow(1e7,-$i/32.0)*$Position; [double]$a=$y[$i]; [double]$b=$y[$i+32]; $y[$i]=$a*[Math]::Cos($turn)-$b*[Math]::Sin($turn); $y[$i+32]=$b*[Math]::Cos($turn)+$a*[Math]::Sin($turn) }; ,$y }
function Get-Angles([int]$Position){ $y=[int16[]]::new(128); for([int]$i=0;$i -lt 32;$i++){ [double]$turn=[Math]::Pow(1e7,-$i/32.0)*$Position; $y[2*$i]=$y[2*$i+1]=[int16][Math]::Round(32767*[Math]::Cos($turn)); $y[65+2*$i]=[int16][Math]::Round(32767*[Math]::Sin($turn)); $y[64+2*$i]=-$y[65+2*$i] }; ,$y }
function Get-Decibels([double[]]$Want,[double[]]$Got){ [double]$signal=0; [double]$noise=0; for([int]$i=0;$i -lt $Want.Length;$i++){ $signal+=$Want[$i]*$Want[$i]; $noise+=($Want[$i]-$Got[$i])*($Want[$i]-$Got[$i]) }; 10*[Math]::Log10($signal/[Math]::Max($noise,1e-300)) }
$headGains=[double[]]::new(256); for([int]$i=0;$i -lt 256;$i++){ $headGains[$i]=0.4+2*$headRandom.NextDouble() }; $headGains[7]=-1.1; $topGain=($headGains | Measure-Object -Maximum).Maximum; $gainBytes=Get-Bytes (ConvertTo-Halves ([double[]]@($headGains | ForEach-Object { 32767*$_/$topGain })))
$queriesCode=Get-Code ([HeadKernels]::Queries('k')); $keepKeyCode=Get-Code ([HeadKernels]::KeepKey('k')); $keepValueCode=Get-Code ([HeadKernels]::KeepValue('k')); $alignCode=Get-Code ([HeadKernels]::Align('k'))
$keptKeys=[byte[]]::new(3*65536); $keptValues=[byte[]]::new(3*65536); $plainKeys=[double[][]]::new(300); $plainValues=[double[][]]::new(300); $shifts=[int[]]::new(256); for([int]$i=0;$i -lt 256;$i++){ $shifts[$i]=$headRandom.Next(5) }; $keyNoise=[double]::MaxValue
for([int]$position=0;$position -lt 300;$position++){
    $raw=[int[]]::new(512); $exactKey=[double[]]::new(256); $exactValue=[double[]]::new(256); for([int]$i=0;$i -lt 256;$i++){ $exactKey[$i]=($headRandom.NextDouble()-0.5)*3e6*(1+2*($i%5)); $exactValue[$i]=($headRandom.NextDouble()-0.5)*8; $raw[$i]=[int][Math]::Round($exactKey[$i]*(1 -shl $shifts[$i])); $raw[256+$i]=[int][Math]::Round($exactValue[$i]*(1 -shl (20+$shifts[$i]))) }
    $both=[int[]]::new(512); $shifts.CopyTo($both,0); $shifts.CopyTo($both,256); $aligned=(Invoke-Kernel $null @((Get-Bytes $raw),(Get-Bytes $both)) @(@(0,0),@(1,0),16,1) $alignCode).Data[0]
    $plainKeys[$position]=Get-Turned $exactKey $headGains $position; $plainValues[$position]=$exactValue
    $made=Invoke-Kernel $null @($aligned,[byte[]]::new(512),(New-Bytes 384 @(@(0,1),@(4,1024),@(8,512),@(12,[float](512*$topGain)))),$gainBytes,(Get-Bytes (Get-Angles $position))) $null $queriesCode
    $halves=[int16[]]::new(256); [Buffer]::BlockCopy($made.Data[1],0,$halves,0,512); $flat=[double[]]::new(256); for([int]$i=0;$i -lt 256;$i++){ [int]$p=$i -band 63; $flat[$i]=$halves[($i -band -64)+2*($p -band 31)+($p -shr 5)]/512.0 }; $keyNoise=[Math]::Min($keyNoise,(Get-Decibels $plainKeys[$position] $flat))
    [int]$chunk=65536*($position -shr 7); $part1=[byte[]]::new(65536); [Array]::Copy($keptKeys,$chunk,$part1,0,65536); $keptOne=Invoke-Kernel $null @($made.Data[1],$part1,(New-Bytes 16 @(@(0,1),@(4,65536),@(8,($position -band 127))))) $null $keepKeyCode; [Array]::Copy($keptOne.Data[1],0,$keptKeys,$chunk,65536)
    [Array]::Copy($keptValues,$chunk,$part1,0,65536); $second=[byte[]]::new(1024); [Array]::Copy($aligned,1024,$second,0,1024); $keptTwo=Invoke-Kernel $null @($second,$part1,(New-Bytes 16 @(@(0,1),@(4,65536),@(8,($position -band 127)),@(12,[float](1.0/256))))) $null $keepValueCode; [Array]::Copy($keptTwo.Data[1],0,$keptValues,$chunk,65536)
}
Write-Result 'keys of 300 positions: norm, gains, turn' ([Math]::Pow(10,$keyNoise/10)) 1 60 $made 1 'head of 256'
$lookCode=Get-Code ([HeadKernels]::Look('k')); $softCode=Get-Code ([HeadKernels]::Soften('k')); $mixCode=Get-Code ([HeadKernels]::Mix('k')); $ask=[double[]]::new(256); for([int]$i=0;$i -lt 256;$i++){ $ask[$i]=$plainKeys[40][$i]*0.6+$plainKeys[290][$i]*0.5+($headRandom.NextDouble()-0.5) }; $askHalves=Get-Bytes (ConvertTo-Halves ([double[]]@($ask | ForEach-Object { 512*$_ })))
foreach($seen in 1,33,128,129,300){
    $state=[byte[]]::new(1152); [BitConverter]::GetBytes([int]-1073741824).CopyTo($state,0); [int]$packetsAll=0
    for([int]$from=0;$from -lt $seen;$from+=128){ $part1=[byte[]]::new(65536); [Array]::Copy($keptKeys,512*$from,$part1,0,65536); $part2=[byte[]]::new(65536); [Array]::Copy($keptValues,512*$from,$part2,0,65536); $run=Invoke-Kernel $null @($part1,$part2,(New-Bytes 1280 @(@(0,[Math]::Min(128,$seen-$from)),@(4,23637))),$askHalves,$state) $null $lookCode; $state=$run.Data[4]; $packetsAll+=$run.Packets }
    $score=[double[]]::new($seen); [double]$top=-1e300; for([int]$j=0;$j -lt $seen;$j++){ [double]$dot=0; for([int]$i=0;$i -lt 256;$i++){ $dot+=$ask[$i]*$plainKeys[$j][$i] }; $score[$j]=$dot/16; $top=[Math]::Max($top,$score[$j]) }; [double]$all=0; $wantRead=[double[]]::new(256); for([int]$j=0;$j -lt $seen;$j++){ [double]$power=[Math]::Exp($score[$j]-$top); $all+=$power; for([int]$i=0;$i -lt 256;$i++){ $wantRead[$i]+=$power*$plainValues[$j][$i] } }
    $gotRead=[double[]]::new(256); for([int]$i=0;$i -lt 256;$i++){ $wantRead[$i]/=$all; $gotRead[$i]=[BitConverter]::ToInt32($state,128+4*$i)/134217728.0 }; Write-Result "a query by $seen positions, in chunks of 128" ([Math]::Pow(10,(Get-Decibels $wantRead $gotRead)/10)) 1 50 $run 128 'position'
    # with its two products made elsewhere: the same bytes
    $pair=[byte[]]::new(128); [BitConverter]::GetBytes([int]-1073741824).CopyTo($pair,0); $mean=[byte[]]::new(1024); [int]$packetsAll=0; $askShorts=[int16[]]::new(256); [Buffer]::BlockCopy($askHalves,0,$askShorts,0,512)
    for([int]$from=0;$from -lt $seen;$from+=128){ $dots=[int[]]::new(128); $sums=[int[]]::new(256)
        for([int]$j=0;$j -lt 128;$j++){ [long]$dot=0; for([int]$i=0;$i -lt 256;$i++){ $dot+=[long]$askShorts[$i]*[BitConverter]::ToInt16($keptKeys,512*$from+16384*($j -shr 5)+128*($i -shr 1)+4*($j -band 31)+2*($i -band 1)) }; $dots[$j]=[BitConverter]::ToInt32([BitConverter]::GetBytes($dot),0) }
        $run=Invoke-Kernel $null @((Get-Bytes $dots),[byte[]]::new(256),(New-Bytes 640 @(@(0,[Math]::Min(128,$seen-$from)),@(4,23637))),$pair) $null $softCode; $pair=$run.Data[3]; $packetsAll=$run.Packets; $portion=[int16[]]::new(128); [Buffer]::BlockCopy($run.Data[1],0,$portion,0,256)
        for([int]$i=0;$i -lt 256;$i++){ [long]$sum=0; for([int]$j=0;$j -lt 128;$j++){ $sum+=[long]$portion[($j -band 64)+2*($j -band 31)+(($j -shr 5) -band 1)]*[BitConverter]::ToInt16($keptValues,512*$from+32768*($j -shr 6)+1024*($j -band 31)+128*($i -shr 5)+4*($i -band 31)+2*(($j -shr 5) -band 1)) }; $sums[$i]=[BitConverter]::ToInt32([BitConverter]::GetBytes($sum),0) }
        $run=Invoke-Kernel $null @((Get-Bytes $sums),$mean,$pair) $null $mixCode; $mean=$run.Data[1]; $packetsAll+=$run.Packets }
    [int]$wrong=0; for([int]$i=0;$i -lt 8;$i++){ if($pair[$i] -ne $state[$i]){ $wrong++ } }; for([int]$i=0;$i -lt 1024;$i++){ if($mean[$i] -ne $state[128+$i]){ $wrong++ } }; $run.Packets=$packetsAll; Write-Worst '  the same with its products made elsewhere' $wrong 0 $run 128 'position'
}
$rows32=[byte[]]::new(32*1024); $headRandom.NextBytes($rows32); $run=Invoke-Kernel $null @($rows32,[byte[]]::new(16384)) @(@(0,0),@(1,0),1024) (Get-Code ([HeadKernels]::KeepKeys('k'))); [int]$wrong=0; for([int]$p=0;$p -lt 32;$p++){ for([int]$i=0;$i -lt 512;$i++){ if($run.Data[1][128*($i -shr 2)+4*$p+($i -band 3)] -ne $rows32[1024*$p+$i]){ $wrong++ } } }; Write-Worst 'keys of 32 positions into a panel at once' $wrong 0 $run 32 'position'
# the gate of two heads, and a row's way to the matrix unit: gains with signs and norm, the transform, 8-bit codes, tiles
$gateSteps=[HeadKernels]::GateRead('k'); $gateCode=Get-Code $gateSteps; $readIn=[int[]]::new(512); $gateIn=[int[]]::new(512); $gateWant=[double[]]::new(512); for([int]$i=0;$i -lt 512;$i++){ $readIn[$i]=$headRandom.Next(-900000000,900000000); [double]$g=($headRandom.NextDouble()-0.5)*40; if($i -lt 9){ $g=($i-4)*16 }; $gateIn[$i]=[int][Math]::Round($g*3000000); $gateWant[$i]=$readIn[$i]/(1+[Math]::Exp(-$gateIn[$i]/3000000.0)) }
$gateRecord=New-Bytes 640 @(@(0,2),@(4,[float](1/3000000.0)),@(8,1024),@(12,1024)); ([GateKernels]::SiluTable()).CopyTo($gateRecord,256); $run=Invoke-Kernel $null @((Get-Bytes $readIn),(Get-Bytes $gateIn),$gateRecord,[byte[]]::new(2048)) $null $gateCode
$gateGot=[double[]]::new(512); for([int]$i=0;$i -lt 512;$i++){ $gateGot[$i]=[BitConverter]::ToInt32($run.Data[3],4*$i) }; Write-Result 'a read by the sigmoid of its gate' ([Math]::Pow(10,(Get-Decibels $gateWant $gateGot)/10)) 1 70 $run 2 'head of 256'
# The same four parts from the unit's 16-bit sums, four rows at a time: queries of six heads with their gates beside them, values for the cache, and a read by its gate
$attend=[int[]]::new(98304); for([int]$i=0;$i -lt 98304;$i++){ $attend[$i]=[Math]::Clamp([int]((1+3*(($i -shr 11) % 5))*100*(Get-Normal)),-32768,32767) }; $rests=Get-Rests 1536; $twice=Get-Bytes ([int[]]$rests.ForEach({ 65537*$_ })); $units4=New-Halves2 $attend
$angles4=[byte[]]::new(1024); for([int]$r=0;$r -lt 4;$r++){ [Buffer]::BlockCopy((Get-Angles (90+$r)),0,$angles4,256*$r,256) }; $record=New-Bytes 256 @(@(0,3),@(4,65536),@(8,2048),@(12,512),@(16,1536),@(20,[float](1024*$topGain)))
$run=Invoke-Kernel ([AttendKernels]::Asks('k')) @($units4,[byte[]]::new(6144),$record,$gainBytes,$angles4,$twice) @(@(0,640),@(1,0),@(2,0),@(3,0),@(4,0),@(5,0)); $halves=[int16[]]::new(3072); [Buffer]::BlockCopy($run.Data[1],0,$halves,0,6144); [double]$least=1000
for([int]$r=0;$r -lt 4;$r++){ for([int]$h=0;$h -lt 3;$h++){ $head_=[double[]]::new(256); $got=[double[]]::new(256); for([int]$i=0;$i -lt 256;$i++){ [int]$o=512*$h+$i; $head_[$i]=$attend[2048*($o -shr 5)+32*(20+$r)+($o -band 31)]*$rests[$o]/32768.0; [int]$p=$i -band 63; $got[$i]=$halves[768*$r+256*$h+($i -band -64)+2*($p -band 31)+($p -shr 5)]/512.0 }; $least=[Math]::Min($least,(Get-Decibels (Get-Turned $head_ $headGains (90+$r)) $got)) } }
Write-Result 'queries from 16-bit sums: norm, gains, turn' ([Math]::Pow(10,$least/10)) 1 45 $run 12 'head of 256'
$factors=[int[]]@(20000,16384,32767,9000); foreach($down in 15,13){ $valueRecord=[byte[]]::new(128); [Buffer]::BlockCopy([int[]]@(3,131072),0,$valueRecord,0,8); [Buffer]::BlockCopy([int16[]]@($factors[0],$factors[2],$factors[1],$factors[3]),0,$valueRecord,8,8); [BitConverter]::GetBytes($down).CopyTo($valueRecord,16)
$some=[int[]]$attend[0..49151]; $run=Invoke-Kernel ([AttendKernels]::Inputs('k')) @((New-Halves2 $some),[byte[]]::new(3*131072),$valueRecord,$twice) @(@(0,640),@(1,384),@(2,0),0,0,@(3,0)); [double]$worst=0
for([int]$r=0;$r -lt 4;$r++){ for([int]$o=0;$o -lt 768;$o++){ [int]$at=384+131072*($o -shr 8)+4096*(($o -band 255) -shr 6)+1024*(($o -shr 5) -band 1)+4*($o -band 31)+$r; [int]$low=$run.Data[1][$at]; if($low -gt 127){ $low-=256 }; [int]$high=$run.Data[1][$at+16384]; if($high -gt 127){ $high-=256 }
    [double]$exact=[Math]::Floor($some[2048*($o -shr 5)+32*(20+$r)+($o -band 31)]*$rests[$o]/32768.0+0.5)*[Math]::ScaleB([double]$factors[$r],-$down); $worst=[Math]::Max($worst,[Math]::Abs([Math]::Clamp($exact,-32768.0,32639.0)-256*$high-$low)) } }
Write-Worst "values from 16-bit sums to the cache, $down places" $worst 0.51 $run 12 'head of 256' }
$reads=[int[]]::new(4*512); for([int]$i=0;$i -lt 2048;$i++){ $reads[$i]=$headRandom.Next(-900000000,900000000) }; $signs_=[int[]]::new(256); for([int]$i=0;$i -lt 256;$i++){ $signs_[$i]=$headRandom.Next(2) ? 2147450879 : -2147385343 }; $gateUnits=[float[]]::new(16); for([int]$r=0;$r -lt 16;$r++){ $gateUnits[$r]=[float]((0.0003,0.001,0.00002,0.004)[$r -band 3]) }
$gateBy=Invoke-Kernel ([HalfKernels]::Units('k')) @((Get-Bytes $gateUnits),[byte[]]::new(128)) @(@(0,0),[BitConverter]::SingleToInt32Bits([float]1024),@(1,0)); $run=Invoke-Kernel ([AttendKernels]::Gates('k')) @($units4,(Get-Bytes $reads),[AttendKernels]::GateTable(),[byte[]]::new(6144),(Get-Bytes $signs_),$twice,$gateBy.Data[1]) @(@(0,640),@(1,0),@(2,0),@(3,0),@(4,0),@(5,0),2048,1536,@(6,16)); $got=Get-Ints $run.Data[3]; [double]$worst=0
for([int]$r=0;$r -lt 4;$r++){ for([int]$o=0;$o -lt 256;$o++){ [double]$g=[Math]::Floor($attend[2048*($o -shr 5)+32*(20+$r)+($o -band 31)]*$rests[$o]/32768.0+0.5)*$gateUnits[$r]; $worst=[Math]::Max($worst,[Math]::Abs([Math]::Sign($signs_[$o])*$reads[512*$r+$o]/(1+[Math]::Exp(-$g))-$got[384*$r+$o])/900000000*4096) } }
Write-Worst 'a read by the sigmoid of its 16-bit gate, in 4,096ths' $worst 1 $run 4 'head of 256'
# Softmax for 16 rows at once, in chunks: scores of many widths and of none, the last chunk of which each row sees one position more; then what the shares read, held against Join and the reads before times their share
$softFull=Get-Code ([AttendKernels]::Soften('k',$false)) -Groups 63; $softSeen=Get-Code ([AttendKernels]::Soften('k',$true)) -Groups 63; foreach($pair in @(24000000,1),@(24000000,3),@(2400000,3),@(160000,3),@(0,3)){ [int]$spread=$pair[0]; [int]$chunks=$pair[1]; [int]$all_=128*$chunks; [int]$start=97
    $scores16=[int[][]]::new(16); $kept16=[double[][]]::new(16); for([int]$r=0;$r -lt 16;$r++){ $scores16[$r]=[int[]]::new($all_); $kept16[$r]=[double[]]::new($all_); for([int]$j=0;$j -lt $all_;$j++){ $scores16[$r][$j]=[int](($headRandom.NextDouble()-0.5)*$spread*(1+$r))+100000*$r } }
    $state16=[byte[]]::new(384); for([int]$i=0;$i -lt 32;$i++){ [BitConverter]::GetBytes([int]-1073741824).CopyTo($state16,4*$i) }; [double]$least=1000
    for([int]$c=0;$c -lt $chunks;$c++){ $in16=[int[]]::new(2048); for([int]$r=0;$r -lt 16;$r++){ [Array]::Copy($scores16[$r],128*$c,$in16,128*$r,128) }
        $code16=$softFull; if($c -eq $chunks-1){ $code16=$softSeen }; $run=Invoke-Kernel $null @((Get-Bytes $in16),[byte[]]::new(4096),(New-Bytes 1152 @(@(0,$start),@(4,23637))),$state16) $null $code16; $state16=$run.Data[3]
        for([int]$r=0;$r -lt 16;$r++){ [double]$left=[BitConverter]::ToInt32($state16,256+4*$r)/2147483648.0; for([int]$j=0;$j -lt 128*$c;$j++){ $kept16[$r][$j]*=$left }; for([int]$j=0;$j -lt 128;$j++){ $kept16[$r][128*$c+$j]=[BitConverter]::ToInt16($run.Data[1],256*$r+2*(($j -band 64)+2*($j -band 31)+(($j -shr 5) -band 1)))/32768.0 } } }
    for([int]$r=0;$r -lt 16;$r++){ [int]$seen16=$all_-128+$start+$r; [double]$top16=-1e300; for([int]$j=0;$j -lt $seen16;$j++){ $top16=[Math]::Max($top16,$scores16[$r][$j]) }; [double]$whole16=0; $want16=[double[]]::new($all_); for([int]$j=0;$j -lt $seen16;$j++){ $want16[$j]=[Math]::Pow(2,($scores16[$r][$j]-$top16)*23637/68719476736.0); $whole16+=$want16[$j] }; for([int]$j=0;$j -lt $seen16;$j++){ $want16[$j]/=$whole16 }; $least=[Math]::Min($least,(Get-Decibels $want16 $kept16[$r])) }
    Write-Result "shares of 16 rows by $all_ positions, scores over $spread" ([Math]::Pow(10,$least/10)) 1 50 $run 16 'row by 128'
}
$tiles16=[byte[]]::new(131072); $headRandom.NextBytes($tiles16); $less16=[byte[]]::new(128); $headRandom.NextBytes($less16); $before16=[int[]]::new(4096); for([int]$i=0;$i -lt 4096;$i++){ $before16[$i]=$headRandom.Next(-1000000000,1000000000) }; $part16=[int[]]::new(96); for([int]$i=64;$i -lt 96;$i++){ $part16[$i]=$headRandom.Next() }; $part16[64]=0; $part16[65]=2147483647
$joined16=Get-Ints (Invoke-Kernel ([PairKernels]::Join('k')) @($tiles16,[byte[]]::new(16384),$less16) @(@(0,128),@(1,0),1024,@(2,0),8,4,0)).Data[1]; $run=Invoke-Kernel $null @($tiles16,(Get-Bytes $before16),$less16,(Get-Bytes $part16)) @(@(0,128),@(1,0),1024,@(2,0),8,4,0,@(3,256)) (Get-Code ([AttendKernels]::Reads('k')) -Groups 63); $got=Get-Ints $run.Data[1]; [int]$wrong=0
for([int]$i=0;$i -lt 4096;$i++){ [long]$was16=$before16[$i]; $was16=(($was16*($part16[64+($i -shr 8)] -shr 16) -shr 14)+1) -shr 1; if((($joined16[$i]+$was16) -band 0xFFFFFFFFL) -ne ($got[$i] -band 0xFFFFFFFFL)){ $wrong++ } }; Write-Worst 'what 16 rows read, and what they read before times its share' $wrong 0 $run 16 'row by 128'
$rowTimes=Get-Code ([HeadKernels]::RowTimes('k')); $rowTurn=Get-Code ([HeadKernels]::RowTurn('k')); $rowCodes=Get-Code ([HeadKernels]::RowCodes('k')); $tileCodes=Get-Code ([HeadKernels]::TileCodes('k'))
foreach($normed in 1,0){
    $rowIn=[int[]]::new(2048); $rowGains=[double[]]::new(2048); $rowWant=[double[]]::new(2048); [double]$squares=0; for([int]$i=0;$i -lt 2048;$i++){ $rowIn[$i]=[int](($headRandom.NextDouble()-0.5)*3e7*(1+19*[int]($i%97 -eq 0))); $rowGains[$i]=($headRandom.NextDouble()+0.2)*(1-2*$headRandom.Next(2)); $rowWant[$i]=$rowIn[$i]/1e6; $squares+=$rowWant[$i]*$rowWant[$i] }
    [double]$rowTop=1.2; [double]$by=1; if($normed){ $by=1/[Math]::Sqrt($squares/2048+1e-6) }; for([int]$i=0;$i -lt 2048;$i++){ $rowWant[$i]*=$rowGains[$i]*$by/32 }
    for([int]$from=0;$from -lt 2048;$from+=1024){ for([int]$d=1;$d -lt 1024;$d*=2){ for([int]$n=0;$n -lt 1024;$n++){ if(!($n -band $d)){ [double]$a=$rowWant[$from+$n]; [double]$b=$rowWant[$from+$n+$d]; $rowWant[$from+$n]=$a+$b; $rowWant[$from+$n+$d]=$a-$b } } } }
    $rowRecord=New-Bytes 384 @(@(0,32),@(4,[float]1e-6),@(8,[float]1e-6),@(12,[float](1/2048)),@(16,[float]($rowTop*32768/32767/32)),@(20,$normed)); $run=Invoke-Kernel $null @((Get-Bytes $rowIn),(Get-Bytes (ConvertTo-Halves ([double[]]@($rowGains | ForEach-Object { 32767*$_/$rowTop })))),$rowRecord,[byte[]]::new(8192)) $null $rowTimes
    [float]$unit=[BitConverter]::ToSingle($run.Data[2],24); $second=Invoke-Kernel $null @(,$run.Data[3]) @(@(0,0),2) $rowTurn; $turnedRow=[double[]]::new(2048); for([int]$i=0;$i -lt 2048;$i++){ $turnedRow[$i]=$unit*[BitConverter]::ToInt32($second.Data[0],4*$i) }; $run.Packets+=$second.Packets
    Write-Result "a row by gains and signs$(if($normed){', normed'}), turned" ([Math]::Pow(10,(Get-Decibels $rowWant $turnedRow)/10)) 1 60 $run 2 '1,024 numbers'
}
$codesIn=@($second.Data[0],[byte[]]::new(2048),[byte[]]::new(256),[BitConverter]::GetBytes($unit)); $places=At $codesIn; (New-Bytes 12 @(@(0,16),@(4,[int]$places[3]),@(8,[int]($places[2]+16)))).CopyTo($codesIn[2],0); $run=Invoke-Kernel $null $codesIn $null $rowCodes
[double]$peak=0; foreach($one in $turnedRow){ $peak=[Math]::Max($peak,[Math]::Abs($one)) }; [double]$worstCode=0; for([int]$i=0;$i -lt 2048;$i++){ [int]$one=$run.Data[1][$i]; if($one -gt 127){ $one-=256 }; $worstCode=[Math]::Max($worstCode,[Math]::Abs($one-$turnedRow[$i]*127/$peak)) }; Write-Worst 'the turned row to 8-bit codes' $worstCode 0.51 $run 16 '128 numbers'; Write-Worst '  what a code is worth, in millionths' ([Math]::Abs([BitConverter]::ToSingle($run.Data[2],16)*127/$peak-1)*1e6) 2 $run 1 'row'
# RowThrough: the three above in one call, the same bytes. Rows of one and five blocks, with a norm and without, of large numbers, small ones and zeros.
$rowThrough=Get-Code ([HeadKernels]::RowThrough('k')); [int]$differ=0; $three=0; $one=0
foreach($width in 1024,5120){ foreach($normed in 1,0){ foreach($size in 2000000000,100,0){
    $xs=[int[]]::new($width); $gains=[double[]]::new($width); for([int]$i=0;$i -lt $width;$i++){ $xs[$i]=$headRandom.Next(-$size,$size+1); $gains[$i]=$headRandom.Next(-32767,32768) }
    $xBytes=Get-Bytes $xs; $gainBytes=Get-Bytes (ConvertTo-Halves $gains); $record=New-Bytes 384 @(@(0,($width/64)),@(4,[float]1e-6),@(8,[float]1e-6),@(12,[float](1/$width)),@(16,[float]0.03),@(20,$normed))
    $byTimes=Invoke-Kernel $null @($xBytes,$gainBytes,$record,[byte[]]::new(4*$width)) $null $rowTimes
    $byTurn=Invoke-Kernel $null @(,$byTimes.Data[3]) @(@(0,0),($width/1024)) $rowTurn
    $after=@($byTurn.Data[0],[byte[]]::new($width),[byte[]]::new(256),[byte[]]$byTimes.Data[2][24..27]); $stands=At $after; (New-Bytes 12 @(@(0,($width/128)),@(4,[int]$stands[3]),@(8,[int]($stands[2]+16)))).CopyTo($after[2],0); $byCodes=Invoke-Kernel $null $after $null $rowCodes
    $whole=@($xBytes,$gainBytes,$record.Clone(),[byte[]]::new(4*$width),[byte[]]::new($width),[byte[]]::new(256)); $stands=At $whole; (New-Bytes 12 @(@(0,($width/128)),@(4,[int]($stands[2]+24)),@(8,[int]($stands[5]+16)))).CopyTo($whole[5],0); $byOne=Invoke-Kernel $null $whole $null $rowThrough
    foreach($pair in @($byTurn.Data[0],$byOne.Data[3]),@($byCodes.Data[1],$byOne.Data[4]),@($byTimes.Data[2][24..27],$byOne.Data[2][24..27]),@($byCodes.Data[2][16..19],$byOne.Data[5][16..19])){ if(![Linq.Enumerable]::SequenceEqual([byte[]]$pair[0],[byte[]]$pair[1])){ $differ++ } }
    $three+=$byTimes.Packets+$byTurn.Packets+$byCodes.Packets; $one+=$byOne.Packets; $run=$byOne
}}}
$run.Packets=$one; Write-Worst "a row to codes in one call, the same bytes (the three calls take $three packets)" $differ 0 $run 12 'rows'
# RowNorm: 5,120 numbers times gains, turned by the 1,024, over their root mean square, against double precision. Like noise, like noise with five large numbers in the same places that the gains make small, and large enough for more than 15 places
& { $rowNorm=Get-Code ([ShortKernels]::RowNorm('k')) -Groups 63; $normRandom=[Random]::new(11); $places=0; $more=0
foreach($kind in 'noise','large','largest','again'){
    $xs=[int[]]::new(5120); $gains=[double[]]::new(5120); [double]$size=$kind -eq 'largest' ? 500000000 : 300000; for([int]$i=0;$i -lt 5120;$i++){ $xs[$i]=[int][Math]::Clamp($size*(Get-Normal),-2147483000,2147483000); $gains[$i]=(15000+12000*$normRandom.NextDouble())*(2*$normRandom.Next(2)-1) }
    if($kind -in 'large','again'){ foreach($i in 77,1030,2900,4001,5119){ $xs[$i]=400000000; $gains[$i]=900 } }; $gains[9]=32767
    if($kind -ne 'again'){ $places=0; $more=0 }; $run=Invoke-Kernel $null @((Get-Bytes $xs),(Get-Bytes (ConvertTo-Halves $gains)),(New-Bytes 128 @(@(0,[float]1e-6),@(4,[float]1e-6),@(8,[float]0.03),@(12,[float]64),@(16,$places),@(20,$more))),[byte[]]::new(10624),[byte[]]::new(5120),[ShortKernels]::Table(),[byte[]]::new(128)) @(@(0,0),@(1,0),@(2,0),@(3,0),@(4,0),@(5,0),@(6,0)) $rowNorm
    $places=[BitConverter]::ToInt32($run.Data[2],16); $more=[BitConverter]::ToInt32($run.Data[2],20); [double]$worth=[BitConverter]::ToSingle($run.Data[6],0); [double]$mean=0; foreach($x in $xs){ $mean+=1e-12*$x*$x }; [double]$by=0.03/32767/[Math]::Sqrt($mean/5120+1e-6); [double]$worst=0; [double]$most=0
    foreach($b in 0..4){ $y=[double[]]::new(1024); for([int]$i=0;$i -lt 1024;$i++){ $y[$i]=1e-6*$xs[1024*$b+$i]*$gains[1024*$b+$i]*$by }; for([int]$d=1;$d -lt 1024;$d*=2){ for([int]$i=0;$i -lt 1024;$i++){ if(!($i -band $d)){ [double]$u=$y[$i];[double]$v=$y[$i+$d];$y[$i]=$u+$v;$y[$i+$d]=$u-$v } } }
        for([int]$at=0;$at -lt 1024;$at++){ [int]$code=$run.Data[4][1024*$b+$at]; if($code -gt 127){ $code-=256 }; $worst=[Math]::Max($worst,[Math]::Abs($y[128*($at -shr 7)+[ShortKernels]::Column($at -band 127)]-$code*$worth)/$worth); $most=[Math]::Max($most,[Math]::Abs($code)) } }
    Write-Worst "a row of 5,120 with its norm in 16 bits, $kind (largest code $most, $places places)" $worst 0.6 $run 1 'row'
} }
$four=[byte[]]::new(1024); $headRandom.NextBytes($four); $run=Invoke-Kernel $null @($four,[byte[]]::new(16384)) @(@(0,0),@(1,128),2,256) $tileCodes; [int]$wrong=0; for([int]$r=0;$r -lt 4;$r++){ for([int]$i=0;$i -lt 256;$i++){ if($run.Data[1][2048*($i -shr 5)+128+32*$r+($i -band 31)] -ne ($four[256*$r+$i] -bxor 128)){ $wrong++ } } }; Write-Worst 'four rows of codes into tiles' $wrong 0 $run 2 '128 inputs'
$run=Invoke-Kernel $null @($four,[byte[]]::new(16384)) @(@(0,0),@(1,128),2,256) (Get-Code ([HeadKernels]::TileCodes('k',$true))); [int]$wrong=0; for([int]$r=0;$r -lt 4;$r++){ for([int]$i=0;$i -lt 256;$i++){ if($run.Data[1][2048*($i -shr 5)+128+4*($i -band 31)+$r] -ne ($four[256*$r+$i] -bxor 128)){ $wrong++ } } }; Write-Worst 'four rows of codes into tiles, each input''s four side by side' $wrong 0 $run 2 '128 inputs'
$addRow=Get-Code ([HeadKernels]::AddRow('k')); foreach($bits in 31,19){ $base=[int[]]::new(1024); $more=[int[]]::new(1024); for([int]$i=0;$i -lt 1024;$i++){ $base[$i]=$headRandom.Next(-500000000,500000000); $more[$i]=[int](($headRandom.NextDouble()*2-1)*([Math]::Pow(2,$bits)-200)) }; [float]$by=300000000/[Math]::Pow(2,$bits); $run=Invoke-Kernel $null @((Get-Bytes $base),(Get-Bytes $more),(New-Bytes 256 @(@(0,16),@(4,$by)))) $null $addRow
    [double]$signal=0; [double]$noise=0; for([int]$i=0;$i -lt 1024;$i++){ [double]$want=$more[$i]*[double]$by; [double]$off=[BitConverter]::ToInt32($run.Data[0],4*$i)-$base[$i]-$want; $signal+=$want*$want; $noise+=$off*$off }; Write-Result "a product of $bits bits added to its row" $signal $noise 85 $run 16 '64 numbers' }
$script:groups=15

# SiLU of one row times another. The value of 1 in the first from tiny to large, so that its largest number is 0.1, 4 and 60.
foreach($top in 0.1,4,60){ [int]$sets=8; [int]$columns=128*$sets; $gate=[int[]]::new($columns); $other=[int[]]::new($columns); [double]$unit=$top/268435455; for([int]$i=0;$i -lt $columns;$i++){ $gate[$i]=[Math]::Clamp((Get-Normal)*6e7,-268435455,268435455); $other[$i]=[Math]::Clamp((Get-Normal)*6e7,-268435455,268435455) }; $gate[0]=0; $gate[1]=268435455; $gate[2]=-268435455
$record=New-Bytes 640 @(@(0,$sets),@(4,[float]$unit)); [GateKernels]::SiluTable().CopyTo($record,256); $run=Invoke-Kernel ([GateKernels]::SiluTimes('k')) @((Get-Bytes $gate),(Get-Bytes $other),$record,[byte[]]::new(4*$columns)); $product=Get-Ints $run.Data[3]; [double]$signal=0; [double]$noise=0; [long]$most=0
for([int]$i=0;$i -lt $columns;$i++){ [double]$want=$gate[$i]/(1+[Math]::Exp(-[double]([float]$unit)*$gate[$i]))*$other[$i]/1073741824; $signal+=$want*$want; $noise+=($product[$i]-$want)*($product[$i]-$want); $most=[Math]::Max($most,[Math]::Abs([long]$product[$i])) }
if((Get-Ints $run.Data[2])[32..63] -notcontains $most){ $script:failed++; 'FAIL the largest number of a gated row' }
Write-Result "SiLU of a row times a row, up to $top" $signal $noise 90 $run (2*$sets) '64 numbers'
}
$script:groups=$before
}
# --- The two ends of a language model: a token's row of a ternary table, and the likeliest tokens of 7,168. All exact.
# In a scope of its own, so the types of its names don't stay for the checks after it, and with its own draws, so those checks see the same numbers as before.
& { $random=[Random]::new(4)
foreach($top in 8191,300,1){ $trits=[int[]]::new(5120);$steps=[int16[]]::new(40);for([int]$g=0;$g -lt 40;$g++){ $steps[$g]=[int16]($top -shr $random.Next(0,2)) };for([int]$i=0;$i -lt 5120;$i++){ $trits[$i]=$random.Next(3)-1 }
    # one set with nothing but ones, and steps as large as they may be: the largest sum there is
    if($top -eq 8191){ for([int]$i=0;$i -lt 1024;$i++){ $trits[$i]=1 };for([int]$g=0;$g -lt 8;$g++){ $steps[$g]=8191 } }
    $packed=[byte[]]::new(1152);for([int]$v=0;$v -lt 8;$v++){ for([int]$p=0;$p -lt 128;$p++){ [int]$i=640*$v+32*($p -band 3)+($p -shr 2);$packed[128*$v+$p]=[EndKernels]::Digits($trits[$i],$trits[$i+128],$trits[$i+256],$trits[$i+384],$trits[$i+512]) } }
    (Get-Bytes $steps).CopyTo($packed,1024);[int]$s=12;[BitConverter]::GetBytes($s).CopyTo($packed,1104);[BitConverter]::GetBytes([int](1 -shl ($s-1))).CopyTo($packed,1108)
    $signs=[byte[]]::new(640);$random.NextBytes($signs);$first=Invoke-Kernel ([EndKernels]::TokenRow('k')) @($packed,[byte[]]::new(20480));[int]$wrong=0;for([int]$i=0;$i -lt 5120;$i++){ if([BitConverter]::ToInt32($first.Data[1],4*$i) -ne 256*$trits[$i]*$steps[$i -shr 7]){ $wrong++ } }
    Write-Worst "a token's row, steps up to $top" $wrong 0 $first 160 '32 numbers'
    $turned=Invoke-Kernel ([HeadKernels]::RowTurn('k')) @(,$first.Data[1]) @(@(0,0),5);$last=Invoke-Kernel ([EndKernels]::TokenEnd('k')) @($turned.Data[0],$signs,$packed,[byte[]]::new(20480))
    $want=[long[]]::new(5120);for([int]$i=0;$i -lt 5120;$i++){ $want[$i]=256L*$trits[$i]*$steps[$i -shr 7] };for([int]$d=1;$d -lt 1024;$d*=2){ for([int]$i=0;$i -lt 5120;$i++){ if(!($i -band $d)){ [long]$one=$want[$i];[long]$two=$want[$i+$d];$want[$i]=$one+$two;$want[$i+$d]=$one-$two } } }
    [int]$wrong=0;for([int]$i=0;$i -lt 5120;$i++){ [int]$n=($i -shr 5) -band 31;[uint32]$word=[BitConverter]::ToUInt32($signs,128*($i -shr 10)+4*($i -band 31));[long]$y=($word -shr (31-$n)) -band 1 ? -$want[$i] : $want[$i];if([BitConverter]::ToInt32($last.Data[3],4*$i) -ne (($y+(1L -shl ($s-1))) -shr $s)){ $wrong++ } }
    Write-Worst '  turned, its signs, rounded' $wrong 0 $last 160 '32 numbers' }
# Two threads, each with half of the tokens, a set of 1,024 after the other; the sums stand in every fourth vector, as FoldFour leaves them.
foreach($wide in 1000000000,40){ [int]$sets=8;[int]$n=1024*$sets;[int]$few=20;$sums=[int[]]::new($n);for([int]$i=0;$i -lt $n;$i++){ $sums[$i]=$random.Next(-$wide,$wide+1) };$said=[byte[]]::new(128*$sets);$random.NextBytes($said);[int]$less=[Math]::Min(70000000,$wide)
    $want=[int[]]::new($n);$order=[double[]]::new($n);$place=[int[]]::new($n);for([int]$i=0;$i -lt $n;$i++){ $word=[BitConverter]::ToUInt32($said,128*($i -shr 10)+4*($i -band 31));$want[$i]=$sums[$i]-(($word -shr (31-(($i -shr 5) -band 31))) -band 1 ? $less : 0);$order[$i]=-([double]$want[$i]*65536-$i);$place[$i]=$i };[Array]::Sort($order,$place)
    $lists=@([byte[]]::new(128*[Math]::Ceiling($few/16)),[byte[]]::new(128*[Math]::Ceiling($few/16)));[int]$wrong=0;[int]$many=0;[int]$packets_=0;foreach($thread in 0,1){ [int]$least=-1073741824
        for([int]$g=0;$g -lt 4;$g++){ [int]$from=1024*(4*$thread+$g);$four=[int[]]::new(4096);for([int]$i=0;$i -lt 1024;$i++){ $four[4*($i -band -32)+($i -band 31)]=$sums[$from+$i] };$bits=[byte[]]::new(128);[Array]::Copy($said,$from -shr 3,$bits,0,128)
            $marked=Invoke-Kernel ([EndKernels]::Mark('k')) @((Get-Bytes $four),$bits,(New-Bytes 128 @(@(0,1),@(4,512),@(8,$less),@(12,$least))),[byte[]]::new(128))
            for([int]$i=0;$i -lt 1024;$i++){ [int]$v=[BitConverter]::ToInt32($marked.Data[0],16*($i -band -32)+4*($i -band 31));[int]$bit=([BitConverter]::ToUInt32($marked.Data[3],4*($i -band 31)) -shr (31-($i -shr 5))) -band 1;$many+=$bit;if($v -ne $want[$from+$i] -or $bit -ne [int]($v -ge $least)){ $wrong++ } }
            $picked=Invoke-Kernel ([EndKernels]::Pick('k')) @($marked.Data[0],$marked.Data[3],(New-Bytes 128 @(@(0,1),@(4,512),@(16,$few),@(20,$from))),$lists[$thread]);$lists[$thread]=$picked.Data[3];$least=[BitConverter]::ToInt32($picked.Data[2],12);$packets_+=$picked.Packets } }
    Write-Worst 'what was written loses; marks' $wrong 0 $marked 32 '32 sums';$data=@($lists[1],[byte[]]::new(128),[byte[]]::new(128),$lists[0]);$a=At $data;$last=Invoke-Kernel ([EndKernels]::Join('k')) $data ($a[0],$few,0,$a[3]);[int]$wrong=0
    for([int]$i=0;$i -lt $few;$i++){ [long]$key=[BitConverter]::ToInt64($last.Data[3],8*$i);if([EndKernels]::KeyPlace($key) -ne $place[$i] -or [EndKernels]::KeySum($key) -ne $want[$place[$i]] -or $key -ne [EndKernels]::Key($want[$place[$i]],$place[$i])){ $wrong++ } }
    Write-Worst "the $few likeliest of $n, $many marked, $packets_ packets to pick" $wrong 0 $last $few 'token to join two lists' }
}
# 128 columns of 16 rows at once, each row with a unit of its own: the same bytes as a call for each.
$siluRandom=[Random]::new(11); $pairOf=[int[]]::new(16*256); for([int]$i=0;$i -lt $pairOf.Length;$i++){ $pairOf[$i]=[int](($siluRandom.NextDouble()*2-1)*[Math]::Pow(2,20+($i -shr 8)%9)) }; $unitsOf=[float[]]::new(16); for([int]$r=0;$r -lt 16;$r++){ $unitsOf[$r]=[Math]::Pow(10,-3*$siluRandom.NextDouble()) }; $unitsAll=[byte[]]::new(128); [Buffer]::BlockCopy($unitsOf,0,$unitsAll,0,64)
$scales=Invoke-Kernel ([GateKernels]::SiluScales('k')) @($unitsAll,[byte[]]::new(4224)) @(@(0,0),[BitConverter]::SingleToInt32Bits([float]1e-5),@(1,0)); $run=Invoke-Kernel ([GateKernels]::SiluRows('k')) @((Get-Bytes $pairOf),$scales.Data[1],[byte[]]::new(8192),[GateKernels]::SiluTable()) @(@(0,0),1024,@(1,0),@(2,0),512,@(3,0)); [int]$wrong=0
for([int]$r=0;$r -lt 16;$r++){ $record=[byte[]]::new(640); [BitConverter]::GetBytes([int]1).CopyTo($record,0); [BitConverter]::GetBytes([float]($unitsOf[$r]*[float]1e-5)).CopyTo($record,4); [GateKernels]::SiluTable().CopyTo($record,256); $alone=Invoke-Kernel ([GateKernels]::SiluTimes('k')) @((Get-Bytes ([int[]]$pairOf[(256*$r)..(256*$r+127)])),(Get-Bytes ([int[]]$pairOf[(256*$r+128)..(256*$r+255)])),$record,[byte[]]::new(512)); for([int]$i=0;$i -lt 512;$i++){ if($alone.Data[3][$i] -ne $run.Data[2][512*$r+$i]){ $wrong++ } } }
Write-Worst 'SiLU of one product times another, 16 rows at once' $wrong 0 $run 16 '128 columns'

# --- Scales inside the weights: 2-bit codes and a byte of scale for each output and 128 inputs to weight.sm's bytes. Every byte, read as the unit reads it, is a code times its scale. Exact.
& { $random=[Random]::new(5); foreach($sets in 8,40,136){ $codes=[byte[]]::new(1024*$sets); $random.NextBytes($codes); for([int]$i=0;$i -lt $codes.Length;$i++){ foreach($q in 0,2,4,6){ if((($codes[$i] -shr $q) -band 3) -eq 2){ $codes[$i]=$codes[$i] -bxor (2 -shl $q) } } }
    $scales=[byte[]]::new(32*$sets+128); $numbers=[int[]]::new(32*$sets); for([int]$g=0;$g -lt $sets;$g++){ for([int]$o=0;$o -lt 32;$o++){ $m=1+2*$random.Next(64); $numbers[32*$g+$o]=$m; $scales[128*($g -shr 2)+4*$o+($g -band 3)]=[UnpackKernels]::Scale($m) } }
    $run=Invoke-Kernel ([UnpackKernels]::Unpack('k')) @([byte[]]::new(4096*$sets+256),$codes,$scales,[UnpackKernels]::Table()) @(@(1,0),@(2,0),@(3,0),@(0,128),0,($sets/8)); $made=$run.Data[0]; [int]$wrong=0
    for([int]$i=0;$i -lt $codes.Length;$i++){ for([int]$q=0;$q -lt 4;$q++){ $code=($codes[$i] -shr (2*$q)) -band 3; $ternary=$code -eq 3 ? -1 : $code; [int]$v=$i -shr 7; if([UnpackKernels]::Number($made[128+512*$v+128*$q+($i -band 127)]) -ne $ternary*$numbers[32*($v -shr 3)+(($i -band 127) -shr 2)]){ $wrong++ } } }
    for([int]$i=0;$i -lt 128;$i++){ if($made[$i] -or $made[4096*$sets+128+$i]){ $wrong++ } }; Write-Worst "scales into the weights, $sets sets" $wrong 0 $run $sets 'set of 128 inputs by 32 outputs'
    # the same bytes, a step of 1,024 every 2,048, and nothing in between
    $run=Invoke-Kernel ([UnpackKernels]::Unpack('k',$true)) @([byte[]]::new(8192*$sets+256),$codes,$scales,[UnpackKernels]::Table()) @(@(1,0),@(2,0),@(3,0),@(0,128),0,($sets/8)); $apart=$run.Data[0]; $wrong=0; for([int]$i=0;$i -lt $apart.Length;$i++){ [int]$n=$i-128; [int]$want=0; if($n -ge 0 -and $n -lt 8192*$sets -and !($n -band 1024)){ $want=$made[128+1024*($n -shr 11)+($n -band 1023)] }; if($apart[$i] -ne $want){ $wrong++ } }
    Write-Worst "scales into the weights for passes of 64 outputs, $sets sets" $wrong 0 $run $sets 'set of 128 inputs by 32 outputs' } }
# --- The same by TightKernels: from 1.75 bits a weight or from the 2-bit codes, as weight.sm's bytes or in two's complement, one tile or two side by side. Every byte against what Unpack makes of the same codes, or its number. Exact.
& { $random=[Random]::new(6); foreach($sets in 8,40){ $codes=[byte[]]::new(1024*$sets); for([int]$i=0;$i -lt $codes.Length;$i++){ [int]$four=0; for([int]$q=0;$q -lt 8;$q+=2){ $four=$four -bor ((0,1,3)[$random.Next(3)] -shl $q) }; $codes[$i]=$four }
    $scales=[byte[]]::new(32*$sets+128); for([int]$i=0;$i -lt 32*$sets;$i++){ $scales[$i]=[UnpackKernels]::Scale($i -lt 64 ? 1+2*$i : 1+2*$random.Next(64)) }; $tight=[byte[]]::new(864*$sets); for([int]$g=0;$g -lt $sets;$g+=4){ [TightKernels]::Codes($codes,1024*$g).CopyTo($tight,864*$g) }
    $plain=(Invoke-Kernel ([UnpackKernels]::Unpack('k')) @([byte[]]::new(4096*$sets+256),$codes,$scales,[UnpackKernels]::Table()) @(@(1,0),@(2,0),@(3,0),@(0,128),0,($sets/8))).Data[0]; $signs=[byte[]]::new($plain.Length); for([int]$i=0;$i -lt $plain.Length;$i++){ $signs[$i]=[byte]([UnpackKernels]::Number($plain[$i]) -band 255) }
    foreach($kind in 0..7){ [bool]$narrow=$kind -band 1; [bool]$pair=$kind -band 2; [bool]$signed=$kind -band 4; $right=$signed ? $signs : $plain
        $run=Invoke-Kernel $null @([byte[]]::new(($pair ? 8192 : 4096)*$sets+256),($narrow ? $tight : $codes),$scales,[TightKernels]::Table($narrow,$signed)) @(@(1,0),@(2,0),@(3,0),@(0,128),0,($sets/8)) (Get-Code ([TightKernels]::Unpack('k',$narrow,$pair,$signed)) -Plain); [int]$wrong=0
        for([int]$i=0;$i -lt $run.Data[0].Length;$i++){ [int]$want=0; if(!$pair){ $want=$right[$i] }else{ [int]$n=$i-128; if($n -ge 0 -and $n -lt 8192*$sets -and !($n -band 1024)){ $want=$right[128+1024*($n -shr 11)+($n -band 1023)] } }; if($run.Data[0][$i] -ne $want){ $wrong++ } }
        Write-Worst "weights of $($narrow ? '1.75' : 2) bits$($signed ? ', signed' : '')$($pair ? ', pairs' : ''), $sets sets" $wrong 0 $run $sets 'set of 128 inputs by 32 outputs' } } }
# --- The block form of a gated recurrence (Recur.ps1): the serial solve for the rows' deltas, and a state table to int16 columns.
$script:groups=31; $recurRandom=[Random]::new(17)
$solve=Get-Code ([RecurKernels]::Solve('k')); $solveWrong=0; $solvePackets=0
function Get-Term([long]$a,[long]$c){ ($a*$c+16384) -shr 15 }
function Get-Wrapped([long]$x){ [long]$y=$x -band 0xFFFFFFFFL; if($y -ge 2147483648L){ $y-=4294967296L }; $y }
foreach($case in @(1,26),@(2,26),@(8,26),@(64,26),@(64,31)){
    $rows,$bits=$case; [long]$large=1L -shl ($bits-1); $v=[int[]]::new(128*$rows); $look=[int[]]::new(128*$rows); for($i=0;$i -lt $v.Length;$i++){ $v[$i]=[int]$recurRandom.NextInt64(-$large,$large); $look[$i]=[int]$recurRandom.NextInt64(-$large,$large) }
    $coefficients=[int[]]::new($rows*($rows+1)/2); $at=0; for($t=0;$t -lt $rows;$t++){ $coefficients[$at++]=$recurRandom.Next(1,32768) -shl 16; for($b=0;$b -lt $t;$b++){ $coefficients[$at++]=$recurRandom.Next(-32767,32768) -shr ($bits -eq 31 ? 0 : 4) -shl 16 } }
    $run=Invoke-Kernel $null @((Get-Bytes $v),(Get-Bytes $look),[byte[]]::new(512*$rows),(Get-Bytes $coefficients)) @(@(0,0),@(1,0),@(2,0),@(3,0),$rows) $solve; $got=Get-Ints $run.Data[2]; if($rows -eq 8){ $eight=$run.Packets }
    $want=[long[]]::new(128*$rows); $exact=[double[]]::new(128*$rows); [double]$signal=0; [double]$noise=0; $at=0
    for($t=0;$t -lt $rows;$t++){
        [long]$gate=$coefficients[$at] -shr 16
        for($j=0;$j -lt 128;$j++){
            [long]$r=[long]$v[128*$t+$j]-$look[128*$t+$j]; [double]$plain=$r
            for($b=0;$b -lt $t;$b++){ [long]$c=$coefficients[$at+1+$b] -shr 16; $r-=Get-Term $want[128*$b+$j] $c; $plain-=$exact[128*$b+$j]*$c/32768.0 }
            $want[128*$t+$j]=Get-Wrapped (Get-Term (Get-Wrapped $r) $gate); $exact[128*$t+$j]=$plain*$gate/32768.0
            if($got[128*$t+$j] -ne $want[128*$t+$j]){ $solveWrong++ }
            $signal+=$exact[128*$t+$j]*$exact[128*$t+$j]; $noise+=($got[128*$t+$j]-$exact[128*$t+$j])*($got[128*$t+$j]-$exact[128*$t+$j])
        }
        $at+=$t+1
    }
    if($rows -eq 64 -and $bits -eq 26){ Write-Worst 'a recurrence''s deltas, 64 rows of 128' $solveWrong 0 $run 1 'block of one head'; Write-Result '  against the same in double' $signal $noise 100 $run 1 'block' }
}
Write-Worst "  1, 2, 8 rows and differences that wrap (8 rows: $eight packets)" $solveWrong 0 $run 1 'block'
$columns=Get-Code ([RecurKernels]::Columns('k')); $wrong=0; [double]$signal=0; [double]$noise=0
foreach($largest in 0,1,32767,32768,(1 -shl 24),654311424,1073741823,1073741824,2147483647){
    $table=[int[]]::new(16384); if($largest){ for($i=0;$i -lt 16384;$i++){ $table[$i]=[int]($recurRandom.NextInt64(-$largest,[long]$largest+1) -shr $recurRandom.Next(8)) }; $table[$recurRandom.Next(16384)]=$recurRandom.Next(2) ? $largest : -$largest }
    $run=Invoke-Kernel $null @((Get-Bytes $table),[byte[]]::new(65536),[byte[]]::new(128)) $null $columns
    [long]$most=0; foreach($one in $table){ $most=[Math]::Max($most,[Math]::Abs([long]$one)) }; $up=0; [long]$steps=0
    if($most){ while(($most -shl $up) -lt 0x40000000L){ $up++ }; [long]$d=(($most -shl $up)+16383) -shr 14; $steps=[long][Math]::Floor(2147418112.0/$d) }
    $words=Get-Ints $run.Data[2]; if($words[0] -ne $most -or $words[1] -ne $steps -or $words[2] -ne $up){ $wrong++ }
    for($c=0;$c -lt 128;$c++){ for($n=0;$n -lt 128;$n++){
        # number n of a vector of 64 is input n / 2 of block 2 v + n % 2
        [int]$row=($n -band -64)+(($n -band 1) -shl 5)+(($n -band 63) -shr 1)
        [int]$is=[BitConverter]::ToInt16($run.Data[1],512*$c+2*$n)
        $q=Get-Term (Get-Term ([long]$table[128*$c+$row] -shl $up) $steps) 1
        if($is -ne $q){ $wrong++ }
        if($steps){ [double]$back=$is*[Math]::Pow(2,30-$up)/$steps; $signal+=[double]$table[128*$c+$row]*$table[128*$c+$row]; $noise+=($back-$table[128*$c+$row])*($back-$table[128*$c+$row]) }
    } }
}
Write-Worst 'a state table to int16 columns, one scale' $wrong 0 $run 1 'table'
Write-Result '  and back against the table' $signal $noise 80 $run 1 'table'
$script:groups=15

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
# With Part, one tile at a time and the same tables for both: the same bytes as in one go.
function Test-Parts([string]$Name,[hashtable[]]$Steps,[byte[][]]$Data,[int[]]$Tile,[int]$To,[byte[]]$Whole){   # Tile: bytes from one tile to the next of each argument
    [byte[][]]$now=$Data; [int]$cost=0; [int]$count=0
    foreach($t in 0,1){ $run=Invoke-Kernel $Steps $now @(@(foreach($n in 0..($Data.Length-1)){ ,@($n,($t*$Tile[$n])) })+@(if($Data.Length -lt 4){ 0 })+1); $now=$run.Data; $cost+=$run.Packets; $count+=$run.Instructions }
    [int]$off=0; for([int]$n=0;$n -lt $Whole.Length;$n++){ if($now[$To][$n] -ne $Whole[$n]){ $off++ } }
    Write-Worst $Name $off 0 ([pscustomobject]@{Packets=$cost;Instructions=$count}) ($Whole.Length/128) 'vector'
}
[int]$channels=64;$x=[double[,]]::new(64,$channels);$z=[double[,]]::new(64,$channels);for([int]$r=0;$r -lt 64;$r++){ for([int]$c=0;$c -lt $channels;$c++){ $x[$r,$c]=[Math]::Round([Math]::Clamp(6000*(Get-Normal),-32000,32000));$z[$r,$c]=[Math]::Round([Math]::Clamp(6000*(Get-Normal),-32000,32000)) } }
$record=[byte[]]::new(128+512*2);(New-Bytes 12 @(@(0,2),@(4,2),@(8,14))).CopyTo($record,0);$g=[int[,]]::new(3,$channels);for([int]$c=0;$c -lt $channels;$c++){ $g[0,$c]=$random.Next(-16000,16000);$g[1,$c]=$random.Next(4000,16000);$g[2,$c]=$random.Next(-9000000,9000000);[int]$at=128+512*($c -shr 5)+4*($c -band 31);foreach($half in 0,2){ foreach($which in 0,1){ [BitConverter]::GetBytes([int16]$g[$which,$c]).CopyTo($record,$at+128*$which+$half) } };[BitConverter]::GetBytes([int]($g[2,$c]+8192)).CopyTo($record,$at+256) }
$a=ConvertTo-Tiles $x;$b=ConvertTo-Tiles $z;$run=Invoke-Kernel ([VectorKernels]::ScaleAdd('add')) @($a,$b,$record,[byte[]]::new($a.Length));$y=ConvertFrom-Tiles $run.Data[3] 64 $channels;$signal=0;$noise=0
for([int]$r=0;$r -lt 64;$r++){ for([int]$c=0;$c -lt $channels;$c++){ [double]$e=[Math]::Clamp(($x[$r,$c]*$g[0,$c]+$z[$r,$c]*$g[1,$c]+$g[2,$c])/16384,-32768,32767);$signal+=$e*$e;$noise+=($y[$r,$c]-$e)*($y[$r,$c]-$e) } };Write-Result 'scale and add' $signal $noise 80 $run (64*$channels/64) 'vector'
Test-Parts 'scale and add, a tile at a time' ([VectorKernels]::ScaleAdd('add',$true)) @($a,$b,$record,[byte[]]::new($a.Length)) 4096,4096,0,4096 3 $run.Data[3]
$wide=[double[,]]::new(64,128);for([int]$r=0;$r -lt 64;$r++){ for([int]$c=0;$c -lt 128;$c++){ $wide[$r,$c]=[Math]::Round([Math]::Clamp(6000*(Get-Normal),-32000,32000)) } };$record=[byte[]]::new(384+512*2);(New-Bytes 20 @(@(0,2),@(4,14),@(8,15),@(12,14),@(16,8192))).CopyTo($record,0);[VectorKernels]::SigmoidTable().CopyTo($record,128);$g=[int[,]]::new(4,64)
for([int]$c=0;$c -lt 64;$c++){ $g[0,$c]=$random.Next(-16000,16000);$g[1,$c]=$random.Next(-9000000,9000000);$g[2,$c]=$random.Next(8000,24000);$g[3,$c]=$random.Next(-90000000,90000000);[int]$at=384+512*($c -shr 5)+4*($c -band 31);foreach($half in 0,2){ foreach($which in 0,2){ [BitConverter]::GetBytes([int16]$g[$which,$c]).CopyTo($record,$at+128*$which+$half) } };[BitConverter]::GetBytes([int]($g[1,$c]+8192)).CopyTo($record,$at+128);[BitConverter]::GetBytes([int]($g[3,$c]+16384)).CopyTo($record,$at+384) }
$a=ConvertTo-Tiles $wide;$run=Invoke-Kernel ([VectorKernels]::NormGlu('glu',2)) @($a,$b,$record);$y=ConvertFrom-Tiles $run.Data[1] 64 64;$signal=0;$noise=0
for([int]$r=0;$r -lt 64;$r++){ for([int]$c=0;$c -lt 64;$c++){ [double]$value=($wide[$r,$c]*$g[0,$c]+$g[1,$c])/16384;[double]$gate=($wide[$r,(64+$c)]*$g[2,$c]+$g[3,$c])/32768/4096;[double]$e=2*$value/(1+[Math]::Exp(-$gate));[double]$total=[Math]::Clamp($z[$r,$c]+$e,-32768,32767);[double]$d=$y[$r,$c]-$total;$signal+=$total*$total;$noise+=$d*$d } };Write-Result 'norm, GLU, scale and add' $signal $noise 60 $run (64*64/64) '64 outputs'
Test-Parts 'norm and GLU, a tile at a time' ([VectorKernels]::NormGlu('glu',2,$true)) @($a,$b,$record) 8192,4096,0 1 $run.Data[1]
# --- Scores in steps twice as large, for the same powers.
& {
$half=[double[,]]::new($keys,32);for([int]$c=0;$c -lt $keys;$c++){ for([int]$r=0;$r -lt 32;$r++){ $half[$c,$r]=[Math]::Round($side[$c,$r]/2) } };for([int]$r=0;$r -lt 32;$r++){ [double]$sum=0;for([int]$c=0;$c -lt $keys;$c++){ $exact[$r,$c]=[Math]::Pow(2,$half[$c,$r]/256);$sum+=$exact[$r,$c] };for([int]$c=0;$c -lt $keys;$c++){ $exact[$r,$c]/=$sum } }
$in=ConvertTo-Tiles $half;$run=Invoke-Kernel ([VectorKernels]::SoftmaxDown('softmax',1)) @($in,[byte[]]::new($in.Length),(New-Bytes 256 @(@(0,8),@(4,[float]1))),[byte[]]::new(128));$power=[int16[]]::new($in.Length/2);[Buffer]::BlockCopy($run.Data[1],0,$power,0,$in.Length);$share=Get-Ints $run.Data[3];$signal=0;$noise=0
for([int]$c=0;$c -lt $keys;$c++){ for([int]$r=0;$r -lt 32;$r++){ [double]$p=$power[1024*($c -shr 5)+64*(($c -band 31) -shr 1)+2*$r+($c -band 1)]*[double]$share[$r]/2147483648;[double]$d=$p-$exact[$r,$c];$signal+=$exact[$r,$c]*$exact[$r,$c];$noise+=$d*$d } };Write-Result 'softmax down, scores twice the step' $signal $noise 60 $run (32*$keys/64) 'vector'
}
# --- GELU for values up to 32 and for small ones: 2^e steps apart. A step of x is 2^(e - 11).
& {
foreach($e in 3,0,-2){ $in=Get-Bytes ([uint16[]](0..65535));$record=[byte[]]::new(384);(New-Bytes 16 @(@(0,64),@(4,[Math]::Max($e,0)),@(8,[Math]::Max(-$e,0)),@(12,($e -ge 0 ? 8191 -shr $e : [Math]::Min(32767,(8192 -shl -$e)-1))))).CopyTo($record,0);[VectorKernels]::GeluScaledTable().CopyTo($record,128)
    $run=Invoke-Kernel ([VectorKernels]::GeluScaled('gelu')) @($in,[byte[]]::new(131072),$record);$u=[uint16[]]::new(65536);[Buffer]::BlockCopy($run.Data[1],0,$u,0,131072);[double]$worst=0;[double]$unit=[Math]::Pow(2,$e-11)
    for([int]$n=1;$n -lt 65536;$n++){ [double]$v=($n-32768)*$unit;[double]$y=$v -ge 0 ? $v-$v*(Get-Tail $v) : $v*(Get-Tail (-$v));[double]$t=[Math]::Clamp(2*$y/$unit,-32768,32767);$worst=[Math]::Max($worst,[Math]::Abs($u[$n]-32768-$t)) }
    Write-Worst "GELU, steps of 2^$($e-11)" $worst 5 $run 1024 'vector' }
}
# --- Constants, blanks and half tiles, in 160 rows of 64 channels.
& {
$x=New-Rows 160 64 32768;$tiles=ConvertTo-Tiles $x
$value=[uint16[]]::new(64);for([int]$c=0;$c -lt 32;$c++){ $value[2*$c]=$value[2*$c+1]=32768+$c-9 };$want=$x.Clone();for([int]$r=64;$r -lt 160;$r++){ for([int]$c=0;$c -lt 32;$c++){ $want[$r,(32+$c)]=$c-9 } }
$run=Invoke-Kernel ([LayoutKernels]::Fill('fill')) @($tiles,(Get-Bytes $value),(New-Bytes 128 @(@(0,3),@(4,4096)))) @(@(0,10240),@(1,0),@(2,0));Write-Worst 'a constant for each channel' (Get-Differences $run.Data[0] $want) 0 $run 3 'tile'
$want=$x.Clone();foreach($t in 1,3){ for([int]$r=32*$t+20;$r -lt 32*$t+32;$r++){ for([int]$c=0;$c -lt 64;$c++){ $want[$r,$c]=0 } } }
$run=Invoke-Kernel ([LayoutKernels]::BlankLines('blank')) @($tiles,(New-Bytes 128 @(@(0,2),@(4,8192),@(8,2),@(12,20)))) @(@(0,4096),0,@(1,0));Write-Worst 'blank rows at the ends of lines' (Get-Differences $run.Data[0] $want) 0 $run 24 'vector'
$want=$x.Clone();for([int]$c=0;$c -lt 64;$c++){ $want[(4*32+15),$c]=0 };$run=Invoke-Kernel ([LayoutKernels]::BlankOdd('blank')) @(,$tiles) @(@(0,(4*4096+7*128)),2);Write-Worst 'one blank odd row' (Get-Differences $run.Data[0] $want) 0 $run 2 'vector'
$run=Invoke-Kernel ([LayoutKernels]::Zeros('zeros')) @(,$tiles) @(@(0,128),50);[double]$worst=0;for([int]$n=0;$n -lt $tiles.Length;$n++){ if($run.Data[0][$n] -ne (($n -ge 128 -and $n -lt 6528) ? 0 : $tiles[$n])){ $worst=1 } };Write-Worst 'zeros' $worst 0 $run 50 'vector'
$none=ConvertTo-Tiles ([double[,]]::new(160,64));foreach($pair in @(0,0),@(0,1),@(1,0)){ $want=[double[,]]::new(160,64);for([int]$r=0;$r -lt 112;$r++){ for([int]$c=0;$c -lt 32;$c++){ $want[($r+16*$pair[1]),$c]=$x[($r+16*$pair[0]),$c] } }
    $run=Invoke-Kernel ([LayoutKernels]::MoveHalves('move')) @($tiles,$none,(New-Bytes 128 @(@(0,7),@(4,4096),@(8,4096),@(12,$pair[0]),@(16,$pair[1]))));Write-Worst "half tiles, from $(16*$pair[0]) to $(16*$pair[1])" (Get-Differences $run.Data[1] $want) 0 $run 7 'half tile' }
# Every fourth row, and back.
$run=Invoke-Kernel ([LayoutKernels]::SplitPhases('split')) @($tiles,[byte[]]::new(8192),(New-Bytes 128 @(@(0,1),@(4,4096),@(8,2048),@(12,2048)))) @(@(0,6144),@(1,0),@(2,0));$y=ConvertFrom-Tiles $run.Data[1] 128 32;[double]$worst=0
for([int]$f=0;$f -lt 4;$f++){ for([int]$t=0;$t -lt 32;$t++){ for([int]$c=0;$c -lt 32;$c++){ $worst=[Math]::Max($worst,[Math]::Abs($y[(32*$f+$t),$c]-$x[(32+4*$t-2+$f),(32+$c)])) } } };Write-Worst 'four phases out of rows' $worst 0 $run 64 'vector'
$phase=New-Rows 128 32 32768;$want=[double[,]]::new(160,64);for([int]$f=0;$f -lt 4;$f++){ for([int]$t=0;$t -lt 32;$t++){ for([int]$c=0;$c -lt 32;$c++){ $want[(32+4*$t-2+$f),$c]=$phase[(32*$f+$t),$c] } } }
$run=Invoke-Kernel ([LayoutKernels]::JoinPhases('join')) @((ConvertTo-Tiles $phase),$none,(New-Bytes 128 @(@(0,1),@(4,2048),@(8,4096),@(12,2048)))) @(@(0,0),@(1,4096),@(2,0));Write-Worst 'rows out of four phases' (Get-Differences $run.Data[1] $want) 0 $run 64 'vector'
}
# --- Sound to tiles and to frames.
& {
$sound=[int16[]]::new(2048);for([int]$n=0;$n -lt 2048;$n++){ $sound[$n]=$random.Next(-32768,32768) };$run=Invoke-Kernel ([LayoutKernels]::StereoIn('stereo')) @((Get-Bytes $sound),(New-Bytes 128 @(,@(0,4))),[byte[]]::new(8192)) @(@(0,128),@(0,2176),@(1,0),@(2,0));$want=[double[,]]::new(128,32)
for([int]$t=0;$t -lt 128;$t++){ foreach($c in 0,1){ for([int]$n=0;$n -lt 8;$n++){ $want[$t,(8*$c+4*(($n -shr 1) -band 1)+2*($n -shr 2)+($n -band 1))]=$sound[1024*$c+64+4*$t-2+$n] } } };Write-Worst 'stereo sound, kernel 8 stride 4' (Get-Differences $run.Data[2] $want) 0 $run 16 '64 samples'
foreach($size in @(4096,1024),@(512,128)){ [int]$points=$size[0];[int]$hop=$size[1];[int]$long=31*$hop+$points;$sound=[int16[]]::new($long);for([int]$n=0;$n -lt $long;$n++){ $sound[$n]=$random.Next(-32768,32768) };$window=[int16[]]::new($points);for([int]$n=0;$n -lt $points;$n++){ $window[$n]=[Math]::Round(8192*(1-[Math]::Cos(2*[Math]::PI*$n/$points))) }
    $run=Invoke-Kernel ([LayoutKernels]::FramesIn('frames',$points,$hop)) @((Get-Bytes $sound),[byte[]]::new(128*$points),(Get-Bytes $window));$got=Get-Ints $run.Data[1];[double]$worst=0;for([int]$f=0;$f -lt 32;$f++){ for([int]$n=0;$n -lt $points;$n++){ $worst=[Math]::Max($worst,[Math]::Abs($got[32*$n+$f]-[int]$sound[$f*$hop+$n]*$window[$n])) } };Write-Worst "windowed frames, $points by $hop" $worst 0 $run ($points/2) '64 samples'
    # And back: random frames, windowed, added up.
    $in=[int[]]::new(32*$points);for([int]$n=0;$n -lt $in.Length;$n++){ $in[$n]=$random.Next(-134217728,134217728) };$back=[int[]]::new($points);for([int]$n=0;$n -lt $points;$n++){ $back[$n]=[Math]::Round(200000*(1-[Math]::Cos(2*[Math]::PI*$n/$points))/2) }
    $run=Invoke-Kernel ([LayoutKernels]::FramesOut('frames',$points,$hop)) @((Get-Bytes $in),[byte[]]::new(4*(31*$hop+$points)),(Get-Bytes $back));$got=Get-Ints $run.Data[1];$sum=[double[]]::new($long);for([int]$f=0;$f -lt 32;$f++){ for([int]$n=0;$n -lt $points;$n++){ $sum[$f*$hop+$n]+=$in[32*$n+$f]*($back[$n]/2147483648) } };[double]$worst=0;for([int]$n=0;$n -lt $long;$n++){ $worst=[Math]::Max($worst,[Math]::Abs($got[$n]-$sum[$n])) }
    Write-Worst "overlap and add, $points by $hop" $worst 2 $run ($points/2) '64 samples' }
}
# --- Lines of a spectrum to tiles, eight lines each, two channels; and one tile back to spectra of twelve signals.
& {
$bins=[int[]]::new(2*24*64);for([int]$n=0;$n -lt $bins.Length;$n++){ $bins[$n]=$random.Next(-134217728,134217728) };[double]$gain=[int](0.1/4096*2147483648)/2147483648;$run=Invoke-Kernel ([LayoutKernels]::LinesIn('lines')) @((Get-Bytes $bins),(New-Bytes 128 @(@(0,4),@(4,4096),@(8,[int]($gain*2147483648)))),[byte[]]::new(16384)) @(@(0,0),@(0,6144),@(1,0),@(2,0));[double]$worst=0
$y=ConvertFrom-Tiles $run.Data[2] 128 64;for([int]$l=0;$l -lt 4;$l++){ for([int]$n=0;$n -lt 8;$n++){ foreach($c in 0,1){ foreach($i in 0,1){ for([int]$f=0;$f -lt 32;$f++){ $worst=[Math]::Max($worst,[Math]::Abs($y[(32*$l+$f),(4*$n+2*$c+$i)]-$bins[1536*$c+64*(4*$l+$n)+32*$i+$f]*$gain)) } } } } };Write-Worst 'spectrum lines to tiles' $worst 0.6 $run 64 'vector'
$small=New-Rows 64 32 30000;$run=Invoke-Kernel ([LayoutKernels]::LinesOut('lines',12)) @((ConvertTo-Tiles $small),[byte[]]::new(3072),(New-Bytes 128 @(@(0,(20000*65537)),@(4,9),@(8,(256+512*77)))),(New-Bytes 128 @(,@(0,256))));$got=Get-Ints $run.Data[1];[double]$worst=0
for([int]$s=0;$s -lt 24;$s++){ for([int]$f=0;$f -lt 32;$f++){ $worst=[Math]::Max($worst,[Math]::Abs($got[32*$s+$f]-($small[$f,$s]*20000/512+77))) } };Write-Worst 'a tile to spectra' $worst 0.51 $run 24 'vector'
$some=Invoke-Kernel ([LayoutKernels]::LinesOut('some',4,8)) @((ConvertTo-Tiles $small),[byte[]]::new(1024),(New-Bytes 128 @(@(0,(20000*65537)),@(4,9),@(8,(256+512*77)))),(New-Bytes 128 @(,@(0,256))));$part=Get-Ints $some.Data[1];[double]$worst=0
for([int]$n=0;$n -lt 256;$n++){ $worst=[Math]::Max($worst,[Math]::Abs($part[$n]-$got[512+$n])) };Write-Worst 'a tile to spectra, signals 8 to 11 only' $worst 0 $some 8 'vector'
# Many lines in one call are the same as one call a line, each with numbers of its own.
$three=New-Rows 96 32 30000;$answers=New-Bytes 384 @(@(0,(20000*65537)),@(4,9),@(8,(256+512*77)),@(128,(-15000*65537)),@(132,7),@(136,(64+128*5)),@(256,(32767*65537)),@(260,11),@(264,(1024-2048*9)))
$down=Invoke-Kernel ([LayoutKernels]::LinesOut('down',4,4,$true)) @((ConvertTo-Tiles $three),[byte[]]::new(4096),$answers,(New-Bytes 256 @(@(0,1024),@(4,3),@(128,256),@(132,0),@(136,128))));$all=Get-Ints $down.Data[1];[double]$worst=0
foreach($l in 0..2){ $tile=[double[,]]::new(32,32);for([int]$f=0;$f -lt 32;$f++){ for([int]$s=0;$s -lt 32;$s++){ $tile[$f,$s]=$three[(32*$l+$f),$s] } };$own=[byte[]]::new(128);[Buffer]::BlockCopy($answers,(256,0,128)[$l],$own,0,128)
    $one=Get-Ints (Invoke-Kernel ([LayoutKernels]::LinesOut('one',4,4)) @((ConvertTo-Tiles $tile),[byte[]]::new(4096),$own,(New-Bytes 128 @(,@(0,1024))))).Data[1]
    for([int]$s=0;$s -lt 4;$s++){ for([int]$n=0;$n -lt 64;$n++){ $worst=[Math]::Max($worst,[Math]::Abs($all[256*$s+64*$l+$n]-$one[256*$s+$n])) } } };Write-Worst 'three tiles to spectra in one call' $worst 0 $down 24 'vector'
[int[]]$gains=0.1,0.03,0.2,0.07|ForEach-Object{ $_/4096*2147483648 };$run=Invoke-Kernel ([LayoutKernels]::LinesIn('gains',$true)) @((Get-Bytes $bins),(New-Bytes 256 @(@(0,4),@(4,4096),@(128,$gains[0]),@(132,$gains[1]),@(136,$gains[2]),@(140,$gains[3]))),[byte[]]::new(16384)) @(@(0,0),@(0,6144),@(1,0),@(2,0));[double]$worst=0
$y=ConvertFrom-Tiles $run.Data[2] 128 64;for([int]$l=0;$l -lt 4;$l++){ for([int]$n=0;$n -lt 8;$n++){ foreach($c in 0,1){ foreach($i in 0,1){ for([int]$f=0;$f -lt 32;$f++){ $worst=[Math]::Max($worst,[Math]::Abs($y[(32*$l+$f),(4*$n+2*$c+$i)]-[Math]::Clamp($bins[1536*$c+64*(4*$l+$n)+32*$i+$f]*$gains[$l]/2147483648,-32768,32767))) } } } } };Write-Worst 'spectrum lines to tiles, a gain a line' $worst 0.6 $run 64 'vector'
foreach($signals in 8,4){ $run=Invoke-Kernel ([LayoutKernels]::PhasesOut('phases',$signals)) @((ConvertTo-Tiles $small),[byte[]]::new(1024*$signals),(New-Bytes 128 @(@(0,(20000*65537)),@(4,3),@(8,(4+8*77)))),(New-Bytes 128 @(@(0,2),@(4,2048),@(8,1024))));$got=Get-Ints $run.Data[1];[double]$worst=0
    for([int]$s=0;$s -lt $signals;$s++){ for([int]$n=0;$n -lt 256;$n++){ $worst=[Math]::Max($worst,[Math]::Abs($got[256*$s+$n]-($small[($n -shr 2),(4*$s+($n -band 3))]*20000/8+77))) } };Write-Worst "four phases to sound, $signals signals" $worst 0 $run ($signals*8) 'vector' }
$in=[int[]]::new(1024);for([int]$n=0;$n -lt 1024;$n++){ $in[$n]=$random.Next(-3000000,3000000) };$run=Invoke-Kernel ([LayoutKernels]::Pcm('pcm')) @((Get-Bytes $in),(New-Bytes 128 @(@(0,4),@(4,6),@(8,2048),@(12,2048))),[byte[]]::new(512)) @(@(0,0),@(0,1024),@(1,0),@(2,0));$got=[int16[]]::new(256);[Buffer]::BlockCopy($run.Data[2],0,$got,0,512);[double]$worst=0
for([int]$n=0;$n -lt 128;$n++){ foreach($c in 0,1){ $worst=[Math]::Max($worst,[Math]::Abs($got[2*$n+$c]-[Math]::Clamp(($in[256*$c+$n]+$in[512+256*$c+$n+2])/64.0,-32768.0,32767.0))) } };Write-Worst 'two branches to stereo PCM' $worst 0.51 $run 4 '64 numbers'
}
# --- The largest value of each of three lines, a tile of two blocks each. The largest stands anywhere, and one line's is -32,768.
& {
$x=New-Rows 96 64 9000;foreach($p in @(5,40,-20011),@(37,3,31003),@(95,63,-32768)){ $x[$p[0],$p[1]]=$p[2] };$run=Invoke-Kernel ([NormKernels]::LinePeaks('peaks')) @((ConvertTo-Tiles $x),[byte[]]::new(384),(New-Bytes 128 @(@(0,3),@(4,2))));$got=[int16[]]::new(192);[Buffer]::BlockCopy($run.Data[1],0,$got,0,384);[double]$worst=0
for([int]$n=0;$n -lt 192;$n++){ $worst=[Math]::Max($worst,[Math]::Abs($got[$n]-@(20011,31003,32767)[[Math]::Floor($n/64)])) };Write-Worst 'largest value of a line' $worst 0 $run 96 'vector'
}
# --- A norm over all rows and channels: its sums, its numbers, and the way back. 96 rows of 64 channels, of which channels 4 to 19 of each 32 count.
& {
$x=New-Rows 96 64 3000;for([int]$r=0;$r -lt 96;$r++){ for([int]$c=0;$c -lt 64;$c++){ $x[$r,$c]+=$r*$c } };$run=Invoke-Kernel ([NormKernels]::Moments('sums',2)) @((ConvertTo-Tiles $x),[byte[]]::new(1024)) @(@(0,0),@(1,0),3);$got=Get-Ints $run.Data[1];$moments=$run.Data[1];[double]$worst=0
for([int]$c=0;$c -lt 64;$c++){ $sum=[long[]]::new(4);for([int]$r=0;$r -lt 96;$r++){ [int]$v=$x[$r,$c];[int]$a=$v -shr 8;[int]$b=$v -band 255;$sum[0]+=$v;$sum[1]+=$a*$a;$sum[2]+=$a*$b;$sum[3]+=$b*$b };for([int]$q=0;$q -lt 4;$q++){ $worst=[Math]::Max($worst,[Math]::Abs($got[128*($c -shr 5)+32*$q+($c -band 31)]-$sum[$q])) } };Write-Worst 'sums for a mean and a variance' $worst 0 $run 96 'vector'
$run=Invoke-Kernel ([NormKernels]::ShiftRecord('shift')) @(,$moments) @(@(0,0),1,2);$less=Get-Ints $run.Data[0];[double]$worst=0;for([int]$n=0;$n -lt 128;$n++){ $worst=[Math]::Max($worst,[Math]::Abs($less[$n]-($got[$n] -shr ($n -lt 32 ? 1 : 2)))) };Write-Worst 'sums in smaller steps' $worst 0 $run 4 'vector'
[double]$sum=0;[double]$square=0;for([int]$r=0;$r -lt 96;$r++){ for([int]$c=0;$c -lt 64;$c++){ if(($c -band 31) -ge 4 -and ($c -band 31) -lt 20){ $sum+=$x[$r,$c];$square+=$x[$r,$c]*$x[$r,$c] } } };[int]$count=96*32;[double]$mean=$sum/$count;[double]$sigma=[Math]::Sqrt($square/$count-$mean*$mean+7)
$want=[double[,]]::new(3,96);$most=[double[]]::new(3);$numbers=[byte[]]::new(1152);foreach($q in 0..2){ for([int]$c=0;$c -lt 96;$c++){ $want[$q,$c]=@(4000,9000,2000)[$q]*(Get-Normal);$most[$q]=[Math]::Max($most[$q],[Math]::Abs($want[$q,$c])) };for([int]$c=0;$c -lt 96;$c++){ [BitConverter]::GetBytes([int]($want[$q,$c]/$most[$q]*1073741824)).CopyTo($numbers,384*($c -shr 5)+128*$q+4*($c -band 31)) } }
$record=[byte[]]::new(384);(New-Bytes 40 @(@(0,2),@(4,[float](1/$count)),@(8,[float]7),@(12,3),@(16,512),@(20,128),@(24,1536),@(28,[float]$most[0]),@(32,[float]$most[1]),@(36,[float]$most[2]))).CopyTo($record,0);foreach($c in 4..19){ [BitConverter]::GetBytes(-1).CopyTo($record,256+4*$c) }
foreach($known in $false,$true){ $run=$known ? (Invoke-Kernel ([NormKernels]::NormNumbers('norm',$true)) @($kept,[byte[]]::new(1664),$record,$numbers)) : (Invoke-Kernel ([NormKernels]::NormNumbers('norm',$false)) @($moments,[byte[]]::new(1664),$record,$numbers));if(!$known){ $kept=$run.Data[2] };$got=Get-Ints $run.Data[1];[int]$shift=$got[384];[double]$unit=[Math]::Pow(2,$shift);[double]$worst=0;[double]$far=0
    for([int]$c=0;$c -lt 96;$c++){ [int]$at=128*($c -shr 5)+($c -band 31);[int]$g=($got[$at] -shl 16) -shr 16;$worst=[Math]::Max($worst,[Math]::Abs($g/$unit-$want[0,$c]/$sigma)/($most[0]/$sigma));$far=[Math]::Max($far,[Math]::Abs(($got[$at+32]-$unit/2)/$unit-($want[1,$c]-$mean/$sigma*$want[2,$c]))/($most[1]+[Math]::Abs($mean/$sigma)*$most[2])) }
    Write-Worst ($known ? 'gains, mean known, parts of 100,000' : 'gains of a norm, parts of 100,000') (1e5*$worst) 7 $run 3 'block';if($far -gt 1e-6){ $script:failed++;"FAIL a norm's offsets are $far of the largest off" } }
# The same sums as one record of two blocks and as 100, seven times, and as 2,500: a tensor may be worked through in pieces of any size.
[int]$differ=0;[byte[]]$parted=$record.Clone();foreach($pieces in @(100)*7+2500){ [BitConverter]::GetBytes(2*$pieces).CopyTo($parted,0);$one=[int[]]::new(256);$many=[int[]]::new(256*$pieces);[int]$most=($pieces -gt 1000 ? 800000 : 2000000)
    for([int]$c=0;$c -lt 256;$c++){ for([int]$q=0;$q -lt $pieces;$q++){ [int]$part=$random.Next(($c -band 127) -lt 32 ? -300000 : 40000,$most);$many[256*$q+$c]=$part;$one[$c]+=$part } }
    $run=Invoke-Kernel ([NormKernels]::NormNumbers('norm',$false)) @((Get-Bytes $one),[byte[]]::new(1664),$record,$numbers);$cut=Invoke-Kernel ([NormKernels]::NormNumbers('norm',$false)) @((Get-Bytes $many),[byte[]]::new(1664),$parted,$numbers)
    $got=(Get-Ints $run.Data[1])+(Get-Ints $run.Data[2])[40,41];$also=(Get-Ints $cut.Data[1])+(Get-Ints $cut.Data[2])[40,41];for([int]$c=0;$c -lt $got.Length;$c++){ if($got[$c] -ne $also[$c]){ $differ++ } } }
Write-Worst 'a norm from sums in one piece or 2,500' $differ 0 $cut 5000 'block'
$run=Invoke-Kernel ([NormKernels]::BackNumbers('back')) @($kept,[byte[]]::new(128),(New-Bytes 128 @(@(0,[float]0.7),@(4,[float]3))));$got=Get-Ints $run.Data[1];[double]$unit=[Math]::Pow(2,$got[1]);[double]$e=0.7*$sigma;Write-Worst 'back from a norm, parts of 100,000' (1e5*[Math]::Max([Math]::Abs(($got[0] -band 65535)/$unit-$e)/$e,[Math]::Abs(($got[2]-$unit/2)/$unit-3*$mean)/[Math]::Abs(3*$mean))) 7 $run 1 'norm'
}
# --- 16-bit data by 16-bit weights: PSC's matrix kernel in MatrixUnit, its planes to 16 bits in QEMU, against the exact sum. Both weight planes and all six output planes are used.
[type]$tap=$library.GetType('HexagonTap',$true);[type]$matrix=$library.GetType('HexagonMatrixBuilder',$true)
# x starts at row Halo; Weights are taps by inputs by outputs. Returns the 16-bit tiles.
function Invoke-Matrix([byte[]]$X,[int]$From,[object]$Taps,[int]$InputBlocks,[int]$Groups,[int]$Halves,[int]$Tiles,[byte[]]$Panels,[byte[]]$Tables){
    [int]$one=2048*$Tiles*$Groups*2;[int]$w=($X.Length+2047) -band -2048;[int]$t=$w+$Panels.Length;[int]$p=($t+$Tables.Length+2047) -band -2048;$memory=[byte[]]::new($p+6*$one);$X.CopyTo($memory,0);$Panels.CopyTo($memory,$w);$Tables.CopyTo($memory,$t)
    $unit=[MatrixUnit]::new($memory);$unit.Call($catalog,$matrix::Build($catalog,'step',[MatrixNumbers]::Kernel($library,$InputBlocks,$Groups,$Taps,$one,$Halves)),[long[]]@($From,$From,$w,$t,$Tiles,$p));,$memory[$p..($p+6*$one-1)]
}
function Test-Matrix([string]$Name,[object]$Taps,[int[]]$Shifts,[int]$In,[int]$Out,[int]$Halo,[double]$Size,[double]$Least,[int]$Loud=6000,[switch]$Fourth){
    [int]$rows=64;$x=[double[,]]::new($rows+64*$Halo,$In);for([int]$r=0;$r -lt $x.GetLength(0);$r++){ for([int]$c=0;$c -lt $In;$c++){ $x[$r,$c]=[Math]::Round([Math]::Clamp($Loud*(Get-Normal),-32000,32000)) } }
    $w=[double[,,]]::new($Shifts.Length,$In,$Out);$b=[double[]]::new($Out);for([int]$o=0;$o -lt $Out;$o++){ [double]$scale=$Size*[Math]::Pow(4,$random.NextDouble());$b[$o]=500*(Get-Normal);for([int]$k=0;$k -lt $Shifts.Length;$k++){ for([int]$i=0;$i -lt $In;$i++){ $w[$k,$i,$o]=$scale*(Get-Normal) } } }
    if($Fourth -and ![MatrixNumbers]::FourthFits($w)){ $script:failed++;"FAIL the fourth product should fit in: $Name" }
    [int]$groups=($Out+63) -shr 6;[int]$halves=$Out -le 32 ? 1 : 2;[int]$blocks=($In+31) -shr 5;$made=[MatrixNumbers]::Tables($w,$b);$planes=Invoke-Matrix (ConvertTo-Tiles $x) (2048*$Halo*$blocks) $Taps $blocks $groups $halves 2 $made[0] $made[1];[int]$one=8192*$groups
    $run=Invoke-Kernel ([MatrixKernels]::JoinPlanes('join',$false,$Fourth)) @($planes,[byte[]]::new(2048*$groups*$halves*2),(New-Bytes 128 @(@(0,(2*$groups*$halves)),@(4,$one),@(8,(2048*(3-$halves))),@(12,2048))));$y=ConvertFrom-Tiles $run.Data[1] $rows $Out;[double]$signal=0;[double]$noise=0
    for([int]$r=0;$r -lt $rows;$r++){ for([int]$o=0;$o -lt $Out;$o++){ [double]$e=$b[$o];for([int]$k=0;$k -lt $Shifts.Length;$k++){ [int]$from=$r+32*$Halo+$Shifts[$k];for([int]$i=0;$i -lt $In;$i++){ $e+=$x[$from,$i]*$w[$k,$i,$o] } };$e=[Math]::Clamp($e,-32768,32767);$signal+=$e*$e;$noise+=($y[$r,$o]-$e)*($y[$r,$o]-$e) } }
    Write-Result $Name $signal $noise $Least $run (2*$groups*$halves*16) 'vector of the join'
}
Test-Matrix '16 by 16 bits, kernel 1' $tap::Line(1,1,0) @(,0) 96 64 0 0.03 72
Test-Matrix '16 by 16 bits, kernel 3, distance 5' $tap::Line(3,5,0) @(-5,0,5) 64 32 1 0.02 72
Test-Matrix '16 by 16 bits, 3 by 3 image' $tap::Image(3,3,1) @(-33,-32,-31,-1,0,1,31,32,33) 32 64 2 0.015 70
# Quiet rows and results in fine steps: the product of the low bytes counts. Without it, and with it.
Test-Matrix 'a quiet signal, three products' $tap::Line(1,1,0) @(,0) 96 64 0 0.6 25 -Loud 40
Test-Matrix 'a quiet signal, all four' $tap::Line(1,1,0) @(,0) 96 64 0 0.6 42 -Loud 40 -Fourth
& { $w=[double[,,]]::new(1,3456,1);foreach($most in 0.4,30){ for([int]$i=0;$i -lt 3456;$i++){ $w[0,$i,0]=$most*(2*$random.NextDouble()-1) };if([MatrixNumbers]::FourthFits($w) -ne ($most -lt 1)){ $script:failed++;"FAIL whether the fourth product fits, weights up to $most" } } }
# --- Both inputs live: 64 rows of 96 by a tensor of 96 rows and 32 outputs, each output with a share of its own for a scale, as attention's second product has it.
& {
$x=[double[,]]::new(64,96);$z=[double[,]]::new(96,32);for([int]$i=0;$i -lt 96;$i++){ for([int]$r=0;$r -lt 64;$r++){ $x[$r,$i]=[Math]::Round([Math]::Clamp(6000*(Get-Normal),-32000,32000)) };for([int]$o=0;$o -lt 32;$o++){ $z[$i,$o]=[Math]::Round([Math]::Clamp(3000*(Get-Normal),-32000,32000)) } }
$share=[int[]]::new(32);for([int]$o=0;$o -lt 32;$o++){ $share[$o]=2147483647*[Math]::Pow(2,-1.1-6*$random.NextDouble()) };$run=Invoke-Kernel ([MatrixKernels]::ShareNumbers('share')) @((Get-Bytes $share),[byte[]]::new(384));$ratio=$run.Data[1];$got=Get-Ints $ratio;[double]$worst=0
for([int]$o=0;$o -lt 32;$o++){ [double]$is=($got[32+$o] -band 65535)/32768*[Math]::Pow(2,-2-$got[64+$o]);$worst=[Math]::Max($worst,[Math]::Abs($is/($share[$o]/2147483648)-1)) };Write-Worst 'shares as L and ratio, of 100,000' (1e5*$worst) 13 $run 32 'output'
$steps=[int[]]::new(32);[Buffer]::BlockCopy($ratio,256,$steps,0,128);$run=Invoke-Kernel ([MatrixKernels]::LiveWeights('live')) @((ConvertTo-Tiles $z),[byte[]]::new(2*3*2048),(New-Bytes 128 @(@(0,3),@(4,2048),@(8,6144),@(12,[uint32]0x80008000L))),[byte[]]::new(256));$panels=$run.Data[1];$sums=$run.Data[3]
[double]$worst=0;for([int]$i=0;$i -lt 96;$i++){ for([int]$o=0;$o -lt 32;$o++){ [int]$at=2048*($i -shr 5)+128*(($i -band 31) -shr 2)+4*$o+($i -band 3);[int]$hi=$panels[$at];[int]$lo=$panels[6144+$at];if($hi -gt 127){ $hi-=256 };if($lo -gt 127){ $lo-=256 };$worst=[Math]::Max($worst,[Math]::Abs(256*$hi+$lo-$z[$i,$o])) } };Write-Worst 'a live tensor as weights' $worst 0 $run 48 'vector'
$run=Invoke-Kernel ([MatrixKernels]::LiveTables('live')) @($sums,[byte[]]::new(3072),(Get-Bytes $steps));$laid=$run;$planes=Invoke-Matrix (ConvertTo-Tiles $x) 0 $tap::Line(1,1,0) 3 1 1 2 $panels $run.Data[1]
$record=$ratio.Clone();(New-Bytes 16 @(@(0,2),@(4,8192),@(8,4096),@(12,2048))).CopyTo($record,0);$run=Invoke-Kernel ([MatrixKernels]::JoinPlanes('join',$true)) @($planes,[byte[]]::new(4096),$record);$y=ConvertFrom-Tiles $run.Data[1] 64 32;$signal=0;$noise=0
for([int]$r=0;$r -lt 64;$r++){ for([int]$o=0;$o -lt 32;$o++){ [double]$e=0;for([int]$i=0;$i -lt 96;$i++){ $e+=$x[$r,$i]*$z[$i,$o] };$e*=$share[$o]/2147483648/16384;$signal+=$e*$e;$noise+=($y[$r,$o]-$e)*($y[$r,$o]-$e) } };Write-Result 'a product of two live tensors' $signal $noise 55 $run 32 'vector of the join'
'     its column tables: {0} packets for 32 outputs' -f $laid.Packets
}
# --- A recurrence in 64 rows: RecurrenceKernels' kernels one behind the other, as a program runs them, and what the matrix unit does between them in halves, against the recurrence row by row. Floats by FloatStand, packets by steps that take the same places.
class RecurrenceTrial {
    # sum += a b for matrices by rows
    static [void] Add([double[]]$sum,[double[]]$a,[double[]]$b,[int]$rows,[int]$inner,[int]$columns){for([int]$r=0;$r -lt $rows;$r++){for([int]$i=0;$i -lt $inner;$i++){[double]$x=$a[$r*$inner+$i];if($x -ne 0){[int]$to=$r*$columns;[int]$from=$i*$columns;for([int]$c=0;$c -lt $columns;$c++){$sum[$to+$c]+=$x*$b[$from+$c]}}}}}
    static [int] Place([int]$r,[int]$c,[int]$across,[int]$down){return ($across*($c -shr 5)+$down*($r -shr 5))/2+64*(($r -band 31) -shr 1)+2*($c -band 31)+($r -band 1)}
    # $three: three tiles for the lower triangle of 64 by 64
    static [double[]] Read([byte[]]$tiles,[int]$rows,[int]$columns,[int]$across,[int]$down,[bool]$three){[double[]]$x=[double[]]::new($rows*$columns);for([int]$r=0;$r -lt $rows;$r++){for([int]$c=0;$c -lt $columns;$c++){if($three -and $c -ge 32 -and $r -lt 32){continue};$x[$r*$columns+$c]=[double][BitConverter]::ToHalf($tiles,2*[RecurrenceTrial]::Place($r,$c,$across,$down))}};return $x}
    static [byte[]] Write([double[]]$x,[int]$rows,[int]$columns,[int]$across,[int]$down,[bool]$three){[int]$size=2*$rows*$columns;if($three){$size=6144};[byte[]]$tiles=[byte[]]::new($size);for([int]$r=0;$r -lt $rows;$r++){for([int]$c=0;$c -lt $columns;$c++){if($three -and $c -ge 32 -and $r -lt 32){continue};[BitConverter]::GetBytes([Half]$x[$r*$columns+$c]).CopyTo($tiles,2*[RecurrenceTrial]::Place($r,$c,$across,$down))}};return $tiles}
}
& { $random=[Random]::new(97); $groups_=63; $script:spent=[ordered]@{}
function Step([string]$Name,[byte[][]]$Data,[object[]]$At){ $steps=[RecurrenceKernels]::$Name('k'); $script:spent[$Name]+=(Invoke-Kernel $null $Data $At (Get-Code ([FloatStand]::Like($steps)) -Groups $groups_)).Packets; (Invoke-Kernel $null $Data $At (Get-Code ([FloatStand]::Lower($steps)) -Groups $groups_)).Data }
function Word([double]$X){ [BitConverter]::SingleToInt32Bits([float]$X) }; function Room([int]$Bytes){ ,[byte[]]::new($Bytes) }
$heads=3; $table=[byte[]][RecurrenceKernels]::Constants(); $q=[double[]]::new(8192); $k=[double[]]::new(8192); $v=[double[]]::new(8192); $side=[double[]]::new(8192); $s=[double[]]::new(16384); $logits=[int[]]::new(8192)
for([int]$r=0;$r -lt 64;$r++){ $a=0.5+4*$random.NextDouble(); $b=0.2+4*$random.NextDouble(); $c=[Math]::Pow(2,3*$random.NextDouble()); for([int]$i=0;$i -lt 128;$i++){ $n=128*$r+$i; $q[$n]=0.1*$a*(Get-Normal); $k[$n]=0.1*$b*(Get-Normal)+($i -eq 7 ? 0.3 : 0); $v[$n]=$c*(Get-Normal); $side[$n]=0.5*(Get-Normal); $logits[$n]=[int](4*(Get-Normal)*16777216) } }
for([int]$i=0;$i -lt 16384;$i++){ $s[$i]=(Get-Normal) }; $whole={ param([double[]]$x) $b=[int[]]::new($x.Length); for([int]$i=0;$i -lt $x.Length;$i++){ $b[$i]=[int][Math]::Round($x[$i]*16777216) }; ,(Get-Bytes $b) }
# the layer's own numbers: shifts and exponents for 48 keeps
$shift=[int[]]::new(96); $lay=[byte[]]::new(1152); for([int]$i=0;$i -lt 96;$i++){ $keep=$i -lt 48; $shift[$i]=$keep ? [int](16777216*(-5+15*$random.NextDouble())) : 0; [double]$a=$keep ? 0.004+0.3*$random.NextDouble() : 0; [BitConverter]::GetBytes($shift[$i]).CopyTo($lay,4*$i); [BitConverter]::GetBytes([float]($a/[Math]::Log(2)*16777216)).CopyTo($lay,384+4*$i); [BitConverter]::GetBytes([int]($keep ? -1 : 0)).CopyTo($lay,768+4*$i) }
$fades=(Step 'Fades' @((Get-Bytes $logits),(Room 32768),$table,$lay) @(@(0,0),@(1,0),@(2,0),@(3,0),0,64))[1]; [double]$worstF=0;[double]$worstG=0
for([int]$r=0;$r -lt 64;$r++){ for([int]$i=0;$i -lt 96;$i++){ [double]$x=($logits[128*$r+32+$i]+$shift[$i])/16777216.0; [double]$got=[BitConverter]::ToSingle($fades,512*$r+128+4*$i); if($i -lt 48){ [double]$a=[BitConverter]::ToSingle($lay,384+4*$i)*[Math]::Log(2)/16777216; $worstF=[Math]::Max($worstF,[Math]::Abs($got-[Math]::Exp(-$a*[Math]::Log(1+[Math]::Exp($x))))) }else{ $want=1/(1+[Math]::Exp(-$x)); $worstG=[Math]::Max($worstG,[Math]::Abs($got/$want-1)) } } }
$none=[pscustomobject]@{Packets=0;Instructions=0}; Write-Worst 'keeps, in millionths' ([Math]::Round(1e6*$worstF,2)) 3 $none 1 'head'; Write-Worst 'rates, in millionths of each' ([Math]::Round(1e6*$worstG,2)) 5 $none 1 'head'
# the head: units, products of keys, then value head 5
$one=Word 1; $down=8192; $tilesOf={ param($x,$worth) (Step 'Halves' @((& $whole $x),(Room 16384)) @(@(0,0),@(1,0),(Word ($worth/16777216)),2,2048,$down))[1] }
$unit={ param($x) $raw=& $tilesOf $x 1; $sum=(Step 'Squares' @($raw,(Room 256)) @(@(0,0),@(1,0),0,0,2048,$down))[1]; $root=(Step 'Roots' @($sum,(Room 128)) @(@(0,0),@(1,0),$one,(Word 1e-6),$one))[1]; (Step 'Scale' @($raw,(Room 16384),$root) @(@(0,0),@(1,0),@(2,0),0,2048,$down))[1] }
$kt=& $unit $k; $qt=& $unit $q; $unitK=[RecurrenceTrial]::Read($kt,64,128,2048,$down,$false); $unitQ=[RecurrenceTrial]::Read($qt,64,128,2048,$down,$false); [double]$worst=0
for([int]$r=0;$r -lt 64;$r++){ [double]$l=0;for([int]$i=0;$i -lt 128;$i++){ $l+=$k[128*$r+$i]*$k[128*$r+$i] }; $l=1/[Math]::Sqrt($l+1e-6); for([int]$i=0;$i -lt 128;$i++){ $worst=[Math]::Max($worst,[Math]::Abs($unitK[128*$r+$i]-$k[128*$r+$i]*$l)) } }; Write-Worst 'unit keys, in 2^-12' ([Math]::Round($worst*4096,2)) 2 $none 1 'head'
$turned=(Step 'Turn' @($kt,(Room 16384)) @(@(0,0),@(1,0),0,0,2048,$down,2048,4096))[1]; $back=[RecurrenceTrial]::Read($turned,128,64,2048,4096,$false); [double]$worst=0; for([int]$r=0;$r -lt 64;$r++){ for([int]$i=0;$i -lt 128;$i++){ $worst=[Math]::Max($worst,[Math]::Abs($back[64*$i+$r]-$unitK[128*$r+$i])) } }; Write-Worst 'keys turned' $worst 0 $none 1 'head'
$kk=[double[]]::new(4096); [RecurrenceTrial]::Add($kk,$unitK,$back,64,128,64); $qk=[double[]]::new(4096); [RecurrenceTrial]::Add($qk,$unitQ,$back,64,128,64); $kk=[RecurrenceTrial]::Write($kk,64,64,2048,2048,$true); $qk=[RecurrenceTrial]::Write($qk,64,64,2048,2048,$true)
$head=5; $record=(Step 'Record' @($fades,(Room 1664)) @(@(0,(128+4*$head)),@(0,(320+4*$head)),@(1,0)))[1]; $chain=(Step 'Chain' @($record,(Room 6144),$table) @(@(0,0),@(1,0),@(2,0)))[1]
$f=[double[]]::new(64); $g=[double[]]::new(64); for([int]$r=0;$r -lt 64;$r++){ $f[$r]=[BitConverter]::ToSingle($fades,512*$r+128+4*$head); $g[$r]=[BitConverter]::ToSingle($fades,512*$r+320+4*$head) }
$products=[RecurrenceTrial]::Read($chain,64,64,2048,2048,$true); [double]$worst=0; for([int]$b=0;$b -lt 64;$b++){ [double]$x=1; for([int]$r=$b;$r -lt 64;$r++){ if($r -gt $b){ $x*=$f[$r] }; $worst=[Math]::Max($worst,[Math]::Abs($products[64*$r+$b]-$x)) } }; Write-Worst 'products of keeps, in 2^-12' ([Math]::Round($worst*4096,2)) 1 $none 1 'head'
$mixed=Step 'Mix' @($kk,$qk,$chain,(Room 6144),(Room 8192),$record) @(@(0,0),@(1,0),@(2,0),@(3,0),@(4,0),@(5,1152)); $rq=$mixed[3]; $y=(Step 'Solve' @($mixed[4],(Room 6144),$table) @(@(0,0),@(1,0),@(2,0)))[1]
# the solve alone, exactly: -C, then one row after the other
$c=[int[]]::new(4096); for([int]$t=0;$t -lt 64;$t++){ for([int]$b=0;$b -lt 64;$b++){ $c[64*$t+$b]=[BitConverter]::ToInt16($mixed[4],256*($t -shr 1)+128*($b -shr 5)+64*($t -band 1)+2*($b -band 31)) } }; $solved=[long[]]::new(4096); [double]$worst=0; [double]$largest=0
for([int]$t=0;$t -lt 64;$t++){ for([int]$b=0;$b -lt $t;$b++){ [long]$total=0; for([int]$j=$b;$j -lt $t;$j++){ $total+=$c[64*$t+$j]*$solved[64*$j+$b] }; $solved[64*$t+$b]=($total+16384) -shr 15 }; $solved[65*$t]=32767 }
for([int]$t=0;$t -lt 64;$t++){ for([int]$b=0;$b -le $t;$b++){ $x=[BitConverter]::ToInt16($y,2*[RecurrenceTrial]::Place($t,$b,2048,2048)); $worst=[Math]::Max($worst,[Math]::Abs($x-$solved[64*$t+$b])); if($b -lt $t){ $largest=[Math]::Max($largest,[Math]::Abs($solved[64*$t+$b])) } } }; Write-Worst 'the triangle solved' $worst 0 $none 1 'head'
# what the unit does, tables and values at 2^8
$x_=(Step 'Weigh' @($y,(Room 6144),$record) @(@(0,0),@(1,0),@(2,1024)))[1]; $pk=(Step 'Scale' @($kt,(Room 16384),$record) @(@(0,0),@(1,0),@(2,768),0,2048,$down))[1]; $pq=(Step 'Scale' @($qt,(Room 16384),$record) @(@(0,0),@(1,0),@(2,896),0,2048,$down))[1]; $vt=& $tilesOf $v 256
$table0=[double[]]::new(16384); for([int]$i=0;$i -lt 16384;$i++){ $table0[$i]=[double][Half](256*$s[$i]) }; $half={ param([double[]]$x) $made=[double[]]::new($x.Length); for([int]$i=0;$i -lt $x.Length;$i++){ $made[$i]=[double][Half]$x[$i] }; ,$made }
$e=[RecurrenceTrial]::Read($vt,64,128,2048,$down,$false); [RecurrenceTrial]::Add($e,[RecurrenceTrial]::Read($pk,64,128,2048,$down,$false),$table0,64,128,128); $e=& $half $e
$d=[double[]]::new(8192); [RecurrenceTrial]::Add($d,[RecurrenceTrial]::Read($x_,64,64,2048,2048,$true),$e,64,64,128); $d=& $half $d
$reads=[double[]]::new(8192); [RecurrenceTrial]::Add($reads,[RecurrenceTrial]::Read($pq,64,128,2048,$down,$false),$table0,64,128,128); [RecurrenceTrial]::Add($reads,[RecurrenceTrial]::Read($rq,64,64,2048,2048,$true),$d,64,64,128); $raw=[RecurrenceTrial]::Write($reads,64,128,2048,$down,$false)
$kr=(Step 'Last' @($turned,(Room 16384),$chain) @(@(0,0),@(1,0),@(2,0),0,2048,4096))[1]; $word=[BitConverter]::ToUInt16($record,896+126)*65537L; $eye=(Step 'Diagonal' @((Room 2048),$table) @(@(0,0),$word,@(1,0)))[0]; [double]$worst=0
for([int]$r=0;$r -lt 32;$r++){ for([int]$i=0;$i -lt 32;$i++){ $x=[double][BitConverter]::ToHalf($eye,2*[RecurrenceTrial]::Place($r,$i,2048,2048)); $worst=[Math]::Max($worst,[Math]::Abs($x-($r -eq $i ? [double][BitConverter]::ToHalf($record,896+126) : 0))) } }; Write-Worst 'a diagonal tile' $worst 0 $none 1 'head'
$after=[double[]]::new(16384); for([int]$i=0;$i -lt 16384;$i++){ $after[$i]=$table0[$i]*[double][BitConverter]::ToHalf($record,896+126) }; [RecurrenceTrial]::Add($after,[RecurrenceTrial]::Read($kr,128,64,2048,4096,$false),$d,128,64,128)
$gains=[double[]]::new(128); $worth=[byte[]]::new(512); for([int]$i=0;$i -lt 128;$i++){ $gains[$i]=0.5+0.4*$random.NextDouble(); [BitConverter]::GetBytes([float][Math]::ScaleB($gains[$i],-13)).CopyTo($worth,4*$i) }
$sum=(Step 'Squares' @($raw,(Room 256)) @(@(0,0),@(1,0),0,0,2048,$down))[1]; $root=(Step 'Roots' @($sum,(Room 128)) @(@(0,0),@(1,0),(Word (1/128)),(Word (65536*1.28e-4)),(Word 4096)))[1]
$out=Get-Ints (Step 'Finish' @($raw,(& $whole $side),(Room 32768),$root,$worth) @(@(0,0),@(1,0),@(2,0),512,2048,$down,@(3,0),@(4,0)))[2]
# the recurrence itself
[double]$signal=0;[double]$noise=0; for([int]$r=0;$r -lt 64;$r++){
    [double]$lk=0;[double]$lq=0; for([int]$i=0;$i -lt 128;$i++){ $lk+=$k[128*$r+$i]*$k[128*$r+$i]; $lq+=$q[128*$r+$i]*$q[128*$r+$i] }; $lk=1/[Math]::Sqrt($lk+1e-6); $lq=1/[Math]::Sqrt($lq+1e-6); $at=[double[]]::new(128); $of=[double[]]::new(128); for([int]$i=0;$i -lt 128;$i++){ $at[$i]=$k[128*$r+$i]*$lk; $of[$i]=$q[128*$r+$i]*$lq }
    for([int]$i=0;$i -lt 16384;$i++){ $s[$i]*=$f[$r] }; $is=[double[]]::new(128); [RecurrenceTrial]::Add($is,$at,$s,1,128,128); $step=[double[]]::new(128); for([int]$i=0;$i -lt 128;$i++){ $step[$i]=$g[$r]*($v[128*$r+$i]-$is[$i]) }; [RecurrenceTrial]::Add($s,$at,$step,128,1,128); $read=[double[]]::new(128); [RecurrenceTrial]::Add($read,$of,$s,1,128,128)
    [double]$m=0; for([int]$i=0;$i -lt 128;$i++){ $m+=$read[$i]*$read[$i]/128 }; $m=1/[Math]::Sqrt($m+1.28e-4); for([int]$i=0;$i -lt 128;$i++){ $x=$read[$i]*$m*$gains[$i]*$side[128*$r+$i]; $signal+=$x*$x; $noise+=[Math]::Pow($x-[Math]::ScaleB($out[128*$r+$i],-23),2) }
}; Write-Result 'a head: what goes on' $signal $noise 50 $none 1 'head'; [double]$signal=0;[double]$noise=0; for([int]$i=0;$i -lt 16384;$i++){ $signal+=$s[$i]*$s[$i]; $noise+=[Math]::Pow($after[$i]/256-$s[$i],2) }; Write-Result 'a head: its table after 64 rows' $signal $noise 55 $none 1 'head'
"     packets: $(($script:spent.GetEnumerator() | ForEach-Object { "$($_.Key) $($_.Value)" }) -join ', '); largest of Y $($largest/32768)" }
# --- Snake, with an a of its own for each of 64 channels, a fifth of them negative; and leaky ReLU.
& {
foreach($case in @(6,2e-4,2.5e-4,22),@(40,1e-4,1e-4,22),@(1.5,2e-4,2.5e-4,28),@(0.02,1e-4,1e-4,28)){ $most,$in,$out,$bits=$case; $x=[double[,]]::new(96,64);for([int]$r=0;$r -lt 96;$r++){ for([int]$c=0;$c -lt 64;$c++){ $x[$r,$c]=[Math]::Clamp([Math]::Round(8000*(Get-Normal)),-32768,32767) } }
    $a=[double[]]::new(64);$numbers=[int[]]::new(128);for([int]$c=0;$c -lt 64;$c++){ $a[$c]=$most*(0.05+0.95*$random.NextDouble())*($c%5 ? 1 : -1);$pair=[VectorKernels]::SnakeNumbers($a[$c],$in,$out,$bits);$numbers[(64*($c -shr 5)+$c%32)]=$pair[0];$numbers[(64*($c -shr 5)+32+$c%32)]=$pair[1] }
    $record=(New-Bytes 128 @(@(0,3),@(4,2),@(8,($bits-16)),@(12,(29-$bits))))+(Get-Bytes $numbers);$run=Invoke-Kernel ([VectorKernels]::Snake('snake')) @((ConvertTo-Tiles $x),[byte[]]::new(12288),$record);$y=ConvertFrom-Tiles $run.Data[1] 96 64;[double]$signal=0;[double]$noise=0
    for([int]$r=0;$r -lt 96;$r++){ for([int]$c=0;$c -lt 64;$c++){ [double]$v=$x[$r,$c]*$in;[double]$w=$v+[Math]::Pow([Math]::Sin($a[$c]*$v),2)/$a[$c];if([Math]::Abs($w/$out) -lt 32767){ $signal+=$w*$w;$noise+=[Math]::Pow($y[$r,$c]*$out-$w,2) } } }
    Write-Result "Snake, a up to $most, $bits bits" $signal $noise 78 $run 96 'vector' }
$x=New-Rows 64 32 32768;$want=[double[,]]::new(64,32);for([int]$r=0;$r -lt 64;$r++){ for([int]$c=0;$c -lt 32;$c++){ $want[$r,$c]=[Math]::Max($x[$r,$c],$x[$r,$c]*3277/32768) } }
$run=Invoke-Kernel ([VectorKernels]::LeakyRelu('leaky')) @((ConvertTo-Tiles $x),[byte[]]::new(4096),(New-Bytes 128 @(@(0,2),@(4,3277))));Write-Worst 'leaky ReLU, slope 0.1' (Get-Differences $run.Data[1] $want) 0.5 $run 32 'vector'
}
& {
$x=New-Rows 160 64 32768;$tiles=ConvertTo-Tiles $x
# Rows out of any number of phases, in two blocks of 32 channels, and one row over another.
foreach($phases in 2,3,5,8){ $phase=New-Rows (64*$phases) 64 32768;$want=[double[,]]::new(64*$phases,64);for([int]$f=0;$f -lt $phases;$f++){ for([int]$t=0;$t -lt 64;$t++){ for([int]$c=0;$c -lt 64;$c++){ $want[($t*$phases+$f),$c]=$phase[(64*$f+$t),$c] } } }
    $from=ConvertTo-Tiles $phase;$to=[byte[]]::new($from.Length);foreach($b in 0,1){ $run=Invoke-Kernel ([LayoutKernels]::JoinRows('rows',$phases)) @($from,$to,(New-Bytes 128 @(@(0,2),@(4,4096),@(8,4096),@(12,8192)))) @(@(0,(2048*$b)),@(1,(2048*$b)),@(2,0));$to=$run.Data[1] }
    Write-Worst "rows out of $phases phases" (Get-Differences $to $want) 0 $run (32*$phases) 'vector' }
$want=$x.Clone();for([int]$c=0;$c -lt 64;$c++){ $want[32,$c]=$x[2,$c] };$run=Invoke-Kernel ([LayoutKernels]::CopyRow('row')) @($tiles,(New-Bytes 128 @(@(0,2),@(4,2048)))) @(@(0,128),@(0,4096),@(1,0));Write-Worst 'one row over another' (Get-Differences $run.Data[0] $want) 0 $run 2 'vector'
}
# --- Many calls as one program: 200 random calls over 24 tensors, for the matrix unit's thread, four vector threads and one for copies, against the same calls one after the other, twice over.
function Invoke-Program([ProgramPlan]$Plan,[byte[]]$Given){
    [int]$threads=$Plan.Lists.Length;[long]$base=0x101000;[long]$data=0x1000080;$labels=$null;[byte[]]$image=$null
    foreach($pass in 0,1){                                                       # the first pass only finds where the routines are
        $s=[StepList]::new('all');$s.Enter();$s.I('addi',16,0,0)
        for([int]$t=1;$t -lt $threads;$t++){ $s.Imm(0,0x50F00);$s.Imm(1,$data+53376+4096*($t+1)-64);foreach($r in 2..5){ $s.Imm($r,0) };$s.Imm(6,220);$s.Steps.Add(@{Op='trap0';i=1});$s.Imm(7,0);$s.R3('eq',0,0,7);$s.Steps.Add(@{Op='jump-p';u=0;Label="all_thread$t"}) }   # Linux's clone
        $s.I('addi',0,16,0);$s.Imm(14,$base+$labels.walk);$s.Steps.Add(@{Op='callr';s=14});$s.Leave()
        for([int]$t=1;$t -lt $threads;$t++){ $s.Label("thread$t");$s.I('addi',0,16,128*$t);$s.Imm(14,$base+$labels.walk);$s.Steps.Add(@{Op='callr';s=14});$s.Imm(0,0);$s.Imm(6,93);$s.Steps.Add(@{Op='trap0';i=1}) }
        $parts=[Collections.Generic.List[hashtable]]::new($s.Steps);foreach($one in @{walk=[ProgramKernels]::Walk('walk')},@{tell=[ProgramKernels]::Tell('tell')},@{wait=[ProgramKernels]::Wait('wait',[hashtable[]]@(@{Op='lo';x=6;i=124},@{Op='hi';x=6;i=0},@{Op='trap0';i=1}))},@{add=[VectorKernels]::ScaleAdd('add')},@{copy=[ProgramKernels]::CopyVectors('copy')}){ foreach($n in $one.Keys){ $parts.Add(@{Op='label';Name=$n});$parts.AddRange([hashtable[]]$one[$n]) } }
        $list=$packets::Group($catalog,$step::FromTables($catalog,[object[]]$parts.ToArray()),$option::Create(4,15,$true));$labels=$layoutOf::Create($catalog,$list).Labels
    }
    foreach($c in $Plan.Calls){ $c.Routine=$c.Unit -eq 'Copy' ? $labels.copy : $labels.add };$lists=$Plan.Encode($labels.wait,$labels.tell);[long]$at=$Given.Length;$all=[byte[]]::new($Given.Length+($lists|Measure-Object Length -Sum).Sum);$Given.CopyTo($all,0)
    for([int]$t=0;$t -lt $threads;$t++){ $lists[$t].CopyTo($all,$at);(New-Bytes 24 @(@(0,[uint32]($data+$at)),@(4,$Plan.Lists[$t].Count),@(8,[uint32]($data+768)),@(12,[uint32]$base),@(16,2),@(20,$Plan.Turn))).CopyTo($all,128*$t);$at+=$lists[$t].Length }
    $words=@(,@(0,0))+@(foreach($m in @(1,4224),@(2,28800),@(3,1664),@(7,896)){ ,@((4*$m[0]),[uint32]($data+$m[1])) });# The memories: 1 and 2 twelve tensors each, 3 four records for ScaleAdd, 7 the progress.
    (New-Bytes 32 $words).CopyTo($all,768)
    Invoke-Kernel $parts.ToArray() @(,$all)
}
& {
$given=[byte[]]::new(77952);for([int]$n=2112;$n -lt 26688;$n++){ [BitConverter]::GetBytes([uint16]($random.Next(-9000,9000)+32768)).CopyTo($given,2*$n) }
foreach($q in 0..3){ (New-Bytes 12 @(@(0,1),@(4,1),@(8,14))).CopyTo($given,1664+640*$q);foreach($c in 0..31){ [int]$at=1664+640*$q+128+4*$c;[int16]$u=$random.Next(5000,12000);[int16]$v=$random.Next(-12000,-5000);foreach($half in 0,2){ [BitConverter]::GetBytes($u).CopyTo($given,$at+$half);[BitConverter]::GetBytes($v).CopyTo($given,$at+128+$half) };[BitConverter]::GetBytes($random.Next(-9000000,9000000)).CopyTo($given,$at+256) } }
$calls=[ProgramCall[]]@(foreach($n in 1..200){ [int]$kind=$random.Next(10);[long]$x=2048*$random.Next(12);[long]$z=2048*$random.Next(12);[long]$y=2048*$random.Next(12);[int]$m=1+$random.Next(2);[long]$r=640*$random.Next(4)
    if($kind -lt 3){ [ProgramCall]::new('Copy',0,((3-$m),$m,0),($y,$x,16),@([ProgramSpan]::new($m,$x,2048)),@([ProgramSpan]::new(3-$m,$y,2048)),$random.Next(50,150)) }
    else{ [ProgramCall]::new(($kind -lt 5 ? 'Matrix' : 'Vector'),0,($m,1,3,1),($x,$z,$r,$y),@([ProgramSpan]::new($m,$x,2048),[ProgramSpan]::new(1,$z,2048),[ProgramSpan]::new(3,$r,640)),@([ProgramSpan]::new(1,$y,2048)),$random.Next(100,400)) } })
$plan=[ProgramPlan]::Create($calls,4,100);$line=[ProgramPlan]::new();$line.Calls=$calls;$line.Turn=201;$line.Lists=@(,[Collections.Generic.List[ProgramEntry]]@(foreach($n in 0..199){ [ProgramEntry]::new('Call',$n,$n+1) }))
# Any order that the waits allow must keep every call behind the ones that it needs: 50 random ones.
[int]$wrong=0;foreach($try in 1..50){ $next=[int[]]::new(6);$told=[int[]]::new(6);$ran=[bool[]]::new(200);[int]$left=($plan.Lists|Measure-Object Count -Sum).Sum
    while($left){ $can=@(foreach($t in 0..5){ if($next[$t] -lt $plan.Lists[$t].Count){ $e=$plan.Lists[$t][$next[$t]];if($e.Kind -ne 'Wait' -or $told[$e.Of] -ge $e.Count){ $t } } });if(!$can.Count){ $wrong+=$left;break }
        [int]$t=$can[$random.Next($can.Count)];$e=$plan.Lists[$t][$next[$t]++];$left--;if($e.Kind -eq 'Tell'){ $told[$t]=$e.Count }elseif($e.Kind -eq 'Call'){ foreach($j in $plan.Before[$e.Of]){ if(!$ran[$j]){ $wrong++ } };$ran[$e.Of]=$true } } }
$alone=Invoke-Program $line $given;$run=Invoke-Program $plan $given;[int]$differ=0;[int]$same=0;for([int]$n=4224;$n -lt 53376;$n++){ if($run.Data[0][$n] -ne $alone.Data[0][$n]){ $differ++ };if($alone.Data[0][$n] -eq $given[$n]){ $same++ } }
Write-Worst 'calls that ran before what they need' $wrong 0 $alone 400 'call';Write-Worst 'a program of six threads' $differ 0 $alone 400 'call'
if($same -gt 24576){ $script:failed++;'FAIL the program changed too little to tell' }
'     {0} calls, {1} waits; {2:0.0} times as fast as one thread by the costs' -f $calls.Length,$plan.Waits,(($calls|Measure-Object Cost -Sum).Sum/[Linq.Enumerable]::Max($plan.End))
}
# --- A small network through the builder: 64 channels by 50 rows, a convolution with kernel 3 at distance 5, Snake, a sum, leaky ReLU and a transposed convolution of stride 3 to 40 channels.
# The calls run in the order that the plan starts them, which is not the order they were written in, each kernel in QEMU and the matrix steps in the stand-in.
& {
[int]$rows=50;$draw={ param([int]$n,[double]$size) $v=[double[]]::new($n);for([int]$k=0;$k -lt $n;$k++){ $v[$k]=$size*(Get-Normal) };,$v };$weights={ param([int]$k,[int]$in,[int]$out,[double]$size) $w=[double[,,]]::new($k,$in,$out);for([int]$a=0;$a -lt $k;$a++){ for([int]$i=0;$i -lt $in;$i++){ for([int]$o=0;$o -lt $out;$o++){ $w[$a,$i,$o]=$size*(Get-Normal) } } };,$w }
$convolve={ param([double[,]]$x,[double[,,]]$w,[double[]]$bias,[int]$first,[int]$shift) [int]$n=$x.GetLength(0);[int]$out=$w.GetLength(2);$y=[double[,]]::new($n,$out);for([int]$r=0;$r -lt $n;$r++){ for([int]$o=0;$o -lt $out;$o++){ [double]$e=$bias[$o];for([int]$k=0;$k -lt $w.GetLength(0);$k++){ [int]$from=$r+$first+$k*$shift;if($from -ge 0 -and $from -lt $n){ for([int]$i=0;$i -lt $w.GetLength(1);$i++){ $e+=$x[$from,$i]*$w[$k,$i,$o] } } };$y[$r,$o]=$e } };,$y }
$steps={ param([double[,]]$x) $s=[double[]]::new($x.GetLength(1));for([int]$c=0;$c -lt $s.Length;$c++){ [double]$top=0;for([int]$r=0;$r -lt $x.GetLength(0);$r++){ $top=[Math]::Max($top,[Math]::Abs($x[$r,$c])) };$s[$c]=1.2*$top/32767 };,$s }
$x=[double[,]]::new($rows,64);for([int]$r=0;$r -lt $rows;$r++){ for([int]$c=0;$c -lt 64;$c++){ $x[$r,$c]=0.3*(Get-Normal) } };$w=& $weights 3 64 64 0.1;$bias=& $draw 64 0.05;$a=& $draw 64 1;for([int]$c=0;$c -lt 64;$c++){ if([Math]::Abs($a[$c]) -lt 0.05){ $a[$c]=0.05 } };$up=& $weights 6 64 40 0.05;$bias2=& $draw 40 0.02
$y=& $convolve $x $w $bias -5 5;$z=[double[,]]::new($rows,64);$sum=[double[,]]::new($rows,64);$leaky=[double[,]]::new($rows,64);for([int]$r=0;$r -lt $rows;$r++){ for([int]$c=0;$c -lt 64;$c++){ $z[$r,$c]=$y[$r,$c]+[Math]::Pow([Math]::Sin($a[$c]*$y[$r,$c]),2)/$a[$c];$sum[$r,$c]=$z[$r,$c]+$x[$r,$c];$leaky[$r,$c]=[Math]::Max($sum[$r,$c],0.1*$sum[$r,$c]) } }
$wide=[double[,]]::new(3*$rows,40);$phases=@(foreach($p in 0..2){ $one=[double[,,]]::new(2,64,40);foreach($t in 0,1){ for([int]$i=0;$i -lt 64;$i++){ for([int]$o=0;$o -lt 40;$o++){ $one[$t,$i,$o]=$up[(3*(1-$t)+$p),$i,$o] } } };$part=& $convolve $leaky $one $bias2 -1 1;for([int]$r=0;$r -lt $rows;$r++){ for([int]$o=0;$o -lt 40;$o++){ $wide[(3*$r+$p),$o]=$part[$r,$o] } };,$one })
$sx=& $steps $x;$sy=& $steps $y;$sz=& $steps $z;$ss=& $steps $sum;$sw=& $steps $wide;$ratio={ param([double[]]$p,[double[]]$q) $g=[double[]]::new($p.Length);for([int]$c=0;$c -lt $g.Length;$c++){ $g[$c]=$p[$c]/$q[$c] };,$g }
$padded=[double[,]]::new(128,64);for([int]$r=0;$r -lt $rows;$r++){ for([int]$c=0;$c -lt 64;$c++){ $padded[(32+$r),$c]=$x[$r,$c]/$sx[$c] } }
$b=[ProgramBuilder]::new($library,1MB,163840,12,2);[long]$given=$b.Give((ConvertTo-Tiles $padded));[long]$far=$b.KeepTensor(2,2);[long]$mark=$b.Mark();[long]$near=$b.Take(16384)+4096;$b.Copy($given,($near-4096),16384);[long]$t1=$b.Tensor(2,2,$true)
$b.Convolution('first',$near,2,$w,$bias,-5,5,$sx,$sy,$t1);$b.Blank($t1,$rows,2,2);$sz=$b.Snake($t1,$t1,2,$a,$sy,$sz);$b.Add($t1,$near,$t1,2,(& $ratio $sz $ss),(& $ratio $sx $ss));$b.LeakyRelu($t1,$t1,4,0.1);$b.Blank($t1,$rows,2,2);$b.Copy($t1,$far,8192);$b.Back($mark)
[long]$near=$b.Take(16384)+4096;$b.Copy(($far-4096),($near-4096),16384);[long]$apart=$b.Tensor(6,2,$false);[long]$joined=$b.Tensor(6,2,$false);foreach($p in 0..2){ $b.Convolution("up $p",$near,2,$phases[$p],$bias2,-1,1,$ss,$sw,($apart+8192*$p)) };$b.JoinRows($apart,$joined,3,2,2);$b.CopyRow($joined,4,2,2);[long]$answer=$b.Keep(24576);$b.Copy($joined,$answer,24576);$b.ReleaseTensor($far,2)
for([int]$o=0;$o -lt 40;$o++){ $wide[2,$o]=$wide[4,$o] };$plan=[ProgramPlan]::Create($b.Calls.ToArray(),4,100)
[long[]]$base=0,2048,0,0,0;$base[2]=($base[1]+$b.Given.Length+2047) -band -2048;$base[3]=($base[2]+$b.Room+2047) -band -2048;$base[4]=$base[3]+$b.Fast;$memory=[byte[]]::new($base[4]+$b.Records.Length);$random.NextBytes($memory);$b.Given.ToArray().CopyTo($memory,$base[1]);$b.Records.ToArray().CopyTo($memory,$base[4]);$unit=[MatrixUnit]::new($memory);[int]$spent=0
foreach($i in (0..($plan.Calls.Length-1)|Sort-Object{ $plan.Start[$_] },{ -$_ })){ $call=$plan.Calls[$i];$at=[long[]]@(for([int]$q=0;$q -lt $call.Values.Length;$q++){ $base[$call.Memories[$q]]+$call.Values[$q] });$made=$b.Routines[$call.Routine]
    if($call.Unit -eq 'Copy'){ [Buffer]::BlockCopy($memory,$at[1],$memory,$at[0],$at[2]) }elseif($call.Unit -eq 'Matrix'){ $unit.Call($catalog,$matrix::Build($catalog,'step',$made),$at) }
    else{ $run=Invoke-Kernel $made @(,$memory) @(for([int]$q=0;$q -lt $at.Length;$q++){ if($call.Memories[$q]){ ,@(0,$at[$q]) }else{ $at[$q] } });$run.Data[0].CopyTo($memory,0);$spent+=$run.Packets } }
$got=ConvertFrom-Tiles $memory[($base[2]+($answer -band 0xFFFFFFFFFFL))..($base[2]+($answer -band 0xFFFFFFFFFFL)+24575)] (3*$rows) 40;[double]$signal=0;[double]$noise=0;for([int]$r=0;$r -lt 3*$rows;$r++){ for([int]$o=0;$o -lt 40;$o++){ $signal+=$wide[$r,$o]*$wide[$r,$o];$noise+=[Math]::Pow($got[$r,$o]*$sw[$o]-$wide[$r,$o],2) } }
Write-Result 'a small network, built as a program' $signal $noise 60 ([pscustomobject]@{Packets=$spent;Instructions=0}) 1 'network'
'     {0} calls, {1:0} KB of tensors in fast memory, {2:0} packets expected' -f $plan.Calls.Length,($b.FastUsed/1024),$b.Packets
# Pages of fast memory: a tensor that would lie across two is moved, and a matrix step that would read across is refused, also where only the tile past the end is over
$b=[ProgramBuilder]::new($library,1MB,163840,12,2);$b.Page=65536;$null=$b.Take(61440);[long]$place=$b.Take(16384);[int]$moved=($place -band 0xFFFFFFFFFFL) -eq 65536;[int]$refused=0;[int]$passed=0
foreach($from in 53248,57344,61440){ try{ $b.Convolution("at $from",(3*[ProgramBuilder]::Memory+$from),2,$phases[0],$bias2,0,1,$ss,$sw,$place);$passed++ }catch{ if("$_" -like '*across a page*'){ $refused++ }else{ throw } } }
if(!$moved -or $refused -ne 2 -or $passed -ne 1){ $script:failed++;"FAIL pages of fast memory: moved $moved, refused $refused of 2" }else{ 'PASS pages of fast memory: a tensor moved whole into the next, 2 matrix steps across refused' }
}
# --- Mish: all 65,536 inputs, in steps from 2^-13 to 2^-9.
foreach($bits in 13,11,9){ $in=[byte[]]::new(131072);$u=[uint16[]]::new(65536);for([int]$n=0;$n -lt 65536;$n++){ $u[$n]=$n };[Buffer]::BlockCopy($u,0,$in,0,131072);$record=New-Bytes 640 @(@(0,64),@(4,[Math]::Max(0,10-$bits)),@(8,[Math]::Max(0,$bits-10)),@(12,[Math]::Min(32767,8*(1 -shl $bits)-1)));[VectorKernels]::MishTable().CopyTo($record,128)
    $run=Invoke-Kernel ([VectorKernels]::Mish('mish')) @($in,[byte[]]::new(131072),$record);[Buffer]::BlockCopy($run.Data[1],0,$u,0,131072);[double]$worst=0;[double]$signal=0;[double]$noise=0
    for([int]$n=0;$n -lt 65536;$n++){ [double]$v=($n-32768)/[Math]::Pow(2,$bits);[double]$e=$v*[Math]::Tanh([Math]::Log(1+[Math]::Exp($v)));[double]$d=($u[$n]-32768)/[Math]::Pow(2,$bits)-$e;$signal+=$e*$e;$noise+=$d*$d;$worst=[Math]::Max($worst,[Math]::Abs($d)) }
    Write-Result "Mish, steps of 2^-$bits" $signal $noise 60 $run 1024 'vector';Write-Worst '  furthest off, in thousandths' (1000*$worst) (2.7+2000*[Math]::Pow(2,-$bits)) $run 1024 'vector' }
# --- One row at a time, for a language model's tokens. The records hold addresses, so the tests put them there.
& {
$script:groups=31
function Signed([int]$b){ $b -gt 127 ? $b-256 : $b }
function Lane([int]$i){ 64*($i -shr 6)+2*($i -band 31)+(($i -shr 5) -band 1) }
function Float($bytes,[int]$at){ [double][BitConverter]::ToSingle($bytes,$at) }
# 4-bit weights by a row, exactly.
[int]$pairs=32;[int]$in=64*$pairs;$x=[int[]]::new($in);$b=[byte[]]::new($in);for([int]$i=0;$i -lt $in;$i++){ $x[$i]=$random.Next(-127,128);$b[$i]=$x[$i] -band 255 }
$panel=[byte[]]::new(2304*$pairs);$random.NextBytes($panel);$want=[long[]]::new(64);$sum=[int16[]]::new(2*$pairs);for([int]$i=0;$i -lt $in;$i++){ $sum[$i -shr 5]-=8*$x[$i] }
for([int]$g=0;$g -lt 2;$g++){ for([int]$p=0;$p -lt $pairs;$p++){ [int]$at=1152*($g*$pairs+$p);for([int]$o=0;$o -lt 32;$o++){ foreach($h in 0,1){ [int]$m=$random.Next(-2000,2000);[BitConverter]::GetBytes([int16]$m).CopyTo($panel,$at+1024+4*$o+2*$h);[int]$t=0
    for([int]$i=0;$i -lt 32;$i++){ [int]$v=$panel[$at+512*$h+128*($i -shr 3)+4*$o+($i -band 3)];$t+=(($i -band 4 ? $v -shr 4 : $v -band 15)-8)*$x[64*$p+32*$h+$i] };$want[32*$g+$o]+=$m*$t } } } }
$record=[byte[]]::new(128);$data=@($panel,$b,$record,[byte[]]::new(256),(Get-Bytes $sum));$a=At $data;(New-Bytes 12 @(@(0,1),@(4,($pairs/2)),@(8,[int]$a[4]))).CopyTo($record,0)
$run=Invoke-Kernel ([RowKernels]::NibbleRow('k')) $data;[double]$worst=0;for([int]$o=0;$o -lt 64;$o++){ $worst=[Math]::Max($worst,[Math]::Abs([BitConverter]::ToInt32($run.Data[3],4*$o)-$want[$o])) };Write-Worst '4-bit weights by a row' $worst 0 $run (2*$pairs) '2,048 weights'
# GGUF's rows to those panels.
[int]$blocks=8;[int]$row=18*$blocks;$raw=[byte[]]::new($row*32+256);$random.NextBytes($raw);for([int]$n=0;$n -lt 32*$blocks;$n++){ [BitConverter]::GetBytes([uint16](($random.Next(4,9)*1024+$random.Next(1024)) -bor ($random.Next(2)*32768))).CopyTo($raw,18*$n) }
$run=Invoke-Kernel ([RowKernels]::PanelRows('k')) @($raw,[byte[]]::new($row*32),(New-Bytes 1792 @(@(0,($blocks/2)),@(4,$row),@(8,7))));[int]$wrong=0;[double]$worst=0
for([int]$o=0;$o -lt 32;$o++){ for([int]$n=0;$n -lt $blocks;$n++){ [int]$at=$o*$row+18*$n;[int]$to=1152*($n -shr 1);$worst=[Math]::Max($worst,[Math]::Abs([BitConverter]::ToInt16($run.Data[1],$to+1024+4*$o+2*($n -band 1))-[double][BitConverter]::ToHalf($raw,$at)*262144))
    for([int]$i=0;$i -lt 32;$i++){ [int]$v=$i -lt 16 ? $raw[$at+2+$i] -band 15 : $raw[$at+2+$i-16] -shr 4;[int]$g=$run.Data[1][$to+512*($n -band 1)+128*($i -shr 3)+4*$o+($i -band 3)];if(($i -band 4 ? $g -shr 4 : $g -band 15) -ne $v){ $wrong++ } } } }
Write-Worst 'GGUF rows to panels, numbers' $wrong 0 $run (32*$blocks) 'block';Write-Worst 'GGUF rows to panels, scales' $worst 0.5 $run (32*$blocks) 'block'
# A row to bytes, with a norm and without: one number far above the rest, one small weight.
foreach($norm in $false,$true){ [int]$n=2048;$x=[int[]]::new($n);$w=[int16[]]::new($n);for([int]$i=0;$i -lt $n;$i++){ $x[$i]=[int](200000*(Get-Normal));$w[(Lane $i)]=$random.Next(3000,32000) };$x[77]=90000000;$w[(Lane 77)]=700
    $record=[byte[]]::new(384);$data=@((Get-Bytes $x),[byte[]]::new($n),$record,(Get-Bytes $w),[byte[]]::new(2*$n/32+128),[byte[]]::new(2*$n),[byte[]]::new(128));$a=At $data;(New-Bytes 20 @(@(0,[int]($n/64)),@(4,[int]$a[4]),@(8,[int]$a[5]),@(12,[int]$a[6]),@(16,[float]1))).CopyTo($record,0)
    $run=Invoke-Kernel ([RowKernels]::RowBytes('k',$norm)) $data;[double]$f=Float $run.Data[6] 0;[double]$square=0;foreach($v in $x){ $square+=[double]$v*$v };[double]$r=$norm ? [Math]::Sqrt($square/$n) : 1;[double]$worst=0;$total=[int[]]::new($n/32)
    for([int]$i=0;$i -lt $n;$i++){ [int]$g=Signed $run.Data[1][$i];$worst=[Math]::Max($worst,[Math]::Abs($g-$x[$i]*[double]$w[(Lane $i)]/$r/$f));$total[$i -shr 5]-=8*$g };[int]$wrong=0;for([int]$i=0;$i -lt $total.Length;$i++){ if([BitConverter]::ToInt16($run.Data[4],2*$i) -ne $total[$i]){ $wrong++ } }
    Write-Worst ($norm ? 'RMS norm of a row to bytes' : 'a row to bytes') $worst 1 $run ($n/64) '64 numbers';Write-Worst '  its blocks'' sums' $wrong 0 $run ($n/64) '64 numbers' }
# SiLU of one row times another.
[int]$n=1024;$x=[int[]]::new($n);$u=[int[]]::new($n);for([int]$i=0;$i -lt $n;$i++){ $x[$i]=[int](300000*(Get-Normal));$u[$i]=[int](4000000*(Get-Normal)) };$x[3]=5000000;$x[4]=-5000000;$x[5]=0
$record=[byte[]]::new(640);$data=@((Get-Bytes $x),[byte[]]::new($n),$record,(Get-Bytes $u),[byte[]]::new(2*$n/32+128),[byte[]]::new(2*$n),[byte[]]::new(128),(New-Bytes 128 @(,@(0,[float]0.5))));$a=At $data
(New-Bytes 28 @(@(0,[int]($n/64)),@(4,[int]$a[4]),@(8,[int]$a[5]),@(12,[int]$a[6]),@(16,[float]3e-7),@(20,[float]0.01024),@(24,[int]$a[7]))).CopyTo($record,0);[RowKernels]::GateTable().CopyTo($record,384)
$run=Invoke-Kernel ([RowKernels]::GateBytes('k')) $data;[double]$f=Float $run.Data[6] 0;[double]$worst=0;for([int]$i=0;$i -lt $n;$i++){ [double]$v=$x[$i]*1e-5;$worst=[Math]::Max($worst,[Math]::Abs((Signed $run.Data[1][$i])-$v/(1+[Math]::Exp(-$v))*$u[$i]*3e-7/$f)) };Write-Worst 'SiLU of a row times a row, to bytes' $worst 1 $run ($n/64) '64 numbers'
# x += y f, for factors far apart.
foreach($f in 0.0007,3.5,900.0){ [int]$n=256;$x=[int[]]::new($n);$u=[int[]]::new($n);for([int]$i=0;$i -lt $n;$i++){ $x[$i]=[int](3e6*(Get-Normal));$u[$i]=[int](1e6/[Math]::Max(1,$f)*(Get-Normal)) }
    $record=[byte[]]::new(128);$data=@((Get-Bytes $x),(Get-Bytes $u),$record,(New-Bytes 128 @(@(0,[float]0.25),@(4,[float]2))));$a=At $data;(New-Bytes 16 @(@(0,[int]($n/64)),@(4,[int]$a[3]),@(8,[int]($a[3]+4)),@(12,[float]($f*2)))).CopyTo($record,0)
    $run=Invoke-Kernel ([RowKernels]::AddScaled('k')) $data;[double]$worst=0;for([int]$i=0;$i -lt $n;$i++){ $worst=[Math]::Max($worst,[Math]::Abs([BitConverter]::ToInt32($run.Data[0],4*$i)-($x[$i]+$u[$i]*[double][float]$f))) };Write-Worst "a row times $f, added" $worst 1 $run ($n/64) '64 numbers' }
# Heads to bytes: queries, keys, values.
foreach($form in @($true,$false,'queries: norm, turn, bytes'),@($true,$true,'keys: the same, plus 128'),@($false,$true,'values: bytes, plus 128')){ $turned,$kept,$name=$form;[int]$heads=3;[int]$n=128*$heads;$x=[int[]]::new($n);for([int]$i=0;$i -lt $n;$i++){ $x[$i]=[int](1e5*(1+20*[Math]::Floor($i/128))*(Get-Normal)) }
    $w=[int16[]]::new(128);$gain=[double[]]::new(128);$angle=[int16[]]::new(128);$c=[double[]]::new(64);$s=[double[]]::new(64);for([int]$i=0;$i -lt 128;$i++){ $gain[$i]=$random.Next(3000,32000);$w[(Lane $i)]=$gain[$i] }
    for([int]$i=0;$i -lt 64;$i++){ [double]$t=1234*[Math]::Pow(1e6,-$i/64);$c[$i]=[Math]::Min(32767,[Math]::Round(32768*[Math]::Cos($t)));$s[$i]=[Math]::Min(32767,[Math]::Round(32768*[Math]::Sin($t)));$angle[(Lane $i)]=$c[$i];$angle[64+(Lane $i)]=$s[$i] }
    $record=[byte[]]::new(384);$data=@((Get-Bytes $x),[byte[]]::new($n),$record,(Get-Bytes $w),(Get-Bytes $angle),[byte[]]::new(128),[byte[]]::new(128));$a=At $data;(New-Bytes 20 @(@(0,$heads),@(4,[int]$a[4]),@(8,[int]$a[5]),@(12,[int]$a[6]),@(16,[float]0.5))).CopyTo($record,0)
    $run=Invoke-Kernel ([RowKernels]::HeadBytes('k',$turned,$kept)) $data;[double]$worst=0;[int]$wrong=0
    foreach($h in 0..($heads-1)){ $e=[double[]]::new(128);[double]$square=0;for([int]$i=0;$i -lt 128;$i++){ $square+=[double]$x[128*$h+$i]*$x[128*$h+$i] };[double]$r=[Math]::Sqrt($square/128);for([int]$i=0;$i -lt 128;$i++){ $e[$i]=$x[128*$h+$i]*0.5*($turned ? $gain[$i]/$r : 1) }
        if($turned){ for([int]$i=0;$i -lt 64;$i++){ [double]$p=$e[$i];[double]$q=$e[$i+64];$e[$i]=($p*$c[$i]-$q*$s[$i])/32768;$e[$i+64]=($q*$c[$i]+$p*$s[$i])/32768 } };[double]$f=Float $run.Data[5] (4*$h);[int]$t=0
        for([int]$i=0;$i -lt 128;$i++){ [int]$v=$run.Data[1][128*$h+$i];$v=$kept ? $v-128 : (Signed $v);$t+=$v;$worst=[Math]::Max($worst,[Math]::Abs($v-$e[$i]/$f)) };if($t -ne [BitConverter]::ToInt32($run.Data[6],4*$h)){ $wrong++ } }
    Write-Worst $name $worst 1 $run $heads 'head of 128';if($wrong){ $script:failed++;"FAIL sums of $name" } }
# 135 positions kept, then two queries on them: scores and sums exactly, shares by their steps.
[int]$positions=135;[int]$room=256;$kept=@([byte[]]::new($room*256),[byte[]]::new($room*256));$random.NextBytes($kept[1]);$plain=@([int[]]::new($positions*256),[int[]]::new($positions*256));$look=0,1,2,3,31,32,133,134;[int]$wrong=0
for([int]$p=0;$p -lt $positions;$p++){ foreach($which in 0,1){ $rowOf=[byte[]]::new(256);for([int]$i=0;$i -lt 256;$i++){ $rowOf[$i]=$random.Next(1,256) }
    if($p -in $look){ $data=@($rowOf,$kept[$which],(New-Bytes 128 @(@(0,2),@(4,[int]($room*128)),@(12,($p+1)))));[BitConverter]::GetBytes([int]((At $data)[2]+12)).CopyTo($data[2],8);$run=Invoke-Kernel ($which ? [RowKernels]::KeepValues('k') : [RowKernels]::KeepKeys('k')) $data;$kept[$which]=$run.Data[1];if($p -eq 134){ if($which){ $values=$run }else{ $keys=$run } } }
    for([int]$i=0;$i -lt 256;$i++){ [int]$h=$i -shr 7;[int]$j=$i -band 127;[int]$at=$which ? $h*$room*128+512*($p -shr 2)+128*($j -shr 5)+4*($j -band 31)+($p -band 3) : $h*$room*128+4096*($p -shr 5)+128*($j -shr 2)+4*($p -band 31)+($j -band 3);$plain[$which][256*$p+$i]=$rowOf[$i]-128
        if($p -in $look){ if($kept[$which][$at] -ne $rowOf[$i]){ $wrong++ } }else{ if($which -and !($p -band 3)){ foreach($q in 1..3){ $kept[1][$at+$q]=0 } };$kept[$which][$at]=$rowOf[$i] } } } }
Write-Worst 'a position into the keys' $wrong 0 $keys 2 'head';Write-Worst 'a position into the values' $wrong 0 $values 2 'head'
$ask=[byte[]]::new(256);$random.NextBytes($ask);$qs=[int[]]::new(2);for([int]$i=0;$i -lt 256;$i++){ $qs[$i -shr 7]+=Signed $ask[$i] };$one=[byte[]]::new($room*128);[Array]::Copy($kept[0],$room*128,$one,0,$one.Length)
$record=[byte[]]::new(128);$data=@($one,$ask,$record,[byte[]]::new(3072),(Get-Bytes $qs));$a=At $data;(New-Bytes 16 @(@(0,[int]($a[2]+12)),@(4,[int]$a[4]),@(8,1024),@(12,$positions))).CopyTo($record,0);$run=Invoke-Kernel ([RowKernels]::HeadScores('k')) $data;$score=$run.Data[3];[int]$wrong=0
$s=[double[,]]::new(2,$positions);foreach($z in 0,1){ for([int]$p=0;$p -lt $positions;$p++){ [int]$t=0;for([int]$i=0;$i -lt 128;$i++){ $t+=$plain[0][256*$p+128+$i]*(Signed $ask[128*$z+$i]) };$s[$z,$p]=$t;if([BitConverter]::ToInt32($score,1024*$z+4*$p) -ne $t){ $wrong++ } } };Write-Worst 'scores of two queries' $wrong 0 $run ($positions/32) '32 positions'
$mk=[int16[]]::new(256);$mv=[int16[]]::new(256);$add=[int16[]]::new(256);for([int]$p=0;$p -lt 256;$p++){ $mk[(Lane $p)]=$random.Next(9000,32767);$mv[(Lane $p)]=$random.Next(4000,32767);$add[(Lane $p)]=$p -lt $positions ? 0 : -32768 };$both=[byte[]]::new(512);$total=[int[]]::new(2);$factor=[float[]]::new(2)
foreach($z in 0,1){ [double]$unit=2.5e-8*(1+20*$z);$record=[byte[]]::new(384);$own=[byte[]]::new(1024);[Buffer]::BlockCopy($score,1024*$z,$own,0,1024);$data=@($own,[byte[]]::new(256),$record,(Get-Bytes $mk),(Get-Bytes $mv),(Get-Bytes $add),[byte[]]::new(512),(New-Bytes 128 @(,@(0,[float]0.03))),[byte[]]::new(128));$a=At $data
    (New-Bytes 44 @(@(0,[int]($a[2]+40)),@(4,[int]$a[3]),@(8,[int]$a[4]),@(12,[int]$a[5]),@(16,[int]$a[6]),@(20,[int]$a[7]),@(24,[float](65536/([Math]::Log(2)*[Math]::Sqrt(128))*$unit)),@(28,[int]$a[8]),@(32,[float]1e-4),@(36,[int]($a[8]+4)),@(40,$positions))).CopyTo($record,0)
    $run=Invoke-Kernel ([RowKernels]::Shares('k')) $data;$factor[$z]=Float $run.Data[8] 0;$total[$z]=[BitConverter]::ToInt32($run.Data[8],4);$run.Data[1].CopyTo($both,256*$z);$l=[double[]]::new($positions);for([int]$p=0;$p -lt $positions;$p++){ $l[$p]=$s[$z,$p]*[double][float]0.03*$unit*$mk[(Lane $p)]/[Math]::Sqrt(128) }
    [double]$top=[Linq.Enumerable]::Max($l);[double]$sum=0;foreach($each in $l){ $sum+=[Math]::Exp($each-$top) };[double]$worst=0;[int]$t=0;for([int]$p=0;$p -lt 256;$p++){ [int]$v=$run.Data[1][$p];$t+=$v;[double]$e=$p -lt $positions ? [Math]::Exp($l[$p]-$top)/$sum*1e-4*$mv[(Lane $p)]/$factor[$z] : 0;$worst=[Math]::Max($worst,[Math]::Abs($v-$e)) }
    Write-Worst ('softmax times scales, scores {0:0.0} apart' -f ($top-[Linq.Enumerable]::Min($l))) $worst 1 $run 4 '64 positions';if($t -ne $total[$z]){ $script:failed++;'FAIL sum of the shares' } }
[Array]::Copy($kept[1],$room*128,$one,0,$one.Length);$record=[byte[]]::new(128);$data=@($one,$both,$record,[byte[]]::new(1024),(Get-Bytes $total),(Get-Bytes $factor));$a=At $data;(New-Bytes 24 @(@(0,[int]($a[2]+20)),@(4,[int]$a[4]),@(8,256),@(12,[int]$a[5]),@(16,[float]1e6),@(20,$positions))).CopyTo($record,0)
# Numbers up to 1.5e8, by a scale of 24 bits.
$run=Invoke-Kernel ([RowKernels]::HeadSum('k')) $data;[double]$worst=0;foreach($z in 0,1){ for([int]$i=0;$i -lt 128;$i++){ [double]$t=0;for([int]$p=0;$p -lt $positions;$p++){ $t+=[double]$both[256*$z+$p]*$plain[1][256*$p+128+$i] };$worst=[Math]::Max($worst,[Math]::Abs([BitConverter]::ToInt32($run.Data[3],512*$z+4*$i)-$t*$factor[$z]*1e6)) } };Write-Worst 'values by two rows of shares' $worst 9 $run ($positions/8) '8 positions'
# The small ones around them.
[int]$p=101;$data=@((Get-Bytes ([float[]](0.5,0.01,3))),[byte[]]::new(1536),(New-Bytes 128 @(@(0,3),@(4,512),@(12,($p+1)))),(New-Bytes 128 @(,@(0,[float]100))),(New-Bytes 128 @(,@(0,[float]200))));[BitConverter]::GetBytes([int]((At $data)[2]+12)).CopyTo($data[2],8);$run=Invoke-Kernel ([RowKernels]::KeepScales('k')) $data
[int]$wrong=0;foreach($h in 0..2){ if([BitConverter]::ToInt16($run.Data[1],512*$h+2*(Lane $p)) -ne (10000,200,32767)[$h]){ $wrong++ } };Write-Worst 'scales of a position' $wrong 0 $run 3 'head'
$angles=[byte[]]::new(256*110);$random.NextBytes($angles);$add=[int16[]]::new(256);[Array]::Fill($add,[int16]-32768);$run=Invoke-Kernel ([RowKernels]::NextPosition('k')) @((New-Bytes 128 @(,@(0,$p))),(Get-Bytes $add),$angles,[byte[]]::new(256));[int]$wrong=[BitConverter]::ToInt32($run.Data[0],0) -ne 102
for([int]$i=0;$i -lt 256;$i++){ if($run.Data[3][$i] -ne $angles[256*$p+$i] -or [BitConverter]::ToInt16($run.Data[1],2*$i) -ne ($i -eq (Lane $p) ? 0 : -32768)){ $wrong++ } };Write-Worst 'the next position' $wrong 0 $run 1 'position'
$data=@([byte[]]::new(128*$blocks),$raw,(New-Bytes 128 @(,@(0,3))));$a=At $data;$run=Invoke-Kernel ([RowKernels]::TableRow('k')) $data ($a[0],$a[1],$a[2],$blocks);[double]$worst=0
for([int]$n=0;$n -lt $blocks;$n++){ [int]$at=3*$row+18*$n;[double]$u=[double][BitConverter]::ToHalf($raw,$at)*16384;for([int]$i=0;$i -lt 32;$i++){ [int]$v=$i -lt 16 ? $raw[$at+2+$i] -band 15 : $raw[$at+2+$i-16] -shr 4;$worst=[Math]::Max($worst,[Math]::Abs([BitConverter]::ToInt32($run.Data[0],4*(32*$n+$i))-($v-8)*$u)) } };Write-Worst 'a row of a Q4_0 table' $worst 1 $run $blocks 'block'
$half=[byte[]]::new(768);$exact=[double[]]::new(384);for([int]$i=0;$i -lt 384;$i++){ $small=[Half]((Get-Normal)*[Math]::Pow(2,$random.Next(-8,3)));$exact[$i]=[double]$small;[BitConverter]::GetBytes($small).CopyTo($half,2*$i) };$data=@([byte[]]::new(512),$half,(New-Bytes 128 @(,@(0,2))));$a=At $data
$run=Invoke-Kernel ([RowKernels]::HalfRow('k')) $data ($a[0],$a[1],$a[2],2);[double]$worst=0;for([int]$i=0;$i -lt 128;$i++){ $worst=[Math]::Max($worst,[Math]::Abs([BitConverter]::ToInt32($run.Data[0],4*$i)-16384*$exact[256+$i])) };Write-Worst 'a row of a half precision table' $worst 0.5 $run 2 '64 numbers'
$x=[int[]]::new(256);for([int]$i=0;$i -lt 256;$i++){ $x[$i]=$random.Next(-100000,100000) };$x[177]=$x[200]=100001;$data=@((Get-Bytes $x),[byte[]]::new(128),[byte[]]::new(128));$a=At $data;$run=Invoke-Kernel ([RowKernels]::Largest('k')) $data ($a[0],4,$a[1],$a[2]);Write-Worst 'the place of the largest' ([Math]::Abs([BitConverter]::ToInt32($run.Data[1],0)-177)) 0 $run 4 '64 numbers'
# LayerNorm to bytes: numbers around a mean, one far away. Then 1 / the factor, which offsets of the matrix behind it are scaled with.
foreach($far in 3e5,2e8){ [int]$n=1024;$x=[int[]]::new($n);$w=[int16[]]::new(2*$n);for([int]$i=0;$i -lt $n;$i++){ $x[$i]=[int](150000+200000*(Get-Normal));$w[(Lane $i)]=$random.Next(3000,16384);$w[$n+(Lane $i)]=$random.Next(-16383,16384) };$x[77]=[int]$far
    $record=[byte[]]::new(384);$data=@((Get-Bytes $x),[byte[]]::new($n),$record,(Get-Bytes $w),[byte[]]::new(2*$n/32+128),[byte[]]::new(2*$n),[byte[]]::new(128));$a=At $data;(New-Bytes 28 @(@(0,[int]($n/64)),@(4,[int]$a[4]),@(8,[int]$a[5]),@(12,[int]$a[6]),@(16,[float]2e-4),@(20,[float]0.4),@(24,[float]1e6))).CopyTo($record,0)
    $run=Invoke-Kernel ([PlainRowKernels]::NormBytes('k')) $data;[double]$f=Float $run.Data[6] 0;[double]$mean=0;foreach($v in $x){ $mean+=$v/$n };[double]$square=1e6;foreach($v in $x){ $square+=($v-$mean)*($v-$mean)/$n };[double]$worst=0;$total=[int[]]::new($n/32)
    for([int]$i=0;$i -lt $n;$i++){ [int]$g=Signed $run.Data[1][$i];$worst=[Math]::Max($worst,[Math]::Abs($g-(($x[$i]-$mean)/[Math]::Sqrt($square)*$w[(Lane $i)]*2e-4+$w[$n+(Lane $i)]*8e-5)/$f));$total[$i -shr 5]-=8*$g };[int]$wrong=0;for([int]$i=0;$i -lt $total.Length;$i++){ if([BitConverter]::ToInt16($run.Data[4],2*$i) -ne $total[$i]){ $wrong++ } }
    Write-Worst "LayerNorm of a row to bytes, $far" $worst 1 $run ($n/64) '64 numbers';Write-Worst '  its blocks'' sums' $wrong 0 $run ($n/64) '64 numbers';Write-Worst '  1 / its factor, in millionths' (1e6*[Math]::Abs($f*(Float $run.Data[6] 4)-1)) 2 $run 1 'row' }
$run=Invoke-Kernel ([PlainRowKernels]::Inverse('k')) @((New-Bytes 128 @(,@(0,[float]0.037))),[byte[]]::new(128));Write-Worst '1 / a factor, in millionths' (1e6*[Math]::Abs(0.037*(Float $run.Data[1] 0)-1)) 2 $run 1 'factor'
# GELU of a row, for rows whose largest number is 30, 5 and 0.6.
foreach($far in 30,5,0.6){ [int]$n=4096;$x=[int[]]::new($n);for([int]$i=0;$i -lt $n;$i++){ $x[$i]=[int]($far*30000*[Math]::Max(-1,[Math]::Min(1,(Get-Normal)/3))) };$x[3]=[int]($far*1e5);$x[4]=[int](-$far*3e5);$x[5]=0
    $record=[byte[]]::new(640);$data=@((Get-Bytes $x),[byte[]]::new($n),$record,(New-Bytes 128 @(@(0,[float]0.5),@(4,[float]2e-3))),[byte[]]::new(2*$n/32+128),[byte[]]::new(2*$n),[byte[]]::new(128));$a=At $data
    (New-Bytes 28 @(@(0,[int]($n/64)),@(4,[int]$a[4]),@(8,[int]$a[5]),@(12,[int]$a[6]),@(16,[int]$a[3]),@(20,[int]($a[3]+4)),@(24,[float]0.01))).CopyTo($record,0);[PlainRowKernels]::GeluTable().CopyTo($record,384)
    $run=Invoke-Kernel ([PlainRowKernels]::GeluBytes('k')) $data;[double]$f=Float $run.Data[6] 0;[double]$worst=0;for([int]$i=0;$i -lt $n;$i++){ [double]$v=$x[$i]*1e-5;$worst=[Math]::Max($worst,[Math]::Abs((Signed $run.Data[1][$i])-([Math]::Max($v,0)-[PlainRowKernels]::Hump([Math]::Abs($v)))/$f)) };Write-Worst "GELU with tanh of a row to bytes, $far" $worst 1 $run ($n/64) '64 numbers' }
# Heads of 64 apart and together.
$x=[int[]]::new(512);for([int]$i=0;$i -lt 512;$i++){ $x[$i]=$random.Next() };$data=@((Get-Bytes $x),[byte[]]::new(4096));$a=At $data;$run=Invoke-Kernel ([PlainRowKernels]::SplitHeads('k')) $data ($a[0],$a[1],4);[int]$wrong=0
for([int]$h=0;$h -lt 8;$h++){ for([int]$i=0;$i -lt 128;$i++){ [int]$want=($i -shr 6) -eq ($h -band 1) ? $x[64*$h+($i -band 63)] : 0;if([BitConverter]::ToInt32($run.Data[1],512*$h+4*$i) -ne $want){ $wrong++ } } };Write-Worst 'heads of 64 apart' $wrong 0 $run 8 'head'
$data=@($run.Data[1],[byte[]]::new(2048));$a=At $data;$run=Invoke-Kernel ([PlainRowKernels]::JoinHeads('k')) $data ($a[0],$a[1],4);[int]$wrong=0;for([int]$i=0;$i -lt 512;$i++){ if([BitConverter]::ToInt32($run.Data[1],4*$i) -ne $x[$i]){ $wrong++ } };Write-Worst 'heads of 64 together' $wrong 0 $run 8 'head'
$script:groups=15
}
# --- Rows of a table by number: 96 picks out of 300 rows of 192 channels, the last of them twice.
if(!$Original){ & {
$words=New-Rows 300 192 32768;$table=[uint16[]]::new(300*192);for([int]$r=0;$r -lt 300;$r++){ for([int]$c=0;$c -lt 192;$c++){ $table[192*$r+$c]=[uint16]($words[$r,$c]+32768) } };$picks=[int[]]@(1..94 | ForEach-Object { $random.Next(300) })+@(299,299);$want=[double[,]]::new(96,192);for([int]$r=0;$r -lt 96;$r++){ for([int]$c=0;$c -lt 192;$c++){ $want[$r,$c]=$words[$picks[$r],$c] } }
$run=Invoke-Kernel ([LayoutKernels]::Gather('gather')) @([byte[]]::new(2*96*192),(Get-Bytes $table),(New-Bytes 128 @(@(0,3),@(4,3),@(8,384))),(Get-Bytes ([int[]]$picks)));Write-Worst 'rows of a table by number' (Get-Differences $run.Data[0] $want) 0 $run (96*192/64) 'vector'
} }
# --- Pictures: rows from anywhere to anywhere, and rows set to given numbers.
if(!$Original){ & {
$x=New-Rows 160 64 32768;$from=[int[]]::new(96);for([int]$r=0;$r -lt 96;$r++){ $from[$r]=$random.Next(160) };$at={ param([int]$row) ($row -shr 5)*4096+(($row -band 31) -shr 1)*128 }
$words=[Collections.Generic.List[object]]::new();$words.Add(@(0,48));$words.Add(@(4,2));foreach($v in 0..47){ foreach($odd in 0,1){ [int]$row=$from[2*$v+$odd];$words.Add(@((128+12*$v+4*$odd),((& $at $row)+16*($row -band 1)))) };$words.Add(@((136+12*$v),(& $at (2*$v)))) }
$run=Invoke-Kernel ([PictureKernels]::MapRows('rows')) @((ConvertTo-Tiles $x),[byte[]]::new(12288),(New-Bytes 768 $words));$want=[double[,]]::new(96,64);for([int]$r=0;$r -lt 96;$r++){ for([int]$c=0;$c -lt 64;$c++){ $want[$r,$c]=$x[$from[$r],$c] } };Write-Worst 'rows from anywhere' (Get-Differences $run.Data[1] $want) 0 $run 96 'vector'
$values=[int[]]::new(64);$both=[uint32[]]::new(64);for([int]$c=0;$c -lt 64;$c++){ $values[$c]=$random.Next(-30000,30000);$both[$c]=[uint32](65537L*($values[$c]+32768)) };$want=$x.Clone();$stay=[ordered]@{}
foreach($row in 3,8,9,64,77,130,131){ for([int]$c=0;$c -lt 64;$c++){ $want[$row,$c]=$values[$c] };[string]$key=& $at $row;[long]$mask=$stay.Contains($key) ? $stay[$key] : 4294967295L;$stay[$key]=$mask -band ($row -band 1 ? 65535L : 4294901760L) }
$words=@(@(0,[int]$stay.Count),@(4,2),@(8,128));[int]$n=128;foreach($key in $stay.Keys){ $words+=,@($n,[int]$key);$words+=,@(($n+4),[uint32]$stay[$key]);$n+=8 }
$run=Invoke-Kernel ([PictureKernels]::SetRows('set')) @((ConvertTo-Tiles $x),(Get-Bytes $both),(New-Bytes 256 $words));Write-Worst 'some rows set to given numbers' (Get-Differences $run.Data[0] $want) 0 $run (2*$stay.Count) 'vector'
} }
# --- A group norm of 4 groups of 15 channels, which end where no block does. The first 25 channels have steps of one size and the others of another. Every 65th row is blank.
if(!$Original){ & {
[int]$rows=520;[int]$channels=60;$unit=[double[]]::new($channels);$gain=[double[]]::new($channels);$offset=[double[]]::new($channels);$x=[double[,]]::new($rows,$channels);[double]$out=0.0005;[int]$count=15*512
for([int]$c=0;$c -lt $channels;$c++){ $unit[$c]=($c -lt 25 ? 0.0004 : 0.0009)*(0.5+0.5*$random.NextDouble());$gain[$c]=0.8*(Get-Normal);$offset[$c]=0.5*(Get-Normal);[double]$spread=0.2+1.8*$random.NextDouble();[double]$mean=Get-Normal
    for([int]$r=0;$r -lt $rows;$r++){ if($r%65 -ne 64){ $x[$r,$c]=[Math]::Clamp([Math]::Round(($mean+$spread*(Get-Normal))/$unit[$c]),-32768,32767) } } }
$in=ConvertTo-Tiles $x;[int]$tiles=17;$run=Invoke-Kernel ([PictureKernels]::MomentsApart('sums')) @($in,[byte[]]::new(1024),(New-Bytes 128 @(@(0,2),@(4,$tiles),@(8,4096))));$sums=$run.Data[1];$got=Get-Ints $sums;[double]$worst=0
for([int]$c=0;$c -lt $channels;$c++){ $sum=[long[]]::new(4);for([int]$r=0;$r -lt $rows;$r++){ [int]$v=$x[$r,$c];[int]$a=$v -shr 8;[int]$b=$v -band 255;$sum[0]+=$v;$sum[1]+=$a*$a;$sum[2]+=$a*$b;$sum[3]+=$b*$b };for([int]$q=0;$q -lt 4;$q++){ $worst=[Math]::Max($worst,[Math]::Abs($got[128*($c -shr 5)+32*$q+($c -band 31)]-$sum[$q])) } };Write-Worst 'sums of tiles that lie apart' $worst 0 $run (32*$tiles) 'vector'
$numbers=[float[]]::new(4*$channels);for([int]$c=0;$c -lt $channels;$c++){ $numbers[4*$c]=$unit[$c];$numbers[4*$c+1]=$gain[$c]*$unit[$c]/$out;$numbers[4*$c+2]=$offset[$c]/$out;$numbers[4*$c+3]=$gain[$c]/$out }
$record=[byte[]]::new(1152);(New-Bytes 8 @(@(0,$tiles),@(4,2))).CopyTo($record,0);$run=Invoke-Kernel ([PictureKernels]::GroupNumbers('group')) @($sums,$record,(New-Bytes 128 @(@(0,4),@(4,15),@(8,[float](1/$count)),@(12,[float]1e-5),@(16,-120))),(Get-Bytes $numbers)) @(@(0,0),@(1,128),@(2,0),@(3,0))
$add=Invoke-Kernel ([VectorKernels]::ScaleAdd('add')) @($in,$run.Data[1],[byte[]]::new($in.Length)) @(@(0,0),@(0,0),@(1,0),@(2,0));$y=ConvertFrom-Tiles $add.Data[2] $rows $channels;[double]$signal=0;[double]$noise=0
for([int]$g=0;$g -lt 4;$g++){ [double]$sum=0;[double]$square=0;for([int]$c=15*$g;$c -lt 15*$g+15;$c++){ for([int]$r=0;$r -lt $rows;$r++){ [double]$v=$x[$r,$c]*$unit[$c];$sum+=$v;$square+=$v*$v } };[double]$mean=$sum/$count;[double]$sigma=[Math]::Sqrt($square/$count-$mean*$mean+1e-5)
    for([int]$c=15*$g;$c -lt 15*$g+15;$c++){ for([int]$r=0;$r -lt $rows;$r++){ if($r%65 -ne 64){ [double]$e=[Math]::Clamp((($x[$r,$c]*$unit[$c]-$mean)/$sigma*$gain[$c]+$offset[$c])/$out,-32768,32767);$signal+=$e*$e;$noise+=($y[$r,$c]-$e)*($y[$r,$c]-$e) } } } };Write-Result 'a group norm by groups of 15' $signal $noise 50 $run $channels 'channel'
} }
# --- Two tensors multiplied, every channel with a shift of its own.
if(!$Original){ & {
$a=New-Rows 64 64 32768;$b=New-Rows 64 64 32768;$shift=[int[]]::new(64);for([int]$c=0;$c -lt 64;$c++){ $shift[$c]=$random.Next(6,20) }
$record=[byte[]]::new(128+1024);[BitConverter]::GetBytes(4).CopyTo($record,0);foreach($n in 0..3){ for([int]$c=0;$c -lt 32;$c++){ [int]$s=$shift[32*($n -band 1)+$c];[BitConverter]::GetBytes($s).CopyTo($record,128+256*$n+4*$c);[BitConverter]::GetBytes(1 -shl ($s-1)).CopyTo($record,256+256*$n+4*$c) } }
$one=ConvertTo-Tiles $a;$run=Invoke-Kernel ([PictureKernels]::Product('product')) @($one,(ConvertTo-Tiles $b),$record,[byte[]]::new($one.Length));$want=[double[,]]::new(64,64);for([int]$r=0;$r -lt 64;$r++){ for([int]$c=0;$c -lt 64;$c++){ $want[$r,$c]=[Math]::Clamp(([int]$a[$r,$c]*[int]$b[$r,$c]+(1 -shl ($shift[$c]-1))) -shr $shift[$c],-32768,32767) } };Write-Worst 'two tensors multiplied' (Get-Differences $run.Data[3] $want) 0 $run 64 'vector'
} }
# --- SiLU: GeluScaled with a table of its own. x in steps of 2^(e-15) and y in half of them, so x may use half of 16 bits.
if(!$Original){ & {
foreach($e in 3,4){ $x=[double[,]]::new(64,64);for([int]$n=0;$n -lt 4096;$n++){ $x[($n -shr 6),($n -band 63)]=[Math]::Round((($n-2048)*4+$random.Next(4))*2) };[int]$k=$e-6
    $record=[byte[]]::new(384);(New-Bytes 16 @(@(0,4),@(4,[Math]::Max($k,0)),@(8,[Math]::Max(-$k,0)),@(12,[int][Math]::Min(32767,8191*[Math]::Pow(2,-$k))))).CopyTo($record,0);[PictureKernels]::SiluTable().CopyTo($record,128)
    $in=ConvertTo-Tiles $x;$run=Invoke-Kernel ([VectorKernels]::GeluScaled('silu')) @($in,[byte[]]::new($in.Length),$record);$y=ConvertFrom-Tiles $run.Data[1] 64 64;[double]$signal=0;[double]$noise=0;[double]$unit=[Math]::Pow(2,$e-15)
    for([int]$r=0;$r -lt 64;$r++){ for([int]$c=0;$c -lt 64;$c++){ [double]$v=$x[$r,$c]*$unit;[double]$want=2*$v/(1+[Math]::Exp(-$v))/$unit;$signal+=$want*$want;$noise+=($y[$r,$c]-$want)*($y[$r,$c]-$want) } };Write-Result "SiLU up to $([Math]::Pow(2,$e-1))" $signal $noise 68 $run 64 'vector' }
} }
# --- A row of x out of its strips of 64 columns, as a pass of 256 rows and one of 64 have them: every byte the same as a plain copy, and nothing beside the row written.
if(!$Original){ & { $draws=[Random]::new(23)
foreach($rows in 256,64){ [int]$strips=80;$x=[byte[]]::new(256*$rows*$strips);$draws.NextBytes($x);$code=Get-Code ([StripKernels]::Row('strips',256*$rows)) -Groups 63;[int]$wrong=0
    foreach($row in 0,($rows-1)){ $room=[byte[]]::new(256*$strips+256);$draws.NextBytes($room);$before=[byte[]]$room.Clone();$run=Invoke-Kernel $null @($x,$room) @(@(0,(256*$row)),@(1,128),$strips) $code
        for([int]$i=0;$i -lt $room.Length;$i++){ [int]$at=$i-128;[int]$want=$at -ge 0 -and $at -lt 256*$strips ? $x[256*$rows*($at -shr 8)+256*$row+($at -band 255)] : $before[$i];if($run.Data[1][$i] -ne $want){ $wrong++ } }; if([Convert]::ToHexString($run.Data[0]) -cne [Convert]::ToHexString($x)){ $wrong++ } }
    Write-Worst "a row of 5,120 out of strips of $rows rows" $wrong 0 $run (2*$strips) 'vector' }
} }
if($script:failed){ throw "$($script:failed) kernels are not exact enough." }
