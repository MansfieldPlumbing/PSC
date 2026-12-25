#requires -Version 7.4
# A graphics card and DirectML on it: buffers, copies, barriers, and handing work over. DirectML.ps1 loads this file after Native.ps1.

class GpuAdapterInfo {
    [int]    $Index
    [string] $Name
    [uint]   $VendorId
    [uint]   $DeviceId
    [ulong]  $DedicatedVramBytes
    [uint]   $Flags
    [bool] IsSoftware() { return ($this.Flags -band 2) -ne 0 }      # Microsoft's own renderer, which has no card behind it
}

# One card, or Microsoft's software renderer, with a queue, a list and a fence, and DirectML on it. -1 takes the card with the most memory.
class D3D12Context {
    [NativeBinder] $Binder
    [NativeArena]  $Arena
    [GpuAdapterInfo] $AdapterInfo
    [IntPtr] $Factory = [IntPtr]::Zero
    [IntPtr] $Adapter = [IntPtr]::Zero
    [IntPtr] $D3DDevice = [IntPtr]::Zero
    [IntPtr] $DmlDevice1 = [IntPtr]::Zero
    [IntPtr] $Queue = [IntPtr]::Zero
    [IntPtr] $Allocator = [IntPtr]::Zero
    [IntPtr] $CommandList = [IntPtr]::Zero
    [IntPtr] $Recorder = [IntPtr]::Zero
    [IntPtr] $Fence = [IntPtr]::Zero
    [IntPtr] $FenceEvent = [IntPtr]::Zero
    [ulong]  $FenceValue = 0
    [bool]   $BatchRecording = $false
    [System.Collections.Generic.List[IntPtr]] $BatchGarbage = [System.Collections.Generic.List[IntPtr]]::new()

    hidden [IntPtr] $IidResource
    hidden [IntPtr] $IidHeap
    hidden [IntPtr] $IidDmlOp
    hidden [IntPtr] $IidCompiled
    hidden [IntPtr] $IidInitializer
    hidden [IntPtr] $IidBindingTable

    D3D12Context([int] $adapterIndex) { $this.Open($adapterIndex, $null) }
    D3D12Context([int] $adapterIndex, [NativeWatch] $watch) { $this.Open($adapterIndex, $watch) }      # sees every call from the first one on

    hidden [void] Open([int] $adapterIndex, [NativeWatch] $watch) {
        $this.Binder = [NativeBinder]::new(); $this.Binder.Watch = $watch
        $this.Arena = [NativeArena]::new()
        $this.IidResource = $this.Arena.Guid('696442be-a72e-4059-bc79-5b5c98040fad')
        $this.IidHeap = $this.Arena.Guid('8efb471d-616c-4f49-90f7-127bb763fa51')
        $this.IidDmlOp = $this.Arena.Guid('26caae7a-3081-4633-9581-226fbe57695d')
        $this.IidCompiled = $this.Arena.Guid('6b15e56a-bf5c-4902-92d8-da3a650afea4')
        $this.IidInitializer = $this.Arena.Guid('427c1113-435c-469c-8676-4d5dd072f813')
        $this.IidBindingTable = $this.Arena.Guid('29c687dc-de74-4e3b-ab00-1168f2fc3cfc')
        $this.InitDevice($adapterIndex)
    }

    hidden static [GpuAdapterInfo] ReadInfo([IntPtr] $descBuf, [int] $idx) {
        $info = [GpuAdapterInfo]::new()
        $info.Index = $idx
        $info.Name = [System.Runtime.InteropServices.Marshal]::PtrToStringUni($descBuf, 128).TrimEnd([char]0)
        $info.VendorId = [NativeArena]::R32($descBuf, 256)
        $info.DeviceId = [NativeArena]::R32($descBuf, 260)
        $info.DedicatedVramBytes = [NativeArena]::R64($descBuf, 272)
        $info.Flags = [NativeArena]::R32($descBuf, 304)
        return $info
    }

