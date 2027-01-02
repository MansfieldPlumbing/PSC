#requires -Version 7.4
# DirectML's operators as compute shaders in SPIR-V, for any chip with Vulkan 1.1. Written straight as SPIR-V words: no shader compiler and no SDK.
#   . transfer/directml-map/Map.ps1; . transfer/spirv-kernels/Kernels.ps1
#   $plan = [SpirvKernels]::Plan($call)          # a call of the map's graphs, or one that $map.Read took from a graph just described
#   $plan.Steps[0].Kernel.Words()                # the shader; the step also has its numbers, its buffers and how many groups to start
# Tensors lie as DirectML has them, in 32 or 16-bit floats; sums are always 32-bit. Sizes and strides are push constants, so one shader serves every
# shape. Vulkan.ps1 runs plans, Test-Kernels.ps1 checks them, README.md says what is known and what isn't.

enum SpirvOp {
    ExtInstImport=11; ExtInst=12; MemoryModel=14; EntryPoint=15; ExecutionMode=16; Capability=17; TypeVoid=19; TypeBool=20; TypeInt=21; TypeFloat=22; TypeVector=23
    TypeArray=28; TypeRuntimeArray=29; TypeStruct=30; TypePointer=32; TypeFunction=33; Constant=43; ConstantComposite=44; Function=54; FunctionEnd=56; Variable=59
    Load=61; Store=62; AccessChain=65; Decorate=71; MemberDecorate=72; CompositeConstruct=80; CompositeExtract=81; ConvertUToF=112; FConvert=115; Bitcast=124
    FNegate=127; IAdd=128; FAdd=129; ISub=130; FSub=131; IMul=132; FMul=133; UDiv=134; FDiv=136; UMod=137; VectorTimesScalar=142
    LogicalOr=166; LogicalAnd=167; Select=169; IEqual=170; UGreaterThanEqual=174; ULessThan=176; SLessThan=177; FOrdLessThan=184
    ControlBarrier=224; LoopMerge=246; SelectionMerge=247; Label=248; Branch=249; BranchConditional=250; Return=253
}
# A result in a shader. Kind: u is a 32-bit whole number, f a 32-bit float, v four of those, b yes or no.
class SpirvValue { [uint32]$Id; [char]$Kind; SpirvValue([uint32]$Id,[char]$Kind){ $this.Id=$Id; $this.Kind=$Kind } }
class SpirvLoop { [uint32]$Counter; [uint32]$Head; [uint32]$Next; [uint32]$After; [SpirvValue]$Step; [SpirvValue]$At }

# Writes one compute shader with 64 threads to a group. The words are gathered by section, because SPIR-V wants them in a fixed order.
class SpirvCode {
    [uint32]$Free=1
    [Collections.Generic.List[uint32]]$Marks=[Collections.Generic.List[uint32]]::new(); [Collections.Generic.List[uint32]]$Types=[Collections.Generic.List[uint32]]::new()
    [Collections.Generic.List[uint32]]$Locals=[Collections.Generic.List[uint32]]::new(); [Collections.Generic.List[uint32]]$Body=[Collections.Generic.List[uint32]]::new()
    [Collections.Generic.Dictionary[string,uint32]]$Known=[Collections.Generic.Dictionary[string,uint32]]::new([StringComparer]::Ordinal)
    [Collections.Generic.Dictionary[string,SpirvValue]]$Numbers=[Collections.Generic.Dictionary[string,SpirvValue]]::new([StringComparer]::Ordinal)
    [string[]]$Pushed; [uint32]$PushVariable; [uint32]$Math; [bool]$Halves
    [Collections.Generic.List[uint32]]$Entry=[Collections.Generic.List[uint32]]::new()
    [Collections.Generic.Dictionary[int,uint32]]$Buffers=[Collections.Generic.Dictionary[int,uint32]]::new(); [Collections.Generic.Dictionary[int,char]]$Holds=[Collections.Generic.Dictionary[int,char]]::new()

    # Pushed names the shader's numbers in the order in which the caller gives them; a float's name starts with '~'.
    SpirvCode([string[]]$Pushed){
        $this.Pushed=$Pushed; $this.Math=$this.Take(); $fields=[uint32[]]::new($Pushed.Length)
        for([int]$k=0;$k -lt $Pushed.Length;$k++){ $fields[$k]=$this.Type($Pushed[$k][0] -eq '~' ? 'f' : 'u') }
        $block=$this.Take(); [SpirvCode]::Write($this.Types,[SpirvOp]::TypeStruct,@($block)+$fields); [SpirvCode]::Write($this.Marks,[SpirvOp]::Decorate,@($block,2))
        for([int]$k=0;$k -lt $Pushed.Length;$k++){ [SpirvCode]::Write($this.Marks,[SpirvOp]::MemberDecorate,@($block,$k,35,(4*$k))) }
        $pointer=$this.Take(); [SpirvCode]::Write($this.Types,[SpirvOp]::TypePointer,@($pointer,9,$block)); $this.PushVariable=$this.Take(); [SpirvCode]::Write($this.Types,[SpirvOp]::Variable,@($pointer,$this.PushVariable,9))
    }
    [uint32] Take(){ return $this.Free++ }
    static [void] Write([Collections.Generic.List[uint32]]$To,[SpirvOp]$Op,[uint32[]]$Operands){ $To.Add([uint32]((($Operands.Length+1) -shl 16) -bor [int]$Op)); $To.AddRange($Operands) }
    [void] Do([SpirvOp]$Op,[uint32[]]$Operands){ [SpirvCode]::Write($this.Body,$Op,$Operands) }
    static [uint32[]] Text([string]$Text){ $bytes=[byte[]]::new(($Text.Length+4) -band -4); $null=[Text.Encoding]::ASCII.GetBytes($Text,0,$Text.Length,$bytes,0); $words=[uint32[]]::new($bytes.Length/4); [Buffer]::BlockCopy($bytes,0,$words,0,$bytes.Length); return $words }

    # u, f, v, b as above; h a 16-bit float, 3 three whole numbers, p a pair of floats.
    [uint32] Type([string]$Name){
        [uint32]$id=0; if($this.Known.TryGetValue($Name,[ref]$id)){ return $id }
        $made=switch -CaseSensitive ($Name){
            'u' { [SpirvOp]::TypeInt; 32; 0 }  'f' { [SpirvOp]::TypeFloat; 32 }  'h' { $this.Halves=$true; [SpirvOp]::TypeFloat; 16 }  'b' { [SpirvOp]::TypeBool }  'void' { [SpirvOp]::TypeVoid }
            'v' { [SpirvOp]::TypeVector; $this.Type('f'); 4 }  '3' { [SpirvOp]::TypeVector; $this.Type('u'); 3 }  'main' { [SpirvOp]::TypeFunction; $this.Type('void') }
        }
        $id=$this.Take(); $this.Known[$Name]=$id; [SpirvCode]::Write($this.Types,$made[0],@($id)+@($made | Select-Object -Skip 1)); return $id
    }
    [uint32] Pointer([uint32]$Class,[uint32]$To){
        [uint32]$id=0; [string]$name="pointer $Class $To"; if($this.Known.TryGetValue($name,[ref]$id)){ return $id }
        $id=$this.Take(); $this.Known[$name]=$id; [SpirvCode]::Write($this.Types,[SpirvOp]::TypePointer,@($id,$Class,$To)); return $id
    }
    [SpirvValue] Fixed([char]$Kind,[uint32]$Bits){
        [uint32]$id=0; [string]$name="$Kind $Bits"; if($this.Known.TryGetValue($name,[ref]$id)){ return [SpirvValue]::new($id,$Kind) }
        $type=$this.Type($Kind); $id=$this.Take(); $this.Known[$name]=$id; [SpirvCode]::Write($this.Types,[SpirvOp]::Constant,@($type,$id,$Bits)); return [SpirvValue]::new($id,$Kind)
    }
    [SpirvValue] U([long]$Number){ return $this.Fixed('u',[uint32]($Number -band 0xffffffffL)) }
    [SpirvValue] F([double]$Number){ return $this.Fixed('f',[BitConverter]::SingleToUInt32Bits([float]$Number)) }
    [SpirvValue] V([double]$Number){                       # four times the same
        $one=$this.F($Number); [uint32]$id=0; [string]$name="v of $($one.Id)"; if(!$this.Known.TryGetValue($name,[ref]$id)){ $type=$this.Type('v'); $id=$this.Take(); $this.Known[$name]=$id; [SpirvCode]::Write($this.Types,[SpirvOp]::ConstantComposite,@($type,$id,$one.Id,$one.Id,$one.Id,$one.Id)) }
        return [SpirvValue]::new($id,'v')
    }
    # A result of an operation on these.
    [SpirvValue] Make([SpirvOp]$Op,[char]$Kind,[SpirvValue[]]$From){ $id=$this.Take(); $this.Do($Op,@($this.Type($Kind),$id)+@($From.Id)); return [SpirvValue]::new($id,$Kind) }
    hidden [bool] IsWhole([SpirvValue]$a){ return $a.Kind -ceq 'u' }
    [SpirvValue] Add([SpirvValue]$a,[SpirvValue]$b){ return $this.Make(($this.IsWhole($a) ? 'IAdd' : 'FAdd'),$a.Kind,@($a,$b)) }
    [SpirvValue] Subtract([SpirvValue]$a,[SpirvValue]$b){ return $this.Make(($this.IsWhole($a) ? 'ISub' : 'FSub'),$a.Kind,@($a,$b)) }
    [SpirvValue] Multiply([SpirvValue]$a,[SpirvValue]$b){ if($a.Kind -ceq 'v' -and $b.Kind -ceq 'f'){ return $this.Make('VectorTimesScalar','v',@($a,$b)) }; return $this.Make(($this.IsWhole($a) ? 'IMul' : 'FMul'),$a.Kind,@($a,$b)) }
    [SpirvValue] Divide([SpirvValue]$a,[SpirvValue]$b){ return $this.Make(($this.IsWhole($a) ? 'UDiv' : 'FDiv'),$a.Kind,@($a,$b)) }
    [SpirvValue] Rest([SpirvValue]$a,[SpirvValue]$b){ return $this.Make('UMod','u',@($a,$b)) }
    [SpirvValue] Less([SpirvValue]$a,[SpirvValue]$b){ return $this.Make(($this.IsWhole($a) ? 'ULessThan' : 'FOrdLessThan'),'b',@($a,$b)) }
    [SpirvValue] Below([SpirvValue]$a){ return $this.Make('SLessThan','b',@($a,$this.U(0))) }                                   # a whole number read with a sign
    [SpirvValue] Same([SpirvValue]$a,[SpirvValue]$b){ return $this.Make('IEqual','b',@($a,$b)) }
    [SpirvValue] Both([SpirvValue]$a,[SpirvValue]$b){ return $this.Make('LogicalAnd','b',@($a,$b)) }
    [SpirvValue] Pick([SpirvValue]$If,[SpirvValue]$a,[SpirvValue]$b){ return $this.Make('Select',$a.Kind,@($If,$a,$b)) }
    [SpirvValue] Float([SpirvValue]$a){ return $this.Make('ConvertUToF','f',@($a)) }
    [SpirvValue] Four([SpirvValue[]]$Parts){ return $this.Make('CompositeConstruct','v',$Parts) }
    [SpirvValue] Part([SpirvValue]$From,[int]$Which){ $id=$this.Take(); $this.Do('CompositeExtract',@($this.Type('f'),$id,$From.Id,$Which)); return [SpirvValue]::new($id,'f') }
    # One of GLSL's functions, by its number in the GLSL.std.450 set.
    [SpirvValue] Apply([int]$Number,[SpirvValue[]]$From){ $id=$this.Take(); $this.Do('ExtInst',@($this.Type($From[0].Kind),$id,$this.Math,$Number)+@($From.Id)); return [SpirvValue]::new($id,$From[0].Kind) }
    [SpirvValue] Least([SpirvValue]$a,[SpirvValue]$b){ return $this.Apply(($this.IsWhole($a) ? 38 : 37),@($a,$b)) }
    [SpirvValue] Most([SpirvValue]$a,[SpirvValue]$b){ return $this.Apply(($this.IsWhole($a) ? 41 : 40),@($a,$b)) }
    # a b + c
    [SpirvValue] Chain([SpirvValue]$a,[SpirvValue]$b,[SpirvValue]$c){ return $this.Add($this.Multiply($a,$b),$c) }

