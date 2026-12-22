# Random classes, enums, inheritance and failures compiled by NativeCil. The native program must print what its managed form prints and,
# unless -Hard, what PowerShell prints. -Hard adds null objects, indexes out of range and division by zero, whose
# messages are .NET's rather than PowerShell's.
param([Parameter(Mandatory)][int]$Seed, [Parameter(Mandatory)][int]$Count, [switch]$Hard, [Parameter(Mandatory)][string]$Compiler, [Parameter(Mandatory)][string]$Folder)
. "$PSScriptRoot/Shared.ps1"
Set-Seed $Seed

$script:Said = 0; $script:Loops = 0
function Get-Number([int]$depth = 2) {
    if ($depth -le 0) { return [string](Get-Pick '$i0', '$i1', '$i2', (Get-Between 0 9)) }
    $down = $depth - 1
    switch (Get-Between 0 21) {
        4 { return "$(Get-Object).N" }
        5 { return '[A]::Count' }
        6 { return "$(Get-Object).Get()" }
        7 { return "$(Get-Object).Risk($(Get-Number $down))" }
        8 { return "(Get-Sum ($(Get-Object)) $(Get-Operand $down))" }
        9 { return "$(Get-Object).Q[$(if ($Hard) { Get-Pick '0', '1', '2', '3', '$i0' } else { Get-Between 0 2 })]" }
        10 { return "`$b0.Reach($(Get-Number $down))" }
        11 { return "[B]::Mix($(Get-Object),$(Get-Number $down))" }
        12 { return "$(Get-Object).S.Length" }
        13 { if ($Hard) { return "($(Get-Number $down) % $(Get-Number $down))" } }
        14 { return "(Fail $(Get-Operand $down))" }
        15 { if ($Hard) { return "(Get-Hard ($(Get-Object)))" } }
        16 { return "(Get-Kind ($(Get-Object)))" }
        17 { return "(Get-Wide ($(Get-Object)))" }
        18 { return "([int]$(Get-Object).H)" }
        19 { return "([A]$(Get-Object)).Rate($(Get-Number 0))" }
        20 { return "(Sort-Out $(Get-Operand $down))" }
        { $_ -lt 4 } { return Get-Number 0 }
    }
    "($(Get-Number $down) $(Get-Pick '+', '-', '*') $(Get-Number $down))"
}
# A command argument: anything but a plain number or variable needs parentheses.
function Get-Operand([int]$depth) { $text = Get-Number $depth; if ($text.Length -eq 1 -or $text -cin '$i0', '$i1', '$i2') { $text } else { "($text)" } }
function Get-Object {
    switch (Get-Between 0 9) {
        6 { '$b0.X' }
        7 { '[A]::Last' }
        8 { "`$b0.Many[$(Get-Between 0 1)]" }
        9 { '$a0.Self()' }
        default { Get-Pick '$a0', '$a1', '$a2' }
    }
}
function Get-NewObject {
    switch (Get-Between 0 $(if ($Hard) { 11 } else { 10 })) {
        0 { '[A]::new()' }
        1 { "[A]::new($(Get-Number 1))" }
        2 { "[A]::new($(Get-Number 1),$(Get-Object))" }
        3 { "$(Get-Object).Make($(Get-Number 1))" }
        4 { "(Pick ($(Get-Object)) ($(Get-Object)) $(Get-Operand 1))" }
        5 { "[C]::new($(Get-Number 1))" }
        6 { '[C]::new()' }
        7 { "[D]::new($(Get-Number 0),$(Get-Object))" }
        8 { '[E]::new()' }
        11 { '$null' }
        default { Get-Object }
    }
}
function Get-Condition { "$(Get-Number 1) $(Get-Pick '-lt', '-gt', '-eq', '-ne', '-ge') $(Get-Number 1)" }
function Get-Small([int]$depth) { "($(Get-Number $depth)) % 997" }
function Get-Block([int]$depth) { @(for ($i = Get-Between 1 4; $i -gt 0; $i--) { Get-Statement $depth }) -join '; ' }
# Catch blocks by type, each type once and a base type after the types under it. Without -Hard none of them catches
# what a plain throw makes, because PowerShell and .NET give that different types.
function Get-TypedCatch([int]$depth) {
    [string[]]$types = @('ArgumentNullException', 'FormatException', 'TimeoutException') + @(if ($Hard) { 'IndexOutOfRangeException', 'NullReferenceException', 'DivideByZeroException' })
    $script:Random.Shuffle($types)
    $left = [Collections.Generic.Queue[string]]::new($types)
    if ($Hard) { $left.Enqueue('ArgumentException'); $left.Enqueue('ArithmeticException') }
    $text = ''
    for ($i = Get-Pick 0, 0, 1, 1, 2; $i -gt 0 -and $left.Count; $i--) {
        $names = @(for ($k = [Math]::Min($left.Count, (Get-Pick 1, 1, 2)); $k -gt 0; $k--) { "[$($left.Dequeue())]" }) -join ','
        $text += "catch $names{[Console]::WriteLine('K '+`$_.Exception.Message);$(Get-Block $depth)$(if ((Get-Roll) -lt .2) { ';throw' })}"
    }
    $text
}
function Get-Statement([int]$depth) {
    $down = $depth - 1; $kind = Get-Between 0 27
    switch ($kind) {
        4 { return "`$a$(Get-Between 0 2)=$(Get-NewObject)" }
        5 { return "$(Get-Object).N=$(Get-Small 1)" }
        6 { return "$(Get-Object).Q[$(if ($Hard) { Get-Pick '0', '1', '2', '3', '$i1' } else { Get-Between 0 3 })]=$(Get-Small 1)" }
        7 { return "$(Get-Object).Next=$(Get-Object)" }
        8 { return "[A]::Count=$(Get-Small 1)" }
        9 { return "[A]::Last=$(if ($Hard) { Get-NewObject } else { Get-Pick '$a0', '$a1', "[A]::new($(Get-Number 1))" })" }
        10 { return "$(Get-Object).Put($(Get-Small 1))" }
        11 { return "`$b0.X=$(if ($Hard) { Get-NewObject } else { Get-Pick '$a0', '$a2', '[A]::new(4)' })" }
        12 { return "`$b0.Many[$(Get-Between 0 1)]=$(Get-Pick '$a0', '$a1', '$a2')" }
        13 { return "$(Get-Object).S='t$(Get-Between 0 99)'" }
        14 { return "[A]::Word='w$(Get-Between 0 999)'" }
        15 { $script:Said++; return "`$null=Say 's$script:Said' $(Get-Operand 1)" }
        16 { return "[Console]::WriteLine($(if (Get-Between 0 1) { '[A]::Word' } else { "$(Get-Object).S" }))" }
        24 { return "$(Get-Object).H=[Hue]::$(Get-Pick 'Red', 'Green', 'Blue')" }
        25 { return "if($(Get-Object).H -eq [Hue]::$(Get-Pick 'Red', 'Green', 'Blue')){`$i1=`$i1+1}" }
        26 { return "[Console]::WriteLine($(Get-Object).Name())" }
        { $_ -lt 4 } { return "`$i$(Get-Between 0 2)=$(Get-Small 2)" }
    }
    if ($depth -le 0) { return '$i0=$i0+1' }
    switch ($kind) {
        17 { return "if($(Get-Condition)){$(Get-Block $down)}else{$(Get-Block $down)}" }
        18 { $name = "`$k$script:Loops"; $script:Loops++; return "for([int]$name=0;$name -lt $(Get-Between 1 4);$name++){$(Get-Block $down)}" }
        19 { return "if($(Get-Condition)){throw 'e$(Get-Between 0 99)'}" }
        27 { return "if($(Get-Condition)){throw [$(Get-Pick 'ArgumentException', 'InvalidOperationException', 'ArgumentNullException', 'FormatException', 'TimeoutException')]::new('t$(Get-Between 0 99)')}" }
    }
    $form = Get-Between 0 3; $text = "try{$(Get-Block $down)}"
    $typed = if ($form -ne 2) { Get-TypedCatch $down } else { '' }
    $text += $typed
    if ($form -ne 2 -and (!$typed -or (Get-Roll) -lt .7)) {
        $end = if ((Get-Roll) -lt .2) { ';throw' } elseif ((Get-Roll) -lt .15) { ";throw 'n$(Get-Between 0 99)'" } else { '' }
        $text += "catch{[Console]::WriteLine('C '+`$_.Exception.Message);$(Get-Block $down)$end}"
    }
    if ($form -ge 2) { $text += "finally{[Console]::WriteLine('F$(Get-Between 0 99)');$(Get-Block $down)}" }
    $text
}

