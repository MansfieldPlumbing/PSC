#requires -Version 7.4
# Builds a DirectML graph, compiles it and runs it. DirectML.ps1 loads this file after ../directml-map/Map.ps1, Native.ps1 and Device.ps1.

class DmlTensorSpec {
    [uint]   $DataType    # DML_TENSOR_DATA_TYPE: 1 is 32-bit float, 2 is 16-bit float, 3 is a 32-bit whole number
    [uint]   $Flags       # 0=NONE, 1=OWNED_BY_DML
    [uint[]] $Sizes
    [uint[]] $Strides
    [ulong]  $Bytes
}

class DmlTensorRef {
    [DmlTensorSpec] $Spec
    [int]    $ProducerNodeIndex = -1
    [int]    $ProducerOutputIndex = 0
    [int]    $GraphInputIndex = -1
}

class DmlInputDef {
    [int]    $Index
    [string] $Name
    [DmlTensorSpec] $Spec
    [bool]   $OwnedByDml
    [string] $WeightKey
}

class DmlNodeDef {
    [int]    $Index
    [uint]   $OpType
    [string] $Label
    [IntPtr] $OpDescPtr
    [DmlTensorRef[]] $Inputs      # the ones that are there
    [int[]] $Slots                # and which of the operator's inputs each one is
    [DmlTensorSpec[]] $Outputs
}

class DmlBindingProps {
    [uint]  $RequiredDescriptors
    [ulong] $TemporaryBytes
    [ulong] $PersistentBytes
}

# A graph that DirectML has compiled, with its buffers. Run gives it numbers by name; ReadOutput brings an answer back.
class CompiledDmlGraph {
    [D3D12Context] $Ctx
    [IntPtr] $CompiledOp = [IntPtr]::Zero
    [IntPtr] $BindingTable = [IntPtr]::Zero
    [IntPtr] $DescriptorHeap = [IntPtr]::Zero
    [IntPtr] $PersistentBuffer = [IntPtr]::Zero
    [IntPtr] $TemporaryBuffer = [IntPtr]::Zero
    [ulong]  $PersistentBytes = 0
    [ulong]  $TemporaryBytes = 0
    [uint]   $DescriptorCount = 0
    [DmlInputDef[]] $Inputs
    [DmlTensorSpec[]] $Outputs
    [IntPtr[]] $InputBuffers
    [IntPtr[]] $OutputBuffers

    CompiledDmlGraph([D3D12Context] $ctx) {
        $this.Ctx = $ctx
    }

    [void] Run([System.Collections.Generic.Dictionary[string, byte[]]] $dynamicInputs) {
        $inDescs = $this.Ctx.Arena.Alloc($this.Inputs.Length * 16)
        for ($i = 0; $i -lt $this.Inputs.Length; $i++) {
            $inp = $this.Inputs[$i]
            if ($inp.OwnedByDml) {
                [NativeArena]::W32($inDescs, $i * 16, 0) # NONE
                [NativeArena]::WP($inDescs, $i * 16 + 8, [IntPtr]::Zero)
            } else {
                if ($null -ne $dynamicInputs -and $dynamicInputs.ContainsKey($inp.Name)) {
                    $this.Ctx.UploadToVram($this.InputBuffers[$i], [ulong]0, $dynamicInputs[$inp.Name])
                }
                $bb = $this.Ctx.Arena.Alloc(24)
                [NativeArena]::WP($bb, 0, $this.InputBuffers[$i])
                [NativeArena]::W64($bb, 8, 0)
                [NativeArena]::W64($bb, 16, [NativeArena]::Align4($inp.Spec.Bytes))
                [NativeArena]::W32($inDescs, $i * 16, 1) # BUFFER
                [NativeArena]::WP($inDescs, $i * 16 + 8, $bb)
            }
        }

        $outDescs = $this.Ctx.Arena.Alloc($this.Outputs.Length * 16)
        for ($i = 0; $i -lt $this.Outputs.Length; $i++) {
            $bb = $this.Ctx.Arena.Alloc(24)
            [NativeArena]::WP($bb, 0, $this.OutputBuffers[$i])
            [NativeArena]::W64($bb, 8, 0)
            [NativeArena]::W64($bb, 16, [NativeArena]::Align4($this.Outputs[$i].Bytes))
            [NativeArena]::W32($outDescs, $i * 16, 1)
            [NativeArena]::WP($outDescs, $i * 16 + 8, $bb)
        }

        if ($this.Ctx.Binder.IsCompiled) {
            [NativeInterop]::Call_V_UP([NativeBinder]::VtableSlot($this.BindingTable, 8), $this.BindingTable, [uint]$this.Inputs.Length, $inDescs)
            [NativeInterop]::Call_V_UP([NativeBinder]::VtableSlot($this.BindingTable, 9), $this.BindingTable, [uint]$this.Outputs.Length, $outDescs)
        } else {
            $null = $this.Ctx.Binder.CallCom($this.BindingTable, 8, [void], [Type[]]@([uint], [IntPtr]), [object[]]@([uint]$this.Inputs.Length, $inDescs))
            $null = $this.Ctx.Binder.CallCom($this.BindingTable, 9, [void], [Type[]]@([uint], [IntPtr]), [object[]]@([uint]$this.Outputs.Length, $outDescs))
        }

        $this.Ctx.BeginBatch()
        $this.Ctx.SetDescriptorHeaps($this.DescriptorHeap)
        $this.Ctx.RecordDispatch($this.CompiledOp, $this.BindingTable)
        for ($i = 0; $i -lt $this.OutputBuffers.Length; $i++) {
            $this.Ctx.UavBarrier($this.OutputBuffers[$i])
        }
        $this.Ctx.FlushBatch()
    }

    [byte[]] ReadOutput([int] $index) {
        return $this.Ctx.DownloadFromVram($this.OutputBuffers[$index], [ulong]0, $this.Outputs[$index].Bytes)
    }

    [void] Dispose() {
        foreach ($b in $this.InputBuffers) { if ($b -ne [IntPtr]::Zero) { $null = $this.Ctx.Binder.ReleaseCom($b) } }
        foreach ($b in $this.OutputBuffers) { if ($b -ne [IntPtr]::Zero) { $null = $this.Ctx.Binder.ReleaseCom($b) } }
        if ($this.TemporaryBuffer -ne [IntPtr]::Zero) { $null = $this.Ctx.Binder.ReleaseCom($this.TemporaryBuffer) }
        if ($this.PersistentBuffer -ne [IntPtr]::Zero) { $null = $this.Ctx.Binder.ReleaseCom($this.PersistentBuffer) }
        if ($this.BindingTable -ne [IntPtr]::Zero) { $null = $this.Ctx.Binder.ReleaseCom($this.BindingTable) }
        if ($this.DescriptorHeap -ne [IntPtr]::Zero) { $null = $this.Ctx.Binder.ReleaseCom($this.DescriptorHeap) }
        if ($this.CompiledOp -ne [IntPtr]::Zero) { $null = $this.Ctx.Binder.ReleaseCom($this.CompiledOp) }
    }
}

