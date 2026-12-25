#requires -Version 7.4
# Runs the plans of Kernels.ps1 on a chip with Vulkan 1.1: one call at a time, or a whole graph written with ../directml-graph.
#   . transfer/directml-graph/DirectML.ps1; . transfer/spirv-kernels/Kernels.ps1; . transfer/spirv-kernels/Vulkan.ps1
#   $chip=[VulkanDevice]::new(-1); $run=[VulkanGraph]::new($chip,$g,$weights); $run.Run($feed); $run.ReadOutput(0); $run.Dispose(); $chip.Dispose()
# Uses NativeBinder and NativeArena from ../directml-graph/Native.ps1. Nothing here is tuned: memory is what the program can reach too, each buffer
# has an allocation of its own, and a run waits for its end.

class VulkanBuffer { [ulong]$Buffer; [ulong]$Memory; [IntPtr]$At; [long]$Bytes }
class VulkanPipeline { [ulong]$Module; [ulong]$Set; [ulong]$Layout; [ulong]$Pipeline }
class VulkanChip { [int]$Index; [string]$Name; [string]$Version; [int]$Kind; [IntPtr]$Handle; [bool] IsSoftware(){ return $this.Kind -eq 4 } }

class VulkanDevice {
    [NativeBinder]$Binder=[NativeBinder]::new(); [NativeArena]$Arena=[NativeArena]::new(); [string]$Library; [VulkanChip]$Chip; [bool]$Halves
    [IntPtr]$Instance; [IntPtr]$Device; [IntPtr]$Queue; [ulong]$Commands; [int]$MemoryType=-1
    [Collections.Generic.Dictionary[string,VulkanPipeline]]$Pipelines=[Collections.Generic.Dictionary[string,VulkanPipeline]]::new([StringComparer]::Ordinal)
    hidden [Collections.Generic.Dictionary[string,Type[]]]$Types=[Collections.Generic.Dictionary[string,Type[]]]::new([StringComparer]::Ordinal)

