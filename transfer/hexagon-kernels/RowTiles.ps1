# Queries, keys and values of a recurrence from the matrix unit's three planes straight to its tiles of half floats, in one loop: what TapKernels::Tile, RecurrenceKernels::Halves and, for queries and keys, RecurrenceKernels::Squares do in
# three passes with int32 rows between them. Needs PSC's HexagonExecution faculty (StepList, Weave), Folds.ps1, Sums.ps1 and Loops.ps1; the record comes from TapKernels::Scales. README.md, "Rows straight to tiles".
class RowTiles {
    # where everything of a matrix of $Times 64 rows by 128 stands, from $At in fast memory: its four tiles of 32 outputs, $Times 4,096 bytes each. The matrix unit wants a tile to begin at a multiple of 2,048 bytes, and what it reads
    # from there, 4,096 bytes at most, in one page of 4 MB. A builder asks here, and is told no.
    static [long] Place([long]$At,[int]$Times,[int]$Tile){
        [long]$from=$At+4096L*$Times*$Tile
        for([int]$n=0;$n -lt 2*$Times;$n++){
            [long]$one=$from+2048L*$n;if($one%2048L){throw "A tile for the matrix unit can not begin at $one, which is no multiple of 2,048."}
            if([Math]::Floor([double]$one/4194304) -ne [Math]::Floor([double]($one+4095)/4194304)){throw "What the matrix unit reads at $one would pass a page of 4 MB."}
        }
        return $from
    }
    # A tile's 32 outputs, all its rows. m and g as in TapKernels::Tile, number for number; then y = g + |g| T, T = tanh(half of |g|'s value), and y as a half float: 2 SiLU(g), rounded once. T comes from |g| in steps of 2^-10, 16 and more as 16,
    # so 64 numbers find it at once in place of 32; that moves y by less than the half float's own rounding.
    # No unit has to be chosen for a tile: a number goes from int32 to half by itself, so small ones keep their 11 bits. It is too large above 65,504, and loses bits under 2^-14, r7's choice.
    # r0 = the planes, r6 bytes apart   r1 = C, Z and the four taps   r2 = Scales' record, with SiluTable in the first 384 bytes; its y's unit not coarser than 2^-15 nor finer than 2^-26 (r4 there)   r4 = the three rows before, and back: all as for TapKernels::Tile
    # r3 = the tiles: 2,048 bytes for 32 rows, one behind the other; number (r, c) is half 64 (r >> 1) + 2 c + (r & 1).   r5 = times 64 rows   r7 = log2 of what 1 of Scales' y is to be worth in the halves: -24 gives a y of unit 2^-24 as it is
    # With $Squares r8 = room, 2,048 bytes for each 64 rows, at 128: back come for each row the sum of its 32 squares, floats, row after row. Join adds up four tiles'.
    static [hashtable[]] Tile([string]$Name,[bool]$Squares){
        [StepList]$k=[StepList]::new($Name);$k.Enter();for([int]$q=0;$q -lt 3;$q++){$k.Load('vload',(26+$q),2,128*$q)}
        $k.I('addi',9,0,0);$k.R3('add',12,0,6);$k.R3('add',13,12,6);if($Squares){$k.I('addi',11,8,0);$k.I('addi',16,8,0);$k.I('asl-i',21,5,1)};$k.I('addi',8,2,[TapKernels]::Rows);$k.I('addi',15,1,0);$k.I('addi',14,4,0);$k.I('asl-i',25,5,4);$k.I('addi',10,3,0)
        $k.Load('load',17,2,392);$k.Load('load',18,2,400);$k.Load('load',19,2,404);$k.Imm(20,17);$k.R3('sub',6,20,17);$k.R3('add',18,18,7);$k.I('addi',18,18,127);$k.I('asl-i',18,18,23);$k.R2('vsplat',31,18)
        $k.Imm(7,0x3FFF3FFF);$k.R2('vsplat',30,7);$k.Imm(7,0x7FFF7FFF);$k.R2('vsplat',29,7);$k.R3('vxor',25,25,25);$k.Load('vload',24,15,0);$k.Load('vload',23,15,128)
        $k.R2('vsplat',0,19);for([int]$q=0;$q -lt 3;$q++){$k.Load('vload',(1+$q),14,128*$q);$k.R3('vasr-wv',(1+$q),(1+$q),0);$k.Store('vstore',(1+$q),14,128*$q)}
        [int[]]$part4=[int[]]@(0,1,3,4);for([int]$q=0;$q -lt 4;$q++){$k.Imm($part4[$q],$q)};$k.Imm(7,7);$k.Imm(5,-4);$k.Imm(2,-8)                # look-ups and shuffles take r0 to r7
        # four rows a turn
        [LoopWeave]$loop=[LoopWeave]::new();$loop.Turn.Lanes=$true;$loop.Stream(9,128);$loop.Stream(12,128);$loop.Stream(13,128);$loop.Stream(8,512);$loop.Stream(10,256);if($Squares){$loop.Stream(11,128)};[Weave]$w=$loop.Turn;[int[]]$m=[int[]]::new(7);[int[]]$g=[int[]]::new(4)
        [int[]]$four=[SumKernels]::Four($w,$w.Load(9,0),$w.Load(12,0),$w.Load(13,0),25);for([int]$r=0;$r -lt 4;$r++){$m[3+$r]=$w.R3('vmpye-w-uh',$w.R3('vmpye-w-uh',$w.R3('vadd-w',$four[$r],23),24),$w.Load(8,128*$r))}
        for([int]$q=0;$q -lt 3;$q++){$m[$q]=$loop.Before($m[4+$q],14,128*$q);$w.Store($m[4+$q],14,128*$q)}
        for([int]$q=0;$q -lt 4;$q++){[int]$by=$w.Load(15,256+128*$q);for([int]$r=0;$r -lt 4;$r++){[int]$one=$w.R3('vmpyo-w-h-rnd',$m[$r+$q],$by);if($q){$one=$w.R3('vadd-w',$g[$r],$one)};$g[$r]=$one}}
        [int[]]$bent=[RowTiles]::Bent($w,$g,$part4);[int[]]$sum=[int[]]::new(4)
        for([int]$q=0;$q -lt 2;$q++){
            [int]$a=[RowTiles]::One($w,'vcvt-sf-w',$bent[2*$q]);[int]$b=[RowTiles]::One($w,'vcvt-sf-w',$bent[2*$q+1]);[int]$wide=$w.New()
            $w.Add(@{Op='vmpy-sf-qf32';d=$wide;s=$a;t=31},$wide,[int[]]@($a));$w.Steps.get_Item($w.Steps.Count-1).Pair=$true;$w.Add(@{Op='vmpy-sf-qf32';d=($wide+1);s=$b;t=31},$wide,[int[]]@($wide,$b))
            [int]$half=[RowTiles]::One($w,'vconv-qf32-hf',$wide);$w.Store($half,10,128*$q);if($Squares){[int]$p=$w.R3('vmpy-hf-qf32',$half,$half);$sum[2*$q]=$p;$sum[2*$q+1]=$p+1}
        }
        if($Squares){$w.Store([RowTiles]::Fold($w,[RowTiles]::Fold($w,$sum[0],$sum[1],5),[RowTiles]::Fold($w,$sum[2],$sum[3],5),2),11,0)}
        $loop.Into($k,25,16,[RowTiles]::Up(0,22),'turn')
        if($Squares){
            # eight turns' sums, four rows each, to one for each of 32 rows
            $k.Imm(5,-16);$k.Imm(6,-32);$k.Imm(7,-64);$k.I('addi',17,16,0);$k.Loop(0,21,'rows');[Weave]$last=[Weave]::WithLanes();[int[]]$all=[int[]]::new(8);for([int]$i=0;$i -lt 8;$i++){$all[$i]=$last.Load(16,(128*$i))}
            for([int]$by=5;$by -lt 8;$by++){for([int]$i=0;$i -lt (8 -shr ($by-5));$i+=2){$all[$i -shr 1]=[RowTiles]::Fold($last,$all[$i],$all[$i+1],$by)}}
            $last.Store([RowTiles]::One($last,'vconv-qf32-sf',$all[0]),17,0);$last.Into($k,[RowTiles]::Up(0,22));$k.I('addi',16,16,1024);$k.I('addi',17,17,128);$k.Op('endloop0')
        }
        $k.Leave();return $k.Steps.ToArray()
    }
    hidden static [int[]] Up([int]$from,[int]$to){[int[]]$made=[int[]]::new($to-$from+1);for([int]$i=0;$i -lt $made.Length;$i++){$made[$i]=$from+$i};return $made}
    hidden static [int] One([Weave]$w,[string]$op,[int]$a){[int]$d=$w.New();$w.Add(@{Op=$op;d=$d;s=$a},$d,[int[]]@($a));return $d}
    # pairs of neighbours of two vectors of sums added up, r{by} how far they stand from one another
    hidden static [int] Fold([Weave]$w,[int]$low,[int]$high,[int]$by){[int]$p=$w.New();$w.Add(@{Op='vshuff';d=$p;s=$high;t=$low;r=$by},$p,[int[]]@($high,$low));return $w.R3('vadd-qf32',$p,($p+1))}
    # g + |g| T for four vectors. v30 16,383 and v29 32,767 in halves, v26 to v28 the table, r6 the shift that makes |g| steps of 2^-10, r7 seven.
    hidden static [int[]] Bent([Weave]$w,[int[]]$n,[int[]]$part4){
        [int[]]$size=[int[]]::new(2);[int[]]$made=[int[]]::new(4);[int[]]$look=[int[]]::new(3)
        for([int]$q=0;$q -lt 2;$q++){[int]$near=$w.New();$w.Add(@{Op='vasr-h-ww-rnd-sat';d=$near;s=$n[2*$q+1];v=$n[2*$q];x=6},$near,[int[]]@($n[2*$q+1],$n[2*$q]));$size[$q]=$w.R3('vmin-h',[RowTiles]::One($w,'vabs-h-sat',$near),30)}
        [int]$piece=$w.R3('vshuffo-b',$size[1],$size[0])
        for([int]$q=2;$q -ge 0;$q--){
            $look[$q]=$w.New()
            for([int]$part=0;$part -lt 4;$part++){[string]$op='vlut16';[int[]]$reads=[int[]]@($piece);if($part){$op='vlut16-or';$reads=[int[]]@($look[$q],$piece)};$w.Add(@{Op=$op;d=$look[$q];s=$piece;v=(26+$q);x=$part4[$part]},$look[$q],$reads)}
        }
        for([int]$q=0;$q -lt 2;$q++){
            [int]$f=$w.R3('vand',$w.By('vasl-h',$size[$q],7),29);[int]$rise=$w.R3('vadd-h',$look[1]+$q,$w.R3('vmpy-h-rnd-sat',$f,$look[2]+$q));[int]$reach=$w.R3('vadd-h-sat',$look[0]+$q,$w.R3('vmpy-h-rnd-sat',$f,$rise))
            # even halves are the first row's of the two, and that multiply gives half
            [int]$half=$w.R3('vmpye-w-uh',[RowTiles]::One($w,'vabs-w',$n[2*$q]),$reach);$made[2*$q]=$w.R3('vadd-w',$n[2*$q],$w.R3('vadd-w',$half,$half));$made[2*$q+1]=$w.R3('vadd-w',$n[2*$q+1],$w.R3('vmpyo-w-h-rnd',[RowTiles]::One($w,'vabs-w',$n[2*$q+1]),$reach))
        }
        return $made
    }
    # The four tiles' sums of squares added up, for 64 rows.   r0 = the first tile's, the others r4 bytes further each   r1 = 64 floats, as RecurrenceKernels::Roots takes them
    static [hashtable[]] Join([string]$Name){
        [StepList]$k=[StepList]::new($Name);$k.Enter();$k.I('addi',8,0,0);for([int]$c=1;$c -lt 4;$c++){$k.R3('add',(8+$c),(7+$c),4)};$k.I('addi',12,1,0);[Weave]$w=[Weave]::WithLanes()
        for([int]$n=0;$n -lt 2;$n++){$w.Store([RowTiles]::One($w,'vconv-qf32-sf',$w.R3('vadd-qf32',$w.R3('vadd-sf-qf32',$w.Load(8,128*$n),$w.Load(9,128*$n)),$w.R3('vadd-sf-qf32',$w.Load(10,128*$n),$w.Load(11,128*$n)))),12,128*$n)}
        $w.Into($k,[RowTiles]::Up(0,22));$k.Leave();return $k.Steps.ToArray()
    }
}
