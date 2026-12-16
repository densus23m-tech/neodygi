<#
.SYNOPSIS
    CONNECT_HUB_ALLINONE_DEV.ps1 — Onboarding 1-Klik PC Testing (0% RESTART VM!)
    1. Update HostSheetBridge -> v4.1.15 (SHA256 verified, Live Hub + Remote X-Ray + Screenshot)
    2. Update VMwareWatchdog  -> v4.1.10 (SHA256 verified, Auto-Return Small Thumbnails X-Ray + matikan Watchdog jadul 1 Des)
    3. Hubungkan ke PB Command Center Live Hub (HubWsUrl + AutoUpdateLocked=true, 0% ubah armada lain)
    4. Pasang Scheduled Task ADMIN (RunLevel=Highest) untuk Host & Watchdog + hapus Startup non-Admin (anti blokir UIPI pasca-reboot!)
#>
param(
    [string]$HubWsUrl = "https://montreal-hearings-gmc-springer.trycloudflare.com",
    [int]$HubTelemetrySec = 10,
    [switch]$OpenVm,
    [string]$Folders = "",
    [int]$TargetVm = 0
)

$ErrorActionPreference = "Stop"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    Write-Host "[ERROR] Wajib jalankan script ini di 'Administrator: Windows PowerShell' (klik kanan -> Run as administrator)!" -ForegroundColor Red
    exit 1
}

$HOST_SHA = "344248508214794af70917ffc8d8c8fc9e3f4b0bec7996e2e232de566328423a"
$HOST_URL = "https://raw.githubusercontent.com/densus23m-tech/neodygi/0c631195f97fb204ea996d533d44ff7b9fb7e07b/locked-v404/HostSheetBridge_v4115.exe"
$WD_SHA   = "8902c3f82f8488d6bc56eeb7452b5ea8ef5074630adea5e0f008777e362361fb"
$WD_URL   = "https://raw.githubusercontent.com/densus23m-tech/neodygi/d0dad33aa49694b4ce8ad751099423556093787c/locked-v404/VMwareWatchdog_v4110.exe"
$OPEN_URL = "https://raw.githubusercontent.com/densus23m-tech/neodygi/d09199ccca3b6e81c785bd7d6aedb577dd83f6e4/locked-v404/TEST_OPEN_VM_V8.ps1"

$HubWsUrl = $HubWsUrl.Trim().TrimEnd('/')
if ($HubWsUrl -match '^https://') { $HubWsUrl = $HubWsUrl -replace '^https://', 'wss://' }
elseif ($HubWsUrl -match '^http://') { $HubWsUrl = $HubWsUrl -replace '^http://', 'ws://' }
if ($HubWsUrl -notmatch '/ws/agent(\?|$)') { $HubWsUrl = "$HubWsUrl/ws/agent" }

$DOCS_DIR = [Environment]::GetFolderPath("MyDocuments")
$BOT_ROOT = Join-Path $DOCS_DIR "VMwareBot"
$HOST_DIR = Join-Path $BOT_ROOT "Host"
$HOST_EXE = Join-Path $HOST_DIR "HostSheetBridge.exe"
$CFG_PATH = Join-Path $HOST_DIR "config.ini"
$WD_DIR   = Join-Path $BOT_ROOT "Watchdog"
$WD_EXE   = Join-Path $WD_DIR "VMwareWatchdog.exe"
$LEG_EXE  = Join-Path $DOCS_DIR "VMwareWatchdog\VMwareWatchdog.exe"
$ALT_WD   = Join-Path $HOST_DIR "VMwareWatchdog.exe"

Write-Host "============================================================================" -ForegroundColor Cyan
Write-Host "  ONBOARDING 1-KLIK PC TESTING (HOST v4.1.15 + WATCHDOG v4.1.10 + LIVE HUB)" -ForegroundColor Cyan
Write-Host "  - Admin Scheduled Task (Anti-UIPI pasca-reboot) | AutoUpdateLocked=true" -ForegroundColor Green
Write-Host "  - 0% Restart VM | 0% Sentuh PC Armada Lain" -ForegroundColor Green
Write-Host "============================================================================" -ForegroundColor Cyan
Write-Host "  [TARGET HUB] : $HubWsUrl" -ForegroundColor Cyan

