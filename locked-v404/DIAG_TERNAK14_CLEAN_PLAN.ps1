$ErrorActionPreference = "Continue"
Write-Output "=== CLEAN PLAN CHECK TERNAK 14 ==="

Write-Output "`n--- 1. ALL VMSETUP LOGS IN TEMP ---"
Get-ChildItem "$env:TEMP\vmsetup*" -EA SilentlyContinue | Sort-Object LastWriteTime -Descending | ForEach-Object {
    Write-Output "  $($_.LastWriteTime.ToString('MM-dd HH:mm:ss')) | $([math]::Round($_.Length/1KB,1))KB | $($_.Name)"
    $errLines = Get-Content $_.FullName -EA SilentlyContinue | Select-String -Pattern 'ERROR|error:|returning 16|Return value 3|action =|version =|failed|Failed|FATAL|already installed' | Select-Object -First 8
    foreach ($e in $errLines) { Write-Output "    L$($e.LineNumber): $($e.Line.Trim())" }
}

Write-Output "`n--- 2. PHYSICAL NIC & VMWARE BINDINGS ---"
Get-NetAdapter -EA SilentlyContinue | ForEach-Object {
    Write-Output "  NIC: $($_.Name) | $($_.InterfaceDescription) | Status=$($_.Status)"
}
Get-NetAdapterBinding -EA SilentlyContinue | Where-Object { $_.ComponentID -match 'vm|vmware' -or $_.DisplayName -match 'VMware' } | ForEach-Object {
    Write-Output "  BINDING: $($_.Name) | $($_.ComponentID) | $($_.DisplayName) | Enabled=$($_.Enabled)"
}

Write-Output "`n--- 3. INSPECT 3 RECENT MSI FILES IN C:\Windows\Installer ---"
$wi = New-Object -ComObject WindowsInstaller.Installer
foreach ($f in @("C:\Windows\Installer\1b82cb.msi", "C:\Windows\Installer\1b82c3.msi", "C:\Windows\Installer\1b82bb.msi")) {
    if (Test-Path $f) {
        try {
            $db = $wi.OpenDatabase($f, 0)
            $v = $db.OpenView("SELECT Property, Value FROM Property WHERE Property IN ('ProductName','ProductVersion','ProductCode','UpgradeCode')")
            $v.Execute()
            $props = @()
            while ($rec = $v.Fetch()) { $props += "$($rec.StringData(1))=$($rec.StringData(2))" }
            $v.Close()
            Write-Output "  $f -> $($props -join ' | ')"
        } catch {
            Write-Output "  $f -> ERR: $($_.Exception.Message)"
        }
    }
}

Write-Output "`n--- 4. CHECK APPDATA\ROAMING\VMWARE & PROGRAMDATA\VMWARE ---"
Get-ChildItem "$env:APPDATA\VMware" -EA SilentlyContinue | ForEach-Object { Write-Output "  APPDATA: $($_.Name) ($($_.Length)B)" }
Get-ChildItem "C:\ProgramData\VMware" -EA SilentlyContinue | ForEach-Object { Write-Output "  PROGRAMDATA: $($_.Name)" }

Write-Output "`n--- 5. CHECK REGISTRY KEYS UNDER VMWARE ---"
foreach ($rk in @("HKLM:\SOFTWARE\VMware, Inc.", "HKLM:\SOFTWARE\WOW6432Node\VMware, Inc.", "HKCU:\Software\VMware, Inc.")) {
    if (Test-Path $rk) {
        Write-Output "  REG: $rk"
        Get-ChildItem $rk -Depth 1 -EA SilentlyContinue | ForEach-Object { Write-Output "    $($_.Name)" }
    }
}

Write-Output "`n--- 6. CHECK ALL INSTALLER UPGRADECODES & PRODUCTS MATCHING VMWARE ---"
$vmProdKeys = @("A57F49D06AE015943BFA1B54AFE9506C","7A26F0EA2A1AF704F9C48439B99DDAD8","7A79579133DA8984D9E8376086814B46","A116201D664610145AD115603930CA56","BC78C1BA70810FC44B2CEC1EC481DC4B","C3839DFF5D1079849A4534FA95A9DE03","DBBFB30076C6E9142AD4D0ACCFA32594")
Get-ChildItem "HKLM:\SOFTWARE\Classes\Installer\Products" -EA SilentlyContinue | ForEach-Object {
    $p = Get-ItemProperty $_.PSPath -EA SilentlyContinue
    if ($p.ProductName -match 'VMware|tools-' -or $_.PSChildName -in $vmProdKeys) {
        Write-Output "  Classes\Products: $($_.PSChildName) -> $($p.ProductName)"
    }
}
Get-ChildItem "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Installer\UpgradeCodes" -EA SilentlyContinue | ForEach-Object {
    $props = Get-ItemProperty $_.PSPath -EA SilentlyContinue
    $vals = @($props.PSObject.Properties | Where-Object { $_.Name -notmatch '^PS' } | ForEach-Object { $_.Name })
    foreach ($v in $vals) {
        if ($v -in $vmProdKeys) { Write-Output "  Installer\UpgradeCodes: $($_.PSChildName) -> $v" }
    }
}

Write-Output "`n--- 7. CHECK OEM DRIVERS (PNPUTIL) FOR VMWARE ---"
$pnp = pnputil /enum-drivers 2>&1
$blocks = ($pnp -join "`n") -split "(?:\r?\n){2,}"
foreach ($b in $blocks) {
    if ($b -match 'VMware|vmnet|vmx86|hcmon|vmci|vmusb|vmkbd') {
        Write-Output ("  PNP: " + (($b -split "\r?\n" | ForEach-Object { $_.Trim() }) -join " | "))
    }
}

Write-Output "`n--- 8. CHECK SHORTCUTS ---"
@(
    "C:\Users\Public\Desktop\VMware*",
    "$env:USERPROFILE\Desktop\VMware*",
    "C:\ProgramData\Microsoft\Windows\Start Menu\Programs\VMware*"
) | ForEach-Object {
    Get-Item $_ -EA SilentlyContinue | ForEach-Object { Write-Output "  SHORTCUT: $($_.FullName)" }
}
