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

Write-Host "========================================================================" -ForegroundColor Cyan
Write-Host "  PB BOT INSTALLER v4.1.0-LOCKED (ANTI-DOUBLE + ANTI-MATI + MT 3-LAPIS)" -ForegroundColor Cyan
Write-Host "  1. Host v4.1.0 (MachineGuid, 5s Instan, AutoUpdate DIKUNCI, AutoID=NO)" -ForegroundColor Cyan
Write-Host "  2. Defender Exclusion + Auto-Restart Guard tiap 5 menit" -ForegroundColor Cyan
Write-Host "  3. VM v3.9.6 (Unlock vmrun + Clipboard 2-Arah + Anti-Empty IDPW)" -ForegroundColor Cyan
Write-Host "========================================================================" -ForegroundColor Cyan
Write-Host ""

if ([string]::IsNullOrWhiteSpace($PcName)) {
    $defName = $env:COMPUTERNAME
    $inp = Read-Host "Masukkan Nama PC sesuai Google Remote (Tekan ENTER untuk pakai '$defName')"
    if ([string]::IsNullOrWhiteSpace($inp)) { $PcName = $defName } else { $PcName = $inp.Trim() }
}
Write-Host "[INFO] Nama PC terdaftar : $PcName" -ForegroundColor Green
Write-Host "[INFO] Folder Install    : $INSTALL_DIR" -ForegroundColor Green

try { Add-MpPreference -ExclusionPath $INSTALL_DIR -ErrorAction Stop; Write-Host "[OK] Windows Defender Exclusion dipasang." -ForegroundColor Green } catch {}

Get-Process -Name "HostSheetBridge" -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
Start-Sleep -Seconds 1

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

Fetch-File "HostSheetBridge_v4111.exe" (Join-Path $HOST_DIR "HostSheetBridge.exe")
Fetch-File "VMQueueAgent_v3910.exe" (Join-Path $VM_DIR "VMQueueAgent.exe")
Fetch-File "VMwareWatchdog_v418.exe" (Join-Path $WD_DIR "VMwareWatchdog.exe")
Fetch-File "install_autostart.bat" (Join-Path $VM_DIR "install_autostart.bat")
Fetch-File "1_KLIK_INSTALL_VM.bat" (Join-Path $INSTALL_DIR "1_KLIK_INSTALL_VM.bat")
Fetch-File "Install_VMwareBot.mcr" (Join-Path $INSTALL_DIR "Install_VMwareBot.mcr")
Fetch-File "auto_install_vms.ps1" (Join-Path $HOST_DIR "auto_install_vms.ps1")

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
UpdateSource=https://raw.githubusercontent.com/densus23m-tech/neodygi/main/manifest_locked.ini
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

$startupDir = [Environment]::GetFolderPath("Startup")
$wsh = New-Object -ComObject WScript.Shell
$lnk = $wsh.CreateShortcut((Join-Path $startupDir "PB_HostSheetBridge.lnk"))
$lnk.TargetPath = Join-Path $HOST_DIR "HostSheetBridge.exe"
$lnk.WorkingDirectory = $HOST_DIR
$lnk.Arguments = "--noupdate"
$lnk.Save()

$wdExe = Join-Path $WD_DIR "VMwareWatchdog.exe"
if (Test-Path $wdExe) {
    $lnkWd = $wsh.CreateShortcut((Join-Path $startupDir "PB_VMwareWatchdog.lnk"))
    $lnkWd.TargetPath = $wdExe
    $lnkWd.WorkingDirectory = $WD_DIR
    $lnkWd.Save()
}

$guardBat = Join-Path $HOST_DIR "keepalive_host.vbs"
$hostExe = Join-Path $HOST_DIR "HostSheetBridge.exe"
$vbsTxt = @"
Set wmi = GetObject("winmgmts://./root/cimv2")
Set sh = CreateObject("WScript.Shell")
Set procs = wmi.ExecQuery("Select * from Win32_Process Where Name = 'HostSheetBridge.exe'")
If procs.Count = 0 Then
  sh.CurrentDirectory = "$HOST_DIR"
  sh.Run """$hostExe"" --noupdate", 1, False
End If
Set wdProcs = wmi.ExecQuery("Select * from Win32_Process Where Name = 'VMwareWatchdog.exe'")
If wdProcs.Count = 0 Then
  sh.CurrentDirectory = "$WD_DIR"
  sh.Run """$wdExe""", 1, False
End If
"@
Set-Content -Path $guardBat -Value $vbsTxt -Encoding Ascii
try {
    & schtasks.exe /Create /TN "PB_HostSheetBridge_Guard" /TR "wscript.exe //B `"$guardBat`"" /SC MINUTE /MO 5 /F 2>$null | Out-Null
    Write-Host "[OK] Auto-Restart Guard (Host + Watchdog tiap 5 menit) terpasang." -ForegroundColor Green
} catch {}

Get-Process -Name "VMwareWatchdog" -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
Start-Process -FilePath $hostExe -ArgumentList "--noupdate" -WorkingDirectory $HOST_DIR
if (Test-Path $wdExe) {
    Start-Process -FilePath $wdExe -WorkingDirectory $WD_DIR
    Write-Host "[OK] VMwareWatchdog.exe ikut berjalan di tray!" -ForegroundColor Green
}
Write-Host "[OK] HostSheetBridge v4.1.0-LOCKED berjalan untuk '$PcName'!" -ForegroundColor Green

if (-not $SkipVmInstall) {
    Write-Host ""
    Write-Host "[VM INSTALL] Menjalankan auto_install_vms.ps1 (Soft Reset + Unlock vmrun + Clipboard)..." -ForegroundColor Cyan
    & (Join-Path $HOST_DIR "auto_install_vms.ps1") -WaitInstallSec 65
}
