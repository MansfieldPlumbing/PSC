#requires -Version 7.4
# Native calls without Add-Type: libraries, COM objects by the number of a method in their table, and memory for descriptions.
# DirectML.ps1 loads this file.

class NativeInterop {
    [System.Runtime.InteropServices.LibraryImport('kernel32.dll', EntryPoint = 'GetCurrentThreadId')]
    static [uint] GetCurrentThreadId() { throw 'native' }

    [System.Runtime.InteropServices.LibraryImport('kernel32.dll', EntryPoint = 'CreateEventW', SetLastError = $true)]
    static [IntPtr] CreateEventW([IntPtr] $lpEventAttributes, [int] $bManualReset, [int] $bInitialState, [IntPtr] $lpName) { throw 'native' }

    [System.Runtime.InteropServices.LibraryImport('kernel32.dll', EntryPoint = 'WaitForSingleObject', SetLastError = $true)]
    static [uint] WaitForSingleObject([IntPtr] $hHandle, [uint] $dwMilliseconds) { throw 'native' }

    [System.Runtime.InteropServices.LibraryImport('kernel32.dll', EntryPoint = 'CloseHandle', SetLastError = $true)]
    static [int] CloseHandle([IntPtr] $hObject) { throw 'native' }

    [System.Runtime.InteropServices.LibraryImport('dxgi.dll', EntryPoint = 'CreateDXGIFactory1')]
    static [int] CreateDXGIFactory1([IntPtr] $riid, [IntPtr] $ppFactory) { throw 'native' }

    [System.Runtime.InteropServices.LibraryImport('d3d12.dll', EntryPoint = 'D3D12CreateDevice')]
    static [int] D3D12CreateDevice([IntPtr] $pAdapter, [int] $MinimumFeatureLevel, [IntPtr] $riid, [IntPtr] $ppDevice) { throw 'native' }

    [System.Runtime.InteropServices.LibraryImport('DirectML.dll', EntryPoint = 'DMLCreateDevice')]
    static [int] DMLCreateDevice([IntPtr] $d3d12Device, [uint] $flags, [IntPtr] $riid, [IntPtr] $ppDevice) { throw 'native' }

    [System.Runtime.InteropServices.UnmanagedCallConv(CallConvs = [Runtime.CompilerServices.CallConvStdcall])]
    static [int] Call_I_P([IntPtr] $fn, [IntPtr] $a) { throw 'native' }

    [System.Runtime.InteropServices.UnmanagedCallConv(CallConvs = [Runtime.CompilerServices.CallConvStdcall])]
    static [uint] Call_U_P([IntPtr] $fn, [IntPtr] $a) { throw 'native' }

    [System.Runtime.InteropServices.UnmanagedCallConv(CallConvs = [Runtime.CompilerServices.CallConvStdcall])]
    static [ulong] Call_UL_P([IntPtr] $fn, [IntPtr] $a) { throw 'native' }

    [System.Runtime.InteropServices.UnmanagedCallConv(CallConvs = [Runtime.CompilerServices.CallConvStdcall])]
    static [void] Call_V_P([IntPtr] $fn, [IntPtr] $a) { throw 'native' }

    [System.Runtime.InteropServices.UnmanagedCallConv(CallConvs = [Runtime.CompilerServices.CallConvStdcall])]
    static [IntPtr] Call_P_PP([IntPtr] $fn, [IntPtr] $a, [IntPtr] $b) { throw 'native' }

    [System.Runtime.InteropServices.UnmanagedCallConv(CallConvs = [Runtime.CompilerServices.CallConvStdcall])]
    static [int] Call_I_PP([IntPtr] $fn, [IntPtr] $a, [IntPtr] $b) { throw 'native' }

    [System.Runtime.InteropServices.UnmanagedCallConv(CallConvs = [Runtime.CompilerServices.CallConvStdcall])]
    static [int] Call_I_UP([IntPtr] $fn, [IntPtr] $a, [uint] $b, [IntPtr] $c) { throw 'native' }

    [System.Runtime.InteropServices.UnmanagedCallConv(CallConvs = [Runtime.CompilerServices.CallConvStdcall])]
    static [int] Call_I_PPP([IntPtr] $fn, [IntPtr] $a, [IntPtr] $b, [IntPtr] $c) { throw 'native' }

    [System.Runtime.InteropServices.UnmanagedCallConv(CallConvs = [Runtime.CompilerServices.CallConvStdcall])]
    static [int] Call_I_PPPP([IntPtr] $fn, [IntPtr] $a, [IntPtr] $b, [IntPtr] $c, [IntPtr] $d) { throw 'native' }

