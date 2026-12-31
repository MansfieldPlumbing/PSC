#requires -Version 7.4
# Vector kernels for Hexagon V73, HVX integers only (128-byte vectors), as step tables for PSC's Hexagon faculty: [HexagonStep]::FromTables
# makes them typed steps, [HexagonPackets]::Group makes packets, [HexagonLibrary]::Create a library. README.md says what each is for,
# how exact it is and what it costs. Test-Kernels.ps1 checks all of them. None has run on a phone.
#
# Tensors are 16-bit in tile order: tiles of 32 rows, each of blocks of 32 channels (2,048 bytes a block), biased u16, two rows a vector:
# word lane j is channel j, the even row in the low half and the odd row in the high half. A size that a kernel does not fix is in the record
# that r2 points at. All addresses are 128-byte aligned. A kernel called with a label name can stand in one library with others.

# Writes steps. Names of operations and fields are those of PSC's catalog.
class StepList {
    [Collections.Generic.List[hashtable]]$Steps=[Collections.Generic.List[hashtable]]::new()
    [string]$Name
    StepList([string]$name){ $this.Name=$name }
    [void] Imm([int]$r,[long]$v){ $u=[long]($v -band 0xffffffffL); $this.Steps.Add(@{Op='lo';x=$r;i=($u -band 65535)}); $this.Steps.Add(@{Op='hi';x=$r;i=($u -shr 16)}) }
    [void] Float([int]$r,[double]$v){ $this.Imm($r,[BitConverter]::SingleToUInt32Bits([float]$v)) }
    [void] R3([string]$op,[int]$d,[int]$a,[int]$b){ $this.Steps.Add(@{Op=$op;d=$d;s=$a;t=$b}) }
    [void] R2([string]$op,[int]$d,[int]$a){ $this.Steps.Add(@{Op=$op;d=$d;s=$a}) }
    [void] I([string]$op,[int]$d,[int]$a,[long]$i){ $this.Steps.Add(@{Op=$op;d=$d;s=$a;i=$i}) }
    [void] Shuffle([int]$d,[int]$a,[int]$b,[int]$r){ $this.Steps.Add(@{Op='vshuff';d=$d;s=$a;t=$b;r=$r}) }
    [void] Align([int]$d,[int]$a,[int]$b,[int]$r){ $this.Steps.Add(@{Op='valign';d=$d;s=$a;t=$b;r=$r}) }
    [void] Look([string]$op,[int]$d,[int]$a,[int]$v,[int]$x){ $this.Steps.Add(@{Op=$op;d=$d;s=$a;v=$v;x=$x}) }
    [void] Load([string]$op,[int]$d,[int]$at,[int]$offset){ $this.Steps.Add(@{Op=$op;d=$d;s=$at;Offset=$offset}) }
    [void] Store([string]$op,[int]$t,[int]$at,[int]$offset){ $this.Steps.Add(@{Op=$op;s=$at;t=$t;Offset=$offset}) }
    [void] Op([string]$op){ $this.Steps.Add(@{Op=$op}) }
    [void] Label([string]$n){ $this.Steps.Add(@{Op='label';Name="$($this.Name)_$n"}) }
    [void] Loop([int]$n,[int]$count,[string]$to){ $this.Steps.Add(@{Op="loop$n-r";s=$count;Label="$($this.Name)_$to"}); $this.Label($to) }
    # Counts r{r} down and goes back while it is above 0; r14 is lost.
    [void] Until([int]$r,[string]$to){ $this.I('addi',$r,$r,-1); $this.Imm(14,0); $this.Steps.Add(@{Op='gtu';d=0;s=$r;t=14}); $this.Steps.Add(@{Op='jump-p';u=0;Label="$($this.Name)_$to"}) }
    # Keeps r16 to r27, which belong to the caller.
    [void] Enter(){ $this.Steps.Add(@{Op='allocframe';Bytes=48}); foreach($k in 0..5){ $this.Store('store-d',16+2*$k,29,8*$k) } }
    [void] Leave(){ foreach($k in 0..5){ $this.Load('load-d',16+2*$k,29,8*$k) }; $this.Op('dealloc-return') }
    # A complex number is two vectors, v{n} and v{n+1}.
    [void] LoadPair([int]$d,[int]$at){ $this.Load('vload',$d,$at,0); $this.Load('vload',$d+1,$at,128) }
    [void] StorePair([int]$at,[int]$t){ $this.Store('vstore',$t,$at,0); $this.Store('vstore',$t+1,$at,128) }
    # v{d} = v{a} v{b}, Q31, rounded.
    [void] Multiply([int]$d,[int]$a,[int]$b){ $this.R3('vmpye-w-uh',$d,$a,$b); $this.R3('vmpyo-acc-w-h-rnd-sat-shift',$d,$a,$b) }
    # Complex product of v{a} and v{w} in v{d}; v{d+2}, v{d+3} are lost.
    [void] Turn([int]$d,[int]$a,[int]$w){
        $this.Multiply($d,$a,$w); $this.Multiply($d+2,$a+1,$w+1); $this.Multiply($d+1,$a,$w+1); $this.Multiply($d+3,$a+1,$w)
        $this.R3('vsub-w',$d,$d,$d+2); $this.R3('vadd-w',$d+1,$d+1,$d+3)
    }
    # One complex constant from r{from} into every lane of v{to}, v{to+1}; r8, r9 are lost.
    [void] Spread([int]$from,[int]$offset,[int]$to){ $this.Load('load',8,$from,$offset); $this.Load('load',9,$from,$offset+4); $this.R2('vsplat',$to,8); $this.R2('vsplat',$to+1,9) }
    # Gains of two rows, floats in r{g}, r{g+1}, as one vector of 16-bit pairs v{v} and shifts in r{k}, r{k+1}: gain = mantissa / 2^shift. Leaves the
    # mantissas as floats in r{g}, r{g+1} and 2^shift in r{f}, r{f+1}. r14, r15 and v{v+1} are lost.
    [void] Gains([int]$g,[int]$k,[int]$f,[int]$v){
        foreach($q in 0,1){
            $this.I('lsr-i',14,$g+$q,23); $this.Imm(15,141); $this.R3('sub',$k+$q,15,14)
            $this.I('addi',14,$k+$q,127); $this.I('asl-i',$f+$q,14,23); $this.R3('sfmpy',$g+$q,$g+$q,$f+$q)
            $this.R2('conv-sf2w-chop',14+$q,$g+$q); $this.R2('vsplat-h',$v+$q,14+$q)
        }
        $this.R3('vshuffe-h',$v,$v+1,$v)
    }
    # r{y} = 1 / sqrt(r{x}) by a guess and three Newton steps; r{x} becomes half of itself, r{t} is lost. half and three hold 0.5 and 1.5.
    [void] InverseRoot([int]$y,[int]$x,[int]$t,[int]$half,[int]$three){
        $this.R3('sfmpy',$x,$x,$half)
        foreach($n in 0..2){ $this.R3('sfmpy',$t,$y,$y); $this.R3('sfmpy',$t,$t,$x); $this.R3('sfsub',$t,$three,$t); $this.R3('sfmpy',$y,$y,$t) }
    }
}
# Puts the steps of straight-line vector code in an order that fills packets, and gives them registers. PSC's packer keeps the registers it is given, so when many short
# chains share few registers, how they were given out decides how many of them can overlap. Values are numbers from 100 up; New gives one, and a pair is a value and the next.
# It goes packet by packet and takes the oldest multiplies that fit, then loads and stores, then the rest, by the packer's own rules: four steps and four pipes, two pipes for multiplies, one shift or lookup, one
# access to memory, and a result ready one packet later, or two for a multiply, a shift or a lookup. A shuffle of a pair takes two pipes and has no multiply beside it.
class WeaveStep { [hashtable]$Step; [int[]]$Reads; [int]$Writes=-1; [bool]$Pair; [int]$Pipes=1; [string]$Kind; [bool]$Done }
class Weave {
    [Collections.Generic.List[WeaveStep]]$Steps=[Collections.Generic.List[WeaveStep]]::new(); [int]$Next=100; [int]$Packets
    [int] New(){ $this.Next+=2; return $this.Next-2 }
    # The step's fields as in StepList, with values or fixed registers.
    [void] Add([hashtable]$step,[int]$writes,[int[]]$reads){
        $w=[WeaveStep]::new(); $w.Step=$step; $w.Writes=$writes; $w.Reads=$reads; [string]$op=$step.Op; $w.Pair=$op -like 'vmpy*-ww-*' -or $op -like 'vmpy-hh-*' -or $op -eq 'vshuff'
        if($op -in 'vload','vstore'){ $w.Kind='memory' }elseif($op -match '^v(r|d)?mpy'){ $w.Kind='multiply'; $w.Pipes=$op -like 'vrmpy*' -or $op -eq 'vmpy-h-rnd-sat' ? 1 : 2 }elseif($op -match '^v(as[lr]|lsr|lut32|packe)'){ $w.Kind='shift' }elseif($op -eq 'vshuff'){ $w.Kind='shift'; $w.Pipes=2 }else{ $w.Kind='any' }
        $this.Steps.Add($w) }
    [int] Load([int]$at,[int]$offset){ [int]$d=$this.New(); $this.Add(@{Op='vload';d=$d;s=$at;Offset=$offset},$d,@()); return $d }
    [void] Store([int]$t,[int]$at,[int]$offset){ $this.Add(@{Op='vstore';t=$t;s=$at;Offset=$offset},-1,@($t)) }
    [int] R3([string]$op,[int]$a,[int]$b){ [int]$d=$this.New(); $this.Add(@{Op=$op;d=$d;s=$a;t=$b},$d,@($a,$b)); return $d }
    [int] One([string]$op,[int]$a){ [int]$d=$this.New(); $this.Add(@{Op=$op;d=$d;s=$a},$d,@($a)); return $d }
    # The second operand is a scalar register.
    [int] By([string]$op,[int]$a,[int]$r){ [int]$d=$this.New(); $this.Add(@{Op=$op;d=$d;s=$a;t=$r},$d,@($a)); return $d }
    [int] Look([int]$a,[int]$table,[int]$r){ [int]$d=$this.New(); $this.Add(@{Op='vlut32';d=$d;s=$a;v=$table;x=$r},$d,@($a,$table)); return $d }
    # A pair: the words of a and b in turns, a's first. r holds -4.
    [int] Zip([int]$a,[int]$b,[int]$r){ [int]$d=$this.New(); $this.Add(@{Op='vshuff';d=$d;s=$b;t=$a;r=$r},$d,@($a,$b)); return $d }
    # Adds to value d in place.
    [void] More([string]$op,[int]$d,[int]$a,[int]$b){ $this.Add(@{Op=$op;d=$d;s=$a;t=$b},$d,@($d,$a,$b)) }
    # Writes the steps to k, with registers from the free ones.
    [void] Into([StepList]$k,[int[]]$free){
        [int]$n=$this.Steps.Count; [bool[]]$open=[bool[]]::new(32); foreach($r in $free){ $open[$r]=$true }; $place=@{}; $ready=@{}; $left=@{}; $wide=@{}
        foreach($w in $this.Steps){ foreach($r in $w.Reads){ if($r -ge 100){ $left[$r -band -2]=1+$left[$r -band -2] } }; if($w.Writes -ge 100){ $wide[$w.Writes]=$wide[$w.Writes] -or $w.Pair } }
        [int]$done=0; [int]$packet=0; [int]$first=0; [int]$still=0
        while($done -lt $n){ [int]$have=0; [int]$pipes=0; [int]$products=0; [bool]$shift=$false; [bool]$memory=$false; $written=@{}; $new=@{}
            foreach($turn in 'multiply','memory','rest'){ for([int]$i=$first;$i -lt $n -and $have -lt 4;$i++){ $w=$this.Steps[$i]; if($w.Done){ if($i -eq $first){ $first++ }; continue }; if($turn -ne 'rest' -and $w.Kind -ne $turn){ continue }
                [bool]$fits=$pipes+$w.Pipes -le 4
                if($w.Kind -eq 'memory'){ $fits=$fits -and !$memory }elseif($w.Kind -eq 'shift'){ $fits=$fits -and !$shift -and ($w.Pipes -eq 1 -or !$products) }elseif($w.Kind -eq 'multiply'){ $fits=$fits -and $products+$w.Pipes -le 2 }
                # Loads leave three registers free, or nothing could use what they brought.
                if($turn -eq 'memory' -and $w.Writes -ge 100){ [int]$spare=0; foreach($o in $open){ if($o){ $spare++ } }; $fits=$fits -and $spare -gt 3 }
                if($fits){ foreach($r in $w.Reads){ if($r -lt 100){ continue }; [int]$v=$r -band -2; if(!$place.ContainsKey($v) -or $new.ContainsKey($v)){ $fits=$false; break }; [int]$wait=$w.Kind -in 'multiply','shift' -and $r -ne $w.Writes ? 2 : 1; if($ready[$v]+$wait -gt $packet){ $fits=$false; break } } }
                # An accumulator keeps the order of its additions.
                if($fits -and $w.Writes -ge 100 -and $w.Writes -in $w.Reads){ for([int]$e=$first;$e -lt $i;$e++){ if(!$this.Steps[$e].Done -and $this.Steps[$e].Writes -eq $w.Writes){ $fits=$false; break } } }
                elseif($fits -and $w.Reads.Length){ for([int]$e=$first;$e -lt $i;$e++){ $x=$this.Steps[$e]; if(!$x.Done -and $x.Writes -ge 100 -and ($x.Writes -in $w.Reads -or $x.Writes+1 -in $w.Reads)){ $fits=$false; break } } }
                if(!$fits){ continue }
                # What this step reads last is free for what it writes.
                $gone=@{}; foreach($r in $w.Reads){ if($r -ge 100){ $gone[$r -band -2]=1+$gone[$r -band -2] } }; $freed=@(foreach($v in $gone.Keys){ if($left[$v] -eq $gone[$v] -and $v -ne $w.Writes){ $v } })
                foreach($v in $freed){ $open[$place[$v]]=$true; if($wide[$v]){ $open[$place[$v]+1]=$true } }
                if($w.Writes -ge 100 -and !$place.ContainsKey($w.Writes)){ [int]$found=-1
                    if($wide[$w.Writes]){ for([int]$r=0;$r -lt 32;$r+=2){ if($open[$r] -and $open[$r+1]){ $found=$r; break } } }
                    else{ for([int]$r=0;$r -lt 32;$r++){ if($open[$r] -and !$open[$r -bxor 1]){ $found=$r; break } }; if($found -lt 0){ for([int]$r=0;$r -lt 32;$r++){ if($open[$r]){ $found=$r; break } } } }
                    if($found -lt 0){ foreach($v in $freed){ $open[$place[$v]]=$false; if($wide[$v]){ $open[$place[$v]+1]=$false } }; continue }
                    $place[$w.Writes]=$found; $open[$found]=$false; if($wide[$w.Writes]){ $open[$found+1]=$false }; $new[$w.Writes]=$true }
                foreach($v in $gone.Keys){ $left[$v]-=$gone[$v] }
                if($w.Writes -ge 100){ $ready[$w.Writes]=$packet; if(!$left[$w.Writes]){ throw 'A value that nothing reads.' } }
                foreach($f in 'd','s','t','v'){ if($w.Step[$f] -ge 100 -and !($f -in 's' -and $w.Kind -eq 'memory')){ [int]$v=$w.Step[$f]; $w.Step[$f]=$place[$v -band -2]+($v -band 1) } }
                $k.Steps.Add($w.Step); $w.Done=$true; $done++; $have++; $pipes+=$w.Pipes; if($w.Kind -eq 'memory'){ $memory=$true }elseif($w.Kind -eq 'shift'){ $shift=$true; if($w.Pipes -eq 2){ $products=2 } }elseif($w.Kind -eq 'multiply'){ $products+=$w.Pipes }
            } }
            if($have){ $still=0 }elseif(++$still -gt 4){ throw "$($n-$done) steps are left and there are no registers for them." }; $packet++ }
        $this.Packets=$packet
    }
}


