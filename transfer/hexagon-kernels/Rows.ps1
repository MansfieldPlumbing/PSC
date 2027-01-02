#requires -Version 7.4
# Vector kernels for one row at a time: what a language model does for each token that it writes. StepList is PSC's, in its HexagonExecution faculty.
# The matrix unit works on 32 rows at once and would do 31 empty ones here, so this is all vector unit, and a token costs mostly the reading of weights.
#
# Numbers of a row are int32 with one scale for the whole row, held by the caller as a float. What goes into a matrix is int8, scaled so that the
# row's largest value is 127. Weights are 4 bits with a scale for each block of 32 inputs, the numbers of GGUF's Q4_0, in another order.
class RowKernels {
    # ---- 4-bit weights by one row ----
    #   y[o] = sum over blocks b of  scale[b, o] * sum over the block's 32 inputs i of  (n[i, o] - 8) x[i]       int32, exact where it fits
    # Panels: for each 32 outputs, for each two blocks of 32 inputs, 9 vectors: 4 of the first block's weights, 4 of the second's, one of scales (4.5 bits a weight).
    #   byte 4 o + q of a block's vector j holds n for input 8 j + q in its low half and for input 8 j + 4 + q in its high half; scales are int16, 2 o + (block & 1)
    # Two groups of 32 outputs go side by side and use the same inputs; what ends a block is done while the next one is multiplied.
    # r0 = panels, r1 = x, int8 from -127 to 127, r2 = record: 0 pairs of groups, 4 sets of four blocks, 8 address of the blocks' numbers: int16, -8 times each block's sum
    # of x      r3 = y
    static [hashtable[]] NibbleRow([string]$Name){
        $k=[StepList]::new($Name); $k.Enter(); $k.Load('load',14,2,0); $k.Load('load',15,2,4); $k.Load('load',13,2,8); $k.Imm(4,0x0F0F0F0FL); $k.R2('vsplat',30,4); $k.Imm(4,0xF0F0F0F0L); $k.R2('vsplat',31,4); $k.Imm(12,4)
        $k.Imm(5,2304); $k.R3('mpyi',16,15,5)                                                                          # from one group's panel to the next
        $k.Loop(1,14,'group'); $k.I('addi',10,1,0); $k.I('addi',11,13,0); $k.R3('add',17,0,16); $k.R3('vxor',28,28,28); $k.R3('vxor',29,29,29); for([int]$v=8;$v -le 15;$v++){ $k.R3('vxor',$v,$v,$v) }; $k.R3('vxor',26,26,26); $k.R3('vxor',27,27,27); $k.R3('vxor',25,25,25)
        $k.Loop(0,15,'four')
        foreach($h in [int[]]@(0,1)){ [int]$now=8*$h; [int]$was=8-$now
            for([int]$v=0;$v -le 7;$v++){ [int]$r=([int[]]@(6,8,18,20))[$v%4]; [int]$t=16+4*($v%2)
                $k.Load('load-d',$r,10,8*$v+64*$h)
                foreach($g in [int[]]@(0,1)){ [int]$at=$g ? 17 : 0; $k.Load('vload',$t+2*$g,$at,128*$v); $k.R3('vand',$t+2*$g+1,$t+2*$g,31); $k.R3('vand',$t+2*$g,$t+2*$g,30)
                    [int]$to=$now+4*$g+2*($v -shr 2); [string]$op=$v%4 ? 'vrmpy-acc-w-ub-b' : 'vrmpy-w-ub-b'; $k.R3($op,$to,$t+2*$g,$r); $k.R3($op,$to+1,$t+2*$g+1,$r+1) }
                # The pair of blocks before this one: high halves stood 16 times too large; both blocks' sums side by side, their -8, their scales.
                if($v -lt 2){ foreach($g in [int[]]@(0,1)){ [int]$from=$was+4*$g+2*$v; $k.R3('vasr-w-acc',$from,$from+1,12) } }
                if($v -eq 2){ foreach($g in [int[]]@(0,1)){ $k.R3('vshuffe-h',$was+4*$g,$was+4*$g+2,$was+4*$g); $k.R3('vadd-h',$was+4*$g,$was+4*$g,25) } }
                if($v -eq 4){ foreach($g in [int[]]@(0,1)){ $k.R3('vdmpy-acc-w-h-h-sat',28+$g,$was+4*$g,26+$g) } }
            }
            $k.Load('load',4,11,4*$h); $k.R2('vsplat',25,4); $k.I('addi',0,0,1024); $k.I('addi',17,17,1024); $k.Load('vload',26,0,0); $k.Load('vload',27,17,0); $k.I('addi',0,0,128); $k.I('addi',17,17,128)
        }
        $k.I('addi',10,10,128); $k.I('addi',11,11,8); $k.Op('endloop0')
        foreach($g in [int[]]@(0,1)){ [int]$a=8+4*$g; foreach($b in [int[]]@(0,2)){ $k.R3('vasr-w-acc',$a+$b,$a+$b+1,12) }; $k.R3('vshuffe-h',$a,$a+2,$a); $k.R3('vadd-h',$a,$a,25); $k.R3('vdmpy-acc-w-h-h-sat',28+$g,$a,26+$g); $k.Store('vstore',28+$g,3,128*$g) }
        $k.I('addi',3,3,256); $k.I('addi',0,17,0); $k.Op('endloop1'); $k.Leave(); return $k.Steps.ToArray()
    }

    # ---- Helpers ----
    # r{e} = 30 - floor(log2 r{x}), the places that bring a peak just under 2^31; r{x} becomes a float.
    static [void] Places([StepList]$k,[int]$e,[int]$x,[int]$t){ $k.Imm($t,1); $k.R3('max',$x,$x,$t); $k.R2('conv-w2sf',$x,$x); $k.I('lsr-i',$t,$x,23); $k.Imm($e,157); $k.R3('sub',$e,$e,$t) }
    # A float below 1 in r{f} as Q31 r{f} and places r{e}: f = r{f} / 2^31 / 2^r{e}. r{t} is lost.
    static [void] Split([StepList]$k,[int]$f,[int]$e,[int]$t){ $k.I('lsr-i',$t,$f,23); $k.Imm($e,126); $k.R3('sub',$e,$e,$t); $k.I('addi',$t,$e,31); $k.I('asl-i',$t,$t,23); $k.R3('add',$f,$f,$t); $k.R2('conv-sf2w-chop',$f,$f) }
    # r{y} = 1 / sqrt(r{x}), float; r{x} and r{t} are lost, r24 and r25 are 0.5 and 1.5.
    static [void] Root([StepList]$k,[int]$y,[int]$x,[int]$t){ $k.Float(24,0.5); $k.Float(25,1.5); $k.Steps.Add(@{Op='sfinvsqrta';d=$y;e=1;s=$x}); $k.InverseRoot($y,$x,$t,24,25) }
    # The largest lane of v{v}, all equal afterwards; v{t} and r7 are lost. Lane is 2 or 4 bytes.
    static [void] Fold([StepList]$k,[string]$op,[int]$v,[int]$t,[int]$lane){ for([int]$n=64;$n -ge $lane;$n=$n -shr 1){ if($n -lt 8){ $k.Steps.Add(@{Op='valign-imm';d=$t;s=$v;t=$v;i=$n}) }else{ $k.Imm(7,$n); $k.Align($t,$v,$v,7) }; $k.R3($op,$v,$v,$t) } }
    # r{g} = 127 * 32,768 / r{p}, at most 32,767, for a peak r{p} of 16 bits: what takes the peak to 127. Also as float in r{f}. r{x}, r{t}, r24, r25 are lost.
    static [void] ToByte([StepList]$k,[int]$g,[int]$f,[int]$p,[int]$x,[int]$t){ [RowKernels]::ToByte($k,$g,$f,$p,$x,$t,127) }
    static [void] ToByte([StepList]$k,[int]$g,[int]$f,[int]$p,[int]$x,[int]$t,[int]$Top){ $k.Imm($t,1); $k.R3('max',$p,$p,$t); $k.R2('conv-w2sf',$x,$p); [RowKernels]::Root($k,$f,$x,$t); $k.R3('sfmpy',$f,$f,$f); $k.Float($t,$Top*32764.0); $k.R3('sfmpy',$f,$f,$t); $k.R2('conv-sf2w-chop',$g,$f); $k.Imm($t,32767); $k.R3('min',$g,$g,$t); $k.R2('conv-w2sf',$f,$g) }

