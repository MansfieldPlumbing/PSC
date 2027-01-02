# What a stretch of Bonsai 2.5 27B's layers is given in one call (Layers.Program.ps1), written to a file layer by layer straight from the checkpoint: the table, each layer's weights in the order of its own program, and behind them room for its
# state. A layer is about 100 MB, 24 of them 2.4 GB, so nothing of it stands in memory as a whole. PSC compiles it behind Records.ps1, RecurrentRecords.ps1, RecurrentFixtures.ps1 and the programs (New-FixtureAssembly.ps1 -Source).
class LayersFile {
    # the bytes of a layer without its state, and with it. $positions: how many positions its keys and values have room for, a multiple of 128
    static [int] RecordBytes([int]$kind) { if ($kind) { return [AttentionLayer]::Kept() }; return ([RecurrentLayer]::GivenFeed() + 4096 + [LineCall]::Record() + 4095) -band -4096 }
    static [int] LayerBytes([int]$kind, [int]$positions) { if ($kind) { return [AttentionLayer]::Kept() + 4 * ($positions / 128) * [AttentionCall]::ChunkBytes }; return ([LayersFile]::RecordBytes(0) + [LayersCall]::StateBytes() + 4095) -band -4096 }
    static [long] Bytes([int]$first, [int]$many, [int]$positions) { [long]$size = [LayersCall]::HeadBytes; for ([int]$n = $first; $n -lt $first + $many; $n++) { $size += [LayersFile]::LayerBytes([LayersCall]::Kind($n), $positions) }; return $size }
    # the output of a call over any stretch: the record, x, one place for the layers' own outputs, and the crew's stacks
    static [long] OutputBytes() { return [LayersCall]::OutputsAt + [LayersCall]::Room($false) + [JoinedProgram]::CrewRoom(5) }
    static [long] OutputBytes([int]$groups) { return [LayersCall]::OutputsOf($groups) + [LayersCall]::Room($false, $groups) + [JoinedProgram]::CrewRoom(5) }
    # what 256 rows want of such a file, in place: the feed-forward halves' records in FeedSlices' order, and where the outputs go
    static [void] Strip([byte[]]$given) {
        [int]$many = [BitConverter]::ToInt32($given, 4); for ([int]$n = 0; $n -lt $many; $n++) {
            [int]$e = [LayersCall]::Table + [LayersCall]::Entry * $n; [BonsaiRecord]::PutWord($given, $e + 12, [LayersCall]::OutputsOf(4)); [int]$at = [BitConverter]::ToInt32($given, $e + 4) + ([BitConverter]::ToInt32($given, $e) ? [AttentionLayer]::Feed() : [RecurrentLayer]::GivenFeed()); [int]$size = 4096 + [LineCall]::Record()
            [byte[]]$feed = [byte[]]::new($size); [Array]::Copy($given, $at, $feed, 0, $size); $feed = [FeedSlices]::Record($feed, 4096); $feed.CopyTo($given, $at)
        }
    }
    static [byte[]] Head([int]$first, [int]$many, [int]$positions, [int]$ahead) {
        if ($positions % 128 -or $many -lt 1 -or $many -gt [LayersCall]::Most -or [LayersFile]::Bytes($first, $many, $positions) -gt 4000000000L) { throw "No stretch of $many layers with room for $positions positions." }
        [byte[]]$head = [byte[]]::new([LayersCall]::HeadBytes); [BonsaiRecord]::PutWord($head, 0, 0x5259414C); [BonsaiRecord]::PutWord($head, 4, $many); [BonsaiRecord]::PutWord($head, 8, $first); [long]$at = $head.Length
        for ([int]$n = 0; $n -lt $many; $n++) {
            [int]$number = $first + $n; [int]$kind = [LayersCall]::Kind($number); [int]$e = [LayersCall]::Table + [LayersCall]::Entry * $n; [int]$pages = [LayersFile]::RecordBytes($kind) -shr 12; [BonsaiRecord]::PutWord($head, $e, $kind); [BonsaiRecord]::PutWord($head, $e + 4, [BitConverter]::ToInt32([BitConverter]::GetBytes($at), 0)); [BonsaiRecord]::PutWord($head, $e + 12, [LayersCall]::OutputsAt)
            # the words behind x, as each program has them
            [BonsaiRecord]::PutWord($head, $e + 136, $number); if ($kind) { [BonsaiRecord]::PutWord($head, $e + 140, $pages); [BonsaiRecord]::PutWord($head, $e + 144, $positions / 128); [BonsaiRecord]::PutWord($head, $e + 148, $ahead) } else { [BonsaiRecord]::PutWord($head, $e + 140, $ahead); [BonsaiRecord]::PutWord($head, $e + 148, $pages) }
            $at += [LayersFile]::LayerBytes($kind, $positions)
        }
        return $head
    }
    static [byte[]] Record([TensorModel]$file, [int]$number, [int]$threads) {
        if (![LayersCall]::Kind($number)) { return [RecurrentFixture]::Given($file, $number, 'layer', $threads) }
        [byte[]]$all = [byte[]]::new([AttentionLayer]::Kept()); [int[]]$one = [int[]]@($number); [int[]]$about = [int[]]@(0, [AttentionLine]::Stream, [AttentionLine]::Jobs, [AttentionLine]::Stream); [BonsaiRecord]::ArenaHead($all, $one, [AttentionLine]::RecordBytes(), $about)
        [BonsaiRecord]::AttentionLineOf($file, $number, [BonsaiRecord]::Bits($number), $threads).CopyTo($all, 4096); [byte[]]$half = [BonsaiRecord]::FeedLineOf($file, $number, $threads); [byte[]]$page = [byte[]]::new(4096)
        [int[]]$lines = [int[]]@([LineCall]::JobsAt, [LineCall]::Stream, [FeedCall]::Tiles, [FeedCall]::SmallBytes); [BonsaiRecord]::ArenaHead($page, $one, $half.Length, $lines); $page.CopyTo($all, [AttentionLayer]::Feed()); $half.CopyTo($all, [AttentionLayer]::Feed() + 4096); return $all
    }
    # the recurrent layers' states aren't filled: the call does that where a text begins
    static [void] Write([string]$weights, [string]$path, [int]$first, [int]$many, [int]$positions, [int]$ahead, [int]$threads) {
        [byte[]]$head = [LayersFile]::Head($first, $many, $positions, $ahead); [TensorModel]$file = [Safetensors]::Open($weights); [IO.FileStream]$to = [IO.File]::Create($path)
        try { $to.SetLength([LayersFile]::Bytes($first, $many, $positions)); $to.Write($head, 0, $head.Length); [long]$at = $head.Length; for ([int]$n = $first; $n -lt $first + $many; $n++) { [byte[]]$its = [LayersFile]::Record($file, $n, $threads); $to.Position = $at; $to.Write($its, 0, $its.Length); $at += [LayersFile]::LayerBytes([LayersCall]::Kind($n), $positions) } } finally { $to.Dispose(); $file.Close() }
    }
    # The input of the first stretch and of every other: x, which the caller puts in front, the words of the call, and the positions' angles: cosines and, 128 bytes on, minus and plus the sines, in both halves of 32 words a position
    static [byte[]] Input([int]$past, [bool]$digests) { return [LayersFile]::Input($past, $digests, 2) }
    static [byte[]] Input([int]$past, [bool]$digests, [int]$groups) {
        [byte[]]$in = [byte[]]::new([LayersCall]::InputOf($groups)); [int]$at = [LayersCall]::RowsBytes($groups); [int]$angles = $at + 128; if ($groups -eq 4) { $angles = [AttentionLineProgram]::AnglesAt }; [BonsaiRecord]::PutWord($in, $at, $past); [int]$want = 0; if ($digests) { $want = 1 }; [BonsaiRecord]::PutWord($in, $at + 4, $want)
        for ([int]$r = 0; $r -lt 64 * $groups; $r++) { for ([int]$i = 0; $i -lt 32; $i++) {
            [double]$turn = [Math]::Pow(1e7, -$i / 32.0) * ($past + $r); [int]$cos = [int][Math]::Round(32767 * [Math]::Cos($turn)); [int]$sin = [int][Math]::Round(32767 * [Math]::Sin($turn)); [int]$to = $angles + 256 * $r + 4 * $i
            [BonsaiRecord]::PutWord($in, $to, ($cos -band 65535) -bor ($cos -shl 16)); [BonsaiRecord]::PutWord($in, $to + 128, ((-$sin) -band 65535) -bor ($sin -shl 16))
        } }; return $in
    }
}