class VectorKernels {
    # ---- Real FFT ----
    # 32 transforms at once: a vector holds one bin or one sample of 32 signals, so nothing moves across lanes. Half as many complex points,
    # in place from bit-reversed order, halved at every stage. Points is a power of two from 128 to 16,384.
    #   inverse  x[n] = sum X[k] e^(+2 pi i k n / Points) / Points       forward  X[k] = sum x[n] e^(-2 pi i k n / Points) / (Points / 2)
    # A bin is 256 bytes: 32 int32 real parts, then 32 imaginary. A sample is 128 bytes: 32 int32.
    #   inverse  r0 = X, Points/2 + 1 bins, each part below 2^28.5; the imaginary parts of the first and last must be 0     r1 = x
    #   forward  r0 = x, below 2^29     r1 = X          both  r2 = RealFftTable; r1 is also the working memory, 128 Points + 256 bytes
    static [byte[]] RealFftTable([int]$Points,[bool]$Forward){
        [VectorKernels]::CheckPoints($Points); [int]$m=$Points/2; [int]$bits=[Math]::Log2($m)
        $bytes=[byte[]]::new(20*$m); [double]$half=1073741824.0; [double]$sign=$Forward ? -1 : 1    # half of 2^31: a product carries its stage's halving
        for([int]$k=0;$k -lt $m;$k++){
            [int]$back=0; for([int]$b=0;$b -lt $bits;$b++){ if($k -band (1 -shl $b)){ $back=$back -bor (1 -shl ($bits-1-$b)) } }
            [double]$a=2*[Math]::PI*$k/$Points
            [BitConverter]::GetBytes([int](256*$back)).CopyTo($bytes,16*$k); [BitConverter]::GetBytes([int][Math]::Round($half*[Math]::Cos($a))).CopyTo($bytes,16*$k+4); [BitConverter]::GetBytes([int][Math]::Round($sign*$half*[Math]::Sin($a))).CopyTo($bytes,16*$k+8)
        }
        for([int]$k=0;$k -lt $m/2;$k++){
            [double]$a=2*[Math]::PI*$k/$m
            [BitConverter]::GetBytes([int][Math]::Round($half*[Math]::Cos($a))).CopyTo($bytes,16*$m+8*$k); [BitConverter]::GetBytes([int][Math]::Round($sign*$half*[Math]::Sin($a))).CopyTo($bytes,16*$m+8*$k+4)
        }
        return $bytes
    }
    static [void] CheckPoints([int]$Points){ if($Points -lt 128 -or $Points -gt 16384 -or ($Points -band ($Points-1))){ throw [ArgumentOutOfRangeException]::new('Points','A power of two from 128 to 16,384.') } }
    static [hashtable[]] RealFft([string]$Name,[int]$Points,[bool]$Forward){
        [VectorKernels]::CheckPoints($Points); [int]$m=$Points/2; $k=[StepList]::new($Name); $k.Imm(10,1)
        # In from bit-reversed order. The inverse also folds the bins into complex points on the way.
        $k.Imm(6,$m); $k.I('addi',3,0,0); $k.I('addi',5,2,0); if(!$Forward){ $k.Imm(4,256*$m); $k.R3('add',4,0,4) }
        $k.Loop(0,6,'in'); $k.Load('load',7,5,0); $k.R3('add',7,1,7)
        if($Forward){ $k.LoadPair(0,3); $k.StorePair(7,0) }
        else{
            $k.Spread(5,4,28); $k.LoadPair(0,3); $k.LoadPair(2,4)
            $k.R3('vadd-w',4,0,2); $k.R3('vsub-w',5,1,3)          # X[k] + conj X[m-k]
            $k.R3('vsub-w',6,0,2); $k.R3('vadd-w',7,1,3)          # X[k] - conj X[m-k]
            $k.Turn(8,6,28); $k.R3('vasr-w',4,4,10); $k.R3('vasr-w',5,5,10)
            $k.R3('vsub-w',14,4,9); $k.R3('vadd-w',15,5,8); $k.StorePair(7,14); $k.I('addi',4,4,-256)
        }
        $k.I('addi',3,3,256); $k.I('addi',5,5,16); $k.Op('endloop0')
        # The first two stages as one, with no product: turns of 1 and i (inverse) or -i (forward).
        [int[]]$point=0,3,4,5; $k.Imm(7,2); $k.Imm(6,$m/4); foreach($p in 0..3){ $k.I('addi',$point[$p],1,256*$p) }
        $k.Loop(0,6,'four')
        foreach($p in 0..3){ $k.LoadPair(2*$p,$point[$p]) }; foreach($q in 0..7){ $k.R3('vasr-w',$q,$q,7) }
        foreach($q in 0,1){ $k.R3('vadd-w',8+$q,$q,2+$q); $k.R3('vsub-w',10+$q,$q,2+$q); $k.R3('vadd-w',12+$q,4+$q,6+$q); $k.R3('vsub-w',14+$q,4+$q,6+$q) }
        foreach($q in 0,1){ $k.R3('vadd-w',16+$q,8+$q,12+$q); $k.R3('vsub-w',20+$q,8+$q,12+$q) }
        [string]$plus=$Forward ? 'vadd-w' : 'vsub-w'; [string]$minus=$Forward ? 'vsub-w' : 'vadd-w'
        $k.R3($plus,18,10,15); $k.R3($minus,19,11,14); $k.R3($minus,22,10,15); $k.R3($plus,23,11,14)
        foreach($p in 0..3){ $k.StorePair($point[$p],16+2*$p) }; foreach($p in 0..3){ $k.I('addi',$point[$p],$point[$p],1024) }
        $k.Op('endloop0')
        # The other stages, two butterflies at a time. Up to 16 apart the turn stays and the groups move; from 32 on the other way round.
        $k.Imm(11,16*$m); $k.R3('add',11,2,11)
        for([int]$h=4;$h -lt $m;$h*=2){
            [int]$groups=$m/2/$h; [bool]$few=$h -lt 32; [int]$step=$few ? 512*$h : 256
            $k.I('addi',3,1,0); $k.I('addi',5,11,0); $k.Imm(12,256*$h); $k.Imm(7,8*$groups)
            $k.Imm(28,2*$step); $k.Imm(6,($few ? $groups : $h)/2); $k.Imm(4,$few ? $h : $groups)
            $k.Loop(1,4,"h${h}_outer")
            if($few){ $k.Spread(5,0,28); $k.R3('add',5,5,7) }else{ $k.I('addi',5,11,0) }
            $k.I('addi',0,3,0); $k.R3('add',2,3,12); $k.Imm(13,$step); $k.R3('add',14,2,13); $k.R3('add',13,0,13)     # r0, r2 one butterfly; r13, r14 the next
            $k.Loop(0,6,"h${h}_inner")
            if(!$few){ $k.Spread(5,0,28); $k.R3('add',5,5,7); $k.Spread(5,0,30); $k.R3('add',5,5,7) }
            $k.LoadPair(0,0); $k.LoadPair(2,2); $k.LoadPair(14,13); $k.LoadPair(16,14)
            $k.Turn(4,2,28); $k.Turn(18,16,$few ? 28 : 30)
            foreach($b in 0,14){
                $k.R3('vasr-w',$b,$b,10); $k.R3('vasr-w',$b+1,$b+1,10)
                $k.R3('vadd-w',$b+8,$b,$b+4); $k.R3('vadd-w',$b+9,$b+1,$b+5); $k.R3('vsub-w',$b+10,$b,$b+4); $k.R3('vsub-w',$b+11,$b+1,$b+5)
            }
            $k.StorePair(0,8); $k.StorePair(2,10); $k.StorePair(13,22); $k.StorePair(14,24)
            foreach($r in 0,2,13,14){ $k.R3('add',$r,$r,28) }
            $k.Op('endloop0')
            if($few){ $k.I('addi',3,3,256) }else{ $k.R3('add',3,3,12); $k.R3('add',3,3,12) }
            $k.Op('endloop1')
        }
        if($Forward){
            # Unfolds the complex points into bins, two at a time from both ends.
            $k.I('addi',3,1,0); $k.Imm(4,256*$m); $k.R3('add',4,1,4); $k.Imm(5,16*$m); $k.R3('sub',5,11,5); $k.Imm(6,$m/2+1)
            $k.LoadPair(0,3); $k.StorePair(4,0)
            $k.Loop(0,6,'out'); $k.Spread(5,4,28); $k.LoadPair(0,3); $k.LoadPair(2,4)
            $k.R3('vadd-w',4,0,2); $k.R3('vsub-w',5,1,3)          # Z[k] + conj Z[m-k]
            $k.R3('vadd-w',6,1,3); $k.R3('vsub-w',7,2,0)          # (Z[k] - conj Z[m-k]) / i
            $k.Turn(8,6,28); $k.R3('vasr-w',4,4,10); $k.R3('vasr-w',5,5,10)
            $k.R3('vadd-w',14,4,8); $k.R3('vadd-w',15,5,9); $k.R3('vsub-w',16,4,8); $k.R3('vsub-w',17,9,5)
            $k.StorePair(3,14); $k.StorePair(4,16)
            $k.I('addi',3,3,256); $k.I('addi',4,4,-256); $k.I('addi',5,5,16); $k.Op('endloop0')
        }
        $k.Op('return'); return $k.Steps.ToArray()
    }