    # ---- A row of int32 to bytes, for a matrix ----
    #   b = x w / (largest |x w|) * 127       Norm: the row's root mean square is divided out of the scale, so b factor = (RMS norm of x) w
    # r0 = x, int32, sets of 64     r1 = b     r2 = record: 0 sets of 64 (even), 4 address of the blocks' sums (int16, -8 times each 32 bytes' sum, 124 bytes of room after them),
    # 8 scratch, 128 bytes a set, 12 where the factor goes, 16 what to multiply it by (float); 128 to 383 scratch      r3 = w, int16, each 64 in the order 0, 32, 1, 33, ...
    # factor = value of 1 in b: x w = b factor, times the number at 16. Norm leaves 1e-6 out of the mean of squares.
    static [hashtable[]] RowBytes([string]$Name,[bool]$Norm){
        $k=[StepList]::new($Name); $k.Enter(); $k.Load('load',15,2,0); $k.Load('load',16,2,4); $k.Load('load',17,2,8)
        $k.I('addi',10,0,0); $k.R3('vxor',0,0,0); $k.Loop(0,15,'peak'); foreach($q in [int[]]@(0,1)){ $k.Load('vload',1+$q,10,128*$q); $k.R2('vabs-w',1+$q,1+$q) }; $k.R3('vmax-w',1,1,2); $k.R3('vmax-w',0,0,1); $k.I('addi',10,10,256); $k.Op('endloop0')
        [RowKernels]::Fold($k,'vmax-w',0,1,4); $k.Store('vstore',0,2,128); $k.Load('load',4,2,128); [RowKernels]::Places($k,6,4,5)
        $k.I('addi',10,0,0); $k.I('addi',11,3,0); $k.I('addi',12,17,0); $k.Imm(7,3); foreach($v in [int[]]@(0,20,21)){ $k.R3('vxor',$v,$v,$v) }
        $k.Loop(0,15,'times'); foreach($q in [int[]]@(0,1)){ $k.Load('vload',1+$q,10,128*$q); $k.R3('vasl-w',1+$q,1+$q,6) }; $k.R3('vshuffo-h',3,2,1); $k.Load('vload',4,11,0); $k.R3('vmpy-h-rnd-sat',5,3,4)
        if($Norm){ $k.R3('vasr-h',6,3,7); $k.R3('vmpy-acc-ww-h-h',20,6,6) }
        $k.Store('vstore',5,12,0); $k.R2('vabs-h-sat',5,5); $k.R3('vmax-h',0,0,5); $k.I('addi',10,10,256); $k.I('addi',11,11,128); $k.I('addi',12,12,128); $k.Op('endloop0')
        [RowKernels]::Fold($k,'vmax-h',0,1,2); $k.Store('vstore',0,2,128); $k.Load('load',4,2,128); $k.Imm(5,65535); $k.R3('and',4,4,5); [RowKernels]::ToByte($k,8,9,4,18,19)
        # factor = 2^(46 - places) / g, or with Norm 2^27 / (g sqrt(sum / count))
        $k.R2('conv-w2sf',18,8); [RowKernels]::Root($k,9,18,19); $k.R3('sfmpy',9,9,9); $k.Load('load',18,2,16); $k.R3('sfmpy',9,9,18)
        if($Norm){ $k.Store('vstore',20,2,128); $k.Store('vstore',21,2,256); $k.Imm(20,0); $k.Imm(12,64); $k.I('addi',11,2,128); $k.Loop(0,12,'sum'); $k.Load('load',4,11,0); $k.R2('conv-w2sf',4,4); $k.R3('sfadd',20,20,4); $k.I('addi',11,11,4); $k.Op('endloop0')
            [RowKernels]::Root($k,21,20,19); $k.R3('sfmpy',9,9,21)                               # 1 / sqrt(sum) sqrt(count)
            $k.I('asl-i',4,15,6); $k.R2('conv-w2sf',4,4); $k.I('addi',20,4,0); [RowKernels]::Root($k,21,20,19); $k.R3('sfmpy',21,21,4); $k.R3('sfmpy',9,9,21); $k.Float(18,134217728.0); $k.R3('sfmpy',9,9,18) }
        else{ $k.Imm(18,173); $k.R3('sub',18,18,6); $k.I('asl-i',18,18,23); $k.R3('sfmpy',9,9,18) }
        $k.Load('load',18,2,12); $k.Store('store',9,18,0)
        [RowKernels]::Bytes($k); $k.Leave(); return $k.Steps.ToArray()
    }
    # The end of RowBytes and GateBytes: int16 at r17, r15 sets, times r8 to bytes at r1 and sums at r16.
    static [void] Bytes([StepList]$k){
        $k.R2('vsplat-h',30,8); $k.R3('vxor',29,29,29); $k.I('addi',12,17,0); $k.I('lsr-i',15,15,1); for([int]$n=0;$n -le 3;$n++){ $k.Imm(4+$n,8*(1 -shl $n)) }; $k.Imm(9,3); $k.Loop(0,15,'bytes')
        foreach($q in [int[]]@(0,1)){ $k.Load('vload',$q,12,128*$q); $k.R3('vmpy-h-rnd-sat',$q,$q,30) }; foreach($q in [int[]]@(0,1)){ $k.R2('vdeal-h',2+$q,$q) }; $k.R3('vpacke-b',4,3,2); $k.Store('vstore',4,1,0)
        foreach($q in [int[]]@(0,1)){ $k.Steps.Add(@{Op='valign-imm';d=(6+$q);s=$q;t=$q;i=4}); $k.R3('vadd-h',$q,$q,6+$q) }
        for([int]$r=4;$r -le 7;$r++){ foreach($q in [int[]]@(0,1)){ $k.Align(6+$q,$q,$q,$r); $k.R3('vadd-h',$q,$q,6+$q) } }
        foreach($q in [int[]]@(0,1)){ $k.R3('vasl-h',$q,$q,9); $k.R3('vsub-h',$q,29,$q); $k.Store('vstore-u',$q,16,0); $k.I('addi',16,16,4) }
        $k.I('addi',12,12,256); $k.I('addi',1,1,128); $k.Op('endloop0')
    }