    # Every adapter that Windows lists, the software renderer included. Their numbers are what the constructor takes.
    static [GpuAdapterInfo[]] Cards() {
        $calls = [NativeBinder]::new(); $memory = [NativeArena]::new(); $all = [System.Collections.Generic.List[GpuAdapterInfo]]::new()
        $out = $memory.Alloc(8); $about = $memory.Alloc(312)
        [NativeArena]::CheckHr($calls.CreateDXGIFactory1($memory.Guid('770aae78-f26f-4dba-a829-253c83d1b387'), $out), 'CreateDXGIFactory1'); $from = [NativeArena]::RP($out, 0)
        for ($idx = 0; ; $idx++) {
            $hr = if ($calls.IsCompiled) { [NativeInterop]::Call_I_UP([NativeBinder]::VtableSlot($from, 12), $from, [uint]$idx, $out) }
                else { [int]$calls.CallCom($from, 12, [int], [Type[]]@([uint], [IntPtr]), [object[]]@([uint]$idx, $out)) }
            if ($hr -lt 0) { break }
            $card = [NativeArena]::RP($out, 0)
            $hr = if ($calls.IsCompiled) { [NativeInterop]::Call_I_PP([NativeBinder]::VtableSlot($card, 10), $card, $about) }
                else { [int]$calls.CallCom($card, 10, [int], [Type[]]@([IntPtr]), [object[]]@($about)) }
            [NativeArena]::CheckHr($hr, "IDXGIAdapter1::GetDesc1($idx)"); $all.Add([D3D12Context]::ReadInfo($about, $idx)); $null = $calls.ReleaseCom($card)
        }
        $null = $calls.ReleaseCom($from); $memory.Dispose(); $calls.Dispose()
        return $all.ToArray()
    }

