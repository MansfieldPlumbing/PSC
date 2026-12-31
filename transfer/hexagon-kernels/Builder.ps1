#requires -Version 7.4
# Writes a network down as calls of the kernels here, with all that they touch in the chip's fast memory, for PSC's ProgramPlan.
#
# A script goes through the network's layers and says what each one does to which tensor. The builder finds room in fast memory, copies weights in when they are not there,
# cuts work into parts for the vector threads, and notes the bytes that each call reads and writes. Nothing runs here.
#
# Load PSC's HexagonExecution faculty, then Kernels.ps1, Layouts.ps1 and Matrix.ps1 first.
#
# Addresses are numbers: the memory times 2^40, and the offset in it. Memories, as the calls name them:
#   1 given     weights, their tables, inputs. Only ever copied from
#   2 room      tensors that don't stay in fast memory. Only ever copied to and from
#   3 fast      the chip's fast memory (VTCM)
#   4 records   the kernels' small tables, read through the cache
# So the chip's DMA, which goes round the cache, never meets a kernel in the same memory.
#
# The matrix unit names two tiles for every read, and both must lie in one page of fast memory. A phone gave 1 MB pages when no page size was asked for, and a program whose
# reads crossed them crashed there. So ask the phone for pages of Page bytes, 4 MB, and let the memory start on one: the builder keeps each tensor inside a page, and throws
# if a matrix step would read across.
#
# Tensors are tiles of 32 rows, each made of blocks of 32 channels, as in Kernels.ps1. Each channel may have a step of its own: a value is the number in the tile times the step.

class ProgramBuilder {
    [Collections.Generic.List[ProgramCall]]$Calls=[Collections.Generic.List[ProgramCall]]::new()     # Routine is a place in Names
    [Collections.Generic.List[string]]$Names=[Collections.Generic.List[string]]::new()
    [Collections.Generic.List[object]]$Routines=[Collections.Generic.List[object]]::new()            # step tables of a vector kernel, or a HexagonMatrixKernel for [HexagonMatrixBuilder]::Build; nothing for a copy
    [IO.MemoryStream]$Given=[IO.MemoryStream]::new(); [IO.MemoryStream]$Records=[IO.MemoryStream]::new()
    [long]$Room; [long]$Fast; [long]$FastUsed                                                        # bytes of memory 2 and of memory 3, and the most that tensors took of it
    [long]$Page=4194304                                                                              # bytes of a page of fast memory
    [long]$Copied; [long]$Products; [double]$Packets                                                 # in all: bytes, matrix products of 32 by 32 by 64, and an estimate of packets
    [int]$Parts=4; [int]$Least=2000                                                                  # into how many parts a vector step is cut at most, and the packets that a part is worth

    hidden [Reflection.Assembly]$library; hidden [Collections.Generic.Dictionary[string,int]]$numbers=[Collections.Generic.Dictionary[string,int]]::new()
    hidden [Collections.Generic.Dictionary[string,long]]$known=[Collections.Generic.Dictionary[string,long]]::new(); hidden [Collections.Generic.Dictionary[long,int]]$sizes=[Collections.Generic.Dictionary[long,int]]::new()
    hidden [Collections.Generic.Dictionary[string,long[]]]$weights=[Collections.Generic.Dictionary[string,long[]]]::new()
    hidden [Collections.Generic.List[long[]]]$free=[Collections.Generic.List[long[]]]::new(); hidden [Collections.Generic.Dictionary[long,long]]$taken=[Collections.Generic.Dictionary[long,long]]::new()
    hidden [long]$at; hidden [long]$limit; hidden [long]$ring; hidden [long]$ringBytes; hidden [long]$ringAt; hidden [Collections.Generic.Dictionary[long,long]]$held=[Collections.Generic.Dictionary[long,long]]::new()
    hidden [long]$planeBytes; hidden [long[]]$planes; hidden [int]$turn

    static [long]$Memory=1099511627776L

