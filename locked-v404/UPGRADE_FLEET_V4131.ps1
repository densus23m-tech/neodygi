<#
.SYNOPSIS
    UPGRADE_FLEET_V4131.ps1 — Upgrade Atomik Armada PC -> HostSheetBridge v4.1.31 + VMwareWatchdog v4.1.11 (0 VM Restart!)
    - Live Peta Slot VM -> ID Aktif (otomatis push ke Dashboard Hub tiap rotasi id_Kelar -> ID baru & ATOMIC_APPLY!)
    - Otomatis perbarui file DAFTAR_ID_VM_LIVE.txt di Desktop tiap PC (Ctrl+F langsung tanpa buka VM!)
    - Normal Priority + Anti-Zombie WS 55s + UTF-8 Safe + HTTP Heartbeat Fallback + KeepAlive Task 2 menit
    - 0% menyentuh VM yang sedang menyala!
#>
param(
    [string]$ExeUrl = "https://raw.githubusercontent.com/densus23m-tech/neodygi/main/locked-v404/HostSheetBridge_v4131.exe",
    [string]$ExeSha256 = "03073ad5e51f65b36b01b042f18e2aa7557e7d3b8db71071385ad38ea9d0e919",
    [string]$WdUrl = "https://raw.githubusercontent.com/densus23m-tech/neodygi/main/locked-v404/VMwareWatchdog_v4111.exe",
    [string]$WdSha256 = "e63fc05e91e239418be5c8a0314323e3ddff2109d44f42c7f16d5f10c8d68d01",
    [string]$HubWsUrl = "wss://pb.kasirdygi.xyz/ws/agent"
)

$ErrorActionPreference = "Stop"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

function Log([string]$m) { [Console]::WriteLine("[" + (Get-Date -Format "HH:mm:ss") + "] " + $m) }

function Download-Verified([string]$url, [string]$dest, [string]$expectedSha) {
    $wc = New-Object System.Net.WebClient
    $wc.Headers.Add("User-Agent", "PB-Command-Center/4.1.31")
    try { $wc.DownloadFile($url, $dest) } finally { $wc.Dispose() }
    $actSha = (Get-FileHash -LiteralPath $dest -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($actSha -ne $expectedSha.Trim().ToLowerInvariant()) {
        Remove-Item -LiteralPath $dest -Force -EA SilentlyContinue
        throw "SHA256 tidak cocok untuk $url! Expected=$expectedSha Actual=$actSha"
    }
    return (Get-Item -LiteralPath $dest).Length
}

try {
    Log "=== UPGRADE_FLEET_V4131 START (0 VM RESTART) ==="
    $docsDir = [Environment]::GetFolderPath("MyDocuments")
    $hostExe = Join-Path $docsDir "VMwareBot\Host\HostSheetBridge.exe"
    $proc = Get-Process -Name "HostSheetBridge" -EA SilentlyContinue | Select-Object -First 1
    if ($proc) { try { $hostExe = $proc.MainModule.FileName } catch {} }
    if (-not (Test-Path -LiteralPath $hostExe)) { throw "HostSheetBridge.exe tidak ditemukan di $hostExe" }
    $hostDir = Split-Path -Parent $hostExe
    $botRoot = Split-Path -Parent $hostDir
    $wdDir   = Join-Path $botRoot "Watchdog"
    $wdExe   = Join-Path $wdDir "VMwareWatchdog.exe"
    Log "[1/5] HostExe: $hostExe"

    $tmpExe = $hostExe + ".v4131_new"
    $hostBytes = Download-Verified -url $ExeUrl -dest $tmpExe -expectedSha $ExeSha256
    Log ("[2/5] HostSheetBridge v4.1.31 OK ({0:N1} KB, SHA256 valid)" -f ($hostBytes / 1024))

    if (Test-Path -LiteralPath $wdDir) {
        try {
            $curWdSha = if (Test-Path -LiteralPath $wdExe) { (Get-FileHash -LiteralPath $wdExe -Algorithm SHA256).Hash.ToLowerInvariant() } else { "" }
            if ($curWdSha -eq $WdSha256.Trim().ToLowerInvariant()) {
                Log "[3/5] VMwareWatchdog v4.1.11 sudah terbaru (skip)."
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
                    Log ("[3/5] VMwareWatchdog v4.1.11 terpasang & aktif ({0:N1} KB)" -f ($wdBytes / 1024))
                } else {
                    Log "[3/5] WARN: Watchdog sedang sibuk, dilewati (non-fatal)."
                }
            }
        } catch {
            Log ("[3/5] WARN: Lewati update Watchdog (non-fatal): " + $_.Exception.Message)
        }
    }

    try {
        $trCmd = "`"$hostExe`" --noupdate"
        & schtasks.exe /Create /TN "HostSheetBridge_KeepAlive" /TR $trCmd /SC MINUTE /MO 2 /IT /RL HIGHEST /F >$null 2>&1
        if ($LASTEXITCODE -ne 0) {
            & schtasks.exe /Create /TN "HostSheetBridge_KeepAlive" /TR $trCmd /SC MINUTE /MO 2 /IT /F >$null 2>&1
        }
        Log "[4/5] Task Scheduler 'HostSheetBridge_KeepAlive' (tiap 2 menit, interactive) OK (exit=$LASTEXITCODE)"
    } catch {
        Log ("[4/5] WARN: Gagal daftar KeepAlive task (non-fatal): " + $_.Exception.Message)
    }

    $swapBat = Join-Path $env:TEMP ("swap_hsb_v4131_" + (Get-Date -Format "HHmmss") + ".bat")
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
    Log "[5/5] Helper swap v4.1.31 diluncurkan! HostSheetBridge akan reconnect sebagai v4.1.31 dalam ~5 detik (0 VM restart)."
    Log "=== UPGRADE_FLEET_V4131 END ==="
    exit 0
} catch {
    Log ("[ERROR] " + $_.Exception.Message)
    exit 1
}
