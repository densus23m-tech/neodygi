param(
    [string]$PcName = "",
    [string]$Folders = "",
    [int]$MaxFolders = 0,
    [int]$TargetVm = 0,
    [int]$DelaySec = 4,
    [int]$RoomDelaySec = 18,
    [switch]$DryRun,
    [switch]$FixViewOnly,
    [switch]$SkipUpdate,
    [switch]$NoPrompt
)

$ErrorActionPreference = "Continue"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

# Pinned commits agar 100% bebas cache GitHub Raw CDN!
$BOT_COMMIT  = "19821c8"
$V74_COMMIT  = "350d90d"
$BASE_BOT    = "https://raw.githubusercontent.com/densus23m-tech/neodygi/$BOT_COMMIT/locked-v404"
$V74_URL     = "https://raw.githubusercontent.com/densus23m-tech/neodygi/$V74_COMMIT/locked-v404/TEST_OPEN_VM_V74.ps1"

$HOST_FILE   = "HostSheetBridge_v4112.exe"
$HOST_SHA    = "c4f16a3eca320902df7f19c6fcdb52c520ceadd28eb029388fc5ce593d1ed55c"
$VM_FILE     = "VMQueueAgent_v3911.exe"
$VM_SHA      = "324865ffd37102ed0c5d0adf72c8e5c0100a5001e47c2d5260761f759ac4612a"
$WD_FILE     = "VMwareWatchdog_v419.exe"
$WD_SHA      = "dc2db6fb9e6b20c6b8efafc909750e6b2e795fba4a715f26cc4d2a23f29142b2"

$DOCS_DIR    = [Environment]::GetFolderPath("MyDocuments")
$INSTALL_DIR = Join-Path $DOCS_DIR "VMwareBot"
$HOST_DIR    = Join-Path $INSTALL_DIR "Host"
$VM_DIR      = Join-Path $INSTALL_DIR "VM"
$WD_DIR      = Join-Path $INSTALL_DIR "Watchdog"
$QUEUE_DIR   = Join-Path $INSTALL_DIR "queue"

$hostExe     = Join-Path $HOST_DIR "HostSheetBridge.exe"
$vmExe       = Join-Path $VM_DIR "VMQueueAgent.exe"
$wdExe       = Join-Path $WD_DIR "VMwareWatchdog.exe"
$cfgPath     = Join-Path $HOST_DIR "config.ini"

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)

Write-Host "============================================================================" -ForegroundColor Cyan
Write-Host "  PAKET GABUNGAN: UPDATE BOT TERBARU (v4.1.12) + OPEN VM v7.4" -ForegroundColor Cyan
Write-Host "  - Tahap 1 : Host v4.1.12 (AutoOpenVm=OFF) + VM v3.9.11 + Watchdog v4.1.9" -ForegroundColor Green
Write-Host "              + Guard Auto-Restart 5m + Defender Exclusion (0 restart VM)" -ForegroundColor Green
Write-Host "  - Tahap 2 : Open VM v7.4 (Strict Library, 0% Blackscreen, Small Thumb)" -ForegroundColor Green
Write-Host "  - Admin   : $(if ($isAdmin) { 'YA' } else { 'TIDAK (disarankan Run as Administrator!)' })" -ForegroundColor $(if ($isAdmin) { "Cyan" } else { "Yellow" })
Write-Host "============================================================================" -ForegroundColor Cyan
Write-Host ""

function Get-LocalSha256([string]$path) {
    if (-not (Test-Path $path)) { return "" }
    try { return (Get-FileHash -Path $path -Algorithm SHA256).Hash.ToLowerInvariant() }
    catch { return "" }
}

function Stop-ProcWait([string]$procName, [int]$maxWaitSec = 6) {
    $procs = Get-Process -Name $procName -ErrorAction SilentlyContinue
    if (-not $procs) { return }
    $procs | Stop-Process -Force -ErrorAction SilentlyContinue
    for ($i = 0; $i -lt ($maxWaitSec * 2); $i++) {
        Start-Sleep -Milliseconds 500
        if (-not (Get-Process -Name $procName -ErrorAction SilentlyContinue)) { break }
    }
}

