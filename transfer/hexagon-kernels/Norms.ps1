#requires -Version 7.4
# Norms over whole tensors: their sums, and the sums into gains and offsets that ScaleAdd or NormGlu of Kernels.ps1 apply. The sums are of whole numbers;
# the handful of numbers that a norm has once are scalar floats. See Kernels.ps1 for the tiles; StepList is PSC's, in its HexagonExecution faculty. Test-Kernels.ps1 checks all of them.
class NormKernels {
    # Sums of a tensor's channels, for a mean and a variance. A step of x is 256 a + b, a signed and b not, so that no product passes 16 bits.
    # r0 = x, tiles of Blocks blocks, r1 = record, 512 bytes a block: 32 int32 each of sum x, a a, a b, b b; added to what is there. r2 = tiles, 1,000 at most: longer
    # tensors take several records, and NormNumbers adds them.
    static [hashtable[]] Moments([string]$Name,[int]$Blocks){
        if($Blocks -lt 1 -or $Blocks -gt 64){ throw [ArgumentOutOfRangeException]::new('Blocks') }
        $k=[StepList]::new($Name); $k.Imm(6,0x80008000L); $k.R2('vsplat',31,6); $k.Imm(6,0x00FF00FFL); $k.R2('vsplat',30,6); $k.Imm(12,0x00010001L); $k.Imm(8,8); $k.Imm(9,2048*($Blocks-1)); $k.Imm(3,$Blocks)
        $k.Label('block'); for([int]$v=0;$v -le 7;$v++){ $k.R3('vxor',$v,$v,$v) }; $k.I('addi',5,0,0); $k.Loop(1,2,'tile'); $k.Imm(15,4); $k.Loop(0,15,'four')
        for([int]$q=0;$q -le 3;$q++){ $k.Load('vload',8+$q,5,128*$q); $k.R3('vxor',8+$q,8+$q,31); $k.R3('vasr-h',12+$q,8+$q,8); $k.R3('vand',16+$q,8+$q,30) }
        for([int]$q=0;$q -le 3;$q++){ $k.R3('vmpy-acc-ww-h-r',0,8+$q,12); $k.R3('vmpy-acc-ww-h-h',2,12+$q,12+$q); $k.R3('vmpy-acc-ww-h-h',4,12+$q,16+$q); $k.R3('vmpy-acc-ww-h-h',6,16+$q,16+$q) }
        $k.I('addi',5,5,512); $k.Op('endloop0'); $k.R3('add',5,5,9); $k.Op('endloop1')
        for([int]$q=0;$q -le 3;$q++){ $k.R3('vadd-w',2*$q,2*$q,2*$q+1); $k.Load('vload',8+$q,1,128*$q); $k.R3('vadd-w',2*$q,2*$q,8+$q); $k.Store('vstore',2*$q,1,128*$q) }
        $k.I('addi',0,0,2048); $k.I('addi',1,1,512); $k.Until(3,'block'); $k.Op('return'); return $k.Steps.ToArray()
    }
    # Four vectors of a moment record in smaller steps, before records of tensors with different scales are added: sums of x by r1 places, of squares by r2.
    static [hashtable[]] ShiftRecord([string]$Name){ $k=[StepList]::new($Name); for([int]$q=0;$q -le 3;$q++){ $k.Load('vload',$q,0,128*$q) }; for([int]$q=0;$q -le 3;$q++){ $k.R3('vasr-w',$q,$q,$(if($q){2}else{1})) }; for([int]$q=0;$q -le 3;$q++){ $k.Store('vstore',$q,0,128*$q) }; $k.Op('return'); return $k.Steps.ToArray() }
    # The numbers of a norm over all rows and channels of a tensor, 32 channels at a time.
    #   gain = w / sigma, offset = o - m mean / sigma, one shift for all: the largest that keeps gains under 2^14 and offsets under 2^28
    # r0 = moment records (512 bytes a block: 32 int32 each of sum x, a a, a b, b b, x = 256 a + b; 32,767 blocks at most), r1 = first gain vector,
    # r2 = record: 0 blocks in all records together, 4 1 / how many values, 8 epsilon in squared steps of x, 12 output blocks, 16 bytes from one to the next, 20 from a gain
    #   vector to its offsets, 24 from r1 to the word for the shift, 28 32 36 largest |w| |o| |m| (floats); 128 scratch; 256 which lanes count, all ones or zeros. Leaves mean at
    #   160 and 1 / sigma at 164, floats
    # r3 = 384 bytes a block: w, o and m over their largest, times 2^30, int32. Gains are int16 twice a lane, offsets int32 with half of the shift's unit.
    # Known: r0 is the r2 of an earlier call instead, whose mean and 1 / sigma count.
    static [hashtable[]] NormNumbers([string]$Name,[bool]$Known){
        $k=[StepList]::new($Name); $k.Enter(); if(!$Known){ $k.Load('load',4,2,0); $k.Imm(5,0xFFFF); $k.R2('vsplat',31,5); $k.Imm(6,16); $k.I('addi',5,2,256); $k.Load('vload',30,5,0)
        for([int]$v=0;$v -le 7;$v++){ $k.R3('vxor',$v,$v,$v) }
        $k.Loop(0,4,'sum')                                              # high and low halves apart, so that no sum passes 32 bits
        for([int]$q=0;$q -le 3;$q++){ $k.Load('vload',8+$q,0,128*$q) }
        for([int]$q=0;$q -le 3;$q++){ $k.R3('vasr-w',12+$q,8+$q,6); $k.R3('vand',8+$q,8+$q,31) }
        for([int]$q=0;$q -le 3;$q++){ $k.R3('vadd-w',$q,$q,12+$q); $k.R3('vadd-w',4+$q,4+$q,8+$q) }
        $k.I('addi',0,0,512); $k.Op('endloop0')
        # Low halves over 65,535 go to the high ones before lanes are added, or 2,048 blocks of them would pass 31 bits.
        for([int]$v=0;$v -le 3;$v++){ $k.R3('vasr-w',16+$v,$v+4,6); $k.R3('vadd-w',$v,$v,16+$v); $k.R3('vand',$v+4,$v+4,31) }; for([int]$v=0;$v -le 7;$v++){ $k.R3('vand',$v,$v,30) }
        # The lanes added up: all eight totals end in one vector, so memory is read once.
        $k.Imm(7,4); for([int]$v=0;$v -le 7;$v++){ $k.Align(16+$v,$v,$v,7) }; for([int]$v=0;$v -le 7;$v++){ $k.R3('vadd-w',$v,$v,16+$v) }
        foreach($r in [int[]]@(8,16,32,64)){ $k.Imm(7,$r); for([int]$v=0;$v -le 7;$v++){ $k.Align(16+$v,$v,$v,7) }; for([int]$v=0;$v -le 7;$v++){ $k.R3('vadd-w',$v,$v,16+$v) } }
        for([int]$v=0;$v -le 3;$v++){ $k.R3('vasr-w',16+$v,$v+4,6); $k.R3('vadd-w',$v,$v,16+$v); $k.R3('vand',$v+4,$v+4,31) }   # carried, so that a tensor's records may be cut anywhere
        $k.Imm(7,-4); for([int]$v=0;$v -le 3;$v++){ $k.Shuffle(8+2*$v,$v+4,$v,7) }                          # high and low of a total side by side
        # Totals as floats: 65,536 high + low. r20 = sum x, r21 = sum a a, r22 = sum a b, r23 = sum b b.
        $k.Float(24,65536)
        for([int]$q=0;$q -le 3;$q++){ $k.Store('vstore',8+2*$q,2,128); $k.Load('load',10,2,128); $k.Load('load',11,2,132); $k.R2('conv-w2sf',10,10); $k.R2('conv-w2sf',11,11); $k.R3('sfmpy',10,10,24); $k.R3('sfadd',20+$q,10,11) }
        $k.Load('load',25,2,4); $k.Load('load',26,2,8); $k.R3('sfmpy',20,20,25); $k.Float(27,512)
        $k.R3('sfmpy',21,21,24); $k.R3('sfmpy',22,22,27); $k.R3('sfadd',21,21,22); $k.R3('sfadd',21,21,23); $k.R3('sfmpy',21,21,25)
        $k.R3('sfmpy',22,20,20); $k.R3('sfsub',21,21,22); $k.R3('sfadd',21,21,26)
        $k.Steps.Add(@{Op='sfinvsqrta';d=22;e=1;s=21}); $k.Float(24,0.5); $k.Float(25,1.5); $k.InverseRoot(22,21,23,24,25) }else{ $k.Load('load',20,0,160); $k.Load('load',22,0,164) }
        $k.Store('store',20,2,160); $k.Store('store',22,2,164)
        # r18 = largest gain, r19 = bound for the offsets, r21 = mean / sigma times largest m
        $k.Load('load',10,2,28); $k.Load('load',11,2,32); $k.Load('load',12,2,36); $k.R3('sfmpy',18,10,22); $k.R3('sfmpy',21,20,22); $k.R3('sfmpy',21,21,12); $k.Imm(16,0x7FFFFFFFL); $k.R3('and',19,21,16); $k.R3('sfadd',19,19,11)
        $k.Float(12,1.0001); $k.R3('sfmpy',9,18,12); $k.I('lsr-i',9,9,23); $k.I('lsr-i',8,19,23); $k.Imm(12,140); $k.R3('sub',9,12,9); $k.Imm(12,154); $k.R3('sub',8,12,8)
        $k.R3('gt',0,9,8); $k.Steps.Add(@{Op='jump-p';u=0;Label="${Name}_offset"}); $k.I('addi',8,9,0); $k.Label('offset')
        $k.Imm(12,24); $k.R3('gt',0,12,8); $k.Steps.Add(@{Op='jump-p';u=0;Label="${Name}_few"}); $k.Imm(8,24); $k.Label('few')
        $k.Imm(12,1); $k.R3('gt',0,8,12); $k.Steps.Add(@{Op='jump-p';u=0;Label="${Name}_some"}); $k.Imm(8,1); $k.Label('some')
        $k.Load('load',12,2,24); $k.R3('add',12,1,12); $k.Store('store',8,12,0)
        # As Q31 numbers: r9 gains (2^15 too large), r10 offsets, r11 means
        $k.I('addi',12,8,127); $k.I('asl-i',26,12,23); $k.Float(12,32768); $k.R3('sfmpy',9,18,26); $k.R3('sfmpy',9,9,12); $k.R3('sfadd',27,26,26)
        $k.Load('load',10,2,32); $k.R3('sfmpy',10,10,27); $k.R3('sfmpy',11,21,27); foreach($r in [int[]]@(9,10,11)){ $k.R2('conv-sf2w-chop',$r,$r); $k.R2('vsplat',$r+11,$r) }
        $k.Imm(12,1); $k.I('addi',13,8,-1); $k.R2('vsplat',23,12); $k.Imm(4,8192); $k.R2('vsplat',24,4); $k.Imm(4,14)
        $k.Load('load',5,2,12); $k.Load('load',15,2,16); $k.Load('load',12,2,20); $k.R3('add',12,1,12); $k.R3('vasl-w',23,23,13); $k.Loop(0,5,'block')
        for([int]$q=0;$q -le 2;$q++){ $k.Load('vload',$q,3,128*$q) }; for([int]$q=0;$q -le 2;$q++){ $k.Multiply(4+$q,$q,20+$q) }
        $k.R3('vadd-w',4,4,24); $k.R3('vasr-w',4,4,4); $k.R3('vshuffe-h',4,4,4); $k.R3('vsub-w',5,5,6); $k.R3('vadd-w',5,5,23); $k.Store('vstore',4,1,0); $k.Store('vstore',5,12,0)
        $k.I('addi',3,3,384); $k.R3('add',1,1,15); $k.R3('add',12,12,15); $k.Op('endloop0'); $k.Leave(); return $k.Steps.ToArray()
    }
    # The largest value of each line, whatever its sign, to choose the line's step from while the program runs. A line is some tiles, blank rows included.
    # r0 = tiles, r1 = where to, a vector for each line with the answer in every 16-bit lane, r2 = record: 0 lines, 4 tile blocks in a line (tiles x blocks)
    static [hashtable[]] LinePeaks([string]$Name){
        $k=[StepList]::new($Name); $k.Load('load',8,2,0); $k.Load('load',9,2,4); $k.I('asl-i',9,9,3); for([int]$n=0;$n -le 5;$n++){ $k.Imm(2+$n,2 -shl $n) }; $k.Imm(10,0x80008000L); $k.R2('vsplat',31,10)
        $k.Loop(1,8,'line'); $k.R3('vxor',0,0,0); $k.R3('vxor',1,1,1); $k.Loop(0,9,'pair')
        foreach($q in [int[]]@(0,1)){ $k.Load('vload',2+$q,0,128*$q); $k.R3('vxor',2+$q,2+$q,31); $k.R2('vabs-h-sat',2+$q,2+$q); $k.R3('vmax-h',$q,$q,2+$q) }; $k.I('addi',0,0,256); $k.Op('endloop0')
        $k.R3('vmax-h',0,0,1); for([int]$r=2;$r -le 7;$r++){ $k.Align(1,0,0,$r); $k.R3('vmax-h',0,0,1) }     # each lane sees 1, 2, 4 .. 32 lanes further round
        $k.Store('vstore',0,1,0); $k.I('addi',1,1,128); $k.Op('endloop1'); $k.Op('return'); return $k.Steps.ToArray()
    }
    # The way back from a norm: y = x sigma + mean, x in 16 bits, as a gain under 2^15 and a shift that all numbers share.
    # r0 = the record where NormNumbers left mean and 1 / sigma, r1 = where to: 0 gain (twice, int16), 4 shift, 8 offset with half of the shift's unit
    # r2 = record: 0 steps of the result in one of x for sigma = 1, 4 steps of the result in one of the mean (floats)
    static [hashtable[]] BackNumbers([string]$Name){
        $k=[StepList]::new($Name); $k.Enter(); $k.Load('load',16,0,160); $k.Load('load',17,0,164); $k.Load('load',18,2,0); $k.Load('load',19,2,4); $k.R3('sfmpy',20,17,17)
        $k.Steps.Add(@{Op='sfinvsqrta';d=22;e=1;s=20}); $k.Float(24,0.5); $k.Float(25,1.5); $k.InverseRoot(22,20,23,24,25)                       # sigma = 1 / sqrt(1 / sigma^2)
        $k.R3('sfmpy',18,18,22); $k.R3('sfmpy',19,19,16); $k.I('lsr-i',4,18,23); $k.Imm(5,141); $k.R3('sub',4,5,4)                                # shift: gain in 2^14 .. 2^15
        $k.I('addi',5,4,127); $k.I('asl-i',5,5,23); $k.R3('sfmpy',18,18,5); $k.R3('sfmpy',19,19,5); $k.R3('sfmpy',5,5,24); $k.R3('sfadd',19,19,5); $k.R2('conv-sf2w-chop',18,18); $k.R2('conv-sf2w-chop',19,19)
        $k.Imm(6,65537); $k.R3('mpyi',18,18,6); $k.Store('store',18,1,0); $k.Store('store',4,1,4); $k.Store('store',19,1,8); $k.Leave(); return $k.Steps.ToArray()
    }
}