    # ---- Norm, GLU, scale and add in one pass ----
    #   y = y + (a[c] x[c] + b[c]) sigmoid(a[c'] x[c'] + b[c'])      values c in the first half of x, gates c' in the second
    # A group norm's scale and offset, and a layer scale, all go into a and b: a = weight scale / sigma, b = (offset - mean weight / sigma) scale.
    # r0 = x, tiles of 2 Blocks blocks, values first     r1 = y, tiles of Blocks blocks, changed in place
    # r2 = record: words 0 to 3 tiles, value shift, gate shift, product shift, word 4 half of the product shift's unit; at 128 SigmoidTable; at
    #      384 + 512 b for block b: value gain (int16, each channel twice), value offset (int32), gate gain, gate offset
    #   value = (x gain + offset) >> value shift, saturated, in units of y's step times 2^(15 - product shift): a value can be far larger than
    #           what its gate lets through     gate = (x gain + offset) >> gate shift, saturated, 4,096 = 1
    # The shifts are run-time numbers because sigma is.
    static [byte[]] SigmoidTable(){
        # 64 straight pieces over -8 .. 8, off by at most 3.8e-4: value and rise, Q15. Read by a 6-bit two's complement number; vlut16 takes
        # entries 0 to 31 from the even halfwords and 32 to 63 from the odd ones.
        $bytes=[byte[]]::new(256)
        for([int]$n=0;$n -lt 64;$n++){
            [double]$a=($n -lt 32 ? $n : $n-64)/4.0; [double]$y0=1/(1+[Math]::Exp(-$a)); [double]$y1=1/(1+[Math]::Exp(-$a-0.25)); [double]$mid=1/(1+[Math]::Exp(-$a-0.125))-($y0+$y1)/2
            [int]$at=$n -lt 32 ? 4*$n : 4*($n-32)+2
            [BitConverter]::GetBytes([int16][Math]::Min(32767,[Math]::Round(32768*($y0+$mid/2)))).CopyTo($bytes,$at); [BitConverter]::GetBytes([int16][Math]::Round(32768*($y1-$y0))).CopyTo($bytes,128+$at)
        }
        return $bytes
    }
    # Part: the tiles come in r4 and not from the record, so that threads can share a tensor's tables, each with tiles of its own.
    static [hashtable[]] NormGlu([string]$Name,[int]$Blocks){ return [VectorKernels]::NormGlu($Name,$Blocks,$false) }
    static [hashtable[]] NormGlu([string]$Name,[int]$Blocks,[bool]$Part){
        if($Blocks -lt 1 -or $Blocks -gt 64){ throw [ArgumentOutOfRangeException]::new('Blocks') }
        $k=[StepList]::new($Name); $k.Steps.Add(@{Op='allocframe';Bytes=8}); $k.Store('store-d',16,29,0)
        $k.Imm(6,0x80008000L); $k.R2('vsplat',31,6); $k.Imm(6,0x3F3F3F3FL); $k.R2('vsplat',30,6); $k.Imm(6,0x03FF03FFL); $k.R2('vsplat',29,6)
        $k.Load('vload',28,2,128); $k.Load('vload',27,2,256)
        if($Part){ $k.I('addi',3,4,0) }else{ $k.Load('load',3,2,0) }; $k.Load('load',28,2,4); $k.Load('load',13,2,8); $k.Load('load',16,2,12); $k.Load('load',17,2,16); $k.R2('vsplat',22,17); $k.I('addi',2,2,384)
        $k.Imm(8,10); $k.Imm(9,5); foreach($n in 0..3){ $k.Imm(4+$n,$n) }                       # which 16 entries: vlut16 takes r0 to r7 only
        $k.Imm(14,$Blocks); $k.Loop(1,14,'block'); foreach($q in 0..3){ $k.Load('vload',23+$q,2,128*$q) }
        $k.I('addi',10,0,0); $k.Imm(14,2048*$Blocks); $k.R3('add',11,10,14); $k.I('addi',12,1,0); $k.I('addi',15,3,0)
        $k.Label('tile'); $k.Imm(14,8); $k.Loop(0,14,'rows')
        foreach($q in 0,1){ $k.Load('vload',$q,10,128*$q); $k.Load('vload',2+$q,11,128*$q); $k.Load('vload',4+$q,12,128*$q) }
        foreach($q in 0..5){ $k.R3('vxor',$q,$q,31) }
        foreach($q in 0,1){
            foreach($gate in 0,1){                                                              # the value, then the gate
                [int]$x=2*$gate+$q; [int]$g=23+2*$gate; [int]$by=$gate ? 13 : 28; $k.R3('vmpy-ww-h-h',12,$x,$g)
                foreach($w in 12,13){ $k.R3('vadd-w',$w,$w,$g+1); $k.R3('vasr-w',$w,$w,$by) }; $k.R3('vsat-h-w',$x,13,12)
            }
            $k.R3('vasr-h',6+$q,2+$q,8); $k.R3('vand',2+$q,2+$q,29); $k.R3('vasl-h',2+$q,2+$q,9) # which piece, and the place in it, Q15
        }
        $k.R3('vshuffe-b',6,7,6); $k.R3('vand',6,6,30)                                          # one vector's pieces in the even bytes, the other's in the odd
        foreach($n in 0..3){ [string]$op=$n ? 'vlut16-or' : 'vlut16'; $k.Look($op,8,6,28,4+$n); $k.Look($op,10,6,27,4+$n) }
        foreach($q in 0,1){
            $k.R3('vmpy-h-rnd-sat',2+$q,2+$q,10+$q); $k.R3('vadd-h-sat',2+$q,2+$q,8+$q)
            $k.R3('vmpy-ww-h-h',12,$q,2+$q); foreach($w in 12,13){ $k.R3('vadd-w',$w,$w,22); $k.R3('vasr-w',$w,$w,16) }; $k.R3('vsat-h-w',$q,13,12)
            $k.R3('vadd-h-sat',4+$q,4+$q,$q); $k.R3('vxor',4+$q,4+$q,31); $k.Store('vstore',4+$q,12,128*$q)
        }
        foreach($r in 10,11,12){ $k.I('addi',$r,$r,256) }; $k.Op('endloop0')
        $k.Imm(14,4096*$Blocks-2048); $k.R3('add',10,10,14); $k.R3('add',11,11,14); $k.Imm(14,2048*$Blocks-2048); $k.R3('add',12,12,14)
        $k.Imm(14,0); $k.I('addi',15,15,-1); $k.R3('gtu',0,15,14); $k.Steps.Add(@{Op='jump-p';u=0;Label="${Name}_tile"})
        $k.I('addi',0,0,2048); $k.I('addi',1,1,2048); $k.I('addi',2,2,512); $k.Op('endloop1')
        $k.Load('load-d',16,29,0); $k.Op('dealloc-return'); return $k.Steps.ToArray()
    }