    # ---- Gate: SiLU of one row times another, to bytes ----
    #   b factor = silu(g) u, where silu(g) = max(g, 0) - |g| / (1 + e^|g|)
    # r0 = g, r1 = b, r2 = record: 0 to 16 as RowBytes, with 16 the value of 1 in u; 20 the value of 1 in g over what stands at the address in 24, floats; 128 scratch; 384 GateTable
    # r3 = u       Both int32. g counts up to 64, in steps of 1/512.
    static [double] Hump([double]$t){return $t/(1+[Math]::Exp($t))}
    static [byte[]] GateTable(){
        $bytes=[byte[]]::new(256)                       # 64 straight pieces over 0 .. 8: value, with half a step, and rise, Q15
        for([int]$n=0;$n -lt 64;$n++){ [double]$y0=[RowKernels]::Hump($n/8.0); [double]$y1=[RowKernels]::Hump(($n+1)/8.0); [double]$mid=[RowKernels]::Hump(($n+0.5)/8.0)-($y0+$y1)/2; [int]$at=$n -lt 32 ? 4*$n : 4*($n-32)+2
            [BitConverter]::GetBytes([int16][Math]::Round(32768*($y0+$mid/2)+32)).CopyTo($bytes,$at); [BitConverter]::GetBytes([int16][Math]::Round(32768*($y1-$y0))).CopyTo($bytes,128+$at) }
        return $bytes
    }
    static [hashtable[]] GateBytes([string]$Name){
        $k=[StepList]::new($Name); $k.Enter(); $k.Load('load',15,2,0); $k.Load('load',16,2,4); $k.Load('load',17,2,8)
        $k.I('addi',10,3,0); $k.R3('vxor',0,0,0); $k.Loop(0,15,'peak'); foreach($q in [int[]]@(0,1)){ $k.Load('vload',1+$q,10,128*$q); $k.R2('vabs-w',1+$q,1+$q) }; $k.R3('vmax-w',1,1,2); $k.R3('vmax-w',0,0,1); $k.I('addi',10,10,256); $k.Op('endloop0')
        [RowKernels]::Fold($k,'vmax-w',0,1,4); $k.Store('vstore',0,2,128); $k.Load('load',4,2,128); [RowKernels]::Places($k,18,4,5)
        $k.Load('load',19,2,20); $k.Load('load',4,2,24); $k.Load('load',4,4,0); $k.R3('sfmpy',19,19,4); [RowKernels]::Split($k,19,20,4); $k.I('lsr-i',19,19,16); $k.R2('vsplat-h',31,19)
        $k.Load('vload',28,2,384); $k.Load('vload',27,2,512); $k.R3('vxor',26,26,26); $k.R3('vxor',0,0,0); $k.Imm(9,4095); $k.R2('vsplat-h',30,9); $k.Imm(9,63); $k.R2('vsplat-h',29,9)
        for([int]$n=0;$n -le 3;$n++){ $k.Imm(4+$n,$n) }; $k.Imm(8,6); $k.Imm(9,9); $k.I('addi',10,0,0); $k.I('addi',11,3,0); $k.I('addi',12,17,0); $k.I('lsr-i',21,15,1); $k.Loop(0,21,'times')
        foreach($q in [int[]]@(0,1)){ foreach($h in [int[]]@(0,1)){ $k.Load('vload',12+$h,10,256*$q+128*$h); $k.R3('vmpyo-w-h-rnd',12+$h,12+$h,31); $k.R3('vasr-w',12+$h,12+$h,20); $k.Load('vload',14+$h,11,256*$q+128*$h); $k.R3('vasl-w',14+$h,14+$h,18) }
            $k.R3('vsat-h-w',1+$q,13,12); $k.R3('vshuffo-h',3+$q,15,14); $k.R2('vabs-h-sat',5+$q,1+$q); $k.R3('vmin-h',5+$q,5+$q,30); $k.R3('vasr-h',7+$q,5+$q,8); $k.R3('vand',5+$q,5+$q,29); $k.R3('vasl-h',5+$q,5+$q,9) }
        $k.R3('vshuffe-b',7,8,7); for([int]$n=0;$n -le 3;$n++){ [string]$op=$n ? 'vlut16-or' : 'vlut16'; $k.Look($op,16,7,28,4+$n); $k.Look($op,18,7,27,4+$n) }
        foreach($q in [int[]]@(0,1)){ $k.R3('vmpy-h-rnd-sat',5+$q,5+$q,18+$q); $k.R3('vadd-h-sat',5+$q,5+$q,16+$q); $k.R3('vasr-h',5+$q,5+$q,8); $k.R3('vmax-h',1+$q,1+$q,26); $k.R3('vsub-h',1+$q,1+$q,5+$q)
            $k.R3('vmpy-h-rnd-sat',1+$q,1+$q,3+$q); $k.Store('vstore',1+$q,12,128*$q); $k.R2('vabs-h-sat',1+$q,1+$q); $k.R3('vmax-h',0,0,1+$q) }
        $k.I('addi',10,10,512); $k.I('addi',11,11,512); $k.I('addi',12,12,256); $k.Op('endloop0')
        [RowKernels]::Fold($k,'vmax-h',0,1,2); $k.Store('vstore',0,2,128); $k.Load('load',4,2,128); $k.Imm(5,65535); $k.R3('and',4,4,5); $k.I('addi',22,18,0); [RowKernels]::ToByte($k,8,9,4,18,19)
        # factor = 2^(37 - places) / g times the value of 1 in u
        $k.R2('conv-w2sf',18,8); [RowKernels]::Root($k,9,18,19); $k.R3('sfmpy',9,9,9); $k.Load('load',18,2,16); $k.R3('sfmpy',9,9,18); $k.Imm(18,164); $k.R3('sub',18,18,22); $k.I('asl-i',18,18,23); $k.R3('sfmpy',9,9,18); $k.Load('load',18,2,12); $k.Store('store',9,18,0)
        [RowKernels]::Bytes($k); $k.Leave(); return $k.Steps.ToArray()
    }

