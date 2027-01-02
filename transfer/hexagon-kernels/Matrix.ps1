#requires -Version 7.4
# 16-bit data by 16-bit weights on the matrix unit, which multiplies unsigned bytes by signed bytes, and the vector kernels around it.
# See Kernels.ps1 for the tiles. StepList is PSC's, in its HexagonExecution faculty. Test-Kernels.ps1 runs all of this, the matrix unit by MatrixUnit.ps1.
#   data    x = 256 h + l, the biased u16 tiles as they are: h (zero at 128) stands in the odd byte of each halfword, l (zero at 0) in the even one
#   weights w = 256 W + V, both signed bytes, two planes
# The unit works on all 64 bytes of a channel's 32 rows at once, so one multiply by W makes h W in the odd positions and l W in the even ones,
# and one by V makes h V and l V: two multiplies where taking the planes one at a time needs four.
#   x w = 65,536 (h - 128) W + 256 l W + 256 (h - 128) V + l V
# The first three terms leave as windows of 16 bits, each two byte planes. The last one stands in the even bytes of planes 4 and 5, 256 times too large. JoinPlanes adds it
# with Fourth, where it fits in 16 bits (FourthFits); otherwise only its mean counts, which is in the third term's offset.
#   plane 0, 1  high and low byte of  A = (h - 128) W, shifted right by L, biased u16, saturated     in the odd bytes
#   plane 2, 3                        B = (l - 128) W, shifted by L + 8, signed; A has the 128 W        in the even bytes
#   plane 4, 5                        C = (h - 128) V + l V / 256, shifted by L + 8, signed          in the odd bytes
# y = A + B + C, in steps of 2^L times 65,536 times both scales.
#
# LiveWeights lays a tensor out as weights at run time; MatrixNumbers does it ahead of time. L runs from -6 to 7, one for each output.
class MatrixNumbers {
    # PSC's own kernel for this: Create, then [HexagonMatrixBuilder]::Build. Library is the assembly of PSC's Hexagon faculty; Taps come from its HexagonTap.
    static [object] Kernel([Reflection.Assembly]$Library,[int]$InputBlocks,[int]$OutputGroups,[object]$Taps,[long]$PlaneStride,[int]$OutputHalves){
        [type]$sum=$Library.GetType('HexagonSum',$true); [type]$store=$Library.GetType('HexagonStore',$true); [type]$kernel=$Library.GetType('HexagonMatrixKernel',$true); $sums=[Array]::CreateInstance($sum,2)
        $list={ param([string[]]$Names) $a=[Array]::CreateInstance($store,$Names.Length); for([int]$n=0;$n -lt $Names.Length;$n++){ $a[$n]=[Enum]::Parse($store,$Names[$n]) }; ,$a }
        $sums[0]=$sum::Create([int[]]@(0),[int[]]@(0),[int[]]@(0,1,2,3),(& $list 'KeepSaturate','KeepWrap','KeepWrap','Wrap')); $sums[1]=$sum::Create([int[]]@(0),[int[]]@(1),[int[]]@(4,5),(& $list 'KeepWrap','Wrap'))
        $one=$kernel::Create($InputBlocks,$OutputGroups,$Taps,$sums,3,$PlaneStride,[Enum]::Parse($Library.GetType('HexagonWalk',$true),'Stream')); $one.OutputHalves=$OutputHalves; return $one
    }
    # Whether JoinPlanes may add the fourth product, for weights as Tables takes them: V times bytes of any value has to stay in 16 bits, or it goes round and does harm.
    # Bytes that differ from each other add up like noise, 4.5 times whose size is allowed for; bytes that are all the same, as in silence, add up to 128 times the sum of V.
    static [bool] FourthFits([double[,,]]$Weights){
        for([int]$o=0;$o -lt $Weights.GetLength(2);$o++){ [double]$largest=1e-9; [double]$unit=0; foreach($pass in [int[]]@(0,1)){ [double]$sum=0; [double]$square=0
            for([int]$k=0;$k -lt $Weights.GetLength(0);$k++){ for([int]$i=0;$i -lt $Weights.GetLength(1);$i++){ [double]$one=$Weights[$k,$i,$o]
                if($pass){ [int]$q=[Math]::Round($one*65536*$unit); [int]$v=$q-256*(($q+128) -shr 8); $sum+=$v; $square+=$v*$v }else{ $largest=[Math]::Max($largest,[Math]::Abs($one)) } } }
            if(!$pass){ $unit=[Math]::Pow(2,[Math]::Clamp([Math]::Floor([Math]::Log2(32639/65536/$largest)),-6,7)) }
            elseif([Math]::Max(4.5*73.9*[Math]::Sqrt($square),128*[Math]::Abs($sum)) -ge 32000*256*$unit){ return $false } } }
        return $true
    }
    # Weights[tap, input, output] in steps of y for a step of x, Offsets in steps of y, to panels and column tables.
    # Panels: group of 64 outputs, tap, block of 32 inputs, 2,048 bytes; first all of W, then all of V. Tables: 6 x 256 bytes for each 32 outputs.
    static [byte[][]] Tables([double[,,]]$Weights,[double[]]$Offsets){
        [int]$taps=$Weights.GetLength(0); [int]$in=$Weights.GetLength(1); [int]$out=$Weights.GetLength(2); [int]$groups=($out+63) -shr 6; [int]$blocks=($in+31) -shr 5; [int]$plane=2048*$groups*$taps*$blocks
        [byte[]]$panels=[byte[]]::new(2*$plane); [byte[]]$tables=[byte[]]::new(3072*$groups)
        for([int]$o=0;$o -lt 64*$groups;$o++){ [double]$largest=1e-9; if($o -lt $out){ for([int]$k=0;$k -lt $taps;$k++){ for([int]$i=0;$i -lt $in;$i++){ $largest=[Math]::Max($largest,[Math]::Abs($Weights[$k,$i,$o])) } } }
            [int]$L=[Math]::Clamp([Math]::Floor([Math]::Log2(32639/65536/$largest)),-6,7); [double]$unit=[Math]::Pow(2,$L); [long]$sumW=0; [long]$sumV=0; if($largest*65536*$unit -gt 32640){ throw "Output $o is too fine for its weights: at least $([Math]::Ceiling($largest/31.8)) times larger steps." }
            if($o -lt $out){ for([int]$k=0;$k -lt $taps;$k++){ for([int]$i=0;$i -lt $in;$i++){ [int]$q=[Math]::Round($Weights[$k,$i,$o]*65536*$unit); [int]$w=($q+128) -shr 8; [int]$v=$q-256*$w; $sumW+=$w; $sumV+=$v
                [int]$at=2048*((($o -shr 6)*$taps+$k)*$blocks+($i -shr 5))+1024*(($o -band 63) -shr 5)+128*(($i -band 31) -shr 2)+4*($o -band 31)+($i -band 3); $panels[$at]=[byte]($w -band 255); $panels[$plane+$at]=[byte]($v -band 255) } } }
            [double]$offset=$o -lt $out ? $Offsets[$o] : 0; [int]$a=[Math]::Round(-128*$sumW+$sumW/2+$unit*32768+$unit/2-0.25+$offset*$unit); [int]$b=[Math]::Round(-128*$sumW+128*$unit); [int]$c=[Math]::Round(-128*$sumV+$sumV/2+128*$unit)
            for([int]$n=0;$n -lt 6;$n++){ [int]$at=1536*($o -shr 5)+256*$n+4*($o -band 31); [int]$scale=1024*(@(16,24,8,16,8,16)[$n]-$L); [BitConverter]::GetBytes($scale).CopyTo($tables,$at); [BitConverter]::GetBytes([int]@($a,$a,$b,$b,$c,$c)[$n]).CopyTo($tables,$at+128) } }
        return [byte[][]]@($panels,$tables)
    }
}
class MatrixKernels {
    # Planes into 16-bit tiles: y = A + B + C, saturated, biased u16; with Scale also times a Q15 ratio of each lane.
    # r0 = planes, r1 = y, r2 = record: 0 blocks, 4 bytes from one plane to the next, 8 and 12 bytes from one block to the next in the planes and in y;
    # with Scale at 128 the ratios (int16 twice, 32 lanes, the same for every block)
    # Fourth: also the product of both low bytes, D / 256.
    static [hashtable[]] JoinPlanes([string]$Name,[bool]$Scale){ return [MatrixKernels]::JoinPlanes($Name,$Scale,$false) }
    static [hashtable[]] JoinPlanes([string]$Name,[bool]$Scale,[bool]$Fourth){
        $k=[StepList]::new($Name); $k.Imm(6,0x80008000L); $k.R2('vsplat',31,6); if($Scale){ $k.Load('vload',30,2,128) }
        $k.Load('load',10,2,0); $k.Load('load',11,2,4); $k.Load('load',12,2,8); $k.Load('load',13,2,12); $k.I('addi',12,12,-2048); $k.I('addi',13,13,-2048)
        $k.I('addi',3,0,0); for([int]$p=0;$p -le 4;$p++){ $k.R3('add',4+$p,3+$p,11) }; $k.Imm(9,4); if($Fourth){ $k.Imm(14,0x00800080); $k.R2('vsplat',29,14); $k.Imm(14,8) }
        $k.Loop(1,10,'block'); $k.Loop(0,9,'four')
        for([int]$q=0;$q -le 3;$q++){ for([int]$p=0;$p -le 5;$p++){ $k.Load('vload',6*$q+$p,3+$p,128*$q) } }           # four vectors at a time: a load in each packet, and the sums fit beside them
        for([int]$q=0;$q -le 3;$q++){ [int]$v=6*$q; $k.R3('vshuffo-b',$v,$v,$v+1); $k.R3('vshuffe-b',$v+2,$v+2,$v+3); if($Fourth){ $k.R3('vshuffe-b',24+$q,$v+4,$v+5) }; $k.R3('vshuffo-b',$v+4,$v+4,$v+5)
            if($Fourth){ $k.R3('vadd-h-sat',24+$q,24+$q,29); $k.R3('vasr-h',24+$q,24+$q,14); $k.R3('vadd-h',$v+4,$v+4,24+$q) }
            $k.R3('vxor',$v,$v,31); $k.R3('vadd-h',$v+2,$v+2,$v+4); $k.R3('vadd-h-sat',$v,$v,$v+2); if($Scale){ $k.R3('vmpy-h-rnd-sat',$v,$v,30) }
            $k.R3('vxor',$v,$v,31); $k.Store('vstore',$v,1,128*$q) }
        for([int]$p=0;$p -le 5;$p++){ $k.I('addi',3+$p,3+$p,512) }; $k.I('addi',1,1,512); $k.Op('endloop0')
        for([int]$p=0;$p -le 5;$p++){ $k.R3('add',3+$p,3+$p,12) }; $k.R3('add',1,1,13); $k.Op('endloop1'); $k.Op('return'); return $k.Steps.ToArray()
    }
    # A live tensor as weights. Rows are inputs, channels outputs; 32 outputs of a group of 64. Values above 32,639 are cut: V is signed.
    # r0 = tensor, r1 = W panels, r2 = record: 0 blocks of 32 rows, 4 bytes from one to the next, 8 bytes from a W panel to its V panel, 12 flip: 0x80008000 where the tensor is
    # biased, 0 where it is signed     r3 = sums over the inputs, 32 int32 of W, then of V
    # In a panel, output c's weight for input i stands at byte 128 (i / 4) + 4 c + i % 4; the group's other 32 outputs start 1,024 bytes on.
    static [hashtable[]] LiveWeights([string]$Name){
        $k=[StepList]::new($Name); $k.Load('load',4,2,0); $k.Load('load',5,2,4); $k.Load('load',6,2,8); $k.Load('load',8,2,12); $k.R2('vsplat',31,8)
        $k.Imm(8,0x7F7F7F7FL); $k.R2('vsplat',30,8); $k.Imm(8,0x00800080L); $k.R2('vsplat',29,8); $k.Imm(8,0x00FF00FFL); $k.R2('vsplat',28,8); $k.Imm(8,0x80808080L); $k.R2('vsplat',27,8)
        $k.Imm(9,0x00010001L); $k.Imm(10,8); $k.Imm(7,2); $k.R3('add',6,1,6); $k.Imm(12,4)
        foreach($v in [int[]]@(20,21,22,23)){ $k.R3('vxor',$v,$v,$v) }
        $k.Loop(1,4,'tile'); $k.I('addi',11,0,0); $k.R3('vxor',24,24,24); $k.R3('vxor',25,25,25); $k.Loop(0,12,'four')
        for([int]$q=0;$q -le 3;$q++){ $k.Load('vload',$q,11,128*$q) }
        for([int]$q=0;$q -le 3;$q++){ $k.R3('vxor',$q,$q,31); $k.R3('vmin-h',$q,$q,30); $k.R3('vadd-h',$q,$q,29) }         # half of V's range, so that V is signed
        for([int]$q=0;$q -le 3;$q++){ $k.R3('vasr-h',4+$q,$q,10); $k.R3('vand',8+$q,$q,28) }
        for([int]$q=0;$q -le 3;$q++){ $k.R3('vadd-h',24,24,4+$q); $k.R3('vadd-h',25,25,8+$q) }
        foreach($q in [int[]]@(0,1)){ $k.Shuffle(12+2*$q,2*$q+1,2*$q,7); $k.R3('vshuffo-b',16+$q,13+2*$q,12+2*$q); $k.R3('vshuffe-b',18+$q,13+2*$q,12+2*$q); $k.R3('vxor',18+$q,18+$q,27)
            $k.Store('vstore',16+$q,1,128*$q); $k.Store('vstore',18+$q,6,128*$q) }
        $k.I('addi',11,11,512); $k.I('addi',1,1,256); $k.I('addi',6,6,256); $k.Op('endloop0')
        $k.R3('vmpy-acc-ww-h-r',20,24,9); $k.R3('vmpy-acc-ww-h-r',22,25,9); $k.R3('add',0,0,5); $k.I('addi',1,1,1024); $k.I('addi',6,6,1024); $k.Op('endloop1')
        # V's sum: each value stood 128 too high.
        $k.I('asl-i',4,4,12); $k.R2('vsplat',0,4); $k.R3('vadd-w',20,20,21); $k.R3('vadd-w',22,22,23); $k.R3('vsub-w',22,22,0); $k.Store('vstore',20,3,0); $k.Store('vstore',22,3,128)
        $k.Op('return'); return $k.Steps.ToArray()
    }
    # Column tables for live weights.
    # r0 = sums of W and V (LiveWeights), r1 = tables, 6 x 256 bytes, r2 = L of each lane, int32, -2 to 7
    static [hashtable[]] LiveTables([string]$Name){
        $k=[StepList]::new($Name); $k.Load('vload',0,0,0); $k.Load('vload',1,0,128); $k.Load('vload',12,2,0); $k.Imm(4,7); $k.Imm(5,1)
        # offsets: A  -128 sum W + sum W / 2 + 32,768 2^L + 2^L / 2      B  -128 sum W + 2^L 128      C  -128 sum V + sum V / 2 + 2^L 128      scales: exponent 24 - shift, at bit 10
        $k.R3('vxor',11,11,11); $k.R3('vasl-w',2,0,4); $k.R3('vsub-w',2,11,2); $k.R3('vor',8,2,2); $k.R3('vasr-w',9,0,5); $k.R3('vadd-w',2,2,9); $k.R3('vasl-w',3,1,4); $k.R3('vsub-w',3,11,3); $k.R3('vasr-w',4,1,5); $k.R3('vadd-w',3,3,4)
        $k.Imm(6,65537); $k.R2('vsplat',5,6); $k.R3('vasl-wv',5,5,12); $k.R3('vasr-w',5,5,5); $k.R3('vadd-w',2,2,5)
        $k.Imm(6,128); $k.R2('vsplat',6,6); $k.R3('vasl-wv',6,6,12); $k.R3('vadd-w',3,3,6); $k.R3('vadd-w',6,6,8)
        $k.Imm(7,10); $k.R3('vasl-w',12,12,7); [int]$n=0
        foreach($e in [int[]]@(16,24,8,16,8,16)){ $k.Imm(6,$e*1024); $k.R2('vsplat',7,6); $k.R3('vsub-w',7,7,12); $k.Store('vstore',7,1,0); $k.Store('vstore',@(2,2,6,6,3,3)[$n],1,128); $k.I('addi',1,1,256); $n++ }
        $k.Op('return'); return $k.Steps.ToArray()
    }
    # What each lane's sum is multiplied by, times 2^14 (Q31, SoftmaxDown), as the L of the matrix step and a Q15 ratio for JoinPlanes: ratio / 2^(L + 2).
    # r0 = 32 shares, r1 = JoinPlanes' record: the ratios (int16 twice) go to 128, 32 x L to 256
    static [hashtable[]] ShareNumbers([string]$Name){
        $k=[StepList]::new($Name); $k.Imm(12,32); $k.Imm(9,157); $k.Imm(10,9); $k.Imm(11,0); $k.Imm(13,65537); $k.Float(8,1.0); $k.Imm(7,32767); $k.Loop(0,12,'one')
        $k.Load('load',4,0,0); $k.R2('conv-w2sf',4,4); $k.I('lsr-i',5,4,23); $k.R3('sub',5,9,5)                                                 # 2^-(L + 2) m, m in 1/2 .. 1
        $k.R3('gt',0,10,5); $k.Steps.Add(@{Op='jump-p';u=0;Label="${Name}_low"}); $k.Imm(5,9); $k.Label('low'); $k.R3('gt',0,5,11); $k.Steps.Add(@{Op='jump-p';u=0;Label="${Name}_high"}); $k.Imm(5,0); $k.Label('high')
        $k.I('addi',6,5,111); $k.I('asl-i',6,6,23); $k.R3('sfmpy',4,4,6); $k.R2('conv-sf2w-chop',4,4)                                              # times 2^(L - 16)
        $k.R3('gt',0,7,4); $k.Steps.Add(@{Op='jump-p';u=0;Label="${Name}_fits"}); $k.I('addi',4,7,0); $k.Label('fits'); $k.R3('mpyi',4,4,13)
        $k.I('addi',5,5,-2); $k.Store('store',5,1,256); $k.Store('store',4,1,128); $k.I('addi',0,0,4); $k.I('addi',1,1,4); $k.Op('endloop0'); $k.Op('return'); return $k.Steps.ToArray()
    }
}