    # ---- LayerNorm ----
    #   y = (z gain + offset) >> shift for each channel, z = (x - mean) / sigma of the row, 1,024 = 1
    # r0 = x, r1 = y, r2 = record: 0 tiles, 4 blocks, 8 1/channels (float), 12 epsilon in squared steps of x (float), 16 shift; 128 scratch
    # vector; 256 + 256 b: gain (int16, each channel twice), offset (int32, with half of the shift's unit). z saturates at 32, which a row of up to
    # 1,024 channels cannot pass. Channels that pad the last block must be 0.
    static [hashtable[]] LayerNorm([string]$Name){
        $k=[StepList]::new($Name); $k.Enter()
        $k.Imm(6,0x80008000L); $k.R2('vsplat',31,6); $k.Imm(6,0x00FF00FFL); $k.R2('vsplat',30,6); $k.Imm(12,0x00010001L); $k.Imm(8,8)
        $k.Load('load',13,2,0); $k.Load('load',4,2,4); $k.Load('load',17,2,16); $k.Imm(9,2048)
        $k.R3('mpyi',16,4,9); $k.Imm(3,-4); $k.Imm(7,64); $k.Imm(6,32); $k.I('addi',10,2,256)
        $k.Label('tile'); $k.Imm(5,16); $k.Label('rows')
        # x = 256 a + b with b unsigned: sums of x, a a, a b and b b for both rows, in 32 bits.
        foreach($v in 0..7){ $k.R3('vxor',$v,$v,$v) }
        $k.I('addi',11,0,0); $k.Loop(0,4,'sum')
        $k.Load('vload',8,11,0); $k.R3('vxor',8,8,31); $k.R3('vasr-h',9,8,8); $k.R3('vand',10,8,30)
        $k.R3('vmpy-acc-ww-h-r',0,8,12); $k.R3('vmpy-acc-ww-h-h',2,9,9); $k.R3('vmpy-acc-ww-h-h',4,9,10); $k.R3('vmpy-acc-ww-h-h',6,10,10)
        $k.R3('add',11,11,9); $k.Op('endloop0')
        # Eight vectors of 32 lanes become eight sums in one.
        foreach($v in 0,2,1,3){ $k.Shuffle(8+4*($v -band 1)+2*($v -shr 1),$v+4,$v,3) }
        foreach($q in 0..3){ $k.R3('vadd-w',$q,8+2*$q,9+2*$q) }
        $k.Shuffle(8,1,0,3); $k.Shuffle(10,3,2,3); $k.R3('vadd-w',0,8,9); $k.R3('vadd-w',1,10,11)
        $k.Shuffle(8,1,0,3); $k.R3('vadd-w',0,8,9)
        foreach($r in 7,6){ $k.Align(1,0,0,$r); $k.R3('vadd-w',0,0,1) }; $k.Store('vstore',0,2,128)
        # Mean (r18, r19) and 1,024 / sigma (r20, r21) of both rows.
        $k.Load('load',28,2,8); $k.Load('load',15,2,12); $k.Float(26,65536); $k.Float(27,512)
        foreach($q in 0,1){
            $k.Load('load',18+$q,2,128+4*$q); $k.R2('conv-w2sf',18+$q,18+$q); $k.R3('sfmpy',18+$q,18+$q,28)
            $k.Load('load',22,2,136+4*$q); $k.Load('load',23,2,144+4*$q); $k.Load('load',24,2,152+4*$q); foreach($r in 22,23,24){ $k.R2('conv-w2sf',$r,$r) }
            $k.R3('sfmpy',22,22,26); $k.R3('sfmpy',23,23,27); $k.R3('sfadd',22,22,23); $k.R3('sfadd',22,22,24); $k.R3('sfmpy',22,22,28)
            $k.R3('sfmpy',23,18+$q,18+$q); $k.R3('sfsub',22,22,23); $k.R3('sfadd',22,22,15)
            $k.Steps.Add(@{Op='sfinvsqrta';d=(20+$q);e=1;s=22}); $k.Float(24,0.5); $k.Float(25,1.5); $k.InverseRoot(20+$q,22,23,24,25)
            $k.Float(24,1024); $k.R3('sfmpy',20+$q,20+$q,24)
        }
        $k.Gains(20,22,24,12); $k.Float(26,0.5)
        foreach($q in 0,1){ $k.R3('sfmpy',18+$q,18+$q,20+$q); $k.R3('sfmpy',24+$q,24+$q,26); $k.R3('sfsub',18+$q,24+$q,18+$q); $k.R2('conv-sf2w-chop',18+$q,18+$q); $k.R2('vsplat',14+$q,18+$q) }
        $k.I('addi',11,0,0); $k.I('addi',14,1,0); $k.I('addi',15,10,0); $k.Loop(0,4,'apply')
        $k.Load('vload',0,11,0); $k.R3('vxor',0,0,31); $k.R3('vmpy-ww-h-h',2,0,12)
        $k.R3('vadd-w',2,2,14); $k.R3('vadd-w',3,3,15); $k.R3('vasr-w',2,2,22); $k.R3('vasr-w',3,3,23); $k.R3('vsat-h-w',0,3,2)
        $k.Load('vload',4,15,0); $k.Load('vload',5,15,128); $k.R3('vmpy-ww-h-h',2,0,4)
        $k.R3('vadd-w',2,2,5); $k.R3('vadd-w',3,3,5); $k.R3('vasr-w',2,2,17); $k.R3('vasr-w',3,3,17); $k.R3('vsat-h-w',0,3,2); $k.R3('vxor',0,0,31)
        $k.Store('vstore',0,14,0); $k.R3('add',11,11,9); $k.R3('add',14,14,9); $k.I('addi',15,15,256); $k.Op('endloop0')
        $k.I('addi',0,0,128); $k.I('addi',1,1,128); $k.Until(5,'rows')
        $k.I('addi',0,0,-2048); $k.I('addi',1,1,-2048); $k.R3('add',0,0,16); $k.R3('add',1,1,16); $k.Until(13,'tile')
        $k.Leave(); return $k.Steps.ToArray()
    }

