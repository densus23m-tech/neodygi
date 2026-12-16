param(
    [string]$HubWsUrl = "",
    [int]$HubTelemetrySec = 10,
    [switch]$DryRun
)

$ErrorActionPreference = "Stop"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$HOST_SHA   = "e3cfcb47377dddf4b70e96af209c74ecbf9c30677907667f4af52cd6f8dc9c5d"
$HOST_URL   = "https://raw.githubusercontent.com/densus23m-tech/neodygi/14f97d3/locked-v404/HostSheetBridge_v4113.exe"
$DOCS_DIR   = [Environment]::GetFolderPath("MyDocuments")
$HOST_DIR   = Join-Path $DOCS_DIR "VMwareBot\Host"
$HOST_EXE   = Join-Path $HOST_DIR "HostSheetBridge.exe"
$CFG_PATH   = Join-Path $HOST_DIR "config.ini"

Write-Host "============================================================================" -ForegroundColor Cyan
Write-Host "  CANARY CONNECT: HOST v4.1.13 + LIVE HUB WEBSOCKET (0 RESTART VM!)" -ForegroundColor Cyan
Write-Host "  - Ambil ID & Monitoring Spreadsheet tetap jalan 100% normal seperti biasa" -ForegroundColor Green
Write-Host "  - Menambah jalur Live WebSocket (<0.2% CPU) ke PB Command Center" -ForegroundColor Green
Write-Host "============================================================================" -ForegroundColor Cyan

if ([string]::IsNullOrWhiteSpace($HubWsUrl)) {
    $HubWsUrl = (Read-Host "Masukkan URL Hub (contoh: https://xxxx.trycloudflare.com atau wss://xxxx/ws/agent)").Trim()
}
if ([string]::IsNullOrWhiteSpace($HubWsUrl) -or $HubWsUrl -match 'GANTI-URL-TUNNEL|YOUR-HUB-DOMAIN') {
    Write-Host "[ERROR] HubWsUrl belum diisi URL tunnel asli! Jalankan JALANKAN_HUB_TUNNEL.bat di PC Master dulu." -ForegroundColor Red
    exit 1
}

# Normalisasi otomatis: jika user paste https://xxxx.trycloudflare.com -> ubah ke wss://xxxx.trycloudflare.com/ws/agent
$HubWsUrl = $HubWsUrl.Trim().TrimEnd('/')
if ($HubWsUrl -match '^https://') { $HubWsUrl = $HubWsUrl -replace '^https://', 'wss://' }
elseif ($HubWsUrl -match '^http://') { $HubWsUrl = $HubWsUrl -replace '^http://', 'ws://' }
if ($HubWsUrl -notmatch '/ws/agent(\?|$)') { $HubWsUrl = "$HubWsUrl/ws/agent" }

Write-Host "  [TARGET HUB] : $HubWsUrl" -ForegroundColor Cyan
Write-Host "  [CONFIG]     : $CFG_PATH" -ForegroundColor DarkGray

if ($DryRun) {
    Write-Host "[DRY-RUN SELESAI] 0 file diubah." -ForegroundColor Cyan
    exit 0
}

if (-not (Test-Path $CFG_PATH)) {
    Write-Host "[ERROR] config.ini tidak ditemukan di $CFG_PATH. Pastikan PC ini sudah terpasang HostSheetBridge!" -ForegroundColor Red
    exit 1
}

function Get-LocalSha([string]$p) {
    if (-not (Test-Path $p)) { return "" }
    return (Get-FileHash -Path $p -Algorithm SHA256).Hash.ToLowerInvariant()
}

