# Random classes with starting values, constructors, methods, try, catch and finally, typed at PSC> and run in PowerShell.
param([Parameter(Mandatory)][int]$Seed, [Parameter(Mandatory)][int]$Count, [Parameter(Mandatory)][string]$Prompt, [Parameter(Mandatory)][string]$Folder)
. "$PSScriptRoot/Shared.ps1"
Set-Seed $Seed

$Simple = 'int', 'double', 'string', 'bool', 'long'
class Slot { [string]$Name; [string]$Type; Slot([string]$name, [string]$type) { $this.Name = $name; $this.Type = $type } }
class Call { [string]$Name; [string]$Type; [Slot[]]$Takes }
class Shape {
    [Slot[]]$Members = @()
    [Collections.Generic.List[object]]$Makers = [Collections.Generic.List[object]]::new()
    [Collections.Generic.List[Call]]$Methods = [Collections.Generic.List[Call]]::new()
    [Collections.Generic.List[Call]]$Statics = [Collections.Generic.List[Call]]::new()
}
$Shapes = [Collections.Specialized.OrderedDictionary]::new([StringComparer]::Ordinal)
# While a class's own starting values and constructors are written, making another one of it would never end.
$Unmakeable = ''

function Get-Literal([string]$type) {
    switch ($type) {
        'int' { if ((Get-Roll) -lt .95) { [string](Get-Pick 0, 1, 2, 3, -4, 17, 40000) } else { '(-7)' } }
        'long' { "$(Get-Pick 0L, 5L, 3000000000L)L" }
        'double' { Get-Pick '0.5', '2.0', '1e3', '-1.25' }
        'bool' { Get-Pick '$true', '$false' }
        'string' { Get-Pick "'a'", "'Zed'", "''", "'x y'", "'7'" }
    }
}
function Get-Arguments([Slot[]]$takes, [Slot[]]$known, [int]$depth) { @(foreach ($slot in $takes) { Get-Value $slot.Type $known ($depth - 1) }) -join ', ' }

function Get-Value([string]$type, [Slot[]]$known, [int]$depth) {
    if ($Unmakeable -and $type -ceq $Unmakeable) { return $(if ($known) { '$this' } else { '$null' }) }
    $values = [Collections.Generic.List[string]]::new(); $calls = [Collections.Generic.List[string]]::new()
    $objects = [Collections.Generic.List[Slot]]::new()
    foreach ($slot in $known) {
        if ($slot.Type -ceq $type) { $values.Add("`$$($slot.Name)") }
        if (!$Shapes.Contains($slot.Type)) { continue }
        $objects.Add([Slot]::new("`$$($slot.Name)", $slot.Type))
        foreach ($member in $Shapes[$slot.Type].Members) { if ($Shapes.Contains($member.Type)) { $objects.Add([Slot]::new("`$$($slot.Name).$($member.Name)", $member.Type)) } }
    }
    foreach ($object in $objects) {
        foreach ($member in $Shapes[$object.Type].Members) { if ($member.Type -ceq $type) { $values.Add("$($object.Name).$($member.Name)") } }
        if ($depth -gt 0) { foreach ($method in $Shapes[$object.Type].Methods) { if ($method.Type -ceq $type) { $calls.Add("$($object.Name).$($method.Name)($(Get-Arguments $method.Takes $known $depth))") } } }
    }
    if ($depth -gt 0) { foreach ($name in $Shapes.Keys) { foreach ($method in $Shapes[$name].Statics) { if ($method.Type -ceq $type) { $calls.Add("[$name]::$($method.Name)($(Get-Arguments $method.Takes $known $depth))") } } } }
    $roll = Get-Roll
    if ($calls.Count -and $roll -lt .35) { return Get-Pick $calls }
    if ($values.Count -and ($roll -lt .65 -or $depth -le 0)) { return Get-Pick $values }
    if ($Shapes.Contains($type)) {
        if ((Get-Roll) -lt .1 -and $depth -lt 2) { return '$null' }
        $shape = $Shapes[$type]; $plain = !$shape.Makers.Count
        foreach ($maker in $shape.Makers) { if (!$maker.Length) { $plain = $true } }
        if ($plain -and (Get-Roll) -lt .3) {
            $set = @(foreach ($member in $shape.Members) { $value = Get-Value $member.Type $known ($depth - 1); if ((Get-Roll) -lt .4) { "$($member.Name) = $value" } })
            return "([$type]@{$($set -join '; ')})"
        }
        $takes = if ($shape.Makers.Count) { $shape.Makers[(Get-Between 0 ($shape.Makers.Count - 1))] } else { @() }
        return "([$type]::new($(Get-Arguments $takes $known $depth)))"
    }
    if ($depth -le 0) { return Get-Literal $type }
    $down = $depth - 1
    switch ($type) {
        'string' {
            if (Get-Between 0 1) {
                $left = Get-Value $type $known $down
                # A text member that was never set is $null in PowerShell, so + adds numbers there. PSC goes by the declared type.
                if ($left.StartsWith('$') -and $left.Contains('.') -and !$left.EndsWith(')')) { $left = "`"`$($left)`"" }
                return "($left + $(Get-Value (Get-Pick $Simple) $known $down))"
            }
            return "`"<`$($(Get-Value (Get-Pick $Simple) $known $down))>`""
        }
        'bool' {
            switch (Get-Between 0 2) {
                0 { return "(`$null -eq $(Get-Value (Get-Pick @($Shapes.Keys)) $known 0))" }
                1 { return "($(Get-Value 'int' $known $down) -lt $(Get-Value 'int' $known $down))" }
                2 { return "(-not $(Get-Value 'bool' $known $down))" }
            }
        }
    }
    # No whole-number multiplication: PSC> refuses a result that does not fit where PowerShell goes on with a double.
    $operator = if ($type -ceq 'double') { Get-Pick '+', '-', '*' } else { Get-Pick '+', '-' }
    "($(Get-Value $type $known $down) $operator $(Get-Value $type $known $down))"
}

