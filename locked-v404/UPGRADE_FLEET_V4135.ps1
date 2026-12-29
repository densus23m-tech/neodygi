<#
.SYNOPSIS
    UPGRADE_FLEET_V4135.ps1 — Upgrade Atomik Armada PC -> HostSheetBridge v4.1.35 + OPEN_VM_V85 v9.3 (0 VM Restart!)
    - Strict ID-Verified Auto-Start Guardian (10 Gerbang Ketat Non-MKS/SVGA):
      * Wajib sudah disetting ID terverifikasi di live_vm_ids.json (0% nyalakan VM kosong/cadangan/outclan/folder liar!).
      * Klasifikasi forensik CRASH / ABNORMAL_EXIT / FAILED_POST_SETUP_BOOT (hormat 100% MANUAL_CLEAN_OFF operator!).
      * Anti-Ghost-Boot (0 VM aktif -> STOP), Debounce 3m, Yield ke VMwareWatchdog jika ada popup #32770.
      * Guard RAM >= 98% / Commit >= 96% / Redo >= 90 / Disk < 5 GB.
      * Circuit Breaker persisten maks 2x/jam & 4x/24j per VM, cooldown 10m, prioritas #1 VM TB.
      * Timeout vmrun 120s + verifikasi boot nyata (vmware-vmx.exe + vmware.log baru terisi) + Anti-Zombie kill!
    - Fix Anti-Snapshot-Corruption: active_vms_snapshot.txt tidak lagi langsung turun 36 -> 35 saat 1 VM mati mendadak!
    - Fix LoadLiveVmIdsFromDisk: bersih penuh saat RESTORE menulis ulang slot, plus dedup slotNum 1-to-1!
#>
param(
    [string]$ExeUrl = "https://raw.githubusercontent.com/densus23m-tech/neodygi/6c95b6f0d885aa4b1b134e7605f8d8d334fb6220/locked-v404/HostSheetBridge_v4135.exe",
    [string]$ExeSha256 = "27eba23548d8f2b51a40450417f99697afab466df8dde3e4b7b1ed0829f99192",
    [string]$OpenVmUrl = "https://raw.githubusercontent.com/densus23m-tech/neodygi/ea7284c826311ed462f8c645c6700f873b6fa11b/locked-v404/TEST_OPEN_VM_V8.ps1",
    [string]$OpenVmSha256 = "811cf4afc1043421a4009b2d033b8d58ad68f46be6f360ddc78a864af7f07a55",
    [string]$WdUrl = "https://raw.githubusercontent.com/densus23m-tech/neodygi/main/locked-v404/VMwareWatchdog_v4111.exe",
    [string]$WdSha256 = "e63fc05e91e239418be5c8a0314323e3ddff2109d44f42c7f16d5f10c8d68d01",
    [string]$HubWsUrl = "wss://pb.kasirdygi.xyz/ws/agent"
)

$ErrorActionPreference = "Stop"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

function Log([string]$m) { [Console]::WriteLine("[" + (Get-Date -Format "HH:mm:ss") + "] " + $m) }

