#requires -Version 7.7
param(
    [Parameter(Mandatory)][string] $RuntimeDirectory,
    [string] $Compiler
)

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

$incidence = [InquiryOrigin]::Dependents($live)
$admitted = [InquiryOrigin]::Establish($incidence)
if (!$admitted.SetEquals([InquiryOrigin]::Supported($live))) { throw 'Initial support differs from the complete path' }
$before = [InquiryJudgment]::Compare($scope,$expected,$candidate,$samples,$live,$null)
$independentSample = [InquiryCase]::new()
$independentSample.Referent = [object]::new()
$independentSample.Context = $scope
$independentSample.Block = [InquiryBlock]::new()
$independentSample.Block.Owner = $independentSample.Referent
$independentSample.Block.Roots = @($independent)
$independentSample.Readings = foreach ($axis in $expected,$candidate) {
    $reading = [InquiryReading]::new()
    $reading.Axis = $axis
    $reading.Observation = $independentSample.Referent
    $reading.Value = 3
    $reading
}
$unrelated = [InquiryJudgment]::Compare($scope,$expected,$candidate,@($samples[1],$independentSample),$live,$null)
if ($unrelated.Reliance -ne 'ObservedScope') { throw 'The independent inquiry was not established' }

# The cyclic alternative was sustained by the first derivation. Removing
# that source cannot let the cycle and its earlier result justify each other.
$recording.Suspended = $true
$changed = [InquiryOrigin]::Reconsider($incidence,$admitted,@($recording))
$cycleDependents = [InquiryOrigin[]]@($recording,$first,$result,$downstream,$cycle)
if (!$changed.SetEquals($cycleDependents) -or !$admitted.Contains($independent) -or
    !$admitted.SetEquals([InquiryOrigin]::Supported($live))) {
    throw 'Incremental withdrawal retained the cycle or affected unrelated support'
}
$blocked = [InquiryJudgment]::ReconsiderSupport($before,$admitted,$changed)
if ($blocked.Reliance -ne 'Insufficient' -or $blocked.Evidence.Length -ne 1 -or
    ![object]::ReferenceEquals($blocked.Evidence[0],$samples[1]) -or
    ![object]::ReferenceEquals($blocked.Trigger,$before) -or
    ![object]::ReferenceEquals([InquiryJudgment]::ReconsiderSupport($unrelated,$admitted,$changed),$unrelated)) {
    throw 'The independent observation or judgment history was lost'
}

$recording.Suspended = $false
$changed = [InquiryOrigin]::Reconsider($incidence,$admitted,@($recording,$recording))
if (!$changed.SetEquals($cycleDependents) -or !$admitted.SetEquals([InquiryOrigin]::Supported($live))) {
    throw 'Readmission did not recover the same support'
}
$restored = [InquiryJudgment]::ReconsiderSupport($blocked,$admitted,$changed)
if ($restored.Reliance -ne 'ObservedScope' -or $restored.Version -ne 3 -or
    ![object]::ReferenceEquals($restored.Evidence[0],$samples[0])) {
    throw 'The inquiry did not recover its original observation'
}
try {
    $null = [InquiryJudgment]::Reconsider($before,$samples,$admitted)
    throw 'A superseded conclusion became current again'
} catch {
    if ($_.Exception.GetBaseException() -isnot [ArgumentException]) { throw }
}

# Replacing one path with its independent alternative does not change the
# conclusion or propagate a withdrawal to the relationships depending on it.
$transcript.Suspended = $false
$recording.Suspended = $true
$changed = [InquiryOrigin]::Reconsider($incidence,$admitted,@($recording,$transcript))
if (!$changed.SetEquals([InquiryOrigin[]]@($recording,$first,$transcript,$second)) -or
    !$admitted.SetEquals([InquiryOrigin]::Supported($live)) -or
    ![object]::ReferenceEquals([InquiryJudgment]::ReconsiderSupport($restored,$admitted,$changed),$restored) -or
    ![object]::ReferenceEquals([InquiryJudgment]::Read($restored,$target,$samples,$live),$target.Readings[1])) {
    throw 'Switching the supporting path invalidated a still-justified result'
}

