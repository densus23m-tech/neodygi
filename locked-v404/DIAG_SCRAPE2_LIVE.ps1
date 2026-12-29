$ErrorActionPreference = "Continue"
$docs = [Environment]::GetFolderPath("MyDocuments")
$botRoot = Join-Path $docs "VMwareBot"
$hostDir = Join-Path $botRoot "Host"
Write-Output "=== CHECKING SCRAPE2 DISPATCHER & LOGS ==="
Write-Output "--- Running PowerShell / Python / WScript / Scheduled Tasks ---"
Get-CimInstance Win32_Process | Where-Object { $_.Name -match 'HostSheetBridge|powershell|pwsh|wscript|cscript|python|node|cmd' -and $_.ProcessId -ne $PID } | Select-Object ProcessId, Name, CommandLine | Format-List | Out-String
Write-Output "--- Scheduled Tasks matching PB/Scrape/VM/Bridge ---"
Get-ScheduledTask -EA SilentlyContinue | Where-Object { $_.TaskName -match 'PB|Scrape|VM|Bridge|Bot|Host|Watchdog|Agent' } | Select-Object TaskName, State, @{N='Action';E={$_.Actions.Execute + ' ' + $_.Actions.Arguments}} | Format-Table -AutoSize | Out-String
Write-Output "--- Startup folders ---"
Get-ChildItem "$env:APPDATA\Microsoft\Windows\Start Menu\Programs\Startup", "C:\ProgramData\Microsoft\Windows\Start Menu\Programs\Startup" -EA SilentlyContinue | Select-Object Name, FullName | Format-Table -AutoSize | Out-String
Write-Output "--- bridge.log.old lines matching 16:05 or SCRAPE or KICK or STOP_VMS or DIAG ---"
$oldLog = Join-Path $hostDir "bridge.log.old"
if (Test-Path -LiteralPath $oldLog) {
    Select-String -Path $oldLog -Pattern 'SCRAPE|KICK|STOP_VMS|DIAG|VMP-|16:05|15:51' | Select-Object -Last 30 | ForEach-Object { $_.Line }
}
Write-Output "--- Folders in C:\ and Desktop ---"
Get-ChildItem "C:\" -Directory -EA SilentlyContinue | Select-Object Name | Format-Table -AutoSize | Out-String
Get-ChildItem "$env:USERPROFILE\Desktop" -EA SilentlyContinue | Select-Object Name, LastWriteTime | Format-Table -AutoSize | Out-String
Write-Output "--- Inside VM 1..8 & VM WEB 1..4 idpw & C:\ kode via shared/vmrun? Check queue/pongs ---"
foreach ($pf in (Get-ChildItem (Join-Path $botRoot "queue\pongs\*.pong") -EA SilentlyContinue)) {
    Write-Output ($pf.Name + " => " + ((Get-Content $pf.FullName -Raw -EA SilentlyContinue) -replace '\r?\n', ' | '))
}
