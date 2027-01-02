#requires -Version 7.4
[CmdletBinding()]
param()
$ErrorActionPreference='Stop'
$source=Join-Path (Split-Path -Parent $PSScriptRoot) 'PSC.ps1'
$temporary=[IO.Directory]::CreateTempSubdirectory('psc-code-range-test-')
try{
    $build=& $source -Mode BuildFaculty -Faculty NativeEncoding -RuntimeDirectory $temporary.FullName
    $artifact=Join-Path $temporary.FullName 'NativeEncoding.dll'
    if((Get-FileHash -LiteralPath $artifact).Hash -cne $build.SHA256){throw 'Native encoding identity differs'}
    $assembly=[Reflection.Assembly]::Load([IO.File]::ReadAllBytes($artifact))
    $instruction=$assembly.GetType('PscNativeInstruction',$true)
    $encoding=$assembly.GetType('PscNativeEncoding',$true)

    function Write-CodeRangeFixture([string]$path){
        # PSC encodes the instructions. The surrounding COFF is test data.
        $code=[Collections.Generic.List[byte]]::new()
        $step=$instruction::Create('sub-rsp');$step.Imm=40;$code.AddRange($encoding::X64($step,0))
        $prologue=$code.Count
        $step=$instruction::Create('add-rsp');$step.Imm=40;$code.AddRange($encoding::X64($step,0))
        $step=$instruction::Create('ret');$code.AddRange($encoding::X64($step,0))
        $entryLength=$code.Count
        $step=$instruction::Create('movimm32');$step.Dst=0;$step.Imm=7;$code.AddRange($encoding::X64($step,0))
        $step=$instruction::Create('ret');$code.AddRange($encoding::X64($step,0))
        $raw=140
        $xdata=$raw+$code.Count;$pdata=$xdata+8;$rel=$pdata+12
        $symbols=$rel+30
        $stream=[IO.File]::Open($path,[IO.FileMode]::CreateNew)
        $writer=[IO.BinaryWriter]::new($stream)
        try{
            $writer.Write([uint16]0x8664);$writer.Write([uint16]3);$writer.Write([uint32]0)
            $writer.Write([uint32]$symbols);$writer.Write([uint32]3)
            $writer.Write([uint16]0);$writer.Write([uint16]0)
            $sections=[Collections.Generic.List[object]]::new()
            $sections.Add([object[]]@('.text',$code.Count,$raw,0,0x60500020))
            $sections.Add([object[]]@('.xdata',8,$xdata,0,0x40300040))
            $sections.Add([object[]]@('.pdata',12,$pdata,$rel,0x40300040))
            foreach($section in $sections){
                $name=[byte[]]::new(8);[Text.Encoding]::ASCII.GetBytes($section[0]).CopyTo($name,0)
                $writer.Write($name);$writer.Write([uint32]0);$writer.Write([uint32]0)
                $writer.Write([uint32]$section[1]);$writer.Write([uint32]$section[2]);$writer.Write([uint32]$section[3])
                $writer.Write([uint32]0);$writer.Write([uint16]$(if($section[0] -eq '.pdata'){3}else{0}))
                $writer.Write([uint16]0);$writer.Write([uint32]$section[4])
            }
            $writer.Write($code.ToArray())
            $writer.Write([byte[]]@(1,$prologue,1,0,$prologue,0x42,0,0))
            $writer.Write([uint32]0);$writer.Write([uint32]$entryLength);$writer.Write([uint32]0)
            foreach($item in @(@(0,0),@(4,0),@(8,1))){
                $writer.Write([uint32]$item[0]);$writer.Write([uint32]$item[1]);$writer.Write([uint16]3)
            }
            $entries=[Collections.Generic.List[object]]::new()
            $entries.Add([object[]]@('Entry',0,1));$entries.Add([object[]]@('Unwind',0,2))
            $entries.Add([object[]]@('Leaf',$entryLength,1))
            foreach($entry in $entries){
                $name=[byte[]]::new(8);[Text.Encoding]::ASCII.GetBytes($entry[0]).CopyTo($name,0)
                $writer.Write($name);$writer.Write([uint32]$entry[1]);$writer.Write([int16]$entry[2])
                $writer.Write([uint16]$(if($entry[0] -eq 'Unwind'){0}else{0x20}));$writer.Write([byte]2);$writer.Write([byte]0)
            }
            $writer.Write([uint32]4)
        }finally{$writer.Dispose();$stream.Dispose()}
    }

    $entryObject=Join-Path $temporary.FullName 'entry.obj'
    Write-CodeRangeFixture $entryObject
    $path=Join-Path $temporary.FullName 'linked.exe'
    $receipt=& $source -Mode Link -LinkInput @($entryObject) -EntrySymbol Entry -OutputPath $path
    if($receipt.Sha256 -cne (Get-FileHash -LiteralPath $path).Hash){throw 'Image digest differs'}
    $entry=@($receipt.CodeSymbols | Where-Object Name -CEQ 'Entry')
    $leaf=@($receipt.CodeSymbols | Where-Object Name -CEQ 'Leaf')
    if($entry.Count -ne 1 -or $leaf.Count -ne 1 -or !$entry[0].HasUnwindRange -or $leaf[0].HasUnwindRange -or
        $entry[0].EndRva -le $entry[0].Rva+1 -or $leaf[0].EndRva -ne $leaf[0].Rva+1){
        throw "Code symbol ranges differ: $($receipt.CodeSymbols | Select-Object Name,Rva,EndRva,HasUnwindRange | ConvertTo-Json -Compress)"
    }
    $at=$receipt.ResolveCode($path,($entry[0].Rva+1))
    if($null -eq $at -or $at.Symbol.Name -cne 'Entry' -or $at.Offset -ne 1){throw 'Unwind range resolution differs'}
    $end=$receipt.ResolveCode($path,($entry[0].EndRva-1))
    if($null -eq $end -or $end.Symbol.Name -cne 'Entry'){throw 'Unwind range end differs'}
    $outside=$receipt.ResolveCode($path,$entry[0].EndRva)
    if($null -ne $outside -and $outside.Symbol.Name -ceq 'Entry'){throw 'Unwind range is not half-open'}
    $exact=$receipt.ResolveCode($path,$leaf[0].Rva)
    $past=$receipt.ResolveCode($path,($leaf[0].Rva+1))
    if($null -eq $exact -or $exact.Symbol.Name -cne 'Leaf' -or $exact.Offset -ne 0 -or
        ($null -ne $past -and $past.Symbol.Name -ceq 'Leaf')){throw 'Leaf resolution differs'}
    $wrong=Join-Path $temporary.FullName 'different.bin';[IO.File]::WriteAllBytes($wrong,[byte[]]@(0))
    $refused=$false
    try{$null=$receipt.ResolveCode($wrong,$entry[0].Rva)}catch{if($_.ToString() -notlike '*Image identity differs*'){throw};$refused=$true}
    if(!$refused){throw 'A different image was admitted'}
    $refused=$false
    try{$null=$receipt.ResolveCode($path,-1L)}catch{$refused=$true}
    if(!$refused){throw 'A negative RVA was admitted'}
    'PASS linked unwind ranges, exact leaf entries, image identity and invalid RVA'
}finally{
    foreach($file in $temporary.GetFiles()){[IO.File]::Delete($file.FullName)}
    $temporary.Delete()
}
