# PowerShell is the only source language here. This fails when a staged or committed file is C# or Python, or hands C# to a
# compiler, or runs Python. Stage your files and run it from the checkout before every commit: once pushed, a file is public.
# PSC.ps1 is left out: Guard already refuses C# compiled at run time there, and the Guard check compares it with main.
$ErrorActionPreference = 'Stop'
$root = [IO.Path]::GetFullPath([IO.Path]::Combine($PSScriptRoot, '..', '..'))
# What is already there, with the number of lines. The numbers only go down: the C# in these two makes the .NET assemblies
# that PSC's import is tested on and the program that .github/compare measures against.
$allowed = @{ '.github/workflows/verify.yml' = 57; '.github/compare/compare.sh' = 1 }
$failures = [Collections.Generic.List[string]]::new()

# A tracked file that .gitignore excludes was forced in. The ! lines in .gitignore are the allow list.
foreach ($file in git -C $root -c core.quotepath=false -c core.ignorecase=true ls-files --cached --ignored --exclude-per-directory=.gitignore) { $failures.Add("$file is kept out by .gitignore") }
if ($LASTEXITCODE) { throw 'git ls-files failed.' }

# The words are joined here so that this file does not find itself.
$add = 'Add-' + 'Type '; $cs = '.' + 'cs'; $py = 'pyt' + 'hon'; $pip = 'pip ' + 'install'
$scripts = @('*.ps1', '*.psm1', '*.psd1', ':!PSC.ps1'); $steps = @('*.yml', '*.yaml', '*.sh', '*.cmd', '*.bat')
$csharp = @(('-Type' + 'Def'), ('-Member' + 'Def'), ($add + '@'), ($add + '$'), ($add + "'"), ($add + '"'), ('CSharp' + 'Comp'), ('CSharp' + 'Code'), ('CSharp' + 'Syntax'),
    ('setup-' + 'dotnet'), ('dotnet ' + 'build'), ('dotnet ' + 'run'), ('dotnet ' + 'publish'), ($cs + "'"), ($cs + '"'), ($cs + ' '))
foreach ($search in @(
        @{ Name = 'C#'; Words = $csharp; Files = $scripts + $steps }
        @{ Name = 'Python'; Words = @($py, $pip); Files = $steps }
        @{ Name = 'Python'; Words = @("& $py", "${py}3", "$py -", "$py.exe", $pip); Files = $scripts })) {
    $words = foreach ($word in $search.Words) { '-e'; $word }
    $found = @(git -C $root -c core.quotepath=false grep --cached -I -i -c -F @words -- @($search.Files))
    if ($LASTEXITCODE -gt 1) { throw 'git grep failed.' }
    $global:LASTEXITCODE = 0  # 1 is git grep finding nothing; a caller would read it as a failure
    foreach ($line in $found) {
        $cut = $line.LastIndexOf(':'); $file = $line.Substring(0, $cut); $count = [int]$line.Substring($cut + 1)
        $limit = if ($search.Name -ceq 'C#') { [int]$allowed[$file] } else { 0 }
        if ($count -gt $limit) { $failures.Add("$file holds $($search.Name) on $count lines, $limit allowed") }
    }
}
if ($failures.Count) { throw ('C# and Python stay out of this repository: ' + ($failures -join '; ')) }
'No C# or Python beyond what is listed.'