    [void] InitDevice([int] $requestedAdapter) {
        $iidFac = $this.Arena.Guid('770aae78-f26f-4dba-a829-253c83d1b387')
        $iidDev = $this.Arena.Guid('189819f1-1db6-4b57-be54-1821339b85f7')
        $iidDml1 = $this.Arena.Guid('a0884f9a-d2be-4355-aa5d-5901281ad1d2')
        $iidQueue = $this.Arena.Guid('0ec870a6-5d7e-4c22-8cfc-5baae07616ed')
        $iidAlloc = $this.Arena.Guid('6102dee4-af59-4b09-b999-b44d73f09b24')
        $iidList = $this.Arena.Guid('5b160d0f-ac1b-4185-8ba8-b3ae42a5a455')
        $iidFence = $this.Arena.Guid('0a753dcf-c4d8-4b91-adf6-be5a60d95a76')
        $iidRec = $this.Arena.Guid('e6857a76-2e3e-4fdd-bff4-5d2ba10fb453')

        $outPtr = $this.Arena.Alloc(8)
        [NativeArena]::CheckHr($this.Binder.CreateDXGIFactory1($iidFac, $outPtr), 'CreateDXGIFactory1')
        $this.Factory = [NativeArena]::RP($outPtr, 0)

        $bestAdapter = [IntPtr]::Zero
        $bestD3D = [IntPtr]::Zero
        $bestInfo = $null
        $idx = 0
        $descBuf = $this.Arena.Alloc(312)

        while ($true) {
            $adOut = $this.Arena.Alloc(8)
            $hr = if ($this.Binder.IsCompiled) {
                [NativeInterop]::Call_I_UP([NativeBinder]::VtableSlot($this.Factory, 12), $this.Factory, [uint]$idx, $adOut)
            } else {
                [int]$this.Binder.CallCom($this.Factory, 12, [int], [Type[]]@([uint], [IntPtr]), [object[]]@([uint]$idx, $adOut))
            }
            if ([BitConverter]::ToUInt32([BitConverter]::GetBytes($hr), 0) -eq 0x887A0002L) { break }
            [NativeArena]::CheckHr($hr, "IDXGIFactory1::EnumAdapters1($idx)")
            $ad = [NativeArena]::RP($adOut, 0)

            $hrDesc = if ($this.Binder.IsCompiled) {
                [NativeInterop]::Call_I_PP([NativeBinder]::VtableSlot($ad, 10), $ad, $descBuf)
            } else {
                [int]$this.Binder.CallCom($ad, 10, [int], [Type[]]@([IntPtr]), [object[]]@($descBuf))
            }
            [NativeArena]::CheckHr($hrDesc, "IDXGIAdapter1::GetDesc1($idx)")

            $info = [D3D12Context]::ReadInfo($descBuf, $idx)

            $matchesRequest = ($requestedAdapter -ge 0 -and $idx -eq $requestedAdapter)
            $eligible = if ($requestedAdapter -ge 0) { $matchesRequest } else { -not $info.IsSoftware() }

            if ($eligible) {
                $d3dOut = $this.Arena.Alloc(8)
                $d3dHr = $this.Binder.D3D12CreateDevice($ad, 0xB000, $iidDev, $d3dOut)
                if ($d3dHr -ge 0) {
                    $candD3D = [NativeArena]::RP($d3dOut, 0)
                    $pick = $false
                    if ($requestedAdapter -ge 0) {
                        $pick = $true
                    } elseif ($null -eq $bestInfo) {
                        $pick = $true
                    } elseif ($info.DedicatedVramBytes -gt $bestInfo.DedicatedVramBytes) {
                        $pick = $true
                    } elseif ($info.DedicatedVramBytes -eq $bestInfo.DedicatedVramBytes -and $info.VendorId -eq 0x1002 -and $bestInfo.VendorId -ne 0x1002) {
                        $pick = $true
                    }

                    if ($pick) {
                        if ($bestD3D -ne [IntPtr]::Zero) { $null = $this.Binder.ReleaseCom($bestD3D) }
                        if ($bestAdapter -ne [IntPtr]::Zero) { $null = $this.Binder.ReleaseCom($bestAdapter) }
                        $bestAdapter = $ad
                        $bestD3D = $candD3D
                        $bestInfo = $info
                        if ($requestedAdapter -ge 0) { break }
                        $idx++
                        continue
                    } else {
                        $null = $this.Binder.ReleaseCom($candD3D)
                    }
                } elseif ($requestedAdapter -ge 0) {
                    $null = $this.Binder.ReleaseCom($ad)
                    [NativeArena]::CheckHr($d3dHr, "D3D12CreateDevice(adapter $requestedAdapter)")
                }
            }
            $null = $this.Binder.ReleaseCom($ad)
            $idx++
        }

        if ($bestD3D -eq [IntPtr]::Zero) {
            if ($requestedAdapter -ge 0) { throw "Requested DXGI adapter index $requestedAdapter was not found or could not create D3D12 device." }
            throw 'No hardware D3D12 adapter found.'
        }

        $this.Adapter = $bestAdapter
        $this.D3DDevice = $bestD3D
        $this.AdapterInfo = $bestInfo

        $dmlOut = $this.Arena.Alloc(8)
        [NativeArena]::CheckHr($this.Binder.DMLCreateDevice($this.D3DDevice, [uint]0, $iidDml1, $dmlOut), 'DMLCreateDevice(IDMLDevice1)')
        $this.DmlDevice1 = [NativeArena]::RP($dmlOut, 0)

        $qDesc = $this.Arena.Alloc(16)
        $qOut = $this.Arena.Alloc(8)
        $qHr = if ($this.Binder.IsCompiled) {
            [NativeInterop]::Call_I_PPPP([NativeBinder]::VtableSlot($this.D3DDevice, 8), $this.D3DDevice, $qDesc, $iidQueue, $qOut)
        } else {
            [int]$this.Binder.CallCom($this.D3DDevice, 8, [int], [Type[]]@([IntPtr], [IntPtr], [IntPtr]), [object[]]@($qDesc, $iidQueue, $qOut))
        }
        [NativeArena]::CheckHr($qHr, 'ID3D12Device::CreateCommandQueue')
        $this.Queue = [NativeArena]::RP($qOut, 0)

        $aOut = $this.Arena.Alloc(8)
        $aHr = if ($this.Binder.IsCompiled) {
            [NativeInterop]::Call_I_UPP([NativeBinder]::VtableSlot($this.D3DDevice, 9), $this.D3DDevice, [uint]0, $iidAlloc, $aOut)
        } else {
            [int]$this.Binder.CallCom($this.D3DDevice, 9, [int], [Type[]]@([uint], [IntPtr], [IntPtr]), [object[]]@([uint]0, $iidAlloc, $aOut))
        }
        [NativeArena]::CheckHr($aHr, 'ID3D12Device::CreateCommandAllocator')
        $this.Allocator = [NativeArena]::RP($aOut, 0)

        $lOut = $this.Arena.Alloc(8)
        $lHr = if ($this.Binder.IsCompiled) {
            [NativeInterop]::Call_I_UUPPPP([NativeBinder]::VtableSlot($this.D3DDevice, 12), $this.D3DDevice, [uint]0, [uint]0, $this.Allocator, [IntPtr]::Zero, $iidList, $lOut)
        } else {
            [int]$this.Binder.CallCom($this.D3DDevice, 12, [int], [Type[]]@([uint], [uint], [IntPtr], [IntPtr], [IntPtr], [IntPtr]), [object[]]@([uint]0, [uint]0, $this.Allocator, [IntPtr]::Zero, $iidList, $lOut))
        }
        [NativeArena]::CheckHr($lHr, 'ID3D12Device::CreateCommandList')
        $this.CommandList = [NativeArena]::RP($lOut, 0)
        $this.CloseCommandList()

        $rOut = $this.Arena.Alloc(8)
        $rHr = if ($this.Binder.IsCompiled) {
            [NativeInterop]::Call_I_PPP([NativeBinder]::VtableSlot($this.DmlDevice1, 11), $this.DmlDevice1, $iidRec, $rOut)
        } else {
            [int]$this.Binder.CallCom($this.DmlDevice1, 11, [int], [Type[]]@([IntPtr], [IntPtr]), [object[]]@($iidRec, $rOut))
        }
        [NativeArena]::CheckHr($rHr, 'IDMLDevice::CreateCommandRecorder')
        $this.Recorder = [NativeArena]::RP($rOut, 0)

        $fOut = $this.Arena.Alloc(8)
        $fHr = if ($this.Binder.IsCompiled) {
            [NativeInterop]::Call_I_ULPP([NativeBinder]::VtableSlot($this.D3DDevice, 36), $this.D3DDevice, [ulong]0, [uint]0, $iidFence, $fOut)
        } else {
            [int]$this.Binder.CallCom($this.D3DDevice, 36, [int], [Type[]]@([ulong], [uint], [IntPtr], [IntPtr]), [object[]]@([ulong]0, [uint]0, $iidFence, $fOut))
        }
        [NativeArena]::CheckHr($fHr, 'ID3D12Device::CreateFence')
        $this.Fence = [NativeArena]::RP($fOut, 0)

        $this.FenceEvent = $this.Binder.CreateEventW([IntPtr]::Zero, 0, 0, [IntPtr]::Zero)
        if ($this.FenceEvent -eq [IntPtr]::Zero) { throw 'CreateEventW failed.' }
    }