    static [string] Find(){ foreach($name in ($global:IsWindows ? @('vulkan-1.dll') : @('libvulkan.so.1','libvulkan.so'))){ [IntPtr]$there=0; if([Runtime.InteropServices.NativeLibrary]::TryLoad($name,[ref]$there)){ [Runtime.InteropServices.NativeLibrary]::Free($there); return $name } }; return '' }
    # Index: a chip's number from Chips(), or -1 for the first that isn't a stand-in on the processor, if there is one.
    VulkanDevice([int]$Index){
        $this.Library=[VulkanDevice]::Find(); if(!$this.Library){ throw [PlatformNotSupportedException]::new('There is no Vulkan on this machine.') }
        $app=$this.Block(48,0); $this.U($app,44,0x00401000); $info=$this.Block(64,1); $this.P($info,24,$app); $out=$this.Arena.Alloc(8); $this.Call('vkCreateInstance',@($info,[IntPtr]::Zero,$out)); $this.Instance=[NativeArena]::RP($out,0)
        $all=$this.Chips(); if(!$all.Length){ throw [PlatformNotSupportedException]::new('Vulkan is here but lists no chip.') }; $this.Chip=$Index -ge 0 ? $all[$Index] : (@($all | Where-Object { !$_.IsSoftware() })+@($all))[0]
        # 16-bit storage is a choice of each chip
        $halfFeature=$this.Block(32,1000083000); $features=$this.Block(240,1000059000); $this.P($features,8,$halfFeature); $this.Void('vkGetPhysicalDeviceFeatures2',@($this.Chip.Handle,$features)); $this.Halves=[NativeArena]::R32($halfFeature,16) -ne 0
        $count=$this.Arena.Alloc(4); $this.Void('vkGetPhysicalDeviceQueueFamilyProperties',@($this.Chip.Handle,$count,[IntPtr]::Zero)); [int]$many=[NativeArena]::R32($count,0); $list=$this.Arena.Alloc(24*$many); $this.Void('vkGetPhysicalDeviceQueueFamilyProperties',@($this.Chip.Handle,$count,$list))
        [int]$family=-1; for([int]$k=$many-1;$k -ge 0;$k--){ if([NativeArena]::R32($list,24*$k) -band 2){ $family=$k } }; if($family -lt 0){ throw [PlatformNotSupportedException]::new("$($this.Chip.Name) runs no compute shaders.") }
        $rank=$this.Arena.Alloc(4); [NativeArena]::WF32($rank,0,1); $queueInfo=$this.Block(40,2); $this.U($queueInfo,20,$family); $this.U($queueInfo,24,1); $this.P($queueInfo,32,$rank); $deviceInfo=$this.Block(72,3); $this.U($deviceInfo,20,1); $this.P($deviceInfo,24,$queueInfo)
        if($this.Halves){ $ask=$this.Block(32,1000083000); $this.U($ask,16,1); $this.P($deviceInfo,8,$ask) }
        $this.Call('vkCreateDevice',@($this.Chip.Handle,$deviceInfo,[IntPtr]::Zero,$out)); $this.Device=[NativeArena]::RP($out,0); $this.Void('vkGetDeviceQueue',@($this.Device,[uint32]$family,[uint32]0,$out)); $this.Queue=[NativeArena]::RP($out,0)
        $pool=$this.Block(24,39); $this.U($pool,20,$family); $this.Call('vkCreateCommandPool',@($this.Device,$pool,[IntPtr]::Zero,$out)); $this.Commands=[NativeArena]::R64($out,0)
        # Memory that the processor sees without flushing; on a phone and on this road that is the same memory. Cached if there is such.
        $memories=$this.Arena.Alloc(520); $this.Void('vkGetPhysicalDeviceMemoryProperties',@($this.Chip.Handle,$memories)); foreach($want in 14,6){ for([int]$k=0;$k -lt [NativeArena]::R32($memories,0) -and $this.MemoryType -lt 0;$k++){ if(([NativeArena]::R32($memories,4+8*$k) -band $want) -eq $want){ $this.MemoryType=$k } } }
    }
    hidden [IntPtr] Block([int]$Bytes,[uint32]$Type){ $p=$this.Arena.Alloc($Bytes); [NativeArena]::W32($p,0,$Type); return $p }     # a structure of Vulkan, which begins with its number
    hidden [void] U([IntPtr]$p,[int]$At,[uint32]$v){ [NativeArena]::W32($p,$At,$v) }
    hidden [void] P([IntPtr]$p,[int]$At,[IntPtr]$v){ [NativeArena]::WP($p,$At,$v) }
    hidden [object] Ask([string]$Name,[Type]$Returns,[object[]]$Given){ $kinds=[Type[]]::new($Given.Length); for([int]$k=0;$k -lt $kinds.Length;$k++){ $kinds[$k]=$Given[$k].GetType() }; return $this.Binder.CallExport($this.Library,$Name,$Returns,$kinds,$Given) }
    [void] Call([string]$Name,[object[]]$Given){ [int]$said=$this.Ask($Name,[int],$Given); if($said -lt 0){ throw [InvalidOperationException]::new("$Name failed with $said.") } }
    [void] Void([string]$Name,[object[]]$Given){ $null=$this.Ask($Name,[void],$Given) }
    [VulkanChip[]] Chips(){
        $count=$this.Arena.Alloc(4); $this.Call('vkEnumeratePhysicalDevices',@($this.Instance,$count,[IntPtr]::Zero)); [int]$many=[NativeArena]::R32($count,0); if(!$many){ return @() }; $list=$this.Arena.Alloc(8*$many); $this.Call('vkEnumeratePhysicalDevices',@($this.Instance,$count,$list)); $all=[VulkanChip[]]::new($many)
        for([int]$k=0;$k -lt $many;$k++){
            $one=[VulkanChip]::new(); $one.Index=$k; $one.Handle=[NativeArena]::RP($list,8*$k); $about=$this.Arena.Alloc(1024); $this.Void('vkGetPhysicalDeviceProperties',@($one.Handle,$about)); [uint32]$v=[NativeArena]::R32($about,0)
            $one.Version="$($v -shr 22).$(($v -shr 12) -band 1023).$($v -band 4095)"; $one.Kind=[NativeArena]::R32($about,16); $one.Name=[Runtime.InteropServices.Marshal]::PtrToStringUTF8([IntPtr]::Add($about,20)); $all[$k]=$one
        }
        return $all
    }

