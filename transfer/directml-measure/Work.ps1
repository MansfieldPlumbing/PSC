#requires -Version 7.4
# Pieces of work for a card, timed by its own clock, and the results file. Measure-DirectML.ps1 loads this file.

# Made-up numbers, the same every time, and the same in 16 and in 32 bits. A short run of them is repeated, starting somewhere else each time.
class MadeUpNumbers {
    [float[]] $Bell = [float[]]::new(16381)
    [System.Collections.Generic.Dictionary[string, byte[]]] $Pools = [System.Collections.Generic.Dictionary[string, byte[]]]::new()
    MadeUpNumbers() {
        $dice = [Random]::new(340)
        for ($i = 0; $i -lt $this.Bell.Length; $i++) { $this.Bell[$i] = [Math]::Sqrt(-2 * [Math]::Log(1 - $dice.NextDouble())) * [Math]::Cos(2 * [Math]::PI * $dice.NextDouble()) }
    }
    [byte[]] Make([long] $count, [double] $spread, [double] $middle, [int] $seed, [uint] $type) {
        $wide = $type -eq 1 ? 4 : 2; $key = "$spread $middle $type"
        if (-not $this.Pools.ContainsKey($key)) {
            $b = [byte[]]::new($wide * $this.Bell.Length)
            for ($i = 0; $i -lt $this.Bell.Length; $i++) {
                $v = [Half]($middle + $spread * $this.Bell[$i])
                $one = $wide -eq 4 ? [BitConverter]::GetBytes([float]$v) : [BitConverter]::GetBytes($v)
                for ($k = 0; $k -lt $wide; $k++) { $b[$wide * $i + $k] = $one[$k] }
            }
            $this.Pools[$key] = $b
        }
        $pool = $this.Pools[$key]; $o = [byte[]]::new(($count * $wide + 3) -band -4L); $at = 0L; $dice = [Random]::new($seed)
        while ($at -lt $count * $wide) {
            $from = $wide * $dice.Next(0, $this.Bell.Length / 2)
            $n = [Math]::Min($pool.Length - $from, $count * $wide - $at)
            [Array]::Copy($pool, $from, $o, $at, $n); $at += $n
        }
        return $o
    }
}

# One operator as a model really calls it, from cases.csv.
class OperatorCase {
    [string] $Id; [uint] $Op; [string] $Kind; [uint] $Type; [string[]] $Roles; [string] $Holds
    [uint[][]] $In; [uint[][]] $Strides; [uint[][]] $Out; [hashtable] $Settings = @{}; [int] $Count; [double] $Macs; [string] $Model
    static [uint[]] Sizes([string] $text) { if (-not $text) { return $null }; return [uint[]]$text.Split('x') }
    static [OperatorCase] Read($row, [int] $number) {
        $c = [OperatorCase]::new(); $c.Id = '{0:D2}' -f $number; $c.Op = $row.Op; $c.Kind = $row.Kind; $c.Type = $row.Type; $c.Roles = $row.Role.Split(' '); $c.Holds = $row.Holds
        $c.In = @($row.In.Split(' ') | ForEach-Object { , [OperatorCase]::Sizes($_) }); $c.Out = @($row.Out.Split(' ') | ForEach-Object { , [OperatorCase]::Sizes($_) })
        $s = $row.Strides.Split(' '); $c.Strides = [uint[][]]::new($c.In.Length); for ($i = 0; $i -lt $c.In.Length; $i++) { if ($i -lt $s.Length) { $c.Strides[$i] = [OperatorCase]::Sizes($s[$i]) } }
        foreach ($one in $row.Settings.Split(';', [StringSplitOptions]::RemoveEmptyEntries)) { $pair = $one.Split('='); $c.Settings[$pair[0]] = $pair[1].Contains(',') ? $pair[1].Split(',') : $pair[1] }
        $c.Count = $row.Count; $c.Macs = $row.Macs; $c.Model = $row.Model
        return $c
    }
    [string] Shape() { return (@($this.In | ForEach-Object { $_ -join 'x' }) -join ' ') + ' to ' + (@($this.Out | ForEach-Object { $_ -join 'x' }) -join ' ') }
    [double] Elements() { $most = 0.0; foreach ($t in @($this.In) + @($this.Out)) { $n = 1.0; foreach ($d in $t) { $n *= $d }; $most = [Math]::Max($most, $n) }; return $most }

