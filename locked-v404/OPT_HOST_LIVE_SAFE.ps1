<#
.SYNOPSIS
    OPT_HOST_LIVE_SAFE.ps1 — Zero-downtime live host optimization for running PB GB PCs.
    NEVER restarts VMs and NEVER drops live 1 Gbps/2.5 Gbps NICs!
    Actions:
      1. Enable MMAgent MemoryCompression + PageCombining
      2. Disable NVIDIA ShadowPlay/Overlay/Rec/DVR + stop NVIDIA Overlay/nvsphelper64
      3. Set High Performance power plan + PROCTHROTTLEMAX=100% + disable sleep/hibernate/disk-idle
      4. Disable NIC Eco/Power-Saving (*EEE, EnableGreenEthernet, PowerSavingMode, GigaLite) with -NoRestart
         (Only restarts NIC if -RestartSlowNic switch passed AND LinkSpeed is <= 100 Mbps!)
      5. Disable Windows GameDVR / GameBar background capture
#>
param(
    [switch]$RestartSlowNic
)
$ErrorActionPreference = "SilentlyContinue"
$ProgressPreference = "SilentlyContinue"

$out = [ordered]@{
    host = $env:COMPUTERNAME
    ts   = (Get-Date -Format "yyyy-MM-dd HH:mm:ss")
    changes = @()
    before  = [ordered]@{}
    after   = [ordered]@{}
}

# 1. MMAgent MemoryCompression + PageCombining
try {
    $mmB = Get-MMAgent
    $out.before.memComp  = [bool]$mmB.MemoryCompression
    $out.before.pageComb = [bool]$mmB.PageCombining
    if (-not $mmB.MemoryCompression) {
        Enable-MMAgent -MemoryCompression
        $out.changes += "MMAgent:MemoryCompression=ON"
    }
    if (-not $mmB.PageCombining) {
        Enable-MMAgent -PageCombining
        $out.changes += "MMAgent:PageCombining=ON"
    }
    $mmA = Get-MMAgent
    $out.after.memComp  = [bool]$mmA.MemoryCompression
    $out.after.pageComb = [bool]$mmA.PageCombining
} catch {}

# 2. Power Plan -> High Performance + CPU Max 100% + No Sleep/DiskIdle
try {
    $ppB = ((powercfg /getactivescheme 2>&1) -join ' ')
    $out.before.powerPlan = if ($ppB -match '\(([^)]+)\)') { $Matches[1] } else { $ppB }
    $pmB = ((powercfg /query SCHEME_CURRENT SUB_PROCESSOR PROCTHROTTLEMAX 2>&1 | Select-String 'Current AC Power Setting Index') -join '')
    $out.before.cpuMaxPct = if ($pmB -match '0x([0-9a-fA-F]+)') { [Convert]::ToInt32($Matches[1], 16) } else { -1 }

    if ($out.before.powerPlan -notmatch 'High performance|Ultimate') {
        powercfg /setactive 8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c 2>$null
        $out.changes += "PowerPlan=HighPerformance"
    }
    if ($out.before.cpuMaxPct -ge 0 -and $out.before.cpuMaxPct -lt 100) {
        powercfg /setacvalueindex SCHEME_CURRENT SUB_PROCESSOR PROCTHROTTLEMAX 100 2>$null
        powercfg /setactive SCHEME_CURRENT 2>$null
        $out.changes += "CpuMaxPct=100"
    }
    powercfg /change standby-timeout-ac 0 2>$null
    powercfg /change hibernate-timeout-ac 0 2>$null
    powercfg /change disk-timeout-ac 0 2>$null

    $ppA = ((powercfg /getactivescheme 2>&1) -join ' ')
    $out.after.powerPlan = if ($ppA -match '\(([^)]+)\)') { $Matches[1] } else { $ppA }
    $pmA = ((powercfg /query SCHEME_CURRENT SUB_PROCESSOR PROCTHROTTLEMAX 2>&1 | Select-String 'Current AC Power Setting Index') -join '')
    $out.after.cpuMaxPct = if ($pmA -match '0x([0-9a-fA-F]+)') { [Convert]::ToInt32($Matches[1], 16) } else { -1 }
} catch {}

