<#
.SYNOPSIS
    FIX_BC33_PREBOOT_OPTIMIZE.ps1 — Safe offline optimization on PC BC 33 (while 0 VMs are running):
    1) Verify 0 vmware-vmx running; close idle vmware.exe GUI cleanly before editing .vmx.
    2) Auto-backup & apply Optimasi_RAM_4Room tuning to all 36 inventory .vmx files
       (pshare=TRUE, pshare.salt=pbfarm, MemTrimRate=30, svga.vramSize=67108864, mem.hotadd=FALSE, vbluetooth=FALSE).
    3) Enable MMAgent MemoryCompression + PageCombining.
    4) Disable NVIDIA ShadowPlay / Rec / DVR / Highlights in registry & stop external Overlay procs.
    5) Sync Host\config.ini Stage=D1, RefillFrom=V2.
    6) Disable Realtek Ethernet EEE / GreenEthernet / PowerSavingMode (keep Auto Negotiation!) & check link speed.
#>
$ErrorActionPreference = "Continue"
function Log([string]$m) { [Console]::WriteLine($m) }

Log "======================================================================"
Log "  FIX_BC33_PREBOOT_OPTIMIZE | HOST=$($env:COMPUTERNAME) | $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')"
Log "======================================================================"

$runningVmx = @(Get-Process -Name "vmware-vmx" -EA SilentlyContinue)
if ($runningVmx.Count -gt 0) {
    Log "[ABORT] Still $($runningVmx.Count) vmware-vmx running! Will NOT modify .vmx while VMs are on."
    exit 1
}

# Close idle vmware.exe GUI windows cleanly so .vmx edits won't get clobbered
$guiProcs = @(Get-Process -Name "vmware" -EA SilentlyContinue)
if ($guiProcs.Count -gt 0) {
    Log "[1/6] Closing $($guiProcs.Count) idle vmware.exe GUI window(s)..."
    $guiProcs | ForEach-Object { try { $_.CloseMainWindow() | Out-Null } catch {} }
    Start-Sleep -Seconds 3
    @(Get-Process -Name "vmware" -EA SilentlyContinue) | ForEach-Object { try { Stop-Process -Id $_.Id -Force -EA SilentlyContinue } catch {} }
    Start-Sleep -Seconds 1
}

# 2. Backup & optimize all inventory .vmx files
Log "`n[2/6] Backing up & applying 4-Room RAM/VRAM tuning to all inventory .vmx files..."
$docsDir = [Environment]::GetFolderPath("MyDocuments")
$hostDir = Join-Path $docsDir "VMwareBot\Host"
$bakDir  = Join-Path $hostDir ("vmx_backup_preboot_" + (Get-Date -Format "yyyyMMdd_HHmmss"))
New-Item -ItemType Directory -Path $bakDir -Force | Out-Null

$invPath = Join-Path $env:APPDATA "VMware\inventory.vmls"
$vmxFiles = @()
if (Test-Path $invPath) {
    Get-Content $invPath -EA SilentlyContinue | ForEach-Object {
        if ($_ -match '\.config\s*=\s*"(.+\.vmx)"') {
            if (Test-Path -LiteralPath $matches[1]) { $vmxFiles += $matches[1] }
        }
    }
}
$vmxFiles = @($vmxFiles | Select-Object -Unique)

$keysToSet = [ordered]@{
    "sched.mem.pshare.enable"       = "TRUE"
    "sched.mem.pshare.salt"         = "pbfarm"
    "MemTrimRate"                   = "30"
    "svga.vramSize"                 = "67108864"
    "mem.hotadd"                    = "FALSE"
    "usb.vbluetooth.startConnected" = "FALSE"
}