$target.Readings[1].Value = 4
$challenged = [InquiryJudgment]::Reconsider($restored,($samples + $target),$admitted)
if ($challenged.Reliance -ne 'Demoted' -or $challenged.Losses -ne 1 -or
    ![object]::ReferenceEquals($challenged.Evidence[2],$target)) {
    throw 'A new contradictory observation did not supersede the conclusion'
}
'PASS retained incidence, incremental withdrawal and readmission, unchanged observations, judgment history, and live contradiction'

if ($Compiler) {
    $dir = [IO.Directory]::CreateTempSubdirectory('psc-inquiry-source-')
    $path = Join-Path $dir.FullName 'Calls.ps1'
    $providerImage = Join-Path $dir.FullName 'Observation.dll'
    $api = & $Compiler -Mode Api
    $runtime = $null
    $space = $null
    $handleType = $null
    try {
        [IO.File]::WriteAllText($path,@'
function FirstLeaf { 1 }
function SecondLeaf { 2 }
function CallFirst { FirstLeaf }
function CallSecond { SecondLeaf }
function CallBoth { FirstLeaf; SecondLeaf }

class ObservationFixture {
    [int] $Calls
    [int] Measure([int] $Offset) {
        $this.Calls++
        return 7 + $Offset
    }
    static [object] Invoke([object] $Receiver, [object[]] $Arguments) {
        [ObservationFixture] $target = $Receiver
        return $target.Measure([int]$Arguments[0])
    }
}
'@)
        $project = $api.EnterProject($path)
        $runtime = $api.OpenRuntime((Resolve-Path -LiteralPath $RuntimeDirectory).Path)
        $units = @($api.SelectUnit('CallFirst'),$api.SelectUnit('CallSecond'),$api.SelectUnit('CallBoth'))
        $contract = $runtime.Compose($project,'Calls',$units)
        $declared = [InquiryAxis]::new()
        $declared.SemanticMember = $contract
        $measured = [InquiryAxis]::new()
        $measured.SemanticMember = $project
        $roots = [Collections.Generic.List[InquiryOrigin]]::new()
        $observations = for ($i = 0; $i -lt $contract.Members.Length; $i++) {
            $member = $contract.Members[$i]
            $unit = $project.SourceOf($member)
            if (!$member.Operation -or ![object]::ReferenceEquals($unit,$units[$i])) {
                throw 'The observation lost its retained STS declaration'
            }
            $calls = $unit.Callees()
            foreach ($call in $calls) {
                $api.Visit($unit)
                if ($null -eq $api.Follow($call,$false)) { throw 'Expected a bound call witness' }
            }
            $origin = [InquiryOrigin]::new()
            $origin.Source = $unit
            $roots.Add($origin)
            $observation = [InquiryCase]::new()
            $observation.Referent = $unit
            $observation.Context = $project
            $observation.Block = [InquiryBlock]::new()
            $observation.Block.Owner = $unit
            $observation.Block.Roots = @($origin)
            $claim = [InquiryReading]::new()
            $claim.Axis = $declared
            $claim.Observation = $member
            $claim.Value = 1
            $witness = [InquiryReading]::new()
            $witness.Axis = $measured
            $witness.Observation = $unit
            $witness.Coordinate = $calls
            $witness.Value = $calls.Length
            $observation.Readings = @($claim,$witness)
            $observation
        }
        $counterexample = $roots[2]
        $counterexample.Suspended = $true
        $topology = [InquiryOrigin]::Dependents($roots.ToArray())
        $support = [InquiryOrigin]::Establish($topology)
        $oneCall = [InquiryJudgment]::Compare($project,$declared,$measured,$observations,$roots.ToArray(),$null)
        if ($oneCall.Reliance -ne 'ObservedScope') { throw 'Two observed declarations did not corroborate the claim' }
        $counterexample.Suspended = $false
        $delta = [InquiryOrigin]::Reconsider($topology,$support,@($counterexample))
        $refuted = [InquiryJudgment]::ReconsiderSupport($oneCall,$support,$delta)
        if ($refuted.Reliance -ne 'Demoted' -or
            ![object]::ReferenceEquals($refuted.Evidence[0],$oneCall.Evidence[0]) -or
            ![object]::ReferenceEquals($refuted.Evidence[2].Referent,$units[2])) {
            throw 'The retained inquiry lost independent evidence or ignored the competing declaration'
        }
        $counterexample.Suspended = $true
        $delta = [InquiryOrigin]::Reconsider($topology,$support,@($counterexample))
        $reopened = [InquiryJudgment]::ReconsiderSupport($refuted,$support,$delta)
        if ($reopened.Reliance -ne 'ObservedScope' -or $reopened.Version -ne 3) {
            throw 'Withdrawing the competing evidence did not restore the applicable conclusion'
        }
        'PASS retained PSC call witnesses, STS declaration identity, incremental contradiction, and retained independent observations'

        $providerUnit = $api.SelectUnit('ObservationFixture')
        $providerContract = $runtime.Contracts($project,@($providerUnit))[0]
        $member = $providerContract.Members.Where({$_.Name -ceq 'Measure'})[0]
        $contractType = $providerContract.GetType()
        $sts = $contractType.Assembly
        $bindingType = $sts.GetType('ScriptTypeBinding',$true)
        $callType = $sts.GetType('ScriptTypeCall',$true)
        $realizationType = $sts.GetType('ScriptTypeRealization',$true)
        $roleType = $sts.GetType('ScriptTypeRole',$true)
        $reflection = $sts.GetType('ScriptTypeReflection',$true)
        $handleType = $roleType.GetMethod('Create').GetParameters()[0].ParameterType
        $binding = $bindingType::Create($providerContract,$member,$member.ParameterReferences)
        $null = & ([Environment]::ProcessPath) -NoProfile -File $Compiler -Mode Compile -SourcePath $path -ClassName ObservationFixture -DeclarationsOnly -Deterministic -OutputPath $providerImage
        if ($LASTEXITCODE) { throw 'Observation provider did not compile' }
        $provider = [Reflection.Assembly]::Load([IO.File]::ReadAllBytes($providerImage)).GetType('ObservationFixture',$true)
        $reader = $provider.GetMethod('Invoke').CreateDelegate([Func[object,object[],object]])
        $call = $callType::Create($member,[type[]]@([int]),$reader)
        $loadContext = [Runtime.Loader.AssemblyLoadContext]::GetLoadContext($sts)
        $dispatchImage = $loadContext.LoadFromAssemblyPath((Join-Path (Resolve-Path -LiteralPath $RuntimeDirectory).Path 'ObjectDispatch.dll'))
        $dispatch = $dispatchImage.GetType('ScriptTypeObjectDispatch',$true)
        $caseType = $dispatch.GetMethod('Observe').GetParameters()[0].ParameterType
        $originType = $caseType.Assembly.GetType('InquiryOrigin',$true)
        $blockType = $caseType.Assembly.GetType('InquiryBlock',$true)
        $axisType = $caseType.Assembly.GetType('InquiryAxis',$true)
        $readingType = $caseType.Assembly.GetType('InquiryReading',$true)
        $judgmentType = $caseType.Assembly.GetType('InquiryJudgment',$true)

        $space = $handleType::Create(8)
        $contractHandle = $handleType::Register($space,0,$providerContract,$contractType,$null)
        $receiver = [Activator]::CreateInstance($provider)
        $replacement = [Activator]::CreateInstance($provider)
        $published = foreach ($instance in $receiver,$replacement) {
            $realization = $realizationType::new()
            $realization.ContractHandle = $contractHandle
            $realization.ReceiverHandle = $handleType::Register($space,0,$instance,$provider,$null)
            $realization.Calls = @($call)
            $handleType::Register($space,0,$realization,$realizationType,$null)
        }
        $handleType::Rebind($space,0,'Measurement',0,$published[0])
        $role = $roleType::Create($space,0,'Measurement')
        $origin = $originType::new()
        $origin.Source = $providerUnit
        $case = $caseType::new()
        $case.Context = $project
        $case.Referent = $receiver
        $case.Block = $blockType::new()
        $case.Block.Owner = $receiver
        $case.Block.Roots = @($origin)
        $incidence = $originType::Dependents(@($origin))
        $supported = $originType::Establish($incidence)
        $alternatives = @($axisType::new(),$axisType::new())
        $probes = foreach ($answers in @(9,9),@(9),@([double]::NaN,9),@(8,9),@(8,10)) {
            $probe = $caseType::new()
            $probe.Context = $project
            $probe.Referent = $receiver
            $probe.Block = $case.Block
            $probe.Readings = for ($i = 0; $i -lt $answers.Length; $i++) {
                $prediction = $readingType::new()
                $prediction.Axis = $alternatives[$i]
                $prediction.Observation = $providerUnit
                $prediction.Value = $answers[$i]
                $prediction
            }
            $probe
        }
        $selected = $caseType::Distinguish($project,$alternatives,$probes,$supported)
        if (![object]::ReferenceEquals($selected,$probes[3]) -or $receiver.Calls -ne 0 -or
            $null -ne $caseType::Distinguish($project,$alternatives,$probes[0..2],$supported)) {
            throw 'Selecting a distinguishing observation lost order, used incomplete predictions, or executed the provider'
        }
        $incomplete = $probes[1].Readings
        $probes[1].Readings += $incomplete[0]
        if ($null -ne $caseType::Measurement($probes[1],$alternatives[0])) {
            throw 'A duplicate ordinary measurement became admissible'
        }
        try {
            $null = $caseType::Distinguish($project,$alternatives,@($probes[1]),$supported)
            throw 'Duplicate predictions nominated an observation'
        } catch {
            if (!$_.Exception.GetBaseException().Message.Contains('Duplicate prediction')) { throw }
        }
        $probes[1].Readings = $incomplete
        $value = $dispatch::Observe($selected,$project,$supported,$role,$binding,@(2))
        if ($value -ne $selected.Readings[1].Value -or $value -eq $selected.Readings[0].Value -or $receiver.Calls -ne 1) {
            throw 'The compiled observation did not distinguish the retained predictions'
        }
        $observedAxis = $axisType::new()
        $observedAxis.SemanticMember = $member
        $actual = $readingType::new()
        $actual.Axis = $observedAxis
        $actual.Observation = $value
        $actual.Coordinate = $binding
        $actual.Value = $value
        $selected.Readings += $actual
        $refuted = $judgmentType::Compare($project,$observedAxis,$alternatives[0],@($selected),@($origin),$null)
        $consistent = $judgmentType::Compare($project,$observedAxis,$alternatives[1],@($selected),@($origin),$null)
        if ($refuted.Reliance -ne 'Demoted' -or $consistent.Reliance -ne 'Insufficient' -or
            $consistent.Wins -ne 1 -or ![object]::ReferenceEquals($consistent.Evidence[0],$selected)) {
            throw 'The observation failed to refute a prediction or promoted one sample to corroboration'
        }

        try {
            $null = $dispatch::Observe($case,[object]::new(),$supported,$role,$binding,@(2))
            throw 'A foreign scope acquired an observation'
        } catch {
            if (!$_.Exception.GetBaseException().Message.Contains('no live referent in scope')) { throw }
        }
        try {
            $null = $dispatch::Observe($case,$project,$supported,$role,$binding,@('2'))
            throw 'A different argument representation was coerced'
        } catch {
            if (!$_.Exception.GetBaseException().Message.Contains('exact admitted argument representations')) { throw }
        }
        $memberType = $member.GetType()
        $sameName = $memberType::new()
        $sameName.Name = $member.Name
        $sameName.Operation = $true
        $sameName.ParameterReferences = $member.ParameterReferences
        $sameName.ParameterTypeIdentities = $member.ParameterTypeIdentities
        $unbound = $bindingType::Create($providerContract,$sameName,$sameName.ParameterReferences)
        try {
            $null = $dispatch::Observe($case,$project,$supported,$role,$unbound,@(2))
            throw 'An operation with a matching name displaced the retained member'
        } catch {
            if (!$_.Exception.GetBaseException().Message.Contains('not uniquely declared by the bound contract')) { throw }
        }
        $origin.Suspended = $true
        $delta = $originType::Reconsider($incidence,$supported,@($origin))
        $unavailable = $judgmentType::ReconsiderSupport($refuted,$supported,$delta)
        if ($unavailable.Reliance -ne 'Insufficient' -or $unavailable.Evidence.Length -ne 0) {
            throw 'The unavailable observation continued to refute a prediction'
        }
        if ($null -ne $caseType::Distinguish($project,$alternatives,$probes,$supported)) {
            throw 'Withdrawn support left a distinguishing observation applicable'
        }
        try {
            $null = $dispatch::Observe($case,$project,$supported,$role,$binding,@(2))
            throw 'Withdrawn evidence dispatched an observation'
        } catch {
            if (!$_.Exception.GetBaseException().Message.Contains('no live referent in scope')) { throw }
        }
        if ($receiver.Calls -ne 1) { throw 'A refused operation changed the receiver' }

        $origin.Suspended = $false
        $delta = $originType::Reconsider($incidence,$supported,@($origin))
        $again = $judgmentType::ReconsiderSupport($unavailable,$supported,$delta)
        if ($again.Reliance -ne 'Demoted' -or ![object]::ReferenceEquals($again.Evidence[0],$selected) -or $receiver.Calls -ne 1) {
            throw 'Readmitting evidence did not recover the retained judgment without executing again'
        }
        $reselected = $caseType::Distinguish($project,$alternatives,$probes,$supported)
        if (![object]::ReferenceEquals($reselected,$selected) -or
            $dispatch::Observe($reselected,$project,$supported,$role,$binding,@(2)) -ne 9 -or $receiver.Calls -ne 2) {
            throw 'Readmission failed to restore observation dispatch'
        }
        $handleType::Rebind($space,0,'Measurement',$published[0],$published[1])
        try {
            $null = $dispatch::Observe($case,$project,$supported,$role,$binding,@(2))
            throw 'A matching contract substituted a different receiver'
        } catch {
            if (!$_.Exception.GetBaseException().Message.Contains('observed receiver')) { throw }
        }
        if ($receiver.Calls -ne 2 -or $replacement.Calls -ne 0) { throw 'The substituted role executed despite refusal' }
        if ($reflection::InvokeBound($role,$binding,@(2)) -ne 9 -or $replacement.Calls -ne 1) {
            throw 'Existing bound invocation did not reach the newly published instance'
        }
        'PASS compiled STS observation, scope and signature refusals, withdrawal and readmission, and exact receiver after succession'
        'PASS selected a distinguishing observation before dispatch and retained its predictions and evidence through reconsideration'
    } finally {
        if ($null -ne $space) { $handleType::Shutdown($space) }
        if ($null -ne $runtime) { $runtime.Close() }
        $api.CloseSession()
        [IO.File]::Delete($providerImage)
        [IO.File]::Delete($path)
        $dir.Delete()
    }
}
