<#
.SYNOPSIS
    CLEAN_UNINSTALL_VMWARE_TERNAK14.ps1
    Safely and completely uninstalls broken VMware Workstation 10.0.1 (Error 1605 / corrupt MSI cache)
    while preserving 100% of Virtual Machines data, VMwareBot, AppData inventory/preferences, Downloads installers, and host network!
#>
$ErrorActionPreference = "Continue"
$logFile = "C:\Users\Administrator\Documents\VMwareBot\clean_vmware_t14.log"
try { Start-Transcript -Path $logFile -Force | Out-Null } catch {}
Write-Output "=== CLEAN UNINSTALL VMWARE WORKSTATION ON $env:COMPUTERNAME ==="
$ts = Get-Date -Format "yyyyMMdd_HHmmss"

# Safety check: make sure 0 VMs are running
$vmxRunning = @(Get-Process -Name "vmware-vmx" -EA SilentlyContinue)
if ($vmxRunning.Count -gt 0) {
    Write-Output "[ABORT] Masih ada $($vmxRunning.Count) vmware-vmx.exe berjalan! Batalkan demi keamanan VM."
    exit 1
}

# 1. Backup AppData\Roaming\VMware (inventory.vmls & preferences.ini) safely
Write-Output "`n--- STEP 1: BACKUP APPDATA VMWARE (PRESERVED) ---"
$roamingVm = "$env:APPDATA\VMware"
$bakDir = "$env:USERPROFILE\Documents\VMwareBot\Backup_VMware_AppData_$ts"
if (Test-Path $roamingVm) {
    New-Item -ItemType Directory -Path $bakDir -Force | Out-Null
    Copy-Item -Path "$roamingVm\*" -Destination $bakDir -Recurse -Force -EA SilentlyContinue
    Write-Output "  [OK] Backed up $roamingVm -> $bakDir (original also preserved)"
} else {
    Write-Output "  [INFO] $roamingVm tidak ditemukan."
}

# 2. Stop VMware processes (NEVER touch VMwareWatchdog or HostSheetBridge!)
Write-Output "`n--- STEP 2: STOP VMWARE PROCESSES & SERVICES ---"
$vmProcs = @("vmware", "vmware-tray", "vmware-authd", "vmware-hostd", "vmware-usbarbitrator64", "vmware-usbarbitrator", "vmnetdhcp", "vmnat", "hqtray", "vmware-unity-helper", "vmware-kvm", "vprintproxy", "uninstall")
foreach ($pn in $vmProcs) {
    $ps = @(Get-Process -Name $pn -EA SilentlyContinue)
    foreach ($p in $ps) {
        try {
            Stop-Process -Id $p.Id -Force -EA Stop
            Write-Output "  [STOP PROC] $($p.ProcessName) (PID=$($p.Id))"
        } catch {
            Write-Output "  [WARN] Failed to stop $($p.ProcessName): $($_.Exception.Message)"
        }
    }
}

$vmServices = @("VMwareHostd", "VMAuthdService", "VMUSBArbService", "VMnetDHCP", "VMware NAT Service", "VMware Registration Service", "vmware-converter-agent", "vmware-converter-server", "vmware-converter-worker")
foreach ($sn in $vmServices) {
    $svc = Get-Service -Name $sn -EA SilentlyContinue
    if ($svc) {
        if ($svc.Status -ne "Stopped") {
            try {
                Stop-Service -Name $sn -Force -EA Stop
                Write-Output "  [STOP SVC] $sn"
            } catch {
                & sc.exe stop "$sn" 2>&1 | Out-Null
                Write-Output "  [STOP SVC sc] $sn"
            }
        } else {
            Write-Output "  [SVC ALREADY STOPPED] $sn"
        }
    }
}
Start-Sleep -Seconds 2

