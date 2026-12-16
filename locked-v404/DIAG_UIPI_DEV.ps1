$ErrorActionPreference = "Continue"
$t = Get-ScheduledTask -TaskName "VMwareWatchdog" -ErrorAction SilentlyContinue
if ($t) {
    Write-Output "TASK_VMwareWatchdog_State=$($t.State) RunLevel=$($t.Principal.RunLevel)"
    foreach ($a in $t.Actions) { Write-Output "  ACTION: Execute=$($a.Execute) Args=$($a.Arguments) WorkDir=$($a.WorkingDirectory)" }
}
$docs = [Environment]::GetFolderPath("MyDocuments")
Write-Output "=== ALL VMwareWatchdog.exe ON C: ==="
foreach ($root in @("C:\VMwareBot", "C:\VMwareWatchdog", (Join-Path $docs "VMwareBot"), "C:\ProgramData")) {
    if (Test-Path $root) {
        Get-ChildItem -Path $root -Filter "*Watchdog*" -Recurse -ErrorAction SilentlyContinue | ForEach-Object {
            Write-Output "  FILE: $($_.FullName) | Size=$($_.Length) | LastWrite=$($_.LastWriteTime)"
        }
    }
}
Write-Output "=== RECENT watchdog.log (tail 15) ==="
foreach ($root in @("C:\VMwareBot", "C:\VMwareWatchdog", (Join-Path $docs "VMwareBot"))) {
    if (Test-Path $root) {
        Get-ChildItem -Path $root -Filter "watchdog.log" -Recurse -ErrorAction SilentlyContinue | ForEach-Object {
            Write-Output "--- $($_.FullName) ($($_.LastWriteTime)) ---"
            Get-Content $_.FullName -Tail 15 | ForEach-Object { Write-Output "  $_" }
        }
    }
}
$sh = New-Object -ComObject WScript.Shell
foreach ($lnk in @("PB_HostSheetBridge.lnk", "PB_VMwareWatchdog.lnk")) {
    $p = Join-Path "$env:APPDATA\Microsoft\Windows\Start Menu\Programs\Startup" $lnk
    if (Test-Path $p) {
        $sc = $sh.CreateShortcut($p)
        Write-Output "LNK $lnk -> Target=$($sc.TargetPath) Args=$($sc.Arguments)"
    }
}