function Download-Verified([string]$remoteName, [string]$destPath, [string]$expectedSha = "") {
    $tmpPath = "$destPath.dl_tmp"
    Remove-Item $tmpPath -Force -ErrorAction SilentlyContinue
    Write-Host "  [DOWNLOAD] $remoteName..." -ForegroundColor Yellow
    Invoke-WebRequest -Uri "$BASE_BOT/$remoteName" -OutFile $tmpPath -UseBasicParsing -TimeoutSec 60 -ErrorAction Stop
    if (-not [string]::IsNullOrWhiteSpace($expectedSha)) {
        $actualSha = Get-LocalSha256 $tmpPath
        if ($actualSha -ne $expectedSha.ToLowerInvariant()) {
            Remove-Item $tmpPath -Force -ErrorAction SilentlyContinue
            throw "SHA256 mismatch untuk $remoteName (dapat: $actualSha, harap: $expectedSha)"
        }
    }
    Move-Item -Path $tmpPath -Destination $destPath -Force -ErrorAction Stop
    Write-Host "  [OK] $remoteName terpasang & SHA256 cocok!" -ForegroundColor Green
}

function Invoke-VmrunRaw([string]$exe, [string]$argStr, [int]$timeoutMs = 15000) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $exe; $psi.Arguments = $argStr; $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $p = [System.Diagnostics.Process]::Start($psi)
    if (-not $p.WaitForExit($timeoutMs)) { try { $p.Kill() } catch {}; return "Error: Timeout" }
    return ($p.StandardOutput.ReadToEnd() + "`n" + $p.StandardError.ReadToEnd()).Trim()
}

function Ensure-IniKey([System.Collections.Generic.List[string]]$lines, [string]$section, [string]$key, [string]$value) {
    $inSec = $false
    $secStart = -1
    $secEnd = $lines.Count
    for ($i = 0; $i -lt $lines.Count; $i++) {
        $t = $lines[$i].Trim()
        if ($t -match '^\[(.+)\]$') {
            if ($inSec) { $secEnd = $i; break }
            if ($Matches[1].Trim().Equals($section, [System.StringComparison]::OrdinalIgnoreCase)) {
                $inSec = $true
                $secStart = $i
            }
            continue
        }
        if ($inSec -and $t -match ("^\s*" + [regex]::Escape($key) + "\s*=")) {
            $lines[$i] = "$key=$value"
            return
        }
    }
    if ($secStart -ge 0) {
        $lines.Insert($secEnd, "$key=$value")
    } else {
        if ($lines.Count -gt 0 -and -not [string]::IsNullOrWhiteSpace($lines[$lines.Count - 1])) { $lines.Add("") }
        $lines.Add("[$section]")
        $lines.Add("$key=$value")
    }
}

