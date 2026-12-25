#requires -Version 7.4
# Says what each DirectML call in a graph becomes on another chip, and what is missing. Needs no graphics card and no phone.
#   . transfer/directml-map/Map.ps1
#   $map = [DmlMap]::Open("$PWD/transfer/directml-map")
#   $plan = $map.Plan($map.Graph('Demucs'), 'hexagon-v73-8mb')
#   $map.Count($plan); $map.Missing($plan); $plan[0].Steps
# The CSV files beside this one are the map. README.md says how they join.

enum DmlStatus { Free; Working; OnRecord; BeingBuilt; Planned; Unknown }

class DmlOperator { [int]$Op; [string]$Name; [string]$Struct; [int]$Bytes; [string]$FeatureLevel; [string]$NumberFrom }
class DmlField { [int]$Op; [int]$Ordinal; [string]$Field; [string]$Kind; [string]$Role; [string]$CountField; [string]$Optional; [int]$Offset }
class DmlTarget { [string]$Target; [string]$Family; [long]$FastBytes; [string]$Chip; [string]$Devices; [string]$Road; [string]$Note }
class DmlKernel { [string]$Kernel; [string]$Target; [DmlStatus]$Status; [string]$What; [string]$Unit; [string]$Where; [string]$Function; [string]$Layout; [string]$Precision; [string]$Limits; [string]$Checked }

# One thing that must hold about a call, such as "StrideW in 2,4". The right side may name another fact.
class DmlClause {
    [string]$Fact; [string]$Sign; [string]$Want
    static [DmlClause[]] Read([string]$Text){
        $all=[Collections.Generic.List[DmlClause]]::new()
        foreach($part in $Text.Split(';',[StringSplitOptions]'RemoveEmptyEntries,TrimEntries')){
            [int]$end=0; while($end -lt $part.Length -and ([char]::IsLetterOrDigit($part[$end]) -or $part[$end] -eq '_')){ $end++ }
            $rest=$part.Substring($end).TrimStart(); $one=[DmlClause]::new(); $one.Fact=$part.Substring(0,$end)
            foreach($mark in '<=','>=','!=','!%','in ','=','<','>','%'){ if($rest.StartsWith($mark)){ $one.Sign=$mark.Trim(); $one.Want=$rest.Substring($mark.Length).Trim(); break } }
            if(!$one.Fact -or !$one.Sign){ throw [FormatException]::new("'$part' is not a condition.") }
            $all.Add($one)
        }
        return $all.ToArray()
    }
    [bool] Holds([Collections.Generic.Dictionary[string,object]]$Facts){
        $have=$null; if(!$Facts.TryGetValue($this.Fact,[ref]$have)){ return $false }
        $other=$null; $limit=if($this.Want -and [char]::IsUpper($this.Want[0]) -and $Facts.TryGetValue($this.Want,[ref]$other)){ "$other" }else{ $this.Want }
        switch($this.Sign){
            '='  { return "$have" -eq $limit }
            '!=' { return "$have" -ne $limit }
            'in' { return "$have" -in $limit.Split(',') }
            '<=' { return [double]$have -le [double]$limit }
            '>=' { return [double]$have -ge [double]$limit }
            '<'  { return [double]$have -lt [double]$limit }
            '>'  { return [double]$have -gt [double]$limit }
            '%'  { return [long]$have % [long]$limit -eq 0 }
            '!%' { return [long]$have % [long]$limit -ne 0 }
        }
        return $false
    }
    static [bool] All([DmlClause[]]$Clauses,[Collections.Generic.Dictionary[string,object]]$Facts){ foreach($one in $Clauses){ if(!$one.Holds($Facts)){ return $false } }; return $true }
}
# One call of a group. In says where its inputs come from: "s2" the group's second call, "s2.1" that call's second output, "i1.0" whatever feeds the first call's first input.
class DmlSlot { [string]$Pattern; [int]$Slot; [int]$Op; [string]$In; [string]$When; [string]$Leaves; hidden [DmlClause[]]$Clauses }
class DmlLowering { [string]$Lowering; [string]$Family; [string]$Takes; [int]$Rank; [string]$When; [string]$Memory; [string]$Note; hidden [DmlClause[]]$Clauses; hidden [int]$Op=-1 }
# What DirectML did with a form of a call. Sure is measured, or unconfirmed until it repeats. Takes is one operator, a group from patterns.csv, or graph for whole graphs.
class DmlMeasured { [string]$Form; [string]$Takes; [string]$When; [string]$Result; [string]$Instead; [string]$Sure; [string]$Where; [string]$DirectML; [string]$Day; [string]$From; hidden [DmlClause[]]$Clauses; hidden [int]$Op=-1 }
class DmlTrouble { [DmlMeasured]$What; [string]$Graph; [DmlCall[]]$Calls; [string] ToString(){ return "$($this.Graph) $($this.Calls.Node -join ','), $($this.What.Sure): $($this.What.Result)" } }
class DmlStep { [string]$Lowering; [int]$Step; [string]$Kernel; [string]$When; [string]$Does; hidden [DmlClause[]]$Clauses }