    [IntPtr] CreateBuffer([ulong] $bytes, [uint] $heapType, [uint] $flags, [uint] $initialState) {
        $sz = [NativeArena]::Align256([Math]::Max([ulong]256, $bytes))
        $hp = $this.Arena.Alloc(24)
        [NativeArena]::W32($hp, 0, $heapType)
        [NativeArena]::W32($hp, 12, 1)
        [NativeArena]::W32($hp, 16, 1)

        $rd = $this.Arena.Alloc(56)
        [NativeArena]::W32($rd, 0, 1)   # D3D12_RESOURCE_DIMENSION_BUFFER
        [NativeArena]::W64($rd, 8, 0)   # Alignment
        [NativeArena]::W64($rd, 16, $sz)
        [NativeArena]::W32($rd, 24, 1)  # Height
        [NativeArena]::W32($rd, 28, 0x00010001) # DepthOrArraySize=1, MipLevels=1
        [NativeArena]::W32($rd, 32, 0)  # Format UNKNOWN
        [NativeArena]::W32($rd, 36, 1)  # SampleDesc.Count=1
        [NativeArena]::W32($rd, 40, 0)  # SampleDesc.Quality=0
        [NativeArena]::W32($rd, 44, 1)  # D3D12_TEXTURE_LAYOUT_ROW_MAJOR
        [NativeArena]::W32($rd, 48, $flags)

        $out = $this.Arena.Alloc(8)
        $hr = if ($this.Binder.IsCompiled) {
            [NativeInterop]::Call_I_PUPPPP([NativeBinder]::VtableSlot($this.D3DDevice, 27), $this.D3DDevice, $hp, [uint]0, $rd, [int]$initialState, [IntPtr]::Zero, $this.IidResource, $out)
        } else {
            [int]$this.Binder.CallCom($this.D3DDevice, 27, [int], [Type[]]@([IntPtr], [uint], [IntPtr], [int], [IntPtr], [IntPtr], [IntPtr]), [object[]]@($hp, [uint]0, $rd, [int]$initialState, [IntPtr]::Zero, $this.IidResource, $out))
        }
        [NativeArena]::CheckHr($hr, 'ID3D12Device::CreateCommittedResource')
        return [NativeArena]::RP($out, 0)
    }

