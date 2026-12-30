$ErrorActionPreference = "Continue"
Write-Output "=== VERIFY CLEAN VMWARE REMOVAL ($env:COMPUTERNAME) ==="

$issues = 0

Write-Output "`n--- 1. CHECK UNINSTALL REGISTRY ---"
$u = @(Get-ItemProperty "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*", "HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*" -EA SilentlyContinue | Where-Object { $_.DisplayName -match 'VMware|^tools-(windows|linux|freebsd|solaris|netware|winPre2k)$' -or $_.Publisher -match 'VMware' -or $_.PSChildName -match 'VMware|0D94F75A' })
Write-Output "Remaining Uninstall entries: $($u.Count)"
foreach ($x in $u) { Write-Output "  LEFTOVER UNINST: $($x.PSChildName) | $($x.DisplayName)"; $issues++ }

Write-Output "`n--- 2. CHECK MSI INSTALLER PRODUCTS ---"
$m = @()
Get-ChildItem "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Installer\UserData" -EA SilentlyContinue | ForEach-Object {
    Get-ChildItem "$($_.PSPath)\Products" -EA SilentlyContinue | ForEach-Object {
        $ip = Get-ItemProperty "$($_.PSPath)\InstallProperties" -EA SilentlyContinue
        if ($ip.Publisher -match 'VMware' -or $ip.DisplayName -match 'VMware|^tools-(windows|linux|freebsd|solaris|netware|winPre2k)$') {
            $m += "$($_.PSChildName) ($($ip.DisplayName))"
        }
    }
}
Write-Output "Remaining MSI Products: $($m.Count)"
foreach ($x in $m) { Write-Output "  LEFTOVER MSI: $x"; $issues++ }

Write-Output "`n--- 3. CHECK SERVICES & KERNEL DRIVERS ---"
$svcs = @(Get-CimInstance Win32_Service -EA SilentlyContinue | Where-Object { ($_.Name -match 'vmware|vmnet|vmusb|vmauth|vstor2' -or $_.DisplayName -match 'VMware') -and $_.Name -notmatch '^vmic' })
$drvs = @(Get-CimInstance Win32_SystemDriver -EA SilentlyContinue | Where-Object { $_.Name -match 'vmx86|vmci|vmnet|hcmon|vmkbd|vsock|vmusb|vmware|vstor2' -or $_.DisplayName -match 'VMware' })
Write-Output "Remaining VMware Services: $($svcs.Count) | Drivers: $($drvs.Count)"
foreach ($s in $svcs) { Write-Output "  LEFTOVER SVC: $($s.Name) [$($s.State)]"; $issues++ }
foreach ($d in $drvs) { Write-Output "  LEFTOVER DRV: $($d.Name) [$($d.State)]"; $issues++ }

# Check registry Services keys too (in case a driver is marked for deletion pending reboot)
$regSvcs = @(Get-ChildItem "HKLM:\SYSTEM\CurrentControlSet\Services" -EA SilentlyContinue | Where-Object { $_.PSChildName -match '^(VMAuthdService|VMnetDHCP|VMware|VMUSBArbService|vmx86|hcmon|VMnetBridge|VMnetAdapter|VMnetuserif|vmci|vsock|vmkbd|vmusb|vstor2)' })
Write-Output "Remaining Services RegKeys: $($regSvcs.Count)"
foreach ($rs in $regSvcs) {
    $df = (Get-ItemProperty $rs.PSPath -Name DeleteFlag -EA SilentlyContinue).DeleteFlag
    Write-Output "  REG SVC KEY: $($rs.PSChildName) (DeleteFlag=$df)"
    if ($df -ne 1) { $issues++ }
}

Write-Output "`n--- 4. CHECK SYSTEM32 DRIVER FILES & PROGRAM DIRS ---"
$drvFiles = @(Get-ChildItem "C:\Windows\System32\drivers" -File -EA SilentlyContinue | Where-Object { $_.Name -match '^(vmx86|hcmon|vmnet|vmci|vsock|vmkbd|vmusb|vstor2).*\.sys$' })
Write-Output "Remaining VMware .sys files: $($drvFiles.Count)"
foreach ($f in $drvFiles) { Write-Output "  LEFTOVER SYS: $($f.FullName)"; $issues++ }