    # ---- Softmax ----
    # Scores come in as base-2 logarithms, 512 = 1: the matrix step that makes them carries 1 / ln 2 in its scale.
    # The numbers that both kinds use, in v24 to v30. 2^f = 1 + 2 f (c1 + f (c2 + f c3)) for 0 <= f < 1, within 1.3e-4.
    static [void] PowerConstants([StepList]$k,[int]$Top){
        [int[]]$c=$Top,15,-1,16384,11396,3706,1280; for([int]$n=0;$n -lt 7;$n++){ $k.Imm(6,$c[$n]); $k.R2('vsplat-h',30-$n,6) }
    }
    # Along the rows, any number of keys. r0 = scores, r1 = probabilities, 32,768 = 1 (may be r0), r2 = record: 0 tiles, 4 blocks; 128 scratch.
    static [hashtable[]] SoftmaxRows([string]$Name){
        $k=[StepList]::new($Name); $k.Enter()
        $k.Imm(6,0x80008000L); $k.R2('vsplat',31,6); $k.Load('load',17,2,0); $k.Load('load',18,2,4); $k.Imm(9,2048); $k.R3('mpyi',16,18,9)
        [VectorKernels]::PowerConstants($k,511); $k.Imm(12,0x00010001L); $k.Imm(8,9); $k.Imm(10,6); $k.Imm(3,64); $k.Imm(4,32); $k.Imm(5,16); $k.Imm(6,8); $k.Imm(7,-4)
        $k.Label('tile'); $k.Imm(19,16); $k.Label('rows')
        $k.I('addi',11,0,0); $k.R3('vor',0,31,31); $k.Loop(0,18,'top')
        $k.Load('vload',1,11,0); $k.R3('vxor',1,1,31); $k.R3('vmax-h',0,0,1); $k.R3('add',11,11,9); $k.Op('endloop0')
        foreach($r in 3,4,5,6){ $k.Align(1,0,0,$r); $k.R3('vmax-h',0,0,1) }; $k.Steps.Add(@{Op='valign-imm';d=1;s=0;t=0;i=4}); $k.R3('vmax-h',0,0,1)
        $k.R3('vxor',23,0,28); $k.R3('vxor',20,20,20); $k.R3('vxor',21,21,21)                   # -largest - 1: one step under keeps every power below 1
        $k.I('addi',11,0,0); $k.I('addi',15,1,0); $k.Loop(0,18,'power')
        $k.Load('vload',0,11,0); $k.R3('vxor',0,0,31); $k.R3('vadd-h-sat',0,0,23)
        $k.R3('vasr-h',1,0,8); $k.R3('vxor',1,1,28); $k.R3('vmin-h',1,1,29); $k.R3('vand',2,0,30); $k.R3('vasl-h',2,2,10)
        $k.R3('vmpy-h-rnd-sat',3,2,24); $k.R3('vadd-h-sat',3,3,25); $k.R3('vmpy-h-rnd-sat',3,3,2); $k.R3('vadd-h-sat',3,3,26); $k.R3('vmpy-h-rnd-sat',3,3,2); $k.R3('vadd-h-sat',3,3,27)
        $k.R3('vsub-h',4,29,1); $k.R3('vasr-hv',4,27,4); $k.R3('vadd-h-sat',3,3,4); $k.R3('vasr-hv',3,3,1)     # rounded: a half step lost each time adds up
        $k.Store('vstore',3,15,0); $k.R3('vmpy-acc-ww-h-r',20,3,12); $k.R3('add',11,11,9); $k.R3('add',15,15,9); $k.Op('endloop0')
        $k.Shuffle(0,21,20,7); $k.R3('vadd-w',0,0,1); foreach($r in 3,4,5,6){ $k.Align(1,0,0,$r); $k.R3('vadd-w',0,0,1) }
        $k.Store('vstore',0,2,128); $k.Float(26,1073741824.0)
        foreach($q in 0,1){                                                                     # 1 / sum = (1 / sqrt(sum))^2
            $k.Load('load',22,2,128+4*$q); $k.R2('conv-w2sf',22,22); $k.Steps.Add(@{Op='sfinvsqrta';d=(20+$q);e=1;s=22}); $k.Float(24,0.5); $k.Float(25,1.5); $k.InverseRoot(20+$q,22,23,24,25)
            $k.R3('sfmpy',20+$q,20+$q,20+$q); $k.Float(24,32768); $k.R3('sfmpy',20+$q,20+$q,24)
        }
        $k.Gains(20,22,24,12); $k.Float(26,0.5); foreach($q in 0,1){ $k.R3('sfmpy',24+$q,24+$q,26); $k.R2('conv-sf2w-chop',24+$q,24+$q); $k.R2('vsplat',14+$q,24+$q) }
        $k.I('addi',15,1,0); $k.Loop(0,18,'share')
        $k.Load('vload',0,15,0); $k.R3('vmpy-ww-h-h',2,0,12); $k.R3('vadd-w',2,2,14); $k.R3('vadd-w',3,3,15); $k.R3('vasr-w',2,2,22); $k.R3('vasr-w',3,3,23); $k.R3('vsat-h-w',0,3,2); $k.R3('vxor',0,0,31)
        $k.Store('vstore',0,15,0); $k.R3('add',15,15,9); $k.Op('endloop0')
        $k.I('addi',0,0,128); $k.I('addi',1,1,128); $k.Until(19,'rows')
        $k.I('addi',0,0,-2048); $k.I('addi',1,1,-2048); $k.R3('add',0,0,16); $k.R3('add',1,1,16); $k.Until(17,'tile')
        $k.Leave(); return $k.Steps.ToArray()
    }
    # Down the lanes, for scores on their side: rows are keys, channels are 32 queries, one block wide. No sum crosses lanes, and the division is
    # left to the matrix step that uses the powers. r0 = scores, r1 = powers 2^(score - largest), signed, just under 16,384 = 1 (may be r0),
    # r2 = record: 0 tiles, 4 gain (float); 128 scratch     r3 = 32 int32: gain / sum of a query's powers, Q31
    # Doubles: scores in steps 2 or 4 times as large, for heads whose scores pass 64; they are doubled once the largest is taken off.
    static [hashtable[]] SoftmaxDown([string]$Name){ return [VectorKernels]::SoftmaxDown($Name,0) }
    static [hashtable[]] SoftmaxDown([string]$Name,[int]$Doubles){
        $k=[StepList]::new($Name); $k.Enter()
        $k.Imm(6,0x80008000L); $k.R2('vsplat',31,6); $k.Load('load',17,2,0); $k.I('asl-i',17,17,2)
        [VectorKernels]::PowerConstants($k,32767); $k.Imm(12,0x00010001L); $k.Imm(8,9); $k.Imm(10,6); $k.Imm(7,2)
        $k.I('addi',11,0,0); $k.R3('vor',0,31,31); $k.R3('vor',5,31,31); $k.Loop(0,17,'top')
        foreach($q in 0..3){ $k.Load('vload',1+$q,11,128*$q) }; foreach($q in 0..3){ $k.R3('vxor',1+$q,1+$q,31) }
        $k.R3('vmax-h',1,1,2); $k.R3('vmax-h',3,3,4); $k.R3('vmax-h',0,0,1); $k.R3('vmax-h',5,5,3); $k.I('addi',11,11,512); $k.Op('endloop0')
        $k.R3('vmax-h',0,0,5); $k.Align(1,0,0,7); $k.R3('vmax-h',0,0,1); $k.R3('vshuffe-h',0,0,0)
        $k.R3('vxor',23,0,28); $k.R3('vxor',20,20,20); $k.R3('vxor',21,21,21)
        # Four vectors at a time, each in three registers, so that every wait is used.
        [int[]]$each=0,3,6,9; $k.I('addi',11,0,0); $k.I('addi',15,1,0); $k.Loop(0,17,'power')
        foreach($q in $each){ $k.Load('vload',$q,11,[int](128*$q/3)) }
        foreach($q in $each){ $k.R3('vxor',$q,$q,31); $k.R3('vadd-h-sat',$q,$q,23) }
        for([int]$n=0;$n -lt $Doubles;$n++){ foreach($q in $each){ $k.R3('vadd-h-sat',$q,$q,$q) } }
        foreach($q in $each){ $k.R3('vasr-h',$q+1,$q,8); $k.R3('vasl-h',$q+2,$q,10) }
        foreach($q in $each){ $k.R3('vxor',$q+1,$q+1,28); $k.R3('vand',$q+2,$q+2,30); $k.R3('vmin-h',$q+1,$q+1,29) }
        foreach($q in $each){ $k.R3('vmpy-h-rnd-sat',$q,$q+2,24); $k.R3('vasr-hv',$q+1,27,$q+1) }
        foreach($q in $each){ $k.R3('vadd-h-sat',$q,$q,25) }
        foreach($q in $each){ $k.R3('vmpy-h-rnd-sat',$q,$q,$q+2) }
        foreach($q in $each){ $k.R3('vadd-h-sat',$q,$q,26) }
        foreach($q in $each){ $k.R3('vmpy-h-rnd-sat',$q,$q,$q+2) }
        foreach($q in $each){ $k.R3('vadd-h-sat',$q,$q,27) }
        foreach($q in $each){ $k.R3('vmpy-h-rnd-sat',$q,$q,$q+1) }                              # a rounded shift: times 2^-places
        foreach($q in $each){ $k.Store('vstore',$q,15,[int](128*$q/3)); $k.R3('vmpy-acc-ww-h-r',20,$q,12) }
        $k.I('addi',11,11,512); $k.I('addi',15,15,512); $k.Op('endloop0')
        $k.R3('vadd-w',20,20,21); $k.Store('vstore',20,2,128); $k.Load('load',26,2,4); $k.Float(27,2147483648.0); $k.R3('sfmpy',26,26,27)
        $k.I('addi',11,2,128); $k.Imm(12,32); $k.Float(24,0.5); $k.Float(25,1.5); $k.Loop(0,12,'share')
        $k.Load('load',22,11,0); $k.R2('conv-w2sf',22,22); $k.Steps.Add(@{Op='sfinvsqrta';d=20;e=1;s=22}); $k.InverseRoot(20,22,23,24,25)
        $k.R3('sfmpy',20,20,20); $k.R3('sfmpy',20,20,26); $k.R2('conv-sf2w-chop',20,20); $k.Store('store',20,3,0); $k.I('addi',11,11,4); $k.I('addi',3,3,4); $k.Op('endloop0')
        $k.Leave(); return $k.Steps.ToArray()
    }