    [IntPtr] CreateDefaultVramBuffer([ulong] $bytes) {
        return $this.CreateBuffer($bytes, [uint]1, [uint]4, [uint]0x8)
    }

    [IntPtr] CreateDescriptorHeap([uint] $count) {
        $hd = $this.Arena.Alloc(16)
        [NativeArena]::W32($hd, 0, 0) # CBV_SRV_UAV
        [NativeArena]::W32($hd, 4, [Math]::Max([uint]1, $count))
        [NativeArena]::W32($hd, 8, 1) # SHADER_VISIBLE
        $out = $this.Arena.Alloc(8)
        $hr = if ($this.Binder.IsCompiled) {
            [NativeInterop]::Call_I_PPPP([NativeBinder]::VtableSlot($this.D3DDevice, 14), $this.D3DDevice, $hd, $this.IidHeap, $out)
        } else {
            [int]$this.Binder.CallCom($this.D3DDevice, 14, [int], [Type[]]@([IntPtr], [IntPtr], [IntPtr]), [object[]]@($hd, $this.IidHeap, $out))
        }
        [NativeArena]::CheckHr($hr, 'ID3D12Device::CreateDescriptorHeap')
        return [NativeArena]::RP($out, 0)
    }

    [ulong] GetDescriptorCpuStart([IntPtr] $heap) {
        $blk = $this.Arena.Alloc(8)
        if ($this.Binder.IsCompiled) {
            $null = [NativeInterop]::Call_P_PP([NativeBinder]::VtableSlot($heap, 9), $heap, $blk)
        } else {
            $null = $this.Binder.CallCom($heap, 9, [IntPtr], [Type[]]@([IntPtr]), [object[]]@($blk))
        }
        return [NativeArena]::R64($blk, 0)
    }

    [ulong] GetDescriptorGpuStart([IntPtr] $heap) {
        $blk = $this.Arena.Alloc(8)
        if ($this.Binder.IsCompiled) {
            $null = [NativeInterop]::Call_P_PP([NativeBinder]::VtableSlot($heap, 10), $heap, $blk)
        } else {
            $null = $this.Binder.CallCom($heap, 10, [IntPtr], [Type[]]@([IntPtr]), [object[]]@($blk))
        }
        return [NativeArena]::R64($blk, 0)
    }

    [void] WriteUploadBuffer([IntPtr] $res, [byte[]] $bytes) {
        $mappedOut = $this.Arena.Alloc(8)
        $hr = if ($this.Binder.IsCompiled) {
            [NativeInterop]::Call_I_UPP([NativeBinder]::VtableSlot($res, 8), $res, [uint]0, [IntPtr]::Zero, $mappedOut)
        } else {
            [int]$this.Binder.CallCom($res, 8, [int], [Type[]]@([uint], [IntPtr], [IntPtr]), [object[]]@([uint]0, [IntPtr]::Zero, $mappedOut))
        }
        [NativeArena]::CheckHr($hr, 'ID3D12Resource::Map(upload)')
        $ptr = [NativeArena]::RP($mappedOut, 0)
        [System.Runtime.InteropServices.Marshal]::Copy($bytes, 0, $ptr, $bytes.Length)
        $range = $this.Arena.Alloc(16)
        [NativeArena]::W64($range, 0, 0)
        [NativeArena]::W64($range, 8, [ulong]$bytes.Length)
        if ($this.Binder.IsCompiled) {
            [NativeInterop]::Call_V_UP([NativeBinder]::VtableSlot($res, 9), $res, [uint]0, $range)
        } else {
            $null = $this.Binder.CallCom($res, 9, [void], [Type[]]@([uint], [IntPtr]), [object[]]@([uint]0, $range))
        }
    }