    # A pushed number by its name.
    [SpirvValue] Pushes([string]$Name){
        $have=$null; if($this.Numbers.TryGetValue($Name,[ref]$have)){ return $have }
        [int]$at=[Array]::IndexOf($this.Pushed,$Name); [char]$kind='u'; if($at -lt 0){ $at=[Array]::IndexOf($this.Pushed,"~$Name"); $kind='f' }; if($at -lt 0){ throw [ArgumentException]::new("This shader gets no number '$Name'.") }
        # Read before anything else in the shader, so that every place in it may use the result.
        $pointer=$this.Pointer(9,$this.Type($kind)); $index=$this.U($at); $address=$this.Take(); $id=$this.Take()
        [SpirvCode]::Write($this.Entry,'AccessChain',@($pointer,$address,$this.PushVariable,$index.Id)); [SpirvCode]::Write($this.Entry,'Load',@($this.Type($kind),$id,$address))
        $have=[SpirvValue]::new($id,$kind); $this.Numbers[$Name]=$have; return $have
    }
    # Buffer number Binding, of f, h or u. What a shader only reads is marked so.
    [void] Buffer([int]$Binding,[char]$Of,[bool]$Written){
        $array=$this.Take(); $element=$this.Type($Of); [SpirvCode]::Write($this.Types,'TypeRuntimeArray',@($array,$element)); [SpirvCode]::Write($this.Marks,'Decorate',@($array,6,($Of -ceq 'h' ? 2 : 4)))
        $block=$this.Take(); [SpirvCode]::Write($this.Types,'TypeStruct',@($block,$array)); [SpirvCode]::Write($this.Marks,'Decorate',@($block,2)); [SpirvCode]::Write($this.Marks,'MemberDecorate',@($block,0,35,0))
        if(!$Written){ [SpirvCode]::Write($this.Marks,'MemberDecorate',@($block,0,24)) }
        $pointer=$this.Pointer(12,$block); $id=$this.Take(); [SpirvCode]::Write($this.Types,'Variable',@($pointer,$id,12)); [SpirvCode]::Write($this.Marks,'Decorate',@($id,34,0)); [SpirvCode]::Write($this.Marks,'Decorate',@($id,33,$Binding))
        $this.Buffers[$Binding]=$id; $this.Holds[$Binding]=$Of
    }
    hidden [uint32] Place([int]$Binding,[SpirvValue]$At){ $pointer=$this.Pointer(12,$this.Type($this.Holds[$Binding])); $id=$this.Take(); $this.Do('AccessChain',@($pointer,$id,$this.Buffers[$Binding],$this.U(0).Id,$At.Id)); return $id }
    [SpirvValue] Read([int]$Binding,[SpirvValue]$At){
        $place=$this.Place($Binding,$At); [char]$of=$this.Holds[$Binding]; $id=$this.Take(); $this.Do('Load',@($this.Type($of),$id,$place)); if($of -cne 'h'){ return [SpirvValue]::new($id,$of) }
        return $this.Make('FConvert','f',@([SpirvValue]::new($id,'h')))
    }
    [void] Write([int]$Binding,[SpirvValue]$At,[SpirvValue]$Value){
        $place=$this.Place($Binding,$At); [uint32]$id=$Value.Id
        if($this.Holds[$Binding] -ceq 'h'){ $id=$this.Take(); $this.Do('FConvert',@($this.Type('h'),$id,$Value.Id)); [SpirvCode]::Write($this.Marks,'Decorate',@($id,39,0)) }   # rounded to the nearest
        $this.Do('Store',@($place,$id))
    }
    # A variable of one thread. Drivers turn these into registers.
    [SpirvValue] Variable([SpirvValue]$Start){ $pointer=$this.Pointer(7,$this.Type($Start.Kind)); $id=$this.Take(); [SpirvCode]::Write($this.Locals,'Variable',@($pointer,$id,7)); $this.Do('Store',@($id,$Start.Id)); return [SpirvValue]::new($id,$Start.Kind) }
    [SpirvValue] Get([SpirvValue]$Variable){ $id=$this.Take(); $this.Do('Load',@($this.Type($Variable.Kind),$id,$Variable.Id)); return [SpirvValue]::new($id,$Variable.Kind) }
    [void] Set([SpirvValue]$Variable,[SpirvValue]$Value){ $this.Do('Store',@($Variable.Id,$Value.Id)) }
    [void] Increase([SpirvValue]$Variable,[SpirvValue]$By){ $this.Set($Variable,$this.Add($this.Get($Variable),$By)) }
    # Memory that the 64 threads of a group share: one float for each.
    [uint32] Shared(){
        $array=$this.Take(); $element=$this.Type('f'); $many=$this.U(64); [SpirvCode]::Write($this.Types,'TypeArray',@($array,$element,$many.Id)); $pointer=$this.Pointer(4,$array); $id=$this.Take(); [SpirvCode]::Write($this.Types,'Variable',@($pointer,$id,4)); return $id
    }
    hidden [uint32] PlaceShared([uint32]$Memory,[SpirvValue]$At){ $pointer=$this.Pointer(4,$this.Type('f')); $id=$this.Take(); $this.Do('AccessChain',@($pointer,$id,$Memory,$At.Id)); return $id }
    [void] Barrier(){ $group=$this.U(2); $order=$this.U(264); $this.Do('ControlBarrier',@($group.Id,$group.Id,$order.Id)) }
    # Adds up, or takes the largest of, what each thread of the group holds. Every thread gets the result.
    [SpirvValue] Gather([uint32]$Memory,[SpirvValue]$Mine,[bool]$Largest){
        $this.Do('Store',@($this.PlaceShared($Memory,$this.Thread()),$Mine.Id)); $this.Barrier(); $first=$this.If($this.Same($this.Thread(),$this.U(0))); $zero=$this.PlaceShared($Memory,$this.U(0))
        $id=$this.Take(); $this.Do('Load',@($this.Type('f'),$id,$zero)); $sum=$this.Variable([SpirvValue]::new($id,'f')); $loop=$this.For($this.U(1),$this.U(64),$this.U(1)); $place=$this.PlaceShared($Memory,$loop.At); $id=$this.Take(); $this.Do('Load',@($this.Type('f'),$id,$place))
        $one=[SpirvValue]::new($id,'f'); if($Largest){ $this.Set($sum,$this.Most($this.Get($sum),$one)) }else{ $this.Increase($sum,$one) }; $this.EndFor($loop); $this.Do('Store',@($zero,$this.Get($sum).Id)); $this.EndIf($first); $this.Barrier()
        $zero=$this.PlaceShared($Memory,$this.U(0)); $id=$this.Take(); $this.Do('Load',@($this.Type('f'),$id,$zero)); $all=[SpirvValue]::new($id,'f'); $this.Barrier(); return $all
    }

    # for(at=From; at<To; at+=Step)
    [SpirvLoop] For([SpirvValue]$From,[SpirvValue]$To,[SpirvValue]$Step){
        $l=[SpirvLoop]::new(); $l.Counter=$this.Variable($From).Id; $l.Step=$Step; $l.Head=$this.Take(); $l.Next=$this.Take(); $l.After=$this.Take(); [uint32]$test=$this.Take(); [uint32]$inside=$this.Take()
        $this.Do('Branch',@($l.Head)); $this.Do('Label',@($l.Head)); $this.Do('LoopMerge',@($l.After,$l.Next,0)); $this.Do('Branch',@($test)); $this.Do('Label',@($test))
        $l.At=$this.Get([SpirvValue]::new($l.Counter,'u')); $this.Do('BranchConditional',@($this.Less($l.At,$To).Id,$inside,$l.After)); $this.Do('Label',@($inside)); return $l
    }
    [SpirvLoop] For([SpirvValue]$To){ return $this.For($this.U(0),$To,$this.U(1)) }
    [void] EndFor([SpirvLoop]$l){ $this.Do('Branch',@($l.Next)); $this.Do('Label',@($l.Next)); $this.Set([SpirvValue]::new($l.Counter,'u'),$this.Add($l.At,$l.Step)); $this.Do('Branch',@($l.Head)); $this.Do('Label',@($l.After)) }
    [uint32] If([SpirvValue]$Holds){ [uint32]$inside=$this.Take(); [uint32]$end=$this.Take(); $this.Do('SelectionMerge',@($end,0)); $this.Do('BranchConditional',@($Holds.Id,$inside,$end)); $this.Do('Label',@($inside)); return $end }
    [void] EndIf([uint32]$End){ $this.Do('Branch',@($End)); $this.Do('Label',@($End)) }

    # What Vulkan says about this thread: its group's place, how many groups there are, its own number in the group.
    hidden [SpirvValue] Given([string]$Name,[int]$Built,[string]$Type,[int]$Part){
        $have=$null; if($this.Numbers.TryGetValue("$Name $Part",[ref]$have)){ return $have }
        [uint32]$variable=0; if(!$this.Known.TryGetValue("given $Name",[ref]$variable)){ $pointer=$this.Pointer(1,$this.Type($Type)); $variable=$this.Take(); $this.Known["given $Name"]=$variable; [SpirvCode]::Write($this.Types,'Variable',@($pointer,$variable,1)); [SpirvCode]::Write($this.Marks,'Decorate',@($variable,11,$Built)) }
        $id=$this.Take(); [SpirvCode]::Write($this.Entry,'Load',@($this.Type($Type),$id,$variable)); if($Type -ceq '3'){ $whole=$id; $id=$this.Take(); [SpirvCode]::Write($this.Entry,'CompositeExtract',@($this.Type('u'),$id,$whole,$Part)) }
        $have=[SpirvValue]::new($id,'u'); $this.Numbers["$Name $Part"]=$have; return $have
    }
    [SpirvValue] Thread(){ return $this.Given('thread',29,'u',0) }
    [SpirvValue] Group(){ return $this.Chain($this.Given('group',26,'3',1),$this.Given('groups',24,'3',0),$this.Given('group',26,'3',0)) }          # groups stand in rows, because Vulkan promises no more than 65,535 one way
    [SpirvValue] Each(){ return $this.Chain($this.Group(),$this.U(64),$this.Thread()) }

