$ErrorActionPreference = "Continue"
# Stop old DIAG_AND_START_VMS loop
foreach ($ps in @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -EA SilentlyContinue)) {
    if ([int]$ps.ProcessId -eq $PID) { continue }
    if ([string]$ps.CommandLine -match 'hub_repo_.*\.ps1') { try { Stop-Process -Id ([int]$ps.ProcessId) -Force -EA SilentlyContinue } catch {} }
}
foreach ($vr in @(Get-Process -Name "vmrun" -EA SilentlyContinue)) { try { Stop-Process -Id $vr.Id -Force -EA SilentlyContinue } catch {} }

# 1. Exact vmware-vmx processes + SessionId
$vmxs = @(Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe'" -EA SilentlyContinue)
[Console]::WriteLine("=== RUNNING vmware-vmx.exe COUNT: $($vmxs.Count) ===")
foreach ($v in @($vmxs | Select-Object -First 5)) {
    [Console]::WriteLine("  PID=$($v.ProcessId) Sess=$($v.SessionId) WS=$([math]::Round($v.WorkingSetSize/1MB))MB Cmd=$($v.CommandLine)")
}

# 2. HostSheetBridge SessionId & VMware services
$hb = @(Get-CimInstance Win32_Process -Filter "Name='HostSheetBridge.exe'" -EA SilentlyContinue)
foreach ($h in $hb) { [Console]::WriteLine("HostSheetBridge PID=$($h.ProcessId) Sess=$($h.SessionId)") }
foreach ($svc in @(Get-Service -Name "VM*" -EA SilentlyContinue)) {
    [Console]::WriteLine("SVC $($svc.Name) = $($svc.Status)")
}

# 3. Read VM 15 & VM 16 vmware.log AFTER 23:05 start attempt!
foreach ($vn in @("VM 15", "VM 16")) {
    $vLog = "C:\Users\Administrator\Documents\Virtual Machines\$vn\vmware.log"
    [Console]::WriteLine("=== AFTER-ATTEMPT vmware.log: $vn ===")
    if (Test-Path -LiteralPath $vLog) {
        $fi = Get-Item -LiteralPath $vLog
        [Console]::WriteLine("  LastWrite=$($fi.LastWriteTime) Size=$($fi.Length)")
        foreach ($ln in @(Get-Content -LiteralPath $vLog -Tail 25 -EA SilentlyContinue)) { [Console]::WriteLine("  $ln") }
    } else { [Console]::WriteLine("  MISSING: $vLog") }
}

# 4. Also check where VM 15.vmx actually lives in inventory.vmls!
$invPath = Join-Path ([Environment]::GetFolderPath("ApplicationData")) "VMware\inventory.vmls"
if (Test-Path -LiteralPath $invPath) {
    foreach ($ln in [System.IO.File]::ReadAllLines($invPath, [System.Text.Encoding]::Default)) {
        if ($ln -match 'VM 15|VM 16') { [Console]::WriteLine("INV: $ln") }
    }
}

# 5. Check vmware-vmx.exe memory / VMware Workstation global config.ini & preferences.ini
foreach ($cfg in @(
    "C:\ProgramData\VMware\VMware Workstation\config.ini",
    (Join-Path ([Environment]::GetFolderPath("ApplicationData")) "VMware\preferences.ini")
)) {
    if (Test-Path -LiteralPath $cfg) {
        [Console]::WriteLine("=== $cfg ===")
        foreach ($ln in @(Get-Content -LiteralPath $cfg -EA SilentlyContinue | Where-Object { $_ -match 'mem|vmx|max|limit|prefvmx' })) {
            [Console]::WriteLine("  $ln")
        }
    }
}
exit 0