# An input of a call: another call's output (n3.0), a weight (w5) or something the program feeds (i0).
class DmlSource {
    [char]$Kind; [int]$Index; [int]$Output; [string]$Name
    static [DmlSource] Read([string]$Text,[string]$Name){
        $one=[DmlSource]::new(); $one.Kind=$Text[0]; $one.Name=$Name; $parts=$Text.Substring(1).Split('.'); $one.Index=[int]$parts[0]; if($parts.Length -gt 1){ $one.Output=[int]$parts[1] }
        return $one
    }
    [bool] Same([DmlSource]$Other){ return $this.Kind -eq $Other.Kind -and $this.Index -eq $Other.Index -and $this.Output -eq $Other.Output }
    [string] ToString(){ return $this.Kind -eq 'n' ? "n$($this.Index).$($this.Output)" : "$($this.Kind)$($this.Index)" }
}

class DmlCall {
    [string]$Graph; [int]$Node; [int]$Op; [string]$Name; [int]$Type
    [DmlSource[]]$From; [string[]]$Role; [long[][]]$In; [long[][]]$Strides; [long[][]]$Out
    [Collections.Generic.Dictionary[string,string]]$Settings; [int[]]$Ends
    [Collections.Generic.Dictionary[string,object]]$Facts
    hidden [Collections.Generic.List[DmlCall]]$Users=[Collections.Generic.List[DmlCall]]::new()

