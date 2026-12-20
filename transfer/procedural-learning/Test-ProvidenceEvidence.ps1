#requires -Version 7.7
param(
    [Parameter(Mandatory)][string]$Compiler,
    [Parameter(Mandatory)][string]$RuntimeDirectory,
    [string]$Image,
    [string]$Digest
)
$ErrorActionPreference = 'Stop'

# Application values for the qualification. PSC owns the graph realization.
class SampleSource {
    [string] $Collection
    [int] $Revision
}
class TextSample {
    [SampleSource] $Source
    [string] $Original
    [byte[]] $Payload
    [System.Runtime.Serialization.IgnoreDataMember()]
    [long] $Lease
}
class LengthEstimate {
    [SampleSource] $Scope
    [TextSample[]] $Evidence
    [bool] $CountBytes
    [LengthEstimate] $Supersedes
}
class MeasurementTrial {
    static [MeasurementTrial] $Saved
    [TextSample[]] $Samples
    [LengthEstimate[]] $Alternatives
}

function New-Trial {
    $source = [SampleSource]::new()
    $source.Collection = 'public measurement fixture'
    $source.Revision = 7
    $trial = [MeasurementTrial]::new()
    $trial.Samples = foreach ($text in 'one','second','café','朝') {
        $sample = [TextSample]::new()
        $sample.Source = $source
        $sample.Original = $text
        $sample.Payload = [Text.Encoding]::UTF8.GetBytes($text)
        $sample.Lease = 71
        $sample
    }
    $first = [LengthEstimate]::new()
    $first.Scope = $source
    $first.Evidence = $trial.Samples[0..1]
    $first.CountBytes = $true
    $second = [LengthEstimate]::new()
    $second.Scope = $source
    $second.Evidence = $trial.Samples[0..2]
    $second.Supersedes = $first
    $trial.Alternatives = @($first,$second)
    return $trial
}

