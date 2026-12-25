#requires -Version 7.4
# Tables that turn two of ../hexagon-kernels' kernels into other functions. Load Kernels.ps1 first, for SigmoidTable and GeluTable themselves.
class KernelTables {
    # For Gelu: x sigmoid(Gain x), SiLU with a gain of 1 and QuickGELU with 1.702. Everything past Top counts as x or 0.
    # x comes in with 8,192 / Top for 1 and leaves with twice that. 64 straight pieces of t sigmoid(-Gain t).
    static [byte[]] Swish([double]$Gain,[double]$Top){
        $bytes=[byte[]]::new(256); [double]$wide=$Top/64
        for([int]$n=0;$n -lt 64;$n++){
            [double]$a=$n*$wide; [double]$y0=$a/(1+[Math]::Exp($Gain*$a)); [double]$b=$a+$wide; [double]$y1=$b/(1+[Math]::Exp($Gain*$b)); [double]$c=$a+$wide/2; [double]$mid=$c/(1+[Math]::Exp($Gain*$c))-($y0+$y1)/2
            [KernelTables]::Write($bytes,$n,[Math]::Round(131072/$Top*($y0+$mid/2)+4),[Math]::Round(131072/$Top*($y1-$y0)))
        }
        return $bytes
    }
    # For NormGlu: the gate itself, 32,767 for its largest value. The kernel then multiplies two live tensors.
    static [byte[]] Line(){
        $bytes=[byte[]]::new(256)
        for([int]$n=0;$n -lt 64;$n++){ [int]$k=$n -lt 32 ? $n : $n-64; [double]$y0=1024.0*$k; [double]$y1=[Math]::Min(32767.5,1024.0*($k+1)); [KernelTables]::Write($bytes,$n,$y0,[Math]::Round($y1-$y0)) }
        return $bytes
    }
    # For NormGlu with its values held at the top: tanh of the gate, which comes in with 8,192 for 1.
    static [byte[]] Tanh(){
        $bytes=[byte[]]::new(256)
        for([int]$n=0;$n -lt 64;$n++){ [int]$k=$n -lt 32 ? $n : $n-64; [double]$y0=32767*[Math]::Tanh($k/8.0); [double]$y1=32767*[Math]::Tanh(($k+1)/8.0); [KernelTables]::Write($bytes,$n,[Math]::Round($y0),[Math]::Round($y1-$y0)) }
        return $bytes
    }
    # vlut16 takes pieces 0 to 31 from the even halfwords and 32 to 63 from the odd ones; the rises stand 128 bytes further on.
    hidden static [void] Write([byte[]]$Bytes,[int]$Piece,[double]$Value,[double]$Rise){
        [int]$at=$Piece -lt 32 ? 4*$Piece : 4*($Piece-32)+2
        [BitConverter]::GetBytes([int16][Math]::Clamp($Value,-32768,32767)).CopyTo($Bytes,$at); [BitConverter]::GetBytes([int16]$Rise).CopyTo($Bytes,128+$at)
    }
}
