#requires -Version 7.4
# Vector kernels for the two ends of a language model with ternary tables: a token's row out of the embedding, and the likeliest tokens out of what the output table gave.
# StepList is PSC's, in its HexagonExecution faculty. Typed, so that PSC compiles it too.
#
# A bit for every number of a row, for signs, for tokens already written and for what reaches a threshold: one vector for each 1,024 numbers, and number 32 n + lane is bit 31 - n
# of that lane. So a shift by n turns it into a mask for vector n.
class EndKernels {
    # ---- A token's row ----
    # Packed: 1,024 bytes of digits, then 128 bytes: 40 steps, int16, at most 8,191; at 80 the shift s and at 84 2^(s - 1), int32. 5,120 weights of -1, 0 and 1 take 1.8 bits each.
    # Byte 4 b + a of vector v holds weights 128 (5 v + g) + 32 a + b for g = 0 to 4, as 5 digits of base 3 in a fraction of 256, so that each multiplication by 3 brings out the next.
    static [int] $RowBytes=1152
    static [byte] Digits([int]$a,[int]$b,[int]$c,[int]$d,[int]$e){ return [byte][Math]::Floor((256*(81*($a+1)+27*($b+1)+9*($c+1)+3*($d+1)+$e+1)+242)/243) }
    # y[i] = 256 step[i / 128] weight[i]        r0 = packed row   r1 = y, 5,120 int32, as RowTurn takes them
    static [hashtable[]] TokenRow([string]$Name){
        [StepList]$k=[StepList]::new($Name);$k.Imm(4,0x00FF00FFL);$k.R2('vsplat',31,4);$k.Imm(4,0xFF00FF00L);$k.R2('vsplat',30,4);$k.Imm(4,0x01000100L);$k.R2('vsplat',29,4);$k.Imm(5,0x03030303L);$k.I('addi',6,0,1024);$k.Imm(7,8);$k.I('addi',1,1,1024)
        $k.Loop(0,7,'five');$k.Load('vload',0,0,0);$k.I('addi',0,0,128);$k.R3('vmpy-hh-ub-ub',2,0,5)
        for([int]$g=0;$g -lt 5;$g++){
            $k.Load('load-ub',8,6,2*$g);$k.Load('load-ub',9,6,2*$g+1);$k.I('asl-i',9,9,8);$k.R3('or',8,8,9);$k.R2('vsplat-h',28,8)
            for([int]$h=0;$h -lt 2;$h++){
                $k.R3('vand',(4+$h),(2+$h),30);$k.R3('vsub-h',(4+$h),(4+$h),29);$k.R3('vmpy-ww-h-h',(6+2*$h),(4+$h),28)
                if($g -lt 4){ $k.R3('vand',(2+$h),(2+$h),31);$k.R3('vadd-h',(4+$h),(2+$h),(2+$h));$k.R3('vadd-h',(2+$h),(2+$h),(4+$h)) }
            }
            # even bytes: a = 0 and 2; odd: 1 and 3
            [int[]]$from=[int[]]@(6,8,7,9);for([int]$a=0;$a -lt 4;$a++){ [int]$to=512*$g+128*$a-1024;if($to -ge 1024){ $to-=1024+512 };$k.Store('vstore',$from[$a],1,$to) };if($g -eq 3){ $k.I('addi',1,1,1536) }
        }
        $k.I('addi',6,6,10);$k.I('addi',1,1,1024);$k.Op('endloop0');$k.Op('return')
        return $k.Steps.ToArray()
    }
    # x[i] = (+ or - y[i] + 2^(s - 1)) >> s: the row in the model's own channels, rounded once.
    # r0 = y, 5,120 int32, after RowTurn   r1 = signs, a vector for each 1,024   r2 = packed row   r3 = x, int32
    static [hashtable[]] TokenEnd([string]$Name){
        [StepList]$k=[StepList]::new($Name);$k.I('addi',2,2,1024);$k.Load('load',4,2,80);$k.Load('load',5,2,84);$k.R2('vsplat',31,5);$k.Imm(6,31);$k.Imm(7,5);$k.Imm(8,16);$k.Loop(1,7,'block');$k.Load('vload',30,1,0);$k.I('addi',1,1,128)
        $k.Loop(0,8,'two');for([int]$q=0;$q -lt 2;$q++){ $k.R3('vasr-w',(2+$q),30,6);$k.R3('vadd-w',30,30,30);$k.Load('vload',$q,0,128*$q);$k.R3('vxor',$q,$q,(2+$q));$k.R3('vsub-w',(4+$q),31,(2+$q));$k.R3('vadd-w',$q,$q,(4+$q));$k.R3('vasr-w',$q,$q,4);$k.Store('vstore',$q,3,128*$q) }
        $k.I('addi',0,0,256);$k.I('addi',3,3,256);$k.Op('endloop0');$k.Op('endloop1');$k.Op('return')
        return $k.Steps.ToArray()
    }
    # ---- The likeliest tokens ----
    # One token's sums N, int32 below 2^30, in sets of 1,024. First Tops: what was written before loses the penalty, and each lane's largest over some sets is kept. Of those, Pick finds the K-th
    # largest, and since they are different numbers of N, none of N's own K largest is below it. Then Hits marks what reaches it, a handful, and Pick puts those in order.
    # r0 = N, in place   r1 = bits of the tokens written before   r2 = record: 0 the penalty in N's unit, 4 sets for one vector of largest, 8 such vectors   r3 = largest, a vector each
    static [hashtable[]] Tops([string]$Name){
        [StepList]$k=[StepList]::new($Name);$k.Load('load',4,2,0);$k.Imm(5,0);$k.R3('sub',4,5,4);$k.R2('vsplat',31,4);$k.Load('load',5,2,4);$k.Load('load',9,2,8);$k.Imm(6,31);$k.Imm(7,0x80000000L);$k.Imm(8,16)
        $k.Label('some');$k.R2('vsplat',28,7);$k.R2('vsplat',29,7);$k.Loop(1,5,'set');$k.Load('vload',30,1,0);$k.I('addi',1,1,128);$k.Loop(0,8,'two')
        for([int]$q=0;$q -lt 2;$q++){ $k.R3('vasr-w',(2+$q),30,6);$k.R3('vadd-w',30,30,30);$k.Load('vload',$q,0,128*$q);$k.R3('vand',(2+$q),(2+$q),31);$k.R3('vadd-w',$q,$q,(2+$q));$k.R3('vmax-w',(28+$q),(28+$q),$q);$k.Store('vstore',$q,0,128*$q) }
        $k.I('addi',0,0,256);$k.Op('endloop0');$k.Op('endloop1');$k.R3('vmax-w',28,28,29);$k.Store('vstore',28,3,0);$k.I('addi',3,3,128);$k.Until(9,'some');$k.Op('return')
        return $k.Steps.ToArray()
    }
    # r0 = N   r1 = bits of what is at least the threshold, a vector for each 1,024   r2 = record: 0 sets, 4 threshold
    static [hashtable[]] Hits([string]$Name){
        [StepList]$k=[StepList]::new($Name);$k.Load('load',5,2,0);$k.Load('load',4,2,4);$k.I('addi',4,4,-1);$k.R2('vsplat',31,4);$k.Imm(6,31);$k.Imm(7,2);$k.Imm(8,16);$k.Loop(1,5,'set');$k.R3('vxor',30,30,30);$k.Loop(0,8,'two')
        for([int]$q=0;$q -lt 2;$q++){ $k.Load('vload',$q,0,128*$q);$k.R3('vsub-w',$q,31,$q);$k.R3('vasr-w',$q,$q,6) };$k.R3('vadd-w',0,0,0);$k.R3('vadd-w',0,0,1);$k.R3('vasl-w',30,30,7);$k.R3('vsub-w',30,30,0)
        $k.I('addi',0,0,256);$k.Op('endloop0');$k.Store('vstore',30,1,0);$k.I('addi',1,1,128);$k.Op('endloop1');$k.Op('return')
        return $k.Steps.ToArray()
    }
    # The K largest of the marked numbers, largest first and equal ones by their place, as pairs of N and place; what is missing is -2^31 and -1. A pair is kept as one whole number of
    # 64 bits that is larger for a larger N, or for a smaller place.
    # r0 = N   r1 = bits   r2 = record: 0 sets of 1,024, 4 K   r3 = pairs, int32
    static [hashtable[]] Pick([string]$Name){
        [StepList]$k=[StepList]::new($Name);$k.Enter();$k.Load('load',19,2,0);$k.I('asl-i',19,19,4);$k.Load('load',16,2,4);$k.Imm(26,0);$k.Imm(27,0);$k.I('addi',17,3,0);$k.Loop(0,16,'clear');$k.Store('store-d',26,17,0);$k.I('addi',17,17,8);$k.Op('endloop0');$k.I('addi',17,17,-8)
        $k.Imm(18,0);$k.Imm(22,31);$k.Imm(23,0x80000000L);$k.Imm(24,-1);$k.Imm(25,158)
        $k.Loop(0,19,'scan');$k.Load('load-d',4,1,0);$k.I('addi',1,1,8);$k.R3('or',6,4,5);$k.R3('gtu',0,6,26);$k.Steps.Add(@{Op='jump-p';u=0;Label="$($Name)_found"});$k.Label('next');$k.I('addi',18,18,2);$k.Op('endloop0')
        # N and place again
        $k.Loop(0,16,'write');$k.Load('load-d',10,3,0);$k.R3('xor',11,11,23);$k.R3('xor',10,10,24);$k.Store('store',11,3,0);$k.Store('store',10,3,4);$k.I('addi',3,3,8);$k.Op('endloop0');$k.Leave()
        $k.Label('found')
        for([int]$h=0;$h -lt 2;$h++){ [int]$w=4+$h
            $k.Label("bit$h");$k.R3('eq',0,$w,26);$k.Steps.Add(@{Op='jump-p';u=0;Label="$($Name)_done$h"})
            # the lowest bit i that is left: vector 31 - i. Place = 1,024 set + 32 (31 - i) + lane
            $k.R3('sub',7,26,$w);$k.R3('and',7,$w,7);$k.R3('xor',$w,$w,7);$k.R2('conv-w2sf',7,7);$k.I('asl-i',7,7,1);$k.I('lsr-i',7,7,24);$k.R3('sub',7,25,7);$k.I('asl-i',7,7,5)
            $k.I('addi',8,18,$h);$k.R3('and',9,8,22);$k.R3('sub',8,8,9);$k.I('asl-i',8,8,5);$k.R3('add',8,8,9);$k.R3('add',8,8,7);$k.I('asl-i',9,8,2);$k.R3('add',9,9,0);$k.Load('load',11,9,0);$k.R3('xor',11,11,23);$k.R3('xor',10,8,24)
            $k.I('addi',20,17,0);$k.Load('load-d',12,17,0);$k.Steps.Add(@{Op='gtu-d';d=0;s=12;t=10});$k.Steps.Add(@{Op='jump-p';u=0;Label="$($Name)_bit$h"})
            $k.Label("up$h");$k.R3('eq',0,20,3);$k.Steps.Add(@{Op='jump-p';u=0;Label="$($Name)_here$h"});$k.Load('load-d',12,20,-8);$k.Steps.Add(@{Op='gtu-d';d=0;s=12;t=10});$k.Steps.Add(@{Op='jump-p';u=0;Label="$($Name)_here$h"})
            $k.Store('store-d',12,20,0);$k.I('addi',20,20,-8);$k.R3('eq',0,26,27);$k.Steps.Add(@{Op='jump-p';u=0;Label="$($Name)_up$h"})
            $k.Label("here$h");$k.Store('store-d',10,20,0);$k.R3('eq',0,26,27);$k.Steps.Add(@{Op='jump-p';u=0;Label="$($Name)_bit$h"});$k.Label("done$h")
        }
        $k.R3('eq',0,26,27);$k.Steps.Add(@{Op='jump-p';u=0;Label="$($Name)_next"});$k.Op('return')
        return $k.Steps.ToArray()
    }
}
