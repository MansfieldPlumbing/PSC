# RowTiles' kernels in QEMU against exact arithmetic, beside the three passes that they replace. Typed, for PSC to compile: Test-RowTiles.ps1 does that and runs it.
# A program for QEMU calls one kernel with the addresses of its data, writes QEMU's counters and the data back, and ends. QEMU has no qf32, so float steps run as FloatStand's; packets are counted with whole-number steps that take the same places.
class TrialRun {[byte[][]]$Data;[int]$Packets}
class TrialRig {
    [HexagonCatalog]$Catalog;[HexagonEncoder]$Encoding;[string]$Qemu;[string]$File
    static [TrialRig] Create([string]$Qemu,[string]$File){[TrialRig]$rig=[TrialRig]::new();$rig.Catalog=[HexagonCatalog]::V73();$rig.Encoding=[HexagonEncoder]::Create($rig.Catalog);$rig.Qemu=$Qemu;$rig.File=$File;return $rig}
    [byte[]] Code([hashtable[]]$tables,[bool]$plain){
        [HexagonStep[]]$list=[HexagonStep]::FromTables($this.Catalog,$tables);if(!$plain){$list=[HexagonPackets]::Group($this.Catalog,$list,[HexagonPacketOptions]::Create(4,63,$true))}
        [HexagonLayout]$layout=[HexagonLayout]::Create($this.Catalog,$list);[byte[]]$image=[byte[]]::new([int]$layout.Size);[HexagonEncoder]::Encode($this.Encoding,$list,$layout,0L,[Collections.Generic.Dictionary[string,long]]::new(),$image,0);return $image
    }
    hidden static [void] Word([byte[]]$image,[int]$at,[long]$value){for([int]$b=0;$b -lt 4;$b++){$image[$at+$b]=[byte](($value -shr (8*$b)) -band 255)}}
    # r0 up: $given[n] is a number, or with $which[n] from 0 up so many bytes into that piece of data
    [TrialRun] Run([byte[]]$code,[byte[][]]$data,[int[]]$which,[long[]]$given){
        [long]$codeAt=0x100000;[long]$dataAt=0x1000000;[long[]]$place=[long[]]::new($data.Length);[long]$end=$dataAt+8192;for([int]$n=0;$n -lt $data.Length;$n++){$place[$n]=$end;$end+=([long]$data[$n].Length+2047) -band -2048L}
        [StepList]$s=[StepList]::new('start');[Collections.Generic.List[int]]$at=[Collections.Generic.List[int]]::new();[Collections.Generic.List[long]]$word=[Collections.Generic.List[long]]::new();$s.Imm(29,$end+65536);$s.Imm(16,$dataAt)
        for([int]$n=0;$n -lt $given.Length;$n++){[long]$value=$given[$n];if($which[$n] -ge 0){$value+=$place[$which[$n]]};$s.Imm(20+$n,$value)}
        for([int]$turn=0;$turn -lt 2;$turn++){
            for([int]$n=0;$n -lt 3;$n++){$at.Add($s.Steps.Count);$word.Add(0x6A14C000L+0x10000L*$n);$s.I('addi',0,0,0);$s.Store('store',0,16,12*$turn+4*$n)}
            if($turn -eq 0){for([int]$n=0;$n -lt $given.Length;$n++){$s.I('addi',$n,20+$n,0)};$s.Imm(14,$codeAt+4096);$s.Steps.Add(@{Op='callr';s=14})}
        }
        $s.Imm(6,64);$s.Imm(0,1);$s.Imm(1,$dataAt);$s.Imm(2,$end-$dataAt);$at.Add($s.Steps.Count);$word.Add(0x5400C004L);$s.I('addi',0,0,0);$s.Imm(6,94);$s.Imm(0,0);$at.Add($s.Steps.Count);$word.Add(0x5400C004L);$s.I('addi',0,0,0)
        [byte[]]$start=$this.Code($s.Steps.ToArray(),$true);for([int]$n=0;$n -lt $at.Count;$n++){[TrialRig]::Word($start,4*$at.get_Item($n),$word.get_Item($n))}
        [int]$codeBytes=4096+$code.Length;[int]$dataFile=(65536+$codeBytes+65535) -band -65536;[int]$size=[int]($end-$dataAt);[byte[]]$image=[byte[]]::new($dataFile+$size)
        # ELF: 32 bits, little end first, a program for machine 164 with two parts to load
        [byte[]]$head=[byte[]]@(0x7F,0x45,0x4C,0x46,1,1,1);$head.CopyTo($image,0);[int[]]$shorts=[int[]]@(16,2,18,164,40,52,42,32,44,2);for([int]$n=0;$n -lt $shorts.Length;$n+=2){$image[$shorts[$n]]=[byte]$shorts[$n+1]}
        [TrialRig]::Word($image,20,1);[TrialRig]::Word($image,24,$codeAt);[TrialRig]::Word($image,28,52);[TrialRig]::Word($image,36,0x73)
        [long[]]$parts=[long[]]@(1,65536,$codeAt,$codeAt,$codeBytes,$codeBytes,5,65536,1,$dataFile,$dataAt,$dataAt,$size,($size+131072),6,65536);for([int]$n=0;$n -lt 16;$n++){[TrialRig]::Word($image,52+4*$n,$parts[$n])}
        $start.CopyTo($image,65536);$code.CopyTo($image,65536+4096);for([int]$n=0;$n -lt $data.Length;$n++){$data[$n].CopyTo($image,[int]($dataFile+$place[$n]-$dataAt))}
        [IO.File]::WriteAllBytes($this.File,$image);[IO.File]::SetUnixFileMode($this.File,[IO.UnixFileMode]448)
        [Diagnostics.ProcessStartInfo]$info=[Diagnostics.ProcessStartInfo]::new($this.Qemu);$info.ArgumentList.Add('-cpu');$info.ArgumentList.Add('v73');$info.ArgumentList.Add($this.File);$info.RedirectStandardOutput=$true
        [Diagnostics.Process]$process=[Diagnostics.Process]::Start($info);[IO.MemoryStream]$said=[IO.MemoryStream]::new();$process.StandardOutput.BaseStream.CopyTo($said);$process.WaitForExit();if($process.ExitCode -ne 0){throw "The program ended with $($process.ExitCode)."}
        [byte[]]$all=$said.ToArray();if($all.Length -ne $size){throw 'The program did not write all of its data.'}
        [TrialRun]$run=[TrialRun]::new();$run.Data=[byte[][]]::new($data.Length);for([int]$n=0;$n -lt $data.Length;$n++){[byte[]]$one=[byte[]]::new($data[$n].Length);[Buffer]::BlockCopy($all,[int]($place[$n]-$dataAt),$one,0,$one.Length);$run.Data[$n]=$one}
        $run.Packets=[BitConverter]::ToInt32($all,12)-[BitConverter]::ToInt32($all,0)-7;return $run
    }
    # A kernel with floats: what it makes, and the packets that it takes. $packed: its packets are made already
    [TrialRun] Floats([hashtable[]]$steps,[bool]$packed,[byte[][]]$data,[int[]]$which,[long[]]$given){
        [int]$packets=$this.Run($this.Code([FloatStand]::Like($steps),$packed),$data,$which,$given).Packets;[hashtable[]]$apart=$steps;if($packed){$apart=[TrialRig]::Apart($steps)}
        [TrialRun]$run=$this.Run($this.Code([FloatStand]::Lower($apart),$packed),$data,$which,$given);$run.Packets=$packets;return $run
    }
    # The steps of each packet one after the other, as a packet has it: who reads a register goes before the one that writes it. Where two wait for each other, one writes first, and its register's old value comes back from memory for the other. r27 is lost.
    static [hashtable[]] Apart([hashtable[]]$steps){
        [StepList]$k=[StepList]::new('apart');[int]$from=0
        while($from -lt $steps.Length){
            [int]$to=$from;while($steps[$to].ContainsKey('Pack')){$to++};[bool[]]$done=[bool[]]::new($to-$from+1);[bool[]]$moved=[bool[]]::new(32)
            for([int]$turn=$from;$turn -le $to;$turn++){
                [int]$found=-1;[int]$first=-1
                for([int]$i=$from;$i -le $to -and $found -lt 0;$i++){
                    if($done[$i-$from]){continue};[bool]$free=$true;for([int]$j=$from;$j -le $to -and $free;$j++){if($j -ne $i -and !$done[$j-$from]){$free=![TrialRig]::Changes($steps[$i],$steps[$j])}}
                    if($free){$found=$i}elseif($first -lt 0 -and ([string]$steps[$i]['Op']).StartsWith('v')){$first=$i}
                }
                [bool[]]$old=[bool[]]$moved.Clone()
                if($found -lt 0){
                    if($first -lt 0){throw 'Steps without vectors wait for each other.'};$found=$first;[int]$d=[int]$steps[$found]['d'];$k.Imm(27,[TrialRig]::Room)
                    for([int]$r=$d;$r -lt $d+[TrialRig]::Writes($steps[$found]);$r++){$k.Store('vstore',$r,27,(128*($r -band 7)));if($moved[$r]){throw 'A register with two writers.'};$moved[$r]=$true;for([int]$s=0;$s -lt 32;$s++){if($s -ne $r -and $moved[$s] -and ($s -band 7) -eq ($r -band 7)){throw 'Two registers for one place.'}}}
                }
                [hashtable]$one=$steps[$found].Clone();$one.Remove('Pack');[bool[]]$back=[bool[]]::new(32);[bool]$any=$false;for([int]$r=0;$r -lt 32;$r++){if($old[$r] -and [TrialRig]::Reads($one,$r,$true)){$back[$r]=$true;$any=$true}}
                if($any){$k.Imm(27,[TrialRig]::Room+1024);for([int]$r=0;$r -lt 32;$r++){if($back[$r]){$k.Store('vstore',$r,27,(128*($r -band 7)));$k.Load('vload',$r,27,(128*($r -band 7)-1024))}}}
                $k.Steps.Add($one);if($any){for([int]$r=0;$r -lt 32;$r++){if($back[$r]){$k.Load('vload',$r,27,(128*($r -band 7)))}}};$done[$found-$from]=$true
            }
            $from=$to+1
        }
        return $k.Steps.ToArray()
    }
    static [long] $Room=0x1001000
    hidden static [int] Writes([hashtable]$one){[string]$op=[string]$one['Op'];if(!$one.ContainsKey('d')){return 0};if($op -ceq 'vshuff' -or $op.StartsWith('vlut16') -or $op -ceq 'vmpy-hf-qf32'){return 2};return 1}
    # whether $one writes what $other still has to read
    hidden static [bool] Changes([hashtable]$one,[hashtable]$other){for([int]$n=0;$n -lt [TrialRig]::Writes($one);$n++){if([TrialRig]::Reads($other,([int]$one['d']+$n),([string]$one['Op']).StartsWith('v'))){return $true}};return $false}
    hidden static [bool] Reads([hashtable]$step,[int]$r,[bool]$vector){
        [string]$op=[string]$step['Op'];[string[]]$fields=[string[]]@('s','t','v','d','x','r')
        for([int]$n=0;$n -lt 6;$n++){
            [string]$field=$fields[$n];if(!$step.ContainsKey($field)){continue};if($field -ceq 'd' -and !($op -ceq 'vlut16-or')){continue};[int]$at=[int]$step[$field];[bool]$wide=$op.StartsWith('v')
            if($field -cin 'x','r'){$wide=$false}elseif($field -ceq 's' -and ($op -ceq 'vload' -or $op -ceq 'vstore')){$wide=$false}elseif($field -ceq 't' -and $op -cin 'vasl-h','vasl-w','vasr-w','vlsr-uw'){$wide=$false}
            if($wide -ne $vector){continue};[int]$last=$at;if($op -ceq 'vconv-qf32-hf' -or ($field -ceq 'd' -and $op -ceq 'vlut16-or')){$last=$at+1};if($r -ge $at -and $r -le $last){return $true}
        }
        return $false
    }
}
class RowTilesTrial {
    static [byte[]] Ints([int[]]$x){[byte[]]$b=[byte[]]::new(4*$x.Length);[Buffer]::BlockCopy($x,0,$b,0,$b.Length);return $b}
    static [byte[]] Singles([float[]]$x){[byte[]]$b=[byte[]]::new(4*$x.Length);[Buffer]::BlockCopy($x,0,$b,0,$b.Length);return $b}
    static [double] Normal([Random]$random){return [Math]::Sqrt(-2*[Math]::Log(1-$random.NextDouble()))*[Math]::Cos(2*[Math]::PI*$random.NextDouble())}
    static [double] Half([byte[]]$tiles,[int]$at){
        [int]$bits=[int]$tiles[$at]+256*[int]$tiles[$at+1];[int]$power=($bits -shr 10) -band 31;[double]$part=$bits -band 1023;if($power){$part+=1024}else{$power=1};if($power -eq 31){throw 'A number of a tile is too large for a half float.'}
        $part=[Math]::ScaleB($part,$power-25);if($bits -band 32768){$part=-$part};return $part
    }
    # One matrix of 64 or 128 rows by 128: the old way and the new one from the same planes. $size: how large the sums' values are; $tail: one sum in 50 is so many times larger; $unit: what 1 of an int32 row is worth, 2^-24 for queries and keys and 2^-16 for
    # values, $worth the same in the tiles. Limits are set by the caller before anything runs: $most, times the old way's error; $root, for the lengths.
    static [string] Matrix([TrialRig]$rig,[string]$name,[int]$times,[double]$size,[double]$tail,[int]$unit,[int]$worth,[int]$seed,[double]$most,[double]$root){
        [Random]$random=[Random]::new($seed);[int]$rows=64*$times;[float[]]$row=[float[]]::new($rows);for([int]$r=0;$r -lt $rows;$r++){$row[$r]=[float]($size*(0.3+0.7*$random.NextDouble()))};[float]$one=[float]6e-8;[int]$exponent=1
        [byte[]]$given=[byte[]]::new(768+128*$rows);[GateKernels]::SiluTable().CopyTo($given,0);[int[]]$none=[int[]]@(0,-1,1,-1,-1,-1,-1);[byte[]]$scales=$rig.Code([TapKernels]::Scales('k'),$false)
        [byte[]]$rowBytes=[RowTilesTrial]::Singles($row);[long]$oneBits=[long][BitConverter]::SingleToInt32Bits($one);[byte[]]$oldRecord=$rig.Run($scales,[byte[][]]@($rowBytes,$given),$none,[long[]]@(0,$oneBits,0,$exponent,$unit,$rows,-22)).Data[1]
        [byte[]]$newRecord=$rig.Run($scales,[byte[][]]@($rowBytes,$given),$none,[long[]]@(0,$oneBits,0,$exponent,-26,$rows,-22)).Data[1]
        [double[]]$exact=[double[]]::new(128*$rows);[byte[]]$whole=[byte[]]::new(512*$rows);[byte[]]$tiles=[byte[]]::new(256*$rows);[byte[]]$sums=[byte[]]::new(4*32*$rows+256)
        [hashtable[]]$oldTile=[TapKernels]::Tile('k',$true,$true,512);[hashtable[]]$newTile=[RowTiles]::Tile('k',$worth -ne -16);[int]$old=0;[int]$new=0;[byte[]]$oldCode=$rig.Code($oldTile,$true);[bool]$keptSame=$true
        for([int]$tile=0;$tile -lt 4;$tile++){
            [byte[]]$planes=[byte[]]::new(96*$rows);[int[]]$numbers=[int[]]::new(192);[int[]]$before=[int[]]::new(96);[double[]]$w=[double[]]::new(128);[double[]]$m=[double[]]::new(96+32*$rows)
            for([int]$o=0;$o -lt 32;$o++){$numbers[$o]=$random.Next(9000,65536);$numbers[32+$o]=256*$random.Next(-90000,90001);for([int]$q=0;$q -lt 4;$q++){[int]$v=$random.Next(-32767,32768);$w[32*$q+$o]=$v/16384.0;$numbers[64+32*$q+$o]=$v*65536}}
            for([int]$i=0;$i -lt 96;$i++){$before[$i]=[int]($size*2000000*[RowTilesTrial]::Normal($random));$m[$i]=[Math]::ScaleB($before[$i],-22)}
            for([int]$r=0;$r -lt $rows;$r++){for([int]$o=0;$o -lt 32;$o++){
                [double]$x=140000*[RowTilesTrial]::Normal($random);if($random.Next(50) -eq 0){$x*=$tail};[int]$sum=[int][Math]::Clamp($x,-4000000.0,4000000.0);[int]$at=128*($r -shr 2)+4*$o+($r -band 3);for([int]$b=0;$b -lt 3;$b++){$planes[$at+32*$rows*$b]=[byte](($sum -shr (8*$b)) -band 255)}
                $m[96+32*$r+$o]=(256.0*$sum+$numbers[32+$o])*$numbers[$o]/65536*$row[$r]*$one;[double]$g=0;for([int]$q=0;$q -lt 4;$q++){$g+=$m[32*($r+$q)+$o]*$w[32*$q+$o]};$exact[128*$r+32*$tile+$o]=[Math]::ScaleB($g/(1+[Math]::Exp(-$g)),$worth-$unit)
            }}
            [byte[]]$coefs=[RowTilesTrial]::Ints($numbers);[byte[]]$keptBytes=[RowTilesTrial]::Ints($before)
            [TrialRun]$a=$rig.Run($oldCode,[byte[][]]@($planes,$coefs,$oldRecord,$whole,$keptBytes),[int[]]@(0,1,2,3,4,-1,-1),[long[]]@(0,0,0,(128*$tile),0,$times,(32*$rows)));$whole=$a.Data[3];$old+=$a.Packets
            [byte[]]$room=[byte[]]::new(32*$rows);[TrialRun]$b_=$rig.Floats($newTile,$true,[byte[][]]@($planes,$coefs,$newRecord,$tiles,$keptBytes,$room),[int[]]@(0,1,2,3,4,-1,-1,-1,5),[long[]]@(0,0,0,(64*$rows*$tile),0,$times,(32*$rows),($worth-$unit-26),0));$new+=$b_.Packets
            # a tile writes its own places and no others
            for([int]$i=0;$i -lt $tiles.Length;$i++){if(($i -lt 64*$rows*$tile -or $i -ge 64*$rows*($tile+1)) -and $tiles[$i] -ne $b_.Data[3][$i]){throw 'A tile wrote where it should not.'}};$tiles=$b_.Data[3];[Buffer]::BlockCopy($b_.Data[5],0,$sums,256*$times*$tile,256*$times)
            [int]$oldKept=[BitConverter]::ToInt32($oldRecord,404);[int]$newKept=[BitConverter]::ToInt32($newRecord,404);for([int]$i=0;$i -lt 96;$i++){[double]$p=[Math]::ScaleB([BitConverter]::ToInt32($a.Data[4],4*$i),$oldKept-22);[double]$q_=[Math]::ScaleB([BitConverter]::ToInt32($b_.Data[4],4*$i),$newKept-22);[double]$want=$m[32*$rows+$i];if([Math]::Abs($q_-$want) -gt 1e-5*$size+[Math]::Abs($p-$want)){$keptSame=$false}}
        }
        # the old passes' second and third
        [byte[]]$oldTiles=[byte[]]::new(256*$rows);[long]$scale=[long][BitConverter]::SingleToInt32Bits([float][Math]::ScaleB(1,$worth));[TrialRun]$h=$rig.Floats([RecurrenceKernels]::Halves('k'),$false,[byte[][]]@($whole,$oldTiles),[int[]]@(0,1,-1,-1,-1,-1),[long[]]@(0,0,$scale,(2*$times),(64*$rows),2048));$oldTiles=$h.Data[1];[int]$halves=$h.Packets
        [int]$squares=0;[int]$join=0;[double]$worst=0;[double]$worstOld=0
        if($worth -ne -16){for([int]$g=0;$g -lt $times;$g++){
            [TrialRun]$s=$rig.Floats([RecurrenceKernels]::Squares('k'),$false,[byte[][]]@($oldTiles,[byte[]]::new(256)),[int[]]@(0,1,-1,-1,-1,-1),[long[]]@((4096*$g),0,0,0,(64*$rows),2048));$squares+=$s.Packets
            [TrialRun]$j=$rig.Floats([RowTiles]::Join('k'),$false,[byte[][]]@($sums,[byte[]]::new(256)),[int[]]@(0,1,-1,-1,-1),[long[]]@((256*$g),0,0,0,(256*$times)));$join+=$j.Packets
            for([int]$r=0;$r -lt 64;$r++){[double]$want=0;for([int]$c=0;$c -lt 128;$c++){[double]$x=$exact[128*(64*$g+$r)+$c];$want+=$x*$x};$worst=[Math]::Max($worst,[Math]::Abs([Math]::Sqrt([BitConverter]::ToSingle($j.Data[1],4*$r)/$want)-1));$worstOld=[Math]::Max($worstOld,[Math]::Abs([Math]::Sqrt([BitConverter]::ToSingle($s.Data[1],4*$r)/$want)-1))}
        }}
        [double]$signal=0;[double]$noise=0;[double]$noiseOld=0;[double]$apart=0;[double]$top=0;[double[]]$rowNoise=[double[]]::new(2)
        for([int]$r=0;$r -lt $rows;$r++){
            [double]$s_=0;[double]$n_=0;[double]$o_=0
            for([int]$c=0;$c -lt 128;$c++){[int]$at=64*$rows*($c -shr 5)+2048*($r -shr 5)+2*(64*(($r -band 31) -shr 1)+2*($c -band 31)+($r -band 1));[double]$want=$exact[128*$r+$c];[double]$got=[RowTilesTrial]::Half($tiles,$at);[double]$was=[RowTilesTrial]::Half($oldTiles,$at);$s_+=$want*$want;$n_+=($got-$want)*($got-$want);$o_+=($was-$want)*($was-$want);$top=[Math]::Max($top,[Math]::Abs($want))}
            $signal+=$s_;$noise+=$n_;$noiseOld+=$o_;$rowNoise[0]=[Math]::Max($rowNoise[0],[Math]::Sqrt($o_/$s_));$rowNoise[1]=[Math]::Max($rowNoise[1],[Math]::Sqrt($n_/$s_))
        }
        [double]$e=100*[Math]::Sqrt($noise/$signal);[double]$eOld=100*[Math]::Sqrt($noiseOld/$signal);[bool]$right=$e -le $most*$eOld -and $rowNoise[1] -le $most*$rowNoise[0] -and $worst -le $root -and $keptSame;[string]$verdict='FAIL';if($right){$verdict='PASS'}
        return "$verdict $name, $rows rows: $($e.ToString('0.0000')) % off exact (three passes $($eOld.ToString('0.0000')) %), worst row $((100*$rowNoise[1]).ToString('0.000')) % ($((100*$rowNoise[0]).ToString('0.000')) %), worst length $((1e6*$worst).ToString('0')) millionths ($((1e6*$worstOld).ToString('0'))), largest $($top.ToString('0.0')); kept rows right: $keptSame; packets $($new+$join) for $($old+$halves+$squares) (loop $new, join $join; tile $old, halves $halves, squares $squares)"
    }
}
