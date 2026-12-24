# Computing, in the shape of PlatformBindings.psd1: one capability, its honest name, and the calls that realize it on each platform.
# '+' marks a call PowerPad does not import yet. Two kinds of call are new here:
#   cdsp:<symbol>    an export of libcdsprpc.so, the vendor library that Android apps reach the Hexagon chip through
#   vulkan:<symbol>  a Vulkan command
# Tensor rows name DirectML's operator, dml:<name>. What that operator becomes on Hexagon, Adreno, SPIR-V and DirectX 12 depends on its shapes, so it
# stands in ../directml-map, and BindingTable.Ways brings it here.
@{
    Schema   = 1
    Bindings = @(
        # ---- Reaching a chip that computes
        @{ Name = 'Compute.Open'; Area = 'Compute'
           Windows = '+dxgi!CreateDXGIFactory1', '+dxgi!IDXGIFactory1::EnumAdapters1', '+d3d12!D3D12CreateDevice', '+directml!DMLCreateDevice'
           Android = 'cdsp:remote_session_control', 'vulkan:vkCreateDevice'
           Wayland = 'vulkan:vkCreateDevice'
           Why = 'Hexagon is opened for each kernel library, so what comes first there is only the wish to run unsigned code.' }
        @{ Name = 'Compute.Offers'; Area = 'Compute'
           Windows = '+dxgi!IDXGIAdapter1::GetDesc1', '+d3d12!ID3D12Device::CheckFeatureSupport', '+d3d12!ID3D12Device5::EnumerateMetaCommands', '+d3d12!ID3D12Device5::EnumerateMetaCommandParameters'
           Android = 'vulkan:vkGetPhysicalDeviceFeatures2'
           Wayland = 'vulkan:vkGetPhysicalDeviceFeatures2'
           Why = 'What the chip and its driver can do. A meta command is a kernel that the driver brings.' }
        @{ Name = 'Compute.Memory'; Area = 'Compute'
           Windows = '+d3d12!ID3D12Device::CreateCommittedResource', '+d3d12!ID3D12Resource::Map', '+d3d12!ID3D12Resource::Unmap'
           Android = 'cdsp:rpcmem_alloc', 'cdsp:rpcmem_free', 'cdsp:rpcmem_to_fd', 'cdsp:remote_mem_map', 'ndk:AHardwareBuffer_allocate', 'vulkan:vkAllocateMemory'
           Wayland = 'vulkan:vkAllocateMemory', 'vulkan:vkMapMemory'
           Why = 'Memory that the program and the chip both reach. A card with memory of its own needs a copy as well; a phone does not.' }
        @{ Name = 'Compute.Load'; Area = 'Compute'
           Windows = '+d3d12!ID3D12Device::CreateComputePipelineState', '+directml!IDMLDevice1::CompileGraph'
           Android = 'cdsp:remote_handle64_open', 'cdsp:remote_handle64_close', 'vulkan:vkCreateComputePipelines'
           Wayland = 'vulkan:vkCreateComputePipelines'
           Why = 'Hand over a kernel. Hexagon takes finished machine code, DirectX 12 and Vulkan a middle form that the driver compiles.' }
        @{ Name = 'Compute.Run'; Area = 'Compute'
           Windows = '+d3d12!ID3D12GraphicsCommandList::Dispatch', '+directml!IDMLCommandRecorder::RecordDispatch', '+d3d12!ID3D12CommandQueue::ExecuteCommandLists'
           Android = 'cdsp:remote_handle64_invoke', 'vulkan:vkQueueSubmit'
           Wayland = 'vulkan:vkQueueSubmit' }
        @{ Name = 'Compute.Wait'; Area = 'Compute'
           Windows = '+d3d12!ID3D12CommandQueue::Signal', '+d3d12!ID3D12Fence::SetEventOnCompletion', 'kernel32!WaitForSingleObject'
           Android = 'cdsp:remote_handle64_invoke', 'vulkan:vkWaitForFences'
           Wayland = 'vulkan:vkWaitForFences'
           Why = 'A call to Hexagon comes back when the work is done, so running and waiting are one call there.' }
        # ---- Tensors: the 22 operators that Stable Diffusion 1.5 and Demucs v4 use
        @{ Name = 'Tensor.Copy'; Area = 'Tensor'; DirectML = 'dml:ELEMENT_WISE_IDENTITY'
           Why = 'With strides it is a transpose, and nothing at all on Hexagon where only the order of names changes.' }
        @{ Name = 'Tensor.Add'; Area = 'Tensor'; DirectML = 'dml:ELEMENT_WISE_ADD' }
        @{ Name = 'Tensor.Subtract'; Area = 'Tensor'; DirectML = 'dml:ELEMENT_WISE_SUBTRACT' }
        @{ Name = 'Tensor.Multiply'; Area = 'Tensor'; DirectML = 'dml:ELEMENT_WISE_MULTIPLY'
           Why = 'Number by number. The matrix product is Tensor.Product.' }
        @{ Name = 'Tensor.Divide'; Area = 'Tensor'; DirectML = 'dml:ELEMENT_WISE_DIVIDE' }
        @{ Name = 'Tensor.SquareRoot'; Area = 'Tensor'; DirectML = 'dml:ELEMENT_WISE_SQRT' }
        @{ Name = 'Tensor.Erf'; Area = 'Tensor'; DirectML = 'dml:ELEMENT_WISE_ERF' }
        @{ Name = 'Tensor.Scale'; Area = 'Tensor'; DirectML = 'dml:ACTIVATION_LINEAR'
           Why = 'a x + b with the same a and b everywhere. DirectML files it under activations.' }
        @{ Name = 'Tensor.Relu'; Area = 'Tensor'; DirectML = 'dml:ACTIVATION_RELU' }
        @{ Name = 'Tensor.Sigmoid'; Area = 'Tensor'; DirectML = 'dml:ACTIVATION_SIGMOID' }
        @{ Name = 'Tensor.Tanh'; Area = 'Tensor'; DirectML = 'dml:ACTIVATION_TANH' }
        @{ Name = 'Tensor.Softmax'; Area = 'Tensor'; DirectML = 'dml:ACTIVATION_SOFTMAX' }
        @{ Name = 'Tensor.Convolve'; Area = 'Tensor'; DirectML = 'dml:CONVOLUTION' }
        @{ Name = 'Tensor.Product'; Area = 'Tensor'; DirectML = 'dml:GEMM'
           Why = 'The matrix product. DirectML names it after a BLAS routine, ONNX calls it MatMul.' }
        @{ Name = 'Tensor.Reduce'; Area = 'Tensor'; DirectML = 'dml:REDUCE' }
        @{ Name = 'Tensor.Slice'; Area = 'Tensor'; DirectML = 'dml:SLICE' }
        @{ Name = 'Tensor.Split'; Area = 'Tensor'; DirectML = 'dml:SPLIT' }
        @{ Name = 'Tensor.Join'; Area = 'Tensor'; DirectML = 'dml:JOIN' }
        @{ Name = 'Tensor.Pad'; Area = 'Tensor'; DirectML = 'dml:PADDING' }
        @{ Name = 'Tensor.Enlarge'; Area = 'Tensor'; DirectML = 'dml:UPSAMPLE_2D' }
        @{ Name = 'Tensor.Gather'; Area = 'Tensor'; DirectML = 'dml:GATHER' }
        @{ Name = 'Tensor.Normalize'; Area = 'Tensor'; DirectML = 'dml:MEAN_VARIANCE_NORMALIZATION1'
           Why = 'Group norm and layer norm are this one with other axes, and two different kernels on Hexagon.' }
    )
}