$classes = @"
enum Hue { Red; Green=5; Blue }
class A {
    [Hue]`$H=[Hue]::Green
    [int]`$N=$(Get-Between 0 9)
    [string]`$S='s$(Get-Between 0 9)'
    [int[]]`$Q=[int[]]::new(3)
    [A]`$Next
    static [int]`$Count=$(Get-Between 0 9)
    static [string]`$Word='zero'
    static [A]`$Last=[A]::new($(Get-Between 0 9))
    A(){ [A]::Count=[A]::Count+1; `$this.N=`$this.N+[A]::Count }
    A([int]`$n){ `$this.N=`$n; `$this.Q[1]=`$n }
    A([int]`$n,[A]`$other){ `$this.Next=`$other; `$this.N=`$n+`$other.N; `$other.Q[2]=`$this.N % 100 }
    [int] Get(){ return `$this.N+`$this.Q[0]+`$this.Q[1] }
    [void] Put([int]`$v){ `$this.Q[0]=`$v; `$this.N=`$this.Get() % 991 }
    [A] Self(){ return `$this }
    [A] Make([int]`$n){ [A]`$x=[A]::new(`$n); `$x.Next=`$this; `$x.S=`$this.S; return `$x }
    [string] Name(){ return 'A' }
    [int] Rate([int]`$v){ return `$this.N-`$v }
    [int] Risk([int]`$v){ if(`$v % $(Get-Between 2 6) -eq 0){throw 'risk'}; return `$v+`$this.N }
}
class C : A {
    [int]`$W=$(Get-Between 0 9)
    [A]`$Pal
    static [int]`$Born=2
    C(){ `$this.W=`$this.W+1; [C]::Born=[C]::Born+1 }
    C([int]`$n) : base(`$n+1){ `$this.W=`$n; `$this.Pal=[A]::new(`$n) }
    C([int]`$n,[A]`$o) : base(`$n,`$o){ `$this.Pal=`$o; `$this.H=`$o.H }
    [int] Get(){ return `$this.W+`$this.N }
    [string] Name(){ return 'C'+`$this.S }
    [int] Rate([int]`$v){ if(`$null -eq `$this.Pal){return `$v}; return ([A]`$this).Rate(`$v)+`$this.Pal.N }
}
class D : C {
    [long]`$Far=5000000000L
    D([int]`$n,[A]`$o) : base(`$n,`$o){ `$this.W=[C]::Born }
    [int] Get(){ return ([C]`$this).Get()*2 % 997 }
    [A] Self(){ if(`$null -ne `$this.Pal){return `$this.Pal}; return `$this }
    [int] Rate([int]`$v){ `$this.Pal=[D]::new(1,`$this); `$this.Pal=[A]::new(`$v); return 7 }
}
class E : A {
    [string] Name(){ return 'E' }
}
class B {
    [A]`$X=[A]::new()
    [A[]]`$Many=[A[]]::new(2)
    [long]`$Big=7000000000L
    B(){ `$this.Many[0]=[A]::new(5); `$this.Many[1]=`$this.X }
    [int] Reach([int]`$v){ try{ return `$this.X.Risk(`$v) }catch{ return 0-`$this.Many[0].N }finally{ `$this.X.N=(`$this.X.N+1) % 997 } }
    static [int] Mix([A]`$a,[int]`$v){ `$a.N=(`$a.N+`$v) % 997; return `$a.Get() }
}
function Get-Sum { [OutputType([int])] param([A]`$a,[int]`$v) [A]`$at=`$a; [int]`$t=`$v; for([int]`$g=0;`$g -lt 3;`$g++){ `$t=(`$t+`$at.N) % 9973; if(`$null -ne `$at.Next){`$at=`$at.Next} }; return `$t }
function Pick { [OutputType([A])] param([A]`$a,[A]`$b,[int]`$v) if(`$v % 2 -eq 0){return `$a}; return `$b }
function Get-Kind { [OutputType([int])] param([A]`$a) [int]`$t=0; if(`$a -is [A]){`$t=`$t+1}; if(`$a -is [C]){`$t=`$t+10}; if(`$a -is [D]){`$t=`$t+100}; if(`$a -is [E]){`$t=`$t+1000}; return `$t }
function Get-Wide { [OutputType([int])] param([A]`$a) if(`$a -is [C]){ [C]`$c=[C]`$a; return `$c.W }; return 0-1 }
function Get-Hard { [OutputType([int])] param([A]`$a) [D]`$c=[D]`$a; return `$c.W }
function Sort-Out { [OutputType([int])] param([int]`$v) try{ if(`$v % 4 -eq 0){throw [ArgumentNullException]::new('v')}; if(`$v % 4 -eq 1){throw [FormatException]::new('form')}; if(`$v % 4 -eq 2){throw 'plain'} }catch [ArgumentException],[TimeoutException]{ return 1 }catch [FormatException]{ return `$_.Exception.Message.Length }catch{ return 3 }; return `$v }
function Fail { [OutputType([int])] param([int]`$v) if(`$v % $(Get-Between 2 7) -eq 0){throw 'deep'}; return `$v }
"@
# Prints a number without any library, so the native program needs only Console.
$print = @'
function Say {
    [OutputType([int])]
    param([string]$label,[long]$n)
    [char[]]$u=[char[]]::new(24); [int]$at=24; [long]$m=$n; if($m -gt 0L){$m=0L-$m}
    if($m -eq 0L){$at=$at-1; $u[$at]=[char]48}
    while($m -ne 0L){ [int]$d=[int](0L-($m % 10L)); $at=$at-1; $u[$at]=[char](48+$d); [long]$k=$m+$d; $m=Get-Tenth $k }
    if($n -lt 0L){$at=$at-1; $u[$at]=[char]45}
    [char[]]$t=[char[]]::new(24-$at); for([int]$i=0;$i -lt $t.Length;$i++){$t[$i]=$u[$at+$i]}
    [Console]::Write($label); [Console]::Write('='); [Console]::WriteLine([string]::new($t))
    return 0
}
function Get-Tenth {
    [OutputType([long])]
    param([long]$k)
    [long]$left=0L-$k; [long]$q=0L; [long]$p=1L; [long]$d=10L
    while($d -le 100000000000000000L -and $d*10L -le $left){$d=$d*10L; $p=$p*10L}
    while($p -gt 0L){ while($left -ge $d){$left=$left-$d; $q=$q+$p}; if($p -eq 1L){$p=0L}else{ [long]$np=1L; [long]$nd=10L; while($np*10L -lt $p){$np=$np*10L; $nd=$nd*10L}; $p=$np; $d=$nd } }
    return 0L-$q
}
'@
$cases = @(for ($n = 0; $n -lt $Count; $n++) {
    $script:Said = 0; $script:Loops = 0
    $body = @(for ($i = Get-Between 4 9; $i -gt 0; $i--) { Get-Statement 3 }) -join "`n    "
    "function Case$n {`n    [OutputType([int])]`n    param([int]`$i0,[int]`$i1)`n    [int]`$i2=3; [A]`$a0=[A]::new(`$i0); [A]`$a1=[A]::new(); [A]`$a2=[A]::new(2,`$a0); [B]`$b0=[B]::new()`n    $body`n" +
        "    `$null=Say 'i' (`$i0+`$i1+`$i2); `$null=Say 'a' (`$a0.Get()); `$null=Say 'b' (`$b0.Reach(1)); `$null=Say 'g' (`$b0.Big)`n    return `$a1.N+`$a2.N`n}"
})
# Each case starts with its own heading, so a difference names its case.
$calls = @(for ($n = 0; $n -lt $Count; $n++) { "    [Console]::WriteLine('Case $n'); try{ `$r=Case$n $(Get-Between 0 9) $(Get-Between 0 9); `$null=Say 'result' `$r }catch{ [Console]::WriteLine('X '+`$_.Exception.Message) }" }) -join "`n"
$program = @($classes, $print) + $cases + "function Main {`n    [OutputType([int])]`n    param()`n    [int]`$r=0`n$calls`n    return 0`n}"

$name = "NativeClasses$Seed$(if ($Hard) { 'hard' })"; $source = Join-Path $Folder "$name.ps1"; $native = Join-Path $Folder "$name.out"
$outcome = [Outcome]@{ Test = "NativeClasses$(if ($Hard) { ' -Hard' })"; Seed = $Seed }
[IO.File]::WriteAllText($source, $program -join "`n")
$shell = [Environment]::ProcessPath
$compile = Invoke-Program $shell @('-NoProfile', '-Command', "`$ErrorActionPreference = 'Stop'; `$PSStyle.OutputRendering = 'PlainText'; `$null = & '$Compiler' -Mode NativeCil -AssemblyPath '$source' -MethodNames Main -EntryPoint Main -OutputPath '$native'") '' 900
if ($compile.Code -or $compile.TimedOut -or ![IO.File]::Exists($native)) {
    $outcome.Failure = "NativeCil did not compile it: $($compile.Problem.Trim())"
    return $outcome
}
$run = Invoke-Program $native @() '' 60
$others = [ordered]@{ managed = Invoke-Program $shell @('-NoProfile', '-Command', "`$null = [Reflection.Assembly]::LoadFrom('$native.managed.dll').GetType('$name').GetMethod('Main').Invoke(`$null, `$null)") '' 120 }
if (!$Hard) { $others['PowerShell'] = Invoke-Program $shell @('-NoProfile', '-Command', ". '$source'; `$null = Main") '' 120 }
$outcome.Compared = $run.Output.Split("`n").Length - 1
if ($run.TimedOut -or $run.Code) { $outcome.Failure = "The native program $(if ($run.TimedOut) { 'did not finish in 60 seconds' } else { "stopped with exit code $($run.Code)" }). $($run.Problem)" }
foreach ($other in $others.Keys) {
    if ($run.Output -ceq $others[$other].Output) { continue }
    if ($others[$other].Problem -and !$others[$other].Output) { $outcome.Failure += "`n$other did not run: $($others[$other].Problem.Trim())" }
    else { $outcome.Failure += "`n$(Get-FirstDifference 'native' $run.Output $other $others[$other].Output)" }
}
if ($outcome.Failure) {
    # Only the case where the outputs part; the seed gives the rest.
    $a = $run.Output.Split("Case "); $case = $a.Length - 2
    foreach ($other in $others.Values) { $b = $other.Output.Split("Case "); for ($i = 1; $i -lt [Math]::Min($a.Length, $b.Length); $i++) { if ($a[$i] -cne $b[$i]) { $case = [Math]::Min($case, $i - 1); break } } }
    $outcome.Failure = $outcome.Failure.Trim()
    $outcome.Program = if ($case -ge 0) { @($classes, $cases[$case], $calls.Split("`n")[$case].Trim()) -join "`n" } else { $program -join "`n" }
    return $outcome
}
[IO.File]::Delete($source); foreach ($file in [IO.Directory]::GetFiles($Folder, "$name.out*")) { [IO.File]::Delete($file) }
$outcome