    [VulkanBuffer] Buffer([long]$Bytes){
        $b=[VulkanBuffer]::new(); $b.Bytes=($Bytes+3) -band -4L; $about=[NativeArena]::new()
        try{
            $info=$about.Alloc(56); $this.U($info,0,12); [NativeArena]::W64($info,24,$b.Bytes); $this.U($info,32,32); $out=$about.Alloc(8); $this.Call('vkCreateBuffer',@($this.Device,$info,[IntPtr]::Zero,$out)); $b.Buffer=[NativeArena]::R64($out,0)
            $needs=$about.Alloc(24); $this.Void('vkGetBufferMemoryRequirements',@($this.Device,$b.Buffer,$needs)); $ask=$about.Alloc(32); $this.U($ask,0,5); [NativeArena]::W64($ask,16,[NativeArena]::R64($needs,0)); $this.U($ask,24,$this.MemoryType)
            $this.Call('vkAllocateMemory',@($this.Device,$ask,[IntPtr]::Zero,$out)); $b.Memory=[NativeArena]::R64($out,0); $this.Call('vkBindBufferMemory',@($this.Device,$b.Buffer,$b.Memory,[ulong]0)); $this.Call('vkMapMemory',@($this.Device,$b.Memory,[ulong]0,[ulong]::MaxValue,[uint32]0,$out)); $b.At=[NativeArena]::RP($out,0)
        }finally{ $about.Dispose() }
        return $b
    }
    [VulkanBuffer] Buffer([byte[]]$Bytes){ $b=$this.Buffer([long]$Bytes.Length); [Runtime.InteropServices.Marshal]::Copy($Bytes,0,$b.At,$Bytes.Length); return $b }
    [byte[]] Read([VulkanBuffer]$b,[long]$Bytes){ $all=[byte[]]::new($Bytes); [Runtime.InteropServices.Marshal]::Copy($b.At,$all,0,$all.Length); return $all }
    [void] Free([VulkanBuffer]$b){ if($b -and $b.Buffer){ $this.Void('vkDestroyBuffer',@($this.Device,$b.Buffer,[IntPtr]::Zero)); $this.Void('vkFreeMemory',@($this.Device,$b.Memory,[IntPtr]::Zero)); $b.Buffer=0 } }