    [System.Runtime.InteropServices.UnmanagedCallConv(CallConvs = [Runtime.CompilerServices.CallConvStdcall])]
    static [int] Call_I_PUPP([IntPtr] $fn, [IntPtr] $a, [IntPtr] $b, [uint] $c, [IntPtr] $d, [IntPtr] $e) { throw 'native' }

    [System.Runtime.InteropServices.UnmanagedCallConv(CallConvs = [Runtime.CompilerServices.CallConvStdcall])]
    static [int] Call_I_UPPP([IntPtr] $fn, [IntPtr] $a, [uint] $b, [IntPtr] $c, [IntPtr] $d, [IntPtr] $e) { throw 'native' }

    [System.Runtime.InteropServices.UnmanagedCallConv(CallConvs = [Runtime.CompilerServices.CallConvStdcall])]
    static [int] Call_I_ULPP([IntPtr] $fn, [IntPtr] $a, [ulong] $b, [uint] $c, [IntPtr] $d, [IntPtr] $e) { throw 'native' }

    [System.Runtime.InteropServices.UnmanagedCallConv(CallConvs = [Runtime.CompilerServices.CallConvStdcall])]
    static [int] Call_I_ULP([IntPtr] $fn, [IntPtr] $a, [ulong] $b, [IntPtr] $c) { throw 'native' }

    [System.Runtime.InteropServices.UnmanagedCallConv(CallConvs = [Runtime.CompilerServices.CallConvStdcall])]
    static [int] Call_I_PUL([IntPtr] $fn, [IntPtr] $a, [IntPtr] $b, [ulong] $c) { throw 'native' }

    [System.Runtime.InteropServices.UnmanagedCallConv(CallConvs = [Runtime.CompilerServices.CallConvStdcall])]
    static [int] Call_I_UUPPPP([IntPtr] $fn, [IntPtr] $a, [uint] $b, [uint] $c, [IntPtr] $d, [IntPtr] $e, [IntPtr] $f, [IntPtr] $g) { throw 'native' }

    [System.Runtime.InteropServices.UnmanagedCallConv(CallConvs = [Runtime.CompilerServices.CallConvStdcall])]
    static [int] Call_I_PUPPPP([IntPtr] $fn, [IntPtr] $a, [IntPtr] $b, [uint] $c, [IntPtr] $d, [int] $e, [IntPtr] $f, [IntPtr] $g, [IntPtr] $h) { throw 'native' }

    [System.Runtime.InteropServices.UnmanagedCallConv(CallConvs = [Runtime.CompilerServices.CallConvStdcall])]
    static [int] Call_I_UPP([IntPtr] $fn, [IntPtr] $a, [uint] $b, [IntPtr] $c, [IntPtr] $d) { throw 'native' }

    [System.Runtime.InteropServices.UnmanagedCallConv(CallConvs = [Runtime.CompilerServices.CallConvStdcall])]
    static [void] Call_V_PP([IntPtr] $fn, [IntPtr] $a, [IntPtr] $b) { throw 'native' }

    [System.Runtime.InteropServices.UnmanagedCallConv(CallConvs = [Runtime.CompilerServices.CallConvStdcall])]
    static [void] Call_V_UP([IntPtr] $fn, [IntPtr] $a, [uint] $b, [IntPtr] $c) { throw 'native' }

    [System.Runtime.InteropServices.UnmanagedCallConv(CallConvs = [Runtime.CompilerServices.CallConvStdcall])]
    static [void] Call_V_PPP([IntPtr] $fn, [IntPtr] $a, [IntPtr] $b, [IntPtr] $c) { throw 'native' }

    [System.Runtime.InteropServices.UnmanagedCallConv(CallConvs = [Runtime.CompilerServices.CallConvStdcall])]
    static [void] Call_V_PPPP([IntPtr] $fn, [IntPtr] $a, [IntPtr] $b, [IntPtr] $c, [IntPtr] $d) { throw 'native' }

    [System.Runtime.InteropServices.UnmanagedCallConv(CallConvs = [Runtime.CompilerServices.CallConvStdcall])]
    static [void] Call_V_PUUP([IntPtr] $fn, [IntPtr] $a, [IntPtr] $b, [ulong] $c, [IntPtr] $d, [ulong] $e, [ulong] $f) { throw 'native' }
}