    static [long[]] Size([string]$Text){ if(!$Text){ return $null }; return [long[]]$Text.Split('x') }
    static [long[][]] Sizes([string]$Text){ $parts=$Text.Split(' '); $all=[long[][]]::new($parts.Length); for([int]$k=0;$k -lt $parts.Length;$k++){ $all[$k]=[DmlCall]::Size($parts[$k]) }; return $all }
    static [string] Digits([int]$Bits){ return [BitConverter]::Int32BitsToSingle($Bits).ToString([cultureinfo]::InvariantCulture) }   # all of them: PowerShell's own way stops at seven
    static [long] Many([long[]]$Size){ [long]$all=1; foreach($one in $Size){ $all*=$one }; return $all }
    static [DmlCall] FromRow([psobject]$Row){
        $c=[DmlCall]::new(); $c.Graph=$Row.Graph; $c.Node=[int]$Row.Node; $c.Op=[int]$Row.Op; $c.Name=$Row.Name; $c.Type=[int]$Row.Type
        $names=$Row.Names.Split(' '); $parts=$Row.From.Split(' '); $c.From=[DmlSource[]]::new($parts.Length); for([int]$k=0;$k -lt $parts.Length;$k++){ $c.From[$k]=[DmlSource]::Read($parts[$k],$names[$k]) }
        $c.Role=$Row.Role.Split(' '); $c.In=[DmlCall]::Sizes($Row.In); $c.Strides=[DmlCall]::Sizes($Row.Strides); $c.Out=[DmlCall]::Sizes($Row.Out)
        $c.Settings=[Collections.Generic.Dictionary[string,string]]::new(); foreach($one in $Row.Settings.Split(';',[StringSplitOptions]::RemoveEmptyEntries)){ [int]$at=$one.IndexOf('='); $c.Settings[$one.Substring(0,$at)]=$one.Substring($at+1) }
        $c.Ends=[int[]]$Row.Ends.Split(' ',[StringSplitOptions]::RemoveEmptyEntries)
        return $c
    }
    # Names a strided copy by where the channels go. Hexagon keeps positions as rows and channels as columns, so the first two need no work there.
    static [string] Move([long[]]$Size,[long[]]$Stride){
        $real=[Collections.Generic.List[int]]::new(); for([int]$a=0;$a -lt $Size.Length;$a++){ if($Size[$a] -gt 1){ $real.Add($a) } }
        $order=[int[]]@($real | Sort-Object { -$Stride[$_] }); if(($order -join ' ') -eq ($real -join ' ')){ return 'copy' }
        [int]$last=$Size.Length-1
        if($last -ge 2 -and $Stride[$last] -eq 1 -and $Stride[$last-2] -eq $Size[$last] -and $Stride[$last-1] -eq $Size[$last-2]*$Size[$last]){ return 'heads' }   # the two axes outside a head's numbers change places
        if($order[0] -eq $real[$real.Count-1]){ return 'image to rows' }
        if($order[$order.Length-1] -eq $real[0]){ return 'rows to image' }
        return 'other'
    }
    # Which axes an input really has: the others repeat one number.
    static [string] Spread([long[]]$Size,[long[]]$Stride){
        if($null -eq $Stride){ return 'full' }
        [string]$have='';[string]$all='';[long]$next=1;[bool]$plain=$true
        for([int]$a=0;$a -lt $Size.Length;$a++){ if($Size[$a] -gt 1){ $all+='NCHW'[$a]; if($Stride[$a]){ $have+='NCHW'[$a] } } }
        if(!$have){ return 'one' }; if($have -ne $all){ return $have }
        for([int]$a=$Size.Length-1;$a -ge 0;$a--){ if($Size[$a] -gt 1 -and $Stride[$a] -ne $next){ $plain=$false }; $next*=$Size[$a] }
        return $plain ? 'full' : 'moved'
    }
    hidden [void] Pair([string]$Setting,[string]$Fact){ $two=$this.Settings[$Setting].Split(','); $this.Facts["${Fact}H"]=[int]$two[0]; $this.Facts["${Fact}W"]=[int]$two[1] }
    # What conditions can name about this call. ById holds the other calls of its graph.
    [void] FindFacts([Collections.Generic.Dictionary[int,DmlCall]]$ById,[DmlTarget]$Chip){
        $f=[Collections.Generic.Dictionary[string,object]]::new([StringComparer]::OrdinalIgnoreCase); $this.Facts=$f; foreach($one in $this.Settings.GetEnumerator()){ $f[$one.Key]=$one.Value }
        $o=$this.Out[0]; $f['Rank']=$o.Length; $f['OutCount']=$this.Out.Length; $f['FastRoom']=0.75*$Chip.FastBytes
        $f['FromOp']=$this.From[0].Kind -eq 'n' ? $ById[$this.From[0].Index].Op : -1
        $f['ToOp']=@($this.Users | ForEach-Object Op | Select-Object -Unique) -join '+'
        [double]$bytes=0
        for([int]$k=0;$k -lt $this.In.Length;$k++){
            [bool]$live=$this.From[$k].Kind -ne 'w'; $f["Live$k"]=$live ? 1 : 0; $f["Spread$k"]=[DmlCall]::Spread($this.In[$k],($k -lt $this.Strides.Length ? $this.Strides[$k] : $null))
            if($live){ $bytes+=2*[DmlCall]::Many($this.In[$k]) }
        }
        foreach($one in $this.Out){ $bytes+=2*[DmlCall]::Many($one) }; $f['Bytes16']=$bytes
        $f['OutN']=$o[0]; if($o.Length -ge 4){ $f['OutC']=$o[1]; $f['OutH']=$o[$o.Length-2]; $f['OutW']=$o[$o.Length-1] }
        switch($this.Op){
            53 { $x=$this.In[0]; $w=$this.In[1]; $f['KernelH']=$w[2]; $f['KernelW']=$w[3]; $f['InC']=$x[1]; $f['InH']=$x[2]; $f['InW']=$x[3]
                 $this.Pair('Strides','Stride'); $this.Pair('Dilations','Dilation'); $this.Pair('StartPadding','PadStart'); $this.Pair('EndPadding','PadEnd')
                 $f['Lines']=$w[2] -eq 1 ? ($w[3] -gt 1 ? 'along' : 'point') : ($w[3] -eq 1 ? 'across' : 'both'); break }
            54 { $a=$this.In[0]; $f['Heads']=$a[0]*$a[1]; $f['Rows']=$o[$o.Length-2]; $f['Cols']=$o[$o.Length-1]; $f['Inner']=$this.Settings['TransA'] -eq '1' ? $a[$a.Length-2] : $a[$a.Length-1]
                 if($f['Live0'] -and $f['Live1']){ $f['KVBytes']=4096.0*[Math]::Ceiling($f['Cols']/32)*[Math]::Ceiling($f['Inner']/32); $f['KeyBlank']=($f['Cols'] % 32 -or [DmlCall]::HasBlankRows($this.From[1],$ById)) ? 1 : 0 }; break }
            48 { $f['Keys']=$o[$o.Length-1]; $f['Queries']=$o.Length -ge 4 ? $o[0]*$o[1]*$o[2] : $o[0]; break }
            115 { $f['AxesText']=$this.Settings['Axes']; $f['Across']=$o[$o.Length-1]; break }
            1 { $f['Scaled']=$this.Settings.ContainsKey('ScaleBias') ? 1 : 0; $f['Move']=$null -eq $this.Strides[0] ? 'copy' : [DmlCall]::Move($this.In[0],$this.Strides[0]); $f['HeadDim']=$this.In[0][-1]; break }
            { $_ -in 62,63 } { [int]$axis=$this.Settings['Axis']; $f['AxisText']="$('NCHW'[$axis])"; [string]$part='whole'; foreach($one in ($this.Op -eq 62 ? $this.Out : $this.In)){ if($one[$axis] % 32){ $part='part' } }; $f['Part']=$part }
        }
    }
    # True when these rows came from an image whose lines don't fill whole tiles of 32: such lines keep blank rows between them.
    static [bool] HasBlankRows([DmlSource]$Source,[Collections.Generic.Dictionary[int,DmlCall]]$ById){
        while($Source.Kind -eq 'n'){
            $one=$ById[$Source.Index]
            if($one.Op -eq 1 -and $null -ne $one.Strides[0] -and [DmlCall]::Move($one.In[0],$one.Strides[0]) -eq 'image to rows'){
                for([int]$a=0;$a -lt $one.In[0].Length;$a++){ if($one.Strides[0][$a] -eq 1 -and $one.In[0][$a] -gt 1){ return [bool]($one.In[0][$a] % 32) } }
            }
            $Source=$one.From[0]
        }
        return $false
    }
}