# A graph being put together. Call takes any operator that the map has, by name. The methods after it are the common ones.
class DmlGraph {
    [D3D12Context] $Ctx
    [DmlMap] $Map                   # ../directml-map: names, numbers and the place of every field
    [System.Collections.Generic.List[DmlInputDef]] $Inputs = [System.Collections.Generic.List[DmlInputDef]]::new()
    [System.Collections.Generic.List[DmlNodeDef]] $Nodes = [System.Collections.Generic.List[DmlNodeDef]]::new()
    [System.Collections.Generic.List[DmlTensorRef]] $Outputs = [System.Collections.Generic.List[DmlTensorRef]]::new()
    [System.Collections.Generic.Dictionary[string, DmlTensorRef]] $WeightCache = [System.Collections.Generic.Dictionary[string, DmlTensorRef]]::new([StringComparer]::Ordinal)

    [string] $Label = ''            # the step being written, so an error can name it
    [uint] $ExecutionFlags = 0      # 1 lets DirectML drop to 16 bits, 2 turns the driver's own kernels off

    DmlGraph([D3D12Context] $ctx, [DmlMap] $map) { $this.Ctx = $ctx; $this.Map = $map }

    static [int] Bits([uint] $dtype) {
        if ($dtype -in 1, 3, 6) { return 32 }; if ($dtype -in 2, 4, 7) { return 16 }; if ($dtype -in 5, 8) { return 8 }; if ($dtype -in 9, 10, 11) { return 64 }; if ($dtype -in 12, 13) { return 4 }
        throw [ArgumentException]::new("$dtype is not a DML_TENSOR_DATA_TYPE that this knows.")
    }
    static [ulong] ComputeBytes([uint] $dtype, [uint[]] $sizes, [uint[]] $strides) {
        $bits = [DmlGraph]::Bits($dtype)
        if ($null -eq $strides) {
            [ulong]$count = 1
            foreach ($s in $sizes) { $count *= $s }
            return [NativeArena]::Align4([ulong][Math]::Ceiling($count * $bits / 8))
        }
        [ulong]$last = 0
        for ($i = 0; $i -lt $sizes.Length; $i++) {
            $last += [ulong]($sizes[$i] - 1) * [ulong]$strides[$i]
        }
        return [NativeArena]::Align4([ulong][Math]::Ceiling(($last + 1) * $bits / 8))
    }

    static [DmlTensorSpec] MakeSpec([uint] $dtype, [uint] $flags, [uint[]] $sizes, [uint[]] $strides) {
        $sp = [DmlTensorSpec]::new()
        $sp.DataType = $dtype
        $sp.Flags = $flags
        $sp.Sizes = $sizes
        $sp.Strides = $strides
        $sp.Bytes = [DmlGraph]::ComputeBytes($dtype, $sizes, $strides)
        return $sp
    }

    [IntPtr] AllocTensorDesc([DmlTensorSpec] $spec) { $td = $this.Ctx.Arena.Alloc(16); $this.WriteTensorDescAt($td, $spec); return $td }

    [void] WriteTensorDescAt([IntPtr] $td, [DmlTensorSpec] $spec) {
        $buf = $this.Ctx.Arena.Alloc(48)
        [NativeArena]::W32($buf, 0, $spec.DataType)
        [NativeArena]::W32($buf, 4, $spec.Flags)
        [NativeArena]::W32($buf, 8, [uint]$spec.Sizes.Length)
        [NativeArena]::WP($buf, 16, $this.Ctx.Arena.UInt32Array($spec.Sizes))
        [NativeArena]::WP($buf, 24, $(if ($null -ne $spec.Strides) { $this.Ctx.Arena.UInt32Array($spec.Strides) } else { [IntPtr]::Zero }))
        [NativeArena]::W64($buf, 32, $spec.Bytes)
        [NativeArena]::W32($buf, 40, [uint]16)
        [NativeArena]::W32($td, 0, [uint]1)      # DML_TENSOR_TYPE_BUFFER
        [NativeArena]::WP($td, 8, $buf)
    }

    [DmlTensorRef] Input([string] $name, [uint[]] $sizes, [uint] $dtype) {
        $idx = $this.Inputs.Count
        $spec = [DmlGraph]::MakeSpec($dtype, [uint]0, $sizes, $null)
        $def = [DmlInputDef]::new()
        $def.Index = $idx
        $def.Name = $name
        $def.Spec = $spec
        $def.OwnedByDml = $false
        $this.Inputs.Add($def)
        $tr = [DmlTensorRef]::new()
        $tr.Spec = $spec
        $tr.GraphInputIndex = $idx
        return $tr
    }

    [DmlTensorRef] Weight([string] $weightKey, [uint[]] $sizes, [uint] $dtype) {
        $cacheKey = $weightKey + ':' + $dtype + ':' + ($sizes -join 'x')
        if ($this.WeightCache.ContainsKey($cacheKey)) { return $this.WeightCache[$cacheKey] }
        $idx = $this.Inputs.Count
        $spec = [DmlGraph]::MakeSpec($dtype, [uint]1, $sizes, $null) # OWNED_BY_DML
        $def = [DmlInputDef]::new()
        $def.Index = $idx
        $def.Name = $weightKey
        $def.Spec = $spec
        $def.OwnedByDml = $true
        $def.WeightKey = $weightKey
        $this.Inputs.Add($def)
        $tr = [DmlTensorRef]::new()
        $tr.Spec = $spec
        $tr.GraphInputIndex = $idx
        $this.WeightCache[$cacheKey] = $tr
        return $tr
    }

    hidden [string] Where([string] $text) { return $this.Label ? "$($this.Label): $text" : $text }

    # The same bytes seen with other sizes and strides. Nothing is copied.
    [DmlTensorRef] See([DmlTensorRef] $x, [uint[]] $sizes, [uint[]] $strides) {
        $r = [DmlTensorRef]::new(); $r.Spec = [DmlGraph]::MakeSpec($x.Spec.DataType, $x.Spec.Flags, $sizes, $strides)
        $r.ProducerNodeIndex = $x.ProducerNodeIndex; $r.ProducerOutputIndex = $x.ProducerOutputIndex; $r.GraphInputIndex = $x.GraphInputIndex
        return $r
    }
    [DmlTensorRef] View([DmlTensorRef] $x, [uint[]] $newSizes) {
        $r = $this.See($x, $newSizes, $null); if ($r.Spec.Bytes -ne $x.Spec.Bytes) { throw $this.Where("View byte size mismatch: $($x.Spec.Bytes) vs $($r.Spec.Bytes)") }
        return $r
    }
    static [uint[]] Packed([uint[]] $sizes) {
        $st = [uint[]]::new($sizes.Length); [uint] $run = 1; for ($i = $sizes.Length - 1; $i -ge 0; $i--) { $st[$i] = $run; $run *= $sizes[$i] }
        return $st
    }
    # Repeats every dimension of size 1 to reach these sizes.
    [DmlTensorRef] Broadcast([DmlTensorRef] $x, [uint[]] $sizes) {
        $have = $x.Spec.Sizes; $st = $null -eq $x.Spec.Strides ? [DmlGraph]::Packed($have) : [uint[]]$x.Spec.Strides.Clone(); $same = $true
        for ($i = 0; $i -lt $sizes.Length; $i++) {
            if ($have[$i] -eq $sizes[$i]) { continue }; if ($have[$i] -ne 1) { throw $this.Where("cannot repeat $($have -join 'x') to $($sizes -join 'x')") }
            $st[$i] = 0; $same = $false
        }
        return $same ? $x : $this.See($x, $sizes, $st)
    }

