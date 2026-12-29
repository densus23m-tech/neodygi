<#
.SYNOPSIS
    FIX_JASLOG1_PREBOOT_OPTIMIZE.ps1 — Safe offline optimization on PC JASLOG 1:
    1) Cleanly stop all running VMs & close vmware.exe GUI windows so .vmx edits are 100% safe.
    2) Auto-backup & apply 4-Room RAM/VRAM tuning to all inventory .vmx files
       (pshare=TRUE, pshare.salt=pbfarm, MemTrimRate=30, svga.vramSize=67108864, mem.hotadd=FALSE, vbluetooth=FALSE).
    3) Enable MMAgent MemoryCompression + PageCombining.
    4) Disable NVIDIA ShadowPlay / Rec / DVR / Highlights in registry & stop Overlay procs.
    5) Sync Host\config.ini Stage=M1, RefillFrom=D1.
    6) Disable Realtek Ethernet GreenEthernet / PowerSavingMode / EEE (keep Auto Negotiation 1 Gbps!).
#>
$ErrorActionPreference = "Continue"
function Log([string]$m) { [Console]::WriteLine($m) }

Log "======================================================================"
Log "  FIX_JASLOG1_PREBOOT_OPTIMIZE | HOST=$($env:COMPUTERNAME) | $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')"
Log "======================================================================"

$vmrun = "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe"
function Run-VmrunSafe([string]$argsStr, [int]$timeoutMs = 15000) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $vmrun
    $psi.Arguments = $argsStr
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $proc = [System.Diagnostics.Process]::Start($psi)
    $outTask = $proc.StandardOutput.ReadToEndAsync()
    $errTask = $proc.StandardError.ReadToEndAsync()
    $exited = $proc.WaitForExit($timeoutMs)
    if (-not $exited) { try { $proc.Kill() } catch {} }
    $outStr = if ($exited) { ($outTask.GetAwaiter().GetResult() + " " + $errTask.GetAwaiter().GetResult()).Trim() } else { "TIMEOUT" }
    $ec = if ($exited) { $proc.ExitCode } else { -99 }
    try { $proc.Dispose() } catch {}
    return [PSCustomObject]@{ ExitCode = $ec; Out = $outStr }
}

# 1. Stop all running VMs cleanly (hard stop via vmrun in fast loop, then close vmware.exe GUI)
Log "`n[1/6] Stopping all running VMs & closing VMware GUI cleanly..."
$listRes = Run-VmrunSafe "list" 12000
$running = @($listRes.Out -split "`r?`n" | Where-Object { $_ -match '\.vmx$' })
Log "  Running VMs detected: $($running.Count)"
if ($running.Count -gt 0) {
    # Stop in parallel waves of 9 via vmrun stop hard (same clean method as RESTORE_PC_SNAPSHOT)
    $jobs = @()
    foreach ($vmx in $running) {
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $vmrun
        $psi.Arguments = "-T ws stop `"$vmx`" hard"
        $psi.UseShellExecute = $false
        $psi.CreateNoWindow = $true
        try { $jobs += [System.Diagnostics.Process]::Start($psi) } catch {}
        if ($jobs.Count -ge 9) {
            foreach ($j in $jobs) { try { $j.WaitForExit(15000) | Out-Null; $j.Dispose() } catch {} }
            $jobs = @()
        }
    }
    foreach ($j in $jobs) { try { $j.WaitForExit(15000) | Out-Null; $j.Dispose() } catch {} }
    Start-Sleep -Seconds 3
}

# Wait up to 15s for any residual vmware-vmx to exit cleanly
for ($w = 0; $w -lt 15; $w++) {
    $rem = @(Get-Process -Name "vmware-vmx" -EA SilentlyContinue)
    if ($rem.Count -eq 0) { break }
    Start-Sleep -Seconds 1
}
$remFinal = @(Get-Process -Name "vmware-vmx" -EA SilentlyContinue)
if ($remFinal.Count -gt 0) {
    Log "  [WARN] $($remFinal.Count) residual vmware-vmx still alive -> force stopping..."
    $remFinal | ForEach-Object { try { Stop-Process -Id $_.Id -Force -EA SilentlyContinue } catch {} }
    Start-Sleep -Seconds 2
}
$remCheck = @(Get-Process -Name "vmware-vmx" -EA SilentlyContinue)
if ($remCheck.Count -gt 0) {
    Log "[ABORT] Still $($remCheck.Count) vmware-vmx running! Aborting .vmx edits."
    exit 1
}
Log "  [OK] 0 vmware-vmx running."

$guiProcs = @(Get-Process -Name "vmware" -EA SilentlyContinue)
if ($guiProcs.Count -gt 0) {
    Log "  Closing $($guiProcs.Count) vmware.exe GUI window(s)..."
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
Log "`n[4/6] Disabling NVIDIA ShadowPlay / Overlay registry flags & stopping Overlay procs..."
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

# 5. Sync Host\config.ini Stage=M1 & RefillFrom=D1
Log "`n[5/6] Syncing Host\config.ini Stage=M1 & RefillFrom=D1..."
$cfgP = Join-Path $hostDir "config.ini"
if (Test-Path $cfgP) {
    $rawCfg = Get-Content $cfgP -Raw -EA SilentlyContinue
    $newCfg = $rawCfg -replace '(?m)^Stage=.*$', 'Stage=M1' -replace '(?m)^RefillFrom=.*$', 'RefillFrom=D1'
    Set-Content -LiteralPath $cfgP -Value $newCfg -NoNewline -Encoding UTF8
    Log "  [OK] Host\config.ini synced to Stage=M1, RefillFrom=D1"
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
try {
    Restart-NetAdapter -Name "Ethernet" -EA Stop
    Start-Sleep -Seconds 6
} catch { Log "  [WARN] Restart-NetAdapter: $($_.Exception.Message)" }
$afterNic = Get-NetAdapter -Name "Ethernet" -EA SilentlyContinue
$st = Get-NetAdapterStatistics -Name "Ethernet" -EA SilentlyContinue
Log "  AFTER  NIC: Speed=$($afterNic.LinkSpeed) Status=$($afterNic.Status) FullDuplex=$($afterNic.FullDuplex) RxErr=$($st.ReceivedPacketErrors) TxErr=$($st.OutboundPacketErrors)"
Log "`n=== FIX_JASLOG1_PREBOOT_OPTIMIZE DONE @ $(Get-Date -Format 'HH:mm:ss') ==="
