#requires -Version 7.4
# Vector kernels for ternary weights with a step size for each 128 inputs, as in Prism's PTQ1_0. See Kernels.ps1 for StepList.
#
# In memory a block of 128 weights is 28 bytes: 26 with five weights each, and a step. The matrix unit takes 2 bits a weight, so it is 32 there. The weights
# are unpacked on their way through fast memory, once for each block of tokens, and main memory only has to give 7 bits for each 8.
#
# A panel is 32 outputs by 256 inputs in 14 vectors: 13 of packed weights, then 64 steps of 16 bits, 2 o + b for output o and block b of 128 inputs.
# A byte holds the digits a b c d e, each 0, 1 or 2 for the weights -1, 0 and 1: ceil(256 (81 a + 27 b + 9 c + 3 d + e) / 243), the code of PTQ1_0. So 27 times it has
# a b c above its low 8 bits, and 9 times what stays has d e. Which weight a digit is was chosen to need the fewest steps here; Place says it.
class TernaryKernels {
    # Where digit g of vector n goes: 4 v + j, for 2-bit field j of all bytes of output vector v. -1 for the one digit of 65 that is left over (it is 1, so that the byte is legal).
    static [int] Place([int]$n,[int]$g){
        if($g -lt 3){ if($n -gt 2){ return 4*($n-3)+$g }; return 4*(3*$n+$g)+3 }              # a b c: whole in one output, or the fourth weight of three
        if($n -eq 12){ if($g -eq 3){ return 39 }; return -1 }
        return 4*(10+($n -shr 1))+2*($n -band 1)+$g-3
    }
    # The weight of field j in byte p of output vector v (0 to 15): block 8 (0 or 1), output o, input i of its 128. As the matrix unit reads 2-bit weights.
    static [int[]] Weight([int]$v,[int]$p,[int]$j){ return [int[]](($v -shr 3),($p -shr 2),(16*($v -band 7)+($p -band 3)+4*$j)) }
    # Tables for the lookups: seven vectors. a b c in fields 0 to 2; a, b or c alone in field 3; d e in fields 0 and 1, or 2 and 3; d alone in field 3.
    static [byte[]] Tables(){
        $all=[byte[]]::new(896); [int[]]$code=3,0,1
        for([int]$x=0;$x -lt 27;$x++){ [int]$a=$code[[Math]::Floor($x/9)]; [int]$b=$code[[Math]::Floor($x/3)%3]; [int]$c=$code[$x%3]; $all[2*$x]=$a+4*$b+16*$c; $all[128+2*$x]=64*$a; $all[256+2*$x]=64*$b; $all[384+2*$x]=64*$c }
        for([int]$x=0;$x -lt 9;$x++){ [int]$d=$code[[Math]::Floor($x/3)]; [int]$e=$code[$x%3]; $all[512+2*$x]=$d+4*$e; $all[640+2*$x]=16*$d+64*$e; $all[768+2*$x]=64*$d }
        return $all
    }
    # Packed weights to the matrix unit's 2 bits (weight.c: 0, 1, -2, -1).
    # r0 = panels, 1,792 bytes each   r1 = 2-bit weights, 2,048 bytes a panel: 1,024 for each block of 128 inputs   r2 = panels   r3 = steps, 128 bytes a panel   r4 = Tables
    static [hashtable[]] Unpack([string]$Name){
        $k=[StepList]::new($Name); foreach($n in 0..6){ $k.Load('vload',25+$n,4,128*$n) }; $k.Imm(5,0x1B1B1B1BL); $k.Imm(6,0x09090909L); $k.Imm(7,0)
        $k.I('addi',8,0,896); $k.I('addi',9,1,1024); $k.Loop(0,2,'panel'); $w=[Weave]::new(); [int]$three=0; [int]$single=0; $half=@{}
        foreach($n in 0,3,4,5,1,6,7,8,2,9,10,11,12){
            [int]$x=$w.By('vmpy-hh-ub-ub',$w.Load($n -lt 7 ? 0 : 8,128*($n%7)),5); [int]$abc=$w.R3('vshuffo-b',$x+1,$x)
            [int]$y=$w.By('vmpy-hh-ub-ub',$w.R3('vshuffe-b',$x+1,$x),6); [int]$de=$w.R3('vshuffo-b',$y+1,$y)
            if($n -lt 3){ $three=$abc; $single=0 }
            else{ [int]$out=$n-3; [int]$fourth=$n -lt 12 ? $w.Look($three,26+$single,7) : $w.Look($de,31,7); $single++; $w.Store($w.R3('vor',$w.Look($abc,25,7),$fourth),$out -lt 8 ? 1 : 9,128*($out%8)) }
            if($n -lt 12){ [int]$pair=$n -shr 1; [int]$two=$w.Look($de,29+($n -band 1),7); if($half.ContainsKey($pair)){ $w.Store($w.R3('vor',$half[$pair],$two),9,128*(2+$pair)) }else{ $half[$pair]=$two } }
        }
        $w.Store($w.Load(8,768),3,0); $w.Into($k,0..24)
        $k.I('addi',3,3,128); foreach($r in 0,8){ $k.I('addi',$r,$r,1792) }; foreach($r in 1,9){ $k.I('addi',$r,$r,2048) }
        $k.Op('endloop0'); $k.Op('return'); return $k.Steps.ToArray()
    }
    # The steps of a panel, 2 o + b, as two vectors: the first block's twice each, then the second's.
    # r0 = steps, 128 bytes a panel   r1 = twice as many   r2 = panels
    static [hashtable[]] TwinSteps([string]$Name){
        $k=[StepList]::new($Name); $k.Loop(0,2,'panel'); $k.Load('vload',0,0,0); $k.R3('vshuffe-h',1,0,0); $k.R3('vshuffo-h',2,0,0); $k.StorePair(1,1); $k.I('addi',0,0,128); $k.I('addi',1,1,256); $k.Op('endloop0'); $k.Op('return'); return $k.Steps.ToArray() }
    # Sums of blocks times their steps:  y[row, o] += sum over blocks b of  step[b, o] p[b, row, o]     64 rows, 32 outputs, int32 that wraps around
    # The matrix unit leaves p in two tiles of bytes, low and high, as :after.ub writes 64 rows: byte 128 (row / 4) + 4 o + row % 4. |p| is at most 128 times 255, so it fits 16 bits.
    # r0 = low tiles, 2,048 bytes a block   r1 = high tiles   r2 = steps from TwinSteps   r3 = y, 128 bytes a row   r4 = groups of four blocks
    static [hashtable[]] AddSteps([string]$Name){
        $k=[StepList]::new($Name); $k.Enter(); $k.Imm(5,4); $k.Loop(1,5,'rows'); $k.I('addi',6,0,0); $k.I('addi',7,1,0); $k.I('addi',8,2,0); foreach($n in 1..3){ $k.I('addi',8+$n,3,512*$n) }
        foreach($v in 0..3){ foreach($q in 0..3){ $k.Load('vload',4*$v+(0,2,1,3)[$q],$v ? 8+$v : 3,128*$q) } }
        $k.Loop(0,4,'blocks'); foreach($n in 1..3){ $k.I('addi',11+$n,6,2048*$n); $k.I('addi',14+$n,7,2048*$n) }; $w=[Weave]::new()
        foreach($b in 0..3){ [int]$s=$w.Load(8,128*$b)
            foreach($v in 0..3){ [int]$l=$w.Load($b ? 11+$b : 6,128*$v); [int]$h=$w.Load($b ? 14+$b : 7,128*$v); $w.More('vmpy-acc-ww-h-h',4*$v,$w.R3('vshuffe-b',$h,$l),$s); $w.More('vmpy-acc-ww-h-h',4*$v+2,$w.R3('vshuffo-b',$h,$l),$s) } }
        $w.Into($k,16..31); foreach($r in 6,7){ $k.I('addi',$r,$r,8192) }; $k.I('addi',8,8,512); $k.Op('endloop0')
        foreach($v in 0..3){ foreach($q in 0..3){ $k.Store('vstore',4*$v+(0,2,1,3)[$q],$v ? 8+$v : 3,128*$q) } }
        $k.I('addi',3,3,2048); foreach($r in 0,1){ $k.I('addi',$r,$r,512) }; $k.Op('endloop1'); $k.Leave(); return $k.Steps.ToArray()
    }
    # Walsh-Hadamard transform of 1,024 channels, in place and exact:  y[c] = sum over d of (-1)^(ones in c and d) x[d]
    # Channels are 128 bytes apart, 32 rows of int32 side by side; more rows are more calls. Sums grow by at most 10 bits. In the model it is divided by 32, which belongs to the scale.
    # r0 = the 1,024 vectors. First sixteens of neighbors, then eights 16 and 128 channels apart.
    static [hashtable[]] Hadamard([string]$Name){
        $k=[StepList]::new($Name); $k.Enter(); $k.Imm(5,64); $k.I('addi',6,0,1024); $k.Loop(0,5,'near'); $w=[Weave]::new(); [int[]]$x=foreach($n in 0..15){ $w.Load(6,128*($n-8)) }
        $x=[TernaryKernels]::Turn($w,$x); foreach($n in 0..15){ $w.Store($x[$n],6,128*($n-8)) }; $w.Into($k,0..31); $k.I('addi',6,6,2048); $k.Op('endloop0')
        foreach($far in 16,128){ [int]$sets=128/$far
            $k.Imm(5,$sets); $k.Loop(1,5,"set$far"); foreach($n in 0..7){ if($n -lt 2){ $k.I('addi',6+$n,0,128*$far*$n) }else{ $k.Imm(4,128*$far*$n); $k.R3('add',6+$n,0,4) } }; $k.Imm(5,$far/4); $k.Loop(0,5,"far$far"); $w=[Weave]::new()
            foreach($c in 0..3){ $x=foreach($n in 0..7){ $w.Load(6+$n,128*$c) }; $x=[TernaryKernels]::Turn($w,$x); foreach($n in 0..7){ $w.Store($x[$n],6+$n,128*$c) } }
            $w.Into($k,0..31); foreach($n in 0..7){ $k.I('addi',6+$n,6+$n,512) }; $k.Op('endloop0'); if($sets -gt 1){ $k.I('addi',0,0,16384) }else{ $k.Imm(4,0) }; $k.Op('endloop1'); if($sets -gt 1){ $k.Imm(4,-16384*$sets); $k.R3('add',0,0,4) } }
        $k.Leave(); return $k.Steps.ToArray()
    }
    static [int[]] Turn([Weave]$w,[int[]]$x){ [int[]]$y=$x.Clone(); for([int]$h=1;$h -lt $y.Length;$h*=2){ for([int]$n=0;$n -lt $y.Length;$n++){ if($n -band $h){ continue }; [int]$a=$y[$n]; [int]$b=$y[$n+$h]; $y[$n]=$w.R3('vadd-w',$a,$b); $y[$n+$h]=$w.R3('vsub-w',$a,$b) } }; return $y }
}