    # ---- x += y f ----
    # r0 = x, r1 = y, int32       r2 = record: 0 sets of 64, 4 and 8 addresses of two floats, 12 a float: f is the product of the three. The result must fit.
    static [hashtable[]] AddScaled([string]$Name){
        $k=[StepList]::new($Name); $k.Enter(); $k.Load('load',15,2,0); $k.Load('load',4,2,4); $k.Load('load',4,4,0); $k.Load('load',5,2,8); $k.Load('load',5,5,0); $k.Load('load',6,2,12); $k.R3('sfmpy',4,4,5); $k.R3('sfmpy',4,4,6)
        [RowKernels]::Factor($k,4,8,9,5); $k.Loop(0,15,'two'); foreach($q in [int[]]@(0,1)){ $k.Load('vload',2*$q,1,128*$q); $k.Load('vload',4+$q,0,128*$q); $k.R3('vasl-w',2*$q,2*$q,8) }
        foreach($q in [int[]]@(0,1)){ $k.Multiply(1+2*$q,2*$q,30) }; foreach($q in [int[]]@(0,1)){ $k.R3('vasr-w-acc',4+$q,1+2*$q,9); $k.Store('vstore',4+$q,0,128*$q) }; $k.I('addi',0,0,256); $k.I('addi',1,1,256); $k.Op('endloop0'); $k.Leave(); return $k.Steps.ToArray()
    }
    # A float in r{f}, of any size: times it is << r{l}, times v30 (Q31), >> r{r}. r{f} and r{t} are lost.
    static [void] Factor([StepList]$k,[int]$f,[int]$l,[int]$r,[int]$t){ [RowKernels]::Split($k,$f,$r,$t); $k.R2('vsplat',30,$f); $k.Imm($t,0); $k.R3('sub',$l,$t,$r); $k.R3('max',$l,$l,$t); $k.R3('max',$r,$r,$t) }

    # ---- Attention, one query against kept keys ----
    # Heads of 128. Keys and values are kept as bytes, plus 128, with a scale for each position; two heads of queries share one of keys and values.
    #   keys    for each 32 positions 32 vectors: vector j, byte 4 p + q is number 4 j + q of position p          values  for each 4 positions 4 vectors: vector j, byte 4 i + q is number 32 j + i of position q
    # Numbers that go by position (scales, shares before they are bytes) are int16, each 64 in the order 0, 32, 1, 33, ...

