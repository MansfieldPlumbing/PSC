#requires -Version 7.4
# The DefenderEvents faculty compiles, reads an event of its two kinds, and refuses anything else. It opens no subscription, changes no setting and causes no detection.
$ErrorActionPreference='Stop'
$source=Join-Path (Split-Path -Parent $PSScriptRoot) 'PSC.ps1'
$temporary=[IO.Directory]::CreateTempSubdirectory('psc-defender-events-test-')
try{
    $build=& $source -Mode BuildFaculty -Faculty DefenderEvents -RuntimeDirectory $temporary.FullName
    $artifact=Join-Path $temporary.FullName 'DefenderEvents.dll'
    if(!(Test-Path -LiteralPath $artifact) -or (Get-FileHash -LiteralPath $artifact).Hash -cne $build.SHA256){throw 'Defender events faculty identity differs'}
    $type=[Reflection.Assembly]::Load([IO.File]::ReadAllBytes($artifact)).GetType('PscDefenderEvent',$true)
    $xml={param([string]$provider,[int]$id)'<Event xmlns="http://schemas.microsoft.com/win/2004/08/events/event"><System><Provider Name="'+$provider+'"/><EventID>'+$id+'</EventID><TimeCreated SystemTime="2026-12-29T10:11:12Z"/><EventRecordID>7</EventRecordID><Channel>Microsoft-Windows-Windows Defender/Operational</Channel><Computer>host</Computer></System><EventData><Data Name="Threat ID">9007199254740991</Data><Data Name="Action Name">Allow</Data><Data Name="Severity ID">4</Data></EventData></Event>'}
    $defender='Microsoft-Windows-Windows Defender'
    foreach($id in 1116,1117){
        $event=$type::FromXml((& $xml $defender $id))
        if($event.Id -ne $id -or $event.RecordId -ne 7 -or $event.ThreatId -ne 9007199254740991 -or $event.ActionName -cne 'Allow' -or $event.SeverityId -ne 4 -or $event.TimeUtc.Kind -ne 'Utc' -or $event.TimeUtc.Hour -ne 10){throw "Event $id is read wrong"}
    }
    foreach($bad in (& $xml 'Another provider' 1116),(& $xml $defender 1000),'<Other/>',''){
        $refused=$false;try{$null=$type::FromXml($bad)}catch{$refused=$true}
        if(!$refused){throw 'An event that is not Defender''s was taken'}
    }
    'PASS Defender events: compiled, two kinds read, four refused'
}finally{[IO.Directory]::Delete($temporary.FullName,$true)}