    # The numbers for one input, in the type asked for.
    [byte[]] Numbers([int] $k, [MadeUpNumbers] $numbers, [DmlTensorSpec] $spec) {
        if ($spec.DataType -eq 3) {      # row numbers for GATHER
            $o = [byte[]]::new($spec.Bytes); $dice = [Random]::new(7); $rows = [int]$this.In[0][[int]$this.Settings['Axis']]
            for ($i = 0; $i -lt $o.Length; $i += 4) { [BitConverter]::GetBytes([uint]$dice.Next(0, $rows)).CopyTo($o, $i) }
            return $o
        }
        $spread = 1.0; $middle = 0.0
        if ($this.Op -eq 10 -and $k -eq 1) { $spread = 0.2; $middle = 2 }                      # nothing near zero to divide by
        if ($this.Op -eq 29) { $spread = 0.2; $middle = 1 }                                   # nothing below zero for a square root
        if ($this.Op -eq 53 -and $k -eq 1) { $spread = [Math]::Round(1 / [Math]::Sqrt([double]$this.In[1][1] * $this.In[1][2] * $this.In[1][3]), 6) }
        if ($this.Op -eq 54 -and $k -eq 1 -and $this.Holds[1] -eq 'w') { $spread = [Math]::Round(1 / [Math]::Sqrt([double]$this.In[1][3]), 6) }
        return $numbers.Make([long]($spec.Bytes / ($spec.DataType -eq 1 ? 4 : 2)), $spread, $middle, 100 + $k, $spec.DataType)
    }

    # A graph of this one operator, every output of it kept.
    [DmlGraph] Graph([D3D12Context] $ctx, [DmlMap] $map, [uint] $type, [uint] $flags) {
        $g = [DmlGraph]::new($ctx, $map); $g.ExecutionFlags = $flags; $g.Label = $this.Kind; $inputs = [System.Collections.Generic.List[DmlTensorRef]]::new(); $k = 0
        foreach ($f in $map.Fields[[int]$this.Op]) {
            if ($f.Role -ne 'Input') { continue }; if ($f.Kind -eq 'Tensor' -and $this.Roles -notcontains $f.Field) { $inputs.Add($null); continue }
            do {
                $t = $f.Field -eq 'IndicesTensor' ? 3 : $type; $x = $this.Holds[$k] -eq 'w' ? $g.Weight("in$k", $this.In[$k], $t) : $g.Input("in$k", $this.In[$k], $t)
                if ($this.Strides[$k]) { $g.Inputs[$k].Spec = [DmlGraph]::MakeSpec($t, $x.Spec.Flags, $this.In[$k], $this.Strides[$k]); $x.Spec = $g.Inputs[$k].Spec }
                $inputs.Add($x); $k++
            } while ($f.Kind -eq 'Tensors' -and $k -lt $this.In.Length)
        }
        $given = $this.Settings.Clone(); foreach ($f in $map.Fields[[int]$this.Op]) { if ($f.CountField) { $given.Remove($f.CountField) } }
        foreach ($o in $g.Call($this.Kind, $inputs.ToArray(), $this.Out, $given, $type)) { $g.Outputs.Add($o) }
        return $g
    }
}