    # Heads of int32 to bytes, each with its own scale.       Turned: RMS norm, times w, then turned by the position's angles       else as they are
    # r0 = y, r1 = bytes (plus 128 with Kept), r2 = record: 0 heads, 4 address of the position's cosines and sines, 64 int16 each, Q15, 8 where the factors go, one float a head,
    # 12 where the sums of the bytes go (before the 128), int32, 16 what to multiply factors by (float); 128 to 383 scratch      r3 = w, 2 x 64 int16
    # The numbers turn in pairs i and i + 64.
    static [hashtable[]] HeadBytes([string]$Name,[bool]$Turned,[bool]$Kept){
        $k=[StepList]::new($Name); $k.Enter(); $k.Load('load',13,2,0); $k.Load('load',16,2,8); $k.Load('load',17,2,12); $k.Imm(4,0x80808080L); $k.R2('vsplat',31,4)
        if($Turned){ $k.Load('load',4,2,4); $k.Load('vload',26,4,0); $k.Load('vload',27,4,128); $k.Load('vload',28,3,0); $k.Load('vload',29,3,128) }
        $k.Loop(1,13,'head'); for([int]$q=0;$q -le 3;$q++){ $k.Load('vload',$q,0,128*$q); $k.R2('vabs-w',4+$q,$q) }; $k.R3('vmax-w',4,4,5); $k.R3('vmax-w',6,6,7); $k.R3('vmax-w',4,4,6)
        [RowKernels]::Fold($k,'vmax-w',4,5,4); $k.Store('vstore',4,2,128); $k.Load('load',4,2,128); [RowKernels]::Places($k,6,4,5); if($Turned){ $k.I('addi',6,6,-1) }
        for([int]$q=0;$q -le 3;$q++){ $k.R3('vasl-w',$q,$q,6) }; foreach($q in [int[]]@(0,1)){ $k.R3('vshuffo-h',4+$q,2*$q+1,2*$q) }
        if($Turned){ $k.Imm(7,3); $k.R3('vxor',20,20,20); $k.R3('vxor',21,21,21); foreach($q in [int[]]@(0,1)){ $k.R3('vasr-h',6,4+$q,7); $k.R3('vmpy-acc-ww-h-h',20,6,6) }; $k.R3('vadd-w',20,20,21); [RowKernels]::Fold($k,'vadd-w',20,6,4); $k.Store('vstore',20,2,256)
            foreach($q in [int[]]@(0,1)){ $k.R3('vmpy-h-rnd-sat',4+$q,4+$q,28+$q) }
            $k.R3('vmpy-h-rnd-sat',8,4,26); $k.R3('vmpy-h-rnd-sat',9,5,27); $k.R3('vmpy-h-rnd-sat',10,5,26); $k.R3('vmpy-h-rnd-sat',11,4,27); $k.R3('vsub-h',4,8,9); $k.R3('vadd-h',5,10,11) }
        foreach($q in [int[]]@(0,1)){ $k.R2('vabs-h-sat',6+$q,4+$q) }; $k.R3('vmax-h',6,6,7); [RowKernels]::Fold($k,'vmax-h',6,7,2); $k.Store('vstore',6,2,128); $k.Load('load',4,2,128); $k.Imm(5,65535); $k.R3('and',4,4,5); [RowKernels]::ToByte($k,8,9,4,18,19)
        $k.R2('vsplat-h',30,8); foreach($q in [int[]]@(0,1)){ $k.R3('vmpy-h-rnd-sat',4+$q,4+$q,30) }; $k.R3('vadd-h',8,4,5); foreach($q in [int[]]@(0,1)){ $k.R2('vdeal-h',6+$q,4+$q) }; $k.R3('vpacke-b',9,7,6); if($Kept){ $k.R3('vxor',9,9,31) }; $k.Store('vstore',9,1,0)
        [RowKernels]::Fold($k,'vadd-h',8,7,2); $k.Store('vstore',8,2,128); $k.Load('load',4,2,128); $k.I('asl-i',4,4,16); $k.I('asr-i',4,4,16); $k.Store('store',4,17,0)
        $k.R2('conv-w2sf',18,8); [RowKernels]::Root($k,9,18,19); $k.R3('sfmpy',9,9,9); $k.Load('load',18,2,16); $k.R3('sfmpy',9,9,18)
        if($Turned){ $k.Load('load',20,2,256); $k.R2('conv-w2sf',20,20); [RowKernels]::Root($k,21,20,19); $k.R3('sfmpy',9,9,21); $k.Float(18,1518500249.988); $k.R3('sfmpy',9,9,18) }else{ $k.Imm(18,158); $k.R3('sub',18,18,6); $k.I('asl-i',18,18,23); $k.R3('sfmpy',9,9,18) }
        $k.Store('store',9,16,0); $k.I('addi',16,16,4); $k.I('addi',17,17,4); $k.I('addi',0,0,512); $k.I('addi',1,1,128); $k.Op('endloop1'); $k.Leave(); return $k.Steps.ToArray()
    }
    # One position into the keys. r0 = bytes, 128 a head, r1 = keys, r2 = record: 0 heads, 4 bytes from one head's keys to the next, 8 address of the number of positions, this one among them
    static [hashtable[]] KeepKeys([string]$Name){
        $k=[StepList]::new($Name); $k.Load('load',4,2,0); $k.Load('load',5,2,4); $k.Load('load',6,2,8); $k.Load('load',6,6,0); $k.I('addi',6,6,-1); $k.I('lsr-i',7,6,5); $k.I('asl-i',7,7,12); $k.R3('add',1,1,7); $k.Imm(7,31); $k.R3('and',6,6,7); $k.I('asl-i',6,6,2); $k.R3('add',1,1,6); $k.Imm(8,32)
        $k.Loop(1,4,'head'); $k.I('addi',9,1,0); $k.Loop(0,8,'word'); $k.Load('load',10,0,0); $k.Store('store',10,9,0); $k.I('addi',0,0,4); $k.I('addi',9,9,128); $k.Op('endloop0'); $k.R3('add',1,1,5); $k.Op('endloop1'); $k.Op('return'); return $k.Steps.ToArray()
    }
    # One position into the values, as KeepKeys. The first of four empties the other three.
    static [hashtable[]] KeepValues([string]$Name){
        $k=[StepList]::new($Name); $k.Load('load',4,2,0); $k.Load('load',5,2,4); $k.Load('load',6,2,8); $k.Load('load',6,6,0); $k.I('addi',6,6,-1); $k.I('lsr-i',7,6,2); $k.I('asl-i',7,7,9); $k.R3('add',1,1,7); $k.Imm(7,3); $k.R3('and',6,6,7); $k.I('asl-i',6,6,3); $k.Imm(8,0); $k.R3('sub',8,8,6); $k.I('asr-i',8,8,31); $k.R2('vsplat',31,8)
        $k.R3('vxor',30,30,30); $k.Imm(7,-1); $k.Loop(0,4,'head'); $k.Load('vload',0,0,0); $k.Shuffle(2,30,0,7); $k.Imm(7,-2); $k.Shuffle(4,30,2,7); $k.Shuffle(6,30,3,7); $k.Imm(7,-1)
        for([int]$q=0;$q -le 3;$q++){ $k.R3('vasl-w',4+$q,4+$q,6); $k.Load('vload',8,1,128*$q); $k.R3('vand',8,8,31); $k.R3('vor',4+$q,4+$q,8); $k.Store('vstore',4+$q,1,128*$q) }
        $k.I('addi',0,0,128); $k.R3('add',1,1,5); $k.Op('endloop0'); $k.Op('return'); return $k.Steps.ToArray()
    }
    # Two queries by the keys of their head: s = sum over 128 of key x query, int32.
    # r0 = keys, r1 = the two queries, bytes, r2 = record: 0 address of the number of positions, 4 address of the two queries' sums, 8 bytes from the first query's s to the second's     r3 = s
    static [hashtable[]] HeadScores([string]$Name){
        $k=[StepList]::new($Name); $k.Enter(); $k.Load('load',14,2,0); $k.Load('load',14,14,0); $k.I('addi',14,14,31); $k.I('lsr-i',14,14,5); $k.Load('load',4,2,4); $k.Load('load',5,2,8); $k.R3('add',5,3,5); foreach($q in [int[]]@(0,1)){ $k.Load('load',6,4,4*$q); $k.I('asl-i',6,6,7); $k.Imm(7,0); $k.R3('sub',6,7,6); $k.R2('vsplat',30+$q,6) }; $k.Imm(15,4)
        $k.Loop(1,14,'set'); $k.I('addi',10,1,0); $k.I('addi',11,1,128); $k.R3('vor',20,30,30); $k.R3('vor',21,31,31); $k.Loop(0,15,'eight')
        for([int]$j=0;$j -le 7;$j++){ $k.Load('vload',$j,0,128*$j); if($j%2 -eq 0){ foreach($q in [int[]]@(0,1)){ $k.Load('load-d',([int[]]@(6,8,12,16))[($j -shr 1)%2+2*$q],10+$q,4*$j) } }; foreach($q in [int[]]@(0,1)){ $k.R3('vrmpy-acc-w-ub-b',20+$q,$j,([int[]]@(6,8,12,16))[($j -shr 1)%2+2*$q]+$j%2) } }
        $k.I('addi',0,0,1024); $k.I('addi',10,10,32); $k.I('addi',11,11,32); $k.Op('endloop0'); $k.Store('vstore',20,3,0); $k.Store('vstore',21,5,0); $k.I('addi',3,3,128); $k.I('addi',5,5,128); $k.Op('endloop1'); $k.Leave(); return $k.Steps.ToArray()
    }
    # Softmax over the positions, times each value's scale, to bytes.
    # r0 = s, r1 = shares, bytes from 0 to 255, r2 = record: 0 address of the number of positions; all is done up to the next 128, 4 the keys' scales, 8 the values' scales, 12 what is added to a score: 0, or -32,768 where there is no position yet,
    # 16 scratch, 128 bytes a set, 20 address of the query's factor, 24 float: 65,536 / (ln 2 sqrt(128)) times the value of 1 in the keys' scales, 28 where the factor goes, 32 the value of 1 in the values' scales,
    # 36 where the sum of the shares goes; 128 to 383 scratch.       factor: share x value byte (without its 128) x factor adds up to the result
    static [hashtable[]] Shares([string]$Name){
        $k=[StepList]::new($Name); $k.Enter(); $k.Load('load',15,2,0); $k.Load('load',15,15,0); $k.I('addi',15,15,127); $k.I('lsr-i',15,15,7); $k.I('asl-i',15,15,1); for([int]$n=0;$n -le 3;$n++){ $k.Load('load',20+$n,2,4+4*$n) }; $k.Load('load',4,2,20); $k.Load('load',4,4,0); $k.Load('load',5,2,24); $k.R3('sfmpy',4,4,5); [RowKernels]::Split($k,4,9,5); $k.I('lsr-i',4,4,16); $k.R2('vsplat-h',30,4)
        $k.I('addi',10,0,0); $k.I('addi',12,23,0); $k.I('addi',11,22,0); $k.I('addi',13,20,0); $k.Imm(4,8); $k.Imm(5,7); $k.Imm(6,0x80008000L); $k.R2('vsplat',23,6); $k.Loop(0,15,'score')
        $k.Load('vload',0,10,0); $k.Load('vload',1,10,128); $k.Load('vload',2,13,0); $k.R3('vasl-w',0,0,4); $k.R3('vasl-w',1,1,5); $k.R3('vmpye-w-uh',0,0,2); $k.R3('vmpyo-w-h-rnd',1,1,2)
        foreach($q in [int[]]@(0,1)){ $k.R3('vmpyo-w-h-rnd',$q,$q,30); $k.R3('vasr-w',$q,$q,9) }; $k.R3('vsat-h-w',0,1,0); $k.Load('vload',3,11,0); $k.R3('vadd-h-sat',0,0,3); $k.R3('vmax-h',23,23,0); $k.Store('vstore',0,12,0)
        $k.I('addi',10,10,256); foreach($r in [int[]]@(11,12,13)){ $k.I('addi',$r,$r,128) }; $k.Op('endloop0'); [RowKernels]::Fold($k,'vmax-h',23,1,2)
        [VectorKernels]::PowerConstants($k,32767); $k.R3('vxor',23,23,28); $k.Imm(3,0x00010001L); $k.Imm(8,9); $k.Imm(10,6); $k.Imm(7,1); foreach($v in [int[]]@(18,19,20,21)){ $k.R3('vxor',$v,$v,$v) }; $k.R3('vxor',22,22,22); $k.I('addi',12,23,0); $k.I('addi',13,21,0); $k.Loop(0,15,'power')
        $k.Load('vload',0,12,0); $k.R3('vadd-h-sat',0,0,23); $k.R3('vadd-h-sat',0,0,0); $k.R3('vasr-h',1,0,8); $k.R3('vasl-h',2,0,10); $k.R3('vxor',1,1,28); $k.R3('vand',2,2,30); $k.R3('vmin-h',1,1,29)
        $k.R3('vmpy-h-rnd-sat',0,2,24); $k.R3('vasr-hv',1,27,1); $k.R3('vadd-h-sat',0,0,25); $k.R3('vmpy-h-rnd-sat',0,0,2); $k.R3('vadd-h-sat',0,0,26); $k.R3('vmpy-h-rnd-sat',0,0,2); $k.R3('vadd-h-sat',0,0,27); $k.R3('vmpy-h-rnd-sat',0,0,1)
        $k.R3('vmpy-acc-ww-h-r',20,0,3); $k.R3('vasl-h',0,0,7); $k.Load('vload',3,13,0); $k.R3('vmpy-h-rnd-sat',0,0,3); $k.R3('vmax-h',22,22,0); $k.Store('vstore',0,12,0); $k.I('addi',12,12,128); $k.I('addi',13,13,128); $k.Op('endloop0')
        [RowKernels]::Fold($k,'vmax-h',22,1,2); $k.Store('vstore',22,2,128); $k.Load('load',4,2,128); $k.Imm(5,65535); $k.R3('and',4,4,5); [RowKernels]::ToByte($k,8,9,4,18,19,255); $k.R3('vadd-w',20,20,21); [RowKernels]::Fold($k,'vadd-w',20,1,4); $k.Store('vstore',20,2,256)
        $k.R2('vsplat-h',30,8); $k.R3('vxor',20,20,20); $k.R3('vxor',21,21,21); $k.I('addi',12,23,0); $k.I('lsr-i',15,15,1); $k.Loop(0,15,'bytes')
        foreach($q in [int[]]@(0,1)){ $k.Load('vload',$q,12,128*$q); $k.R3('vmpy-h-rnd-sat',$q,$q,30); $k.R3('vmpy-acc-ww-h-r',20,$q,3) }; foreach($q in [int[]]@(0,1)){ $k.R2('vdeal-h',2+$q,$q) }; $k.R3('vpacke-b',4,3,2); $k.Store('vstore',4,1,0); $k.I('addi',12,12,256); $k.I('addi',1,1,128); $k.Op('endloop0')
        $k.R3('vadd-w',20,20,21); [RowKernels]::Fold($k,'vadd-w',20,1,4); $k.Store('vstore',20,2,128); $k.Load('load',4,2,128); $k.Load('load',5,2,36); $k.Store('store',4,5,0)
        # factor = 2^29 / (g sum of the powers) times the value of 1 in the values' scales
        $k.Load('load',18,2,256); $k.R2('conv-w2sf',18,18); $k.R2('conv-w2sf',4,8); $k.R3('sfmpy',18,18,4); [RowKernels]::Root($k,9,18,19); $k.R3('sfmpy',9,9,9); $k.Load('load',18,2,32); $k.R3('sfmpy',9,9,18); $k.Float(18,536870912.0); $k.R3('sfmpy',9,9,18); $k.Load('load',18,2,28); $k.Store('store',9,18,0)
        $k.Leave(); return $k.Steps.ToArray()
    }
    # Two shares by the values of their head, in one scale for all heads.
    # r0 = values, r1 = shares of the first, r2 = record: 0 address of the number of positions, 4 address of the two sums of shares, 8 from the first's shares to the second's, 12 address of the two factors, 16 float: 1 over the value of 1 in y
    # r3 = y, 2 x 128 int32; it must fit
    static [hashtable[]] HeadSum([string]$Name){
        $k=[StepList]::new($Name); $k.Enter(); $k.Load('load',14,2,0); $k.Load('load',14,14,0); $k.I('addi',14,14,7); $k.I('lsr-i',14,14,3); $k.Load('load',4,2,4); $k.Load('load',5,2,8); $k.R3('add',11,1,5); foreach($q in [int[]]@(0,1)){ $k.Load('load',6,4,4*$q); $k.I('asl-i',6,6,7); $k.Imm(7,0); $k.R3('sub',6,7,6); $k.R2('vsplat',16+4*$q,6); for([int]$j=1;$j -le 3;$j++){ $k.R3('vor',16+4*$q+$j,16+4*$q,16+4*$q) } }
        $k.Loop(0,14,'eight'); $k.Load('load-d',6,1,0); $k.Load('load-d',8,11,0); foreach($p in [int[]]@(0,1)){ for([int]$j=0;$j -le 3;$j++){ $k.Load('vload',4*$p+$j,0,512*$p+128*$j); foreach($q in [int[]]@(0,1)){ $k.R3('vrmpy-acc-uw-ub-ub',16+4*$q+$j,4*$p+$j,6+2*$q+$p) } } }
        $k.I('addi',0,0,1024); $k.I('addi',1,1,8); $k.I('addi',11,11,8); $k.Op('endloop0'); $k.Load('load',10,2,12)
        foreach($q in [int[]]@(0,1)){ $k.Load('load',4,10,4*$q); $k.Load('load',5,2,16); $k.R3('sfmpy',4,4,5); [RowKernels]::Factor($k,4,8,9,5); for([int]$j=0;$j -le 3;$j++){ [int]$v=16+4*$q+$j; $k.R3('vasl-w',$v,$v,8); $k.Multiply(0,$v,30); $k.R3('vasr-w',0,0,9); $k.Store('vstore',0,3,512*$q+128*$j) } }
        $k.Leave(); return $k.Steps.ToArray()
    }