# What takes one call, or a group of calls, on the chosen target.
class DmlPlanStep {
    [string]$Graph; [int]$Node; [DmlCall[]]$Calls; [string]$Lowering; [DmlStatus]$Status; [DmlKernel[]]$Kernels; [string[]]$Does; [string]$Fit; [string]$Note
    [string] ToString(){ return "$($this.Graph) $($this.Calls.Node -join ','): $($this.Calls.Name -join ' + ') -> $($this.Kernels.Kernel -join ' > ')" }
}
class DmlCount { [string]$Graph; [int]$Calls; [int]$Steps; [int]$Free; [int]$Working; [int]$OnRecord; [int]$BeingBuilt; [int]$Planned; [int]$Unknown }
class DmlGap { [string]$Kernel; [DmlStatus]$Status; [int]$Finishes; [string]$What }

class DmlMap {
    [string]$Folder
    [Collections.Generic.Dictionary[int,DmlOperator]]$Operators=[Collections.Generic.Dictionary[int,DmlOperator]]::new()
    [Collections.Generic.Dictionary[int,Collections.Generic.List[DmlField]]]$Fields=[Collections.Generic.Dictionary[int,Collections.Generic.List[DmlField]]]::new()
    [Collections.Generic.Dictionary[string,Collections.Generic.List[DmlSlot]]]$Patterns=[Collections.Generic.Dictionary[string,Collections.Generic.List[DmlSlot]]]::new()
    [Collections.Generic.Dictionary[string,Collections.Generic.List[DmlStep]]]$Steps=[Collections.Generic.Dictionary[string,Collections.Generic.List[DmlStep]]]::new()
    [DmlTarget[]]$Targets; [DmlKernel[]]$Kernels; [DmlLowering[]]$Lowerings; [DmlMeasured[]]$Measured
    hidden [Collections.Generic.Dictionary[string,DmlOperator]]$ByName=[Collections.Generic.Dictionary[string,DmlOperator]]::new()
    hidden [Collections.Generic.Dictionary[string,DmlKernel]]$KernelAt=[Collections.Generic.Dictionary[string,DmlKernel]]::new()

    static [DmlMap] Open([string]$Folder){
        $m=[DmlMap]::new(); $m.Folder=(Resolve-Path -LiteralPath $Folder).Path
        foreach($one in [DmlOperator[]]$m.Rows('operators')){ $m.Operators[$one.Op]=$one; $m.ByName[$one.Name.Substring('DML_OPERATOR_'.Length)]=$one }
        foreach($one in [DmlField[]]$m.Rows('fields')){ if(!$m.Fields.ContainsKey($one.Op)){ $m.Fields[$one.Op]=[Collections.Generic.List[DmlField]]::new() }; $m.Fields[$one.Op].Add($one) }
        foreach($one in [DmlSlot[]]$m.Rows('patterns')){ $one.Clauses=[DmlClause]::Read($one.When); if(!$m.Patterns.ContainsKey($one.Pattern)){ $m.Patterns[$one.Pattern]=[Collections.Generic.List[DmlSlot]]::new() }; $m.Patterns[$one.Pattern].Add($one) }
        foreach($one in [DmlStep[]]$m.Rows('steps')){ $one.Clauses=[DmlClause]::Read($one.When); if(!$m.Steps.ContainsKey($one.Lowering)){ $m.Steps[$one.Lowering]=[Collections.Generic.List[DmlStep]]::new() }; $m.Steps[$one.Lowering].Add($one) }
        $m.Targets=$m.Rows('targets'); $m.Kernels=$m.Rows('kernels'); foreach($one in $m.Kernels){ $m.KernelAt["$($one.Kernel) $($one.Target)"]=$one }
        $m.Lowerings=[DmlLowering[]]@([DmlLowering[]]$m.Rows('lowerings') | Sort-Object Rank -Stable); foreach($one in $m.Lowerings){ $one.Clauses=[DmlClause]::Read($one.When); if($one.Takes.StartsWith('op:')){ $one.Op=[int]$one.Takes.Substring(3) } }
        $m.Measured=$m.Rows('measured'); foreach($one in $m.Measured){ $one.Clauses=[DmlClause]::Read($one.When); if($one.Takes.StartsWith('op:')){ $one.Op=[int]$one.Takes.Substring(3) } }
        return $m
    }
    hidden [object[]] Rows([string]$Table){ return @(Import-Csv -LiteralPath (Join-Path $this.Folder "$Table.csv")) }
    # An operator by its name, with or without DML_OPERATOR_.
    [DmlOperator] Named([string]$Name){ $one=$null; if($this.ByName.TryGetValue($Name.StartsWith('DML_OPERATOR_') ? $Name.Substring('DML_OPERATOR_'.Length) : $Name,[ref]$one)){ return $one }; throw [ArgumentException]::new("DirectML has no operator '$Name' in this map.") }
    [DmlTarget] Target([string]$Name){ foreach($one in $this.Targets){ if($one.Target -eq $Name){ return $one } }; throw [ArgumentException]::new("There is no target '$Name'. There are $($this.Targets.Target -join ', ').") }
    # A kernel on a target, or the one its whole family shares.
    [DmlKernel] Kernel([string]$Name,[DmlTarget]$Chip){ $one=$null; if(!$this.KernelAt.TryGetValue("$Name $($Chip.Target)",[ref]$one)){ $null=$this.KernelAt.TryGetValue("$Name $($Chip.Family)",[ref]$one) }; return $one }
    # The calls of a kept model.
    [DmlCall[]] Graph([string]$Model){ return [DmlCall[]]@(Import-Csv -LiteralPath (Join-Path $this.Folder "graphs/$Model.csv") | ForEach-Object { [DmlCall]::FromRow($_) }) }

