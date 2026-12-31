#requires -Version 7.4
# Vector kernels for ternary weights with a step size for each 128 inputs, as in Prism's PTQ1_0. See Kernels.ps1 for StepList.
#
# In memory a block of 128 weights is 28 bytes: 26 with five weights each, and a step. The matrix unit takes 2 bits a weight, so it is 32 there. The weights
# are unpacked on their way through fast memory, once for each block of tokens, and main memory only has to give 7 bits for each 8.
#
# A panel is 32 outputs by 256 inputs in 14 vectors: 13 of packed weights, then 64 steps of 16 bits, 2 o + b for output o and block b of 128 inputs.
# A byte holds the digits a b c d e, each 0, 1 or 2 for the weights -1, 0 and 1: ceil(256 (81 a + 27 b + 9 c + 3 d + e) / 243), the code of PTQ1_0. So 27 times it has
# a b c above its low 8 bits, and 9 times what stays has d e. Which weight a digit is was chosen to need the fewest steps here; Place says it.
class TernaryKernels {
    # Where digit g of vector n goes: 4 v + j, for 2-bit field j of all bytes of output vector v. -1 for the one digit of 65 that is left over (it is 1, so that the byte is legal).
    static [int] Place([int]$n,[int]$g){
        if($g -lt 3){ if($n -gt 2){ return 4*($n-3)+$g }; return 4*(3*$n+$g)+3 }              # a b c: whole in one output, or the fourth weight of three
        if($n -eq 12){ if($g -eq 3){ return 39 }; return -1 }
        return 4*(10+($n -shr 1))+2*($n -band 1)+$g-3
    }
    # The weight of field j in byte p of output vector v (0 to 15): block 8 (0 or 1), output o, input i of its 128. As the matrix unit reads 2-bit weights.
    static [int[]] Weight([int]$v,[int]$p,[int]$j){ return [int[]](($v -shr 3),($p -shr 2),(16*($v -band 7)+($p -band 3)+4*$j)) }
    # Tables for the lookups: seven vectors. a b c in fields 0 to 2; a, b or c alone in field 3; d e in fields 0 and 1, or 2 and 3; d alone in field 3.
    static [byte[]] Tables(){
        $all=[byte[]]::new(896); [int[]]$code=3,0,1
        for([int]$x=0;$x -lt 27;$x++){ [int]$a=$code[[Math]::Floor($x/9)]; [int]$b=$code[[Math]::Floor($x/3)%3]; [int]$c=$code[$x%3]; $all[2*$x]=$a+4*$b+16*$c; $all[128+2*$x]=64*$a; $all[256+2*$x]=64*$b; $all[384+2*$x]=64*$c }
        for([int]$x=0;$x -lt 9;$x++){ [int]$d=$code[[Math]::Floor($x/3)]; [int]$e=$code[$x%3]; $all[512+2*$x]=$d+4*$e; $all[640+2*$x]=16*$d+64*$e; $all[768+2*$x]=64*$d }
        return $all
    }
    # Packed weights to the matrix unit's 2 bits (weight.c: 0, 1, -2, -1).
    # r0 = panels, 1,792 bytes each   r1 = 2-bit weights, 2,048 bytes a panel: 1,024 for each block of 128 inputs   r2 = panels   r3 = steps, 128 bytes a panel   r4 = Tables
    static [hashtable[]] Unpack([string]$Name){
        $k=[StepList]::new($Name); foreach($n in 0..6){ $k.Load('vload',25+$n,4,128*$n) }; $k.Imm(5,0x1B1B1B1BL); $k.Imm(6,0x09090909L); $k.Imm(7,0)
        $k.I('addi',8,0,896); $k.I('addi',9,1,1024); $k.Loop(0,2,'panel'); $w=[Weave]::new(); [int]$three=0; [int]$single=0; $half=@{}
        foreach($n in 0,3,4,5,1,6,7,8,2,9,10,11,12){
            [int]$x=$w.By('vmpy-hh-ub-ub',$w.Load($n -lt 7 ? 0 : 8,128*($n%7)),5); [int]$abc=$w.R3('vshuffo-b',$x+1,$x)
            [int]$y=$w.By('vmpy-hh-ub-ub',$w.R3('vshuffe-b',$x+1,$x),6); [int]$de=$w.R3('vshuffo-b',$y+1,$y)
            if($n -lt 3){ $three=$abc; $single=0 }
            else{ [int]$out=$n-3; [int]$fourth=$n -lt 12 ? $w.Look($three,26+$single,7) : $w.Look($de,31,7); $single++; $w.Store($w.R3('vor',$w.Look($abc,25,7),$fourth),$out -lt 8 ? 1 : 9,128*($out%8)) }
            if($n -lt 12){ [int]$pair=$n -shr 1; [int]$two=$w.Look($de,29+($n -band 1),7); if($half.ContainsKey($pair)){ $w.Store($w.R3('vor',$half[$pair],$two),9,128*(2+$pair)) }else{ $half[$pair]=$two } }
        }
        $w.Store($w.Load(8,768),3,0); $w.Into($k,0..24)
        $k.I('addi',3,3,128); foreach($r in 0,8){ $k.I('addi',$r,$r,1792) }; foreach($r in 1,9){ $k.I('addi',$r,$r,2048) }
        $k.Op('endloop0'); $k.Op('return'); return $k.Steps.ToArray()
    }
    # The steps of a panel, 2 o + b, as two vectors: the first block's twice each, then the second's.
    # r0 = steps, 128 bytes a panel   r1 = twice as many   r2 = panels
    static [hashtable[]] TwinSteps([string]$Name){
        $k=[StepList]::new($Name); $k.Loop(0,2,'panel'); $k.Load('vload',0,0,0); $k.R3('vshuffe-h',1,0,0); $k.R3('vshuffo-h',2,0,0); $k.StorePair(1,1); $k.I('addi',0,0,128); $k.I('addi',1,1,256); $k.Op('endloop0'); $k.Op('return'); return $k.Steps.ToArray() }
    # Sums of blocks times their steps:  y[row, o] += sum over blocks b of  step[b, o] p[b, row, o]     64 rows, 32 outputs, int32 that wraps around
    # The matrix unit leaves p in two tiles of bytes, low and high, as :after.ub writes 64 rows: byte 128 (row / 4) + 4 o + row % 4. |p| is at most 128 times 255, so it fits 16 bits.
    # r0 = low tiles, 2,048 bytes a block   r1 = high tiles   r2 = steps from TwinSteps   r3 = y, 128 bytes a row   r4 = groups of four blocks
    static [hashtable[]] AddSteps([string]$Name){
        $k=[StepList]::new($Name); $k.Enter(); $k.Imm(5,4); $k.Loop(1,5,'rows'); $k.I('addi',6,0,0); $k.I('addi',7,1,0); $k.I('addi',8,2,0); foreach($n in 1..3){ $k.I('addi',8+$n,3,512*$n) }
        foreach($v in 0..3){ foreach($q in 0..3){ $k.Load('vload',4*$v+(0,2,1,3)[$q],$v ? 8+$v : 3,128*$q) } }
        $k.Loop(0,4,'blocks'); foreach($n in 1..3){ $k.I('addi',11+$n,6,2048*$n); $k.I('addi',14+$n,7,2048*$n) }; $w=[Weave]::new()
        foreach($b in 0..3){ [int]$s=$w.Load(8,128*$b)
            foreach($v in 0..3){ [int]$l=$w.Load($b ? 11+$b : 6,128*$v); [int]$h=$w.Load($b ? 14+$b : 7,128*$v); $w.More('vmpy-acc-ww-h-h',4*$v,$w.R3('vshuffe-b',$h,$l),$s); $w.More('vmpy-acc-ww-h-h',4*$v+2,$w.R3('vshuffo-b',$h,$l),$s) } }
        $w.Into($k,16..31); foreach($r in 6,7){ $k.I('addi',$r,$r,8192) }; $k.I('addi',8,8,512); $k.Op('endloop0')
        foreach($v in 0..3){ foreach($q in 0..3){ $k.Store('vstore',4*$v+(0,2,1,3)[$q],$v ? 8+$v : 3,128*$q) } }
        $k.I('addi',3,3,2048); foreach($r in 0,1){ $k.I('addi',$r,$r,512) }; $k.Op('endloop1'); $k.Leave(); return $k.Steps.ToArray()
    }
    # Walsh-Hadamard transform of 1,024 channels, in place and exact:  y[c] = sum over d of (-1)^(ones in c and d) x[d]
    # Channels are 128 bytes apart, 32 rows of int32 side by side; more rows are more calls. Sums grow by at most 10 bits. In the model it is divided by 32, which belongs to the scale.
    # r0 = the 1,024 vectors. First sixteens of neighbors, then eights 16 and 128 channels apart.
    static [hashtable[]] Hadamard([string]$Name){
        $k=[StepList]::new($Name); $k.Enter(); $k.Imm(5,64); $k.I('addi',6,0,1024); $k.Loop(0,5,'near'); $w=[Weave]::new(); [int[]]$x=foreach($n in 0..15){ $w.Load(6,128*($n-8)) }
        $x=[TernaryKernels]::Turn($w,$x); foreach($n in 0..15){ $w.Store($x[$n],6,128*($n-8)) }; $w.Into($k,0..31); $k.I('addi',6,6,2048); $k.Op('endloop0')
        foreach($far in 16,128){ [int]$sets=128/$far
            $k.Imm(5,$sets); $k.Loop(1,5,"set$far"); foreach($n in 0..7){ if($n -lt 2){ $k.I('addi',6+$n,0,128*$far*$n) }else{ $k.Imm(4,128*$far*$n); $k.R3('add',6+$n,0,4) } }; $k.Imm(5,$far/4); $k.Loop(0,5,"far$far"); $w=[Weave]::new()
            foreach($c in 0..3){ $x=foreach($n in 0..7){ $w.Load(6+$n,128*$c) }; $x=[TernaryKernels]::Turn($w,$x); foreach($n in 0..7){ $w.Store($x[$n],6+$n,128*$c) } }
            $w.Into($k,0..31); foreach($n in 0..7){ $k.I('addi',6+$n,6+$n,512) }; $k.Op('endloop0'); if($sets -gt 1){ $k.I('addi',0,0,16384) }else{ $k.Imm(4,0) }; $k.Op('endloop1'); if($sets -gt 1){ $k.Imm(4,-16384*$sets); $k.R3('add',0,0,4) } }
        $k.Leave(); return $k.Steps.ToArray()
    }
    static [int[]] Turn([Weave]$w,[int[]]$x){ [int[]]$y=$x.Clone(); for([int]$h=1;$h -lt $y.Length;$h*=2){ for([int]$n=0;$n -lt $y.Length;$n++){ if($n -band $h){ continue }; [int]$a=$y[$n]; [int]$b=$y[$n+$h]; $y[$n]=$w.R3('vadd-w',$a,$b); $y[$n+$h]=$w.R3('vsub-w',$a,$b) } }; return $y }
}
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