# One closed command list, ready to hand to the card again and again.
class ReadyList {
    [D3D12Context] $Ctx; [IntPtr] $Allocator; [IntPtr] $List; [NativeBinder] $Binder
    ReadyList([D3D12Context] $ctx) {
        $this.Ctx = $ctx; $this.Binder = $ctx.Binder; $a = $ctx.Arena; $P = [IntPtr]; $U = [uint]; $out = $a.Alloc(8)
        [NativeArena]::CheckHr([int]$ctx.Binder.CallCom($ctx.D3DDevice, 9, [int], [Type[]]@($U, $P, $P), [object[]]@([uint]0, $a.Guid('6102dee4-af59-4b09-b999-b44d73f09b24'), $out)), 'CreateCommandAllocator')
        $this.Allocator = [NativeArena]::RP($out, 0)
        [NativeArena]::CheckHr([int]$ctx.Binder.CallCom($ctx.D3DDevice, 12, [int], [Type[]]@($U, $U, $P, $P, $P, $P), [object[]]@([uint]0, [uint]0, $this.Allocator, [IntPtr]::Zero, $a.Guid('5b160d0f-ac1b-4185-8ba8-b3ae42a5a455'), $out)), 'CreateCommandList')
        $this.List = [NativeArena]::RP($out, 0)
    }
    [void] Tell([int] $slot, [Type[]] $types, [object[]] $values) { $null = $this.Binder.CallCom($this.List, $slot, [void], $types, $values) }
    [void] Clock([IntPtr] $clock, [int] $index) { $this.Tell(53, [Type[]]@([IntPtr], [int], [uint]), [object[]]@($clock, 2, [uint]$index)) }
    [void] SaveClock([IntPtr] $clock, [int] $first, [int] $count, [IntPtr] $to) {
        $this.Tell(54, [Type[]]@([IntPtr], [int], [uint], [uint], [IntPtr], [ulong]), [object[]]@($clock, 2, [uint]$first, [uint]$count, $to, [ulong](8 * $first)))
    }
    [void] Mark([string] $name) {          # a named event, for PIX. 0 says that the name is Unicode
        $text = [System.Text.Encoding]::Unicode.GetBytes("$name`0"); $p = $this.Ctx.Arena.Alloc($text.Length); [System.Runtime.InteropServices.Marshal]::Copy($text, 0, $p, $text.Length)
        $this.Tell(57, [Type[]]@([uint], [IntPtr], [uint]), [object[]]@([uint]0, $p, [uint]$text.Length))
    }
    [void] EndMark() { $this.Tell(58, [Type[]]@(), [object[]]@()) }
    [void] Work([CompiledDmlGraph] $piece) {
        if ($null -eq $piece) { return }              # an empty list, to see what handing over costs
        $own = $this.Ctx.CommandList; $this.Ctx.CommandList = $this.List
        $this.Ctx.SetDescriptorHeaps($piece.DescriptorHeap)
        $this.Ctx.RecordDispatch($piece.CompiledOp, $piece.BindingTable)
        $this.Ctx.UavBarrier([IntPtr]::Zero)          # the next piece waits for everything this one wrote
        $this.Ctx.CommandList = $own
    }
    [void] Finish() { [NativeArena]::CheckHr([int]$this.Binder.CallCom($this.List, 9, [int], [Type[]]@(), [object[]]@()), 'Close') }
    [void] Dispose() { $null = $this.Binder.ReleaseCom($this.List); $null = $this.Binder.ReleaseCom($this.Allocator) }
}

class CardGone : System.Exception { CardGone([string] $text) : base($text) { } }

# Some pieces of work in a row, recorded once, with the card's clock read before the first and after the last of each list.
class TimedWork {
    [D3D12Context] $Ctx; [ReadyList[]] $Lists; [IntPtr] $Clock; [IntPtr] $Readings; [IntPtr] $Pointers; [int] $Times
    [System.Collections.Generic.List[double]] $Card = [System.Collections.Generic.List[double]]::new()
    [System.Collections.Generic.List[double]] $Wall = [System.Collections.Generic.List[double]]::new()

