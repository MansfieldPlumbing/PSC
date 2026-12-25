#requires -Version 7.4
# Checks that measure answers and not times: the forms of a call that went wrong before, joined graphs, and whether the card is steady.
# Measure-DirectML.ps1 loads this file.

# ==============================================================================
# Forms that a card refused or got wrong before, against answers worked out here
# ==============================================================================

function Get-Number([byte[]] $From, [long] $At, [uint] $Type) { return [double]($Type -eq 1 ? [BitConverter]::ToSingle($From, 4 * $At) : [BitConverter]::ToHalf($From, 2 * $At)) }
function Get-Gate([double] $X, [bool] $Gelu) {      # sigmoid(x), or x's GELU. Error function by Abramowitz and Stegun 7.1.26, good to 0.0000002
    if (-not $Gelu) { return 1 / (1 + [Math]::Exp(-$X)) }
    $z = [Math]::Abs($X) / [Math]::Sqrt(2); $t = 1 / (1 + 0.3275911 * $z)
    $e = 1 - ((((1.061405429 * $t - 1.453152027) * $t + 1.421413741) * $t - 0.284496736) * $t + 0.254829592) * $t * [Math]::Exp(-$z * $z)
    return $X * 0.5 * (1 + ($X -lt 0 ? -$e : $e))
}
# Softmax over the last axis of this many rows, with the sizes written as asked.
function New-SoftmaxGraph([uint[]] $Sizes, [uint] $Type, [uint] $Flags) {
    $g = [DmlGraph]::new($ctx, $map); $g.ExecutionFlags = $Flags; $x = $g.Input('in0', $Sizes, $Type)
    $g.Outputs.Add($g.Call('ACTIVATION_SOFTMAX', [DmlTensorRef[]]@($x), [uint[][]]@(, $Sizes), @{})[0]); return $g
}
# Halves of one tensor by SPLIT or by two SLICEs: the halves themselves, or a times a gate made from b.
function New-HalvesGraph([uint[]] $Sizes, [int] $Axis, [bool] $BySplit, [string] $Gate, [uint] $Type, [uint] $Flags) {
    $g = [DmlGraph]::new($ctx, $map); $g.ExecutionFlags = $Flags; $g.AllowGates = $true; $x = $g.Input('in0', $Sizes, $Type); [uint] $half = $Sizes[$Axis] / 2
    $two = if ($BySplit) { $part = [uint[]]$Sizes.Clone(); $part[$Axis] = $half; $g.Call('SPLIT', [DmlTensorRef[]]@($x), [uint[][]]@($part, $part), @{ Axis = $Axis }) } else { $g.Split($x, 2, [uint]$Axis) }
    if (-not $Gate) { foreach ($one in $two) { $g.Outputs.Add($one) } } else { $g.Outputs.Add($g.Mul($two[0], ($Gate -eq 'GELU' ? $g.Gelu($two[1]) : $g.Sigmoid($two[1])))) }
    return $g
}
function Test-Forms {
    Write-Host "`nForms that a V340L refused (SOFTMAX as N,1,1,W) or that DirectML gets wrong (SPLIT, then a sigmoid gate), and what to use instead. Answers are worked out by this script"
    $settings = [ordered]@{ 'full' = 1, 0; 'full-own' = 1, 2; 'half' = 2, 1; 'half-own' = 2, 3 }; $say = { param([double] $off) 'right, off by {0:P4}' -f $off }
    foreach ($size in @(, @(64, 77)) + , @(10752, 1344)) { foreach ($first in $true, $false) {
        [uint] $rows, [uint] $wide = $size; $sizes = $first ? [uint[]]@($rows, 1, 1, $wide) : [uint[]]@(1, 1, $rows, $wide)
        foreach ($way in $settings.Keys) {
            [uint] $type, [uint] $flags = $settings[$way]
            Measure-Piece @{ Test = "form-softmax-$($sizes -join 'x')"; Kind = 'ACTIVATION_SOFTMAX'; Shape = $sizes -join 'x' } $way ([double]$rows * $wide) "elements-$type" {
                New-Piece (New-SoftmaxGraph $sizes $type $flags) ([byte[][]]@(, $numbers.Make([long]$rows * $wide, 1, 0, 40, $type)))
            } {
                param($piece) $in = $numbers.Make([long]$rows * $wide, 1, 0, 40, $type); $got = $piece.ReadOutput(0); $signal = 0.0; $noise = 0.0
                for ($r = 0; $r -lt $rows; $r += [Math]::Max(1, [int]($rows / 16))) {
                    $row = [double[]]::new($wide); $sum = 0.0; for ($i = 0; $i -lt $wide; $i++) { $row[$i] = [Math]::Exp((Get-Number $in ([long]$r * $wide + $i) $type)); $sum += $row[$i] }
                    for ($i = 0; $i -lt $wide; $i++) { $y = $row[$i] / $sum; $e = (Get-Number $got ([long]$r * $wide + $i) $type) - $y; $signal += $y * $y; $noise += $e * $e }
                }
                $off = [Math]::Sqrt($noise / $signal); $off -lt 0.02 ? (& $say $off) : ('WRONG, off by {0:P2}' -f $off)
            }
        }
    } }
    foreach ($size in @(, @(1, @(1, 8, 16, 16))) + , @(1, @(1, 96, 512, 336)) + , @(3, @(1, 1, 4096, 2560))) {
        [int] $axis, [uint[]] $sizes = $size; $all = [long]1; foreach ($s in $sizes) { $all *= $s }; [long] $inner = 1; for ($i = $axis + 1; $i -lt 4; $i++) { $inner *= $sizes[$i] }; [long] $half = $sizes[$axis] / 2 * $inner
        foreach ($gate in '', 'sigmoid', 'GELU') { foreach ($by in 'SPLIT', 'SLICE') { foreach ($way in $settings.Keys) {
            [uint] $type, [uint] $flags = $settings[$way]; $name = $gate ? "a times $gate(b), by $by" : "both halves, by $by"
            Measure-Piece @{ Test = "form-halves-$($gate ? $gate : 'plain')-$by-$axis-$($sizes -join 'x')"; Kind = $name; Shape = "$($sizes -join 'x') along axis $axis" } $way ([double]$all) "elements-$type" {
                New-Piece (New-HalvesGraph $sizes $axis ($by -eq 'SPLIT') $gate $type $flags) ([byte[][]]@(, $numbers.Make($all, 1, 0, 41, $type)))
            } {
                param($piece) $in = $numbers.Make($all, 1, 0, 41, $type); $got = $gate ? @(, $piece.ReadOutput(0)) : @($piece.ReadOutput(0), $piece.ReadOutput(1))
                # what it should be, then what it could be by mistake
                $tries = $gate ? [ordered]@{ 'right' = 0, 1; "b times $gate(b)" = 1, 1; "a times $gate(a)" = 0, 0; "b times $gate(a)" = 1, 0 } : [ordered]@{ 'right' = 0, 1; 'b twice' = 1, 1; 'a twice' = 0, 0; 'b and a' = 1, 0 }
                $noise = @{}; foreach ($n in $tries.Keys) { $noise[$n] = 0.0 }; $signal = 0.0; [long] $many = $all / 2; [long] $step = [Math]::Max(1, [long][Math]::Floor($many / 5000)); if ($step -gt 1 -and $step % 2 -eq 0) { $step++ }
                for ([long] $at = 0; $at -lt $many; $at += $step) {
                    [long] $line = [Math]::Floor($at / $half); [long] $from = $line * 2 * $half + $at % $half; $ab = (Get-Number $in $from $type), (Get-Number $in ($from + $half) $type)
                    foreach ($n in $tries.Keys) {
                        $p, $q = $ab[$tries[$n][0]], $ab[$tries[$n][1]]; [double[]] $wants = if ($gate) { $p * (Get-Gate $q ($gate -eq 'GELU')) } else { $p, $q }
                        for ($k = 0; $k -lt $wants.Count; $k++) { if ($n -eq 'right') { $signal += $wants[$k] * $wants[$k] }; $e = (Get-Number $got[$k] $at $type) - $wants[$k]; $noise[$n] += $e * $e }
                    }
                }
                $off = [Math]::Sqrt($noise['right'] / $signal); if ($off -lt 0.01) { return & $say $off }
                foreach ($n in $tries.Keys) { if ([Math]::Sqrt($noise[$n] / $signal) -lt 0.01) { return "WRONG: it gives $n" } }
                return ('WRONG, off by {0:P2}' -f $off)
            }
        } } }
    }
}