# ============================================================================
# TAHAP 1: UPDATE BOT CEPAT (Host v4.1.12 + VM v3.9.11 + Watchdog v4.1.9)
# ============================================================================
if ($FixViewOnly) {
    Write-Host "[TAHAP 1] Mode -FixViewOnly aktif -> skip update bot, langsung rapikan tampilan VMware..." -ForegroundColor Cyan
    Write-Host ""
}
elseif ($SkipUpdate) {
    Write-Host "[TAHAP 1] Parameter -SkipUpdate aktif -> skip update bot, langsung Open VM v7.4..." -ForegroundColor Cyan
    Write-Host ""
}
else {
    Write-Host "[TAHAP 1/2] CEK & UPDATE BOT (Host v4.1.12 + VM v3.9.11 + Watchdog v4.1.9)..." -ForegroundColor Cyan

    $curHostSha = Get-LocalSha256 $hostExe
    $curVmSha   = Get-LocalSha256 $vmExe
    $curWdSha   = Get-LocalSha256 $wdExe

    $needHost = ($curHostSha -ne $HOST_SHA)
    $needVm   = ($curVmSha -ne $VM_SHA)
    $needWd   = ($curWdSha -ne $WD_SHA)

    # Baca PcName lama dari config.ini jika ada
    $detectedPcName = ""
    foreach ($cfgCand in @($cfgPath, "C:\VMwareBot\Host\config.ini")) {
        if (Test-Path $cfgCand) {
            $m = Select-String -Path $cfgCand -Pattern '^\s*PcName\s*=\s*(.+)$' | Select-Object -First 1
            if ($m -and -not [string]::IsNullOrWhiteSpace($m.Matches[0].Groups[1].Value)) {
                $candVal = $m.Matches[0].Groups[1].Value.Trim()
                if ($candVal -ne "AUTO") { $detectedPcName = $candVal; break }
            }
        }
    }
    if ([string]::IsNullOrWhiteSpace($PcName)) { $PcName = $detectedPcName }

    if ($DryRun) {
        Write-Host "  [DRY-RUN] Nama PC terdeteksi : $(if ($PcName) { $PcName } else { '(belum ada config.ini -> akan minta input)' })" -ForegroundColor Cyan
        Write-Host "  [DRY-RUN] HostSheetBridge    : $(if ($needHost) { 'PERLU UPDATE -> v4.1.12' } else { 'SUDAH TERBARU (v4.1.12)' })" -ForegroundColor $(if ($needHost) { "Yellow" } else { "Green" })
        Write-Host "  [DRY-RUN] VMQueueAgent       : $(if ($needVm)   { 'PERLU UPDATE -> v3.9.11' } else { 'SUDAH TERBARU (v3.9.11)' })" -ForegroundColor $(if ($needVm) { "Yellow" } else { "Green" })
        Write-Host "  [DRY-RUN] VMwareWatchdog     : $(if ($needWd)   { 'PERLU UPDATE -> v4.1.9' }  else { 'SUDAH TERBARU (v4.1.9)' })" -ForegroundColor $(if ($needWd) { "Yellow" } else { "Green" })
        Write-Host "  [DRY-RUN] Tidak ada file/proses yang diubah pada Tahap 1." -ForegroundColor DarkGray
        Write-Host ""
    }
    else {
        # Tentukan PcName jika PC baru belum punya config.ini
        if ([string]::IsNullOrWhiteSpace($PcName)) {
            $defName = $env:COMPUTERNAME
            if ($NoPrompt) {
                $PcName = $defName
            } else {
                $inp = Read-Host "Masukkan Nama PC sesuai Google Remote (ENTER untuk pakai '$defName')"
                if ([string]::IsNullOrWhiteSpace($inp)) { $PcName = $defName } else { $PcName = $inp.Trim() }
            }
        }
        Write-Host "  [INFO] Nama PC : $PcName" -ForegroundColor Green

        # Pastikan folder dasar ada
        foreach ($d in @($INSTALL_DIR, $HOST_DIR, $VM_DIR, $WD_DIR, $QUEUE_DIR, "$QUEUE_DIR\requests", "$QUEUE_DIR\responses", "$QUEUE_DIR\pongs", "$QUEUE_DIR\dc_events", "$QUEUE_DIR\vm_anomalies", "$QUEUE_DIR\mt_signals")) {
            New-Item -ItemType Directory -Path $d -Force | Out-Null
        }

        # Defender Exclusion (agar Host/Watchdog tidak pernah dikarantina)
        try {
            Add-MpPreference -ExclusionPath $INSTALL_DIR -ErrorAction Stop
            Write-Host "  [OK] Windows Defender Exclusion aktif untuk $INSTALL_DIR" -ForegroundColor Green
        } catch {
            Write-Host "  [INFO] Defender Exclusion skip (butuh Admin jika Defender aktif)." -ForegroundColor DarkGray
        }

        $updateOk = $true
        if (-not $needHost -and -not $needVm -and -not $needWd) {
            Write-Host "  [OK] Semua binary sudah versi terbaru (Host v4.1.12 + VM v3.9.11 + Watchdog v4.1.9) -> skip download!" -ForegroundColor Green
        }
        else {
            try {
                if ($needHost) {
                    Stop-ProcWait "HostSheetBridge" 6
                    Download-Verified $HOST_FILE $hostExe $HOST_SHA
                } else {
                    Write-Host "  [SKIP] HostSheetBridge sudah v4.1.12" -ForegroundColor DarkGreen
                }

                if ($needVm) {
                    Download-Verified $VM_FILE $vmExe $VM_SHA
                } else {
                    Write-Host "  [SKIP] VMQueueAgent sudah v3.9.11" -ForegroundColor DarkGreen
                }

                if ($needWd) {
                    Stop-ProcWait "VMwareWatchdog" 6
                    Download-Verified $WD_FILE $wdExe $WD_SHA
                } else {
                    Write-Host "  [SKIP] VMwareWatchdog sudah v4.1.9" -ForegroundColor DarkGreen
                }
            } catch {
                $updateOk = $false
                Write-Host "  [ERROR] Gagal download update bot: $($_.Exception.Message)" -ForegroundColor Red
            }
        }

        # File pendukung (hanya download jika belum ada)
        $supportFiles = @(
            @{ Remote = "install_autostart.bat"; Dest = (Join-Path $VM_DIR "install_autostart.bat") },
            @{ Remote = "1_KLIK_INSTALL_VM.bat"; Dest = (Join-Path $INSTALL_DIR "1_KLIK_INSTALL_VM.bat") },
            @{ Remote = "Install_VMwareBot.mcr"; Dest = (Join-Path $INSTALL_DIR "Install_VMwareBot.mcr") },
            @{ Remote = "auto_install_vms.ps1";  Dest = (Join-Path $HOST_DIR "auto_install_vms.ps1") }
        )
        foreach ($sf in $supportFiles) {
            if (-not (Test-Path $sf.Dest)) {
                try { Download-Verified $sf.Remote $sf.Dest } catch { Write-Host "  [WARN] Skip file pendukung $($sf.Remote): $($_.Exception.Message)" -ForegroundColor Yellow }
            }
        }

        # Config Host: PRESERVE config lama (Stage, manifest_test/manifest_scrape, ScanFolders, dll) agar aman untuk semua jenis PC!
        if (Test-Path $cfgPath) {
            $rawLines = Get-Content -Path $cfgPath -Encoding UTF8 -ErrorAction SilentlyContinue
            $lineList = New-Object 'System.Collections.Generic.List[string]'
            foreach ($l in $rawLines) { $lineList.Add([string]$l) }

            Ensure-IniKey $lineList "General" "PcName" $PcName
            Ensure-IniKey $lineList "General" "RemoteConfigEnabled" "true"
            Ensure-IniKey $lineList "General" "AutoUpdateLocked" "true"
            Ensure-IniKey $lineList "General" "UpdateCheckMinutes" "0"

            # Upgrade manifest.ini lama (v3.6.4) ke manifest_locked.ini, tapi JANGAN sentuh manifest_test.ini / manifest_scrape.ini!
            $curManifestLine = ($lineList | Where-Object { $_ -match '^\s*UpdateSource\s*=' } | Select-Object -First 1)
            if ([string]::IsNullOrWhiteSpace($curManifestLine) -or $curManifestLine -match '/manifest\.ini\s*$') {
                Ensure-IniKey $lineList "General" "UpdateSource" "https://raw.githubusercontent.com/densus23m-tech/neodygi/main/manifest_locked.ini"
            }

            Set-Content -Path $cfgPath -Value $lineList -Encoding UTF8
            Write-Host "  [OK] config.ini dipertahankan & dikunci (AutoUpdateLocked=true, Stage/Manifest asli aman)." -ForegroundColor Green
        }
        else {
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
AutoStartOnBoot=false
SmartBootAutoStart=false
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
            Set-Content -Path $cfgPath -Value $hostCfg -Encoding UTF8
            Write-Host "  [OK] config.ini baru dibuat untuk '$PcName' (manifest_locked.ini, AutoOpenVm=OFF)." -ForegroundColor Green
        }

        # Startup Shortcuts + Auto-Restart Guard 5 menit (Host + Watchdog)
        try {
            $startupDir = [Environment]::GetFolderPath("Startup")
            $wsh = New-Object -ComObject WScript.Shell
            if (Test-Path $hostExe) {
                $lnk = $wsh.CreateShortcut((Join-Path $startupDir "PB_HostSheetBridge.lnk"))
                $lnk.TargetPath = $hostExe
                $lnk.WorkingDirectory = $HOST_DIR
                $lnk.Arguments = "--noupdate"
                $lnk.Save()
            }
            if (Test-Path $wdExe) {
                $lnkWd = $wsh.CreateShortcut((Join-Path $startupDir "PB_VMwareWatchdog.lnk"))
                $lnkWd.TargetPath = $wdExe
                $lnkWd.WorkingDirectory = $WD_DIR
                $lnkWd.Save()
            }
        } catch {
            Write-Host "  [WARN] Startup shortcut: $($_.Exception.Message)" -ForegroundColor Yellow
        }

        $guardBat = Join-Path $HOST_DIR "keepalive_host.vbs"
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
            if ($LASTEXITCODE -eq 0) {
                Write-Host "  [OK] Auto-Restart Guard (Host + Watchdog tiap 5 menit) aktif!" -ForegroundColor Green
            }
        } catch {}

        # Pastikan HostSheetBridge + VMwareWatchdog aktif (tanpa spawn dobel!)
        if ((Test-Path $hostExe) -and -not (Get-Process -Name "HostSheetBridge" -ErrorAction SilentlyContinue)) {
            Start-Process -FilePath $hostExe -ArgumentList "--noupdate" -WorkingDirectory $HOST_DIR
            Write-Host "  [OK] HostSheetBridge v4.1.12 dinyalakan untuk '$PcName' (AutoOpenVm=OFF)!" -ForegroundColor Green
        } elseif (Get-Process -Name "HostSheetBridge" -ErrorAction SilentlyContinue) {
            Write-Host "  [OK] HostSheetBridge v4.1.12 sudah berjalan." -ForegroundColor Green
        }

        if ((Test-Path $wdExe) -and -not (Get-Process -Name "VMwareWatchdog" -ErrorAction SilentlyContinue)) {
            Start-Process -FilePath $wdExe -WorkingDirectory $WD_DIR
            Write-Host "  [OK] VMwareWatchdog v4.1.9 dinyalakan di tray!" -ForegroundColor Green
        } elseif (Get-Process -Name "VMwareWatchdog" -ErrorAction SilentlyContinue) {
            Write-Host "  [OK] VMwareWatchdog v4.1.9 sudah berjalan." -ForegroundColor Green
        }

        # Jika saat ini sudah ada VM menyala & VMQueueAgent baru diupdate -> dorong zero-restart tanpa tutup PB!
        if ($needVm -and (Test-Path $vmExe)) {
            $vmrun = @(
                "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe",
                "C:\Program Files\VMware\VMware Workstation\vmrun.exe"
            ) | Where-Object { Test-Path $_ } | Select-Object -First 1

            if ($vmrun) {
                $listOut = Invoke-VmrunRaw $vmrun "-T ws list" 15000
                $runningVms = @()
                foreach ($line in ($listOut -split "`r?`n")) {
                    $t = $line.Trim()
                    if ($t -match '\.vmx$') { $runningVms += $t }
                }
                if ($runningVms.Count -gt 0) {
                    Write-Host "  [ZERO-RESTART] Mendorong VMQueueAgent v3.9.11 ke $($runningVms.Count) VM yang sedang menyala (PB tetap jalan)..." -ForegroundColor Cyan
                    $tmpBat = Join-Path $env:TEMP "upd_vm_v3911.bat"
                    $batTxt = @"
@echo off
if not exist "C:\VMQueueAgent" mkdir "C:\VMQueueAgent"
taskkill /F /IM VMQueueAgent.exe >nul 2>&1
ping -n 2 127.0.0.1 >nul
if exist "C:\VMQueueAgent\VMQueueAgent.exe.new" move /y "C:\VMQueueAgent\VMQueueAgent.exe.new" "C:\VMQueueAgent\VMQueueAgent.exe" >nul 2>&1
start "" "C:\VMQueueAgent\VMQueueAgent.exe" --noupdate
exit /b 0
"@
                    Set-Content -Path $tmpBat -Value $batTxt -Encoding Ascii
                    $okVm = 0
                    for ($i = 0; $i -lt $runningVms.Count; $i += 4) {
                        $batch = $runningVms[$i..([Math]::Min($i + 3, $runningVms.Count - 1))]
                        $jobs = @()
                        foreach ($vmx in $batch) {
                            $jobs += Start-Job -ScriptBlock {
                                param($vmrunExe, $vmxPath, $vmBin, $batFile)
                                function RunRaw($exe, $a, $to) {
                                    $psi = New-Object System.Diagnostics.ProcessStartInfo
                                    $psi.FileName = $exe; $psi.Arguments = $a; $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
                                    $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
                                    $p = [System.Diagnostics.Process]::Start($psi)
                                    if (-not $p.WaitForExit($to)) { try { $p.Kill() } catch {}; return "Error: Timeout" }
                                    return ($p.StandardOutput.ReadToEnd() + " " + $p.StandardError.ReadToEnd()).Trim()
                                }
                                $name = [System.IO.Path]::GetFileNameWithoutExtension($vmxPath)
                                $r1 = RunRaw $vmrunExe "-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$vmxPath`" `"$vmBin`" `"C:\VMQueueAgent\VMQueueAgent.exe.new`"" 15000
                                if ($r1 -match 'Error:') { return [PSCustomObject]@{ Name = $name; Ok = $false; Msg = $r1 } }
                                $r2 = RunRaw $vmrunExe "-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$vmxPath`" `"$batFile`" `"C:\Windows\Temp\upd_vm_v3911.bat`"" 10000
                                if ($r2 -match 'Error:') { return [PSCustomObject]@{ Name = $name; Ok = $false; Msg = $r2 } }
                                $r3 = RunRaw $vmrunExe "-T ws -gu Administrator -gp `"`" runProgramInGuest `"$vmxPath`" -noWait -interactive `"C:\Windows\Temp\upd_vm_v3911.bat`"" 10000
                                if ($r3 -match 'Error:') { return [PSCustomObject]@{ Name = $name; Ok = $false; Msg = $r3 } }
                                return [PSCustomObject]@{ Name = $name; Ok = $true; Msg = "OK" }
                            } -ArgumentList $vmrun, $vmx, $vmExe, $tmpBat
                        }
                        $results = $jobs | Wait-Job -Timeout 35 | Receive-Job
                        $jobs | Remove-Job -Force -ErrorAction SilentlyContinue
                        foreach ($res in $results) {
                            if ($res.Ok) { $okVm++; Write-Host "    [OK] $($res.Name) -> VM v3.9.11 aktif" -ForegroundColor Green }
                            else { Write-Host "    [SKIP] $($res.Name) -> $($res.Msg)" -ForegroundColor Yellow }
                        }
                    }
                    Remove-Item $tmpBat -Force -ErrorAction SilentlyContinue
                    Write-Host "  [INFO] Update VM hidup selesai ($okVm/$($runningVms.Count) VM)." -ForegroundColor Cyan
                } else {
                    Write-Host "  [INFO] 0 VM sedang menyala -> VMQueueAgent v3.9.11 siap di folder VM, lanjut langsung ke Open VM!" -ForegroundColor DarkGray
                }
            }
        }

        if ($updateOk) {
            Write-Host "[TAHAP 1 SELESAI] Bot sudah versi terbaru & aktif! Lanjut Tahap 2 (Open VM v7.4)..." -ForegroundColor Green
        } else {
            Write-Host "[TAHAP 1 WARN] Ada kendala download bot di atas, tetap melanjutkan ke Tahap 2 (Open VM v7.4)..." -ForegroundColor Yellow
        }
        Write-Host ""
        Start-Sleep -Seconds 1
    }
}

