#requires -Version 7.4
[CmdletBinding()]
param([switch]$Device)
$ErrorActionPreference='Stop'
$source=Join-Path (Split-Path -Parent $PSScriptRoot) 'PSC.ps1'
$tempRoot=[IO.Path]::GetFullPath([IO.Path]::GetTempPath())
$temporary=Join-Path $tempRoot ('psc-d3d12-timing-'+[Guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($temporary)
try{
    $build=& $source -Mode BuildFaculty -Faculty D3D12Diagnostics -RuntimeDirectory $temporary
    $artifact=Join-Path $temporary 'D3D12Diagnostics.dll'
    if(!(Test-Path -LiteralPath $artifact) -or (Get-FileHash -LiteralPath $artifact).Hash -cne $build.SHA256){throw 'Faculty artifact identity differs'}
    $assembly=[Reflection.Assembly]::Load([IO.File]::ReadAllBytes($artifact))
    $deviceType=$assembly.GetType('PscD3D12Device',$true)
    $timingType=$assembly.GetType('PscD3D12Timing',$true)
    if($timingType::NodeMask(1,0) -ne 0 -or $timingType::NodeMask(3,0) -ne 1 -or $timingType::NodeMask(3,2) -ne 4 -or $timingType::NodeMask(32,31) -ne [int]::MinValue){throw 'Node mask differs'}
    $refused=$false
    try{$null=$timingType::NodeMask(2,2)}catch{$refused=$true}
    if(!$refused){throw 'Invalid node was admitted'}
    if($timingType::MayRelease(2,0L,$false) -or !$timingType::MayRelease(2,1L,$false) -or
       $timingType::MayRelease(4,1L,$false) -or !$timingType::MayRelease(4,0L,$true) -or
       !$timingType::MayRelease(2,0L,$true)){throw 'Fence ownership state differs'}
    $closed=$timingType::new()
    $closed.Dispose()
    $closed.Dispose()
    $refused=$false
    try{$null=$closed.CommandListAddress()}catch{$refused=$true}
    if(!$refused){throw 'Closed session admitted a command list'}
    $refused=$false
    try{$null=$closed.TryRead()}catch{$refused=$true}
    if(!$refused){throw 'Closed session admitted a read'}
    $refused=$false
    try{$null=$timingType::ReadBudget($null,0,2)}catch{$refused=$true}
    if(!$refused){throw 'Invalid budget request was admitted'}
    'PASS compiled timing faculty and host state checks'
    if($Device){
        $optionsType=$assembly.GetType('PscD3D12DiagnosticOptions',$true)
        $owner=$deviceType::Open([IntPtr]::Zero,0xB000,$optionsType::new())
        $session=$null
        try{
            $refused=$false
            try{$null=$timingType::ReadBudget($owner,0,2)}catch{if($_.ToString() -notmatch 'Invalid budget request'){throw};$refused=$true}
            if(!$refused){throw 'Invalid budget segment was admitted'}
            $local=$timingType::ReadBudget($owner,0,0)
            $nonlocal=$timingType::ReadBudget($owner,0,1)
            if($local.Node -ne 0 -or $local.Segment -ne 0 -or $nonlocal.Node -ne 0 -or $nonlocal.Segment -ne 1){throw 'Budget segment identity differs'}
            $before=[Diagnostics.Stopwatch]::GetTimestamp()
            $session=$timingType::Open($owner)
            $after=[Diagnostics.Stopwatch]::GetTimestamp()
            $owner.Dispose()
            if($session.CommandListAddress() -eq [IntPtr]::Zero){throw 'Command list is null'}
            $session.Submit()
            $refused=$false
            try{$session.Submit()}catch{$refused=$true}
            if(!$refused){throw 'A second submission was admitted'}
            $deadline=[Diagnostics.Stopwatch]::StartNew()
            $result=$null
            while($null -eq $result -and $deadline.ElapsedMilliseconds -lt 30000){
                $result=$session.TryRead()
                if($null -eq $result){[Threading.Thread]::Sleep(1)}
            }
            if($null -eq $result){throw 'Timestamp fence did not complete within 30 seconds'}
            if($result.Frequency -eq 0 -or $result.End -lt $result.Start -or $result.Seconds -lt 0){throw 'Invalid timestamp result'}
            if($result.CalibrationCpu -lt $before -or $result.CalibrationCpu -gt $after){throw 'CPU calibration is outside the QPC interval'}
            "PASS default-device empty-list timestamp query and readback, frequency $($result.Frequency), CPU QPC frequency $([Diagnostics.Stopwatch]::Frequency)"
            "PASS adapter budgets, local $($local.Budget) bytes, nonlocal $($nonlocal.Budget) bytes"
        }finally{
            if($null -ne $session){$session.Dispose()}
            $owner.Dispose()
        }
    }
}finally{
    $resolved=[IO.Path]::GetFullPath($temporary)
    if([IO.Path]::GetDirectoryName($resolved) -ne $tempRoot.TrimEnd([IO.Path]::DirectorySeparatorChar) -or [IO.Path]::GetFileName($resolved) -notmatch '^psc-d3d12-timing-[0-9a-f]{32}$'){throw 'Unexpected temporary directory'}
    [IO.Directory]::Delete($resolved,$true)
}