    # Any operator of the map, by its name without DML_OPERATOR_. Inputs come in the operator's own order, $null for an optional one that is
    # left out. Settings go by the names in DirectML's description; counts are worked out; an optional one may be missing, another may not.
    [DmlTensorRef[]] Call([string] $name, [DmlTensorRef[]] $inputs, [uint[][]] $outSizes, [hashtable] $settings) { return $this.Call($name, $inputs, $outSizes, $settings, $inputs[0].Spec.DataType) }
    [DmlTensorRef[]] Call([string] $name, [DmlTensorRef[]] $inputs, [uint[][]] $outSizes, [hashtable] $settings, [uint] $outType) {
        $operator = $this.Map.Named($name); $fields = $null; if (-not $this.Map.Fields.TryGetValue($operator.Op, [ref]$fields)) { throw [NotSupportedException]::new("The map knows $name but not its fields.") }
        $a = $this.Ctx.Arena; $d = $a.Alloc([Math]::Max(8, $operator.Bytes))
        $outs = [DmlTensorSpec[]]::new($outSizes.Length); for ($k = 0; $k -lt $outs.Length; $k++) { $outs[$k] = [DmlGraph]::MakeSpec($outType, [uint]0, $outSizes[$k], $null) }
        $counts = [System.Collections.Generic.Dictionary[string, int]]::new(); $given = [System.Collections.Generic.HashSet[string]]::new([string[]]@($settings.Keys)); $in = 0; $out = 0
        foreach ($f in $fields) {
            if ($f.CountField) { $counts[$f.CountField] = $f.Kind -ne 'Tensors' ? @($settings[$f.Field]).Length : ($f.Role -eq 'Input' ? $inputs.Length : $outs.Length) }
        }
        foreach ($f in $fields) {
            $at = $f.Offset
            if ($f.Kind -eq 'Tensor') {
                $spec = if ($f.Role -eq 'Input') { $in -lt $inputs.Length -and $inputs[$in] ? $inputs[$in].Spec : $null; $in++ } else { $out -lt $outs.Length ? $outs[$out] : $null; $out++ }
                if ($spec) { [NativeArena]::WP($d, $at, $this.AllocTensorDesc($spec)) } elseif (-not $f.Optional) { throw $this.Where("$name needs $($f.Field).") }
                continue
            }
            if ($f.Kind -eq 'Tensors') {
                $all = if ($f.Role -eq 'Input') { $in = $inputs.Length; @($inputs.Spec) } else { $out = $outs.Length; $outs }; $block = $a.Alloc(16 * $all.Length)
                for ($k = 0; $k -lt $all.Length; $k++) { $this.WriteTensorDescAt([IntPtr]::Add($block, 16 * $k), $all[$k]) }
                [NativeArena]::WP($d, $at, $block); continue
            }
            if ($counts.ContainsKey($f.Field)) { [NativeArena]::W32($d, $at, [uint]$counts[$f.Field]); $null = $given.Remove($f.Field); continue }
            if (-not $given.Remove($f.Field)) { if ($f.Optional) { continue }; throw $this.Where("$name needs $($f.Field).") }
            $value = $settings[$f.Field]
            switch ($f.Kind) {
                'FLOAT' { [NativeArena]::WF32($d, $at, [float]$value) }
                'INT' { [NativeArena]::WI32($d, $at, [int]$value) }
                'SIZE_2D' { [NativeArena]::W32($d, $at, [uint]$value[0]); [NativeArena]::W32($d, $at + 4, [uint]$value[1]) }
                'UINT[]' { [NativeArena]::WP($d, $at, $a.UInt32Array([uint[]]@($value))) }
                'INT[]' { $p = $a.Alloc(4 * @($value).Length); $k = 0; foreach ($one in $value) { [NativeArena]::WI32($p, 4 * $k++, [int]$one) }; [NativeArena]::WP($d, $at, $p) }
                { $_ -in 'FLOAT[]', 'SCALE_BIAS' } { $p = $a.Alloc(4 * @($value).Length); $k = 0; foreach ($one in $value) { [NativeArena]::WF32($p, 4 * $k++, [float]$one) }; [NativeArena]::WP($d, $at, $p) }
                { $_ -in 'OPERATOR_DESC', 'OPERATOR_DESC[]', 'SCALAR_UNION' } { throw [NotSupportedException]::new("$name`: writing $($f.Field) isn't done yet.") }
                default { [NativeArena]::W32($d, $at, [uint]$value) }      # whole numbers, yes or no, and DirectML's named values
            }
        }
        if ($given.Count) { throw $this.Where("$name has no $(@($given) -join ', ').") }; if ($in -lt $inputs.Length -or $out -lt $outs.Length) { throw $this.Where("$name takes $in inputs and gives $out outputs.") }
        return $this.AddNode([uint]$operator.Op, $d, $inputs, $outs)
    }

    [DmlTensorRef[]] AddNode([uint] $opType, [IntPtr] $descPtr, [DmlTensorRef[]] $inputs, [DmlTensorSpec[]] $outputs) {
        $n = [DmlNodeDef]::new(); $n.Index = $this.Nodes.Count; $n.OpType = $opType; $n.Label = $this.Label; $n.OpDescPtr = $descPtr; $n.Outputs = $outputs
        $slots = [System.Collections.Generic.List[int]]::new(); $there = [System.Collections.Generic.List[DmlTensorRef]]::new()
        for ($k = 0; $k -lt $inputs.Length; $k++) { if ($inputs[$k]) { $slots.Add($k); $there.Add($inputs[$k]) } }
        $n.Slots = $slots.ToArray(); $n.Inputs = $there.ToArray(); $this.Nodes.Add($n)
        $refs = [DmlTensorRef[]]::new($outputs.Length)
        for ($i = 0; $i -lt $outputs.Length; $i++) { $r = [DmlTensorRef]::new(); $r.Spec = $outputs[$i]; $r.ProducerNodeIndex = $n.Index; $r.ProducerOutputIndex = $i; $refs[$i] = $r }
        return $refs
    }

    # --- One number at a time. Two inputs repeat their dimensions of size 1.
    hidden [DmlTensorRef] Each([string] $name, [DmlTensorRef] $x, [hashtable] $settings) { return $this.Call($name, [DmlTensorRef[]]@($x), [uint[][]]@(, $x.Spec.Sizes), $settings)[0] }
    hidden [DmlTensorRef] Two([string] $name, [DmlTensorRef] $a, [DmlTensorRef] $b) {
        $sizes = [uint[]]::new($a.Spec.Sizes.Length); for ($i = 0; $i -lt $sizes.Length; $i++) { $sizes[$i] = [Math]::Max($a.Spec.Sizes[$i], $b.Spec.Sizes[$i]) }
        return $this.Call($name, [DmlTensorRef[]]@($this.Broadcast($a, $sizes), $this.Broadcast($b, $sizes)), [uint[][]]@(, $sizes), @{})[0]
    }
    [DmlTensorRef] Add([DmlTensorRef] $a, [DmlTensorRef] $b) { return $this.Two('ELEMENT_WISE_ADD', $a, $b) }
    [DmlTensorRef] Subtract([DmlTensorRef] $a, [DmlTensorRef] $b) { return $this.Two('ELEMENT_WISE_SUBTRACT', $a, $b) }
    [DmlTensorRef] Mul([DmlTensorRef] $a, [DmlTensorRef] $b) { return $this.Two('ELEMENT_WISE_MULTIPLY', $a, $b) }
    [DmlTensorRef] Divide([DmlTensorRef] $a, [DmlTensorRef] $b) { return $this.Two('ELEMENT_WISE_DIVIDE', $a, $b) }
    [DmlTensorRef] LinearScale([DmlTensorRef] $x, [float] $alpha, [float] $beta) { return $this.Each('ACTIVATION_LINEAR', $x, @{ Alpha = $alpha; Beta = $beta }) }
    [DmlTensorRef] Relu([DmlTensorRef] $x) { return $this.Each('ACTIVATION_RELU', $x, @{}) }
    [DmlTensorRef] Sigmoid([DmlTensorRef] $x) { return $this.Each('ACTIVATION_SIGMOID', $x, @{}) }
    [DmlTensorRef] Tanh([DmlTensorRef] $x) { return $this.Each('ACTIVATION_TANH', $x, @{}) }
    [DmlTensorRef] SquareRoot([DmlTensorRef] $x, [float] $scale, [float] $bias) { return $this.Each('ELEMENT_WISE_SQRT', $x, @{ ScaleBias = @($scale, $bias) }) }      # of x * scale + bias
    [DmlTensorRef] Silu([DmlTensorRef] $x) { return $this.Mul($x, $this.Sigmoid($x)) }
    [DmlTensorRef] QuickGelu([DmlTensorRef] $x) { return $this.Mul($x, $this.Sigmoid($this.LinearScale($x, 1.702, 0.0))) }
    [DmlTensorRef] Gelu([DmlTensorRef] $x) { return $this.Mul($x, $this.LinearScale($this.Each('ELEMENT_WISE_ERF', $x, @{ ScaleBias = @((1 / [Math]::Sqrt(2)), 0.0) }), 0.5, 0.5)) }

