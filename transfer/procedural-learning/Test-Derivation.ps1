#requires -Version 7.7
param([Parameter(Mandatory)][string] $RuntimeDirectory)

$ErrorActionPreference = 'Stop'
$image = (Resolve-Path -LiteralPath (Join-Path $RuntimeDirectory DiscoveryMechanisms.dll)).Path
$assembly = [Reflection.Assembly]::LoadFrom($image)
if (![object]::ReferenceEquals($assembly,[InquiryOrigin].Assembly) -or $assembly.Location -ne $image) {
    throw 'DiscoveryMechanisms was loaded from a different runtime'
}

$recording = [InquiryOrigin]::new()
$recording.Source = [object]::new()
$transcript = [InquiryOrigin]::new()
$transcript.Source = [object]::new()
$observer = [InquiryOrigin]::new()
$observer.Source = [object]::new()
$first = [InquiryOrigin]::new()
$first.Source = [object]::new()
$first.Requires = @($recording,$observer)
$second = [InquiryOrigin]::new()
$second.Source = [object]::new()
$second.Requires = @($transcript,$observer)
$result = [InquiryOrigin]::new()
$result.Source = [object]::new()
$result.Derivations = @($first,$second)

$downstream = [InquiryOrigin]::new()
$downstream.Source = [object]::new()
$downstream.Requires = @($result)
$independent = [InquiryOrigin]::new()
$independent.Source = [object]::new()
$unestablished = [InquiryOrigin]::new()
$unestablished.Source = [object]::new()
$unestablished.Derivations = @()
$cycle = [InquiryOrigin]::new()
$cycle.Source = [object]::new()
$cycle.Derivations = @($cycle)
$live = @($downstream,$result,$second,$first,$observer,$transcript,$recording,$independent,$unestablished,$cycle)

$scope = [object]::new()
$expected = [InquiryAxis]::new()
$candidate = [InquiryAxis]::new()
$cases = foreach ($origin in $result,$independent,$downstream) {
    $case = [InquiryCase]::new()
    $case.Context = $scope
    $case.Referent = $origin.Source
    $case.Block = [InquiryBlock]::new()
    $case.Block.Owner = $origin.Source
    $case.Block.Roots = @($origin)
    $case.Readings = foreach ($axis in $expected,$candidate) {
        $reading = [InquiryReading]::new()
        $reading.Axis = $axis
        $reading.Observation = $case.Referent
        $reading.Value = 3
        $reading
    }
    $case
}
$samples = $cases[0..1]
$target = $cases[2]
$judgment = [InquiryJudgment]::Compare($scope,$expected,$candidate,$samples,$live,$null)
if ($judgment.Reliance -ne 'ObservedScope') { throw 'Expected agreement supported by two owners' }

$support = [InquiryOrigin]::Supported($live)
if (!$support.Contains($downstream) -or $support.Contains($cycle) -or $support.Contains($unestablished)) {
    throw 'A transitive, independent, empty or cyclic derivation was evaluated incorrectly'
}
$transcript.Suspended = $true
$support = [InquiryOrigin]::Supported($live)
if (!$support.Contains($result) -or !$support.Contains($downstream) -or $support.Contains($second)) {
    throw 'A surviving derivation failed to support its result'
}
if (![object]::ReferenceEquals([InquiryJudgment]::Read($judgment,$target,$samples,$live),$target.Readings[1])) {
    throw 'A surviving derivation did not sustain the live judgment'
}
$observer.Suspended = $true
$support = [InquiryOrigin]::Supported($live)
if ($support.Contains($result) -or $support.Contains($downstream) -or !$support.Contains($independent)) {
    throw 'Withdrawal of a common supplier was ignored or affected an independent source'
}
try {
    $null = [InquiryJudgment]::Read($judgment,$target,$samples,$live)
    throw 'An unsupported judgment authorized a projection'
} catch {
    if ($_.Exception.GetBaseException() -isnot [InvalidOperationException]) { throw }
}
$observer.Suspended = $false
$support = [InquiryOrigin]::Supported($live)
if (!$support.Contains($downstream) -or $support.Contains($second)) {
    throw 'Readmission failed to restore the justified path'
}
if ([InquiryJudgment]::Read($judgment,$target,$samples,$live).Value -ne 3) {
    throw 'Readmission did not re-establish the judgment'
}
$result.Requires = @($transcript)
if ([InquiryOrigin]::Supported($live).Contains($result)) {
    throw 'A successful derivation overrode a required supplier'
}
$result.Requires = @()
$withoutFirst = @($downstream,$result,$second,$observer,$transcript,$recording,$independent,$unestablished,$cycle)
if ([InquiryOrigin]::Supported($withoutFirst).Contains($result)) {
    throw 'A derivation absent from the live set justified a result'
}

# Matching representations cannot replace a missing supplier's identity.
$equivalent = [InquiryOrigin]::new()
$equivalent.Source = $observer.Source
$withoutObserver = @($downstream,$result,$second,$first,$equivalent,$transcript,$recording)
if ([InquiryOrigin]::Supported($withoutObserver).Contains($result)) {
    throw 'An equivalent representation stood in for the original supplier'
}

# A cycle may propagate real support, but it cannot keep that support alive.
$cycle.Derivations = @($downstream)
$result.Derivations = @($cycle,$first,$second)
if (![InquiryOrigin]::Supported($live).Contains($cycle) -or
    [InquiryOrigin]::Supported($withoutFirst).Contains($cycle)) {
    throw 'A cycle failed to propagate external support or supplied its own justification'
}
'PASS alternative derivations, transitive support, withdrawal and readmission, independent origins, missing or substituted suppliers, and cycles'
