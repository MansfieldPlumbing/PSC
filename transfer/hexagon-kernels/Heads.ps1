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
    # One query by a chunk of 128 positions of its head, added to what the chunks before gave: scores, their largest so far, their powers, the values by them.
    # r0 = keys, 4 panels   r1 = values, 2 sets   r2 = record: 0 positions there are in this chunk, 1 to 128, 4 what makes a score's 2^-11 parts of an octave, Q25: log2(e) / (sqrt(256) times the value of 1 in query and in key) 2^36;
    # 128 to 639 scratch; 256 and 384 hold the chunk's shares afterwards, Q15, in the order of halves   r3 = the query, 256 int16
    # r4 = state: 0 the largest score, 4 float: the sum of powers; 128 the read, 256 int32, in the values' unit over 32,768. Before the first chunk: -2^30, 0 and zeros.
    # After each chunk the read is the mean over all positions so far, so it never grows past the largest value. Scores must stay below 2^29.
    static [hashtable[]] Look([string]$Name){
        [StepList]$k=[StepList]::new($Name);$k.Enter();$k.I('addi',16,1,0);$k.I('addi',17,4,0);$k.I('addi',18,2,0);$k.I('addi',19,3,0);$k.Load('load',20,2,0);$k.Imm(4,-1073741824);$k.R2('vsplat',31,4)
        # four panels' scores in v16 to v19; where there is no position yet, 2^30 less
        for([int]$p=0;$p -lt 4;$p++){
            $k.R3('vxor',0,0,0);$k.R3('vxor',1,1,1);$k.I('addi',10,19,0);$k.Imm(11,16);$k.Loop(0,11,"panel$p")
            for([int]$n=0;$n -lt 8;$n+=2){$k.Load('load-d',(6+2*(($n -shr 1) -band 1)),10,4*$n);for([int]$h=0;$h -lt 2;$h++){$k.Load('vload',(2+$n+$h),0,128*($n+$h));$k.R3('vmpy-acc-ww-h-r',0,(2+$n+$h),(6+2*(($n -shr 1) -band 1)+$h))}}
            $k.I('addi',0,0,1024);$k.I('addi',10,10,32);$k.Op('endloop0')
            $k.R3('vadd-w',(16+$p),0,1);$k.I('addi',5,20,-32*$p);$k.Imm(6,0);$k.R3('max',5,5,6);$k.Imm(6,32);$k.R3('min',5,5,6);$k.I('asl-i',5,5,2);$k.R2('vsetq2',0,5)
            # with no position at all vsetq2 would take every lane
            $k.Steps.Add(@{Op='vadd-w-nq';x=(16+$p);s=31;u=0});$k.I('addi',5,5,-1);$k.I('asr-i',5,5,31);$k.R2('vsplat',30,5);$k.R3('vand',30,30,31);$k.R3('vadd-w',(16+$p),(16+$p),30)
        }
        # the largest so far, and how far each is below it, in 2^-11 of an octave; the state's old largest too
        $k.R3('vmax-w',20,16,17);$k.R3('vmax-w',21,18,19);$k.R3('vmax-w',20,20,21);[RowKernels]::Fold($k,'vmax-w',20,21,4);$k.Store('vstore',20,18,128);$k.Load('load',4,18,128);$k.Load('load',5,17,0);$k.R3('max',21,4,5);$k.Store('store',21,17,0)
        $k.R3('sub',5,5,21);$k.R2('vsplat',22,5);$k.R2('vsplat',23,21);$k.Load('load',6,18,4);$k.R2('vsplat-h',30,6);$k.Imm(7,10)
        for([int]$p=0;$p -lt 4;$p++){$k.R3('vsub-w',(16+$p),(16+$p),23)}
        foreach($v in 16,17,18,19,22){$k.R3('vmpyo-w-h-rnd',$v,$v,30);$k.R3('vasr-w',$v,$v,7)}
        $k.R3('vsat-h-w',20,17,16);$k.R3('vsat-h-w',21,19,18);$k.R3('vsat-h-w',22,22,22)
        # 2^x / 2 in Q15 for x below 0. The chunk's own go in one 2^-11 lower, all alike; the old one as it is, and as nothing at all if it is 0.
        [VectorKernels]::PowerConstants($k,32767);$k.R3('vadd-h-sat',20,20,28);$k.R3('vadd-h-sat',21,21,28);$k.Imm(8,11);$k.Imm(10,4)
        foreach($v in 20,21,22){
            $k.R3('vasr-h',1,$v,8);$k.R3('vasl-h',2,$v,10);$k.R3('vxor',1,1,28);$k.R3('vand',2,2,30);$k.R3('vmin-h',1,1,29)
            $k.R3('vmpy-h-rnd-sat',0,2,24);$k.R3('vasr-hv',1,27,1);$k.R3('vadd-h-sat',0,0,25);$k.R3('vmpy-h-rnd-sat',0,0,2);$k.R3('vadd-h-sat',0,0,26);$k.R3('vmpy-h-rnd-sat',0,0,2);$k.R3('vadd-h-sat',0,0,27)
            $k.R3('vmpy-h-rnd-sat',$v,0,1);$k.R3('vadd-h-sat',$v,$v,$v)
        }
        # sums: old sum times what its largest lost, plus the chunk's
        $k.Imm(3,0x00010001L);$k.R3('vxor',0,0,0);$k.R3('vxor',1,1,1);$k.R3('vmpy-acc-ww-h-r',0,20,3);$k.R3('vmpy-acc-ww-h-r',0,21,3);$k.R3('vadd-w',0,0,1);[RowKernels]::Fold($k,'vadd-w',0,1,4);$k.Store('vstore',0,18,128);$k.Store('vstore',22,18,512)
        $k.Load('load',4,18,128);$k.R2('conv-w2sf',4,4);$k.Load('load',6,18,512);$k.I('asl-i',6,6,16);$k.I('lsr-i',6,6,16);$k.R2('conv-w2sf',6,6);$k.Float(7,0.000030517578125);$k.R3('sfmpy',6,6,7)
        $k.Float(7,1.0);$k.Imm(8,0);$k.Steps.Add(@{Op='eq';d=0;s=5;t=8});$k.Steps.Add(@{Op='jump-p';u=0;Label="$($Name)_same"});$k.Steps.Add(@{Op='addi';d=7;s=6;i=0});$k.Label('same')
        $k.Load('load',22,17,4);$k.R3('sfmpy',22,22,7);$k.R3('sfadd',23,22,4);$k.Store('store',23,17,4)
        # 1 over the new sum; the share of what was there, at most just under 1
        $k.I('addi',20,23,0);[RowKernels]::Root($k,21,20,15);$k.R3('sfmpy',21,21,21);$k.R3('sfmpy',22,22,21);$k.Imm(4,0x3F7FFFFF);$k.R3('min',22,22,4)
        [RowKernels]::Split($k,22,9,15);$k.Imm(4,31);$k.R3('min',9,9,4);$k.R2('vsplat',30,22)
        # shares u = p / sum in Q15: p times 15 bits of 2^15 / sum, rounded once
        $k.Float(4,16384.0);$k.R3('sfmpy',21,21,4);[RowKernels]::Split($k,21,8,15);$k.I('lsr-i',21,21,16);$k.R2('vsplat-h',29,21);$k.I('addi',8,8,14);$k.Imm(4,31);$k.R3('min',8,8,4);$k.I('addi',6,8,-1);$k.Imm(4,1);$k.R2('vsplat',28,4);$k.R3('vasl-w',28,28,6)
        for([int]$q=0;$q -lt 2;$q++){$k.R3('vmpy-ww-h-h',0,(20+$q),29);$k.R3('vadd-w',0,0,28);$k.R3('vadd-w',1,1,28);$k.R3('vasr-w',0,0,8);$k.R3('vasr-w',1,1,8);$k.R3('vsat-h-w',2,1,0);$k.Store('vstore',2,18,256+128*$q)}
        # the read: what was there by its share, and 128 positions' values by theirs
        $k.I('addi',17,17,128);for([int]$q=0;$q -lt 8;$q++){$k.Load('vload',16,17,128*$q);$k.Multiply((2*$q),16,30);$k.R3('vasr-w',(2*$q),(2*$q),9);$k.R3('vxor',(2*$q+1),(2*$q+1),(2*$q+1))}
        $k.I('addi',10,18,256);$k.Imm(11,64);$k.Loop(0,11,'pair');$k.Load('load',6,10,0);for([int]$q=0;$q -lt 8;$q++){$k.Load('vload',(16+$q),16,128*$q);$k.R3('vmpy-acc-ww-h-r',(2*$q),(16+$q),6)};$k.I('addi',16,16,1024);$k.I('addi',10,10,4);$k.Op('endloop0')
        for([int]$q=0;$q -lt 8;$q++){$k.R3('vadd-w',(2*$q),(2*$q),(2*$q+1));$k.Store('vstore',(2*$q),17,128*$q)}
        $k.Leave();return $k.Steps.ToArray()
    }
}
