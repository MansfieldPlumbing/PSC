#requires -Version 7.4
# The calls we make ourselves, by name. Nothing of what lies behind them. Measure-DirectML.ps1 loads this file.

# Writes down every call of the graph builder, by name, with sizes, flags and times. It hangs on the binder's Watch.
class CallTrace : NativeWatch {
    [void] Called([IntPtr] $on, [string] $what, [object[]] $values, [object] $answer, [long] $began) { [CallTrace]::Write($on, $what, $values, $answer, $began) }
    static [bool] $On = $false
    static [string] $Doing = 'getting ready'
    static [System.IO.StreamWriter] $File
    static [long] $Start
    static [int] $Number = 0
    static [System.Collections.Generic.Dictionary[IntPtr, string]] $Names = [System.Collections.Generic.Dictionary[IntPtr, string]]::new()
    static [hashtable] $Made = @{}
    # kind of object:slot -> name of the call, and for a call that makes something, its kind and which argument it comes back through
    static [hashtable] $Known = @{
        'Factory:12' = 'EnumAdapters1', 'Adapter', 1; 'Adapter:9' = , 'CheckInterfaceSupport'; 'Adapter:10' = , 'GetDesc1'
        'Device:8' = 'CreateCommandQueue', 'Queue', 2; 'Device:9' = 'CreateCommandAllocator', 'Allocator', 2; 'Device:11' = 'CreateComputePipelineState', 'Pipeline', 2
        'Device:12' = 'CreateCommandList', 'List', 5; 'Device:13' = , 'CheckFeatureSupport'; 'Device:14' = 'CreateDescriptorHeap', 'DescriptorHeap', 2
        'Device:16' = 'CreateRootSignature', 'RootSignature', 4; 'Device:27' = 'CreateCommittedResource', 'Buffer', 6; 'Device:36' = 'CreateFence', 'Fence', 3
        'Device:37' = , 'GetDeviceRemovedReason'; 'Device:39' = 'CreateQueryHeap', 'QueryHeap', 2
        'Queue:10' = , 'ExecuteCommandLists'; 'Queue:14' = , 'Signal'; 'Queue:16' = , 'GetTimestampFrequency'
        'Allocator:8' = , 'Reset'; 'Fence:8' = , 'GetCompletedValue'; 'Fence:9' = , 'SetEventOnCompletion'
        'DescriptorHeap:9' = , 'GetCPUDescriptorHandleForHeapStart'; 'DescriptorHeap:10' = , 'GetGPUDescriptorHandleForHeapStart'
        'Buffer:8' = , 'Map'; 'Buffer:9' = , 'Unmap'; 'Buffer:11' = , 'GetGPUVirtualAddress'
        'List:6' = , 'SetName'; 'List:9' = , 'Close'; 'List:10' = , 'Reset'; 'List:14' = , 'Dispatch'; 'List:15' = , 'CopyBufferRegion'; 'List:25' = , 'SetPipelineState'
        'List:26' = , 'ResourceBarrier'; 'List:28' = , 'SetDescriptorHeaps'; 'List:29' = , 'SetComputeRootSignature'; 'List:35' = , 'SetComputeRoot32BitConstants'
        'List:39' = , 'SetComputeRootShaderResourceView'; 'List:41' = , 'SetComputeRootUnorderedAccessView'; 'List:53' = , 'EndQuery'; 'List:54' = , 'ResolveQueryData'
        'List:57' = , 'BeginEvent'; 'List:58' = , 'EndEvent'
        'DmlDevice:7' = , 'CheckFeatureSupport'; 'DmlDevice:8' = 'CreateOperator', 'Operator', 2; 'DmlDevice:10' = 'CreateOperatorInitializer', 'Initializer', 3
        'DmlDevice:11' = 'CreateCommandRecorder', 'Recorder', 1; 'DmlDevice:12' = 'CreateBindingTable', 'BindingTable', 2; 'DmlDevice:17' = 'CompileGraph', 'Compiled', 3
        'Compiled:6' = , 'SetName'; 'Compiled:8' = , 'GetBindingProperties'; 'Initializer:8' = , 'GetBindingProperties'; 'Recorder:8' = , 'RecordDispatch'
        'BindingTable:8' = , 'BindInputs'; 'BindingTable:9' = , 'BindOutputs'; 'BindingTable:10' = , 'BindTemporaryResource'; 'BindingTable:11' = , 'BindPersistentResource'
        'CreateDXGIFactory1' = 'CreateDXGIFactory1', 'Factory', 1; 'D3D12CreateDevice' = 'D3D12CreateDevice', 'Device', 3; 'DMLCreateDevice' = 'DMLCreateDevice', 'DmlDevice', 3
    }