    # The calls of a graph that a program has just described to DirectML. It needs the shape that StableDiffusion.ps1 and Demucs.ps1 give theirs: Nodes with
    # Index, OpType, OpDescPtr, Inputs and Outputs; Inputs with OwnedByDml; Outputs. Settings come from the description in memory, by the offsets in fields.csv.
    [DmlCall[]] Read([object]$Graph,[string]$Name){
        $calls=[DmlCall[]]::new($Graph.Nodes.Count); [int]$n=0
        foreach($node in $Graph.Nodes){
            [int]$code=$node.OpType; if(!$this.Fields.ContainsKey($code)){ throw [NotSupportedException]::new("Call $($node.Index) uses operator $code, which fields.csv doesn't have.") }
            $c=[DmlCall]::new(); $c.Graph=$Name; $c.Node=$node.Index; $c.Op=$code; $c.Name=$this.Operators[$code].Name.Substring('DML_OPERATOR_'.Length); $c.Type=$node.Outputs[0].DataType
            $c.Settings=[Collections.Generic.Dictionary[string,string]]::new(); $roles=[Collections.Generic.List[string]]::new(); $counts=[Collections.Generic.Dictionary[string,int]]::new()
            foreach($field in $this.Fields[$code]){
                $at=[IntPtr]::Add($node.OpDescPtr,$field.Offset)
                if($field.Kind -eq 'Tensor'){ if($field.Role -eq 'Input' -and [Runtime.InteropServices.Marshal]::ReadIntPtr($at) -ne [IntPtr]::Zero){ $roles.Add($field.Field) }; continue }
                if($field.Kind -eq 'Tensors'){ if($field.Role -eq 'Input'){ for([int]$k=0;$k -lt $counts[$field.CountField];$k++){ $roles.Add("$($field.Field)[$k]") } }; continue }
                if($field.Kind -eq 'SIZE_2D'){ $c.Settings[$field.Field]="$([Runtime.InteropServices.Marshal]::ReadInt32($at)),$([Runtime.InteropServices.Marshal]::ReadInt32($at,4))"; continue }
                [bool]$list=$field.Kind.EndsWith('[]'); [bool]$pair=$field.Kind -eq 'SCALE_BIAS'
                if($list -or $pair -or $field.Kind.StartsWith('OPERATOR_DESC')){
                    $there=[Runtime.InteropServices.Marshal]::ReadIntPtr($at); if($there -eq [IntPtr]::Zero){ continue }
                    if(!$list -and !$pair){ $c.Settings[$field.Field]=$this.Operators[[Runtime.InteropServices.Marshal]::ReadInt32($there)].Name.Substring('DML_OPERATOR_'.Length); continue }
                    [bool]$real=$pair -or $field.Kind -eq 'FLOAT[]'; $all=[string[]]::new($pair ? 2 : $counts[$field.CountField])
                    for([int]$k=0;$k -lt $all.Length;$k++){ [int]$v=[Runtime.InteropServices.Marshal]::ReadInt32($there,4*$k); $all[$k]=$real ? [DmlCall]::Digits($v) : "$v" }
                    $c.Settings[$field.Field]=$all -join ','; continue
                }
                [int]$value=[Runtime.InteropServices.Marshal]::ReadInt32($at); if($field.Kind -eq 'FLOAT'){ $c.Settings[$field.Field]=[DmlCall]::Digits($value) }else{ $counts[$field.Field]=$value; $c.Settings[$field.Field]="$value" }
            }
            $c.Role=$roles.ToArray(); [int]$many=$node.Inputs.Length; $c.From=[DmlSource[]]::new($many); $c.In=[long[][]]::new($many); $c.Strides=[long[][]]::new($many); $c.Out=[long[][]]::new($node.Outputs.Length)
            for([int]$k=0;$k -lt $many;$k++){
                $input=$node.Inputs[$k]; $from=[DmlSource]::new(); [int]$fed=$input.GraphInputIndex
                if($fed -lt 0){ $from.Kind='n'; $from.Index=$input.ProducerNodeIndex; $from.Output=$input.ProducerOutputIndex }else{ $from.Kind=$Graph.Inputs[$fed].OwnedByDml ? 'w' : 'i'; $from.Index=$fed; $from.Name=$Graph.Inputs[$fed].Name }
                $c.From[$k]=$from; $c.In[$k]=[long[]]$input.Spec.Sizes; $c.Strides[$k]=$null -eq $input.Spec.Strides ? $null : [long[]]$input.Spec.Strides
            }
            for([int]$k=0;$k -lt $c.Out.Length;$k++){ $c.Out[$k]=[long[]]$node.Outputs[$k].Sizes }
            $ends=[Collections.Generic.List[int]]::new(); foreach($one in $Graph.Outputs){ if($one.ProducerNodeIndex -eq $node.Index){ $ends.Add($one.ProducerOutputIndex) } }; $c.Ends=$ends.ToArray()
            $calls[$n++]=$c
        }
        return $calls
    }

