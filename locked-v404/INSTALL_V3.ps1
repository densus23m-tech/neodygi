param(
    [string]$PcName = "",
    [switch]$SkipVmInstall
)

$ErrorActionPreference = "Continue"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$BASE_URL = "https://raw.githubusercontent.com/densus23m-tech/neodygi/main/locked-v404"
$INSTALL_DIR = "C:\VMwareBot"
$HOST_DIR = Join-Path $INSTALL_DIR "Host"
$VM_DIR = Join-Path $INSTALL_DIR "VM"
$WD_DIR = Join-Path $INSTALL_DIR "Watchdog"
$QUEUE_DIR = Join-Path $INSTALL_DIR "queue"

Write-Host "================================================================" -ForegroundColor Cyan
Write-Host "  PB BOT INSTALLER v4.0.5-LOCKED (INSTAN 5s) (AUTO-UPDATE DIKUNCI / AMAN)" -ForegroundColor Cyan
Write-Host "  Mode: Pantau + Fix id_Kelar->idpb + ZLauncher MT (Auto ID=OFF)" -ForegroundColor Cyan
Write-Host "================================================================" -ForegroundColor Cyan
Write-Host ""

if ([string]::IsNullOrWhiteSpace($PcName)) {
    $defName = $env:COMPUTERNAME
    $inp = Read-Host "Masukkan Nama PC sesuai Google Remote (Tekan ENTER untuk pakai '$defName')"
    if ([string]::IsNullOrWhiteSpace($inp)) { $PcName = $defName } else { $PcName = $inp.Trim() }
}
Write-Host "[INFO] Nama PC terdaftar : $PcName" -ForegroundColor Green

# Hentikan HostSheetBridge lama jika sedang jalan
Get-Process -Name "HostSheetBridge" -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
Start-Sleep -Seconds 1

# Siapkan folder
foreach ($d in @($INSTALL_DIR, $HOST_DIR, $VM_DIR, $WD_DIR, $QUEUE_DIR, "$QUEUE_DIR\requests", "$QUEUE_DIR\responses", "$QUEUE_DIR\pongs", "$QUEUE_DIR\dc_events", "$QUEUE_DIR\vm_anomalies", "$QUEUE_DIR\mt_signals")) {
    New-Item -ItemType Directory -Path $d -Force | Out-Null
}

# Download binary versi terkunci (atau copy lokal jika dijalankan dari folder ZIP)
$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
function Fetch-Bin($name, $dest) {
    $localFile = if ($scriptDir) { Join-Path $scriptDir $name } else { "" }
    if ($localFile -and (Test-Path $localFile)) {
        Copy-Item $localFile $dest -Force
        Write-Host "  [LOCAL] $name -> $dest" -ForegroundColor Green
    } else {
        Write-Host "  [DOWNLOAD] $name..." -ForegroundColor Yellow
        Invoke-WebRequest -Uri "$BASE_URL/$name" -OutFile $dest -UseBasicParsing -TimeoutSec 60
        Write-Host "  [OK] $name" -ForegroundColor Green
    }
}

Fetch-Bin "HostSheetBridge_v405.exe" (Join-Path $HOST_DIR "HostSheetBridge.exe")
Fetch-Bin "VMQueueAgent.exe" (Join-Path $VM_DIR "VMQueueAgent.exe")
Fetch-Bin "VMwareWatchdog.exe" (Join-Path $WD_DIR "VMwareWatchdog.exe")

# Tulis config.ini Host (VERSI DIKUNCI: AutoUpdateLocked=true, UpdateSource kosong!)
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

# Jalankan HostSheetBridge (dengan --noupdate)
Start-Process -FilePath (Join-Path $HOST_DIR "HostSheetBridge.exe") -ArgumentList "--noupdate" -WorkingDirectory $HOST_DIR
Write-Host "[OK] HostSheetBridge v4.0.5-LOCKED (INSTAN 5s) berjalan! Dalam ~10 detik PC '$PcName' muncul AKTIF di Spreadsheet & Dashboard." -ForegroundColor Green

