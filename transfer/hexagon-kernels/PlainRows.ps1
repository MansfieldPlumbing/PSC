#requires -Version 7.4
# What a language model of GPT-2's kind needs beside the kernels in Rows.ps1: LayerNorm with a mean and offsets, GELU, matrices with offsets, heads of 64.
# Load PSC's HexagonExecution faculty, Kernels.ps1 and Rows.ps1 first. Rows are as there: int32 with one scale for the whole row, int8 in front of a matrix.
class PlainRowKernels {
    # ---- LayerNorm, to bytes ----
    #   b factor = (x - mean) / sigma w + o
    # r0 = x, int32, sets of 64     r1 = b     r2 = record: 0 sets of 64 (even), 4 address of the blocks' sums (as RowBytes), 8 scratch, 128 bytes a set, 12 where the factor goes and,
    # after it, 1 / factor (floats), 16 the value of 1 in w (float), 20 the value of 1 in o over the value of 1 in w (float, at most 1), 24 epsilon over the square of the value of 1 in x
    # (float); 128 to 383 scratch       r3 = w, then o: int16 up to 16,383, each 64 in the order 0, 32, 1, 33, ...
    static [hashtable[]] NormBytes([string]$Name){
        $k=[StepList]::new($Name); $k.Enter(); $k.Load('load',15,2,0); $k.Load('load',16,2,4); $k.Load('load',17,2,8)
        $k.I('addi',10,0,0); $k.R3('vxor',0,0,0); $k.Loop(0,15,'peak'); foreach($q in [int[]]@(0,1)){ $k.Load('vload',1+$q,10,128*$q); $k.R2('vabs-w',1+$q,1+$q) }; $k.R3('vmax-w',1,1,2); $k.R3('vmax-w',0,0,1); $k.I('addi',10,10,256); $k.Op('endloop0')
        [RowKernels]::Fold($k,'vmax-w',0,1,4); $k.Store('vstore',0,2,128); $k.Load('load',4,2,128); [RowKernels]::Places($k,6,4,5); $k.I('addi',6,6,-1)       # a place left, for what the mean adds
        # Mean, from sums of x / 64 so that 128 sets fit.
        $k.I('addi',10,0,0); $k.Imm(7,6); foreach($v in [int[]]@(20,21)){ $k.R3('vxor',$v,$v,$v) }
        $k.Loop(0,15,'mean'); foreach($q in [int[]]@(0,1)){ $k.Load('vload',1+$q,10,128*$q); $k.R3('vasl-w',1+$q,1+$q,6); $k.R3('vasr-w-acc',20+$q,1+$q,7) }; $k.I('addi',10,10,256); $k.Op('endloop0')
        
        [PlainRowKernels]::Sum($k,20,20,19); $k.I('asl-i',4,15,6); $k.R2('conv-w2sf',4,4); $k.I('addi',21,4,0); [RowKernels]::Root($k,5,21,19); $k.R3('sfmpy',5,5,5); $k.R3('sfmpy',20,20,5); $k.Float(19,64.0); $k.R3('sfmpy',20,20,19)
        $k.R2('conv-sf2w-chop',20,20); $k.R2('vsplat',19,20); $k.I('addi',26,5,0)                                                                            # r26 = 1 / count
        # Differences, their squares
        $k.I('addi',10,0,0); $k.I('addi',12,17,0); $k.Imm(7,3); foreach($v in [int[]]@(20,21)){ $k.R3('vxor',$v,$v,$v) }
        $k.Loop(0,15,'square'); foreach($q in [int[]]@(0,1)){ $k.Load('vload',1+$q,10,128*$q); $k.R3('vasl-w',1+$q,1+$q,6); $k.R3('vsub-w',1+$q,1+$q,19) }; $k.R3('vshuffo-h',3,2,1); $k.Store('vstore',3,12,0); $k.R3('vasr-h',4,3,7); $k.R3('vmpy-acc-ww-h-h',20,4,4)
        $k.I('addi',10,10,256); $k.I('addi',12,12,128); $k.Op('endloop0')
        [PlainRowKernels]::Sum($k,20,20,19); $k.R3('sfmpy',20,20,26); $k.Load('load',4,2,24); $k.I('addi',5,6,108); $k.I('asl-i',5,5,23); $k.R3('sfmpy',4,4,5); $k.R3('sfmpy',4,4,5); $k.R3('sfadd',20,20,4)      # epsilon in the same steps: 2^(places - 19)
        $k.I('addi',18,20,0); [RowKernels]::Root($k,21,18,19); $k.R3('sfmpy',22,20,21)                                                                          # r21 = 1 / sigma, r22 = sigma, both of the halves over 8
        $k.Load('load',4,2,20); $k.R3('sfmpy',4,4,22); $k.Float(5,8.0); $k.R3('sfmpy',4,4,5); $k.R2('conv-sf2w-chop',4,4); $k.Imm(5,32767); $k.R3('min',4,4,5); $k.R2('vsplat-h',18,4)
        # Times w, plus sigma o
        $k.I('asl-i',5,15,7); $k.I('addi',11,3,0); $k.R3('add',13,3,5); $k.I('addi',12,17,0); $k.R3('vxor',0,0,0)
        $k.Loop(0,15,'times'); $k.Load('vload',3,12,0); $k.Load('vload',4,11,0); $k.Load('vload',5,13,0); $k.R3('vmpy-h-rnd-sat',3,3,4); $k.R3('vmpy-h-rnd-sat',5,5,18); $k.R3('vadd-h-sat',3,3,5); $k.Store('vstore',3,12,0); $k.R2('vabs-h-sat',3,3); $k.R3('vmax-h',0,0,3)
        $k.I('addi',11,11,128); $k.I('addi',13,13,128); $k.I('addi',12,12,128); $k.Op('endloop0')
        [RowKernels]::Fold($k,'vmax-h',0,1,2); $k.Store('vstore',0,2,128); $k.Load('load',4,2,128); $k.Imm(5,65535); $k.R3('and',4,4,5); [RowKernels]::ToByte($k,8,9,4,18,19)
        # factor = 2^27 / (g sigma) times the value of 1 in w
        $k.R2('conv-w2sf',18,8); [RowKernels]::Root($k,9,18,19); $k.R3('sfmpy',9,9,9); $k.R3('sfmpy',9,9,21); $k.Load('load',18,2,16); $k.R3('sfmpy',9,9,18); $k.Float(18,134217728.0); $k.R3('sfmpy',9,9,18); [PlainRowKernels]::Factors($k)
        [RowKernels]::Bytes($k); $k.Leave(); return $k.Steps.ToArray()
    }
    # r{to}, float = all lanes of v{v} and v{v+1}, int32; the scratch at r2 + 128, r4, r10, r14 and r{t} are lost.
    static [void] Sum([StepList]$k,[int]$to,[int]$v,[int]$t){
        $k.Store('vstore',$v,2,128); $k.Store('vstore',$v+1,2,256); $k.Imm($to,0); $k.Imm(14,64); $k.I('addi',10,2,128); [string]$name="sum$($k.Steps.Count)"
        $k.Loop(0,14,$name); $k.Load('load',4,10,0); $k.R2('conv-w2sf',4,4); $k.R3('sfadd',$to,$to,4); $k.I('addi',10,10,4); $k.Op('endloop0')
    }
    # Stores the factor r9 and 1 / r9 where the record's 12 says; r9, r18, r19, r21, r24, r25 are lost.
    static [void] Factors([StepList]$k){ $k.Load('load',18,2,12); $k.Store('store',9,18,0); [RowKernels]::Root($k,21,9,19); $k.R3('sfmpy',21,21,21); $k.Load('load',18,2,12); $k.Store('store',21,18,4) }

