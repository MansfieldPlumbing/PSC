#!/bin/bash
# compare.sh <runspace> <folder of PowerShell> <empty folder>: the same lines in PSC's runspace and in PowerShell, one table.
# Each case runs five times with n and three times with 2n. "first" holds everything that a runtime still has to compile, "middle"
# is the median of the runs with n. "2n" says how many times longer twice the work takes in PSC: near 2 means that all of it is
# done. Both have to print the same answers, and every answer depends on every step.
set -e
here=$(cd "$(dirname "$0")" && pwd); runspace=$(realpath "$1"); home=$(realpath "$2"); mkdir -p "$3"; cd "$3"
mkdir -p net; for file in "$home"/System*.dll "$home"/netstandard.dll; do ln -sf "$file" net/; done
lines(){
  cat "$here/cases.ps1"
  while read -r name n; do
    for size in $n $n $n $n $n $((2*n)) $((2*n)) $((2*n)); do
      echo "\$t=[Diagnostics.Stopwatch]::GetTimestamp();\$r=Test-$name $size;\$e=[Diagnostics.Stopwatch]::GetTimestamp()-\$t;\"%% $name $size \$e \$r\""
    done
  done <<'CASES'
Typed 1000000
Untyped 1000000
Known 100000
Picked 50000
Captured 50000
Mixed 50000
Nested 5000
Early 50
Objects 10000
Text 50000
CASES
}
lines > cases.ps1
# Trees of .NET's expression classes, by stage. PowerShell's compiler makes the assembly that both load.
"$home/pwsh" -NoProfile -Command "Add-Type -TypeDefinition (Get-Content -Raw '$here/trees.cs') -OutputAssembly '$PWD/net/Trees.dll' -OutputType Library"
for size in 5 20 100 1000; do echo "[Trees]::Once($size)"; done > trees; for size in 5 20 100 1000; do echo "[Trees]::Many($size)"; done >> trees
(echo "Add-Type -Path 'net/Trees.dll'"; cat trees) > trees.ps1
(echo "Add-Type -Path 'net/System.Private.CoreLib.dll'"; cat trees.ps1) > trees.in
"$runspace" < trees.in > trees.psc; "$home/pwsh" -NoProfile -File trees.ps1 > trees.pwsh
(echo "Add-Type -Path 'net/System.Private.CoreLib.dll'"; cat cases.ps1) > cases.in
for turn in 1 2 3; do
  s=$(date +%s%N); "$runspace" < cases.in > psc.$turn; e=$(date +%s%N); echo "%% Whole 0 $((e-s)) x" >> psc.$turn
  s=$(date +%s%N); "$home/pwsh" -NoProfile -File cases.ps1 > pwsh.$turn; e=$(date +%s%N); echo "%% Whole 0 $((e-s)) x" >> pwsh.$turn
  s=$(date +%s%N); echo "'x'" | "$runspace" > /dev/null; e=$(date +%s%N); echo "%% Start 0 $((e-s)) x" >> psc.$turn
  s=$(date +%s%N); "$home/pwsh" -NoProfile -Command "'x'" > /dev/null; e=$(date +%s%N); echo "%% Start 0 $((e-s)) x" >> pwsh.$turn
done
awk '
  function middle(list,   a,n,i,j,t){n=split(list,a," ");for(i=2;i<=n;i++)for(j=i;j>1&&a[j]+0<a[j-1]+0;j--){t=a[j];a[j]=a[j-1];a[j-1]=t}return a[int((n+1)/2)]}
  {i=index($0,"%% ");if(!i)next;$0=substr($0,i+3);who=FILENAME;sub(/\..*/,"",who);key=$1;n=$2;ms=$3/1e6;$1=$2=$3="";
   if(!(key in seen)){seen[key]=1;order[++count]=key;size[key]=n}
   k=who SUBSEP key SUBSEP (n==size[key]?1:2);times[k]=times[k] " " ms;
   if(n==size[key]&&!((FILENAME,key) in begun)){begun[FILENAME,key]=1;first[who,key]=first[who,key] " " ms}
   a=key SUBSEP n;if(!(a in answer))answer[a]=$0;else if(answer[a]!=$0)wrong[key]=1}
  END{printf "%-9s%9s%12s%12s%12s%12s%9s%7s  %s\n","case","n","PSC first","middle","pwsh first","middle","ratio","2n","answers"
   for(c=1;c<=count;c++){key=order[c];p=middle(times["psc",key,1]);q=middle(times["pwsh",key,1]);
    printf "%-9s%9d%12.2f%12.2f%12.2f%12.2f%8.1fx%7s  %s\n",key,size[key],middle(first["psc",key]),p,middle(first["pwsh",key]),q,q/p,(("psc",key,2) in times)?sprintf("%.1f",middle(times["psc",key,2])/p):"-",(key in wrong)?"DIFFER":"same";if(key in wrong)bad=1}
   exit bad}' psc.[1-3] pwsh.[1-3]
echo
awk 'BEGIN{printf "%-24s%12s%12s%12s%12s  %s\n","tree, microseconds","made","compiled","first call","each call","answer"}
  {i=index($0,"@@ ");if(!i)next;split(substr($0,i+3),p," ");k=p[1] " steps, " p[2];if(!(k in a)){a[k]=p[7];order[++n]=k}
   if(a[k]!=p[7])bad=1;who=FILENAME;sub(/trees\./,"",who);row[k,who]=sprintf("%12s%12s%12s%12s  %s",p[3],p[4],p[5],p[6],a[k]==p[7]?"same":"DIFFER")}
  END{for(i=1;i<=n;i++){printf "%-18s%-6s%s\n",order[i],"PSC",row[order[i],"psc"];printf "%-18s%-6s%s\n","","pwsh",row[order[i],"pwsh"]};exit bad}' trees.psc trees.pwsh
