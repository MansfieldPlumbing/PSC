# x by strips of 64 columns: all rows of a pass of a strip stand one behind the other, 256 bytes of int32 each, and the next strip behind them. Some columns of x for all rows are one plain copy then, in and out, so x need not lie in fast memory as a whole. Needs Rows.ps1.
class StripKernels {
    # One row out of its strips: r2 pieces of 256 bytes, $Apart bytes from one to the next, one behind the other. Every byte as it is.
    # r0 = the row's piece in the first strip   r1 = where the row goes   r2 = strips, a multiple of 4. Both at multiples of 128. Ask the packer for group 32: a store then stands beside a load.
    static [hashtable[]] Row([string]$Name,[int]$Apart){
        [StepList]$k=[StepList]::new($Name);for([int]$s=0;$s -lt 4;$s++){if($s){$k.Imm(4,$s*$Apart);$k.R3('add',(10+$s),0,4)}else{$k.I('addi',10,0,0)}}
        $k.I('addi',1,1,1024);$k.Imm(4,4*$Apart);$k.I('lsr-i',5,2,2);$k.Loop(0,5,'strips');[int[]]$free=[int[]]::new(32);for([int]$i=0;$i -lt 32;$i++){$free[$i]=$i}
        [Weave]$w=[Weave]::WithLanes();for([int]$n=0;$n -lt 8;$n++){$w.Store($w.Load((10+($n -shr 1)),128*($n -band 1)),1,(128*$n-1024))};$w.Into($k,$free)
        for([int]$s=0;$s -lt 4;$s++){$k.R3('add',(10+$s),(10+$s),4)};$k.I('addi',1,1,1024);$k.Op('endloop0');$k.Op('return');return $k.Steps.ToArray()
    }
}