# 3. Run official VMware vnetlib64.exe to cleanly unbind vmnetbridge from physical NIC & uninstall drivers/adapters
Write-Output "`n--- STEP 3: OFFICIAL VNETLIB64 NETWORK & DRIVER UNINSTALL ---"
$vnetCandidates = @(
    "C:\ProgramData\VMware\VMware Workstation\Uninstaller\vnetlib64.exe",
    "C:\Program Files (x86)\VMware\VMware Workstation\vnetlib64.exe",
    "C:\Program Files (x86)\VMware\VMware Workstation\vnetlib.exe"
)
$vnetExe = $vnetCandidates | Where-Object { Test-Path $_ } | Select-Object -First 1
if ($vnetExe) {
    Write-Output "  Using: $vnetExe"
    $vnetOps = @(
        "-- stop authd",
        "-- stop dhcp",
        "-- stop nat",
        "-- stop bridge",
        "-- stop userif",
        "-- stop hcmon",
        "-- stop vmx86",
        "-- stop vmusb",
        "-- remove adapter vmnet1",
        "-- remove adapter vmnet8",
        "-- uninstall dhcp",
        "-- uninstall nat",
        "-- uninstall bridge",
        "-- uninstall userif",
        "-- uninstall netadapter",
        "-- uninstall authd",
        "-- uninstall hcmon",
        "-- uninstall vmx86",
        "-- uninstall vmusb"
    )
    foreach ($op in $vnetOps) {
        try {
            $p = Start-Process -FilePath $vnetExe -ArgumentList $op -Wait -PassThru -WindowStyle Hidden -EA Stop
            Write-Output "  vnetlib64 $op -> Exit=$($p.ExitCode)"
        } catch {
            Write-Output "  vnetlib64 $op -> ERR: $($_.Exception.Message)"
        }
    }
} else {
    Write-Output "  [WARN] vnetlib64.exe not found!"
}

Start-Sleep -Seconds 2

# Verify physical Ethernet NIC is still UP & check vmware_bridge binding
Write-Output "`n--- STEP 4: CHECK NIC & CLEAN REMAINING VMWARE DRIVERS / SERVICES ---"
Get-NetAdapter -EA SilentlyContinue | ForEach-Object {
    Write-Output "  NIC: $($_.Name) | $($_.InterfaceDescription) | Status=$($_.Status)"
}
$bridgeBindings = @(Get-NetAdapterBinding -EA SilentlyContinue | Where-Object { $_.ComponentID -eq "vmware_bridge" -or $_.DisplayName -match "VMware Bridge" })
foreach ($bb in $bridgeBindings) {
    Write-Output "  Remaining binding: $($bb.Name) | $($bb.ComponentID) | Enabled=$($bb.Enabled)"
    if ($bb.Enabled) {
        try {
            Disable-NetAdapterBinding -Name $bb.Name -ComponentID $bb.ComponentID -EA SilentlyContinue
            Write-Output "  [DISABLED] vmware_bridge on $($bb.Name)"
        } catch {}
    }
}

# Stop and delete remaining VMware services & kernel drivers
$allSvcDrv = @(
    "VMwareHostd", "VMAuthdService", "VMUSBArbService", "VMnetDHCP", "VMware NAT Service", "VMware Registration Service",
    "vmx86", "hcmon", "VMnetBridge", "VMnetAdapter", "VMnetuserif", "vmci", "vsock", "vmkbd", "vmusb",
    "vstor2-mntapi20-shared", "vstor2-ws60", "vmparport", "VMware"
)
foreach ($sd in $allSvcDrv) {
    $q = & sc.exe query "$sd" 2>&1
    if ($LASTEXITCODE -eq 0) {
        & sc.exe stop "$sd" 2>&1 | Out-Null
        Start-Sleep -Milliseconds 300
        $del = & sc.exe delete "$sd" 2>&1
        Write-Output "  [SC DELETE] $sd -> $($del -join ' ')"
    }
}