    static [void] Open([string] $path) {
        [CallTrace]::File = [System.IO.StreamWriter]::new($path, $false)
        [CallTrace]::File.WriteLine('Number,Milliseconds,Microseconds,Doing,On,Call,Arguments,Size,Flags,Result')
        [CallTrace]::Start = [System.Diagnostics.Stopwatch]::GetTimestamp(); [CallTrace]::On = $true
    }
    static [string] Name([IntPtr] $p) { $n = ''; if ($p -eq [IntPtr]::Zero) { return 'none' }; if ([CallTrace]::Names.TryGetValue($p, [ref] $n)) { return $n }; return 'data' }

    static [void] Write([IntPtr] $on, [string] $key, [object[]] $argv, [object] $result, [long] $began) {
        $ended = [System.Diagnostics.Stopwatch]::GetTimestamp(); $freq = [System.Diagnostics.Stopwatch]::Frequency
        $who = if ($on -eq [IntPtr]::Zero) { '' } else { [CallTrace]::Name($on) }
        $kind = $who.Split('#')[0]; $entry = [CallTrace]::Known[$(if ($kind) { "${kind}:$key" } else { $key })]
        $call = if ($entry) { $entry[0] } elseif ($key -eq '2') { 'Release' } else { $kind ? "slot $key" : $key }
        $words = [string[]]@(foreach ($a in $argv) { if ($a -is [IntPtr]) { [CallTrace]::Name($a) } else { "$a" } })
        $size = ''; $flags = ''
        switch ($call) {
            'CreateCommittedResource' { $size = [NativeArena]::R64($argv[2], 16); $flags = "heap $([NativeArena]::R32($argv[0], 0)), resource $([NativeArena]::R32($argv[2], 48))" }
            'CreateDescriptorHeap' { $size = "$([NativeArena]::R32($argv[0], 4)) descriptors" }
            'CreateOperator' { $flags = "operator $([NativeArena]::R32($argv[0], 0))" }
            'CompileGraph' { $flags = "$($argv[1])" }
            'ResourceBarrier' { $flags = [NativeArena]::R32($argv[1], 0) -eq 2 ? 'wait for writes' : "$([CallTrace]::Name([NativeArena]::RP($argv[1], 8))) from state $([NativeArena]::R32($argv[1], 20)) to $([NativeArena]::R32($argv[1], 24))" }
            'CopyBufferRegion' { $size = $argv[4] }
            'GetBindingProperties' { $size = "$([NativeArena]::R32($argv[0], 0)) descriptors, $([NativeArena]::R64($argv[0], 8)) temporary, $([NativeArena]::R64($argv[0], 16)) persistent" }
        }
        if ($entry -and $entry.Count -gt 1 -and ($result -isnot [int] -or $result -ge 0)) {
            $new = [NativeArena]::RP($argv[$entry[2]], 0); $count = [int][CallTrace]::Made[$entry[1]] + 1
            [CallTrace]::Made[$entry[1]] = $count; [CallTrace]::Names[$new] = "$($entry[1])#$count"; $words[$entry[2]] = "new $($entry[1])#$count"
        }
        $answer = if ($result -is [int]) { [NativeArena]::HResultHex($result) } elseif ($result -is [IntPtr]) { '' } else { "$result" }
        $cells = @([string](++[CallTrace]::Number); '{0:F3}' -f (1000.0 * ($began - [CallTrace]::Start) / $freq); '{0:F1}' -f (1000000.0 * ($ended - $began) / $freq)
            [CallTrace]::Doing; $who; $call; ($words -join ' '); $size; $flags; $answer)
        [CallTrace]::File.WriteLine((@($cells | ForEach-Object { '"' + "$_".Replace('"', '""') + '"' }) -join ','))
    }
}

# The classes from here to "Work for the card" are the DirectML runtime out of StableDiffusion.ps1, with its attention and native-call faults fixed.
