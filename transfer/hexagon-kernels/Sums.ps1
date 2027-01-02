# Long sums: when an output has one step for 1,024 inputs or for a whole row, the matrix unit adds them all up before it is read, and a sum leaves as three planes of bytes. Needs Rows.ps1, Folds.ps1 and Pairs.ps1.
#
# A sum of up to 65,000 products of a byte without a sign and -1, 0 or 1 is below 2^23, so three bytes hold it. 64 rows by 32 outputs are three tiles of 2,048 bytes, as PairKernels::Columns' first three tables cut them:
# byte 128 (row / 4) + 4 o + row % 4 of each.
class SumKernels {
    # Four rows of a tile, 32 outputs: 256 times the sums, int32, as values of the weave.
    static [int[]] Four([Weave]$w,[int]$low,[int]$mid,[int]$high,[int]$none){
        [int[]]$made=[int[]]::new(4)
        for([int]$odd=0;$odd -lt 2;$odd++){
            [string]$op='vshuffe-b';if($odd){$op='vshuffo-b'};[int]$a=$w.R3($op,$low,$none);[int]$b=$w.R3($op,$high,$mid)
            $made[$odd]=$w.R3('vshuffe-h',$b,$a);$made[2+$odd]=$w.R3('vshuffo-h',$b,$a)
        }
        return $made
    }
    # Loads and stores that lie further than a step reaches: the address register of Ways goes along. Way: its register, what stands in it now.
    static [void] Reach([StepList]$k,[StepList]$made,[hashtable]$stands){
        foreach($step in $made.Steps){
            if(([string]$step.Op -ceq 'vload' -or [string]$step.Op -ceq 'vstore') -and $stands.ContainsKey([int]$step.s)){
                [int]$at=$step.s;[int]$far=[int]$step.Offset-[int]$stands[$at];if($far -lt -1024 -or $far -gt 896){$k.I('addi',$at,$at,$far);$stands[$at]=[int]$stands[$at]+$far;$far=0};$step.Offset=$far
            };$k.Steps.Add($step)
        }
    }
    # N[row, o] = seed[o] + sum over spans of  (256 sum C[span, o]) >> 16,  int32, for 16 rows and r5 tiles of 32 outputs, each 128 bytes further in N.
    # r0 = the unit's bytes from the first of the rows on, 6,144 bytes a span, a tile's spans and the tiles one behind the other   r1 = for each tile: for each span 32 words C below 65,536, then seed   r3 = N, its rows $Stride bytes apart   r5 = tiles
    static [hashtable[]] Spans([string]$Name,[int]$Spans,[int]$Stride){
        [StepList]$k=[StepList]::new($Name);$k.Enter();$k.R3('vxor',31,31,31);$k.Loop(1,5,'tile');$k.I('addi',9,0,0);$k.I('addi',10,1,0);$k.I('addi',11,3,0)
        [Weave]$w=[Weave]::new();[int[]]$all=[int[]]::new(16);[int]$seed=-1
        for([int]$s=0;$s -lt $Spans;$s++){
            [int]$c=$w.Load(10,128*$s);if($s -eq $Spans-1){$seed=$w.Load(10,128*$Spans)}
            for([int]$q=0;$q -lt 4;$q++){
                [int[]]$four=[SumKernels]::Four($w,$w.Load(9,(6144*$s+128*$q)),$w.Load(9,(6144*$s+2048+128*$q)),$w.Load(9,(6144*$s+4096+128*$q)),31)
                for([int]$r=0;$r -lt 4;$r++){[int]$one=$w.R3('vmpye-w-uh',$four[$r],$c);if($s){$one=$w.R3('vadd-w',$all[4*$q+$r],$one)};if($s -eq $Spans-1){$w.Store($w.R3('vadd-w',$one,$seed),11,($Stride*(4*$q+$r)))};$all[4*$q+$r]=$one}
            }
        }
        [StepList]$made=[StepList]::new($Name);$w.Into($made,[VectorKernels]::Range(0,30));[SumKernels]::Reach($k,$made,@{9=0;10=0;11=0})
        $k.Imm(4,(6144*$Spans));$k.R3('add',0,0,4);$k.I('addi',1,1,(128*$Spans+128));$k.I('addi',3,3,128);$k.Op('endloop1');$k.Leave();return $k.Steps.ToArray()
    }
    # x[row, o] += (sum over pieces of  N S[piece, row] >> 16) >> shift[row],  N[row, o] = seed[piece, o] + (256 sum C[piece, o]) >> 16,  for 16 rows and r5 tiles: FoldKernels::FoldPieces for pieces that the unit has added up.
    # r0 = the unit's bytes from the first of the rows on, 6,144 bytes a piece, a tile's pieces and the tiles one behind the other   r1 = for each tile and piece: 32 words C, then seed   r3 = x, its rows $Stride bytes apart   r5 = tiles   r7 = PieceScales' table
    static [hashtable[]] Pieces([string]$Name,[int]$Pieces,[int]$Stride){
        [StepList]$k=[StepList]::new($Name);$k.Enter();$k.R3('vxor',31,31,31);$k.Loop(1,5,'tile');$k.I('addi',9,0,0);$k.I('addi',10,1,0);$k.I('addi',11,3,0);$k.I('addi',12,3,0);$k.I('addi',13,7,0)
        [Weave]$w=[Weave]::new();[int[]]$all=[int[]]::new(16)
        for([int]$s=0;$s -lt $Pieces;$s++){
            [int]$c=$w.Load(10,256*$s);[int]$seed=$w.Load(10,(256*$s+128))
            for([int]$q=0;$q -lt 4;$q++){
                [int[]]$four=[SumKernels]::Four($w,$w.Load(9,(6144*$s+128*$q)),$w.Load(9,(6144*$s+2048+128*$q)),$w.Load(9,(6144*$s+4096+128*$q)),31)
                for([int]$r=0;$r -lt 4;$r++){
                    [int]$n=4*$q+$r;[int]$one=$w.R3('vmpye-w-uh',$w.R3('vadd-w',$w.R3('vmpye-w-uh',$four[$r],$c),$seed),$w.Load(13,(2048*$s+128*$n)));if($s){$one=$w.R3('vadd-w',$all[$n],$one)};$all[$n]=$one
                    if($s -eq $Pieces-1){$w.Store($w.R3('vadd-w',$w.R3('vasr-wv',$one,$w.Load(13,(2048*$Pieces+128*$n))),$w.Load(11,$Stride*$n)),12,$Stride*$n)}
                }
            }
        }
        [StepList]$made=[StepList]::new($Name);$w.Into($made,[VectorKernels]::Range(0,30));[SumKernels]::Reach($k,$made,@{9=0;10=0;11=0;12=0;13=0})
        $k.Imm(4,(6144*$Pieces));$k.R3('add',0,0,4);$k.I('addi',1,1,(256*$Pieces));$k.I('addi',3,3,128);$k.Op('endloop1');$k.Leave();return $k.Steps.ToArray()
    }
}
