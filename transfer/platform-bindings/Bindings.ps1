#requires -Version 7.4
# One capability, one row, and the calls that realize it on each platform, from window calls down to GPU and Hexagon kernels.
#   . transfer/platform-bindings/Bindings.ps1
#   $table = [BindingTable]::Open("$PWD/transfer/platform-bindings")
#   $table.Find('Clipboard.Read').On['Windows']
#   $table.Declare('Clipboard', 'Windows', @('Clipboard.Read','Clipboard.Write'))     # a class for PSC to compile
# PlatformBindings.psd1 is Subsystem's own table, byte for byte. Compute.psd1 adds rows in the same shape. signatures.csv has the types.

# What a compiler has to know about a call beyond its name.
class CallSignature { [string]$Call; [string]$Library; [string]$Entry; [string]$Slot; [string]$Return; [string]$Parameters; [string]$LastError; [string]$Descriptor; [string]$Static; [string]$From }
class BindingCall {
    [string]$Name          # as the table spells it, without '+'
    [string]$Kind          # dll, com, winrt, ndk, jni, java, posix, cdsp, vulkan, portal, xkb, wayland or dml
    [bool]$New             # '+': PowerPad does not import it yet, or on Linux nothing here uses it
    [CallSignature]$Signature
    static [BindingCall] Read([string]$Text){
        $one=[BindingCall]::new(); $one.New=$Text.StartsWith('+'); $one.Name=$Text.TrimStart('+'); [int]$bang=$one.Name.IndexOf('!'); [int]$colon=$one.Name.IndexOf(':')
        $one.Kind=if($bang -ge 0){ $one.Name.IndexOf('::') -ge 0 ? 'com' : 'dll' }elseif($colon -ge 0){ $one.Name.Substring(0,$colon) }else{ 'wayland' }
        return $one
    }
    [string] ToString(){ return $this.Name }
}
class Capability {
    [string]$Name; [string]$Area; [string]$Why
    [Collections.Generic.Dictionary[string,BindingCall[]]]$On=[Collections.Generic.Dictionary[string,BindingCall[]]]::new([StringComparer]::OrdinalIgnoreCase)
    [string] ToString(){ return $this.Name }
}
# What a tensor capability becomes on a chip, from ../directml-map: one lowering that takes its operator alone, or a group of calls with it in.
class TensorWay { [string]$Lowering; [string]$Takes; [string]$When; [string]$Status; [string[]]$Kernels }
class PlatformCount { [string]$Platform; [int]$Capabilities; [int]$Bound; [int]$Calls; [int]$New; [int]$WithSignature }

class BindingTable {
    [Capability[]]$Capabilities
    hidden [Collections.Generic.Dictionary[string,Capability]]$ByName=[Collections.Generic.Dictionary[string,Capability]]::new([StringComparer]::OrdinalIgnoreCase)
    hidden [Collections.Generic.Dictionary[string,CallSignature]]$Signatures=[Collections.Generic.Dictionary[string,CallSignature]]::new([StringComparer]::OrdinalIgnoreCase)

