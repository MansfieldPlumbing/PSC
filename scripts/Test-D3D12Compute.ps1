#requires -Version 7.7
param([IntPtr]$DeviceAddress=[IntPtr]::Zero,[string]$CopyFacultyTo='')
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
$scratch=Join-Path ([IO.Path]::GetTempPath()) ('psc-d3d12-test-'+[guid]::NewGuid().ToString('N'))
if(Test-Path -LiteralPath $scratch){throw 'Test directory already exists'}
[void][IO.Directory]::CreateDirectory($scratch)
function Invoke-ComputeTestMethod([object]$target,[string]$method,[object[]]$arguments){
    $type=if($target -is [type]){$target}else{$target.GetType()}
    $receiver=if($target -is [type]){$null}else{$target}
    $member=$type.GetMethod($method)
    if($null -eq $member){throw "Missing method $method"}
    return ,$member.Invoke($receiver,$arguments)
}
function Assert-ComputeTest([bool]$condition,[string]$message){if(!$condition){throw $message}}
try{
    $dll=Join-Path $scratch 'D3D12Compute.dll'
    $build=& (Join-Path $root 'PSC.ps1') -Mode BuildFaculty -Faculty D3D12Compute -RuntimeDirectory $scratch
    Assert-ComputeTest ((Get-FileHash -LiteralPath $dll -Algorithm SHA256).Hash -ceq $build.SHA256) 'Faculty identity differs'
    $assembly=[Reflection.Assembly]::Load([IO.File]::ReadAllBytes($dll))
    $operand=$assembly.GetType('PscDxbcOperand',$true)
    $builder=$assembly.GetType('PscDxbcCompute',$true)
    $hash=$assembly.GetType('PscDxbcHash',$true)
    $rootSignature=$assembly.GetType('PscDxbcRootSignature',$true)
    $r0=Invoke-ComputeTestMethod $operand 'Reg' @(0)
    $r1=Invoke-ComputeTestMethod $operand 'Reg' @(1)
    $thread=Invoke-ComputeTestMethod $operand 'Thread' @(0)
    $shift=Invoke-ComputeTestMethod $operand 'Bits' @([long]2)
    $two=Invoke-ComputeTestMethod $operand 'Float' @([single]2)
    $program=Invoke-ComputeTestMethod $builder 'Create' @(64,1,1,4,1,1)
    $null=Invoke-ComputeTestMethod $program 'Binary' @('shl',$r0,$thread,$shift)
    $null=Invoke-ComputeTestMethod $program 'Load' @($r1,0,$r0)
    $null=Invoke-ComputeTestMethod $program 'Binary' @('mul',$r1,$r1,$two)
    $null=Invoke-ComputeTestMethod $program 'Store' @(0,$r0,$r1)
    [byte[]]$shader=Invoke-ComputeTestMethod $program 'Build' @()
    $repeat=Invoke-ComputeTestMethod $builder 'Create' @(64,1,1,4,1,1)
    $null=Invoke-ComputeTestMethod $repeat 'Binary' @('shl',$r0,$thread,$shift)
    $null=Invoke-ComputeTestMethod $repeat 'Load' @($r1,0,$r0)
    $null=Invoke-ComputeTestMethod $repeat 'Binary' @('mul',$r1,$r1,$two)
    $null=Invoke-ComputeTestMethod $repeat 'Store' @(0,$r0,$r1)
    [byte[]]$again=Invoke-ComputeTestMethod $repeat 'Build' @()
    Assert-ComputeTest ([Collections.StructuralComparisons]::StructuralEqualityComparer.Equals($shader,$again)) 'DXBC output differs between builds'
    Assert-ComputeTest ([Text.Encoding]::ASCII.GetString($shader,0,4) -ceq 'DXBC') 'Invalid container magic'
    Assert-ComputeTest ([BitConverter]::ToUInt32($shader,24) -eq $shader.Length) 'Invalid container size'
    Assert-ComputeTest ([BitConverter]::ToUInt32($shader,28) -eq 3) 'Missing signature parts'
    Assert-ComputeTest ([Text.Encoding]::ASCII.GetString($shader,76,4) -ceq 'SHEX') 'Missing shader part'
    Assert-ComputeTest ([BitConverter]::ToUInt32($shader,84) -eq 0x00050050) 'Invalid compute model'
    [byte[]]$digest=Invoke-ComputeTestMethod $hash 'Digest' @(,$shader)
    for($i=0;$i -lt 16;$i++){Assert-ComputeTest ($shader[4+$i] -eq $digest[$i]) 'Invalid shader checksum'}
    $opcodes=[Collections.Generic.List[int]]::new()
    for($at=92;$at -lt $shader.Length;){
        [uint32]$word=[BitConverter]::ToUInt32($shader,$at)
        [int]$length=($word -shr 24) -band 127
        Assert-ComputeTest ($length -gt 0 -and $at+4*$length -le $shader.Length) 'Invalid instruction length'
        $opcodes.Add([int]($word -band 2047));$at+=4*$length
    }
    foreach($opcode in 155,161,157,41,165,56,166,62){Assert-ComputeTest ($opcodes.Contains($opcode)) "Missing opcode $opcode"}
    [byte[]]$roots=Invoke-ComputeTestMethod $rootSignature 'Create' @(1,1)
    Assert-ComputeTest ([Text.Encoding]::ASCII.GetString($roots,36,4) -ceq 'RTS0') 'Invalid root signature part'
    $failed=$false
    try{$null=Invoke-ComputeTestMethod $builder 'Create' @(1024,2,1,1,0,0)}catch{$failed=$true}
    Assert-ComputeTest $failed 'Invalid thread dimensions were accepted'
    $failed=$false
    try{$null=Invoke-ComputeTestMethod $program 'Build' @()}catch{$failed=$true}
    Assert-ComputeTest $failed 'Sealed program was accepted'
    $open=Invoke-ComputeTestMethod $builder 'Create' @(1,1,1,1,0,0)
    $null=Invoke-ComputeTestMethod $open 'IfNonzero' @($shift)
    $failed=$false
    try{$null=Invoke-ComputeTestMethod $open 'Build' @()}catch{$failed=$true}
    Assert-ComputeTest $failed 'Unclosed control flow was accepted'
    $invalid=Invoke-ComputeTestMethod $builder 'Create' @(1,1,1,1,0,0)
    $failed=$false
    try{$null=Invoke-ComputeTestMethod $invalid 'Unary' @('invalid',$r0,$shift)}catch{$failed=$true}
    Assert-ComputeTest $failed 'Unknown operation was accepted'
    $failed=$false
    try{$null=Invoke-ComputeTestMethod $invalid 'Load' @($r0,0,$shift)}catch{$failed=$true}
    Assert-ComputeTest $failed 'Undeclared resource was accepted'
    'PASS deterministic DXBC structure, checksum, resource declarations, bounds and control flow'
    if($CopyFacultyTo){
        # Explicit evidence output. Never overwrite an existing artifact.
        [IO.File]::Copy($dll,[IO.Path]::GetFullPath($CopyFacultyTo),$false)
    }
    if($DeviceAddress -ne [IntPtr]::Zero){
        # The caller retains the selected ID3D12Device for this call.
        $context=Invoke-ComputeTestMethod ($assembly.GetType('PscD3D12Compute',$true)) 'Open' @($DeviceAddress)
        try{
            $pipeline=Invoke-ComputeTestMethod $context 'CreatePipeline' @($shader,1,1)
            $values=[single[]](0..63 | ForEach-Object {[single]$_})
            $inputBytes=[byte[]]::new(256);[Buffer]::BlockCopy($values,0,$inputBytes,0,256)
            $null=Invoke-ComputeTestMethod $context 'Begin' @()
            $source=Invoke-ComputeTestMethod $context 'Upload' @(,$inputBytes)
            $destination=Invoke-ComputeTestMethod $context 'Allocate' @(256)
            $bufferType=$assembly.GetType('PscD3D12ComputeBuffer',$true)
            $srvs=[Array]::CreateInstance($bufferType,1);$srvs.SetValue($source,0)
            $uavs=[Array]::CreateInstance($bufferType,1);$uavs.SetValue($destination,0)
            $null=Invoke-ComputeTestMethod $context 'Dispatch' @($pipeline,$srvs,$uavs,1,1,1)
            $readback=Invoke-ComputeTestMethod $context 'Readback' @($destination)
            $null=Invoke-ComputeTestMethod $context 'Submit' @()
            Assert-ComputeTest (Invoke-ComputeTestMethod $context 'Wait' @(15000)) 'Fence timed out'
            [byte[]]$bytes=Invoke-ComputeTestMethod $context 'Read' @($readback)
            $actual=[single[]]::new(64);[Buffer]::BlockCopy($bytes,0,$actual,0,256)
            for($i=0;$i -lt 64;$i++){Assert-ComputeTest ($actual[$i] -eq 2*$i) "Device result differs at $i"}
            'PASS selected device upload, dispatch, fence and readback, 64 values'
        }finally{$null=Invoke-ComputeTestMethod $context 'Dispose' @()}
    }
}finally{
    $tempRoot=[IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd([IO.Path]::DirectorySeparatorChar)+[IO.Path]::DirectorySeparatorChar
    $resolved=[IO.Path]::GetFullPath($scratch)
    if(!$resolved.StartsWith($tempRoot,[StringComparison]::OrdinalIgnoreCase) -or [IO.Path]::GetFileName($resolved) -notlike 'psc-d3d12-test-*'){throw 'Unexpected test directory'}
    Remove-Item -LiteralPath $resolved -Recurse -Force
}
