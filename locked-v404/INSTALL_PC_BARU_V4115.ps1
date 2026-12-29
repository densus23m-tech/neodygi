<#
.SYNOPSIS
    INSTALL_PC_BARU_V4115.ps1 — Paketan All-in-One PC Baru & Onboarding Live Hub Permanen
    Versi Terkunci & Terverifikasi (Des 2026):
      - HostSheetBridge v4.1.25  (Live Hub wss://pb.kasirdygi.xyz/ws/agent, Intip Layar, Remote Control, MachineGuid, AutoUpdateLocked=true)
      - VMwareWatchdog  v4.1.10  (Auto-solve MKS/SVGA/code 6/Low Memory + Auto-Return Small Thumbnails X-Ray)
      - VMQueueAgent    v3.9.13  (Ringan 65-75%, Unlock vmrun, Clipboard 2-Arah, ZLauncher/CB Auto-Solve, Mid-Batch OUT CLAN)
      - Open VM         v8.7     (Aturan 3 Kondisi: Reboot CPU <2 mnt / MT PB / Perintah Owner + Small Thumbnails + BG nogui)
      - Auto-Boot       v2.1     (Scheduled Task pasca-restart: hanya jalan jika CPU Up Time < 120 detik & 0 VM nyala!)
      - Recovery Crash  v1.0     (Smart Crash-Only Recovery, Skip Manual Power Off, Prioritas TB, Circuit Breaker 2x/jam)
      - Scheduled Task Admin     (RunLevel=Highest, Zero-Flash 0% kedip PowerShell biru, Anti-UIPI pasca-reboot)
      - Defender Exclusion       (VMwareBot + VMware Workstation + Virtual Machines)

    Mendukung:
      - PC BARU 100% polos (otomatis buat struktur folder & config.ini lengkap)
      - PC LAMA yang sudah punya config.ini (100% mempertahankan PcName/Stage/ScanFolders lama)
      - Mode Offline 100% (-Offline, pakai file lokal dari paket RAR/ZIP tanpa koneksi internet) maupun Online (GitHub + SHA256)
#>
param(
    [string]$PcName = "",
    [string]$HubWsUrl = "https://pb.kasirdygi.xyz",
    [int]$HubTelemetrySec = 10,
    [switch]$OpenVm,
    [switch]$InstallVms,
    [switch]$FullAuto,
    [switch]$HostOnly,
    [switch]$RunBackup,
    [switch]$Offline,
    [switch]$SkipAutoBoot,
    [switch]$NoInteractive,
    [string]$Folders = "",
    [int]$TargetVm = 0
)

$ErrorActionPreference = "Stop"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    Write-Host "[ERROR] Wajib jalankan di 'Administrator: Windows PowerShell' (klik kanan -> Run as administrator)!" -ForegroundColor Red
    exit 1
}

# === PINNED COMMITS & VERIFIED SHA256 (0% menyentuh manifest armada!) ===
$HOST_SHA  = "9d1b8df7a000e69996b3455b98dc59dbf6041ca2d7b6ba5c3ed16ee97f084261"
$HOST_URL  = "https://raw.githubusercontent.com/densus23m-tech/neodygi/19c803e948f351e25c5e38adfb3641c4cbdbbb8c/locked-v404/HostSheetBridge_v4134.exe"

$SENS_SHA  = "95f7f97fd3b54c9cf88153fa5c63946d9e0ee1ced8a04629aef6d9794b5fa3ec"
$SENS_URL  = "https://raw.githubusercontent.com/densus23m-tech/neodygi/f80435dabb9651950a00c4a300de029b1edc88cc/locked-v404/lhm_sensors_v096.zip"
$PAWN_SHA  = "1f519a22e47187f70a1379a48ca604981c4fcf694f4e65b734aaa74a9fba3032"
$PAWN_URL  = "https://github.com/namazso/PawnIO.Setup/releases/download/2.2.0/PawnIO_setup.exe"

$WD_SHA    = "e63fc05e91e239418be5c8a0314323e3ddff2109d44f42c7f16d5f10c8d68d01"
$WD_URL    = "https://raw.githubusercontent.com/densus23m-tech/neodygi/b375ec8a78a08bf310e8275c0d263cadb6e84a7c/locked-v404/VMwareWatchdog_v4111.exe"

$VM_SHA    = "8b9d04d091e942d23950e7e47829926b6baf26952e075db144c4e80e9afb5b22"
$VM_URL    = "https://raw.githubusercontent.com/densus23m-tech/neodygi/ea230ea1def2559c6efffca397c3e14e9dca1790/locked-v404/VMQueueAgent_v3913.exe"

$OPEN_URL  = "https://raw.githubusercontent.com/densus23m-tech/neodygi/ea7284c826311ed462f8c645c6700f873b6fa11b/locked-v404/TEST_OPEN_VM_V8.ps1"
$PB_URL    = "https://raw.githubusercontent.com/densus23m-tech/neodygi/1626468bbf47930ef47815b341018c5e7951fbf2/locked-v404/TEST_PB_UPDATE_DAN_OPEN_VM.ps1"
$RECOV_URL = "https://raw.githubusercontent.com/densus23m-tech/neodygi/ea7284c826311ed462f8c645c6700f873b6fa11b/locked-v404/TEST_RECOVERY_VM_V1.ps1"

$HELPER_BASE = "https://raw.githubusercontent.com/densus23m-tech/neodygi/2f2fa807776dceccb2a2f9ed69b6746ff7219644/locked-v404"

# Normalisasi URL Hub ke wss://.../ws/agent & simpan juga versi https:// untuk API
$HubBaseHttp = $HubWsUrl.Trim().TrimEnd('/')
if ($HubBaseHttp -match '^wss://') { $HubBaseHttp = $HubBaseHttp -replace '^wss://', 'https://' }
elseif ($HubBaseHttp -match '^ws://') { $HubBaseHttp = $HubBaseHttp -replace '^ws://', 'http://' }
$HubBaseHttp = ($HubBaseHttp -replace '/ws/agent.*$', '').TrimEnd('/')
$HUB_SECRET_DEF = "50f189b187faec6ad5981c2f7f3bcd86"

$HubWsUrl = $HubWsUrl.Trim().TrimEnd('/')
if ($HubWsUrl -match '^https://') { $HubWsUrl = $HubWsUrl -replace '^https://', 'wss://' }
elseif ($HubWsUrl -match '^http://') { $HubWsUrl = $HubWsUrl -replace '^http://', 'ws://' }
if ($HubWsUrl -notmatch '/ws/agent(\?|$)') { $HubWsUrl = "$HubWsUrl/ws/agent" }

function Get-LocalHwFingerprint {
    $clean = {
        param([string]$v, [bool]$isMac = $false)
        if ([string]::IsNullOrWhiteSpace($v)) { return "" }
        $s = $v.Trim()
        if ($isMac) {
            $m = ($s -replace '[^0-9A-Fa-f]', '').ToUpperInvariant()
            if ($m.Length -ne 12 -or $m -match '^0{12}$|^F{12}$') { return "" }
            return $m
        }
        $s = ($s -replace '\s+', ' ').Trim().ToUpperInvariant()
        if ($s.Length -lt 4) { return "" }
        if ($s -match '^(NONE|N/A|NULL|UNKNOWN|DEFAULT(\s+STRING)?)$|TO\s+BE\s+FILLED|NOT\s+SPECIFIED|SYSTEM\s+SERIAL|BASE\s+BOARD|O\.?E\.?M\.?|^0+([-:]0+)*$|^F+([-:]F+)*$|^123456789|^00020003-0004-0005-0006-000700080009$') { return "" }
        return $s
    }
    $uuid = ""; $mobo = ""; $mac = ""; $ssd = ""
    try { $c = Get-CimInstance Win32_ComputerSystemProduct -EA SilentlyContinue | Select-Object -First 1; if ($c) { $uuid = & $clean ([string]$c.UUID) $false } } catch {}
    try { $b = Get-CimInstance Win32_BaseBoard -EA SilentlyContinue | Select-Object -First 1; if ($b) { $mobo = & $clean ([string]$b.SerialNumber) $false } } catch {}
    try {
        $nics = @(Get-CimInstance Win32_NetworkAdapter -Filter "PhysicalAdapter=True" -EA SilentlyContinue |
            Where-Object { $_.MACAddress -and ([string]$_.Name) -notmatch '(?i)VMware|Virtual|Hyper-V|TAP|VPN|Bluetooth|Loopback|WAN Miniport|Pseudo|WireGuard|Tailscale|ZeroTier' -and ([string]$_.PNPDeviceID) -notmatch '(?i)^(ROOT|SWD|BTH)\\' } |
            Sort-Object @{ Expression = { if ([string]$_.PNPDeviceID -match '^PCI\\') { 0 } else { 1 } } }, DeviceID)
        foreach ($n in $nics) { $cand = & $clean ([string]$n.MACAddress) $true; if ($cand) { $mac = $cand; break } }
    } catch {}
    try {
        $disks = @(Get-CimInstance Win32_DiskDrive -EA SilentlyContinue |
            Where-Object { ([string]$_.InterfaceType) -notmatch '(?i)USB' -and ([string]$_.PNPDeviceID) -notmatch '(?i)^USBSTOR' -and ([string]$_.MediaType) -notmatch '(?i)Removable' } |
            Sort-Object Index)
        foreach ($d in $disks) { $cand = & $clean ([string]$d.SerialNumber) $false; if ($cand) { $ssd = $cand; break } }
    } catch {}
    $seed = "$uuid|$mobo|$mac|$ssd"
    $hash = ""
    if ($seed.Replace("|", "").Length -ge 6) {
        $sha = [System.Security.Cryptography.SHA256]::Create()
        try { $hash = ([BitConverter]::ToString($sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($seed))) -replace '-', '').ToLowerInvariant() } finally { $sha.Dispose() }
    }
    return [PSCustomObject]@{ biosUuid = $uuid; moboSerial = $mobo; lanMac = $mac; ssdSerial = $ssd; fpHash = $hash }
}

