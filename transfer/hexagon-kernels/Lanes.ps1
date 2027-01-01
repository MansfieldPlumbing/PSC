#requires -Version 7.4
# What stands between two ternary matrices of a language model: norm, gate, scales and bytes for a block of 64 tokens. TernaryKernels, in PSC's HexagonExecution faculty,
# does the matrices. Load the faculty first, and Rows.ps1, whose helpers for floats are used here; README.md says how.
#
# Blocks of rows between two matrices. A channel is a vector of int32 with 32 rows side by side, channels 128 bytes apart, a block of 64 rows in two halves. So what each row
# needs for itself, a scale, a sum of squares or a largest value, is one number in each lane, and the Hadamard transform needs no turning.
#   from a matrix:    AddSteps, Flip, OntoLanes
#   to the next one:  LanePeaks, Places, LaneSquares, NormFactors, LaneTimes, Hadamard, LanePeaks, ByteFactors, LaneBytes
# A factor of a lane is two int32: a mantissa M in the upper half of one, and places e to shift right, in vectors of 32: M / 2^15 / 2^e, with M from 2^14 to 2^15.
class LaneKernels {
    # Which of a tile's 64 rows stands in lane n of a block (32 and up are the second half): what LaneBytes' shuffles come to.
    static [int] Row([int]$n){ return (($n -shr 1) -band 1)+2*(($n -shr 2) -band 1)+4*($n -band 1)+($n -band 0x38) }
    # 32 rows of 32 int32 to 32 channels of 32 lanes.   r0 = x, r1 = y, 4,096 bytes a block, r2 = blocks, r3 = x's step from block to block (y's is 4,096), r4 = half: rows are in
    # AddSteps' order, 64 to a panel, and this takes the 32 that belong into lanes of that half (0 or 1, fixed in the code).
    static [hashtable[]] Flip([string]$Name,[int]$Half){
        $k=[StepList]::new($Name); $k.Enter(); $k.I('addi',29,29,-4224); $k.I('addi',5,29,127); $k.Imm(4,-128); $k.R3('and',5,5,4); $k.Imm(7,-4); $k.Loop(1,2,'block')
        # The highest bit of the lane number goes out and the highest of the row number comes in, four times on sixteen rows, then once more on all.
        foreach($n in 0,1){ $k.I('addi',12+$n,0,4096*$Half+1024+2048*$n) }
        foreach($odd in 0,1){ $w=[Weave]::new(); [int[]]$x=foreach($n in 0..15){ [int]$r=[LaneKernels]::Row(2*$n+$odd); $w.Load($r -lt 16 ? 12 : 13,128*(($r -band 15)-8)) }
            $x=[LaneKernels]::Rounds($w,$x,7,4); $k.I('addi',8,5,1024+2048*$odd); foreach($n in 0..15){ $w.Store($x[$n],8,128*($n-8)) }; $w.Into($k,0..31) }
        $w=[Weave]::new(); $k.I('addi',8,5,1024); $k.I('addi',9,5,3072); $k.I('addi',10,1,1024); $k.I('addi',11,1,3072)
        foreach($n in 0..15){ [int]$z=$w.Zip($w.Load(8,128*($n-8)),$w.Load(9,128*($n-8)),7); foreach($q in 0,1){ [int]$c=2*$n+$q; $w.Store($z+$q,$c -lt 16 ? 10 : 11,128*(($c -band 15)-8)) } }
        $w.Into($k,0..31); $k.R3('add',0,0,3); $k.Imm(4,4096); $k.R3('add',1,1,4); $k.Op('endloop1'); $k.I('addi',29,29,4224); $k.Leave(); return $k.Steps.ToArray()
    }
    # Rounds of shuffles over vectors that differ in the rounds' bits of their number, highest first: its bit comes into the lane, at what register r says.
    static [int[]] Rounds([Weave]$w,[int[]]$x,[int]$r,[int]$rounds){
        [int[]]$y=$x.Clone(); for([int]$h=$x.Length -shr 1;$rounds;$h=$h -shr 1){ $rounds--; for([int]$n=0;$n -lt $x.Length;$n++){ if($n -band $h){ continue }; [int]$z=$w.Zip($y[$n],$y[$n+$h],$r); $y[$n]=$z; $y[$n+$h]=$z+1 } }; return $y }
    # Adds a matrix's result to the rows that go through the model:  x += y M / 2^15 / 2^e   for each lane.   r0 = x, r1 = y, r2 = M and e, 256 bytes, r3 = channels / 4
    static [hashtable[]] OntoLanes([string]$Name){
        $k=[StepList]::new($Name); $k.Enter(); $k.Load('vload',30,2,0); $k.Load('vload',31,2,128); $k.Loop(0,3,'four'); $w=[Weave]::new()
        foreach($c in 0..3){ $w.Store($w.R3('vadd-w',$w.Load(0,128*$c),$w.R3('vasr-wv',$w.R3('vmpyo-w-h-rnd',$w.Load(1,128*$c),30),31)),0,128*$c) }
        $w.Into($k,0..29); foreach($r in 0,1){ $k.I('addi',$r,$r,512) }; $k.Op('endloop0'); $k.Leave(); return $k.Steps.ToArray()
    }
    # The largest |x| of each lane.   r0 = x, r1 = 128 bytes for them, r2 = channels / 4
    static [hashtable[]] LanePeaks([string]$Name){
        $k=[StepList]::new($Name); foreach($v in 0,1){ $k.R3('vxor',$v,$v,$v) }; $k.Loop(0,2,'four'); $w=[Weave]::new()
        foreach($c in 0..3){ $w.More('vmax-w',$c -band 1,$c -band 1,$w.One('vabs-w',$w.Load(0,128*$c))) }
        $w.Into($k,2..15); $k.I('addi',0,0,512); $k.Op('endloop0'); $k.R3('vmax-w',0,0,1); $k.Store('vstore',0,1,0); $k.Op('return'); return $k.Steps.ToArray()
    }
    # The places that bring each peak to 2^30 or more, and under 2^31.   r0 = peaks, r1 = places
    static [hashtable[]] Places([string]$Name){
        $k=[StepList]::new($Name); $k.Imm(2,32); $k.Loop(0,2,'lane'); $k.Load('load',3,0,0); [RowKernels]::Places($k,4,3,5); $k.Store('store',4,1,0); foreach($r in 0,1){ $k.I('addi',$r,$r,4) }; $k.Op('endloop0'); $k.Op('return'); return $k.Steps.ToArray() }
    # Sums of squares, over 2^44:  s = sum over channels of  (x 2^places)^2 / 2^44, room for 8,192 channels.   r0 = x, r1 = places, r2 = s, 128 bytes, r3 = channels / 4
    static [hashtable[]] LaneSquares([string]$Name){
        $k=[StepList]::new($Name); $k.Load('vload',2,1,0); foreach($v in 0,1){ $k.R3('vxor',$v,$v,$v) }; $k.Imm(4,13); $k.Loop(0,3,'four'); $w=[Weave]::new()
        foreach($c in 0..3){ [int]$u=$w.R3('vasl-wv',$w.Load(0,128*$c),2); $w.More('vadd-w',$c -band 1,$c -band 1,$w.R3('vmpyo-w-h-rnd',$w.By('vasr-w',$u,4),$u)) }
        $w.Into($k,3..15); $k.I('addi',0,0,512); $k.Op('endloop0'); $k.R3('vadd-w',0,0,1); $k.Store('vstore',0,2,0); $k.Op('return'); return $k.Steps.ToArray()
    }
    # What brings a row's root mean square to T, for LaneTimes:  c / sqrt(s + E 4^places)   as M and e.   r0 = s, r1 = places, r2 = M and e, 256 bytes,
    # r3 = c = T sqrt(channels) / 2^22, float; the result must stay under 1        r4 = E = channels (epsilon / unit^2) / 2^44, float, over 0
    static [hashtable[]] NormFactors([string]$Name){
        $k=[StepList]::new($Name); $k.Enter(); $k.Imm(5,32); $k.Loop(0,5,'lane'); $k.Load('load',6,0,0); $k.R2('conv-w2sf',6,6); $k.Load('load',7,1,0); $k.I('asl-i',7,7,24); $k.R3('add',7,7,4); $k.R3('sfadd',6,6,7)
        [RowKernels]::Root($k,8,6,9); $k.R3('sfmpy',8,8,3); [RowKernels]::Split($k,8,10,9); $k.Store('store',8,2,0); $k.Store('store',10,2,128); foreach($r in 0..2){ $k.I('addi',$r,$r,4) }; $k.Op('endloop0'); $k.Leave(); return $k.Steps.ToArray()
    }
    # A factor for each lane and one for each channel:  y = ((x 2^places) M / 2^15 / 2^e) g / 2^15      r0 = x, r1 = y (may be x), r2 = places, r3 = M and e, 256 bytes,
    # r4 = g, one int32 a channel with the number in its upper half, r5 = channels / 4
    static [hashtable[]] LaneTimes([string]$Name){
        $k=[StepList]::new($Name); $k.Load('vload',0,2,0); $k.Load('vload',1,3,0); $k.Load('vload',2,3,128); $k.Loop(0,5,'four'); foreach($c in 0..3){ $k.Load('load',6+$c,4,4*$c) }; $w=[Weave]::new()
        foreach($c in 0..3){ $w.Store($w.R3('vmpyo-w-h-rnd',$w.R3('vasr-wv',$w.R3('vmpyo-w-h-rnd',$w.R3('vasl-wv',$w.Load(0,128*$c),0),1),2),$w.One('vsplat',6+$c)),1,128*$c) }
        $w.Into($k,3..15); $k.I('addi',4,4,16); foreach($r in 0,1){ $k.I('addi',$r,$r,512) }; $k.Op('endloop0'); $k.Op('return'); return $k.Steps.ToArray()
    }
    # What takes a row's peak to 127, for LaneBytes, and what 1 is worth then.   r0 = peaks, r1 = places, r2 = factors, r3 = worth, floats, in units of x; 128 bytes each
    static [hashtable[]] ByteFactors([string]$Name){
        $k=[StepList]::new($Name); $k.Enter(); $k.Imm(5,32); $k.Loop(0,5,'lane'); $k.Load('load',6,0,0); $k.Imm(7,1); $k.R3('max',6,6,7); $k.R2('conv-w2sf',6,6); $k.Load('load',7,1,0); $k.I('asl-i',7,7,23); $k.R3('add',6,6,7)
        [RowKernels]::Root($k,8,6,9); $k.R3('sfmpy',8,8,8); $k.Float(9,127*[Math]::Pow(2,54)); $k.R3('sfmpy',8,8,9); $k.R2('conv-sf2w-chop',8,8); $k.I('lsr-i',8,8,16); $k.I('asl-i',10,8,16); $k.Store('store',10,2,0)
        $k.R2('conv-w2sf',6,8); [RowKernels]::Root($k,8,6,9); $k.R3('sfmpy',8,8,8); $k.Float(9,[Math]::Pow(2,38)); $k.R3('sfmpy',8,8,9); $k.R3('sub',8,8,7); $k.Store('store',8,3,0)
        foreach($r in 0..3){ $k.I('addi',$r,$r,4) }; $k.Op('endloop0'); $k.Leave(); return $k.Steps.ToArray()
    }
    # A block of 64 rows to the matrix unit's bytes, 128 + 127 x / peak, rounded.   r0, r1 = x, both halves, r2 = tiles, 2,048 bytes for 32 channels
    # r3 = four vectors: places and factors of the first half, then of the second, r4 = tiles
    static [hashtable[]] LaneBytes([string]$Name){
        $k=[StepList]::new($Name); $k.Enter(); foreach($n in 0..3){ $k.Load('vload',28+$n,3,128*$n) }; $k.Imm(5,0x40400000L); $k.R2('vsplat',27,5); $k.Imm(6,-4); $k.Imm(7,-1); $k.Loop(1,4,'tile')
        $w=[Weave]::new(); foreach($h in 0,1){ foreach($n in 0,1){ $k.I('addi',8+2*$h+$n,$h,1024+2048*$n) } }; foreach($n in 0,1){ $k.I('addi',12+$n,2,1024*$n) }; $x=[int[]]::new(16)
        foreach($c in 0..7){ foreach($h in 0,1){
            [int[]]$q=foreach($n in 0..3){ [int]$at=4*$c+$n; [int]$v=$w.R3('vadd-w',$w.R3('vmpyo-w-h-rnd',$w.R3('vasl-wv',$w.Load(8+2*$h+($at -shr 4),128*(($at -band 15)-8)),28+2*$h),29+2*$h),27); $w.R3('vadd-w',$v,$v) }
            $x[2*$c+$h]=$w.R3('vshuffo-b',$w.R3('vshuffo-h',$q[3],$q[1]),$w.R3('vshuffo-h',$q[2],$q[0])) } }
        $x=[LaneKernels]::Rounds($w,$x,6,3); foreach($turn in 0,1){ foreach($n in 0,1,4,5,8,9,12,13){ [int]$z=$w.Zip($x[$n],$x[$n+2],7); $x[$n]=$z; $x[$n+2]=$z+1 } }
        foreach($n in 0..15){ [int]$to=(($n -shr 1) -band 1)+2*(($n -shr 2) -band 1)+4*($n -shr 3)+8*($n -band 1); $w.Store($x[$n],12+($to -shr 3),128*($to -band 7)) }
        $w.Into($k,0..26); $k.Imm(5,4096); foreach($r in 0,1){ $k.R3('add',$r,$r,5) }; $k.I('addi',2,2,2048); $k.Op('endloop1'); $k.Leave(); return $k.Steps.ToArray()
    }
    # Floats as M and e:  M / 2^15 / 2^e = worth c, which must be under 1 and over 0.   r0 = floats, r1 = M and e, 256 bytes, r2 = c
    static [hashtable[]] LaneFactors([string]$Name){
        $k=[StepList]::new($Name); $k.Imm(3,32); $k.Loop(0,3,'lane'); $k.Load('load',4,0,0); $k.R3('sfmpy',4,4,2); [RowKernels]::Split($k,4,5,6); $k.Store('store',4,1,0); $k.Store('store',5,1,128); foreach($r in 0,1){ $k.I('addi',$r,$r,4) }; $k.Op('endloop0'); $k.Op('return'); return $k.Steps.ToArray() }
    # y = silu(g) u, silu(g) = max(g, 0) - |g| / (1 + e^|g|).    r0 = g, r1 = u, r2 = y (may be either), r3 = M and e that bring g to 2^20 = 1 (up to 2,048), then the places of u, 384 bytes,
    # r4 = GateTable, r5 = channels / 4       1 in y is worth 2^(11 - places) of u's.
    # RowKernels' table without its half a step, which belongs to a shift that isn't here.
    static [byte[]] GateTable(){ $t=[RowKernels]::GateTable(); for([int]$n=0;$n -lt 128;$n+=2){ [BitConverter]::GetBytes([int16]([BitConverter]::ToInt16($t,$n)-32)).CopyTo($t,$n) }; return $t }
    static [hashtable[]] LaneGate([string]$Name){
        $k=[StepList]::new($Name); $k.Enter(); foreach($n in 0..2){ $k.Load('vload',29+$n,3,128*$n) }; $k.Load('vload',28,4,0); $k.Load('vload',27,4,128); $k.R3('vxor',26,26,26); $k.Imm(9,511); $k.R2('vsplat-h',24,9)
        [int[]]$part=3,4,6,7; foreach($n in 0..3){ $k.Imm($part[$n],$n) }; $k.Imm(10,9); $k.Imm(11,6); $k.Imm(12,8); $k.Imm(13,16); $k.Imm(14,11); $k.Loop(0,5,'four')
        foreach($q in 0,1){ foreach($h in 0,1){ [int]$c=2*$q+$h; $k.Load('vload',$c,0,128*$c); $k.R3('vmpyo-w-h-rnd',$c,$c,29); $k.R3('vasr-wv',$c,$c,30); $k.R2('vabs-w',4+$c,$c); $k.R3('vasr-w',4+$c,4+$c,12); $k.R3('vmax-w',$c,$c,26) }
            $k.R3('vsat-h-w',8+$q,5+2*$q,4+2*$q); $k.R3('vasr-h',10+$q,8+$q,10); $k.R3('vand',8+$q,8+$q,24); $k.R3('vasl-h',8+$q,8+$q,11) }
        $k.R3('vshuffe-b',10,11,10); foreach($n in 0..3){ [string]$op=$n ? 'vlut16-or' : 'vlut16'; $k.Look($op,16,10,28,$part[$n]); $k.Look($op,18,10,27,$part[$n]) }
        foreach($q in 0,1){ $k.R3('vmpy-h-rnd-sat',8+$q,8+$q,18+$q); $k.R3('vadd-h-sat',8+$q,8+$q,16+$q); $k.R3('vasl-w',4+2*$q,8+$q,13); $k.R3('vlsr-uw',4+2*$q,4+2*$q,14); $k.R3('vlsr-uw',5+2*$q,8+$q,14) }
        foreach($c in 0..3){ $k.R3('vsub-w',$c,$c,4+$c); $k.Load('vload',12+$c,1,128*$c); $k.R3('vasl-wv',12+$c,12+$c,31); $k.R3('vmpyo-w-h-rnd',$c,$c,12+$c); $k.Store('vstore',$c,2,128*$c) }
        foreach($r in 0..2){ $k.I('addi',$r,$r,512) }; $k.Op('endloop0'); $k.Leave(); return $k.Steps.ToArray()
    }
}
