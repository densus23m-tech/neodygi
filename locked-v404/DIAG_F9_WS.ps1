$ErrorActionPreference = "Continue"
Write-Output "=== DIAG WORKSTATION OWNERSHIP ON $env:COMPUTERNAME ==="
Write-Output "CURRENT_USER=$([System.Security.Principal.WindowsIdentity]::GetCurrent().Name) | IS_ADMIN=$((New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator))"

# 1. Inspect vmware.exe and first 3 vmware-vmx.exe owners, sessions, command lines
foreach ($pname in @("vmware.exe", "vmware-authd.exe", "HostSheetBridge.exe")) {
    $ps = @(Get-CimInstance Win32_Process -Filter "Name='$pname'" -EA SilentlyContinue)
    foreach ($p in $ps) {
        $own = ""
        try { $o = Invoke-CimMethod -InputObject $p -MethodName GetOwner -EA SilentlyContinue; $own = "$($o.Domain)\$($o.User)" } catch {}
        Write-Output "PROC $pname PID=$($p.ProcessId) Sess=$($p.SessionId) Owner=$own Cmd=$($p.CommandLine)"
    }
}
$vmxs = @(Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe'" -EA SilentlyContinue | Select-Object -First 4)
foreach ($p in $vmxs) {
    $own = ""
    try { $o = Invoke-CimMethod -InputObject $p -MethodName GetOwner -EA SilentlyContinue; $own = "$($o.Domain)\$($o.User)" } catch {}
    Write-Output "VMX PID=$($p.ProcessId) Sess=$($p.SessionId) Owner=$own Cmd=$($p.CommandLine)"
}

# 2. Check VMP 1 & VMP 18 .lck contents!
foreach ($vName in @("VMP 1", "VMP 18")) {
    $lckDir = "C:\Users\FLEKSIBEL 9\Documents\Virtual Machines\$vName\$vName.vmx.lck"
    Write-Output "--- LCK $vName (exists=$(Test-Path -LiteralPath $lckDir)) ---"
    if (Test-Path -LiteralPath $lckDir) {
        Get-ChildItem -LiteralPath $lckDir -File -EA SilentlyContinue | ForEach-Object {
            Write-Output "  FILE: $($_.Name) ($($_.Length) B) -> $((Get-Content -LiteralPath $_.FullName -Raw -EA SilentlyContinue) -replace '\r?\n', ' | ')"
        }
    }
}

# 3. Check vmrun -T ws list
$vmrun = "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe"
if (Test-Path -LiteralPath $vmrun) {
    $out = & $vmrun -T ws list 2>&1
    Write-Output "--- VMRUN LIST (count=$($out.Count)) ---"
    $out | Select-Object -First 5 | ForEach-Object { Write-Output "  $_" }
}

# 4. Check current preferences.ini openedObj/session lines
$pref = Join-Path $env:APPDATA "VMware\preferences.ini"
if (Test-Path -LiteralPath $pref) {
    Write-Output "--- PREFERENCES.INI (ws/openedObj/tray/background) ---"
    Get-Content -LiteralPath $pref | Where-Object { $_ -match 'openedObj|session|tray|background|shared|hostd|authd|ui\.|pref\.vmplayer' } | Select-Object -First 25 | ForEach-Object { Write-Output "  $_" }
}
exit 0
