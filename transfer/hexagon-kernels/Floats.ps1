# QEMU knows no qf32, the vector floats of the processors before V79, and stops at them. FloatStand puts ordinary steps in their place, so that kernels and programs with floats run there too. For tests alone.
# Needs PSC's HexagonExecution faculty (StepList).
#
# A qf32 is an IEEE float in the same place here, and each step rounds to the nearest. The processor keeps a few more bits between two steps and rounds its own way, so the last places differ on a phone.
# Registers and loops stay as they were; p0 is lost. Below r29 a few hundred bytes more than a vector's worth are used: nothing else may live there.
class FloatStand {
    static [bool] Is([hashtable]$step){[string]$op=[string]$step['Op'];return $op.Contains('qf32') -or $op.StartsWith('vcvt-')}
    # The steps with a call for each float step, and the routines behind them if there is one. Before packets are made.
    static [hashtable[]] Lower([hashtable[]]$steps){
        [bool]$any=$false;for([int]$i=0;$i -lt $steps.Length;$i++){$any=$any -or [FloatStand]::Is($steps[$i])};if(!$any){return $steps}
        [string]$tag='';for([int]$i=0;$i -lt $steps.Length -and $tag.Length -eq 0;$i++){if([string]$steps[$i]['Op'] -ceq 'label'){$tag=[string]$steps[$i]['Name']}}
        [StepList]$k=[StepList]::new($tag+'_stand');[Collections.Generic.List[string]]$used=[Collections.Generic.List[string]]::new()
        for([int]$i=0;$i -lt $steps.Length;$i++){
            [hashtable]$one=$steps[$i];if(![FloatStand]::Is($one)){$k.Steps.Add($one);continue};if($one.ContainsKey('Pack')){throw 'Packets of float steps can not be taken apart.'}
            [string]$op=[string]$one['Op'];if(!$used.Contains($op)){$used.Add($op)}
            # r0 = room at 128: what goes in, 256 bytes behind it the second, 512 what comes out
            $k.Store('store-d',0,29,-8);$k.Store('store',31,29,-16);[FloatStand]::Room($k);$k.Store('vstore',[int]$one['s'],0,0)
            if($op -ceq 'vconv-qf32-hf'){$k.Store('vstore',([int]$one['s']+1),0,128)};if($one.ContainsKey('t')){$k.Store('vstore',[int]$one['t'],0,256)}
            $k.Steps.Add(@{Op='call-direct';Label=($k.Name+'_'+$op)});$k.Load('vload',[int]$one['d'],0,512);if($op -ceq 'vmpy-hf-qf32'){$k.Load('vload',([int]$one['d']+1),0,640)};$k.Load('load',31,29,-16);$k.Load('load-d',0,29,-8)
        }
        for([int]$i=0;$i -lt $used.Count;$i++){[FloatStand]::Routine($k,$used.get_Item($i))}
        return $k.Steps.ToArray()
    }
    # Whole-number steps that take the same places in a packet, to count packets with. What they compute means nothing.
    static [hashtable[]] Like([hashtable[]]$steps){
        [Collections.Generic.List[hashtable]]$made=[Collections.Generic.List[hashtable]]::new()
        foreach($one in $steps){[hashtable]$step=$one.Clone();[string]$op=$step.Op
            if(![FloatStand]::Is($step)){}elseif($op -ceq 'vmpy-hf-qf32'){$step.Op='vmpy-ww-h-h'}elseif($op.StartsWith('vmpy')){$step.Op='vmpye-w-uh'}elseif($op.StartsWith('vadd')){$step.Op='vasr-wv'}elseif($op -ceq 'vconv-qf32-hf'){$step.Op='vasr-h-ww-rnd-sat';$step.v=$step.s;$step.s=[int]$step.s+1;$step.x=3}else{$step.Op='vasr-w';$step.t=3};$made.Add($step)}
        return $made.ToArray()
    }
    hidden static [void] Room([StepList]$k){$k.Imm(1,-128);$k.I('addi',0,29,-1024);$k.R3('and',0,0,1)}
    # One element after the other. Only r1 and p0 are lost, and r1 is the caller's to keep.
    hidden static [void] Routine([StepList]$k,[string]$op){
        $k.Label($op);for([int]$r=2;$r -lt 14;$r+=2){$k.Store('store-d',$r,29,-16-4*$r)}
        [int]$count=32;if($op -cin 'vmpy-hf-qf32','vcvt-h-hf','vcvt-hf-h'){$count=64}
        $k.I('addi',2,0,0);$k.Imm(13,$count);if($op -ceq 'vmpy-hf-qf32'){$k.Imm(12,0)};$k.Label($op+'_next')
        if($op -ceq 'vmpy-sf-qf32' -or $op -ceq 'vmpy-qf32'){$k.Load('load',3,2,0);$k.Load('load',4,2,256);$k.R3('sfmpy',3,3,4);$k.Store('store',3,2,512);$k.I('addi',2,2,4)}
        elseif($op -ceq 'vadd-qf32' -or $op -ceq 'vadd-qf32-sf' -or $op -ceq 'vadd-sf-qf32'){$k.Load('load',3,2,0);$k.Load('load',4,2,256);$k.R3('sfadd',3,3,4);$k.Store('store',3,2,512);$k.I('addi',2,2,4)}
        elseif($op -ceq 'vconv-qf32-sf'){$k.Load('load',3,2,0);$k.Store('store',3,2,512);$k.I('addi',2,2,4)}
        elseif($op -ceq 'vcvt-sf-w'){$k.Load('load',3,2,0);$k.R2('conv-w2sf',3,3);$k.Store('store',3,2,512);$k.I('addi',2,2,4)}
        elseif($op -ceq 'vcvt-w-sf'){$k.Load('load',3,2,0);$k.R2('conv-sf2w-chop',3,3);$k.Store('store',3,2,512);$k.I('addi',2,2,4)}
        elseif($op -ceq 'vcvt-hf-h'){[FloatStand]::LoadHalf($k,3,0);$k.I('asl-i',3,3,16);$k.I('asr-i',3,3,16);$k.R2('conv-w2sf',3,3);[FloatStand]::Half($k);$k.Store('store-h',3,2,512);$k.I('addi',2,2,2)}
        elseif($op -ceq 'vcvt-h-hf'){[FloatStand]::LoadHalf($k,3,0);[FloatStand]::Wide($k,3);$k.R2('conv-sf2w-chop',3,3);$k.Imm(4,32767);$k.R3('min',3,3,4);$k.Imm(4,-32768);$k.R3('max',3,3,4);$k.Store('store-h',3,2,512);$k.I('addi',2,2,2)}
        # even halves go with the first vector of the pair
        elseif($op -ceq 'vmpy-hf-qf32'){
            [FloatStand]::LoadHalf($k,3,0);[FloatStand]::Wide($k,3);[FloatStand]::LoadHalf($k,4,256);[FloatStand]::Wide($k,4);$k.R3('sfmpy',3,3,4)
            $k.Imm(7,1);$k.R3('and',7,12,7);$k.I('asl-i',7,7,7);$k.I('lsr-i',8,12,1);$k.I('asl-i',8,8,2);$k.R3('add',7,7,8);$k.R3('add',7,7,0);$k.Store('store',3,7,512);$k.I('addi',12,12,1);$k.I('addi',2,2,2)
        }elseif($op -ceq 'vconv-qf32-hf'){$k.Load('load',3,2,0);[FloatStand]::Half($k);$k.Store('store-h',3,2,512);$k.Load('load',3,2,128);[FloatStand]::Half($k);$k.Store('store-h',3,2,514);$k.I('addi',2,2,4)}
        else{throw "$op has no stand-in."}
        $k.I('addi',13,13,-1);$k.Imm(6,0);$k.R3('gt',0,13,6);$k.Steps.Add(@{Op='jump-p';u=0;Label=($k.Name+'_'+$op+'_next')})
        for([int]$r=2;$r -lt 14;$r+=2){$k.Load('load-d',$r,29,-16-4*$r)};$k.Op('return')
    }
    # r{x}: a half to a float. r5, r6 are lost
    hidden static [void] Wide([StepList]$k,[int]$x){
        $k.Imm(5,0x7FFF);$k.R3('and',5,$x,5);$k.R3('sub',$x,$x,5);$k.I('asl-i',$x,$x,16);$k.I('asl-i',5,5,13);$k.Imm(6,0x77800000);$k.R3('sfmpy',5,5,6);$k.R3('or',$x,$x,5)
    }
    # r3: a float to a half, the nearest, and of two as near the even one; what is too large becomes the pattern 7FFF, as on the phone. r4 to r8 are lost
    hidden static [void] Half([StepList]$k){
        $k.Imm(5,0x7FFFFFFF);$k.R3('and',5,3,5);$k.R3('sub',4,3,5);$k.I('lsr-i',4,4,16);$k.Imm(6,0x3F000000);$k.R3('sfadd',8,5,6);$k.R3('sub',8,8,6);$k.Imm(6,0x38800000);$k.R3('sub',3,5,6);$k.I('asr-i',3,3,31)
        $k.Imm(6,0x38000000);$k.R3('sub',5,5,6);$k.I('lsr-i',6,5,13);$k.Imm(7,1);$k.R3('and',6,6,7);$k.R3('add',5,5,6);$k.Imm(6,0xFFF);$k.R3('add',5,5,6);$k.I('lsr-i',5,5,13)
        $k.Imm(6,0x7BFF);$k.R3('sub',6,6,5);$k.I('asr-i',6,6,31);$k.Imm(7,0x7FFF);$k.R3('and',6,6,7);$k.R3('or',5,5,6);$k.R3('min',5,5,7)
        $k.R3('sub',8,8,5);$k.R3('and',8,8,3);$k.R3('add',5,5,8);$k.R3('or',3,4,5)
    }
    hidden static [void] LoadHalf([StepList]$k,[int]$x,[int]$offset){$k.Load('load-ub',$x,2,$offset);$k.Load('load-ub',9,2,($offset+1));$k.I('asl-i',9,9,8);$k.R3('or',$x,$x,9)}
}