    # Scales of one position's heads. r0 = factors, a float a head, r1 = scales of the first head's positions, r2 = record as KeepKeys, 4 bytes from one head's scales to the next
    # r3, r4 = addresses of two floats: a scale is the product of the three, at most 32,767
    static [hashtable[]] KeepScales([string]$Name){
        $k=[StepList]::new($Name); $k.Load('load',6,2,8); $k.Load('load',6,6,0); $k.I('addi',6,6,-1); $k.Imm(7,-64); $k.R3('and',7,6,7); $k.Imm(8,31); $k.R3('and',9,6,8); $k.I('asl-i',9,9,1); $k.R3('add',7,7,9); $k.I('lsr-i',9,6,5); $k.Imm(8,1); $k.R3('and',9,9,8); $k.R3('add',7,7,9); $k.I('asl-i',7,7,1); $k.R3('add',1,1,7)
        $k.Load('load',3,3,0); $k.Load('load',4,4,0); $k.R3('sfmpy',3,3,4); $k.Float(9,0.5); $k.Imm(10,32767); $k.Load('load',5,2,4); $k.Load('load',6,2,0)
        $k.Loop(0,6,'head'); $k.Load('load',7,0,0); $k.R3('sfmpy',7,7,3); $k.R3('sfadd',7,7,9); $k.R2('conv-sf2w-chop',7,7); $k.R3('min',7,7,10); $k.Store('store-h',7,1,0); $k.I('addi',0,0,4); $k.R3('add',1,1,5); $k.Op('endloop0'); $k.Op('return'); return $k.Steps.ToArray()
    }
    # Opens the next position. r0 = number of positions, r1 = what is added to scores (int16, 0 for positions there are), r2 = angles of all positions, 256 bytes each, r3 = this position's angles
    static [hashtable[]] NextPosition([string]$Name){
        $k=[StepList]::new($Name); $k.Load('load',6,0,0); $k.I('asl-i',7,6,8); $k.R3('add',2,2,7); foreach($q in [int[]]@(0,1)){ $k.Load('vload',$q,2,128*$q); $k.Store('vstore',$q,3,128*$q) }
        $k.Imm(7,-64); $k.R3('and',7,6,7); $k.Imm(8,31); $k.R3('and',9,6,8); $k.I('asl-i',9,9,1); $k.R3('add',7,7,9); $k.I('lsr-i',9,6,5); $k.Imm(8,1); $k.R3('and',9,9,8); $k.R3('add',7,7,9); $k.I('asl-i',7,7,1); $k.R3('add',1,1,7)
        $k.Imm(8,0); $k.Store('store-h',8,1,0); $k.I('addi',6,6,1); $k.Store('store',6,0,0); $k.Op('return'); return $k.Steps.ToArray()
    }
    # Kept keys or values into the second cache, ahead of HeadScores or HeadSum. r0 = the head's keys or values, r1 = address of the number of positions
    static [hashtable[]] FetchKept([string]$Name){
        $k=[StepList]::new($Name); $k.Load('load',2,1,0); $k.I('addi',2,2,31); $k.I('lsr-i',2,2,5); $k.Imm(3,4096); $k.I('asl-i',4,3,16); $k.R3('or',2,2,4); $k.Steps.Add(@{Op='l2fetch';s=0;t=2}); $k.Op('return'); return $k.Steps.ToArray()
    }