    # --- Moving numbers.
    [DmlTensorRef] Permute([DmlTensorRef] $x, [uint[]] $newSizes, [uint[]] $inStrides) { return $this.Each('ELEMENT_WISE_IDENTITY', $this.See($x, $newSizes, $inStrides), @{}) }
    [DmlTensorRef] Transpose([DmlTensorRef] $x, [int[]] $order) {
        $st = [DmlGraph]::Packed($x.Spec.Sizes); $sizes = [uint[]]::new($order.Length); $walk = [uint[]]::new($order.Length)
        for ($i = 0; $i -lt $order.Length; $i++) { $sizes[$i] = $x.Spec.Sizes[$order[$i]]; $walk[$i] = $st[$order[$i]] }
        return $this.Permute($x, $sizes, $walk)
    }
    [DmlTensorRef] Slice([DmlTensorRef] $x, [int] $axis, [uint] $from, [uint] $size) {
        $sizes = [uint[]]$x.Spec.Sizes.Clone(); $sizes[$axis] = $size; $at = [uint[]]::new($sizes.Length); $at[$axis] = $from; $step = [uint[]]::new($sizes.Length); [Array]::Fill($step, [uint]1)
        return $this.Call('SLICE', [DmlTensorRef[]]@($x), [uint[][]]@(, $sizes), @{ Offsets = $at; Sizes = $sizes; Strides = $step })[0]
    }
    # Equal parts, each cut out by a SLICE of its own. DirectML's SPLIT is there through Call; CheckGates says when it can't be used.
    [DmlTensorRef[]] Split([DmlTensorRef] $x, [int] $count, [uint] $axis) {
        $size = $x.Spec.Sizes[$axis]; if ($size % $count) { throw $this.Where("$size doesn't divide into $count parts.") }; [uint] $part = $size / $count
        $all = [DmlTensorRef[]]::new($count); for ($i = 0; $i -lt $count; $i++) { $all[$i] = $this.Slice($x, $axis, $i * $part, $part) }
        return $all
    }
    [DmlTensorRef] Join([DmlTensorRef[]] $tensors, [uint] $axis) {
        $sizes = [uint[]]$tensors[0].Spec.Sizes.Clone(); $sizes[$axis] = 0; foreach ($one in $tensors) { $sizes[$axis] += $one.Spec.Sizes[$axis] }
        return $this.Call('JOIN', $tensors, [uint[][]]@(, $sizes), @{ Axis = $axis })[0]
    }
    # Mode 0 fills with zeros, 1 repeats the edge, 2 mirrors without repeating the edge.
    [DmlTensorRef] Pad([DmlTensorRef] $x, [int] $axis, [uint] $before, [uint] $after, [uint] $mode) {
        $sizes = [uint[]]$x.Spec.Sizes.Clone(); $sizes[$axis] += $before + $after; $p = [uint[]]::new($sizes.Length); $p[$axis] = $before; $q = [uint[]]::new($sizes.Length); $q[$axis] = $after
        return $this.Call('PADDING', [DmlTensorRef[]]@($x), [uint[][]]@(, $sizes), @{ PaddingMode = $mode; PaddingValue = 0.0; StartPadding = $p; EndPadding = $q })[0]
    }
    [DmlTensorRef] Upsample2x([DmlTensorRef] $x) { $s = $x.Spec.Sizes; return $this.Call('UPSAMPLE_2D', [DmlTensorRef[]]@($x), [uint[][]]@(, [uint[]]@($s[0], $s[1], ($s[2] * 2), ($s[3] * 2))), @{ ScaleSize = @(2, 2); InterpolationMode = 0 })[0] }
    # Rows of a table by their numbers, both 4 dimensions, the numbers in the last.
    [DmlTensorRef] Gather([DmlTensorRef] $table, [DmlTensorRef] $indices, [uint] $axis, [uint] $indexDims) {
        $t = $table.Spec.Sizes; return $this.Call('GATHER', [DmlTensorRef[]]@($table, $indices), [uint[][]]@(, [uint[]]@($t[0], $t[1], $indices.Spec.Sizes[3], $t[3])), @{ Axis = $axis; IndexDimensions = $indexDims })[0]
    }

    # --- Sums over an axis.
    [DmlTensorRef] Mean([DmlTensorRef] $x, [uint] $axis) { $s = [uint[]]$x.Spec.Sizes.Clone(); $s[$axis] = 1; return $this.Call('REDUCE', [DmlTensorRef[]]@($x), [uint[][]]@(, $s), @{ Function = 2; Axes = @($axis) })[0] }
    # Over the last axis. It goes in as 1,1,N,W: a V340L with DirectML 1.15.4 refuses N,1,1,W with 0x80070057.
    [DmlTensorRef] SoftmaxLast([DmlTensorRef] $x) {
        $s = $x.Spec.Sizes; [uint] $rows = 1; for ($i = 0; $i -lt $s.Length - 1; $i++) { $rows *= $s[$i] }
        return $this.View($this.Each('ACTIVATION_SOFTMAX', $this.View($x, [uint[]]@(1, 1, $rows, $s[$s.Length - 1])), @{}), $s)
    }
    # Shift and scale so that these axes have mean 0 and variance 1, then a gain and an offset where there are any.
    [DmlTensorRef] Normalize([DmlTensorRef] $x, [DmlTensorRef] $gain, [DmlTensorRef] $offset, [uint[]] $axes, [float] $eps) {
        return $this.Call('MEAN_VARIANCE_NORMALIZATION1', [DmlTensorRef[]]@($x, $gain, $offset), [uint[][]]@(, $x.Spec.Sizes), @{ Axes = $axes; NormalizeVariance = 1; Epsilon = $eps })[0]
    }
    [DmlTensorRef] LayerNorm([DmlTensorRef] $x, [string] $wKey, [string] $bKey, [float] $eps) {
        $one = [uint[]]@(1, 1, 1, $x.Spec.Sizes[3]); return $this.Normalize($x, $this.Weight($wKey, $one, $x.Spec.DataType), $this.Weight($bKey, $one, $x.Spec.DataType), [uint[]]@(3), $eps)
    }
    [DmlTensorRef] GroupNorm([DmlTensorRef] $x, [uint] $groups, [string] $wKey, [string] $bKey, [float] $eps) {
        $s = $x.Spec.Sizes; $each = [uint[]]@(1, $s[1], 1, 1); $flat = $this.View($x, [uint[]]@($s[0], $groups, [uint]($s[1] / $groups), ($s[2] * $s[3])))
        return $this.Add($this.Mul($this.View($this.Normalize($flat, $null, $null, [uint[]]@(2, 3), $eps), $s), $this.Weight($wKey, $each, $x.Spec.DataType)), $this.Weight($bKey, $each, $x.Spec.DataType))
    }

