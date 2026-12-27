<#
.SYNOPSIS
    UPGRADE_PC_SCRAPE2_V4128.ps1 — Upgrade Atomik PC SCRAPE 2 -> HostSheetBridge v4.1.28 (0 VM Restart!)
    - Hard Cap Mutlak: Maksimal 10 VM nyala bersamaan (WMI verified sebelum start setiap VM!)
    - Smart Idle Eviction: Otomatis matikan VM IDLE dari pool seberang saat kuota 10 VM penuh (tanpa ganggu VM sibuk!)
    - Pool Baru 8+8: VM WEB 1..8 (Ganti PW, Cek Nick/EXP) + VM In-Game 1..8 / VMP 1..8 (OUT CLAN, Cek QC)
    - 0% menyentuh VM yang sedang menyala!
#>
param(
    [string]$ExeUrl = "",
    [string]$ExeSha256 = "6581a2a30f59d68103592c1955537684c433f1ad9a9da6739e0f0e7a8587b371"
)

$ErrorActionPreference = "Stop"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

function Log([string]$m) { [Console]::WriteLine("[" + (Get-Date -Format "HH:mm:ss") + "] " + $m) }

if (-not $ExeUrl) {
    $ExeUrl = "https://raw.githubusercontent.com/densus23m-tech/neodygi/main/locked-v404/HostSheetBridge_v4128.exe"
}

try {
    Log "=== UPGRADE_PC_SCRAPE2_V4128 START (0 VM RESTART) ==="
    $docsDir = [Environment]::GetFolderPath("MyDocuments")
    $hostExe = Join-Path $docsDir "VMwareBot\Host\HostSheetBridge.exe"
    $proc = Get-Process -Name "HostSheetBridge" -EA SilentlyContinue | Select-Object -First 1
    if ($proc) { try { $hostExe = $proc.MainModule.FileName } catch {} }
    if (-not (Test-Path -LiteralPath $hostExe)) { throw "HostSheetBridge.exe tidak ditemukan di $hostExe" }
    $hostDir = Split-Path -Parent $hostExe
    Log "[1/3] HostExe: $hostExe"

    $tmpExe = $hostExe + ".v4128_new"
    $wc = New-Object System.Net.WebClient
    $wc.Headers.Add("User-Agent", "PB-Command-Center/4.1.28")
    try { $wc.DownloadFile($ExeUrl, $tmpExe) } finally { $wc.Dispose() }
    $actSha = (Get-FileHash -LiteralPath $tmpExe -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($actSha -ne $ExeSha256.Trim().ToLowerInvariant()) {
        Remove-Item -LiteralPath $tmpExe -Force -EA SilentlyContinue
        throw "SHA256 tidak cocok! Expected=$ExeSha256 Actual=$actSha"
    }
    Log ("[2/3] Download & SHA256 OK ({0:N1} KB) — menjadwalkan swap atomik (0 VM disentuh!)..." -f ((Get-Item -LiteralPath $tmpExe).Length / 1024))

    # Swap via helper terpisah agar skrip ini langsung selesai & melapor DONE ke Hub sebelum HostSheetBridge restart 2 detik kemudian!
    $swapBat = Join-Path $env:TEMP "swap_hsb_v4128.bat"
    $batTxt = @"
@echo off
ping -n 3 127.0.0.1 >nul
taskkill /im HostSheetBridge.exe /f >nul 2>&1
ping -n 2 127.0.0.1 >nul
for /l %%i in (1,1,12) do (
    copy /y "$tmpExe" "$hostExe" >nul 2>&1
    if not errorlevel 1 goto :copied
    ping -n 2 127.0.0.1 >nul
)
:copied
del /f /q "$tmpExe" >nul 2>&1
cd /d "$hostDir"
start "" "$hostExe" --noupdate
del /f /q "%~f0" >nul 2>&1
"@
    [System.IO.File]::WriteAllText($swapBat, $batTxt, [System.Text.Encoding]::ASCII)
    Start-Process -FilePath "cmd.exe" -ArgumentList "/c `"$swapBat`"" -WindowStyle Hidden
    Log "[3/3] Helper swap v4.1.28 diluncurkan! HostSheetBridge akan reconnect sebagai v4.1.28 dalam ~5 detik (0 VM restart)."
    Log "=== UPGRADE_PC_SCRAPE2_V4128 END ==="
    exit 0
} catch {
    Log ("[ERROR] " + $_.Exception.Message)
    exit 1
}