# 3. NVIDIA ShadowPlay / Overlay + Windows GameDVR Off
try {
    $spKey = "HKCU:\Software\NVIDIA Corporation\Global\ShadowPlay\NVSPCAPS"
    if (Test-Path $spKey) {
        $p = Get-ItemProperty -LiteralPath $spKey
        $bSp = if ($p.IsShadowPlayEnabled -is [byte[]]) { [int]$p.IsShadowPlayEnabled[0] } elseif ($null -ne $p.IsShadowPlayEnabled) { [int]$p.IsShadowPlayEnabled } else { 0 }
        $out.before.shadowPlay = $bSp
        $zero4 = [byte[]](0,0,0,0)
        $changedSp = $false
        foreach ($valName in @('IsShadowPlayEnabled','RecEnabled','DwmDvrEnabledV1')) {
            $cur = $p.$valName
            $curInt = if ($cur -is [byte[]] -and $cur.Length -ge 1) { [int]$cur[0] } elseif ($null -ne $cur) { [int]$cur } else { 0 }
            if ($curInt -ne 0) {
                if ($cur -is [byte[]]) {
                    Set-ItemProperty -LiteralPath $spKey -Name $valName -Value ([byte[]](New-Object byte[] $cur.Length)) -Type Binary
                } else {
                    Set-ItemProperty -LiteralPath $spKey -Name $valName -Value 0
                }
                $changedSp = $true
            }
        }
        if ($changedSp) { $out.changes += "ShadowPlay=OFF" }
    }
    $ovProcs = @(Get-Process -Name "NVIDIA Overlay","nvsphelper64","NVIDIA Share" -EA SilentlyContinue)
    $out.before.overlayProcs = $ovProcs.Count
    if ($ovProcs.Count -gt 0) {
        $ovProcs | Stop-Process -Force -EA SilentlyContinue
        $out.changes += "KilledOverlay($($ovProcs.Count))"
    }
    # Windows GameDVR / GameBar off (zero risk)
    $gdvr = "HKCU:\System\GameConfigStore"
    if (Test-Path $gdvr) {
        $curG = (Get-ItemProperty -LiteralPath $gdvr -Name "GameDVR_Enabled" -EA SilentlyContinue).GameDVR_Enabled
        if ($curG -ne 0) {
            Set-ItemProperty -LiteralPath $gdvr -Name "GameDVR_Enabled" -Value 0 -Type DWord
            $out.changes += "GameDVR=OFF"
        }
    }
    $out.after.overlayProcs = @(Get-Process -Name "NVIDIA Overlay","nvsphelper64","NVIDIA Share" -EA SilentlyContinue).Count
} catch {}

# 4. NIC Eco / Power-Saving Off (-NoRestart for 1Gbps+; optional restart ONLY for 100Mbps)
try {
    $nic = Get-NetAdapter | Where-Object { $_.Status -eq 'Up' -and $_.InterfaceDescription -notmatch 'VMware|Virtual|Loopback|TAP|VPN' } | Select-Object -First 1
    if ($nic) {
        $out.before.nicSpeed = $nic.LinkSpeed
        $adv = Get-NetAdapterAdvancedProperty -Name $nic.Name
        $nicChanged = $false
        foreach ($kw in @('*EEE','EnableGreenEthernet','PowerSavingMode','AdvancedEEE','GigaLite','EEELinkAdvertisement','ULPMode')) {
            $prop = $adv | Where-Object { $_.RegistryKeyword -eq $kw } | Select-Object -First 1
            if ($prop -and $prop.DisplayValue -match 'Enabled|On|1') {
                Set-NetAdapterAdvancedProperty -Name $nic.Name -RegistryKeyword $kw -RegistryValue "0" -NoRestart -EA SilentlyContinue
                $nicChanged = $true
                $out.changes += "NIC:$kw=0"
            }
        }
        # Only restart NIC if explicitly allowed AND currently stuck at 100 Mbps or 10 Mbps
        if ($RestartSlowNic -and ($nic.LinkSpeed -match '^(100|10)\s*Mbps')) {
            # Ensure Auto Negotiation first
            $spdProp = $adv | Where-Object { $_.RegistryKeyword -eq '*SpeedDuplex' } | Select-Object -First 1
            if ($spdProp -and $spdProp.RegistryValue -ne "0") {
                Set-NetAdapterAdvancedProperty -Name $nic.Name -RegistryKeyword '*SpeedDuplex' -RegistryValue "0" -NoRestart -EA SilentlyContinue
                $out.changes += "NIC:SpeedDuplex=Auto"
            }
            Restart-NetAdapter -Name $nic.Name -Confirm:$false -EA SilentlyContinue
            Start-Sleep -Seconds 5
            $nicAfter = Get-NetAdapter -Name $nic.Name
            $out.after.nicSpeed = $nicAfter.LinkSpeed
            $out.changes += "NIC:Restarted($($nic.LinkSpeed)->$($nicAfter.LinkSpeed))"
        } else {
            $out.after.nicSpeed = $nic.LinkSpeed
        }
    }
} catch {}

