# Bonsai 2.5 27B writing: after the prompt the likeliest token goes back in, until an end token or a limit. PSC compiles it behind Arena.ps1 and Bonsai.Host.ps1.
#
# The libraries are the ones that read a prompt. A call takes 128 rows, of which the first $n are text, and an attention layer wants a multiple of 128 positions before them. So every token runs the unfinished block of 128 again, with one
# more row of text. The attention layers write their chunk of keys and values anew each time. The recurrent layers' states advance with a call, so they are kept from where the block began and put back before each step. A block that is full stays.
# One token costs a whole block (and the front and the end). Every part of a layer looks only backwards, so a short block's rows are a full block's, or within 0.12 % of them (Layers.Fixtures.ps1, Partial).
class BonsaiWriter : BonsaiHost {
    [SharedMemory[]]$Layered; [byte[][]]$Saved; [int]$Committed; [bool]$Held_
    [double]$Ahead; [Collections.Generic.List[int]]$Written
    static [int[]] $Stops = [int[]]@(248044, 248046)
    BonsaiWriter([string]$Folder, [string]$Weights, [HostCalls]$Calls, [Action[string]]$Say) : base($Folder, $Weights, $Calls, $Say) { }
    # the stretches' memory, which the states stand in, is the host's; this keeps hold of each
    [SharedMemory] Stretch([int]$stretch) { [SharedMemory]$m = ([BonsaiHost]$this).Stretch($stretch); if (!$this.Layered) { $this.Layered = [SharedMemory[]]::new($this.Stretches) }; $this.Layered[$stretch] = $m; return $m }