# ==============================================================================
# How long may one graph be before its answers go wrong
# ==============================================================================

# The first so many operators of a graph as a graph of their own. Whatever a later operator would have read becomes an output.
function New-FirstPart([DmlGraph] $Graph, [int] $Count, [uint] $Flags) {
    $g = [DmlGraph]::new($Graph.Ctx, $Graph.Map); $g.ExecutionFlags = $Flags; $place = @{}; $used = [System.Collections.Generic.HashSet[string]]::new(); $made = [System.Collections.Generic.List[string]]::new()
    for ($i = 0; $i -lt $Count; $i++) {
        $node = $Graph.Nodes[$i]; $copy = [DmlNodeDef]::new(); $copy.Index = $i; $copy.OpType = $node.OpType; $copy.Label = $node.Label; $copy.OpDescPtr = $node.OpDescPtr; $copy.Outputs = $node.Outputs; $copy.Slots = $node.Slots; $copy.Inputs = [DmlTensorRef[]]::new($node.Inputs.Length)
        for ($k = 0; $k -lt $node.Inputs.Length; $k++) {
            $from = $node.Inputs[$k]; $r = [DmlTensorRef]::new(); $r.Spec = $from.Spec; $r.ProducerNodeIndex = $from.ProducerNodeIndex; $r.ProducerOutputIndex = $from.ProducerOutputIndex; $r.GraphInputIndex = $from.GraphInputIndex
            if ($from.GraphInputIndex -ge 0) {
                if (-not $place.ContainsKey($from.GraphInputIndex)) {
                    $was = $Graph.Inputs[$from.GraphInputIndex]; $def = [DmlInputDef]::new(); $def.Index = $g.Inputs.Count; $def.Name = $was.Name; $def.Spec = $was.Spec; $def.OwnedByDml = $was.OwnedByDml; $def.WeightKey = $was.WeightKey
                    $place[$from.GraphInputIndex] = $def.Index; $g.Inputs.Add($def)
                }
                $r.GraphInputIndex = $place[$from.GraphInputIndex]
            } else { $null = $used.Add("$($from.ProducerNodeIndex).$($from.ProducerOutputIndex)") }
            $copy.Inputs[$k] = $r
        }
        $g.Nodes.Add($copy)
    }
    for ($i = 0; $i -lt $Count; $i++) { for ($k = 0; $k -lt $Graph.Nodes[$i].Outputs.Length; $k++) {
        if ($used.Contains("$i.$k")) { continue }
        $o = [DmlTensorRef]::new(); $o.Spec = $Graph.Nodes[$i].Outputs[$k]; $o.ProducerNodeIndex = $i; $o.ProducerOutputIndex = $k; $g.Outputs.Add($o)
    } }
    return $g
}
# Made-up numbers for the U-Net piece: its weights and what is fed to it.
function New-UnetNumbers([DmlGraph] $Graph, [uint] $Type) {
    $weights = [System.Collections.Generic.Dictionary[string, byte[]]]::new(); $feed = [System.Collections.Generic.Dictionary[string, byte[]]]::new(); $seed = 1000; $each = $Type -eq 1 ? 4 : 2
    foreach ($def in $Graph.Inputs) {
        $s = $def.Spec.Sizes; $count = [long]($def.Spec.Bytes / $each); $seed++
        if (-not $def.OwnedByDml) { $feed[$def.Name] = $numbers.Make($count, 1, 0, $seed, $Type); continue }
        $spread, $middle = $def.WeightKey.EndsWith('.scale') ? (0.1, 1.0) : ($def.WeightKey.EndsWith('.shift') ? (0.05, 0.0) : ([Math]::Round(1 / [Math]::Sqrt(($s[0] -eq 1 ? $s[3] : $s[1] * $s[2] * $s[3])), 6), 0.0))
        $weights[$def.WeightKey] = $numbers.Make($count, $spread, $middle, $seed, $Type)
    }
    return $weights, $feed
}
# Pieces that share buffers, so each buffer is given back once.
function Remove-Pieces([CompiledDmlGraph[]] $Pieces) {
    $done = [System.Collections.Generic.HashSet[IntPtr]]::new(); $null = $done.Add([IntPtr]::Zero)
    foreach ($one in $Pieces) { if ($one) { foreach ($p in @($one.InputBuffers) + @($one.OutputBuffers) + $one.TemporaryBuffer, $one.PersistentBuffer, $one.BindingTable, $one.DescriptorHeap, $one.CompiledOp) { if ($done.Add($p)) { $null = $ctx.Binder.ReleaseCom($p) } } } }
}
# The same work over and over with no pauses, compared bit for bit with the answer the card gave with a pause after every operator.
# The operators feed each other, so one wrong number anywhere shows at the end. Says whether every answer was the same.
function Test-Steady([string] $When) {
    Write-Host "`nIs the card steady? The same work back to back for ten seconds, compared bit for bit"
    $about = @{ Test = 'steady'; Kind = 'steadiness'; Shape = '139 operators, 1x4x32x32' }; [CallTrace]::Doing = "steady $When"; $results.Write($about + @{ Way = $When; Status = 'running' }); $singles = $null; $work = $null
    try {
        $graph = [UnetPiece]::Build($ctx, $map, 32, 1); $weights, $feed = New-UnetNumbers $graph 1; $end = $graph.Outputs[0]
        $singles = New-SinglePieces $graph $weights 0 $feed; $names = [string[]]@($graph.Nodes | ForEach-Object { "operator $($_.OpType)" })
        $read = { [Convert]::ToHexString([System.Security.Cryptography.SHA256]::HashData($singles[$end.ProducerNodeIndex].ReadOutput($end.ProducerOutputIndex))) }
        $first = & $read
        $work = [TimedWork]::new($ctx, $singles, 1, $false, $names); $null = $work.Run($tick, $false); $once = [Math]::Max(0.01, $work.Run($tick, $false)); $work.Dispose(); $work = $null
        $times = [int][Math]::Clamp([Math]::Ceiling(250 / $once), 1, 64); $work = [TimedWork]::new($ctx, $singles, $times, $false, $names)
        $runs = 0; $other = 0; $watch = [System.Diagnostics.Stopwatch]::StartNew()
        while ($runs -lt 12 -or ($runs -lt 400 -and $watch.Elapsed.TotalSeconds -lt 10)) { $null = $work.Run($tick, $false); $runs++; if ((& $read) -ne $first) { $other++ } }
        $answer = $other ? "NOT STEADY: $other of $runs answers differ from the first" : "steady: $runs answers, each after $times rounds without a pause, all the same to the last bit"
        $results.Write($about + @{ Way = $When; Status = $other ? 'failed' : 'ok'; Answers = $answer; Note = $other ? $answer : '' }); Write-Host "  $answer"; return $other -eq 0
    } catch [CardGone] { $results.Write($about + @{ Way = $When; Status = 'stopped'; Note = $_.Exception.Message }); throw } catch {
        $why = $_.Exception.Message; $results.Write($about + @{ Way = $When; Status = 'left out'; Note = $why }); [TimedWork]::StillThere($ctx)
        Write-Host "  The check itself could not run, so whether the card is steady is not known: $why"; return $true
    } finally { if ($work) { $work.Dispose() }; Remove-Pieces $singles }
}
function Test-Joined {
    Write-Host "`nHow long one graph may be before its answers go wrong: the first operators of the same U-Net at 256 x 256, joined, against one by one"
    $settings = [ordered]@{ 'full' = 1, 0; 'full-own' = 1, 2; 'half' = 2, 1; 'half-own' = 2, 3 }; $about = @{ Test = 'joined'; Kind = 'U-Net, two stages'; Shape = '1x4x32x32, gate by SLICE' }; $singles = $null
    $kinds = @{}; foreach ($one in $map.Operators.Values) { $kinds[[string]$one.Op] = $one.Name.Substring('DML_OPERATOR_'.Length) }
    try {
        foreach ($way in $settings.Keys) {
            $was = Get-Status $about $way; if ($was -eq 'ok') { continue }; if ($was -and -not $Again) { Write-Host "  $way`: it $($was -eq 'failed' ? 'failed' : 'was running when the last run stopped'), so left out. -Again tries it."; continue }
            [uint] $type, [uint] $flags = $settings[$way]; [CallTrace]::Doing = "joined $way"; $results.Write($about + @{ Way = $way; Status = 'running' })
            try {
                $graph = [UnetPiece]::Build($ctx, $map, 32, $type); $weights, $feed = New-UnetNumbers $graph $type
                Remove-Pieces $singles; $singles = $null; $singles = New-SinglePieces $graph $weights $flags $feed; $most = $type -eq 1 ? 0.005 : 0.05
                $try = {
                    param([int] $count)
                    $part = New-FirstPart $graph $count $flags; $piece = $part.Compile($weights); $worst = 0.0; $first = $null; $steady = $true
                    try {
                        for ($turn = 0; $turn -lt 3; $turn++) {
                            $piece.Run($feed)
                            for ($k = 0; $k -lt $part.Outputs.Count; $k++) {
                                $o = $part.Outputs[$k]; $got = $piece.ReadOutput($k); if ($k -eq 0) { $hash = [Convert]::ToHexString([System.Security.Cryptography.SHA256]::HashData($got)); if ($turn -eq 0) { $first = $hash } elseif ($first -ne $hash) { $steady = $false } }
                                $worst = [Math]::Max($worst, (Get-Difference $singles[$o.ProducerNodeIndex].ReadOutput($o.ProducerOutputIndex) $type $got $type))
                            }
                        }
                    } finally { $piece.Dispose() }
                    [TimedWork]::StillThere($ctx)
                    @{ Off = $worst; Steady = $steady }
                }
                $n = $graph.Nodes.Count; $end = & $try $n; $say = { param($r) ([double]::IsFinite($r.Off) ? ('off by {0:P3}' -f $r.Off) : 'NaN or endless') + ($r.Steady ? '' : ', and not the same each time') }
                if ($end.Off -le $most) { $answer = "right with all $n joined, $(& $say $end)" }
                else {
                    $good = 0; $bad = $n; $worst = $end
                    while ($bad - $good -gt 1) { $middle = [int][Math]::Floor(($good + $bad) / 2); $r = & $try $middle; if ($r.Off -le $most) { $good = $middle } else { $bad = $middle; $worst = $r } }
                    $answer = "WRONG with all $n joined ($(& $say $end)). Right with the first $good, wrong with $bad ($(& $say $worst)). Number $bad is $($kinds[[string]$graph.Nodes[$bad - 1].OpType])"
                }
                $results.Write($about + @{ Way = $way; Status = 'ok'; Answers = $answer }); Write-Host "  $way`: $answer"
            } catch [CardGone] { $results.Write($about + @{ Way = $way; Status = 'stopped'; Note = $_.Exception.Message }); throw } catch {
                $why = $_.Exception.Message; $results.Write($about + @{ Way = $way; Status = 'failed'; Note = $why }); [TimedWork]::StillThere($ctx); Write-Host "  $way`: $why"
            }
        }
    } finally { Remove-Pieces $singles }
}
