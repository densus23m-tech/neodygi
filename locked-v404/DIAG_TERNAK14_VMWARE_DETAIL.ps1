$ErrorActionPreference = "Continue"
Write-Output "=== DETAIL DIAG TERNAK 14 ==="

Write-Output "`n--- 1. TEMP FOLDER CONTENTS (ALL vm* / msi* / recent) ---"
Get-ChildItem "$env:TEMP" -EA SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 40 | ForEach-Object {
    Write-Output ("  $($_.Mode) $($_.LastWriteTime.ToString('MM-dd HH:mm:ss')) $($_.Name) ($(if(-not $_.PSIsContainer){[math]::Round($_.Length/1KB,1).ToString()+'KB'}else{'DIR'}))")
}

Write-Output "`n--- 2. CHECK ALL LOGS IN C:\Users\Administrator\AppData\Local\Temp\vmware_* ---"
Get-ChildItem "$env:TEMP\vmware_*" -Directory -EA SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 5 | ForEach-Object {
    Write-Output "DIR: $($_.FullName)"
    Get-ChildItem $_.FullName -EA SilentlyContinue | Select-Object -First 20 | ForEach-Object {
        Write-Output "  $($_.Name) ($([math]::Round($_.Length/1KB,1))KB)"
    }
}

Write-Output "`n--- 3. CHECK C:\ProgramData\VMware\VMware Workstation\Uninstaller ---"
$udir = "C:\ProgramData\VMware\VMware Workstation\Uninstaller"
if (Test-Path $udir) {
    Get-ChildItem $udir -EA SilentlyContinue | ForEach-Object {
        Write-Output "  $($_.Name) ($([math]::Round($_.Length/1KB,1))KB, $($_.LastWriteTime.ToString('yyyy-MM-dd HH:mm:ss')))"
    }
} else {
    Write-Output "  MISSING: $udir"
}

Write-Output "`n--- 4. CHECK PRODUCT CODE {0D94F75A-0EA6-4951-B3AF-B145FA9E05C6} (A57F49D06AE015943BFA1B54AFE9506C) ---"
$packed = "A57F49D06AE015943BFA1B54AFE9506C"
@(
    "HKLM:\SOFTWARE\Classes\Installer\Products\$packed",
    "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Installer\UserData\S-1-5-18\Products\$packed",
    "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Installer\UserData\S-1-5-18\Products\$packed\InstallProperties",
    "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\{0D94F75A-0EA6-4951-B3AF-B145FA9E05C6}",
    "HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\{0D94F75A-0EA6-4951-B3AF-B145FA9E05C6}",
    "HKLM:\SOFTWARE\VMware, Inc.",
    "HKLM:\SOFTWARE\WOW6432Node\VMware, Inc."
) | ForEach-Object {
    if (Test-Path $_) {
        Write-Output "EXISTS: $_"
        Get-ItemProperty $_ -EA SilentlyContinue | Format-List | Out-String | ForEach-Object { $_.Trim() }
    } else {
        Write-Output "MISSING: $_"
    }
}

Write-Output "`n--- 5. CHECK ALL MSI PRODUCTS WITH VMWARE OR WORKSTATION IN ANY USERDATA SID ---"
Get-ChildItem "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Installer\UserData" -EA SilentlyContinue | ForEach-Object {
    $sid = $_.PSChildName
    Get-ChildItem "$($_.PSPath)\Products" -EA SilentlyContinue | ForEach-Object {
        $ip = Get-ItemProperty "$($_.PSPath)\InstallProperties" -EA SilentlyContinue
        if ($ip.DisplayName -match 'VMware|tools-' -or $ip.Publisher -match 'VMware') {
            Write-Output "  [$sid] $($_.PSChildName) | $($ip.DisplayName) | Ver=$($ip.DisplayVersion) | LocalPkg=$($ip.LocalPackage) (Exists=$(if($ip.LocalPackage){Test-Path $ip.LocalPackage}else{'N/A'}))"
        }
    }
}

Write-Output "`n--- 6. CHECK C:\Windows\Installer ---"
if (Test-Path "C:\Windows\Installer") {
    $msis = @(Get-ChildItem "C:\Windows\Installer" -Filter "*.msi" -Force -EA SilentlyContinue)
    Write-Output "C:\Windows\Installer exists. Total .msi files: $($msis.Count)"
    $msis | Sort-Object LastWriteTime -Descending | Select-Object -First 15 | ForEach-Object {
        Write-Output "  $($_.Name) ($([math]::Round($_.Length/1KB,1))KB, $($_.LastWriteTime.ToString('yyyy-MM-dd HH:mm')))"
    }
} else {
    Write-Output "C:\Windows\Installer DOES NOT EXIST!"
}

Write-Output "`n--- 7. CHECK ALL VMWARE UPGRADECODES & INSTALLER FEATURES ---"
Get-ChildItem "HKLM:\SOFTWARE\Classes\Installer\UpgradeCodes" -EA SilentlyContinue | ForEach-Object {
    $props = Get-ItemProperty $_.PSPath -EA SilentlyContinue
    $vals = ($props.PSObject.Properties | Where-Object { $_.Name -notmatch '^PS' } | ForEach-Object { $_.Name })
    foreach ($v in $vals) {
        if ($v -in @($packed, "7A26F0EA2A1AF704F9C48439B99DDAD8", "7A79579133DA8984D9E8376086814B46", "A116201D664610145AD115603930CA56", "BC78C1BA70810FC44B2CEC1EC481DC4B", "C3839DFF5D1079849A4534FA95A9DE03", "DBBFB30076C6E9142AD4D0ACCFA32594")) {
            Write-Output "  UpgradeCode $($_.PSChildName) -> $v"
        }
    }
}

Write-Output "`n--- 8. CHECK RUNNING MSIEXEC COMMAND LINE ---"
Get-CimInstance Win32_Process -Filter "Name='msiexec.exe'" -EA SilentlyContinue | ForEach-Object {
    Write-Output "  msiexec PID=$($_.ProcessId) Cmd=$($_.CommandLine)"
}

Write-Output "`n--- 9. CHECK VIRTUAL MACHINES FOLDERS (DO NOT TOUCH) ---"
@("C:\Users\Administrator\Documents\Virtual Machines", "C:\Users\Administrator\Documents\Virtual Machine", "D:\Virtual Machines", "D:\Virtual Machine") | ForEach-Object {
    if (Test-Path $_) {
        $cnt = @(Get-ChildItem $_ -Directory -EA SilentlyContinue).Count
        Write-Output "  VM DATA DIR: $_ (subfolders=$cnt)"
    }
}

Write-Output "`n--- 10. CHECK WINDOWS INSTALLER SERVICE & VMWARE BOOTSTRAP LOGS ---"
Get-Service msiserver -EA SilentlyContinue | ForEach-Object { Write-Output "  msiserver: $($_.Status) / $($_.StartType)" }
Get-ChildItem "C:\Users\Administrator\AppData\Local\Temp" -File -EA SilentlyContinue | Where-Object { $_.Name -match 'vm|msi|setup|bootstrap' -and $_.Length -lt 5MB } | Sort-Object LastWriteTime -Descending | Select-Object -First 8 | ForEach-Object {
    Write-Output ">>> TAIL OF $($_.Name) ($($_.Length)B):"
    Get-Content -LiteralPath $_.FullName -Tail 25 -EA SilentlyContinue | ForEach-Object { Write-Output "  $_" }
}
