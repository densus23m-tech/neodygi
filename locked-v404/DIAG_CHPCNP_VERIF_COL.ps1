$ErrorActionPreference = "Continue"
[Console]::WriteLine("=== DIAG_CHPCNP_VERIF_COL START ===")
$docsDir = [Environment]::GetFolderPath("MyDocuments")
$mcr = Join-Path $docsDir "ChP-CNP.mcr"
if (Test-Path -LiteralPath $mcr) {
    $lines = Get-Content -LiteralPath $mcr
    [Console]::WriteLine("ChP-CNP.mcr lines=$($lines.Count) size=$((Get-Item -LiteralPath $mcr).Length)")
    for ($i = 0; $i -lt $lines.Count; $i++) {
        if ($lines[$i] -match '(?i)VERIF|PANGKAT|RANK|CASH|LEVELBP|EMAIL|LABEL\s*:') {
            $from = [Math]::Max(0, $i - 1)
            $to   = [Math]::Min($lines.Count - 1, $i + 6)
            if ($lines[$i] -match '(?i)VERIF|EMAIL|PANGKAT|CASH|LEVELBP') {
                [Console]::WriteLine("--- MATCH L$($i+1): $($lines[$i]) ---")
                for ($j = $from; $j -le $to; $j++) {
                    [Console]::WriteLine("  L$($j+1): $($lines[$j])")
                }
            }
        }
    }
} else {
    [Console]::WriteLine("MISSING: $mcr")
}

# Cek bridge.log tail 30 baris terakhir di PC SCRAPE 2
$logPath = Join-Path $docsDir "VMwareBot\Host\bridge.log"
if (Test-Path -LiteralPath $logPath) {
    [Console]::WriteLine("=== bridge.log tail 30 ===")
    Get-Content -LiteralPath $logPath -Tail 30 | ForEach-Object { [Console]::WriteLine($_) }
}
[Console]::WriteLine("=== DIAG_CHPCNP_VERIF_COL END ===")
exit 0
