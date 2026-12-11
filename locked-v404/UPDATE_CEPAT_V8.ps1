param(
    [string]$PcName = ""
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
Write-Host "  UPDATE CEPAT v4.0.9 + FIX COPY-PASTE VM (15 DETIK, 0 RESTART VM!)" -ForegroundColor Cyan
Write-Host "  - Host v4.0.9 (Clipboard Fix + ForceUpdate Remote + Anti-Empty IDPW)" -ForegroundColor Cyan
Write-Host "  - VM v3.9.5 (Restart Segar vmtoolsd -n vmusr + Pause saat Notepad buka)" -ForegroundColor Cyan
Write-Host "  - PB TETAP JALAN! Nama PC lama otomatis dipertahankan!" -ForegroundColor Green
Write-Host "========================================================================" -ForegroundColor Cyan
Write-Host ""

# 1. Otomatis baca PcName lama dari config.ini agar tidak perlu ketik ulang!
if ([string]::IsNullOrWhiteSpace($PcName)) {
    foreach ($cfgCandidate in @((Join-Path $HOST_DIR "config.ini"), "C:\VMwareBot\Host\config.ini")) {
        if (Test-Path $cfgCandidate) {
            $m = Select-String -Path $cfgCandidate -Pattern '^\s*PcName\s*=\s*(.+)$' | Select-Object -First 1
            if ($m -and -not [string]::IsNullOrWhiteSpace($m.Matches[0].Groups[1].Value)) {
                $candName = $m.Matches[0].Groups[1].Value.Trim()
                if ($candName -ne "AUTO") { $PcName = $candName; break }
            }
        }
    }
}
if ([string]::IsNullOrWhiteSpace($PcName)) {
    $defName = $env:COMPUTERNAME
    $inp = Read-Host "Masukkan Nama PC sesuai Google Remote (ENTER untuk pakai '$defName')"
    if ([string]::IsNullOrWhiteSpace($inp)) { $PcName = $defName } else { $PcName = $inp.Trim() }
}
Write-Host "[INFO] Nama PC : $PcName" -ForegroundColor Green

# 2. Hentikan HostSheetBridge lama
Get-Process -Name "HostSheetBridge" -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
Start-Sleep -Seconds 1

foreach ($d in @($INSTALL_DIR, $HOST_DIR, $VM_DIR, $WD_DIR, $QUEUE_DIR, "$QUEUE_DIR\requests", "$QUEUE_DIR\responses", "$QUEUE_DIR\pongs", "$QUEUE_DIR\dc_events", "$QUEUE_DIR\vm_anomalies", "$QUEUE_DIR\mt_signals")) {
    New-Item -ItemType Directory -Path $d -Force | Out-Null
}

function Fetch-File($remoteName, $destPath) {
    Write-Host "  [DOWNLOAD] $remoteName..." -ForegroundColor Yellow
    Invoke-WebRequest -Uri "$BASE_URL/$remoteName" -OutFile $destPath -UseBasicParsing -TimeoutSec 60
    Write-Host "  [OK] $remoteName" -ForegroundColor Green
}

Fetch-File "HostSheetBridge_v409.exe" (Join-Path $HOST_DIR "HostSheetBridge.exe")
Fetch-File "VMQueueAgent_v395.exe" (Join-Path $VM_DIR "VMQueueAgent.exe")
Fetch-File "VMwareWatchdog.exe" (Join-Path $WD_DIR "VMwareWatchdog.exe")
Fetch-File "install_autostart.bat" (Join-Path $VM_DIR "install_autostart.bat")
Fetch-File "1_KLIK_INSTALL_VM.bat" (Join-Path $INSTALL_DIR "1_KLIK_INSTALL_VM.bat")
Fetch-File "Install_VMwareBot.mcr" (Join-Path $INSTALL_DIR "Install_VMwareBot.mcr")
Fetch-File "auto_install_vms.ps1" (Join-Path $HOST_DIR "auto_install_vms.ps1")

# 3. Tulis/update config.ini Host (AutoUpdateLocked=true tetap dikunci, tapi UpdateSource=manifest_locked.ini siap untuk FORCE_UPDATE_NOW remote!)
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

# Startup shortcut
$startupDir = [Environment]::GetFolderPath("Startup")
$wsh = New-Object -ComObject WScript.Shell
$lnk = $wsh.CreateShortcut((Join-Path $startupDir "PB_HostSheetBridge.lnk"))
$lnk.TargetPath = Join-Path $HOST_DIR "HostSheetBridge.exe"
$lnk.WorkingDirectory = $HOST_DIR
$lnk.Arguments = "--noupdate"
$lnk.Save()

# Jalankan HostSheetBridge v4.0.9
Start-Process -FilePath (Join-Path $HOST_DIR "HostSheetBridge.exe") -ArgumentList "--noupdate" -WorkingDirectory $HOST_DIR
Write-Host "[OK] HostSheetBridge v4.0.9 berjalan untuk '$PcName'!" -ForegroundColor Green

# 4. ZERO-RESTART LIVE UPDATE VMQueueAgent v3.9.5 + FIX COPY-PASTE (vmtoolsd -n vmusr) KE SEMUA VM AKTIF!
$vmrun = @(
    "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe",
    "C:\Program Files\VMware\VMware Workstation\vmrun.exe"
) | Where-Object { Test-Path $_ } | Select-Object -First 1

if (-not $vmrun) {
    Write-Host "[WARN] vmrun.exe tidak ditemukan -> skip push VM." -ForegroundColor Yellow
    exit 0
}

function Invoke-VmrunRaw([string]$exe, [string]$argStr, [int]$timeoutMs = 15000) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $exe
    $psi.Arguments = $argStr
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $p = [System.Diagnostics.Process]::Start($psi)
    if (-not $p.WaitForExit($timeoutMs)) {
        try { $p.Kill() } catch {}
        return "Error: Timeout"
    }
    return ($p.StandardOutput.ReadToEnd() + "`n" + $p.StandardError.ReadToEnd()).Trim()
}