    # ---- GGUF's Q4_0 to the panels of NibbleRow ----
    # 32 rows of blocks of 18 bytes (a half precision scale, 32 numbers of 4 bits) to one group's panel, which has the same number of bytes.
    # r0 = the first row (even address), r1 = panel, r2 = record: 0 pairs of blocks, a row, 4 bytes from row to row, 8 places s from 1 to 31: a scale d is kept as d 2^(25 - s), rounded, and must fit 16 bits; 128 to 1,791 scratch
    # Rows are taken in the order 0, 4, 8, .. 28, 1, 5, ..: then two shuffles bring every fourth word together.
    static [hashtable[]] PanelRows([string]$Name){
        $k=[StepList]::new($Name); $k.Enter(); $k.Load('load',14,2,0); $k.Load('load',15,2,4); $k.Load('load',16,2,8); $k.I('asl-i',17,15,2); $k.I('addi',18,2,128); $k.I('addi',19,2,1408); $k.Imm(20,4); $k.Imm(21,8); $k.Imm(22,32); $k.R3('vxor',31,31,31)
        $k.Imm(4,0x0F0F0F0FL); $k.R2('vsplat',30,4); $k.Imm(4,0xF0F0F0F0L); $k.R2('vsplat',29,4); $k.Imm(4,31); $k.R2('vsplat',28,4); $k.Imm(4,1023); $k.R2('vsplat',27,4); $k.Imm(4,1024); $k.R2('vsplat',26,4); $k.Imm(4,65535); $k.R2('vsplat',25,4); $k.I('addi',5,16,-1); $k.Imm(4,1); $k.Imm(6,31); $k.R2('vsplat',24,4); $k.R3('vasl-w',24,24,5)
        $k.I('addi',23,1,1024); $k.Loop(1,14,'pair'); foreach($b in [int[]]@(0,1)){
            # numbers: 16 bytes of each row side by side
            $k.I('addi',9,18,0); for([int]$s=0;$s -le 3;$s++){ $k.I('addi',10,0,18*$b+2); for([int]$n=0;$n -lt $s;$n++){ $k.R3('add',10,10,15) }; $k.Loop(0,21,"numbers$b$s"); $k.I('addi',7,10,0); $k.Load('vload',0,7,0); $k.Load('vload',1,7,128); $k.Align(0,1,0,7); $k.Store('vstore-u',0,9,0); $k.I('addi',9,9,16); $k.R3('add',10,10,17); $k.Op('endloop0') }
            for([int]$q=0;$q -le 3;$q++){ $k.Load('vload',2+$q,18,128*$q) }; $k.Imm(6,8); $k.Shuffle(6,4,2,6); $k.Shuffle(8,5,3,6); $k.Imm(6,4); $k.Shuffle(10,8,6,6); $k.Shuffle(12,9,7,6)
            # words 0, 1, 2, 3 of the rows are now in v10, v11, v12, v13 as {0,1} {2,3}
            foreach($q in [int[]]@(0,1)){ [int]$u=10+2*$q; $k.R3('vand',14,$u,30); $k.R3('vand',15,$u+1,30); $k.R3('vasl-w',15,15,20); $k.R3('vor',14,14,15); $k.Store('vstore',14,1,512*$b+128*$q); $k.R3('vand',14,$u,29); $k.Imm(7,4); $k.R3('vlsr-uw',14,14,7); $k.R3('vand',15,$u+1,29); $k.R3('vor',14,14,15); $k.Store('vstore',14,1,512*$b+128*($q+2)) }
            # scales, in the rows' own order
            $k.I('addi',9,19,0); $k.I('addi',10,0,18*$b); $k.Loop(0,22,"scales$b"); $k.I('addi',7,10,0); $k.Load('vload',0,7,0); $k.Load('vload',1,7,128); $k.Align(0,1,0,7); $k.Store('vstore-u',0,9,0); $k.I('addi',9,9,2); $k.R3('add',10,10,15); $k.Op('endloop0')
            $k.Load('vload',0,19,0); $k.Imm(7,-2); $k.Shuffle(2,31,0,7); $k.Imm(6,16); $k.R3('vasl-w',4,2,6); $k.Imm(6,31); $k.R3('vasr-w',4,4,6); $k.Imm(6,10); $k.R3('vasr-w',5,2,6); $k.R3('vand',5,5,28); $k.R3('vand',6,2,27); $k.R3('vor',6,6,26); $k.R3('vasl-wv',6,6,5); $k.R3('vadd-w',6,6,24); $k.R3('vasr-w',6,6,16); $k.R3('vxor',6,6,4); $k.R3('vsub-w',6,6,4)
            if($b){ $k.Imm(6,16); $k.R3('vasl-w',6,6,6); $k.R3('vand',23,23,25); $k.R3('vor',23,23,6); $k.Store('vstore',23,23,0); $k.I('addi',23,23,1152) }else{ $k.R3('vor',23,6,6) } }
        $k.I('addi',0,0,36); $k.I('addi',1,1,1152); $k.Op('endloop1'); $k.Leave(); return $k.Steps.ToArray()
    }