    # library: the assembly of PSC's Hexagon faculty. fast: bytes of fast memory. ring: how many of them hold weights. planes: tile blocks in a byte plane of a matrix step's
    # result. sets: how many results can wait to be joined, so that the matrix unit need not wait for the vector threads.
    ProgramBuilder([Reflection.Assembly]$library,[long]$fast,[long]$ring,[int]$planes,[int]$sets){
        $this.library=$library; $this.Fast=$fast; $this.ringBytes=$ring -band -2048L; $this.planeBytes=2048L*$planes; $this.at=3*[ProgramBuilder]::Memory
        # Weights and planes at the far end. They may lie across pages: the unit reads weights and writes results a tile at a time.
        [long]$end=($fast -band -2048L)-$this.ringBytes-6*$sets*$this.planeBytes; if($end -lt 2048){ throw 'Weights and planes leave no fast memory for tensors.' }; $this.limit=$end; $this.FastUsed=0
        $this.ring=$this.at+$end; $this.planes=[long[]]@(for([int]$n=0;$n -lt $sets;$n++){ $this.ring+$this.ringBytes+6*$n*$this.planeBytes })
    }

    # ---- Memory ----
    hidden static [long] Put([IO.MemoryStream]$to,[byte[]]$bytes,[int]$align){ while($to.Length%$align){ $to.WriteByte(0) }; [long]$place=$to.Length; $to.Write($bytes,0,$bytes.Length); return $place }
    [long] Give([byte[]]$bytes){ [long]$place=[ProgramBuilder]::Memory+[ProgramBuilder]::Put($this.Given,$bytes,2048); $this.sizes[$place]=$bytes.Length; return $place }
    # A kernel's record or table. The same bytes are kept once.
    [long] Record([byte[]]$bytes){
        [string]$key=[Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($bytes)); [long]$place=0; if($this.known.TryGetValue($key,[ref]$place)){ return $place }
        $place=4*[ProgramBuilder]::Memory+[ProgramBuilder]::Put($this.Records,$bytes,128); $this.known[$key]=$place; return $place
    }
    [long] Record([int[]]$words){ $b=[byte[]]::new(128); [Buffer]::BlockCopy($words,0,$b,0,4*$words.Length); return $this.Record($b) }
    # Room outside fast memory, whole tiles, and giving it back. Later calls may get the same place: ProgramPlan keeps their order.
    [long] Keep([long]$bytes){
        $bytes=($bytes+2047) -band -2048L; [int]$best=-1; for([int]$n=0;$n -lt $this.free.Count;$n++){ if($this.free[$n][1] -ge $bytes -and ($best -lt 0 -or $this.free[$n][1] -lt $this.free[$best][1])){ $best=$n } }
        if($best -ge 0){ $f=$this.free[$best]; [long]$place=$f[0]; if($f[1] -eq $bytes){ $this.free.RemoveAt($best) }else{ $this.free[$best]=[long[]]@(($f[0]+$bytes),($f[1]-$bytes)) } }else{ [long]$place=$this.Room; $this.Room+=$bytes }
        $this.taken[$place]=$bytes; return 2*[ProgramBuilder]::Memory+$place
    }
    # A tensor there, with a blank tile before it and after it. The blanks are made in fast memory and copied out.
    [long] KeepTensor([int]$tiles,[int]$blocks){ [long]$line=2048L*$blocks; [long]$place=$this.Keep(($tiles+2)*$line)+$line; [long]$mark=$this.at; [long]$blank=$this.Take($line); $this.Fill($blank,$blocks); $this.Copy($blank,$place-$line,$line); $this.Copy($blank,$place+$tiles*$line,$line); $this.Back($mark); return $place }
    [void] ReleaseTensor([long]$place,[int]$blocks){ $this.Release($place-2048L*$blocks) }
    [void] Release([long]$place){ $place-=2*[ProgramBuilder]::Memory; $this.free.Add([long[]]@($place,$this.taken[$place])); $null=$this.taken.Remove($place) }
    # Fast memory is a stack: Mark says where it stands, Back gives back all that was taken since. What fits in a page is kept inside one.
    [long] Take([long]$bytes){
        [long]$start=3*[ProgramBuilder]::Memory; [long]$place=(($this.at+2047) -band -2048L)-$start; if($bytes -le $this.Page -and [Math]::Floor($place/$this.Page) -ne [Math]::Floor(($place+$bytes-1)/$this.Page)){ $place=($place+$this.Page-1) -band -$this.Page }
        if($place+$bytes -gt $this.limit){ throw "This needs $($place+$bytes) bytes of fast memory for tensors, and there are $($this.limit)." }; $this.at=$start+$place+$bytes; $this.FastUsed=[Math]::Max($this.FastUsed,$place+$bytes); return $start+$place
    }
    [long] Mark(){ return $this.at }
    [void] Back([long]$mark){ $this.at=$mark }
    # A tensor in fast memory. With Edges a blank tile stands before it and after it, for convolutions that read past its ends.
    [long] Tensor([int]$tiles,[int]$blocks,[bool]$edges){ [int]$line=2048*$blocks; if(!$edges){ return $this.Take([long]$tiles*$line) }; [long]$place=$this.Take(([long]$tiles+2)*$line)+$line; $this.Edges($place,$tiles,$blocks); return $place }
    [void] Edges([long]$place,[int]$tiles,[int]$blocks){ [int]$line=2048*$blocks; $this.Fill($place-$line,$blocks); $this.Fill($place+[long]$tiles*$line,$blocks) }

