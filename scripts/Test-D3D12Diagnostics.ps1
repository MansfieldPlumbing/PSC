#requires -Version 7.4
[CmdletBinding()]
param([switch]$Device, [switch]$GpuValidation)
$ErrorActionPreference='Stop'
if($GpuValidation -and !$Device){throw '-GpuValidation requires -Device'}

# Build the canonical faculty through PSC's admitted file-backed build path.
$source=Join-Path (Split-Path -Parent $PSScriptRoot) 'PSC.ps1'
$tempRoot=[IO.Path]::GetFullPath([IO.Path]::GetTempPath())
$temporary=Join-Path $tempRoot ('psc-d3d12-'+[Guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($temporary)
try{
    $build=& $source -Mode BuildFaculty -Faculty D3D12Diagnostics -RuntimeDirectory $temporary
    $artifact=Join-Path $temporary 'D3D12Diagnostics.dll'
    if(!(Test-Path -LiteralPath $artifact) -or (Get-FileHash -LiteralPath $artifact).Hash -cne $build.SHA256){throw 'Faculty artifact identity differs'}
    $assembly=[Reflection.Assembly]::Load([IO.File]::ReadAllBytes($artifact))
    $optionsType=$assembly.GetType('PscD3D12DiagnosticOptions',$true)
    $nativeType=$assembly.GetType('PscD3D12Native',$true)
    $deviceType=$assembly.GetType('PscD3D12Device',$true)
    $evidenceType=$assembly.GetType('PscD3D12Evidence',$true)
    $identityType=$assembly.GetType('PscD3D12DispatchIdentity',$true)
    $options=$optionsType::new()
    if($deviceType::Options($options) -ne 0){throw 'Diagnostics must default to off'}
    $options.GpuValidation=$true
    $refused=$false
    try{$null=$deviceType::Options($options)}catch{$refused=$true}
    if(!$refused){throw 'GPU validation without the debug layer was admitted'}
    $options.DebugLayer=$true
    $options.Dred=$true
    if($deviceType::Options($options) -ne 7){throw 'Diagnostic options differ'}

    $buffer=$nativeType::Memory(40)
    try{
        [Runtime.InteropServices.Marshal]::WriteInt32($buffer,0,3)
        [Runtime.InteropServices.Marshal]::WriteInt32($buffer,4,1)
        [Runtime.InteropServices.Marshal]::WriteInt32($buffer,8,42)
        [Runtime.InteropServices.Marshal]::WriteIntPtr($buffer,16,[IntPtr]::Add($buffer,32))
        [Runtime.InteropServices.Marshal]::WriteInt64($buffer,24,4)
        [Runtime.InteropServices.Marshal]::Copy([byte[]]@(116,101,115,0),0,[IntPtr]::Add($buffer,32),4)
        $message=$deviceType::DecodeMessage($buffer,36)
        if($message.Category -ne 3 -or $message.Severity -ne 1 -or $message.Id -ne 42 -or $message.Description -cne 'tes'){throw 'Message decoding differs'}
        $refused=$false
        try{$null=$deviceType::DecodeMessage($buffer,31)}catch{$refused=$true}
        if(!$refused){throw 'Short message was admitted'}
        [Runtime.InteropServices.Marshal]::WriteIntPtr($buffer,16,[IntPtr]::Add($buffer,39))
        $refused=$false
        try{$null=$deviceType::DecodeMessage($buffer,36)}catch{$refused=$true}
        if(!$refused){throw 'Out-of-bounds description was admitted'}
    }finally{[Runtime.InteropServices.Marshal]::FreeHGlobal($buffer)}

    $node=$nativeType::Memory(80)
    try{
        [Runtime.InteropServices.Marshal]::WriteIntPtr($node,72,$node)
        $e=$evidenceType::new()
        $read=$deviceType.GetMethod('ReadBreadcrumbs',[Reflection.BindingFlags]'Static,Public,NonPublic')
        $null=$read.Invoke($null,[object[]]@($node,$e))
        if($e.Breadcrumbs.Count -ne 1 -or !$e.BreadcrumbsTruncated){throw 'Breadcrumb cycle was not bounded'}
    }finally{[Runtime.InteropServices.Marshal]::FreeHGlobal($node)}

    $node=$nativeType::Memory(80)
    $history=$nativeType::Memory(65536*4)
    $completed=$nativeType::Memory(4)
    $name=[Runtime.InteropServices.Marshal]::StringToHGlobalAnsi('queue')
    try{
        [Runtime.InteropServices.Marshal]::Copy([byte[]]::new(65536*4),0,$history,65536*4)
        [Runtime.InteropServices.Marshal]::WriteIntPtr($node,0,$name)
        [Runtime.InteropServices.Marshal]::WriteIntPtr($node,16,$name)
        [Runtime.InteropServices.Marshal]::WriteInt32($node,48,65537)
        [Runtime.InteropServices.Marshal]::WriteIntPtr($node,56,$completed)
        [Runtime.InteropServices.Marshal]::WriteIntPtr($node,64,$history)
        [Runtime.InteropServices.Marshal]::WriteInt32($completed,65537)
        [Runtime.InteropServices.Marshal]::WriteInt32($history,6)
        [Runtime.InteropServices.Marshal]::WriteInt32($history,4*65535,17)
        $e=$evidenceType::new()
        $null=$read.Invoke($null,[object[]]@($node,$e))
        $crumb=$e.Breadcrumbs[0]
        if($crumb.CommandQueue -cne 'queue' -or $crumb.Count -ne 65537 -or $crumb.Completed -ne 65537 -or !$crumb.HasLastOperation -or $crumb.LastOperation -ne 6 -or !$crumb.HistoryOverwritten -or !$crumb.HistoryTruncated -or $crumb.History.Count -ne 64 -or $crumb.History[63].Index -ne 65536){throw 'Breadcrumb history decoding differs'}
        [Runtime.InteropServices.Marshal]::WriteIntPtr($node,0,$name)
        $ids=[Array]::CreateInstance($identityType,1)
        $ids.SetValue($identityType::Create('queue',65536,[Guid]::NewGuid(),('a'*64),('b'*40),'PSC dispatch'),0)
        if($e.Associate($ids) -ne 1 -or $crumb.History[63].CallerIdentity.DispatchId -ne $ids[0].DispatchId){throw 'Caller dispatch association differs'}
        $e.Breadcrumbs.Add($crumb)
        if($e.Associate($ids) -ne 0){throw 'Ambiguous command-list marker was admitted'}
        $e.Breadcrumbs.RemoveAt(1)
        [Runtime.InteropServices.Marshal]::WriteInt32($completed,1)
        $wrapped=$evidenceType::new()
        $null=$read.Invoke($null,[object[]]@($node,$wrapped))
        if($wrapped.Breadcrumbs[0].HasLastOperation -or !$wrapped.Breadcrumbs[0].CompletionValid -or $wrapped.Breadcrumbs[0].History[0].Index -ne 1){throw 'Overwritten completion was attributed'}
        [Runtime.InteropServices.Marshal]::WriteInt32($completed,65538)
        $invalid=$evidenceType::new()
        $null=$read.Invoke($null,[object[]]@($node,$invalid))
        if($invalid.Breadcrumbs[0].CompletionValid -or $invalid.Breadcrumbs[0].HasLastOperation -or $invalid.Breadcrumbs[0].History[0].CompletionKnown){throw 'Invalid completion was attributed'}
        [Runtime.InteropServices.Marshal]::WriteInt32($completed,65536)
        $beforeWrap=$evidenceType::new()
        $null=$read.Invoke($null,[object[]]@($node,$beforeWrap))
        if(!$beforeWrap.Breadcrumbs[0].HasLastOperation -or $beforeWrap.Breadcrumbs[0].LastOperation -ne 17){throw 'Ring boundary was decoded incorrectly'}
        [Runtime.InteropServices.Marshal]::WriteIntPtr($node,0,$name)
        [Runtime.InteropServices.Marshal]::WriteIntPtr($node,8,[IntPtr]::Zero)
        [Runtime.InteropServices.Marshal]::WriteInt32($node,16,5)
        [Runtime.InteropServices.Marshal]::WriteIntPtr($node,24,$node)
        $readAlloc=$deviceType.GetMethod('ReadAllocations',[Reflection.BindingFlags]'Static,Public,NonPublic')
        $null=$readAlloc.Invoke($null,[object[]]@($node,$e.ExistingAllocations,$e))
        if($e.ExistingAllocations.Count -ne 1 -or $e.ExistingAllocations[0].Name -cne 'queue' -or $e.ExistingAllocations[0].Type -ne 5 -or !$e.AllocationsTruncated){throw 'Allocation decoding or cycle bound differs'}
    }finally{
        [Runtime.InteropServices.Marshal]::FreeHGlobal($name)
        [Runtime.InteropServices.Marshal]::FreeHGlobal($completed)
        [Runtime.InteropServices.Marshal]::FreeHGlobal($history)
        [Runtime.InteropServices.Marshal]::FreeHGlobal($node)
    }

    $window=$deviceType.GetMethod('MessageWindow',[Reflection.BindingFlags]'Static,Public,NonPublic')
    $filtered=$evidenceType::new()
    $first=$window.Invoke($null,[object[]]@(8L,3L,2,$filtered))
    if($first -ne 1 -or $filtered.StoredMessages -ne 8 -or $filtered.RetrievableMessages -ne 3 -or !$filtered.MessagesTruncated){throw 'Filtered message window differs'}
    $first=$window.Invoke($null,[object[]]@(8L,0L,2,$filtered))
    if($first -ne 0 -or $filtered.MessagesTruncated){throw 'Empty filtered window differs'}
    $refused=$false
    try{$null=$window.Invoke($null,[object[]]@(2L,3L,2,$filtered))}catch{$refused=$true}
    if(!$refused){throw 'Inconsistent filtered count was admitted'}

    $closed=$deviceType::new()
    $closed.Dispose()
    $closed.Dispose()
    $refused=$false
    try{$null=$closed.Capture(1)}catch{$refused=$true}
    if(!$refused){throw 'Closed device admitted a capture'}
    $refused=$false
    try{$null=$closed.Capture(0)}catch{$refused=$true}
    if(!$refused){throw 'Invalid message limit was admitted'}
    "PASS compiled faculty $($build.SHA256), synthetic options, message bounds, breadcrumb history, allocation and cycle bounds, and closed-device checks"

    if($Device){
        $options.GpuValidation=[bool]$GpuValidation
        $owner=$deviceType::Open([IntPtr]::Zero,0xB000,$options)
        try{
            if($owner.DeviceAddress() -eq [IntPtr]::Zero){throw 'Device is null'}
            $capture=$owner.Capture(256)
            if($capture.RemovedReason -lt 0 -or $capture.InfoQueueStatus -cne 'Available' -or $capture.BreadcrumbStatus -cne 'Device not removed' -or $capture.PageFaultStatus -cne 'Device not removed'){throw "Device capture failed: $($capture.InfoQueueStatus), $($capture.BreadcrumbStatus), $($capture.PageFaultStatus)"}
            $different=$optionsType::new()
            $refused=$false
            try{$other=$deviceType::Open([IntPtr]::Zero,0xB000,$different);$other.Dispose()}catch{if($_.ToString() -notmatch 'D3D12 diagnostic settings cannot change after device creation'){throw};$refused=$true}
            if(!$refused){throw 'Changing process-wide settings was admitted'}
            "PASS default D3D12 device, InfoQueue and DRED configuration; messages $($capture.StoredMessages)"
        }finally{$owner.Dispose()}
    }
}finally{
    $resolved=[IO.Path]::GetFullPath($temporary)
    if([IO.Path]::GetDirectoryName($resolved) -ne $tempRoot.TrimEnd([IO.Path]::DirectorySeparatorChar) -or [IO.Path]::GetFileName($resolved) -notmatch '^psc-d3d12-[0-9a-f]{32}$'){throw 'Unexpected temporary directory'}
    [IO.Directory]::Delete($resolved,$true)
}
