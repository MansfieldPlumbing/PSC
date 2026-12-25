#requires -Version 7.4
# DirectML from PowerShell: build a graph, compile it, run it. Dot-source this file.
#   . transfer/directml-graph/DirectML.ps1
#   $map = [DmlMap]::Open("$PWD/transfer/directml-map"); $ctx = [D3D12Context]::new(-1); $g = [DmlGraph]::new($ctx, $map)
#   $x = $g.Input('x', (1, 1, 4, 8), 1); $g.Outputs.Add($g.SoftmaxLast($x)); $run = $g.Compile([Collections.Generic.Dictionary[string,byte[]]]::new())
# README.md goes on from there. Each file needs the types of the ones before it, so the order counts.
. (Join-Path $PSScriptRoot '../directml-map/Map.ps1')
. (Join-Path $PSScriptRoot 'Native.ps1')
. (Join-Path $PSScriptRoot 'Device.ps1')
. (Join-Path $PSScriptRoot 'Graph.ps1')