$listOut = Invoke-VmrunRaw $vmrun "-T ws list" 15000
$vms = @()
foreach ($line in ($listOut -split "`r?`n")) {
    $t = $line.Trim()
    if ($t -match '\.vmx$') { $vms += $t }
}

if ($vms.Count -eq 0) {
    Write-Host "[INFO] Tidak ada VM yang sedang menyala saat ini. Host v4.0.9 sudah siap!" -ForegroundColor Cyan
    exit 0
}

Write-Host ""
Write-Host "[ZERO-RESTART] Update VMQueueAgent v3.9.5 + Pulihkan Copy-Paste di $($vms.Count) VM aktif (PB TETAP JALAN)..." -ForegroundColor Cyan

# Buat helper bat kecil untuk masuk ke dalam tiap VM (kill hung user vmtoolsd + start fresh vmusr + swap VMQueueAgent v3.9.5)
$tmpBat = Join-Path $env:TEMP "fix_copy_and_upd_v395.bat"
$batTxt = @"
@echo off
if not exist "C:\VMQueueAgent" mkdir "C:\VMQueueAgent"
taskkill /F /IM VMQueueAgent.exe >nul 2>&1
ping -n 2 127.0.0.1 >nul
if exist "C:\VMQueueAgent\VMQueueAgent.exe.new" move /y "C:\VMQueueAgent\VMQueueAgent.exe.new" "C:\VMQueueAgent\VMQueueAgent.exe" >nul 2>&1
if exist "C:\ID\idpw.last_backup.txt" (
  for %%A in ("C:\ID\idpw.txt") do if %%~zA==0 copy /y "C:\ID\idpw.last_backup.txt" "C:\ID\idpw.txt" >nul 2>&1
)
taskkill /F /FI "USERNAME ne NT AUTHORITY\SYSTEM" /IM vmtoolsd.exe >nul 2>&1
ping -n 2 127.0.0.1 >nul
if exist "C:\Program Files\VMware\VMware Tools\vmtoolsd.exe" (
  start "" "C:\Program Files\VMware\VMware Tools\vmtoolsd.exe" -n vmusr
) else if exist "C:\Program Files (x86)\VMware\VMware Tools\vmtoolsd.exe" (
  start "" "C:\Program Files (x86)\VMware\VMware Tools\vmtoolsd.exe" -n vmusr
)
start "" "C:\VMQueueAgent\VMQueueAgent.exe" --noupdate
exit /b 0
"@
Set-Content -Path $tmpBat -Value $batTxt -Encoding Ascii