    # Apart: a list for each piece, handed over and waited for one by one. Otherwise all pieces in one list, that many times over.
    TimedWork([D3D12Context] $ctx, [CompiledDmlGraph[]] $pieces, [int] $times, [bool] $apart, [string[]] $names) {
        $this.Ctx = $ctx; $this.Times = $times; $a = $ctx.Arena; $n = $apart ? $pieces.Length : 1
        $d = $a.Alloc(12); [NativeArena]::W32($d, 0, 1); [NativeArena]::W32($d, 4, [uint](2 * $n)); $out = $a.Alloc(8)
        [NativeArena]::CheckHr([int]$ctx.Binder.CallCom($ctx.D3DDevice, 39, [int], [Type[]]@([IntPtr], [IntPtr], [IntPtr]), [object[]]@($d, $a.Guid('0d9658ae-ed45-469e-a61d-970ec583cab4'), $out)), 'CreateQueryHeap')
        $this.Clock = [NativeArena]::RP($out, 0); $this.Readings = $ctx.CreateBuffer([ulong](16 * $n), [uint]3, [uint]0, [uint]0x400)
        $this.Lists = [ReadyList[]]::new($n); $this.Pointers = $a.Alloc(8 * $n)
        for ($k = 0; $k -lt $n; $k++) {
            $l = [ReadyList]::new($ctx); $this.Lists[$k] = $l
            $l.Clock($this.Clock, 2 * $k)
            for ($t = 0; $t -lt $times; $t++) {
                for ($p = $apart ? $k : 0; $p -lt ($apart ? $k + 1 : $pieces.Length); $p++) {
                    if ([CallTrace]::On) { $l.Mark($names[[Math]::Min($p, $names.Length - 1)]) }
                    $l.Work($pieces[$p])
                    if ([CallTrace]::On) { $l.EndMark() }
                }
            }
            $l.Clock($this.Clock, 2 * $k + 1); $l.SaveClock($this.Clock, 2 * $k, 2, $this.Readings); $l.Finish()
            [NativeArena]::WP($this.Pointers, 8 * $k, $l.List)
        }
    }
    [double] Run([double] $tick, [bool] $keep) {
        $c = $this.Ctx; $b = $c.Binder; $P = [IntPtr]; $watch = [System.Diagnostics.Stopwatch]::StartNew()
        for ($k = 0; $k -lt $this.Lists.Length; $k++) {
            $null = $b.CallCom($c.Queue, 10, [void], [Type[]]@([uint], $P), [object[]]@([uint]1, [IntPtr]::Add($this.Pointers, 8 * $k)))
            $target = ++$c.FenceValue
            [NativeArena]::CheckHr([int]$b.CallCom($c.Queue, 14, [int], [Type[]]@($P, [ulong]), [object[]]@($c.Fence, $target)), 'Signal')
            if ([ulong]$b.CallCom($c.Fence, 8, [ulong], [Type[]]@(), [object[]]@()) -lt $target) {
                [NativeArena]::CheckHr([int]$b.CallCom($c.Fence, 9, [int], [Type[]]@([ulong], $P), [object[]]@($target, $c.FenceEvent)), 'SetEventOnCompletion')
                if ($b.WaitForSingleObject($c.FenceEvent, [uint]30000) -ne 0) { throw [CardGone]::new('the card did not answer for 30 seconds') }
            }
        }
        $ms = $watch.Elapsed.TotalMilliseconds; [TimedWork]::StillThere($c)
        $raw = [byte[]]::new(16 * $this.Lists.Length); $c.ReadReadbackBuffer($this.Readings, $raw); $sum = 0.0
        for ($k = 0; $k -lt $this.Lists.Length; $k++) { $sum += 1000.0 * ([BitConverter]::ToInt64($raw, 16 * $k + 8) - [BitConverter]::ToInt64($raw, 16 * $k)) / $tick }
        if ($keep) { $this.Card.Add($sum / $this.Times); $this.Wall.Add($ms / $this.Times) }
        return $sum
    }
    static [void] StillThere([D3D12Context] $c) {
        $gone = [int]$c.Binder.CallCom($c.D3DDevice, 37, [int], [Type[]]@(), [object[]]@())
        if ($gone -ge 0) { return }
        $code = [NativeArena]::HResultHex($gone)
        $why = switch ($code) { '0x887A0005' { 'it was removed' } '0x887A0006' { 'one piece of work ran too long for Windows' } '0x887A0007' { 'it was reset, by this or another program' } '0x887A0020' { "its driver had an error of its own" } default { 'no reason given' } }
        throw [CardGone]::new("the card stopped answering: $why ($code)")
    }
    [void] Dispose() { foreach ($l in $this.Lists) { $l.Dispose() }; $null = $this.Ctx.Binder.ReleaseCom($this.Clock); $null = $this.Ctx.Binder.ReleaseCom($this.Readings) }
}

