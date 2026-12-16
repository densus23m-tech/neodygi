$ErrorActionPreference = "Continue"
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
$uac = (Get-ItemProperty "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System" -Name EnableLUA -ErrorAction SilentlyContinue).EnableLUA
Write-Output "SCRIPT_ADMIN=$isAdmin | UAC_EnableLUA=$uac | USER=$env:USERNAME"

Write-Output "=== PROCESSES (vmware / HostSheetBridge / VMwareWatchdog) ==="
foreach ($pn in @("vmware", "HostSheetBridge", "VMwareWatchdog")) {
    $procs = Get-Process -Name $pn -ErrorAction SilentlyContinue
    if (-not $procs) { Write-Output "  $pn : NOT RUNNING"; continue }
    foreach ($p in $procs) {
        $path = ""
        $canOpen = "YES"
        try { $path = $p.MainModule.FileName } catch { $canOpen = "ACCESS_DENIED(ELEVATED!)" }
        Write-Output "  $pn PID=$($p.Id) CanOpenFromMe=$canOpen Path=$path"
    }
}

Write-Output "=== SCHEDULED TASKS (VMware / Host / Bot) ==="
Get-ScheduledTask -ErrorAction SilentlyContinue | Where-Object { $_.TaskName -match "VMware|Host|Bot|PB|Watchdog" } | ForEach-Object {
    Write-Output "  TASK: $($_.TaskName) | State=$($_.State) | RunLevel=$($_.Principal.RunLevel)"
}

Write-Output "=== STARTUP / RUN KEYS ==="
Get-ItemProperty "HKCU:\Software\Microsoft\Windows\CurrentVersion\Run" -ErrorAction SilentlyContinue | Format-List | Out-String | Write-Output
Get-ChildItem "$env:APPDATA\Microsoft\Windows\Start Menu\Programs\Startup" -ErrorAction SilentlyContinue | ForEach-Object { Write-Output "  STARTUP: $($_.Name)" }

Write-Output "=== ALL watchdog.log FILES ==="
$docs = [Environment]::GetFolderPath("MyDocuments")
Get-ChildItem -Path (Join-Path $docs "VMwareBot") -Filter "watchdog.log" -Recurse -ErrorAction SilentlyContinue | ForEach-Object {
    Write-Output "  LOG: $($_.FullName) | LastWrite=$($_.LastWriteTime) | Size=$($_.Length)"
    Get-Content $_.FullName -Tail 8 | ForEach-Object { Write-Output "    $_" }
}
