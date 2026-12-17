$ErrorActionPreference = "Continue"
$p = Get-CimInstance Win32_Processor | Select-Object -First 1
Write-Output "HOST=$env:COMPUTERNAME | CPU=$($p.Name) | VirtFirmwareEnabled=$($p.VirtualizationFirmwareEnabled) | SecondLevelAddrTrans=$($p.SecondLevelAddressTranslationExtensions)"
foreach ($cf in @(
    "C:\ProgramData\VMware\VMware Workstation\config.ini",
    "$env:APPDATA\VMware\config.ini",
    "$env:APPDATA\VMware\preferences.ini"
)) {
    if (Test-Path $cf) {
        Write-Output "=== $cf ==="
        Get-Content $cf -ErrorAction SilentlyContinue | Where-Object { $_ -match 'cpuid|monitor|hv\.|vmx\.|prefvmx|mainMem|smc|vhv' } | Select-Object -First 25 | ForEach-Object { Write-Output "  $_" }
    }
}
$inv = Join-Path $env:APPDATA "VMware\inventory.vmls"
if (Test-Path $inv) {
    $vmx = (Get-Content $inv | Where-Object { $_ -match '\.config\s*=\s*"([^"]+\.vmx)"' } | Select-Object -First 3)
    foreach ($line in $vmx) {
        if ($line -match '"([^"]+\.vmx)"' -and (Test-Path $Matches[1])) {
            $vp = $Matches[1]
            if ($vp -notmatch '\\00\\') {
                Write-Output "=== SAMPLE VMX: $vp ==="
                Get-Content $vp | Where-Object { $_ -match 'cpuid|monitor|smc|virtualHW|hv\.|vhv|guestOS|mks|memsize' } | ForEach-Object { Write-Output "  $_" }
                break
            }
        }
    }
}
