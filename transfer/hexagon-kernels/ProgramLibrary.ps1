# From a program (StepProgram.ps1) to a phone library: the phone wrapper in front, the routines in packets behind, the threads' starts and the matrix unit's weight word filled in. PSC compiles it on its Hexagon faculties and PhoneWrapper.dll.
class ProgramLibrary {
    # $weightByte: how the unit takes the weights, 0xE2 as 2 bits, 0xF1 as bytes with a sign and a size
    static [PhoneLibrary] Make([StepProgram]$program, [string]$name, [long]$inputBytes, [long]$weightBytes, [long]$outputBytes, [long]$vtcmBytes, [int]$weightByte) { return [ProgramLibrary]::Make($program, $name, $inputBytes, $weightBytes, $outputBytes, $vtcmBytes, $weightByte, 63) }
    # $groups: the packer's sets of rules for the parts of mode Group; 31 leaves out the one for steps that move lanes, as the recurrent layers' first libraries were packed. Parts of mode Lanes always have it
    static [PhoneLibrary] Make([StepProgram]$program, [string]$name, [long]$inputBytes, [long]$weightBytes, [long]$outputBytes, [long]$vtcmBytes, [int]$weightByte, [int]$groups) {
        [HexagonCatalog]$catalog = [HexagonCatalog]::V73(); [hashtable[]]$job = $program.K.Steps.ToArray(); [hashtable[]]$front = [PhoneWrapper]::Front($catalog, $job, $inputBytes, $weightBytes, 4096L, $outputBytes, $vtcmBytes); if ($program.Highest) { [PhoneWrapper]::Highest($front) }
        # as PSC's own kernel test packs them
        [Collections.Generic.List[HexagonStep]]$tail = [Collections.Generic.List[HexagonStep]]::new()
        foreach ($part in $program.Parts) {
            [hashtable[]]$steps = [hashtable[]]$part.Steps; [HexagonStep[]]$list = [HexagonStep]::FromTables($catalog, $steps)
            if ([string]$part.Mode -cne 'Plain') { $list = [HexagonPackets]::Group($catalog, $list, [HexagonPacketOptions]::Create(4, ([string]$part.Mode -ceq 'Lanes' ? 63 : $groups), $true)) }; $tail.AddRange($list)
        }
        [int[]]$at = [int[]]::new($program.Wired.Count); [string[]]$to = [string[]]::new($program.Wired.Count); for ([int]$n = 0; $n -lt $at.Length; $n++) { $at[$n] = [int]$program.Wired[$n].At; $to[$n] = [string]$program.Wired[$n].To }
        return [PhoneLibrary]::Create($catalog, $name, $front, $job, $tail.ToArray(), $at, $to, $program.Multiplies, $weightByte)
    }
}