    # The chip's own code for a kernel, made once.
    [VulkanPipeline] Pipeline([SpirvKernel]$Kernel,[int]$Buffers){
        $have=$null; if($this.Pipelines.TryGetValue("$Kernel",[ref]$have)){ return $have }; if(!$this.Halves -and "$($Kernel.In)$($Kernel.Out)".Contains('h')){ throw [PlatformNotSupportedException]::new("$($this.Chip.Name) keeps no 16-bit numbers in its buffers.") }
        $p=[VulkanPipeline]::new(); $words=$Kernel.Words(); $code=$this.Arena.Alloc($words.Length); [Runtime.InteropServices.Marshal]::Copy($words,0,$code,$words.Length); $out=$this.Arena.Alloc(8); $info=$this.Block(40,16); [NativeArena]::W64($info,24,$words.Length); $this.P($info,32,$code)
        $this.Call('vkCreateShaderModule',@($this.Device,$info,[IntPtr]::Zero,$out)); $p.Module=[NativeArena]::R64($out,0)
        $slots=$this.Arena.Alloc(24*$Buffers); for([int]$k=0;$k -lt $Buffers;$k++){ $this.U($slots,24*$k,$k); $this.U($slots,24*$k+4,7); $this.U($slots,24*$k+8,1); $this.U($slots,24*$k+12,32) }; $info=$this.Block(32,32); $this.U($info,20,$Buffers); $this.P($info,24,$slots)
        $this.Call('vkCreateDescriptorSetLayout',@($this.Device,$info,[IntPtr]::Zero,$out)); $p.Set=[NativeArena]::R64($out,0); $sets=$this.Arena.Alloc(8); [NativeArena]::W64($sets,0,$p.Set); $range=$this.Arena.Alloc(12); $this.U($range,0,32); $this.U($range,8,4*[SpirvKernels]::Numbers[$Kernel.Name].Length)
        $info=$this.Block(48,30); $this.U($info,20,1); $this.P($info,24,$sets); $this.U($info,32,1); $this.P($info,40,$range); $this.Call('vkCreatePipelineLayout',@($this.Device,$info,[IntPtr]::Zero,$out)); $p.Layout=[NativeArena]::R64($out,0)
        $main=$this.Arena.Alloc(8); [Runtime.InteropServices.Marshal]::Copy([Text.Encoding]::ASCII.GetBytes('main'),0,$main,4); $info=$this.Block(96,29); $this.U($info,24,18); $this.U($info,44,32); [NativeArena]::W64($info,48,$p.Module); $this.P($info,56,$main); [NativeArena]::W64($info,72,$p.Layout); $this.U($info,88,[uint32]::MaxValue)
        $this.Call('vkCreateComputePipelines',@($this.Device,[ulong]0,[uint32]1,$info,[IntPtr]::Zero,$out)); $p.Pipeline=[NativeArena]::R64($out,0); $this.Pipelines["$Kernel"]=$p; return $p
    }
    # Runs these steps in order and waits. Buffers holds, for each step, the buffer of every slot.
    [void] Run([SpirvStep[]]$Steps,[VulkanBuffer[][]]$Buffers){
        $about=[NativeArena]::new(); [ulong]$pool=0; [int]$many=0; foreach($one in $Buffers){ $many+=$one.Length }; $made=[VulkanPipeline[]]::new($Steps.Length); for([int]$k=0;$k -lt $Steps.Length;$k++){ $made[$k]=$this.Pipeline($Steps[$k].Kernel,$Buffers[$k].Length) }
        try{
            $out=$about.Alloc(8); $size=$about.Alloc(8); $this.U($size,0,7); $this.U($size,4,$many); $info=$about.Alloc(40); $this.U($info,0,33); $this.U($info,20,$Steps.Length); $this.U($info,24,1); $this.P($info,32,$size); $this.Call('vkCreateDescriptorPool',@($this.Device,$info,[IntPtr]::Zero,$out)); $pool=[NativeArena]::R64($out,0)
            $ask=$about.Alloc(32); $this.U($ask,0,40); [NativeArena]::W64($ask,16,$this.Commands); $this.U($ask,28,1); $this.Call('vkAllocateCommandBuffers',@($this.Device,$ask,$out)); $list=[NativeArena]::RP($out,0); $begin=$about.Alloc(32); $this.U($begin,0,42); $this.U($begin,16,1); $this.Call('vkBeginCommandBuffer',@($list,$begin))
            $wall=$about.Alloc(24); $this.U($wall,0,46); $this.U($wall,16,64); $this.U($wall,20,96)
            for([int]$n=0;$n -lt $Steps.Length;$n++){
                $p=$made[$n]; $step=$Steps[$n]; $count=$Buffers[$n].Length; $sets=$about.Alloc(8); [NativeArena]::W64($sets,0,$p.Set); $ask=$about.Alloc(40); $this.U($ask,0,34); [NativeArena]::W64($ask,16,$pool); $this.U($ask,24,1); $this.P($ask,32,$sets); $this.Call('vkAllocateDescriptorSets',@($this.Device,$ask,$out)); [ulong]$set=[NativeArena]::R64($out,0)
                $writes=$about.Alloc(64*$count); for([int]$k=0;$k -lt $count;$k++){ $where=$about.Alloc(24); [NativeArena]::W64($where,0,$Buffers[$n][$k].Buffer); [NativeArena]::W64($where,16,[ulong]::MaxValue); [int]$w=64*$k; $this.U($writes,$w,35); [NativeArena]::W64($writes,$w+16,$set); $this.U($writes,$w+24,$k); $this.U($writes,$w+32,1); $this.U($writes,$w+36,7); $this.P($writes,$w+48,$where) }
                $this.Void('vkUpdateDescriptorSets',@($this.Device,[uint32]$count,$writes,[uint32]0,[IntPtr]::Zero)); $this.Void('vkCmdBindPipeline',@($list,[uint32]1,$p.Pipeline)); $mine=$about.Alloc(8); [NativeArena]::W64($mine,0,$set); $this.Void('vkCmdBindDescriptorSets',@($list,[uint32]1,$p.Layout,[uint32]0,[uint32]1,$mine,[uint32]0,[IntPtr]::Zero))
                $numbers=$about.Alloc($step.Numbers.Length); [Runtime.InteropServices.Marshal]::Copy($step.Numbers,0,$numbers,$step.Numbers.Length); $this.Void('vkCmdPushConstants',@($list,$p.Layout,[uint32]32,[uint32]0,[uint32]$step.Numbers.Length,$numbers)); $this.Void('vkCmdDispatch',@($list,$step.GroupsX,$step.GroupsY,[uint32]1))
                $this.Void('vkCmdPipelineBarrier',@($list,[uint32]2048,[uint32]2048,[uint32]0,[uint32]1,$wall,[uint32]0,[IntPtr]::Zero,[uint32]0,[IntPtr]::Zero))
            }
            $this.U($wall,20,8192); $this.Void('vkCmdPipelineBarrier',@($list,[uint32]2048,[uint32]16384,[uint32]0,[uint32]1,$wall,[uint32]0,[IntPtr]::Zero,[uint32]0,[IntPtr]::Zero))      # then the processor may read
            $this.Call('vkEndCommandBuffer',@($list)); $lists=$about.Alloc(8); $this.P($lists,0,$list); $send=$about.Alloc(72); $this.U($send,0,4); $this.U($send,40,1); $this.P($send,48,$lists); $this.Call('vkQueueSubmit',@($this.Queue,[uint32]1,$send,[ulong]0)); $this.Call('vkQueueWaitIdle',@($this.Queue)); $this.Void('vkFreeCommandBuffers',@($this.Device,$this.Commands,[uint32]1,$lists))
        }finally{ if($pool){ $this.Void('vkDestroyDescriptorPool',@($this.Device,$pool,[IntPtr]::Zero)) }; $about.Dispose() }
    }
    # One call: its inputs' bytes in, its outputs' bytes back.
    [byte[][]] Once([SpirvPlan]$Plan,[byte[][]]$In,[long[]]$OutBytes){
        $i=[VulkanBuffer[]]@($In | ForEach-Object { $this.Buffer([byte[]]$_) }); $o=[VulkanBuffer[]]@($OutBytes | ForEach-Object { $this.Buffer([long]$_) }); $t=[VulkanBuffer[]]@($Plan.Temporary | ForEach-Object { $this.Buffer([long]$_) })
        try{ $this.Run($Plan.Steps.ToArray(),[VulkanDevice]::Slots($Plan,$i,$o,$t)); $back=[byte[][]]::new($o.Length); for([int]$k=0;$k -lt $o.Length;$k++){ $back[$k]=$this.Read($o[$k],$OutBytes[$k]) }; return $back }finally{ foreach($one in @($i)+@($o)+@($t)){ $this.Free($one) } }
    }
    static [VulkanBuffer[][]] Slots([SpirvPlan]$Plan,[VulkanBuffer[]]$In,[VulkanBuffer[]]$Out,[VulkanBuffer[]]$Temporary){
        $all=[VulkanBuffer[][]]::new($Plan.Steps.Count); for([int]$k=0;$k -lt $all.Length;$k++){ $all[$k]=[VulkanBuffer[]]@($Plan.Steps[$k].Buffers | ForEach-Object { $_.Kind -ceq 'i' ? $In[$_.Number] : $_.Kind -ceq 'o' ? $Out[$_.Number] : $Temporary[$_.Number] }) }; return $all
    }
    [void] Dispose(){
        foreach($p in $this.Pipelines.Values){ $this.Void('vkDestroyPipeline',@($this.Device,$p.Pipeline,[IntPtr]::Zero)); $this.Void('vkDestroyPipelineLayout',@($this.Device,$p.Layout,[IntPtr]::Zero)); $this.Void('vkDestroyDescriptorSetLayout',@($this.Device,$p.Set,[IntPtr]::Zero)); $this.Void('vkDestroyShaderModule',@($this.Device,$p.Module,[IntPtr]::Zero)) }
        $this.Pipelines.Clear(); $this.Void('vkDestroyCommandPool',@($this.Device,$this.Commands,[IntPtr]::Zero)); $this.Void('vkDestroyDevice',@($this.Device,[IntPtr]::Zero)); $this.Void('vkDestroyInstance',@($this.Instance,[IntPtr]::Zero)); $this.Arena.Dispose()
    }
}