    [byte[]] Finish(){
        $main=$this.Type('main'); $void=$this.Type('void'); $entryId=$this.Take(); $label=$this.Take(); $all=[Collections.Generic.List[uint32]]::new()
        $all.AddRange([uint32[]]@(0x07230203,0x00010300,0,0,0)); [SpirvCode]::Write($all,'Capability',@(1)); if($this.Halves){ [SpirvCode]::Write($all,'Capability',@(4433)) }      # Shader, StorageBuffer16BitAccess
        [SpirvCode]::Write($all,'ExtInstImport',@($this.Math)+[SpirvCode]::Text('GLSL.std.450')); [SpirvCode]::Write($all,'MemoryModel',@(0,1))
        $faces=[Collections.Generic.List[uint32]]::new(); foreach($name in 'thread','group','groups'){ [uint32]$id=0; if($this.Known.TryGetValue("given $name",[ref]$id)){ $faces.Add($id) } }
        [SpirvCode]::Write($all,'EntryPoint',@(5,$entryId)+[SpirvCode]::Text('main')+$faces.ToArray()); [SpirvCode]::Write($all,'ExecutionMode',@($entryId,17,64,1,1))
        $all.AddRange($this.Marks); $all.AddRange($this.Types); [SpirvCode]::Write($all,'Function',@($void,$entryId,0,$main)); [SpirvCode]::Write($all,'Label',@($label)); $all.AddRange($this.Locals); $all.AddRange($this.Entry); $all.AddRange($this.Body)
        [SpirvCode]::Write($all,'Return',@()); [SpirvCode]::Write($all,'FunctionEnd',@()); $all[3]=$this.Free
        $bytes=[byte[]]::new(4*$all.Count); [Buffer]::BlockCopy($all.ToArray(),0,$bytes,0,$bytes.Length); return $bytes
    }
}

# One shader: which kernel, what number formats its buffers have, and what it does.
class SpirvKernel {
    [string]$Name; [string]$Does; [char]$In; [char]$Out          # f for 32-bit floats, h for 16
    hidden [byte[]]$Made
    SpirvKernel([string]$Name,[string]$Does,[char]$In,[char]$Out){ $this.Name=$Name; $this.Does=$Does; $this.In=$In; $this.Out=$Out }
    [byte[]] Words(){ if(!$this.Made){ $this.Made=[SpirvKernels]::Write($this) }; return $this.Made }
    [string] ToString(){ return "$($this.Name)$($this.Does ? " $($this.Does)" : '') $($this.In)$($this.Out)" }
}
# A buffer of a step: the call's input (i) or output (o) of that number, or a buffer that lives only as long as the plan (t).
class SpirvBuffer { [char]$Kind; [int]$Number; SpirvBuffer([char]$Kind,[int]$Number){ $this.Kind=$Kind; $this.Number=$Number } [string] ToString(){ return "$($this.Kind)$($this.Number)" } }
class SpirvStep { [SpirvKernel]$Kernel; [byte[]]$Numbers; [SpirvBuffer[]]$Buffers; [uint32]$GroupsX; [uint32]$GroupsY; [string] ToString(){ return "$($this.Kernel) on $($this.Buffers -join ' '), $($this.GroupsX) x $($this.GroupsY) groups" } }
# The steps of one call, in order. Each waits for the one before it. Temporary says how many bytes each t buffer needs.
class SpirvPlan { [Collections.Generic.List[SpirvStep]]$Steps=[Collections.Generic.List[SpirvStep]]::new(); [Collections.Generic.List[long]]$Temporary=[Collections.Generic.List[long]]::new() }

class SpirvKernels {
    # The numbers each kernel gets, in order. Stride 0 repeats an axis. At most 32 of them: 128 bytes is what every Vulkan has.
    static [hashtable]$Numbers=@{
        'binary'     = 'Count','SizeC','SizeH','SizeW','AN','AC','AH','AW','BN','BC','BH','BW'
        'unary'      = 'Count','SizeC','SizeH','SizeW','XN','XC','XH','XW','~Scale','~Bias','~Alpha','~Beta'
        'copy'       = 'Count','SizeC','SizeH','SizeW','From','XN','XC','XH','XW','To','ON','OC','OH','OW'
        'pad'        = 'Count','SizeC','SizeH','SizeW','InN','InC','InH','InW','AtN','AtC','AtH','AtW','~Value'
        'upsample'   = 'Count','SizeC','SizeH','SizeW','InH','InW','ScaleH','ScaleW'
        'gather'     = 'Count','Inner','Many','Axis'
        'matmul'     = 'Count','Rows','Cols','Inner','Heads','AN','AC','AI','AK','BN','BC','BK','BJ','CN','CC','CI','CJ','~Alpha','~Beta'
        'conv'       = 'Count','OutC','OutH','OutW','InC','InH','InW','KernelH','KernelW','StrideH','StrideW','DilationH','DilationW','PadH','PadW','GroupIn','GroupOut'
        'conv-back'  = 'Count','OutC','OutH','OutW','InC','InH','InW','KernelH','KernelW','StrideH','StrideW','DilationH','DilationW','PadH','PadW','GroupIn','GroupOut'
        'softmax'    = 'Rows','Length'
        'reduce'     = 'Count','Inner','Axis','Parts','~Scale'
        'norm-rows'  = 'Rows','Length','SizeC','SizeH','SizeW','SN','SC','SH','SW','BN','BC','BH','BW','~Epsilon','~Spread'
        'norm-sums'  = 'Rows','Length','Parts'
        'norm-join'  = 'Rows','Length','Parts','~Epsilon','~Spread'
        'norm-apply' = 'Rows','Length','SizeC','SizeH','SizeW','SN','SC','SH','SW','BN','BC','BH','BW'
    }

