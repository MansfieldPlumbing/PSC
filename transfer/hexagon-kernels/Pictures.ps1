#requires -Version 7.4
# What pictures need beside sound: rows moved by a table, rows set to a value, group norms by groups, products of two tensors, SiLU. HVX integers and a few scalar floats,
# as step tables; Kernels.ps1 has StepList and says what a tile is. Test-Kernels.ps1 checks all of them. None has run on a phone.
#
# A picture is one long line of rows here: pixel (i, j) is row i S + j with S = width + 1, so that one blank row stands between lines and a convolution's taps past a
# line's end read zeros. A tap (y, x) is a tap y S + x rows away, and a 3 by 3 kernel is nine taps of the usual matrix kernel. S + 1 blank rows stand before and after.
class PictureKernels {
    # Rows from anywhere to anywhere, all blocks alike: upsampling, the four phases of a stride of 2, rows packed together.
    # r0 = x, r1 = y, r2 = record: 0 vectors to write, 4 blocks; at 128 three words a vector: where its even row and where its odd row come from, bytes from x to that
    # row's vector plus 16 for an odd row, and bytes from y to the vector.       vmem drops the low bits and the shift reads only them, so a word serves both.
    static [hashtable[]] MapRows([string]$Name){
        $k=[StepList]::new($Name); $k.Load('load',4,2,0); $k.Load('load',5,2,4); $k.I('addi',2,2,128); $k.Loop(1,4,'vector')
        for([int]$n=0;$n -le 2;$n++){ $k.Load('load',6+$n,2,4*$n) }; $k.R3('add',9,0,6); $k.R3('add',10,0,7); $k.R3('add',11,1,8); $k.I('addi',2,2,12); $k.Loop(0,5,'block')
        $k.Load('vload',0,9,0); $k.Load('vload',1,10,0); $k.R3('vasr-w',0,0,6); $k.R3('vasr-w',1,1,7); $k.R3('vshuffe-h',2,1,0); $k.Store('vstore',2,11,0)
        foreach($r in [int[]]@(9,10,11)){ $k.I('addi',$r,$r,2048) }; $k.Op('endloop0'); $k.Op('endloop1'); $k.Op('return'); return $k.Steps.ToArray()
    }
    # Some rows set to given numbers, a number a channel: the blank rows after a norm, or the mark that keeps a row out of attention.
    # r0 = tensor, r1 = values, 32 words a block (biased, the number in both halves), r2 = record: 0 vectors, 4 blocks, 8 bytes from one block's values to the next (0: all alike);
    # at 128 two words a vector: bytes to it, and which bits stay
    static [hashtable[]] SetRows([string]$Name){
        $k=[StepList]::new($Name); $k.Load('load',4,2,0); $k.Load('load',5,2,4); $k.Load('load',6,2,8); $k.I('addi',2,2,128); $k.Imm(7,-1); $k.Loop(1,4,'vector')
        $k.Load('load',8,2,0); $k.Load('load',9,2,4); $k.I('addi',2,2,8); $k.R3('add',10,0,8); $k.I('addi',11,1,0); $k.R2('vsplat',3,9); $k.R3('xor',12,9,7); $k.R2('vsplat',4,12); $k.Loop(0,5,'block')
        $k.Load('vload',0,10,0); $k.Load('vload',1,11,0); $k.R3('vand',0,0,3); $k.R3('vand',1,1,4); $k.R3('vor',0,0,1); $k.Store('vstore',0,10,0); $k.I('addi',10,10,2048); $k.R3('add',11,11,6)
        $k.Op('endloop0'); $k.Op('endloop1'); $k.Op('return'); return $k.Steps.ToArray()
    }
    # Sums of a tensor's channels, as NormKernels::Moments, for any number of blocks and tiles that lie apart: one part of a wider tensor, or a wider tensor in one go.
    # r0 = x, r1 = record, 512 bytes a block, added to what is there, r2 = record: 0 blocks, 4 tiles, 1,000 at most, 8 bytes from one tile to the next
    static [hashtable[]] MomentsApart([string]$Name){
        $k=[StepList]::new($Name); $k.Imm(6,0x80008000L); $k.R2('vsplat',31,6); $k.Imm(6,0x00FF00FFL); $k.R2('vsplat',30,6); $k.Imm(12,0x00010001L); $k.Load('load',3,2,0); $k.Load('load',8,2,4); $k.Load('load',9,2,8); $k.I('addi',9,9,-2048)
        $k.Imm(7,8); $k.Imm(15,4); $k.Label('block'); for([int]$v=0;$v -le 7;$v++){ $k.R3('vxor',$v,$v,$v) }; $k.I('addi',5,0,0); $k.Loop(1,8,'tile'); $k.Loop(0,15,'four')
        for([int]$q=0;$q -le 3;$q++){ $k.Load('vload',8+$q,5,128*$q); $k.R3('vxor',8+$q,8+$q,31); $k.R3('vasr-h',12+$q,8+$q,7); $k.R3('vand',16+$q,8+$q,30) }
        for([int]$q=0;$q -le 3;$q++){ $k.R3('vmpy-acc-ww-h-r',0,8+$q,12); $k.R3('vmpy-acc-ww-h-h',2,12+$q,12+$q); $k.R3('vmpy-acc-ww-h-h',4,12+$q,16+$q); $k.R3('vmpy-acc-ww-h-h',6,16+$q,16+$q) }
        $k.I('addi',5,5,512); $k.Op('endloop0'); $k.R3('add',5,5,9); $k.Op('endloop1')
        for([int]$q=0;$q -le 3;$q++){ $k.R3('vadd-w',2*$q,2*$q,2*$q+1); $k.Load('vload',8+$q,1,128*$q); $k.R3('vadd-w',2*$q,2*$q,8+$q); $k.Store('vstore',2*$q,1,128*$q) }
        $k.I('addi',0,0,2048); $k.I('addi',1,1,512); $k.Until(3,'block'); $k.Op('return'); return $k.Steps.ToArray()
    }
    # A group norm's numbers. Groups need not end where blocks of 32 do, and every channel may have a step of its own, so that parts of different steps join without a copy.
    #   gain = w step / (sigma out), offset = o / out - w mean / (sigma out), one shift for all: gains under 2^14, offsets under 2^28
    # r0 = NormKernels::Moments' record of all channels, r1 = ScaleAdd's record + 128 (gains, twice an int16; offsets 256 bytes on, with half of the shift's unit; 512 bytes a block)
    # r2 = record: 0 groups, 4 channels a group, 8 1 / values a group (float), 12 epsilon (float), 16 bytes from r1 to the word for the shift
    # r3 = 16 bytes a channel, floats: its step, w step / out, o / out, w / out
    static [hashtable[]] GroupNumbers([string]$Name){
        $k=[StepList]::new($Name); $k.Enter(); $k.Load('load',16,2,0); $k.Load('load',17,2,4); $k.Load('load',18,2,8); $k.Load('load',19,2,12)
        $k.Imm(4,0); $k.I('addi',5,3,0); $k.Imm(6,384); $k.Float(7,65536); $k.Float(8,512); $k.Imm(9,0); $k.Imm(15,0); $k.Imm(26,0x7FFFFFFFL)          # r4 channel, r5 its numbers, r9 and r15 the largest gain and offset
        $k.Label('group'); $k.Imm(20,0); $k.Imm(21,0); $k.I('addi',27,5,0); $k.I('addi',28,4,0); $k.Loop(0,17,'sum')
        $k.I('lsr-i',10,4,5); $k.R3('mpyi',10,10,6); $k.I('asl-i',11,4,2); $k.R3('add',10,10,11); $k.R3('add',10,10,0)                                    # block b, lane c: 512 b + 4 c
        $k.Load('load',11,10,0); $k.Load('load',12,10,128); $k.Load('load',13,10,256); $k.Load('load',14,10,384); for([int]$r=11;$r -le 14;$r++){ $k.R2('conv-w2sf',$r,$r) }; $k.Load('load',22,5,0)
        $k.R3('sfmpy',11,11,22); $k.R3('sfmpy',22,22,22); $k.R3('sfmpy',12,12,7); $k.R3('sfmpy',13,13,8); $k.R3('sfadd',12,12,13); $k.R3('sfadd',12,12,14); $k.R3('sfmpy',12,12,22)
        $k.R3('sfadd',20,20,11); $k.R3('sfadd',21,21,12); $k.I('addi',4,4,1); $k.I('addi',5,5,16); $k.Op('endloop0')
        $k.R3('sfmpy',20,20,18); $k.R3('sfmpy',21,21,18); $k.R3('sfmpy',22,20,20); $k.R3('sfsub',21,21,22); $k.R3('sfadd',21,21,19)
        $k.Steps.Add(@{Op='sfinvsqrta';d=22;e=1;s=21}); $k.Float(24,0.5); $k.Float(25,1.5); $k.InverseRoot(22,21,23,24,25); $k.R3('sfmpy',20,20,22)          # r22 = 1 / sigma, r20 = mean / sigma
        $k.I('addi',5,27,0); $k.I('addi',4,28,0); $k.Loop(0,17,'put')
        $k.I('lsr-i',10,4,5); $k.R3('mpyi',10,10,6); $k.I('asl-i',11,4,2); $k.R3('add',10,10,11); $k.R3('add',10,10,1)
        $k.Load('load',11,5,4); $k.Load('load',12,5,8); $k.Load('load',13,5,12); $k.R3('sfmpy',11,11,22); $k.R3('sfmpy',13,13,20); $k.R3('sfsub',12,12,13); $k.Store('store',11,10,0); $k.Store('store',12,10,256)
        $k.R3('and',11,11,26); $k.R3('and',12,12,26); $k.R3('sfmax',9,9,11); $k.R3('sfmax',15,15,12); $k.I('addi',4,4,1); $k.I('addi',5,5,16); $k.Op('endloop0')
        $k.Until(16,'group')
        # The shift: the largest that keeps both in their bounds, 1 to 24
        $k.Float(12,1.0001); $k.R3('sfmpy',9,9,12); $k.I('lsr-i',9,9,23); $k.I('lsr-i',8,15,23); $k.Imm(12,140); $k.R3('sub',9,12,9); $k.Imm(12,154); $k.R3('sub',8,12,8)
        $k.R3('gt',0,9,8); $k.Steps.Add(@{Op='jump-p';u=0;Label="${Name}_offset"}); $k.I('addi',8,9,0); $k.Label('offset')
        $k.Imm(12,24); $k.R3('gt',0,12,8); $k.Steps.Add(@{Op='jump-p';u=0;Label="${Name}_few"}); $k.Imm(8,24); $k.Label('few')
        $k.Imm(12,1); $k.R3('gt',0,8,12); $k.Steps.Add(@{Op='jump-p';u=0;Label="${Name}_some"}); $k.Imm(8,1); $k.Label('some')
        $k.Load('load',12,2,16); $k.R3('add',12,1,12); $k.Store('store',8,12,0); $k.I('addi',12,8,127); $k.I('asl-i',26,12,23); $k.R3('sfmpy',25,26,24)     # r26 = 2^shift, r25 = half
        $k.Imm(27,65535); $k.Imm(28,65537); $k.Imm(9,0); $k.Loop(0,4,'whole')
        $k.I('lsr-i',10,9,5); $k.R3('mpyi',10,10,6); $k.I('asl-i',11,9,2); $k.R3('add',10,10,11); $k.R3('add',10,10,1)
        $k.Load('load',11,10,0); $k.Load('load',12,10,256); $k.R3('sfmpy',11,11,26); $k.R3('sfmpy',12,12,26); $k.R3('sfadd',12,12,25); $k.R2('conv-sf2w-chop',11,11); $k.R2('conv-sf2w-chop',12,12)
        $k.R3('and',11,11,27); $k.R3('mpyi',11,11,28); $k.Store('store',11,10,0); $k.Store('store',12,10,256); $k.I('addi',9,9,1); $k.Op('endloop0'); $k.Leave(); return $k.Steps.ToArray()
    }
    # Two tensors multiplied, row by row and channel by channel, each channel with a shift of its own: products of large and of small channels both fill their 16 bits.
    #   y = (x other + half) >> shift, saturated
    # r0 = x, r1 = other, r2 = record: 0 blocks of 2,048 bytes; at 128 + 256 b for block b 32 shifts, then 32 halves of their units (int32)      r3 = y (may be r0 or r1)
    static [hashtable[]] Product([string]$Name){
        $k=[StepList]::new($Name); $k.Imm(6,0x80008000L); $k.R2('vsplat',31,6); $k.Load('load',4,2,0); $k.I('addi',2,2,128); $k.Imm(7,8); $k.Loop(1,4,'block'); $k.Load('vload',29,2,0); $k.Load('vload',30,2,128); $k.I('addi',2,2,256); $k.Loop(0,7,'two')
        foreach($q in [int[]]@(0,1)){ $k.Load('vload',$q,0,128*$q); $k.Load('vload',2+$q,1,128*$q); $k.R3('vxor',$q,$q,31); $k.R3('vxor',2+$q,2+$q,31); [int]$t=4+2*$q; $k.R3('vmpy-ww-h-h',$t,$q,2+$q)
            foreach($w in [int[]]@($t,($t+1))){ $k.R3('vadd-w',$w,$w,30); $k.R3('vasr-wv',$w,$w,29) }; $k.R3('vsat-h-w',$q,$t+1,$t); $k.R3('vxor',$q,$q,31); $k.Store('vstore',$q,3,128*$q) }
        foreach($r in [int[]]@(0,1,3)){ $k.I('addi',$r,$r,256) }; $k.Op('endloop0'); $k.Op('endloop1'); $k.Op('return'); return $k.Steps.ToArray()
    }
    # A table that makes VectorKernels::GeluScaled a SiLU:   silu(x) = max(x, 0) - t sigmoid(-t), t = |x|.  2 sigmoid(-t) over 0 .. 16, so |x| is to be taken to 512 = 1, not 2,048.
    static [byte[]] SiluTable(){
        $bytes=[byte[]]::new(256)
        for([int]$n=0;$n -lt 64;$n++){ [double[]]$y=foreach($a in [double[]]@(($n/4.0),(($n+0.5)/4.0),(($n+1)/4.0))){ 2/(1+[Math]::Exp($a)) }
            [int]$at=$n -lt 32 ? 4*$n : 4*($n-32)+2; [double]$mid=$y[1]-($y[0]+$y[2])/2
            [BitConverter]::GetBytes([int16][Math]::Min(32767,[Math]::Round(32768*($y[0]+$mid/2)))).CopyTo($bytes,$at); [BitConverter]::GetBytes([int16][Math]::Round(32768*($y[2]-$y[0]))).CopyTo($bytes,128+$at) }
        return $bytes
    }
}