# A graph written with DmlGraph, run by these kernels. Works like CompiledDmlGraph: Run, ReadOutput, Dispose.
class VulkanGraph {
    [VulkanDevice]$Chip; [Collections.Generic.List[SpirvStep]]$Steps=[Collections.Generic.List[SpirvStep]]::new(); hidden [Collections.Generic.List[VulkanBuffer[]]]$Slots=[Collections.Generic.List[VulkanBuffer[]]]::new()
    hidden [Collections.Generic.List[VulkanBuffer]]$Owned=[Collections.Generic.List[VulkanBuffer]]::new(); hidden [Collections.Generic.Dictionary[string,VulkanBuffer]]$Fed=[Collections.Generic.Dictionary[string,VulkanBuffer]]::new([StringComparer]::Ordinal); hidden [VulkanBuffer[]]$Ends; hidden [long[]]$EndBytes
    VulkanGraph([VulkanDevice]$Chip,[DmlGraph]$Graph,[Collections.Generic.Dictionary[string,byte[]]]$Weights){
        $this.Chip=$Chip; $calls=$Graph.Map.Read($Graph,'graph'); $inputs=[VulkanBuffer[]]::new($Graph.Inputs.Count); $made=[Collections.Generic.Dictionary[string,VulkanBuffer]]::new([StringComparer]::Ordinal)
        for([int]$k=0;$k -lt $inputs.Length;$k++){ $one=$Graph.Inputs[$k]; if($one.OwnedByDml){ $inputs[$k]=$this.Own($Chip.Buffer([byte[]]$Weights[$one.WeightKey])) }else{ $inputs[$k]=$this.Own($Chip.Buffer([long]$one.Spec.Bytes)); $this.Fed[$one.Name]=$inputs[$k] } }
        for([int]$n=0;$n -lt $calls.Length;$n++){
            $plan=[SpirvKernels]::Plan($calls[$n]); $node=$Graph.Nodes[$n]; $in=[VulkanBuffer[]]::new($node.Inputs.Length); for([int]$k=0;$k -lt $in.Length;$k++){ $from=$node.Inputs[$k]; $in[$k]=$from.GraphInputIndex -ge 0 ? $inputs[$from.GraphInputIndex] : $made["$($from.ProducerNodeIndex).$($from.ProducerOutputIndex)"] }
            $out=[VulkanBuffer[]]::new($node.Outputs.Length); for([int]$k=0;$k -lt $out.Length;$k++){ $out[$k]=$this.Own($Chip.Buffer([long]$node.Outputs[$k].Bytes)); $made["$($node.Index).$k"]=$out[$k] }; $free=[VulkanBuffer[]]@($plan.Temporary | ForEach-Object { $this.Own($Chip.Buffer([long]$_)) })
            $this.Steps.AddRange($plan.Steps); $this.Slots.AddRange([VulkanDevice]::Slots($plan,$in,$out,$free))
        }
        $this.Ends=[VulkanBuffer[]]@($Graph.Outputs | ForEach-Object { $_.GraphInputIndex -ge 0 ? $inputs[$_.GraphInputIndex] : $made["$($_.ProducerNodeIndex).$($_.ProducerOutputIndex)"] }); $this.EndBytes=[long[]]@($Graph.Outputs | ForEach-Object { $_.Spec.Bytes })
    }
    hidden [VulkanBuffer] Own([VulkanBuffer]$b){ $this.Owned.Add($b); return $b }
    [void] Run([Collections.Generic.Dictionary[string,byte[]]]$Feed){ foreach($one in $this.Fed.GetEnumerator()){ [Runtime.InteropServices.Marshal]::Copy($Feed[$one.Key],0,$one.Value.At,$Feed[$one.Key].Length) }; $this.Chip.Run($this.Steps.ToArray(),$this.Slots.ToArray()) }
    [byte[]] ReadOutput([int]$Index){ return $this.Chip.Read($this.Ends[$Index],$this.EndBytes[$Index]) }
    [void] Dispose(){ foreach($one in $this.Owned){ $this.Chip.Free($one) }; $this.Owned.Clear() }
}