    # --- Products.
    # Kernel, stride and dilation are height then width; pads are top, left, bottom, right. Back is the transposed convolution.
    [DmlTensorRef] Convolve([DmlTensorRef] $x, [string] $wKey, [string] $bKey, [uint] $outCh, [uint[]] $kernel, [uint[]] $stride, [uint[]] $dilation, [uint[]] $pads, [bool] $back) {
        $s = $x.Spec.Sizes; $size = [uint[]]::new(2)
        foreach ($i in 0, 1) {
            [long] $reach = $dilation[$i] * ($kernel[$i] - 1) + 1; [long] $have = $s[2 + $i]; [long] $pad = $pads[$i] + $pads[$i + 2]
            $size[$i] = $back ? ($have - 1) * $stride[$i] + $reach - $pad : [Math]::Floor(($have + $pad - $reach) / $stride[$i]) + 1
        }
        $from, $to = $back ? ($s[1], $outCh) : ($outCh, $s[1]); $w = $this.Weight($wKey, [uint[]]@($from, $to, $kernel[0], $kernel[1]), $x.Spec.DataType)
        $b = $bKey ? $this.Weight($bKey, [uint[]]@(1, $outCh, 1, 1), $x.Spec.DataType) : $null
        return $this.Call('CONVOLUTION', [DmlTensorRef[]]@($x, $w, $b), [uint[][]]@(, [uint[]]@($s[0], $outCh, $size[0], $size[1])), @{
            Mode = 1; Direction = ($back ? 1 : 0); Strides = $stride; Dilations = $dilation; StartPadding = $pads[0, 1]; EndPadding = $pads[2, 3]; OutputPadding = @(0, 0); GroupCount = 1 })[0]
    }
    [DmlTensorRef] Conv2d([DmlTensorRef] $x, [string] $wKey, [string] $bKey, [uint] $inCh, [uint] $outCh, [uint] $k, [uint] $stride, [uint] $padStart, [uint] $padEnd) {
        if ($x.Spec.Sizes[1] -ne $inCh) { throw $this.Where("$wKey takes $inCh channels, not $($x.Spec.Sizes[1]).") }
        return $this.Convolve($x, $wKey, $bKey, $outCh, [uint[]]@($k, $k), [uint[]]@($stride, $stride), [uint[]]@(1, 1), [uint[]]@($padStart, $padStart, $padEnd, $padEnd), $false)
    }
    [DmlTensorRef] Gemm([DmlTensorRef] $a, [DmlTensorRef] $b, [DmlTensorRef] $c, [bool] $transA, [bool] $transB, [float] $alpha, [float] $beta) {
        $p = $a.Spec.Sizes; $q = $b.Spec.Sizes; $rows = $transA ? $p[3] : $p[2]; $cols = $transB ? $q[2] : $q[3]
        return $this.Call('GEMM', [DmlTensorRef[]]@($a, $b, $c), [uint[][]]@(, [uint[]]@($p[0], $p[1], $rows, $cols)), @{ TransA = ($transA ? 1 : 0); TransB = ($transB ? 1 : 0); Alpha = $alpha; Beta = $beta })[0]
    }
    [DmlTensorRef] Linear([DmlTensorRef] $x, [string] $wKey, [string] $bKey, [uint] $inDim, [uint] $outDim) {
        $y = $this.Gemm($x, $this.Weight($wKey, [uint[]]@(1, 1, $outDim, $inDim), $x.Spec.DataType), $null, $false, $true, 1.0, 0.0)
        return $bKey ? $this.Add($y, $this.Weight($bKey, [uint[]]@(1, 1, 1, $outDim), $x.Spec.DataType)) : $y
    }

    [DmlTensorRef] MultiHeadAttention([DmlTensorRef] $qSrc, [DmlTensorRef] $kvSrc, [int] $heads, [int] $qDim, [int] $kvDim, [string] $prefix, [bool] $qkvBias, [bool] $outBias, [DmlTensorRef] $mask) {
        $qLen = $qSrc.Spec.Sizes[2]
        $kvLen = $kvSrc.Spec.Sizes[2]
        $headDim = [uint]($qDim / $heads)
        $qProj = $this.Linear($qSrc, "$prefix.q_proj.weight", $(if ($qkvBias) { "$prefix.q_proj.bias" } else { $null }), [uint]$qDim, [uint]$qDim)
        $kProj = $this.Linear($kvSrc, "$prefix.k_proj.weight", $(if ($qkvBias) { "$prefix.k_proj.bias" } else { $null }), [uint]$kvDim, [uint]$qDim)
        $vProj = $this.Linear($kvSrc, "$prefix.v_proj.weight", $(if ($qkvBias) { "$prefix.v_proj.bias" } else { $null }), [uint]$kvDim, [uint]$qDim)

        $q4 = $this.Permute($this.View($qProj, [uint[]]@(1, $qLen, [uint]$heads, $headDim)), [uint[]]@(1, [uint]$heads, $qLen, $headDim), [uint[]]@(($qLen * $qDim), $headDim, $qDim, 1))
        $k4 = $this.Permute($this.View($kProj, [uint[]]@(1, $kvLen, [uint]$heads, $headDim)), [uint[]]@(1, [uint]$heads, $kvLen, $headDim), [uint[]]@(($kvLen * $qDim), $headDim, $qDim, 1))
        $v4 = $this.Permute($this.View($vProj, [uint[]]@(1, $kvLen, [uint]$heads, $headDim)), [uint[]]@(1, [uint]$heads, $kvLen, $headDim), [uint[]]@(($kvLen * $qDim), $headDim, $qDim, 1))

        $scale = [float](1.0 / [Math]::Sqrt($headDim))
        $scores = $this.Gemm($q4, $k4, $null, $false, $true, $scale, 0.0)
        if ($null -ne $mask) {
            $scores = $this.Add($scores, $mask)
        }
        $probs = $this.SoftmaxLast($scores)
        $ctx4 = $this.Gemm($probs, $v4, $null, $false, $false, 1.0, 0.0)
        $ctxMerged = $this.Permute($ctx4, [uint[]]@(1, $qLen, [uint]$heads, $headDim), [uint[]]@(($qLen * $qDim), $headDim, ($qLen * $headDim), 1))
        $ctxFlat = $this.View($ctxMerged, [uint[]]@(1, 1, $qLen, [uint]$qDim))
        return $this.Linear($ctxFlat, "$prefix.out_proj.weight", $(if ($outBias) { "$prefix.out_proj.bias" } else { $null }), [uint]$qDim, [uint]$qDim)
    }