    [void] ReadReadbackBuffer([IntPtr] $res, [byte[]] $dst) {
        $range = $this.Arena.Alloc(16)
        [NativeArena]::W64($range, 0, 0)
        [NativeArena]::W64($range, 8, [ulong]$dst.Length)
        $mappedOut = $this.Arena.Alloc(8)
        $hr = if ($this.Binder.IsCompiled) {
            [NativeInterop]::Call_I_UPP([NativeBinder]::VtableSlot($res, 8), $res, [uint]0, $range, $mappedOut)
        } else {
            [int]$this.Binder.CallCom($res, 8, [int], [Type[]]@([uint], [IntPtr], [IntPtr]), [object[]]@([uint]0, $range, $mappedOut))
        }
        [NativeArena]::CheckHr($hr, 'ID3D12Resource::Map(readback)')
        $ptr = [NativeArena]::RP($mappedOut, 0)
        [System.Runtime.InteropServices.Marshal]::Copy($ptr, $dst, 0, $dst.Length)
        if ($this.Binder.IsCompiled) {
            [NativeInterop]::Call_V_UP([NativeBinder]::VtableSlot($res, 9), $res, [uint]0, [IntPtr]::Zero)
        } else {
            $null = $this.Binder.CallCom($res, 9, [void], [Type[]]@([uint], [IntPtr]), [object[]]@([uint]0, [IntPtr]::Zero))
        }
    }

    [void] ResetCommandList() {
        $hrA = if ($this.Binder.IsCompiled) {
            [NativeInterop]::Call_I_P([NativeBinder]::VtableSlot($this.Allocator, 8), $this.Allocator)
        } else {
            [int]$this.Binder.CallCom($this.Allocator, 8, [int], [Type[]]@(), [object[]]@())
        }
        [NativeArena]::CheckHr($hrA, 'ID3D12CommandAllocator::Reset')
        $hrL = if ($this.Binder.IsCompiled) {
            [NativeInterop]::Call_I_PPP([NativeBinder]::VtableSlot($this.CommandList, 10), $this.CommandList, $this.Allocator, [IntPtr]::Zero)
        } else {
            [int]$this.Binder.CallCom($this.CommandList, 10, [int], [Type[]]@([IntPtr], [IntPtr]), [object[]]@($this.Allocator, [IntPtr]::Zero))
        }
        [NativeArena]::CheckHr($hrL, 'ID3D12GraphicsCommandList::Reset')
    }

    [void] CloseCommandList() {
        $hr = if ($this.Binder.IsCompiled) {
            [NativeInterop]::Call_I_P([NativeBinder]::VtableSlot($this.CommandList, 9), $this.CommandList)
        } else {
            [int]$this.Binder.CallCom($this.CommandList, 9, [int], [Type[]]@(), [object[]]@())
        }
        [NativeArena]::CheckHr($hr, 'ID3D12GraphicsCommandList::Close')
    }

    [void] TransitionBarrier([IntPtr] $res, [uint] $before, [uint] $after) {
        if ($before -eq $after) { return }
        $b = $this.Arena.Alloc(32)
        [NativeArena]::W32($b, 0, 0) # TRANSITION
        [NativeArena]::W32($b, 4, 0)
        [NativeArena]::WP($b, 8, $res)
        [NativeArena]::W32($b, 16, [uint]::MaxValue)
        [NativeArena]::W32($b, 20, $before)
        [NativeArena]::W32($b, 24, $after)
        if ($this.Binder.IsCompiled) {
            [NativeInterop]::Call_V_UP([NativeBinder]::VtableSlot($this.CommandList, 26), $this.CommandList, [uint]1, $b)
        } else {
            $null = $this.Binder.CallCom($this.CommandList, 26, [void], [Type[]]@([uint], [IntPtr]), [object[]]@([uint]1, $b))
        }
    }

    [void] UavBarrier([IntPtr] $res) {
        $b = $this.Arena.Alloc(32)
        [NativeArena]::W32($b, 0, 2) # D3D12_RESOURCE_BARRIER_TYPE_UAV
        [NativeArena]::W32($b, 4, 0)
        [NativeArena]::WP($b, 8, $res)
        if ($this.Binder.IsCompiled) {
            [NativeInterop]::Call_V_UP([NativeBinder]::VtableSlot($this.CommandList, 26), $this.CommandList, [uint]1, $b)
        } else {
            $null = $this.Binder.CallCom($this.CommandList, 26, [void], [Type[]]@([uint], [IntPtr]), [object[]]@([uint]1, $b))
        }
    }

