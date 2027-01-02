# The two vector kernels of a gated recurrence run over a block of rows at once: the serial solve for the rows' deltas, which no matrix product can do, and a state table
# brought to int16 columns for PairKernels::Columns32. Whole numbers; every rounding is written down here. Needs PSC's HexagonExecution faculty (StepList, Weave) and Rows.ps1.
class RecurKernels {
    # Forward substitution in 128 columns, row after row:
    #   delta[t] = gate[t] x ( v[t] - look[t] - sum over b < t of c[t][b] x delta[b] )
    # Every product is a number of 32 bits times one of Q15, rounded by itself: (a x c + 2^14) >> 15. The differences wrap modulo 2^32.
    # r0 = v, 128 int32 a row   r1 = look, the same   r2 = delta, the same, made here   r3 = for row t: gate[t], c[t][0] to c[t][t - 1], packed row after row   r4 = rows
    # A coefficient is a word with its Q15 number in the upper half. r0 to r2 stand at 128 bytes; v and look may be one buffer with delta's only if neither is needed after.
    static [hashtable[]] Solve([string]$Name){
        [StepList]$k=[StepList]::new($Name);$k.Enter();$k.Imm(6,0);$k.I('addi',10,0,0);$k.I('addi',11,1,0);$k.I('addi',12,2,0);$k.Imm(9,0);$k.Loop(1,4,'row')
        for([int]$q=0;$q -lt 4;$q++){$k.Load('vload',(4+$q),10,128*$q);$k.Load('vload',(8+$q),11,128*$q);$k.R3('vsub-w',$q,(4+$q),(8+$q))}
        $k.Load('load',7,3,0);$k.I('addi',3,3,4);$k.R2('vsplat',30,7);$k.I('addi',13,2,0)
        # the rows before: four a turn, which hides what a load and a splat take, and before them the odd ones one at a time. r13 stands 1,024 bytes ahead of its row
        $k.Imm(15,3);$k.R3('and',14,6,15);$k.I('lsr-i',15,6,2);$k.I('addi',13,13,1024);$k.Steps.Add(@{Op='eq';d=0;s=14;t=9});$k.Steps.Add(@{Op='jump-p';u=0;Label="$($Name)_fours"})
        $k.Loop(0,14,'one');[RecurKernels]::Terms($k,1);$k.Op('endloop0')
        $k.Label('fours');$k.Steps.Add(@{Op='eq';d=0;s=15;t=9});$k.Steps.Add(@{Op='jump-p';u=0;Label="$($Name)_gate"})
        $k.Loop(0,15,'term');[RecurKernels]::Terms($k,4);$k.Op('endloop0')
        $k.Label('gate')
        for([int]$q=0;$q -lt 4;$q++){$k.R3('vmpyo-w-h-rnd',(4+$q),$q,30);$k.Store('vstore',(4+$q),12,128*$q)}
        $k.I('addi',6,6,1);foreach($r in 10,11,12){$k.I('addi',$r,$r,512)};$k.Op('endloop1');$k.Leave()
        return $k.Steps.ToArray()
    }
    # $count rows before, from r13 and r3, into v0 to v3: the steps of one turn
    static [void] Terms([StepList]$k,[int]$count){
        [int[]]$by=[int[]]@(7,8,4,5)
        for([int]$n=0;$n -lt $count;$n++){$k.Load('load',$by[$n],3,4*$n)}
        $k.I('addi',3,3,4*$count)
        [Weave]$w=[Weave]::new()
        for([int]$n=0;$n -lt $count;$n++){
            [int]$c=$w.New();$w.Add(@{Op='vsplat';d=$c;s=$by[$n]},$c,[int[]]::new(0))
            # a splat takes a multiply's place in a packet
            [WeaveStep]$one=$w.Steps.get_Item($w.Steps.Count-1);$one.Pipes=2;$one.Kind=[WeaveKind]::Multiply
            for([int]$q=0;$q -lt 4;$q++){[int]$m=$w.R3('vmpyo-w-h-rnd',$w.Load(13,512*$n+128*$q-1024),$c);$w.Add(@{Op='vsub-w';d=$q;s=$q;t=$m},-1,[int[]]@($m))}
        }
        [int[]]$free=[int[]]::new(26);for([int]$i=0;$i -lt 26;$i++){$free[$i]=4+$i};$w.Into($k,$free)
        $k.I('addi',13,13,512*$count)
    }
    # A table of 128 columns of 128 int32, stored column after column, to int16 with one scale for the table.
    #   largest = the largest magnitude; up = the places it goes up until bit 30 is set; steps = floor((32,767 x 2^16) / ceil((largest x 2^up) / 2^14)), 16,383 to 32,767
    #   q = ((((s x 2^up) x steps + 2^14) >> 15) + 2^14) >> 15, so q times 2^(30 - up) / steps is s again
    # A column's 128 numbers go out as PairKernels' rows have them: number n of a vector of 64 int16 is input n / 2 of block 2 v + n % 2. Columns stand 512 bytes apart, as
    # PairKernels::Columns32 reads them; their upper 256 bytes aren't written. A table of zeros gives zeros, with steps = 0.
    # r0 = the table, 512 bytes a column   r1 = the columns out   r2 = 128 bytes out: largest, steps, up
    # No number may be -2^31.
    static [hashtable[]] Columns([string]$Name){
        [StepList]$k=[StepList]::new($Name);$k.Enter();$k.I('addi',10,0,0);$k.R3('vxor',0,0,0);$k.Imm(6,128);$k.Loop(0,6,'peak')
        for([int]$q=0;$q -lt 4;$q++){$k.Load('vload',(1+$q),10,128*$q);$k.R3('vabs-w',(1+$q),(1+$q),0)}
        $k.R3('vmax-w',1,1,2);$k.R3('vmax-w',3,3,4);$k.R3('vmax-w',1,1,3);$k.R3('vmax-w',0,0,1);$k.I('addi',10,10,512);$k.Op('endloop0')
        [RowKernels]::Fold($k,'vmax-w',0,1,4);$k.Store('vstore',0,2,0);$k.Load('load',7,2,0)
        # up in r8, the raised largest in r9; then a quotient of 15 bits by trial, in r12
        $k.Imm(8,0);$k.I('addi',9,7,0);$k.Imm(12,0);$k.Imm(14,0);$k.Steps.Add(@{Op='eq';d=0;s=7;t=14});$k.Steps.Add(@{Op='jump-p';u=0;Label="$($Name)_write"})
        $k.Imm(15,0x3FFFFFFF);$k.Label('raise');$k.R3('gt',0,9,15);$k.Steps.Add(@{Op='jump-p';u=0;Label="$($Name)_raised"});$k.I('asl-i',9,9,1);$k.I('addi',8,8,1);$k.Steps.Add(@{Op='eq';d=0;s=14;t=14});$k.Steps.Add(@{Op='jump-p';u=0;Label="$($Name)_raise"});$k.Label('raised')
        # d = ceil(raised / 2^14), 65,536 to 131,072; what is left of 32,767 x 2^16 in r10; d x 2^14 in r11, halved each turn
        $k.Imm(13,16383);$k.R3('add',9,9,13);$k.I('lsr-i',9,9,14);$k.Imm(10,0x7FFF0000L);$k.I('asl-i',11,9,14);$k.Imm(13,16384);$k.Imm(15,15);$k.Loop(0,15,'divide')
        $k.R3('gtu',0,11,10);$k.Steps.Add(@{Op='jump-p';u=0;Label="$($Name)_over"});$k.R3('sub',10,10,11);$k.R3('add',12,12,13);$k.Label('over');$k.I('lsr-i',11,11,1);$k.I('lsr-i',13,13,1);$k.Op('endloop0')
        $k.Label('write');$k.Store('store',7,2,0);$k.Store('store',12,2,4);$k.Store('store',8,2,8)
        $k.I('asl-i',12,12,16);$k.R2('vsplat',30,12);$k.Imm(13,16384);$k.R2('vsplat',29,13);$k.Imm(9,15);$k.I('addi',10,0,0);$k.I('addi',11,1,0);$k.Loop(0,6,'column')
        [Weave]$w=[Weave]::new()
        for([int]$half=0;$half -lt 2;$half++){
            [int[]]$y=[int[]]::new(2)
            for([int]$q=0;$q -lt 2;$q++){$y[$q]=$w.By('vasr-w',$w.R3('vadd-w',$w.R3('vmpyo-w-h-rnd',$w.By('vasl-w',$w.Load(10,256*$half+128*$q),8),30),29),9)}
            $w.Store($w.R3('vshuffe-h',$y[1],$y[0]),11,128*$half)
        }
        [int[]]$free=[int[]]::new(28);for([int]$i=0;$i -lt 28;$i++){$free[$i]=$i};$w.Into($k,$free)
        $k.I('addi',10,10,512);$k.I('addi',11,11,512);$k.Op('endloop0');$k.Leave()
        return $k.Steps.ToArray()
    }
}