# One line of the results.
class ResultRow { [string] $Test; [string] $Way; [string] $Status; [string] $Milliseconds; [string] $Fastest; [string] $Slowest; [string] $ByClock; [string] $Repeats; [string] $GigaMacs; [string] $Temporary; [string] $Persistent; [string] $Descriptors; [string] $Answers; [string] $Kind; [string] $Shape; [string] $Calls; [string] $Note; [string] $When; }

# The results file. Every line is on disk before the next piece of work starts.
class ResultFile {
    static [string[]] $Columns = 'Test', 'Way', 'Status', 'Milliseconds', 'Fastest', 'Slowest', 'ByClock', 'Repeats', 'GigaMacs', 'Temporary', 'Persistent', 'Descriptors', 'Answers', 'Kind', 'Shape', 'Calls', 'Note', 'When'
    [string] $Path; [System.Collections.Generic.Dictionary[string, ResultRow]] $Last = [System.Collections.Generic.Dictionary[string, ResultRow]]::new()
    ResultFile([string] $path) {
        $this.Path = $path
        if (Test-Path -LiteralPath $path) { foreach ($row in [ResultRow[]]@(Import-Csv -LiteralPath $path)) { $this.Last["$($row.Test)|$($row.Way)"] = $row } }
        else { [System.IO.File]::WriteAllText($path, ([ResultFile]::Columns -join ',') + "`r`n") }
    }
    [string] Status([string] $test, [string] $way) { $row = $null; if ($this.Last.TryGetValue("$test|$way", [ref] $row)) { return $row.Status }; return '' }
    [void] Write([hashtable] $cells) {
        $row = [ResultRow]::new(); $cells['When'] = [DateTime]::Now.ToString('yyyy-MM-dd HH:mm:ss')
        foreach ($c in [ResultFile]::Columns) { $v = $cells[$c]; $row.$c = $v -is [double] ? $v.ToString('G6', [cultureinfo]::InvariantCulture) : "$v" }
        $line = (@(foreach ($c in [ResultFile]::Columns) { '"' + $row.$c.Replace('"', '""').Replace("`r", ' ').Replace("`n", ' ') + '"' }) -join ',') + "`r`n"
        $file = [System.IO.FileStream]::new($this.Path, 'Append', 'Write', 'Read'); $bytes = [System.Text.Encoding]::UTF8.GetBytes($line); $file.Write($bytes, 0, $bytes.Length); $file.Flush($true); $file.Dispose()
        $this.Last["$($row.Test)|$($row.Way)"] = $row
    }
}

# The first two stages of Stable Diffusion 1.5's U-Net: a real mix of 139 operators that feed each other. Its weights are made up.
class UnetPiece {
    static [DmlTensorRef] ResBlock([DmlGraph] $g, [DmlTensorRef] $x, [DmlTensorRef] $time, [string] $p, [uint] $inC, [uint] $outC) {
        $h = $g.Silu($g.GroupNorm($x, 32, "$p.in_norm.scale", "$p.in_norm.shift", 1e-5))
        $h = $g.Conv2d($h, "$p.in_conv.weight", "$p.in_conv.shift", $inC, $outC, 3, 1, 1, 1)
        $emb = $g.Linear($time, "$p.time.weight", "$p.time.shift", 1280, $outC)
        $wide = [DmlTensorRef]::new()
        $wide.Spec = [DmlGraph]::MakeSpec($h.Spec.DataType, 0, $h.Spec.Sizes, [uint[]]@(0, 1, 0, 0))
        $wide.ProducerNodeIndex = $emb.ProducerNodeIndex
        $wide.ProducerOutputIndex = $emb.ProducerOutputIndex
        $h = $g.Add($h, $wide)
        $h = $g.Silu($g.GroupNorm($h, 32, "$p.out_norm.scale", "$p.out_norm.shift", 1e-5))
        $h = $g.Conv2d($h, "$p.out_conv.weight", "$p.out_conv.shift", $outC, $outC, 3, 1, 1, 1)
        $skip = if ($inC -ne $outC) { $g.Conv2d($x, "$p.skip.weight", "$p.skip.shift", $inC, $outC, 1, 1, 0, 0) } else { $x }
        return $g.Add($h, $skip)
    }