if (-not (Test-Path $CFG_PATH)) {
    Write-Host "[ERROR] config.ini tidak ditemukan di $CFG_PATH. Pastikan PC ini sudah terpasang VMwareBot Host!" -ForegroundColor Red
    exit 1
}

function Get-LocalSha([string]$p) {
    if (-not (Test-Path $p)) { return "" }
    return (Get-FileHash -Path $p -Algorithm SHA256).Hash.ToLowerInvariant()
}

function Upsert-IniKey([System.Collections.Generic.List[string]]$lines, [string]$section, [string]$key, [string]$value) {
    $pat = "^\s*" + [regex]::Escape($key) + "\s*="
    $replaced = $false
    for ($i = 0; $i -lt $lines.Count; $i++) {
        if ($lines[$i].Trim() -match $pat) {
            if (-not $replaced) {
                $lines[$i] = "$key=$value"
                $replaced = $true
            } else {
                $lines[$i] = "; duplicate removed: " + $lines[$i]
            }
        }
    }
    if ($replaced) { return }
    $inSec = $false; $secStart = -1; $secEnd = $lines.Count
    for ($i = 0; $i -lt $lines.Count; $i++) {
        $t = $lines[$i].Trim()
        if ($t -match '^\[(.+)\]$') {
            if ($inSec) { $secEnd = $i; break }
            if ($Matches[1].Trim().Equals($section, [System.StringComparison]::OrdinalIgnoreCase)) { $inSec = $true; $secStart = $i }
        }
    }
    if ($secStart -ge 0) { $lines.Insert($secEnd, "$key=$value") }
    else { $lines.Add("[$section]"); $lines.Add("$key=$value") }
}

# 1) Unduh & verifikasi SHA256 kedua binary SEBELUM mematikan proses lama
Write-Host "[1/5] Mengunduh & verifikasi SHA256 Host v4.1.15 + Watchdog v4.1.10..." -ForegroundColor Yellow
$tmpHost = Join-Path $env:TEMP "HostSheetBridge_v4115.exe"
$tmpWd   = Join-Path $env:TEMP "VMwareWatchdog_v4110.exe"

if ((Get-LocalSha $HOST_EXE) -ne $HOST_SHA) {
    Invoke-WebRequest -Uri $HOST_URL -OutFile $tmpHost -UseBasicParsing -TimeoutSec 60
    $s1 = Get-LocalSha $tmpHost
    if ($s1 -ne $HOST_SHA) { Remove-Item $tmpHost -Force -EA SilentlyContinue; throw "SHA256 Host mismatch! Dapat=$s1" }
    Write-Host "  [OK] HostSheetBridge v4.1.15 SHA256 valid." -ForegroundColor Green
} else {
    $tmpHost = $null
    Write-Host "  [OK] HostSheetBridge sudah v4.1.15." -ForegroundColor Green
}

if ((Get-LocalSha $WD_EXE) -ne $WD_SHA) {
    Invoke-WebRequest -Uri $WD_URL -OutFile $tmpWd -UseBasicParsing -TimeoutSec 60
    $s2 = Get-LocalSha $tmpWd
    if ($s2 -ne $WD_SHA) { Remove-Item $tmpWd -Force -EA SilentlyContinue; throw "SHA256 Watchdog mismatch! Dapat=$s2" }
    Write-Host "  [OK] VMwareWatchdog v4.1.10 SHA256 valid." -ForegroundColor Green
} else {
    $tmpWd = $null
    Write-Host "  [OK] VMwareWatchdog sudah v4.1.10." -ForegroundColor Green
}

# 2) Hentikan BOTH Watchdog (termasuk Task lama!) & HostSheetBridge agar 0% file lock
Write-Host "[2/5] Menghentikan sementara Host & Watchdog lama (0% sentuh VM)..." -ForegroundColor Yellow
foreach ($tn in @("VMwareWatchdog", "PB_HostSheetBridge_Guard")) {
    try { Stop-ScheduledTask -TaskName $tn -ErrorAction SilentlyContinue } catch {}
}
Stop-Process -Name VMwareWatchdog, HostSheetBridge -Force -ErrorAction SilentlyContinue
for ($w = 0; $w -lt 16; $w++) {
    Start-Sleep -Milliseconds 400
    $left = Get-Process -Name VMwareWatchdog, HostSheetBridge -ErrorAction SilentlyContinue
    if (-not $left) { break }
    $left | Stop-Process -Force -ErrorAction SilentlyContinue
}

