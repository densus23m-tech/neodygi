$ErrorActionPreference = "Continue"
$docs = [Environment]::GetFolderPath("MyDocuments")
$wdLog = Join-Path $docs "VMwareBot\Watchdog\watchdog.log"
Write-Output "ADMIN=$(([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator))"
if (Test-Path $wdLog) {
    Write-Output "=== VMwareBot\Watchdog\watchdog.log (tail 15) ==="
    Get-Content $wdLog -Tail 15 | ForEach-Object { Write-Output "  $_" }
}
$wdExe = Join-Path $docs "VMwareBot\Watchdog\VMwareWatchdog.exe"
Write-Output "=== LIVE RE-TEST --return-folder-now (Admin!) ==="
$p = Start-Process -FilePath $wdExe -ArgumentList "--return-folder-now" -WorkingDirectory (Split-Path $wdExe -Parent) -PassThru -Wait
Write-Output "ExitCode=$($p.ExitCode)"
if (Test-Path $wdLog) {
    Write-Output "=== watchdog.log AFTER RE-TEST (tail 6) ==="
    Get-Content $wdLog -Tail 6 | ForEach-Object { Write-Output "  $_" }
}