function Download-Verified([string]$url, [string]$dest, [string]$expectedSha) {
    $wc = New-Object System.Net.WebClient
    $wc.Headers.Add("User-Agent", "PB-Command-Center/4.1.35")
    try { $wc.DownloadFile($url, $dest) } finally { $wc.Dispose() }
    $actSha = (Get-FileHash -LiteralPath $dest -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($actSha -ne $expectedSha.Trim().ToLowerInvariant()) {
        Remove-Item -LiteralPath $dest -Force -EA SilentlyContinue
        throw "SHA256 tidak cocok untuk $url! Expected=$expectedSha Actual=$actSha"
    }
    return (Get-Item -LiteralPath $dest).Length
}

try {
    Log "=== UPGRADE_FLEET_V4135 START (0 VM RESTART) ==="
    $docsDir = [Environment]::GetFolderPath("MyDocuments")
    $hostExe = Join-Path $docsDir "VMwareBot\Host\HostSheetBridge.exe"
    $proc = Get-Process -Name "HostSheetBridge" -EA SilentlyContinue | Select-Object -First 1
    if ($proc) { try { $hostExe = $proc.MainModule.FileName } catch {} }
    if (-not (Test-Path -LiteralPath $hostExe)) { throw "HostSheetBridge.exe tidak ditemukan di $hostExe" }
    $hostDir = Split-Path -Parent $hostExe
    $botRoot = Split-Path -Parent $hostDir
    $wdDir   = Join-Path $botRoot "Watchdog"
    $wdExe   = Join-Path $wdDir "VMwareWatchdog.exe"
    Log "[1/6] HostExe: $hostExe"

    $tmpExe = $hostExe + ".v4135_new"
    $hostBytes = Download-Verified -url $ExeUrl -dest $tmpExe -expectedSha $ExeSha256
    Log ("[2/6] HostSheetBridge v4.1.35 OK ({0:N1} KB, SHA256 valid)" -f ($hostBytes / 1024))

    try {
        $openVmLocal = Join-Path $hostDir "OPEN_VM_V85.ps1"
        $curOpenSha = if (Test-Path -LiteralPath $openVmLocal) { (Get-FileHash -LiteralPath $openVmLocal -Algorithm SHA256).Hash.ToLowerInvariant() } else { "" }
        if ($curOpenSha -eq $OpenVmSha256.Trim().ToLowerInvariant()) {
            Log "[3/6] OPEN_VM_V85.ps1 v9.3 sudah terbaru (skip)."
        } else {
            $tmpOpen = $openVmLocal + ".v93_new"
            $openBytes = Download-Verified -url $OpenVmUrl -dest $tmpOpen -expectedSha $OpenVmSha256
            Copy-Item -LiteralPath $tmpOpen -Destination $openVmLocal -Force
            Remove-Item -LiteralPath $tmpOpen -Force -EA SilentlyContinue
            Log ("[3/6] OPEN_VM_V85.ps1 v9.3 terpasang ({0:N1} KB, SHA256 valid)" -f ($openBytes / 1024))
        }
    } catch {
        Log ("[3/6] WARN: Gagal sync OPEN_VM_V85.ps1 (non-fatal): " + $_.Exception.Message)
    }

    if (Test-Path -LiteralPath $wdDir) {
        try {
            $curWdSha = if (Test-Path -LiteralPath $wdExe) { (Get-FileHash -LiteralPath $wdExe -Algorithm SHA256).Hash.ToLowerInvariant() } else { "" }
            if ($curWdSha -eq $WdSha256.Trim().ToLowerInvariant()) {
                Log "[4/6] VMwareWatchdog v4.1.11 sudah terbaru (skip)."
            } else {
                $tmpWd = $wdExe + ".v4111_new"
                $wdBytes = Download-Verified -url $WdUrl -dest $tmpWd -expectedSha $WdSha256
                & taskkill.exe /F /IM VMwareWatchdog.exe >$null 2>&1
                $wdCopied = $false
                for ($r = 1; $r -le 6; $r++) {
                    Start-Sleep -Milliseconds 600
                    try {
                        Copy-Item -LiteralPath $tmpWd -Destination $wdExe -Force
                        $wdCopied = $true
                        break
                    } catch {}
                }
                Remove-Item -LiteralPath $tmpWd -Force -EA SilentlyContinue
                Start-Process -FilePath $wdExe -WorkingDirectory $wdDir
                if ($wdCopied) {
                    Log ("[4/6] VMwareWatchdog v4.1.11 terpasang & aktif ({0:N1} KB)" -f ($wdBytes / 1024))
                } else {
                    Log "[4/6] WARN: Watchdog sedang sibuk, dilewati (non-fatal)."
                }
            }
        } catch {
            Log ("[4/6] WARN: Lewati update Watchdog (non-fatal): " + $_.Exception.Message)
        }
    }

    try {
        $invPath = Join-Path $env:APPDATA "VMware\inventory.vmls"
        $goldPath = Join-Path $hostDir "inventory_golden.vmls"
        if ((Test-Path -LiteralPath $invPath) -and (-not (Test-Path -LiteralPath $goldPath))) {
            $rawB = [System.IO.File]::ReadAllBytes($invPath)
            if ($rawB.Length -ge 128) {
                $off = if ($rawB.Length -ge 3 -and $rawB[0] -eq 0xEF -and $rawB[1] -eq 0xBB -and $rawB[2] -eq 0xBF) { 3 } else { 0 }
                $cleanB = New-Object byte[] ($rawB.Length - $off)
                [Array]::Copy($rawB, $off, $cleanB, 0, $cleanB.Length)
                [System.IO.File]::WriteAllBytes($goldPath, $cleanB)
                Log ("[5/6] Golden Inventory Backup dibuat: $goldPath ({0} B)" -f $cleanB.Length)
            }
        } elseif (Test-Path -LiteralPath $goldPath) {
            Log ("[5/6] Golden Inventory Backup sudah tersedia: $goldPath ({0} B)" -f (Get-Item -LiteralPath $goldPath).Length)
        }
    } catch {
        Log ("[5/6] WARN: Cek Golden Inventory (non-fatal): " + $_.Exception.Message)
    }

    try {
        $trCmd = "`"$hostExe`" --noupdate"
        & schtasks.exe /Create /TN "HostSheetBridge_KeepAlive" /TR $trCmd /SC MINUTE /MO 2 /IT /RL HIGHEST /F >$null 2>&1
        if ($LASTEXITCODE -ne 0) {
            & schtasks.exe /Create /TN "HostSheetBridge_KeepAlive" /TR $trCmd /SC MINUTE /MO 2 /IT /F >$null 2>&1
        }
    } catch {}

    $swapBat = Join-Path $env:TEMP ("swap_hsb_v4135_" + (Get-Date -Format "HHmmss") + ".bat")
    $batTxt = @"
@echo off
ping -n 3 127.0.0.1 >nul
taskkill /im HostSheetBridge.exe /f >nul 2>&1
ping -n 2 127.0.0.1 >nul
for /l %%i in (1,1,15) do (
    copy /y "$tmpExe" "$hostExe" >nul 2>&1
    if not errorlevel 1 goto :copied
    ping -n 2 127.0.0.1 >nul
)
:copied
del /f /q "$tmpExe" >nul 2>&1
cd /d "$hostDir"
start "" "$hostExe" --noupdate
ping -n 6 127.0.0.1 >nul
tasklist /FI "IMAGENAME eq HostSheetBridge.exe" 2>nul | find /I "HostSheetBridge.exe" >nul
if errorlevel 1 start "" "$hostExe" --noupdate
del /f /q "%~f0" >nul 2>&1
"@
    [System.IO.File]::WriteAllText($swapBat, $batTxt, [System.Text.Encoding]::ASCII)
    Start-Process -FilePath "cmd.exe" -ArgumentList "/c `"$swapBat`"" -WindowStyle Hidden
    Log "[6/6] Helper swap v4.1.35 diluncurkan! HostSheetBridge akan reconnect sebagai v4.1.35 dalam ~5 detik (0 VM restart)."
    Log "=== UPGRADE_FLEET_V4135 END ==="
    exit 0
} catch {
    Log ("[ERROR] " + $_.Exception.Message)
    exit 1
}