# 3) Pasang file binary baru (+ migrasi Watchdog jadul jika ada)
Write-Host "[3/5] Memasang Host v4.1.15 & Watchdog v4.1.10..." -ForegroundColor Yellow
New-Item -ItemType Directory -Path $HOST_DIR -Force | Out-Null
New-Item -ItemType Directory -Path $WD_DIR -Force | Out-Null

if ($tmpHost) {
    Copy-Item -Path $tmpHost -Destination $HOST_EXE -Force
    Remove-Item -Path $tmpHost -Force -ErrorAction SilentlyContinue
    Write-Host "  [OK] Terpasang: $HOST_EXE" -ForegroundColor Green
}
if ($tmpWd) {
    Copy-Item -Path $tmpWd -Destination $WD_EXE -Force
    Remove-Item -Path $tmpWd -Force -ErrorAction SilentlyContinue
    Write-Host "  [OK] Terpasang: $WD_EXE" -ForegroundColor Green
}
if ((Test-Path $LEG_EXE) -and ((Get-LocalSha $LEG_EXE) -ne $WD_SHA)) {
    try {
        if (-not (Test-Path "$LEG_EXE.old_bak")) { Copy-Item $LEG_EXE "$LEG_EXE.old_bak" -Force -EA SilentlyContinue }
        Copy-Item -Path $WD_EXE -Destination $LEG_EXE -Force
        Write-Host "  [OK] Legacy Watchdog diganti ke v4.1.10: $LEG_EXE" -ForegroundColor Green
    } catch {}
}
if ((Test-Path $ALT_WD) -and ((Get-LocalSha $ALT_WD) -ne $WD_SHA)) {
    try { Copy-Item -Path $WD_EXE -Destination $ALT_WD -Force } catch {}
}

# 4) Update config.ini (HubWsUrl + AutoUpdateLocked=true, tanpa hapus setting lama)
Write-Host "[4/5] Menyimpan HubWsUrl & AutoUpdateLocked=true di config.ini..." -ForegroundColor Yellow
$rawLines = Get-Content -Path $CFG_PATH -Encoding UTF8
$list = New-Object 'System.Collections.Generic.List[string]'
foreach ($l in $rawLines) { $list.Add([string]$l) }
Upsert-IniKey $list "General" "HubWsUrl" $HubWsUrl
Upsert-IniKey $list "General" "HubTelemetrySec" ([string]$HubTelemetrySec)
Upsert-IniKey $list "General" "AutoUpdateLocked" "true"
Set-Content -Path $CFG_PATH -Value $list -Encoding UTF8

$pcName = "(tidak terbaca)"
foreach ($l in $list) {
    if ($l -match '^\s*(PcName|PCName|HostName)\s*=\s*(.+)$') { $pcName = $Matches[2].Trim(); break }
}
Write-Host "  [OK] config.ini tersimpan (PC=$pcName)." -ForegroundColor Green

# 5) Pasang Scheduled Task ADMIN (RunLevel=Highest) & bersihkan Startup non-Admin + nyalakan sekarang!
Write-Host "[5/5] Memasang Scheduled Task Admin (Anti-UIPI) & menyalakan Host + Watchdog..." -ForegroundColor Yellow
$curUser   = "$env:USERDOMAIN\$env:USERNAME"
$principal = New-ScheduledTaskPrincipal -UserId $curUser -LogonType Interactive -RunLevel Highest
$settings  = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable -ExecutionTimeLimit (New-TimeSpan -Seconds 0) -MultipleInstances IgnoreNew

$wdAction  = New-ScheduledTaskAction -Execute $WD_EXE -WorkingDirectory $WD_DIR
$tLogon    = New-ScheduledTaskTrigger -AtLogOn -User $curUser
$tRepeat   = New-ScheduledTaskTrigger -Once -At (Get-Date).AddMinutes(1) -RepetitionInterval (New-TimeSpan -Minutes 5) -RepetitionDuration (New-TimeSpan -Days 3650)
Register-ScheduledTask -TaskName "VMwareWatchdog" -Action $wdAction -Trigger @($tLogon, $tRepeat) -Principal $principal -Settings $settings -Force | Out-Null