    # ---- Calls ----
    hidden [ProgramSpan] Span([long]$place,[long]$bytes){ return [ProgramSpan]::new([int]($place -shr 40),($place -band 0xFFFFFFFFFFL),$bytes) }
    hidden [ProgramSpan[]] Strided([long]$place,[int]$count,[long]$step,[long]$bytes){ if($step -eq $bytes){ return [ProgramSpan[]]@($this.Span($place,$count*$bytes)) }; return [ProgramSpan[]]@(for([int]$n=0;$n -lt $count;$n++){ $this.Span($place+$n*$step,$bytes) }) }
    hidden [int] Routine([string]$name){ [int]$n=0; if(!$this.numbers.TryGetValue($name,[ref]$n)){ $n=$this.Names.Count; $this.numbers[$name]=$n; $this.Names.Add($name); $this.Routines.Add($this.Make($name)) }; return $n }
    hidden [object] Make([string]$name){
        switch -Regex -CaseSensitive ($name){
            '^copy$'{ return $null }
            '^(Fill|BlankLines|BlankOdd|CopyRow)$'{ return [LayoutKernels]::$name($name) }
            '^JoinRows(\d)$'{ return [LayoutKernels]::JoinRows($name,[int]$Matches[1]) }
            '^(Snake|LeakyRelu)$'{ return [VectorKernels]::$name($name) }
            '^ScaleAdd$'{ return [VectorKernels]::ScaleAdd($name,$true) }
            '^JoinPlanes( Fourth)?$'{ return [MatrixKernels]::JoinPlanes($name.Replace(' ',''),$false,[bool]$Matches[1]) }
            '^Matrix ' { [int[]]$n=$name.Split(' ')[1..6]; $type=$this.library.GetType('HexagonTap',$true); $line=[Array]::CreateInstance($type,$n[3]); for([int]$k=0;$k -lt $n[3];$k++){ $line[$k]=$type::At(0,$n[4]+$k*$n[5]) }
                return [MatrixNumbers]::Kernel($this.library,$n[0],$n[1],$line,$this.planeBytes,$n[2]) }
        }
        throw "No kernel is called $name."
    }
    # values: addresses and plain numbers; which: for each, whether it is an address
    hidden [void] Call([ProgramUnit]$unit,[int]$routine,[long[]]$values,[bool[]]$which,[ProgramSpan[]]$reads,[ProgramSpan[]]$writes,[double]$cost){
        $m=[int[]]::new($values.Length); $v=[long[]]::new($values.Length); for([int]$n=0;$n -lt $v.Length;$n++){ if($which[$n]){ $m[$n]=[int]($values[$n] -shr 40); $v[$n]=$values[$n] -band 0xFFFFFFFFFFL }else{ $v[$n]=$values[$n] } }
        $this.Calls.Add([ProgramCall]::new($unit,$routine,$m,$v,$reads,$writes,$cost))
    }
    # Costs are clocks of the vector unit's kind: a thread gets 0.41 packets a clock when four share the chip, a matrix product takes 9.4 clocks, a copy 0.074 a byte. From other
    # programs' runs on one V73 phone; they only choose the order of work.
    hidden [void] Vector([string]$name,[long[]]$values,[bool[]]$which,[ProgramSpan[]]$reads,[ProgramSpan[]]$writes,[double]$packets){ $this.Packets+=$packets; $this.Call('Vector',$this.Routine($name),$values,$which,$reads,$writes,$packets/0.41+40) }
    # n pieces of work of so many packets each, for the threads: first and count of each part
    hidden [int[][]] Cut([int]$n,[double]$packets){ [int]$k=[Math]::Max(1,[Math]::Min([Math]::Min($this.Parts,$n),[Math]::Round($n*$packets/$this.Least))); return [int[][]]@(for([int]$p=0;$p -lt $k;$p++){ [int]$a=[Math]::Floor($n*$p/$k); ,[int[]]@($a,([int][Math]::Floor($n*($p+1)/$k)-$a)) }) }
    [void] Copy([long]$from,[long]$to,[long]$bytes){
        if(($from -bor $to -bor $bytes) -band 127){ throw [ArgumentException]::new('Copies are whole vectors.') }; $this.Copied+=$bytes
        $this.Call('Copy',$this.Routine('copy'),[long[]]@($to,$from,$bytes),[bool[]]@($true,$true,$false),[ProgramSpan[]]@($this.Span($from,$bytes)),[ProgramSpan[]]@($this.Span($to,$bytes)),$bytes*0.074+150)
    }
    [void] Fill([long]$place,[int]$blocks){
        $zero=[uint16[]]::new(64); [Array]::Fill($zero,[uint16]32768); $b=[byte[]]::new(128); [Buffer]::BlockCopy($zero,0,$b,0,128); [long]$value=$this.Record($b); [long]$size=$this.Record([int[]]@($blocks,2048))
        $this.Vector('Fill',[long[]]@($place,$value,$size),[bool[]]@($true,$true,$true),[ProgramSpan[]]@($this.Span($value,128),$this.Span($size,128)),[ProgramSpan[]]@($this.Span($place,2048L*$blocks)),20+40*$blocks)
    }
    # Blank rows from row on, where a tensor of so many tiles holds fewer rows than it has room for
    [void] Blank([long]$place,[int]$row,[int]$tiles,[int]$blocks){
        [int]$even=($row+1) -band -2; [int]$tile=$even -shr 5; [int]$line=2048*$blocks; if($row -ge 32*$tiles){ return }
        if($even -band 31){ [long]$x=$place+[long]$tile*$line; [long]$r=$this.Record([int[]]@(1,($tiles*$line),$blocks,($even -band 31))); $s=[ProgramSpan[]]@($this.Span($x,$line))
            $this.Vector('BlankLines',[long[]]@($x,0,$r),[bool[]]@($true,$false,$true),($s+$this.Span($r,128)),$s,20+16*$blocks); $tile++ }
        if($tile -lt $tiles){ $this.Fill($place+[long]$tile*$line,($tiles-$tile)*$blocks) }
        if($row -band 1){ [long]$x=$place+[long]($row -shr 5)*$line+128*(($row -band 31) -shr 1); $s=$this.Strided($x,$blocks,2048,128); $this.Vector('BlankOdd',[long[]]@($x,$blocks),[bool[]]@($true,$false),$s,$s,20+4*$blocks) }
    }

