# The gated recurrence of a hybrid model's linear attention, for 64 rows at once, split so that the matrix unit does all of it in halves except a small triangle that whole numbers solve.
# Needs PSC's HexagonExecution faculty (StepList, Weave). README.md, "A recurrence in 64 rows".
#
# For a head with unit keys k and queries q (128 numbers a row), values v, a keep f and a rate g a row, the table S (128 by 128) goes on a row at a time:  S = f S;  d = g (v - k S);  S += k' d;  read = q S.
# With R[t, b] the product of the keeps of rows b + 1 to t and P[t] that of rows 0 to t, 64 rows are
#   C = R o K K' under the diagonal, each column b times g[b];   Y = (1 + C)^-1, by rows, in whole numbers;   D = (g o Y) (V - (P o K) S);   reads = (P o Q) S + (R o Q K') D;   S after them = P[63] S + K' (R[63] o D)
# C and Y need no units to be found on the way: no number of Y is above 1, because a step of this recurrence never makes an error larger.
#
# A tile is 32 by 32 halves, 2,048 bytes, as the matrix unit reads and writes them: number (r, c) is half 64 (r >> 1) + 2 c + (r & 1), so a vector holds two rows. Matrices of 64 by 64 of which only the lower triangle counts are three tiles:
# rows 0 to 31, then rows 32 to 63 in two pieces.
class RecurrenceKernels {
    hidden static [int[]] Up([int]$from,[int]$to){[int[]]$made=[int[]]::new($to-$from+1);for([int]$i=0;$i -lt $made.Length;$i++){$made[$i]=$from+$i};return $made}
    # ---- steps in a Weave
    hidden static [int] One([Weave]$w,[string]$op,[int]$a){[int]$d=$w.New();$w.Add(@{Op=$op;d=$d;s=$a},$d,[int[]]@($a));return $d}
    # a times b, halves both, as halves
    hidden static [int] Times([Weave]$w,[int]$a,[int]$b){return [RecurrenceKernels]::One($w,'vconv-qf32-hf',$w.R3('vmpy-hf-qf32',$a,$b))}
    # a pair of vectors whose first is a op b and whose second is c op d
    hidden static [int] Two([Weave]$w,[string]$op,[int]$a,[int]$b,[int]$c,[int]$d){
        [int]$to=$w.New();$w.Add(@{Op=$op;d=$to;s=$a;t=$b},$to,[int[]]@($a,$b));$w.Steps.get_Item($w.Steps.Count-1).Pair=$true
        $w.Add(@{Op=$op;d=($to+1);s=$c;t=$d},$to,[int[]]@($to,$c,$d));return $to
    }
    # two vectors, each word of them swapped with the other's by r{by}
    hidden static [int] Shuffle([Weave]$w,[int]$high,[int]$low,[int]$by){[int]$p=$w.New();$w.Add(@{Op='vshuff';d=$p;s=$high;t=$low;r=$by},$p,[int[]]@($high,$low));return $p}
    # ---- constants. 16 vectors of masks, for rows t and t + 1 of 32 the halves of their diagonal; then a float 1 with zeros around it; then what Fades needs, a vector for each number
    static [int] $ConstantBytes=6144
    static [int] $Ones=2048
    static [int] $Curves=2304
    static [byte[]] Constants(){
        [byte[]]$made=[byte[]]::new([RecurrenceKernels]::ConstantBytes)
        for([int]$j=0;$j -lt 16;$j++){foreach($b in [int[]](0,1,6,7)){$made[136*$j+$b]=255}};[BitConverter]::GetBytes([float]1).CopyTo($made,[RecurrenceKernels]::Ones+128)
        # from the highest power down: 2^u on 0 to 1; log(1 + u) / u; 1 / (1 + u); each by interpolation in Chebyshev's points
        [double[]]$curve=[double[]]@(0.00189375406,0.00894959042,0.0558603371,0.240141818,0.69315449,0.999999898, -0.00837115255,0.0434938998,-0.106850029,0.176874767,-0.244747742,0.332719284,-0.499971745,0.999999781,
            -0.0492117677,0.246058838,-0.565935328,0.836600051,-0.963474139,0.995769362,-0.999806265,0.999998498, 5.9604644775390625e-8,-1.4426950408889634,0,1,0);$curve[0]*=$curve[22]
        for([int]$n=0;$n -lt $curve.Length;$n++){
            [byte[]]$word=[BitConverter]::GetBytes([float]$curve[$n]);if($n -eq 24){$word=[BitConverter]::GetBytes([int]0xFFFFFF)}elseif($n -eq 26){$word=[BitConverter]::GetBytes([int](-120*16777216))}
            for([int]$lane=0;$lane -lt 32;$lane++){$word.CopyTo($made,[RecurrenceKernels]::Curves+128*$n+4*$lane)}
        }
        return $made
    }
    # ---- rows of whole numbers to tiles of halves, 128 columns
    # r0 = int32 rows, 512 bytes apart   r1 = tiles   r2 = what 1 is worth, a float   r3 = times 32 rows   r4, r5 = bytes from a tile to the one with the next 32 columns, and to the one with the next 32 rows
    static [hashtable[]] Halves([string]$Name){
        [StepList]$k=[StepList]::new($Name);$k.Enter();$k.R2('vsplat',31,2);[RecurrenceKernels]::Columns($k,8,1,4);$k.I('addi',12,0,0);$k.I('addi',13,0,1024);$k.I('addi',16,5,-2048);$k.Loop(1,3,'tile');$k.Imm(14,8);$k.Loop(0,14,'rows')
        [Weave]$w=[Weave]::WithLanes()
        for([int]$j=0;$j -lt 2;$j++){for([int]$c=0;$c -lt 4;$c++){
            [int]$a=[RecurrenceKernels]::One($w,'vcvt-sf-w',$w.Load((12+$j),128*$c));[int]$b=[RecurrenceKernels]::One($w,'vcvt-sf-w',$w.Load((12+$j),512+128*$c))
            $w.Store([RecurrenceKernels]::One($w,'vconv-qf32-hf',[RecurrenceKernels]::Two($w,'vmpy-sf-qf32',$a,31,$b,31)),(8+$c),128*$j)
        }}
        $w.Into($k,[RecurrenceKernels]::Up(0,30));$k.I('addi',12,12,2048);$k.I('addi',13,13,2048);for([int]$c=0;$c -lt 4;$c++){$k.I('addi',(8+$c),(8+$c),256)};$k.Op('endloop0');for([int]$c=0;$c -lt 4;$c++){$k.R3('add',(8+$c),(8+$c),16)};$k.Op('endloop1');$k.Leave();return $k.Steps.ToArray()
    }
    hidden static [void] Columns([StepList]$k,[int]$to,[int]$from,[int]$by){$k.I('addi',$to,$from,0);for([int]$c=1;$c -lt 4;$c++){$k.R3('add',($to+$c),($to+$c-1),$by)}}
    # ---- sums of the squares of each of 64 rows of 128 halves
    # r0 = tiles   r1 = 64 floats, at 128   r4, r5 as above
    static [hashtable[]] Squares([string]$Name){
        [StepList]$k=[StepList]::new($Name);$k.Enter();[RecurrenceKernels]::Columns($k,8,0,4);for([int]$c=0;$c -lt 4;$c++){$k.I('addi',(8+$c),(8+$c),1024)};$k.I('addi',12,1,0);$k.I('addi',16,5,0);for([int]$r=0;$r -lt 5;$r++){$k.Imm((1+$r),(-4 -shl $r))};$k.Imm(14,2);$k.Loop(1,14,'tile')
        # eight rows make a vector, and four of those the 32
        for([int]$part=0;$part -lt 4;$part++){
            [Weave]$w=[Weave]::WithLanes();[int[]]$sum=[int[]]::new(8)
            for([int]$j=0;$j -lt 4;$j++){for([int]$c=0;$c -lt 4;$c++){[int]$x=$w.Load((8+$c),(512*$part+128*$j-1024));[int]$p=$w.R3('vmpy-hf-qf32',$x,$x);if($c){$sum[2*$j]=$w.R3('vadd-qf32',$sum[2*$j],$p);$sum[2*$j+1]=$w.R3('vadd-qf32',$sum[2*$j+1],($p+1))}else{$sum[2*$j]=$p;$sum[2*$j+1]=$p+1}}}
            $w.Add(@{Op='vor';d=(28+$part);s=[RecurrenceKernels]::Folded($w,$sum,1);t=0},-1,[int[]]::new(0));[WeaveStep]$out=$w.Steps.get_Item($w.Steps.Count-1);$out.Step.t=$out.Step.s;$out.Reads=[int[]]@($out.Step.s);$w.Into($k,[RecurrenceKernels]::Up(0,27))
        }
        [Weave]$last=[Weave]::WithLanes();$last.Store([RecurrenceKernels]::One($last,'vconv-qf32-sf',[RecurrenceKernels]::Folded($last,[RecurrenceKernels]::Up(28,31),4)),12,0);$last.Into($k,[RecurrenceKernels]::Up(0,27));$k.I('addi',12,12,128);for([int]$c=0;$c -lt 4;$c++){$k.R3('add',(8+$c),(8+$c),16)};$k.Op('endloop1');$k.Leave();return $k.Steps.ToArray()
    }
    # the sums of two times two vectors' halves, and so on, until one is left: r{by} and on have how far the lanes go
    hidden static [int] Folded([Weave]$w,[int[]]$sum,[int]$by){
        [int]$n=$sum.Length;while($n -gt 1){for([int]$i=0;$i -lt $n;$i+=2){[int]$s=[RecurrenceKernels]::Shuffle($w,$sum[$i+1],$sum[$i],$by);$sum[$i -shr 1]=$w.R3('vadd-qf32',$s,($s+1))};$n=$n -shr 1;$by++};return $sum[0]
    }
    # ---- c / sqrt(a x + b) for 64 numbers
    # r0 = x, 64 floats   r1 = 64 halves, number after number   r2 = a   r3 = b   r4 = c, floats
    static [hashtable[]] Roots([string]$Name){
        [StepList]$k=[StepList]::new($Name);$k.Enter();$k.R2('vsplat',31,2);$k.R2('vsplat',30,3);$k.R2('vsplat',29,4);$k.Float(5,1.0);$k.R2('vsplat',28,5);$k.Float(5,-0.5);$k.R2('vsplat',27,5);$k.Float(5,1.5);$k.R2('vsplat',26,5);$k.Imm(5,0x5F3759DF);$k.R2('vsplat',25,5);$k.Imm(6,1)
        [Weave]$w=[Weave]::WithLanes();[int[]]$y=[int[]]::new(2)
        for([int]$n=0;$n -lt 2;$n++){
            [int]$x=[RecurrenceKernels]::One($w,'vconv-qf32-sf',$w.R3('vadd-qf32-sf',$w.R3('vmpy-sf-qf32',$w.Load(0,128*$n),31),30));[int]$h=$w.R3('vmpy-sf-qf32',$x,27);$y[$n]=$w.R3('vmpy-sf-qf32',$w.R3('vsub-w',25,$w.By('vlsr-uw',$x,6)),28)
            for([int]$turn=0;$turn -lt 3;$turn++){[int]$t=$w.R3('vadd-qf32-sf',$w.R3('vmpy-qf32',$w.R3('vmpy-qf32',$y[$n],$y[$n]),$h),26);$y[$n]=$w.R3('vmpy-qf32',$y[$n],$t)};$y[$n]=[RecurrenceKernels]::One($w,'vconv-qf32-sf',$y[$n])
        }
        $w.Store([RecurrenceKernels]::One($w,'vdeal-h',[RecurrenceKernels]::One($w,'vconv-qf32-hf',[RecurrenceKernels]::Two($w,'vmpy-sf-qf32',$y[0],29,$y[1],29))),1,0);$w.Into($k,[RecurrenceKernels]::Up(0,24));$k.Leave();return $k.Steps.ToArray()
    }
    # ---- each of 64 rows of 128 halves times its own number
    # r0 = tiles   r1 = tiles to write, which may be the same   r2 = 64 halves   r4, r5 as above, for both
    static [hashtable[]] Scale([string]$Name){
        [StepList]$k=[StepList]::new($Name);$k.Enter();[RecurrenceKernels]::Columns($k,8,0,4);[RecurrenceKernels]::Columns($k,16,1,4);$k.I('addi',20,5,-2048);$k.Imm(14,2);$k.Loop(1,14,'tile');$k.Imm(14,4);$k.Loop(0,14,'rows')
        for([int]$j=0;$j -lt 4;$j++){$k.Load('load',(22+$j),2,4*$j);$k.R2('vsplat',(28+$j),(22+$j))};[Weave]$w=[Weave]::WithLanes()
        for([int]$j=0;$j -lt 4;$j++){for([int]$c=0;$c -lt 4;$c++){$w.Store([RecurrenceKernels]::Times($w,$w.Load((8+$c),128*$j),(28+$j)),(16+$c),128*$j)}}
        $w.Into($k,[RecurrenceKernels]::Up(0,27));$k.I('addi',2,2,16);for([int]$c=0;$c -lt 4;$c++){$k.I('addi',(8+$c),(8+$c),512);$k.I('addi',(16+$c),(16+$c),512)};$k.Op('endloop0');for([int]$c=0;$c -lt 4;$c++){$k.R3('add',(8+$c),(8+$c),20);$k.R3('add',(16+$c),(16+$c),20)};$k.Op('endloop1');$k.Leave();return $k.Steps.ToArray()
    }
    # ---- keeps and rates of all heads from the sums of their two small matrices: f = exp(-a log(1 + exp(x + shift))), g = 1 / (1 + exp(-x))
    # r0 = rows of 128 int32 in 2^-24, 512 bytes apart, of which 32 to 127 are used, columns with a mask as keeps and the others as rates   r1 = floats in the same places   r2 = Constants   r5 = rows
    # r3 = nine vectors for columns 32 to 127: shift in 2^-24, 0 for a rate; then a log2(e) 2^24 as floats; then masks, all ones for a keep.   |x + shift| below 128.
    static [hashtable[]] Fades([string]$Name){
        [StepList]$k=[StepList]::new($Name);$k.Enter();$k.I('addi',8,2,[RecurrenceKernels]::Curves+1024);$k.I('addi',9,8,2048);$k.I('addi',10,3,0);$k.I('addi',11,0,0);$k.I('addi',12,1,0);$k.Imm(4,24);$k.Imm(6,23);$k.Imm(7,31);$k.Loop(0,5,'row')
        [Weave]$w=[Weave]::WithLanes()
        for([int]$n=0;$n -lt 3;$n++){
            [int]$x=$w.R3('vadd-w',$w.Load(11,(128+128*$n)),$w.Load(10,128*$n));[int]$size=[RecurrenceKernels]::One($w,'vabs-w',$x)
            [int]$y=[RecurrenceKernels]::Power($w,[RecurrenceKernels]::Product($w,[RecurrenceKernels]::One($w,'vcvt-sf-w',$size),[RecurrenceKernels]::Number($w,23)));[int]$keep=-1;[int]$rate=-1
            if($n -lt 2){
                [int]$soft=[RecurrenceKernels]::Curve($w,$y,6,7);$soft=$w.R3('vmpy-qf32',$soft,$w.R3('vmpy-sf-qf32',$y,[RecurrenceKernels]::Number($w,25)))
                [int]$above=$w.R3('vmax-w',$x,$w.R3('vxor',$x,$x));$above=$w.R3('vmpy-sf-qf32',[RecurrenceKernels]::One($w,'vcvt-sf-w',$above),[RecurrenceKernels]::Number($w,22));[int]$sum=[RecurrenceKernels]::One($w,'vconv-qf32-sf',$w.R3('vadd-qf32',$soft,$above))
                [int]$far=[RecurrenceKernels]::Product($w,$sum,$w.Load(10,(384+128*$n)));$keep=[RecurrenceKernels]::Power($w,$w.R3('vsub-w',$w.R3('vxor',$far,$far),$far))
            }
            if($n){
                # exp(-|x|) / (1 + exp(-|x|)) for a negative x, so that small rates keep their places
                [int]$below=$w.By('vasr-w',$x,7);[int]$one=[RecurrenceKernels]::Number($w,25);[int]$top=$w.R3('vxor',$one,$w.R3('vand',$w.R3('vxor',$one,$y),$below));$rate=[RecurrenceKernels]::One($w,'vconv-qf32-sf',$w.R3('vmpy-qf32',[RecurrenceKernels]::Curve($w,$y,14,7),$w.R3('vmpy-sf-qf32',$top,$one)))
            }
            [int]$made=$keep;if($n -eq 2){$made=$rate}elseif($n -eq 1){$made=$w.R3('vxor',$rate,$w.R3('vand',$w.R3('vxor',$rate,$keep),$w.Load(10,(768+128*$n))))};$w.Store($made,12,(128+128*$n))
        }
        $w.Into($k,[RecurrenceKernels]::Up(0,31));$k.I('addi',11,11,512);$k.I('addi',12,12,512);$k.Op('endloop0');$k.Leave();return $k.Steps.ToArray()
    }
    hidden static [int] Number([Weave]$w,[int]$n){if($n -lt 16){return $w.Load(8,(128*$n-1024))};return $w.Load(9,(128*($n-16)-1024))}
    # a float product as a whole number
    hidden static [int] Product([Weave]$w,[int]$a,[int]$b){return [RecurrenceKernels]::One($w,'vcvt-w-sf',[RecurrenceKernels]::One($w,'vconv-qf32-sf',$w.R3('vmpy-sf-qf32',$a,$b)))}
    # the curve whose numbers begin at $from, $degree + 1 of them, at the floats u, as qf32
    hidden static [int] Curve([Weave]$w,[int]$u,[int]$from,[int]$degree){
        [int]$q=$w.R3('vmpy-sf-qf32',$u,[RecurrenceKernels]::Number($w,25));[int]$made=$w.R3('vadd-qf32-sf',$w.R3('vmpy-sf-qf32',$u,[RecurrenceKernels]::Number($w,$from)),[RecurrenceKernels]::Number($w,($from+1)))
        for([int]$n=2;$n -le $degree;$n++){$made=$w.R3('vadd-qf32-sf',$w.R3('vmpy-qf32',$made,$q),[RecurrenceKernels]::Number($w,($from+$n)))};return $made
    }
    # 2^(z / 2^24) as floats, z negative or 0
    hidden static [int] Power([Weave]$w,[int]$z){
        $z=$w.R3('vmax-w',$z,[RecurrenceKernels]::Number($w,26));[int]$f=[RecurrenceKernels]::One($w,'vcvt-sf-w',$w.R3('vand',$z,[RecurrenceKernels]::Number($w,24)));[int]$q=$w.R3('vmpy-sf-qf32',$f,[RecurrenceKernels]::Number($w,22))
        [int]$made=$w.R3('vadd-qf32-sf',$w.R3('vmpy-sf-qf32',$f,[RecurrenceKernels]::Number($w,0)),[RecurrenceKernels]::Number($w,1));for([int]$n=2;$n -le 5;$n++){$made=$w.R3('vadd-qf32-sf',$w.R3('vmpy-qf32',$made,$q),[RecurrenceKernels]::Number($w,$n))}
        return $w.R3('vadd-w',[RecurrenceKernels]::One($w,'vconv-qf32-sf',$made),$w.By('vasl-w',$w.By('vasr-w',$z,4),6))
    }
    # ---- a head's own numbers
    # r0 = its keeps in Fades' rows, 512 bytes apart   r1 = its rates, the same   r2 = record of 1,664 bytes, at 128:
    #   0 keeps, 64 qf32   256 P, 64 floats   512 rates, 64 floats   768 -P, 64 halves   896 P   1,024 rates / 16   1,152 -32,768 rates, each twice: two vectors   (1,408 and on: room)
    static [int] $RecordBytes=1664
    static [hashtable[]] Record([string]$Name){
        [StepList]$k=[StepList]::new($Name);$k.Enter();$k.I('addi',8,2,0);$k.Float(9,1.0);$k.Imm(14,64);$k.Loop(0,14,'row')
        $k.Load('load',10,0,0);$k.Load('load',11,1,0);$k.I('addi',0,0,512);$k.I('addi',1,1,512);$k.R3('sfmpy',9,9,10);$k.Store('store',10,8,0);$k.Store('store',9,8,256);$k.Store('store',11,8,512);$k.I('addi',8,8,4);$k.Op('endloop0')
        $n=0;foreach($value in [double[]](1.0,-1.0,0.0625,-32768.0)){$k.Float(9,$value);$k.R2('vsplat',(31-$n),9);$n++};[Weave]$w=[Weave]::WithLanes();$k.I('addi',8,2,1024)
        for([int]$n=0;$n -lt 2;$n++){$w.Store($w.R3('vmpy-sf-qf32',$w.Load(8,(128*$n-1024)),31),8,(128*$n-1024));[int]$g=$w.Load(8,(128*$n-512));$w.Store([RecurrenceKernels]::One($w,'vconv-qf32-hf',[RecurrenceKernels]::Two($w,'vmpy-sf-qf32',$g,28,$g,28)),8,(128+128*$n))}
        [int]$p0=$w.Load(8,-768);[int]$p1=$w.Load(8,-640);[int]$g0=$w.Load(8,-512);[int]$g1=$w.Load(8,-384)
        [int[]]$three=[int[]]@($p0,$p1,30,-256,$p0,$p1,31,-128,$g0,$g1,29,0);for([int]$t=0;$t -lt 12;$t+=4){[int[]]$one=[int[]]@($three[$t],$three[$t+1],$three[$t+2],$three[$t+3]);$w.Store([RecurrenceKernels]::One($w,'vdeal-h',[RecurrenceKernels]::One($w,'vconv-qf32-hf',[RecurrenceKernels]::Two($w,'vmpy-sf-qf32',$one[0],$one[2],$one[1],$one[2]))),8,$one[3])}
        $w.Into($k,[RecurrenceKernels]::Up(0,27));$k.Leave();return $k.Steps.ToArray()
    }
    # ---- R, three tiles of halves
    # r0 = Record's   r1 = R   r2 = Constants
    static [hashtable[]] Chain([string]$Name){
        # the triangles of rows 0 to 31 and of rows 32 to 63 side by side: neither needs the other, and each step of one fills the wait behind the other's. v3 and v7 are R of the rows before, qf32
        [StepList]$k=[StepList]::new($Name);$k.Enter();$k.I('addi',8,0,0);$k.I('addi',9,2,[RecurrenceKernels]::Ones+128);$k.I('addi',10,9,-4);$k.I('addi',11,1,0);$k.I('addi',12,1,4096);$k.Imm(14,16);$k.R3('vxor',3,3,3);$k.R3('vxor',7,7,7);$k.Loop(0,14,'both')
        $k.Load('load',3,8,0);$k.Load('load',4,8,4);$k.Load('load',5,8,128);$k.Load('load',6,8,132);$k.I('addi',8,8,8);$k.R2('vsplat',30,3);$k.R2('vsplat',31,4);$k.R2('vsplat',28,5);$k.R2('vsplat',29,6);$k.Load('vload-u',8,9,0);$k.Load('vload-u',9,10,0)
        # two new rows each, v2 and v3, v6 and v7: the row before times its keep, and a 1 on the diagonal; then both as halves
        $k.R3('vmpy-qf32',2,3,30);$k.R3('vmpy-qf32',6,7,28);$k.R3('vadd-qf32-sf',2,2,8);$k.R3('vadd-qf32-sf',6,6,8);$k.R3('vmpy-qf32',3,2,31);$k.R3('vmpy-qf32',7,6,29);$k.R3('vadd-qf32-sf',3,3,9);$k.R3('vadd-qf32-sf',7,7,9)
        $k.R2('vconv-qf32-hf',4,2);$k.R2('vconv-qf32-hf',5,6);$k.Store('vstore',4,11,0);$k.Store('vstore',5,12,0);$k.I('addi',9,9,-8);$k.I('addi',10,10,-8);$k.I('addi',11,11,128);$k.I('addi',12,12,128);$k.Op('endloop0')
        # the first 32 columns' rows go on through rows 32 to 63, with no new one in them
        $k.I('addi',8,0,128);$k.I('addi',11,1,2048);$k.R3('vor',11,3,3);$k.Imm(14,16);$k.Loop(0,14,'others')
        $k.Load('load',3,8,0);$k.Load('load',4,8,4);$k.I('addi',8,8,8);$k.R2('vsplat',30,3);$k.R2('vsplat',31,4);$k.R3('vmpy-qf32',10,11,30);$k.R3('vmpy-qf32',11,10,31);$k.R2('vconv-qf32-hf',12,10);$k.Store('vstore',12,11,0);$k.I('addi',11,11,128);$k.Op('endloop0');$k.Leave();return $k.Steps.ToArray()
    }
    # ---- what the reads and the solve take of K K' and Q K', three tiles each
    # r0 = K K'   r1 = Q K'   r2 = R   r3 = R o Q K', three tiles   r5 = Record's 1,152
    # r6 = -(R o K K') of rows 32 to 63 by columns 0 to 31, a tile of halves: what the first 32 rows' deltas take from the others' errors
    # r4 = -C in 1/32,768, whole numbers, of the two triangles of 32 rows, two vectors for rows t and t + 1 of both: the first triangle's row t, its row t + 1, then the second's. What stands on the diagonal and above it does not matter.
    static [hashtable[]] Mix([string]$Name){
        [StepList]$k=[StepList]::new($Name);$k.Enter();for([int]$n=0;$n -lt 4;$n++){$k.I('addi',(8+$n),$n,0)};$k.I('addi',12,4,0);$k.I('addi',16,6,0);$k.I('addi',17,4,128);$k.Imm(14,0x80008000L);$k.R2('vsplat',30,14)
        for([int]$tile=0;$tile -lt 3;$tile++){
            $k.Load('vload',31,5,128*[int]($tile -eq 2));if($tile){$k.I('addi',12,(15+$tile),0)};$k.Imm(14,4);$k.Loop(0,14,"rows$tile");[Weave]$w=[Weave]::WithLanes()
            for([int]$j=0;$j -lt 4;$j++){
                [int]$r=$w.Load(10,128*$j);$w.Store([RecurrenceKernels]::Times($w,$w.Load(9,128*$j),$r),11,128*$j);[int]$c=[RecurrenceKernels]::Times($w,$w.Load(8,128*$j),$r);if($tile -eq 1){$w.Store($w.R3('vxor',$c,30),12,128*$j);continue};$c=[RecurrenceKernels]::Times($w,$c,31)
                $w.Store([RecurrenceKernels]::One($w,'vdeal-h',[RecurrenceKernels]::One($w,'vcvt-h-hf',$c)),12,(256*$j))
            }
            $w.Into($k,[RecurrenceKernels]::Up(0,29));for([int]$n=8;$n -lt 12;$n++){$k.I('addi',$n,$n,512)};$k.I('addi',12,12,($tile -eq 1 ? 512 : 1024));$k.Op('endloop0')
        }
        $k.Leave();return $k.Steps.ToArray()
    }
    # ---- Y = (1 + C)^-1 of each triangle of 32 rows by itself, two tiles of whole numbers in 1/32,768, a 1 as 32,767; sums in 2^-30. Both at once: their steps are the same and neither needs the other, and what stands between
    # them goes by the matrix unit, in the errors of the later rows
    # r0 = Mix's -C   r1 = Y, the second tile 4,096 bytes behind the first   r2 = Constants
    static [hashtable[]] Solve([string]$Name){
        [StepList]$k=[StepList]::new($Name);$k.Enter();$k.Imm(3,15);$k.Imm(4,0x7FFF7FFF);$k.R2('vsplat',30,4);$k.Imm(4,0x7FFF);$k.R2('vsplat',29,4);$k.R3('vxor',31,31,31)
        # r8 the two rows' -C, r16 where their own columns stand in it, r17 and r19 where the next go, r18 masks, r20 pairs of rows above
        $k.I('addi',8,0,0);$k.I('addi',16,0,0);$k.I('addi',17,1,0);$k.I('addi',19,1,4096);$k.I('addi',18,2,0);$k.Imm(20,0);$k.Imm(21,16);$k.Label('rows')
        for([int]$v=0;$v -lt 4;$v++){$k.R3('vxor',$v,$v,$v)};$k.Imm(14,0);$k.R3('eq',0,20,14);$k.Steps.Add(@{Op='jump-p';u=0;Label="$($Name)_none"});$k.I('addi',14,20,0);$k.I('addi',9,1,0);$k.I('addi',10,1,4096);$k.I('addi',11,8,0)
        # a turn multiplies by what the turn before it has loaded and loads the next one's, so its steps fill three packets; the last turn's loads are not used
        $k.Steps.Add(@{Op='vload-post';d=4;s=9;i=1});$k.Load('load',5,11,0);$k.Steps.Add(@{Op='vload-post';d=5;s=10;i=1});$k.Load('load',6,11,64);$k.Load('load',7,11,128);$k.Load('load',12,11,192);$k.I('addi',11,11,4);$k.Loop(0,14,'above')
        [int]$from=$k.Steps.Count;$k.R3('vdmpy-acc-w-h-r-sat',0,4,5);$k.R3('vdmpy-acc-w-h-r-sat',1,4,6);$k.Steps.Add(@{Op='vload-post';d=4;s=9;i=1});$k.Load('load',5,11,0)
        $k.R3('vdmpy-acc-w-h-r-sat',2,5,7);$k.R3('vdmpy-acc-w-h-r-sat',3,5,12);$k.Steps.Add(@{Op='vload-post';d=5;s=10;i=1});$k.Load('load',6,11,64)
        $k.I('addi',11,11,4);$k.Load('load',7,11,128);$k.Load('load',12,11,192);foreach($n in [int[]](0,1,2,4,5,6,8,9)){$k.Steps.get_Item($from+$n).Pack=1};$k.Op('endloop0')
        $k.Label('none');$k.Load('load',6,16,64);$k.Load('load',7,16,192);$k.Load('vload',6,18,0);$k.R3('vand',7,6,29);$k.R3('vand',6,6,30)
        foreach($n in [int[]](0,1)){$k.Look('vasr-h-ww-rnd-sat',(8+$n),31,(2*$n),3)};foreach($n in [int[]](0,1)){$k.R3('vor',(8+$n),(8+$n),7)};foreach($n in [int[]](0,1)){$k.R3('vdmpy-acc-w-h-r-sat',(2*$n+1),(8+$n),(6+$n))}
        foreach($n in [int[]](0,1)){$k.Look('vasr-h-ww-rnd-sat',(10+$n),(2*$n+1),(2*$n),3)};foreach($n in [int[]](0,1)){$k.R3('vor',(10+$n),(10+$n),6)};$k.Store('vstore',10,17,0);$k.Store('vstore',11,19,0)
        $k.I('addi',8,8,256);$k.I('addi',16,16,260);$k.I('addi',17,17,128);$k.I('addi',19,19,128);$k.I('addi',18,18,128);$k.I('addi',20,20,1);$k.Until(21,'rows')
        $k.Leave();return $k.Steps.ToArray()
    }
    # ---- each row's rate times Y, two tiles of halves, the second 4,096 bytes behind the first
    # r0 = Y   r1 = tiles   r2 = Record's 1,024
    static [hashtable[]] Weigh([string]$Name){
        [StepList]$k=[StepList]::new($Name);$k.Enter();$k.I('addi',8,0,0);$k.I('addi',9,1,0);$k.I('addi',10,2,0);$k.Imm(4,0x10001000);$k.R2('vsplat',27,4);$k.Imm(14,2);$k.Loop(1,14,'tile');$k.Imm(14,4);$k.Loop(0,14,'rows');for([int]$j=0;$j -lt 4;$j++){$k.Load('load',(22+$j),10,4*$j);$k.R2('vsplat',(28+$j),(22+$j))}
        [Weave]$w=[Weave]::WithLanes();for([int]$j=0;$j -lt 4;$j++){$w.Store([RecurrenceKernels]::Times($w,[RecurrenceKernels]::Times($w,[RecurrenceKernels]::One($w,'vcvt-hf-h',$w.Load(8,128*$j)),(28+$j)),27),9,128*$j)};$w.Into($k,[RecurrenceKernels]::Up(0,26))
        $k.I('addi',8,8,512);$k.I('addi',9,9,512);$k.I('addi',10,10,16);$k.Op('endloop0');$k.I('addi',8,8,2048);$k.I('addi',9,9,2048);$k.Op('endloop1');$k.Leave();return $k.Steps.ToArray()
    }
    # ---- turned keys, each column by the last row of R: what the table's own job takes of them
    # r0 = Turn's tiles of 128 rows by 64 columns   r1 = the same, written   r2 = R   r4, r5 = bytes from a tile to the one with the next 32 columns, and to the one with the next 32 rows
    static [hashtable[]] Last([string]$Name){
        [StepList]$k=[StepList]::new($Name);$k.Enter();$k.I('addi',8,0,0);$k.R3('add',9,0,4);$k.I('addi',16,1,0);$k.R3('add',17,1,4);$k.I('addi',20,5,-2048);for([int]$n=0;$n -lt 2;$n++){$k.I('addi',(22+$n),2,(3968+2048*$n));$k.Load('vload',(28+$n),(22+$n),0);$k.R3('vshuffo-h',(28+$n),(28+$n),(28+$n))}
        $k.Imm(14,4);$k.Loop(1,14,'tile');$k.Imm(14,4);$k.Loop(0,14,'rows');[Weave]$w=[Weave]::WithLanes();for([int]$j=0;$j -lt 4;$j++){for([int]$c=0;$c -lt 2;$c++){$w.Store([RecurrenceKernels]::Times($w,$w.Load((8+$c),128*$j),(28+$c)),(16+$c),128*$j)}}
        $w.Into($k,[RecurrenceKernels]::Up(0,27));foreach($one in [int[]](8,9,16,17)){$k.I('addi',$one,$one,512)};$k.Op('endloop0');foreach($one in [int[]](8,9,16,17)){$k.R3('add',$one,$one,20)};$k.Op('endloop1');$k.Leave();return $k.Steps.ToArray()
    }
    # ---- a tile with the same number down its diagonal.   r0 = tile   r1 = the number, a half, twice   r2 = Constants
    static [hashtable[]] Diagonal([string]$Name){
        [StepList]$k=[StepList]::new($Name);$k.R2('vsplat',1,1);$k.Imm(14,16);$k.Loop(0,14,'rows');$k.Load('vload',0,2,0);$k.I('addi',2,2,128);$k.R3('vand',0,0,1);$k.Store('vstore',0,0,0);$k.I('addi',0,0,128);$k.Op('endloop0');$k.Op('return');return $k.Steps.ToArray()
    }
    # ---- tiles turned: number (r, c) of each goes to (c, r)
    # r0 = tiles of 64 rows by 128 columns   r1 = tiles of 128 rows by 64 columns   r4, r5 = as above for the first   r6, r7 = the same for the second
    static [hashtable[]] Turn([string]$Name){
        [StepList]$k=[StepList]::new($Name);$k.Enter();$k.I('addi',8,0,1024);$k.I('addi',9,1,1024);$k.I('addi',16,4,0);$k.I('addi',17,5,0);$k.I('addi',18,6,0);$k.I('addi',19,7,0);for([int]$n=2;$n -lt 7;$n++){$k.Imm($n,(1 -shl $n))};$k.Imm(13,2);$k.Loop(1,13,'rows');$k.I('addi',10,8,0);$k.I('addi',11,9,0);$k.Imm(14,4);$k.Loop(0,14,'tile')
        [Weave]$w=[Weave]::WithLanes();[int[]]$x=[int[]]::new(16);for([int]$j=0;$j -lt 16;$j++){$x[$j]=$w.Load(10,(128*$j-1024))}
        # a bit of the vector's number changes places with a bit of the place in it: 64, 32 and 16 bytes, then halves, words, halves and 8 bytes, which also turns the two halves of a word
        [int[]]$swaps=[int[]]@(8,6,4,5,2,4,1,1,1,2,1,1,1,3);for([int]$t=0;$t -lt 14;$t+=2){[int[]]$one=[int[]]@($swaps[$t],$swaps[$t+1]);
            [int]$bit=$one[0];for([int]$j=0;$j -lt 16;$j++){if($j -band $bit){continue};[int]$low=$x[$j];[int]$high=$x[$j+$bit];if($one[1] -eq 1){$x[$j]=$w.R3('vshuffe-h',$high,$low);$x[$j+$bit]=$w.R3('vshuffo-h',$high,$low)}else{[int]$p=[RecurrenceKernels]::Shuffle($w,$high,$low,$one[1]);$x[$j]=$p;$x[$j+$bit]=$p+1}}
        }
        for([int]$j=0;$j -lt 16;$j++){$w.Store($x[$j],11,(128*$j-1024))};$w.Into($k,[RecurrenceKernels]::Up(0,31));$k.R3('add',10,10,16);$k.R3('add',11,11,19);$k.Op('endloop0');$k.R3('add',8,8,17);$k.R3('add',9,9,18);$k.Op('endloop1');$k.Leave();return $k.Steps.ToArray()
    }
    # ---- reads to what the last matrix takes: each row by its own factor, then by the side numbers and their columns' gains
    # r0 = reads, tiles of 64 rows by 128 columns   r1 = side numbers, int32 rows 512 bytes apart   r2 = int32 rows to write, r3 bytes apart   r6 = 64 halves, a factor for each row   r7 = for each column what 1 of its side numbers is worth, 128 floats
    # r4, r5 = bytes between tiles, as above.   written = read factor side worth, cut to a whole number
    static [hashtable[]] Finish([string]$Name){
        [StepList]$k=[StepList]::new($Name);$k.Enter();[RecurrenceKernels]::Columns($k,8,0,4);$k.I('addi',12,1,0);$k.I('addi',13,2,0);$k.I('addi',19,7,0);for([int]$c=0;$c -lt 4;$c++){$k.Load('vload',(26+$c),19,128*$c)};$k.R3('add',16,2,3);$k.I('asl-i',17,3,1);$k.I('addi',18,5,-2048);$k.Imm(14,2);$k.Loop(1,14,'tile');$k.Imm(14,16);$k.Loop(0,14,'rows')
        $k.Load('load',22,6,0);$k.R2('vsplat',30,22);[Weave]$w=[Weave]::WithLanes()
        for([int]$c=0;$c -lt 4;$c++){
            [int]$a=[RecurrenceKernels]::One($w,'vcvt-sf-w',$w.Load(12,128*$c));[int]$b=[RecurrenceKernels]::One($w,'vcvt-sf-w',$w.Load(12,(512+128*$c)));[int]$side=[RecurrenceKernels]::One($w,'vconv-qf32-hf',[RecurrenceKernels]::Two($w,'vmpy-sf-qf32',$a,(26+$c),$b,(26+$c)))
            [int]$p=$w.R3('vmpy-hf-qf32',[RecurrenceKernels]::Times($w,$w.Load((8+$c),0),30),$side);for([int]$n=0;$n -lt 2;$n++){$w.Store([RecurrenceKernels]::One($w,'vcvt-w-sf',[RecurrenceKernels]::One($w,'vconv-qf32-sf',($p+$n))),(13+3*$n),128*$c)}
        }
        $w.Into($k,[RecurrenceKernels]::Up(0,25));$k.I('addi',6,6,4);$k.I('addi',12,12,1024);$k.R3('add',13,13,17);$k.R3('add',16,16,17);for([int]$c=0;$c -lt 4;$c++){$k.I('addi',(8+$c),(8+$c),128)};$k.Op('endloop0');for([int]$c=0;$c -lt 4;$c++){$k.R3('add',(8+$c),(8+$c),18)};$k.Op('endloop1');$k.Leave();return $k.Steps.ToArray()
    }
    # The same in halves, the numbers themselves instead of 2^23 times as much, two rows a vector as they are in the reads' tiles. r3 from two rows to the next two
    static [hashtable[]] FinishHalves([string]$Name){
        [StepList]$k=[StepList]::new($Name);$k.Enter();[RecurrenceKernels]::Columns($k,8,0,4);$k.I('addi',12,1,0);$k.I('addi',13,2,0);$k.I('addi',19,7,0);for([int]$c=0;$c -lt 4;$c++){$k.Load('vload',(26+$c),19,128*$c)};$k.I('addi',17,3,0);$k.Float(16,[Math]::Pow(2,-23));$k.R2('vsplat',31,16);$k.I('addi',18,5,-2048);$k.Imm(14,2);$k.Loop(1,14,'tile');$k.Imm(14,16);$k.Loop(0,14,'rows')
        $k.Load('load',22,6,0);$k.R2('vsplat',30,22);[Weave]$w=[Weave]::WithLanes()
        for([int]$c=0;$c -lt 4;$c++){
            [int]$a=[RecurrenceKernels]::One($w,'vcvt-sf-w',$w.Load(12,128*$c));[int]$b=[RecurrenceKernels]::One($w,'vcvt-sf-w',$w.Load(12,(512+128*$c)));[int]$side=[RecurrenceKernels]::One($w,'vconv-qf32-hf',[RecurrenceKernels]::Two($w,'vmpy-sf-qf32',$a,(26+$c),$b,(26+$c)))
            [int]$p=$w.R3('vmpy-hf-qf32',[RecurrenceKernels]::Times($w,$w.Load((8+$c),0),30),$side);[int]$one=[RecurrenceKernels]::One($w,'vconv-qf32-sf',$p);[int]$next=[RecurrenceKernels]::One($w,'vconv-qf32-sf',($p+1))
            $w.Store([RecurrenceKernels]::One($w,'vconv-qf32-hf',[RecurrenceKernels]::Two($w,'vmpy-sf-qf32',$one,31,$next,31)),13,128*$c)
        }
        $w.Into($k,[RecurrenceKernels]::Up(0,25));$k.I('addi',6,6,4);$k.I('addi',12,12,1024);$k.R3('add',13,13,17);for([int]$c=0;$c -lt 4;$c++){$k.I('addi',(8+$c),(8+$c),128)};$k.Op('endloop0');for([int]$c=0;$c -lt 4;$c++){$k.R3('add',(8+$c),(8+$c),18)};$k.Op('endloop1');$k.Leave();return $k.Steps.ToArray()
    }
    # The same two from gates that stand as halves (RowTiles without taps), in tiles as the reads do: everything stays two rows a vector, and nothing goes through floats but the columns' gains, once.
    # r0 to r7 as above, but r1 = the gates' tiles, r8 bytes from 32 columns to the next, their rows one tile behind the other   r9 = a float that the gains are multiplied by.   Gated to halves; GatedWholes to int32 rows, 2^23 times the numbers
    static [hashtable[]] Gated([string]$Name){return [RecurrenceKernels]::Gates($Name,$true)}
    static [hashtable[]] GatedWholes([string]$Name){return [RecurrenceKernels]::Gates($Name,$false)}
    hidden static [hashtable[]] Gates([string]$Name,[bool]$Halves){
        [StepList]$k=[StepList]::new($Name);$k.Enter();$k.I('addi',20,8,0);$k.R2('vsplat',31,9);[RecurrenceKernels]::Columns($k,8,0,4);[RecurrenceKernels]::Columns($k,24,1,20);$k.I('addi',13,2,0)
        for([int]$c=0;$c -lt 4;$c++){$k.Load('vload',0,7,128*$c);$k.R3('vmpy-sf-qf32',2,0,31);$k.R3('vmpy-sf-qf32',3,0,31);$k.R2('vconv-qf32-hf',(26+$c),2)}
        $k.I('addi',18,5,-2048);$k.Imm(14,2);if($Halves){$k.I('addi',17,3,0)}else{$k.R3('add',16,2,3);$k.I('asl-i',17,3,1);$k.Float(15,8388608);$k.R2('vsplat',31,15)};$k.Loop(1,14,'tile');$k.Imm(14,16);$k.Loop(0,14,'rows')
        $k.Load('load',22,6,0);$k.R2('vsplat',30,22);[Weave]$w=[Weave]::WithLanes()
        for([int]$c=0;$c -lt 4;$c++){
            [int]$read=[RecurrenceKernels]::Times($w,$w.Load((8+$c),0),30);[int]$gate=[RecurrenceKernels]::Times($w,$w.Load((24+$c),0),(26+$c))
            if($Halves){$w.Store([RecurrenceKernels]::Times($w,$read,$gate),13,128*$c);continue}
            [int]$p=$w.R3('vmpy-hf-qf32',$read,$gate);for([int]$n=0;$n -lt 2;$n++){$w.Store([RecurrenceKernels]::One($w,'vcvt-w-sf',[RecurrenceKernels]::One($w,'vconv-qf32-sf',$w.R3('vmpy-sf-qf32',[RecurrenceKernels]::One($w,'vconv-qf32-sf',($p+$n)),31))),(13+3*$n),128*$c)}
        }
        $w.Into($k,[RecurrenceKernels]::Up(0,25));$k.I('addi',6,6,4);$k.R3('add',13,13,17);if(!$Halves){$k.R3('add',16,16,17)};for([int]$c=0;$c -lt 4;$c++){$k.I('addi',(8+$c),(8+$c),128);$k.I('addi',(24+$c),(24+$c),128)};$k.Op('endloop0');for([int]$c=0;$c -lt 4;$c++){$k.R3('add',(8+$c),(8+$c),18)};$k.Op('endloop1');$k.Leave();return $k.Steps.ToArray()
    }
    # Two rows of 1,024 such halves, 32 vectors, as whole numbers of 2^-23. r0 the halves   r1 where the first row goes, the second 4,096 bytes on
    static [hashtable[]] Wholes([string]$Name){
        [StepList]$k=[StepList]::new($Name);$k.Enter();$k.Imm(4,0x7800);$k.R2('vsplat-h',30,4);$k.Float(4,256);$k.R2('vsplat',31,4);$k.Imm(5,4096);$k.R3('add',2,1,5);$k.Imm(4,8);$k.Loop(0,4,'four')
        [Weave]$w=[Weave]::WithLanes();for([int]$c=0;$c -lt 4;$c++){[int]$p=$w.R3('vmpy-hf-qf32',$w.Load(0,128*$c),30);for([int]$n=0;$n -lt 2;$n++){[int]$whole=$w.R3('vmpy-sf-qf32',[RecurrenceKernels]::One($w,'vconv-qf32-sf',($p+$n)),31);$w.Store([RecurrenceKernels]::One($w,'vcvt-w-sf',[RecurrenceKernels]::One($w,'vconv-qf32-sf',$whole)),(1+$n),128*$c)}}
        $w.Into($k,[RecurrenceKernels]::Up(0,29));foreach($at in [int[]](0,1,2)){$k.I('addi',$at,$at,512)};$k.Op('endloop0');$k.Leave();return $k.Steps.ToArray()
    }
}
