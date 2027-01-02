# What Test-Through.ps1 runs: programs for QEMU, made-up gates and reads, and the exact answer in double precision. Typed, so that PSC compiles it too. Needs NativeEncoding, ElfEncoding, Hexagon, HexagonExecution and the kernels' assembly.

# A program that calls one kernel with addresses in r0 and on, and writes QEMU's counters and its data back: Invoke-Kernel of Test-Kernels.ps1, compiled
class KernelRun {
    [byte[][]] $Data; [int] $Packets; [int] $Instructions
    hidden static [HexagonCatalog] $Catalog; hidden static [HexagonEncoder] $Encoding
    # $groups 0: the steps stand in packets already, or each alone
    static [byte[]] Code([hashtable[]]$steps,[int]$groups){
        if($null -eq [KernelRun]::Catalog){[KernelRun]::Catalog=[HexagonCatalog]::V73();[KernelRun]::Encoding=[HexagonEncoder]::Create([KernelRun]::Catalog)}
        [object[]]$table=[object[]]::new($steps.Length);for([int]$i=0;$i -lt $steps.Length;$i++){$table[$i]=$steps[$i]}
        [HexagonStep[]]$list=[HexagonStep]::FromTables([KernelRun]::Catalog,$table);if($groups){$list=[HexagonPackets]::Group([KernelRun]::Catalog,$list,[HexagonPacketOptions]::Create(4,$groups,$true))}
        [HexagonLayout]$layout=[HexagonLayout]::Create([KernelRun]::Catalog,$list);[byte[]]$image=[byte[]]::new($layout.Size);[HexagonEncoder]::Encode([KernelRun]::Encoding,$list,$layout,0L,[Collections.Generic.Dictionary[string,long]]::new(),$image,0);return $image
    }
    hidden static [void] Put([byte[]]$image,[int]$at,[long]$value,[int]$bytes){for([int]$i=0;$i -lt $bytes;$i++){$image[$at+$i]=[byte](($value -shr (8*$i)) -band 255)}}
    hidden static [void] Word([StepList]$s,[Collections.Generic.Dictionary[int,long]]$words,[long]$word){$words[$s.Steps.Count]=$word;$s.I('imm',0,0,0)}
    hidden static [void] Count([StepList]$s,[Collections.Generic.Dictionary[int,long]]$words,[int]$where){[long[]]$counters=[long[]]@(0x6A14C000L,0x6A15C000L,0x6A16C000L);for([int]$n=0;$n -lt 3;$n++){[KernelRun]::Word($s,$words,$counters[$n]);$s.Store('store',0,16,$where+4*$n)}}
    # $of[n] is which data r{n} points into, $by[n] bytes into it; with $of[n] = -1 r{n} is $by[n]
    static [KernelRun] Go([string]$qemu,[string]$file,[byte[]]$code,[byte[][]]$data_,[int[]]$of,[long[]]$by){
        [long]$codeAt=0x100000;[long]$dataAt=0x1000000;[long[]]$place=[long[]]::new($data_.Length);[long]$end=$dataAt+128;for([int]$i=0;$i -lt $data_.Length;$i++){$place[$i]=$end;$end+=($data_[$i].Length+127) -band -128}
        [StepList]$s=[StepList]::new('start');[Collections.Generic.Dictionary[int,long]]$words=[Collections.Generic.Dictionary[int,long]]::new();$s.Imm(29,$end+65536);$s.Imm(16,$dataAt)
        for([int]$n=0;$n -lt $of.Length;$n++){[long]$value=$by[$n];if($of[$n] -ge 0){$value+=$place[$of[$n]]};$s.Imm((18+$n),$value)};[KernelRun]::Count($s,$words,0);for([int]$n=0;$n -lt $of.Length;$n++){$s.I('addi',$n,(18+$n),0)}
        $s.Imm(14,$codeAt+4096);$s.Steps.Add(@{Op='callr';s=14});[KernelRun]::Count($s,$words,12);$s.Imm(6,64);$s.Imm(0,1);$s.Imm(1,$dataAt);$s.Imm(2,$end-$dataAt);[KernelRun]::Word($s,$words,0x5400C004L);$s.Imm(6,94);$s.Imm(0,0);[KernelRun]::Word($s,$words,0x5400C004L)
        for([int]$i=0;$i -lt $s.Steps.Count;$i++){[hashtable]$one=$s.Steps.get_Item($i);if([string]$one['Op'] -ceq 'imm'){$one.Remove('s')}}
        [byte[]]$start=[KernelRun]::Code($s.Steps.ToArray(),0);foreach($at in $words.Keys){[KernelRun]::Put($start,4*$at,$words[$at],4)}
        # two parts to load, at multiples of 64 KB in the file, QEMU's page for this processor
        [int]$codeBytes=4096+$code.Length;[int]$dataFile=(65536+$codeBytes+65535) -band -65536;[int]$size=[int]($end-$dataAt);[byte[]]$image=[byte[]]::new($dataFile+$size)
        [int[]]$head=[int[]]@(0x7F,0x45,0x4C,0x46,1,1,1);for([int]$i=0;$i -lt 7;$i++){$image[$i]=[byte]$head[$i]};[int[]]$small=[int[]]@(16,2,18,164,40,52,42,32,44,2);for([int]$i=0;$i -lt 10;$i+=2){[KernelRun]::Put($image,$small[$i],$small[$i+1],2)}
        [long[]]$wide=[long[]]@(20,1,24,$codeAt,28,52,36,0x73);for([int]$i=0;$i -lt 8;$i+=2){[KernelRun]::Put($image,[int]$wide[$i],$wide[$i+1],4)}
        [long[]]$parts=[long[]]@(1,65536,$codeAt,$codeAt,$codeBytes,$codeBytes,5,65536,1,$dataFile,$dataAt,$dataAt,$size,($size+131072),6,65536);for([int]$i=0;$i -lt 16;$i++){[KernelRun]::Put($image,52+4*$i,$parts[$i],4)}
        $start.CopyTo($image,65536);$code.CopyTo($image,65536+4096);for([int]$i=0;$i -lt $data_.Length;$i++){$data_[$i].CopyTo($image,[int]($dataFile+$place[$i]-$dataAt))}
        [IO.File]::WriteAllBytes($file,$image);[IO.File]::SetUnixFileMode($file,[IO.UnixFileMode]448)
        [Diagnostics.ProcessStartInfo]$info=[Diagnostics.ProcessStartInfo]::new($qemu);$info.ArgumentList.Add('-cpu');$info.ArgumentList.Add('v73');$info.ArgumentList.Add($file);$info.RedirectStandardOutput=$true;[Diagnostics.Process]$process=[Diagnostics.Process]::Start($info)
        [IO.MemoryStream]$said=[IO.MemoryStream]::new();$process.StandardOutput.BaseStream.CopyTo($said);$process.WaitForExit();[IO.File]::Delete($file);if($process.ExitCode){throw "The program ended with $($process.ExitCode)."};[byte[]]$all=$said.ToArray();if($all.Length -ne $size){throw 'The program did not write all of its data.'}
        [KernelRun]$made=[KernelRun]::new();$made.Data=[byte[][]]::new($data_.Length);for([int]$i=0;$i -lt $data_.Length;$i++){[byte[]]$back=[byte[]]::new($data_[$i].Length);[Buffer]::BlockCopy($all,[int]($place[$i]-$dataAt),$back,0,$back.Length);$made.Data[$i]=$back}
        $made.Packets=[BitConverter]::ToInt32($all,12)-[BitConverter]::ToInt32($all,0)-7;$made.Instructions=[BitConverter]::ToInt32($all,16)-[BitConverter]::ToInt32($all,4)-7;return $made
    }
    # Steps that stand in packets one behind the other: in a packet all read before any writes, so here a step that writes what another still reads comes after it. FloatStand can then put its calls in.
    static [hashtable[]] Apart([hashtable[]]$steps){
        [Collections.Generic.List[hashtable]]$made=[Collections.Generic.List[hashtable]]::new();[int]$i=0
        while($i -lt $steps.Length){
            [Collections.Generic.List[hashtable]]$packet=[Collections.Generic.List[hashtable]]::new();while($steps[$i].ContainsKey('Pack')){$packet.Add($steps[$i]);$i++};$packet.Add($steps[$i]);$i++
            while($packet.Count){
                [int]$first=-1;for([int]$a=0;$a -lt $packet.Count -and $first -lt 0;$a++){[bool]$free=$true;for([int]$b=0;$b -lt $packet.Count;$b++){if($a -ne $b -and ([KernelRun]::Writes($packet.get_Item($a)) -band [KernelRun]::Reads($packet.get_Item($b))) -ne 0L){$free=$false}};if($free){$first=$a}}
                if($first -lt 0){throw 'Two steps of a packet exchange their registers.'};[hashtable]$one=$packet.get_Item($first).Clone();$one.Remove('Pack');$made.Add($one);$packet.RemoveAt($first)
            }
        }
        return $made.ToArray()
    }
    # registers as bits: 0 to 31 vectors, 32 to 63 scalars. Only the steps that ThroughKernels::Tile has in packets
    hidden static [long] Bit([int]$r,[bool]$vector){if($vector){return 1L -shl $r};return 1L -shl (32+$r)}
    hidden static [bool] Wide([string]$op){return $op.StartsWith('vlut16') -or $op -ceq 'vmpy-hf-qf32' -or $op -ceq 'vmpy-ww-h-h'}
    hidden static [long] Writes([hashtable]$s){[string]$op=[string]$s['Op'];if(!$s.ContainsKey('d')){return 0L};[long]$made=[KernelRun]::Bit([int]$s['d'],$op.StartsWith('v'));if([KernelRun]::Wide($op)){$made=$made -bor [KernelRun]::Bit([int]$s['d']+1,$true)};return $made}
    hidden static [long] Reads([hashtable]$s){
        [string]$op=[string]$s['Op'];[bool]$vector=$op.StartsWith('v');[bool]$memory=$op -ceq 'vload' -or $op -ceq 'vstore';[long]$made=0L
        if($s.ContainsKey('s')){$made=$made -bor [KernelRun]::Bit([int]$s['s'],($vector -and !$memory))};if($s.ContainsKey('t')){$made=$made -bor [KernelRun]::Bit([int]$s['t'],$vector)};if($s.ContainsKey('v')){$made=$made -bor [KernelRun]::Bit([int]$s['v'],$true)}
        if($op -ceq 'vconv-qf32-hf'){$made=$made -bor [KernelRun]::Bit([int]$s['s']+1,$true)};if($op -ceq 'vlut16-or'){$made=$made -bor [KernelRun]::Writes($s)};return $made
    }
}
class ThroughTrial {
    [Random] $Dice; [int] $Rows; [int[]] $Sums; [int[]] $C; [int[]] $Z; [float[]] $Worth; [double[]] $Reads; [double[]] $Factors; [double[]] $Gains; [string] $Qemu; [string] $File; [Collections.Generic.List[string]] $Said; [int] $Bad; [float] $One=6e-8
    ThroughTrial([string]$qemu_,[string]$file_){$this.Qemu=$qemu_;$this.File=$file_;$this.Said=[Collections.Generic.List[string]]::new()}
    hidden [double] Normal(){return [Math]::Sqrt(-2.0*[Math]::Log(1.0-$this.Dice.NextDouble()))*[Math]::Cos(2.0*[Math]::PI*$this.Dice.NextDouble())}
    hidden static [byte[]] Ints([int[]]$x){[byte[]]$b=[byte[]]::new(4*$x.Length);[Buffer]::BlockCopy($x,0,$b,0,$b.Length);return $b}
    hidden static [byte[]] Floats([float[]]$x){[byte[]]$b=[byte[]]::new(4*$x.Length);[Buffer]::BlockCopy($x,0,$b,0,$b.Length);return $b}
    hidden static [int] Bits([double]$x){return [int][BitConverter]::HalfToInt16Bits([Half]::op_Explicit($x)) -band 65535}
    hidden static [void] Half([byte[]]$to,[int]$at,[double]$x){[int]$b=[ThroughTrial]::Bits($x);$to[$at]=[byte]($b -band 255);$to[$at+1]=[byte]($b -shr 8)}
    # a number as a half has it
    hidden static [double] Near([double]$x){[int]$b=[ThroughTrial]::Bits($x);[double]$y=[Math]::ScaleB(1024.0+($b -band 1023),(($b -shr 10) -band 31)-25);if(($b -band 32767) -lt 1024){$y=[Math]::ScaleB([double]($b -band 1023),-24)};if($b -band 32768){return -$y};return $y}
    # four tiles of 32 gates, $rows_ rows; reads like a recurrence's: rows of very different size, a few numbers far out
    [void] Make([int]$rows_,[int]$seed,[double]$size){
        $this.Dice=[Random]::new($seed);$this.Rows=$rows_;$this.Sums=[int[]]::new(128*$rows_);for([int]$i=0;$i -lt $this.Sums.Length;$i++){$this.Sums[$i]=[int](140000*$this.Normal())}
        $this.C=[int[]]::new(128);$this.Z=[int[]]::new(128);$this.Gains=[double[]]::new(128);for([int]$o=0;$o -lt 128;$o++){$this.C[$o]=$this.Dice.Next(9000,65536);$this.Z[$o]=256*$this.Dice.Next(-90000,90001);$this.Gains[$o]=0.4+0.6*$this.Dice.NextDouble();if($this.Dice.Next(2)){$this.Gains[$o]=-$this.Gains[$o]}}
        $this.Worth=[float[]]::new($rows_);$this.Factors=[double[]]::new($rows_);$this.Reads=[double[]]::new(128*$rows_)
        for([int]$r=0;$r -lt $rows_;$r++){
            $this.Worth[$r]=[float]($size*(0.2+0.8*$this.Dice.NextDouble()));[double]$big=[Math]::Pow(2.0,6.0*$this.Dice.NextDouble()-3.0);[double]$sum=0
            for([int]$o=0;$o -lt 128;$o++){[double]$x=$big*$this.Normal();if($this.Dice.Next(100) -eq 0){$x*=6};$x=[ThroughTrial]::Near(256*$x);$this.Reads[128*$r+$o]=$x;$sum+=$x*$x};$this.Factors[$r]=[ThroughTrial]::Near(4096/[Math]::Sqrt($sum/128+65536*1.28e-4))
        }
    }
    hidden [byte[]] Planes([int]$tile){[int]$n=$this.Rows;[byte[]]$made=[byte[]]::new(96*$n);for([int]$r=0;$r -lt $n;$r++){for([int]$o=0;$o -lt 32;$o++){[int]$at=128*($r -shr 2)+4*$o+($r -band 3);[int]$v=$this.Sums[128*$r+32*$tile+$o];for([int]$b=0;$b -lt 3;$b++){$made[$at+32*$n*$b]=[byte](($v -shr (8*$b)) -band 255)}}};return $made}
    # reads of 64 rows from $from on: four tiles of 32 columns, 4,096 bytes each, rows 32 to 63 behind rows 0 to 31; $down and $across as the other kernels want them
    hidden [byte[]] Halves([int]$from,[int]$across,[int]$down){[byte[]]$made=[byte[]]::new(16384);for([int]$r=0;$r -lt 64;$r++){for([int]$o=0;$o -lt 128;$o++){[ThroughTrial]::Half($made,$down*($r -shr 5)+$across*($o -shr 5)+2*(64*(($r -band 31) -shr 1)+2*($o -band 31)+($r -band 1)),$this.Reads[128*($from+$r)+$o])}};return $made}
    hidden [KernelRun] Kernel([hashtable[]]$steps,[int]$groups,[byte[][]]$data_,[int[]]$of,[long[]]$by){return [KernelRun]::Go($this.Qemu,$this.File,[KernelRun]::Code($steps,$groups),$data_,$of,$by)}
    hidden [byte[]] Record([int]$unit){return $this.Kernel([TapKernels]::Scales('k'),63,[byte[][]]@([ThroughTrial]::Floats($this.Worth),[byte[]]::new(768+128*$this.Rows)),[int[]]@(0,-1,1,-1,-1,-1,-1),[long[]]@(0,[BitConverter]::SingleToInt32Bits($this.One),0,0,$unit,$this.Rows,-22)).Data[1]}
    hidden [void] Say([string]$name,[bool]$good,[string]$what){if(!$good){$this.Bad++};[string]$sign='PASS';if(!$good){$sign='FAIL'};$this.Said.Add($sign+' '+$name.PadRight(52)+' '+$what)}
    hidden static [string] Db([double]$signal,[double]$noise){return (10*[Math]::Log10($signal/$noise)).ToString('0.0',[Globalization.CultureInfo]::InvariantCulture)+' dB'}
    # the answer in double precision from the sums on, in 2^-23
    hidden [double] Exact([int]$r,[int]$o){[double]$g=(256.0*$this.Sums[128*$r+$o]+$this.Z[$o])*$this.C[$o]/65536*$this.Worth[$r]*$this.One;return $this.Reads[128*$r+$o]*$this.Factors[$r]*2048*$this.Gains[$o]*$g/(1+[Math]::Exp(-$g))}
    hidden [byte[]] Given([int]$tile){[byte[]]$made=[byte[]]::new(768);for([int]$o=0;$o -lt 32;$o++){[KernelRun]::Put($made,4*$o,$this.C[32*$tile+$o],4);[KernelRun]::Put($made,128+4*$o,$this.Z[32*$tile+$o],4);for([int]$n=0;$n -lt 2;$n++){[ThroughTrial]::Half($made,256+4*$o+2*$n,2*$this.Gains[32*$tile+$o])}};[HalfKernels]::SiluTable().CopyTo($made,384);return $made}
    # the limit, set before the first run: $least dB against the exact numbers
    [void] Check([int]$rows_,[int]$seed,[double]$size,[double]$least){
        $this.Make($rows_,$seed,$size);[int]$n=$rows_;[string]$name="$n rows, gates of size $size";[byte[]]$silu=[GateKernels]::SiluTable();[byte[]]$old=$this.Record(-24);$silu.CopyTo($old,0);[byte[]]$new=$this.Record(-26);[int]$unit=[BitConverter]::ToInt32($new,400)-25;[int]$shift=-10-$unit
        [double]$signal=0;[double]$noise=0;[double]$before=0;[int]$packets=0;[int]$was=0;[int]$stray=0;[int]$apart=0;[int]$spread=0
        for([int]$from=0;$from -lt $n;$from+=64){
            [byte[]]$halves=[byte[]]::new(128);for([int]$r=0;$r -lt 64;$r++){[ThroughTrial]::Half($halves,2*$r,$this.Factors[$from+$r])};[KernelRun]$fan=$this.Kernel([ThroughKernels]::Spread('k'),63,[byte[][]]@($halves,[byte[]]::new(4096)),[int[]]@(0,1),[long[]]@(0,0));$spread=$fan.Packets
            for([int]$r=0;$r -lt 32;$r++){for([int]$i=0;$i -lt 32;$i++){if([BitConverter]::ToInt32($fan.Data[1],128*$r+4*$i) -ne [BitConverter]::ToInt32($halves,4*$r)){$stray++}}}
            [byte[]]$reads_=$this.Halves($from,4096,2048);[byte[]]$sides=[byte[]]::new(32768);[float[]]$worths=[float[]]::new(128);for([int]$o=0;$o -lt 128;$o++){$worths[$o]=[float][Math]::ScaleB($this.Gains[$o],-13)}
            for([int]$t=0;$t -lt 4;$t++){
                [byte[]]$planes_=$this.Planes($t);[hashtable[]]$steps=[ThroughKernels]::Tile('k',4096);[int[]]$of=[int[]]@(0,1,2,3,4,-1,-1,5);[long[]]$by=[long[]]@((32*$from),0,(768+128*$from),(128+128*$t),(4096*$t),$shift,(32*$n),0);[byte[]]$room=[byte[]]::new(262144+256);for([int]$i=0;$i -lt $room.Length;$i++){$room[$i]=0xA5}
                [byte[][]]$all=[byte[][]]@($planes_,$this.Given($t),$new,$room,$reads_,$fan.Data[1]);[KernelRun]$run=$this.Kernel([FloatStand]::Lower([KernelRun]::Apart($steps)),0,$all,$of,$by);[byte[]]$out=$run.Data[3]
                for([int]$i=0;$i -lt $room.Length;$i++){[int]$at=$i-128-128*$t;[bool]$mine=$at -ge 0 -and $at -lt 262144 -and ($at -band 4095) -lt 128;if(!$mine -and $out[$i] -ne 0xA5){$stray++}}
                for([int]$r=0;$r -lt 64;$r++){for([int]$o=0;$o -lt 32;$o++){[double]$x=$this.Exact($from+$r,32*$t+$o);[double]$d=$x-[BitConverter]::ToInt32($out,128+128*$t+4096*$r+4*$o);$signal+=$x*$x;$noise+=$d*$d}}
                # the same steps in their packets, whole numbers in the floats' places: for the count, and against the same steps one behind the other
                [KernelRun]$like=$this.Kernel([FloatStand]::Like($steps),0,$all,$of,$by);$packets+=$like.Packets;[KernelRun]$loose=$this.Kernel([KernelRun]::Apart([FloatStand]::Like($steps)),0,$all,$of,$by);if([Convert]::ToHexString($like.Data[3]) -cne [Convert]::ToHexString($loose.Data[3])){$apart++}
                # today's way: the tile's rows to memory
                [KernelRun]$tile=$this.Kernel([TapKernels]::Tile('k',$false,$true,512),0,[byte[][]]@($planes_,$this.Given($t),$old,[byte[]]::new(512*$n),[byte[]]::new(384)),[int[]]@(0,1,2,3,4,-1,-1),[long[]]@(0,0,0,0,0,($n -shr 6),(32*$n)))
                if($from -eq 0){$was+=$tile.Packets};for([int]$r=0;$r -lt 64;$r++){[Buffer]::BlockCopy($tile.Data[3],512*($from+$r),$sides,512*$r+128*$t,128)}
            }
            [hashtable[]]$finish=[RecurrenceKernels]::Finish('k');[byte[][]]$given_=[byte[][]]@($this.Halves($from,2048,8192),$sides,[byte[]]::new(262144),$halves,[ThroughTrial]::Floats($worths));[int[]]$where=[int[]]@(0,1,2,-1,-1,-1,3,4);[long[]]$offsets=[long[]]@(0,0,0,4096,2048,8192,0,0)
            [KernelRun]$then=$this.Kernel([FloatStand]::Lower($finish),0,$given_,$where,$offsets);$was+=$this.Kernel([FloatStand]::Like($finish),63,$given_,$where,$offsets).Packets
            for([int]$r=0;$r -lt 64;$r++){for([int]$o=0;$o -lt 128;$o++){[double]$d=$this.Exact($from+$r,$o)-[BitConverter]::ToInt32($then.Data[2],4096*$r+4*$o);$before+=$d*$d}}
        }
        $packets+=$spread*($n -shr 6);$this.Say($name,(10*[Math]::Log10($signal/$noise) -ge $least),[ThroughTrial]::Db($signal,$noise)+" (at least $least); stored and read again: "+[ThroughTrial]::Db($signal,$before));$this.Say('  nothing else written, factors spread',($stray -eq 0),"$stray bytes");$this.Say('  packets do what their steps do one by one',($apart -eq 0),"$apart tiles differ")
        $this.Said.Add("     packets for 128 outputs: $packets, of them $($spread*($n -shr 6)) for the factors; stored and read again: $was")
    }
}