    # ---- The shaders ----
    static [byte[]] Write([SpirvKernel]$Kernel){
        $c=[SpirvCode]::new([SpirvKernels]::Numbers[$Kernel.Name])
        switch($Kernel.Name){
            'binary' { [SpirvKernels]::Binary($c,$Kernel) }  'unary' { [SpirvKernels]::Unary($c,$Kernel) }  'copy' { [SpirvKernels]::Copy($c,$Kernel) }  'pad' { [SpirvKernels]::Pad($c,$Kernel) }
            'upsample' { [SpirvKernels]::Upsample($c,$Kernel) }  'gather' { [SpirvKernels]::Gather($c,$Kernel) }  'matmul' { [SpirvKernels]::Matmul($c,$Kernel) }  'conv' { [SpirvKernels]::Conv($c,$Kernel) }
            'conv-back' { [SpirvKernels]::ConvBack($c,$Kernel) }  'softmax' { [SpirvKernels]::Softmax($c,$Kernel) }  'reduce' { [SpirvKernels]::Reduce($c,$Kernel) }  'norm-rows' { [SpirvKernels]::NormRows($c,$Kernel) }
            'norm-sums' { [SpirvKernels]::NormSums($c,$Kernel) }  'norm-join' { [SpirvKernels]::NormJoin($c,$Kernel) }  'norm-apply' { [SpirvKernels]::NormApply($c,$Kernel) }
            default { throw [ArgumentException]::new("There is no kernel '$($Kernel.Name)'.") }
        }
        return $c.Finish()
    }
    # Element At of a tensor in order, as its place on four axes.
    hidden static [SpirvValue[]] Axes([SpirvCode]$c,[SpirvValue]$At){
        $w=$c.Rest($At,$c.Pushes('SizeW')); $rows=$c.Divide($At,$c.Pushes('SizeW')); $h=$c.Rest($rows,$c.Pushes('SizeH')); $planes=$c.Divide($rows,$c.Pushes('SizeH')); return [SpirvValue[]]@($c.Divide($planes,$c.Pushes('SizeC')),$c.Rest($planes,$c.Pushes('SizeC')),$h,$w)
    }
    # The same place in a tensor whose strides are pushed as {Name}N, C, H, W.
    hidden static [SpirvValue] Along([SpirvCode]$c,[SpirvValue[]]$Axes,[string]$Name){
        $at=$c.Multiply($Axes[0],$c.Pushes("${Name}N")); $at=$c.Chain($Axes[1],$c.Pushes("${Name}C"),$at); $at=$c.Chain($Axes[2],$c.Pushes("${Name}H"),$at); return $c.Chain($Axes[3],$c.Pushes("${Name}W"),$at)
    }
    # Sigmoid and the rest of one number.
    hidden static [SpirvValue] Function([SpirvCode]$c,[string]$Name,[SpirvValue]$x){
        switch($Name){
            'line' { return $c.Chain($c.Pushes('Alpha'),$x,$c.Pushes('Beta')) }
            'sigmoid' { return $c.Divide($c.F(1),$c.Add($c.F(1),$c.Apply(27,@($c.Make('FNegate','f',@($x))))))  }
            'relu' { return $c.Most($x,$c.F(0)) }
            'tanh' { return $c.Apply(21,@($c.Apply(43,@($x,$c.F(-12),$c.F(12))))) }       # held at 12, where a float's tanh is 1: some drivers divide infinities past 88
            'root' { return $c.Apply(31,@($x)) }
            'exp' { return $c.Apply(27,@($x)) }
            'log' { return $c.Apply(28,@($x)) }
            'abs' { return $c.Apply(4,@($x)) }
            'same' { return $x }
            'erf' {      # Abramowitz and Stegun 7.1.26, right to 0.0000002
                $size=$c.Apply(4,@($x)); $t=$c.Divide($c.F(1),$c.Chain($c.F(0.3275911),$size,$c.F(1))); $sum=$c.Chain($c.F(1.061405429),$t,$c.F(-1.453152027)); foreach($one in 1.421413741,-0.284496736,0.254829592){ $sum=$c.Chain($sum,$t,$c.F($one)) }
                $tail=$c.Multiply($c.Multiply($sum,$t),$c.Apply(27,@($c.Make('FNegate','f',@($c.Multiply($size,$size)))))); $y=$c.Subtract($c.F(1),$tail); return $c.Pick($c.Less($x,$c.F(0)),$c.Make('FNegate','f',@($y)),$y)
            }
        }
        throw [ArgumentException]::new("There is no function '$Name'.")
    }
    # 'plain' reads tensors that lie in order. It saves three divisions a number, and a GPU has no instruction for those: on Adreno a shader of 250 instructions becomes one of 50.
    hidden static [void] Binary([SpirvCode]$c,[SpirvKernel]$k){
        $c.Buffer(0,$k.In,$false); $c.Buffer(1,$k.In,$false); $c.Buffer(2,$k.Out,$true); $at=$c.Each(); $in=$c.If($c.Less($at,$c.Pushes('Count'))); $first=$at; $second=$at; if(!$k.Does.EndsWith(' plain')){ $axes=[SpirvKernels]::Axes($c,$at); $first=[SpirvKernels]::Along($c,$axes,'A'); $second=[SpirvKernels]::Along($c,$axes,'B') }
        $a=$c.Read(0,$first); $b=$c.Read(1,$second); $y=switch($k.Does.Split(' ')[0]){ 'add' { $c.Add($a,$b) } 'subtract' { $c.Subtract($a,$b) } 'multiply' { $c.Multiply($a,$b) } 'divide' { $c.Divide($a,$b) } 'least' { $c.Least($a,$b) } 'most' { $c.Most($a,$b) } }
        $c.Write(2,$at,$y); $c.EndIf($in)
    }
    hidden static [void] Unary([SpirvCode]$c,[SpirvKernel]$k){
        $c.Buffer(0,$k.In,$false); $c.Buffer(1,$k.Out,$true); $at=$c.Each(); $in=$c.If($c.Less($at,$c.Pushes('Count'))); $x=$c.Read(0,($k.Does.EndsWith(' plain') ? $at : [SpirvKernels]::Along($c,[SpirvKernels]::Axes($c,$at),'X')))
        $c.Write(1,$at,[SpirvKernels]::Function($c,$k.Does.Split(' ')[0],$c.Chain($x,$c.Pushes('Scale'),$c.Pushes('Bias')))); $c.EndIf($in)
    }
    hidden static [void] Copy([SpirvCode]$c,[SpirvKernel]$k){
        $c.Buffer(0,$k.In,$false); $c.Buffer(1,$k.Out,$true); $at=$c.Each(); $in=$c.If($c.Less($at,$c.Pushes('Count'))); $axes=[SpirvKernels]::Axes($c,$at)
        $c.Write(1,$c.Add($c.Pushes('To'),[SpirvKernels]::Along($c,$axes,'O')),$c.Read(0,$c.Add($c.Pushes('From'),[SpirvKernels]::Along($c,$axes,'X')))); $c.EndIf($in)
    }
    # Does: value outside, or the nearest edge, or mirrored without the edge (reflect) or with it (symmetric).
    hidden static [void] Pad([SpirvCode]$c,[SpirvKernel]$k){
        $c.Buffer(0,$k.In,$false); $c.Buffer(1,$k.Out,$true); $at=$c.Each(); $in=$c.If($c.Less($at,$c.Pushes('Count'))); $axes=[SpirvKernels]::Axes($c,$at); $place=$c.U(0); $inside=$null
        for([int]$n=0;$n -lt 4;$n++){
            $size=$c.Pushes("In$('NCHW'[$n])"); $i=$c.Subtract($axes[$n],$c.Pushes("At$('NCHW'[$n])")); $last=$c.Subtract($size,$c.U(1))
            if($k.Does -ceq 'value'){ $here=$c.Less($i,$size); $inside=$inside ? $c.Both($inside,$here) : $here; $i=$c.Least($i,$last) }
            else{
                [int]$edge=$k.Does -ceq 'symmetric' ? 1 : 0; $before=$c.Below($i); $past=$c.Less($last,$i)            # past also holds before the start, which is asked first
                $low=$k.Does -ceq 'edge' ? $c.U(0) : $c.Subtract($c.U(0-$edge),$i); $high=$k.Does -ceq 'edge' ? $last : $c.Subtract($c.Add($c.Add($last,$last),$c.U($edge)),$i); $i=$c.Pick($before,$low,$c.Pick($past,$high,$i))
            }
            $place=$c.Chain($place,$size,$i)
        }
        $x=$c.Read(0,$place); if($inside){ $x=$c.Pick($inside,$x,$c.Pushes('Value')) }; $c.Write(1,$at,$x); $c.EndIf($in)
    }
    hidden static [void] Upsample([SpirvCode]$c,[SpirvKernel]$k){
        $c.Buffer(0,$k.In,$false); $c.Buffer(1,$k.Out,$true); $at=$c.Each(); $in=$c.If($c.Less($at,$c.Pushes('Count'))); $axes=[SpirvKernels]::Axes($c,$at)
        $plane=$c.Chain($axes[0],$c.Pushes('SizeC'),$axes[1]); $line=$c.Chain($plane,$c.Pushes('InH'),$c.Divide($axes[2],$c.Pushes('ScaleH'))); $c.Write(1,$at,$c.Read(0,$c.Chain($line,$c.Pushes('InW'),$c.Divide($axes[3],$c.Pushes('ScaleW'))))); $c.EndIf($in)
    }
    hidden static [void] Gather([SpirvCode]$c,[SpirvKernel]$k){
        $c.Buffer(0,$k.In,$false); $c.Buffer(1,'u',$false); $c.Buffer(2,$k.Out,$true); $at=$c.Each(); $in=$c.If($c.Less($at,$c.Pushes('Count')))
        $inner=$c.Rest($at,$c.Pushes('Inner')); $rows=$c.Divide($at,$c.Pushes('Inner')); $pick=$c.Read(1,$c.Rest($rows,$c.Pushes('Many'))); $outer=$c.Divide($rows,$c.Pushes('Many'))
        $pick=$c.Pick($c.Below($pick),$c.Add($pick,$c.Pushes('Axis')),$pick); $c.Write(2,$at,$c.Read(0,$c.Chain($c.Chain($outer,$c.Pushes('Axis'),$pick),$c.Pushes('Inner'),$inner))); $c.EndIf($in)
    }
    # Alpha A B + Beta C. A thread makes a block of 4 rows by 4 columns, which takes 8 reads for 16 products.
    hidden static [void] Matmul([SpirvCode]$c,[SpirvKernel]$k){
        [bool]$third=$k.Does -ceq 'and third'; $c.Buffer(0,$k.In,$false); $c.Buffer(1,$k.In,$false); if($third){ $c.Buffer(2,$k.In,$false) }; [int]$to=$third ? 3 : 2; $c.Buffer($to,$k.Out,$true)
        $at=$c.Each(); $in=$c.If($c.Less($at,$c.Pushes('Count'))); $three=$c.U(3); $four=$c.U(4); $rows=$c.Pushes('Rows'); $cols=$c.Pushes('Cols'); $wide=$c.Divide($c.Add($cols,$three),$four); $high=$c.Divide($c.Add($rows,$three),$four)
        $j=$c.Multiply($c.Rest($at,$wide),$four); $up=$c.Divide($at,$wide); $i=$c.Multiply($c.Rest($up,$high),$four); $batch=$c.Divide($up,$high); $head=$c.Rest($batch,$c.Pushes('Heads')); $n=$c.Divide($batch,$c.Pushes('Heads'))
        $lastRow=$c.Subtract($rows,$c.U(1)); $lastCol=$c.Subtract($cols,$c.U(1)); $row=[SpirvValue[]]::new(4); $col=[SpirvValue[]]::new(4); $a=[SpirvValue[]]::new(4); $b=[SpirvValue[]]::new(4); $sum=[SpirvValue[]]::new(4)
        $aFrom=$c.Chain($n,$c.Pushes('AN'),$c.Multiply($head,$c.Pushes('AC'))); $bFrom=$c.Chain($n,$c.Pushes('BN'),$c.Multiply($head,$c.Pushes('BC')))
        for([int]$q=0;$q -lt 4;$q++){
            $row[$q]=$c.Add($i,$c.U($q)); $col[$q]=$c.Add($j,$c.U($q)); $a[$q]=$c.Chain($c.Least($row[$q],$lastRow),$c.Pushes('AI'),$aFrom); $b[$q]=$c.Chain($c.Least($col[$q],$lastCol),$c.Pushes('BJ'),$bFrom); $sum[$q]=$c.Variable($c.V(0))
        }
        $loop=$c.For($c.Pushes('Inner')); $ak=$c.Multiply($loop.At,$c.Pushes('AK')); $bk=$c.Multiply($loop.At,$c.Pushes('BK')); $line=$c.Four(@(0..3 | ForEach-Object { $c.Read(1,$c.Add($b[$_],$bk)) }))
        for([int]$q=0;$q -lt 4;$q++){ $c.Increase($sum[$q],$c.Multiply($line,$c.Read(0,$c.Add($a[$q],$ak)))) }; $c.EndFor($loop)
        $plane=$c.Multiply($c.Multiply($batch,$rows),$cols)
        for([int]$q=0;$q -lt 4;$q++){
            $onRow=$c.If($c.Less($row[$q],$rows)); $all=$c.Multiply($c.Get($sum[$q]),$c.Pushes('Alpha')); $start=$c.Chain($row[$q],$cols,$plane)
            for([int]$p=0;$p -lt 4;$p++){
                $onCol=$c.If($c.Less($col[$p],$cols)); $y=$c.Part($all,$p)
                if($third){ $place=$c.Chain($col[$p],$c.Pushes('CJ'),$c.Chain($row[$q],$c.Pushes('CI'),$c.Chain($n,$c.Pushes('CN'),$c.Multiply($head,$c.Pushes('CC'))))); $y=$c.Chain($c.Pushes('Beta'),$c.Read(2,$place),$y) }
                $c.Write($to,$c.Add($start,$col[$p]),$y); $c.EndIf($onCol)
            }
            $c.EndIf($onRow)
        }
        $c.EndIf($in)
    }
    # Writes 4 columns of Channels channels, with the bias if there is one.
    hidden static [void] WritePixels([SpirvCode]$c,[int]$Channels,[SpirvValue]$n,[SpirvValue]$o,[SpirvValue]$y,[SpirvValue[]]$x,[SpirvValue[]]$Sums,[bool]$Bias,[int]$To){
        for([int]$q=0;$q -lt $Channels;$q++){
            $channel=$c.Add($o,$c.U($q)); $on=$c.If($c.Less($channel,$c.Pushes('OutC'))); $all=$c.Get($Sums[$q]); if($Bias){ $shift=$c.Read(2,$channel); $all=$c.Add($all,$c.Four(@($shift,$shift,$shift,$shift))) }
            $line=$c.Multiply($c.Chain($c.Chain($n,$c.Pushes('OutC'),$channel),$c.Pushes('OutH'),$y),$c.Pushes('OutW'))
            for([int]$p=0;$p -lt 4;$p++){ $inside=$c.If($c.Less($x[$p],$c.Pushes('OutW'))); $c.Write($To,$c.Add($line,$x[$p]),$c.Part($all,$p)); $c.EndIf($inside) }; $c.EndIf($on)
        }
    }
    # A thread makes 4 neighbouring columns of 4 channels; with groups, of one channel. Does: bias, grouped, or both.
    hidden static [void] Conv([SpirvCode]$c,[SpirvKernel]$k){
        [bool]$bias=$k.Does.Contains('bias'); [bool]$grouped=$k.Does.Contains('grouped'); [int]$many=$grouped ? 1 : 4; $c.Buffer(0,$k.In,$false); $c.Buffer(1,$k.In,$false); if($bias){ $c.Buffer(2,$k.In,$false) }; [int]$to=$bias ? 3 : 2; $c.Buffer($to,$k.Out,$true)
        $at=$c.Each(); $in=$c.If($c.Less($at,$c.Pushes('Count'))); $three=$c.U(3); $four=$c.U(4); $wide=$c.Divide($c.Add($c.Pushes('OutW'),$three),$four); $blocks=$grouped ? $c.Pushes('OutC') : $c.Divide($c.Add($c.Pushes('OutC'),$three),$four)
        $x0=$c.Multiply($c.Rest($at,$wide),$four); $up=$c.Divide($at,$wide); $y=$c.Rest($up,$c.Pushes('OutH')); $up=$c.Divide($up,$c.Pushes('OutH')); $o=$c.Multiply($c.Rest($up,$blocks),$c.U($many)); $n=$c.Divide($up,$blocks)
        $x=[SpirvValue[]]::new(4); $from=[SpirvValue[]]::new(4); for([int]$p=0;$p -lt 4;$p++){ $x[$p]=$c.Add($x0,$c.U($p)); $from[$p]=$c.Subtract($c.Multiply($x[$p],$c.Pushes('StrideW')),$c.Pushes('PadW')) }
        $top=$c.Subtract($c.Multiply($y,$c.Pushes('StrideH')),$c.Pushes('PadH')); $sums=[SpirvValue[]]::new($many); $w=[SpirvValue[]]::new($many); for([int]$q=0;$q -lt $many;$q++){ $sums[$q]=$c.Variable($c.V(0)); $w[$q]=$c.Multiply($c.Least($c.Add($o,$c.U($q)),$c.Subtract($c.Pushes('OutC'),$c.U(1))),$c.Pushes('GroupIn')) }
        $plane=$c.Multiply($n,$c.Pushes('InC')); if($grouped){ $plane=$c.Chain($c.Divide($o,$c.Pushes('GroupOut')),$c.Pushes('GroupIn'),$plane) }; $lastX=$c.Subtract($c.Pushes('InW'),$c.U(1))
        $lines=$c.For($c.Pushes('KernelH')); $yy=$c.Chain($lines.At,$c.Pushes('DilationH'),$top); $onLine=$c.If($c.Less($yy,$c.Pushes('InH')))
        $channels=$c.For($c.Pushes('GroupIn')); $line=$c.Multiply($c.Chain($c.Add($plane,$channels.At),$c.Pushes('InH'),$yy),$c.Pushes('InW')); $taps=$c.For($c.Pushes('KernelW')); $reach=$c.Multiply($taps.At,$c.Pushes('DilationW'))
        $values=$c.Four(@(0..3 | ForEach-Object { $xx=$c.Add($from[$_],$reach); $c.Pick($c.Less($xx,$c.Pushes('InW')),$c.Read(0,$c.Add($line,$c.Least($xx,$lastX))),$c.F(0)) }))
        for([int]$q=0;$q -lt $many;$q++){ $c.Increase($sums[$q],$c.Multiply($values,$c.Read(1,$c.Chain($c.Chain($c.Add($w[$q],$channels.At),$c.Pushes('KernelH'),$lines.At),$c.Pushes('KernelW'),$taps.At)))) }
        $c.EndFor($taps); $c.EndFor($channels); $c.EndIf($onLine); $c.EndFor($lines); [SpirvKernels]::WritePixels($c,$many,$n,$o,$y,$x,$sums,$bias,$to); $c.EndIf($in)
    }
    # The transposed one. The 4 columns of a thread stand a stride apart, so the same taps reach all of them. DirectML has these weights as inputs by outputs.
    hidden static [void] ConvBack([SpirvCode]$c,[SpirvKernel]$k){
        [bool]$bias=$k.Does.Contains('bias'); [bool]$grouped=$k.Does.Contains('grouped'); [int]$many=$grouped ? 1 : 4; $c.Buffer(0,$k.In,$false); $c.Buffer(1,$k.In,$false); if($bias){ $c.Buffer(2,$k.In,$false) }; [int]$to=$bias ? 3 : 2; $c.Buffer($to,$k.Out,$true)
        $at=$c.Each(); $in=$c.If($c.Less($at,$c.Pushes('Count'))); $one=$c.U(1); $three=$c.U(3); $four=$c.U(4); $sw=$c.Pushes('StrideW'); $sh=$c.Pushes('StrideH'); $jump=$c.Multiply($sw,$four)
        $wide=$c.Multiply($c.Divide($c.Subtract($c.Add($c.Pushes('OutW'),$jump),$one),$jump),$sw); $blocks=$grouped ? $c.Pushes('OutC') : $c.Divide($c.Add($c.Pushes('OutC'),$three),$four)
        $place=$c.Rest($at,$wide); $x0=$c.Chain($c.Divide($place,$sw),$jump,$c.Rest($place,$sw)); $up=$c.Divide($at,$wide); $y=$c.Rest($up,$c.Pushes('OutH')); $up=$c.Divide($up,$c.Pushes('OutH')); $o=$c.Multiply($c.Rest($up,$blocks),$c.U($many)); $n=$c.Divide($up,$blocks)
        $x=[SpirvValue[]]::new(4); for([int]$p=0;$p -lt 4;$p++){ $x[$p]=$c.Chain($sw,$c.U($p),$x0) }; $sums=[SpirvValue[]]::new($many); $mine=[SpirvValue[]]::new($many)
        for([int]$q=0;$q -lt $many;$q++){ $sums[$q]=$c.Variable($c.V(0)); $mine[$q]=$grouped ? $c.Rest($o,$c.Pushes('GroupOut')) : $c.Least($c.Add($o,$c.U($q)),$c.Subtract($c.Pushes('OutC'),$one)) }
        $first=$grouped ? $c.Multiply($c.Divide($o,$c.Pushes('GroupOut')),$c.Pushes('GroupIn')) : $c.U(0); $lastX=$c.Subtract($c.Pushes('InW'),$one)
        # With neighbouring taps every StrideH'th reaches this line, starting at one that can be worked out; with taps apart each is asked.
        $far=$c.Add($y,$c.Pushes('PadH')); $side=$c.Add($x0,$c.Pushes('PadW')); $closeH=$c.Same($c.Pushes('DilationH'),$one); $closeW=$c.Same($c.Pushes('DilationW'),$one)
        $lines=$c.For($c.Pick($closeH,$c.Rest($far,$sh),$c.U(0)),$c.Pushes('KernelH'),$c.Pick($closeH,$sh,$one)); $back=$c.Subtract($far,$c.Multiply($lines.At,$c.Pushes('DilationH')))
        $yy=$c.Divide($back,$sh); $onLine=$c.If($c.Both($c.Make('UGreaterThanEqual','b',@($far,$back)),$c.Both($c.Same($c.Rest($back,$sh),$c.U(0)),$c.Less($yy,$c.Pushes('InH')))))
        $taps=$c.For($c.Pick($closeW,$c.Rest($side,$sw),$c.U(0)),$c.Pushes('KernelW'),$c.Pick($closeW,$sw,$one)); $reach=$c.Multiply($taps.At,$c.Pushes('DilationW')); $onTap=$c.If($c.Same($c.Rest($c.Add($c.Chain($sw,$reach,$side),$c.Subtract($c.U(0),$reach)),$sw),$c.U(0)))
        # (side - reach) / stride may lie before the start: a stride's multiple is added first, so that the division stays above 0.
        $shifted=$c.Divide($c.Subtract($c.Chain($sw,$reach,$side),$reach),$sw); $columns=[SpirvValue[]]::new(4); for([int]$p=0;$p -lt 4;$p++){ $columns[$p]=$c.Subtract($c.Add($shifted,$c.U($p)),$reach) }
        $channels=$c.For($c.Pushes('GroupIn')); $channel=$c.Add($first,$channels.At); $line=$c.Multiply($c.Chain($c.Chain($n,$c.Pushes('InC'),$channel),$c.Pushes('InH'),$yy),$c.Pushes('InW'))
        $values=$c.Four(@($columns | ForEach-Object { $c.Pick($c.Less($_,$c.Pushes('InW')),$c.Read(0,$c.Add($line,$c.Least($_,$lastX))),$c.F(0)) }))
        for([int]$q=0;$q -lt $many;$q++){ $c.Increase($sums[$q],$c.Multiply($values,$c.Read(1,$c.Chain($c.Chain($c.Chain($channel,$c.Pushes('GroupOut'),$mine[$q]),$c.Pushes('KernelH'),$lines.At),$c.Pushes('KernelW'),$taps.At)))) }
        $c.EndFor($channels); $c.EndIf($onTap); $c.EndFor($taps); $c.EndIf($onLine); $c.EndFor($lines); [SpirvKernels]::WritePixels($c,$many,$n,$o,$y,$x,$sums,$bias,$to); $c.EndIf($in)
    }
    # One group to a row. Its largest number is taken out first, so that nothing overflows.
    hidden static [void] Softmax([SpirvCode]$c,[SpirvKernel]$k){
        $c.Buffer(0,$k.In,$false); $c.Buffer(1,$k.Out,$true); $shared=$c.Shared(); $row=$c.Group(); $in=$c.If($c.Less($row,$c.Pushes('Rows'))); $length=$c.Pushes('Length'); $start=$c.Multiply($row,$length); $me=$c.Thread(); $step=$c.U(64)
        $most=$c.Variable($c.F(-3.4028234e38)); $loop=$c.For($me,$length,$step); $c.Set($most,$c.Most($c.Get($most),$c.Read(0,$c.Add($start,$loop.At)))); $c.EndFor($loop); $top=$c.Gather($shared,$c.Get($most),$true)
        $sum=$c.Variable($c.F(0)); $loop=$c.For($me,$length,$step); $c.Increase($sum,$c.Apply(27,@($c.Subtract($c.Read(0,$c.Add($start,$loop.At)),$top)))); $c.EndFor($loop); $all=$c.Gather($shared,$c.Get($sum),$false)
        $loop=$c.For($me,$length,$step); $at=$c.Add($start,$loop.At); $c.Write(1,$at,$c.Divide($c.Apply(27,@($c.Subtract($c.Read(0,$at),$top))),$all)); $c.EndFor($loop); $c.EndIf($in)
    }
    # Every 256 numbers along one axis become one; the plan repeats this until one is left. That way a long sum keeps its digits.
    hidden static [void] Reduce([SpirvCode]$c,[SpirvKernel]$k){
        $c.Buffer(0,$k.In,$false); $c.Buffer(1,$k.Out,$true); $at=$c.Each(); $in=$c.If($c.Less($at,$c.Pushes('Count'))); $parts=$c.Pushes('Parts'); $size=$c.U(256); $inner=$c.Rest($at,$c.Pushes('Inner')); $up=$c.Divide($at,$c.Pushes('Inner')); $part=$c.Rest($up,$parts); $outer=$c.Divide($up,$parts)
        $from=$c.Multiply($part,$size); $end=$c.Least($c.Add($from,$size),$c.Pushes('Axis')); $line=$c.Multiply($outer,$c.Pushes('Axis')); $sum=$c.Variable($c.F(($k.Does -ceq 'most') ? -3.4028234e38 : ($k.Does -ceq 'least') ? 3.4028234e38 : 0))
        $loop=$c.For($from,$end,$c.U(1)); $x=$c.Read(0,$c.Chain($c.Add($line,$loop.At),$c.Pushes('Inner'),$inner))
        switch($k.Does){ 'sum' { $c.Increase($sum,$x) } 'squares' { $c.Increase($sum,$c.Multiply($x,$x)) } 'most' { $c.Set($sum,$c.Most($c.Get($sum),$x)) } 'least' { $c.Set($sum,$c.Least($c.Get($sum),$x)) } }
        $c.EndFor($loop); $c.Write(1,$at,$c.Multiply($c.Get($sum),$c.Pushes('Scale'))); $c.EndIf($in)
    }
    # y = (x - mean) root, then the scale and the shift that a call may bring.
    hidden static [SpirvValue] Level([SpirvCode]$c,[string]$Does,[SpirvValue]$y,[SpirvValue]$At,[int]$First){
        if($Does){ $axes=[SpirvKernels]::Axes($c,$At); [int]$next=$First; if($Does.Contains('scale')){ $y=$c.Multiply($y,$c.Read($next++,[SpirvKernels]::Along($c,$axes,'S'))) }; if($Does.Contains('shift')){ $y=$c.Add($y,$c.Read($next,[SpirvKernels]::Along($c,$axes,'B'))) } }
        return $y
    }
    hidden static [int] LevelBuffers([SpirvCode]$c,[SpirvKernel]$k,[int]$First){ [int]$next=$First; foreach($one in 'scale','shift'){ if($k.Does.Contains($one)){ $c.Buffer($next++,$k.In,$false) } }; $c.Buffer($next,$k.Out,$true); return $next }
    # 1 / sqrt(variance + epsilon), or 1 where the call keeps the spread.
    hidden static [SpirvValue] Root([SpirvCode]$c,[SpirvValue]$Variance){ return $c.Pick($c.Less($c.F(0),$c.Pushes('Spread')),$c.Apply(32,@($c.Add($Variance,$c.Pushes('Epsilon')))),$c.F(1)) }
    # A norm of short rows, one group to a row: mean, then the squares of what is left, then the result.
    hidden static [void] NormRows([SpirvCode]$c,[SpirvKernel]$k){
        $c.Buffer(0,$k.In,$false); [int]$to=[SpirvKernels]::LevelBuffers($c,$k,1); $shared=$c.Shared(); $row=$c.Group(); $in=$c.If($c.Less($row,$c.Pushes('Rows'))); $length=$c.Pushes('Length'); $start=$c.Multiply($row,$length); $me=$c.Thread(); $step=$c.U(64); $share=$c.Divide($c.F(1),$c.Float($length))
        $sum=$c.Variable($c.F(0)); $loop=$c.For($me,$length,$step); $c.Increase($sum,$c.Read(0,$c.Add($start,$loop.At))); $c.EndFor($loop); $mean=$c.Multiply($c.Gather($shared,$c.Get($sum),$false),$share)
        $c.Set($sum,$c.F(0)); $loop=$c.For($me,$length,$step); $off=$c.Subtract($c.Read(0,$c.Add($start,$loop.At)),$mean); $c.Increase($sum,$c.Multiply($off,$off)); $c.EndFor($loop); $root=[SpirvKernels]::Root($c,$c.Multiply($c.Gather($shared,$c.Get($sum),$false),$share))
        $loop=$c.For($me,$length,$step); $at=$c.Add($start,$loop.At); $c.Write($to,$at,[SpirvKernels]::Level($c,$k.Does,$c.Multiply($c.Subtract($c.Read(0,$at),$mean),$root),$at,1)); $c.EndFor($loop); $c.EndIf($in)
    }
    # A norm of long rows, in three. First each group takes 4,096 numbers: their mean, and the squares of their distance from it.
    hidden static [void] NormSums([SpirvCode]$c,[SpirvKernel]$k){
        $c.Buffer(0,$k.In,$false); $c.Buffer(1,'f',$true); $shared=$c.Shared(); $which=$c.Group(); $parts=$c.Pushes('Parts'); $length=$c.Pushes('Length'); $in=$c.If($c.Less($which,$c.Multiply($c.Pushes('Rows'),$parts))); $from=$c.Multiply($c.Rest($which,$parts),$c.U(4096)); $end=$c.Least($c.Add($from,$c.U(4096)),$length)
        $line=$c.Multiply($c.Divide($which,$parts),$length); $first=$c.Add($from,$c.Thread()); $step=$c.U(64); $many=$c.Float($c.Subtract($end,$from)); $sum=$c.Variable($c.F(0)); $loop=$c.For($first,$end,$step); $c.Increase($sum,$c.Read(0,$c.Add($line,$loop.At))); $c.EndFor($loop); $mean=$c.Divide($c.Gather($shared,$c.Get($sum),$false),$many)
        $c.Set($sum,$c.F(0)); $loop=$c.For($first,$end,$step); $off=$c.Subtract($c.Read(0,$c.Add($line,$loop.At)),$mean); $c.Increase($sum,$c.Multiply($off,$off)); $c.EndFor($loop); $squares=$c.Gather($shared,$c.Get($sum),$false)
        $one=$c.If($c.Same($c.Thread(),$c.U(0))); $at=$c.Multiply($which,$c.U(2)); $c.Write(1,$at,$mean); $c.Write(1,$c.Add($at,$c.U(1)),$squares); $c.EndIf($one); $c.EndIf($in)
    }
    # Then one thread to a row puts the parts together: the mean, and what to multiply by.
    hidden static [void] NormJoin([SpirvCode]$c,[SpirvKernel]$k){
        $c.Buffer(0,'f',$false); $c.Buffer(1,'f',$true); $row=$c.Each(); $in=$c.If($c.Less($row,$c.Pushes('Rows'))); $parts=$c.Pushes('Parts'); $length=$c.Pushes('Length'); $start=$c.Multiply($row,$parts); $share=$c.Divide($c.F(1),$c.Float($length)); $mean=$c.Variable($c.F(0)); $squares=$c.Variable($c.F(0))
        foreach($turn in 0,1){
            $loop=$c.For($parts); $at=$c.Multiply($c.Add($start,$loop.At),$c.U(2)); $from=$c.Multiply($loop.At,$c.U(4096)); $weight=$c.Multiply($c.Float($c.Subtract($c.Least($c.Add($from,$c.U(4096)),$length),$from)),$share); $m=$c.Read(0,$at)
            if(!$turn){ $c.Increase($mean,$c.Multiply($m,$weight)) }else{ $off=$c.Subtract($m,$c.Get($mean)); $c.Increase($squares,$c.Chain($c.Read(0,$c.Add($at,$c.U(1))),$share,$c.Multiply($weight,$c.Multiply($off,$off)))) }; $c.EndFor($loop)
        }
        $to=$c.Multiply($row,$c.U(2)); $c.Write(1,$to,$c.Get($mean)); $c.Write(1,$c.Add($to,$c.U(1)),[SpirvKernels]::Root($c,$c.Get($squares))); $c.EndIf($in)
    }
    hidden static [void] NormApply([SpirvCode]$c,[SpirvKernel]$k){
        $c.Buffer(0,$k.In,$false); $c.Buffer(1,'f',$false); [int]$to=[SpirvKernels]::LevelBuffers($c,$k,2); $at=$c.Each(); $length=$c.Pushes('Length'); $in=$c.If($c.Less($at,$c.Multiply($c.Pushes('Rows'),$length))); $record=$c.Multiply($c.Divide($at,$length),$c.U(2))
        $c.Write($to,$at,[SpirvKernels]::Level($c,$k.Does,$c.Multiply($c.Subtract($c.Read(0,$at),$c.Read(1,$record)),$c.Read(1,$c.Add($record,$c.U(1)))),$at,2)); $c.EndIf($in)
    }