# Opsional: Deploy VMQueueAgent ke seluruh VM yang sedang nyala via vmrun (0 restart!)
if (-not $SkipVmInstall) {
    $vmrun = @(
        "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe",
        "C:\Program Files\VMware\VMware Workstation\vmrun.exe"
    ) | Where-Object { Test-Path $_ } | Select-Object -First 1

    if ($vmrun) {
        function Invoke-VmrunRaw([string]$argLine, [int]$timeoutMs = 20000) {
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = $vmrun
            $psi.Arguments = $argLine
            $psi.UseShellExecute = $false
            $psi.CreateNoWindow = $true
            $psi.RedirectStandardOutput = $true
            $psi.RedirectStandardError = $true
            $p = [System.Diagnostics.Process]::Start($psi)
            $out = $p.StandardOutput.ReadToEnd()
            $err = $p.StandardError.ReadToEnd()
            $p.WaitForExit($timeoutMs) | Out-Null
            return ($out + " " + $err).Trim()
        }

        $vms = (& $vmrun -T ws list 2>&1) | Where-Object { $_ -match '\.vmx$' }
        if ($vms.Count -gt 0) {
            Write-Host ""
            Write-Host "[VM DEPLOY] Memasang VMQueueAgent v3.9.3 ke $($vms.Count) VM aktif via vmrun (0 restart)..." -ForegroundColor Cyan
            $okVm = 0
            $vmExeLocal = Join-Path $VM_DIR "VMQueueAgent.exe"
            $vmCfgLocal = Join-Path $VM_DIR "config.ini"
            foreach ($vmx in $vms) {
                $vName = [System.IO.Path]::GetFileNameWithoutExtension($vmx)
                try {
                    Invoke-VmrunRaw "-T ws -gu Administrator -gp `"`" createDirectoryInGuest `"$vmx`" `"C:\VMQueueAgent`"" 10000 | Out-Null
                    Invoke-VmrunRaw "-T ws -gu Administrator -gp `"`" runProgramInGuest `"$vmx`" -noWait `"C:\Windows\System32\taskkill.exe`" /F /IM VMQueueAgent.exe" 8000 | Out-Null
                    Start-Sleep -Milliseconds 350
                    $o1 = Invoke-VmrunRaw "-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$vmx`" `"$vmExeLocal`" `"C:\VMQueueAgent\VMQueueAgent.exe`"" 15000
                    $o2 = Invoke-VmrunRaw "-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$vmx`" `"$vmCfgLocal`" `"C:\VMQueueAgent\config.ini`"" 15000
                    Invoke-VmrunRaw "-T ws -gu Administrator -gp `"`" runProgramInGuest `"$vmx`" -noWait `"C:\Windows\System32\reg.exe`" add `"HKCU\Software\Microsoft\Windows\CurrentVersion\Run`" /v VMQueueAgent /t REG_SZ /d `"\`"C:\VMQueueAgent\VMQueueAgent.exe\`"`" /f" 10000 | Out-Null
                    Invoke-VmrunRaw "-T ws -gu Administrator -gp `"`" runProgramInGuest `"$vmx`" -activeWindow -interactive -noWait `"C:\VMQueueAgent\VMQueueAgent.exe`"" 10000 | Out-Null
                    if ($o1 -notmatch "Error:") {
                        $okVm++
                        Write-Host "  [OK] $vName" -ForegroundColor Green
                    } else {
                        Write-Host "  [SKIP] $vName ($o1)" -ForegroundColor Yellow
                    }
                } catch {
                    Write-Host "  [SKIP] $vName ($($_.Exception.Message))" -ForegroundColor Yellow
                }
            }
            Write-Host "[SELESAI] VMQueueAgent terpasang di $okVm / $($vms.Count) VM aktif!" -ForegroundColor Green
        } else {
            Write-Host "[INFO] Belum ada VM yang menyala (VMQueueAgent siap di $VM_DIR)." -ForegroundColor Yellow
        }
    }
}

Write-Host ""
Write-Host "================================================================" -ForegroundColor Green
Write-Host "  INSTALASI SELESAI! PC: $PcName (v4.0.5-LOCKED (INSTAN 5s))" -ForegroundColor Green
Write-Host "  - Versi DIKUNCI (tidak akan auto-update)" -ForegroundColor Green
Write-Host "  - Auto Ambil ID = TIDAK (aman, khusus pantau & fix MT)" -ForegroundColor Green
Write-Host "================================================================" -ForegroundColor Green

