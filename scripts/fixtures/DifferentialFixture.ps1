# File-backed typed source for the PSC differential tests.
class PscReferenceFixture {
    static [double] Number([double]$value){return $value}
    static [int] Mutate([int[]]$values){$values[1]=7;return $values[0]}
    static [int] Failure([int]$value){throw [InvalidOperationException]::new('reference failure')}
    static [int] Value([int]$value){return $value}
}
class PscLoweredFixture {
    static [double] Number([double]$value){return $value+0.0}
    static [int] Mutate([int[]]$values){$values[1]=8;return $values[0]}
    static [int] Failure([int]$value){throw [InvalidOperationException]::new('lowered failure')}
    static [int] Value([int]$value){return $value}
}
