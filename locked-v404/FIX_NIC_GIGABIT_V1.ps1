<#
.SYNOPSIS
    FIX_NIC_GIGABIT_V1.ps1 — Disables Realtek/Intel Gigabit downshift & eco features, ensures Auto Negotiation,
    restarts physical NIC cleanly, waits for link + gateway recovery, and reports before/after LinkSpeed.
#>
$ErrorActionPreference = "SilentlyContinue"
$ProgressPreference = "SilentlyContinue"

$out = [ordered]@{
    host        = $env:COMPUTERNAME
    ts          = (Get-Date -Format "yyyy-MM-dd HH:mm:ss")
    nicName     = ""
    nicDesc     = ""
    driverVer   = ""
    driverDate  = ""
    speedBefore = ""
    speedAfter  = ""
    supports1G  = $false
    changes     = @()
    propsBefore = @{}
    upgraded    = $false
    note        = ""
}

$nic = Get-NetAdapter | Where-Object { $_.Status -eq 'Up' -and $_.InterfaceDescription -notmatch 'VMware|Virtual|Loopback|TAP|VPN|Hyper-V|Bluetooth' } | Select-Object -First 1
if (-not $nic) {
    $out.note = "NO_ACTIVE_PHYSICAL_NIC"
    Write-Output ("NIC_JSON:" + ($out | ConvertTo-Json -Compress -Depth 4))
    exit 0
}

$out.nicName     = $nic.Name
$out.nicDesc     = $nic.InterfaceDescription
$out.driverVer   = [string]$nic.DriverVersion
$out.driverDate  = [string]$nic.DriverDate
$out.speedBefore = $nic.LinkSpeed

$adv = @(Get-NetAdapterAdvancedProperty -Name $nic.Name)

# Check if NIC hardware/driver supports 1.0 Gbps or 2.5 Gbps
$spdProp = $adv | Where-Object { $_.RegistryKeyword -eq '*SpeedDuplex' } | Select-Object -First 1
if ($spdProp) {
    $out.propsBefore["*SpeedDuplex"] = "$($spdProp.DisplayValue) ($($spdProp.RegistryValue))"
    $validDisp = @($spdProp.ValidDisplayValues) -join ","
    if ($validDisp -match '1\.0\s*Gbps|1000|2\.5\s*Gbps') { $out.supports1G = $true }
    # Ensure Auto Negotiation (RegistryValue = "0")
    if ($spdProp.RegistryValue -ne "0") {
        Set-NetAdapterAdvancedProperty -Name $nic.Name -RegistryKeyword '*SpeedDuplex' -RegistryValue "0" -NoRestart
        $out.changes += "*SpeedDuplex:$($spdProp.DisplayValue)->Auto"
    }
}

# Disable all Gigabit downshift / Eco / Power-Saving keywords (Realtek & Intel)
$disableKeywords = @(
    '*EEE',
    'AdvancedEEE',
    'EEELinkAdvertisement',
    'EnableGreenEthernet',
    'PowerSavingMode',
    'GigaLite',
    'AutoDisableGigabit',
    'ULPMode',
    'S5WakeOnLan',
    'EnablePME',
    'ReduceSpeedOnPowerDown'
)

foreach ($kw in $disableKeywords) {
    $p = $adv | Where-Object { $_.RegistryKeyword -eq $kw } | Select-Object -First 1
    if ($p) {
        $out.propsBefore[$kw] = "$($p.DisplayValue) ($($p.RegistryValue))"
        if ($p.RegistryValue -ne "0" -and $p.DisplayValue -notmatch 'Disabled|Off') {
            Set-NetAdapterAdvancedProperty -Name $nic.Name -RegistryKeyword $kw -RegistryValue "0" -NoRestart
            $out.changes += "${kw}:$($p.DisplayValue)->0"
        }
    }
}

# Set WolShutdownLinkSpeed -> "Not Speed Down" (prevents 100 Mbps lock across reboots!)
$wolSpd = $adv | Where-Object { $_.RegistryKeyword -eq 'WolShutdownLinkSpeed' } | Select-Object -First 1
if ($wolSpd) {
    $out.propsBefore["WolShutdownLinkSpeed"] = "$($wolSpd.DisplayValue) ($($wolSpd.RegistryValue))"
    if ($wolSpd.DisplayValue -notmatch 'Not Speed Down') {
        $notDown = @($wolSpd.ValidDisplayValues | Where-Object { $_ -match 'Not Speed Down' }) | Select-Object -First 1
        if ($notDown) {
            Set-NetAdapterAdvancedProperty -Name $nic.Name -RegistryKeyword 'WolShutdownLinkSpeed' -DisplayValue $notDown -NoRestart
            $out.changes += "WolShutdownLinkSpeed:$($wolSpd.DisplayValue)->$notDown"
        }
    }
}

# Disable NIC sleep/selective suspend in Power Management
try {
    $pm = Get-NetAdapterPowerManagement -Name $nic.Name -EA SilentlyContinue
    if ($pm -and $pm.DeviceSleepOnDisconnect -eq 'Enabled') {
        Set-NetAdapterPowerManagement -Name $nic.Name -DeviceSleepOnDisconnect Disabled -NoRestart -EA SilentlyContinue
        $out.changes += "DeviceSleepOnDisconnect=Disabled"
    }
} catch {}

# Restart NIC to force fresh Gigabit PHY auto-negotiation!
if ($nic.LinkSpeed -match '^(100|10)\s*Mbps') {
    Restart-NetAdapter -Name $nic.Name -Confirm:$false -EA SilentlyContinue
    # Wait up to 18s for adapter to come back Up
    $up = $false
    for ($w = 0; $w -lt 18; $w++) {
        Start-Sleep -Seconds 1
        $nNow = Get-NetAdapter -Name $nic.Name -EA SilentlyContinue
        if ($nNow -and $nNow.Status -eq 'Up') {
            $out.speedAfter = $nNow.LinkSpeed
            $up = $true
            break
        }
    }
    if (-not $up) {
        $nNow = Get-NetAdapter -Name $nic.Name -EA SilentlyContinue
        $out.speedAfter = if ($nNow) { "$($nNow.Status):$($nNow.LinkSpeed)" } else { "DOWN" }
    }
    # Wait for IP/Gateway reachability + WebSocket reconnect before exiting so Hub receives result cleanly!
    $gw = (Get-NetIPConfiguration | Where-Object { $_.IPv4DefaultGateway } | Select-Object -First 1).IPv4DefaultGateway.NextHop
    if ($gw) {
        for ($g = 0; $g -lt 10; $g++) {
            if (Test-Connection -ComputerName $gw -Count 1 -Quiet -EA SilentlyContinue) { break }
            Start-Sleep -Seconds 1
        }
    }
    Start-Sleep -Seconds 6
} else {
    $out.speedAfter = $nic.LinkSpeed
}

if ($out.speedAfter -match 'Gbps') {
    $out.upgraded = $true
    $out.note = "SUCCESS_GIGABIT"
} elseif ($out.supports1G) {
    $out.note = "PHYSICAL_CABLE_OR_100M_SWITCH_PORT (NIC supports 1 Gbps, Auto-Neg + Eco OFF + Restart still negotiated $($out.speedAfter))"
} else {
    $out.note = "HARDWARE_100M_NIC_ONLY"
}

Write-Output ("NIC_JSON:" + ($out | ConvertTo-Json -Compress -Depth 4))
