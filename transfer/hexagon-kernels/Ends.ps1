#requires -Version 7.4
# Vector kernels for the two ends of a language model with ternary tables: a token's row out of the embedding, and the likeliest tokens out of what the output table gave.
# StepList is PSC's, in its HexagonExecution faculty. Typed, so that PSC compiles it too.
#
# A bit for every number of a row, for signs, for tokens already written and for what is marked: one vector for each 1,024 numbers, and number 32 n + lane is bit 31 - n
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
    # Depth first: a set of 1,024 sums as soon as it is there, against the K likeliest so far, so that no more than one set has to be kept. Sums N are int32 within 2^30.
    # Mark takes the penalty from what was written before and marks what reaches the K-th so far; Pick puts the few that do into the list. Lists of several threads go into one by Join.
    # A list is K whole numbers of 64 bits, largest first: N + 2^31 above, and below 2^32 - 1 less the token's place, so that of equal sums the smaller place comes first. It starts as zeros.
    static [long] Key([int]$n,[int]$place){ return (([long]$n+2147483648L) -shl 32) -bor (4294967295L-$place) }
    static [int] KeySum([long]$key){ return [int]((($key -shr 32) -band 4294967295L)-2147483648L) }
    static [int] KeyPlace([long]$key){ return [int](4294967295L-($key -band 4294967295L)) }
    # r0 = N, changed in place   r1 = bits of the tokens written before, a vector a set   r2 = record: 0 sets, 4 bytes from one 32 sums to the next, 8 the penalty in N's unit, 12 the K-th so far,
    # -2^30 at first   r3 = marks, a vector a set
    static [hashtable[]] Mark([string]$Name){
        [StepList]$k=[StepList]::new($Name);$k.Load('load',5,2,0);$k.Load('load',9,2,4);$k.Load('load',4,2,8);$k.R2('vsplat',31,4);$k.Load('load',4,2,12);$k.I('addi',4,4,-1);$k.R2('vsplat',28,4);$k.Imm(6,31);$k.Imm(7,2);$k.Imm(8,16)
        $k.Loop(1,5,'set');$k.Load('vload',30,1,0);$k.I('addi',1,1,128);$k.R3('vxor',29,29,29);$k.Loop(0,8,'two')
        for([int]$q=0;$q -lt 2;$q++){ $k.R3('vasr-w',(2+$q),30,6);$k.R3('vadd-w',30,30,30);$k.Load('vload',$q,0,0);$k.R3('vand',(2+$q),(2+$q),31);$k.R3('vsub-w',$q,$q,(2+$q));$k.Store('vstore',$q,0,0);$k.R3('add',0,0,9);$k.R3('vsub-w',(4+$q),28,$q);$k.R3('vasr-w',(4+$q),(4+$q),6) }
        $k.R3('vadd-w',4,4,4);$k.R3('vasl-w',29,29,7);$k.R3('vadd-w',4,4,5);$k.R3('vsub-w',29,29,4);$k.Op('endloop0');$k.Store('vstore',29,3,0);$k.I('addi',3,3,128);$k.Op('endloop1');$k.Op('return')
        return $k.Steps.ToArray()
    }
    # r0 = N   r1 = marks   r2 = record: 0 sets, 4 bytes from one 32 sums to the next, 12 gets the K-th so far, 16 K, 20 the first sum's place   r3 = list
    static [hashtable[]] Pick([string]$Name){
        [StepList]$k=[StepList]::new($Name);$k.Enter();$k.Load('load',19,2,0);$k.I('asl-i',19,19,4);$k.Load('load',16,2,4);$k.Load('load',17,2,16);$k.I('asl-i',17,17,3);$k.R3('add',17,17,3);$k.I('addi',17,17,-8);$k.Load('load',21,2,20)
        $k.Imm(26,0);$k.Imm(18,0);$k.Imm(22,31);$k.Imm(23,0x80000000L);$k.Imm(24,-1);$k.Imm(25,158)
        $k.Loop(0,19,'scan');$k.Load('load-d',4,1,0);$k.I('addi',1,1,8);$k.R3('or',6,4,5);$k.R3('gtu',0,6,26);$k.Steps.Add(@{Op='jump-p';u=0;Label="$($Name)_found"});$k.Label('next');$k.I('addi',18,18,2);$k.Op('endloop0')
        $k.Load('load',4,17,4);$k.R3('xor',4,4,23);$k.Imm(5,-1073741824);$k.R3('max',4,4,5);$k.Store('store',4,2,12);$k.Leave()
        $k.Label('found')
        for([int]$h=0;$h -lt 2;$h++){ [int]$w=4+$h
            $k.Label("bit$h");$k.R3('eq',0,$w,26);$k.Steps.Add(@{Op='jump-p';u=0;Label="$($Name)_done$h"})
            # the lowest bit i that is left is vector 31 - i of the set: r8 = 32 set + 31 - i counts the 32s
            $k.R3('sub',7,26,$w);$k.R3('and',7,$w,7);$k.R3('xor',$w,$w,7);$k.R2('conv-w2sf',7,7);$k.I('asl-i',7,7,1);$k.I('lsr-i',7,7,24);$k.R3('sub',7,25,7)
            $k.I('addi',8,18,$h);$k.R3('and',9,8,22);$k.R3('sub',8,8,9);$k.R3('add',8,8,7);$k.R3('mpyi',10,8,16);$k.R3('add',10,10,0);$k.I('asl-i',7,9,2);$k.R3('add',10,10,7);$k.Load('load',11,10,0);$k.R3('xor',11,11,23)
            $k.I('asl-i',8,8,5);$k.R3('add',8,8,9);$k.R3('add',8,8,21);$k.R3('xor',10,8,24);[EndKernels]::Insert($k,"$h","bit$h");$k.Label("done$h")
        }
        $k.R3('eq',0,26,26);$k.Steps.Add(@{Op='jump-p';u=0;Label="$($Name)_next"});$k.Op('return')
        return $k.Steps.ToArray()
    }
    # r11:r10 into the list from r3 to r17, where it stands last but for smaller ones; then to label $then. r12, r13 and r20 are lost; r26 is 0.
    static [void] Insert([StepList]$k,[string]$tag,[string]$then){
        [string]$at=$k.Name+'_';$k.I('addi',20,17,0);$k.Load('load-d',12,17,0);$k.Steps.Add(@{Op='gtu-d';d=0;s=12;t=10});$k.Steps.Add(@{Op='jump-p';u=0;Label="$at$then"})
        $k.Label("up$tag");$k.R3('eq',0,20,3);$k.Steps.Add(@{Op='jump-p';u=0;Label="$($at)here$tag"});$k.Load('load-d',12,20,-8);$k.Steps.Add(@{Op='gtu-d';d=0;s=12;t=10});$k.Steps.Add(@{Op='jump-p';u=0;Label="$($at)here$tag"})
        $k.Store('store-d',12,20,0);$k.I('addi',20,20,-8);$k.R3('eq',0,26,26);$k.Steps.Add(@{Op='jump-p';u=0;Label="$($at)up$tag"});$k.Label("here$tag");$k.Store('store-d',10,20,0);$k.R3('eq',0,26,26);$k.Steps.Add(@{Op='jump-p';u=0;Label="$at$then"})
    }
    # r0 = a list, r1 = K, r3 = the list that takes it in
    static [hashtable[]] Join([string]$Name){
        [StepList]$k=[StepList]::new($Name);$k.Enter();$k.Imm(26,0);$k.I('asl-i',17,1,3);$k.R3('add',17,17,3);$k.I('addi',17,17,-8);$k.I('addi',19,1,0);$k.Label('one');$k.Load('load-d',10,0,0);$k.I('addi',0,0,8);[EndKernels]::Insert($k,'j','on');$k.Label('on');$k.Until(19,'one');$k.Leave()
        return $k.Steps.ToArray()
    }
}
