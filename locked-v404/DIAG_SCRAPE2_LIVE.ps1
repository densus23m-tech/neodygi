$ErrorActionPreference = "Continue"
$docs = [Environment]::GetFolderPath("MyDocuments")
$botRoot = Join-Path $docs "VMwareBot"
$hostDir = Join-Path $botRoot "Host"
$vmrun = "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe"

Write-Output "=== PC SCRAPE 2 LIVE DIAGNOSTIC ($(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')) ==="
Write-Output "--- [1] RUNNING VMs ---"
if (Test-Path -LiteralPath $vmrun) {
    & $vmrun -T ws list 2>&1
}

Write-Output "`n--- [2] PROCESSES ---"
Get-Process -EA SilentlyContinue | Where-Object { $_.ProcessName -match 'HostSheetBridge|FleetAgent|vmware|node|python|powershell' } |
    Select-Object ProcessName, Id, StartTime, MainWindowTitle | Format-Table -AutoSize | Out-String

Write-Output "--- [3] HOST DIR & CONFIG ---"
if (Test-Path -LiteralPath $hostDir) {
    Get-ChildItem -LiteralPath $hostDir -EA SilentlyContinue | Select-Object Name, Length, LastWriteTime | Format-Table -AutoSize | Out-String
    $cfgPath = Join-Path $hostDir "config.ini"
    if (Test-Path -LiteralPath $cfgPath) {
        Write-Output "=== config.ini (masked token) ==="
        (Get-Content -LiteralPath $cfgPath -EA SilentlyContinue) | ForEach-Object { $_ -replace '(?i)(SecretToken\s*=\s*).*', '$1***MASKED***' }
    }
}

Write-Output "`n--- [4] HOST BRIDGE LOG TAIL (LAST 60 LINES) ---"
$logCandidates = @(
    (Join-Path $hostDir "bridge.log"),
    (Join-Path $hostDir "HostSheetBridge.log"),
    (Join-Path $botRoot "Host\bridge.log"),
    (Join-Path $botRoot "logs\bridge.log")
)
$foundLog = $null
foreach ($lc in $logCandidates) {
    if (Test-Path -LiteralPath $lc) { $foundLog = $lc; break }
}
if (-not $foundLog -and (Test-Path -LiteralPath $hostDir)) {
    $foundLog = (Get-ChildItem -LiteralPath $hostDir -Filter "*.log" -EA SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1).FullName
}
if ($foundLog) {
    Write-Output "LogFile: $foundLog"
    Get-Content -LiteralPath $foundLog -Tail 60 -EA SilentlyContinue
} else {
    Write-Output "No bridge log found!"
}

Write-Output "`n--- [5] QUEUE & SCRAPE FILES ---"
$qDir = Join-Path $botRoot "queue"
if (Test-Path -LiteralPath $qDir) {
    Get-ChildItem -LiteralPath $qDir -Recurse -Depth 2 -EA SilentlyContinue | Select-Object FullName, Length, LastWriteTime | Format-Table -AutoSize | Out-String
}
$scrDir = Join-Path $hostDir "scrape_jobs"
if (Test-Path -LiteralPath $scrDir) {
    Get-ChildItem -LiteralPath $scrDir -EA SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 15 Name, Length, LastWriteTime | Format-Table -AutoSize | Out-String
}
