#requires -Version 7.7
# Whole numbers divided by whole numbers, by the methods that PSC compiles and by the same methods as PowerShell runs them.
# PowerShell answers a whole number when nothing is left over and a double otherwise. What a method gives back has to be
# the same number to the last digit. There is one exception, and it has to be loud: a quotient that nothing says the type of is a
# double in compiled code, and one that a double cannot hold stops with an ArithmeticException.
$ErrorActionPreference = 'Stop'
$work = [IO.Directory]::CreateTempSubdirectory('psc-numbers-').FullName
$source = [IO.Path]::Combine($work, 'Div.ps1'); $image = [IO.Path]::Combine($work, 'Div.dll')
[IO.File]::WriteAllText($source, @'
class Div{
 static [long] A([long]$x,[long]$y){return $x/$y}
 static [long] B([long]$x,[long]$y){[long]$r=$x/$y;return $r}
 static [int] C([long]$x,[long]$y){return [int]($x/$y)}
 static [ulong] D([ulong]$x,[ulong]$y){return [ulong]($x/$y)}
 static [double] E([long]$x,[long]$y){return $x/$y}
 static [double] F([long]$x,[long]$y){return [Math]::Floor($x/$y)}
 static [double] G([long]$x,[long]$y){$r=$x/$y;return $r}
 static [long] H([long]$x,[long]$y){$r=$x;$r=[long]($r/$y);return $r}
 static [long] I([long]$x,[long]$y){[long]$r=$x;$r/=$y;return $r}
 static [long] J([long]$x,[long]$y){return $x%$y}
 static [ulong] K([ulong]$x,[ulong]$y){return $x%$y}
 static [long] L([int]$x,[int]$y){return $x/$y}
 static [int] M([int]$x,[int]$y){return $x/$y}
 static [double] N([ulong]$x,[ulong]$y){$r=$x/$y;return $r}
 static [int] O([int]$x,[int]$y){return $x%$y}
 static [double] P([long]$x,[long]$y){$r=[double]($x/$y);return $r}
}
'@)
$null = & ([IO.Path]::Combine($PSScriptRoot, '..', '..', 'PSC.ps1')) -Mode Compile -SourcePath $source -ClassName Div -OutputPath $image
$compiled = [Reflection.Assembly]::LoadFrom($image).GetType('Div', $true)
. $source
$interpreted = [Div]

$longs = 9223372036854775806, 9223372036854775807, [long]::MinValue, -9223372036854775807, 9007199254740993, 9007199254740992, -9007199254740993, 1000000000000000000, 2147483647, -2147483648, 9, 7, -7, 0
$ulongs = 18446744073709551615, 18446744073709551614, 9223372036854775808, 9007199254740993, 7, 0
$ints = 2147483647, [int]::MinValue, 9, -9, 7, -7, 1, 0
$sets = @(
    @{ Methods = 'A', 'B', 'C', 'E', 'F', 'G', 'H', 'I', 'J', 'P'; Left = $longs; Right = 1, -1, 2, 3, -3, 4, 7, 10, -10, 4294967296, 9007199254740993, 0 }
    @{ Methods = 'D', 'K', 'N'; Left = $ulongs; Right = 1, 2, 3, 5, 7, 10, 0 }
    @{ Methods = 'L', 'M', 'O'; Left = $ints; Right = 1, -1, 2, -2, 3, 4, 0 })
function Get-Answer([Type] $type, [string] $method, $left, $right) {
    try { $type::$method($left, $right).ToString('R', [cultureinfo]::InvariantCulture) } catch { $_.Exception.GetBaseException().GetType().Name }
}
$count = 0; $loud = 0; $wrong = [Collections.Generic.List[string]]::new()
foreach ($set in $sets) { foreach ($method in $set.Methods) { foreach ($left in $set.Left) { foreach ($right in $set.Right) {
    $count++
    $wanted = Get-Answer $interpreted $method $left $right; $given = Get-Answer $compiled $method $left $right
    if ($wanted -ceq $given) { continue }
    if ($method -cin 'G', 'N' -and $given -ceq 'ArithmeticException' -and [Math]::Abs([double] $wanted) -gt 9007199254740992) { $loud++; continue }
    $wrong.Add("$method($left, $right): PowerShell $wanted, PSC $given")
} } } }
[IO.Directory]::Delete($work, $true)
$wrong | Select-Object -First 20
"$count divisions, $($wrong.Count) differ, $loud stop because a double does not hold the answer"
if ($wrong.Count) { throw "$($wrong.Count) divisions differ from PowerShell." }
