$ErrorActionPreference = "Continue"
$docs = [Environment]::GetFolderPath("MyDocuments")
Write-Output "HOST=$env:COMPUTERNAME | ADMIN=$(([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator))"
$t = Get-ScheduledTask -TaskName "VMwareWatchdog" -ErrorAction SilentlyContinue
if ($t) {
    Write-Output "TASK_VMwareWatchdog: State=$($t.State) RunLevel=$($t.Principal.RunLevel) Exec=$($t.Actions[0].Execute)"
} else {
    Write-Output "TASK_VMwareWatchdog: NONE"
}
$t2 = Get-ScheduledTask -TaskName "PB_HostSheetBridge_Guard" -ErrorAction SilentlyContinue
if ($t2) {
    Write-Output "TASK_HostGuard: State=$($t2.State) RunLevel=$($t2.Principal.RunLevel) Exec=$($t2.Actions[0].Execute) Args=$($t2.Actions[0].Arguments)"
} else {
    Write-Output "TASK_HostGuard: NONE"
}
$legDir = Join-Path $docs "VMwareWatchdog"
if (Test-Path $legDir) {
    Write-Output "=== LEGACY $legDir ==="
    Get-ChildItem $legDir -ErrorAction SilentlyContinue | ForEach-Object { Write-Output "  $($_.Name) | Size=$($_.Length) | LastWrite=$($_.LastWriteTime)" }
    $legLog = Join-Path $legDir "watchdog.log"
    if (Test-Path $legLog) {
        Write-Output "--- LEGACY watchdog.log (tail 20) ---"
        Get-Content $legLog -Tail 20 | ForEach-Object { Write-Output "  $_" }
    }
} else {
    Write-Output "LEGACY $legDir : NOT FOUND"
}