# Sees every call that goes through the binder, for a trace or a count. Derive from it and put one in Watch. Only calls made as interpreted
# script pass here; a compiled program calls straight through.
class NativeWatch { [void] Called([IntPtr] $on, [string] $what, [object[]] $values, [object] $answer, [long] $began) { } }

# Calls into Windows libraries and COM objects. Compiled by PSC, it uses NativeInterop's declarations. As plain script it makes a delegate
# type for each signature.
class NativeBinder {
    [NativeWatch] $Watch
    hidden [System.Reflection.Emit.ModuleBuilder] $Module
    hidden [System.Collections.Generic.Dictionary[string, Type]] $DelegateTypes = [System.Collections.Generic.Dictionary[string, Type]]::new()
    hidden [System.Collections.Generic.Dictionary[string, Delegate]] $Calls = [System.Collections.Generic.Dictionary[string, Delegate]]::new()
    hidden [System.Collections.Generic.Dictionary[string, IntPtr]] $Libraries = [System.Collections.Generic.Dictionary[string, IntPtr]]::new([StringComparer]::OrdinalIgnoreCase)
    [bool] $IsCompiled = $false

    NativeBinder() {
        $compiled = $false
        try {
            $null = [NativeInterop]::GetCurrentThreadId()
            $compiled = $true
        } catch {
            $compiled = $false
        }
        $this.IsCompiled = $compiled
        if (-not $compiled) {
            $asm = [System.Reflection.Emit.AssemblyBuilder]::DefineDynamicAssembly(
                [System.Reflection.AssemblyName]::new('NativeBinder.' + [Guid]::NewGuid().ToString('N')),
                [System.Reflection.Emit.AssemblyBuilderAccess]::Run)
            $this.Module = $asm.DefineDynamicModule('Native')
        }
    }

    [IntPtr] LoadLib([string] $name) {
        if (-not $this.Libraries.ContainsKey($name)) {
            $this.Libraries[$name] = [System.Runtime.InteropServices.NativeLibrary]::Load($name)
        }
        return $this.Libraries[$name]
    }

    [IntPtr] GetExport([string] $lib, [string] $name) {
        return [System.Runtime.InteropServices.NativeLibrary]::GetExport($this.LoadLib($lib), $name)
    }

    [Delegate] GetCall([IntPtr] $addr, [Type] $ret, [Type[]] $paramTypes) {
        if ($addr -eq [IntPtr]::Zero) { throw 'Null native address.' }
        $sb = [System.Text.StringBuilder]::new()
        $null = $sb.Append($ret.FullName).Append(':')
        for ($i = 0; $i -lt $paramTypes.Length; $i++) {
            if ($i -gt 0) { $null = $sb.Append(',') }
            $null = $sb.Append($paramTypes[$i].FullName)
        }
        $sig = $sb.ToString()
        if (-not $this.DelegateTypes.ContainsKey($sig)) {
            $tb = $this.Module.DefineType('Call_' + [Guid]::NewGuid().ToString('N'), 'Class,Public,Sealed', [MulticastDelegate])
            $ctor = $tb.DefineConstructor('Public,HideBySig,RTSpecialName', [System.Reflection.CallingConventions]::Standard, [Type[]]@([object], [IntPtr]))
            $ctor.SetImplementationFlags('Runtime,Managed')
            $inv = $tb.DefineMethod('Invoke', 'Public,HideBySig,NewSlot,Virtual', $ret, $paramTypes)
            $inv.SetImplementationFlags('Runtime,Managed')
            $attr = [System.Reflection.Emit.CustomAttributeBuilder]::new(
                [System.Runtime.InteropServices.UnmanagedFunctionPointerAttribute].GetConstructor([Type[]]@([System.Runtime.InteropServices.CallingConvention])),
                [object[]]@([System.Runtime.InteropServices.CallingConvention]::StdCall))
            $tb.SetCustomAttribute($attr)
            $this.DelegateTypes[$sig] = $tb.CreateType()
        }
        $key = $addr.ToInt64().ToString() + ':' + $sig
        if (-not $this.Calls.ContainsKey($key)) {
            $this.Calls[$key] = [System.Runtime.InteropServices.Marshal]::GetDelegateForFunctionPointer($addr, $this.DelegateTypes[$sig])
        }
        return $this.Calls[$key]
    }

    static [IntPtr] VtableSlot([IntPtr] $obj, [int] $slot) {
        if ($obj -eq [IntPtr]::Zero) { throw 'Null COM pointer.' }
        $vt = [System.Runtime.InteropServices.Marshal]::ReadIntPtr($obj)
        return [System.Runtime.InteropServices.Marshal]::ReadIntPtr($vt, $slot * [IntPtr]::Size)
    }