    # ---- Transpose ----
    # Turns blocks of 32 rows by 32 channels over: rows become channels. r0 = x, r1 = y, r2 = record: 0 blocks one way, 4 the other way,
    # 8 and 12 x's step for each, 16 and 20 y's (bytes).
    static [hashtable[]] Transpose([string]$Name){
        $k=[StepList]::new($Name); $k.Enter(); $k.Imm(7,-4); $k.Imm(6,-2); $k.Imm(5,64); foreach($n in 0..5){ $k.Load('load',18+$n,2,4*$n) }
        $k.Loop(1,18,'one'); $k.I('addi',10,0,0); $k.I('addi',11,1,0); $k.Loop(0,19,'two'); $k.I('addi',12,10,1024); $k.I('addi',15,11,1024)
        foreach($v in 0..15){ $k.Load('vload',$v,$v -lt 8 ? 10 : 12,128*($v -band 7)) }
        # Each round takes the vector number's highest bit into the lane number and gives the highest lane bit back as its lowest.
        foreach($round in 0,1){ foreach($v in 0..7){ $k.Shuffle(16+2*$v,$v+8,$v,7) }; foreach($v in 0..7){ $k.Shuffle(2*$v,24+$v,16+$v,7) } }
        foreach($v in 0..15){ $k.Align(17,$v,$v,5); $k.Shuffle(18,17,$v,6); $k.Store('vstore',18,$v -lt 8 ? 11 : 15,128*($v -band 7)) }
        $k.R3('add',10,10,21); $k.R3('add',11,11,23); $k.Op('endloop0'); $k.R3('add',0,0,20); $k.R3('add',1,1,22); $k.Op('endloop1')
        $k.Leave(); return $k.Steps.ToArray()
    }

    # ---- GELU, exact form ----
    #   gelu(x) = max(x, 0) - t (1 - Phi(t)), t = |x|       r0 = x, 2,048 = 1     r1 = y, 4,096 = 1, saturated just under 8 (may be r0)
    # r2 = record: 0 how many blocks of 2,048 bytes; at 128 GeluTable
    static [byte[]] GeluTable(){
        # t (1 - Phi(t)) over 0 .. 4 in 64 straight pieces: value (Q15, with half of the last shift's unit) and rise. Off by at most 2e-4.
        $bytes=[byte[]]::new(256)
        for([int]$n=0;$n -lt 64;$n++){
            [double]$a=$n/16.0; [double]$y0=[VectorKernels]::GeluHump($a); [double]$y1=[VectorKernels]::GeluHump($a+0.0625); [double]$mid=[VectorKernels]::GeluHump($a+0.03125)-($y0+$y1)/2
            [int]$at=$n -lt 32 ? 4*$n : 4*($n-32)+2
            [BitConverter]::GetBytes([int16][Math]::Round(32768*($y0+$mid/2)+4)).CopyTo($bytes,$at); [BitConverter]::GetBytes([int16][Math]::Round(32768*($y1-$y0))).CopyTo($bytes,128+$at)
        }
        return $bytes
    }
    static [double] GeluHump([double]$t){
        [double]$sum=0; [double]$h=$t/2000; for([int]$i=0;$i -lt 2000;$i++){ [double]$a=($i+0.5)*$h; $sum+=[Math]::Exp(-$a*$a/2) }
        return $t*(0.5-$sum*$h/[Math]::Sqrt(2*[Math]::PI))
    }
    static [hashtable[]] Gelu([string]$Name){
        $k=[StepList]::new($Name); $k.Imm(6,0x80008000L); $k.R2('vsplat',31,6); $k.Imm(6,8191); $k.R2('vsplat-h',30,6); $k.Imm(6,127); $k.R2('vsplat-h',29,6)
        $k.Load('vload',28,2,128); $k.Load('vload',27,2,256); $k.R3('vxor',26,26,26); $k.Load('load',3,2,0); $k.I('asl-i',3,3,3)
        foreach($n in 0..3){ $k.Imm(4+$n,$n) }; $k.Imm(8,7); $k.Imm(9,8); $k.Imm(10,3); $k.Loop(0,3,'two')
        foreach($q in 0,1){ $k.Load('vload',$q,0,128*$q); $k.R3('vxor',$q,$q,31); $k.R2('vabs-h-sat',2+$q,$q); $k.R3('vmin-h',2+$q,2+$q,30)
            $k.R3('vasr-h',4+$q,2+$q,8); $k.R3('vand',2+$q,2+$q,29); $k.R3('vasl-h',2+$q,2+$q,9) }
        $k.R3('vshuffe-b',4,5,4)
        foreach($n in 0..3){ [string]$op=$n ? 'vlut16-or' : 'vlut16'; $k.Look($op,8,4,28,4+$n); $k.Look($op,10,4,27,4+$n) }
        foreach($q in 0,1){ $k.R3('vmpy-h-rnd-sat',2+$q,2+$q,10+$q); $k.R3('vadd-h-sat',2+$q,2+$q,8+$q); $k.R3('vasr-h',2+$q,2+$q,10)
            $k.R3('vmax-h',$q,$q,26); $k.R3('vadd-h-sat',$q,$q,$q); $k.R3('vsub-h',$q,$q,2+$q); $k.R3('vxor',$q,$q,31); $k.Store('vstore',$q,1,128*$q) }
        $k.I('addi',0,0,256); $k.I('addi',1,1,256); $k.Op('endloop0'); $k.Op('return'); return $k.Steps.ToArray()
    }