# Remove VMware OEM PnP driver packages ONLY if Provider Name is VMware, Inc.
$pnp = pnputil /enum-drivers 2>&1
$blocks = ($pnp -join "`n") -split "(?:\r?\n){2,}"
foreach ($b in $blocks) {
    if ($b -match 'Provider Name:\s*VMware,\s*Inc\.') {
        if ($b -match 'Published Name:\s*(oem\d+\.inf)') {
            $oem = $Matches[1]
            $orig = if ($b -match 'Original Name:\s*(\S+)') { $Matches[1] } else { "?" }
            $out = pnputil /delete-driver $oem /uninstall /force 2>&1
            Write-Output "  [PNPUTIL DELETE] $oem ($orig) -> $($out -join ' | ')"
        }
    }
}

# 5. Remove VMware driver & system files in System32 / SysWOW64
Write-Output "`n--- STEP 5: CLEAN SYSTEM32 VMWARE DRIVERS & BINARIES ---"
$sysDrivers = @("vmx86.sys", "hcmon.sys", "vmnetbridge.sys", "vmnetadapter.sys", "vmnetuserif.sys", "vmnet.sys", "vmci.sys", "vsock.sys", "vmkbd.sys", "vmusb.sys", "vstor2-mntapi20-shared.sys", "vstor2-ws60.sys")
$lockedFiles = @()
foreach ($df in $sysDrivers) {
    $fp = Join-Path "C:\Windows\System32\drivers" $df
    if (Test-Path -LiteralPath $fp) {
        try {
            Remove-Item -LiteralPath $fp -Force -EA Stop
            Write-Output "  [DEL DRV] $fp"
        } catch {
            Write-Output "  [LOCKED DRV] $fp -> $($_.Exception.Message)"
            $lockedFiles += $fp
        }
    }
}
$sysBins = @("vmnetdhcp.exe", "vmnat.exe", "vnetlib.dll", "vnetlib64.dll", "vmnetbridge.dll", "vnetinst.dll", "vmnetnat.dll", "vmnetdhcp.leases", "vmnetdhcp.conf", "vmnetnat.conf")
foreach ($dir in @("C:\Windows\System32", "C:\Windows\SysWOW64")) {
    foreach ($bf in $sysBins) {
        $fp = Join-Path $dir $bf
        if (Test-Path -LiteralPath $fp) {
            try {
                Remove-Item -LiteralPath $fp -Force -EA Stop
                Write-Output "  [DEL BIN] $fp"
            } catch {
                Write-Output "  [LOCKED BIN] $fp -> $($_.Exception.Message)"
                $lockedFiles += $fp
            }
        }
    }
}

