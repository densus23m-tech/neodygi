$ErrorActionPreference = "Continue"
$docsDir = [Environment]::GetFolderPath("MyDocuments")
$hostDir = Join-Path $docsDir "VMwareBot\Host"
$vmRoot  = Join-Path $docsDir "Virtual Machines"
Write-Host "=== BRIDGE.LOG 11:00-17:43 KEY LINES (WARN/ERROR/SNAPSHOT/SHUTDOWN/RESTART/DC) ==="
$blog = Join-Path $hostDir "bridge.log"
if (Test-Path $blog) {
  Get-Content $blog -EA SilentlyContinue | Where-Object { $_ -match '2026-12-29 (1[1-7]):' -and $_ -match 'WARN|ERROR|Deteksi|Snapshot|freeze|Shutdown|restart|stage=|anomali|backup|restore' } | Select-Object -Last 40 | ForEach-Object { Write-Host "  $_" }
}
Write-Host "`n=== VM 1 & VM 18 & VM 36 vmware.log LINES 17:35..17:42:25 (BEFORE POWEROFF) ==="
foreach ($vn in @("VM 1","VM 18","VM 36")) {
  $lp = Join-Path $vmRoot "$vn\vmware.log"
  if (Test-Path $lp) {
    $hits = @(Get-Content $lp -EA SilentlyContinue | Where-Object { $_ -match '^2026-12-29T17:(3[5-9]|4[0-2])' -and $_ -match 'Power|Shutdown|Reset|DX11|MKS|Exception|error|fail|MemSched|Vix|VMXVmdb|Soft|Hard|Stop' } | Select-Object -Last 18)
    Write-Host "--- $vn ($($hits.Count) hits) ---"
    $hits | ForEach-Object { Write-Host "  $_" }
  }
}
Write-Host "`n=== CHECK VMware Workstation UI LOG / RECENT POWEROFF CALLER ==="
$uiLogs = @(Get-ChildItem "$env:TEMP\vmware-*" -Filter "vmware-ui-*.log" -EA SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 2)
foreach ($ul in $uiLogs) {
  Write-Host "--- $($ul.Name) ($($ul.LastWriteTime.ToString('HH:mm:ss'))) ---"
  Get-Content $ul.FullName -EA SilentlyContinue | Where-Object { $_ -match '17:4[0-3]' -and $_ -match 'Power|Off|Close|Shutdown|Error|Crash|Quit' } | Select-Object -Last 15 | ForEach-Object { Write-Host "  $_" }
}
Write-Host "`n=== CHECK live_vm_ids.json & active_vms_snapshot.txt ==="
$lvi = Join-Path $hostDir "live_vm_ids.json"
if (Test-Path $lvi) { Write-Host "live_vm_ids.json ($((Get-Item $lvi).LastWriteTime.ToString('yyyy-MM-dd HH:mm:ss')), $((Get-Item $lvi).Length)B)" }
$avs = Join-Path $hostDir "active_vms_snapshot.txt"
if (Test-Path $avs) { Write-Host "active_vms_snapshot.txt ($((Get-Item $avs).LastWriteTime.ToString('yyyy-MM-dd HH:mm:ss')), $((Get-Content $avs).Count) lines)" }
