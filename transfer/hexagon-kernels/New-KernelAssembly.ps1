#requires -Version 7.4
<#
.SYNOPSIS
Compiles the kernels of this folder into one assembly with PSC, and gives its path (New-TypedAssembly.ps1).
.DESCRIPTION
Matrix.ps1 isn't in it yet: its tables of three dimensions don't compile. Ends.ps1 isn't either; it compiles on its own.
-FacultyDirectory has NativeEncoding, ElfEncoding, Hexagon and HexagonExecution as PSC built them (-Mode BuildFaculty).
.EXAMPLE
$file = ./transfer/hexagon-kernels/New-KernelAssembly.ps1 -Psc ./PSC.ps1 -FacultyDirectory ../faculties -OutputDirectory ../build
#>
param([Parameter(Mandatory)][string]$Psc, [Parameter(Mandatory)][string]$FacultyDirectory, [Parameter(Mandatory)][string]$OutputDirectory,
    # one a line, so that two branches that each add a file merge
    [string[]]$Parts = @(
        'Kernels'
        'Layouts'
        'Norms'
        'Rows'
        'PlainRows'
        'Folds'
        'OneRow'
        'Heads'
        'Pairs'
        'Unpack'
        'Sums'
        'Short'
        'Halves'
        'Loops'
        'Turns'
        'Tight'
        'Taps'
        'Pictures'
        'Attend'
        'Floats'
        'Recurrence'
        'Recur'
        'Strips'
        'RowTiles'
        'Ends'
    ))
& "$PSScriptRoot/New-TypedAssembly.ps1" -Psc $Psc -Name HexagonKernels -Source ($Parts | ForEach-Object { "$PSScriptRoot/$_.ps1" }) -Reference ('NativeEncoding', 'ElfEncoding', 'Hexagon', 'HexagonExecution' | ForEach-Object { Join-Path $FacultyDirectory "$_.dll" }) -OutputDirectory $OutputDirectory
