# Numbers by numbers on the matrix unit: rows of int16 times columns of int16, neither of them known before, as scores and reads of attention and the steps of a recurrence need it. Exact, modulo 2^32.
# Needs PSC's HexagonExecution faculty (StepList, Weave), Rows.ps1 and Kernels.ps1.
#
# The unit multiplies unsigned bytes of 64 rows by signed bytes, and adds up 32 inputs at a time. So a number goes in as two bytes:
#   of a row      q + 128 = 256 (a - 128) + b      a and b from 0 to 255, a's tiles ActPlane bytes behind b's
#   of a column   v = 256 h + l                    h and l from -128 to 127, h's panels WeightPlane bytes behind l's; v at most 32,639
# and  sum q v = 65,536 sum a h + 256 sum (a l + b h) + sum b l - 32,896 sum v.  Three sums of the unit's for one of int32, and eight tiles of bytes: each whole, so nothing is rounded.
# Numbers that are never below 0, as a softmax' shares, go in as their own two bytes, and then the last term falls away.
#
#   Tile of a row's bytes    row r of 64, input i of 32: byte 128 (r / 4) + 4 i + r % 4
#   Panel of a column's      input i of 32, output o of 64: byte 1,024 (o / 32) + 128 (i / 4) + 4 (o % 32) + i % 4
#   Inputs                   number n of a vector of 64 int16 is input n / 2 of block 2 v + n % 2, so that whole vectors are split without a permutation
# A row's numbers can have 24 bits instead: three bytes, q + 8,421,504 = 65,536 c + 256 a + b, q at most 8,355,711. Then 65,536 sum c l + 16,777,216 sum c h come on top; the first shares a sum of the unit's with
# sum a h, the second is one more, of which only the lowest byte counts: nine tiles (Quads24, and Less, Product and Join with $Long).
# Each step for the vector unit works on 4 rows or 32 outputs, so threads can share the rows.
class PairKernels {
    # Column tables of the unit's: bytes 0, 1 and 2 of a sum, and byte 2 of the sum plus 2^23, which makes it a number without a sign. 1,024 bytes.
    static [byte[]] Columns(){
        [byte[]]$made=[byte[]]::new(1024)
        for([int]$n=0;$n -lt 4;$n++){[int]$e=@(24,16,8,8)[$n];for([int]$c=0;$c -lt 32;$c++){[BitConverter]::GetBytes([uint32]($e -shl 10)).CopyTo($made,256*$n+4*$c);if($n -eq 3){[BitConverter]::GetBytes([int]8388608).CopyTo($made,256*$n+128+4*$c)}}}
        return $made
    }
    # Four rows of int16 to bytes, two planes: what a tile of rows takes, and a panel's four inputs where a row is an input.
    # r0 = the first row   r1 = bytes from row to row   r2 = low bytes of block 0, 128 bytes; the next block stands 2,048 further   r3 = bytes from the low plane to the high one   r4 = vectors of 64 in a row
    # r5 = sets of four rows, 128 bytes further each   r6 = what is added to each pair of numbers   r7 = what they are xored with then
    # Rows: 0x00800080 and 0x80008000. Columns: 0x00800080 and 0x00800080. Numbers of 0 or more: 0 and 0.
    static [hashtable[]] Quads([string]$Name){
        [StepList]$k=[StepList]::new($Name);$k.Enter();$k.R2('vsplat',30,6);$k.R2('vsplat',31,7);$k.Loop(1,5,'set')
        $k.I('addi',10,0,0);$k.R3('add',11,10,1);$k.R3('add',12,11,1);$k.R3('add',13,12,1);$k.I('addi',14,2,0);$k.R3('add',15,2,3);$k.I('addi',16,14,2048);$k.I('addi',17,15,2048);$k.R3('add',0,13,1);$k.Loop(0,4,'vector')
        [Weave]$w=[Weave]::new();[int[]]$x=[int[]]::new(4)
        for([int]$r=0;$r -lt 4;$r++){$x[$r]=$w.R3('vxor',$w.R3('vadd-h',$w.Load((10+$r),0),30),31)}
        foreach($op in [string[]]@('e','o')){[int]$at=14+[int]($op -ceq 'o');[int]$one=$w.R3("vshuff$op-b",$x[1],$x[0]);[int]$two=$w.R3("vshuff$op-b",$x[3],$x[2]);$w.Store($w.R3('vshuffe-h',$two,$one),$at,0);$w.Store($w.R3('vshuffo-h',$two,$one),($at+2),0)}
        $w.Into($k,[VectorKernels]::Range(0,29));for([int]$r=10;$r -lt 14;$r++){$k.I('addi',$r,$r,128)};for([int]$r=14;$r -lt 18;$r++){$k.I('addi',$r,$r,4096)};$k.Op('endloop0');$k.I('addi',2,2,128);$k.Op('endloop1');$k.Leave()
        return $k.Steps.ToArray()
    }
    # Four rows of int32 that need no more than 24 bits to bytes, three planes. The same order of the inputs as Quads has for int16.
    # r0 = the first row   r1 = bytes from row to row   r2 = low bytes of block 0; the next block stands 2,048 further   r3 = bytes from a plane to the next higher one   r4 = sets of 64 numbers in a row   r5 = sets of four rows, 128 bytes further each
    static [hashtable[]] Quads24([string]$Name){
        [StepList]$k=[StepList]::new($Name);$k.Enter();$k.Imm(6,0x00808080);$k.R2('vsplat',31,6);$k.Loop(1,5,'set')
        $k.I('addi',10,0,0);$k.R3('add',11,10,1);$k.R3('add',12,11,1);$k.R3('add',13,12,1);$k.I('addi',14,2,0);$k.R3('add',15,2,3);$k.R3('add',16,15,3);$k.I('addi',17,14,2048);$k.I('addi',18,15,2048);$k.I('addi',19,16,2048);$k.R3('add',0,13,1);$k.Loop(0,4,'vector')
        [Weave]$w=[Weave]::new();[int[]]$low=[int[]]::new(4);[int[]]$high=[int[]]::new(4)
        for([int]$r=0;$r -lt 4;$r++){
            [int]$first=$w.R3('vadd-w',$w.Load((10+$r),0),31);[int]$second=$w.R3('vadd-w',$w.Load((10+$r),128),31)
            $low[$r]=[PairKernels]::Deal($w,$w.R3('vshuffe-h',$second,$first));$high[$r]=[PairKernels]::Deal($w,$w.R3('vshuffo-h',$second,$first))
        }
        for([int]$plane=0;$plane -lt 3;$plane++){
            [int[]]$x=$low;[string]$op='vshuffe-b';if($plane -eq 1){$op='vshuffo-b'};if($plane -eq 2){$x=$high}
            [int]$one=$w.R3($op,$x[1],$x[0]);[int]$two=$w.R3($op,$x[3],$x[2]);$w.Store($w.R3('vshuffe-h',$two,$one),(14+$plane),0);$w.Store($w.R3('vshuffo-h',$two,$one),(17+$plane),0)
        }
        $w.Into($k,[VectorKernels]::Range(0,30));for([int]$r=10;$r -lt 14;$r++){$k.I('addi',$r,$r,256)};for([int]$r=14;$r -lt 20;$r++){$k.I('addi',$r,$r,4096)};$k.Op('endloop0');$k.I('addi',2,2,128);$k.Op('endloop1');$k.Leave()
        return $k.Steps.ToArray()
    }
    static [int] Deal([Weave]$w,[int]$a){[int]$d=$w.New();$w.Add(@{Op='vdeal-h';d=$d;s=$a},$d,[int[]]@($a));return $d}
    # 32 columns that lie as rows of 256 int16, as half a panel for each block of 32 inputs. First as HeadKernels.KeepKeys: 32 rows of 128 words become 128 vectors; then four of these to two blocks' bytes.
    # r0 = the first column's numbers, overwritten   r1 = low bytes of block 0, 1,024 bytes; the next block stands 2,048 further   r2 = bytes from one column's numbers to the next   r3 = bytes from the low plane to the high one
    static [hashtable[]] Columns32([string]$Name){
        [StepList]$k=[StepList]::new($Name);$k.Enter();$k.I('addi',8,0,0);$k.I('addi',9,1,0);$k.I('addi',10,2,0);$k.I('addi',18,3,0);$k.Imm(19,0x00800080);for([int]$s=0;$s -lt 5;$s++){$k.Imm((3+$s),(4 -shl $s))};$k.I('asl-i',16,10,4);$k.Imm(11,4);$k.Loop(1,11,'block');$k.I('addi',12,8,0)
        for([int]$half=0;$half -lt 2;$half++){
            [int[]]$at=[int[]]::new(16);$k.R2('vsplat',28,19);$k.I('addi',13,12,0);for([int]$n=0;$n -lt 16;$n++){$at[$n]=$n;$k.Load('vload',$n,12,0);$k.R3('add',12,12,10)}
            for([int]$n=0;$n -lt 16;$n++){$k.R3('vadd-h',$n,$n,28);$k.R3('vxor',$n,$n,28)}
            for([int]$s=0;$s -lt 4;$s++){
                [int]$to=16*(1-($s -band 1));[int[]]$made=[int[]]::new(16)
                for([int]$n=0;$n -lt 16;$n++){if($n -band (1 -shl $s)){continue};[int]$m=$n+(1 -shl $s);$k.Shuffle($to,$at[$m],$at[$n],(3+$s));$made[$n]=$to;$made[$m]=$to+1;$to+=2}
                $at=$made
            }
            for([int]$n=0;$n -lt 16;$n++){$k.Store('vstore',$at[$n],13,0);$k.R3('add',13,13,10)}
        }
        $k.I('addi',12,8,0);$k.R3('add',13,8,16);$k.R3('add',17,9,18);$k.Imm(11,4);$k.Loop(0,11,'join')
        for([int]$n=0;$n -lt 4;$n++){$k.Load('vload',0,12,0);$k.Load('vload',1,13,0);$k.Shuffle((2+2*$n),1,0,7);foreach($r in [int[]]@(12,13)){$k.R3('add',$r,$r,10)}}
        # words 4 j to 4 j + 3 of the 32 stand in v2, v4, v6, v8, and those 16 further in v3, v5, v7, v9
        for([int]$part=0;$part -lt 2;$part++){foreach($op in [string[]]@('e','o')){
            $k.R3("vshuff$op-b",10,(4+$part),(2+$part));$k.R3("vshuff$op-b",11,(8+$part),(6+$part));$k.R3('vshuffe-h',12,11,10);$k.R3('vshuffo-h',13,11,10);[int]$to=9;if($op -ceq 'o'){$to=17}
            $k.Store('vstore',12,$to,(512*$part));$k.I('addi',14,$to,2048);$k.Store('vstore',13,14,(512*$part))}}
        foreach($r in [int[]]@(9,17)){$k.I('addi',$r,$r,128)};$k.Op('endloop0')
        $k.I('addi',9,9,3584);$k.I('addi',8,8,128);$k.Op('endloop1');$k.Leave();return $k.Steps.ToArray()
    }
    # Four rows of int32 in one unit, each times a number of its row, to int16 and into panels where a row is an input and its numbers are outputs.
    # r0 = the first row   r1 = bytes from row to row   r2 = low bytes of outputs 0 to 31, 128 bytes; outputs 32 to 63 stand 1,024 further, 64 more 4,096   r3 = bytes from the low plane to the high one   r4 = sets of 64 outputs   r5 = four floats below 1
    static [hashtable[]] Inputs4([string]$Name){
        [StepList]$k=[StepList]::new($Name);$k.Enter();for([int]$r=0;$r -lt 4;$r++){$k.Load('load',16,5,4*$r);[RowKernels]::Split($k,16,(20+$r),17);$k.R2('vsplat',(20+$r),16);$k.Imm(17,1);$k.R2('vsplat',(24+$r),17);$k.R3('vasl-w',(24+$r),(24+$r),(20+$r));$k.R3('vlsr-uw',(24+$r),(24+$r),17)}
        $k.Imm(6,0x7F7F7F7F);$k.R2('vsplat',28,6);$k.Imm(6,0x00800080);$k.R2('vsplat',29,6);$k.I('addi',10,0,0);$k.R3('add',11,10,1);$k.R3('add',12,11,1);$k.R3('add',13,12,1);$k.I('addi',14,2,0);$k.R3('add',15,2,3);$k.Loop(0,4,'set')
        for([int]$half=0;$half -lt 2;$half++){
            for([int]$r=0;$r -lt 4;$r++){$k.Load('vload',(4+$r),(10+$r),128*$half);$k.Multiply($r,(4+$r),(20+$r));$k.R3('vadd-w',$r,$r,(24+$r));$k.R3('vasr-w',$r,$r,(20+$r))}
            for([int]$r=0;$r -lt 2;$r++){$k.R3('vsat-h-w',(8+$r),(2+$r),$r);$k.R3('vmin-h',(8+$r),(8+$r),28);$k.R3('vadd-h',(8+$r),(8+$r),29);$k.R3('vxor',(8+$r),(8+$r),29)}
            $k.R3('vshuffe-b',10,9,8);$k.R3('vshuffo-b',11,9,8);$k.Store('vstore',10,14,0);$k.Store('vstore',11,15,0);[int]$on=1024;if($half){$on=3072};$k.I('addi',14,14,$on);$k.I('addi',15,15,$on)
        }
        for([int]$r=10;$r -lt 14;$r++){$k.I('addi',$r,$r,256)};$k.Op('endloop0');$k.Leave()
        return $k.Steps.ToArray()
    }
    # What is added to 32 outputs' sums at the end, from half a panel for each block: -32,896 times the column's sum, less the 2^23 that the unit's last table puts in.
    # r0 = low bytes of block 0   r1 = bytes from the low plane to the high one   r2 = blocks   r3 = 32 int32
    # $Long: for rows of 24 bits, -8,421,504 times the column's sum.
    static [hashtable[]] Less([string]$Name){return [PairKernels]::Less($Name,$false)}
    static [hashtable[]] Less([string]$Name,[bool]$Long){
        [StepList]$k=[StepList]::new($Name);$k.Imm(4,0x80808080L);$k.R2('vsplat',31,4);$k.Imm(5,0x01010101);$k.R3('vxor',0,0,0);$k.R3('vxor',1,1,1);$k.R3('add',1,0,1);$k.Loop(0,2,'block')
        for([int]$q=0;$q -lt 8;$q++){$k.Load('vload',2,0,128*($q -band 7));$k.R3('vxor',2,2,31);$k.R3('vrmpy-acc-uw-ub-ub',0,2,5);$k.Load('vload',3,1,128*$q);$k.R3('vxor',3,3,31);$k.R3('vrmpy-acc-uw-ub-ub',1,3,5)}
        $k.I('addi',0,0,2048);$k.I('addi',1,1,2048);$k.Op('endloop0')
        # each byte had 128 too many, 32 of them a block
        $k.I('asl-i',6,2,12);$k.R2('vsplat',4,6);$k.R3('vsub-w',0,0,4);$k.R3('vsub-w',1,1,4);$k.Imm(6,8);$k.R3('vasl-w',1,1,6);$k.R3('vadd-w',0,0,1);$k.Imm(6,15);$k.Imm(7,7);$k.R3('vasl-w',1,0,6);$k.R3('vasl-w',2,0,7);$k.R3('vadd-w',1,1,2);if($Long){$k.Imm(6,23);$k.R3('vasl-w',2,0,6);$k.R3('vadd-w',1,1,2)};$k.Imm(6,-8388608);$k.R2('vsplat',3,6);$k.R3('vsub-w',3,3,1);$k.Store('vstore',3,3,0);$k.Op('return')
        return $k.Steps.ToArray()
    }
    # The matrix unit's part: 64 rows by 64 outputs. All addresses in fast memory, and none of a tile or a panel across 4 MiB.
    # r0 = low bytes of the rows   r1 = low bytes of the columns   r2 = 16 tiles of bytes, 32,768: for outputs 0 to 31 bytes 0 to 2 of sum b l + 2^23, of sum a l + b h, and bytes 0 and 1 of sum a h; then the same for outputs 32 to 63   r3 = Columns
    # From: where each block's tile of rows stands behind r0, By: its panel behind r1.
    # $Long: rows of 24 bits, and two tiles more behind the 16, byte 0 of sum c h for outputs 0 to 31 and for 32 to 63.
    static [hashtable[]] Product([string]$Name,[int[]]$From,[int[]]$By,[int]$ActPlane,[int]$WeightPlane){return [PairKernels]::Product($Name,$From,$By,$ActPlane,$WeightPlane,$false)}
    static [hashtable[]] Product([string]$Name,[int[]]$From,[int[]]$By,[int]$ActPlane,[int]$WeightPlane,[bool]$Long){
        [StepList]$k=[StepList]::new($Name);$k.Imm(9,0xFFF);$k.Imm(10,0x7FF);$k.Imm(11,0);[int]$plane=0
        # the products of a sum, byte of the row and byte of the column by turns
        [int[][]]$sums=[int[][]]@([int[]]@(0,0),[int[]]@(1,0,0,1),[int[]]@(1,1));if($Long){$sums=[int[][]]@([int[]]@(0,0),[int[]]@(1,0,0,1),[int[]]@(1,1,2,0),[int[]]@(2,1))}
        foreach($sum in $sums){
            $k.Op('mxclracc')
            for([int]$one=0;$one -lt $sum.Length;$one+=2){
                [PairKernels]::Far($k,4,0,$sum[$one]*$ActPlane);[PairKernels]::Far($k,5,1,$sum[$one+1]*$WeightPlane)
                for([int]$at=0;$at -lt $From.Length;$at+=3){
                    [int]$count=[Math]::Min(3,$From.Length-$at)
                    for([int]$n=0;$n -lt $count;$n++){[PairKernels]::Far($k,@(8,6,14)[$n],4,$From[$at+$n]);[PairKernels]::Far($k,@(12,7,15)[$n],5,$By[$at+$n])}
                    for([int]$n=0;$n -lt $count;$n++){$k.Steps.Add(@{Op='hmx-pair';Act='act-ub-single';Wt='wt-b-deep';s=@(8,6,14)[$n];t=9;u=@(12,7,15)[$n];v=10})}
                }
            }
            [int]$planes=3;if($plane -eq 6){$planes=2};[int]$apart=8;if($plane -eq 8){$planes=1;$apart=1}
            # the first 32 outputs' bytes upwards, the others' downwards: one table less to load. A store that doesn't keep the sums goes on to the next 32.
            for([int]$half=0;$half -lt 2;$half++){for([int]$n=0;$n -lt $planes;$n++){
                [int]$p=$n;if($half){$p=$planes-1-$n};if(!$half -or $n){[int]$table=$p;if($p -eq 2 -and $plane -eq 0){$table=3};$k.I('addi',13,3,256*$table);$k.Steps.Add(@{Op='bias-mxmem2';s=13})}
                [PairKernels]::Far($k,13,2,2048*($apart*$half+2*[int]($plane -eq 8)*4+$plane+$p));[string]$op='mxmem-after-retain-ub';if($n -eq $planes-1){$op='mxmem-after-ub'};$k.Steps.Add(@{Op=$op;s=13;t=11})
            }}
            $plane+=$planes
        }
        $k.Op('return');return $k.Steps.ToArray()
    }
    static [void] Far([StepList]$k,[int]$d,[int]$a,[int]$by){if($by -ge -32768 -and $by -le 32767){$k.I('addi',$d,$a,$by)}else{$k.Imm($d,$by);$k.R3('add',$d,$a,$d)}}
    # The eight bytes of four rows and 32 outputs to int32, and what belongs to each output added.
    # r0 = the rows' 128 bytes in the first of Product's tiles   r1 = the first row, 128 bytes for 32 outputs   r2 = bytes from row to row   r3 = what is added, 32 int32 for each 32 outputs   r4 = sets of 32 outputs, 16,384 and 128 bytes further
    # r5 = sets of four rows, 128 bytes further in the tiles   r6 = bytes from one set's addend to the next: 128, or 0
    # $Long: with the two tiles that Product makes more for rows of 24 bits
    static [hashtable[]] Join([string]$Name){return [PairKernels]::Join($Name,$false)}
    static [hashtable[]] Join([string]$Name,[bool]$Long){
        [StepList]$k=[StepList]::new($Name);$k.Enter();$k.R3('vxor',31,31,31);$k.Loop(1,5,'rows')
        $k.I('addi',16,0,0);if($Long){[PairKernels]::Far($k,18,0,32768)};$k.I('addi',17,3,0);$k.I('addi',12,1,0);$k.R3('add',13,12,2);$k.R3('add',14,13,2);$k.R3('add',15,14,2);$k.R3('add',1,15,2);$k.Loop(0,4,'outputs')
        [Weave]$w=[Weave]::new();[int[]]$b=[int[]]::new(8);for([int]$n=0;$n -lt 8;$n++){$b[$n]=-1}
        [int]$add=$w.Load(17,0)
        # bytes 0 and 1, and bytes 0 of the middle sum one place higher, may carry; all above them may wrap
        [int[]]$p=[int[]]::new(8);for([int]$n=0;$n -lt 8;$n++){$p[$n]=-1};[int]$top=-1
        for([int]$odd=0;$odd -lt 2;$odd++){
            [string]$op='vshuffe-b';if($odd){$op='vshuffo-b'}
            for([int]$n=0;$n -lt 8;$n++){if($p[$n] -lt 0){$p[$n]=$w.Load(20+$n,0)}}
            [int]$low=$w.R3($op,$p[1],$p[0]);[int]$next=$w.R3($op,$p[3],31);[int]$high=$w.R3('vadd-h',$w.R3('vadd-h',$w.R3($op,31,$p[2]),$w.R3($op,$p[5],$p[4])),$w.R3($op,$p[7],$p[6]))
            if($Long){if($top -lt 0){$top=$w.Load(18,0)};$high=$w.R3('vadd-h',$high,$w.R3($op,$top,31))}
            for([int]$late=0;$late -lt 2;$late++){
                [string]$half='vshuffe-h';if($late){$half='vshuffo-h'};[int]$row=12+$odd+2*$late
                [int]$sum=$w.R3('vadd-w',$w.R3($half,31,$low),$w.R3($half,31,$next));$sum=$w.R3('vadd-w',$sum,$w.R3($half,$high,31));$w.Store($w.R3('vadd-w',$sum,$add),$row,0)
            }
        }
        for([int]$n=0;$n -lt 8;$n++){$k.I('addi',(20+$n),16,2048*$n)}
        $w.Into($k,[VectorKernels]::Range(0,30));for([int]$r=12;$r -lt 16;$r++){$k.I('addi',$r,$r,128)};$k.I('addi',16,16,16384);if($Long){$k.I('addi',18,18,2048)};$k.R3('add',17,17,6);$k.Op('endloop0');$k.I('addi',0,0,128);$k.Op('endloop1');$k.Leave()
        return $k.Steps.ToArray()
    }
}
