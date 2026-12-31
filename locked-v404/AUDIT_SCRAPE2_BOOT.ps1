$ErrorActionPreference = "Continue"
$docs = [Environment]::GetFolderPath("MyDocuments")
$hostDir = Join-Path $docs "VMwareBot\Host"
$vmrun = @(
    "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe",
    "C:\Program Files\VMware\VMware Workstation\vmrun.exe"
) | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1

Write-Output "=== PC SCRAPE 2 BOOT & VM AUDIT (READ-ONLY) ==="
Write-Output "Host: $env:COMPUTERNAME | User: $env:USERNAME | Docs: $docs"

Write-Output "`n--- [1] RUNNING VMs (WMI + vmrun) ---"
$wmiVmx = @(Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe' OR Name='vmware-vmx-debug.exe'" -EA SilentlyContinue | ForEach-Object {
    $cl = [string]$_.CommandLine
    if ($cl -match '"([A-Za-z]:\\[^"]+\.vmx)"') { $Matches[1] }
    elseif ($cl -match '([A-Za-z]:\\[^\r\n"]+?\.vmx)') { $Matches[1] }
} | Sort-Object -Unique)
Write-Output "WMI vmware-vmx count: $($wmiVmx.Count)"
foreach ($v in $wmiVmx) { Write-Output "  [WMI] $v" }
if ($vmrun) {
    $vrList = @(& $vmrun -T ws list 2>&1 | Where-Object { $_ -match '\.vmx$' })
    Write-Output "vmrun list count: $($vrList.Count)"
    foreach ($v in $vrList) { Write-Output "  [VMR] $v" }
}
Write-Output "vmware.exe GUI count: $(@(Get-Process -Name 'vmware' -EA SilentlyContinue).Count) | VMwareWatchdog: $(@(Get-Process -Name 'VMwareWatchdog' -EA SilentlyContinue).Count) | HostSheetBridge: $(@(Get-Process -Name 'HostSheetBridge' -EA SilentlyContinue).Count)"

Write-Output "`n--- [2] config.ini ---"
$cfgP = Join-Path $hostDir "config.ini"
if (Test-Path -LiteralPath $cfgP) {
    Get-Content -LiteralPath $cfgP -EA SilentlyContinue | Where-Object { $_ -notmatch '(?i)secret|token|pass' } | ForEach-Object { Write-Output "  $_" }
} else { Write-Output "  (not found at $cfgP)" }

Write-Output "`n--- [3] Documents\VMwareBot\Host files ---"
if (Test-Path -LiteralPath $hostDir) {
    Get-ChildItem -LiteralPath $hostDir -File -EA SilentlyContinue | Sort-Object Name | ForEach-Object {
        Write-Output ("  {0,-42} {1,9}B  {2}" -f $_.Name, $_.Length, $_.LastWriteTime.ToString("yyyy-MM-dd HH:mm:ss"))
    }
}

Write-Output "`n--- [4] Scheduled Tasks (PB / Host / VM / Boot / Watchdog) ---"
try {
    Get-ScheduledTask -EA SilentlyContinue | Where-Object { $_.TaskName -match '(?i)PB|Host|VM|Boot|Watchdog|Scrape|Auto' } | ForEach-Object {
        $act = ($_.Actions | ForEach-Object { "$($_.Execute) $($_.Arguments)" }) -join "; "
        $trig = ($_.Triggers | ForEach-Object { $_.CimClass.CimClassName }) -join ","
        Write-Output "  [$($_.State)] $($_.TaskName) | Trig=$trig | Act=$act"
    }
} catch { Write-Output "  ERR: $($_.Exception.Message)" }

Write-Output "`n--- [5] Startup Folders & Registry Run ---"
foreach ($sp in @(
    [Environment]::GetFolderPath("Startup"),
    [Environment]::GetFolderPath("CommonStartup")
)) {
    if ($sp -and (Test-Path -LiteralPath $sp)) {
        Write-Output "  Dir: $sp"
        Get-ChildItem -LiteralPath $sp -EA SilentlyContinue | ForEach-Object { Write-Output "    - $($_.Name)" }
    }
}
foreach ($rk in @("HKCU:\Software\Microsoft\Windows\CurrentVersion\Run", "HKLM:\Software\Microsoft\Windows\CurrentVersion\Run")) {
    try {
        $props = Get-ItemProperty -Path $rk -EA SilentlyContinue
        if ($props) {
            $props.PSObject.Properties | Where-Object { $_.Name -notmatch '^PS' } | ForEach-Object {
                Write-Output "  [REG $rk] $($_.Name) = $($_.Value)"
            }
        }
    } catch {}
}

Write-Output "`n--- [6] inventory.vmls structure ---"
$inv = Join-Path ([Environment]::GetFolderPath("ApplicationData")) "VMware\inventory.vmls"
if (Test-Path -LiteralPath $inv) {
    Get-Content -LiteralPath $inv -EA SilentlyContinue | Where-Object { $_ -match '\.(config|DisplayName|ParentID|ItemID|Type)\s*=' } | ForEach-Object { Write-Output "  $_" }
} else { Write-Output "  (inventory.vmls not found at $inv)" }
Write-Output "=== AUDIT DONE ==="
