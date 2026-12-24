#requires -Version 7.4
# Checks the joined table, compiles bindings from it with PSC, and compares what was compiled with the table. On Linux it also calls three of them.
#   pwsh -NoProfile -File transfer/platform-bindings/Test-Bindings.ps1 -PowerPad ../Powerpad/PowerPad.ps1 -Subsystem ../Subsystem
# -PowerPad and -Subsystem are optional checkouts, read and never changed: with them, that every Windows function PowerPad imports is here with the
# types it has there, and that PlatformBindings.psd1 is still Subsystem's. Without them that is said, and is no pass.
param([string]$Psc=(Join-Path $PSScriptRoot '../../PSC.ps1'),[string]$PowerPad,[string]$Subsystem)
$ErrorActionPreference='Stop'; Set-StrictMode -Version Latest
. (Join-Path $PSScriptRoot 'Bindings.ps1'); . (Join-Path $PSScriptRoot '../directml-map/Map.ps1')
$script:wrong=0
function Test-That([bool]$Holds,[string]$What){ if(!$Holds){ $script:wrong++ }; "$($Holds ? 'PASS' : 'FAIL') $What" }
$table=[BindingTable]::Open($PSScriptRoot); $map=[DmlMap]::Open((Join-Path $PSScriptRoot '../directml-map'))

# --- The table.
$named=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase); foreach($c in $table.Capabilities){ foreach($calls in $c.On.Values){ foreach($call in $calls){ $null=$named.Add($call.Name) } } }
$signatures=[CallSignature[]]@(Import-Csv -LiteralPath (Join-Path $PSScriptRoot 'signatures.csv'))
Test-That (@($signatures | Where-Object { !$named.Contains($_.Call) }).Count -eq 0) "$($signatures.Length) signatures, each for a call that a capability names"
Test-That (@($signatures | Where-Object { !$_.From -or !($_.Return -or $_.Descriptor) -or ($_.Return -and !$_.Library -and !$_.Slot) }).Count -eq 0) 'each has types, a way to reach the call, and a source'
foreach($platform in 'Windows','Android','Wayland'){ $n=$table.Count($platform); "     $platform`: $($n.Bound) of $($n.Capabilities) capabilities have the types of every call; $($n.WithSignature) of $($n.Calls) calls. Without: $(($table.Unbound($platform) | ForEach-Object Name) -join ', ')" }
$used=[Collections.Generic.HashSet[int]]::new(); foreach($model in 'StableDiffusion','Demucs'){ foreach($call in $map.Graph($model)){ $null=$used.Add($call.Op) } }
$have=[Collections.Generic.HashSet[int]]::new(); [bool]$whole=$true
foreach($c in $table.Capabilities){ if($c.On.ContainsKey('DirectML')){ [string]$operator='DML_OPERATOR_'+$c.On['DirectML'][0].Name.Substring(4); foreach($one in $map.Operators.Values){ if($one.Name -ceq $operator){ $null=$have.Add($one.Op) } }; if(!$table.Ways($map,$c.Name,'directx12').Length){ $whole=$false } } }
Test-That ($have.SetEquals($used) -and $whole) "$($have.Count) tensor capabilities, one for each operator of the kept graphs, each with a way on DirectX 12"

# --- PowerPad's imports, with their types. Written with the names PowerShell gives the types.
if($PowerPad){
    $tree=[Management.Automation.Language.Parser]::ParseFile((Resolve-Path -LiteralPath $PowerPad).Path,[ref]$null,[ref]$null); [int]$imports=0; $lacks=[Collections.Generic.List[string]]::new(); $seen=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $byCall=[Collections.Generic.Dictionary[string,CallSignature]]::new([StringComparer]::OrdinalIgnoreCase); foreach($one in $signatures){ $byCall[$one.Call]=$one }
    foreach($type in $tree.FindAll({ param($x) $x -is [Management.Automation.Language.TypeDefinitionAst] },$false)){ foreach($member in $type.Members){
        if($member -isnot [Management.Automation.Language.FunctionMemberAst]){ continue }
        foreach($mark in $member.Attributes){
            if(!$mark.TypeName.Name.EndsWith('LibraryImport')){ continue }
            $imports++; [string]$entry=$member.Name; foreach($one in $mark.NamedArguments){ if($one.ArgumentName -eq 'EntryPoint'){ $entry=$one.Argument.Value } }
            [string]$import="$([IO.Path]::GetFileNameWithoutExtension($mark.PositionalArguments[0].Value))!$entry"; $null=$seen.Add($import); $there=$null
            if(!$byCall.TryGetValue($import,[ref]$there)){ $lacks.Add($import); continue }
            $here=@($there.Parameters.Split(', ',[StringSplitOptions]::RemoveEmptyEntries) | ForEach-Object { ([type]$_.Split(' ')[0]).FullName }); $theirs=@($member.Parameters | ForEach-Object { $_.StaticType.FullName })
            if(($here -join ' ') -cne ($theirs -join ' ') -or ([type]$there.Return).FullName -cne $member.ReturnType.TypeName.GetReflectionType().FullName){ $lacks.Add("$import with other types") }
        }
    } }
    Test-That ($imports -gt 0 -and $lacks.Count -eq 0) "PowerPad's $imports imports are $($seen.Count) functions, all here with the same types $($lacks -join ', ')"
}else{ Write-Warning "PowerPad's imports were NOT compared: give -PowerPad." }
if($Subsystem){ Test-That ((Get-FileHash -LiteralPath (Join-Path $Subsystem 'modules/PlatformBindings.psd1')).Hash -ceq (Get-FileHash -LiteralPath (Join-Path $PSScriptRoot 'PlatformBindings.psd1')).Hash) "PlatformBindings.psd1 is the one in Subsystem" }else{ Write-Warning "PlatformBindings.psd1 was NOT compared with Subsystem's: give -Subsystem." }