# 5. Disable Google Chrome & Microsoft Edge Background Mode PERMANENTLY + Kill Running Chrome/Edge Background RAM Hogs!
try {
    # Enterprise Policy: permanently disables "Continue running background apps when Chrome/Edge is closed"
    foreach ($polPath in @(
        "HKLM:\SOFTWARE\Policies\Google\Chrome",
        "HKCU:\SOFTWARE\Policies\Google\Chrome"
    )) {
        if (-not (Test-Path $polPath)) { New-Item -Path $polPath -Force | Out-Null }
        $curBg = (Get-ItemProperty -LiteralPath $polPath -Name "BackgroundModeEnabled" -EA SilentlyContinue).BackgroundModeEnabled
        if ($curBg -ne 0) {
            Set-ItemProperty -LiteralPath $polPath -Name "BackgroundModeEnabled" -Value 0 -Type DWord
            if ($out.changes -notcontains "Chrome:PolicyBackgroundMode=0") { $out.changes += "Chrome:PolicyBackgroundMode=0" }
        }
    }
    foreach ($polPath in @(
        "HKLM:\SOFTWARE\Policies\Microsoft\Edge",
        "HKCU:\SOFTWARE\Policies\Microsoft\Edge"
    )) {
        if (-not (Test-Path $polPath)) { New-Item -Path $polPath -Force | Out-Null }
        $curEBg = (Get-ItemProperty -LiteralPath $polPath -Name "BackgroundModeEnabled" -EA SilentlyContinue).BackgroundModeEnabled
        $curESb = (Get-ItemProperty -LiteralPath $polPath -Name "StartupBoostEnabled" -EA SilentlyContinue).StartupBoostEnabled
        if ($curEBg -ne 0 -or $curESb -ne 0) {
            Set-ItemProperty -LiteralPath $polPath -Name "BackgroundModeEnabled" -Value 0 -Type DWord
            Set-ItemProperty -LiteralPath $polPath -Name "StartupBoostEnabled" -Value 0 -Type DWord
            if ($out.changes -notcontains "Edge:PolicyBackgroundMode=0") { $out.changes += "Edge:PolicyBackgroundMode=0" }
        }
    }
    # Remove Chrome/Edge auto-launch on Windows startup
    foreach ($runKey in @(
        "HKCU:\Software\Microsoft\Windows\CurrentVersion\Run",
        "HKLM:\Software\Microsoft\Windows\CurrentVersion\Run",
        "HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Run"
    )) {
        if (Test-Path $runKey) {
            $props = (Get-ItemProperty -LiteralPath $runKey -EA SilentlyContinue).PSObject.Properties
            foreach ($pr in $props) {
                if ($pr.Name -match '^GoogleChromeAutoLaunch|^MicrosoftEdgeAutoLaunch') {
                    Remove-ItemProperty -LiteralPath $runKey -Name $pr.Name -EA SilentlyContinue
                    $out.changes += "RunRemoved:$($pr.Name)"
                }
            }
        }
    }
    # Kill ALL running chrome.exe (tray/background) and background msedge.exe cleanly via taskkill /f /t + Stop-Process!
    $chrProcs = @(Get-Process -Name "chrome" -EA SilentlyContinue)
    $chrMB = if ($chrProcs.Count -gt 0) { [math]::Round((($chrProcs | Measure-Object -Property WorkingSet64 -Sum).Sum) / 1MB, 1) } else { 0 }
    $out.before.chromeProcs = $chrProcs.Count
    $out.before.chromeMB = $chrMB
    if ($chrProcs.Count -gt 0) {
        taskkill /F /T /IM chrome.exe >$null 2>&1
        Start-Sleep -Milliseconds 1200
        $remChr = @(Get-Process -Name "chrome" -EA SilentlyContinue)
        if ($remChr.Count -gt 0) {
            $remChr | Stop-Process -Force -EA SilentlyContinue
            Start-Sleep -Milliseconds 1000
        }
        $out.changes += "KilledChrome($($chrProcs.Count)p/${chrMB}MB)"
    }
    $edgProcs = @(Get-Process -Name "msedge" -EA SilentlyContinue | Where-Object { $_.MainWindowHandle -eq 0 })
    $edgMB = if ($edgProcs.Count -gt 0) { [math]::Round((($edgProcs | Measure-Object -Property WorkingSet64 -Sum).Sum) / 1MB, 1) } else { 0 }
    $out.before.edgeBgProcs = $edgProcs.Count
    $out.before.edgeBgMB = $edgMB
    if ($edgProcs.Count -gt 0) {
        $edgProcs | Stop-Process -Force -EA SilentlyContinue
        Start-Sleep -Milliseconds 600
        $out.changes += "KilledEdgeBg($($edgProcs.Count)p/${edgMB}MB)"
    }
    # Also disable Chrome background scheduled tasks / GoogleUpdate? Keep GoogleUpdate disabled or leave safe; check Local State!
    $localState = Join-Path $env:LOCALAPPDATA "Google\Chrome\User Data\Local State"
    if (Test-Path $localState) {
        try {
            $lsTxt = [System.IO.File]::ReadAllText($localState, [System.Text.Encoding]::UTF8)
            if ($lsTxt -match '"background_mode"\s*:\s*\{\s*"enabled"\s*:\s*true\s*\}') {
                $lsNew = [regex]::Replace($lsTxt, '("background_mode"\s*:\s*\{\s*"enabled"\s*:\s*)true(\s*\})', '${1}false${2}')
                [System.IO.File]::WriteAllText($localState, $lsNew, [System.Text.Encoding]::UTF8)
                $out.changes += "Chrome:LocalStateBg=false"
            }
        } catch {}
    }
    # Also patch EVERY user profile's Local State under C:\Users\* (in case HostSheetBridge runs as SYSTEM while Chrome ran as Administrator!)
    foreach ($uDir in @(Get-ChildItem "C:\Users" -Directory -EA SilentlyContinue)) {
        $uLs = Join-Path $uDir.FullName "AppData\Local\Google\Chrome\User Data\Local State"
        if ((Test-Path $uLs) -and ($uLs -ine $localState)) {
            try {
                $t2 = [System.IO.File]::ReadAllText($uLs, [System.Text.Encoding]::UTF8)
                if ($t2 -match '"background_mode"\s*:\s*\{\s*"enabled"\s*:\s*true\s*\}') {
                    $t2n = [regex]::Replace($t2, '("background_mode"\s*:\s*\{\s*"enabled"\s*:\s*)true(\s*\})', '${1}false${2}')
                    [System.IO.File]::WriteAllText($uLs, $t2n, [System.Text.Encoding]::UTF8)
                    $out.changes += "Chrome:UserLocalStateBg=false($($uDir.Name))"
                }
            } catch {}
        }
    }
    $out.after.chromeProcs = @(Get-Process -Name "chrome" -EA SilentlyContinue).Count
    $out.after.chromeMB = if ($out.after.chromeProcs -gt 0) { [math]::Round((((Get-Process -Name "chrome" -EA SilentlyContinue) | Measure-Object -Property WorkingSet64 -Sum).Sum) / 1MB, 1) } else { 0 }
} catch {}

# 6. Quick post-opt VRAM, RAM & Clock check
try {
    $osA = Get-CimInstance Win32_OperatingSystem
    if ($osA -and $osA.TotalVisibleMemorySize -gt 0) {
        $out.after.ramPct = [math]::Round((($osA.TotalVisibleMemorySize - $osA.FreePhysicalMemory) / $osA.TotalVisibleMemorySize) * 100, 1)
    }
    $nv = (nvidia-smi --query-gpu=memory.used,memory.total --format=csv,noheader,nounits 2>$null | Select-Object -First 1)
    if ($nv -match '(\d+)\s*,\s*(\d+)') { $out.after.vramUsed = [int]$Matches[1]; $out.after.vramTot = [int]$Matches[2] }
    $cClk = (Get-Counter '\Processor Information(_Total)\% Processor Performance' -EA SilentlyContinue).CounterSamples.CookedValue
    if ($cClk) { $out.after.cpuPerfPct = [math]::Round($cClk, 1) }
} catch {}

$json = $out | ConvertTo-Json -Compress -Depth 4
Write-Output "OPT_JSON:$json"