# $returns is the type of the surrounding method, 'void', 'line' at the prompt, or empty where return is not allowed.
function Get-Block([Slot[]]$known, [int]$depth, [string]$returns, [bool]$throws) { @(for ($i = Get-Between 1 2; $i -gt 0; $i--) { Get-Statement $known ($depth - 1) $returns $throws }) -join '; ' }
function Get-Statement([Slot[]]$known, [int]$depth, [string]$returns, [bool]$throws = $true) {
    $objects = @($known | Where-Object { $Shapes.Contains($_.Type) }); $roll = Get-Roll
    if ($roll -lt .35 -and $depth -gt 0) {
        $body = Get-Block $known $depth $returns $throws; $text = "try{ $body }"; $kind = Get-Roll
        if ($kind -lt .8) {
            $caught = @(for ($i = Get-Between 1 2; $i -gt 0; $i--) { switch (Get-Between 0 2) { 0 { Get-Statement $known ($depth - 1) $returns $throws } 1 { 'Write-Host "caught"' } 2 { '$z = $z + 1' } } }) -join '; '
            $text += "catch{ $caught }"
        }
        # PowerShell keeps the first value when a return in try meets a throw in finally that is caught. PSC does not copy that,
        # so after a return the finally block only prints.
        if ($kind -gt .6) { $text += "finally{ $(if ($text.Contains('return') -or (Get-Between 0 1)) { 'Write-Host "end $z"' } else { Get-Block $known 0 '' $throws }) }" }
        return $text
    }
    if ($roll -lt .42 -and $throws) {
        if (Get-Between 0 1) { return "throw '$(Get-Pick 'no', 'bad', 'stop here')'" }
        return "if($(Get-Value 'bool' $known 1)){ throw `"t`$z`" }"
    }
    if ($roll -lt .6 -and $objects.Length) {
        $object = Get-Pick $objects; $shape = $Shapes[$object.Type]
        $calls = @($shape.Methods | Where-Object { $_.Type -ceq 'void' -or ($returns -and $returns -cne 'line') })
        if ($calls.Length -and (Get-Roll) -lt .4) { $call = Get-Pick $calls
            # PowerShell adds an unassigned result to the method's own answer when an earlier return failed inside try.
            return "$(if ($call.Type -cne 'void') { '$null = ' })`$$($object.Name).$($call.Name)($(Get-Arguments $call.Takes $known 1))" }
        $member = Get-Pick $shape.Members; return "`$$($object.Name).$($member.Name) = $(Get-Value $member.Type $known 2)"
    }
    if ($roll -lt .72 -and $depth -gt 0) {
        $text = "if($(Get-Value 'bool' $known 1)){ $(Get-Block $known $depth $returns $throws) }"
        if ((Get-Roll) -lt .4) { $text += "else{ $(Get-Block $known $depth $returns $throws) }" }
        return $text
    }
    if ($roll -lt .8 -and $depth -gt 0) { return "for([int]`$k$depth=0;`$k$depth -lt $(Get-Between 1 3);`$k$depth++){ $(Get-Block $known $depth $returns $throws) }" }
    if ($roll -lt .86 -and $returns -and $returns -cne 'line') { return $(if ($returns -ceq 'void') { 'return' } else { "return $(Get-Value $returns $known 1)" }) }
    if ($roll -lt .92) { return "Write-Host `"`$z $(if (Get-Between 0 1) { "`$($(Get-Value (Get-Pick $Simple) $known 1))" } else { '.' })`"" }
    $slot = Get-Pick @($known | Where-Object Name -cne 'this'); "`$$($slot.Name) = $(Get-Value $slot.Type $known 2)"
}

function Get-ClassText([string]$name) {
    $shape = [Shape]::new()
    $members = [Collections.Generic.List[Slot]]::new()
    for ($i = 0; $i -lt (Get-Between 1 3); $i++) { $members.Add([Slot]::new("M$i", (Get-Pick $Simple))) }
    $i = 0; foreach ($other in $Shapes.Keys) { $members.Add([Slot]::new("O$i", $other)); $i++ }
    if ((Get-Roll) -lt .4) { $members.Add([Slot]::new('Me', $name)) }
    $shape.Members = $members; $Shapes[$name] = $shape
    $parts = [Collections.Generic.List[string]]::new()
    $script:Unmakeable = $name
    foreach ($member in $shape.Members) {
        $text = "[$($member.Type)]`$$($member.Name)"
        if ($member.Type -cne $name -and (Get-Roll) -lt .5) { $text += " = $(if ($member.Type -cin $Simple -and (Get-Roll) -lt .7) { Get-Literal $member.Type } else { Get-Value $member.Type @() 1 })" }
        $parts.Add("$text;")
    }
    $script:Unmakeable = ''
    switch (Get-Between 0 4) {
        2 { $shape.Makers.Add([Slot[]]@()) }
        3 { $shape.Makers.Add([Slot[]]@([Slot]::new('a', (Get-Pick $Simple)))) }
        4 { $shape.Makers.Add([Slot[]]@()); $shape.Makers.Add([Slot[]]@([Slot]::new('a', (Get-Pick $Simple)), [Slot]::new('b', (Get-Pick (@($Simple) + @($Shapes.Keys)))))) }
    }
    # A method only calls what stands before it, so nothing runs forever.
    for ($i = 0; $i -lt (Get-Between 1 4); $i++) {
        $call = [Call]@{ Name = "F$i"; Type = Get-Pick (@($Simple) + 'void', 'void', $name); Takes = @(for ($p = 0; $p -lt (Get-Between 0 2); $p++) { [Slot]::new("p$p", (Get-Pick (@($Simple) + $name))) }) }
        $static = (Get-Roll) -lt .2
        $known = @(if (!$static) { [Slot]::new('this', $name) }) + $call.Takes + [Slot]::new('z', 'int')
        $body = @('[int]$z = 0') + @(for ($k = Get-Between 0 3; $k -gt 0; $k--) { Get-Statement $known 2 $call.Type }) + @(if ($call.Type -cne 'void') { "return $(Get-Value $call.Type $known 2)" })
        $parts.Add("$(if ($static) { 'static ' })[$($call.Type)] F$i($(@($call.Takes | ForEach-Object { "[$($_.Type)]`$$($_.Name)" }) -join ', ')){ $($body -join '; ') }")
        if ($static) { $shape.Statics.Add($call) } else { $shape.Methods.Add($call) }
    }
    # A constructor calls no method of its own class, for the same reason.
    $methods = $shape.Methods; $statics = $shape.Statics
    $shape.Methods = [Collections.Generic.List[Call]]::new(); $shape.Statics = [Collections.Generic.List[Call]]::new(); $script:Unmakeable = $name
    foreach ($takes in $shape.Makers) {
        $known = @([Slot]::new('this', $name)) + $takes + [Slot]::new('z', 'int')
        $body = @('[int]$z = 0') + @(for ($k = Get-Between 0 3; $k -gt 0; $k--) { Get-Statement $known 2 'void' })
        $parts.Add("$name($(@($takes | ForEach-Object { "[$($_.Type)]`$$($_.Name)" }) -join ', ')){ $($body -join '; ') }")
    }
    $script:Unmakeable = ''; $shape.Methods = $methods; $shape.Statics = $statics
    $ordered = $parts.ToArray(); if ((Get-Roll) -lt .3) { $script:Random.Shuffle($ordered) }
    "class $name { $($ordered -join ' ') }"
}

$sessions = for ($n = 0; $n -lt $Count; $n++) {
    $Shapes.Clear()
    $definitions = @(Get-ClassText "A$n") + @(if (Get-Between 0 1) { Get-ClassText "B$n" })
    $names = @($Shapes.Keys); $x = Get-Pick $names; $y = Get-Pick $names
    $known = [Slot]::new('x', $x), [Slot]::new('y', $y), [Slot]::new('i', 'int'), [Slot]::new('s', 'string'), [Slot]::new('d', 'double'), [Slot]::new('z', 'int')
    $lines = @("[$x]`$x = $(Get-Value $x @() 1)", "[$y]`$y = $(Get-Value $y @() 1)", '[int]$i = 3', '[string]$s = "s"', '[double]$d = 1.5', '[int]$z = 0') +
        @(for ($k = Get-Between 4 12; $k -gt 0; $k--) { if ((Get-Roll) -lt .6) { Get-Statement $known 2 'line' } else { Get-Value (Get-Pick $Simple) $known 2 } }) +
        @(foreach ($slot in $known[0..1]) {
            $show = foreach ($member in $Shapes[$slot.Type].Members) { $path = "`$$($slot.Name).$($member.Name)"; if ($member.Type -cin $Simple) { "`$($path)" } else { "`$(`$null -eq $path)" } }
            "if(`$null -ne `$$($slot.Name)){ `"$($show -join '|')`" }"
        })
    [Session]@{ Definitions = $definitions; Lines = $lines }
}
Compare-Session 'PromptClasses' $Seed $sessions $Prompt $Folder