    # A group of calls that is one step elsewhere, starting at First, or null.
    hidden [DmlCall[]] Match([Collections.Generic.List[DmlSlot]]$Slots,[DmlCall]$First){
        if($First.Op -ne $Slots[0].Op -or ![DmlClause]::All($Slots[0].Clauses,$First.Facts)){ return $null }
        $found=[Collections.Generic.List[DmlCall]]::new(); $found.Add($First); if(!$this.Grow($Slots,$found)){ return $null }
        # Nothing outside may use a result that the single step never writes, unless the slot says so.
        for([int]$k=0;$k -lt $found.Count-1;$k++){
            if($Slots[$k].Leaves -eq 'yes'){ continue }; if($found[$k].Ends.Length){ return $null }
            foreach($user in $found[$k].Users){ if(!$found.Contains($user)){ return $null } }
        }
        return $found.ToArray()
    }
    hidden [bool] Grow([Collections.Generic.List[DmlSlot]]$Slots,[Collections.Generic.List[DmlCall]]$Found){
        if($Found.Count -eq $Slots.Count){ return $true }
        $slot=$Slots[$Found.Count]; $terms=$slot.In.Split(' ',[StringSplitOptions]::RemoveEmptyEntries); $needs=[DmlSource[]]::new($terms.Length); $before=$null
        for([int]$k=0;$k -lt $terms.Length;$k++){
            $term=[DmlSource]::Read($terms[$k],''); $one=$Found[$term.Index-1]
            if($term.Kind -eq 's'){ if(!$before){ $before=$one }; $need=[DmlSource]::new(); $need.Kind='n'; $need.Index=$one.Node; $need.Output=$term.Output; $needs[$k]=$need }else{ $needs[$k]=$one.From[$term.Output] }
        }
        foreach($next in $before.Users){
            if($next.Op -ne $slot.Op -or $Found.Contains($next)){ continue }
            [bool]$all=$true; foreach($need in $needs){ [bool]$has=$false; foreach($from in $next.From){ if($from.Same($need)){ $has=$true; break } }; if(!$has){ $all=$false; break } }
            if(!$all -or ![DmlClause]::All($slot.Clauses,$next.Facts)){ continue }
            $Found.Add($next); if($this.Grow($Slots,$Found)){ return $true }; $Found.RemoveAt($Found.Count-1)
        }
        return $false
    }

    # The calls sorted by graph, each knowing who uses it and what conditions can name about it.
    hidden [Collections.Specialized.OrderedDictionary] ByGraph([DmlCall[]]$Calls,[DmlTarget]$Chip){
        $graphs=[Collections.Specialized.OrderedDictionary]::new()
        foreach($call in $Calls){ if(!$graphs.Contains($call.Graph)){ $graphs.Add($call.Graph,[Collections.Generic.List[DmlCall]]::new()) }; $graphs[$call.Graph].Add($call) }
        foreach($nodes in $graphs.Values){
            $byId=[Collections.Generic.Dictionary[int,DmlCall]]::new(); foreach($call in $nodes){ $byId[$call.Node]=$call; $call.Users.Clear() }
            foreach($call in $nodes){ foreach($from in $call.From){ if($from.Kind -eq 'n' -and !$byId[$from.Index].Users.Contains($call)){ $byId[$from.Index].Users.Add($call) } } }
            foreach($call in $nodes){ $call.FindFacts($byId,$Chip) }
        }
        return $graphs
    }
    # The calls of a graph that take a form which DirectML refused or got wrong. measured.csv says where, and which DirectML.
    [DmlTrouble[]] Trouble([DmlCall[]]$Calls){
        $all=[Collections.Generic.List[DmlTrouble]]::new()
        foreach($nodes in $this.ByGraph($Calls,$this.Target('directx12')).Values){ foreach($what in $this.Measured){
            if($what.Takes -eq 'graph'){ continue }
            foreach($call in $nodes){
                if($what.Op -ge 0 -and $what.Op -ne $call.Op){ continue }
                $group=$what.Op -ge 0 ? [DmlCall[]]@($call) : $this.Match($this.Patterns[$what.Takes],$call); if($null -eq $group -or ![DmlClause]::All($what.Clauses,$call.Facts)){ continue }
                $one=[DmlTrouble]::new(); $one.What=$what; $one.Graph=$call.Graph; $one.Calls=$group; $all.Add($one)
            }
        } }
        return $all.ToArray()
    }