    # ---- GELU with tanh, to bytes ----
    #   b factor = gelu(x) = max(x, 0) - hump(|x|)
    # r0 = x, int32, r1 = b, r2 = record: 0 to 12 as NormBytes, 16 and 20 the addresses of two floats, 24 a float: the value of 1 in x is the product of the three; 128 scratch; 384 GeluTable
    # x counts up to 64, in steps of 1/512. Where the row's largest is smaller the steps are finer, down to 1/8,192.
    static [double] Hump([double]$t){ return $t*(0.5-0.5*[Math]::Tanh([Math]::Sqrt(2/[Math]::PI)*($t+0.044715*$t*$t*$t))) }
    static [byte[]] GeluTable(){
        $bytes=[byte[]]::new(256)                                                                                      # 64 straight pieces over 0 .. 4: value and rise, Q15
        for([int]$n=0;$n -lt 64;$n++){ [double]$y0=[PlainRowKernels]::Hump($n/16.0); [double]$y1=[PlainRowKernels]::Hump(($n+1)/16.0); [double]$mid=[PlainRowKernels]::Hump(($n+0.5)/16.0)-($y0+$y1)/2; [int]$at=$n -lt 32 ? 4*$n : 4*($n-32)+2
            [BitConverter]::GetBytes([int16][Math]::Round(32768*($y0+$mid/2))).CopyTo($bytes,$at); [BitConverter]::GetBytes([int16][Math]::Round(32768*($y1-$y0))).CopyTo($bytes,128+$at) }
        return $bytes
    }
    static [hashtable[]] GeluBytes([string]$Name){
        $k=[StepList]::new($Name); $k.Enter(); $k.Load('load',15,2,0); $k.Load('load',16,2,4); $k.Load('load',17,2,8); $k.Load('load',19,2,16); $k.Load('load',19,19,0); $k.Load('load',4,2,20); $k.Load('load',4,4,0); $k.R3('sfmpy',19,19,4); $k.Load('load',4,2,24); $k.R3('sfmpy',19,19,4)
        # The largest value of the row says how many places are left: x in steps of 2^-(9 + r22), r22 from 0 to 4
        $k.I('addi',10,0,0); $k.R3('vxor',0,0,0); $k.Loop(0,15,'peak'); foreach($q in [int[]]@(0,1)){ $k.Load('vload',1+$q,10,128*$q) }; $k.R3('vmax-w',1,1,2); $k.R3('vmax-w',0,0,1); $k.I('addi',10,10,256); $k.Op('endloop0')
        [RowKernels]::Fold($k,'vmax-w',0,1,4); $k.Store('vstore',0,2,128); $k.Load('load',4,2,128); $k.Imm(5,1); $k.R3('max',4,4,5); $k.R2('conv-w2sf',4,4); $k.R3('sfmpy',4,4,19); $k.I('lsr-i',4,4,23); $k.Imm(22,132); $k.R3('sub',22,22,4)
        $k.Imm(4,0); $k.R3('max',22,22,4); $k.Imm(4,4); $k.R3('min',22,22,4)                                                                       # x stays below 2^(15 - 9 - r22)
        # x times value of 1 times 2^(9 + r22): the float as Q31 and places; what is cut is far past every use
        $k.I('addi',4,22,9); $k.I('asl-i',4,4,23); $k.R3('add',19,19,4); [RowKernels]::Factor($k,19,18,20,4)
        $k.Load('vload',28,2,384); $k.Load('vload',27,2,512); $k.R3('vxor',26,26,26); $k.R3('vxor',0,0,0); $k.Imm(9,8191); $k.R2('vsplat-h',31,9); $k.Imm(9,127); $k.R2('vsplat-h',29,9)
        for([int]$n=0;$n -le 3;$n++){ $k.Imm(4+$n,$n) }; $k.Imm(8,7); $k.Imm(9,8); $k.I('addi',11,22,-2); $k.Imm(13,2); $k.I('addi',10,0,0); $k.I('addi',12,17,0); $k.I('lsr-i',21,15,1)
        # |x| in 2,048 = 1 is the number shifted by r22 - 2 places down, or up; places both ways are held in r13 (down) and r23 (up). The hump, Q15, goes by 6 - r22 places down.
        $k.Imm(14,0); $k.R3('max',13,11,14); $k.R3('sub',23,14,11); $k.R3('max',23,23,14); $k.Imm(14,6); $k.R3('sub',11,14,22)
        $k.Imm(14,1); $k.R2('vsplat-h',25,14); $k.I('addi',14,11,-1); $k.R3('vasl-h',25,25,14)                                                                   # half a step
        $k.Loop(0,21,'two')
        foreach($q in [int[]]@(0,1)){ foreach($h in [int[]]@(0,1)){ $k.Load('vload',12+$h,10,256*$q+128*$h); $k.R3('vasl-w',12+$h,12+$h,18); $k.Multiply(14+$h,12+$h,30); $k.R3('vasr-w',14+$h,14+$h,20) }
            $k.R3('vsat-h-w',1+$q,15,14); $k.R2('vabs-h-sat',5+$q,1+$q); $k.R3('vasr-h',5+$q,5+$q,13); $k.R3('vmin-h',5+$q,5+$q,31); $k.R3('vasl-h',5+$q,5+$q,23); $k.R3('vmin-h',5+$q,5+$q,31)
            $k.R3('vasr-h',7+$q,5+$q,8); $k.R3('vand',5+$q,5+$q,29); $k.R3('vasl-h',5+$q,5+$q,9) }
        $k.R3('vshuffe-b',7,8,7); for([int]$n=0;$n -le 3;$n++){ [string]$op=$n ? 'vlut16-or' : 'vlut16'; $k.Look($op,16,7,28,4+$n); $k.Look($op,18,7,27,4+$n) }
        foreach($q in [int[]]@(0,1)){ $k.R3('vmpy-h-rnd-sat',5+$q,5+$q,18+$q); $k.R3('vadd-h-sat',5+$q,5+$q,16+$q); $k.R3('vadd-h-sat',5+$q,5+$q,25); $k.R3('vasr-h',5+$q,5+$q,11); $k.R3('vmax-h',1+$q,1+$q,26); $k.R3('vsub-h',1+$q,1+$q,5+$q); $k.Store('vstore',1+$q,12,128*$q); $k.R2('vabs-h-sat',1+$q,1+$q); $k.R3('vmax-h',0,0,1+$q) }
        $k.I('addi',10,10,512); $k.I('addi',12,12,256); $k.Op('endloop0')
        [RowKernels]::Fold($k,'vmax-h',0,1,2); $k.Store('vstore',0,2,128); $k.Load('load',4,2,128); $k.Imm(5,65535); $k.R3('and',4,4,5); [RowKernels]::ToByte($k,8,9,4,18,19)
        # factor = 2^(15 - 9 - r22) / g
        $k.R2('conv-w2sf',18,8); [RowKernels]::Root($k,9,18,19); $k.R3('sfmpy',9,9,9); $k.Imm(18,133); $k.R3('sub',18,18,22); $k.I('asl-i',18,18,23); $k.R3('sfmpy',9,9,18); [PlainRowKernels]::Factors($k)
        [RowKernels]::Bytes($k); $k.Leave(); return $k.Steps.ToArray()
    }