$updated = 0
foreach ($vf in $vmxFiles) {
    $vn = [System.IO.Path]::GetFileName($vf)
    Copy-Item -LiteralPath $vf -Destination (Join-Path $bakDir $vn) -Force
    $lines = @(Get-Content -LiteralPath $vf -EA Stop)
    $filtered = New-Object System.Collections.Generic.List[string]
    foreach ($line in $lines) {
        $skip = $false
        foreach ($k in $keysToSet.Keys) {
            if ($line -match ('^\s*' + [regex]::Escape($k) + '\s*=')) { $skip = $true; break }
        }
        if (-not $skip) { $filtered.Add($line) }
    }
    foreach ($k in $keysToSet.Keys) {
        $filtered.Add("$k = `"$($keysToSet[$k])`"")
    }
    [System.IO.File]::WriteAllLines($vf, $filtered.ToArray(), [System.Text.Encoding]::Default)
    $updated++
}
Log "  [OK] Updated $updated / $($vmxFiles.Count) .vmx files (backup: $bakDir)"

# 3. MMAgent PageCombining + MemoryCompression
Log "`n[3/6] Enabling Windows MMAgent MemoryCompression + PageCombining..."
try {
    Enable-MMAgent -MemoryCompression -PageCombining -EA Stop
    $mm = Get-MMAgent -EA SilentlyContinue
    Log "  [OK] MMAgent: MemComp=$($mm.MemoryCompression) | PageComb=$($mm.PageCombining)"
} catch { Log "  [WARN] MMAgent: $($_.Exception.Message)" }

# 4. Disable NVIDIA ShadowPlay / Rec / DVR / Highlights
Log "`n[4/6] Disabling NVIDIA ShadowPlay / Overlay registry flags & stopping external Overlay procs..."
$spKey = "HKCU:\Software\NVIDIA Corporation\Global\ShadowPlay\NVSPCAPS"
if (Test-Path $spKey) {
    $zero4 = [byte[]](0,0,0,0)
    foreach ($valName in @("IsShadowPlayEnabled", "IsShadowPlayEnabledUser", "RecEnabled", "DwmDvrEnabledV1", "HLEnabled", "DwmEnabled")) {
        try { Set-ItemProperty -LiteralPath $spKey -Name $valName -Value $zero4 -Type Binary -EA Stop } catch {}
    }
    Log "  [OK] ShadowPlay/Rec/DVR/Highlights set to 0"
}
foreach ($pn in @("NVIDIA Overlay", "nvsphelper64", "nvfvsdksvc_x64", "nvrla")) {
    @(Get-Process -Name $pn -EA SilentlyContinue) | ForEach-Object {
        try { Stop-Process -Id $_.Id -Force -EA Stop; Log "  [STOPPED] $pn PID=$($_.Id)" } catch {}
    }
}

# 5. Sync Host\config.ini Stage=D1 & RefillFrom=V2
Log "`n[5/6] Syncing Host\config.ini Stage=D1 & RefillFrom=V2..."
$cfgP = Join-Path $hostDir "config.ini"
if (Test-Path $cfgP) {
    $rawCfg = Get-Content $cfgP -Raw -EA SilentlyContinue
    $newCfg = $rawCfg -replace '(?m)^Stage=.*$', 'Stage=D1' -replace '(?m)^RefillFrom=.*$', 'RefillFrom=V2'
    Set-Content -LiteralPath $cfgP -Value $newCfg -NoNewline -Encoding UTF8
    Log "  [OK] Host\config.ini synced to Stage=D1, RefillFrom=V2"
}

# 6. Disable Realtek Ethernet EEE / GreenEthernet / PowerSavingMode (keep Auto Negotiation!)
Log "`n[6/6] Disabling Realtek Ethernet EEE / GreenEthernet / PowerSavingMode (keeping Auto Negotiation)..."
$beforeNic = Get-NetAdapter -Name "Ethernet" -EA SilentlyContinue
Log "  BEFORE NIC: Speed=$($beforeNic.LinkSpeed) Status=$($beforeNic.Status)"
foreach ($kw in @("*EEE", "EnableGreenEthernet", "PowerSavingMode")) {
    try {
        Set-NetAdapterAdvancedProperty -Name "Ethernet" -RegistryKeyword $kw -RegistryValue 0 -NoRestart -EA Stop
        Log "  [OK] Set $kw = 0 (Disabled)"
    } catch { Log "  [INFO] Set $kw : $($_.Exception.Message)" }
}
# Restart adapter once cleanly to apply & test link speed auto-negotiation
try {
    Restart-NetAdapter -Name "Ethernet" -EA Stop
    Start-Sleep -Seconds 6
} catch { Log "  [WARN] Restart-NetAdapter: $($_.Exception.Message)" }
$afterNic = Get-NetAdapter -Name "Ethernet" -EA SilentlyContinue
$st = Get-NetAdapterStatistics -Name "Ethernet" -EA SilentlyContinue
Log "  AFTER  NIC: Speed=$($afterNic.LinkSpeed) Status=$($afterNic.Status) FullDuplex=$($afterNic.FullDuplex) RxErr=$($st.ReceivedPacketErrors) TxErr=$($st.OutboundPacketErrors)"
Get-NetAdapterAdvancedProperty -Name "Ethernet" -EA SilentlyContinue | Where-Object { $_.RegistryKeyword -match 'SpeedDuplex|EEE|Green|PowerSaving' } | ForEach-Object {
    Log "    $($_.RegistryKeyword) = $($_.DisplayValue)"
}
Log "`n=== FIX_BC33_PREBOOT_OPTIMIZE DONE @ $(Get-Date -Format 'HH:mm:ss') ==="
