# A whole full-attention layer of Bonsai 2.5 27B in one call, 128 rows: the attention half (AttentionLine.Program.ps1) and the feed-forward half behind it (FeedLine.Program.ps1). x1 stays in fast memory between the two, so it is neither copied
# out nor in. Each half has its own threads; running them into each other is not done. PSC compiles it behind those files and ../JoinedProgram.ps1.
#
# Buffers: 1: as the attention half's. 2, from 4,096: its arena with this one layer, from Feed() on the feed-forward half's, and from Kept() on the kept keys and values. 4: the attention half's output, whose place for x1 stays empty, and from
# Second() on the feed-forward half's with x2. The record is the first half's, with ../JoinedProgram.ps1's words; digests from 4,096: four steps of the first half, then three of the second.
class AttentionLayer {
    static [int] $Digests = 7
    static [int] Feed() { return (4096 + [AttentionLine]::RecordBytes() + 4095) -band -4096 }
    static [int] Kept() { return ([AttentionLayer]::Feed() + 4096 + [int][LineCall]::Record() + 4095) -band -4096 }
    static [int] Second([bool]$emulate) { return ([AttentionLine]::Output() + ($emulate ? 65536 : 0) + 4095) -band -4096 }
    static [int] Output([bool]$emulate) { return [AttentionLayer]::Second($emulate) + [LineCall]::Output(2) + ($emulate ? 65536 : 0) }
}
class AttentionLayerProgram : JoinedProgram {
    [long]$Used
    AttentionLayerProgram([long]$VtcmBytes, [bool]$Emulate, [bool]$Deep, [int]$Rest) : base($Emulate) { $this.Both($VtcmBytes, $Deep, $Rest, $false) }
    # $Turned: the matrix unit does the feed-forward half's transform too (FeedLineProgram.Transform)
    AttentionLayerProgram([long]$VtcmBytes, [bool]$Emulate, [bool]$Deep, [int]$Rest, [bool]$Turned) : base($Emulate) { $this.Both($VtcmBytes, $Deep, $Rest, $Turned) }
    # $Crew: how many threads the call that this layer stands in keeps for all its parts (../JoinedProgram.ps1), 0 for none
    AttentionLayerProgram([long]$VtcmBytes, [bool]$Emulate, [bool]$Deep, [int]$Rest, [bool]$Turned, [int]$Crew) : base($Emulate) { $this.CrewMany = $Crew; $this.Both($VtcmBytes, $Deep, $Rest, $Turned) }
    hidden [void] Both([long]$VtcmBytes, [bool]$Deep, [int]$Rest, [bool]$Turned) {
        [AttentionLineProgram]$a = [AttentionLineProgram]::new($VtcmBytes, $this.Emulate, $false, $false, $false, $Deep); $a.Onward = $true; $a.Pause = $Rest; $a.Build(); $this.Take($a, 'a_')
        [FeedLineProgram]$f = [FeedLineProgram]::new(2, 4, 8, 4, $VtcmBytes, $this.Emulate, $false, $false, $false, $Deep); $f.Inside([int]$a.Fast.X, $VtcmBytes); if ($Turned) { $f.Transform($VtcmBytes) }; $f.Pause = $Rest; $f.Build(); $this.Take($f, 'f_'); $this.Used = [Math]::Max([long]$a.Fast.End, [long]$f.Fast.End)
    }
    [void] Build() {
        [int]$second = [AttentionLayer]::Second($this.Emulate); [int]$rows = 2 * [AttentionLine]::XBytes
        $this.Begin(); $this.Run('a_'); $this.After(0, 1); $this.IfIs(1, 1, 'second'); $this.K.Leave()
        # the words that the feed-forward half looks for behind x: digests, the layer, tiles ahead. They go where the first half's stacks were
        $this.Label('second'); $this.Put(2, 20, $rows); $this.Put(20, 23, 8192); $this.Put(3, 20, $rows); foreach ($one in [int[][]]@([int[]]@(4, 4), [int[]]@(8, 8), [int[]]@(20, 12))) { $this.Get(4, 2, $one[0]); $this.Keep(4, 3, $one[1]) }
        $this.Put(21, 21, [AttentionLayer]::Feed()); $this.Put(23, 23, $second); $this.Run('f_')
        # its digests behind the first half's
        $this.Put(1, 23, 4096); $this.Put(2, 23, 4096 + 512 * [AttentionLine]::Digests - $second); $this.Imm(3, 4 * [LineCall]::Digests); $this.K.Loop(0, 3, 'told'); $this.K.Load('vload', 0, 1, 0); $this.K.Store('vstore', 0, 2, 0); $this.Mov(1, 1, 128); $this.Mov(2, 2, 128); $this.K.Op('endloop0')
        $this.After($second, 2); $this.Finish()
    }
}
# The same for 256 rows, with x in one place in main memory by strips (../Strips.ps1): the attention half on the first 128 rows, then on the others, and the feed-forward half on all of them (FeedSlices.Program.ps1). Each reads x there and leaves
# what it made of it there. The second 128 find the first's keys and values where a later block would: in the cache behind what is given.
# Buffers: 1: x1's place, 80 strips of 65,536 bytes; from WordsAt the words as the attention half's, and room for the second 128 rows' 32,768 bytes on, which this writes; from AnglesAt the angles of 256 positions. 2: as the 128 rows', but the
# feed-forward half's record in FeedSlices' order. 4: as there. Words 48 to 64 of the record: which part ran last, 1 to 3, and their ends.
class AttentionStripsProgram : JoinedProgram {
    static [int] $InputBytes = 5373952; [long]$Used
    static [int] Output([bool]$emulate) { return [AttentionLayer]::Second($emulate) + [LineCall]::Output(4) + ($emulate ? 65536 : 0) }
    AttentionStripsProgram([long]$VtcmBytes, [bool]$Emulate, [int]$Rest, [int]$Crew) : base($Emulate) {
        $this.CrewMany = $Crew; [AttentionLineProgram]$a = [AttentionLineProgram]::new($VtcmBytes, $Emulate, $false, $false, $false, $true); $a.Strips = $true; $a.Pause = $Rest; $a.Build(); $this.Take($a, 'a_')
        [FeedSlicesProgram]$f = [FeedSlicesProgram]::new(4, $VtcmBytes, $Emulate, $false, $false, $false); $f.InPlace = $true; $f.Pause = $Rest; $f.Build(); $this.Take($f, 'f_'); $this.Used = [Math]::Max([long]$a.Fast.End, [long]$f.Fast.End)
    }
    [void] Build() {
        [int]$second = [AttentionLayer]::Second($this.Emulate); [int]$words_ = [AttentionLineProgram]::WordsAt
        $this.Begin(); $this.Run('a_'); $this.After(0, 1); $this.IfIs(1, 1, 'more'); $this.K.Leave()
        $this.Label('more'); $this.Put(2, 20, $words_); $this.Put(3, 20, $words_ + 32768); foreach ($o in [int[]]@(0, 4, 8, 12, 16, 20, 24)) { $this.Get(4, 2, $o); if (!$o) { $this.Mov(4, 4, 128) }; $this.Keep(4, 3, $o) }
        $this.Get(16, 23, 0); $this.Get(17, 23, 4); $this.Get(19, 23, 52); $this.Put(20, 20, 32768); $this.Run('a_'); $this.Put(20, 20, -32768)
        # the call began when the first half did
        $this.Keep(16, 23, 0); $this.Keep(17, 23, 4); $this.Keep(19, 23, 52); $this.After(0, 2); $this.IfIs(1, 1, 'second'); $this.K.Leave()
        $this.Label('second'); $this.Put(2, 20, $words_); $this.Get(4, 2, 20); $this.Keep(4, 2, 12); $this.Put(21, 21, [AttentionLayer]::Feed()); $this.Put(23, 23, $second); $this.Run('f_')
        $this.Put(1, 23, 4096); $this.Put(2, 23, 4096 + 512 * [AttentionLine]::Digests - $second); $this.Imm(3, 4 * [LineCall]::Digests); $this.K.Loop(0, 3, 'told'); $this.K.Load('vload', 0, 1, 0); $this.K.Store('vstore', 0, 2, 0); $this.Mov(1, 1, 128); $this.Mov(2, 2, 128); $this.K.Op('endloop0')
        $this.After($second, 3); $this.Finish()
    }
}
