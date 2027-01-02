#requires -Version 7.4
# How rows, lines, frames and samples become the tiles that the matrix unit reads, and back. HVX integers only, as step tables; see Kernels.ps1, which
# says what a tile is. StepList is PSC's, in its HexagonExecution faculty. Test-Kernels.ps1 checks all of them. None has run on a phone.
class LayoutKernels {
    # Turning 32 by 32 numbers of 16 bits over: v0 to v15 hold rows 2n and 2n+1 with 32 lanes. Two rounds take the vector number into the lane number and
    # leave each result in v{n} with its halves apart; Align by r5 and Shuffle by r6 then join them. v16 to v31 are lost.
    static [void] TurnConstants([StepList]$k){ $k.Imm(7,-4); $k.Imm(6,-2); $k.Imm(5,64) }
    static [void] Rounds([StepList]$k){ foreach($round in [int[]]@(0,1)){ for([int]$v=0;$v -le 7;$v++){ $k.Shuffle(16+2*$v,$v+8,$v,7) }; for([int]$v=0;$v -le 7;$v++){ $k.Shuffle(2*$v,24+$v,16+$v,7) } } }

    # One vector, over and over: 16 vectors a tile. r0 = first tile, r1 = the vector, r2 = record: 0 tiles, 4 bytes from one to the next
    static [hashtable[]] Fill([string]$Name){
        $k=[StepList]::new($Name); $k.Load('vload',0,1,0); $k.Load('load',4,2,0); $k.Load('load',5,2,4); $k.Loop(0,4,'tile'); $k.I('addi',6,0,1024)
        for([int]$q=0;$q -le 7;$q++){ $k.Store('vstore',0,0,128*$q); $k.Store('vstore',0,6,128*$q) }
        $k.R3('add',0,0,5); $k.Op('endloop0'); $k.Op('return'); return $k.Steps.ToArray()
    }
    # Rows past the end back to zero, in many tiles. r0 = the first such tile, r2 = record: 0 how many tiles, 4 bytes from one to the next, 8 blocks, 12 first blank row, even
    static [hashtable[]] BlankLines([string]$Name){
        $k=[StepList]::new($Name); $k.Imm(4,0x80008000L); $k.R2('vsplat',0,4); for([int]$n=0;$n -le 3;$n++){ $k.Load('load',4+$n,2,4*$n) }
        $k.I('lsr-i',7,7,1); $k.Imm(8,16); $k.R3('sub',8,8,7); $k.I('asl-i',7,7,7); $k.R3('add',0,0,7)
        $k.Label('line'); $k.I('addi',9,0,0); $k.Loop(1,6,'block'); $k.I('addi',10,9,0); $k.Loop(0,8,'row'); $k.Store('vstore',0,10,0); $k.I('addi',10,10,128); $k.Op('endloop0')
        $k.I('addi',9,9,2048); $k.Op('endloop1'); $k.R3('add',0,0,5); $k.Until(4,'line'); $k.Op('return'); return $k.Steps.ToArray()
    }
    # One row where the data end on an odd one. r0 = the vector of rows 2n and 2n+1 in the first block, r1 = blocks: the odd row to zero
    static [hashtable[]] BlankOdd([string]$Name){
        $k=[StepList]::new($Name); $k.Imm(4,0x0000FFFFL); $k.R2('vsplat',1,4); $k.Imm(4,0x80000000L); $k.R2('vsplat',2,4); $k.Loop(0,1,'block')
        $k.Load('vload',0,0,0); $k.R3('vand',0,0,1); $k.R3('vor',0,0,2); $k.Store('vstore',0,0,0); $k.I('addi',0,0,2048); $k.Op('endloop0'); $k.Op('return'); return $k.Steps.ToArray()
    }
    # r0 = first vector, r1 = how many: all zero, for signed numbers
    static [hashtable[]] Zeros([string]$Name){ $k=[StepList]::new($Name); $k.R3('vxor',0,0,0); $k.Loop(0,1,'one'); $k.Store('vstore',0,0,0); $k.I('addi',0,0,128); $k.Op('endloop0'); $k.Op('return'); return $k.Steps.ToArray() }
    # Picks rows of a table that lies in memory row by row, such as the word table of a text model, and lays them into tiles.
    # r0 = the first tile, r1 = the table, r2 = record: 0 tiles, 4 channels / 64, 8 bytes from a row of the table to the next, r3 = which rows, 32 numbers of 4 bytes for each tile.
    # The table is 16-bit, biased like the tiles, each row at a multiple of 128 bytes. A list that ends inside a tile is filled up with any row; BlankLines and BlankOdd clear what is too much.
    static [hashtable[]] Gather([string]$Name){
        $k=[StepList]::new($Name); $k.Load('load',4,2,0); $k.Load('load',5,2,4); $k.Load('load',6,2,8); $k.I('asl-i',8,5,12); $k.I('addi',8,8,-2048); $k.Imm(7,-2)
        $k.Label('tile'); $k.Imm(9,16); $k.Loop(1,9,'pair'); $k.Load('load',10,3,0); $k.Load('load',11,3,4); $k.I('addi',3,3,8); $k.R3('mpyi',10,10,6); $k.R3('mpyi',11,11,6)
        $k.R3('add',10,1,10); $k.R3('add',11,1,11); $k.I('addi',12,0,0); $k.I('addi',13,0,2048); $k.Loop(0,5,'channels')
        $k.Load('vload',0,10,0); $k.Load('vload',1,11,0); $k.Shuffle(2,1,0,7); $k.Store('vstore',2,12,0); $k.Store('vstore',3,13,0)          # the first row in the low halves, the second in the high ones
        $k.I('addi',10,10,128); $k.I('addi',11,11,128); $k.I('addi',12,12,4096); $k.I('addi',13,13,4096); $k.Op('endloop0'); $k.I('addi',0,0,128); $k.Op('endloop1')
        $k.R3('add',0,0,8); $k.Until(4,'tile'); $k.Op('return'); return $k.Steps.ToArray()
    }
    # Half tiles from one place to another, one block wide, when a line's rows start in the middle of a tile.
    # r0 = x, r1 = y, r2 = record: 0 half tiles, 4 and 8 bytes from a tile to the next, 12 and 16: 1 = start in the middle
    static [hashtable[]] MoveHalves([string]$Name){
        $k=[StepList]::new($Name); for([int]$n=0;$n -le 4;$n++){ $k.Load('load',4+$n,2,4*$n) }; $k.Imm(12,1024); $k.Imm(13,1)
        foreach($side in [int[]]@(0,1)){                                                                     # r10, r11 = this step and the next, for x; r2, r3 for y
            [int]$now=$side ? 2 : 10; [int]$then=$side ? 3 : 11; [int]$at=$side; [int]$tile=5+$side; [int]$mid=7+$side
            $k.R3('mpyi',14,$mid,12); $k.R3('add',$at,$at,14); $k.R3('sub',15,$tile,12)            # from the middle on: tile - 1,024
            $k.R3('sub',14,13,$mid); $k.R3('mpyi',$now,$mid,15); $k.R3('mpyi',9,14,12); $k.R3('add',$now,$now,9); $k.R3('mpyi',$then,$mid,12); $k.R3('mpyi',9,14,15); $k.R3('add',$then,$then,9)
        }
        $k.Loop(0,4,'half'); for([int]$q=0;$q -le 7;$q++){ $k.Load('vload',$q,0,128*$q) }; for([int]$q=0;$q -le 7;$q++){ $k.Store('vstore',$q,1,128*$q) }
        $k.R3('add',0,0,10); $k.R3('add',1,1,2); $k.I('addi',9,10,0); $k.I('addi',10,11,0); $k.I('addi',11,9,0); $k.I('addi',9,2,0); $k.I('addi',2,3,0); $k.I('addi',3,9,0)
        $k.Op('endloop0'); $k.Op('return'); return $k.Steps.ToArray()
    }