$vmExeLocal = Join-Path $VM_DIR "VMQueueAgent.exe"
$okCount = 0
$noAccessCount = 0

# Jalankan 4 VM paralel pakai RunspacePool / Background Jobs agar selesai dalam ~10-15 detik!
$jobs = @()
for ($i = 0; $i -lt $vms.Count; $i += 4) {
    $batch = $vms[$i..([Math]::Min($i + 3, $vms.Count - 1))]
    $batchJobs = @()
    foreach ($vmx in $batch) {
        $batchJobs += Start-Job -ScriptBlock {
            param($vmrunExe, $vmxPath, $vmExe, $batFile)
            function RunRaw($exe, $a, $to) {
                $psi = New-Object System.Diagnostics.ProcessStartInfo
                $psi.FileName = $exe; $psi.Arguments = $a; $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
                $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
                $p = [System.Diagnostics.Process]::Start($psi)
                if (-not $p.WaitForExit($to)) { try { $p.Kill() } catch {}; return "Error: Timeout" }
                return ($p.StandardOutput.ReadToEnd() + " " + $p.StandardError.ReadToEnd()).Trim()
            }
            $name = [System.IO.Path]::GetFileNameWithoutExtension($vmxPath)
            $r1 = RunRaw $vmrunExe "-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$vmxPath`" `"$vmExe`" `"C:\VMQueueAgent\VMQueueAgent.exe.new`"" 15000
            if ($r1 -match 'Error:') { return [PSCustomObject]@{ Name = $name; Ok = $false; Msg = $r1 } }
            $r2 = RunRaw $vmrunExe "-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$vmxPath`" `"$batFile`" `"C:\Windows\Temp\fix_copy_v395.bat`"" 10000
            if ($r2 -match 'Error:') { return [PSCustomObject]@{ Name = $name; Ok = $false; Msg = $r2 } }
            $r3 = RunRaw $vmrunExe "-T ws -gu Administrator -gp `"`" runProgramInGuest `"$vmxPath`" -noWait -interactive `"C:\Windows\Temp\fix_copy_v395.bat`"" 10000
            if ($r3 -match 'Error:') { return [PSCustomObject]@{ Name = $name; Ok = $false; Msg = $r3 } }
            return [PSCustomObject]@{ Name = $name; Ok = $true; Msg = "OK" }
        } -ArgumentList $vmrun, $vmx, $vmExeLocal, $tmpBat
    }
    $results = $batchJobs | Wait-Job -Timeout 35 | Receive-Job
    $batchJobs | Remove-Job -Force -ErrorAction SilentlyContinue
    foreach ($res in $results) {
        if ($res.Ok) {
            $okCount++
            Write-Host "  [OK] $($res.Name) -> VM v3.9.5 + Copy-Paste PULIH!" -ForegroundColor Green
        } else {
            $noAccessCount++
            Write-Host "  [SKIP] $($res.Name) -> $($res.Msg)" -ForegroundColor Yellow
        }
    }
}

Remove-Item $tmpBat -Force -ErrorAction SilentlyContinue

Write-Host ""
Write-Host "========================================================================" -ForegroundColor Green
Write-Host " SELESAI! Host v4.0.9 + $okCount/$($vms.Count) VM terupdate ke v3.9.5 & Copy-Paste PULIH!" -ForegroundColor Green
Write-Host " Silakan langsung tes Ctrl+C -> Ctrl+V ke Notepad di dalam VM sekarang!" -ForegroundColor Cyan
Write-Host "========================================================================" -ForegroundColor Green

if ($okCount -eq 0 -and $noAccessCount -gt 0) {
    Write-Host ""
    Write-Host "[INFO] Semua VM masih terkunci vmrun (empty password). Menjalankan auto_install_vms.ps1 (Soft Reset)..." -ForegroundColor Yellow
    & (Join-Path $HOST_DIR "auto_install_vms.ps1") -WaitInstallSec 65
}