    # A row of a table in GGUF's Q4_0, blocks of 18 bytes, to int32 in steps of 2^-14.      r0 = x, r1 = table, r2 = address of the row's number, r3 = blocks of 32, a row
    static [hashtable[]] TableRow([string]$Name){
        $k=[StepList]::new($Name); $k.Load('load',2,2,0); $k.Imm(4,18); $k.R3('mpyi',4,4,3); $k.R3('mpyi',4,4,2); $k.R3('add',1,1,4); $k.Imm(4,0x0F0F0F0FL); $k.R2('vsplat',31,4); $k.R3('vxor',30,30,30); $k.Imm(4,8); $k.R2('vsplat',29,4); $k.Imm(4,4); $k.Imm(5,112); $k.Imm(6,-1); $k.Imm(7,-2); $k.Imm(9,11)
        $k.Loop(0,3,'block'); $k.Load('load-ub',10,1,0); $k.Load('load-ub',11,1,1); $k.I('addi',2,1,2); $k.Load('vload',0,2,0); $k.Load('vload',1,2,128); $k.Align(0,1,0,2); $k.I('lsr-i',12,11,7); $k.Imm(13,0); $k.R3('sub',12,13,12); $k.R2('vsplat',28,12)
        $k.I('lsr-i',12,11,2); $k.Imm(13,31); $k.R3('and',12,12,13); $k.Imm(13,3); $k.R3('and',11,11,13); $k.I('asl-i',11,11,8); $k.R3('or',10,10,11); $k.Imm(13,1024); $k.R3('or',10,10,13); $k.R2('vsplat',27,10)
        $k.R3('vand',2,0,31); $k.R3('vasr-w',3,0,4); $k.R3('vand',3,3,31); $k.Steps.Add(@{Op='valign-imm';d=2;s=2;t=2;i=4}); for([int]$n=0;$n -le 2;$n++){ $k.Steps.Add(@{Op='valign-imm';d=2;s=2;t=2;i=4}) }; $k.Align(2,3,2,5)
        $k.Shuffle(4,30,2,6); $k.Shuffle(6,30,4,7); $k.R3('vsub-w',6,6,29); $k.R3('vxor',6,6,28); $k.R3('vsub-w',6,6,28); $k.R3('vmpyie-w-uh',6,6,27); $k.R3('vasl-w',6,6,12); $k.R3('vasr-w',6,6,9); $k.Store('vstore',6,0,0)
        $k.I('addi',0,0,128); $k.I('addi',1,1,18); $k.Op('endloop0'); $k.Op('return'); return $k.Steps.ToArray()
    }
    # The same from a table of half precision floats.      r0 = x, r1 = table, r2 = address of the row's number, r3 = sets of 64, a row. Numbers below 32. Anything under 2^-14, 0 too, comes out as 1 part of 16,384, or -1.
    static [hashtable[]] HalfRow([string]$Name){
        $k=[StepList]::new($Name); $k.Load('load',2,2,0); $k.I('asl-i',4,3,7); $k.R3('mpyi',4,4,2); $k.R3('add',1,1,4); $k.R3('vxor',30,30,30); $k.Imm(4,31); $k.R2('vsplat',29,4); $k.Imm(4,1023); $k.R2('vsplat',28,4); $k.Imm(4,1024); $k.R2('vsplat',27,4)
        $k.Imm(4,16); $k.Imm(5,31); $k.Imm(6,10); $k.Imm(7,-2); $k.Imm(8,11); $k.Loop(0,3,'set'); $k.Load('vload',0,1,0); $k.Shuffle(2,30,0,7)
        foreach($q in [int[]]@(0,1)){ [int]$w=2+$q; $k.R3('vasl-w',4,$w,4); $k.R3('vasr-w',4,4,5); $k.R3('vasr-w',5,$w,6); $k.R3('vand',5,5,29); $k.R3('vand',6,$w,28); $k.R3('vor',6,6,27); $k.R3('vasl-wv',6,6,5); $k.R3('vadd-w',6,6,27); $k.R3('vasr-w',6,6,8); $k.R3('vxor',6,6,4); $k.R3('vsub-w',6,6,4); $k.Store('vstore',6,0,128*$q) }
        $k.I('addi',0,0,256); $k.I('addi',1,1,128); $k.Op('endloop0'); $k.Op('return'); return $k.Steps.ToArray()
    }
    # The place of the largest number. r0 = y, int32, r1 = pairs of vectors, r2 = where the place goes, r3 = 128 scratch. A tie takes the first.
    static [hashtable[]] Largest([string]$Name){
        $k=[StepList]::new($Name); $k.I('addi',6,0,0); $k.Imm(4,0x80000000L); $k.R2('vsplat',0,4); $k.Loop(0,1,'top'); foreach($q in [int[]]@(0,1)){ $k.Load('vload',1+$q,6,128*$q) }; $k.R3('vmax-w',1,1,2); $k.R3('vmax-w',0,0,1); $k.I('addi',6,6,256); $k.Op('endloop0')
        [RowKernels]::Fold($k,'vmax-w',0,1,4); $k.Store('vstore',0,3,0); $k.Load('load',8,3,0); $k.I('addi',6,0,0); $k.I('asl-i',9,1,6); $k.Imm(5,0); $k.R3('sub',5,5,9)
        $k.Imm(10,0); $k.Loop(0,9,'find'); $k.Load('load',7,6,0); $k.I('addi',6,6,4); $k.R3('eq',0,7,8); $k.Steps.Add(@{Op='jump-p';u=0;Label="$Name`_found"}); $k.I('addi',10,10,1); $k.Op('endloop0'); $k.Label('found'); $k.Store('store',10,2,0); $k.Op('return'); return $k.Steps.ToArray()
    }
}
