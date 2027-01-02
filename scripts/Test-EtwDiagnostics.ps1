#requires -Version 7.4
[CmdletBinding()]
param([switch]$Capture)
$ErrorActionPreference='Stop'
$source=Join-Path (Split-Path -Parent $PSScriptRoot) 'PSC.ps1'
$temporary=[IO.Directory]::CreateTempSubdirectory('psc-etw-test-')
try{
    $build=& $source -Mode BuildFaculty -Faculty EtwDiagnostics -RuntimeDirectory $temporary.FullName
    $artifact=Join-Path $temporary.FullName 'EtwDiagnostics.dll'
    if(!(Test-Path -LiteralPath $artifact) -or (Get-FileHash -LiteralPath $artifact).Hash -cne $build.SHA256){throw 'Faculty artifact identity differs'}
    $assembly=[Reflection.Assembly]::Load([IO.File]::ReadAllBytes($artifact))
    $native=$assembly.GetType('PscEtwNative',$true)
    $callback=$assembly.GetType('PscEtwCallback',$true)
    $captureType=$assembly.GetType('PscEtwCapture',$true)
    $sessionType=$assembly.GetType('PscEtwSession',$true)
    $evidence=$captureType::new()
    $evidence.Provider=[Guid]::NewGuid()
    $activity=[Guid]::NewGuid()
    $related=[Guid]::NewGuid()
    $record=$native::Zeroed(112)
    $payload=$native::Zeroed(32)
    $extended=$native::Zeroed(16)
    $parent=$native::Zeroed(16)
    try{
        $native::PutGuid($record,24,$evidence.Provider)
        $native::PutGuid($record,64,$activity)
        $native::PutGuid($parent,0,$related)
        [Runtime.InteropServices.Marshal]::WriteInt16($record,40,1)
        [Runtime.InteropServices.Marshal]::WriteInt16($record,84,1)
        [Runtime.InteropServices.Marshal]::WriteInt16($record,86,32)
        [Runtime.InteropServices.Marshal]::WriteInt64($record,16,123)
        [Runtime.InteropServices.Marshal]::WriteInt32($record,12,42)
        [Runtime.InteropServices.Marshal]::WriteInt32($record,8,43)
        [Runtime.InteropServices.Marshal]::WriteIntPtr($record,88,$extended)
        [Runtime.InteropServices.Marshal]::WriteIntPtr($record,96,$payload)
        [Runtime.InteropServices.Marshal]::WriteInt16($extended,2,1)
        [Runtime.InteropServices.Marshal]::WriteInt16($extended,6,16)
        [Runtime.InteropServices.Marshal]::WriteIntPtr($extended,8,$parent)
        [Runtime.InteropServices.Marshal]::WriteInt64($payload,0,7)
        [Runtime.InteropServices.Marshal]::WriteInt64($payload,8,99)
        [Runtime.InteropServices.Marshal]::WriteInt64($payload,16,-12)
        [Runtime.InteropServices.Marshal]::WriteInt32($payload,24,3)
        $callback::Accept($record,$evidence)
        if($evidence.Records.Count -ne 1){throw 'Synthetic event was not accepted'}
        $item=$evidence.Records[0]
        if($item.Activity -ne $activity -or $item.RelatedActivity -ne $related -or $item.Sequence -ne 7 -or $item.SentTimestamp -ne 99 -or $item.TraceTimestamp -ne 123 -or $item.Value -ne -12 -or $item.Kind -ne 3 -or $item.ProcessId -ne 42 -or $item.ThreadId -ne 43){throw 'Synthetic event decoding differs'}
        [Runtime.InteropServices.Marshal]::WriteInt16($record,86,31)
        $callback::Accept($record,$evidence)
        if($evidence.Rejected -ne 1 -or $evidence.Records.Count -ne 1){throw 'Malformed event was not rejected'}
        [Runtime.InteropServices.Marshal]::WriteInt16($record,86,32)
        $native::PutGuid($record,24,[Guid]::NewGuid())
        $callback::Accept($record,$evidence)
        if($evidence.Records.Count -ne 1){throw 'Foreign provider event was accepted'}
    }finally{
        [Runtime.InteropServices.Marshal]::FreeHGlobal($parent)
        [Runtime.InteropServices.Marshal]::FreeHGlobal($extended)
        [Runtime.InteropServices.Marshal]::FreeHGlobal($payload)
        [Runtime.InteropServices.Marshal]::FreeHGlobal($record)
    }
    $closed=$sessionType::new()
    $closed.Dispose()
    $closed.Dispose()
    $refused=$false
    try{$closed.Emit(1,0,[Guid]::Empty,[Guid]::Empty)}catch{if($_.ToString() -notmatch 'ETW session is not active'){throw};$refused=$true}
    if(!$refused){throw 'Disposed session admitted an event'}
    "PASS compiled faculty $($build.SHA256), synthetic ETW layout, correlation, rejection and disposal"

    if($Capture){
        $session=$sessionType::Open()
        try{
            $session.Emit(1,123,$activity,[Guid]::Empty)
            $session.Emit(2,-456,$related,$activity)
            $result=$session.Finish()
            if($result.Frequency -le 0 -or $result.EventsLost -ne 0 -or $result.BuffersLost -ne 0 -or $result.Rejected -ne 0 -or $result.Records.Count -ne 2){throw "ETW capture differs, records $($result.Records.Count), lost $($result.EventsLost), rejected $($result.Rejected)"}
            $first=$result.Records[0]
            $second=$result.Records[1]
            if($first.Activity -ne $activity -or $first.RelatedActivity -ne [Guid]::Empty -or $first.Sequence -ne 0 -or $first.Kind -ne 1 -or $first.Value -ne 123 -or $second.Activity -ne $related -or $second.RelatedActivity -ne $activity -or $second.Sequence -ne 1 -or $second.Kind -ne 2 -or $second.Value -ne -456 -or $first.TraceTimestamp -le 0 -or $second.TraceTimestamp -lt $first.TraceTimestamp){throw 'Captured ETW correlation or timestamps differ'}
            "PASS private in-process ETW capture, 2 records, QPC frequency $($result.Frequency)"
        }finally{$session.Dispose()}
    }
}finally{
    foreach($file in $temporary.GetFiles()){[IO.File]::Delete($file.FullName)}
    $temporary.Delete()
}