    # r0 = a float, r1 = where 1 / it goes. For AddScaled after RowBytes.
    static [hashtable[]] Inverse([string]$Name){ $k=[StepList]::new($Name); $k.Enter(); $k.Load('load',4,0,0); [RowKernels]::Root($k,5,4,6); $k.R3('sfmpy',5,5,5); $k.Store('store',5,1,0); $k.Leave(); return $k.Steps.ToArray() }

    # ---- Heads of 64 with the kernels for heads of 128 ----
    # Two heads of 64 share one of 128 in the kept keys and values. HeadBytes, HeadScores and HeadSum take two queries for each head of 128: the first one's upper half is empty here,
    # the second one's lower half, so each meets its own keys.
    # r0 = 2 n heads of 64 int32, r1 = 2 n heads of 128, r2 = n
    static [hashtable[]] SplitHeads([string]$Name){
        $k=[StepList]::new($Name); $k.R3('vxor',4,4,4); $k.Loop(0,2,'pair'); for([int]$q=0;$q -le 3;$q++){ $k.Load('vload',$q,0,128*$q) }; $k.I('addi',3,1,512)
        foreach($q in [int[]]@(0,1)){ $k.Store('vstore',$q,1,128*$q); $k.Store('vstore',4,1,256+128*$q); $k.Store('vstore',4,3,128*$q); $k.Store('vstore',2+$q,3,256+128*$q) }
        $k.I('addi',0,0,512); $k.I('addi',1,1,1024); $k.Op('endloop0'); $k.Op('return'); return $k.Steps.ToArray()
    }
    # The way back, after HeadSum: r0 = 2 n rows of 128 int32, r1 = 2 n heads of 64, r2 = n
    static [hashtable[]] JoinHeads([string]$Name){
        $k=[StepList]::new($Name); $k.Loop(0,2,'pair'); $k.I('addi',3,0,768); foreach($q in [int[]]@(0,1)){ $k.Load('vload',$q,0,128*$q); $k.Load('vload',2+$q,3,128*$q) }; for([int]$q=0;$q -le 3;$q++){ $k.Store('vstore',$q,1,128*$q) }
        $k.I('addi',0,0,1024); $k.I('addi',1,1,512); $k.Op('endloop0'); $k.Op('return'); return $k.Steps.ToArray()
    }
}
