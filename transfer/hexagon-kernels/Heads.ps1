# Attention for a block of rows on heads of 256 numbers, and a row's way into a ternary matrix: norm, gains, transform, codes. README.md, "Blocks of rows with attention".
# Whole numbers throughout; a float only says what 1 is worth in a head or a row. Needs PSC's HexagonExecution faculty (StepList) and Rows.ps1.
#   fold's N      -> Align -> Queries (queries and keys) -> KeepKey            -> Look, a chunk of 128 positions at a time -> GateRead
#                          -> KeepValue (values)
#   a row         -> RowTimes -> RowTurn -> RowCodes -> TileCodes -> the matrix unit
# Halves of 64 numbers stand in the order 0, 32, 1, 33, ..., as everywhere in Rows.ps1.
class HeadKernels {
    # Every output of the fold has its own power of two. Takes a row to one: x = N >> s, in place. Exact but for the places that fall off at the end.
    # r0 = N, rows of r2 vectors one behind the other   r1 = s, int32, 0 to 31, one row   r2 = vectors a row   r3 = rows
    static [hashtable[]] Align([string]$Name){
        [StepList]$k=[StepList]::new($Name);$k.Loop(1,3,'row');$k.I('addi',4,1,0);$k.Loop(0,2,'vector')
        $k.Load('vload',0,0,0);$k.Load('vload',1,4,0);$k.R3('vasr-wv',0,0,1);$k.Store('vstore',0,0,0);$k.I('addi',0,0,128);$k.I('addi',4,4,128);$k.Op('endloop0');$k.Op('endloop1');$k.Op('return')
        return $k.Steps.ToArray()
    }
    # Queries and keys: each head over its root mean square, times gains, its first 64 numbers turned by the position, number i with number i + 32. To int16 in one unit for all.
    # r0 = heads of 256 int32, each in any unit   r1 = int16, 256 a head   r2 = record: 0 heads, 4 bytes from head to head in r0, 8 in r1, 12 the largest gain times the value of 1 in r1's numbers, float;
    # 128 to 383 scratch   r3 = gains over the largest, Q15, 4 vectors   r4 = the position's angles: cosines in both halves, then sines, minus in the first half and plus in the second, Q15
    # The mean of squares goes without the 1e-6 that models add to it.
    static [hashtable[]] Queries([string]$Name){
        [StepList]$k=[StepList]::new($Name);$k.Enter();$k.Load('load',13,2,0);$k.Load('load',14,2,4);$k.Load('load',15,2,8)
        for([int]$q=0;$q -lt 4;$q++){$k.Load('vload',(12+$q),3,128*$q)};$k.Load('vload',26,4,0);$k.Load('vload',27,4,128)
        $k.Loop(1,13,'head')
        for([int]$q=0;$q -lt 8;$q++){$k.Load('vload',$q,0,128*$q);$k.R2('vabs-w',(16+$q),$q)}
        for([int]$n=4;$n -gt 0;$n=$n -shr 1){for([int]$q=0;$q -lt $n;$q++){$k.R3('vmax-w',(16+$q),(16+$q),(16+$n+$q))}}
        [RowKernels]::Fold($k,'vmax-w',16,17,4);$k.Store('vstore',16,2,128);$k.Load('load',4,2,128);[RowKernels]::Places($k,6,4,5);$k.I('addi',6,6,-1)
        for([int]$q=0;$q -lt 8;$q++){$k.R3('vasl-w',$q,$q,6)};for([int]$q=0;$q -lt 4;$q++){$k.R3('vshuffo-h',$q,(2*$q+1),(2*$q))}
        $k.R3('vxor',20,20,20);$k.R3('vxor',21,21,21);for([int]$q=0;$q -lt 4;$q++){$k.R3('vmpy-acc-ww-h-h',20,$q,$q)}
        $k.Imm(7,6);$k.R3('vasr-w',20,20,7);$k.R3('vasr-w',21,21,7);$k.R3('vadd-w',20,20,21);[RowKernels]::Fold($k,'vadd-w',20,21,4);$k.Store('vstore',20,2,256)
        for([int]$q=0;$q -lt 4;$q++){$k.R3('vmpy-h-rnd-sat',$q,$q,(12+$q))}
        $k.R3('vshuffo-h',8,0,0);$k.R3('vshuffe-h',8,0,8);$k.R3('vmpy-h-rnd-sat',0,0,26);$k.R3('vmpy-h-rnd-sat',8,8,27);$k.R3('vadd-h-sat',0,0,8)
        # the lanes' sum is a 64th of all squares, so 2 / sqrt of it is one over the root mean square; a 16th of the factor is below 1
        $k.Load('load',20,2,256);$k.Imm(4,1);$k.R3('max',20,20,4);$k.R2('conv-w2sf',20,20);[RowKernels]::Root($k,21,20,19);$k.Load('load',18,2,12);$k.R3('sfmpy',18,18,21);$k.Float(19,0.125);$k.R3('sfmpy',18,18,19)
        [RowKernels]::Split($k,18,9,19);$k.I('lsr-i',18,18,16);$k.R2('vsplat-h',30,18);$k.I('addi',9,9,11);$k.Imm(4,1);$k.Imm(5,28);$k.R3('min',9,9,5);$k.Imm(5,1);$k.I('addi',6,9,-1)
        $k.R2('vsplat',31,5);$k.R3('vasl-w',31,31,6)
        for([int]$q=0;$q -lt 4;$q++){$k.R3('vmpy-ww-h-h',4,$q,30);$k.R3('vadd-w',4,4,31);$k.R3('vadd-w',5,5,31);$k.R3('vasr-w',4,4,9);$k.R3('vasr-w',5,5,9);$k.R3('vsat-h-w',6,5,4);$k.Store('vstore',6,1,128*$q)}
        $k.R3('add',0,0,14);$k.R3('add',1,1,15);$k.Op('endloop1');$k.Leave()
        return $k.Steps.ToArray()
    }
    # One position's keys into the cache: 32 positions a panel of 16,384 bytes, 128 vectors, lane p of vector w is word w of position p, two numbers.
    # r0 = Queries' numbers, 512 bytes a head   r1 = the first head's keys   r2 = record: 0 heads, 4 bytes from one head's keys to the next, 8 the position
    static [hashtable[]] KeepKey([string]$Name){
        [StepList]$k=[StepList]::new($Name);$k.Load('load',4,2,0);$k.Load('load',5,2,4);$k.Load('load',6,2,8);$k.I('lsr-i',7,6,5);$k.I('asl-i',7,7,14);$k.R3('add',1,1,7);$k.Imm(7,31);$k.R3('and',6,6,7);$k.I('asl-i',6,6,2);$k.R3('add',1,1,6);$k.Imm(8,128)
        $k.Loop(1,4,'head');$k.I('addi',9,1,0);$k.Loop(0,8,'word');$k.Load('load',10,0,0);$k.Store('store',10,9,0);$k.I('addi',0,0,4);$k.I('addi',9,9,128);$k.Op('endloop0');$k.R3('add',1,1,5);$k.Op('endloop1');$k.Op('return')
        return $k.Steps.ToArray()
    }
    # 32 positions' keys into one panel at once, without a scalar: 32 rows of 128 words become 128 vectors of 32, lane p of vector w word w of row p. Each step swaps one bit of the row with one of the lane.
    # r0 = Queries' numbers of the first position, overwritten   r1 = the panel   r2 = bytes from one position's numbers to the next
    static [hashtable[]] KeepKeys([string]$Name){
        [StepList]$k=[StepList]::new($Name);$k.Enter();$k.I('addi',8,0,0);$k.I('addi',9,1,0);$k.I('addi',10,2,0);for([int]$s=0;$s -lt 5;$s++){$k.Imm((3+$s),(4 -shl $s))};$k.I('asl-i',16,10,4);$k.Imm(11,4);$k.Loop(1,11,'block');$k.I('addi',12,8,0)
        for([int]$half=0;$half -lt 2;$half++){
            [int[]]$at=[int[]]::new(16);$k.I('addi',13,12,0);for([int]$n=0;$n -lt 16;$n++){$at[$n]=$n;$k.Load('vload',$n,12,0);$k.R3('add',12,12,10)}
            for([int]$s=0;$s -lt 4;$s++){
                [int]$to=16*(1-($s -band 1));[int[]]$made=[int[]]::new(16)
                for([int]$n=0;$n -lt 16;$n++){if($n -band (1 -shl $s)){continue};[int]$m=$n+(1 -shl $s);$k.Shuffle($to,$at[$m],$at[$n],(3+$s));$made[$n]=$to;$made[$m]=$to+1;$to+=2}
                $at=$made
            }
            for([int]$n=0;$n -lt 16;$n++){$k.Store('vstore',$at[$n],13,0);$k.R3('add',13,13,10)}
        }
        $k.I('addi',12,8,0);$k.R3('add',13,8,16);$k.Imm(17,2048);$k.R3('add',17,9,17);$k.Imm(11,16);$k.Loop(0,11,'join')
        $k.Load('vload',0,12,0);$k.Load('vload',1,13,0);$k.Shuffle(2,1,0,7);$k.Store('vstore',2,9,0);$k.Store('vstore',3,17,0);foreach($r in [int[]]@(12,13)){$k.R3('add',$r,$r,10)};foreach($r in [int[]]@(9,17)){$k.I('addi',$r,$r,128)};$k.Op('endloop0')
        $k.I('addi',9,17,0);$k.I('addi',8,8,128);$k.Op('endloop1');$k.Leave();return $k.Steps.ToArray()
    }
    # One position's values into the cache, int16 in one unit for all: 64 positions are 32 times 1,024 bytes; number i of a vector's 32 has position j in its first half and j + 32 in its second.
    # Positions come in order: the first 32 of a set empty the others' halves.
    # r0 = heads of 256 int32, one behind the other   r1 = the first head's values   r2 = record: 0 heads, 4 bytes from one head's values to the next, 8 the position, 12 float, below 1: the value of 1 in r0's numbers over that in the cache
    static [hashtable[]] KeepValue([string]$Name){
        [StepList]$k=[StepList]::new($Name);$k.Enter();$k.Load('load',13,2,0);$k.Load('load',14,2,4);$k.Load('load',6,2,8);$k.Load('load',4,2,12)
        $k.I('lsr-i',7,6,6);$k.I('asl-i',7,7,15);$k.R3('add',1,1,7);$k.Imm(7,31);$k.R3('and',7,6,7);$k.I('asl-i',7,7,10);$k.R3('add',1,1,7)
        $k.I('asl-i',6,6,26);$k.I('asr-i',6,6,31);$k.R2('vsplat',29,6);$k.Imm(7,-1);$k.R3('xor',7,6,7);$k.R2('vsplat',28,7)
        [RowKernels]::Split($k,4,9,5);$k.R2('vsplat',30,4);$k.Imm(5,1);$k.I('addi',7,9,-1);$k.Imm(6,0);$k.R3('max',7,7,6);$k.R2('vsplat',31,5);$k.R3('vasl-w',31,31,7);$k.R3('vxor',27,27,27)
        $k.Loop(0,13,'head')
        for([int]$q=0;$q -lt 8;$q++){
            $k.Load('vload',0,0,128*$q);$k.Multiply(1,0,30);$k.R3('vadd-w',1,1,31);$k.R3('vasr-w',1,1,9);$k.R3('vsat-h-w',2,27,1);$k.R3('vsat-h-w',3,1,27)
            $k.Load('vload',4,1,128*$q);$k.R3('vor',3,3,4);$k.R3('vand',3,3,29);$k.R3('vand',2,2,28);$k.R3('vor',2,2,3);$k.Store('vstore',2,1,128*$q)
        }
        $k.I('addi',0,0,1024);$k.R3('add',1,1,14);$k.Op('endloop0');$k.Leave()
        return $k.Steps.ToArray()
    }
    # The middle of Look: from 128 scores in v16 to v19 to their shares, at r{to}. r17 = the state, r18 = the record, r19 = 512 bytes before a cached copy of the state's two numbers. Leaves the share of what was there in v30 and r22, its places in r9.
    hidden static [void] Share([StepList]$k,[string]$Name,[int]$to,[int]$offset){
        # the largest so far, and how far each is below it, in 2^-11 of an octave; the state's old largest too
        $k.R3('vmax-w',20,16,17);$k.R3('vmax-w',21,18,19);$k.R3('vmax-w',20,20,21);[RowKernels]::Fold($k,'vmax-w',20,21,4);$k.Store('vstore',20,18,128);$k.Load('load',4,18,128);$k.Load('load',5,19,512);$k.R3('max',21,4,5);$k.Store('store',21,17,0)
        $k.R3('sub',5,5,21);$k.R2('vsplat',22,5);$k.R2('vsplat',23,21);$k.Load('load',6,18,4);$k.R2('vsplat-h',30,6);$k.Imm(7,10)
        for([int]$p=0;$p -lt 4;$p++){$k.R3('vsub-w',(16+$p),(16+$p),23)}
        foreach($v in [int[]]@(16,17,18,19,22)){$k.R3('vmpyo-w-h-rnd',$v,$v,30);$k.R3('vasr-w',$v,$v,7)}
        $k.R3('vsat-h-w',20,17,16);$k.R3('vsat-h-w',21,19,18);$k.R3('vsat-h-w',22,22,22)
        # 2^x / 2 in Q15 for x below 0. The chunk's own go in one 2^-11 lower, all alike; the old one as it is, and as nothing at all if it is 0.
        [VectorKernels]::PowerConstants($k,32767);$k.R3('vadd-h-sat',20,20,28);$k.R3('vadd-h-sat',21,21,28);$k.Imm(8,11);$k.Imm(10,4)
        foreach($v in [int[]]@(20,21,22)){
            $k.R3('vasr-h',1,$v,8);$k.R3('vasl-h',2,$v,10);$k.R3('vxor',1,1,28);$k.R3('vand',2,2,30);$k.R3('vmin-h',1,1,29)
            $k.R3('vmpy-h-rnd-sat',0,2,24);$k.R3('vasr-hv',1,27,1);$k.R3('vadd-h-sat',0,0,25);$k.R3('vmpy-h-rnd-sat',0,0,2);$k.R3('vadd-h-sat',0,0,26);$k.R3('vmpy-h-rnd-sat',0,0,2);$k.R3('vadd-h-sat',0,0,27)
            $k.R3('vmpy-h-rnd-sat',$v,0,1);$k.R3('vadd-h-sat',$v,$v,$v)
        }
        # sums: old sum times what its largest lost, plus the chunk's
        $k.Imm(3,0x00010001L);$k.R3('vxor',0,0,0);$k.R3('vxor',1,1,1);$k.R3('vmpy-acc-ww-h-r',0,20,3);$k.R3('vmpy-acc-ww-h-r',0,21,3);$k.R3('vadd-w',0,0,1);[RowKernels]::Fold($k,'vadd-w',0,1,4);$k.Store('vstore',0,18,128);$k.Store('vstore',22,18,512)
        $k.Load('load',4,18,128);$k.R2('conv-w2sf',4,4);$k.Load('load',6,18,512);$k.I('asl-i',6,6,16);$k.I('lsr-i',6,6,16);$k.R2('conv-w2sf',6,6);$k.Float(7,0.000030517578125);$k.R3('sfmpy',6,6,7)
        $k.Float(7,1.0);$k.Imm(8,0);$k.Steps.Add(@{Op='eq';d=0;s=5;t=8});$k.Steps.Add(@{Op='jump-p';u=0;Label="$($Name)_same"});$k.Steps.Add(@{Op='addi';d=7;s=6;i=0});$k.Label('same')
        $k.Load('load',22,19,516);$k.R3('sfmpy',22,22,7);$k.R3('sfadd',23,22,4);$k.Store('store',23,17,4)
        # 1 over the new sum; the share of what was there, at most just under 1
        $k.I('addi',20,23,0);[RowKernels]::Root($k,21,20,15);$k.R3('sfmpy',21,21,21);$k.R3('sfmpy',22,22,21);$k.Imm(4,0x3F7FFFFF);$k.R3('min',22,22,4)
        [RowKernels]::Split($k,22,9,15);$k.Imm(4,31);$k.R3('min',9,9,4);$k.R2('vsplat',30,22)
        # shares u = p / sum in Q15: p times 15 bits of 2^15 / sum, rounded once
        $k.Float(4,16384.0);$k.R3('sfmpy',21,21,4);[RowKernels]::Split($k,21,8,15);$k.I('lsr-i',21,21,16);$k.R2('vsplat-h',29,21);$k.I('addi',8,8,14);$k.Imm(4,31);$k.R3('min',8,8,4);$k.I('addi',6,8,-1);$k.Imm(4,1);$k.R2('vsplat',28,4);$k.R3('vasl-w',28,28,6)
        for([int]$q=0;$q -lt 2;$q++){$k.R3('vmpy-ww-h-h',0,(20+$q),29);$k.R3('vadd-w',0,0,28);$k.R3('vadd-w',1,1,28);$k.R3('vasr-w',0,0,8);$k.R3('vasr-w',1,1,8);$k.R3('vsat-h-w',2,1,0);$k.Store('vstore',2,$to,$offset+128*$q)}
    }
    # Look without its two products, which the matrix unit makes (PairKernels): the scores are there already, and the shares go to it.
    # r0 = 128 scores, int32   r1 = 128 shares, Q15, in the order of halves   r2 = Look's record, 640 bytes of it   r3 = state, in cached memory: the largest score, the sum of powers (float), and for Mix the share of what was there and its places. Before the first chunk -2^30, 0
    static [hashtable[]] Soften([string]$Name){
        [StepList]$k=[StepList]::new($Name);$k.Enter();$k.I('addi',17,3,0);$k.I('addi',18,2,0);$k.I('addi',19,3,-512);$k.I('addi',16,1,0);$k.Load('load',20,2,0);$k.Imm(4,-1073741824);$k.R2('vsplat',31,4)
        for([int]$p=0;$p -lt 4;$p++){$k.Load('vload',(16+$p),0,128*$p);[HeadKernels]::Seen($k,$p)}
        [HeadKernels]::Share($k,$Name,16,0);$k.Store('store',22,17,8);$k.Store('store',9,17,12)
        $k.Leave();return $k.Steps.ToArray()
    }
    # And its end: the read times its share of all so far, plus the chunk's.
    # r0 = 256 sums of shares by values, int32   r1 = the read, 256 int32   r2 = Soften's state
    static [hashtable[]] Mix([string]$Name){
        [StepList]$k=[StepList]::new($Name);$k.Load('load',4,2,8);$k.Load('load',5,2,12);$k.R2('vsplat',30,4)
        for([int]$q=0;$q -lt 8;$q++){$k.Load('vload',16,1,128*$q);$k.Multiply(0,16,30);$k.R3('vasr-w',0,0,5);$k.Load('vload',1,0,128*$q);$k.R3('vadd-w',0,0,1);$k.Store('vstore',0,1,128*$q)}
        $k.Op('return');return $k.Steps.ToArray()
    }
    # Where a chunk has no position yet, a panel's scores are 2^30 less. r20 = how many there are, v31 = -2^30
    hidden static [void] Seen([StepList]$k,[int]$p){
        $k.I('addi',5,20,-32*$p);$k.Imm(6,0);$k.R3('max',5,5,6);$k.Imm(6,32);$k.R3('min',5,5,6);$k.I('asl-i',5,5,2);$k.R2('vsetq2',0,5)
        # with no position at all vsetq2 would take every lane
        $k.Steps.Add(@{Op='vadd-w-nq';x=(16+$p);s=31;u=0});$k.I('addi',5,5,-1);$k.I('asr-i',5,5,31);$k.R2('vsplat',30,5);$k.R3('vand',30,30,31);$k.R3('vadd-w',(16+$p),(16+$p),30)
    }
    # One query by a chunk of 128 positions of its head, added to what the chunks before gave: scores, their largest so far, their powers, the values by them.
    # r0 = keys, 4 panels   r1 = values, 2 sets   r2 = record: 0 positions there are in this chunk, 1 to 128, 4 what makes a score's 2^-11 parts of an octave, Q25: log2(e) / (sqrt(256) times the value of 1 in query and in key) 2^36;
    # 128 to 1,279 scratch; 256 and 384 hold the chunk's shares afterwards, Q15, in the order of halves   r3 = the query, 256 int16
    # r4 = state: 0 the largest score, 4 float: the sum of powers; 128 the read, 256 int32, in the values' unit over 32,768. Before the first chunk: -2^30, 0 and zeros.
    # After each chunk the read is the mean over all positions so far, so it never grows past the largest value. Scores must stay below 2^29.
    # The record belongs in cached memory and all else in fast memory: a scalar register is loaded 320 times here, and fast memory answers a scalar load slowly. So the query and the state's two
    # numbers are taken over there first, by vectors. Keys and values are loaded two packets ahead of their multiplies, round the loop, 256 bytes past their ends.
    static [hashtable[]] Look([string]$Name){
        [StepList]$k=[StepList]::new($Name);$k.Enter();$k.I('addi',16,1,0);$k.I('addi',17,4,0);$k.I('addi',18,2,0);$k.I('addi',19,3,0);$k.Load('load',20,2,0);$k.Imm(4,-1073741824);$k.R2('vsplat',31,4)
        for([int]$q=0;$q -lt 4;$q++){$k.Load('vload',$q,3,128*$q)};$k.Load('vload',4,17,0);$k.I('addi',19,2,640);for([int]$q=0;$q -lt 5;$q++){$k.Store('vstore',$q,19,128*$q)}
        # four panels' scores in v16 to v19; where there is no position yet, 2^30 less
        [int[]]$words=[int[]]@(6,7,8,9,12,13,14,15)
        for([int]$p=0;$p -lt 4;$p++){
            foreach($v in [int[]]@(0,1,10,11)){$k.R3('vxor',$v,$v,$v)};$k.I('addi',10,19,0);$k.Imm(11,16);$k.Load('load-d',6,10,0);$k.Load('load-d',8,10,8);$k.Load('vload',2,0,0);$k.Load('vload',3,0,128);$k.Loop(0,11,"panel$p")
            for([int]$n=0;$n -lt 8;$n++){
                $k.R3('vmpy-acc-ww-h-r',(10*($n -band 1)),(2+$n),$words[$n]);[int]$next=$n+2;if($n -gt 5){$next-=8};$k.Load('vload',(2+(($n+2) -band 7)),0,128*$next)
                if(!($n -band 1)){$k.Load('load-d',$words[(($n+4) -band 7)],10,4*($n+4))};if($n -eq 5){$k.I('addi',0,0,1024)}
            }
            $k.I('addi',10,10,32);$k.Op('endloop0');$k.R3('vadd-w',0,0,10);$k.R3('vadd-w',1,1,11)
            $k.R3('vadd-w',(16+$p),0,1);[HeadKernels]::Seen($k,$p)
        }
        [HeadKernels]::Share($k,$Name,18,256)
        # the read: what was there by its share, and 128 positions' values by theirs
        $k.I('addi',17,17,128);for([int]$q=0;$q -lt 8;$q++){$k.Load('vload',16,17,128*$q);$k.Multiply((2*$q),16,30);$k.R3('vasr-w',(2*$q),(2*$q),9);$k.R3('vxor',(2*$q+1),(2*$q+1),(2*$q+1))}
        $k.I('addi',10,18,256);$k.Imm(11,64);$k.Load('load',6,10,0);$k.Load('vload',16,16,0);$k.Load('vload',17,16,128);$k.Loop(0,11,'pair')
        for([int]$q=0;$q -lt 8;$q++){
            $k.R3('vmpy-acc-ww-h-r',(2*$q),(16+$q),6);[int]$next=$q+2;if($q -gt 5){$next-=8};$k.Load('vload',(16+(($q+2) -band 7)),16,128*$next);if($q -eq 1){$k.Load('load',7,10,4)};if($q -eq 5){$k.I('addi',16,16,1024)}
        }
        $k.I('addi',6,7,0);$k.I('addi',10,10,4);$k.Op('endloop0')
        for([int]$q=0;$q -lt 8;$q++){$k.R3('vadd-w',(2*$q),(2*$q),(2*$q+1));$k.Store('vstore',(2*$q),17,128*$q)}
        $k.Leave();return $k.Steps.ToArray()
    }
    # What a head read, by the sigmoid of its gate: e = y / (1 + e^-g), which is (y + y T) / 2 with T = tanh(g / 2), from SiluTimes' table. Only T is rounded to 16 bits.
    # r0 = y, 256 int32 a head   r1 = g, 256 int32 a head   r2 = record: 0 heads, 4 the value of 1 in g, float, 8 and 12 bytes from head to head in r0 and r1; 256 [GateKernels]::SiluTable   r3 = e, 1,024 bytes a head, in y's unit
    static [hashtable[]] GateRead([string]$Name){
        [StepList]$k=[StepList]::new($Name);$k.Enter();$k.Load('load',13,2,0);$k.Load('load',4,2,4);$k.Load('load',14,2,8);$k.Load('load',15,2,12)
        # as in SiluTimes: |g| 2^27 = |N| M 2^-15 2^p, M the mantissa in 15 bits; r5 = p - 1
        $k.I('lsr-i',5,4,23);$k.I('addi',5,5,-100);$k.Imm(6,8388607);$k.R3('and',4,4,6);$k.Imm(6,8388864);$k.R3('add',4,4,6);$k.I('lsr-i',4,4,9);$k.Imm(6,32767);$k.R3('min',4,4,6)
        $k.I('asl-i',4,4,16);$k.Imm(6,0);$k.R3('sub',7,6,5);$k.R3('max',7,7,6);$k.R3('max',5,5,6);$k.R2('vsplat',31,4);$k.R3('vasr-w',31,31,7)
        $k.Imm(6,1073741823);$k.R2('vsplat',30,6);$k.R3('vlsr-uw',30,30,5);$k.Imm(6,32767);$k.R2('vsplat-h',29,6);for([int]$q=0;$q -lt 3;$q++){$k.Load('vload',(26+$q),2,256+128*$q)}
        $k.I('addi',8,5,7);$k.I('addi',9,5,0);[int[]]$part4=[int[]]@(0,1,3,4);$k.I('addi',16,0,0);$k.I('addi',17,1,0);$k.I('addi',18,3,0);for([int]$q=0;$q -lt 4;$q++){$k.Imm($part4[$q],$q)};$k.Imm(5,16);$k.Imm(6,15);$k.Imm(7,1)
        $k.Loop(1,13,'head')
        for([int]$set=0;$set -lt 2;$set++){
            for([int]$i=0;$i -lt 4;$i++){$k.Load('vload',$i,17,512*$set+128*$i);$k.R2('vabs-w',(4+$i),$i);$k.R3('vmpyo-w-h-rnd',(4+$i),(4+$i),31);$k.R3('vmin-w',(4+$i),(4+$i),30);$k.R3('vasl-w',(8+$i),(4+$i),9);$k.R3('vasl-w',(4+$i),(4+$i),8)}
            $k.R3('vshuffo-h',12,9,8);$k.R3('vshuffo-h',13,11,10);$k.R3('vshuffo-b',12,13,12)
            for([int]$q=0;$q -lt 3;$q++){for([int]$part=0;$part -lt 4;$part++){[string]$op='vlut16';if($part){$op='vlut16-or'};$k.Steps.Add(@{Op=$op;d=(14+2*$q);s=12;v=(26+$q);x=$part4[$part]})}}
            for([int]$q=0;$q -lt 2;$q++){
                $k.R3('vshuffo-h',8,(5+2*$q),(4+2*$q));$k.R3('vand',8,8,29);$k.R3('vmpy-h-rnd-sat',9,8,(18+$q));$k.R3('vadd-h',9,9,(16+$q));$k.R3('vmpy-h-rnd-sat',9,8,9);$k.R3('vadd-h-sat',9,9,(14+$q))
                $k.R3('vshuffo-h',10,(1+2*$q),(2*$q));$k.R3('vasr-h',10,10,6);$k.R3('vxor',9,9,10);$k.R3('vsub-h',9,9,10);$k.R3('vasl-w',8,9,5)
                for([int]$i=0;$i -lt 2;$i++){[int]$by=8+$i;$k.Load('vload',20,16,512*$set+256*$q+128*$i);$k.R3('vmpyo-w-h-rnd',21,20,$by);$k.R3('vadd-w',20,20,21);$k.R3('vasr-w',20,20,7);$k.Store('vstore',20,18,512*$set+256*$q+128*$i)}
            }
        }
        $k.R3('add',16,16,14);$k.R3('add',17,17,15);$k.I('addi',18,18,1024);$k.Op('endloop1');$k.Leave()
        return $k.Steps.ToArray()
    }
    # A row by gains, which carry the transform's signs too, with the row's norm in its unit: y = x w 2^-11 at most 2^20, so that RowTurn can add up 1,024 of them.
    # r0 = x, int32   r1 = w, Q15, each 64 in the order of halves   r3 = y, int32
    # r2 = record: 0 sets of 64, 4 the value of 1 in x, 8 what is added to the mean of squares, 12 one over the count of numbers, 16 the largest gain over 32 (the transform's own), floats; 20 is 0 for a row that gets no norm;
    # 24 gets the value of 1 in y once RowTurn is done; 128 to 383 scratch
    static [hashtable[]] RowTimes([string]$Name){
        [StepList]$k=[StepList]::new($Name);$k.Enter();$k.Load('load',15,2,0);$k.I('addi',10,0,0);$k.R3('vxor',0,0,0);$k.Loop(0,15,'peak');for([int]$q=0;$q -lt 2;$q++){$k.Load('vload',(1+$q),10,128*$q);$k.R2('vabs-w',(1+$q),(1+$q))};$k.R3('vmax-w',1,1,2);$k.R3('vmax-w',0,0,1);$k.I('addi',10,10,256);$k.Op('endloop0')
        [RowKernels]::Fold($k,'vmax-w',0,1,4);$k.Store('vstore',0,2,128);$k.Load('load',4,2,128);[RowKernels]::Places($k,6,4,5)
        $k.I('addi',10,0,0);$k.I('addi',11,1,0);$k.I('addi',12,3,0);$k.Imm(7,4);$k.Imm(5,16);$k.Imm(4,11);$k.R3('vxor',20,20,20);$k.R3('vxor',21,21,21);$k.Loop(0,15,'times')
        for([int]$q=0;$q -lt 2;$q++){$k.Load('vload',(1+$q),10,128*$q);$k.R3('vasl-w',(1+$q),(1+$q),6)};$k.R3('vshuffo-h',3,2,1);$k.R3('vasr-h',3,3,7);$k.R3('vmpy-acc-ww-h-h',20,3,3)
        $k.Load('vload',5,11,0);$k.R3('vasl-w',4,5,5);for([int]$q=0;$q -lt 2;$q++){$k.R3('vmpyo-w-h-rnd',(1+$q),(1+$q),(4+$q));$k.R3('vasr-w',(1+$q),(1+$q),4);$k.Store('vstore',(1+$q),12,128*$q)}
        $k.I('addi',10,10,256);$k.I('addi',11,11,128);$k.I('addi',12,12,256);$k.Op('endloop0')
        $k.Imm(7,6);$k.R3('vasr-w',20,20,7);$k.R3('vasr-w',21,21,7);$k.R3('vadd-w',20,20,21);[RowKernels]::Fold($k,'vadd-w',20,21,4);$k.Store('vstore',20,2,128)
        # r16 = value of 1 in x; y's: that times 2^(11 - places), the gain, and 1 / sqrt(mean of squares + what is added). A lane's sum is the squares' over 2^(46 - 2 places).
        $k.Load('load',16,2,4);$k.Imm(4,138);$k.R3('sub',4,4,6);$k.I('asl-i',4,4,23);$k.R3('sfmpy',17,16,4);$k.Load('load',5,2,16);$k.R3('sfmpy',17,17,5);$k.Load('load',5,2,20);$k.Imm(8,0);$k.Steps.Add(@{Op='eq';d=0;s=5;t=8});$k.Steps.Add(@{Op='jump-p';u=0;Label="$($Name)_plain"})
        $k.Imm(4,150);$k.R3('sub',4,4,6);$k.I('asl-i',4,4,23);$k.R3('sfmpy',4,4,16);$k.R3('sfmpy',4,4,4);$k.Load('load',5,2,128);$k.R2('conv-w2sf',5,5);$k.R3('sfmpy',4,4,5);$k.Load('load',5,2,12);$k.R3('sfmpy',4,4,5);$k.Load('load',5,2,8);$k.R3('sfadd',18,4,5)
        [RowKernels]::Root($k,19,18,20);$k.R3('sfmpy',17,17,19);$k.Label('plain');$k.Store('store',17,2,24);$k.Leave()
        return $k.Steps.ToArray()
    }
    # Walsh-Hadamard transform of 1,024 numbers of one row, in place and exact; TernaryKernels.Hadamard does it for 32 rows side by side. Sums grow by 10 bits at most.
    # r0 = the row, 4,096 bytes a block   r1 = blocks of 1,024
    static [hashtable[]] RowTurn([string]$Name){
        [StepList]$k=[StepList]::new($Name);$k.Enter();$k.Loop(1,1,'block');$k.Imm(5,16);$k.Imm(7,-4);$k.I('addi',10,0,0)
        # six times: words of both vectors by turns, then sum and difference. Each time another bit of the place is done and the places turn by one; after six they are back.
        $k.Loop(0,5,'near');$k.Load('vload',0,10,0);$k.Load('vload',1,10,128);for([int]$n=0;$n -lt 6;$n++){$k.Shuffle(2,1,0,7);$k.R3('vadd-w',0,2,3);$k.R3('vsub-w',1,2,3)};$k.Store('vstore',0,10,0);$k.Store('vstore',1,10,128);$k.I('addi',10,10,256);$k.Op('endloop0')
        # the other four bits: 16 vectors, every second one
        $k.I('addi',10,0,1024);$k.I('addi',11,0,3072);$k.Imm(5,2);$k.Loop(0,5,'far');[int[]]$x=[int[]]::new(16);[int]$free=16
        for([int]$n=0;$n -lt 16;$n++){$x[$n]=$n;[int]$base=10;if($n -ge 8){$base=11};$k.Load('vload',$n,$base,256*($n -band 7)-1024)}
        for([int]$d=1;$d -lt 16;$d*=2){for([int]$n=0;$n -lt 16;$n++){if($n -band $d){continue};[int]$a=$x[$n];[int]$b=$x[$n+$d];$k.R3('vadd-w',$free,$a,$b);$k.R3('vsub-w',$b,$a,$b);$x[$n]=$free;$free=$a}}
        for([int]$n=0;$n -lt 16;$n++){[int]$base=10;if($n -ge 8){$base=11};$k.Store('vstore',$x[$n],$base,256*($n -band 7)-1024)}
        $k.I('addi',10,10,128);$k.I('addi',11,11,128);$k.Op('endloop0');$k.Imm(5,4096);$k.R3('add',0,0,5);$k.Op('endloop1');$k.Leave()
        return $k.Steps.ToArray()
    }
    # A row to the matrix unit's codes: whole numbers from -127 to 127 times the row's largest over 127, rounded once.
    # r0 = y, int32   r1 = codes, int8   r2 = record: 0 sets of 128, 4 address of the value of 1 in y, 8 address where the value of 1 in a code goes, floats; 128 to 255 scratch
    static [hashtable[]] RowCodes([string]$Name){
        [StepList]$k=[StepList]::new($Name);$k.Enter();$k.Load('load',15,2,0);$k.I('addi',10,0,0);$k.R3('vxor',0,0,0);$k.Loop(0,15,'peak');for([int]$q=0;$q -lt 4;$q++){$k.Load('vload',(1+$q),10,128*$q);$k.R2('vabs-w',(1+$q),(1+$q))};$k.R3('vmax-w',1,1,2);$k.R3('vmax-w',3,3,4);$k.R3('vmax-w',0,0,1);$k.R3('vmax-w',0,0,3);$k.I('addi',10,10,512);$k.Op('endloop0')
        [RowKernels]::Fold($k,'vmax-w',0,1,4);$k.Store('vstore',0,2,128);$k.Load('load',4,2,128);$k.Imm(5,1);$k.R3('max',16,4,5);$k.I('addi',4,16,0);[RowKernels]::Places($k,6,4,5)
        # 1 / largest, and with it both what makes codes and what a code is worth
        $k.R2('conv-w2sf',16,16);$k.I('addi',17,16,0);[RowKernels]::Root($k,18,17,19);$k.R3('sfmpy',18,18,18);$k.Float(4,127.0);$k.R3('sfmpy',18,18,4);$k.Imm(4,127);$k.R3('sub',4,4,6);$k.I('asl-i',4,4,23);$k.R3('sfmpy',18,18,4);[RowKernels]::Split($k,18,9,19);$k.R2('vsplat',30,18)
        $k.Imm(5,1);$k.I('addi',7,9,-1);$k.R2('vsplat',31,5);$k.R3('vasl-w',31,31,7)
        $k.Load('load',4,2,4);$k.Load('load',4,4,0);$k.R3('sfmpy',4,4,16);$k.Float(5,1.0/127.0);$k.R3('sfmpy',4,4,5);$k.Load('load',5,2,8);$k.Store('store',4,5,0)
        $k.Loop(0,15,'codes');for([int]$q=0;$q -lt 4;$q++){$k.Load('vload',$q,0,128*$q);$k.R3('vasl-w',$q,$q,6);$k.Multiply((4+$q),$q,30);$k.R3('vadd-w',(4+$q),(4+$q),31);$k.R3('vasr-w',(4+$q),(4+$q),9)}
        $k.R3('vsat-h-w',0,5,4);$k.R3('vsat-h-w',1,7,6);$k.R2('vdeal-h',0,0);$k.R2('vdeal-h',1,1);$k.R3('vpacke-b',2,1,0);$k.Store('vstore',2,1,0);$k.I('addi',0,0,512);$k.I('addi',1,1,128);$k.Op('endloop0');$k.Leave()
        return $k.Steps.ToArray()
    }
    # RowTimes, RowTurn and RowCodes in one: the same bytes in y (left turned), in the codes and in both records, and each loop laid out by Weave.
    # r0 = x, int32   r1 = w, as in RowTimes   r2 = RowTimes' record; its sets of 64 are a multiple of 16   r3 = y, int32, 4,096 bytes a block   r4 = codes, int8   r5 = RowCodes' record
    static [hashtable[]] RowThrough([string]$Name){
        [StepList]$k=[StepList]::new($Name);$k.Enter();for([int]$n=0;$n -le 5;$n++){$k.I('addi',16+$n,$n,0)}
        # x's largest, four sets a turn
        $k.Load('load',15,18,0);$k.I('lsr-i',15,15,2);$k.I('addi',10,16,0);$k.R3('vxor',0,0,0);$k.Loop(0,15,'peak')
        [Weave]$w=[Weave]::new();[int[]]$a=[int[]]::new(8);for([int]$q=0;$q -lt 8;$q++){$a[$q]=$w.R3('vabs-w',$w.Load(10,128*$q-512),0)}
        for([int]$n=4;$n -gt 0;$n=$n -shr 1){for([int]$q=0;$q -lt $n;$q++){$a[$q]=$w.R3('vmax-w',$a[2*$q],$a[2*$q+1])}}
        $w.Add(@{Op='vmax-w';d=0;s=0;t=$a[0]},-1,[int[]]@($a[0]));$k.I('addi',10,10,512)
        [int[]]$free=[int[]]::new(31);for([int]$i=0;$i -lt 31;$i++){$free[$i]=$i+1};$w.Into($k,$free);$k.I('addi',10,10,512);$k.Op('endloop0')
        [RowKernels]::Fold($k,'vmax-w',0,1,4);$k.Store('vstore',0,18,128);$k.Load('load',4,18,128);[RowKernels]::Places($k,6,4,5)
        # gains, squares and the transform's first six bits, four sets of 64 a turn; the squares add up in v24 to v31
        $k.Load('load',15,18,0);$k.I('lsr-i',15,15,2);$k.I('addi',10,16,512);$k.I('addi',11,17,0);$k.I('addi',12,19,512);$k.Imm(7,4);$k.Imm(5,16);$k.Imm(4,11);$k.Imm(1,-4)
        foreach($v in [int[]]@(24,25,26,27,28,29,30,31)){$k.R3('vxor',$v,$v,$v)};$k.I('addi',13,10,512);$k.I('addi',14,12,512);$k.Loop(0,15,'times')
        $w=[Weave]::new()
        for([int]$s=0;$s -lt 4;$s++){
            [int]$from=10;[int]$of=256*$s-512;if($s -gt 1){$from=13;$of-=512}
            [int[]]$x=[int[]]::new(2);for([int]$q=0;$q -lt 2;$q++){$x[$q]=$w.By('vasl-w',$w.Load($from,$of+128*$q),6)}
            [int]$h=$w.By('vasr-h',$w.R3('vshuffo-h',$x[1],$x[0]),7)
            $w.Add(@{Op='vmpy-acc-ww-h-h';d=(24+2*$s);s=$h;t=$h},-1,[int[]]@($h))
            [int]$gain=$w.Load(11,128*$s);[int[]]$g=[int[]]@($w.R3('vshuffe-h',$gain,$gain),$gain)
            [int[]]$y=[int[]]::new(2);for([int]$q=0;$q -lt 2;$q++){$y[$q]=$w.By('vasr-w',$w.R3('vmpyo-w-h-rnd',$x[$q],$g[$q]),4)}
            [int]$low=$y[0];[int]$high=$y[1]
            for([int]$n=0;$n -lt 6;$n++){
                [int]$p=$w.New();$w.Add(@{Op='vshuff';d=$p;s=$high;t=$low;r=1},$p,[int[]]@($high,$low))
                [WeaveStep]$one=$w.Steps.get_Item($w.Steps.Count-1);$one.Pair=$true;$one.Pipes=2;$one.Kind=[WeaveKind]::Shift
                $low=$w.R3('vadd-w',$p,$p+1);$high=$w.R3('vsub-w',$p,$p+1)
            }
            [int]$to=12;if($s -gt 1){$to=14};$w.Store($low,$to,$of);$w.Store($high,$to,$of+128)
        }
        [int[]]$free=[int[]]::new(24);for([int]$i=0;$i -lt 24;$i++){$free[$i]=$i};$w.Into($k,$free)
        foreach($r in [int[]]@(10,12,13,14)){$k.I('addi',$r,$r,1024)};$k.I('addi',11,11,512);$k.Op('endloop0')
        foreach($v in [int[]]@(24,25)){foreach($n in [int[]]@(2,4,6)){$k.R3('vadd-w',$v,$v,$v+$n)}};$k.Imm(7,6);$k.R3('vasr-w',24,24,7);$k.R3('vasr-w',25,25,7);$k.R3('vadd-w',20,24,25);[RowKernels]::Fold($k,'vadd-w',20,21,4);$k.Store('vstore',20,18,128)
        # the value of 1 in y, as RowTimes makes it
        $k.Load('load',22,18,4);$k.Imm(4,138);$k.R3('sub',4,4,6);$k.I('asl-i',4,4,23);$k.R3('sfmpy',23,22,4);$k.Load('load',5,18,16);$k.R3('sfmpy',23,23,5);$k.Load('load',5,18,20);$k.Imm(8,0);$k.Steps.Add(@{Op='eq';d=0;s=5;t=8});$k.Steps.Add(@{Op='jump-p';u=0;Label="$($Name)_plain"})
        $k.Imm(4,150);$k.R3('sub',4,4,6);$k.I('asl-i',4,4,23);$k.R3('sfmpy',4,4,22);$k.R3('sfmpy',4,4,4);$k.Load('load',5,18,128);$k.R2('conv-w2sf',5,5);$k.R3('sfmpy',4,4,5);$k.Load('load',5,18,12);$k.R3('sfmpy',4,4,5);$k.Load('load',5,18,8);$k.R3('sfadd',26,4,5)
        [RowKernels]::Root($k,27,26,9);$k.R3('sfmpy',23,23,27);$k.Label('plain');$k.Store('store',23,18,24)
        # the transform's other four bits, and the turned row's largest in v31
        $k.Load('load',1,18,0);$k.I('lsr-i',1,1,4);$k.I('addi',0,19,0);$k.Imm(5,2);$k.R3('vxor',31,31,31);$k.Loop(1,1,'block');$k.I('addi',10,0,1024);$k.I('addi',11,0,3072);$k.Loop(0,5,'far')
        $w=[Weave]::new();[int[]]$x=[int[]]::new(16)
        for([int]$n=0;$n -lt 16;$n++){[int]$base=10;if($n -ge 8){$base=11};$x[$n]=$w.Load($base,256*($n -band 7)-1024)}
        for([int]$d=1;$d -lt 16;$d*=2){for([int]$n=0;$n -lt 16;$n++){if($n -band $d){continue};[int]$u=$x[$n];[int]$v=$x[$n+$d];$x[$n]=$w.R3('vadd-w',$u,$v);$x[$n+$d]=$w.R3('vsub-w',$u,$v)}}
        [int[]]$m=[int[]]::new(16);for([int]$n=0;$n -lt 16;$n++){[int]$base=10;if($n -ge 8){$base=11};$w.Store($x[$n],$base,256*($n -band 7)-1024);$m[$n]=$w.R3('vabs-w',$x[$n],0)}
        for([int]$n=8;$n -gt 0;$n=$n -shr 1){for([int]$q=0;$q -lt $n;$q++){$m[$q]=$w.R3('vmax-w',$m[2*$q],$m[2*$q+1])}}
        $w.Add(@{Op='vmax-w';d=31;s=31;t=$m[0]},-1,[int[]]@($m[0]))
        [int[]]$free=[int[]]::new(31);for([int]$i=0;$i -lt 31;$i++){$free[$i]=$i};$w.Into($k,$free)
        $k.I('addi',10,10,128);$k.I('addi',11,11,128);$k.Op('endloop0');$k.Imm(4,4096);$k.R3('add',0,0,4);$k.Op('endloop1')
        # codes, as RowCodes makes them
        [RowKernels]::Fold($k,'vmax-w',31,0,4);$k.Store('vstore',31,21,128);$k.Load('load',4,21,128);$k.Imm(5,1);$k.R3('max',22,4,5);$k.I('addi',4,22,0);[RowKernels]::Places($k,6,4,5)
        $k.R2('conv-w2sf',22,22);$k.I('addi',23,22,0);[RowKernels]::Root($k,26,23,27);$k.R3('sfmpy',26,26,26);$k.Float(4,127.0);$k.R3('sfmpy',26,26,4);$k.Imm(4,127);$k.R3('sub',4,4,6);$k.I('asl-i',4,4,23);$k.R3('sfmpy',26,26,4);[RowKernels]::Split($k,26,9,27);$k.R2('vsplat',30,26)
        $k.Imm(5,1);$k.I('addi',7,9,-1);$k.R2('vsplat',31,5);$k.R3('vasl-w',31,31,7)
        $k.Load('load',4,21,4);$k.Load('load',4,4,0);$k.R3('sfmpy',4,4,22);$k.Float(5,1.0/127.0);$k.R3('sfmpy',4,4,5);$k.Load('load',5,21,8);$k.Store('store',4,5,0)
        $k.Load('load',15,21,0);$k.I('lsr-i',15,15,2);$k.I('addi',0,19,512);$k.I('addi',2,19,1536);$k.I('addi',1,20,0);$k.Loop(0,15,'codes')
        $w=[Weave]::new()
        for([int]$s=0;$s -lt 4;$s++){
            [int]$from=0;[int]$of=512*$s;if($s -gt 1){$from=2;$of-=1024}
            [int[]]$c=[int[]]::new(4)
            for([int]$q=0;$q -lt 4;$q++){[int]$v=$w.By('vasl-w',$w.Load($from,$of+128*$q-512),6);[int]$t=$w.R3('vmpye-w-uh',$v,30);$w.More('vmpyo-acc-w-h-rnd-sat-shift',$t,$v,30);$c[$q]=$w.By('vasr-w',$w.R3('vadd-w',$t,31),9)}
            [int]$low=$w.R3('vsat-h-w',$c[1],$c[0]);[int]$high=$w.R3('vsat-h-w',$c[3],$c[2])
            [int]$l=$w.New();$w.Add(@{Op='vdeal-h';d=$l;s=$low},$l,[int[]]@($low));[int]$h=$w.New();$w.Add(@{Op='vdeal-h';d=$h;s=$high},$h,[int[]]@($high))
            $w.Store($w.R3('vpacke-b',$h,$l),1,128*$s)
        }
        [int[]]$free=[int[]]::new(30);for([int]$i=0;$i -lt 30;$i++){$free[$i]=$i};$w.Into($k,$free)
        $k.I('addi',0,0,2048);$k.I('addi',2,2,2048);$k.I('addi',1,1,512);$k.Op('endloop0');$k.Leave()
        return $k.Steps.ToArray()
    }
    # Four rows' codes into the matrix unit's tiles of 64 rows by 32 inputs, plus 128. r0 = the first row   r1 = its place in the first tile, 32 bytes a row   r2 = sets of 128 inputs   r3 = bytes from row to row
    static [hashtable[]] TileCodes([string]$Name){return [HeadKernels]::TileCodes($Name,$false)}
    # $Mixed: each of a tile's 32 inputs with its four rows side by side, as the unit writes its outputs and as its other load of bytes takes them
    static [hashtable[]] TileCodes([string]$Name,[bool]$Mixed){
        [StepList]$k=[StepList]::new($Name);$k.R3('add',8,0,3);$k.R3('add',9,8,3);$k.R3('add',10,9,3);$k.Imm(4,0x80808080L);$k.R2('vsplat',31,4);$k.Imm(5,($Mixed ? -1 : -32));if($Mixed){$k.Imm(6,-2)};$k.Imm(7,2048);$k.Loop(0,2,'set')
        [int[]]$from=[int[]]@(0,8,9,10);for([int]$q=0;$q -lt 4;$q++){$k.Load('vload',$q,$from[$q],0);$k.R3('vxor',$q,$q,31);$k.I('addi',$from[$q],$from[$q],128)}
        if($Mixed){$k.Shuffle(4,1,0,5);$k.Shuffle(6,3,2,5);$k.Shuffle(8,6,4,6);$k.Shuffle(10,7,5,6)}else{$k.Shuffle(4,2,0,5);$k.Shuffle(6,3,1,5);$k.Shuffle(8,6,4,5);$k.Shuffle(10,7,5,5)};for([int]$q=0;$q -lt 4;$q++){$k.Store('vstore',(8+$q),1,0);$k.R3('add',1,1,7)};$k.Op('endloop0');$k.Op('return')
        return $k.Steps.ToArray()
    }
    # x += N f for one row, rounded once: what a matrix gave, back to the row it came from. N, after Align, may have up to 31 bits with its sign; f turns its unit into x's, and no number of N f may reach 2^30.
    # r0 = x, int32   r1 = N, int32   r2 = record: 0 sets of 64, 4 f, float; 128 to 255 scratch
    static [hashtable[]] AddRow([string]$Name){
        [StepList]$k=[StepList]::new($Name);$k.Enter();$k.Load('load',15,2,0);$k.I('addi',10,1,0);$k.R3('vxor',0,0,0);$k.Loop(0,15,'peak');for([int]$q=0;$q -lt 2;$q++){$k.Load('vload',(1+$q),10,128*$q);$k.R2('vabs-w',(1+$q),(1+$q))};$k.R3('vmax-w',1,1,2);$k.R3('vmax-w',0,0,1);$k.I('addi',10,10,256);$k.Op('endloop0')
        [RowKernels]::Fold($k,'vmax-w',0,1,4);$k.Store('vstore',0,2,128);$k.Load('load',4,2,128);[RowKernels]::Places($k,7,4,5)
        $k.Load('load',16,2,4);$k.Imm(4,127);$k.R3('sub',4,4,7);$k.I('asl-i',4,4,23);$k.R3('sfmpy',16,16,4);[RowKernels]::Split($k,16,9,5);$k.R2('vsplat',30,16);$k.Imm(5,1);$k.I('addi',8,9,-1);$k.R2('vsplat',31,5);$k.R3('vasl-w',31,31,8)
        $k.Loop(0,15,'add');for([int]$q=0;$q -lt 2;$q++){$k.Load('vload',$q,1,128*$q);$k.R3('vasl-w',$q,$q,7);$k.Multiply((2+$q),$q,30);$k.R3('vadd-w',(2+$q),(2+$q),31);$k.R3('vasr-w',(2+$q),(2+$q),9);$k.Load('vload',(4+$q),0,128*$q);$k.R3('vadd-w',(4+$q),(4+$q),(2+$q));$k.Store('vstore',(4+$q),0,128*$q)}
        $k.I('addi',0,0,256);$k.I('addi',1,1,256);$k.Op('endloop0');$k.Leave()
        return $k.Steps.ToArray()
    }
}