    # Every call of every graph, taken once.
    [DmlPlanStep[]] Plan([DmlCall[]]$Calls,[string]$Target){
        $chip=$this.Target($Target); $plan=[Collections.Generic.List[DmlPlanStep]]::new()
        foreach($nodes in $this.ByGraph($Calls,$chip).Values){
            $done=[Collections.Generic.HashSet[int]]::new(); $here=[Collections.Generic.List[DmlPlanStep]]::new()
            foreach($way in $this.Lowerings){
                if($way.Family -ne $chip.Family){ continue }
                foreach($call in $nodes){
                    if($done.Contains($call.Node) -or ($way.Op -ge 0 -and $way.Op -ne $call.Op)){ continue }
                    $group=$way.Op -ge 0 ? [DmlCall[]]@($call) : $this.Match($this.Patterns[$way.Takes],$call); if($null -eq $group){ continue }
                    [bool]$open=$true; foreach($one in $group){ if($done.Contains($one.Node)){ $open=$false } }; if(!$open){ continue }
                    $facts=$call.Facts
                    if($way.Op -lt 0){ $facts=[Collections.Generic.Dictionary[string,object]]::new($call.Facts,[StringComparer]::OrdinalIgnoreCase); for([int]$k=0;$k -lt $group.Length;$k++){ foreach($one in $group[$k].Facts.GetEnumerator()){ $facts["s$($k+1)_$($one.Key)"]=$one.Value } } }
                    if(![DmlClause]::All($way.Clauses,$facts)){ continue }
                    $step=[DmlPlanStep]::new(); $step.Graph=$call.Graph; $step.Node=$call.Node; $step.Calls=$group; $step.Lowering=$way.Lowering; $step.Note=$way.Note
                    $taken=[Collections.Generic.List[DmlKernel]]::new(); $does=[Collections.Generic.List[string]]::new()
                    if($this.Steps.ContainsKey($way.Lowering)){ foreach($one in $this.Steps[$way.Lowering]){
                        if(![DmlClause]::All($one.Clauses,$facts)){ continue }
                        $kernel=$this.Kernel($one.Kernel,$chip); if(!$kernel){ throw [IO.InvalidDataException]::new("$($way.Lowering) needs '$($one.Kernel)', which kernels.csv doesn't have for $Target.") }
                        $taken.Add($kernel); $does.Add($one.Does); if($kernel.Status -gt $step.Status){ $step.Status=$kernel.Status }
                    } }
                    $step.Kernels=$taken.ToArray(); $step.Does=$does.ToArray(); $step.Fit=[DmlRoom]::Say($way.Memory,$facts,$chip.FastBytes)
                    foreach($one in $group){ $null=$done.Add($one.Node) }; $here.Add($step)
                }
            }
            foreach($call in $nodes){ if(!$done.Contains($call.Node)){ $step=[DmlPlanStep]::new(); $step.Graph=$call.Graph; $step.Node=$call.Node; $step.Calls=@($call); $step.Status=[DmlStatus]::Unknown; $step.Note='Nothing in lowerings.csv takes this'; $here.Add($step) } }
            $plan.AddRange([DmlPlanStep[]]@($here | Sort-Object Node))
        }
        return $plan.ToArray()
    }

    # Calls by status, for each graph and in all.
    [DmlCount[]] Count([DmlPlanStep[]]$Plan){
        $all=[DmlCount]::new(); $all.Graph='all'; $rows=[Collections.Specialized.OrderedDictionary]::new()
        foreach($step in $Plan){
            if(!$rows.Contains($step.Graph)){ $one=[DmlCount]::new(); $one.Graph=$step.Graph; $rows.Add($step.Graph,$one) }
            foreach($row in $rows[$step.Graph],$all){ $row.Steps++; $row.Calls+=$step.Calls.Length; $row."$($step.Status)"+=$step.Calls.Length }
        }
        return [DmlCount[]]@($rows.Values)+$all
    }
    # Fewest kernels first: each round takes the kernel that finishes the most calls once the ones before it exist.
    [DmlGap[]] Missing([DmlPlanStep[]]$Plan){
        $ready=[Collections.Generic.HashSet[string]]::new(); $gaps=[Collections.Generic.List[DmlGap]]::new()
        $left=[Collections.Generic.List[DmlPlanStep]]::new(); foreach($step in $Plan){ if($step.Status -ge [DmlStatus]::BeingBuilt -and $step.Kernels.Length){ $left.Add($step) } }
        while($left.Count){
            $gain=[Collections.Generic.SortedDictionary[string,double]]::new([StringComparer]::Ordinal); $kind=[Collections.Generic.Dictionary[string,DmlKernel]]::new()
            foreach($step in $left){ $need=[Collections.Generic.HashSet[string]]::new(); foreach($one in $step.Kernels){ if($one.Status -ge [DmlStatus]::BeingBuilt -and !$ready.Contains($one.Kernel)){ $null=$need.Add($one.Kernel); $kind[$one.Kernel]=$one } }
                foreach($name in $need){ [double]$old=0; $null=$gain.TryGetValue($name,[ref]$old); $gain[$name]=$old+$step.Calls.Length/($need.Count*$need.Count) } }
            [string]$best='';[double]$most=-1; foreach($one in $gain.GetEnumerator()){ if($one.Value -gt $most){ $most=$one.Value; $best=$one.Key } }
            $null=$ready.Add($best); $gap=[DmlGap]::new(); $gap.Kernel=$best; $gap.Status=$kind[$best].Status; $gap.What=$kind[$best].What; $rest=[Collections.Generic.List[DmlPlanStep]]::new()
            foreach($step in $left){ [bool]$waits=$false; foreach($one in $step.Kernels){ if($one.Status -ge [DmlStatus]::BeingBuilt -and !$ready.Contains($one.Kernel)){ $waits=$true; break } }; if($waits){ $rest.Add($step) }else{ $gap.Finishes+=$step.Calls.Length } }
            $gaps.Add($gap); $left=$rest
        }
        return $gaps.ToArray()
    }
}

