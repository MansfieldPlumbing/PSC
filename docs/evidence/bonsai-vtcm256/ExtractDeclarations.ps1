[byte[]]$bytes = [IO.File]::ReadAllBytes('RecurLine.PR173.ps1')
[string]$hash = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($bytes))
if ($hash -cne '04875B1B9A158FFA7BF74D2EE9D52CCDC8BD3DB397CC9034A472CA9849109693') { throw 'PR source digest differs.' }
[string]$source = [Text.Encoding]::UTF8.GetString($bytes)
[int]$first = $source.IndexOf('class TablesCall {', [StringComparison]::Ordinal)
[int]$last = $source.IndexOf('class RecurLineProgram : LineProgram', [StringComparison]::Ordinal)
if ($first -lt 0 -or $last -le $first) { throw 'PR source boundaries not found.' }
[string]$tail = [IO.File]::ReadAllText('LayoutCheck.ps1')
[IO.File]::WriteAllText('PR173Layout.ps1', $source.Substring($first, $last - $first) + "`n" + $tail)