$SCRIPT_DIR = if ($MyInvocation.MyCommand.Path) { Split-Path -Parent $MyInvocation.MyCommand.Path } else { "" }
$DOCS_DIR   = [Environment]::GetFolderPath("MyDocuments")
$BOT_ROOT   = Join-Path $DOCS_DIR "VMwareBot"
$HOST_DIR   = Join-Path $BOT_ROOT "Host"
$VM_DIR     = Join-Path $BOT_ROOT "VM"
$WD_DIR     = Join-Path $BOT_ROOT "Watchdog"
$QUEUE_DIR  = Join-Path $BOT_ROOT "queue"

$HOST_EXE   = Join-Path $HOST_DIR "HostSheetBridge.exe"
$WD_EXE     = Join-Path $WD_DIR "VMwareWatchdog.exe"
$VM_EXE     = Join-Path $VM_DIR "VMQueueAgent.exe"
$CFG_PATH   = Join-Path $HOST_DIR "config.ini"
$VM_CFG     = Join-Path $VM_DIR "config.ini"
$LEG_EXE    = Join-Path $DOCS_DIR "VMwareWatchdog\VMwareWatchdog.exe"
$ALT_WD     = Join-Path $HOST_DIR "VMwareWatchdog.exe"

$isFreshPc  = -not (Test-Path $CFG_PATH)

Write-Host "============================================================================" -ForegroundColor Cyan
Write-Host "  PAKETAN PC BARU ALL-IN-ONE v4.1.25 (PERMANEN: pb.kasirdygi.xyz)" -ForegroundColor Cyan
Write-Host "  - Host v4.1.25 (+SSD 100% & Suhu CPU/VGA) | Watchdog v4.1.10 | VM Agent v3.9.13 | Open VM v8.7" -ForegroundColor Green
Write-Host "  - Aturan Open Semua VM: (1) Reboot CPU < 2 mnt | (2) MT PB | (3) Perintah Owner" -ForegroundColor Yellow
Write-Host "  - Admin Task Zero-Flash (0% kedip) | Defender Exclusion | AutoUpdateLocked" -ForegroundColor Green
Write-Host "============================================================================" -ForegroundColor Cyan
Write-Host "  [MODE]       : $(if ($isFreshPc) { 'PC BARU (Fresh Install Lengkap)' } else { 'PC LAMA (Upgrade + Hub Permanen, Config Lama Aman)' })" -ForegroundColor Yellow
Write-Host "  [SUMBER]     : $(if ($Offline) { 'OFFLINE 100% (Pakai File Lokal Paket, 0% Tunggu Internet)' } else { 'HYBRID ONLINE/LOKAL (SHA256 Verified)' })" -ForegroundColor $(if ($Offline) { 'Green' } else { 'Cyan' })
Write-Host "  [TARGET HUB] : $HubWsUrl" -ForegroundColor Cyan
Write-Host "  [FOLDER BOT] : $BOT_ROOT" -ForegroundColor Cyan

# Cek BIOS Virtualization (SVM Mode / Intel VT-x) sejak awal!
try {
    $cpuInf = Get-CimInstance -ClassName Win32_Processor -ErrorAction SilentlyContinue | Select-Object -First 1
    $csInf  = Get-CimInstance -ClassName Win32_ComputerSystem -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($cpuInf -and ($cpuInf.VirtualizationFirmwareEnabled -eq $false) -and (-not ($csInf -and $csInf.HypervisorPresent))) {
        Write-Host ""
        Write-Host "  [!!! PERINGATAN BIOS VIRTUALIZATION MATI !!!]" -ForegroundColor Red
        Write-Host "  CPU: $($cpuInf.Name) -> SVM Mode (AMD) / Intel VT-x masih DISABLED di BIOS!" -ForegroundColor Yellow
        Write-Host "  Install Host tetap bisa lanjut, TAPI wajib aktifkan SVM/VT-x di BIOS sebelum menyalakan VM!" -ForegroundColor Yellow
    } elseif ($cpuInf) {
        Write-Host "  [BIOS VIRT]  : OK (SVM / VT-x Aktif | $($cpuInf.Name.Trim()))" -ForegroundColor Green
    }
} catch {}
Write-Host ""

$localHwFp = Get-LocalHwFingerprint
$existingCfgPcName = ""
if (-not $isFreshPc -and (Test-Path -LiteralPath $CFG_PATH)) {
    foreach ($cln in (Get-Content -LiteralPath $CFG_PATH -Encoding UTF8 -ErrorAction SilentlyContinue)) {
        if ($cln -match '^\s*(PcName|PCName|HostName|HostLabel)\s*=\s*(.+)$') { $existingCfgPcName = $Matches[2].Trim(); break }
    }
}
$isDefaultWinName = ($existingCfgPcName -match '^(?i)(DESKTOP|WIN)-[A-Z0-9]{5,}$')
$needAskPcName = ($isFreshPc -or [string]::IsNullOrWhiteSpace($existingCfgPcName) -or $isDefaultWinName)

if ($needAskPcName -and [string]::IsNullOrWhiteSpace($PcName)) {
    $defName = if (-not [string]::IsNullOrWhiteSpace($existingCfgPcName)) { $existingCfgPcName } else { $env:COMPUTERNAME }
    $matchedOldName = ""
    # Auto-Detect identitas PC lama via Sidik Jari Hardware Permanen (anti-duplikat pasca instal ulang Windows!)
    if (-not $Offline -and $localHwFp -and ($localHwFp.fpHash -or $localHwFp.lanMac -or $localHwFp.biosUuid)) {
        try {
            $lkBody = @{
                action     = "lookup"
                biosUuid   = $localHwFp.biosUuid
                moboSerial = $localHwFp.moboSerial
                lanMac     = $localHwFp.lanMac
                ssdSerial  = $localHwFp.ssdSerial
                fpHash     = $localHwFp.fpHash
            } | ConvertTo-Json -Compress
            $lkResp = Invoke-RestMethod -Uri "$HubBaseHttp/api/agent/identify" -Method Post -Headers @{ "x-hub-secret" = $HUB_SECRET_DEF } -ContentType "application/json; charset=utf-8" -Body $lkBody -TimeoutSec 10
            if ($lkResp -and $lkResp.ok -and $lkResp.matched -and $lkResp.pcName) {
                $candOld = ([string]$lkResp.pcName).Trim()
                if ($candOld -and $candOld -notmatch '^(?i)(DESKTOP|WIN)-[A-Z0-9]{5,}$') {
                    $matchedOldName = $candOld
                    Write-Host "  [AUTO-IDENTITY] Sidik jari hardware dikenali sebagai '$matchedOldName' (via $($lkResp.matchedBy))!" -ForegroundColor Green
                    Write-Host "                  Tekan ENTER untuk pakai nama lama, atau ketik nama baru jika ingin ganti." -ForegroundColor Cyan
                }
            }
        } catch {}
    } elseif ($Offline) {
        Write-Host "  [OFFLINE] Lewati lookup Hub (sidik jari hardware otomatis tersinkron saat PC online nanti)." -ForegroundColor DarkGray
    }
    if ($matchedOldName) { $defName = $matchedOldName }
    if ($NoInteractive) {
        $PcName = $defName
    } else {
        Write-Host "============================================================================" -ForegroundColor Yellow
        if ($isDefaultWinName) {
            Write-Host "  [PERHATIAN] Nama PC saat ini masih bawaan Windows: '$existingCfgPcName'" -ForegroundColor Yellow
        }
        Write-Host "  MASUKKAN NAMA PC (contoh: PC 15, PC BC 22, PC CUSTOMER 5)" -ForegroundColor Cyan
        Write-Host "  Tekan ENTER saja untuk pakai default: '$defName'" -ForegroundColor DarkGray
        Write-Host "============================================================================" -ForegroundColor Yellow
        $inp = Read-Host "Nama PC"
        if ([string]::IsNullOrWhiteSpace($inp)) { $PcName = $defName } else { $PcName = $inp.Trim() }
    }
    Write-Host "  [NAMA PC]    : $PcName" -ForegroundColor Green
    Write-Host ""
}