    static [DmlTensorRef] Attention([DmlGraph] $g, [DmlTensorRef] $q, [DmlTensorRef] $kv, [uint] $heads, [uint] $dim, [uint] $kvDim, [string] $p) {
        [uint] $qLen = $q.Spec.Sizes[2]; [uint] $kvLen = $kv.Spec.Sizes[2]; [uint] $each = $dim / $heads
        $qp = $g.Linear($q, "$p.q.weight", $null, $dim, $dim)
        $kp = $g.Linear($kv, "$p.k.weight", $null, $kvDim, $dim)
        $vp = $g.Linear($kv, "$p.v.weight", $null, $kvDim, $dim)
        $q4 = $g.Permute($qp, [uint[]]@(1, $heads, $qLen, $each), [uint[]]@(($qLen * $dim), $each, $dim, 1))
        $k4 = $g.Permute($kp, [uint[]]@(1, $heads, $kvLen, $each), [uint[]]@(($kvLen * $dim), $each, $dim, 1))
        $v4 = $g.Permute($vp, [uint[]]@(1, $heads, $kvLen, $each), [uint[]]@(($kvLen * $dim), $each, $dim, 1))
        $scores = $g.SoftmaxLast($g.Gemm($q4, $k4, $null, $false, $true, [float](1.0 / [Math]::Sqrt($each)), 0.0))
        $mixed = $g.Gemm($scores, $v4, $null, $false, $false, 1.0, 0.0)
        $joined = $g.Permute($mixed, [uint[]]@(1, $qLen, $heads, $each), [uint[]]@(($qLen * $dim), $each, ($qLen * $each), 1))
        return $g.Linear($g.View($joined, [uint[]]@(1, 1, $qLen, $dim)), "$p.out.weight", "$p.out.shift", $dim, $dim)
    }

    static [DmlTensorRef] Transformer([DmlGraph] $g, [DmlTensorRef] $x, [DmlTensorRef] $text, [string] $p, [uint] $c) {
        $s = $x.Spec.Sizes; [uint] $hw = $s[2] * $s[3]
        $h = $g.GroupNorm($x, 32, "$p.norm.scale", "$p.norm.shift", 1e-6)
        $h = $g.Conv2d($h, "$p.proj_in.weight", "$p.proj_in.shift", $c, $c, 1, 1, 0, 0)
        $h = $g.Permute($h, [uint[]]@(1, 1, $hw, $c), [uint[]]@(($c * $hw), ($c * $hw), 1, $hw))
        $n = $g.LayerNorm($h, "$p.norm1.scale", "$p.norm1.shift", 1e-5)
        $h = $g.Add($h, [UnetPiece]::Attention($g, $n, $n, 8, $c, $c, "$p.self"))
        $n = $g.LayerNorm($h, "$p.norm2.scale", "$p.norm2.shift", 1e-5)
        $h = $g.Add($h, [UnetPiece]::Attention($g, $n, $text, 8, $c, 768, "$p.text"))
        $n = $g.LayerNorm($h, "$p.norm3.scale", "$p.norm3.shift", 1e-5)
        $both = $g.Linear($n, "$p.ff_in.weight", "$p.ff_in.shift", $c, $c * 8); $half = [uint]($c * 4)
        $parts = @($g.Slice($both, 3, 0, $half), $g.Slice($both, 3, $half, $half))
        $h = $g.Add($h, $g.Linear($g.Mul($parts[0], $g.Gelu($parts[1])), "$p.ff_out.weight", "$p.ff_out.shift", $c * 4, $c))
        $h = $g.Permute($h, $s, [uint[]]@(($c * $hw), 1, ($s[3] * $c), $c))
        return $g.Add($x, $g.Conv2d($h, "$p.proj_out.weight", "$p.proj_out.shift", $c, $c, 1, 1, 0, 0))
    }