    static [BindingTable] Open([string]$Folder){
        $table=[BindingTable]::new(); $all=[Collections.Generic.List[Capability]]::new()
        foreach($one in [CallSignature[]]@(Import-Csv -LiteralPath (Join-Path $Folder 'signatures.csv'))){ $table.Signatures.Add($one.Call,$one) }
        foreach($file in 'PlatformBindings.psd1','Compute.psd1'){
            foreach($row in (Import-PowerShellDataFile -LiteralPath (Join-Path $Folder $file)).Bindings){
                $c=[Capability]::new(); $c.Name=$row.Name; $c.Area=$row.Area; $c.Why=$row['Why']
                foreach($key in $row.Keys){
                    if($key -in 'Name','Area','Why'){ continue }
                    $calls=[Collections.Generic.List[BindingCall]]::new()
                    foreach($text in $row[$key]){ $call=[BindingCall]::Read($text); $found=$null; if($table.Signatures.TryGetValue($call.Name,[ref]$found)){ $call.Signature=$found }; $calls.Add($call) }
                    $c.On[$key]=$calls.ToArray()
                }
                $table.ByName.Add($c.Name,$c); $all.Add($c)
            }
        }
        $table.Capabilities=$all.ToArray(); return $table
    }
    [Capability] Find([string]$Name){ $one=$null; if(!$this.ByName.TryGetValue($Name,[ref]$one)){ throw [Collections.Generic.KeyNotFoundException]::new("No capability is called '$Name'.") }; return $one }
    # The distinct calls of a platform, in the table's order.
    [BindingCall[]] Calls([string]$Platform){
        $seen=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase); $all=[Collections.Generic.List[BindingCall]]::new()
        foreach($c in $this.Capabilities){ if($c.On.ContainsKey($Platform)){ foreach($call in $c.On[$Platform]){ if($seen.Add($call.Name)){ $all.Add($call) } } } }
        return $all.ToArray()
    }
    # Bound: every call of the capability has what a compiler needs.
    [PlatformCount] Count([string]$Platform){
        $n=[PlatformCount]::new(); $n.Platform=$Platform
        foreach($c in $this.Capabilities){ if($c.On.ContainsKey($Platform)){ $n.Capabilities++; if(!@($c.On[$Platform] | Where-Object { !$_.Signature }).Count){ $n.Bound++ } } }
        foreach($call in $this.Calls($Platform)){ $n.Calls++; if($call.New){ $n.New++ }; if($call.Signature){ $n.WithSignature++ } }
        return $n
    }
    # Capabilities that a platform can't be compiled for yet, each with the calls that lack a signature.
    [Capability[]] Unbound([string]$Platform){ return [Capability[]]@($this.Capabilities | Where-Object { $_.On.ContainsKey($Platform) -and @($_.On[$Platform] | Where-Object { !$_.Signature }).Count }) }

    # The source of a class with one static method for each call of these capabilities, for PSC -Mode Compile. An export gets LibraryImport. A COM method gets
    # the calling convention alone: its first argument is the method's address, read from the object's table at the slot in signatures.csv, its second the object.
    [string] Declare([string]$Class,[string]$Platform,[string[]]$Names){
        $text=[Text.StringBuilder]::new(); $null=$text.AppendLine("class $Class {"); $seen=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        foreach($name in $Names){
            $c=$this.Find($name); if(!$c.On.ContainsKey($Platform)){ throw [ArgumentException]::new("$name names no $Platform call.") }
            foreach($call in $c.On[$Platform]){
                if(!$seen.Add($call.Name)){ continue }
                $s=$call.Signature; if(!$s -or !$s.Return){ throw [NotSupportedException]::new("$name needs $($call.Name), and signatures.csv has no types for it.") }
                $given=[Collections.Generic.List[string]]::new(); $method=$s.Entry
                if($s.Slot){
                    $method=$call.Name.Substring($call.Name.IndexOf('::')+2); $given.Add('[IntPtr]$Method'); $given.Add('[IntPtr]$Object')
                    $null=$text.AppendLine('    [System.Runtime.InteropServices.UnmanagedCallConv(CallConvs = [System.Runtime.CompilerServices.CallConvStdcall])]')
                }else{ $null=$text.AppendLine("    [System.Runtime.InteropServices.LibraryImport('$($s.Library)'$($s.LastError ? ', SetLastError = $true' : ''))]") }
                foreach($one in $s.Parameters.Split(', ',[StringSplitOptions]::RemoveEmptyEntries)){ $pair=$one.Split(' '); $given.Add("[$($pair[0])]`$$($pair[1])") }
                $null=$text.AppendLine("    static [$($s.Return)] $method($($given -join ', ')) { throw 'native' }")
            }
        }
        return $text.AppendLine('}').ToString()
    }
    # What a tensor capability can become on a target of ../directml-map. Map is a [DmlMap]; which of the ways a call takes depends on its shapes, and Map.Plan decides that.
    [TensorWay[]] Ways([object]$Map,[string]$Name,[string]$Target){
        $c=$this.Find($Name); if(!$c.On.ContainsKey('DirectML')){ throw [ArgumentException]::new("$Name is not a tensor capability.") }
        [string]$operator='DML_OPERATOR_'+$c.On['DirectML'][0].Name.Substring(4); [int]$code=-1; foreach($one in $Map.Operators.Values){ if($one.Name -ceq $operator){ $code=$one.Op } }; if($code -lt 0){ throw [IO.InvalidDataException]::new("DirectML has no $operator.") }
        $chip=$Map.Target($Target); $ways=[Collections.Generic.List[TensorWay]]::new()
        foreach($way in $Map.Lowerings){
            if($way.Family -ne $chip.Family){ continue }
            if($way.Op -ge 0 ? $way.Op -ne $code : @($Map.Patterns[$way.Takes] | Where-Object { $_.Op -eq $code }).Count -eq 0){ continue }
            $one=[TensorWay]::new(); $one.Lowering=$way.Lowering; $one.Takes=$way.Takes; $one.When=$way.When; [int]$worst=0; $kernels=[Collections.Generic.List[string]]::new(); $one.Status='Free'
            if($Map.Steps.ContainsKey($way.Lowering)){ foreach($step in $Map.Steps[$way.Lowering]){ $kernel=$Map.Kernel($step.Kernel,$chip); $kernels.Add($step.Kernel); if([int]$kernel.Status -gt $worst){ $worst=[int]$kernel.Status; $one.Status="$($kernel.Status)" } } }
            $one.Kernels=$kernels.ToArray(); $ways.Add($one)
        }
        return $ways.ToArray()
    }
}
