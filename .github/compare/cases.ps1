class Item{[int]$Id;[string]$Name;[double]$Price;Item([int]$i){$this.Id=$i;$this.Name="item$($i % 7)";$this.Price=$i*0.5}}
function Test-Typed([int]$n){[long]$s=0;for([int]$i=1;$i -le $n;$i++){$s=($s*31+$i) % 1000003};$s}
function Test-Untyped($n){$s=0;for($i=1;$i -le $n;$i++){$s=($s*31+$i) % 1000003};$s}
function Test-Known($n){$s=0;1..$n | ForEach-Object { $s=($s*31+$_) % 1000003 };$s}
function Test-Picked($n){$all=@({param($x) $x+1},{param($x) $x*2},{param($x) $x-3});$s=0;for($i=0;$i -lt $n;$i++){$s=(& $all[$s % 3] $s) % 1000003};$s}
function Test-Captured($n){$k=$n % 13;$b={param($x) $x*$k+1}.GetNewClosure();$s=0;for($i=0;$i -lt $n;$i++){$s=(& $b $s) % 1000003};$s}
function Test-Mixed($n){$c=0;1..$n | ForEach-Object { if($_ % 3 -eq 0){"t$_"}elseif($_ % 3 -eq 1){[double]$_/2}else{$_} } | ForEach-Object { if($_ -is [string]){$c+=$_.Length}elseif($_ -is [double]){$c+=2}else{$c+=1} };$c}
function Test-Nested($n){$s=0;1..$n | ForEach-Object { $o=$_;1..10 | Where-Object { ($_+$o) % 3 -eq 0 } | ForEach-Object { $s=($s+$_*$o) % 1000003 } };$s}
function Test-Early($n){$s=0;for($i=1;$i -le $n;$i++){$s+=(1..1000000 | Where-Object { $_ % 7 -eq 0 } | Select-Object -First 3 | ForEach-Object { $_+$i } | Select-Object -Last 1)};$s}
function Test-Objects($n){$all=1..$n | ForEach-Object { [Item]::new($_) };($all | Where-Object { $_.Price -gt 100 } | Sort-Object Name,Id -Descending | Select-Object -First 5 | ForEach-Object { "$($_.Name):$($_.Id)" }) -join ','}
function Test-Text($n){$d=@{};1..$n | ForEach-Object { $k="k$($_ % 997)";$d[$k]=[int]$d[$k]+$_ };$s=0;foreach($k in ($d.Keys | Sort-Object)){$s=($s*31+$d[$k]) % 1000003};$s}
