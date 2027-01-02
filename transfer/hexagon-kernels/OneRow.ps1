# One row of numbers times a ternary matrix, for writing one token at a time: two ways to the same whole numbers.
#   RowTile  the vector unit alone, straight from the 2-bit weights as the matrix unit reads them, so that one copy of the weights serves both.
#   FoldFour the step behind the matrix unit when only its first one to four rows hold anything.
# Both give FoldPlanes' N. Needs PSC's HexagonExecution faculty (StepList) and Folds.ps1. README.md, "One row at a time".
class OneRowKernels {
    # A step into packet $at of the loop. What goes past its end belongs to the turn before: Late.
    static [void] Put([Collections.Generic.List[hashtable][]]$body,[int]$at,[hashtable]$step){
        if($at -ge $body.Length){$at-=$body.Length;$step.Late=$true}
        ([Collections.Generic.List[hashtable]]$body[$at]).Add($step)
    }
    static [Collections.Generic.List[hashtable][]] Body([int]$packets){
        [Collections.Generic.List[hashtable][]]$made=[Collections.Generic.List[hashtable][]]::new($packets)
        for([int]$n=0;$n -lt $packets;$n++){$made[$n]=[Collections.Generic.List[hashtable]]::new()}
        return $made
    }
    # 0: all turns' steps, 1: only the turn's own, 2: only what a turn leaves for the next. Multiplies first and loads last, as the four slots want them.
    static [void] Emit([StepList]$k,[Collections.Generic.List[hashtable][]]$body,[int]$which){
        for([int]$n=0;$n -lt $body.Length;$n++){
            [Collections.Generic.List[hashtable]]$all=[Collections.Generic.List[hashtable]]::new()
            for([int]$rank=0;$rank -lt 3;$rank++){
                foreach($held in [Collections.Generic.List[hashtable]]$body[$n]){
                    [hashtable]$step=$held
                    if(($which -eq 1 -and $step.Late) -or ($which -eq 2 -and !$step.Late)){continue}
                    [int]$is=1;if(([string]$step.Op).Contains('mpy')){$is=0}elseif(([string]$step.Op).Contains('load')){$is=2}
                    if($is -ne $rank){continue}
                    [hashtable]$one=$step.Clone();$one.Remove('Late');$all.Add($one)
                }
            }
            if($all.Count -gt 4){throw "$($all.Count) steps in packet $n."}
            for([int]$i=0;$i -lt $all.Count-1;$i++){$all[$i].Pack=1}
            foreach($one in $all){$k.Steps.Add($one)}
        }
    }
    # Twice the sum of each 128 inputs, in every lane: what RowTile takes away because it reads a weight t as t + 2. Once for a row and a matrix' inputs, not for every tile.
    # r0 = the row, int8   r1 = sums, 128 bytes for two groups   r2 = pairs of groups
    static [hashtable[]] RowSums([string]$Name){
        [StepList]$k=[StepList]::new($Name)
        $k.Imm(4,0x02020202L);$k.R2('vsplat',0,4);$k.Loop(0,2,'pair')
        for([int]$g=0;$g -lt 2;$g++){
            for([int]$n=0;$n -lt 16;$n++){
                $k.Load('load-d',6,0,128*$g+8*$n)
                [string]$op='vrmpy-acc-w-ub-b';if($n -eq 0){$op='vrmpy-w-ub-b'}
                $k.R3($op,(2+2*$g),0,6)
                $k.R3($op,(3+2*$g),0,7)
            }
            $k.R3('vadd-w',(2+2*$g),(2+2*$g),(3+2*$g))
        }
        $k.R3('vshuffe-h',1,4,2);$k.Store('vstore',1,1,0);$k.I('addi',0,0,256);$k.I('addi',1,1,128);$k.Op('endloop0');$k.Op('return')
        return $k.Steps.ToArray()
    }
    # N[o] = sum over groups g of  c[g, o] sum over i of  t[g, o, i] q[g, i],  int32 that wraps around, for one row and one tile of 32 outputs.
    # A weight vector has 512 weights: byte 4 o + i of it holds inputs i, i + 4, i + 8 and i + 12 in two bits each, 0, 1, -2, -1. Turned to t + 2 by one vxor, a field that is
    # only masked out counts 1, 4, 16 or 64 times as much; each has a sum of its own, and the four come together behind a group. Four inputs are one scalar word, the same
    # for all 32 outputs. Three packets a vector, each with four steps, and four packets more a group.
    # r0 = weights, 1,024 bytes a group, at 128   r1 = the row, int8, 128 a group, at 8   r2 = RowSums' table   r3 = c as FoldPlanes takes it   r4 = pairs of groups, 2 or more
    # r5 = N, 32 int32, at 128
    static [hashtable[]] RowTile([string]$Name){
        [StepList]$k=[StepList]::new($Name);$k.Enter()
        for([int]$j=0;$j -lt 4;$j++){$k.Imm(6,(0x03030303L -shl (2*$j)));$k.R2('vsplat',(8+$j),6)}
        $k.Imm(6,0xAAAAAAAAL);$k.R2('vsplat',12,6);$k.R3('vxor',28,28,28);$k.R3('vxor',29,29,29)
        # The pointers step on after packet 6: the first three vectors of a pair are loaded before, the others behind it.
        $k.I('addi',0,0,1408-2048);$k.I('addi',1,1,-256);$k.I('addi',4,4,-1)
        # 48 packets for 16 vectors, and behind eight of them one more, which brings the sums together.
        [Collections.Generic.List[hashtable][]]$body=[OneRowKernels]::Body(56)
        [int[]]$behind=[int[]]@(6,10,14,18,30,34,38,42);[int[]]$place=[int[]]::new(48);[int[]]$extra=[int[]]::new(8);[int]$at=0
        for([int]$n=0;$n -lt 48;$n++){$place[$n]=$at;$at++;for([int]$x=0;$x -lt 8;$x++){if($behind[$x] -eq $n){$extra[$x]=$at;$at++}}}
        for([int]$v=0;$v -lt 16;$v++){
            [int]$t=3*$v;[int]$set=13+4*($v -shr 3);[int]$one=2+2*($v -band 1)
            [string]$op='vrmpy-acc-w-ub-b';if(($v -band 7) -eq 0){$op='vrmpy-w-ub-b'}
            [int]$offset=128*$v-1408;if($t -le 6){$offset+=2048}
            [OneRowKernels]::At($body,$place,$t,@{Op='vload';d=0;s=0;Offset=$offset})
            [OneRowKernels]::At($body,$place,$t+3,@{Op='vxor';d=1;s=0;t=12})
            for([int]$j=0;$j -lt 4;$j++){[int]$field=$one+$j;if($j -gt 1){$field=4+$j};[OneRowKernels]::At($body,$place,$t+4,@{Op='vand';d=$field;s=1;t=(8+$j)})}
            # fields 2 and 3 first: their inputs are loaded four packets ahead, into two places in turn
            [int]$late=14+2*($v -band 1)
            [OneRowKernels]::Word($body,$place,$t+2,$late,16*$v+8);[OneRowKernels]::Word($body,$place,$t+5,12,16*$v)
            for([int]$j=0;$j -lt 2;$j++){
                [OneRowKernels]::At($body,$place,$t+6,@{Op=$op;d=($set+2+$j);s=(6+$j);t=($late+$j)})
                [OneRowKernels]::At($body,$place,$t+8,@{Op=$op;d=($set+$j);s=($one+$j);t=(12+$j)})
            }
        }
        # Of both groups: 2^16 times the sum, from 1, 4, 16 and 64 times as much; then the halves of both in one vector, less twice the inputs' sum, times c.
        [int]$a=13;[int]$b=17
        [object[]]$rest=[object[]]@(
            @(@{Op='vadd-w';d=23;s=23;t=22;Late=$true},@{Op='vasl-w';d=21;s=$b;t=8;Late=$true},@{Op='addi';d=0;s=0;i=2048},@{Op='addi';d=1;s=1;i=256}),
            @(@{Op='vasl-w';d=22;s=($b+1);t=9;Late=$true},@{Op='vload';d=26;s=2;Offset=0;Late=$true},@{Op='addi';d=2;s=2;i=128;Late=$true}),
            @(@{Op='vadd-w';d=24;s=21;t=22;Late=$true},@{Op='vasl-w';d=21;s=($b+2);t=10;Late=$true}),
            @(@{Op='vadd-w';d=24;s=24;t=21;Late=$true},@{Op='vasl-w';d=22;s=($b+3);t=11;Late=$true},@{Op='vload';d=27;s=3;Offset=0;Late=$true},@{Op='addi';d=3;s=3;i=128;Late=$true}),
            @(@{Op='vadd-w';d=24;s=24;t=22;Late=$true},@{Op='vasl-w';d=21;s=$a;t=8}),
            @(@{Op='vshuffo-h';d=25;s=24;t=23;Late=$true},@{Op='vasl-w';d=22;s=($a+1);t=9}),
            @(@{Op='vsub-h';d=25;s=25;t=26;Late=$true},@{Op='vadd-w';d=23;s=21;t=22},@{Op='vasl-w';d=21;s=($a+2);t=10}),
            @(@{Op='vmpy-acc-ww-h-h';d=28;s=25;t=27;Late=$true},@{Op='vadd-w';d=23;s=23;t=21},@{Op='vasl-w';d=22;s=($a+3);t=11}))
        for([int]$x=0;$x -lt 8;$x++){foreach($step in [object[]]$rest[$x]){([Collections.Generic.List[hashtable]]$body[$extra[$x]]).Add([hashtable]$step)}}
        for([int]$j=0;$j -lt 4;$j++){$k.Imm((8+$j),(16-2*$j))}
        # the loop's setting stands behind the first turn, since its label has to be within 64 steps
        [OneRowKernels]::Emit($k,$body,1)
        $k.Steps.Add(@{Op='loop0-r';s=4;Label="$($Name)_pairs"})
        $k.Label('pairs');[OneRowKernels]::Emit($k,$body,0);$k.Op('endloop0')
        [OneRowKernels]::Emit($k,$body,2)
        $k.R3('vadd-w',28,28,29);$k.Store('vstore',28,5,0);$k.Leave()
        return $k.Steps.ToArray()
    }
    # Packet $at of the 48, where it stands among the 56. Past the end it is the next turn's.
    static [void] At([Collections.Generic.List[hashtable][]]$body,[int[]]$place,[int]$at,[hashtable]$step){
        if($at -ge 48){$at-=48;$step.Late=$true}
        ([Collections.Generic.List[hashtable]]$body[$place[$at]]).Add($step)
    }
    # Two words of the row. The pointer stands 256 bytes back until packet 6 has gone by.
    static [void] Word([Collections.Generic.List[hashtable][]]$body,[int[]]$place,[int]$at,[int]$to,[int]$offset){
        [int]$from=$offset;if($at -le 6){$from+=256}elseif($at -ge 48){if($at-48 -gt 6){$from-=256}}
        [OneRowKernels]::At($body,$place,$at,@{Op='load-d';d=$to;s=1;Offset=$from})
    }
    # FoldPlanes for a tile's first four rows: N[row, o] = seed[o] + sum over g of  c[g, o] p[g, row, o].  Four rows cost what one does: the loads are the same.
    # r0 = p, 4,096 bytes a group   r1 = c, 64 bytes a group   r2 = seed, 32 int32   r3 = N, 128 bytes a row, four rows   r4 = groups, even, 4 or more
    # The 128 bytes behind c are read and not used. Every address at 128.
    static [hashtable[]] FoldFour([string]$Name){
        [StepList]$k=[StepList]::new($Name)
        [Collections.Generic.List[hashtable][]]$body=[OneRowKernels]::Body(5)
        for([int]$g=0;$g -lt 2;$g++){
            [int]$t=2*$g
            [OneRowKernels]::Put($body,$t,@{Op='vload';d=(16+2*$g);s=0;Offset=0});[OneRowKernels]::Put($body,$t+1,@{Op='vload';d=(17+2*$g);s=5;Offset=0})
            [OneRowKernels]::Put($body,$t+1,@{Op='add';d=0;s=0;t=6});[OneRowKernels]::Put($body,$t+2,@{Op='add';d=5;s=5;t=6})
            [OneRowKernels]::Put($body,$t+3,@{Op='vshuffe-b';d=20;s=(17+2*$g);t=(16+2*$g)});[OneRowKernels]::Put($body,$t+4,@{Op='vshuffo-b';d=21;s=(17+2*$g);t=(16+2*$g)})
            [OneRowKernels]::Put($body,$t+5,@{Op='vmpy-acc-ww-h-h';d=0;s=20;t=(24+$g)});[OneRowKernels]::Put($body,$t+6,@{Op='vmpy-acc-ww-h-h';d=2;s=21;t=(24+$g)})
        }
        [OneRowKernels]::Put($body,4,@{Op='vload';d=26;s=1;Offset=0});[OneRowKernels]::Put($body,5,@{Op='addi';d=1;s=1;i=128})
        [OneRowKernels]::Put($body,2,@{Op='vshuffe-h';d=24;s=26;t=26});[OneRowKernels]::Put($body,4,@{Op='vshuffo-h';d=25;s=26;t=26})
        $k.I('lsr-i',4,4,1);$k.I('addi',4,4,-1);$k.Imm(6,4096);$k.I('addi',5,0,2048)
        $k.Load('vload',26,1,0);$k.Load('vload',0,2,0);$k.I('addi',1,1,128);for([int]$n=1;$n -lt 4;$n++){$k.R3('vor',$n,0,0)}
        $k.Steps.Add(@{Op='loop0-r';s=4;Label="$($Name)_pairs"})
        [OneRowKernels]::Emit($k,$body,1)
        $k.Label('pairs');[OneRowKernels]::Emit($k,$body,0);$k.Op('endloop0')
        [OneRowKernels]::Emit($k,$body,2)
        # rows 0 and 2 stand in the first pair, 1 and 3 in the second
        $k.Store('vstore',0,3,0);$k.Store('vstore',2,3,128);$k.Store('vstore',1,3,256);$k.Store('vstore',3,3,384);$k.Op('return')
        return $k.Steps.ToArray()
    }
}
