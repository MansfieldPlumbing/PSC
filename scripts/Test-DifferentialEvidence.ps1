#requires -Version 7.4
[CmdletBinding()]
param()
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
$source=Join-Path $root 'PSC.ps1'
$fixture=Join-Path $PSScriptRoot 'fixtures/DifferentialFixture.ps1'
$tempRoot=[IO.Path]::GetFullPath([IO.Path]::GetTempPath())
$temporary=Join-Path $tempRoot ('psc-differential-'+[Guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($temporary)
try{
    $psc=& $source -Mode Api
    $image=Join-Path $temporary 'Fixture.dll'
    $null=& $source -Mode Compile -SourcePath $fixture -ClassName PscReferenceFixture -ClassNames @('PscReferenceFixture','PscLoweredFixture') -OutputPath $image -Deterministic
    $assembly=[Reflection.Assembly]::Load([IO.File]::ReadAllBytes($image))
    $reference=$assembly.GetType('PscReferenceFixture',$true)
    $lowered=$assembly.GetType('PscLoweredFixture',$true)

    $negativeZero=[BitConverter]::Int64BitsToDouble([long]::MinValue)
    $difference=$psc.FirstDifference([object[]]@([double]0),[object[]]@($negativeZero),'value')
    if($null -eq $difference -or $difference.Path -cne 'value[0]' -or $difference.Kind -cne 'Value' -or $difference.Expected -ceq $difference.Actual){throw 'Signed-zero difference was lost'}
    $nanOne=[BitConverter]::Int64BitsToDouble(0x7ff8000000000001L)
    $nanTwo=[BitConverter]::Int64BitsToDouble(0x7ff8000000000002L)
    $difference=$psc.FirstDifference($nanOne,$nanTwo,'nan')
    if($difference.Kind -cne 'Value' -or $difference.Expected -ceq $difference.Actual){throw 'NaN payload difference was lost'}
    $decimalOne=[decimal]::new([int[]]@(10,0,0,65536))
    $difference=$psc.FirstDifference($decimalOne,[decimal]1,'decimal')
    if($difference.Kind -cne 'Value' -or $difference.Expected -ceq $difference.Actual){throw 'Decimal representation difference was lost'}
    $left=[object[]]::new(1);$left[0]=[int[]]@(1,2)
    $right=[object[]]::new(1);$right[0]=[int[]]@(1,3)
    $difference=$psc.FirstDifference($left,$right,'value')
    if($difference.Path -cne 'value[0][1]'){throw 'Nested first difference differs'}
    $difference=$psc.FirstDifference([int[]]@(1),[long[]]@(1),'value')
    if($difference.Kind -cne 'Type'){throw 'Array type difference was lost'}
    $difference=$psc.FirstDifference([int[]]@(1),[int[]]@(1,2),'value')
    if($difference.Kind -cne 'Length'){throw 'Array length difference was lost'}

    $input=[object[]]::new(1)
    $input[0]=[int[]]@(3,4)
    $evidence=$psc.Probe($lowered.GetMethod('Mutate'),$reference.GetMethod('Mutate'),$input)
    if($evidence.Relation.ToString() -cne 'Equal' -or $evidence.Difference.Path -cne 'arguments[0][1]' -or
       $evidence.ReferenceMutation.Path -cne 'arguments[0][1]' -or $evidence.LoweredMutation.Path -cne 'arguments[0][1]' -or $input[0][1] -ne 4){throw 'Mutation evidence or input isolation differs'}
    $copy=$evidence.Reproducer.Arguments()
    $copy[0][1]=99
    $again=$psc.Replay($evidence.Reproducer)
    if($again.Difference.Path -cne $evidence.Difference.Path -or $again.Difference.Expected -cne $evidence.Difference.Expected -or
       $again.Difference.Actual -cne $evidence.Difference.Actual -or $again.Reproducer.InputText -cne $evidence.Reproducer.InputText -or
       $again.Reproducer.LoweredIdentity -cne $evidence.Reproducer.LoweredIdentity -or $again.ReferenceArguments[0][1] -ne 7){throw 'Replay changed the captured input or result'}

    $input=[object[]]::new(1)
    $input[0]=$negativeZero
    $numeric=$psc.Probe($lowered.GetMethod('Number'),$reference.GetMethod('Number'),$input)
    if($numeric.Relation.ToString() -cne 'Different' -or $numeric.Difference.Path -cne 'result'){throw 'Numeric divergence differs'}
    $input[0]=[int]1
    $failure=$psc.Probe($lowered.GetMethod('Failure'),$reference.GetMethod('Failure'),$input)
    if($failure.Relation.ToString() -cne 'BothThrew' -or $failure.Difference.Kind -cne 'Message' -or
       $failure.Reference.Exception.Message -cne 'reference failure' -or $failure.Lowered.Exception.Message -cne 'lowered failure'){throw 'Exception evidence differs'}
    $sameFailure=$psc.Probe($reference.GetMethod('Failure'),$reference.GetMethod('Failure'),$input)
    if($sameFailure.Relation.ToString() -cne 'BothThrew' -or $null -ne $sameFailure.Difference){throw 'Equivalent exceptions differ'}
    $same=$psc.Probe($lowered.GetMethod('Value'),$reference.GetMethod('Value'),$input)
    if($same.Relation.ToString() -cne 'Equal' -or $null -ne $same.Difference -or $null -ne $same.ReferenceMutation -or $null -ne $same.LoweredMutation){throw 'Equal case differs'}
    $refused=$false
    try{$null=$psc.FirstDifference([object]::new(),1,'value')}catch{$refused=$true}
    if(!$refused){throw 'Unsupported mutable object was admitted'}
    $alias=[object[]]::new(2);$alias[0]=[int[]]@(1);$alias[1]=$alias[0]
    $refused=$false
    try{$null=$psc.FirstDifference($alias,$alias,'value')}catch{$refused=$true}
    if(!$refused){throw 'Aliased arrays were admitted'}
    $cycle=[object[]]::new(1);$cycle[0]=$cycle
    $refused=$false
    try{$null=$psc.FirstDifference($cycle,$cycle,'value')}catch{$refused=$true}
    if(!$refused){throw 'Cyclic arrays were admitted'}
    $refused=$false
    try{$null=$psc.FirstDifference([IntPtr]::new(1),1,'value')}catch{$refused=$true}
    if(!$refused){throw 'Pointer values were admitted'}
    $nonzero=[Array]::CreateInstance([int],[int[]]@(2),[int[]]@(1))
    $refused=$false
    try{$null=$psc.FirstDifference($nonzero,$nonzero,'value')}catch{$refused=$true}
    if(!$refused){throw 'Nonzero-bound arrays were admitted'}
    'PASS differential numeric, exception, mutation, replay, equality and refusal checks'
}finally{
    $resolved=[IO.Path]::GetFullPath($temporary)
    if([IO.Path]::GetDirectoryName($resolved) -ne $tempRoot.TrimEnd([IO.Path]::DirectorySeparatorChar) -or [IO.Path]::GetFileName($resolved) -notmatch '^psc-differential-[0-9a-f]{32}$'){throw 'Unexpected temporary directory'}
    [IO.Directory]::Delete($resolved,$true)
}