# 6. Remove VMware Program Files, ProgramData, LocalAppData, Shortcuts, Temp
Write-Output "`n--- STEP 6: CLEAN VMWARE PROGRAM FOLDERS & SHORTCUTS ---"
$dirsToRemove = @(
    "C:\Program Files (x86)\VMware",
    "C:\Program Files\VMware",
    "C:\Program Files (x86)\Common Files\VMware",
    "C:\Program Files\Common Files\VMware",
    "C:\ProgramData\VMware",
    "$env:LOCALAPPDATA\VMware",
    "C:\ProgramData\Microsoft\Windows\Start Menu\Programs\VMware"
)
foreach ($d in $dirsToRemove) {
    if (Test-Path -LiteralPath $d) {
        try {
            Remove-Item -LiteralPath $d -Recurse -Force -EA Stop
            Write-Output "  [DEL DIR] $d"
        } catch {
            Write-Output "  [PARTIAL/LOCKED DIR] $d -> $($_.Exception.Message)"
            # Try cmd rd /s /q fallback
            & cmd.exe /c "rd /s /q `"$d`"" 2>&1 | Out-Null
            if (-not (Test-Path -LiteralPath $d)) {
                Write-Output "  [DEL DIR via cmd] $d"
            } else {
                $lockedFiles += $d
            }
        }
    }
}
@(
    "C:\Users\Public\Desktop\VMware Workstation.lnk",
    "C:\Users\Public\Desktop\VMware Player.lnk",
    "$env:USERPROFILE\Desktop\VMware Workstation.lnk",
    "$env:USERPROFILE\Desktop\VMware Player.lnk"
) | ForEach-Object {
    if (Test-Path -LiteralPath $_) {
        Remove-Item -LiteralPath $_ -Force -EA SilentlyContinue
        Write-Output "  [DEL LNK] $_"
    }
}

# Clean temp VMware installer folders & logs
Get-ChildItem "$env:TEMP" -EA SilentlyContinue | Where-Object { $_.Name -match '^(vmware_|vmware-|vmsetup|vminst|vmmsi)' } | ForEach-Object {
    Remove-Item -LiteralPath $_.FullName -Recurse -Force -EA SilentlyContinue
}
Write-Output "  [OK] Cleaned temp VMware installer files/logs."

# 7. Deep Registry & Broken MSI Cleanup (Fixes Error 1605 & Missing LocalPackage!)
Write-Output "`n--- STEP 7: DEEP REGISTRY & BROKEN MSI CLEANUP ---"
$vmProductGuids = @(
    "{0D94F75A-0EA6-4951-B3AF-B145FA9E05C6}",
    "{003BFBBD-6C67-419E-A24D-0DCAFC3A5249}",
    "{197597A7-AD33-4898-9D8E-73066818B464}",
    "{AB1C87CB-1807-4CF0-B4C2-CEE14C18CDB4}",
    "{AE0F62A7-A1A2-407F-9F4C-48939BD9AD8D}",
    "{D102611A-6466-4101-A51D-51069303AC65}",
    "{FFD9383C-01D5-4897-A954-43AF599AED30}"
)
$vmPackedGuids = @(
    "A57F49D06AE015943BFA1B54AFE9506C",
    "7A26F0EA2A1AF704F9C48439B99DDAD8",
    "7A79579133DA8984D9E8376086814B46",
    "A116201D664610145AD115603930CA56",
    "BC78C1BA70810FC44B2CEC1EC481DC4B",
    "C3839DFF5D1079849A4534FA95A9DE03",
    "DBBFB30076C6E9142AD4D0ACCFA32594"
)
$vmPackedSet = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
foreach ($pg in $vmPackedGuids) { $null = $vmPackedSet.Add($pg) }

# Also dynamically discover ANY other VMware/tools-* packed product keys in Installer DB
Get-ChildItem "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Installer\UserData" -EA SilentlyContinue | ForEach-Object {
    Get-ChildItem "$($_.PSPath)\Products" -EA SilentlyContinue | ForEach-Object {
        $ip = Get-ItemProperty "$($_.PSPath)\InstallProperties" -EA SilentlyContinue
        if ($ip.Publisher -match 'VMware' -or $ip.DisplayName -match '^VMware\b|^tools-(windows|linux|freebsd|solaris|netware|winPre2k)$') {
            $null = $vmPackedSet.Add($_.PSChildName)
        }
    }
}

# Remove Uninstall keys (64-bit & WOW6432Node)
foreach ($baseUninst in @("HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall", "HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall")) {
    Get-ChildItem $baseUninst -EA SilentlyContinue | ForEach-Object {
        $p = Get-ItemProperty $_.PSPath -EA SilentlyContinue
        $kName = $_.PSChildName
        if ($kName -eq "VMware_Workstation" -or $kName -in $vmProductGuids -or $p.Publisher -match 'VMware' -or $p.DisplayName -match '^VMware\b') {
            Remove-Item -LiteralPath $_.PSPath -Recurse -Force -EA SilentlyContinue
            Write-Output "  [DEL UNINST] $($_.Name) ($($p.DisplayName))"
        }
    }
}

# Remove MSI Products & Features entries
foreach ($pg in $vmPackedSet) {
    foreach ($mp in @(
        "HKLM:\SOFTWARE\Classes\Installer\Products\$pg",
        "HKLM:\SOFTWARE\Classes\Installer\Features\$pg"
    )) {
        if (Test-Path $mp) {
            Remove-Item -LiteralPath $mp -Recurse -Force -EA SilentlyContinue
            Write-Output "  [DEL MSI] $mp"
        }
    }
    Get-ChildItem "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Installer\UserData" -EA SilentlyContinue | ForEach-Object {
        $up = "$($_.PSPath)\Products\$pg"
        if (Test-Path $up) {
            Remove-Item -LiteralPath $up -Recurse -Force -EA SilentlyContinue
            Write-Output "  [DEL USERDATA] $up"
        }
    }
}

# Remove UpgradeCodes referencing any VMware packed product GUID
foreach ($ucRoot in @(
    "HKLM:\SOFTWARE\Classes\Installer\UpgradeCodes",
    "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Installer\UpgradeCodes"
)) {
    Get-ChildItem $ucRoot -EA SilentlyContinue | ForEach-Object {
        $key = $_
        $props = Get-ItemProperty $key.PSPath -EA SilentlyContinue
        $names = @($props.PSObject.Properties | Where-Object { $_.Name -notmatch '^PS' } | ForEach-Object { $_.Name })
        $removedAny = $false
        foreach ($n in $names) {
            if ($vmPackedSet.Contains($n)) {
                Remove-ItemProperty -LiteralPath $key.PSPath -Name $n -Force -EA SilentlyContinue
                Write-Output "  [DEL UPGRADECODE VAL] $($key.PSChildName)\$n"
                $removedAny = $true
            }
        }
        if ($removedAny) {
            $rem = @((Get-ItemProperty $key.PSPath -EA SilentlyContinue).PSObject.Properties | Where-Object { $_.Name -notmatch '^PS' })
            if ($rem.Count -eq 0) {
                Remove-Item -LiteralPath $key.PSPath -Recurse -Force -EA SilentlyContinue
                Write-Output "  [DEL EMPTY UPGRADECODE] $($key.PSChildName)"
            }
        }
    }
}

# Remove orphaned MSI Component references pointing to removed VMware packed GUIDs (fast .NET RegistryKey)
$compCleanCount = 0
try {
    $compRoot = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey("SOFTWARE\Microsoft\Windows\CurrentVersion\Installer\UserData\S-1-5-18\Components", $true)
    if ($compRoot) {
        $subNames = $compRoot.GetSubKeyNames()
        $emptySubs = New-Object System.Collections.Generic.List[string]
        foreach ($sn in $subNames) {
            $sk = $compRoot.OpenSubKey($sn, $true)
            if ($sk) {
                $hit = $false
                foreach ($vn in $sk.GetValueNames()) {
                    if ($vmPackedSet.Contains($vn)) {
                        $sk.DeleteValue($vn, $false)
                        $compCleanCount++
                        $hit = $true
                    }
                }
                if ($hit -and $sk.ValueCount -eq 0 -and $sk.SubKeyCount -eq 0) {
                    $emptySubs.Add($sn)
                }
                $sk.Close()
            }
        }
        foreach ($es in $emptySubs) {
            try { $compRoot.DeleteSubKey($es, $false) } catch {}
        }
        $compRoot.Close()
    }
} catch {
    Write-Output "  [WARN] Components cleanup: $($_.Exception.Message)"
}
Write-Output "  [OK] Cleaned $compCleanCount orphaned VMware MSI component entries."

# Remove unreferenced corrupt/orphan MSI files from 10:19-10:20 today in C:\Windows\Installer
$referencedMsis = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
Get-ChildItem "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Installer\UserData" -EA SilentlyContinue | ForEach-Object {
    Get-ChildItem "$($_.PSPath)\Products" -EA SilentlyContinue | ForEach-Object {
        $lp = (Get-ItemProperty "$($_.PSPath)\InstallProperties" -EA SilentlyContinue).LocalPackage
        if ($lp) { $null = $referencedMsis.Add($lp) }
    }
}
foreach ($orphanMsi in @("C:\Windows\Installer\1b82cb.msi", "C:\Windows\Installer\1b82c3.msi", "C:\Windows\Installer\1b82bb.msi")) {
    if ((Test-Path -LiteralPath $orphanMsi) -and (-not $referencedMsis.Contains($orphanMsi))) {
        Remove-Item -LiteralPath $orphanMsi -Force -EA SilentlyContinue
        Write-Output "  [DEL ORPHAN MSI] $orphanMsi"
    }
}

# Remove VMware software registry keys, Run keys, App Paths, Performance counter
$regKeysToDelete = @(
    "HKLM:\SOFTWARE\VMware, Inc.",
    "HKLM:\SOFTWARE\WOW6432Node\VMware, Inc.",
    "HKCU:\Software\VMware, Inc.",
    "HKLM:\SYSTEM\CurrentControlSet\Services\VMware",
    "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\vmware.exe",
    "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\vmplayer.exe"
)
foreach ($rk in $regKeysToDelete) {
    if (Test-Path -LiteralPath $rk) {
        Remove-Item -LiteralPath $rk -Recurse -Force -EA SilentlyContinue
        Write-Output "  [DEL REG] $rk"
    }
}
foreach ($runKey in @(
    "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run",
    "HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Run",
    "HKCU:\Software\Microsoft\Windows\CurrentVersion\Run"
)) {
    $rp = Get-ItemProperty $runKey -EA SilentlyContinue
    if ($rp) {
        $rp.PSObject.Properties | Where-Object { $_.Name -notmatch '^PS' -and ($_.Name -match 'vmware' -or [string]$_.Value -match 'vmware') } | ForEach-Object {
            Remove-ItemProperty -LiteralPath $runKey -Name $_.Name -Force -EA SilentlyContinue
            Write-Output "  [DEL RUN] $runKey\$($_.Name)"
        }
    }
}

# 8. Remove __vmware_user__ & __vmware__ local group if present (prevents Error 1603 on reinstall!)
Write-Output "`n--- STEP 8: CLEAN __vmware_user__ & __vmware__ GROUP ---"
$vmUser = Get-LocalUser -Name "__vmware_user__" -EA SilentlyContinue
if ($vmUser) {
    Remove-LocalUser -Name "__vmware_user__" -EA SilentlyContinue
    Write-Output "  [DEL USER] __vmware_user__"
} else {
    Write-Output "  [INFO] __vmware_user__ not present."
}
$vmGrp = Get-LocalGroup -Name "__vmware__" -EA SilentlyContinue
if ($vmGrp) {
    Remove-LocalGroup -Name "__vmware__" -EA SilentlyContinue
    Write-Output "  [DEL GROUP] __vmware__"
} else {
    Write-Output "  [INFO] __vmware__ group not present."
}

# 9. Summary & Locked-file check
Write-Output "`n--- STEP 9: SUMMARY ---"
Write-Output ("Locked files requiring reboot: " + $lockedFiles.Count)
foreach ($lf in $lockedFiles) { Write-Output "  LOCKED: $lf" }
Write-Output ("VM data preserved (Documents\Virtual Machines): " + (Test-Path "C:\Users\Administrator\Documents\Virtual Machines") + " (folders=" + @(Get-ChildItem "C:\Users\Administrator\Documents\Virtual Machines" -Directory -EA SilentlyContinue).Count + ")")
Write-Output ("AppData VMware preserved: " + (Test-Path "$env:APPDATA\VMware\inventory.vmls"))
Write-Output "=== CLEAN UNINSTALL COMPLETED ==="
try { Stop-Transcript | Out-Null } catch {}