    # ---- Strides ----
    # For a convolution of kernel 8 and stride 4: row t of phase p is row 4 t - 2 + p of x, p = 0 to 3; a second tap one row on has the other four.
    # One block at a time. r0 = x (the tile before it is read too), r1 = phase 0, r2 = record: 0 tiles out, 4 x's bytes a tile, 8 y's, 12 from a phase to the next
    static [hashtable[]] SplitPhases([string]$Name){
        $k=[StepList]::new($Name); $k.Load('load',4,2,0); $k.Load('load',5,2,4); $k.Load('load',6,2,8); $k.Load('load',7,2,12)
        $k.R3('sub',8,0,5); $k.I('addi',8,8,1920); $k.Load('vload',0,8,0); $k.I('addi',5,5,-2048); $k.R3('add',9,1,7); $k.R3('add',10,9,7); $k.R3('add',11,10,7); $k.I('addi',6,6,-2048); $k.Imm(3,2)
        $k.Label('tile'); $k.Imm(12,4); $k.Loop(1,12,'from'); $k.Imm(13,4); $k.Loop(0,13,'four')
        for([int]$q=1;$q -le 4;$q++){ $k.Load('vload',$q,0,128*($q-1)) }
        $k.Shuffle(6,2,0,3); $k.Shuffle(8,3,1,3); $k.R3('vor',0,4,4)
        $k.Store('vstore',6,1,0); $k.Store('vstore',7,9,0); $k.Store('vstore',8,10,0); $k.Store('vstore',9,11,0)
        $k.I('addi',0,0,512); foreach($r in [int[]]@(1,9,10,11)){ $k.I('addi',$r,$r,128) }; $k.Op('endloop0'); $k.R3('add',0,0,5); $k.Op('endloop1')
        foreach($r in [int[]]@(1,9,10,11)){ $k.R3('add',$r,$r,6) }; $k.Until(4,'tile'); $k.Op('return'); return $k.Steps.ToArray()
    }
    # For a transposed convolution of kernel 8 and stride 4: row 4 t - 2 + p of y is row t of phase p. One block at a time; the tile before y gets two rows.
    # r0 = phase 0, r1 = y, r2 = record: 0 tiles in, 4 x's bytes a tile, 8 y's, 12 from a phase to the next
    static [hashtable[]] JoinPhases([string]$Name){
        $k=[StepList]::new($Name); $k.Load('load',4,2,0); $k.Load('load',5,2,4); $k.Load('load',6,2,8); $k.Load('load',7,2,12)
        $k.R3('sub',8,1,6); $k.I('addi',8,8,1920); $k.I('addi',6,6,-2048); $k.R3('add',9,0,7); $k.R3('add',10,9,7); $k.R3('add',11,10,7); $k.I('addi',5,5,-2048); $k.Imm(3,2)
        $k.Label('tile'); $k.Imm(12,4); $k.Loop(1,12,'to'); $k.Imm(13,4); $k.Loop(0,13,'four')
        $k.Load('vload',0,0,0); $k.Load('vload',1,9,0); $k.Load('vload',2,10,0); $k.Load('vload',3,11,0)
        $k.Shuffle(4,1,0,3); $k.Shuffle(6,3,2,3)                                                       # even rows in the lower one, odd rows in the upper
        $k.Store('vstore',4,8,0); $k.Store('vstore',6,1,0); $k.Store('vstore',5,1,128); $k.Store('vstore',7,1,256); $k.I('addi',8,1,384)
        $k.I('addi',1,1,512); foreach($r in [int[]]@(0,9,10,11)){ $k.I('addi',$r,$r,128) }; $k.Op('endloop0'); $k.R3('add',1,1,6); $k.Op('endloop1')
        foreach($r in [int[]]@(0,9,10,11)){ $k.R3('add',$r,$r,5) }; $k.Until(4,'tile'); $k.Op('return'); return $k.Steps.ToArray()
    }