    # ---- GELU for values of any size ----
    #   gelu(x) = max(x, 0) - t (1 - Phi(t)), t = |x|. The table holds 2 (1 - Phi), not the product, so small values keep their precision.
    # r0 = x, r1 = y in half of x's steps (may be r0), r2 = record: 0 blocks of 2,048 bytes; 4 and 8 places up and down that take |x| to 2,048 = 1; 12 the
    # largest |x| that this may be done to; at 128 GeluScaledTable
    static [byte[]] GeluScaledTable(){
        $bytes=[byte[]]::new(256)                                                                  # 64 straight pieces over 0 .. 4: value and rise, Q15
        for([int]$n=0;$n -lt 64;$n++){ [double[]]$y=foreach($a in ($n/16.0),(($n+0.5)/16.0),(($n+1)/16.0)){ $a -eq 0 ? 1.0 : 2*[VectorKernels]::GeluHump($a)/$a }
            [int]$at=$n -lt 32 ? 4*$n : 4*($n-32)+2; [double]$mid=$y[1]-($y[0]+$y[2])/2
            [BitConverter]::GetBytes([int16][Math]::Min(32767,[Math]::Round(32768*($y[0]+$mid/2)))).CopyTo($bytes,$at); [BitConverter]::GetBytes([int16][Math]::Round(32768*($y[2]-$y[0]))).CopyTo($bytes,128+$at) }
        return $bytes
    }
    static [hashtable[]] GeluScaled([string]$Name){
        $k=[StepList]::new($Name); $k.Imm(6,0x80008000L); $k.R2('vsplat',31,6); $k.Load('load',6,2,12); $k.R2('vsplat-h',30,6); $k.Imm(6,127); $k.R2('vsplat-h',29,6); $k.Load('load',11,2,4); $k.Load('load',12,2,8)
        $k.Load('vload',28,2,128); $k.Load('vload',27,2,256); $k.R3('vxor',26,26,26); $k.Load('load',3,2,0); $k.I('asl-i',3,3,3)
        foreach($n in 0..3){ $k.Imm(4+$n,$n) }; $k.Imm(8,7); $k.Imm(9,8); $k.Loop(0,3,'two')
        foreach($q in 0,1){ $k.Load('vload',$q,0,128*$q); $k.R3('vxor',$q,$q,31); $k.R2('vabs-h-sat',12+$q,$q); $k.R3('vmin-h',2+$q,12+$q,30); $k.R3('vasl-h',2+$q,2+$q,11); $k.R3('vasr-h',2+$q,2+$q,12)
            $k.R3('vasr-h',4+$q,2+$q,8); $k.R3('vand',2+$q,2+$q,29); $k.R3('vasl-h',2+$q,2+$q,9) }
        $k.R3('vshuffe-b',4,5,4)
        foreach($n in 0..3){ [string]$op=$n ? 'vlut16-or' : 'vlut16'; $k.Look($op,8,4,28,4+$n); $k.Look($op,10,4,27,4+$n) }
        foreach($q in 0,1){ $k.R3('vmpy-h-rnd-sat',2+$q,2+$q,10+$q); $k.R3('vadd-h-sat',2+$q,2+$q,8+$q); $k.R3('vmpy-h-rnd-sat',2+$q,2+$q,12+$q)
            $k.R3('vmax-h',$q,$q,26); $k.R3('vsub-h',2+$q,$q,2+$q); $k.R3('vadd-h-sat',$q,$q,2+$q); $k.R3('vxor',$q,$q,31); $k.Store('vstore',$q,1,128*$q) }
        $k.I('addi',0,0,256); $k.I('addi',1,1,256); $k.Op('endloop0'); $k.Op('return'); return $k.Steps.ToArray()
    }

    # ---- Mish for values of any size ----
    #   mish(x) = x tanh(ln(1 + e^x)) = max(x, 0) - |x| r, with an r for each sign from a table
    # r0 = x, r1 = y in the same steps (may be r0), r2 = record: 0 blocks of 2,048 bytes; 4 and 8 places up and down that take |x| to 1,024 = 1; 12 the largest |x| that
    # this may be done to; at 128 MishTable. Below -8 the answer is 0.
    static [byte[]] MishTable(){
        $bytes=[byte[]]::new(512)                                                                  # 64 straight pieces over 0 .. 8 for x above 0, 64 for x below: values, then rises, Q15
        $part={ param([double]$a,[int]$below) [double]$e=[Math]::Tanh([Math]::Log(1+[Math]::Exp($below ? -$a : $a))); if($a -ge 8){ 0.0 }elseif($below){ $e }else{ 1-$e } }
        for([int]$n=0;$n -lt 128;$n++){ [int]$m=$n -band 63; [int]$below=$n -shr 6; [double]$y0=& $part ($m/8.0) $below; [double]$y1=& $part (($m+1)/8.0) $below; [double]$mid=(& $part (($m+0.5)/8.0) $below)-($y0+$y1)/2
            [int]$at=128*$below+($m -lt 32 ? 4*$m : 4*($m-32)+2); [BitConverter]::GetBytes([int16][Math]::Round(32768*($y0+$mid/2))).CopyTo($bytes,$at); [BitConverter]::GetBytes([int16][Math]::Round(32768*($y1-$y0))).CopyTo($bytes,256+$at) }
        return $bytes
    }
    static [hashtable[]] Mish([string]$Name){
        $k=[StepList]::new($Name); $k.Imm(6,0x80008000L); $k.R2('vsplat',31,6); $k.Load('load',6,2,12); $k.R2('vsplat-h',30,6); $k.Imm(6,127); $k.R2('vsplat-h',29,6); $k.Load('load',11,2,4); $k.Load('load',12,2,8)
        foreach($v in 0..3){ $k.Load('vload',25+$v,2,128+128*$v) }; $k.R3('vxor',24,24,24); $k.Imm(6,64); $k.R2('vsplat-h',23,6); $k.Load('load',3,2,0); $k.I('asl-i',3,3,3)
        $k.I('addi',13,0,0); $k.I('addi',14,1,0); $k.I('addi',15,3,0); foreach($n in 0..7){ $k.Imm($n,$n) }; $k.Imm(8,7); $k.Imm(9,8); $k.Imm(10,15); $k.Loop(0,15,'two')
        foreach($q in 0,1){ $k.Load('vload',$q,13,128*$q); $k.R3('vxor',$q,$q,31); $k.R2('vabs-h-sat',12+$q,$q); $k.R3('vmin-h',2+$q,12+$q,30); $k.R3('vasl-h',2+$q,2+$q,11); $k.R3('vasr-h',2+$q,2+$q,12)
            $k.R3('vasr-h',4+$q,2+$q,8); $k.R3('vasr-h',6+$q,$q,10); $k.R3('vand',6+$q,6+$q,23); $k.R3('vor',4+$q,4+$q,6+$q); $k.R3('vand',2+$q,2+$q,29); $k.R3('vasl-h',2+$q,2+$q,9) }
        $k.R3('vshuffe-b',4,5,4)
        foreach($n in 0..7){ [string]$op=$n ? 'vlut16-or' : 'vlut16'; $k.Look($op,8,4,25+($n -shr 2),$n); $k.Look($op,10,4,27+($n -shr 2),$n) }
        foreach($q in 0,1){ $k.R3('vmpy-h-rnd-sat',2+$q,2+$q,10+$q); $k.R3('vadd-h-sat',2+$q,2+$q,8+$q); $k.R3('vmpy-h-rnd-sat',2+$q,2+$q,12+$q)
            $k.R3('vmax-h',$q,$q,24); $k.R3('vsub-h',$q,$q,2+$q); $k.R3('vxor',$q,$q,31); $k.Store('vstore',$q,14,128*$q) }
        $k.I('addi',13,13,256); $k.I('addi',14,14,256); $k.Op('endloop0'); $k.Op('return'); return $k.Steps.ToArray()
    }