    # ---- From a DirectML call to steps ----
    hidden static [Collections.Generic.Dictionary[string,SpirvKernel]]$Made=[Collections.Generic.Dictionary[string,SpirvKernel]]::new([StringComparer]::Ordinal)
    static [SpirvKernel] Kernel([string]$Name,[string]$Does,[char]$In,[char]$Out){ $one=[SpirvKernel]::new($Name,$Does,$In,$Out); [string]$key="$one"; $have=$null; if([SpirvKernels]::Made.TryGetValue($key,[ref]$have)){ return $have }; [SpirvKernels]::Made[$key]=$one; return $one }
    hidden static [double] Number([DmlCall]$Call,[string]$Setting,[double]$Else){ $text=''; if($Call.Settings.TryGetValue($Setting,[ref]$text)){ return [double]::Parse($text,[cultureinfo]::InvariantCulture) }; return $Else }
    hidden static [long[]] Longs([DmlCall]$Call,[string]$Setting){ return [long[]]$Call.Settings[$Setting].Split(',') }
    # Four axes, with ones put in front of fewer. More than four are taken where the first ones are 1.
    hidden static [long[]] Four([long[]]$Sizes,[long]$Fill){
        $four=[long[]]@($Fill,$Fill,$Fill,$Fill); [int]$shift=4-$Sizes.Length; for([int]$k=0;$k -lt $Sizes.Length;$k++){ if($k+$shift -ge 0){ $four[$k+$shift]=$Sizes[$k] }elseif($Fill -eq 1 -and $Sizes[$k] -ne 1){ throw [NotSupportedException]::new("These kernels take four axes, not $($Sizes -join 'x').") } }; return $four
    }
    static [long[]] Packed([long[]]$Sizes){ $all=[long[]]::new($Sizes.Length); [long]$run=1; for([int]$k=$Sizes.Length-1;$k -ge 0;$k--){ $all[$k]=$run; $run*=$Sizes[$k] }; return $all }
    hidden static [long[]] Strides([DmlCall]$Call,[int]$Input){ $have=$Input -lt $Call.Strides.Length ? $Call.Strides[$Input] : $null; return [SpirvKernels]::Four(($null -eq $have ? [SpirvKernels]::Packed($Call.In[$Input]) : $have),0) }
    # Adds a step. Threads is how many threads it needs at least, or groups for the kernels that work by groups.
    hidden static [void] Step([SpirvPlan]$Plan,[SpirvKernel]$Kernel,[hashtable]$Given,[SpirvBuffer[]]$Buffers,[long]$Groups){
        $names=[SpirvKernels]::Numbers[$Kernel.Name]; $bytes=[byte[]]::new(4*$names.Length)
        for([int]$k=0;$k -lt $names.Length;$k++){
            $name=$names[$k].TrimStart('~'); if(!$Given.ContainsKey($name)){ throw [ArgumentException]::new("$($Kernel.Name) needs $name.") }
            [uint32]$bits=$names[$k][0] -eq '~' ? [BitConverter]::SingleToUInt32Bits([float]$Given[$name]) : [uint32]$Given[$name]; [BitConverter]::GetBytes($bits).CopyTo($bytes,4*$k)
        }
        $step=[SpirvStep]::new(); $step.Kernel=$Kernel; $step.Numbers=$bytes; $step.Buffers=$Buffers; $step.GroupsX=[Math]::Min($Groups,$Groups -gt 65535 ? 32768 : 65535); $step.GroupsY=[Math]::Ceiling($Groups/$step.GroupsX); $Plan.Steps.Add($step)
    }
    hidden static [long] Threads([long]$Count){ return [Math]::Ceiling($Count/64) }
    hidden static [hashtable] Sizes([long[]]$Out){ return @{ Count=[DmlCall]::Many($Out); SizeC=$Out[1]; SizeH=$Out[2]; SizeW=$Out[3] } }
    hidden static [void] Name([hashtable]$Into,[string]$Name,[string]$Axes,[long[]]$Values){ for([int]$k=0;$k -lt $Values.Length;$k++){ $Into["$Name$($Axes[$k])"]=$Values[$k] } }
    static [SpirvBuffer] In([int]$Number){ return [SpirvBuffer]::new('i',$Number) }
    static [SpirvBuffer] Out([int]$Number){ return [SpirvBuffer]::new('o',$Number) }

