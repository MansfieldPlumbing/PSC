# Ternary weights in 1.75 bits each, scales included, where UnpackKernels takes 2.06, and the same bytes for the matrix unit from them, in as many packets. Exact.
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
    # What the first, second and third weight of a number leave of a scale, a vector each
    static [byte[]] Table(){
        [byte[]]$made=[byte[]]::new(384);[byte[]]$left=[byte[]]@(0,0x7F,0xFE);for([int]$n=0;$n -lt 27;$n++){$made[2*$n]=$left[$n%3];$made[128+2*$n]=$left[[int][Math]::Floor($n/3)%3];$made[256+2*$n]=$left[[int][Math]::Floor($n/9)]};return $made
    }
    # As UnpackKernels::Unpack, with r0 = Codes, 3,456 bytes for four sets, and r2 = Table. Packet v of a turn of 128 has the look-up of vector v, what the scale leaves of vector v - 2 and the store of vector v - 4. The fourth step of a packet is one of
    # the 92 that get numbers and scales ready, each as late as what needs it allows.
    static [hashtable[]] Unpack([string]$Name,[bool]$Pair){
        [int[]]$to=[int[]]@(3,7,8,9,10,11,12,13);[StepList]$k=[StepList]::new($Name);$k.Enter();if($Pair){$k.Imm(4,2048);$k.Steps.Add(@{Op='set-by';s=4});for([int]$n=1;$n -lt 8;$n++){$k.I('addi',$to[$n],3,128*$n)}}
        for([int]$n=0;$n -lt 3;$n++){$k.Load('vload',(29+$n),2,128*$n)};$k.Imm(6,0);for([int]$n=2;$n -le 5;$n++){$k.Imm(13+$n,$n)};$k.I('asl-i',5,5,1)
        [LoopWeave]$loop=[LoopWeave]::new();[Weave]$w=$loop.Turn;[Collections.Generic.List[int]]$when=[Collections.Generic.List[int]]::new();[bool[]]$busy=[bool[]]::new(128)
        [int[]]$code=[int[]]::new(27);[int[]]$need=[int[]]::new(27);for([int]$n=0;$n -lt 27;$n++){$code[$n]=$w.New();$need[$n]=1000};[int[]]$scale=[int[]]::new(4);for([int]$n=0;$n -lt 4;$n++){$scale[$n]=$w.New()}
        # numbers made of other bytes, the last first
        [int[]]$number=[int[]]::new(43)
        for([int]$n=42;$n -ge 0;$n--){
            [int[]]$of=[TightKernels]::Of($n);if($of.Length -eq 1){$number[$n]=$code[$of[0]];$need[$of[0]]=[Math]::Min($need[$of[0]],3*$n-2);continue}
            [int]$made=$w.New();$number[$n]=$made;[int]$by=3*$n-2
            for([int]$j=$of.Length-2;$j -ge 2;$j-=2){
                [int]$left=$w.New();[int]$right=$w.New();$by=[TightKernels]::Free($busy,$by);$w.Add(@{Op='vxor';d=$made;s=$left;t=$right},$made,[int[]]@($left,$right));$when.Add($by);$by-=2;$made=$left
                [int]$shift=[TightKernels]::Free($busy,$by);$w.Add(@{Op='vlsr-uw';d=$right;s=$code[$of[$j]];t=(13+$of[$j+1])},$right,[int[]]@($code[$of[$j]]));$when.Add($shift);$need[$of[$j]]=[Math]::Min($need[$of[$j]],$shift-2)
            }
            [int]$first=[TightKernels]::Free($busy,$by);$w.Add(@{Op='vlsr-uw';d=$made;s=$code[$of[0]];t=(13+$of[1])},$made,[int[]]@($code[$of[0]]));$when.Add($first);$need[$of[0]]=[Math]::Min($need[$of[0]],$first-2)
        }
        # the scales of four sets, each four times beside itself
        [int]$all=$w.New();[int[]]$half=[int[]]@($w.New(),$w.New());[int[]]$by2=[int[]]@(1000,1000);for([int]$n=3;$n -ge 0;$n--){[string]$op='vshuffe-h';if($n -gt 1){$op='vshuffo-h'};[int]$t=[TightKernels]::Free($busy,32*$n);$w.Add(@{Op=$op;d=$scale[$n];s=$half[$n -band 1];t=$half[$n -band 1]},$scale[$n],[int[]]@($half[$n -band 1]));$when.Add($t);$by2[$n -band 1]=[Math]::Min($by2[$n -band 1],$t-2)}
        [int]$t1=[TightKernels]::Free($busy,$by2[1]);$w.Add(@{Op='vshuffo-b';d=$half[1];s=$all;t=$all},$half[1],[int[]]@($all));$when.Add($t1);[int]$t0=[TightKernels]::Free($busy,$by2[0]);$w.Add(@{Op='vshuffe-b';d=$half[0];s=$all;t=$all},$half[0],[int[]]@($all));$when.Add($t0)
        $when.Add([TightKernels]::Free($busy,[Math]::Min($t0,$t1)-2));$w.Add(@{Op='vload-post';d=$all;s=1;i=1},$all,[int[]]::new(0));$w.Steps.get_Item($w.Steps.Count-1).Kind=[WeaveKind]::Memory
        [int]$before=1000;for([int]$n=26;$n -ge 0;$n--){$before=[TightKernels]::Free($busy,[Math]::Min($need[$n],$before-1));$when.Add($before);$w.Add(@{Op='vload-post';d=$code[$n];s=0;i=1},$code[$n],[int[]]::new(0));$w.Steps.get_Item($w.Steps.Count-1).Kind=[WeaveKind]::Memory}
        for([int]$v=0;$v -lt 128;$v++){
            [int]$third=$v%3;[int]$what=$w.New();[int]$from=$number[[int](($v-$third)/3)];$w.Add(@{Op='vlut32-nm';d=$what;s=$from;v=(29+$third);x=6},$what,[int[]]@($from));$when.Add($v);[int]$weight=$w.R3('vand',$what,$scale[$v -shr 5]);$when.Add($v+2)
            [hashtable]$store=@{Op='vstore-post';t=$weight;s=3;i=1};if($Pair){$store=@{Op='vstore-by';t=$weight;s=$to[$v -band 7]}};$w.Add($store,-1,[int[]]@($weight));$when.Add($v+4);$w.Steps.get_Item($w.Steps.Count-1).Kind=[WeaveKind]::Memory
        }
        $loop.Fixed(128,$when.ToArray());$loop.Into($k,5,2,[int[]](0..28),'four');$k.Leave();return $k.Steps.ToArray()
    }
    # The latest packet up to $by whose fourth step is free
    hidden static [int] Free([bool[]]$busy,[int]$by){for([int]$t=$by;$t -gt $by-128;$t--){[int]$p=(($t%128)+128)%128;if(!$busy[$p]){$busy[$p]=$true;return $t}};throw 'No packet is free.'}
}