    # ---- Scale and add ----
    #   y = (x gain + other its gain + offset) >> shift for each channel, saturated: a layer scale with its residual, or a norm's last step
    # r0 = x, r1 = the other, r2 = record: 0 tiles, 4 blocks, 8 shift; 128 + 512 b: gain, the other's gain (int16, each channel twice, magnitudes
    # up to 16,384), offset (int32, with half of the shift's unit)     r3 = y (may be r0 or r1)
    # Part: the tiles come in r4, as in NormGlu.
    static [hashtable[]] ScaleAdd([string]$Name){ return [VectorKernels]::ScaleAdd($Name,$false) }
    static [hashtable[]] ScaleAdd([string]$Name,[bool]$Part){
        $k=[StepList]::new($Name); $k.Imm(6,0x80008000L); $k.R2('vsplat',31,6); if(!$Part){ $k.Load('load',4,2,0) }; $k.Load('load',5,2,4); $k.Load('load',7,2,8); $k.I('addi',10,2,128)
        $k.Label('tile'); $k.I('addi',11,10,0); $k.Loop(1,5,'block'); foreach($q in 0..2){ $k.Load('vload',28+$q,11,128*$q) }; $k.Imm(12,16); $k.Loop(0,12,'rows')
        $k.Load('vload',0,0,0); $k.Load('vload',1,1,0); $k.R3('vxor',0,0,31); $k.R3('vxor',1,1,31)
        $k.R3('vmpy-ww-h-h',2,0,28); $k.R3('vmpy-acc-ww-h-h',2,1,29); $k.R3('vadd-w',2,2,30); $k.R3('vadd-w',3,3,30); $k.R3('vasr-w',2,2,7); $k.R3('vasr-w',3,3,7); $k.R3('vsat-h-w',0,3,2); $k.R3('vxor',0,0,31)
        $k.Store('vstore',0,3,0); foreach($r in 0,1,3){ $k.I('addi',$r,$r,128) }; $k.Op('endloop0'); $k.I('addi',11,11,512); $k.Op('endloop1'); $k.Until(4,'tile')
        $k.Op('return'); return $k.Steps.ToArray()
    }
    # ---- Snake ----
    #   snake(x) = x + sin(a x)^2 / a, with an a for each channel. With the phase counted in turns, P = a x / pi, that is pi / a (P + sin(pi P)^2 / pi):
    #   the fraction of P is the sine's argument, so P may be many turns. The sine is an odd polynomial of five terms on a half turn,
    #   and its square comes from a product of 32 bits, so that small turns keep their figures.
    # r0 = x, r1 = y (may be r0), r2 = record: 0 tiles, 4 blocks, 8 Bits - 16, 12 29 - Bits; 128 + 256 b: K then S, int32 for each channel (SnakeNumbers)
    #   Bits: of the 32 of P, how many come after the point, 17 to 28. 28 leaves 8 turns each way and is the most exact, above all where a is small.
    static [int[]] SnakeNumbers([double]$A,[double]$StepIn,[double]$StepOut,[int]$Bits){
        [double]$k=$A*$StepIn/[Math]::PI*[Math]::Pow(2,$Bits+15); [double]$s=[Math]::PI/($A*$StepOut)*[Math]::Pow(2,31-$Bits)
        if([Math]::Abs($k) -ge 2147483647 -or [Math]::Abs($s) -ge 2147483647){ throw 'The turns of one step of x, or the steps of y in one turn, do not fit. Try other Bits, or a larger step of y.' }
        return [int[]]@([Math]::Round($k),[Math]::Round($s))
    }
    static [hashtable[]] Snake([string]$Name){
        $k=[StepList]::new($Name); $k.Imm(6,0x80008000L); $k.R2('vsplat',31,6); $k.Imm(6,20861L*65537); $k.R2('vsplat',22,6)       # 2^16 / pi
        [double]$c=1; for([int]$n=0;$n -lt 5;$n++){ [int]$p=2*$n+1; $c=1; for([int]$i=2;$i -le $p;$i++){ $c*=$i }; [int]$h=[Math]::Round([Math]::Pow(-1,$n)*[Math]::Pow([Math]::PI/2,$p)/$c*16384); $k.Imm(6,([long]($h -band 65535))*65537); $k.R2('vsplat',23+$n,6) }
        $k.Load('load',4,2,0); $k.Load('load',5,2,4); $k.Load('load',7,2,8); $k.Load('load',8,2,12); $k.Imm(9,4)
        $k.Label('tile'); $k.I('addi',10,2,128); $k.Loop(1,5,'block'); $k.Load('vload',30,10,0); $k.Load('vload',29,10,128); $k.I('addi',10,10,256); $k.Loop(0,9,'four')
        $bank=@(@(0,1,8,9,10),@(2,3,11,12,13),@(4,5,14,15,16),@(6,7,17,18,19)); $all={ param([scriptblock]$Do) for([int]$q=0;$q -lt 4;$q++){ $a,$d,$b,$cc,$e=$bank[$q]; & $Do $q $a $d $b $cc $e } }
        & $all { param($q,$a,$d,$b,$c,$e) $k.Load('vload',$a,0,128*$q) }
        & $all { param($q,$a,$d,$b,$c,$e) $k.R3('vxor',$a,$a,31); $k.R3('vshuffe-h',$b,$a,$a); $k.R3('vmpyo-w-h-rnd',$b,30,$b); $k.R3('vmpyo-w-h-rnd',$c,30,$a) }
        & $all { param($q,$a,$d,$b,$c,$e) $k.R3('phase-pack',$a,$c,$b) }
        & $all { param($q,$a,$d,$b,$c,$e) $k.R3('vmpy-h-rnd-sat',$d,$a,$a); $k.R3('vmpy-h-rnd-sat',$e,27,$d); $k.R3('vadd-h',$e,$e,26) }
        foreach($n in 25,24,23){ & $all { param($q,$a,$d,$b,$c,$e) $k.R3('vmpy-h-rnd-sat',$e,$e,$d); $k.R3('vadd-h',$e,$e,$n) } }
        & $all { param($q,$a,$d,$b,$c,$e) $k.R3('vmpy-h-rnd-sat',$e,$e,$a); $k.R3('vmpy-h-rnd-sat',$d,$e,22) }
        & $all { param($q,$a,$d,$b,$c,$e) $k.R3('vmpy-ww-h-h',$a,$e,$d) }
        & $all { param($q,$a,$d,$b,$c,$e) $k.R3('vasr-w-acc',$b,$a,8); $k.R3('vasr-w-acc',$c,$d,8) }
        & $all { param($q,$a,$d,$b,$c,$e) $k.Multiply($a,$b,29); $k.Multiply($d,$c,29) }
        & $all { param($q,$a,$d,$b,$c,$e) $k.R3('vsat-h-w',$a,$d,$a); $k.R3('vxor',$a,$a,31); $k.Store('vstore',$a,1,128*$q) }
        $k.I('addi',0,0,512); $k.I('addi',1,1,512); $k.Op('endloop0'); $k.Op('endloop1'); $k.Until(4,'tile'); $k.Op('return'); return $k.Steps.ToArray()
    }
    # ---- Leaky ReLU ----   y = max(x, slope x), slope from 0 to 1.      r0 = x, r1 = y (may be r0), r2 = record: 0 blocks of 2,048 bytes, 4 slope, Q15
    static [hashtable[]] LeakyRelu([string]$Name){
        $k=[StepList]::new($Name); $k.Imm(6,0x80008000L); $k.R2('vsplat',31,6); $k.Load('load',6,2,4); $k.R2('vsplat-h',30,6); $k.Load('load',3,2,0); $k.I('asl-i',3,3,2); $k.Loop(0,3,'four')
        foreach($q in 0..3){ $k.Load('vload',$q,0,128*$q) }; foreach($q in 0..3){ $k.R3('vxor',$q,$q,31); $k.R3('vmpy-h-rnd-sat',4+$q,$q,30) }
        foreach($q in 0..3){ $k.R3('vmax-h',$q,$q,4+$q); $k.R3('vxor',$q,$q,31); $k.Store('vstore',$q,1,128*$q) }
        $k.I('addi',0,0,512); $k.I('addi',1,1,512); $k.Op('endloop0'); $k.Op('return'); return $k.Steps.ToArray()
    }
}