    # DirectML gives b * sigmoid(b) for a * sigmoid(b) when a and b are two outputs of one operator, such as the halves of a SPLIT, and says
    # nothing. It happens with SIGMOID and MULTIPLY alone, so it looks like its shortcut for x * sigmoid(x), taken because the operator is the
    # same and without looking at which output. DirectML 1.12.1 is right, 1.13.1 to 1.15.6 are wrong, on two cards and the software renderer.
    [void] CheckGates() {
        foreach ($n in $this.Nodes) {
            if ($n.OpType -ne 24) { continue }                                       # ELEMENT_WISE_MULTIPLY
            foreach ($pair in (0, 1), (1, 0)) {
                $a = $n.Inputs[$pair[0]]; $s = $n.Inputs[$pair[1]]; if ($a.ProducerNodeIndex -lt 0 -or $s.ProducerNodeIndex -lt 0) { continue }
                $gate = $this.Nodes[$s.ProducerNodeIndex]; if ($gate.OpType -ne 47) { continue }; $b = $gate.Inputs[0]      # ACTIVATION_SIGMOID
                if ($b.ProducerNodeIndex -eq $a.ProducerNodeIndex -and $b.ProducerOutputIndex -ne $a.ProducerOutputIndex) {
                    throw [NotSupportedException]::new("Operator $($n.Index)$($n.Label ? " in $($n.Label)" : '') multiplies one output of operator $($a.ProducerNodeIndex) by the sigmoid of another. DirectML mixes the two up. Cut each part out with Slice, or use Split.")
                }
            }
        }
    }

    [DmlBindingProps] QueryBindingProperties([IntPtr] $dispatchable) {
        $blk = $this.Ctx.Arena.Alloc(24)
        $ret = if ($this.Ctx.Binder.IsCompiled) {
            [NativeInterop]::Call_P_PP([NativeBinder]::VtableSlot($dispatchable, 8), $dispatchable, $blk)
        } else {
            $this.Ctx.Binder.CallCom($dispatchable, 8, [IntPtr], [Type[]]@([IntPtr]), [object[]]@($blk))
        }
        if ($ret -ne $blk) { throw 'IDMLDispatchable::GetBindingProperties returned unexpected pointer.' }
        $p = [DmlBindingProps]::new()
        $p.RequiredDescriptors = [NativeArena]::R32($blk, 0)
        $p.TemporaryBytes = [NativeArena]::R64($blk, 8)
        $p.PersistentBytes = [NativeArena]::R64($blk, 16)
        return $p
    }

    # Describes every node and every edge to DirectML and returns the DML_GRAPH_DESC.
    [IntPtr] WriteGraphDesc([IntPtr[]] $ops) {
        $arena = $this.Ctx.Arena
        $nodeDescs = $arena.Alloc($this.Nodes.Count * 16)
        $inputEdges = [System.Collections.Generic.List[IntPtr]]::new()
        $interEdges = [System.Collections.Generic.List[IntPtr]]::new()
        $outputEdges = [System.Collections.Generic.List[IntPtr]]::new()
        for ($ni = 0; $ni -lt $this.Nodes.Count; $ni++) {
            $n = $this.Nodes[$ni]
            $opNodeDesc = $arena.Alloc(16)
            [NativeArena]::WP($opNodeDesc, 0, $ops[$ni])
            [NativeArena]::W32($nodeDescs, $ni * 16, [uint]1) # DML_GRAPH_NODE_TYPE_OPERATOR
            [NativeArena]::WP($nodeDescs, $ni * 16 + 8, $opNodeDesc)

            for ($inIdx = 0; $inIdx -lt $n.Inputs.Length; $inIdx++) {
                $ref = $n.Inputs[$inIdx]
                if ($ref.GraphInputIndex -ge 0) {
                    $ie = $arena.Alloc(24)
                    [NativeArena]::W32($ie, 0, [uint]$ref.GraphInputIndex)
                    [NativeArena]::W32($ie, 4, [uint]$ni)
                    [NativeArena]::W32($ie, 8, [uint]$n.Slots[$inIdx])
                    $ge = $arena.Alloc(16)
                    [NativeArena]::W32($ge, 0, [uint]1) # INPUT
                    [NativeArena]::WP($ge, 8, $ie)
                    $inputEdges.Add($ge)
                } else {
                    $ie = $arena.Alloc(24)
                    [NativeArena]::W32($ie, 0, [uint]$ref.ProducerNodeIndex)
                    [NativeArena]::W32($ie, 4, [uint]$ref.ProducerOutputIndex)
                    [NativeArena]::W32($ie, 8, [uint]$ni)
                    [NativeArena]::W32($ie, 12, [uint]$n.Slots[$inIdx])
                    $ge = $arena.Alloc(16)
                    [NativeArena]::W32($ge, 0, [uint]3) # INTERMEDIATE
                    [NativeArena]::WP($ge, 8, $ie)
                    $interEdges.Add($ge)
                }
            }
        }

        for ($oi = 0; $oi -lt $this.Outputs.Count; $oi++) {
            $ref = $this.Outputs[$oi]
            $oe = $arena.Alloc(24)
            [NativeArena]::W32($oe, 0, [uint]$ref.ProducerNodeIndex)
            [NativeArena]::W32($oe, 4, [uint]$ref.ProducerOutputIndex)
            [NativeArena]::W32($oe, 8, [uint]$oi)
            $ge = $arena.Alloc(16)
            [NativeArena]::W32($ge, 0, [uint]2) # OUTPUT
            [NativeArena]::WP($ge, 8, $oe)
            $outputEdges.Add($ge)
        }

        $inEdgeBlock = if ($inputEdges.Count -gt 0) { $arena.Alloc($inputEdges.Count * 16) } else { [IntPtr]::Zero }
        for ($i = 0; $i -lt $inputEdges.Count; $i++) {
            [NativeArena]::W32($inEdgeBlock, $i * 16, [NativeArena]::R32($inputEdges[$i], 0))
            [NativeArena]::WP($inEdgeBlock, $i * 16 + 8, [NativeArena]::RP($inputEdges[$i], 8))
        }
        $outEdgeBlock = if ($outputEdges.Count -gt 0) { $arena.Alloc($outputEdges.Count * 16) } else { [IntPtr]::Zero }
        for ($i = 0; $i -lt $outputEdges.Count; $i++) {
            [NativeArena]::W32($outEdgeBlock, $i * 16, [NativeArena]::R32($outputEdges[$i], 0))
            [NativeArena]::WP($outEdgeBlock, $i * 16 + 8, [NativeArena]::RP($outputEdges[$i], 8))
        }
        $midEdgeBlock = if ($interEdges.Count -gt 0) { $arena.Alloc($interEdges.Count * 16) } else { [IntPtr]::Zero }
        for ($i = 0; $i -lt $interEdges.Count; $i++) {
            [NativeArena]::W32($midEdgeBlock, $i * 16, [NativeArena]::R32($interEdges[$i], 0))
            [NativeArena]::WP($midEdgeBlock, $i * 16 + 8, [NativeArena]::RP($interEdges[$i], 8))
        }

        $graphDesc = $arena.Alloc(72)
        [NativeArena]::W32($graphDesc, 0, [uint]$this.Inputs.Count)
        [NativeArena]::W32($graphDesc, 4, [uint]$this.Outputs.Count)
        [NativeArena]::W32($graphDesc, 8, [uint]$this.Nodes.Count)
        [NativeArena]::WP($graphDesc, 16, $nodeDescs)
        [NativeArena]::W32($graphDesc, 24, [uint]$inputEdges.Count)
        [NativeArena]::WP($graphDesc, 32, $inEdgeBlock)
        [NativeArena]::W32($graphDesc, 40, [uint]$outputEdges.Count)
        [NativeArena]::WP($graphDesc, 48, $outEdgeBlock)
        [NativeArena]::W32($graphDesc, 56, [uint]$interEdges.Count)
        [NativeArena]::WP($graphDesc, 64, $midEdgeBlock)
        return $graphDesc
    }

