#requires -Version 7.4
[CmdletBinding()]
param([switch]$Capture,[switch]$Worker,[string]$Directory)
$ErrorActionPreference='Stop'
$source=Join-Path (Split-Path -Parent $PSScriptRoot) 'PSC.ps1'
if(!$Worker){
    $temporary=[IO.Directory]::CreateTempSubdirectory('psc-dump-test-')
    try{
        $hostPath=(Get-Process -Id $PID).Path
        & $hostPath -NoProfile -File $PSCommandPath -Worker -Directory $temporary.FullName -Capture:$Capture
        if($LASTEXITCODE){throw 'Dump diagnostics worker failed'}
    }finally{
        foreach($file in $temporary.GetFiles()){[IO.File]::Delete($file.FullName)}
        $temporary.Delete()
    }
    return
}
if([string]::IsNullOrEmpty($Directory)){throw 'Worker directory required'}
$workerDirectory=[IO.DirectoryInfo]::new([IO.Path]::GetFullPath($Directory))
$tempRoot=[IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd([IO.Path]::DirectorySeparatorChar)
if(!$workerDirectory.Exists -or $workerDirectory.Parent.FullName -ine $tempRoot -or !$workerDirectory.Name.StartsWith('psc-dump-test-',[StringComparison]::Ordinal) -or ($workerDirectory.Attributes -band [IO.FileAttributes]::ReparsePoint) -or [IO.Directory]::GetFileSystemEntries($workerDirectory.FullName).Length){throw 'Worker requires a new private test directory'}

function Write-ImportFixture([string]$name,[string]$path){
    $data=[Text.Encoding]::ASCII.GetBytes($name+[char]0+'kernel32.dll'+[char]0)
    $stream=[IO.File]::Open($path,[IO.FileMode]::CreateNew)
    $writer=[IO.BinaryWriter]::new($stream)
    try{
        $writer.Write([uint16]0);$writer.Write([uint16]65535);$writer.Write([uint16]0);$writer.Write([uint16]0x8664)
        $writer.Write([uint32]0);$writer.Write([uint32]$data.Length);$writer.Write([uint16]0);$writer.Write([uint16]4)
        $writer.Write($data)
    }finally{$writer.Dispose();$stream.Dispose()}
}
function Write-ChildFixture([type]$instruction,[type]$encoding,[string]$path,[bool]$crash){
    # Instructions use PSC's encoder. COFF headers and relocations are test data.
    $code=[Collections.Generic.List[byte]]::new()
    $step=$instruction::Create('sub-rsp');$step.Imm=40;$code.AddRange($encoding::X64($step,0))
    $prologue=$code.Count
    $step=$instruction::Create('movimm32');$step.Dst=1;$step.Imm=60000;if($crash){$step.Imm=5000};$code.AddRange($encoding::X64($step,0))
    $step=$instruction::Create('movimm32');$step.Dst=2;$step.Imm=0;$code.AddRange($encoding::X64($step,0))
    $step=$instruction::Create('call-import');$code.AddRange($encoding::X64($step,0));$sleepFix=$code.Count-4
    $relocations=[Collections.Generic.List[object]]::new()
    $relocations.Add(@($sleepFix,3,4))
    if($crash){
        foreach($register in 1,2,8,9){
            $step=$instruction::Create('movimm32');$step.Dst=$register;$step.Imm=0
            if($register -eq 1){$step.Imm=4660}
            $code.AddRange($encoding::X64($step,0))
        }
        $step=$instruction::Create('call-import');$code.AddRange($encoding::X64($step,0));$relocations.Add(@(($code.Count-4),5,4))
    }
    $step=$instruction::Create('mov32');$step.Dst=1;$step.Src=0;$code.AddRange($encoding::X64($step,0))
    $step=$instruction::Create('call-import');$code.AddRange($encoding::X64($step,0));$exitFix=$code.Count-4
    $relocations.Add(@($exitFix,4,4))
    $step=$instruction::Create('add-rsp');$step.Imm=40;$code.AddRange($encoding::X64($step,0))
    $step=$instruction::Create('ret');$code.AddRange($encoding::X64($step,0))
    $length=$code.Count
    $unwind=[byte[]]@(1,$prologue,1,0,$prologue,0x42,0,0)
    $stream=[IO.File]::Open($path,[IO.FileMode]::CreateNew)
    $writer=[IO.BinaryWriter]::new($stream)
    try{
        $raw=140;$xdata=$raw+$length;$pdata=$xdata+8;$textRel=$pdata+12;$pdataRel=$textRel+10*$relocations.Count;$symbols=$pdataRel+30
        $writer.Write([uint16]0x8664);$writer.Write([uint16]3);$writer.Write([uint32]0)
        $writer.Write([uint32]$symbols);$writer.Write([uint32]6);$writer.Write([uint16]0);$writer.Write([uint16]0)
        foreach($section in @(@('.text',$length,$raw,$textRel,$relocations.Count,0x60500020),@('.xdata',8,$xdata,0,0,0x40300040),@('.pdata',12,$pdata,$pdataRel,3,0x40300040))){
            $nameBytes=[byte[]]::new(8);[Text.Encoding]::ASCII.GetBytes($section[0]).CopyTo($nameBytes,0)
            $writer.Write($nameBytes);$writer.Write([uint32]0);$writer.Write([uint32]0)
            $writer.Write([uint32]$section[1]);$writer.Write([uint32]$section[2]);$writer.Write([uint32]$section[3]);$writer.Write([uint32]0)
            $writer.Write([uint16]$section[4]);$writer.Write([uint16]0);$writer.Write([uint32]$section[5])
        }
        $writer.Write($code.ToArray());$writer.Write($unwind);$writer.Write([byte[]]::new(12))
        foreach($rel in @($relocations.ToArray())+@(@(0,0,3),@(4,1,3),@(8,2,3))){
            $writer.Write([uint32]$rel[0]);$writer.Write([uint32]$rel[1]);$writer.Write([uint16]$rel[2])
        }
        [byte[]]$sleepName=[Text.Encoding]::ASCII.GetBytes('__imp_SleepEx'+[char]0)
        [byte[]]$exitName=[Text.Encoding]::ASCII.GetBytes('__imp_ExitProcess'+[char]0)
        [byte[]]$raiseName=[Text.Encoding]::ASCII.GetBytes('__imp_RaiseException'+[char]0)
        foreach($symbol in @(@('Entry',0,1,0),@('End',$length,1,0),@('Unwind',0,2,0),@('',0,0,0),@('',0,0,0),@('',0,0,0))){
            $nameBytes=[byte[]]::new(8)
            if($symbol[0]){[Text.Encoding]::ASCII.GetBytes($symbol[0]).CopyTo($nameBytes,0)}
            else{
                [uint32]$offset=4
                if($writer.BaseStream.Position -ge $symbols+18*4){$offset+= $sleepName.Length}
                if($writer.BaseStream.Position -ge $symbols+18*5){$offset+= $exitName.Length}
                [BitConverter]::GetBytes($offset).CopyTo($nameBytes,4)
            }
            $writer.Write($nameBytes);$writer.Write([uint32]$symbol[1]);$writer.Write([int16]$symbol[2])
            $writer.Write([uint16]$symbol[3]);$writer.Write([byte]2);$writer.Write([byte]0)
        }
        $writer.Write([uint32]($sleepName.Length+$exitName.Length+$raiseName.Length+4));$writer.Write($sleepName);$writer.Write($exitName);$writer.Write($raiseName)
    }finally{$writer.Dispose();$stream.Dispose()}
}

foreach($faculty in 'HandleTable','DumpDiagnostics','NativeEncoding'){
    $build=& $source -Mode BuildFaculty -Faculty $faculty -RuntimeDirectory $Directory
    $artifact=Join-Path $Directory ($faculty+'.dll')
    if(!(Test-Path -LiteralPath $artifact) -or (Get-FileHash -LiteralPath $artifact).Hash -cne $build.SHA256){throw 'Faculty artifact identity differs'}
}
$handles=[Reflection.Assembly]::LoadFrom((Join-Path $Directory 'HandleTable.dll'))
$dump=[Reflection.Assembly]::LoadFrom((Join-Path $Directory 'DumpDiagnostics.dll'))
$native=[Reflection.Assembly]::LoadFrom((Join-Path $Directory 'NativeEncoding.dll'))
$callback=$dump.GetType('PscDumpCallback',$true)
$stateType=$dump.GetType('PscDumpState',$true)
if($IsWindows){
    $dumpType=$dump.GetType('PscDumpDiagnostics',$true)
    $refused=$false
    try{$null=$dumpType::CaptureOwned($null,[uint64]0,(Join-Path $Directory 'invalid.dmp'),1)}catch{if($_.ToString() -notmatch 'limit'){throw};$refused=$true}
    if(!$refused){throw 'Invalid dump bound was admitted'}
    $refused=$false
    try{$null=$dumpType::CaptureOwned($null,[uint64]0,((Join-Path $Directory 'invalid.dmp')+':stream'),65536)}catch{if($_.ToString() -notmatch 'Alternate data streams'){throw};$refused=$true}
    if(!$refused){throw 'Alternate data stream was admitted'}
}
$state=$stateType::new();$state.Limit=65536;$state.Stream=[IO.MemoryStream]::new(65536)
$input=[Runtime.InteropServices.Marshal]::AllocHGlobal(48)
$output=[Runtime.InteropServices.Marshal]::AllocHGlobal(8)
$buffer=[Runtime.InteropServices.Marshal]::AllocHGlobal(4)
try{
    [Runtime.InteropServices.Marshal]::Copy([byte[]]::new(48),0,$input,48)
    [Runtime.InteropServices.Marshal]::Copy([byte[]]@(77,68,77,80),0,$buffer,4)
    [Runtime.InteropServices.Marshal]::WriteInt32($input,12,6)
    $state.Deadline=1
    if($callback::Apply($state,$input,$output) -ne 1 -or [Runtime.InteropServices.Marshal]::ReadInt32($output,0) -ne 1 -or [Runtime.InteropServices.Marshal]::ReadInt32($output,4) -ne 1){throw 'Expired cancellation was not requested'}
    $state.Deadline=0
    if($callback::Apply($state,$input,$output) -ne 1 -or [Runtime.InteropServices.Marshal]::ReadInt32($output,4) -ne 0){throw 'Active cancellation differed'}
    [Runtime.InteropServices.Marshal]::WriteInt32($input,12,11)
    if($callback::Apply($state,$input,$output) -ne 1 -or !$state.Started){throw 'I/O start failed'}
    [Runtime.InteropServices.Marshal]::WriteInt32($input,12,12)
    [Runtime.InteropServices.Marshal]::WriteInt64($input,24,4)
    [Runtime.InteropServices.Marshal]::WriteIntPtr($input,32,$buffer)
    [Runtime.InteropServices.Marshal]::WriteInt32($input,40,4)
    if($callback::Apply($state,$input,$output) -ne 1 -or $state.Writes -ne 1 -or $state.Stream.Length -ne 8 -or $state.Stream.GetBuffer()[4] -ne 77){throw 'Bounded I/O write differs'}
    [Runtime.InteropServices.Marshal]::WriteInt64($input,24,65534)
    if($callback::Apply($state,$input,$output) -ne 0 -or !$state.Failure){throw 'Oversized write was admitted'}
    [Runtime.InteropServices.Marshal]::WriteInt32($input,12,13)
    if($callback::Apply($state,$input,$output) -ne 1 -or !$state.Finished){throw 'I/O finish failed'}
    [Runtime.InteropServices.Marshal]::WriteInt32($input,12,12)
    [Runtime.InteropServices.Marshal]::WriteInt64($input,24,0)
    if($callback::Apply($state,$input,$output) -ne 0){throw 'Write after finish was admitted'}
}finally{
    $state.Stream.Dispose()
    [Runtime.InteropServices.Marshal]::FreeHGlobal($buffer)
    [Runtime.InteropServices.Marshal]::FreeHGlobal($output)
    [Runtime.InteropServices.Marshal]::FreeHGlobal($input)
}
$object=Join-Path $Directory 'child.obj';$sleep=Join-Path $Directory 'sleep.obj';$exit=Join-Path $Directory 'exit.obj'
Write-ChildFixture $native.GetType('PscNativeInstruction',$true) $native.GetType('PscNativeEncoding',$true) $object $false
$raise=Join-Path $Directory 'raise.obj'
Write-ImportFixture 'SleepEx' $sleep;Write-ImportFixture 'ExitProcess' $exit;Write-ImportFixture 'RaiseException' $raise
$exe=Join-Path $Directory 'child.exe'
$image=& $source -Mode Link -LinkInput @($object,$sleep,$exit,$raise) -EntrySymbol Entry -OutputPath $exe
$entry=@($image.CodeSymbols | Where-Object Name -CEQ 'Entry')
if($entry.Count -ne 1 -or !$entry[0].HasUnwindRange -or $entry[0].EndRva -le $entry[0].Rva+1){throw 'Missing linked unwind range'}
$location=$image.ResolveCode($exe,($entry[0].Rva+1))
if($null -eq $location -or $location.Symbol.Name -cne 'Entry' -or $location.Offset -ne 1 -or $null -ne $image.ResolveCode($entry[0].EndRva)){throw 'Linked code range differs'}
$bad=Join-Path $Directory 'not-image.bin';[IO.File]::WriteAllBytes($bad,[byte[]]@(0))
$refused=$false
try{$null=$image.ResolveCode($bad,$entry[0].Rva)}catch{if($_.ToString() -notmatch 'Image identity differs'){throw};$refused=$true}
if(!$refused){throw 'Mismatched image identity was admitted'}
"PASS compiled dump callback bounds and lifecycle, linked code ranges and image identity"

if($Capture){
    $tableType=$handles.GetType('HandleTable',$true)
    $processType=$handles.GetType('HandleProcess',$true)
    $dumpType=$dump.GetType('PscDumpDiagnostics',$true)
    $table=$tableType::Create(2)
    try{
        $owner=$tableType::Register($table,[uint64]0,[object]::new(),[object], [Action] {param($x)})
        $child=$processType::Start($table,$owner,$exe,$Directory)
        $path=Join-Path $Directory 'owned.dmp'
        try{$evidence=$dumpType::CaptureOwned($table,$child,$path,16777216)}catch{
            if($processType::WaitRoot($table,$child,0)){
                $childProcess=[Diagnostics.Process]::GetProcessById([int]$processType::RootId($table,$child))
                try{throw "Owned fixture exited with code $($childProcess.ExitCode): $($_.Exception.Message)"}finally{$childProcess.Dispose()}
            }
            throw
        }
        $bytes=[IO.File]::ReadAllBytes($path)
        if($evidence.ProcessId -ne $processType::RootId($table,$child) -or $bytes.Length -ne $evidence.Bytes -or [Text.Encoding]::ASCII.GetString($bytes,0,4) -cne 'MDMP' -or (Get-FileHash -LiteralPath $path).Hash -cne $evidence.Sha256){throw 'Owned dump evidence differs'}
        $acl=Get-Acl -LiteralPath $path
        if(!$acl.AreAccessRulesProtected){throw 'Dump DACL is not protected'}
        $refused=$false
        try{$null=$dumpType::CaptureOwned($table,$child,$path,16777216)}catch{if($_.ToString() -notmatch 'CREATE_NEW'){throw};$refused=$true}
        if(!$refused -or (Get-FileHash -LiteralPath $path).Hash -cne $evidence.Sha256){throw 'Existing dump was overwritten'}
        $refused=$false
        try{$null=$dumpType::CaptureCrashOwned($table,$child,$path,16777216,1000)}catch{if($_.ToString() -notmatch 'CREATE_NEW'){throw};$refused=$true}
        if(!$refused -or $processType::WaitRoot($table,$child,0)){throw 'Existing output did not reject crash capture before attach'}
        "PASS owned child minidump, bytes $($evidence.Bytes), SHA256 $($evidence.Sha256), protected DACL and CREATE_NEW"
        $timeoutPath=Join-Path $Directory 'timeout.dmp'
        $refused=$false
        try{$null=$dumpType::CaptureCrashOwned($table,$child,$timeoutPath,16777216,1200)}catch{if($_.ToString() -notmatch 'time or event bound'){throw};$refused=$true}
        if(!$refused -or (Test-Path -LiteralPath $timeoutPath) -or $processType::WaitRoot($table,$child,0)){throw 'Timed-out debugger did not detach from the live owned child'}
        $crashObject=Join-Path $Directory 'crash.obj';$crashExe=Join-Path $Directory 'crash.exe'
        Write-ChildFixture $native.GetType('PscNativeInstruction',$true) $native.GetType('PscNativeEncoding',$true) $crashObject $true
        $null=& $source -Mode Link -LinkInput @($crashObject,$sleep,$exit,$raise) -EntrySymbol Entry -OutputPath $crashExe
        $crash=$processType::Start($table,$owner,$crashExe,$Directory)
        $crashPath=Join-Path $Directory 'crash.dmp'
        $evidence=$dumpType::CaptureCrashOwned($table,$crash,$crashPath,16777216,20000)
        $bytes=[IO.File]::ReadAllBytes($crashPath)
        if(!$evidence.HasException -or $evidence.ExceptionCode -ne 4660 -or !$evidence.ExceptionThreadId -or !$evidence.InstructionPointer -or !$evidence.StackPointer -or (Get-FileHash -LiteralPath $crashPath).Hash -cne $evidence.Sha256){throw 'Owned crash evidence differs'}
        [int]$streams=[BitConverter]::ToInt32($bytes,8);[int]$directoryRva=[BitConverter]::ToInt32($bytes,12)
        $found=$false
        for([int]$i=0;$i -lt $streams;$i++){
            $at=$directoryRva+12*$i
            if([BitConverter]::ToInt32($bytes,$at) -eq 6){
                $exceptionRva=[BitConverter]::ToInt32($bytes,$at+8)
                if([BitConverter]::ToUInt32($bytes,$exceptionRva) -ne $evidence.ExceptionThreadId -or [BitConverter]::ToUInt32($bytes,$exceptionRva+8) -ne 4660){throw 'Minidump exception stream differs'}
                $contextRva=[BitConverter]::ToInt32($bytes,$exceptionRva+164)
                if([BitConverter]::ToInt64($bytes,$contextRva+248) -ne $evidence.InstructionPointer -or [BitConverter]::ToInt64($bytes,$contextRva+152) -ne $evidence.StackPointer){throw 'Minidump context differs'}
                $found=$true
            }
        }
        if(!$found){throw 'Minidump exception stream is missing'}
        "PASS owned second-chance exception, code $($evidence.ExceptionCode), context and exception stream, SHA256 $($evidence.Sha256); timeout detached"
    }finally{$tableType::Shutdown($table)}
}
