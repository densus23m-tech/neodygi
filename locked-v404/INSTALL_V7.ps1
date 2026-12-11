param(
    [string]$PcName = "",
    [switch]$SkipVmInstall
)

$ErrorActionPreference = "Continue"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$BASE_URL = "https://raw.githubusercontent.com/densus23m-tech/neodygi/main/locked-v404"
$DOCS_DIR = [Environment]::GetFolderPath("MyDocuments")
$INSTALL_DIR = Join-Path $DOCS_DIR "VMwareBot"
$HOST_DIR = Join-Path $INSTALL_DIR "Host"
$VM_DIR = Join-Path $INSTALL_DIR "VM"
$WD_DIR = Join-Path $INSTALL_DIR "Watchdog"
$QUEUE_DIR = Join-Path $INSTALL_DIR "queue"

Write-Host "================================================================" -ForegroundColor Cyan
Write-Host "  PB BOT INSTALLER v4.0.8-LOCKED (METODE SWAP MACRO + UNLOCK VMRUN)" -ForegroundColor Cyan
Write-Host "  1. Host v4.0.5 (5s Instan, AutoUpdate DIKUNCI, Auto ID = TIDAK)" -ForegroundColor Cyan
Write-Host "  2. Install VMQueueAgent v3.9.4 + Buka vmrun + Fix id_Kelar->idpb" -ForegroundColor Cyan
Write-Host "================================================================" -ForegroundColor Cyan
Write-Host ""

if ([string]::IsNullOrWhiteSpace($PcName)) {
    $defName = $env:COMPUTERNAME
    $inp = Read-Host "Masukkan Nama PC sesuai Google Remote (Tekan ENTER untuk pakai '$defName')"
    if ([string]::IsNullOrWhiteSpace($inp)) { $PcName = $defName } else { $PcName = $inp.Trim() }
}
Write-Host "[INFO] Nama PC terdaftar : $PcName" -ForegroundColor Green
Write-Host "[INFO] Folder Install    : $INSTALL_DIR" -ForegroundColor Green

# Hentikan HostSheetBridge lama (termasuk jika sebelumnya terinstall di C:\VMwareBot)
Get-Process -Name "HostSheetBridge" -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
Start-Sleep -Seconds 1

# Siapkan folder di Documents\VMwareBot (agar terbaca Z:\Documents\VMwareBot dari dalam semua VM!)
foreach ($d in @($INSTALL_DIR, $HOST_DIR, $VM_DIR, $WD_DIR, $QUEUE_DIR, "$QUEUE_DIR\requests", "$QUEUE_DIR\responses", "$QUEUE_DIR\pongs", "$QUEUE_DIR\dc_events", "$QUEUE_DIR\vm_anomalies", "$QUEUE_DIR\mt_signals")) {
    New-Item -ItemType Directory -Path $d -Force | Out-Null
}

$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
function Fetch-File($remoteName, $destPath) {
    $localFile = if ($scriptDir) { Join-Path $scriptDir $remoteName } else { "" }
    if ($localFile -and (Test-Path $localFile)) {
        Copy-Item $localFile $destPath -Force
        Write-Host "  [LOCAL] $remoteName" -ForegroundColor Green
    } else {
        Write-Host "  [DOWNLOAD] $remoteName..." -ForegroundColor Yellow
        Invoke-WebRequest -Uri "$BASE_URL/$remoteName" -OutFile $destPath -UseBasicParsing -TimeoutSec 60
        Write-Host "  [OK] $remoteName" -ForegroundColor Green
    }
}

Fetch-File "HostSheetBridge_v408.exe" (Join-Path $HOST_DIR "HostSheetBridge.exe")
Fetch-File "VMQueueAgent_v394.exe" (Join-Path $VM_DIR "VMQueueAgent.exe")
Fetch-File "VMwareWatchdog.exe" (Join-Path $WD_DIR "VMwareWatchdog.exe")
Fetch-File "install_autostart.bat" (Join-Path $VM_DIR "install_autostart.bat")
Fetch-File "1_KLIK_INSTALL_VM.bat" (Join-Path $INSTALL_DIR "1_KLIK_INSTALL_VM.bat")
Fetch-File "Install_VMwareBot.mcr" (Join-Path $INSTALL_DIR "Install_VMwareBot.mcr")
Fetch-File "auto_install_vms.ps1" (Join-Path $HOST_DIR "auto_install_vms.ps1")

# Tulis config.ini Host (VERSI DIKUNCI, 5s INSTAN, 60s HEARTBEAT, Auto ID = TIDAK)
$hostCfg = @"
[General]
WebAppUrl=https://script.google.com/macros/s/AKfycbz9ZymCvPVv3c1xmfip7qK0oCBzdEkHK0GiwXfgRNh8Mlr5A5nIAW4h_9S_Q70iVKdn/exec
SecretToken=50f189b187faec6ad5981c2f7f3bcd86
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
ScanFolders=D:\Virtual Machines

[VmLifecycle]
VmrunPath=C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe
AutoStartOnBoot=true
SmartBootAutoStart=true
BootDetectMaxSeconds=180
AutoStartDelaySec=20
StaggerDelaySec=45
StartWaveSize=9
StartWaveDelaySec=45
AutoHealStuckEnabled=false
StartMode=gui
MaintenanceShutdownEnabled=true
MaintenanceDay=Tuesday
MaintenanceShutdownTime=05:00
MaintenanceEndTime=10:00
PbLauncherPath=C:\Zepetto\Z-Launcher(ID)\ZLauncher.exe
AutoCheckPbUpdateMinutes=0
"@
Set-Content -Path (Join-Path $HOST_DIR "config.ini") -Value $hostCfg -Encoding UTF8

# Tulis config.ini VM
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
Set-Content -Path (Join-Path $VM_DIR "config.ini") -Value $vmCfg -Encoding UTF8

# Pasang Startup Windows untuk HostSheetBridge
$startupDir = [Environment]::GetFolderPath("Startup")
$wsh = New-Object -ComObject WScript.Shell
$lnk = $wsh.CreateShortcut((Join-Path $startupDir "PB_HostSheetBridge.lnk"))
$lnk.TargetPath = Join-Path $HOST_DIR "HostSheetBridge.exe"
$lnk.WorkingDirectory = $HOST_DIR
$lnk.Arguments = "--noupdate"
$lnk.Save()
Write-Host "[OK] Auto-start Windows dipasang." -ForegroundColor Green

# Jalankan HostSheetBridge v4.0.8-LOCKED
Start-Process -FilePath (Join-Path $HOST_DIR "HostSheetBridge.exe") -ArgumentList "--noupdate" -WorkingDirectory $HOST_DIR
Write-Host "[OK] HostSheetBridge v4.0.8-LOCKED (Instan 5s) berjalan untuk '$PcName'!" -ForegroundColor Green

# Jalankan metode lama yang sudah TERBUKTI 100% berhasil (auto_install_vms.ps1 -> swap makro sementara)
if (-not $SkipVmInstall) {
    Write-Host ""
    Write-Host "[VM INSTALL] Menjalankan auto_install_vms.ps1 (Swap Makro Sementara + Unlock vmrun + Fix idpb)..." -ForegroundColor Cyan
    & (Join-Path $HOST_DIR "auto_install_vms.ps1") -WaitInstallSec 65
}