$remDirs = @("C:\Program Files (x86)\VMware", "C:\Program Files\VMware", "C:\Program Files (x86)\Common Files\VMware", "C:\Program Files\Common Files\VMware", "C:\ProgramData\VMware", "$env:LOCALAPPDATA\VMware") | Where-Object { Test-Path $_ }
Write-Output "Remaining Program Dirs: $($remDirs.Count)"
foreach ($rd in $remDirs) { Write-Output "  LEFTOVER DIR: $rd"; $issues++ }

Write-Output "`n--- 5. CHECK VMWARE REGISTRY ROOTS & PNP DRIVERS & NETWORK ---"
$remRegs = @("HKLM:\SOFTWARE\VMware, Inc.", "HKLM:\SOFTWARE\WOW6432Node\VMware, Inc.", "HKCU:\Software\VMware, Inc.") | Where-Object { Test-Path $_ }
Write-Output "Remaining VMware Reg Roots: $($remRegs.Count)"
foreach ($rr in $remRegs) { Write-Output "  LEFTOVER REG: $rr"; $issues++ }

$pnpVm = @((pnputil /enum-drivers 2>&1) -join "`n" -split "(?:\r?\n){2,}" | Where-Object { $_ -match 'Provider Name:\s*VMware,\s*Inc\.' })
Write-Output "Remaining VMware PnP Driver Packages: $($pnpVm.Count)"
foreach ($p in $pnpVm) { Write-Output "  LEFTOVER PNP: $p"; $issues++ }

$vmNics = @(Get-NetAdapter -IncludeHidden -EA SilentlyContinue | Where-Object { $_.InterfaceDescription -match 'VMware' -or $_.Name -match 'VMnet' })
$vmBinds = @(Get-NetAdapterBinding -EA SilentlyContinue | Where-Object { $_.ComponentID -eq 'vmware_bridge' -or $_.DisplayName -match 'VMware Bridge' })
Write-Output "Remaining VMware NICs: $($vmNics.Count) | Bridge Bindings: $($vmBinds.Count)"
foreach ($n in $vmNics) { Write-Output "  LEFTOVER NIC: $($n.Name) | $($n.InterfaceDescription)"; $issues++ }
foreach ($b in $vmBinds) { Write-Output "  LEFTOVER BIND: $($b.Name) | $($b.ComponentID)"; $issues++ }

Write-Output "`n--- 6. CHECK PENDING REBOOT & MSI SERVICE & PRESERVED DATA ---"
$pfro = (Get-ItemProperty "HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager" -Name PendingFileRenameOperations -EA SilentlyContinue).PendingFileRenameOperations
$pfroVm = @($pfro | Where-Object { $_ -match 'vm|VMware' })
Write-Output "PendingFileRenameOperations (VMware): $($pfroVm.Count)"
foreach ($pf in $pfroVm) { Write-Output "  PFRO_VM: $pf" }
Write-Output ("Installer InProgress: " + (Test-Path "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Installer\InProgress"))
Write-Output ("msiserver status: " + (Get-Service msiserver -EA SilentlyContinue).Status)
Write-Output ("Host Ethernet NIC: " + ((Get-NetAdapter | Where-Object { $_.Status -eq 'Up' } | ForEach-Object { "$($_.Name)=$($_.InterfaceDescription)" }) -join "; "))
Write-Output ("VM Data Folder intact: " + (Test-Path "C:\Users\Administrator\Documents\Virtual Machines") + " (folders=" + @(Get-ChildItem "C:\Users\Administrator\Documents\Virtual Machines" -Directory -EA SilentlyContinue).Count + ")")
Write-Output ("AppData inventory.vmls intact: " + (Test-Path "$env:APPDATA\VMware\inventory.vmls"))
Write-Output ("Downloads installers intact: " + (@(Get-ChildItem "$env:USERPROFILE\Downloads\VMware-workstation-full-*.exe" -EA SilentlyContinue | ForEach-Object { $_.Name }) -join ", "))
Write-Output ("TOTAL_ISSUES=$issues")
