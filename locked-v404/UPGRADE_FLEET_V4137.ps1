<#
.SYNOPSIS
    UPGRADE_FLEET_V4137.ps1 — Upgrade Atomik Armada PC -> HostSheetBridge v4.1.37 (0 VM Restart!)
    - HostSheetBridge v4.1.37:
      * Mendukung Hub Double-Check id_Kelar 1x (V2/D1/M1/B1): kirim flag supportsRecheck=true & bypass Anti-Double-Take 5 menit saat Hub balas isRecheck=true agar konfirmasi Pass #2 (1-3 menit kemudian) langsung tembus ke Hub tanpa replay!
      * Tetap mempertahankan seluruh proteksi v4.1.36 (CB Pioneer VM 1, 10 Gates Auto-Recover, Golden Inventory Guardian, Local SQLite Primary).
    - VMQueueAgent v3.9.14, OPEN_VM_V85 v9.3, VMwareWatchdog v4.1.11: tetap sama (skip otomatis jika SHA256 sudah cocok -> 0 VM restart!).
#>
param(
    [string]$ExeUrl = "https://raw.githubusercontent.com/densus23m-tech/neodygi/2f27b589e649fbbed3855a95010acbaa4ae1950c/locked-v404/HostSheetBridge_v4137.exe",
    [string]$ExeSha256 = "84316c8af0ed4d68ca238417668ffa70c84b7430a1aecf5c8743082210563df1",
    [string]$VmExeUrl = "https://raw.githubusercontent.com/densus23m-tech/neodygi/a244c4450523e379e3c350f1a479a6b5a808d778/locked-v404/VMQueueAgent_v3914.exe",
    [string]$VmExeSha256 = "aaa6e4895f283e8e0781f1463ff1fdd316b3d713c2c1a7a0861e970f96d3e02d",
    [string]$OpenVmUrl = "https://raw.githubusercontent.com/densus23m-tech/neodygi/ea7284c826311ed462f8c645c6700f873b6fa11b/locked-v404/TEST_OPEN_VM_V8.ps1",
    [string]$OpenVmSha256 = "811cf4afc1043421a4009b2d033b8d58ad68f46be6f360ddc78a864af7f07a55",
    [string]$WdUrl = "https://raw.githubusercontent.com/densus23m-tech/neodygi/main/locked-v404/VMwareWatchdog_v4111.exe",
    [string]$WdSha256 = "e63fc05e91e239418be5c8a0314323e3ddff2109d44f42c7f16d5f10c8d68d01"
)

$ErrorActionPreference = "Stop"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

function Log([string]$m) { [Console]::WriteLine("[" + (Get-Date -Format "HH:mm:ss") + "] " + $m) }

