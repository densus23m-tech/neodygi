param(
    [string]$HubWsUrl = "",
    [int]$HubTelemetrySec = 10,
    [switch]$DryRun
)

$ErrorActionPreference = "Stop"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$HOST_SHA   = "c6b925d36a4c31767dfb49cf571ff8ea358d9a96d340ed28507675ebf27ec842"
$HOST_URL   = "https://raw.githubusercontent.com/densus23m-tech/neodygi/da3b5c22d800e454875687682d9cbf93d6684ee6/locked-v404/HostSheetBridge_v4114.exe"
$DOCS_DIR   = [Environment]::GetFolderPath("MyDocuments")
$HOST_DIR   = Join-Path $DOCS_DIR "VMwareBot\Host"
$HOST_EXE   = Join-Path $HOST_DIR "HostSheetBridge.exe"
$CFG_PATH   = Join-Path $HOST_DIR "config.ini"

Write-Host "============================================================================" -ForegroundColor Cyan
Write-Host "  CONNECT PC TESTING -> PB COMMAND CENTER LIVE HUB (v4.1.14, 0 RESTART VM!)" -ForegroundColor Cyan
Write-Host "  - Khusus PC Testing (AutoUpdateLocked=true agar tidak downgrade otomatis)" -ForegroundColor Green
Write-Host "  - Mendukung Remote UI X-Ray, Live Log Streaming & Screenshot instan" -ForegroundColor Green
Write-Host "  - 0% mengubah PC armada lain!" -ForegroundColor Green
Write-Host "============================================================================" -ForegroundColor Cyan

if ([string]::IsNullOrWhiteSpace($HubWsUrl)) {
    $HubWsUrl = (Read-Host "Masukkan URL Live Hub (https://xxxx.trycloudflare.com)").Trim()
}
if ([string]::IsNullOrWhiteSpace($HubWsUrl)) {
    Write-Host "[ERROR] HubWsUrl wajib diisi!" -ForegroundColor Red
    exit 1
}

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
    Write-Host "[ERROR] config.ini tidak ditemukan di $CFG_PATH. Pastikan PC ini sudah terpasang VMwareBot Host!" -ForegroundColor Red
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

# 1. Unduh & pasang HostSheetBridge v4.1.14 (verifikasi SHA256)
$curSha = Get-LocalSha $HOST_EXE
if ($curSha -ne $HOST_SHA) {
    $tmpExe = "$HOST_EXE.dl_tmp"
    Write-Host "  [1/3] Mengunduh HostSheetBridge v4.1.14..." -ForegroundColor Yellow
    Invoke-WebRequest -Uri $HOST_URL -OutFile $tmpExe -UseBasicParsing -TimeoutSec 60
    $dlSha = Get-LocalSha $tmpExe
    if ($dlSha -ne $HOST_SHA) {
        Remove-Item $tmpExe -Force -ErrorAction SilentlyContinue
        throw "SHA256 mismatch! Dapat=$dlSha Harap=$HOST_SHA"
    }
    Get-Process -Name "HostSheetBridge" -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    for ($w = 0; $w -lt 14; $w++) {
        Start-Sleep -Milliseconds 500
        if (-not (Get-Process -Name "HostSheetBridge" -ErrorAction SilentlyContinue)) { break }
    }
    Copy-Item -Path $tmpExe -Destination $HOST_EXE -Force
    Remove-Item -Path $tmpExe -Force -ErrorAction SilentlyContinue
    Write-Host "  [OK] HostSheetBridge v4.1.14 terpasang & SHA256 cocok!" -ForegroundColor Green
} else {
    Write-Host "  [1/3] HostSheetBridge sudah v4.1.14 -> restart singkat..." -ForegroundColor Green
    Get-Process -Name "HostSheetBridge" -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    Start-Sleep -Seconds 2
}

# 2. Simpan HubWsUrl & AutoUpdateLocked=true di config.ini tanpa ubah setting lama
Write-Host "  [2/3] Mengatur HubWsUrl & AutoUpdateLocked=true di config.ini..." -ForegroundColor Yellow
$rawLines = Get-Content -Path $CFG_PATH -Encoding UTF8
$list = New-Object 'System.Collections.Generic.List[string]'
foreach ($l in $rawLines) { $list.Add([string]$l) }
Ensure-IniKey $list "General" "HubWsUrl" $HubWsUrl
Ensure-IniKey $list "General" "HubTelemetrySec" ([string]$HubTelemetrySec)
Ensure-IniKey $list "General" "AutoUpdateLocked" "true"
Set-Content -Path $CFG_PATH -Value $list -Encoding UTF8
Write-Host "  [OK] config.ini tersimpan!" -ForegroundColor Green

# 3. Jalankan HostSheetBridge v4.1.14 dengan hak akses saat ini (Admin jika dari PS Admin!)
Write-Host "  [3/3] Menyalakan HostSheetBridge v4.1.14..." -ForegroundColor Yellow
Start-Process -FilePath $HOST_EXE -ArgumentList "--noupdate" -WorkingDirectory $HOST_DIR
Start-Sleep -Seconds 3
$p = Get-Process -Name "HostSheetBridge" -ErrorAction SilentlyContinue
if ($p) {
    Write-Host "[SELESAI!] PC Testing ini sudah TERHUBUNG LIVE ke PB Command Center (v4.1.14, PID=$($p[0].Id))!" -ForegroundColor Green
    Write-Host "           Kabari di chat -> aku langsung jalankan UI X-Ray & bereskan Open VM v8 dari sini!" -ForegroundColor Cyan
} else {
    Write-Host "[WARN] HostSheetBridge belum terdeteksi berjalan. Cek Host\bridge.log." -ForegroundColor Yellow
}
