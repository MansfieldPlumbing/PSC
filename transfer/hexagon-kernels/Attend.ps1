# A head's numbers straight from the matrix unit's sums in 16 bits (Halves.ps1): queries and keys with their norm and turn, values for the cache, and the gate on what was read. Four rows at a time, as the unit's vectors hold them. And the softmax between them, 16 rows at a time.
# What Heads.ps1's Align, Queries, GateRead, Soften and Mix and Pairs.ps1's Inputs4 do from whole numbers of 32 bits. Needs Rows.ps1, Sums.ps1 and Halves.ps1.
# r0 is always the unit's bytes for the first of the four rows: a tile is 32 outputs, 4,096 bytes, and a head of 256 numbers eight tiles. Rests: of an output's scale, in both halves of a word, 128 bytes a tile, as HalfKernels takes them.
class AttendKernels {
    # Each head of four rows over its root mean square, times gains, its first 64 numbers turned by the row's position, in the order of halves, int16
    # r1 = where they go   r2 = record: 0 heads; from one head to the next: 4 bytes in r0, 8 in r5, 12 in r1; 16 from row to row in r1; 20 float: twice the largest gain, times what 1 is to be there; 128 to 255 scratch
    # r3 = gains over the largest, Q15, four vectors   r4 = the four rows' angles, 256 bytes each, as HeadKernels.Queries has them   r5 = rests
    # A head's numbers may come in any unit. Its largest is never more than 16 times its root mean square, so everything fits if 16 times the largest gain, times what 1 is to be, does.
    static [hashtable[]] Asks([string]$Name){
        [StepList]$k=[StepList]::new($Name);$k.Enter();$k.Load('load',13,2,0);$k.Load('load',14,2,4);$k.Load('load',15,2,8);$k.Load('load',16,2,12);$k.Load('load',17,2,16);$k.Load('load',18,2,20)
        $k.Imm(6,0x80808080L);$k.R2('vsplat',31,6);for([int]$q=0;$q -lt 4;$q++){$k.Load('vload',(27+$q),3,128*$q)};$k.Imm(19,6);$k.I('addi',20,1,0);$k.I('addi',12,2,0);$k.Loop(1,13,'head');$k.I('addi',13,12,0)
        $k.I('addi',8,0,0);$k.Imm(9,16384);$k.R3('add',9,0,9);$k.R3('add',21,20,17);$k.R3('add',22,21,17);$k.R3('add',23,22,17);$k.Imm(6,-4);$k.Imm(7,-8);$k.Imm(1,64);$k.Imm(3,32);$k.Imm(2,16)
        [Weave]$w=[Weave]::WithLanes();[int[]]$row=[int[]]@(20,21,22,23);[int[]]$sum=[int[]]::new(2)
        for([int]$q=0;$q -lt 4;$q++){
            [int]$base=8+($q -shr 1);[int]$at=8192*($q -band 1)
            [int[]]$one=[HalfKernels]::Two($w,$base,$at,31,$w.Load(5,256*$q));[int[]]$two=[HalfKernels]::Two($w,$base,$at+4096,31,$w.Load(5,256*$q+128))
            for([int]$h=0;$h -lt 2;$h++){
                if($q){$w.More('vmpy-acc-ww-h-h',$sum[$h],$one[$h],$one[$h])}else{$sum[$h]=$w.R3('vmpy-ww-h-h',$one[$h],$one[$h])};$w.More('vmpy-acc-ww-h-h',$sum[$h],$two[$h],$two[$h])
                $w.Store($w.R3('vshuffe-h',$two[$h],$one[$h]),$row[$h],128*$q);$w.Store($w.R3('vshuffo-h',$two[$h],$one[$h]),$row[$h+2],128*$q)
            }
        }
        # a 64th of the squares' sums of rows 0, 2, 1 and 3, side by side
        [int[]]$part=[int[]]::new(4);for([int]$h=0;$h -lt 2;$h++){for([int]$i=0;$i -lt 2;$i++){$part[$h+2*$i]=$w.By('vlsr-uw',($sum[$h]+$i),19)}}
        [int[]]$both=[int[]]::new(2);for([int]$h=0;$h -lt 2;$h++){$both[$h]=[AttendKernels]::Beside($w,$part[$h+2],$part[$h],6)};[int]$all=[AttendKernels]::Beside($w,$both[1],$both[0],7)
        foreach($r in [int[]]@(1,3,2)){[int]$t=$w.New();$w.Add(@{Op='valign';d=$t;s=$all;t=$all;r=$r},$t,[int[]]@($all));$all=$w.R3('vadd-w',$all,$t)};$w.Store($all,13,128)
        [StepList]$made=[StepList]::new($Name);$w.Into($made,[VectorKernels]::Range(0,26));[SumKernels]::Reach($k,$made,@{8=0;9=0})
        # what each row is multiplied by: 15 bits m and places to the left, 0 or more. x = a 64th of the sum, so 2 / sqrt(x) is one over the root mean square. Four rows by turns
        [int[]]$x=[int[]]@(6,8,10,2);[int[]]$y=[int[]]@(7,9,11,1);[int[]]$t_=[int[]]@(24,25,26,27);$k.Imm(3,1);for([int]$n=0;$n -lt 4;$n++){$k.Load('load',$x[$n],13,128+4*$n)};for([int]$n=0;$n -lt 4;$n++){$k.R3('max',$x[$n],$x[$n],3)};for([int]$n=0;$n -lt 4;$n++){$k.R2('conv-w2sf',$x[$n],$x[$n])}
        for([int]$n=0;$n -lt 4;$n++){$k.Steps.Add(@{Op='sfinvsqrta';d=$y[$n];e=1;s=$x[$n]})};$k.Float(3,0.5);for([int]$n=0;$n -lt 4;$n++){$k.R3('sfmpy',$x[$n],$x[$n],3)};$k.Float(3,1.5)
        for([int]$turn=0;$turn -lt 2;$turn++){for([int]$n=0;$n -lt 4;$n++){$k.R3('sfmpy',$t_[$n],$y[$n],$y[$n])};for([int]$n=0;$n -lt 4;$n++){$k.R3('sfmpy',$t_[$n],$t_[$n],$x[$n])};for([int]$n=0;$n -lt 4;$n++){$k.R3('sfsub',$t_[$n],3,$t_[$n])};for([int]$n=0;$n -lt 4;$n++){$k.R3('sfmpy',$y[$n],$y[$n],$t_[$n])}}
        for([int]$n=0;$n -lt 4;$n++){$k.R3('sfmpy',$y[$n],$y[$n],18)};$k.Imm(3,0);for([int]$n=0;$n -lt 4;$n++){$k.I('lsr-i',$x[$n],$y[$n],23)};for([int]$n=0;$n -lt 4;$n++){$k.I('addi',$x[$n],$x[$n],-126)};for([int]$n=0;$n -lt 4;$n++){$k.R3('max',$x[$n],$x[$n],3)}
        $k.Imm(3,15);for([int]$n=0;$n -lt 4;$n++){$k.R3('sub',$t_[$n],3,$x[$n])};for([int]$n=0;$n -lt 4;$n++){$k.I('asl-i',$t_[$n],$t_[$n],23)};for([int]$n=0;$n -lt 4;$n++){$k.R3('add',$y[$n],$y[$n],$t_[$n])};for([int]$n=0;$n -lt 4;$n++){$k.R2('conv-sf2w-chop',$y[$n],$y[$n])}
        $k.Imm(3,32767);for([int]$n=0;$n -lt 4;$n++){$k.R3('min',$y[$n],$y[$n],3)};for([int]$n=0;$n -lt 4;$n++){$k.R2('vsplat-h',(23+$n),$y[$n])}
        # the rows once more, r20 to r23 in the order 0, 2, 1, 3
        $w=[Weave]::WithLanes()
        for([int]$n=0;$n -lt 4;$n++){
            [int]$r=(0,2,1,3)[$n];[int]$turned=-1
            for([int]$q=0;$q -lt 4;$q++){
                [int]$v=$w.R3('vmpy-h-rnd-sat',$w.By('vasl-h',$w.R3('vmpy-h-rnd-sat',$w.Load($row[$r],128*$q),(23+$n)),$x[$n]),(27+$q))
                if(!$q){[int]$other=$w.R3('vshuffe-h',$v,$w.R3('vshuffo-h',$v,$v));$v=$w.R3('vadd-h-sat',$w.R3('vmpy-h-rnd-sat',$v,$w.Load(4,256*$r)),$w.R3('vmpy-h-rnd-sat',$other,$w.Load(4,256*$r+128)))}
                $w.Store($v,$row[$r],128*$q)
            }
        }
        $w.Into($k,[VectorKernels]::Range(0,22))
        $k.R3('add',0,0,14);$k.R3('add',5,5,15);$k.R3('add',20,20,16);$k.Op('endloop1');$k.Leave();return $k.Steps.ToArray()
    }
    # Words of a and b by turns, or pairs of words, each vector's two halves added up: r{by} = -4 or -8
    hidden static [int] Beside([Weave]$w,[int]$b,[int]$a,[int]$by){[int]$d=$w.New();$w.Add(@{Op='vshuff';d=$d;s=$b;t=$a;r=$by},$d,[int[]]@($b,$a));return $w.R3('vadd-w',$d,($d+1))}
    # Four rows' values, each row times a number of its own, to 16 bits and into the cache's panels, where a row is an input and its numbers are outputs, as PairKernels.Inputs4. What doesn't fit is kept as the largest that does.
    # r1 = low bytes of the first head's outputs 0 to 31, 128 bytes; outputs 32 to 63 stand 1,024 further, 64 more 4,096, the high bytes 16,384   r2 = record: 0 heads, 4 bytes from head to head in r1, 8 to 15 what rows 0, 2, 1 and 3 are multiplied by,
    # 16 bits each, 16 the places to the right after that, 0 to 15   r5 = rests. The heads' tiles and rests stand one behind the other
    static [hashtable[]] Inputs([string]$Name){
        [StepList]$k=[StepList]::new($Name);$k.Enter();$k.Load('load',13,2,0);$k.Load('load',14,2,4);$k.Load('load',6,2,8);$k.Load('load',7,2,12);$k.R2('vsplat',29,6);$k.R2('vsplat',28,7);$k.Load('load',7,2,16)
        $k.Imm(6,0x80808080L);$k.R2('vsplat',31,6);$k.Imm(6,0x00800080);$k.R2('vsplat',30,6);$k.Imm(6,0x7F7F7F7F);$k.R2('vsplat',27,6);$k.Imm(15,16384);$k.Loop(1,13,'head')
        $k.R3('add',9,0,15);$k.I('addi',10,0,0);$k.I('addi',11,1,0);$k.R3('add',12,1,15);[Weave]$w=[Weave]::WithLanes()
        for([int]$t=0;$t -lt 8;$t++){
            [int]$base=10;if($t -gt 3){$base=9};[int[]]$two=[HalfKernels]::Two($w,$base,4096*($t -band 3),31,$w.Load(5,128*$t))
            for([int]$h=0;$h -lt 2;$h++){[int]$wide=$w.R3('vmpy-ww-h-h',$two[$h],(29-$h));[int]$d=$w.New();$w.Add(@{Op='vasr-h-ww-rnd-sat';d=$d;s=($wide+1);v=$wide;x=7},$d,[int[]]@(($wide+1),$wide));$two[$h]=$w.R3('vxor',$w.R3('vadd-h',$w.R3('vmin-h',$d,27),30),30)}
            [int]$to=4096*($t -shr 1)+1024*($t -band 1);$w.Store($w.R3('vshuffe-b',$two[1],$two[0]),11,$to);$w.Store($w.R3('vshuffo-b',$two[1],$two[0]),12,$to)
        }
        [StepList]$made=[StepList]::new($Name);$w.Into($made,[VectorKernels]::Range(0,26));[SumKernels]::Reach($k,$made,@{9=0;10=0;11=0;12=0})
        $k.R3('add',0,0,15);$k.R3('add',0,0,15);$k.I('addi',5,5,1024);$k.R3('add',1,1,14);$k.Op('endloop1');$k.Leave();return $k.Steps.ToArray()
    }
    # HalfKernels.SiluTable with another last piece: from 8 on tanh(t / 2) is taken as the middle between what it is there and 1, so that a share of all is never off by more than 1.7 / 10,000
    static [byte[]] GateTable(){
        [byte[]]$made=[HalfKernels]::SiluTable();[double]$a=[Math]::Tanh(31/8.0);[double]$m=[Math]::Tanh(31.5/8.0);[double]$b=(1.0+[Math]::Tanh(4.0))/2.0
        [int[]]$three=[int[]]@([int][Math]::Round(32767.0*$m),[int][Math]::Round(16384.0*($b-$a)),[int][Math]::Round(16384.0*($a+$b-2.0*$m)));for([int]$q=0;$q -lt 3;$q++){$made[128*$q+124]=[byte]($three[$q] -band 255);$made[128*$q+125]=[byte](($three[$q] -shr 8) -band 255)}
        return $made
    }
    # e = signs r / (1 + exp(-g)): four rows of what one head has read, int32, by the sigmoid of its gate, g in 16 bits from the unit. (1 + tanh(g / 2)) / 2, tanh as in HalfKernels.Silu
    # r1 = r of the first row, 1,024 bytes   r2 = GateTable   r3 = e of the first row   r4 = 32,767 or -32,767 in both halves of each output's word, 1,024 bytes   r5 = rests   r6 = bytes from row to row in r   r7 = in e   r8 = what HalfKernels.Units writes
    static [hashtable[]] Gates([string]$Name){
        [StepList]$k=[StepList]::new($Name);$k.Enter();$k.I('addi',16,6,0);$k.I('addi',17,7,0);$k.Load('load-d',14,8,0);$k.Load('load',6,8,8);$k.Load('load',7,8,12);$k.R2('vsplat',26,14);$k.R2('vsplat',25,15)
        $k.Imm(9,0x80808080L);$k.R2('vsplat',31,9);for([int]$q=0;$q -lt 3;$q++){$k.Load('vload',(28+$q),2,128*$q)};$k.Imm(9,8191);$k.R2('vsplat-h',27,9);$k.Imm(18,15);$k.Imm(19,16)
        $k.R3('add',10,1,16);$k.R3('add',11,10,16);$k.R3('add',12,11,16);$k.R3('add',13,3,17);$k.R3('add',20,13,17);$k.R3('add',21,20,17);$k.I('addi',8,0,0);$k.Imm(9,16384);$k.R3('add',9,0,9);$k.Imm(0,0);$k.Imm(2,1)
        [int[]]$from=[int[]]@(1,10,11,12);[int[]]$to=[int[]]@(3,13,20,21);[hashtable]$stands=@{8=0;9=0}
        # two tiles by turns, the oldest step first: by the longest chain first there are no registers for two
        for([int]$each=0;$each -lt 8;$each+=2){
            [Weave]$w=[Weave]::WithLanes();$w.Longest=$false
            for([int]$t=$each;$t -lt $each+2;$t++){
                [int]$base=8+($t -shr 2);[int[]]$g=[HalfKernels]::Two($w,$base,4096*($t -band 3),31,$w.Load(5,128*$t));[int[]]$at=[int[]]::new(2);[int]$sign=$w.Load(4,128*$t)
                for([int]$h=0;$h -lt 2;$h++){[int]$wide=$w.R3('vmpy-ww-h-h',$w.R3('vabs-h-sat',$g[$h],0),(26-$h));$at[$h]=$w.New();$w.Add(@{Op='vasr-h-ww-rnd-sat';d=$at[$h];s=($wide+1);v=$wide;x=(6+$h)},$at[$h],[int[]]@(($wide+1),$wide));$at[$h]=$w.R3('vmin-h',$at[$h],27)}
                [int]$piece=$w.R3('vshuffo-b',$at[1],$at[0]);[int[]]$tanh=[int[]]::new(2);[int[]]$f=[int[]]::new(2);for([int]$h=0;$h -lt 2;$h++){$f[$h]=$w.R3('vxor',$w.R3('vshuffe-b',$at[$h],31),31)}
                # from the last of the three tables to the first, so that no pair of registers waits long
                for([int]$q=2;$q -ge 0;$q--){
                    [int]$look=$w.New();$w.Add(@{Op='vlut16';d=$look;s=$piece;v=(28+$q);x=0},$look,[int[]]@($piece));$w.Add(@{Op='vlut16-or';d=$look;s=$piece;v=(28+$q);x=2},$look,[int[]]@($look,$piece))
                    for([int]$h=0;$h -lt 2;$h++){if($q -eq 2){$tanh[$h]=$look+$h}else{$tanh[$h]=$w.R3(($q ? 'vadd-h' : 'vadd-h-sat'),($look+$h),$w.R3('vmpy-h-rnd-sat',$f[$h],$tanh[$h]))}}
                }
                for([int]$h=0;$h -lt 2;$h++){
                    # the sign that the gate and the output give together; half of a number in Q15 is its upper half in Q31
                    [int]$minus=$w.By('vasr-h',$w.R3('vxor',$g[$h],$sign),18);[int]$share=$w.R3('vavg-h-rnd',$w.R3('vsub-h',$w.R3('vxor',$tanh[$h],$minus),$minus),$sign)
                    $w.Store($w.R3('vmpyo-w-h-rnd',$w.Load($from[$h],128*$t),$w.By('vasl-w',$share,19)),$to[$h],128*$t);$w.Store($w.R3('vmpyo-w-h-rnd',$w.Load($from[$h+2],128*$t),$share),$to[$h+2],128*$t)
                }
            }
            [StepList]$made=[StepList]::new($Name);$w.Into($made,[VectorKernels]::Range(0,24));[SumKernels]::Reach($k,$made,$stands)
        }
        $k.Leave();return $k.Steps.ToArray()
    }
    hidden static [int[]] Turn([Weave]$w,[int]$b,[int]$a,[int]$by){[int]$d=$w.New();$w.Add(@{Op='vshuff';d=$d;s=$b;t=$a;r=$by},$d,[int[]]@($b,$a));return [int[]]@($d,($d+1))}
    # four rows' vectors to one in which word i is of row i % 4, by $op, max or add: eight parts of each. r4 = -4, r5 = -8
    hidden static [int] Four([Weave]$w,[string]$op,[int[]]$v){
        [int[]]$a=[AttendKernels]::Turn($w,$v[1],$v[0],4);[int[]]$b=[AttendKernels]::Turn($w,$v[3],$v[2],4);[int]$x=$w.R3($op,$a[0],$a[1]);[int]$y=$w.R3($op,$b[0],$b[1]);[int[]]$c=[AttendKernels]::Turn($w,$y,$x,5);return $w.R3($op,$c[0],$c[1])
    }
    # four such to one in which word i is of row i % 16, twice. r6 = -16, r7 = -32, r0 = 64
    hidden static [int] Sixteen([Weave]$w,[string]$op,[int[]]$v){
        [int[]]$a=[AttendKernels]::Turn($w,$v[1],$v[0],6);[int[]]$b=[AttendKernels]::Turn($w,$v[3],$v[2],6);[int]$x=$w.R3($op,$a[0],$a[1]);[int]$y=$w.R3($op,$b[0],$b[1]);[int[]]$c=[AttendKernels]::Turn($w,$y,$x,7);[int]$all=$w.R3($op,$c[0],$c[1])
        [int]$t=$w.New();$w.Add(@{Op='valign';d=$t;s=$all;t=$all;r=0},$t,[int[]]@($all));return $w.R3($op,$all,$t)
    }
    # 2^(-y) in Q15, y in 1,024ths and never below 0, 16 bits: a straight shift times 1 - 0.6914 f + 0.2308 f^2 - 0.0394 f^3, off by at most 0.00014 of itself. v24 to v27, v29 and v30 as Curve leaves them, r9 = 10, r10 = 5
    hidden static [int] Power([Weave]$w,[int]$y){
        [int]$down=$w.R3('vmin-h',$w.By('vasr-h',$y,9),29);[int]$f=$w.R3('vand',$w.By('vasl-h',$y,10),30)
        [int]$p=$w.R3('vadd-h-sat',$w.R3('vmpy-h-rnd-sat',$f,24),25);$p=$w.R3('vadd-h-sat',$w.R3('vmpy-h-rnd-sat',$p,$f),26);$p=$w.R3('vadd-h-sat',$w.R3('vmpy-h-rnd-sat',$p,$f),27)
        [int]$by=$w.New();$w.Add(@{Op='vasr-hv';d=$by;s=27;t=$down},$by,[int[]]@($down));return $w.R3('vmpy-h-rnd-sat',$p,$by)
    }
    hidden static [void] Curve([StepList]$k){[int[]]$c=@(-1290,7563,-22657,32767,0,15,32767);for([int]$n=0;$n -lt 7;$n++){if($n -ne 4){$k.Imm(6,$c[$n]);$k.R2('vsplat-h',(24+$n),6)}}}
    # Shares of softmax for 16 rows by a chunk of 128 positions, added to what the chunks before gave: what Heads.ps1's Soften does for one row, and nearly all of it side by side.
    # r0 = 16 rows of 128 scores, int32, overwritten if $Seen   r1 = their shares, Q15, in the order of halves   r2 = record: 4 as Look's; $Seen: 0 how many positions of the chunk the first row sees, each next row one more; 128 to 1,151 scratch
    # r3 = state, 384 bytes for the 16 rows, word i of row i % 16: the largest scores, before the first chunk -2^30; the sums of powers, Q15, before it 0; then what Reads needs, the share of what was there, Q31
    # Scores must stay below 2^29, positions below 65,536.
    static [hashtable[]] Soften([string]$Name,[bool]$Seen){
        [StepList]$k=[StepList]::new($Name);$k.Enter();for([int]$r=0;$r -lt 4;$r++){$k.I('addi',(@(27,24,25,26)[$r]),$r,0)};$k.Imm(0,64);$k.Imm(1,-1);$k.Imm(3,11);$k.Imm(4,-4);$k.Imm(5,-8);$k.Imm(7,-32);$k.Imm(9,10);$k.Imm(10,5);$k.Load('load',11,25,4)
        if($Seen){
            # how far each of 32 positions is from the first that the row doesn't see, below 0 where it is seen
            $k.Load('load',12,25,0);for([int]$i=0;$i -lt 32;$i++){$k.Imm(13,$i);$k.R3('sub',13,13,12);$k.Store('store',13,25,128+4*$i)};$k.Load('vload',20,25,128)
            $k.Imm(13,32);$k.R2('vsplat',24,13);for([int]$p=1;$p -lt 4;$p++){$k.R3('vadd-w',(20+$p),(19+$p),24)};$k.Imm(13,-1073741824);$k.R2('vsplat',25,13);$k.Imm(13,-1);$k.R2('vsplat',26,13);$k.Imm(13,-4);$k.R2('vsplat',27,13);$k.Imm(13,31)
        }
        # the largest of each row, a vector for four rows
        $k.I('addi',16,27,0);$k.I('addi',17,25,640);$k.Imm(14,4);$k.Loop(0,14,'top');$k.I('addi',18,16,1024);[Weave]$w=[Weave]::WithLanes();$w.Longest=$false;[int[]]$tops=[int[]]::new(4);[int[]]$far=[int[]]@(20,21,22,23)
        for([int]$r=0;$r -lt 4;$r++){
            [int[]]$s=[int[]]::new(4);[int]$at=16+2*($r -shr 1);[int]$on=512*($r -band 1)
            for([int]$p=0;$p -lt 4;$p++){
                $s[$p]=$w.Load($at,$on+128*$p)
                if($Seen){if($r){$far[$p]=$w.R3('vadd-w',$far[$p],26)};$s[$p]=$w.R3('vadd-w',$s[$p],$w.R3('vand',$w.R3('vxor',$w.By('vasr-w',$far[$p],13),26),25));$w.Store($s[$p],$at,$on+128*$p)}
            }
            $tops[$r]=$w.R3('vmax-w',$w.R3('vmax-w',$s[0],$s[1]),$w.R3('vmax-w',$s[2],$s[3]))
        }
        $w.Store([AttendKernels]::Four($w,'vmax-w',$tops),17,0);$w.Into($k,[int[]]@(0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,28,29,30,31));if($Seen){for([int]$p=0;$p -lt 4;$p++){$k.R3('vadd-w',(20+$p),(20+$p),27)}}
        $k.I('addi',16,16,2048);$k.I('addi',17,17,128);$k.Op('endloop0')
        # with what was there: the new largest, each byte twice for look-ups, and what the old sums are worth now
        [AttendKernels]::Curve($k);$k.R2('vsplat-h',31,11);$k.Imm(6,-16);$k.Imm(14,2);$k.R2('vsplat-h',23,14);$w=[Weave]::WithLanes()
        [int]$old=$w.Load(26,0);[int]$top=$w.R3('vmax-w',$old,[AttendKernels]::Sixteen($w,'vmax-w',[int[]]@($w.Load(25,640),$w.Load(25,768),$w.Load(25,896),$w.Load(17,-128))));$w.Store($top,26,0);$w.Store([AttendKernels]::Turn($w,$top,$top,1)[0],25,128)
        # what is as large as before must stay so, chunk after chunk
        [int]$left=[AttendKernels]::Power($w,[AttendKernels]::Less($w,$old,$top,$old,$top));$w.Store($w.R3('vmpyo-w-h-rnd',$w.Load(26,128),$w.R3('vadd-h-sat',$left,$w.R3('vmpy-h-rnd-sat',$left,23))),26,128);$w.Into($k,[VectorKernels]::Range(0,22))
        # powers and their sums, four rows at a time. v19 to v22 say which of 16 words a look-up takes, r2 in which half of them
        $k.Load('vload',23,25,128);$k.R3('vxor',18,18,18);$k.Imm(20,0x03020100);$k.Imm(21,0x04040404);for([int]$r=0;$r -lt 4;$r++){$k.R2('vsplat',(19+$r),20);$k.R3('add',20,20,21)}
        $k.I('addi',16,27,0);$k.I('addi',17,25,640);$k.I('addi',19,24,0);$k.Imm(20,0);$k.Imm(21,0x10101010);$k.Imm(14,4);$k.Loop(0,14,'power');$k.I('addi',18,16,1024);$k.I('lsr-i',2,20,1)
        $w=[Weave]::WithLanes();[int[]]$sums=[int[]]::new(4)
        for([int]$r=0;$r -lt 4;$r++){
            [int]$m=$w.Look((19+$r),23,2);[int[]]$q=[int[]]::new(2);[int]$at=16+2*($r -shr 1);[int]$on=512*($r -band 1)
            for([int]$h=0;$h -lt 2;$h++){$q[$h]=[AttendKernels]::Power($w,[AttendKernels]::Less($w,$w.Load($at,$on+256*$h),$m,$w.Load($at,$on+256*$h+128),$m));$w.Store($q[$h],19,256*$r+128*$h)}
            [int]$two=$w.R3('vadd-h',$q[0],$q[1]);$sums[$r]=$w.R3('vadd-w',$w.R3('vshuffe-h',18,$two),$w.R3('vshuffo-h',18,$two))
        }
        $w.Store([AttendKernels]::Four($w,'vadd-w',$sums),17,0);$w.Into($k,[VectorKernels]::Range(0,17));$k.R2('vsplat',0,21);for([int]$r=0;$r -lt 4;$r++){$k.R3('vadd-w',(19+$r),(19+$r),0)}
        $k.I('addi',16,16,2048);$k.I('addi',17,17,128);$k.I('addi',19,19,1024);$k.I('addi',20,20,1);$k.Op('endloop0')
        # 1 over the sums, for all 16 rows at once: places z that bring a sum to 2^30 and more, then q = 2^61 / (sum 2^z) in Q31, by Newton from a straight line. A share is a power times q / 2^16 times 2^z / 2^15
        $k.Imm(12,1);$k.R2('vsplat',31,12);$k.Imm(12,32768);$k.R2('vsplat',30,12);$k.Imm(12,0x7FFFFFFF);$k.R2('vsplat',29,12);$k.Imm(12,-1165834500);$k.R2('vsplat',28,12);$k.Imm(12,0x3FFFFFFF);$k.R2('vsplat',27,12);$k.Imm(12,32767);$k.R2('vsplat',26,12);$k.Imm(20,16)
        for([int]$n=0;$n -lt 4;$n++){$k.Imm((9+$n),@(23,27,29,30)[$n]);if($n -lt 3){$k.Imm((21+$n),(3-$n))}}
        $w=[Weave]::WithLanes();[int]$was=$w.Load(26,128);[int]$sum=$w.R3('vadd-w',$was,[AttendKernels]::Sixteen($w,'vadd-w',[int[]]@($w.Load(25,640),$w.Load(25,768),$w.Load(25,896),$w.Load(17,-128))));$w.Store($sum,26,128);$sum=$w.R3('vmax-w',$sum,30);[int]$z=-1
        for([int]$n=0;$n -lt 4;$n++){
            [int]$free=$w.R3('vsub-w',31,$w.R3('vmin-w',$w.By('vasr-w',$sum,(9+$n)),31));if($n -lt 3){$free=$w.By('vasl-w',$free,(21+$n))}
            $sum=$w.R3('vasl-wv',$sum,$free);if($n){$z=$w.R3('vadd-w',$z,$free)}else{$z=$free}
        }
        [int]$over=$w.R3('vsub-w',28,$sum);for([int]$n=0;$n -lt 2;$n++){$over=$w.R3('vmpyo-w-h-rnd',$w.R3('vsub-w',29,$w.R3('vmpyo-w-h-rnd',$sum,$over)),$over);$over=$w.R3('vadd-w',$over,$over)}
        [int]$share=$w.R3('vmin-w',$w.R3('vmpyo-w-h-rnd',$w.R3('vasl-wv',$was,$z),$over),27);$w.Store($w.R3('vadd-w',$share,$share),26,256)
        [int]$by=$w.R3('vshuffo-h',$w.By('vasl-w',$w.R3('vmin-w',$w.R3('vasl-wv',31,$z),26),20),$over);$w.Store([AttendKernels]::Turn($w,$by,$by,1)[0],25,128);$w.Into($k,[VectorKernels]::Range(0,25))
        # powers to shares. v24 to v27 look up q, v28 to v31 the rest
        $k.Load('vload',23,25,128);$k.Imm(20,0x01000100);$k.Imm(21,0x02020202);for([int]$r=0;$r -lt 8;$r++){$k.R2('vsplat',(24+($r -shr 1)+4*($r -band 1)),20);$k.R3('add',20,20,21)}
        $k.I('addi',19,24,0);$k.Imm(20,0);$k.Imm(21,0x10101010);$k.Imm(14,4);$k.Loop(0,14,'share');$k.I('lsr-i',2,20,1);$w=[Weave]::WithLanes()
        for([int]$r=0;$r -lt 4;$r++){[int]$one=$w.Look((24+$r),23,2);[int]$rest=$w.Look((28+$r),23,2);for([int]$h=0;$h -lt 2;$h++){$w.Store($w.R3('vmpy-h-rnd-sat',$w.R3('vmpy-h-rnd-sat',$w.Load(19,256*$r+128*$h),$one),$rest),19,256*$r+128*$h)}}
        $w.Into($k,[VectorKernels]::Range(0,22));$k.R2('vsplat',0,21);for([int]$r=24;$r -lt 32;$r++){$k.R3('vadd-w',$r,$r,0)};$k.I('addi',19,19,1024);$k.I('addi',20,20,1);$k.Op('endloop0')
        $k.Leave();return $k.Steps.ToArray()
    }
    # What the shares read: PairKernels.Join's sums, and the reads of the chunks before times what Soften left of them. Four rows at a time.
    # r0 to r6 as for Join, r1 the first row's read, which stays there   r7 = Soften's state, 256 bytes on, its first row's word
    static [hashtable[]] Reads([string]$Name){
        [StepList]$k=[StepList]::new($Name);$k.Enter();$k.R3('vxor',31,31,31);$k.Loop(1,5,'rows');for([int]$r=0;$r -lt 4;$r++){$k.Load('load',(8+$r),7,4*$r)};for([int]$r=0;$r -lt 4;$r++){$k.R2('vsplat',(27+$r),(8+$r))}
        $k.I('addi',16,0,0);$k.I('addi',17,3,0);$k.I('addi',12,1,0);$k.R3('add',13,12,2);$k.R3('add',14,13,2);$k.R3('add',15,14,2);$k.R3('add',1,15,2);$k.Loop(0,4,'outputs')
        [Weave]$w=[Weave]::WithLanes();[int]$add=$w.Load(17,0);[int[]]$p=[int[]]::new(8)
        # bytes 0 and 1, and bytes 0 of the middle sum one place higher, may carry; all above them may wrap
        for([int]$odd=0;$odd -lt 2;$odd++){
            [string]$op='vshuffe-b';if($odd){$op='vshuffo-b'}else{for([int]$n=0;$n -lt 8;$n++){$p[$n]=$w.Load((18+$n),0)}}
            [int]$low=$w.R3($op,$p[1],$p[0]);[int]$next=$w.R3($op,$p[3],31);[int]$high=$w.R3('vadd-h',$w.R3('vadd-h',$w.R3($op,31,$p[2]),$w.R3($op,$p[5],$p[4])),$w.R3($op,$p[7],$p[6]))
            for([int]$late=0;$late -lt 2;$late++){
                [string]$half='vshuffe-h';if($late){$half='vshuffo-h'};[int]$row=$odd+2*$late
                [int]$sum=$w.R3('vadd-w',$w.R3('vadd-w',$w.R3($half,31,$low),$w.R3($half,31,$next)),$w.R3($half,$high,31))
                $w.Store($w.R3('vadd-w',$w.R3('vadd-w',$sum,$add),$w.R3('vmpyo-w-h-rnd',$w.Load((12+$row),0),(27+$row))),(12+$row),0)
            }
        }
        for([int]$n=0;$n -lt 8;$n++){$k.I('addi',(18+$n),16,2048*$n)};
        $w.Into($k,[VectorKernels]::Range(0,26));for([int]$r=12;$r -lt 16;$r++){$k.I('addi',$r,$r,128)};$k.I('addi',16,16,16384);$k.R3('add',17,17,6);$k.Op('endloop0');$k.I('addi',0,0,128);$k.I('addi',7,7,16);$k.Op('endloop1');$k.Leave()
        return $k.Steps.ToArray()
    }
    # y for Power: how far scores a and b are below their rows' largest, in 1,024ths of an octave. r3 = 11, v31 = the record's word
    hidden static [int] Less([Weave]$w,[int]$a,[int]$of,[int]$b,[int]$than){
        [int]$low=$w.R3('vsub-w',$of,$a);[int]$high=$low;if($b -ne $a){$high=$w.R3('vsub-w',$than,$b)};[int]$x=$w.New();$w.Add(@{Op='vasr-h-ww-rnd-sat';d=$x;s=$high;v=$low;x=3},$x,[int[]]@($high,$low));return $w.R3('vmpy-h-rnd-sat',$x,31)
    }
}