    [object] CallExport([string] $lib, [string] $name, [Type] $ret, [Type[]] $types, [object[]] $argv) {
        $d = $this.GetCall($this.GetExport($lib, $name), $ret, $types)
        if (-not $this.Watch) { return $d.DynamicInvoke($argv) }
        $began = [System.Diagnostics.Stopwatch]::GetTimestamp(); $answer = $d.DynamicInvoke($argv)
        $this.Watch.Called([IntPtr]::Zero, $name, $argv, $answer, $began); return $answer
    }

    [object] CallCom([IntPtr] $obj, [int] $slot, [Type] $ret, [Type[]] $types, [object[]] $argv) {
        $fullTypes = [Type[]]::new(1 + $types.Length)
        $fullTypes[0] = [IntPtr]
        for ($i = 0; $i -lt $types.Length; $i++) { $fullTypes[$i + 1] = $types[$i] }
        $d = $this.GetCall([NativeBinder]::VtableSlot($obj, $slot), $ret, $fullTypes)
        $fullArgs = [object[]]::new(1 + $argv.Length)
        $fullArgs[0] = $obj
        for ($i = 0; $i -lt $argv.Length; $i++) { $fullArgs[$i + 1] = $argv[$i] }
        if (-not $this.Watch) { return $d.DynamicInvoke($fullArgs) }
        $began = [System.Diagnostics.Stopwatch]::GetTimestamp(); $answer = $d.DynamicInvoke($fullArgs)
        $this.Watch.Called($obj, [string]$slot, $argv, $answer, $began); return $answer
    }

    [int] CreateDXGIFactory1([IntPtr] $riid, [IntPtr] $ppFactory) {
        if ($this.IsCompiled) { return [NativeInterop]::CreateDXGIFactory1($riid, $ppFactory) }
        return [int]$this.CallExport('dxgi.dll', 'CreateDXGIFactory1', [int], [Type[]]@([IntPtr], [IntPtr]), [object[]]@($riid, $ppFactory))
    }

    [int] D3D12CreateDevice([IntPtr] $adapter, [int] $level, [IntPtr] $riid, [IntPtr] $ppDevice) {
        if ($this.IsCompiled) { return [NativeInterop]::D3D12CreateDevice($adapter, $level, $riid, $ppDevice) }
        return [int]$this.CallExport('d3d12.dll', 'D3D12CreateDevice', [int], [Type[]]@([IntPtr], [int], [IntPtr], [IntPtr]), [object[]]@($adapter, $level, $riid, $ppDevice))
    }

    [int] DMLCreateDevice([IntPtr] $d3d, [uint] $flags, [IntPtr] $riid, [IntPtr] $ppDevice) {
        if ($this.IsCompiled) { return [NativeInterop]::DMLCreateDevice($d3d, $flags, $riid, $ppDevice) }
        return [int]$this.CallExport('DirectML.dll', 'DMLCreateDevice', [int], [Type[]]@([IntPtr], [uint], [IntPtr], [IntPtr]), [object[]]@($d3d, $flags, $riid, $ppDevice))
    }

    [IntPtr] CreateEventW([IntPtr] $attr, [int] $manual, [int] $init, [IntPtr] $name) {
        if ($this.IsCompiled) { return [NativeInterop]::CreateEventW($attr, $manual, $init, $name) }
        return [IntPtr]$this.CallExport('kernel32.dll', 'CreateEventW', [IntPtr], [Type[]]@([IntPtr], [int], [int], [IntPtr]), [object[]]@($attr, $manual, $init, $name))
    }

    [uint] WaitForSingleObject([IntPtr] $h, [uint] $ms) {
        if ($this.IsCompiled) { return [NativeInterop]::WaitForSingleObject($h, $ms) }
        return [uint]$this.CallExport('kernel32.dll', 'WaitForSingleObject', [uint], [Type[]]@([IntPtr], [uint]), [object[]]@($h, $ms))
    }

    [int] CloseHandle([IntPtr] $h) {
        if ($this.IsCompiled) { return [NativeInterop]::CloseHandle($h) }
        return [int]$this.CallExport('kernel32.dll', 'CloseHandle', [int], [Type[]]@([IntPtr]), [object[]]@($h))
    }