    # ---- Sound in ----
    # The convolution of kernel 8 and stride 4 over a stereo signal, as one tap: row t has samples 4 t - 2 .. 4 t + 5 of both channels.
    # Lane 8 channel + 4 ((n / 2) % 2) + 2 (n / 4) + n % 2 holds sample 4 t - 2 + n.      r0 = left, r1 = right, int16, 128-byte aligned; 2 samples before are read, and some after
    # r2 = record: 0 tiles     r3 = tiles
    static [hashtable[]] StereoIn([string]$Name){
        $k=[StepList]::new($Name); $k.Load('load',12,2,0); $k.Imm(4,0x80008000L); [LayoutKernels]::TurnConstants($k)
        $k.Loop(1,12,'tile'); $k.Imm(8,124); $k.Imm(9,4); $k.Imm(10,-2)
        foreach($c in [int[]]@(0,1)){                                                                        # samples from -2 in v24, v25 and from 2 in v26, v27
            for([int]$q=0;$q -le 3;$q++){ $k.Load('vload',20+$q,$c,128*($q-1)) }
            $k.I('addi',7,8,0); foreach($q in [int[]]@(0,1)){ $k.Align(24+$q,21+$q,20+$q,7) }; $k.I('addi',7,9,0); foreach($q in [int[]]@(0,1)){ $k.Align(26+$q,22+$q,21+$q,7) }
            foreach($n in [int[]]@(0,1)){                                                                    # sample bits t t t t t s1 s0, turned five places: s1 | s0 t t t t t
                [int]$a=24+2*$n; for([int]$round=0;$round -le 4;$round++){ $k.Shuffle($a,$a+1,$a,6) }
                foreach($q in [int[]]@(0,1)){ $k.Align(20,$a+$q,$a+$q,5); $k.Shuffle(18,20,$a+$q,6); $k.R3('vor',4*$c+2*$q+$n,18,18) }
            }
        }
        $k.Imm(7,-4); for([int]$v=8;$v -le 15;$v++){ $k.R3('vxor',$v,$v,$v) }
        [LayoutKernels]::Rounds($k)
        $k.R2('vsplat',31,4); $k.I('addi',11,3,1024)
        for([int]$v=0;$v -le 15;$v++){ $k.Align(17,$v,$v,5); $k.Shuffle(18,17,$v,6); $k.R3('vxor',18,18,31); $k.Store('vstore',18,$v -lt 8 ? 3 : 11,128*($v -band 7)) }
        $k.I('addi',0,0,256); $k.I('addi',1,1,256); $k.I('addi',3,3,2048); $k.Op('endloop1'); $k.Op('return'); return $k.Steps.ToArray()
    }
    # 32 windowed frames of Points samples, Hop apart, side by side for RealFft: Points vectors of int32, a frame a lane. Points and Hop are whole multiples of 64.
    # r0 = first frame's first sample, int16, 128-byte aligned, r1 = where to, r2 = window, Points int16. Mirrored ends must be in the sound already.
    static [hashtable[]] FramesIn([string]$Name,[int]$Points,[int]$Hop){
        if($Points -lt 64 -or $Points%64 -or $Hop -lt 64 -or $Hop%64){ throw [ArgumentOutOfRangeException]::new('Points') }
        $k=[StepList]::new($Name); $k.Enter(); [LayoutKernels]::TurnConstants($k); $k.Imm(16,$Points/64); $k.Label('block')
        foreach($half in [int[]]@(0,1)){                                                                     # 32 samples of all frames: rows are samples once turned, so put frame pairs in
            $k.I('addi',8,0,0); $k.Imm(9,4*$Hop); $k.Imm(12,2*$Hop)
            # A vector has 64 samples of one frame. Frames 2n and 2n+1 make one vector of 32 lanes: sample, with frame as the half.
            for([int]$n=0;$n -le 15;$n++){ $k.Load('vload',28,8,0); $k.R3('add',10,8,12); $k.Load('vload',29,10,0); $k.Shuffle(30,29,28,6); $k.R3('vor',$n,30+$half,30+$half); $k.R3('add',8,8,9) }
            [LayoutKernels]::Rounds($k)
            for([int]$v=0;$v -le 15;$v++){ $k.Align(17,$v,$v,5); $k.Shuffle(18,17,$v,6); $k.Load('load',11,2,0); $k.R2('vsplat',20,11); $k.R3('vmpy-ww-h-h',22,18,20); $k.Store('vstore',22,1,0); $k.Store('vstore',23,1,128); $k.I('addi',2,2,4); $k.I('addi',1,1,256) }
        }
        $k.I('addi',0,0,128); $k.Until(16,'block'); $k.Leave(); return $k.Steps.ToArray()
    }
    # Eight lines of the spectrum as the channels of one: row = frame, lane 4 n + 2 channel + (0 real, 1 imaginary) of line 4 l - 2 + n.
    # r0 = left's bin 4 l - 2 (32 frames, int32 real then imaginary), r1 = right's, r2 = record: 0 blocks down (l), 4 bytes from one to the next in y, 8 gain Q31     r3 = y
    # OwnGains: each l has a gain of its own, one int32 after another from byte 128 of the record.
    static [hashtable[]] LinesIn([string]$Name){ return [LayoutKernels]::LinesIn($Name,$false) }
    static [hashtable[]] LinesIn([string]$Name,[bool]$OwnGains){
        $k=[StepList]::new($Name); [LayoutKernels]::TurnConstants($k); $k.Load('load',12,2,0); $k.Load('load',13,2,4); if(!$OwnGains){ $k.Load('load',4,2,8) }else{ $k.I('addi',2,2,128) }
        $k.Loop(1,12,'line'); if($OwnGains){ $k.Load('load',4,2,0); $k.I('addi',2,2,4) }; $k.R2('vsplat',31,4)
        for([int]$n=0;$n -le 7;$n++){ foreach($c in [int[]]@(0,1)){ $k.Load('vload',16,$c,0); $k.Load('vload',17,$c,128); $k.I('addi',$c,$c,256); $k.Multiply(18,16,31); $k.Multiply(19,17,31); $k.R3('vsat-h-w',2*$n+$c,19,18) } }
        [LayoutKernels]::Rounds($k)
        $k.Imm(8,0x80008000L); $k.R2('vsplat',31,8); $k.I('addi',11,3,1024)
        for([int]$v=0;$v -le 15;$v++){ $k.Align(17,$v,$v,5); $k.Shuffle(18,17,$v,6); $k.R3('vxor',18,18,31); $k.Store('vstore',18,$v -lt 8 ? 3 : 11,128*($v -band 7)) }
        $k.I('addi',0,0,-1024); $k.I('addi',1,1,-1024); $k.R3('add',3,3,13); $k.Op('endloop1'); $k.Op('return'); return $k.Steps.ToArray()
    }