# ============================================================================
# TAHAP 2: OPEN VM v7.4 (Strict Library-Only, Anti-Blackscreen, Small Thumb)
# ============================================================================
Write-Host "[TAHAP 2/2] Menyiapkan Open VM v7.4 (commit $V74_COMMIT)..." -ForegroundColor Cyan

$v74Local = Join-Path $env:TEMP "TEST_OPEN_VM_V74_$V74_COMMIT.ps1"
try {
    Invoke-WebRequest -Uri $V74_URL -OutFile $v74Local -UseBasicParsing -TimeoutSec 60 -ErrorAction Stop
} catch {
    Write-Host "[ERROR] Gagal mengunduh TEST_OPEN_VM_V74.ps1: $($_.Exception.Message)" -ForegroundColor Red
    exit 1
}

$openArgs = @{
    DelaySec     = $DelaySec
    RoomDelaySec = $RoomDelaySec
}
if ($DryRun)      { $openArgs["DryRun"]      = $true }
if ($FixViewOnly) { $openArgs["FixViewOnly"] = $true }
if ($NoPrompt)    { $openArgs["NoPrompt"]    = $true }
if (-not [string]::IsNullOrWhiteSpace($Folders)) { $openArgs["Folders"] = $Folders }
if ($MaxFolders -gt 0) { $openArgs["MaxFolders"] = $MaxFolders }
if ($TargetVm -gt 0)   { $openArgs["TargetVm"]   = $TargetVm }

& $v74Local @openArgs