    [uint] ReleaseCom([IntPtr] $obj) {
        if ($obj -eq [IntPtr]::Zero) { return 0 }
        if ($this.IsCompiled) { return [NativeInterop]::Call_U_P([NativeBinder]::VtableSlot($obj, 2), $obj) }
        return [uint]$this.CallCom($obj, 2, [uint], [Type[]]@(), [object[]]@())
    }

    [void] Dispose() {
        foreach ($lib in $this.Libraries.Values) {
            if ($lib -ne [IntPtr]::Zero) { [System.Runtime.InteropServices.NativeLibrary]::Free($lib) }
        }
        $this.Libraries.Clear()
        $this.Calls.Clear()
        $this.DelegateTypes.Clear()
    }
}

# Memory for descriptions that DirectX reads. Everything it gave out is freed at once, by Dispose.
class NativeArena {
    [System.Collections.Generic.List[IntPtr]] $Blocks = [System.Collections.Generic.List[IntPtr]]::new()

    [IntPtr] Alloc([int] $bytes) {
        $sz = [Math]::Max(1, $bytes)
        $p = [System.Runtime.InteropServices.Marshal]::AllocHGlobal($sz)
        [System.Runtime.InteropServices.Marshal]::Copy([byte[]]::new($sz), 0, $p, $sz)
        $this.Blocks.Add($p)
        return $p
    }

    [IntPtr] Guid([string] $g) {
        $p = $this.Alloc(16)
        [System.Runtime.InteropServices.Marshal]::Copy(([Guid]$g).ToByteArray(), 0, $p, 16)
        return $p
    }

    [IntPtr] UInt32Array([uint[]] $vals) {
        $p = $this.Alloc($vals.Length * 4)
        for ($i = 0; $i -lt $vals.Length; $i++) { [NativeArena]::W32($p, $i * 4, $vals[$i]) }
        return $p
    }

    static [void] W32([IntPtr] $p, [int] $off, [uint] $v) {
        [System.Runtime.InteropServices.Marshal]::WriteInt32($p, $off, [BitConverter]::ToInt32([BitConverter]::GetBytes($v), 0))
    }

    static [void] WI32([IntPtr] $p, [int] $off, [int] $v) {
        [System.Runtime.InteropServices.Marshal]::WriteInt32($p, $off, $v)
    }

    static [void] W64([IntPtr] $p, [int] $off, [ulong] $v) {
        [System.Runtime.InteropServices.Marshal]::WriteInt64($p, $off, [BitConverter]::ToInt64([BitConverter]::GetBytes($v), 0))
    }

    static [void] WP([IntPtr] $p, [int] $off, [IntPtr] $v) {
        [System.Runtime.InteropServices.Marshal]::WriteIntPtr($p, $off, $v)
    }

    static [void] WF32([IntPtr] $p, [int] $off, [float] $v) {
        [System.Runtime.InteropServices.Marshal]::WriteInt32($p, $off, [BitConverter]::ToInt32([BitConverter]::GetBytes($v), 0))
    }

    static [uint] R32([IntPtr] $p, [int] $off) {
        return [BitConverter]::ToUInt32([BitConverter]::GetBytes([System.Runtime.InteropServices.Marshal]::ReadInt32($p, $off)), 0)
    }

    static [ulong] R64([IntPtr] $p, [int] $off) {
        return [BitConverter]::ToUInt64([BitConverter]::GetBytes([System.Runtime.InteropServices.Marshal]::ReadInt64($p, $off)), 0)
    }

    static [IntPtr] RP([IntPtr] $p, [int] $off) {
        return [System.Runtime.InteropServices.Marshal]::ReadIntPtr($p, $off)
    }

    static [string] HResultHex([int] $hr) {
        return '0x{0:X8}' -f [BitConverter]::ToUInt32([BitConverter]::GetBytes($hr), 0)
    }

    static [void] CheckHr([int] $hr, [string] $op) {
        if ($hr -lt 0) { throw "$op failed: $([NativeArena]::HResultHex($hr))" }
    }

    static [ulong] Align4([ulong] $v) {
        return [ulong]($v + ((4 - ($v % 4)) % 4))
    }

    static [ulong] Align256([ulong] $v) {
        return [ulong]($v + ((256 - ($v % 256)) % 256))
    }

    [void] Dispose() {
        for ($i = $this.Blocks.Count - 1; $i -ge 0; $i--) {
            $p = $this.Blocks[$i]
            if ($p -ne [IntPtr]::Zero) { [System.Runtime.InteropServices.Marshal]::FreeHGlobal($p) }
        }
        $this.Blocks.Clear()
    }
}