    # What a call becomes. Throws NotSupportedException for what no kernel here takes, and says what that is.
    static [SpirvPlan] Plan([DmlCall]$Call){
        $plan=[SpirvPlan]::new(); $o=[SpirvKernels]::Four($Call.Out[0],1); $s=$Call.Settings; [long]$count=[DmlCall]::Many($o); $given=[SpirvKernels]::Sizes($o); $i0=[SpirvKernels]::In(0); $o0=[SpirvKernels]::Out(0)
        if($s.ContainsKey('FusedActivation')){ throw [NotSupportedException]::new("$($Call.Name) with a fused activation: write the activation as a call of its own.") }
        [bool]$moves=$Call.Op -in 60,62,63,67 -or ($Call.Op -eq 1 -and !$s.ContainsKey('ScaleBias')); if($Call.Type -notin 1,2 -and !($moves -and $Call.Type -in 3,6)){ throw [NotSupportedException]::new("$($Call.Name) on DML_TENSOR_DATA_TYPE $($Call.Type): these kernels take 32 and 16-bit floats.") }
        [char]$t=$Call.Type -eq 2 ? 'h' : 'f'
        $pair={ param([string]$Name) $two=[SpirvKernels]::Longs($Call,$Name); if($two.Length -eq 1){ $two=1,$two[0] }; $two }
        $two=@{ 4='add'; 30='subtract'; 24='multiply'; 10='divide' }[$Call.Op]; $one=@{ 47='sigmoid'; 44='relu'; 51='tanh'; 81='erf'; 29='root'; 40='line'; 1='same' }[$Call.Op]
        if($two){
            [SpirvKernels]::Name($given,'A','NCHW',[SpirvKernels]::Strides($Call,0)); [SpirvKernels]::Name($given,'B','NCHW',[SpirvKernels]::Strides($Call,1))
            [SpirvKernels]::Step($plan,[SpirvKernels]::Kernel('binary',"$two$([SpirvKernels]::IsPlain($Call,0) -and [SpirvKernels]::IsPlain($Call,1) ? ' plain' : '')",$t,$t),$given,@($i0,[SpirvKernels]::In(1),$o0),[SpirvKernels]::Threads($count)); return $plan
        }
        if($one -and !($Call.Op -eq 1 -and !$s.ContainsKey('ScaleBias'))){
            [SpirvKernels]::Name($given,'X','NCHW',[SpirvKernels]::Strides($Call,0)); $given.Scale=1.0; $given.Bias=0.0; if($s.ContainsKey('ScaleBias')){ $both=$s['ScaleBias'].Split(','); $given.Scale=[double]::Parse($both[0],[cultureinfo]::InvariantCulture); $given.Bias=[double]::Parse($both[1],[cultureinfo]::InvariantCulture) }
            $given.Alpha=[SpirvKernels]::Number($Call,'Alpha',0); $given.Beta=[SpirvKernels]::Number($Call,'Beta',0); [SpirvKernels]::Step($plan,[SpirvKernels]::Kernel('unary',"$one$([SpirvKernels]::IsPlain($Call,0) ? ' plain' : '')",$t,$t),$given,@($i0,$o0),[SpirvKernels]::Threads($count)); return $plan
        }
        switch($Call.Op){
            1 { [SpirvKernels]::Move($plan,$t,$o,0,[SpirvKernels]::Strides($Call,0),0,[SpirvKernels]::Packed($o),$i0,$o0); return $plan }
            60 {
                $strides=[SpirvKernels]::Strides($Call,0); $step=[SpirvKernels]::Four([SpirvKernels]::Longs($Call,'Strides'),1); $from=[SpirvKernels]::Four([SpirvKernels]::Longs($Call,'Offsets'),0); [long]$at=0; for([int]$k=0;$k -lt 4;$k++){ $at+=$from[$k]*$strides[$k]; $strides[$k]*=$step[$k] }
                [SpirvKernels]::Move($plan,$t,$o,$at,$strides,0,[SpirvKernels]::Packed($o),$i0,$o0); return $plan
            }
            62 {
                $strides=[SpirvKernels]::Strides($Call,0); [int]$axis=[int]$s['Axis']+4-$Call.In[0].Length; [long]$at=0
                for([int]$k=0;$k -lt $Call.Out.Length;$k++){ $size=[SpirvKernels]::Four($Call.Out[$k],1); [SpirvKernels]::Move($plan,$t,$size,$at,$strides,0,[SpirvKernels]::Packed($size),$i0,[SpirvKernels]::Out($k)); $at+=$size[$axis]*$strides[$axis] }; return $plan
            }
            63 {
                $strides=[SpirvKernels]::Packed($o); [int]$axis=[int]$s['Axis']+4-$Call.In[0].Length; [long]$at=0
                for([int]$k=0;$k -lt $Call.In.Length;$k++){ $size=[SpirvKernels]::Four($Call.In[$k],1); [SpirvKernels]::Move($plan,$t,$size,0,[SpirvKernels]::Strides($Call,$k),$at,$strides,[SpirvKernels]::In($k),$o0); $at+=$size[$axis]*$strides[$axis] }; return $plan
            }
            64 {
                [SpirvKernels]::Plain($Call,0); $before=[SpirvKernels]::Four([SpirvKernels]::Longs($Call,'StartPadding'),0); $from=[SpirvKernels]::Four($Call.In[0],1); [string]$how=('value','edge','reflect','symmetric')[[int]$s['PaddingMode']]
                if($how -ne 'value' -and $how -ne 'edge'){ $after=[SpirvKernels]::Four([SpirvKernels]::Longs($Call,'EndPadding'),0); [int]$less=$how -eq 'reflect' ? 1 : 0; for([int]$k=0;$k -lt 4;$k++){ if([Math]::Max($before[$k],$after[$k]) -gt $from[$k]-$less){ throw [NotSupportedException]::new('A mirrored edge longer than the tensor itself.') } } }
                [SpirvKernels]::Name($given,'In','NCHW',$from); [SpirvKernels]::Name($given,'At','NCHW',$before); $given.Value=[SpirvKernels]::Number($Call,'PaddingValue',0); [SpirvKernels]::Step($plan,[SpirvKernels]::Kernel('pad',$how,$t,$t),$given,@($i0,$o0),[SpirvKernels]::Threads($count)); return $plan
            }
            66 {
                if([int]$s['InterpolationMode'] -ne 0){ throw [NotSupportedException]::new('UPSAMPLE_2D with InterpolationMode 1: only the nearest pixel is written.') }; [SpirvKernels]::Plain($Call,0)
                $scale=& $pair 'ScaleSize'; $from=[SpirvKernels]::Four($Call.In[0],1); $given.InH=$from[2]; $given.InW=$from[3]; $given.ScaleH=$scale[0]; $given.ScaleW=$scale[1]; [SpirvKernels]::Step($plan,[SpirvKernels]::Kernel('upsample','',$t,$t),$given,@($i0,$o0),[SpirvKernels]::Threads($count)); return $plan
            }
            67 {
                [SpirvKernels]::Plain($Call,0); [SpirvKernels]::Plain($Call,1); [int]$axis=[int]$s['Axis']; $from=$Call.In[0]; [long]$inner=1; for([int]$k=$axis+1;$k -lt $from.Length;$k++){ $inner*=$from[$k] }
                [SpirvKernels]::Step($plan,[SpirvKernels]::Kernel('gather','',$t,$t),@{ Count=$count; Inner=$inner; Many=[DmlCall]::Many($Call.In[1]); Axis=$from[$axis] },@($i0,[SpirvKernels]::In(1),$o0),[SpirvKernels]::Threads($count)); return $plan
            }
            54 {
                $a=[SpirvKernels]::Strides($Call,0); $b=[SpirvKernels]::Strides($Call,1); $x=[SpirvKernels]::Four($Call.In[0],1); [bool]$turnA=$s['TransA'] -eq '1'; [bool]$turnB=$s['TransB'] -eq '1'; [bool]$third=$Call.In.Length -gt 2
                $g=@{ Rows=$o[2]; Cols=$o[3]; Inner=$x[$turnA ? 2 : 3]; Heads=$o[1]; Alpha=[SpirvKernels]::Number($Call,'Alpha',1); Beta=[SpirvKernels]::Number($Call,'Beta',0); CN=0; CC=0; CI=0; CJ=0 }
                [SpirvKernels]::Name($g,'A',($turnA ? 'NCKI' : 'NCIK'),$a); [SpirvKernels]::Name($g,'B',($turnB ? 'NCJK' : 'NCKJ'),$b); if($third){ [SpirvKernels]::Name($g,'C','NCIJ',[SpirvKernels]::Strides($Call,2)) }
                [SpirvKernels]::Product($plan,$t,$g,$o[0],($third ? @($i0,[SpirvKernels]::In(1),[SpirvKernels]::In(2),$o0) : @($i0,[SpirvKernels]::In(1),$o0))); return $plan
            }
            53 { [SpirvKernels]::Convolution($plan,$Call,$t,$o); return $plan }
            48 { [SpirvKernels]::Plain($Call,0); [SpirvKernels]::Step($plan,[SpirvKernels]::Kernel('softmax','',$t,$t),@{ Rows=$count/$o[3]; Length=$o[3] },@($i0,$o0),$count/$o[3]); return $plan }
            55 { [SpirvKernels]::Reduction($plan,$Call,$t); return $plan }
            115 { [SpirvKernels]::Norm($plan,$Call,$t,$o); return $plan }
        }
        throw [NotSupportedException]::new("No kernel here takes $($Call.Name).")
    }
    # Whether an input lies in order, with nothing repeated.
    hidden static [bool] IsPlain([DmlCall]$Call,[int]$Input){ $have=$Input -lt $Call.Strides.Length ? $Call.Strides[$Input] : $null; if($null -eq $have){ return $true }; $want=[SpirvKernels]::Packed($Call.In[$Input]); for([int]$k=0;$k -lt $want.Length;$k++){ if($Call.In[$Input][$k] -gt 1 -and $have[$k] -ne $want[$k]){ return $false } }; return $true }
    hidden static [void] Plain([DmlCall]$Call,[int]$Input){ if(![SpirvKernels]::IsPlain($Call,$Input)){ throw [NotSupportedException]::new("$($Call.Name) on an input with strides: copy it first, with ELEMENT_WISE_IDENTITY.") } }
    hidden static [void] Move([SpirvPlan]$Plan,[char]$Type,[long[]]$Size,[long]$From,[long[]]$Strides,[long]$To,[long[]]$OutStrides,[SpirvBuffer]$In,[SpirvBuffer]$Out){
        $g=[SpirvKernels]::Sizes($Size); $g.From=$From; $g.To=$To; [SpirvKernels]::Name($g,'X','NCHW',$Strides); [SpirvKernels]::Name($g,'O','NCHW',$OutStrides); [SpirvKernels]::Step($Plan,[SpirvKernels]::Kernel('copy','',$Type,$Type),$g,@($In,$Out),[SpirvKernels]::Threads($g.Count))
    }
    hidden static [void] Product([SpirvPlan]$Plan,[char]$Type,[hashtable]$g,[long]$Batches,[SpirvBuffer[]]$Buffers){
        $g.Count=$Batches*$g.Heads*[Math]::Ceiling($g.Rows/4)*[Math]::Ceiling($g.Cols/4); [SpirvKernels]::Step($Plan,[SpirvKernels]::Kernel('matmul',($Buffers.Length -gt 3 ? 'and third' : ''),$Type,$Type),$g,$Buffers,[SpirvKernels]::Threads($g.Count))
    }
    hidden static [void] Convolution([SpirvPlan]$Plan,[DmlCall]$Call,[char]$Type,[long[]]$o){
        $s=$Call.Settings; for([int]$k=0;$k -lt $Call.In.Length;$k++){ [SpirvKernels]::Plain($Call,$k) }; if([int]$s['Mode'] -ne 1){ throw [NotSupportedException]::new('CONVOLUTION with Mode 0 turns the filter round: turn the weights and use Mode 1.') }; if($Call.In[0].Length -ne 4){ throw [NotSupportedException]::new('CONVOLUTION in three dimensions.') }
        $x=$Call.In[0]; $w=$Call.In[1]; $stride=[SpirvKernels]::Longs($Call,'Strides'); $dilation=[SpirvKernels]::Longs($Call,'Dilations'); $before=[SpirvKernels]::Longs($Call,'StartPadding'); [long]$groups=$s['GroupCount']; [bool]$back=$s['Direction'] -eq '1'; [bool]$bias=$Call.In.Length -gt 2
        $buffers=$bias ? @([SpirvKernels]::In(0),[SpirvKernels]::In(1),[SpirvKernels]::In(2),[SpirvKernels]::Out(0)) : @([SpirvKernels]::In(0),[SpirvKernels]::In(1),[SpirvKernels]::Out(0))
        if(!$back -and $groups -eq 1 -and $w[2]*$w[3] -eq 1 -and $stride[0]*$stride[1] -eq 1 -and !$before[0] -and !$before[1] -and $o[2] -eq $x[2] -and $o[3] -eq $x[3]){   # a 1 x 1 filter is weights (outputs by inputs) times channels by pixels
            $flat=@($buffers); $flat[0]=[SpirvKernels]::In(1); $flat[1]=[SpirvKernels]::In(0); [long]$pixels=$o[2]*$o[3]
            [SpirvKernels]::Product($Plan,$Type,@{ Rows=$o[1]; Cols=$pixels; Inner=$x[1]; Heads=1; Alpha=1; Beta=1; AN=0; AC=0; AI=$x[1]; AK=1; BN=$x[1]*$pixels; BC=0; BK=$pixels; BJ=1; CN=0; CC=0; CI=1; CJ=0 },$o[0],$flat); return
        }
        $g=@{ OutC=$o[1]; OutH=$o[2]; OutW=$o[3]; InC=$x[1]; InH=$x[2]; InW=$x[3]; KernelH=$w[2]; KernelW=$w[3]; StrideH=$stride[0]; StrideW=$stride[1]; DilationH=$dilation[0]; DilationW=$dilation[1]; PadH=$before[0]; PadW=$before[1]; GroupIn=$x[1]/$groups; GroupOut=$o[1]/$groups }
        [long]$wide=$back ? [Math]::Ceiling($o[3]/(4*$stride[1]))*$stride[1] : [Math]::Ceiling($o[3]/4); $g.Count=$o[0]*($groups -gt 1 ? $o[1] : [Math]::Ceiling($o[1]/4))*$o[2]*$wide; [string]$does=(@($bias ? 'bias' : $null; $groups -gt 1 ? 'grouped' : $null) | Where-Object { $_ }) -join ' '
        [SpirvKernels]::Step($Plan,[SpirvKernels]::Kernel(($back ? 'conv-back' : 'conv'),$does,$Type,$Type),$g,$buffers,[SpirvKernels]::Threads($g.Count))
    }
    hidden static [void] Reduction([SpirvPlan]$Plan,[DmlCall]$Call,[char]$Type){
        [SpirvKernels]::Plain($Call,0); $size=[long[]]$Call.In[0].Clone(); [string]$does=@{ 2='sum'; 10='sum'; 7='most'; 8='least'; 11='squares' }[[int]$Call.Settings['Function']]; if(!$does){ throw [NotSupportedException]::new("REDUCE with Function $($Call.Settings['Function']): average, sum, largest, smallest and sum of squares are written.") }
        $axes=[Collections.Generic.List[int]]::new([int[]]$Call.Settings['Axes'].Split(',')); [double]$many=1; if($Call.Settings['Function'] -eq '2'){ foreach($axis in $axes){ $many*=$size[$axis] } }; $from=[SpirvKernels]::In(0); [char]$in=$Type; [int]$turn=0
        while($axes.Count){
            [int]$axis=$axes[$axes.Count-1]; [long]$length=$size[$axis]; [long]$parts=[Math]::Ceiling($length/256); [long]$inner=1; for([int]$k=$axis+1;$k -lt $size.Length;$k++){ $inner*=$size[$k] }; $size[$axis]=$parts; [long]$count=[DmlCall]::Many($size); if($parts -eq 1){ $axes.RemoveAt($axes.Count-1) }
            [bool]$last=$axes.Count -eq 0; $to=[SpirvKernels]::Out(0); if(!$last){ $to=[SpirvBuffer]::new('t',$Plan.Temporary.Count); $Plan.Temporary.Add(4*$count) }; [char]$out=$last ? $Type : 'f'
            [SpirvKernels]::Step($Plan,[SpirvKernels]::Kernel('reduce',($turn++ -and $does -eq 'squares' ? 'sum' : $does),$in,$out),@{ Count=$count; Inner=$inner; Axis=$length; Parts=$parts; Scale=$last ? 1/$many : 1 },@($from,$to),[SpirvKernels]::Threads($count)); $from=$to; $in='f'
        }
    }
    hidden static [void] Norm([SpirvPlan]$Plan,[DmlCall]$Call,[char]$Type,[long[]]$o){
        [SpirvKernels]::Plain($Call,0); [int]$rank=$Call.In[0].Length; $axes=[int[]]@($Call.Settings['Axes'].Split(',') | Sort-Object { [int]$_ }); [int]$first=$rank; for([int]$k=$axes.Length-1;$k -ge 0;$k--){ if($axes[$k] -ne --$first){ throw [NotSupportedException]::new("MEAN_VARIANCE_NORMALIZATION1 over axes $($axes -join ','): the last ones, without a gap, are written.") } }
        [long]$length=1; for([int]$k=$first;$k -lt $rank;$k++){ $length*=$Call.In[0][$k] }; [long]$rows=[DmlCall]::Many($o)/$length; $g=[SpirvKernels]::Sizes($o); $g.Rows=$rows; $g.Length=$length; $g.Epsilon=[SpirvKernels]::Number($Call,'Epsilon',0); $g.Spread=[SpirvKernels]::Number($Call,'NormalizeVariance',1)
        $level=[Collections.Generic.List[SpirvBuffer]]::new(); $does=[Collections.Generic.List[string]]::new(); foreach($one in @{ Role='ScaleTensor'; Name='S'; Does='scale' },@{ Role='BiasTensor'; Name='B'; Does='shift' }){
            [int]$at=[Array]::IndexOf($Call.Role,$one.Role); $strides=[long[]]::new(4); if($at -ge 0){ $strides=[SpirvKernels]::Strides($Call,$at); $have=[SpirvKernels]::Four($Call.In[$at],1); for([int]$k=0;$k -lt 4;$k++){ if($have[$k] -eq 1){ $strides[$k]=0 } }; $level.Add([SpirvKernels]::In($at)); $does.Add($one.Does) }; [SpirvKernels]::Name($g,$one.Name,'NCHW',$strides)
        }
        [string]$do=$does -join ' '; $i0=[SpirvKernels]::In(0); $o0=[SpirvKernels]::Out(0)
        if($length -le 4096){ [SpirvKernels]::Step($Plan,[SpirvKernels]::Kernel('norm-rows',$do,$Type,$Type),$g,@($i0)+$level.ToArray()+@($o0),$rows); return }
        $g.Parts=[Math]::Ceiling($length/4096); [int]$next=$Plan.Temporary.Count; $Plan.Temporary.Add(8*$rows*$g.Parts); $Plan.Temporary.Add(8*$rows); $sums=[SpirvBuffer]::new('t',$next); $levels=[SpirvBuffer]::new('t',$next+1)
        [SpirvKernels]::Step($Plan,[SpirvKernels]::Kernel('norm-sums','',$Type,'f'),$g,@($i0,$sums),$rows*$g.Parts); [SpirvKernels]::Step($Plan,[SpirvKernels]::Kernel('norm-join','','f','f'),$g,@($sums,$levels),[SpirvKernels]::Threads($rows))
        [SpirvKernels]::Step($Plan,[SpirvKernels]::Kernel('norm-apply',$do,$Type,$Type),$g,@($i0,$levels)+$level.ToArray()+@($o0),[SpirvKernels]::Threads($rows*$length))
    }
}