    [void] CopyBufferRegion([IntPtr] $dst, [ulong] $dstOff, [IntPtr] $src, [ulong] $srcOff, [ulong] $bytes) {
        if ($this.Binder.IsCompiled) {
            [NativeInterop]::Call_V_PUUP([NativeBinder]::VtableSlot($this.CommandList, 15), $this.CommandList, $dst, $dstOff, $src, $srcOff, $bytes)
        } else {
            $null = $this.Binder.CallCom($this.CommandList, 15, [void], [Type[]]@([IntPtr], [ulong], [IntPtr], [ulong], [ulong]), [object[]]@($dst, $dstOff, $src, $srcOff, $bytes))
        }
    }

    [void] SetDescriptorHeaps([IntPtr] $heap) {
        $arr = $this.Arena.Alloc(8)
        [NativeArena]::WP($arr, 0, $heap)
        if ($this.Binder.IsCompiled) {
            [NativeInterop]::Call_V_UP([NativeBinder]::VtableSlot($this.CommandList, 28), $this.CommandList, [uint]1, $arr)
        } else {
            $null = $this.Binder.CallCom($this.CommandList, 28, [void], [Type[]]@([uint], [IntPtr]), [object[]]@([uint]1, $arr))
        }
    }

    [void] RecordDispatch([IntPtr] $dispatchable, [IntPtr] $bindingTable) {
        if ($this.Binder.IsCompiled) {
            [NativeInterop]::Call_V_PPPP([NativeBinder]::VtableSlot($this.Recorder, 8), $this.Recorder, $this.CommandList, $dispatchable, $bindingTable)
        } else {
            $null = $this.Binder.CallCom($this.Recorder, 8, [void], [Type[]]@([IntPtr], [IntPtr], [IntPtr]), [object[]]@($this.CommandList, $dispatchable, $bindingTable))
        }
    }

    [void] ExecuteAndWait() {
        $this.CloseCommandList()
        $lists = $this.Arena.Alloc(8)
        [NativeArena]::WP($lists, 0, $this.CommandList)
        if ($this.Binder.IsCompiled) {
            [NativeInterop]::Call_V_UP([NativeBinder]::VtableSlot($this.Queue, 10), $this.Queue, [uint]1, $lists)
        } else {
            $null = $this.Binder.CallCom($this.Queue, 10, [void], [Type[]]@([uint], [IntPtr]), [object[]]@([uint]1, $lists))
        }
        $target = ++$this.FenceValue
        $hrSig = if ($this.Binder.IsCompiled) {
            [NativeInterop]::Call_I_PUL([NativeBinder]::VtableSlot($this.Queue, 14), $this.Queue, $this.Fence, $target)
        } else {
            [int]$this.Binder.CallCom($this.Queue, 14, [int], [Type[]]@([IntPtr], [ulong]), [object[]]@($this.Fence, $target))
        }
        [NativeArena]::CheckHr($hrSig, 'ID3D12CommandQueue::Signal')

        $completed = if ($this.Binder.IsCompiled) {
            [NativeInterop]::Call_UL_P([NativeBinder]::VtableSlot($this.Fence, 8), $this.Fence)
        } else {
            [ulong]$this.Binder.CallCom($this.Fence, 8, [ulong], [Type[]]@(), [object[]]@())
        }
        if ($completed -lt $target) {
            $hrEv = if ($this.Binder.IsCompiled) {
                [NativeInterop]::Call_I_ULP([NativeBinder]::VtableSlot($this.Fence, 9), $this.Fence, $target, $this.FenceEvent)
            } else {
                [int]$this.Binder.CallCom($this.Fence, 9, [int], [Type[]]@([ulong], [IntPtr]), [object[]]@($target, $this.FenceEvent))
            }
            [NativeArena]::CheckHr($hrEv, 'ID3D12Fence::SetEventOnCompletion')
            $w = $this.Binder.WaitForSingleObject($this.FenceEvent, [uint]::MaxValue)
            if ($w -ne 0) { throw "WaitForSingleObject failed: $w" }
        }
        $gone = if ($this.Binder.IsCompiled) {   # ID3D12Device::GetDeviceRemovedReason
            [NativeInterop]::Call_I_P([NativeBinder]::VtableSlot($this.D3DDevice, 37), $this.D3DDevice)
        } else {
            [int]$this.Binder.CallCom($this.D3DDevice, 37, [int], [Type[]]@(), [object[]]@())
        }
        if ($gone -lt 0) { throw "The graphics card stopped answering: $([NativeArena]::HResultHex($gone)). 0x887A0006 means one step ran too long for Windows." }
    }

