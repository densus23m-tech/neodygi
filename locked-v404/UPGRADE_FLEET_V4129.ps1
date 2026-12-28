<#
.SYNOPSIS
    UPGRADE_FLEET_V4129.ps1 — Upgrade Atomik Armada PC -> HostSheetBridge v4.1.29 + VMwareWatchdog v4.1.11 (0 VM Restart!)
    - Normal Priority (tidak kelaparan CPU saat 36 VM 100%)
    - Anti-Zombie WebSocket Watchdog (abort & reconnect otomatis jika server diam >55s atau 2x gagal kirim)
    - Strict UTF-8 Sanitizer (hilangkan disconnect 'Invalid WebSocket frame: invalid UTF-8 sequence')
    - HTTP Heartbeat Fallback (/api/agent/heartbeat tiap 25s saat WS sedang terganggu)
    - Jittered Reconnect Backoff (anti thundering herd)
    - Mutual Watchdog (VMwareWatchdog v4.1.11 menjaga HostSheetBridge + Task Scheduler HostSheetBridge_KeepAlive tiap 2 menit)
    - 0% menyentuh VM yang sedang menyala!
#>
param(
    [string]$ExeUrl = "https://raw.githubusercontent.com/densus23m-tech/neodygi/main/locked-v404/HostSheetBridge_v4129.exe",
    [string]$ExeSha256 = "cda92289b8372be2f2799a9236298a76e0d35807caf1170a3841a3d616055684",
    [string]$WdUrl = "https://raw.githubusercontent.com/densus23m-tech/neodygi/main/locked-v404/VMwareWatchdog_v4111.exe",
    [string]$WdSha256 = "e63fc05e91e239418be5c8a0314323e3ddff2109d44f42c7f16d5f10c8d68d01",
    [string]$HubWsUrl = "wss://pb.kasirdygi.xyz/ws/agent"
)

$ErrorActionPreference = "Stop"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

function Log([string]$m) { [Console]::WriteLine("[" + (Get-Date -Format "HH:mm:ss") + "] " + $m) }

function Download-Verified([string]$url, [string]$dest, [string]$expectedSha) {
    $wc = New-Object System.Net.WebClient
    $wc.Headers.Add("User-Agent", "PB-Command-Center/4.1.29")
    try { $wc.DownloadFile($url, $dest) } finally { $wc.Dispose() }
    $actSha = (Get-FileHash -LiteralPath $dest -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($actSha -ne $expectedSha.Trim().ToLowerInvariant()) {
        Remove-Item -LiteralPath $dest -Force -EA SilentlyContinue
        throw "SHA256 tidak cocok untuk $url! Expected=$expectedSha Actual=$actSha"
    }
    return (Get-Item -LiteralPath $dest).Length
}

try {
    Log "=== UPGRADE_FLEET_V4129 START (0 VM RESTART) ==="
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

    # 1. Download & verifikasi HostSheetBridge v4.1.29
    $tmpExe = $hostExe + ".v4129_new"
    $hostBytes = Download-Verified -url $ExeUrl -dest $tmpExe -expectedSha $ExeSha256
    Log ("[2/5] HostSheetBridge v4.1.29 OK ({0:N1} KB, SHA256 valid)" -f ($hostBytes / 1024))

    # 2. Upgrade VMwareWatchdog -> v4.1.11 (Mutual Watchdog, aman tanpa ganggu VM)
    if (Test-Path -LiteralPath $wdDir) {
        try {
            $tmpWd = $wdExe + ".v4111_new"
            $wdBytes = Download-Verified -url $WdUrl -dest $tmpWd -expectedSha $WdSha256
            Get-Process -Name "VMwareWatchdog" -EA SilentlyContinue | Stop-Process -Force -EA SilentlyContinue
            Start-Sleep -Milliseconds 700
            Copy-Item -LiteralPath $tmpWd -Destination $wdExe -Force
            Remove-Item -LiteralPath $tmpWd -Force -EA SilentlyContinue
            Start-Process -FilePath $wdExe -WorkingDirectory $wdDir
            Log ("[3/5] VMwareWatchdog v4.1.11 (Mutual Watchdog) terpasang & aktif ({0:N1} KB)" -f ($wdBytes / 1024))
        } catch {
            Log ("[3/5] WARN: Lewati update Watchdog (non-fatal): " + $_.Exception.Message)
        }
    } else {
        Log "[3/5] Folder Watchdog tidak ditemukan (dilewati)."
    }

    # 3. Pastikan Task Scheduler KeepAlive 2-menit aktif (Interactive Session 1!)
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

    # 4. Pastikan HubWsUrl berada di section [General] config.ini (tidak mengubah PcName/Stage/SecretToken!)
    $cfgPath = Join-Path $hostDir "config.ini"
    if (Test-Path -LiteralPath $cfgPath) {
        try {
            $rawLines = [System.IO.File]::ReadAllLines($cfgPath)
            $inGeneral = $true
            $hasGeneralHub = $false
            $hasMisplacedHub = $false
            foreach ($ln in $rawLines) {
                $t = $ln.Trim()
                if ($t.StartsWith("[") -and $t.EndsWith("]")) {
                    $inGeneral = $t.Equals("[General]", [System.StringComparison]::OrdinalIgnoreCase)
                } elseif ($t.StartsWith("HubWsUrl=", [System.StringComparison]::OrdinalIgnoreCase)) {
                    $val = $t.Substring(9).Trim()
                    if ($inGeneral -and $val.Length -gt 0) { $hasGeneralHub = $true } else { $hasMisplacedHub = $true }
                }
            }
            if (-not $hasGeneralHub -or $hasMisplacedHub) {
                $newLines = New-Object System.Collections.Generic.List[string]
                $inserted = $false
                foreach ($ln in $rawLines) {
                    $t = $ln.Trim()
                    if ($t.StartsWith("HubWsUrl=", [System.StringComparison]::OrdinalIgnoreCase)) { continue }
                    $newLines.Add($ln)
                    if (-not $inserted -and $t.Equals("[General]", [System.StringComparison]::OrdinalIgnoreCase)) {
                        $newLines.Add("HubWsUrl=" + $HubWsUrl)
                        $inserted = $true
                    }
                }
                if (-not $inserted) {
                    $newLines.Insert(0, "HubWsUrl=" + $HubWsUrl)
                    $newLines.Insert(0, "[General]")
                }
                [System.IO.File]::WriteAllLines($cfgPath, $newLines.ToArray(), [System.Text.Encoding]::UTF8)
                Log "      [FIX] HubWsUrl dirapikan ke [General] config.ini -> $HubWsUrl"
            }
        } catch {
            Log ("      [WARN] Cek config.ini dilewati: " + $_.Exception.Message)
        }
    }

    # 5. Swap atomik via helper terpisah agar skrip ini langsung lapor DONE ke Hub sebelum restart 3 detik kemudian!
    $swapBat = Join-Path $env:TEMP ("swap_hsb_v4129_" + (Get-Date -Format "HHmmss") + ".bat")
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
    Log "[5/5] Helper swap v4.1.29 diluncurkan! HostSheetBridge akan reconnect sebagai v4.1.29 dalam ~5 detik (0 VM restart)."
    Log "=== UPGRADE_FLEET_V4129 END ==="
    exit 0
} catch {
    Log ("[ERROR] " + $_.Exception.Message)
    exit 1
}