function Safe-DeleteFile([string]$p) {
    try { if ($p -and [System.IO.File]::Exists($p)) { [System.IO.File]::Delete($p) } } catch {}
}

function Safe-DeleteDir([string]$p) {
    try { if ($p -and [System.IO.Directory]::Exists($p)) { [System.IO.Directory]::Delete($p, $true) } } catch {}
}

function Get-LocalSha([string]$p) {
    if (-not (Test-Path -LiteralPath $p)) { return "" }
    return (Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash.ToLowerInvariant()
}

function Resolve-LocalOrDownload {
    param(
        [string[]]$LocalNames,
        [string]$Url,
        [string]$DestPath,
        [string]$ExpectedSha = "",
        [switch]$PreferOnline
    )
    # 1) Cek jika sudah terpasang persis sesuai SHA256
    if ($ExpectedSha -and ((Get-LocalSha $DestPath) -eq $ExpectedSha)) {
        return "ALREADY_LATEST"
    }
    # Helper cek file lokal di paket RAR/ZIP offline
    $findLocal = {
        if ($SCRIPT_DIR) {
            foreach ($ln in $LocalNames) {
                foreach ($base in @($SCRIPT_DIR, (Join-Path $SCRIPT_DIR "files"), (Join-Path $SCRIPT_DIR "locked-v404"))) {
                    $cand = Join-Path $base $ln
                    if (Test-Path -LiteralPath $cand) {
                        if (-not $ExpectedSha -or ((Get-LocalSha $cand) -eq $ExpectedSha)) {
                            return $cand
                        }
                    }
                }
            }
        }
        return ""
    }
    $localHit = & $findLocal

    # 2) Jika -PreferOnline dan BUKAN mode -Offline (agar PC online dapat script terbaru):
    if ($PreferOnline -and (-not $Offline)) {
        $workTmp = Join-Path $BOT_ROOT "_tmp_dl"
        New-Item -ItemType Directory -Path $workTmp -Force | Out-Null
        $tmp = Join-Path $workTmp ("dl_" + [System.IO.Path]::GetRandomFileName())
        try {
            $toSec = if ($localHit) { 20 } else { 60 }
            Invoke-WebRequest -Uri $Url -OutFile $tmp -UseBasicParsing -TimeoutSec $toSec
            Copy-Item -LiteralPath $tmp -Destination $DestPath -Force
            return "ONLINE_LATEST"
        } catch {
            # Fallback ke file lokal paket jika sedang offline
        } finally {
            Safe-DeleteFile $tmp
        }
    }
    # 3) Pakai file lokal (paket RAR/ZIP offline di folder script / subfolder files)
    if ($localHit) {
        Copy-Item -LiteralPath $localHit -Destination $DestPath -Force
        return "LOCAL_OK"
    }
    if ($Offline) {
        throw "Mode Offline: file lokal ($($LocalNames -join ', ')) tidak ditemukan / SHA256 tidak cocok di folder paket '$SCRIPT_DIR'!"
    }
    # 4) Download online + verifikasi SHA256 (pakai long-path _tmp agar kebal bug 8.3 ~1 di PowerShell 5.1!)
    $workTmp = Join-Path $BOT_ROOT "_tmp_dl"
    New-Item -ItemType Directory -Path $workTmp -Force | Out-Null
    $tmp = Join-Path $workTmp ("dl_" + [System.IO.Path]::GetRandomFileName())
    try {
        Invoke-WebRequest -Uri $Url -OutFile $tmp -UseBasicParsing -TimeoutSec 90
        if ($ExpectedSha) {
            $got = Get-LocalSha $tmp
            if ($got -ne $ExpectedSha) {
                throw "SHA256 mismatch untuk $Url (dapat=$got, harus=$ExpectedSha)"
            }
        }
        Copy-Item -LiteralPath $tmp -Destination $DestPath -Force
        return "DOWNLOAD_OK"
    } finally {
        Safe-DeleteFile $tmp
    }
}

function Upsert-IniKey([System.Collections.Generic.List[string]]$lines, [string]$section, [string]$key, [string]$value) {
    $pat = "^\s*" + [regex]::Escape($key) + "\s*="
    $curSec = ""
    $replaced = $false
    for ($i = 0; $i -lt $lines.Count; $i++) {
        $t = $lines[$i].Trim()
        if ($t -match '^\[(.+)\]$') {
            $curSec = $Matches[1].Trim()
            continue
        }
        if ($t -match $pat) {
            $inRightSec = ($curSec -eq "") -or ($curSec.Equals($section, [System.StringComparison]::OrdinalIgnoreCase))
            if ($inRightSec -and -not $replaced) {
                $lines[$i] = "$key=$value"
                $replaced = $true
            } else {
                $lines[$i] = "; duplicate/misplaced removed: " + $lines[$i]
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

# === [1/6] Buat Folder & Defender Exclusion ===
Write-Host "[1/6] Menyiapkan struktur folder VMwareBot & Windows Defender Exclusion..." -ForegroundColor Yellow
foreach ($d in @(
    $BOT_ROOT, $HOST_DIR, $VM_DIR, $WD_DIR, $QUEUE_DIR,
    "$QUEUE_DIR\requests", "$QUEUE_DIR\responses", "$QUEUE_DIR\pongs",
    "$QUEUE_DIR\dc_events", "$QUEUE_DIR\vm_anomalies", "$QUEUE_DIR\mt_signals"
)) {
    New-Item -ItemType Directory -Path $d -Force | Out-Null
}

$exclPaths = @(
    $BOT_ROOT,
    (Join-Path $DOCS_DIR "Virtual Machines"),
    (Join-Path $DOCS_DIR "Virtual Machine"),
    "D:\Virtual Machines",
    "D:\Virtual Machine",
    "C:\Program Files (x86)\VMware\VMware Workstation",
    "C:\Program Files\VMware\VMware Workstation"
)
foreach ($ep in $exclPaths) {
    try {
        if (($ep -eq $BOT_ROOT) -or (Test-Path $ep)) {
            Add-MpPreference -ExclusionPath $ep -ErrorAction SilentlyContinue
        }
    } catch {}
}
Write-Host "  [OK] Folder siap & Defender Exclusion terpasang." -ForegroundColor Green

# === [2/6] Unduh / Verifikasi SHA256 ke Staging Folder SEBELUM matikan proses lama ===
Write-Host "[2/6] Menyiapkan & verifikasi SHA256 (Host v4.1.34 + Watchdog v4.1.11 + VM v3.9.13)..." -ForegroundColor Yellow
$stageDir = Join-Path $BOT_ROOT ("_stage_" + [Guid]::NewGuid().ToString("N").Substring(0,8))
New-Item -ItemType Directory -Path $stageDir -Force | Out-Null

$needHost = ((Get-LocalSha $HOST_EXE) -ne $HOST_SHA)
$needWd   = ((Get-LocalSha $WD_EXE)   -ne $WD_SHA)
$needVm   = ((Get-LocalSha $VM_EXE)   -ne $VM_SHA)

$stHost = Join-Path $stageDir "HostSheetBridge.exe"
$stWd   = Join-Path $stageDir "VMwareWatchdog.exe"
$stVm   = Join-Path $stageDir "VMQueueAgent.exe"

if ($needHost) {
    $r = Resolve-LocalOrDownload -LocalNames @("HostSheetBridge_v4134.exe","HostSheetBridge_v4130.exe","HostSheetBridge_v4125.exe","HostSheetBridge.exe") -Url $HOST_URL -DestPath $stHost -ExpectedSha $HOST_SHA
    Write-Host "  [OK] HostSheetBridge v4.1.34 ($r, SHA256 valid)" -ForegroundColor Green
} else {
    Write-Host "  [OK] HostSheetBridge sudah v4.1.34" -ForegroundColor Green
}

# Pasang Sensor Suhu CPU/VGA (LibreHardwareMonitorLib v0.9.6 + Microsoft-signed PawnIO 2.2.0)
$sensDir = Join-Path $HOST_DIR "sensors"
if (-not (Test-Path -LiteralPath (Join-Path $sensDir "LibreHardwareMonitorLib.dll"))) {
    $stSens = Join-Path $stageDir "lhm_sensors_v096.zip"
    try {
        $rSens = Resolve-LocalOrDownload -LocalNames @("lhm_sensors_v096.zip") -Url $SENS_URL -DestPath $stSens -ExpectedSha $SENS_SHA
        New-Item -ItemType Directory -Path $sensDir -Force | Out-Null
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        $tmpExt = Join-Path $stageDir "sens_ext"
        [System.IO.Compression.ZipFile]::ExtractToDirectory($stSens, $tmpExt)
        foreach ($sf in (Get-ChildItem -LiteralPath $tmpExt -File)) {
            Copy-Item -LiteralPath $sf.FullName -Destination (Join-Path $sensDir $sf.Name) -Force
        }
        Write-Host "  [OK] Sensor Suhu LHM v0.9.6 ($rSens) terpasang di Host\sensors\" -ForegroundColor Green
    } catch {
        Write-Host "  [WARN] Sensor LHM dilewati ($($_.Exception.Message))" -ForegroundColor Yellow
    }
}
try {
    $scPawn = (sc.exe query PawnIO 2>&1) -join " "
    if ($scPawn -notmatch "RUNNING|STOPPED|PAUSED") {
        $tmpPawn = Join-Path $stageDir "PawnIO_setup.exe"
        $rPawn = Resolve-LocalOrDownload -LocalNames @("PawnIO_setup.exe") -Url $PAWN_URL -DestPath $tmpPawn -ExpectedSha $PAWN_SHA
        if ((Test-Path -LiteralPath $tmpPawn) -and ((Get-Item -LiteralPath $tmpPawn).Length -ge 500000)) {
            $pp = Start-Process -FilePath $tmpPawn -ArgumentList "-install -silent" -WindowStyle Hidden -PassThru
            $null = $pp.WaitForExit(45000)
            try { sc.exe start PawnIO 2>&1 | Out-Null } catch {}
            Write-Host "  [OK] Driver resmi Microsoft-signed PawnIO 2.2.0 ($rPawn) terpasang (Suhu CPU Ryzen/Intel aktif)" -ForegroundColor Green
        }
    } else {
        try { sc.exe start PawnIO 2>&1 | Out-Null } catch {}
    }
} catch {
    Write-Host "  [WARN] PawnIO dilewati ($($_.Exception.Message))" -ForegroundColor Yellow
}
if ($needWd) {
    $r = Resolve-LocalOrDownload -LocalNames @("VMwareWatchdog_v4111.exe","VMwareWatchdog_v4110.exe","VMwareWatchdog.exe") -Url $WD_URL -DestPath $stWd -ExpectedSha $WD_SHA
    Write-Host "  [OK] VMwareWatchdog v4.1.10 ($r, SHA256 valid)" -ForegroundColor Green
} else {
    Write-Host "  [OK] VMwareWatchdog sudah v4.1.10" -ForegroundColor Green
}
if ($needVm) {
    $r = Resolve-LocalOrDownload -LocalNames @("VMQueueAgent_v3913.exe","VMQueueAgent.exe") -Url $VM_URL -DestPath $stVm -ExpectedSha $VM_SHA
    Write-Host "  [OK] VMQueueAgent v3.9.13 ($r, SHA256 valid)" -ForegroundColor Green
} else {
    Write-Host "  [OK] VMQueueAgent sudah v3.9.13" -ForegroundColor Green
}

# File pendukung VM & Script Open VM v8.7 / PB Update v3.1 / Recovery v1.0 (script selalu utamakan versi terbaru online!)
$helpers = @(
    @{ Names = @("install_autostart.bat");          Url = "$HELPER_BASE/install_autostart.bat";   Dest = (Join-Path $VM_DIR "install_autostart.bat");              Online = $false },
    @{ Names = @("1_KLIK_INSTALL_VM.bat");          Url = "$HELPER_BASE/1_KLIK_INSTALL_VM.bat";   Dest = (Join-Path $BOT_ROOT "1_KLIK_INSTALL_VM.bat");            Online = $false },
    @{ Names = @("Install_VMwareBot.mcr");          Url = "$HELPER_BASE/Install_VMwareBot.mcr";   Dest = (Join-Path $BOT_ROOT "Install_VMwareBot.mcr");            Online = $false },
    @{ Names = @("auto_install_vms.ps1");           Url = "https://raw.githubusercontent.com/densus23m-tech/neodygi/1c8206968f02a83e5173479b7f535fad39e09be5/locked-v404/auto_install_vms.ps1";    Dest = (Join-Path $HOST_DIR "auto_install_vms.ps1");             Online = $true  },
    @{ Names = @("TEST_OPEN_VM_V8.ps1");            Url = $OPEN_URL;                              Dest = (Join-Path $HOST_DIR "OPEN_VM_V85.ps1");                  Online = $true  },
    @{ Names = @("TEST_OPEN_VM_V8.ps1");            Url = $OPEN_URL;                              Dest = (Join-Path $HOST_DIR "stage2_open_vm_v83_731b80e.ps1");   Online = $true  },
    @{ Names = @("TEST_PB_UPDATE_DAN_OPEN_VM.ps1"); Url = $PB_URL;                                Dest = (Join-Path $HOST_DIR "PB_UPDATE_OPEN_V31.ps1");           Online = $true  },
    @{ Names = @("TEST_RECOVERY_VM_V1.ps1");        Url = $RECOV_URL;                             Dest = (Join-Path $HOST_DIR "RECOVERY_VM_V1.ps1");               Online = $true  },
    @{ Names = @("FORCE_STOP_CLEAN_VMS.ps1");       Url = "https://raw.githubusercontent.com/densus23m-tech/neodygi/9dac367d72021a36b145c0cca09207254899d82e/locked-v404/FORCE_STOP_CLEAN_VMS.ps1"; Dest = (Join-Path $HOST_DIR "FORCE_STOP_CLEAN_VMS.ps1"); Online = $true },
    @{ Names = @("BACKUP_PC_SNAPSHOT.ps1");         Url = "https://raw.githubusercontent.com/densus23m-tech/neodygi/f7676c9fe4e05d3c7ac71b1a76259fb90cd92380/locked-v404/BACKUP_PC_SNAPSHOT.ps1";  Dest = (Join-Path $HOST_DIR "BACKUP_PC_SNAPSHOT.ps1");   Online = $true }
)
foreach ($h in $helpers) {
    if ($h.Online) {
        $null = Resolve-LocalOrDownload -LocalNames $h.Names -Url $h.Url -DestPath $h.Dest -PreferOnline
    } else {
        $null = Resolve-LocalOrDownload -LocalNames $h.Names -Url $h.Url -DestPath $h.Dest
    }
}
Write-Host "  [OK] Helper VM + Open VM v8.7 + PB Update v3.1 + Recovery Crash v1.0 + Force Stop + Backup Smart Workstation v2.1 tersimpan lokal." -ForegroundColor Green

# Kumpulkan folder Desktop yang terlihat oleh operator (termasuk user pemilik explorer.exe jika jalan sebagai Administrator)
$desktopTargets = New-Object 'System.Collections.Generic.List[string]'
$seenDeskSet = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
try {
    foreach ($exp in @(Get-CimInstance Win32_Process -Filter "Name='explorer.exe'" -EA SilentlyContinue)) {
        $own = Invoke-CimMethod -InputObject $exp -MethodName GetOwner -EA SilentlyContinue
        if ($own -and $own.User) {
            $ed = Join-Path (Join-Path "C:\Users" ([string]$own.User)) "Desktop"
            if ((Test-Path -LiteralPath $ed) -and $seenDeskSet.Add($ed)) { $desktopTargets.Add($ed) }
        }
    }
} catch {}
$deskDir = [Environment]::GetFolderPath("Desktop")
if ($deskDir -and (Test-Path -LiteralPath $deskDir) -and $seenDeskSet.Add($deskDir)) { $desktopTargets.Add($deskDir) }

# Buat tombol klik langsung di Host (Documents\VMwareBot & Desktop): MATIKAN_SEMUA_VM_BERSIH.bat + BACKUP_PC_1KLIK.bat
try {
    $forceStopPs1 = Join-Path $HOST_DIR "FORCE_STOP_CLEAN_VMS.ps1"
    $stopBatBody = @"
@echo off
title MATIKAN SEMUA VM PAKSA + CLEAR LOCK/BUSY (ANTI ERROR)
net session >nul 2>&1
if %errorLevel% neq 0 (
    powershell -NoProfile -Command "Start-Process '%~f0' -Verb RunAs"
    exit /b
)
echo ====================================================================
echo   MATIKAN PAKSA SEMUA VM + CLEAR LOCK / BUSY / PAUSE (TANPA MT)
echo ====================================================================
powershell -NoProfile -ExecutionPolicy Bypass -File "$forceStopPs1" -NoShortcut
echo.
pause
"@
    $utf8NoBomBat = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText((Join-Path $BOT_ROOT "MATIKAN_SEMUA_VM_BERSIH.bat"), $stopBatBody, $utf8NoBomBat)
    foreach ($dd in $desktopTargets) {
        [System.IO.File]::WriteAllText((Join-Path $dd "MATIKAN_SEMUA_VM_BERSIH.bat"), $stopBatBody, $utf8NoBomBat)
    }

    $backupPs1 = Join-Path $HOST_DIR "BACKUP_PC_SNAPSHOT.ps1"
    $backupBatBody = @"
@echo off
title 1-KLIK BACKUP PC (VM NYALA / MATI -> DASHBOARD + NOTICE)
net session >nul 2>&1
if %errorLevel% neq 0 (
    powershell -NoProfile -Command "Start-Process '%~f0' -Verb RunAs"
    exit /b
)
echo ============================================================================
echo   1-KLIK BACKUP PC (OTOMATIS VM NYALA ^& MATI -^> DASHBOARD + POPUP NOTICE)
echo ============================================================================
powershell -NoProfile -ExecutionPolicy Bypass -Command "[Net.ServicePointManager]::SecurityProtocol=[Net.SecurityProtocolType]::Tls12; `$dst='$backupPs1'; `$tmp=Join-Path ([System.IO.Path]::GetFullPath(`$env:TEMP)) 'PB_BAK_1KLIK.ps1'; try { `$u=('$HubBaseHttp/install/raw/backup?t=' + ([DateTimeOffset]::UtcNow.ToUnixTimeSeconds())); Invoke-WebRequest -Uri `$u -OutFile `$tmp -UseBasicParsing -TimeoutSec 12; if ((Get-Item -LiteralPath `$tmp).Length -gt 2000) { `$dDir=Split-Path -Parent `$dst; if (`$dDir -and -not (Test-Path -LiteralPath `$dDir)) { New-Item -ItemType Directory -Path `$dDir -Force | Out-Null }; Copy-Item -LiteralPath `$tmp -Destination `$dst -Force -EA SilentlyContinue; `$run=`$tmp } else { `$run=`$dst } } catch { `$run=`$dst }; if (Test-Path -LiteralPath `$run) { & `$run -Note '1-Klik Backup Desktop' -HubHttpUrl '$HubBaseHttp' -ShowNotice } else { Write-Host '[ERROR] File backup tidak ditemukan dan tidak ada koneksi server!' -ForegroundColor Red }; try { if ([System.IO.File]::Exists(`$tmp)) { [System.IO.File]::Delete(`$tmp) } } catch {}"
echo.
pause
"@
    [System.IO.File]::WriteAllText((Join-Path $BOT_ROOT "BACKUP_PC_1KLIK.bat"), $backupBatBody, $utf8NoBomBat)
    foreach ($dd in $desktopTargets) {
        [System.IO.File]::WriteAllText((Join-Path $dd "BACKUP_PC_1KLIK.bat"), $backupBatBody, $utf8NoBomBat)
    }
    Write-Host "  [OK] Tools Desktop terpasang: 'BACKUP_PC_1KLIK.bat' & 'MATIKAN_SEMUA_VM_BERSIH.bat' (Desktop & Documents\VMwareBot)." -ForegroundColor Green
} catch {}

# === [3/6] Hentikan Host/Watchdog lama & Pasang Binary Baru (0% sentuh VM) ===
Write-Host "[3/6] Memasang binary terbaru ke Documents\VMwareBot (0% restart VM)..." -ForegroundColor Yellow
foreach ($tn in @("VMwareWatchdog", "PB_HostSheetBridge_Guard")) {
    try { Stop-ScheduledTask -TaskName $tn -ErrorAction SilentlyContinue } catch {}
}
Stop-Process -Name VMwareWatchdog, HostSheetBridge -Force -ErrorAction SilentlyContinue
for ($w = 0; $w -lt 16; $w++) {
    Start-Sleep -Milliseconds 350
    $left = Get-Process -Name VMwareWatchdog, HostSheetBridge -ErrorAction SilentlyContinue
    if (-not $left) { break }
    $left | Stop-Process -Force -ErrorAction SilentlyContinue
}

if ($needHost) { Copy-Item -LiteralPath $stHost -Destination $HOST_EXE -Force }
if ($needWd)   { Copy-Item -LiteralPath $stWd   -Destination $WD_EXE   -Force }
if ($needVm)   { Copy-Item -LiteralPath $stVm   -Destination $VM_EXE   -Force }
Safe-DeleteDir $stageDir
Safe-DeleteDir (Join-Path $BOT_ROOT "_tmp_dl")

# Ganti Watchdog legacy 1 Des jika masih ada di Documents\VMwareWatchdog
if ((Test-Path $LEG_EXE) -and ((Get-LocalSha $LEG_EXE) -ne $WD_SHA)) {
    try {
        if (-not (Test-Path "$LEG_EXE.old_bak")) { Copy-Item $LEG_EXE "$LEG_EXE.old_bak" -Force -EA SilentlyContinue }
        Copy-Item -Path $WD_EXE -Destination $LEG_EXE -Force
        Write-Host "  [OK] Legacy Watchdog diganti ke v4.1.10." -ForegroundColor Green
    } catch {}
}
if ((Test-Path $ALT_WD) -and ((Get-LocalSha $ALT_WD) -ne $WD_SHA)) {
    try { Copy-Item -Path $WD_EXE -Destination $ALT_WD -Force } catch {}
}

# === [4/6] Buat / Perbarui config.ini (Host & VM) ===
Write-Host "[4/6] Menulis konfigurasi Host & VM (Live Hub Permanen: pb.kasirdygi.xyz)..." -ForegroundColor Yellow

# Deteksi folder Virtual Machines otomatis untuk PC Baru (dukung plural & singular 'Virtual Machine')
$vmFolderCandidates = @(
    (Join-Path $DOCS_DIR "Virtual Machines"),
    (Join-Path $DOCS_DIR "Virtual Machine"),
    "D:\Virtual Machines",
    "D:\Virtual Machine",
    "C:\Virtual Machines",
    "E:\Virtual Machines",
    "D:\VM",
    "E:\VM"
)
$scanFolder = ""
foreach ($cand in $vmFolderCandidates) {
    if (Test-Path -LiteralPath $cand) {
        $hasVmx = Get-ChildItem -LiteralPath $cand -Recurse -Depth 2 -Filter "*.vmx" -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($hasVmx) { $scanFolder = $cand; break }
    }
}
if (-not $scanFolder) {
    foreach ($cand in $vmFolderCandidates) {
        if (Test-Path -LiteralPath $cand) { $scanFolder = $cand; break }
    }
}
if (-not $scanFolder) { $scanFolder = "D:\Virtual Machines" }
$vmrunDetected = "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe"
if (-not (Test-Path $vmrunDetected) -and (Test-Path "C:\Program Files\VMware\VMware Workstation\vmrun.exe")) {
    $vmrunDetected = "C:\Program Files\VMware\VMware Workstation\vmrun.exe"
}

if ($isFreshPc) {
    $hostCfg = @"
[General]
WebAppUrl=https://script.google.com/macros/s/AKfycbz9ZymCvPVv3c1xmfip7qK0oCBzdEkHK0GiwXfgRNh8Mlr5A5nIAW4h_9S_Q70iVKdn/exec
SecretToken=50f189b187faec6ad5981c2f7f3bcd86
HubWsUrl=$HubWsUrl
HubTelemetrySec=$HubTelemetrySec
QueueDir=auto
PollIntervalMs=1500
ForceBatchSize=3
DefaultBatchSize=3
RequestTimeoutMs=30000
RetryBackoffMs=15000
LogMaxBytes=1048576
AutoResolveVmxDisplayName=true
PcName=$PcName
Stage=V2
RefillFrom=
RemoteConfigEnabled=true
AutoUpdateLocked=true
UpdateSource=
UpdateCheckMinutes=0

[Monitoring]
Enabled=true
HeartbeatMinutes=1
SampleSeconds=60
NoRotationMinutes=0
AlertCooldownMinutes=30
PongTimeoutMinutes=0
ScanFolders=$scanFolder

[VmLifecycle]
VmrunPath=$vmrunDetected
AutoStartOnBoot=false
SmartBootAutoStart=false
BootDetectMaxSeconds=180
AutoStartDelaySec=20
StaggerDelaySec=45
StartWaveSize=9
StartWaveDelaySec=45
AutoHealStuckEnabled=false
StartMode=gui
MaintenanceShutdownEnabled=false
MaintenanceDay=Tuesday
MaintenanceShutdownTime=05:00
MaintenanceEndTime=10:00
PbLauncherPath=C:\Zepetto\Z-Launcher(ID)\ZLauncher.exe
AutoCheckPbUpdateMinutes=0
"@
    Set-Content -Path $CFG_PATH -Value $hostCfg -Encoding UTF8
} else {
    $rawLines = Get-Content -Path $CFG_PATH -Encoding UTF8
    $list = New-Object 'System.Collections.Generic.List[string]'
    foreach ($l in $rawLines) { $list.Add([string]$l) }
    Upsert-IniKey $list "General" "HubWsUrl" $HubWsUrl
    Upsert-IniKey $list "General" "HubTelemetrySec" ([string]$HubTelemetrySec)
    Upsert-IniKey $list "General" "AutoUpdateLocked" "true"
    Upsert-IniKey $list "General" "UpdateCheckMinutes" "0"
    Upsert-IniKey $list "General" "UpdateSource" ""
    if (-not [string]::IsNullOrWhiteSpace($PcName)) {
        Upsert-IniKey $list "General" "PcName" $PcName
    }
    Set-Content -Path $CFG_PATH -Value $list -Encoding UTF8
    foreach ($l in $list) {
        if ($l -match '^\s*(PcName|PCName|HostName|HostLabel)\s*=\s*(.+)$') { $PcName = $Matches[2].Trim(); break }
    }
}
if ([string]::IsNullOrWhiteSpace($PcName)) { $PcName = $env:COMPUTERNAME }

# Daftarkan Sidik Jari Hardware Permanen ("KTP Fisik PC") ke Hub agar tahan instal ulang 100%!
if (-not $Offline -and $localHwFp -and ($localHwFp.fpHash -or $localHwFp.lanMac -or $localHwFp.biosUuid)) {
    try {
        $regBody = @{
            action     = "register"
            pcName     = $PcName
            biosUuid   = $localHwFp.biosUuid
            moboSerial = $localHwFp.moboSerial
            lanMac     = $localHwFp.lanMac
            ssdSerial  = $localHwFp.ssdSerial
            fpHash     = $localHwFp.fpHash
        } | ConvertTo-Json -Compress
        $regResp = Invoke-RestMethod -Uri "$HubBaseHttp/api/agent/identify" -Method Post -Headers @{ "x-hub-secret" = $HUB_SECRET_DEF } -ContentType "application/json; charset=utf-8" -Body $regBody -TimeoutSec 10
        if ($regResp -and $regResp.ok) {
            Write-Host "  [KTP FISIK]  : Sidik jari hardware '$PcName' terekam di Hub (MAC=$($localHwFp.lanMac) | anti-duplikat pasca instal ulang)." -ForegroundColor Green
        }
    } catch {}
} elseif ($Offline) {
    Write-Host "  [OFFLINE]    : Registrasi KTP Fisik & koneksi Live Hub akan aktif otomatis begitu PC dapat internet." -ForegroundColor DarkGray
}

# Baca WebAppUrl & SecretToken dari config.ini lalu bersihkan antrean sisa FORCE_UPDATE_NOW (Anti-Downgrade!)
$webAppUrl = ""; $secretToken = ""
foreach ($l in (Get-Content -Path $CFG_PATH -Encoding UTF8 -ErrorAction SilentlyContinue)) {
    if ($l -match '^\s*WebAppUrl\s*=\s*(.+)$')   { $webAppUrl   = $Matches[1].Trim() }
    if ($l -match '^\s*SecretToken\s*=\s*(.+)$') { $secretToken = $Matches[1].Trim() }
}
Safe-DeleteFile ($HOST_EXE + ".new")
foreach ($sb in (Get-ChildItem -Path $HOST_DIR -Filter "selfswap*.bat" -ErrorAction SilentlyContinue)) { Safe-DeleteFile $sb.FullName }

if (-not $Offline -and -not [string]::IsNullOrWhiteSpace($webAppUrl) -and -not [string]::IsNullOrWhiteSpace($secretToken) -and -not [string]::IsNullOrWhiteSpace($PcName)) {
    $drainedForce = 0
    $requeuedCmds = @()
    for ($pIdx = 1; $pIdx -le 8; $pIdx++) {
        try {
            $pollBody = (@{ token = $secretToken; action = "poll_cmd"; pcName = $PcName } | ConvertTo-Json -Compress)
            $pollResp = Invoke-RestMethod -Uri $webAppUrl -Method Post -ContentType "application/json" -Body $pollBody -TimeoutSec 12
            if (-not $pollResp -or -not $pollResp.hasCmd -or -not $pollResp.cmd) { break }
            $cType = ([string]$pollResp.cmd.type).Trim().ToUpperInvariant()
            if ($cType -eq "FORCE_UPDATE_NOW") {
                $drainedForce++
                Write-Host "  [ANTI-DOWNGRADE] Membuang perintah sisa FORCE_UPDATE_NOW (#$drainedForce) untuk '$PcName' agar Host v4.1.25 tidak ter-downgrade!" -ForegroundColor Yellow
            } else {
                $requeuedCmds += $pollResp.cmd
                break
            }
        } catch { break }
    }
    foreach ($rc in $requeuedCmds) {
        try {
            $rqBody = (@{ token = $secretToken; action = "send_fast_cmd"; pcName = $PcName; cmd = $rc } | ConvertTo-Json -Depth 10 -Compress)
            $null = Invoke-RestMethod -Uri $webAppUrl -Method Post -ContentType "application/json" -Body $rqBody -TimeoutSec 12
        } catch {}
    }
    if ($drainedForce -gt 0) {
        Write-Host "  [OK] $drainedForce perintah sisa FORCE_UPDATE_NOW dibersihkan -> Host v4.1.25 100% aman!" -ForegroundColor Green
    }
}

if (-not (Test-Path $VM_CFG)) {
    $vmCfg = @"
[General]
IdpwPath=C:\ID\idpw.txt
QuickChangePath=C:\ID\QuickChange.txt
QueueDir=auto
PopupTitle=Message
BatchSize=3
PollIntervalMs=2000
ResponsePollMs=1000
ResponseTimeoutMs=60000
ErrorRetryMs=15000
EmptyStockRetryMs=60000
DelayAfterOkBeforeResumeMs=1200
ResumeKey=F3
FocusMacroBeforeResume=true
MacroWindowTitle=Macro Recorder
ArchiveLastIdpw=true
CleanQuickChange=true
"@
    Set-Content -Path $VM_CFG -Value $vmCfg -Encoding UTF8
}
Write-Host "  [OK] config.ini siap (PC='$PcName', ScanFolders='$scanFolder')." -ForegroundColor Green

# === [5/6] Pasang Scheduled Task Admin Zero-Flash & Nyalakan Host + Watchdog ===
Write-Host "[5/6] Memasang Scheduled Task Admin Zero-Flash & menyalakan Host + Watchdog..." -ForegroundColor Yellow
$curUser   = "$env:USERDOMAIN\$env:USERNAME"
$principal = New-ScheduledTaskPrincipal -UserId $curUser -LogonType Interactive -RunLevel Highest
$settings  = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable -ExecutionTimeLimit (New-TimeSpan -Seconds 0) -MultipleInstances IgnoreNew

$tLogon    = New-ScheduledTaskTrigger -AtLogOn -User $curUser
$tRepeat   = New-ScheduledTaskTrigger -Once -At (Get-Date).AddMinutes(1) -RepetitionInterval (New-TimeSpan -Minutes 5) -RepetitionDuration (New-TimeSpan -Days 3650)

$wdAction  = New-ScheduledTaskAction -Execute $WD_EXE -WorkingDirectory $WD_DIR
Register-ScheduledTask -TaskName "VMwareWatchdog" -Action $wdAction -Trigger @($tLogon, $tRepeat) -Principal $principal -Settings $settings -Force | Out-Null

# Jalankan HostSheetBridge.exe langsung (winexe + Mutex) -> 0% jendela biru kedip tiap 5 menit!
foreach ($oldFile in @((Join-Path $HOST_DIR "host_guard.ps1"), (Join-Path $HOST_DIR "keepalive_host.vbs"))) {
    Safe-DeleteFile $oldFile
}
$hAction = New-ScheduledTaskAction -Execute $HOST_EXE -Argument "--noupdate" -WorkingDirectory $HOST_DIR
Register-ScheduledTask -TaskName "PB_HostSheetBridge_Guard" -Action $hAction -Trigger @($tLogon, $tRepeat) -Principal $principal -Settings $settings -Force | Out-Null

# Bersihkan shortcut Startup non-Admin lama agar tidak bentrok UIPI pasca-reboot
$startupDir = "$env:APPDATA\Microsoft\Windows\Start Menu\Programs\Startup"
foreach ($lnk in @("PB_HostSheetBridge.lnk", "PB_VMwareWatchdog.lnk")) {
    Safe-DeleteFile (Join-Path $startupDir $lnk)
}

Start-Process -FilePath $HOST_EXE -ArgumentList "--noupdate" -WorkingDirectory $HOST_DIR
Start-Process -FilePath $WD_EXE -WorkingDirectory $WD_DIR
Start-Sleep -Seconds 3

$hp    = Get-Process -Name HostSheetBridge -ErrorAction SilentlyContinue | Select-Object -First 1
$wp    = Get-Process -Name VMwareWatchdog  -ErrorAction SilentlyContinue | Select-Object -First 1
$vmCnt = @(Get-Process -Name vmware-vmx    -ErrorAction SilentlyContinue).Count
$vmwVer = "?"
foreach ($vp in @("C:\Program Files (x86)\VMware\VMware Workstation\vmware.exe", "C:\Program Files\VMware\VMware Workstation\vmware.exe")) {
    if (Test-Path $vp) { $vmwVer = (Get-Item $vp).VersionInfo.ProductVersion; break }
}

if (-not $SkipAutoBoot) {
    Write-Host "  [AUTO-BOOT] Memasang Scheduled Task PB_AutoBoot_PbOpenVm_V85 (HANYA jalan jika PC habis restart CPU Up Time < 2 menit & 0 VM nyala)..." -ForegroundColor Cyan
    $abScript = Join-Path $HOST_DIR "autoboot_pb_open_vm_v85.ps1"
    $escPbLocal = (Join-Path $HOST_DIR "PB_UPDATE_OPEN_V31.ps1").Replace("'", "''")
    $escAbLog   = (Join-Path $HOST_DIR "test_full_mt_reboot.log").Replace("'", "''")
    $escF       = $Folders.Replace("'", "''")
    $abCode = @"
`$ErrorActionPreference = 'Continue'
`$host.UI.RawUI.WindowTitle = 'AUTO-BOOT PASCA-RESTART (<2 MNT) -> Z-LAUNCHER v2.2 -> OPEN VM v8.5'
function LogAB([string]`$m, [ConsoleColor]`$c = [ConsoleColor]::Cyan) {
    `$line = "[`$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')] [AUTO-BOOT] `$m"
    Write-Host `$line -ForegroundColor `$c
    try { Add-Content -Path '$escAbLog' -Value `$line -Encoding UTF8 } catch {}
}
if (-not ('PbUptimeNative' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class PbUptimeNative {
    [DllImport("kernel32.dll")]
    public static extern ulong GetTickCount64();
}
'@
}
`$bootUptimeSec = [int][Math]::Floor(([PbUptimeNative]::GetTickCount64()) / 1000.0)
if (`$bootUptimeSec -ge 120) {
    LogAB "[STOP AMAN - ATURAN OPEN SEMUA VM] CPU Up Time saat login = `${bootUptimeSec}s (>= 120s / 2 menit). Bukan habis restart -> 0 VM dinyalakan!" Yellow
    exit 0
}
`$vmNow = @(Get-Process -Name 'vmware-vmx' -ErrorAction SilentlyContinue).Count
if (`$vmNow -gt 0) {
    LogAB "[STOP AMAN - ATURAN OPEN SEMUA VM] Sudah ada `$vmNow VM menyala -> 0 VM disentuh!" Yellow
    exit 0
}
LogAB "[LOLOS SYARAT #1] PC habis restart (CPU Up Time = `${bootUptimeSec}s < 120s, 0 VM nyala). Menunggu 35s stabilisasi desktop..." Green
Start-Sleep -Seconds 35
`$netOk = `$false
for (`$n = 1; `$n -le 30; `$n++) {
    try {
        `$tcp = New-Object System.Net.Sockets.TcpClient
        `$ar = `$tcp.BeginConnect('raw.githubusercontent.com', 443, `$null, `$null)
        if (`$ar.AsyncWaitHandle.WaitOne(2500, `$false) -and `$tcp.Connected) { `$tcp.Close(); `$netOk = `$true; break }
        `$tcp.Close()
    } catch {}
    Start-Sleep -Seconds 3
}
`$runArgs = @{
    DelaySec           = 4
    RoomDelaySec       = 18
    StuckTimeoutSec    = 120
    MtRetryIntervalMin = 10
    TriggerReason      = 'AUTO_REBOOT'
    MaxRebootUptimeSec = 120
    InitialUptimeSec   = `$bootUptimeSec
    NoPrompt           = `$true
}
if (-not [string]::IsNullOrWhiteSpace('$escF')) { `$runArgs['Folders'] = '$escF' }
if ($TargetVm -gt 0) { `$runArgs['TargetVm'] = $TargetVm }
& '$escPbLocal' @runArgs
Start-Sleep -Seconds 5
"@
    Set-Content -Path $abScript -Value $abCode -Encoding UTF8
    try { Unregister-ScheduledTask -TaskName "PB_AutoBoot_PbOpenVm_V83" -Confirm:$false -ErrorAction SilentlyContinue } catch {}
    $abAct  = New-ScheduledTaskAction -Execute "powershell.exe" -Argument "-ExecutionPolicy Bypass -File `"$abScript`"" -WorkingDirectory $HOST_DIR
    $abSett = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Hours 4) -MultipleInstances IgnoreNew
    Register-ScheduledTask -TaskName "PB_AutoBoot_PbOpenVm_V85" -Action $abAct -Trigger $tLogon -Principal $principal -Settings $abSett -Force | Out-Null
    Write-Host "  [OK] Auto-Boot Aturan 3 Kondisi terpasang (PB_AutoBoot_PbOpenVm_V85 -> HANYA saat CPU Up Time < 2 menit)." -ForegroundColor Green
}

Write-Host ""
Write-Host "============================================================================" -ForegroundColor Green
Write-Host "  [SELESAI HOST!] PC '$PcName' SUDAH TERPASANG LENGKAP (TARGET: pb.kasirdygi.xyz)!" -ForegroundColor Green
Write-Host "  - HostSheetBridge v4.1.25 : PID=$(if($hp){$hp.Id}else{'NONE'}) | Live Hub: $HubWsUrl (+SSD 100% & Suhu)" -ForegroundColor Green
Write-Host "  - VMwareWatchdog  v4.1.10 : PID=$(if($wp){$wp.Id}else{'NONE'}) (Auto-Return Small Thumbnails)" -ForegroundColor Green
Write-Host "  - VMQueueAgent    v3.9.13 : Siap di $VM_EXE" -ForegroundColor Green
Write-Host "  - Open VM v8.7 & AutoBoot : $(if($SkipAutoBoot){'Skip AutoBoot'}else{'AKTIF (Hanya saat Reboot CPU < 2m / MT PB / Perintah Owner)'})" -ForegroundColor Green
Write-Host "  - VMware Workstation      : $vmwVer | VM Menyala Saat Ini: $vmCnt" -ForegroundColor Cyan
Write-Host "============================================================================" -ForegroundColor Green

# === [6/6] Langkah Lanjutan All-in-One: Auto Open VM jika Mati -> Install VMQueueAgent v3.9.13 -> Verifikasi & Bersih ===
$doOpenVm = [bool]$OpenVm
$doInstallVms = [bool]$InstallVms

if ($FullAuto) {
    $doInstallVms = $true
    if ($vmCnt -lt 6) {
        $doOpenVm = $true
    }
} elseif ($doInstallVms -and $vmCnt -eq 0) {
    # Jika minta -InstallVms tapi VM masih mati (0 VM), otomatis nyalakan dulu via Open VM v8.7!
    Write-Host "  [AUTO-START VM] Terdeteksi 0 VM menyala -> otomatis jalankan Open VM v8.7 dulu sebelum install VM..." -ForegroundColor Cyan
    $doOpenVm = $true
}

if (-not $NoInteractive -and -not $HostOnly -and -not $RunBackup -and -not $FullAuto -and -not $doOpenVm -and -not $doInstallVms) {
    Write-Host ""
    if ($vmCnt -eq 0) {
        Write-Host "[LANGKAH LANJUTAN - 0 VM MENYALA] Pilih aksi:" -ForegroundColor Yellow
        Write-Host "  [1] ALL-IN-ONE (Rekomendasi PC Baru): Open VM v8.7 -> otomatis Install VMQueueAgent v3.9.13 ke semua VM!" -ForegroundColor Green
        Write-Host "  [2] Open VM v8.7 SAJA (tanpa install ulang VMQueueAgent di dalam VM)" -ForegroundColor Cyan
        Write-Host "  [N] Selesai dulu (Host + Watchdog + Live Hub sudah aktif)" -ForegroundColor DarkGray
        $ans1 = (Read-Host "Ketik pilihan (1 / 2 / N)").Trim()
        if ($ans1 -match '^(1|[Yy])$') {
            $doOpenVm = $true
            $doInstallVms = $true
        } elseif ($ans1 -eq '2') {
            $doOpenVm = $true
        }
    } else {
        $ans2 = (Read-Host "[OPSIONAL] Terdeteksi $vmCnt VM sedang menyala. Mau langsung install/update VMQueueAgent v3.9.13 ke semua VM sekarang? (Y/N)").Trim()
        if ($ans2 -match '^[Yy]$') { $doInstallVms = $true }
    }
}

if ($doOpenVm) {
    Write-Host ""
    Write-Host "[6A/6] Menjalankan OPEN VM v9.3 (Trigger=OWNER: Pre-Open Tabs -> Small Thumbnails -> BG nogui)..." -ForegroundColor Cyan
    # Jalankan di proses PowerShell terpisah agar 100% bebas bentrok AppDomain/Add-Type jika installer dijalankan berulang di jendela yang sama
    $openPsArgs = @("-NoProfile", "-ExecutionPolicy", "Bypass", "-File", (Join-Path $HOST_DIR "OPEN_VM_V85.ps1"), "-TriggerReason", "OWNER", "-NoPrompt")
    if (-not [string]::IsNullOrWhiteSpace($Folders)) { $openPsArgs += @("-Folders", $Folders) }
    if ($TargetVm -gt 0) { $openPsArgs += @("-TargetVm", [string]$TargetVm) }
    & powershell.exe @openPsArgs
    $vmCnt = @(Get-Process -Name vmware-vmx -ErrorAction SilentlyContinue).Count

    if ($doInstallVms -and $vmCnt -gt 0) {
        Write-Host ""
        Write-Host "[JEDA BOOT VM] Menunggu 45 detik agar seluruh $vmCnt VM selesai masuk desktop Windows sebelum install VMQueueAgent v3.9.13..." -ForegroundColor Yellow
        for ($w = 45; $w -gt 0; $w -= 5) {
            Write-Host "  ... mulai install VM dalam $w detik" -ForegroundColor DarkGray
            Start-Sleep -Seconds ([Math]::Min(5, $w))
        }
    }
}

if ($doInstallVms) {
    $vmCnt = @(Get-Process -Name vmware-vmx -ErrorAction SilentlyContinue).Count
    if ($vmCnt -le 0) {
        Write-Host "[SKIP INSTALL VM] Tidak ada VM menyala (0 VM). Pastikan VM sudah ada di VMware Workstation (My Computer), lalu jalankan ulang." -ForegroundColor Yellow
    } else {
        Write-Host ""
        Write-Host "[6B/6] Memasang VMQueueAgent v3.9.13 ke seluruh $vmCnt VM yang menyala (auto backup & restore macro asli)..." -ForegroundColor Cyan
        $vmInstallArgs = @{ WaitInstallSec = 65 }
        if ($Offline) { $vmInstallArgs["Offline"] = $true }
        $pkgFilesDir = if ($SCRIPT_DIR) { Join-Path $SCRIPT_DIR "files" } else { "" }
        if ($pkgFilesDir -and (Test-Path -LiteralPath $pkgFilesDir)) { $vmInstallArgs["LocalFilesDir"] = $pkgFilesDir }
        & (Join-Path $HOST_DIR "auto_install_vms.ps1") @vmInstallArgs
    }
}

# === [CLEANUP & VERIFIKASI BERSIH AKHIR] ===
Write-Host ""
Write-Host "[CLEANUP] Memeriksa kebersihan akhir & memastikan Host + Watchdog + Macro asli 100% utuh..." -ForegroundColor Cyan
foreach ($sd in @(Get-ChildItem -LiteralPath $BOT_ROOT -Directory -Filter "_stage_*" -ErrorAction SilentlyContinue)) { Safe-DeleteDir $sd.FullName }
Safe-DeleteDir (Join-Path $BOT_ROOT "_tmp_dl")

# Pastikan Documents\_Single X-Code AIO.mcr adalah script asli (>= 50 KB), bukan file installer sementara!
$realMacroChk = Join-Path $DOCS_DIR "_Single X-Code AIO.mcr"
$vaultMacroChk = Join-Path $HOST_DIR "_Single X-Code AIO.mcr.ORIGINAL_SAFE"
if ((Test-Path -LiteralPath $vaultMacroChk) -and ((Get-Item -LiteralPath $vaultMacroChk).Length -ge 50000)) {
    $curLen = if (Test-Path -LiteralPath $realMacroChk) { (Get-Item -LiteralPath $realMacroChk).Length } else { 0 }
    if ($curLen -lt 50000) {
        try {
            Copy-Item -LiteralPath $vaultMacroChk -Destination $realMacroChk -Force
            Write-Host "  [AUTO-FIX] _Single X-Code AIO.mcr asli dipulihkan dari Vault!" -ForegroundColor Green
        } catch {}
    }
}

if (-not (Get-Process -Name HostSheetBridge -ErrorAction SilentlyContinue)) {
    Start-Process -FilePath $HOST_EXE -ArgumentList "--noupdate" -WorkingDirectory $HOST_DIR
    Start-Sleep -Seconds 2
}
if (-not (Get-Process -Name VMwareWatchdog -ErrorAction SilentlyContinue)) {
    Start-Process -FilePath $WD_EXE -WorkingDirectory $WD_DIR
    Start-Sleep -Seconds 1
}

$hpEnd = Get-Process -Name HostSheetBridge -ErrorAction SilentlyContinue | Select-Object -First 1
$wpEnd = Get-Process -Name VMwareWatchdog  -ErrorAction SilentlyContinue | Select-Object -First 1
$vmEnd = @(Get-Process -Name vmware-vmx    -ErrorAction SilentlyContinue).Count

Write-Host "============================================================================" -ForegroundColor Green
Write-Host "  [ALL-IN-ONE SELESAI & BERSIH!] PC '$PcName' SIAP OPERASI!" -ForegroundColor Green
Write-Host "  - HostSheetBridge v4.1.25 : $(if($hpEnd){'HIDUP (PID='+$hpEnd.Id+')'}else{'OFF'}) -> Live di pb.kasirdygi.xyz" -ForegroundColor Green
Write-Host "  - VMwareWatchdog  v4.1.10 : $(if($wpEnd){'HIDUP (PID='+$wpEnd.Id+')'}else{'OFF'})" -ForegroundColor Green
Write-Host "  - VMQueueAgent    v3.9.13 : Siap di $VM_EXE | VM Menyala Sekarang: $vmEnd VM" -ForegroundColor Green
Write-Host "  - Tools 1-Klik di Desktop : BACKUP_PC_1KLIK.bat & MATIKAN_SEMUA_VM_BERSIH.bat" -ForegroundColor Cyan
Write-Host "============================================================================" -ForegroundColor Green

if ($RunBackup) {
    Write-Host ""
    Write-Host "[BACKUP CEPAT] Menjalankan Backup Smart Workstation v2.1 (0% restart VM, tanpa cadangan/master)..." -ForegroundColor Cyan
    $bakRunArgs = @{
        Note       = "Update Host + Backup Cepat"
        HubHttpUrl = $HubBaseHttp
        ShowNotice = $true
    }
    if (-not [string]::IsNullOrWhiteSpace($Folders)) { $bakRunArgs["Folders"] = $Folders }
    & (Join-Path $HOST_DIR "BACKUP_PC_SNAPSHOT.ps1") @bakRunArgs
}