# What a step needs in the chip's fast memory at once. Tiles are 32 rows by 32 channels, 2 KB for each byte plane.
class DmlRoom {
    static [double] Up([object]$Count,[int]$By){ return [Math]::Ceiling([double]$Count/$By) }
    static [string] Bytes([double]$Bytes){ return $Bytes -ge 1048576 ? ('{0:0.0} MB' -f ($Bytes/1048576)) : ('{0:0} KB' -f ($Bytes/1024)) }
    static [string] Pieces([double]$Whole,[double]$Least,[string]$What,[double]$Room){
        if($Whole -le $Room){ return "whole, $([DmlRoom]::Bytes($Whole))" }
        if($Least -le $Room){ return "in pieces: $([DmlRoom]::Bytes($Whole)) whole, $([DmlRoom]::Bytes($Least)) at least ($What)" }
        return "DOES NOT FIT: $([DmlRoom]::Bytes($Least)) at least ($What)"
    }
    static [double] ConvPiece([double]$Channels,[double]$KernelH,[double]$KernelW){ return 4096.0*$KernelH*($KernelW -gt 1 ? 3 : 1)*$Channels+2*8192.0+2048.0*$KernelH*$KernelW*$Channels }
    static [string] Say([string]$Rule,[Collections.Generic.Dictionary[string,object]]$F,[double]$Room){
        if(!$Room -or !$Rule){ return '' }
        switch($Rule){
            'conv' {   # 16-bit input and output as byte planes, 8-bit weights. Smallest piece: one output tile, the lines its taps reach, a tile of halo each side
                [double]$ci=[DmlRoom]::Up($F['InC'],32);[double]$co=2*[DmlRoom]::Up($F['OutC'],64);[double]$kh=$F['KernelH'];[double]$kw=$F['KernelW'];[double]$line=[DmlRoom]::Up($F['InW'],32)+($kh -gt 1 -and $kw -gt 1 ? 1 : 0)
                [double]$whole=4096.0*$line*$F['InH']*$ci+8192.0*[DmlRoom]::Up($F['OutW'],32)*$F['OutH']*$co+$kh*$kw*$ci*$co*1024.0
                [int]$parts=1; while([DmlRoom]::ConvPiece($ci/$parts,$kh,$kw) -gt 0.75*$Room){ $parts++ }
                return [DmlRoom]::Pieces($whole,[DmlRoom]::ConvPiece($ci/$parts,$kh,$kw),($parts -gt 1 ? "one tile out, inputs in $parts parts whose sums are added" : 'one tile out, with its halo and weights'),$Room) }
            'product' { # rows by inner times inner by cols, weights 8-bit
                [double]$r=[DmlRoom]::Up($F['Rows'],32);[double]$i=[DmlRoom]::Up($F['Inner'],32);[double]$c=2*[DmlRoom]::Up($F['Cols'],64)
                return [DmlRoom]::Pieces($F['Heads']*(4096.0*$r*$i+8192.0*$r*$c)+1024.0*$i*$c,4096.0*$i+8192.0*2+2.0*$i*2048,'32 rows and one 64-column block of weights',$Room) }
            'attention' { # one head: K and V stay, with the scores for 64 queries; else K, scores and V take turns in blocks of keys
                [double]$few=2*2048.0*(2*[DmlRoom]::Up($F['Cols'],32)+2*[DmlRoom]::Up($F['Inner'],32));[double]$kv=$F['KVBytes']
                if($kv+$few -le $Room){ return "one head at a time: $([DmlRoom]::Bytes($kv+$few))" }
                if($few+1048576 -le $Room){ return "one head's K and V are $([DmlRoom]::Bytes($kv)): they take turns, $([DmlRoom]::Bytes($few+1048576)) at least" }
                return 'DOES NOT FIT' }
            'map' { return [DmlRoom]::Pieces($F['Bytes16'],64*2048.0,'tile by tile',$Room) }
            'scan' { return [DmlRoom]::Pieces($F['Bytes16'],64*2048.0,'two walks over the tensor: sums first',$Room) }
        }
        throw [IO.InvalidDataException]::new("lowerings.csv names the memory rule '$Rule', which there isn't.")
    }
}
