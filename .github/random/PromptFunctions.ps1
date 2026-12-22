# Random typed functions over whole numbers, fractions, text, true or false, and arrays, typed at PSC> and run in PowerShell.
param([Parameter(Mandatory)][int]$Seed, [Parameter(Mandatory)][int]$Count, [Parameter(Mandatory)][string]$Prompt, [Parameter(Mandatory)][string]$Folder)
. "$PSScriptRoot/Shared.ps1"
Set-Seed $Seed

class Slot { [string]$Name; [string]$Type; Slot([string]$name, [string]$type) { $this.Name = $name; $this.Type = $type } }
$Simple = 'int', 'long', 'double', 'string', 'bool'

$Inside = 0
# A value as an argument or a constant. Text holds quotes, a dollar sign and a tab, in both kinds of quotes.
function Get-Literal([string]$type) {
    switch ($type) {
        'int' { "($(if ((Get-Roll) -lt .9) { Get-Between -50 50 } else { Get-Pick 2147483647, -2147483648, 65535 }))" }
        'long' { "$(if ((Get-Roll) -lt .9) { Get-Between 0 1000000000 } else { Get-Pick 9223372036854775807, 4294967296 })L" }
        'double' {
            switch (Get-Between 0 3) {
                0 { Get-Pick '0.0', '0.5', '2.5', '0.1', '1e3', '.75', '1e-7', '1.5e+3', '100.0' }
                1 { ((Get-Roll) * 200).ToString('R', [cultureinfo]::InvariantCulture) + $(if ((Get-Roll) -lt .5) { '' } else { "e$(Get-Between -30 30)" }) }
                2 { "$(Get-Between 0 99999).$(Get-Between 0 9999)" }
                3 { "(-$(Get-Between 0 99).$(Get-Between 0 99))" }
            }
        }
        'bool' { Get-Pick '$true', '$false' }
        'string' {
            $text = Get-Pick '', 'a', 'Ab', 'x y', "it's", 'q"t', '$5', 'Zz', '0', 'aB', '7'
            # PowerShell can't read double quotes with a quote in them inside "$( )".
            if ($Inside -or (Get-Between 0 1)) { "'" + $text.Replace("'", "''") + "'" } else { '"' + $text.Replace('$', '`$').Replace('"', (Get-Pick '""', '`"')) + '"' }
        }
    }
}
function Get-Index { Get-Pick '0', '1', '(-1)', '2', '(-2)', '$i', '($i + 1)' }
function Get-Value([string]$type, [Slot[]]$known, [int]$depth) {
    $own = @(foreach ($slot in $known) { if ($slot.Type -ceq $type) { "`$$($slot.Name)" } elseif ($slot.Type -ceq "$type[]") { "`$$($slot.Name)[$(Get-Index)]" } })
    if ($depth -le 0 -or (Get-Roll) -lt .25) { return $(if ($own.Length -and (Get-Roll) -lt .7) { Get-Pick $own } else { Get-Literal $type }) }
    $down = $depth - 1
    switch ($type) {
        'string' {
            switch (Get-Between 0 3) {
                0 {
                    $script:Inside++
                    $text = "`"<`$($(Get-Value (Get-Pick $Simple) $known $down)) `$($(Get-Value (Get-Pick $Simple) $known 0))>`""
                    $script:Inside--; return $text
                }
                1 { return "([string]($(Get-Value (Get-Pick 'int', 'long', 'bool', 'string') $known 0)))" }
                default { return "($(Get-Value $type $known $down) + $(Get-Value (Get-Pick $Simple) $known $down))" }
            }
        }
        'bool' {
            switch (Get-Between 0 5) {
                0 { return "($(Get-Value $type $known $down) $(Get-Pick '-and', '-or') $(Get-Value $type $known $down))" }
                1 { return "(-not $(Get-Value $type $known $down))" }
                2 { return "($(Get-Value 'string' $known $down) $(Get-Pick '-eq', '-ne', '-ceq', '-cne', '-ieq') $(Get-Value 'string' $known $down))" }
                3 { return "([bool]($(Get-Value (Get-Pick 'string', 'int', 'double') $known 0)))" }
                default { $side = Get-Pick 'int', 'long', 'double'; return "($(Get-Value $side $known $down) $(Get-Pick '-eq', '-ne', '-lt', '-le', '-gt', '-ge') $(Get-Value (Get-Pick $side, 'int') $known $down))" }
            }
        }
        'int' {
            switch (Get-Between 0 7) {
                0 { return "$(Get-Value 'string' $known 0).Length" }
                1 { $arrays = @($known | Where-Object { $_.Type.EndsWith('[]') }); if ($arrays.Length) { return "`$$((Get-Pick $arrays).Name).Length" } }
                2 { return "($(Get-Value $type $known $down) $(Get-Pick '-band', '-bor', '-bxor') $(Get-Value $type $known $down))" }
                3 { return "($(Get-Value $type $known $down) $(Get-Pick '-shl', '-shr') $(Get-Between 0 40))" }
                4 { return "([int]($(Get-Value 'double' $known 0)))" }
                5 { return "($(Get-Value $type $known $down) % $(Get-Pick '7', '(-3)', '10', '$i'))" }
            }
        }
        'long' {
            switch (Get-Between 0 4) {
                0 { return "([long]($(Get-Value 'int' $known $down)))" }
                1 { return "($(Get-Value $type $known $down) $(Get-Pick '-band', '-bor', '-bxor') $(Get-Value 'int' $known $down))" }
                2 { return "($(Get-Value $type $known $down) % $(Get-Pick '7L', '(-3L)', '1000L'))" }
            }
        }
        'double' {
            switch (Get-Between 0 4) {
                0 { return "($(Get-Value (Get-Pick 'int', 'double') $known $down) / $(Get-Value 'double' $known $down))" }
                1 { return "(-$(Get-Value 'double' $known 0))" }
                2 { return "([double]($(Get-Value 'int' $known $down)))" }
                3 { return "($(Get-Value $type $known $down) $(Get-Pick '*', '%') $(Get-Value $type $known $down))" }
            }
        }
    }
    "($(Get-Value $type $known $down) $(Get-Pick '+', '-') $(Get-Value $type $known $down))"
}
function Get-Array([string]$type, [Slot[]]$known) {
    $element = $type.Substring(0, $type.Length - 2)
    # A text element that was never set is $null in PowerShell and empty text in PSC, so arrays of text are always filled.
    switch (Get-Between $(if ($element -ceq 'string') { 1 } else { 0 }) 2) {
        0 { "[$type]::new($(Get-Between 1 4))" }
        default { "@($(@(for ($i = Get-Between 1 4; $i -gt 0; $i--) { Get-Value $element $known 0 }) -join ', '))" }
    }
}
function Get-Block([Slot[]]$known, [int]$depth) { @(for ($i = Get-Between 1 2; $i -gt 0; $i--) { Get-Statement $known ($depth - 1) }) -join '; ' }
function Get-Statement([Slot[]]$known, [int]$depth) {
    $arrays = @($known | Where-Object { $_.Type.EndsWith('[]') }); $single = @($known | Where-Object { !$_.Type.EndsWith('[]') -and $_.Name -cne 'i' })
    switch (Get-Between 0 8) {
        0 { if ($arrays.Length) { $array = Get-Pick $arrays; return "`$$($array.Name)[$(Get-Index)] = $(Get-Value $array.Type.Substring(0, $array.Type.Length - 2) $known 2)" } }
        1 {
            if ($arrays.Length) {
                $shown = "`$$((Get-Pick $arrays).Name)"
                return $(if (Get-Between 0 1) { "Write-Host $shown" } else { "Write-Host `"$shown|`$i`"" })
            }
        }
        2 { return "Write-Host ($(Get-Value (Get-Pick $Simple) $known 1))" }
        3 { if ($depth -gt 0) { return "if($(Get-Value 'bool' $known 2)){ $(Get-Block $known $depth) }$(if (Get-Between 0 1) { "else{ $(Get-Block $known $depth) }" })" } }
        4 { if ($depth -gt 0) { return "for([int]`$k$depth=0;`$k$depth -lt $(Get-Between 1 4);`$k$depth++){ $(Get-Block $known $depth) }" } }
        5 {
            if ($depth -gt 0 -and $arrays.Length) {
                $array = Get-Pick $arrays; $item = [Slot]::new("$($array.Type.Substring(0, $array.Type.Length - 2))$depth", $array.Type.Substring(0, $array.Type.Length - 2))
                return "foreach(`$$($item.Name) in `$$($array.Name)){ $(Get-Pick '', '', 'if($i -eq 1){ continue }; ', 'if($i -eq 2){ break }; ')`$i = `$i + 1; $(Get-Block (@($known) + $item) $depth) }"
            }
        }
        6 { $numbers = @($single | Where-Object { $_.Type -cin 'int', 'long', 'double' }); if ($numbers.Length) { $slot = Get-Pick $numbers; return "`$$($slot.Name)$(Get-Pick '++', '--')" } }
        7 { $slot = Get-Pick $single; if ($slot.Type -cin 'int', 'long', 'double', 'string') { return "`$$($slot.Name) += $(Get-Value $slot.Type $known 1)" } }
    }
    $slot = Get-Pick $single; "`$$($slot.Name) = $(Get-Value $slot.Type $known 2)"
}

$sessions = for ($n = 0; $n -lt $Count; $n++) {
    $takes = @(for ($p = 0; $p -lt (Get-Between 1 4); $p++) { [Slot]::new("p$p", (Get-Pick (@($Simple) + $Simple + 'int[]', 'double[]', 'string[]', 'long[]'))) })
    $type = Get-Pick $Simple
    $known = $takes + [Slot]::new('r', $type) + [Slot]::new('i', 'int'); $extra = @()
    if (Get-Between 0 1) { $array = [Slot]::new('w', (Get-Pick 'int[]', 'double[]', 'string[]', 'long[]')); $extra = @("[$($array.Type)]`$w = $(Get-Array $array.Type $takes)"); $known += $array }
    $body = @('[int]$i = 0') + $extra + "[$type]`$r = $(Get-Literal $type)" + @(for ($k = Get-Between 1 5; $k -gt 0; $k--) { Get-Statement $known 2 }) + "return $(Get-Value $type $known 3)"
    $definition = "function F$n { [OutputType([$type])] param($(@($takes | ForEach-Object { "[$($_.Type)]`$$($_.Name)" }) -join ', ')) $($body -join '; ') }"
    $lines = @(for ($k = 0; $k -lt 6; $k++) {
        "F$n $(@(foreach ($slot in $takes) { if ($slot.Type.EndsWith('[]')) { "@($(@(for ($j = Get-Between 1 4; $j -gt 0; $j--) { Get-Literal $slot.Type.Substring(0, $slot.Type.Length - 2) }) -join ', '))" } else { "($(Get-Literal $slot.Type))" } }) -join ' ')"
    })
    [Session]@{ Definitions = @($definition); Lines = $lines }
}
Compare-Session 'PromptFunctions' $Seed $sessions $Prompt $Folder