    # the recurrent layers' states, from or to the stretches' memory
    hidden [void] States([bool]$keep) {
        if (!$this.Saved) { $this.Saved = [byte[][]]::new($this.Layers) }
        for ([int]$s = 0; $s -lt $this.Stretches; $s++) {
            [long]$at = 4096 + [LayersCall]::HeadBytes
            for ([int]$n = $this.First($s); $n -lt $this.First($s) + $this.Many(); $n++) {
                [int]$kind = [LayersCall]::Kind($n)
                if (!$kind) { [IntPtr]$place = $this.Layered[$s].Place($at + [LayersFile]::RecordBytes(0)); if ($keep) { if (!$this.Saved[$n]) { $this.Saved[$n] = [byte[]]::new([LayersCall]::StateBytes()) }; [Runtime.InteropServices.Marshal]::Copy($place, $this.Saved[$n], 0, $this.Saved[$n].Length) } else { [Runtime.InteropServices.Marshal]::Copy($this.Saved[$n], 0, $place, $this.Saved[$n].Length) } }
                $at += [LayersFile]::LayerBytes($kind, $this.Positions)
            }
        }
    }
    # one block: block $b of $tokens, whose first $rows are text. $say: the 20 likeliest words behind the last of them
    hidden [void] Block([Collections.Generic.List[int]]$tokens, [int]$b, [int]$rows, [bool]$say) {
        [byte[]]$in = [byte[]]::new([TokenCall]::InBytes); for ([int]$i = 0; $i -lt $rows; $i++) { [BonsaiRecord]::PutWord($in, 4 * $i, $tokens[128 * $b + $i]) }; [BonsaiRecord]::PutWord($in, 512, 128); $this.FrontIn.Write(0, $in, 0, $in.Length); $this.Front.Run()
        [int]$tail = [LayersCall]::InputBytes - [LayersCall]::XBytes; [byte[]]$all = [LayersFile]::Input(128 * $b, $false); [byte[]]$behind = [byte[]]::new($tail); [Array]::Copy($all, [LayersCall]::XBytes, $behind, 0, $tail); [int]$count = 0; if ($rows -lt 128) { $count = $rows }; [BonsaiRecord]::PutWord($behind, 24, $count); $this.FrontOut.Write([TokenCall]::XAt + [LayersCall]::XBytes, $behind, 0, $tail)
        for ([int]$s = 0; $s -lt $this.Stretches; $s++) { $this.Middle[$s].Run() }
        if (!$say) { return }
        [byte[]]$row = $this.Outs[$this.Stretches - 1].Read([LayersCall]::XAt + 20480 * ($rows - 1), 20480); $this.EndIn.Write(0, $row, 0, 20480); $this.End.Run()
        [byte[]]$said = $this.EndOut.Read([EndCall]::Lists, 1056); [double]$unit = [BitConverter]::ToSingle($said, 1024); $this.Likeliest = [int[]]::new(20); $this.Logits = [double[]]::new(20); for ([int]$q = 0; $q -lt 20; $q++) { [long]$key = [BitConverter]::ToInt64($said, 8 * $q); if (!$key) { $this.Likeliest[$q] = -1; continue }; $this.Likeliest[$q] = [EndKernels]::KeyPlace($key); $this.Logits[$q] = [EndKernels]::KeySum($key) * $unit }
    }
    # the words behind the last of $tokens. Blocks before the last one are read once and stay
    [void] Step([Collections.Generic.List[int]]$tokens) {
        [int]$b = [int][Math]::Floor(($tokens.Count - 1) / 128.0); [int]$rows = $tokens.Count - 128 * $b
        while ($this.Committed -lt $b) { if ($this.Held_) { $this.States($false); $this.Held_ = $false }; $this.Block($tokens, $this.Committed, 128, $false); $this.Committed++ }
        # with nothing before it a call empties the states itself
        if ($b) { if ($this.Held_) { $this.States($false) } else { $this.States($true); $this.Held_ = $true } }
        $this.Block($tokens, $b, $rows, $true)
        if ($rows -eq 128) { $this.Committed = $b + 1; $this.Held_ = $false }
    }
    [void] Again() { $this.Committed = 0; $this.Held_ = $false }
    # up to $most tokens behind the prompt. Gives the token numbers; an end token ends it and isn't among them
    [int[]] Write([int[]]$prompt, [int]$most) {
        if (!$prompt.Length -or $prompt.Length + $most -gt $this.Positions) { throw "Prompt and answer together have at most $($this.Positions) tokens." }
        $this.Written = [Collections.Generic.List[int]]::new(); [Collections.Generic.List[int]]$all = [Collections.Generic.List[int]]::new(); $all.AddRange([int[]]$prompt); $this.Again()
        [byte[]]$last = [byte[]]::new([EndCall]::InBytes); [BonsaiRecord]::PutWord($last, [EndCall]::XBytes + [EndCall]::SaidBytes + 4, 1); $this.EndIn.Write(0, $last, 0, $last.Length)
        [long]$from = [Diagnostics.Stopwatch]::GetTimestamp(); [double]$first = 0.0; [int[]]$seen = $null; [double[]]$worth = $null; [int]$read = $all.Count
        while ($this.Written.Count -lt $most) {
            [long]$began = [Diagnostics.Stopwatch]::GetTimestamp(); $read = $all.Count; $this.Step($all); [double]$took = [Diagnostics.Stopwatch]::GetElapsedTime($began).TotalMilliseconds; $seen = $this.Likeliest; $worth = $this.Logits; if (!$this.Written.Count) { $first = $took }
            [int]$next = $seen[0]; $this.Ahead = $worth[0] - $worth[1]; $this.Tell("token $($this.Written.Count): $next, $([BonsaiHost]::Number($this.Ahead, '0.00')) ahead, $([BonsaiHost]::Number($took, '0.0')) ms")
            if ([Array]::IndexOf([BonsaiWriter]::Stops, $next) -ge 0) { break }
            $this.Written.Add($next); $all.Add($next)
        }
        [double]$total = [Diagnostics.Stopwatch]::GetElapsedTime($from).TotalMilliseconds; $this.Tell("wrote $($this.Written.Count) tokens behind $($prompt.Length) in $([BonsaiHost]::Number($total, '0.0')) ms, the first after $([BonsaiHost]::Number($first, '0.0')) ms")
        # the check: the same words again from the beginning, every block read once. It has to give the last step's words to the bit
        [Collections.Generic.List[int]]$again = $all.GetRange(0, $read); $this.Again(); $this.Step($again); [int]$same = 0; for ([int]$q = 0; $q -lt 20; $q++) { if ($this.Likeliest[$q] -eq $seen[$q] -and $this.Logits[$q] -eq $worth[$q]) { $same++ } }
        $this.Tell("read again from the beginning, $same of the 20 likeliest are the same to the bit"); [string]$text = ''; foreach ($one in $this.Written) { $text += " $one" }; $this.Tell("answer:$text")
        return $this.Written.ToArray()
    }
    # $want as BonsaiHost.Main's, and Write: how many tokens at most
    static [BonsaiWriter] Main([string]$folder, [string]$weights, [Collections.IDictionary]$want, [HostCalls]$calls, [Action[string]]$say, [string]$program, [string[]]$before, [string[]]$about) {
        [BonsaiWriter]$h = [BonsaiWriter]::new($folder, $weights, $calls, $say); $h.Program = $program; $h.Before = $before; $h.About = $about; if ($want['System']) { $h.System = [string]$want['System'] }; if ($want['Driver']) { $h.Driver = [string]$want['Driver'] }; if ($want['Threads']) { $h.Threads = [int]$want['Threads'] }; if ($want['Positions']) { $h.Positions = [int]$want['Positions'] }; if ($want['Layers']) { $h.Layers = [int]$want['Layers'] }; if ($want['Stretches']) { $h.Stretches = [int]$want['Stretches'] }; if ($h.Layers % (4 * $h.Stretches)) { throw 'A stretch has whole groups of four layers.' }; if ($want['Keep']) { $h.Kept = [string]$want['Keep'] }
        try {
            $h.Memory('at the start'); [string[]]$files = ([string]$want['Tokens']).Split(','); $h.Open()
            foreach ($file in $files) { $null = $h.Write([BonsaiHost]::Tokens($file), [int]$want['Write']) }; $h.Tell('finished=bonsai')
        } finally { $h.Close() }; return $h
    }
}