$api = & $Compiler -Mode Api
$project = $api.EnterProject($PSCommandPath)
$runtime = $api.OpenRuntime((Resolve-Path -LiteralPath $RuntimeDirectory).Path)
try {
    $units = $project.Units.Where({$_.Kind -ceq 'class'})
    $selection = @($api.SelectUnit('MeasurementTrial')) + $units.Where({$_.Name -cne 'MeasurementTrial'})
    if (!$Image) {
        $contracts = $runtime.Contracts($project,$selection)
        if ($contracts.Length -ne 4) { throw 'Unexpected source contract set' }
        $root = $contracts[0]
        $dir = [IO.Directory]::CreateTempSubdirectory('psc-trial-')
        $Image = Join-Path $dir.FullName trial.dll
        try {
            $trial = New-Trial
            $null = & $Compiler -Mode Compile -DeclarationsOnly -Deterministic -SourcePath $PSCommandPath -ClassName $root.Name -ClassNames $contracts.Name -StaticData @{'MeasurementTrial.Saved'=$trial} -OutputPath $Image
            $Digest = (Get-FileHash -LiteralPath $Image).Hash
            # The producing process passes its trusted digest separately from the image.
            & ([Environment]::ProcessPath) -NoProfile -File $PSCommandPath -Compiler $Compiler -RuntimeDirectory $RuntimeDirectory -Image $Image -Digest $Digest
            if ($LASTEXITCODE) { throw 'Fresh restoration failed' }
        } finally {
            [IO.File]::Delete($Image)
            $dir.Delete()
        }
    } else {
        $bytes = [IO.File]::ReadAllBytes($Image)
        $trusted = [Convert]::FromHexString($Digest)
        $resident = $runtime.Restore($project,$selection,'Saved',$bytes,$trusted)
        $early,$later = $resident.Alternatives
        if ($resident.Alternatives.Length -ne 2 -or !$early.CountBytes -or $later.CountBytes -or
            ![object]::ReferenceEquals($later.Supersedes,$early) -or $early.Evidence.Length -ne 2 -or $later.Evidence.Length -ne 3 -or
            ![object]::ReferenceEquals($early.Scope,$later.Scope) -or $early.Scope.Collection -cne 'public measurement fixture' -or
            $early.Scope.Revision -ne 7) { throw 'Lost alternatives, scope or supersession' }
        $originals = 'one','second','café','朝'
        for ($i=0; $i -lt $originals.Length; $i++) {
            $sample = $resident.Samples[$i]
            if ($sample.Lease -ne 0 -or $sample.Original -cne $originals[$i] -or
                ![Linq.Enumerable]::SequenceEqual($sample.Payload,[Text.Encoding]::UTF8.GetBytes($originals[$i])) -or
                ![object]::ReferenceEquals($sample.Source,$early.Scope)) { throw 'Lost provenance, text or bytes, or revived a transient lease' }
            foreach ($estimate in $resident.Alternatives) {
                if ($i -lt $estimate.Evidence.Length -and ![object]::ReferenceEquals($sample,$estimate.Evidence[$i])) { throw 'Evidence copied instead of shared' }
            }
        }
        'PASS fresh typed graph, original payloads, scope, common source, competing estimates, supersession and expired lease'

        # Use the restored instances themselves as sampling units and witnesses.
        $null = [Reflection.Assembly]::LoadFrom((Join-Path $RuntimeDirectory DiscoveryMechanisms.dll))
        $source = [InquiryOrigin]::new()
        $source.Source = $early.Scope
        $expected = [InquiryAxis]::new()
        $octets = [InquiryAxis]::new()
        $characters = [InquiryAxis]::new()
        $octets.SemanticMember = $early
        $characters.SemanticMember = $later
        $cases = foreach ($sample in $resident.Samples) {
            $case = [InquiryCase]::new()
            $case.Referent = $sample
            $case.Context = $sample.Source
            $case.Block = [InquiryBlock]::new()
            $case.Block.Owner = $sample
            $case.Block.Roots = @($source)
            $case.Readings = foreach ($axis in $expected,$octets,$characters) {
                $reading = [InquiryReading]::new()
                $reading.Axis = $axis
                $reading.Observation = $sample
                if ([object]::ReferenceEquals($axis,$expected)) { $reading.Value = [Text.Encoding]::Unicode.GetByteCount($sample.Original)/2 }
                elseif ($axis.SemanticMember.CountBytes) { $reading.Value = $sample.Payload.Length }
                else { $reading.Value = $sample.Original.Length }
                $reading
            }
            $case
        }
        $history = [InquiryJudgment]::Compare($early.Scope,$expected,$octets,$cases[0..1],@($source),$null)
        $live = $cases[0..2]
        if ($history.Reliance -ne 'ObservedScope') { throw 'Original conclusion was not reproduced' }
        try { $null=[InquiryJudgment]::Read($history,$cases[3],$live,@($source)); throw 'Historical projection executed' }
        catch { if (!$_.Exception.GetBaseException().Message.Contains('Contradicted')) { throw } }
        $old = [InquiryJudgment]::Compare($early.Scope,$expected,$octets,$live,@($source),$history)
        $current = [InquiryJudgment]::Compare($later.Scope,$expected,$characters,$live,@($source),$null)
        $prediction = [InquiryJudgment]::Read($current,$cases[3],$live,@($source))
        if ($old.Reliance -ne 'Demoted' -or $prediction.Value -ne 1 -or ![object]::ReferenceEquals($prediction.Observation,$resident.Samples[3])) { throw 'Live projection failed' }
        'PASS obsolete projection refused against live evidence, correction applies to held-out sample'

        $original = $resident
        $wrong = [byte[]]$trusted.Clone()
        $wrong[0] = $wrong[0] -bxor 1
        try { $resident=$runtime.Restore($project,$selection,'Saved',$bytes,$wrong); throw 'Accepted an unrelated digest' }
        catch { if (!$_.Exception.GetBaseException().Message.Contains('digest mismatch')) { throw } }
        $short = [byte[]]::new($bytes.Length-1)
        [Array]::Copy($bytes,$short,$short.Length)
        try { $resident=$runtime.Restore($project,$selection,'Saved',$short,$trusted); throw 'Accepted truncation' }
        catch { if (!$_.Exception.GetBaseException().Message.Contains('digest mismatch')) { throw } }
        try { $resident=$runtime.Restore($project,$selection[0..1],'Saved',$bytes,$trusted); throw 'Accepted missing definitions' }
        catch { if (!$_.Exception.GetBaseException().Message.Contains('reference differs') -and !$_.Exception.GetBaseException().Message.Contains('scalar differs')) { throw } }
        try { $resident=$runtime.Restore($project,$selection,'Other',$bytes,$trusted); throw 'Accepted foreign root' }
        catch { if (!$_.Exception.GetBaseException().Message.Contains('Missing public static root')) { throw } }
        $fresh = $api.RefreshProject()
        try { $resident=$runtime.Restore($fresh,$selection,'Saved',$bytes,$trusted); throw 'Accepted stale selection' }
        catch { if (!$_.Exception.GetBaseException().Message.Contains('different project snapshot')) { throw } }
        if (![object]::ReferenceEquals($resident,$original) -or $resident.Samples[2].Original -cne 'café') { throw 'Failed restoration damaged resident state' }
        'PASS truncated image, missing definition, foreign root and stale selection refused before replacement'
    }
} finally {
    $runtime.Close()
    $api.CloseSession()
}
