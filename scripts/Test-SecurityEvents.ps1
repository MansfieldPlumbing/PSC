#requires -Version 7.4
[CmdletBinding()]
param([switch]$Live)
$ErrorActionPreference='Stop'
$source=Join-Path (Split-Path -Parent $PSScriptRoot) 'PSC.ps1'
$temporary=[IO.Directory]::CreateTempSubdirectory('psc-security-events-test-')
try{
    $build=& $source -Mode BuildFaculty -Faculty SecurityEvents -RuntimeDirectory $temporary.FullName
    $artifact=Join-Path $temporary.FullName 'SecurityEvents.dll'
    if(!(Test-Path -LiteralPath $artifact) -or (Get-FileHash -LiteralPath $artifact).Hash -cne $build.SHA256){throw 'Security events faculty identity differs'}
    $assembly=[Reflection.Assembly]::Load([IO.File]::ReadAllBytes($artifact))
    $eventType=$assembly.GetType('PscSecurityEvent',$true)
    $sourceType=$assembly.GetType('PscSecuritySource',$true)
    $subscriptionType=$assembly.GetType('PscSecurityEventSubscription',$true)
    function New-EventXml([string]$provider,[string]$channel,[int]$id,[string]$computer,[string]$activity,[hashtable]$fields){
        $escape=[Security.SecurityElement]
        $data=foreach($key in $fields.Keys){
            '<Data Name="'+$escape::Escape($key)+'">'+$escape::Escape([string]$fields[$key])+'</Data>'
        }
        $correlation=if($activity){'<Correlation ActivityID="'+$escape::Escape($activity)+'"/>'}else{''}
        return '<Event xmlns="http://schemas.microsoft.com/win/2004/08/events/event"><System><Provider Name="'+$escape::Escape($provider)+'"/><EventID>'+ $id +'</EventID><Version>0</Version><TimeCreated SystemTime="2026-12-30T12:00:00.0000000Z"/><EventRecordID>12</EventRecordID>'+ $correlation +'<Channel>'+$escape::Escape($channel)+'</Channel><Computer>'+$escape::Escape($computer)+'</Computer></System><EventData>'+($data -join '')+'</EventData></Event>'
    }
    $defender='Microsoft-Windows-Windows Defender'
    $defenderChannel='Microsoft-Windows-Windows Defender/Operational'
    $ci='Microsoft-Windows-CodeIntegrity'
    $ciChannel='Microsoft-Windows-CodeIntegrity/Operational'
    $detection='{71d20eab-070b-4b60-a534-32c736d21d10}'
    $activity='{f62c7cb3-b63c-4c09-9837-02da8d8e1c19}'
    $fields=@{'Detection ID'=$detection;'Threat ID'='9007199254740991';'Path'='private-path';'Process Name'='private-process';'Threat Name'='private-name';'Action ID'='6';'Action Name'='Allow';'Status Code'='0x00000000';'Status Description'='private-status';'Error Code'='0x00000005'}
    $detected=$eventType::FromXml((New-EventXml $defender $defenderChannel 1116 'host-a' '' $fields))
    $action=$eventType::FromXml((New-EventXml $defender $defenderChannel 1117 'HOST-A' '' $fields))
    $failed=$eventType::FromXml((New-EventXml $defender $defenderChannel 1118 'host-a' '' $fields))
    if($detected.Kind.ToString() -cne 'DefenderDetection' -or $action.Kind.ToString() -cne 'DefenderAction' -or $failed.Kind.ToString() -cne 'DefenderActionFailed' -or $action.ActionId -ne 6 -or $action.StatusCode -ne 0 -or $action.ErrorCode -ne 5 -or $action.ThreatId -ne 9007199254740991L){throw 'Defender action and status differ'}
    if($detected.Computer -or $detected.Path -or $detected.ProcessName -or $detected.ThreatName -or $action.ActionName -cne 'Allow' -or $action.StatusDescription -or !$detected.MachineToken -or !$eventType::Correlates($detected,$action) -or !$eventType::Correlates($detected,$failed)){throw 'Defender redaction or correlation differs'}
    $unknownAction=$eventType::FromXml((New-EventXml $defender $defenderChannel 1117 'host-a' '' @{'Action Name'='private-action'}))
    if($unknownAction.ActionName){throw 'Unrecognized action name was exposed'}
    $caseVariant=$eventType::FromXml((New-EventXml $defender $defenderChannel 1117 'host-a' '' @{'detection ID'=$detection;'action ID'='6';'status code'='0'}))
    if(!$eventType::Correlates($detected,$caseVariant) -or $caseVariant.ActionId -ne 6 -or $caseVariant.StatusCode -ne 0){throw 'Case variant fields differ'}
    $revealed=$eventType::FromXml((New-EventXml $defender $defenderChannel 1117 'host-a' '' $fields),$true)
    if(!$revealed.SensitiveIncluded -or $revealed.Path -cne 'private-path' -or $revealed.ActionName -cne 'Allow'){throw 'Explicit sensitive projection differs'}
    $otherHost=$eventType::FromXml((New-EventXml $defender $defenderChannel 1117 'host-b' '' $fields))
    $otherFields=@{'Detection ID'='{e03e6131-4e1b-454a-b19b-c02c2e94dbd0}';'Threat ID'='2147510000'}
    $otherDetection=$eventType::FromXml((New-EventXml $defender $defenderChannel 1117 'host-a' '' $otherFields))
    $noId=$eventType::FromXml((New-EventXml $defender $defenderChannel 1117 'host-a' '' @{}))
    if($eventType::Correlates($detected,$otherHost) -or $eventType::Correlates($detected,$otherDetection) -or $eventType::Correlates($detected,$noId)){throw 'Unrelated Defender events correlated'}
    $blockFields=@{'File Name'='private-file';'Process Name'='private-parent';'Status'='0xC0000428';'Requested Signing Level'='8';'Validated Signing Level'='1'}
    $signatureFields=@{'Signature'='0';'TotalSignatureCount'='1';'VerificationError'='12';'ValidatedSigningLevel'='1'}
    $audit=$eventType::FromXml((New-EventXml $ci $ciChannel 3076 'host-a' $activity $blockFields))
    $block=$eventType::FromXml((New-EventXml $ci $ciChannel 3077 'host-a' $activity $blockFields))
    $signature=$eventType::FromXml((New-EventXml $ci $ciChannel 3089 'host-a' $activity $signatureFields))
    $unrelated=$eventType::FromXml((New-EventXml $ci $ciChannel 3089 'host-a' '' $signatureFields))
    if($audit.Kind.ToString() -cne 'CodeIntegrityAudit' -or $block.Kind.ToString() -cne 'CodeIntegrityBlock' -or $block.StatusCode -ne 3221226536L -or $signature.VerificationError -ne 12 -or $signature.TotalSignatureCount -ne 1 -or $block.Path){throw 'Code Integrity evidence differs'}
    if(!$eventType::Correlates($block,$signature) -or !$eventType::Correlates($signature,$audit) -or $eventType::Correlates($block,$unrelated) -or $eventType::Correlates($audit,$block)){throw 'Activity correlation differs'}
    $malformed=$eventType::FromXml((New-EventXml $ci $ciChannel 3077 'host-a' $activity @{'Status'='invalid'}))
    if($malformed.StatusCode -ne -2){throw 'Invalid status was treated as a result'}
    $signed=$eventType::FromXml((New-EventXml $ci $ciChannel 3077 'host-a' $activity @{'Status'='-1073740760'}))
    if($signed.StatusCode -ne 3221226536L){throw 'Signed status bits differ'}
    $xml=New-EventXml $defender $defenderChannel 1116 'host-a' '' $fields
    foreach($invalid in @(
        $xml.Replace($defenderChannel,'Other/Operational'),
        $xml.Replace('<EventID>1116</EventID>','<EventID>3077</EventID>'),
        ('<!DOCTYPE Event [<!ENTITY x "x">]>'+$xml),
        ($xml+('x'*524289)),
        $xml.Replace('</EventData>','<Data Name="Detection ID">duplicate</Data></EventData>'),
        $xml.Replace('</EventData>','<Data Name="detection ID">duplicate</Data></EventData>'),
        $xml.Replace('</EventData>','<Data Name="Validated Signing Level">1</Data><Data Name="ValidatedSigningLevel">2</Data></EventData>'),
        $xml.Replace('</EventData>','<Data Name="Nested"><Child>value</Child></Data></EventData>'),
        $xml.Replace('</EventData>',(('<Nested>' * 20)+('</Nested>' * 20)+'</EventData>')),
        $xml.Replace('</System>','<Computer>other-host</Computer></System>'),
        $xml.Replace('<Computer>host-a</Computer>','<Computer xmlns="urn:other">host-a</Computer>')
    )){
        $refused=$false
        try{$null=$eventType::FromXml($invalid)}catch{$refused=$true}
        if(!$refused){throw 'Invalid event document was accepted'}
    }
    $closed=$subscriptionType::new();$closed.Close();$closed.Close()
    $refused=$false
    try{$null=$closed.Read()}catch{if($_.ToString() -notmatch 'subscription is closed'){throw};$refused=$true}
    if(!$refused){throw 'Closed subscription admitted a read'}
    "PASS compiled security events $($build.SHA256), action/status, redaction, correlation, malformed XML and closed lifetime"
    if($Live){
        if(!$IsWindows){throw 'Live event subscriptions require Windows'}
        foreach($sourceName in 'Defender','CodeIntegrity'){
            $sourceValue=[Enum]::Parse($sourceType,$sourceName)
            $subscription=$subscriptionType::Open($sourceValue,$true)
            try{
                $count=0
                while($count -lt 5){
                    $item=$subscription.Read()
                    if($null -eq $item){break}
                    if($item.Source -ne $sourceValue -or $item.Computer -or $item.Path -or $item.ProcessName){throw 'Live event source or redaction differs'}
                    $count++
                }
                if($count -gt 0 -and !$subscription.Wait(0)){throw 'A successful read must permit another drain attempt'}
                $null=$subscription.Wait(100)
                "PASS read-only $sourceName subscription, sampled $count redacted records"
            }finally{$subscription.Close()}
        }
    }
}finally{
    foreach($file in $temporary.GetFiles()){[IO.File]::Delete($file.FullName)}
    $temporary.Delete()
}