    [bool] $AllowGates = $false     # true leaves CheckGates out, to see whether a DirectML still has the fault

    [CompiledDmlGraph] Compile([System.Collections.Generic.Dictionary[string, byte[]]] $weights) {
        if (-not $this.AllowGates) { $this.CheckGates() }
        $arena = $this.Ctx.Arena
        $dml = $this.Ctx.DmlDevice1
        $ops = [IntPtr[]]::new($this.Nodes.Count)
        try {
            for ($ni = 0; $ni -lt $this.Nodes.Count; $ni++) {
                $n = $this.Nodes[$ni]
                $opDesc = $arena.Alloc(16)
                [NativeArena]::W32($opDesc, 0, $n.OpType)
                [NativeArena]::WP($opDesc, 8, $n.OpDescPtr)
                $opOut = $arena.Alloc(8)
                $hrOp = if ($this.Ctx.Binder.IsCompiled) {
                    [NativeInterop]::Call_I_PPPP([NativeBinder]::VtableSlot($dml, 8), $dml, $opDesc, $this.Ctx.IidDmlOp, $opOut)
                } else {
                    [int]$this.Ctx.Binder.CallCom($dml, 8, [int], [Type[]]@([IntPtr], [IntPtr], [IntPtr]), [object[]]@($opDesc, $this.Ctx.IidDmlOp, $opOut))
                }
                [NativeArena]::CheckHr($hrOp, "IDMLDevice::CreateOperator(node $ni, opType=$($n.OpType), step '$($n.Label)')")
                $ops[$ni] = [NativeArena]::RP($opOut, 0)

            }
            $graphDesc = $this.WriteGraphDesc($ops)

            $compOut = $arena.Alloc(8)
            # IDMLDevice1::CompileGraph (slot 17), flags from ExecutionFlags.
            $hrComp = if ($this.Ctx.Binder.IsCompiled) {
                [NativeInterop]::Call_I_PUPP([NativeBinder]::VtableSlot($dml, 17), $dml, $graphDesc, $this.ExecutionFlags, $this.Ctx.IidCompiled, $compOut)
            } else {
                [int]$this.Ctx.Binder.CallCom($dml, 17, [int], [Type[]]@([IntPtr], [uint], [IntPtr], [IntPtr]), [object[]]@($graphDesc, $this.ExecutionFlags, $this.Ctx.IidCompiled, $compOut))
            }
            [NativeArena]::CheckHr($hrComp, 'IDMLDevice1::CompileGraph')
            $compiledOp = [NativeArena]::RP($compOut, 0)

            $compList = $arena.Alloc(8)
            [NativeArena]::WP($compList, 0, $compiledOp)
            $initOut = $arena.Alloc(8)
            $hrInit = if ($this.Ctx.Binder.IsCompiled) {
                [NativeInterop]::Call_I_UPPP([NativeBinder]::VtableSlot($dml, 10), $dml, [uint]1, $compList, $this.Ctx.IidInitializer, $initOut)
            } else {
                [int]$this.Ctx.Binder.CallCom($dml, 10, [int], [Type[]]@([uint], [IntPtr], [IntPtr], [IntPtr]), [object[]]@([uint]1, $compList, $this.Ctx.IidInitializer, $initOut))
            }
            [NativeArena]::CheckHr($hrInit, 'IDMLDevice::CreateOperatorInitializer')
            $initializer = [NativeArena]::RP($initOut, 0)

            $execProps = $this.QueryBindingProperties($compiledOp)
            $initProps = $this.QueryBindingProperties($initializer)

            $result = [CompiledDmlGraph]::new($this.Ctx)
            $result.CompiledOp = $compiledOp
            $result.DescriptorCount = $execProps.RequiredDescriptors
            $result.PersistentBytes = $execProps.PersistentBytes
            $result.TemporaryBytes = [Math]::Max($execProps.TemporaryBytes, $initProps.TemporaryBytes)
            $result.Inputs = $this.Inputs.ToArray()
            $result.Outputs = @($this.Outputs | ForEach-Object { $_.Spec })
            $result.InputBuffers = [IntPtr[]]::new($this.Inputs.Count)
            $result.OutputBuffers = [IntPtr[]]::new($this.Outputs.Count)

            if ($result.PersistentBytes -gt 0) {
                $result.PersistentBuffer = $this.Ctx.CreateDefaultVramBuffer($result.PersistentBytes)
            }
            if ($result.TemporaryBytes -gt 0) {
                $result.TemporaryBuffer = $this.Ctx.CreateDefaultVramBuffer($result.TemporaryBytes)
            }

            for ($i = 0; $i -lt $this.Outputs.Count; $i++) {
                $result.OutputBuffers[$i] = $this.Ctx.CreateDefaultVramBuffer($this.Outputs[$i].Spec.Bytes)
            }

            $weightStaging = [System.Collections.Generic.List[IntPtr]]::new()
            $this.Ctx.BeginBatch()
            try {
                $initBufBindings = $arena.Alloc($this.Inputs.Count * 24)
                for ($i = 0; $i -lt $this.Inputs.Count; $i++) {
                    $inp = $this.Inputs[$i]
                    if ($inp.OwnedByDml) {
                        if (-not $weights.ContainsKey($inp.WeightKey)) {
                            throw "Missing weight tensor '$($inp.WeightKey)' for DirectML graph."
                        }
                        $payload = $weights[$inp.WeightKey]
                        if ([ulong]$payload.Length -ne $inp.Spec.Bytes) {
                            throw "Weight byte length mismatch for '$($inp.WeightKey)': expected $($inp.Spec.Bytes), got $($payload.Length)."
                        }
                        $wBuf = $this.Ctx.UploadResident($payload)
                        $weightStaging.Add($wBuf)
                        [NativeArena]::WP($initBufBindings, $i * 24, $wBuf)
                        [NativeArena]::W64($initBufBindings, $i * 24 + 8, 0)
                        [NativeArena]::W64($initBufBindings, $i * 24 + 16, $inp.Spec.Bytes)
                    } else {
                        $result.InputBuffers[$i] = $this.Ctx.CreateDefaultVramBuffer($inp.Spec.Bytes)
                    }
                }
                $this.Ctx.FlushBatch()

                $initHeap = $this.Ctx.CreateDescriptorHeap($initProps.RequiredDescriptors)
                $initBtDesc = $arena.Alloc(32)
                [NativeArena]::WP($initBtDesc, 0, $initializer)
                [NativeArena]::W64($initBtDesc, 8, $this.Ctx.GetDescriptorCpuStart($initHeap))
                [NativeArena]::W64($initBtDesc, 16, $this.Ctx.GetDescriptorGpuStart($initHeap))
                [NativeArena]::W32($initBtDesc, 24, [Math]::Max([uint]1, $initProps.RequiredDescriptors))
                $initBtOut = $arena.Alloc(8)
                $hrBt = if ($this.Ctx.Binder.IsCompiled) {
                    [NativeInterop]::Call_I_PPPP([NativeBinder]::VtableSlot($dml, 12), $dml, $initBtDesc, $this.Ctx.IidBindingTable, $initBtOut)
                } else {
                    [int]$this.Ctx.Binder.CallCom($dml, 12, [int], [Type[]]@([IntPtr], [IntPtr], [IntPtr]), [object[]]@($initBtDesc, $this.Ctx.IidBindingTable, $initBtOut))
                }
                [NativeArena]::CheckHr($hrBt, 'IDMLDevice::CreateBindingTable(initializer)')
                $initBt = [NativeArena]::RP($initBtOut, 0)

                try {
                    $bufArray = $arena.Alloc(16)
                    [NativeArena]::W32($bufArray, 0, [uint]$this.Inputs.Count)
                    [NativeArena]::WP($bufArray, 8, $initBufBindings)
                    $initInBind = $arena.Alloc(16)
                    [NativeArena]::W32($initInBind, 0, [uint]2) # DML_BINDING_TYPE_BUFFER_ARRAY
                    [NativeArena]::WP($initInBind, 8, $bufArray)
                    if ($weightStaging.Count -eq 0) {
                        # no weights: nothing to hand over
                    } elseif ($this.Ctx.Binder.IsCompiled) {
                        [NativeInterop]::Call_V_UP([NativeBinder]::VtableSlot($initBt, 8), $initBt, [uint]1, $initInBind)
                    } else {
                        $null = $this.Ctx.Binder.CallCom($initBt, 8, [void], [Type[]]@([uint], [IntPtr]), [object[]]@([uint]1, $initInBind))
                    }

                    if ($result.PersistentBytes -gt 0) {
                        $pBindBuf = $arena.Alloc(24)
                        [NativeArena]::WP($pBindBuf, 0, $result.PersistentBuffer)
                        [NativeArena]::W64($pBindBuf, 8, 0)
                        [NativeArena]::W64($pBindBuf, 16, $result.PersistentBytes)
                        $pBind = $arena.Alloc(16)
                        [NativeArena]::W32($pBind, 0, [uint]1)
                        [NativeArena]::WP($pBind, 8, $pBindBuf)
                        if ($this.Ctx.Binder.IsCompiled) {
                            [NativeInterop]::Call_V_UP([NativeBinder]::VtableSlot($initBt, 9), $initBt, [uint]1, $pBind)
                        } else {
                            $null = $this.Ctx.Binder.CallCom($initBt, 9, [void], [Type[]]@([uint], [IntPtr]), [object[]]@([uint]1, $pBind))
                        }
                    }

                    if ($initProps.TemporaryBytes -gt 0) {
                        $tBindBuf = $arena.Alloc(24)
                        [NativeArena]::WP($tBindBuf, 0, $result.TemporaryBuffer)
                        [NativeArena]::W64($tBindBuf, 8, 0)
                        [NativeArena]::W64($tBindBuf, 16, $initProps.TemporaryBytes)
                        $tBind = $arena.Alloc(16)
                        [NativeArena]::W32($tBind, 0, [uint]1)
                        [NativeArena]::WP($tBind, 8, $tBindBuf)
                        if ($this.Ctx.Binder.IsCompiled) {
                            [NativeInterop]::Call_V_PP([NativeBinder]::VtableSlot($initBt, 10), $initBt, $tBind)
                        } else {
                            $null = $this.Ctx.Binder.CallCom($initBt, 10, [void], [Type[]]@([IntPtr]), [object[]]@($tBind))
                        }
                    }

                    $this.Ctx.ResetCommandList()
                    $this.Ctx.SetDescriptorHeaps($initHeap)
                    $this.Ctx.RecordDispatch($initializer, $initBt)
                    if ($result.PersistentBytes -gt 0) {
                        $this.Ctx.UavBarrier($result.PersistentBuffer)
                    }
                    $this.Ctx.ExecuteAndWait()
                } finally {
                    $null = $this.Ctx.Binder.ReleaseCom($initBt)
                    $null = $this.Ctx.Binder.ReleaseCom($initHeap)
                    $null = $this.Ctx.Binder.ReleaseCom($initializer)
                }
            } finally {
                foreach ($wb in $weightStaging) {
                    if ($wb -ne [IntPtr]::Zero) { $null = $this.Ctx.Binder.ReleaseCom($wb) }
                }
            }

            $result.DescriptorHeap = $this.Ctx.CreateDescriptorHeap($execProps.RequiredDescriptors)
            $btDesc = $arena.Alloc(32)
            [NativeArena]::WP($btDesc, 0, $compiledOp)
            [NativeArena]::W64($btDesc, 8, $this.Ctx.GetDescriptorCpuStart($result.DescriptorHeap))
            [NativeArena]::W64($btDesc, 16, $this.Ctx.GetDescriptorGpuStart($result.DescriptorHeap))
            [NativeArena]::W32($btDesc, 24, [Math]::Max([uint]1, $execProps.RequiredDescriptors))
            $btOut = $arena.Alloc(8)
            $hrExecBt = if ($this.Ctx.Binder.IsCompiled) {
                [NativeInterop]::Call_I_PPPP([NativeBinder]::VtableSlot($dml, 12), $dml, $btDesc, $this.Ctx.IidBindingTable, $btOut)
            } else {
                [int]$this.Ctx.Binder.CallCom($dml, 12, [int], [Type[]]@([IntPtr], [IntPtr], [IntPtr]), [object[]]@($btDesc, $this.Ctx.IidBindingTable, $btOut))
            }
            [NativeArena]::CheckHr($hrExecBt, 'IDMLDevice::CreateBindingTable(exec)')
            $result.BindingTable = [NativeArena]::RP($btOut, 0)

            if ($execProps.PersistentBytes -gt 0) {
                $pb = $arena.Alloc(24)
                [NativeArena]::WP($pb, 0, $result.PersistentBuffer)
                [NativeArena]::W64($pb, 8, 0)
                [NativeArena]::W64($pb, 16, $execProps.PersistentBytes)
                $pbd = $arena.Alloc(16)
                [NativeArena]::W32($pbd, 0, [uint]1)
                [NativeArena]::WP($pbd, 8, $pb)
                if ($this.Ctx.Binder.IsCompiled) {
                    [NativeInterop]::Call_V_PP([NativeBinder]::VtableSlot($result.BindingTable, 11), $result.BindingTable, $pbd)
                } else {
                    $null = $this.Ctx.Binder.CallCom($result.BindingTable, 11, [void], [Type[]]@([IntPtr]), [object[]]@($pbd))
                }
            }
            if ($execProps.TemporaryBytes -gt 0) {
                $tb = $arena.Alloc(24)
                [NativeArena]::WP($tb, 0, $result.TemporaryBuffer)
                [NativeArena]::W64($tb, 8, 0)
                [NativeArena]::W64($tb, 16, $execProps.TemporaryBytes)
                $tbd = $arena.Alloc(16)
                [NativeArena]::W32($tbd, 0, [uint]1)
                [NativeArena]::WP($tbd, 8, $tb)
                if ($this.Ctx.Binder.IsCompiled) {
                    [NativeInterop]::Call_V_PP([NativeBinder]::VtableSlot($result.BindingTable, 10), $result.BindingTable, $tbd)
                } else {
                    $null = $this.Ctx.Binder.CallCom($result.BindingTable, 10, [void], [Type[]]@([IntPtr]), [object[]]@($tbd))
                }
            }

            return $result
        } finally {
            for ($i = $ops.Length - 1; $i -ge 0; $i--) {
                if ($ops[$i] -ne [IntPtr]::Zero) { $null = $this.Ctx.Binder.ReleaseCom($ops[$i]) }
            }
        }
    }
}
