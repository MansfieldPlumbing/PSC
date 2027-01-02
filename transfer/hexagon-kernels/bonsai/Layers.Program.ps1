# Whole layers of Bonsai 2.5 27B back to back in one call, 128 rows, recurrent and full-attention ones in any order: a layer is an entry in a table and not a program of its own. Her layers repeat in fours, three recurrent and one with attention.
# The two kinds are RecurrentLayer.Program.ps1's and AttentionLayer.Program.ps1's programs as they are, each once, with its own threads and its own map of fast memory. PSC compiles it behind those files and ../JoinedProgram.ps1.
#
# x goes from layer to layer by one copy of the engine: from fast memory, where a layer's feed-forward half leaves x2, to one place in main memory where every layer looks for its x. Both kinds load x again once its place in fast memory was needed
# for something else, so x has to stand in main memory in any case. What a layer keeps from one block of rows to the next, a recurrent one its tables and last rows, the others their keys and values, is read and written in place behind what it is given.
#
# Buffers: 1: x, 128 bytes of words (0 how many positions came before, 4 whether digests are wanted, 24 how many of the rows are text, 0 for all) and the positions' angles. 2, from 4,096: 20,480 bytes with the table, and then what the layers are given, each as its program has it with its
# state behind it. 4: this call's record; from 16,384 on the place for x, where the last layer's x2 stands at the end; and behind it
# one place for the layers' own outputs, each layer's over the one before: records, descriptors, stacks and digests, and nothing that a later layer reads.
# The table: word 4 how many layers; 12 where x behind every layer goes besides, for a check, or 0; from 256 on 256 bytes a layer: 0 its kind, 1 with attention; 4 where what it is given stands; 12 where its output goes, one place for all; from 128 on the words that
# its program looks for behind x, of which the call fills in the two above.
# The record: ../JoinedProgram.ps1's words: 44 the last layer's that ran, 176 which wait gave up in it, 48 how many ran, 0 and 8 the call's ticks; from 4,096 on 64 bytes a layer: at how many ticks since the beginning it ended and its x2
# was copied, and then its own three words with the ends of its stages. Word 80: the ticks that emptying the recurrent layers' states took, before the call's own begin (../PhoneWrapper.ps1 writes its own clock into 64 to 79).
# With no positions before, the recurrent layers' states are emptied first, so that the same call can be made again and a new text needs nothing from outside.
#
# THE SAME FOR 256 ROWS, with $groups 4 and LayersProgram.Strips: x stays in its one place in main memory for the whole call, by strips (../Strips.ps1), and every half of a layer, recurrent or not, reads it there and leaves it there. The input is x by strips, 5,242,880
# bytes, then the words, and from AttentionLineProgram's AnglesAt on the angles of 256 positions. The table and what the layers are given are as for 128 rows, but the feed-forward halves' records have FeedSlices' order.
class LayersCall {
    static [int] $XBytes = 2621440; static [int] $InputBytes = 2654336; static [int] $XAt = 16384; static [int] $OutputsAt = 2670720; static [int] $Most = 64; static [int] $HeadBytes = 20480; static [int] $Table = 256; static [int] $Entry = 256; static [int] $Times = 4096
    # x, the input, and where the layers' outputs begin, for 2 or 4 times 64 rows
    static [int] RowsBytes([int]$groups) { return $groups * 1310720 }
    static [int] InputOf([int]$groups) { if ($groups -eq 4) { return [AttentionStripsProgram]::InputBytes }; return [LayersCall]::InputBytes }
    static [int] OutputsOf([int]$groups) { return [LayersCall]::XAt + [LayersCall]::InputOf($groups) }
    static [int] Room([bool]$emulate, [int]$groups) { if ($groups -eq 4) { return ([Math]::Max([AttentionStripsProgram]::Output($emulate), [RecurrentStripsProgram]::Output($emulate) + ($emulate ? 131072 : 0)) + 4095) -band -4096 }; return [LayersCall]::Room($emulate) }
    static [int] Kind([int]$layer) { if ($layer % 4 -eq 3) { return 1 }; return 0 }
    # where a layer of this kind leaves x2 in fast memory
    static [int] LeftAt([int]$kind) { if ($kind) { [hashtable]$m = [AttentionLine]::Map(); return [int]$m.X }; return [RecurrentLayer]::XAt(2) }
    # a recurrent layer's state, as RecurLine.Program.ps1 has it in place
    static [int] StateBytes() { return 128 + [TablesCall]::KeptBytes + [RecurCall]::TableBytes }
    # the larger of the two kinds' outputs, which is the room for every layer's
    static [int] Room([bool]$emulate) { return [Math]::Max([LayersCall]::OutputBytes(0, $emulate), [LayersCall]::OutputBytes(1, $emulate)) }
    # with the stand-ins' rooms: in QEMU, 131,072 bytes more for RowTiles' (RecurrentFixtures.ps1, Spread)
    static [int] OutputBytes([int]$kind, [bool]$emulate) { [int]$size = 0; if ($kind) { $size = [AttentionLayer]::Output($emulate) } else { $size = [RecurrentLayer]::Third(2, $emulate) + [LineCall]::Output(2) + ($emulate ? 65536 + 131072 : 0) }; return ($size + 4095) -band -4096 }
}
class LayersProgram : JoinedProgram {
    [bool]$Deep; [bool]$Turned; [long]$VtcmBytes; [long]$Used; [long]$RecurrentBytes
    # one crew of five threads for the whole call (../JoinedProgram.ps1). QEMU's programs make theirs as before, and the crew has its own trial there (../Crew.Trial.ps1)
    [bool]$Crew
    # 256 rows
    [bool]$Strips
    # a recurrent layer's stages run into each other (RecurrentLayerProgram's Early)
    [bool]$Early
    LayersProgram([long]$VtcmBytes, [bool]$Emulate, [bool]$Deep, [bool]$Turned) : base($Emulate) { $this.VtcmBytes = $VtcmBytes; $this.Deep = $Deep; $this.Turned = $Turned; $this.Words = @{ Started = 256; Tail = 260; Head = 264; Descriptors = 2048 } }
    [void] Build() {
        [int]$groups = $this.Strips ? 4 : 2; [int]$rows = [LayersCall]::RowsBytes($groups)
        if ($this.Crew -and !$this.Emulate) { $this.CrewMany = 5; $this.CrewAt = [LayersCall]::OutputsOf($groups) + [LayersCall]::Room($false, $groups) }
        if ($this.Strips) { [AttentionStripsProgram]$four = [AttentionStripsProgram]::new($this.VtcmBytes, $this.Emulate, $this.Pause, $this.CrewMany); $four.Build(); $this.Take($four, 'a_'); [RecurrentStripsProgram]$two = [RecurrentStripsProgram]::new($this.VtcmBytes, $this.Emulate, $false); $two.CrewMany = $this.CrewMany; $two.Pause = $this.Pause; $two.Early = $this.Early; $two.Build(); $this.RecurrentBytes = $two.OutputBytes(); $this.Take($two, 'r_'); $this.Used = [Math]::Max($four.Used, $two.Used) }
        else {
            [RecurrentLayerProgram]$r = [RecurrentLayerProgram]::new(2, $true, $this.Deep, $this.VtcmBytes, $this.Emulate, $false); $r.CrewMany = $this.CrewMany; $r.Pause = $this.Pause; $r.Turned = $this.Turned; $r.InPlace = $true; $r.Early = $this.Early; $r.Build(); $this.RecurrentBytes = $r.OutputBytes(); $this.Take($r, 'r_')
            [AttentionLayerProgram]$a = [AttentionLayerProgram]::new($this.VtcmBytes, $this.Emulate, $this.Deep, $this.Pause, $this.Turned, $this.CrewMany); $a.Build(); $this.Take($a, 'a_'); $this.Used = [Math]::Max($r.Used, $a.Used)
            if ($r.OutputBytes() -gt [LayersCall]::OutputBytes(0, $this.Emulate)) { throw "A recurrent layer writes $($r.OutputBytes()) bytes, and $([LayersCall]::OutputBytes(0, $this.Emulate)) are kept for it." }
        }
        # r20 the place for x, r22 this call's record, r26 its input, r27 what it is given, r24 the layer's entry, r25 how many layers, r17 how many are done
        $this.Begin(); $this.Put(24, 21, 4096); $this.Get(25, 24, 4); $this.Mov(24, 24, [LayersCall]::Table); $this.Clock(); $this.Mov(16, 12); $this.Put(1, 20, $rows); $this.Get(2, 1, 0); $this.IfMoreThan(2, 0, 'goes_on'); $this.Imm(17, 0)
        $this.Label('empty'); $this.Get(1, 24, 0); $this.IfMoreThan(1, 0, 'has_none'); $this.Get(1, 24, 4); $this.Sum(1, 1, 21); $this.Get(2, 24, 148); $this.Left(2, 2, 12); $this.Sum(1, 1, 2); $this.Put(1, 1, 4096); $this.Mov(4, 1); $this.K.R3('vxor', 0, 0, 0)
            $this.Mov(5, 1); $this.Imm(3, [LayersCall]::StateBytes() / 128); $this.K.Loop(0, 3, 'emptied'); $this.K.Store('vstore', 0, 5, 0); $this.Mov(5, 5, 128); $this.K.Op('endloop0'); $this.Imm(2, -24); $this.Keep(2, 4, 16)
            # the engine reads the state past the cache
            if (!$this.Emulate) { $this.Mov(5, 4); $this.Imm(3, [LayersCall]::StateBytes() / 64); $this.K.Loop(0, 3, 'cleaned'); $this.K.Steps.Add(@{ Op = 'dccleana'; s = 5 }); $this.Mov(5, 5, 64); $this.K.Op('endloop0') }; $this.Tell()
        $this.Label('has_none'); $this.Mov(24, 24, [LayersCall]::Entry); $this.Mov(17, 17, 1); $this.IfMore(25, 17, 'empty')
        $this.Label('goes_on'); $this.Clock(); $this.K.R3('sub', 12, 12, 16); $this.Keep(12, 23, 80)
        $this.K.Steps.Add(@{ Op = 'hwticks'; d = 2 }); $this.K.Store('store-d', 2, 23, 0); $this.K.Store('store-d', 2, 23, 8); $this.Imm(0, 0); foreach ($o in [int[]]@(44, 176, [JoinedProgram]::PartAt)) { $this.Keep(0, 23, $o) }
        if ($this.CrewMany) { $this.Hire() }; $this.Mov(22, 23); $this.Mov(26, 20); $this.Mov(27, 21); $this.Put(20, 22, [LayersCall]::XAt); $this.Mov(10, 26); $this.Mov(11, 20); $this.Imm(3, [LayersCall]::InputOf($groups)); $this.Call('carry'); $this.Get(1, 23, 44); $this.IfMoreThan(1, 0, 'gone'); $this.Put(24, 27, 4096); $this.Get(25, 24, 4); $this.Mov(24, 24, [LayersCall]::Table); $this.Imm(17, 0)
        $this.Label('layer')
            $this.Get(1, 24, 4); $this.Sum(21, 27, 1); $this.Get(1, 24, 12); $this.Sum(23, 22, 1); $this.Put(2, 20, $rows); $this.Put(3, 26, $rows); for ([int]$o = 0; $o -lt 128; $o += 4) { if ($o -in 0, 4, 24) { $this.Get(4, 3, $o) } else { $this.Get(4, 24, 128 + $o) }; $this.Keep(4, 2, $o) }
            $this.Get(1, 24, 0); $this.IfMoreThan(1, 0, 'attends'); $this.Run('r_'); $this.Imm(19, [LayersCall]::LeftAt(0)); $this.Goto('ran'); $this.Label('attends'); $this.Run('a_'); $this.Imm(19, [LayersCall]::LeftAt(1)); $this.Label('ran')
            # how it ended, and its stages' ends, which its own record has
            $this.Get(16, 23, 44); $this.Get(2, 23, 176); $this.Keep(16, 22, 44); $this.Keep(2, 22, 176); $this.Left(4, 17, 6); $this.Put(4, 4, [LayersCall]::Times); $this.Sum(4, 4, 22); foreach ($n in [int[]]@(1, 2, 3)) { $this.Get(1, 23, [JoinedProgram]::PartAt + 4 * $n); $this.Keep(1, 4, 4 + 4 * $n) }
            $this.Mov(23, 22); $this.Mov(17, 17, 1); $this.Keep(17, 23, [JoinedProgram]::PartAt); $this.IfIs(16, 1, 'right'); $this.Goto('timed')
            # x2 to where the next layer looks for x
            $this.Label('right'); if (!$this.Strips) { $this.Sum(10, 18, 19); $this.Mov(11, 20); $this.Imm(3, $rows); $this.Call('carry') }
            $this.Put(1, 27, 4096); $this.Get(11, 1, 12); $this.IfIs(11, 0, 'timed'); $this.Imm(1, $rows); $this.Mov(2, 17, -1); $this.K.R3('mpyi', 1, 1, 2); $this.Sum(11, 11, 1); $this.Sum(11, 11, 22); if ($this.Strips) { $this.Mov(10, 20) } else { $this.Sum(10, 18, 19) }; $this.Imm(3, $rows); $this.Call('carry')
            $this.Label('timed'); $this.K.Steps.Add(@{ Op = 'hwticks'; d = 2 }); $this.K.Store('store-d', 2, 23, 8); $this.Get(4, 23, 0); $this.K.R3('sub', 2, 2, 4); $this.Left(4, 17, 6); $this.Put(4, 4, [LayersCall]::Times - 64); $this.Sum(4, 4, 23); $this.Keep(2, 4, 0)
            $this.Mov(24, 24, [LayersCall]::Entry); $this.Get(1, 23, 44); $this.IfIs(1, 1, 'on'); $this.Goto('gone'); $this.Label('on'); $this.IfMore(25, 17, 'layer')
        $this.Label('gone'); if ($this.CrewMany) { $this.Dismiss(); $this.CrewParts() }; $this.Finish()
        # r10 from, r11 to, r3 bytes. The engine writes past the cache, and the stages read x with it too
        $this.Open('carry', 'Plain'); $this.K.Enter()
            if ($this.Emulate) { $this.K.I('lsr-i', 3, 3, 7); $this.K.Loop(0, 3, 'carried'); $this.K.Load('vload', 0, 10, 0); $this.K.Store('vstore', 0, 11, 0); $this.Mov(10, 10, 128); $this.Mov(11, 11, 128); $this.K.Op('endloop0') }
            else {
                $this.Imm(0, 0); $this.Keep(0, 23, [int]$this.Words.Started); $this.Tell(); $this.Put(1, 23, [int]$this.Words.Descriptors); $this.Call('send'); $this.K.Steps.Add(@{ Op = 'dmwait'; d = 0 }); $this.Imm(16, 0)
                $this.Label('look_there'); $this.Put(1, 23, [int]$this.Words.Descriptors); $this.Done(2, 1); $this.IfMoreThan(2, 0, 'there'); $this.Mov(16, 16, 1); $this.IfMoreThan(16, 33554432, 'never'); $this.Breathe(); $this.Goto('look_there')
                $this.Label('never'); $this.Imm(1, 2); $this.Keep(1, 23, 44); $this.Imm(1, 97); $this.Keep(1, 23, 176); $this.Label('there')
            }
            $this.K.Leave(); $this.Close(); if (!$this.Emulate) { $this.AddSendPart() }
    }
}