    # ---- Layers ----
    # A convolution: y = sum over taps of w x + b, a row for each row. x and y stand in fast memory, x with tiles around it where taps reach past its ends.
    #   weights[tap, input, output] and bias in values; the taps are Shift rows apart from each other and First is where the first one stands: rows First, First + Shift, ...
    #   steps: of x and of y for each channel. outputs: for each 32 channels of y the first tile and the bytes from one tile to the next
    [void] Convolution([string]$name,[long]$x,[int]$tiles,[double[,,]]$w,[double[]]$bias,[int]$first,[int]$shift,[double[]]$stepX,[double[]]$stepY,[long[]]$outputs,[long]$stride){
        [int]$taps=$w.GetLength(0); [int]$in=$w.GetLength(1); [int]$out=$w.GetLength(2); [int]$ib=($in+31) -shr 5; [int]$ob=($out+31) -shr 5; [int]$groups=($ob+1) -shr 1
        [int]$each=2*$taps*$ib*$groups*2048 -gt $this.ringBytes/2 ? 1 : $groups                                        # too many weights to hold: 64 outputs at a time
        for([int]$g=0;$g -lt $groups;$g+=$each){
            [int]$from=64*$g; [int]$to=[Math]::Min($out,64*($g+$each)); [long[]]$places=$null
            if(!$this.weights.TryGetValue("$name $g",[ref]$places)){
                $m=[double[,,]]::new($taps,$in,$to-$from); $b=[double[]]::new($to-$from); for([int]$o=$from;$o -lt $to;$o++){ [double]$s=1/$stepY[$o]; $b[$o-$from]=$bias[$o]*$s; for([int]$k=0;$k -lt $taps;$k++){ for([int]$i=0;$i -lt $in;$i++){ $m[$k,$i,($o-$from)]=$w[$k,$i,$o]*$stepX[$i]*$s } } }
                $t=[MatrixNumbers]::Tables($m,$b); $places=[long[]]@($this.Give($t[0]),$this.Give($t[1]),[int][MatrixNumbers]::FourthFits($m)); $this.weights["$name $g"]=$places }
            $this.MatrixStep($x,$ib,$tiles,$places,$taps,$first,$shift,[Linq.Enumerable]::ToArray([Linq.Enumerable]::Take([Linq.Enumerable]::Skip($outputs,2*$g),[Math]::Min($ob-2*$g,2*$each))),$stride) }
    }
    [void] Convolution([string]$name,[long]$x,[int]$tiles,[double[,,]]$w,[double[]]$bias,[int]$first,[int]$shift,[double[]]$stepX,[double[]]$stepY,[long]$y){
        [int]$ob=($w.GetLength(2)+31) -shr 5; $this.Convolution($name,$x,$tiles,$w,$bias,$first,$shift,$stepX,$stepY,[long[]]@(for([int]$o=0;$o -lt $ob;$o++){ $y+2048*$o }),2048*$ob) }
    hidden [void] MatrixStep([long]$x,[int]$ib,[int]$tiles,[long[]]$places,[int]$taps,[int]$first,[int]$shift,[long[]]$outputs,[long]$stride){
        [int]$ob=$outputs.Length; [int]$groups=($ob+1) -shr 1; [int]$half=$ob -eq 1 ? 1 : 2; [int]$span=2*$groups; [int]$most=[int][Math]::Floor($this.planeBytes/2048/$span); $near=$this.Near([long[]]@($places[0],$places[1])); [string]$join=$places[2] ? 'JoinPlanes Fourth' : 'JoinPlanes'
        [int]$routine=$this.Routine("Matrix $ib $groups $half $taps $first $shift")
        [int]$above=$first -lt 0 ? -[Math]::Floor($first/32.0) : 0; [int]$below=[Math]::Max(0,[int][Math]::Ceiling(($first+($taps-1)*$shift)/32.0)); [bool]$plain=$ob -eq $span; for([int]$o=0;$o -lt $ob;$o++){ $plain=$plain -and $stride -eq 2048L*$ob -and $outputs[$o] -eq $outputs[0]+2048*$o }
        # The second tile of a read is named also where it isn't used, so the reads reach one tile past the last row's
        [long]$low=($x -band 0xFFFFFFFFFFL)-2048L*$ib*$above; [long]$high=($x -band 0xFFFFFFFFFFL)+2048L*$ib*($tiles+[Math]::Max(1,$below))-1; if([Math]::Floor($low/$this.Page) -ne [Math]::Floor($high/$this.Page)){ throw "The matrix unit would read across a page of fast memory." }
        for([int]$t=0;$t -lt $tiles;$t+=$most){
            [int]$n=[Math]::Min($most,$tiles-$t); [long]$from=$x+2048L*$ib*$t; $this.turn=($this.turn+1)%$this.planes.Length; [long]$p=$this.planes[$this.turn]; [long]$pairs=[long]$n*$ib*$groups*2*$taps; $this.Products+=$pairs
            $this.Call('Matrix',$routine,[long[]]@($from,$from,$near[0],$near[1],$n,$p),[bool[]]@($true,$true,$true,$true,$false,$true),
                [ProgramSpan[]]@($this.Span($from-2048L*$ib*$above,2048L*$ib*($n+$above+$below)),$this.Span($near[0],$this.sizes[$places[0]]),$this.Span($near[1],$this.sizes[$places[1]])),$this.Strided($p,6,$this.planeBytes,2048L*$n*$span),9.4*$pairs+100)
            if($plain){ $this.Join($join,$p,$n*$ob,2048,$outputs[0]+$t*$stride,2048) }else{ for([int]$o=0;$o -lt $ob;$o++){ $this.Join($join,$p+2048*$o,$n,2048*$span,$outputs[$o]+$t*$stride,$stride) } } }
    }
    hidden [void] Join([string]$join,[long]$p,[int]$blocks,[long]$step,[long]$y,[long]$stride){
        foreach($part in $this.Cut($blocks,130)){ [long]$from=$p+$part[0]*$step; [long]$to=$y+$part[0]*$stride; [long]$r=$this.Record([int[]]@($part[1],$this.planeBytes,$step,$stride))
            $reads=[Collections.Generic.List[ProgramSpan]]::new(); for([int]$q=0;$q -lt 6;$q++){ $reads.AddRange($this.Strided($from+$q*$this.planeBytes,$part[1],$step,2048)) }; $reads.Add($this.Span($r,128))
            $this.Vector($join,[long[]]@($from,$to,$r),[bool[]]@($true,$true,$true),$reads.ToArray(),$this.Strided($to,$part[1],$stride,2048),20+129*$part[1]) }
    }
    # Weights in fast memory: there already, or copied in over the oldest ones. Bringing in the second can push out the first.
    hidden [long[]] Near([long[]]$places){
        while($true){ $here=[long[]]@(foreach($one in $places){ $this.Near($one) }); [bool]$all=$true; foreach($one in $places){ $all=$all -and $this.held.ContainsKey($one) }; if($all){ return $here } }
        return $null
    }
    hidden [long] Near([long]$place){
        [long]$here=0; if($this.held.TryGetValue($place,[ref]$here)){ return $here }; [long]$bytes=($this.sizes[$place]+2047) -band -2048L; if($bytes -gt 0.75*$this.ringBytes){ throw "Weights of $bytes bytes don't fit in the room for them." }
        [long]$start=$this.ringAt+$bytes -gt $this.ringBytes ? 0 : $this.ringAt; $here=$this.ring+$start
        foreach($one in [long[]]@($this.held.Keys)){ [long]$a=$this.held[$one]; if($a -lt $here+$bytes -and $a+(($this.sizes[$one]+2047) -band -2048L) -gt $here){ $null=$this.held.Remove($one) } }
        $this.held[$place]=$here; $this.ringAt=$start+$bytes; $this.Copy($place,$here,($this.sizes[$place]+127) -band -128); return $here
    }
    # y = gx x + gz z for each channel, saturated. All three may be the same tensor.
    [void] Add([long]$x,[long]$z,[long]$y,[int]$tiles,[double[]]$gx,[double[]]$gz){
        [int]$n=$gx.Length; [int]$blocks=($n+31) -shr 5; [double]$top=0; foreach($g in $gx){ $top=[Math]::Max($top,[Math]::Abs($g)) }; foreach($g in $gz){ $top=[Math]::Max($top,[Math]::Abs($g)) }; [int]$shift=[Math]::Min(14-[int][Math]::Ceiling([Math]::Log2($top*1.0001)),28)
        if($shift -lt 1){ throw 'The gains of an addition are too large.' }; [double]$unit=[Math]::Pow(2,$shift); $b=[byte[]]::new(128+512*$blocks)
        for([int]$c=0;$c -lt 32*$blocks;$c++){ [int]$spot=128+512*($c -shr 5)+4*($c -band 31); if($c -lt $n){ foreach($pair in @($gx[$c],0),@($gz[$c],128)){ [BitConverter]::GetBytes([uint32](([long][Math]::Round($pair[0]*$unit) -band 65535)*65537)).CopyTo($b,$spot+$pair[1]) } }; [BitConverter]::GetBytes([int](1 -shl ($shift-1))).CopyTo($b,$spot+256) }
        foreach($pair in @($tiles,0),@($blocks,4),@($shift,8)){ [BitConverter]::GetBytes([int]$pair[0]).CopyTo($b,$pair[1]) }; [long]$r=$this.Record($b); [int]$line=2048*$blocks
        foreach($part in $this.Cut($tiles,204*$blocks)){ [long]$o=[long]$part[0]*$line; [long]$size=[long]$part[1]*$line
            $this.Vector('ScaleAdd',[long[]]@(($x+$o),($z+$o),$r,($y+$o),$part[1]),[bool[]]@($true,$true,$true,$true,$false),[ProgramSpan[]]@($this.Span($x+$o,$size),$this.Span($z+$o,$size),$this.Span($r,$b.Length)),[ProgramSpan[]]@($this.Span($y+$o,$size)),20+204*$blocks*$part[1]) }
    }
    # Snake, x + sin(a x)^2 / a, with an a for each channel. Hands back the steps of y: those asked for, or coarser ones where a is so small that they would not fit.
    [double[]] Snake([long]$x,[long]$y,[int]$tiles,[double[]]$a,[double[]]$stepX,[double[]]$stepY){
        [int]$n=$a.Length; [int]$blocks=($n+31) -shr 5; [int]$bits=28; $steps=[double[]]$stepY.Clone(); $b=[byte[]]::new(256*$blocks)
        for([int]$c=0;$c -lt $n;$c++){ $steps[$c]=[Math]::Max($steps[$c],[Math]::PI/[Math]::Abs($a[$c])*[Math]::Pow(2,31-$bits)/2.1e9); [int[]]$k=[VectorKernels]::SnakeNumbers($a[$c],$stepX[$c],$steps[$c],$bits); [int]$spot=256*($c -shr 5)+4*($c -band 31); [BitConverter]::GetBytes($k[0]).CopyTo($b,$spot); [BitConverter]::GetBytes($k[1]).CopyTo($b,$spot+128) }
        [int]$line=2048*$blocks; foreach($part in $this.Cut($tiles,265*$blocks)){ $all=[byte[]]::new(128+$b.Length); [Buffer]::BlockCopy([int[]]@($part[1],$blocks,($bits-16),(29-$bits)),0,$all,0,16); $b.CopyTo($all,128); [long]$r=$this.Record($all); [long]$o=[long]$part[0]*$line; [long]$size=[long]$part[1]*$line
            $this.Vector('Snake',[long[]]@(($x+$o),($y+$o),$r),[bool[]]@($true,$true,$true),[ProgramSpan[]]@($this.Span($x+$o,$size),$this.Span($r,$all.Length)),[ProgramSpan[]]@($this.Span($y+$o,$size)),30+264*$blocks*$part[1]) }
        return $steps
    }
    [void] LeakyRelu([long]$x,[long]$y,[int]$blocks,[double]$slope){ [long]$r=$this.Record([int[]]@($blocks,[Math]::Round($slope*32768))); $this.Vector('LeakyRelu',[long[]]@($x,$y,$r),[bool[]]@($true,$true,$true),[ProgramSpan[]]@($this.Span($x,2048L*$blocks),$this.Span($r,128)),[ProgramSpan[]]@($this.Span($y,2048L*$blocks)),20+52*$blocks) }
    # Rows out of phases that stand one after another, tiles of blocks each
    [void] JoinRows([long]$x,[long]$y,[int]$phases,[int]$tiles,[int]$blocks){
        [int]$line=2048*$blocks; [long]$r=$this.Record([int[]]@($tiles,$line,$line,($tiles*$line)))
        for([int]$b=0;$b -lt $blocks;$b++){ $this.Vector("JoinRows$phases",[long[]]@(($x+2048*$b),($y+2048*$b),$r),[bool[]]@($true,$true,$true),($this.Strided($x+2048*$b,$phases*$tiles,$line,2048)+$this.Span($r,128)),$this.Strided($y+2048*$b,$phases*$tiles,$line,2048),40+42*$phases*$tiles) }
    }
    # An even row of a tensor over another one: rows count from a tile's start
    [void] CopyRow([long]$x,[int]$from,[int]$to,[int]$blocks){
        [long]$a=$x+64*$from; [long]$z=$x+64*$to; [long]$r=$this.Record([int[]]@($blocks,2048)); $w=$this.Strided($z,$blocks,2048,128)
        $this.Vector('CopyRow',[long[]]@($a,$z,$r),[bool[]]@($true,$true,$true),($this.Strided($a,$blocks,2048,128)+$w+$this.Span($r,128)),$w,20+9*$blocks)
    }
}