    static [DmlGraph] Build([D3D12Context] $ctx, [DmlMap] $map, [uint] $size, [uint] $type) {
        $g = [DmlGraph]::new($ctx, $map)
        $x = $g.Input('sample', [uint[]]@(1, 4, $size, $size), $type)
        $t = $g.Input('time', [uint[]]@(1, 1, 1, 320), $type)
        $text = $g.Input('text', [uint[]]@(1, 1, 77, 768), $type)
        $time = $g.Silu($g.Linear($g.Silu($g.Linear($t, 'time.0.weight', 'time.0.shift', 320, 1280)), 'time.2.weight', 'time.2.shift', 1280, 1280))
        $h = $g.Conv2d($x, 'in.0.weight', 'in.0.shift', 4, 320, 3, 1, 1, 1)
        $h = [UnetPiece]::Transformer($g, [UnetPiece]::ResBlock($g, $h, $time, 'in.1.res', 320, 320), $text, 'in.1.attn', 320)
        $h = $g.Conv2d($h, 'in.3.weight', 'in.3.shift', 320, 320, 3, 2, 1, 1)
        $h = [UnetPiece]::Transformer($g, [UnetPiece]::ResBlock($g, $h, $time, 'in.4.res', 320, 640), $text, 'in.4.attn', 640)
        $g.Outputs.Add($h)
        return $g
    }
}

# The same graph as one compiled piece for each operator. Each piece reads what the pieces before it wrote.
function New-SinglePieces([DmlGraph] $Graph, $Weights, [uint] $Flags, [System.Collections.Generic.Dictionary[string, byte[]]] $Feed) {
    $pieces = [CompiledDmlGraph[]]::new($Graph.Nodes.Count); $shared = @{}
    for ($i = 0; $i -lt $pieces.Length; $i++) {
        $node = $Graph.Nodes[$i]
        $g = [DmlGraph]::new($Graph.Ctx, $Graph.Map); $g.ExecutionFlags = $Flags
        $copy = [DmlNodeDef]::new(); $copy.Index = 0; $copy.OpType = $node.OpType; $copy.Label = $node.Label; $copy.OpDescPtr = $node.OpDescPtr; $copy.Outputs = $node.Outputs
        $refs = [DmlTensorRef[]]::new($node.Inputs.Length); $sources = [string[]]::new($node.Inputs.Length)
        for ($k = 0; $k -lt $refs.Length; $k++) {
            $from = $node.Inputs[$k]
            $def = [DmlInputDef]::new(); $def.Index = $k; $def.Spec = $from.Spec; $def.Name = "in$k"
            if ($from.GraphInputIndex -ge 0) {
                $was = $Graph.Inputs[$from.GraphInputIndex]
                $def.OwnedByDml = $was.OwnedByDml; $def.WeightKey = $was.WeightKey
                if (-not $was.OwnedByDml) { $def.Name = $was.Name; $sources[$k] = "input $($was.Name)" }
            } else { $sources[$k] = "$($from.ProducerNodeIndex).$($from.ProducerOutputIndex)" }
            $g.Inputs.Add($def)
            $r = [DmlTensorRef]::new(); $r.Spec = $from.Spec; $r.GraphInputIndex = $k; $refs[$k] = $r
        }
        $copy.Inputs = $refs; $copy.Slots = $node.Slots; $g.Nodes.Add($copy)
        for ($k = 0; $k -lt $node.Outputs.Length; $k++) { $o = [DmlTensorRef]::new(); $o.Spec = $node.Outputs[$k]; $o.ProducerNodeIndex = 0; $o.ProducerOutputIndex = $k; $g.Outputs.Add($o) }
        $piece = $g.Compile($Weights)
        for ($k = 0; $k -lt $sources.Length; $k++) {
            if (-not $sources[$k]) { continue }
            if ($shared.ContainsKey($sources[$k])) { $null = $Graph.Ctx.Binder.ReleaseCom($piece.InputBuffers[$k]); $piece.InputBuffers[$k] = $shared[$sources[$k]] }
            else { $shared[$sources[$k]] = $piece.InputBuffers[$k] }                   # the first to read a model input owns its buffer
        }
        for ($k = 0; $k -lt $node.Outputs.Length; $k++) { $shared["$i.$k"] = $piece.OutputBuffers[$k] }
        $piece.Run($Feed)                                                              # also ties the buffers to the piece for good
        $pieces[$i] = $piece
    }
    return , $pieces
}