    # ---- Sound out ----
    # One line's tile back to spectra: lanes 2 s and 2 s + 1 are real and imaginary part of signal s. r0 = tile, r1 = signal 0's bin, r2 = BackNumbers' answer,
    # r3 = record: 0 bytes from a signal to the next, 4 signals, 16 at most
    # First: the first of them, where memory holds only some of the signals at a time.
    # Down: many lines in one call, a tile each, bin after bin. The record then also has 4 lines, and from byte 128 an int32 a line: how many bytes behind r2 its answer lies.
    static [hashtable[]] LinesOut([string]$Name,[int]$Signals){ return [LayoutKernels]::LinesOut($Name,$Signals,0,$false) }
    static [hashtable[]] LinesOut([string]$Name,[int]$Signals,[int]$First){ return [LayoutKernels]::LinesOut($Name,$Signals,$First,$false) }
    static [hashtable[]] LinesOut([string]$Name,[int]$Signals,[int]$First,[bool]$Down){
        if($Signals -lt 1 -or $First -lt 0 -or $First+$Signals -gt 16){ throw [ArgumentOutOfRangeException]::new('First') }
        $k=[StepList]::new($Name); [LayoutKernels]::TurnConstants($k); $k.Load('load',13,3,0)
        if($Down){ $k.Load('load',12,3,4); $k.I('addi',4,2,0); $k.I('addi',3,3,128); $k.Loop(1,12,'line'); $k.Load('load',10,3,0); $k.I('addi',3,3,4); $k.R3('add',2,4,10); $k.I('addi',15,1,256) }
        $k.Imm(8,0x80008000L); $k.R2('vsplat',31,8); $k.I('addi',9,0,1024)
        for([int]$v=0;$v -le 15;$v++){ $k.Load('vload',$v,$v -lt 8 ? 0 : 9,128*($v -band 7)); $k.R3('vxor',$v,$v,31) }
        [LayoutKernels]::Rounds($k)
        $k.Load('load',10,2,0); $k.Load('load',11,2,4); $k.Load('load',12,2,8); $k.R2('vsplat',30,10); $k.R2('vsplat',29,12)
        for([int]$v=$First;$v -le ($First+$Signals-1);$v++){ $k.Align(17,$v,$v,5); $k.Shuffle(18,17,$v,6); $k.R3('vmpy-ww-h-h',20,18,30); foreach($w in [int[]]@(20,21)){ $k.R3('vadd-w',$w,$w,29); $k.R3('vasr-w',$w,$w,11) }
            $k.Store('vstore',20,1,0); $k.Store('vstore',21,1,128); $k.R3('add',1,1,13) }
        if($Down){ $k.I('addi',0,0,2048); $k.I('addi',1,15,0); $k.Op('endloop1') }
        $k.Op('return'); return $k.Steps.ToArray()
    }
    # 32 frames of Points samples from RealFft, windowed and added where they belong, Hop samples apart. Points and Hop are whole multiples of 32.
    # r0 = frames, Points vectors of int32, r1 = the first frame's first sample in the sum, int32, 128-byte aligned, r2 = window, Points int32 Q31. A windowed
    # sample is rounded to 16 bits before it is added, so the window also carries the scale.
    static [hashtable[]] FramesOut([string]$Name,[int]$Points,[int]$Hop){
        if($Points -lt 32 -or $Points%32 -or $Hop -lt 32 -or $Hop%32){ throw [ArgumentOutOfRangeException]::new('Points') }
        $k=[StepList]::new($Name); $k.Enter(); [LayoutKernels]::TurnConstants($k); $k.Imm(16,$Points/32); $k.Imm(17,65537); $k.Imm(18,4*$Hop)
        $k.Label('block')
        for([int]$n=0;$n -le 15;$n++){                                                                      # rows are samples, lanes frames
            foreach($q in [int[]]@(0,1)){ $k.Load('load',10+$q,2,4*$q); $k.R2('vsplat',28+$q,10+$q); $k.Load('vload',26+$q,0,128*$q) }
            foreach($q in [int[]]@(0,1)){ $k.Multiply(24+$q,26+$q,28+$q) }; $k.R3('vsat-h-w',$n,25,24); $k.I('addi',0,0,256); $k.I('addi',2,2,8)
        }
        [LayoutKernels]::Rounds($k)
        $k.R2('vsplat',30,17); $k.I('addi',8,1,0)
        for([int]$v=0;$v -le 15;$v++){ $k.Align(17,$v,$v,5); $k.Shuffle(18,17,$v,6); $k.R3('vmpy-ww-h-h',20,18,30)            # frame 2 v in the low halves
            foreach($q in [int[]]@(0,1)){ $k.Load('vload',22,8,0); $k.R3('vadd-w',22,22,20+$q); $k.Store('vstore',22,8,0); $k.R3('add',8,8,18) } }
        $k.I('addi',1,1,128); $k.Until(16,'block'); $k.Leave(); return $k.Steps.ToArray()
    }
    # A transposed convolution's four phases as sound: lane 4 s + p holds sample 4 t + p of signal s. r0 = tiles, r1 = signal 0's first sample, int32,
    # r2 = BackNumbers' answer, r3 = record: 0 tiles, 4 x's bytes a tile, 8 bytes from a signal to the next. Up to 8 signals, one block.
    static [hashtable[]] PhasesOut([string]$Name,[int]$Signals){
        $k=[StepList]::new($Name); $k.Enter(); [LayoutKernels]::TurnConstants($k); $k.Load('load',16,3,0); $k.Load('load',17,3,4); $k.Load('load',18,3,8); $k.Load('load',19,2,0); $k.Load('load',20,2,4); $k.Load('load',21,2,8)
        $k.Label('tile'); $k.Imm(8,0x80008000L); $k.R2('vsplat',31,8); $k.I('addi',9,0,1024)
        for([int]$v=0;$v -le 15;$v++){ $k.Load('vload',$v,$v -lt 8 ? 0 : 9,128*($v -band 7)); $k.R3('vxor',$v,$v,31) }
        [LayoutKernels]::Rounds($k)
        $k.R2('vsplat',30,19); $k.R2('vsplat',29,21); $k.I('addi',8,1,0)
        # Vector 2 s + p1 has lanes p0 t t t t t: turn the pair two places and it is 128 samples in order.
        for([int]$s=0;$s -le ($Signals-1);$s++){ foreach($round in [int[]]@(0,1)){ $k.Shuffle(2*$s,2*$s+1,2*$s,6) }
            foreach($q in [int[]]@(0,1)){ $k.Align(17,2*$s+$q,2*$s+$q,5); $k.Shuffle(18,17,2*$s+$q,6); $k.R3('vmpy-ww-h-h',20,18,30)  # words hold samples n and n + 32
                foreach($w in [int[]]@(20,21)){ $k.R3('vadd-w',$w,$w,29); $k.R3('vasr-w',$w,$w,20); $k.Store('vstore',$w,8,[int](256*$q+128*($w-20))) } }
            $k.R3('add',8,8,18) }
        $k.R3('add',0,0,17); $k.I('addi',1,1,512); $k.Until(16,'tile'); $k.Leave(); return $k.Steps.ToArray()
    }
    # Both branches added, into stereo PCM. r0 = left of the spectrum branch, r1 = right, int32; r2 = record: 0 vectors, 4 shift, 8 bytes from the one branch's
    # left to the other's, 12 the same for right; the other branch starts two samples early      r3 = where to, int16 left, right
    static [hashtable[]] Pcm([string]$Name){
        $k=[StepList]::new($Name); $k.Load('load',4,2,0); $k.Load('load',5,2,4); $k.Load('load',8,2,8); $k.Load('load',9,2,12); $k.R3('add',8,0,8); $k.R3('add',9,1,9)
        $k.I('addi',6,5,-1); $k.Imm(7,1); $k.R2('vsplat',3,7); $k.R3('vasl-w',3,3,6); $k.Imm(7,8); foreach($q in [int[]]@(0,1)){ $k.Load('vload',4+$q,8+$q,0) }; $k.Loop(0,4,'two')
        foreach($q in [int[]]@(0,1)){ $k.Load('vload',$q,$q,0); $k.Load('vload',6+$q,8+$q,128); $k.Align(8+$q,6+$q,4+$q,7); $k.R3('vor',4+$q,6+$q,6+$q); $k.R3('vadd-w',$q,$q,8+$q); $k.R3('vadd-w',$q,$q,3); $k.R3('vasr-w',$q,$q,5); $k.I('addi',$q,$q,128); $k.I('addi',8+$q,8+$q,128) }
        $k.R3('vsat-h-w',2,1,0); $k.Store('vstore',2,3,0); $k.I('addi',3,3,128); $k.Op('endloop0')
        $k.Op('return'); return $k.Steps.ToArray()
    }
    # ---- Phases to rows ----  Row n Phases + p of y is row n of phase p: what a transposed convolution of any stride, done as
    # a plain one for each phase, leaves behind. JoinPhases takes its four phases in another order, a line at a time.
    # One block at a time. r0 = phase 0, r1 = y, r2 = record: 0 tiles in, 4 x's bytes a tile, 8 y's, 12 from a phase to the next.   Phases 2 to 8
    static [hashtable[]] JoinRows([string]$Name,[int]$Phases){
        $k=[StepList]::new($Name); $k.Enter(); $k.Load('load',4,2,0); $k.Load('load',5,2,4); $k.Load('load',6,2,8); $k.Load('load',7,2,12); $k.I('addi',5,5,-2048); $k.I('addi',6,6,-2048); $k.I('addi',16,0,0); for([int]$p=1;$p -lt $Phases;$p++){ $k.R3('add',16+$p,15+$p,7) }; $k.Imm(8,16)
        $k.Label('tile'); [int]$out=0
        for([int]$j=0;$j -lt 16;$j++){
            for([int]$p=0;$p -lt $Phases;$p++){ $k.Load('vload',$p,16+$p,0); $k.I('addi',16+$p,16+$p,128) }
            for([int]$v=0;$v -lt $Phases;$v++){ [int[]]$from=0,0; [int[]]$odd=0,0; foreach($h in [int[]]@(0,1)){ $from[$h]=(2*$v+$h)%$Phases; $odd[$h]=(2*$v+$h) -ge $Phases }
                # the even row goes to the low half of each word, the odd one to the high half
                [int]$a=$from[0]; [int]$b=$from[1]; if($odd[0]){ $k.R3('vlsr-uw',8,$a,8); $a=8 }; if($odd[1]){ $k.R3('vlsr-uw',9,$b,8); $b=9 }
                $k.R3('vshuffe-h',10,$b,$a); $k.Store('vstore',10,1,0); $k.I('addi',1,1,128); if((++$out)%16 -eq 0){ $k.R3('add',1,1,6) } } }
        for([int]$p=0;$p -lt $Phases;$p++){ $k.R3('add',16+$p,16+$p,5) }; $k.Until(4,'tile'); $k.Leave(); return $k.Steps.ToArray()
    }
    # ---- One row over another ----  An even row of y becomes an even row of x, such as the mirrored row above a tensor's first.
    # r0 = the pair of rows of x that the row is in, r1 = the pair of y, r2 = record: 0 blocks of 32 channels, 4 bytes from one to the next
    static [hashtable[]] CopyRow([string]$Name){
        $k=[StepList]::new($Name); $k.Load('load',3,2,0); $k.Load('load',4,2,4); $k.Imm(6,65535); $k.R2('vsplat',31,6); $k.Imm(6,0xffff0000L); $k.R2('vsplat',30,6); $k.Loop(0,3,'block')
        $k.Load('vload',0,0,0); $k.Load('vload',1,1,0); $k.R3('vand',0,0,31); $k.R3('vand',1,1,30); $k.R3('vor',0,0,1); $k.Store('vstore',0,1,0); $k.R3('add',0,0,4); $k.R3('add',1,1,4); $k.Op('endloop0'); $k.Op('return'); return $k.Steps.ToArray()
    }
}