    [void] BeginBatch() {
        if ($this.BatchRecording) { return }
        $this.ResetCommandList()
        $this.BatchRecording = $true
    }

    [void] FlushBatch() {
        if (-not $this.BatchRecording) { return }
        $this.ExecuteAndWait()
        foreach ($res in $this.BatchGarbage) {
            if ($res -ne [IntPtr]::Zero) { $null = $this.Binder.ReleaseCom($res) }
        }
        $this.BatchGarbage.Clear()
        $this.BatchRecording = $false
    }

    [void] UploadToVram([IntPtr] $defaultBuf, [ulong] $dstOffset, [byte[]] $bytes) {
        if ($defaultBuf -eq [IntPtr]::Zero -or $bytes.Length -eq 0) { return }
        $up = $this.CreateBuffer([ulong]$bytes.Length, [uint]2, [uint]0, [uint]0xAC3)
        $this.WriteUploadBuffer($up, $bytes)
        if ($this.BatchRecording) {
            $this.TransitionBarrier($defaultBuf, [uint]0x8, [uint]0x400)
            $this.CopyBufferRegion($defaultBuf, $dstOffset, $up, [ulong]0, [ulong]$bytes.Length)
            $this.TransitionBarrier($defaultBuf, [uint]0x400, [uint]0x8)
            $this.BatchGarbage.Add($up)
        } else {
            $this.ResetCommandList()
            $this.TransitionBarrier($defaultBuf, [uint]0x8, [uint]0x400)
            $this.CopyBufferRegion($defaultBuf, $dstOffset, $up, [ulong]0, [ulong]$bytes.Length)
            $this.TransitionBarrier($defaultBuf, [uint]0x400, [uint]0x8)
            $this.ExecuteAndWait()
            $null = $this.Binder.ReleaseCom($up)
        }
    }

    [IntPtr] UploadResident([byte[]] $bytes) {
        $buf = $this.CreateDefaultVramBuffer([ulong]$bytes.Length)
        $this.UploadToVram($buf, [ulong]0, $bytes)
        return $buf
    }

    [byte[]] DownloadFromVram([IntPtr] $defaultBuf, [ulong] $srcOffset, [ulong] $bytes) {
        $this.FlushBatch()
        $rb = $this.CreateBuffer($bytes, [uint]3, [uint]0, [uint]0x400)
        $this.ResetCommandList()
        $this.TransitionBarrier($defaultBuf, [uint]0x8, [uint]0x800)
        $this.CopyBufferRegion($rb, [ulong]0, $defaultBuf, $srcOffset, $bytes)
        $this.TransitionBarrier($defaultBuf, [uint]0x800, [uint]0x8)
        $this.ExecuteAndWait()
        $out = [byte[]]::new([int]$bytes)
        $this.ReadReadbackBuffer($rb, $out)
        $null = $this.Binder.ReleaseCom($rb)
        return $out
    }

    [void] Dispose() {
        $this.FlushBatch()
        if ($this.FenceEvent -ne [IntPtr]::Zero) {
            $null = $this.Binder.CloseHandle($this.FenceEvent)
            $this.FenceEvent = [IntPtr]::Zero
        }
        $ptrs = @($this.Fence, $this.Recorder, $this.CommandList, $this.Allocator, $this.Queue, $this.DmlDevice1, $this.D3DDevice, $this.Adapter, $this.Factory)
        foreach ($p in $ptrs) {
            if ($p -ne [IntPtr]::Zero) { $null = $this.Binder.ReleaseCom($p) }
        }
        $this.Arena.Dispose()
        $this.Binder.Dispose()
    }
}
