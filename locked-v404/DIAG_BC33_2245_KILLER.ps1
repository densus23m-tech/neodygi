$ErrorActionPreference = "Continue"
$os = Get-CimInstance Win32_OperatingSystem
Write-Host "NOW=$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') | LastBoot=$($os.LastBootUpTime)"
Write-Host "VMX=$(@(Get-Process -Name 'vmware-vmx' -EA SilentlyContinue).Count) | GUI=$(@(Get-Process -Name 'vmware' -EA SilentlyContinue).Count)"
Write-Host "`n=== SYSTEM EVENTS LAST 10 MIN ==="
Get-WinEvent -FilterHashtable @{LogName='System'; StartTime=(Get-Date).AddMinutes(-10)} -EA SilentlyContinue | Select-Object -First 20 | ForEach-Object {
    Write-Host ("  [{0}] {1} | {2} #{3} | {4}" -f $_.TimeCreated.ToString("HH:mm:ss"), $_.LevelDisplayName, $_.ProviderName, $_.Id, (($_.Message -replace '[\r\n]+',' ').Substring(0,[Math]::Min(160,(($_.Message -replace '[\r\n]+',' ').Length)))))
}
Write-Host "`n=== APP EVENTS LAST 10 MIN ==="
Get-WinEvent -FilterHashtable @{LogName='Application'; StartTime=(Get-Date).AddMinutes(-10)} -EA SilentlyContinue | Select-Object -First 15 | ForEach-Object {
    Write-Host ("  [{0}] {1} | {2} #{3} | {4}" -f $_.TimeCreated.ToString("HH:mm:ss"), $_.LevelDisplayName, $_.ProviderName, $_.Id, (($_.Message -replace '[\r\n]+',' ').Substring(0,[Math]::Min(160,(($_.Message -replace '[\r\n]+',' ').Length)))))
}
Write-Host "`n=== BRIDGE.LOG TAIL 20 ==="
Get-Content "C:\Users\Administrator\Documents\VMwareBot\Host\bridge.log" -Tail 20 -EA SilentlyContinue | ForEach-Object { Write-Host "  $_" }
Write-Host "`n=== VM 1 & VM 28 vmware.log TAIL 15 ==="
foreach ($vn in @("VM 1","VM 28")) {
    $lp = "C:\Users\Administrator\Documents\Virtual Machines\$vn\vmware.log"
    if (Test-Path $lp) {
        Write-Host "--- $vn (MTime=$((Get-Item $lp).LastWriteTime.ToString('HH:mm:ss'))) ---"
        Get-Content $lp -Tail 15 -EA SilentlyContinue | ForEach-Object { Write-Host "  $_" }
    }
}
Write-Host "`n=== DESKTOP SCRIPTS & SCHEDULED TASKS (NON-MS) ==="
Get-ChildItem "C:\Users\Administrator\Desktop" -EA SilentlyContinue | ForEach-Object { Write-Host "  Desktop: $($_.Name) ($($_.LastWriteTime.ToString('yyyy-MM-dd HH:mm')))" }
Get-ScheduledTask -EA SilentlyContinue | Where-Object { $_.TaskPath -notlike '\Microsoft\*' -and $_.State -ne 'Disabled' } | ForEach-Object {
    $inf = $_ | Get-ScheduledTaskInfo -EA SilentlyContinue
    Write-Host "  Task: $($_.TaskName) | State=$($_.State) | LastRun=$($inf.LastRunTime) | Act=$($_.Actions.Execute) $($_.Actions.Arguments)"
}
Write-Host "`n=== RECENT PROCESS LAUNCHERS / POWERSHELL / CMD / WATCHDOG ==="
Get-Process -Name "powershell","cmd","wscript","cscript","VMwareWatchdog*","HostSheetBridge*" -EA SilentlyContinue | ForEach-Object {
    $cl = (Get-CimInstance Win32_Process -Filter "ProcessId=$($_.Id)" -EA SilentlyContinue).CommandLine
    Write-Host "  Proc $($_.ProcessName) PID=$($_.Id) Start=$($_.StartTime) | $cl"
}