function Download-Verified([string]$url, [string]$dest, [string]$expectedSha) {
    $wc = New-Object System.Net.WebClient
    $wc.Headers.Add("User-Agent", "PB-Command-Center/4.1.37")
    try { $wc.DownloadFile($url, $dest) } finally { $wc.Dispose() }
    $actSha = (Get-FileHash -LiteralPath $dest -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($actSha -ne $expectedSha.Trim().ToLowerInvariant()) {
        Remove-Item -LiteralPath $dest -Force -EA SilentlyContinue
        throw "SHA256 tidak cocok untuk $url! Expected=$expectedSha Actual=$actSha"
    }
    return (Get-Item -LiteralPath $dest).Length
}

try {
    Log "=== UPGRADE_FLEET_V4137 START (0 VM RESTART) ==="
    $docsDir = [Environment]::GetFolderPath("MyDocuments")
    $hostExe = Join-Path $docsDir "VMwareBot\Host\HostSheetBridge.exe"
    $proc = Get-Process -Name "HostSheetBridge" -EA SilentlyContinue | Select-Object -First 1
    if ($proc) { try { $hostExe = $proc.MainModule.FileName } catch {} }
    if (-not (Test-Path -LiteralPath $hostExe)) { throw "HostSheetBridge.exe tidak ditemukan di $hostExe" }
    $hostDir = Split-Path -Parent $hostExe
    $botRoot = Split-Path -Parent $hostDir
    $vmDir   = Join-Path $botRoot "VM"
    $vmExe   = Join-Path $vmDir "VMQueueAgent.exe"
    $wdDir   = Join-Path $botRoot "Watchdog"
    $wdExe   = Join-Path $wdDir "VMwareWatchdog.exe"
    Log "[1/7] HostExe: $hostExe"

    $tmpExe = $hostExe + ".v4137_new"
    $hostBytes = Download-Verified -url $ExeUrl -dest $tmpExe -expectedSha $ExeSha256
    Log ("[2/7] HostSheetBridge v4.1.37 OK ({0:N1} KB, SHA256 valid)" -f ($hostBytes / 1024))

    try {
        if (-not (Test-Path -LiteralPath $vmDir)) { New-Item -ItemType Directory -Path $vmDir -Force | Out-Null }
        $curVmSha = if (Test-Path -LiteralPath $vmExe) { (Get-FileHash -LiteralPath $vmExe -Algorithm SHA256).Hash.ToLowerInvariant() } else { "" }
        if ($curVmSha -eq $VmExeSha256.Trim().ToLowerInvariant()) {
            Log "[3/7] Shared VMQueueAgent v3.9.14 sudah terbaru (skip)."
        } else {
            $tmpVm = $vmExe + ".v3914_new"
            $vmBytes = Download-Verified -url $VmExeUrl -dest $tmpVm -expectedSha $VmExeSha256
            Copy-Item -LiteralPath $tmpVm -Destination $vmExe -Force
            Remove-Item -LiteralPath $tmpVm -Force -EA SilentlyContinue
            Log ("[3/7] Shared VMQueueAgent v3.9.14 terpasang di $vmExe ({0:N1} KB)" -f ($vmBytes / 1024))
        }
    } catch {
        Log ("[3/7] WARN: Gagal sync Shared VMQueueAgent (non-fatal): " + $_.Exception.Message)
    }

    try {
        $openVmLocal = Join-Path $hostDir "OPEN_VM_V85.ps1"
        $curOpenSha = if (Test-Path -LiteralPath $openVmLocal) { (Get-FileHash -LiteralPath $openVmLocal -Algorithm SHA256).Hash.ToLowerInvariant() } else { "" }
        if ($curOpenSha -eq $OpenVmSha256.Trim().ToLowerInvariant()) {
            Log "[4/7] OPEN_VM_V85.ps1 v9.3 sudah terbaru (skip)."
        } else {
            $tmpOpen = $openVmLocal + ".v93_new"
            $openBytes = Download-Verified -url $OpenVmUrl -dest $tmpOpen -expectedSha $OpenVmSha256
            Copy-Item -LiteralPath $tmpOpen -Destination $openVmLocal -Force
            Remove-Item -LiteralPath $tmpOpen -Force -EA SilentlyContinue
            Log ("[4/7] OPEN_VM_V85.ps1 v9.3 terpasang ({0:N1} KB, SHA256 valid)" -f ($openBytes / 1024))
        }
    } catch {
        Log ("[4/7] WARN: Gagal sync OPEN_VM_V85.ps1 (non-fatal): " + $_.Exception.Message)
    }

    if (Test-Path -LiteralPath $wdDir) {
        try {
            $curWdSha = if (Test-Path -LiteralPath $wdExe) { (Get-FileHash -LiteralPath $wdExe -Algorithm SHA256).Hash.ToLowerInvariant() } else { "" }
            if ($curWdSha -eq $WdSha256.Trim().ToLowerInvariant()) {
                Log "[5/7] VMwareWatchdog v4.1.11 sudah terbaru (skip)."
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
                    Log ("[5/7] VMwareWatchdog v4.1.11 terpasang & aktif ({0:N1} KB)" -f ($wdBytes / 1024))
                } else {
                    Log "[5/7] WARN: Watchdog sedang sibuk, dilewati (non-fatal)."
                }
            }
        } catch {
            Log ("[5/7] WARN: Lewati update Watchdog (non-fatal): " + $_.Exception.Message)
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
                Log ("[6/7] Golden Inventory Backup dibuat: $goldPath ({0} B)" -f $cleanB.Length)
            }
        } elseif (Test-Path -LiteralPath $goldPath) {
            Log ("[6/7] Golden Inventory Backup sudah tersedia: $goldPath ({0} B)" -f (Get-Item -LiteralPath $goldPath).Length)
        }
    } catch {
        Log ("[6/7] WARN: Cek Golden Inventory (non-fatal): " + $_.Exception.Message)
    }

    try {
        $trCmd = "`"$hostExe`" --noupdate"
        & schtasks.exe /Create /TN "HostSheetBridge_KeepAlive" /TR $trCmd /SC MINUTE /MO 2 /IT /RL HIGHEST /F >$null 2>&1
        if ($LASTEXITCODE -ne 0) {
            & schtasks.exe /Create /TN "HostSheetBridge_KeepAlive" /TR $trCmd /SC MINUTE /MO 2 /IT /F >$null 2>&1
        }
    } catch {}

    $swapBat = Join-Path $env:TEMP ("swap_hsb_v4137_" + (Get-Date -Format "HHmmss") + ".bat")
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
    Log "[7/7] Helper swap v4.1.37 diluncurkan! HostSheetBridge akan reconnect sebagai v4.1.37 dalam ~5 detik (0 VM restart)."
    Log "=== UPGRADE_FLEET_V4137 END ==="
    exit 0
} catch {
    Log ("[ERROR] " + $_.Exception.Message)
    exit 1
}