# Jalankan HostSheetBridge.exe (/target:winexe + SingleInstance Mutex) LANGSUNG tanpa powershell.exe -> 0% jendela biru kedip!
$oldGuardPs1 = Join-Path $HOST_DIR "host_guard.ps1"
if (Test-Path $oldGuardPs1) { Remove-Item $oldGuardPs1 -Force -ErrorAction SilentlyContinue }
$hAction = New-ScheduledTaskAction -Execute $HOST_EXE -Argument "--noupdate" -WorkingDirectory $HOST_DIR
Register-ScheduledTask -TaskName "PB_HostSheetBridge_Guard" -Action $hAction -Trigger @($tLogon, $tRepeat) -Principal $principal -Settings $settings -Force | Out-Null

# Hapus shortcut Startup non-Admin agar pasca-reboot tidak turun ke Non-Admin
$startupDir = "$env:APPDATA\Microsoft\Windows\Start Menu\Programs\Startup"
foreach ($lnk in @("PB_HostSheetBridge.lnk", "PB_VMwareWatchdog.lnk")) {
    $lp = Join-Path $startupDir $lnk
    if (Test-Path $lp) { Remove-Item $lp -Force -ErrorAction SilentlyContinue }
}

Start-Process -FilePath $HOST_EXE -ArgumentList "--noupdate" -WorkingDirectory $HOST_DIR
Start-Process -FilePath $WD_EXE -WorkingDirectory $WD_DIR
Start-Sleep -Seconds 3

$hp = Get-Process -Name HostSheetBridge -ErrorAction SilentlyContinue | Select-Object -First 1
$wp = Get-Process -Name VMwareWatchdog  -ErrorAction SilentlyContinue | Select-Object -First 1
$vmCnt = @(Get-Process -Name vmware-vmx -ErrorAction SilentlyContinue).Count
$vmwVer = "?"
foreach ($vp in @("C:\Program Files (x86)\VMware\VMware Workstation\vmware.exe", "C:\Program Files\VMware\VMware Workstation\vmware.exe")) {
    if (Test-Path $vp) { $vmwVer = (Get-Item $vp).VersionInfo.ProductVersion; break }
}

Write-Host ""
Write-Host "============================================================================" -ForegroundColor Green
Write-Host "  [SELESAI!] PC '$pcName' TERHUBUNG LIVE KE HUB (ADMIN PERMANEN!)" -ForegroundColor Green
Write-Host "  - HostSheetBridge v4.1.15 : PID=$(if($hp){$hp.Id}else{'NONE'})" -ForegroundColor Green
Write-Host "  - VMwareWatchdog  v4.1.10 : PID=$(if($wp){$wp.Id}else{'NONE'})" -ForegroundColor Green
Write-Host "  - VMware Workstation      : $vmwVer | VM Menyala Saat Ini: $vmCnt" -ForegroundColor Cyan
if (-not $OpenVm) {
    Write-Host "  Kabari di chat -> aku langsung X-Ray & jalankan Open VM v8.3 dari sini!" -ForegroundColor Cyan
    Write-Host "============================================================================" -ForegroundColor Green
} else {
    Write-Host "  - Mode -OpenVm AKTIF      : langsung lanjut Open Workstation + Open VM v8.3!" -ForegroundColor Yellow
    Write-Host "============================================================================" -ForegroundColor Green
    Write-Host ""
    Write-Host "[6/6] Mengunduh & menjalankan OPEN VM v8.3 (Pre-Open Tabs -> Small Thumb -> BG nogui)..." -ForegroundColor Cyan
    $tmpOpen = Join-Path $env:TEMP "TEST_OPEN_VM_V83.ps1"
    Invoke-WebRequest -Uri $OPEN_URL -OutFile $tmpOpen -UseBasicParsing -TimeoutSec 60

    $openArgs = @{}
    if (-not [string]::IsNullOrWhiteSpace($Folders)) { $openArgs["Folders"] = $Folders }
    if ($TargetVm -gt 0) { $openArgs["TargetVm"] = $TargetVm }
    # Jika 0 VM menyala -> langsung gas tanpa tanya Y (tetap patuh Multi-Folder Guard >=3 folder!).
    # Jika masih ada VM nyala -> tetap tampilkan Pilihan A konfirmasi Y agar 0% matikan VM tak sengaja!
    if ($vmCnt -eq 0) {
        $openArgs["NoPrompt"] = $true
    }
    & $tmpOpen @openArgs
}