# --- Bindings compiled straight from the table, then read back from the finished assembly.
$folder=[IO.Directory]::CreateTempSubdirectory('platform-bindings-').FullName
try{
    foreach($platform in 'Windows','Android','Wayland'){
        $names=@($table.Capabilities | Where-Object { $_.On.ContainsKey($platform) -and !@($_.On[$platform] | Where-Object { !$_.Signature -or !$_.Signature.Return }).Count } | ForEach-Object Name)
        $calls=[Collections.Generic.Dictionary[string,CallSignature]]::new([StringComparer]::Ordinal); foreach($name in $names){ foreach($call in $table.Find($name).On[$platform]){ $calls[$call.Name]=$call.Signature } }
        $source=Join-Path $folder "$platform.ps1"; $image=Join-Path $folder "$platform.dll"; [IO.File]::WriteAllText($source,$table.Declare("${platform}Calls",$platform,$names))
        $said=& (Get-Process -Id $PID).Path -NoProfile -File $Psc -Mode Compile -SourcePath $source -ClassName "${platform}Calls" -OutputPath $image 2>&1; if($LASTEXITCODE){ throw "PSC did not compile the $platform calls: $said" }
        $type=[Runtime.Loader.AssemblyLoadContext]::Default.LoadFromAssemblyPath($image).GetType("${platform}Calls",$true); [int]$right=0
        foreach($s in $calls.Values){
            [string]$method=$s.Slot ? $s.Call.Substring($s.Call.IndexOf('::')+2) : $s.Entry; $made=$type.GetMethod($method); if(!$made){ continue }
            $want=[Collections.Generic.List[type]]::new(); if($s.Slot){ $want.Add([IntPtr]); $want.Add([IntPtr]) }; foreach($one in $s.Parameters.Split(', ',[StringSplitOptions]::RemoveEmptyEntries)){ $want.Add([type]$one.Split(' ')[0]) }
            [bool]$same=$made.ReturnType -eq [type]$s.Return -and [Linq.Enumerable]::SequenceEqual[type]($want,[type[]]@($made.GetParameters() | ForEach-Object ParameterType))
            $marks=$made.GetCustomAttributes([Runtime.InteropServices.DllImportAttribute],$false)
            if($s.Slot){ $same=$same -and $marks.Length -eq 0 }else{ $same=$same -and $marks.Length -eq 1 -and $marks[0].Value -ceq $s.Library -and $marks[0].EntryPoint -ceq $s.Entry -and $marks[0].SetLastError -eq ($s.LastError -eq 'yes') }
            if($same){ $right++ }
        }
        Test-That ($right -eq $calls.Count -and $right -gt 0) "$platform`: PSC compiled $($calls.Count) calls for $($names.Count) capabilities from the table; $right have the right library, name and types"
        if($platform -eq 'Wayland' -and $IsLinux){   # two of them, all the way: a counter made and raised by 7, and the kernel asked what it holds
            [int]$file=$type::eventfd(0,0); $memory=[Runtime.InteropServices.Marshal]::AllocHGlobal(8)
            try{ [Runtime.InteropServices.Marshal]::WriteInt64($memory,7); [long]$sent=$type::write($file,$memory,[UIntPtr]::new(8)) }finally{ [Runtime.InteropServices.Marshal]::FreeHGlobal($memory) }
            [string]$holds=([IO.File]::ReadAllLines("/proc/self/fdinfo/$file") | Where-Object { $_.StartsWith('eventfd-count:') })
            Test-That ($file -ge 0 -and $sent -eq 8 -and $holds.Substring(14).Trim() -eq '7') "Linux: eventfd and write work through the compiled class, and the kernel's counter holds 7"
        }
    }
}finally{ if($IsLinux -or $IsMacOS){ Remove-Item -LiteralPath $folder -Recurse -Force } }     # Windows keeps a loaded assembly open
if($script:wrong){ throw "$($script:wrong) checks failed." }