function Ensure-IniKey([System.Collections.Generic.List[string]]$lines, [string]$section, [string]$key, [string]$value) {
    $inSec = $false; $secStart = -1; $secEnd = $lines.Count
    for ($i = 0; $i -lt $lines.Count; $i++) {
        $t = $lines[$i].Trim()
        if ($t -match '^\[(.+)\]$') {
            if ($inSec) { $secEnd = $i; break }
            if ($Matches[1].Trim().Equals($section, [System.StringComparison]::OrdinalIgnoreCase)) { $inSec = $true; $secStart = $i }
            continue
        }
        if ($inSec -and $t -match ("^\s*" + [regex]::Escape($key) + "\s*=")) {
            $lines[$i] = "$key=$value"
            return
        }
    }
    if ($secStart -ge 0) { $lines.Insert($secEnd, "$key=$value") }
    else { $lines.Add("[$section]"); $lines.Add("$key=$value") }
}

# 1. Update HostSheetBridge.exe ke v4.1.13 jika SHA256 berbeda
$curSha = Get-LocalSha $HOST_EXE
if ($curSha -ne $HOST_SHA) {
    $tmpExe = "$HOST_EXE.dl_tmp"
    Write-Host "  [1/3] Mengunduh HostSheetBridge v4.1.13..." -ForegroundColor Yellow
    Invoke-WebRequest -Uri $HOST_URL -OutFile $tmpExe -UseBasicParsing -TimeoutSec 60
    $dlSha = Get-LocalSha $tmpExe
    if ($dlSha -ne $HOST_SHA) {
        Remove-Item $tmpExe -Force -ErrorAction SilentlyContinue
        throw "SHA256 mismatch! Dapat=$dlSha Harap=$HOST_SHA"
    }
    Get-Process -Name "HostSheetBridge" -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    for ($w = 0; $w -lt 12; $w++) {
        Start-Sleep -Milliseconds 500
        if (-not (Get-Process -Name "HostSheetBridge" -ErrorAction SilentlyContinue)) { break }
    }
    Copy-Item -Path $tmpExe -Destination $HOST_EXE -Force
    Remove-Item -Path $tmpExe -Force -ErrorAction SilentlyContinue
    Write-Host "  [OK] HostSheetBridge v4.1.13 terpasang & SHA256 cocok!" -ForegroundColor Green
} else {
    Write-Host "  [1/3] HostSheetBridge sudah v4.1.13 -> skip download!" -ForegroundColor Green
    Get-Process -Name "HostSheetBridge" -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    Start-Sleep -Seconds 1
}

# 2. Tambah/update HubWsUrl & HubTelemetrySec di config.ini tanpa menyentuh setting lama!
Write-Host "  [2/3] Menyimpan HubWsUrl ke config.ini (semua setting lama 100% aman)..." -ForegroundColor Yellow
$rawLines = Get-Content -Path $CFG_PATH -Encoding UTF8
$list = New-Object 'System.Collections.Generic.List[string]'
foreach ($l in $rawLines) { $list.Add([string]$l) }
Ensure-IniKey $list "General" "HubWsUrl" $HubWsUrl
Ensure-IniKey $list "General" "HubTelemetrySec" ([string]$HubTelemetrySec)
Set-Content -Path $CFG_PATH -Value $list -Encoding UTF8
Write-Host "  [OK] config.ini terupdate!" -ForegroundColor Green

# 3. Nyalakan ulang HostSheetBridge v4.1.13 (--noupdate)
Write-Host "  [3/3] Menyalakan HostSheetBridge v4.1.13..." -ForegroundColor Yellow
Start-Process -FilePath $HOST_EXE -ArgumentList "--noupdate" -WorkingDirectory $HOST_DIR
Start-Sleep -Seconds 3
$p = Get-Process -Name "HostSheetBridge" -ErrorAction SilentlyContinue
if ($p) {
    Write-Host "[SELESAI!] HostSheetBridge v4.1.13 aktif (PID=$($p[0].Id)) & terhubung ke Live Hub!" -ForegroundColor Green
    Write-Host "           Cek tab 'Live Hub (Real-Time)' di PB Command Center -> kartu PC langsung muncul!" -ForegroundColor Cyan
} else {
    Write-Host "[WARN] HostSheetBridge belum terdeteksi berjalan. Cek Host\bridge.log." -ForegroundColor Yellow
}
