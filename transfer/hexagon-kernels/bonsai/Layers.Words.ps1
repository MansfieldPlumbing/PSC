# What a whole run through Bonsai 2.5 27B's 64 layers comes to: the next word at each of 128 positions, by exact arithmetic from the x that the calls left behind layer 63, held against the same from the double-precision reference's x. So what is
# compared here is only the layers' work; the end's own program has its own check (Ends.Fixtures.ps1). PSC compiles it behind that file (New-FixtureAssembly.ps1 -Source).
class NextWords {
    [int]$Threads; [TensorModel]$File; [BonsaiMatrix]$Table; [double[]]$Gains; [double[]]$Signs; [Collections.Generic.List[string]]$Said
    NextWords([string]$weights, [int]$threads) {
        $this.Threads = $threads; $this.File = [Safetensors]::Open($weights); $this.Table = [EndFixture]::Table($this.File, 'lm_head', $threads); $this.Gains = [EndFixture]::Gains($this.File); $this.Signs = [EndFixture]::Signs($this.File); $this.Said = [Collections.Generic.List[string]]::new()
    }
    # 64 rows of x to 64 rows of logits
    [double[]] Logits([double[]]$x) {
        [double[]]$z = [BonsaiPlain]::Spin([BonsaiPlain]::Norm($x, $this.Gains, 1.0 / 5120), $this.Signs); [ExactLayer]$exact = [ExactLayer]::new($this.File, 0, $this.Threads); $exact.Across = [BonsaiPlain]::About($z); $exact.Sums = [double[]]::new(64 * $this.Table.Outputs)
        [RecordThread]::Run(4, $this.Threads, $this.Table, $null, $null, $null, $exact); return $exact.Sums
    }
    # the likeliest word of a row, how far it is ahead of the second, and the log of the probability that the row gives to word $next; $next below 0 asks for none
    [double[]] Row([double[]]$z, [int]$r, [int]$next) {
        [int]$many = $this.Table.Outputs; [int]$at = $r * $many; [int]$best = -1; [double]$top = -1e30; [double]$second = -1e30
        for ([int]$i = 0; $i -lt $many; $i++) { [double]$v = $z[$at + $i]; if ($v -gt $top) { $second = $top; $top = $v; $best = $i } elseif ($v -gt $second) { $second = $v } }
        [double]$all = 0.0; for ([int]$i = 0; $i -lt $many; $i++) { $all += [Math]::Exp($z[$at + $i] - $top) }; [double]$its = 0.0; if ($next -ge 0) { $its = $z[$at + $next] - $top - [Math]::Log($all) }; return [double[]]@($best, ($top - $second), $its)
    }
    # $x: 2,621,440 bytes, 128 rows in parts of 2^-20. The limit, the end's own (EndCheck.Near): where the reference's first word is more than 0.25 ahead of its second, the word behind the last row has to be the same
    [void] Hold([byte[]]$x, [string]$values) {
        [double[]]$ones = [double[]]::new(64); for ([int]$i = 0; $i -lt 64; $i++) { $ones[$i] = [Math]::Pow(2, -20) }; [string[]]$text = [IO.File]::ReadAllText([IO.Path]::Combine($values, 'tokens.txt')).Trim().Split(' ')
        [int]$same = 0; [int]$clear = 0; [int]$kept = 0; [double]$loss = 0.0; [double]$exactLoss = 0.0; [int]$counted = 0; [int]$mine = -1; [int]$its = -1; [double]$ahead = 0.0
        for ([int]$g = 0; $g -lt 2; $g++) {
            [double[]]$want = [BonsaiFixture]::Numbers([IO.Path]::Combine($values, "layer63/block$g/exact/x2.f32")); [double[]]$got = [AttentionPlain]::Numbers($x, 1310720 * $g, 64, 5120, 20480, $ones); [double[]]$off = [BonsaiPlain]::Off($want, $got, 5120)
            $this.Said.Add("x behind layer 63, rows $(64 * $g) on: $((100 * $off[0]).ToString('0.000')) % off exact, the worst number $((100 * $off[1]).ToString('0.00')) % of its row's largest"); [double[]]$right = $this.Logits($want); [double[]]$made = $this.Logits($got)
            for ([int]$r = 0; $r -lt 64; $r++) {
                [int]$next = -1; [int]$place = 64 * $g + $r + 1; if ($place -lt $text.Length) { $next = [int]::Parse($text[$place]) }; [double[]]$a = $this.Row($right, $r, $next); [double[]]$b = $this.Row($made, $r, $next)
                if ($a[0] -eq $b[0]) { $same++ }; if ($a[1] -gt 0.25) { $clear++; if ($a[0] -eq $b[0]) { $kept++ } }; if ($next -ge 0) { $counted++; $exactLoss -= $a[2]; $loss -= $b[2] }; $its = [int]$a[0]; $mine = [int]$b[0]; $ahead = $a[1]
            }
        }
        $this.Said.Add("the likeliest next word is the reference's at $same of 128 positions, and at $kept of the $clear where its first is more than 0.25 ahead"); $this.Said.Add("the text's own next word costs $(($loss / $counted).ToString('0.0000')) on average, with the reference's x $(($exactLoss / $counted).ToString('0.0000'))")
        [string]$line = "behind the last row: token $mine, the reference has $its, $($ahead.ToString('0.00')) ahead"; if ($ahead -gt 0.25 -and $mine -ne $its) { throw "Another word than the reference's. $line" }; $this.Said.Add($line)
    }
    [void] Close() { $this.File.Close() }
}
