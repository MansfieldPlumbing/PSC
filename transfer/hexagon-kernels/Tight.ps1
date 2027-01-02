# Ternary weights and their scales to the matrix unit's bytes, for what UnpackKernels can't: from 1.75 bits a weight, scales included, where 2-bit codes take 2.06; and as weight.b wants them, in two's complement, which passes of 64 outputs
# (weight.b:deep) need. Exact.
# Needs PSC's HexagonExecution faculty (StepList, Weave), Loops.ps1 and Unpack.ps1. README.md, "Scales inside the weights".
class TightKernels {
    # Three of them are one of 27 numbers, which five bits hold, and a look-up takes just the lowest five bits of a byte. So a byte is three weights, and its three bits above
    # are for others: of five bytes there are 15, three numbers more. 43 numbers for 128 weights are 27 bytes, and 128 weights are what one byte of a vector holds of four sets: 27 vectors for them, where two bits a weight take 32.
    # Byte $at of 128 stands for the same output and the same quarter as in the 2-bit codes: 4,096 bytes of those in, 3,456 out. Of says how each number is made of them.
    static [int[]] Of([int]$n){
        # the n-th number of 43: its own byte, or up to three others with the places each goes to the right. What doesn't belong there of a byte, and of its neighbour in the word, is taken into account here
        [int]$from=5*($n -shr 3);switch($n -band 7){0{return [int[]]@($from)};1{return [int[]]@(($from+1))};2{return [int[]]@($from,5,($from+1),2)};3{return [int[]]@(($from+2))};4{return [int[]]@(($from+3))};5{return [int[]]@(($from+2),5,($from+3),2)};6{return [int[]]@(($from+4))}}
        return [int[]]@(($from+4),5,($from+1),4,($from+3),3)
    }
    static [byte[]] Codes([byte[]]$codes,[int]$at){
        [byte[]]$made=[byte[]]::new(3456);[int[]]$wants=[int[]]::new(43)
        for([int]$word=31;$word -ge 0;$word--){
            # the four bytes of a word from the last to the first, because a shift brings the next one's lowest bits in
            [int[]]$next=[int[]]::new(27)
            for([int]$lane=4*$word+3;$lane -ge 4*$word;$lane--){
                for([int]$n=0;$n -lt 43;$n++){
                    [int]$one=0;[int]$by=1;for([int]$v=3*$n;$v -lt 3*$n+3 -and $v -lt 128;$v++){[int]$code=([int]$codes[$at+128*($v -shr 2)+$lane] -shr (2*($v -band 3))) -band 3;if($code -eq 2){throw 'A code is 0, 1 or 3.'};if($code){$one+=$by*(($code+1) -shr 1)};$by*=3};$wants[$n]=$one
                }
                [int[]]$b=[int[]]::new(27);for([int]$n=0;$n -lt 43;$n++){[int[]]$of=[TightKernels]::Of($n);if($of.Length -eq 1){$b[$of[0]]=$wants[$n]}}
                for([int]$from=0;$from -lt 27;$from+=5){
                    for([int]$pair=0;$pair -lt 4 -and $from+$pair+1 -lt 27;$pair+=2){
                        [int]$want=$wants[8*[int]($from/5)+2+3*($pair -shr 1)];[int]$x=$from+$pair;$b[$x+1]=$b[$x+1] -bor ((($want -shr 3) -bxor ($next[$x] -band 3)) -shl 5);$b[$x]=$b[$x] -bor ((($want -band 7) -bxor (($b[$x+1] -shr 2) -band 7)) -shl 5)
                    }
                    if($from -eq 25){continue};[int]$last=$wants[8*[int]($from/5)+7]
                    $b[$from+1]=$b[$from+1] -bor (((($last -shr 3) -bxor $next[$from+4] -bxor ($b[$from+3] -shr 6)) -band 1) -shl 7)
                    $b[$from+3]=$b[$from+3] -bor (((($last -shr 4) -bxor ($next[$from+4] -shr 1) -bxor $next[$from+1]) -band 1) -shl 7)
                    $b[$from+4]=$b[$from+4] -bor ((($last -bxor ($b[$from+1] -shr 4) -bxor ($b[$from+3] -shr 3)) -band 7) -shl 5)
                }
                for([int]$n=0;$n -lt 27;$n++){$made[128*$n+$lane]=[byte]$b[$n]};$next=$b
            }
        }
        return $made
    }
    # What a look-up leaves of a scale, a vector for each place: of a number's three weights, or of 2-bit codes the two in a byte's lowest four bits. With $Signed -1 leaves the lowest number there is, and -scale is the larger of the two.
    static [byte[]] Table([bool]$Tight,[bool]$Signed){
        [byte[]]$made=[byte[]]::new(384);[byte[]]$left=[byte[]]@(0,0x7F,0xFE);if($Signed){$left[2]=0x80}
        for([int]$n=0;$n -lt 32;$n++){
            if($Tight){if($n -lt 27){$made[2*$n]=$left[$n%3];$made[128+2*$n]=$left[[int][Math]::Floor($n/3)%3];$made[256+2*$n]=$left[[int][Math]::Floor($n/9)]}}
            else{for([int]$q=0;$q -lt 2;$q++){[int]$code=($n -shr (2*$q)) -band 3;$made[128*$q+2*$n]=$left[($code+1) -shr 1]}}
        }
        return $made
    }
    # As UnpackKernels::Unpack: r1 = scales, r3 = weights, r5 = grains of eight sets, $Pair; r0 = Codes, 3,456 bytes for four sets, or with $Tight off the 2-bit codes, 4,096; r2 = Table with the same $Tight and $Signed. Without $Signed the bytes are weight.sm's.
    # Four sets are a turn. Each vector is a look-up, two packets later an AND with the scales, with $Signed then the larger of that and -scale, and a store. What gets numbers and scales ready goes into the rooms that are left, each step
    # as late as what needs it allows. The look-ups stand one in a packet, with so many packets without one in between that there is room enough.
    static [hashtable[]] Unpack([string]$Name,[bool]$Tight,[bool]$Pair,[bool]$Signed){
        [int[]]$to=[int[]]@(3,7,8,9,10,11,12,13);[StepList]$k=[StepList]::new($Name);$k.Enter();if($Pair){$k.Imm(4,2048);$k.Steps.Add(@{Op='set-by';s=4});for([int]$n=1;$n -lt 8;$n++){$k.I('addi',$to[$n],3,128*$n)}}
        for([int]$n=0;$n -lt 3;$n++){$k.Load('vload',(29+$n),2,128*$n)};$k.Imm(6,0);for([int]$n=2;$n -le 5;$n++){$k.Imm(13+$n,$n)};$k.I('asl-i',5,5,1);[int[]]$free=[VectorKernels]::Range(0,28);if($Signed){$k.Imm(4,0x7E7E7E7E);$k.R2('vsplat',28,4);$free=[VectorKernels]::Range(0,27)}
        [int]$vectors=32;if($Tight){$vectors=27};[int]$others=$vectors+7;if($Tight){$others+=58}else{$others+=32};[int]$steps=3;if($Signed){$steps=4;$others+=4}
        for([int]$every=[Math]::Max(128,[int][Math]::Ceiling((128*$steps+$others)/4.0));$every -lt 200;$every++){
            for([int]$early=0;$early -lt 16;$early++){
                [LoopWeave]$loop=[TightKernels]::Turn($every,$early,$Tight,$Pair,$Signed,$to);if($null -eq $loop){continue};[int]$had=$k.Steps.Count
                try{$loop.Into($k,5,2,$free,'four')}catch{while($k.Steps.Count -gt $had){$k.Steps.RemoveAt($k.Steps.Count-1)};continue}
                $k.Leave();return $k.Steps.ToArray()
            }
        }
        throw 'No order of the steps fits.'
    }
    # The numbers come in by one register that goes on by itself, so a turn's last load has to stand before the next turn's first: $early brings the last ones so much forward.
    hidden static [LoopWeave] Turn([int]$every,[int]$early,[bool]$Tight,[bool]$Pair,[bool]$Signed,[int[]]$to){
        [LoopWeave]$loop=[LoopWeave]::new();[Weave]$w=$loop.Turn;[Collections.Generic.List[int]]$when=[Collections.Generic.List[int]]::new();[int[]]$have=[int[]]::new($every);[bool[]]$shift=[bool[]]::new($every);[bool[]]$load=[bool[]]::new($every)
        [int[]]$at=[int[]]::new(128);[int[]]$later=[int[]]@(0,2,3);if($Signed){$later=[int[]]@(0,2,3,4)};for([int]$v=0;$v -lt 128;$v++){$at[$v]=$v+[int][Math]::Floor($v*($every-128)/128);foreach($one in $later){$have[($at[$v]+$one)%$every]++}}
        [int]$vectors=32;[int]$numbers=64;[int]$each=2;if($Tight){$vectors=27;$numbers=43;$each=3}
        [int[]]$code=[int[]]::new($vectors);[int[]]$need=[int[]]::new($vectors);for([int]$n=0;$n -lt $vectors;$n++){$code[$n]=$w.New();$need[$n]=1000};[int[]]$scale=[int[]]::new(4);[int[]]$less=[int[]]::new(4);for([int]$n=0;$n -lt 4;$n++){$scale[$n]=$w.New();$less[$n]=$w.New()}
        # what the look-ups take, the last first
        [int[]]$number=[int[]]::new($numbers)
        for([int]$n=$numbers-1;$n -ge 0;$n--){
            [int[]]$of=[int[]]@(($n -shr 1));if($Tight){$of=[TightKernels]::Of($n)}elseif($n -band 1){$of=[int[]]@(($n -shr 1),4)};[int]$by=$at[$each*$n]-2;if($of.Length -eq 1){$number[$n]=$code[$of[0]];$need[$of[0]]=[Math]::Min($need[$of[0]],$by);continue}
            [int]$made=$w.New();$number[$n]=$made
            for([int]$j=$of.Length-2;$j -ge 2;$j-=2){
                [int]$left=$w.New();[int]$right=$w.New();$by=[TightKernels]::Free($have,$null,$by);if($by -eq [int]::MinValue){return $null};$w.Add(@{Op='vxor';d=$made;s=$left;t=$right},$made,[int[]]@($left,$right));$when.Add($by);$by-=2;$made=$left
                [int]$moved=[TightKernels]::Free($have,$shift,$by);if($moved -eq [int]::MinValue){return $null};$w.Add(@{Op='vlsr-uw';d=$right;s=$code[$of[$j]];t=(13+$of[$j+1])},$right,[int[]]@($code[$of[$j]]));$when.Add($moved);$need[$of[$j]]=[Math]::Min($need[$of[$j]],$moved-2)
            }
            [int]$first=[TightKernels]::Free($have,$shift,$by);if($first -eq [int]::MinValue){return $null};$w.Add(@{Op='vlsr-uw';d=$made;s=$code[$of[0]];t=(13+$of[1])},$made,[int[]]@($code[$of[0]]));$when.Add($first);$need[$of[0]]=[Math]::Min($need[$of[0]],$first-2)
        }
        # the scales of four sets, each four times beside itself, and with $Signed -scale: for an odd number in two's complement the other bits, all but the lowest
        [int]$all=$w.New();[int[]]$half=[int[]]@($w.New(),$w.New());[int[]]$before=[int[]]@(1000,1000)
        for([int]$n=3;$n -ge 0;$n--){
            [int]$t=$at[32*$n];if($Signed){[int]$turned=[TightKernels]::Free($have,$null,$t+1);if($turned -eq [int]::MinValue){return $null};$w.Add(@{Op='vxor';d=$less[$n];s=$scale[$n];t=28},$less[$n],[int[]]@($scale[$n]));$when.Add($turned);$t=[Math]::Min($t,$turned-2)}
            [string]$op='vshuffe-h';if($n -gt 1){$op='vshuffo-h'};$t=[TightKernels]::Free($have,$null,$t);if($t -eq [int]::MinValue){return $null};$w.Add(@{Op=$op;d=$scale[$n];s=$half[$n -band 1];t=$half[$n -band 1]},$scale[$n],[int[]]@($half[$n -band 1]));$when.Add($t);$before[$n -band 1]=[Math]::Min($before[$n -band 1],$t-2)
        }
        [int]$t1=[TightKernels]::Free($have,$null,$before[1]);[int]$t0=[TightKernels]::Free($have,$null,$before[0]);if([Math]::Min($t0,$t1) -eq [int]::MinValue){return $null}
        $w.Add(@{Op='vshuffo-b';d=$half[1];s=$all;t=$all},$half[1],[int[]]@($all));$when.Add($t1);$w.Add(@{Op='vshuffe-b';d=$half[0];s=$all;t=$all},$half[0],[int[]]@($all));$when.Add($t0)
        [int]$come=[TightKernels]::Free($have,$load,[Math]::Min($t0,$t1)-2);if($come -eq [int]::MinValue){return $null};$when.Add($come);$w.Add(@{Op='vload-post';d=$all;s=1;i=1},$all,[int[]]::new(0));$w.Steps.get_Item($w.Steps.Count-1).Kind=[WeaveKind]::Memory
        [int]$next=$need[$vectors-1]-$early+1;[int]$end=[int]::MinValue;for([int]$n=$vectors-1;$n -ge 0;$n--){$next=[TightKernels]::Free($have,$load,[Math]::Min($need[$n],$next-1));if($next -eq [int]::MinValue){return $null};$end=[Math]::Max($end,$next);if($end-$next -ge $every){return $null};$when.Add($next);$w.Add(@{Op='vload-post';d=$code[$n];s=0;i=1},$code[$n],[int[]]::new(0));$w.Steps.get_Item($w.Steps.Count-1).Kind=[WeaveKind]::Memory}
        for([int]$v=0;$v -lt 128;$v++){
            [int]$place=$v%$each;[int]$what=$w.New();[int]$from=$number[[int](($v-$place)/$each)];$w.Add(@{Op='vlut32-nm';d=$what;s=$from;v=(29+$place);x=6},$what,[int[]]@($from));$when.Add($at[$v]);[int]$weight=$w.R3('vand',$what,$scale[$v -shr 5]);$when.Add($at[$v]+2)
            if($Signed){$weight=$w.R3('vmax-b',$weight,$less[$v -shr 5]);$when.Add($at[$v]+3)}
            [hashtable]$store=@{Op='vstore-post';t=$weight;s=3;i=1};if($Pair){$store=@{Op='vstore-by';t=$weight;s=$to[$v -band 7]}};$w.Add($store,-1,[int[]]@($weight));$when.Add($at[$v]+$later[$later.Length-1]);$w.Steps.get_Item($w.Steps.Count-1).Kind=[WeaveKind]::Memory
        }
        $loop.Fixed($every,$when.ToArray());return $loop
    }
    # The latest packet up to $by that has room, and where $once isn't empty, none of that kind yet
    hidden static [int] Free([int[]]$have,[bool[]]$once,[int]$by){
        [int]$every=$have.Length;for([int]$t=$by;$t -gt $by-$every;$t--){[int]$p=(($t%$every)+$every)%$every;if($have[$p] -lt 4 -and ($null -eq $once -or $once.Length -eq 0 -or !$once[$p])){$have[$p]++;if($null -ne $once -and $once.Length){$once[$p]=$true};return $t}};return [int]::MinValue
    }
}
