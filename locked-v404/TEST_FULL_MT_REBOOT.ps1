param(
    [string]$LauncherPath = "",
    [string]$Folders = "",
    [int]$MaxFolders = 0,
    [int]$TargetVm = 0,
    [int]$DelaySec = 4,
    [int]$RoomDelaySec = 18,
    [int]$BootWaitSec = 25,
    [int]$StuckTimeoutSec = 120,
    [int]$MaxRetry = 6,
    [int]$RetryWaitSec = 15,
    [switch]$SkipReboot,
    [switch]$DryRun,
    [switch]$NoPrompt
)

$ErrorActionPreference = "Stop"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$PB_OPEN_COMMIT = "3d5eafe"
$PB_OPEN_URL    = "https://raw.githubusercontent.com/densus23m-tech/neodygi/$PB_OPEN_COMMIT/locked-v404/TEST_PB_UPDATE_DAN_OPEN_VM.ps1"
$V75_COMMIT     = "13c65a0"
$V75_URL        = "https://raw.githubusercontent.com/densus23m-tech/neodygi/$V75_COMMIT/locked-v404/TEST_OPEN_VM_V75.ps1"
$HOST_V4112_SHA = "c4f16a3eca320902df7f19c6fcdb52c520ceadd28eb029388fc5ce593d1ed55c"

$DOCS_DIR   = [Environment]::GetFolderPath("MyDocuments")
$HOST_DIR   = Join-Path $DOCS_DIR "VMwareBot\Host"
$TASK_NAME  = "PB_TestFullMt_OneShot"
$STAGE2_PB  = Join-Path $HOST_DIR "stage2_pb_open_vm_$PB_OPEN_COMMIT.ps1"
$STAGE2_RUN = Join-Path $HOST_DIR "stage2_resume_mt.ps1"
$LOG_FILE   = Join-Path $HOST_DIR "test_full_mt_reboot.log"

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)

Write-Host "============================================================================" -ForegroundColor Cyan
Write-Host "  BOT PENGETESAN FULL 4 TAHAP PASCA-MT (OTOMATIS SAMBUNG PASCA-RESTART!)" -ForegroundColor Cyan
Write-Host "  1. Matikan semua VM langsung mode HARD (cepat ~10 detik, 0 VM tersisa)" -ForegroundColor Green
Write-Host "  2. Pasang jadwal One-Shot pasca-login (Admin, interaktif) -> Restart PC" -ForegroundColor Green
Write-Host "  3. Setelah masuk Windows -> Tunggu jaringan -> Tes Update Z-Launcher v2.2" -ForegroundColor Green
Write-Host "     (tunggu 100% START / Node_ReadyToPlay + anti-stuck ${StuckTimeoutSec}s kill & ulang)" -ForegroundColor Green
Write-Host "  4. Langsung nyalakan semua VM pakai Open VM v7.5 (Small Thumb + Resize)" -ForegroundColor Green
Write-Host "  - Admin : $(if ($isAdmin) { 'YA' } else { 'TIDAK!' })" -ForegroundColor $(if ($isAdmin) { "Cyan" } else { "Red" })
Write-Host "============================================================================" -ForegroundColor Cyan
Write-Host ""

if (-not $isAdmin -and -not $DryRun -and -not $SkipReboot) {
    Write-Host "[ERROR] Skrip ini WAJIB dijalankan di PowerShell 'Run as Administrator'!" -ForegroundColor Red
    Write-Host "        (Diperlukan agar jadwal otomatis pasca-restart bisa jalan sebagai Admin tanpa UAC)." -ForegroundColor Yellow
    exit 1
}

function Invoke-VmrunRaw([string]$exe, [string]$argStr, [int]$timeoutMs = 25000) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $exe; $psi.Arguments = $argStr; $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $p = [System.Diagnostics.Process]::Start($psi)
    if (-not $p.WaitForExit($timeoutMs)) { try { $p.Kill() } catch {}; return "Error: Timeout" }
    return ($p.StandardOutput.ReadToEnd() + "`n" + $p.StandardError.ReadToEnd()).Trim()
}

function Get-RunningVms([string]$vmrunExe) {
    $res = @()
    if (-not $vmrunExe -or -not (Test-Path $vmrunExe)) { return $res }
    $out = Invoke-VmrunRaw $vmrunExe "-T ws list" 15000
    foreach ($ln in ($out -split "`r?`n")) {
        $t = $ln.Trim()
        if ($t -match '\.vmx$') { $res += $t }
    }
    return $res
}

$vmrun = @(
    "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe",
    "C:\Program Files\VMware\VMware Workstation\vmrun.exe"
) | Where-Object { Test-Path $_ } | Select-Object -First 1

$runningVms = Get-RunningVms $vmrun

# Cek versi HostSheetBridge agar tidak bentrok menyalakan VM saat Windows baru boot!
$hostExe = Join-Path $HOST_DIR "HostSheetBridge.exe"
$hostStatus = "Tidak terpasang"
$hostWarn = $false
if (Test-Path $hostExe) {
    try {
        $hSha = (Get-FileHash -Path $hostExe -Algorithm SHA256).Hash.ToLowerInvariant()
        if ($hSha -eq $HOST_V4112_SHA) {
            $hostStatus = "v4.1.12 (AutoOpenVm=OFF -> AMAN tidak bentrok saat boot!)"
        } else {
            $hostStatus = "Versi lama (SHA berbeda dari v4.1.12 -> hati-hati AutoOpenVm mungkin masih ON!)"
            $hostWarn = $true
        }
    } catch { $hostStatus = "Terpasang (gagal cek SHA)" }
}

Write-Host "[CEK AWAL SISTEM]" -ForegroundColor Cyan
Write-Host "  - VM Aktif Saat Ini : $($runningVms.Count) VM $(if ($runningVms.Count -gt 0) { '(akan dimatikan bersih di Tahap 1)' } else { '(sudah 0 VM)' })" -ForegroundColor $(if ($runningVms.Count -gt 0) { "Yellow" } else { "Green" })
Write-Host "  - HostSheetBridge   : $hostStatus" -ForegroundColor $(if ($hostWarn) { "Yellow" } else { "Green" })
Write-Host "  - Mode Restart PC   : $(if ($SkipReboot) { 'SKIP (-SkipReboot)' } else { "RESTART OTOMATIS + Auto-Resume (${BootWaitSec}s setelah login Windows)" })" -ForegroundColor Cyan
Write-Host ""

# Unduh dulu skrip Tahap 3+4 (PB Update v2.2 + Open VM v7.5) & jalankan Preview -DryRun agar user lihat daftar PB & VM sebelum restart!
New-Item -ItemType Directory -Path $HOST_DIR -Force | Out-Null
$previewPbScript = if ($DryRun) { Join-Path $env:TEMP "preview_pb_open_$PB_OPEN_COMMIT.ps1" } else { $STAGE2_PB }
try {
    Invoke-WebRequest -Uri $PB_OPEN_URL -OutFile $previewPbScript -UseBasicParsing -TimeoutSec 60 -ErrorAction Stop
} catch {
    Write-Host "[ERROR] Gagal mengunduh skrip Tahap 3+4 ($PB_OPEN_URL): $($_.Exception.Message)" -ForegroundColor Red
    exit 1
}

Write-Host "[PREVIEW TAHAP 3 & 4 (PB LAUNCHER + DAFTAR VM TARGET)]" -ForegroundColor Cyan
$prevArgs = @{
    DryRun          = $true
    DelaySec        = $DelaySec
    RoomDelaySec    = $RoomDelaySec
    StuckTimeoutSec = $StuckTimeoutSec
    MaxRetry        = $MaxRetry
    RetryWaitSec    = $RetryWaitSec
}
if (-not [string]::IsNullOrWhiteSpace($LauncherPath)) { $prevArgs["LauncherPath"] = $LauncherPath }
if (-not [string]::IsNullOrWhiteSpace($Folders))      { $prevArgs["Folders"]      = $Folders }
if ($MaxFolders -gt 0) { $prevArgs["MaxFolders"] = $MaxFolders }
if ($TargetVm -gt 0)   { $prevArgs["TargetVm"]   = $TargetVm }

# Jalankan Preview (menjaga warna konsol asli) lalu cek log V7.5 untuk MULTI-FOLDER GUARD sebelum restart PC!
& $previewPbScript @prevArgs

$v75LogPath = Join-Path $HOST_DIR "open_vm_v75_test.log"
if ((Test-Path $v75LogPath) -and [string]::IsNullOrWhiteSpace($Folders)) {
    $v75LogTxt = Get-Content -Path $v75LogPath -Raw -Encoding UTF8 -ErrorAction SilentlyContinue
    if ($v75LogTxt -match 'MULTI-FOLDER GUARD') {
        Write-Host ""
        Write-Host "[STOP AMAN SEBELUM RESTART!] PC ini punya >= 3 folder aktif!" -ForegroundColor Red
        Write-Host "  Jalankan ulang dengan parameter -Folders `"NamaFolder1,NamaFolder2`" (mis. -Folders `"VM KE 1,VM KE 2`") agar tidak salah menyalakan folder setelah restart!" -ForegroundColor Yellow
        exit 1
    }
}

if ($DryRun) {
    Write-Host ""
    Write-Host "[DRY-RUN SELESAI] 0 VM dimatikan, PC TIDAK direstart, 0 jadwal dipasang." -ForegroundColor Cyan
    exit 0
}

# Konfirmasi 1x di awal sebelum mematikan VM & restart PC
if (-not $NoPrompt) {
    Write-Host ""
    Write-Host "============================================================================" -ForegroundColor Yellow
    Write-Host "  PERHATIAN: PC ini akan:" -ForegroundColor Yellow
    Write-Host "   1) Mematikan $($runningVms.Count) VM yang sedang menyala" -ForegroundColor Yellow
    if (-not $SkipReboot) {
        Write-Host "   2) MERESTART WINDOWS secara otomatis!" -ForegroundColor Yellow
        Write-Host "   3) Setelah masuk Windows, otomatis buka Z-Launcher -> update PB -> Open VM v7.5" -ForegroundColor Yellow
    } else {
        Write-Host "   2) (Skip Restart PC) Langsung buka Z-Launcher -> update PB -> Open VM v7.5" -ForegroundColor Yellow
    }
    Write-Host "  (Pastikan Windows di PC ini Auto-Login ke Desktop, tidak nyangkut layar password!)" -ForegroundColor Cyan
    Write-Host "============================================================================" -ForegroundColor Yellow
    $ans = Read-Host "Siap jalankan pengetesan FULL 4 TAHAP sekarang? Ketik Y lalu Enter (selain Y = batal)"
    if ($ans.Trim() -notmatch '^[Yy]$') {
        Write-Host "[DIBATALKAN USER] 0 VM dimatikan, PC tidak direstart." -ForegroundColor Yellow
        exit 0
    }
}

function Write-TestLog([string]$msg, [ConsoleColor]$col = [ConsoleColor]::Gray) {
    $line = "[$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')] $msg"
    Write-Host $line -ForegroundColor $col
    try { Add-Content -Path $LOG_FILE -Value $line -Encoding UTF8 } catch {}
}

Set-Content -Path $LOG_FILE -Value "=== TEST FULL 4 TAHAP MT STARTED $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') ===" -Encoding UTF8

# ============================================================================
# TAHAP 1: MATIKAN SEMUA VM DENGAN BERSIH
# ============================================================================
Write-Host ""
Write-TestLog "================ [TAHAP 1/4: MATIKAN SEMUA VM] ================" Cyan

# Tutup PB Launcher / Z-Launcher dulu jika ada yg terbuka
foreach ($pn in @("ZLauncher", "Z-Launcher", "PBLauncher", "ZSelfUpdater", "PointBlank")) {
    Get-Process -Name $pn -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
}

if ($runningVms.Count -eq 0) {
    Write-TestLog "[OK] Saat ini sudah 0 VM menyala -> lanjut!" Green
}
else {
    Write-TestLog "Mematikan $($runningVms.Count) VM aktif langsung mode HARD (6 VM paralel, cepat)..." Yellow
    for ($i = 0; $i -lt $runningVms.Count; $i += 6) {
        $batch = $runningVms[$i..([Math]::Min($i + 5, $runningVms.Count - 1))]
        $jobs = @()
        foreach ($vmx in $batch) {
            $jobs += Start-Job -ScriptBlock {
                param($vmrunExe, $vmxPath)
                function RunRaw($exe, $a, $to) {
                    $psi = New-Object System.Diagnostics.ProcessStartInfo
                    $psi.FileName = $exe; $psi.Arguments = $a; $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
                    $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
                    $p = [System.Diagnostics.Process]::Start($psi)
                    if (-not $p.WaitForExit($to)) { try { $p.Kill() } catch {}; return "Error: Timeout" }
                    return ($p.StandardOutput.ReadToEnd() + " " + $p.StandardError.ReadToEnd()).Trim()
                }
                $nm = [System.IO.Path]::GetFileNameWithoutExtension($vmxPath)
                $rHard = RunRaw $vmrunExe "-T ws stop `"$vmxPath`" hard" 15000
                return [PSCustomObject]@{ Name = $nm; Mode = "HARD"; Msg = $rHard }
            } -ArgumentList $vmrun, $vmx
        }
        $resList = $jobs | Wait-Job -Timeout 25 | Receive-Job
        $jobs | Remove-Job -Force -ErrorAction SilentlyContinue
        foreach ($r in $resList) {
            Write-TestLog "  [OFF/HARD] $($r.Name)" Green
        }
    }

    # Verifikasi ulang jika ada sisa VM yang bandel -> stop hard lagi!
    Start-Sleep -Seconds 2
    $leftover = Get-RunningVms $vmrun
    if ($leftover.Count -gt 0) {
        Write-TestLog "[WARN] Masih ada $($leftover.Count) VM tersisa -> stop hard ulang..." Yellow
        foreach ($vmx in $leftover) {
            Invoke-VmrunRaw $vmrun "-T ws stop `"$vmx`" hard" 15000 | Out-Null
            Write-TestLog "  [OFF/HARD] $([System.IO.Path]::GetFileNameWithoutExtension($vmx))" Yellow
        }
        Start-Sleep -Seconds 2
    }

    # Tunggu sampai semua proses vmware-vmx benar-benar exit (maks 15 detik, jika masih bandel langsung kill paksa)
    for ($w = 0; $w -lt 15; $w++) {
        $vmxProcs = Get-Process -Name "vmware-vmx" -ErrorAction SilentlyContinue
        if (-not $vmxProcs -or $vmxProcs.Count -eq 0) { break }
        Start-Sleep -Seconds 1
    }
    $stubborn = Get-Process -Name "vmware-vmx" -ErrorAction SilentlyContinue
    if ($stubborn) {
        Write-TestLog "[HARD-KILL] Memaksa kill $($stubborn.Count) proses vmware-vmx tersisa..." Yellow
        $stubborn | Stop-Process -Force -ErrorAction SilentlyContinue
        Start-Sleep -Seconds 2
    }
    $finalRunning = Get-RunningVms $vmrun
    Write-TestLog "[VERIFIKASI] VM tersisa menyala: $($finalRunning.Count) | Proses vmware-vmx: $((Get-Process -Name 'vmware-vmx' -ErrorAction SilentlyContinue | Measure-Object).Count)" Green
}

# Tutup jendela GUI vmware.exe dengan bersih jika 0 vmware-vmx menyala
if ((Get-Process -Name "vmware-vmx" -ErrorAction SilentlyContinue | Measure-Object).Count -eq 0) {
    Get-Process -Name "vmware" -ErrorAction SilentlyContinue | ForEach-Object {
        try { $_.CloseMainWindow() | Out-Null } catch {}
    }
    Start-Sleep -Seconds 3
    Get-Process -Name "vmware" -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    Write-TestLog "[OK] Jendela VMware Workstation ditutup bersih." Green
}

# ============================================================================
# TAHAP 2: PASANG ONE-SHOT AUTO-RESUME & RESTART PC (ATAU LANJUT LANGSUNG JIKA -SkipReboot)
# ============================================================================
if ($SkipReboot) {
    Write-Host ""
    Write-TestLog "================ [TAHAP 2/4: SKIP RESTART (-SkipReboot)] ================" Yellow
    Write-TestLog "Langsung menjalankan Tahap 3 (Z-Launcher) -> Tahap 4 (Open VM v7.5)..." Cyan
    $runArgs = @{
        DelaySec        = $DelaySec
        RoomDelaySec    = $RoomDelaySec
        StuckTimeoutSec = $StuckTimeoutSec
        MaxRetry        = $MaxRetry
        RetryWaitSec    = $RetryWaitSec
        NoPrompt        = $true
    }
    if (-not [string]::IsNullOrWhiteSpace($LauncherPath)) { $runArgs["LauncherPath"] = $LauncherPath }
    if (-not [string]::IsNullOrWhiteSpace($Folders))      { $runArgs["Folders"]      = $Folders }
    if ($MaxFolders -gt 0) { $runArgs["MaxFolders"] = $MaxFolders }
    if ($TargetVm -gt 0)   { $runArgs["TargetVm"]   = $TargetVm }
    & $STAGE2_PB @runArgs
    exit $LASTEXITCODE
}

Write-Host ""
Write-TestLog "================ [TAHAP 2/4: JADWAL PASCA-RESTART + RESTART PC] ================" Cyan

# Cache juga TEST_OPEN_VM_V75.ps1 ke TEMP & Host folder sebelum reboot
$cachedV75 = Join-Path $HOST_DIR "stage2_open_vm_v75_$V75_COMMIT.ps1"
try { Invoke-WebRequest -Uri $V75_URL -OutFile $cachedV75 -UseBasicParsing -TimeoutSec 60 -ErrorAction Stop } catch {}

# Bangun argumen untuk Stage 2 (di-escape aman)
$escLauncher = $LauncherPath.Replace("'", "''")
$escFolders  = $Folders.Replace("'", "''")
$escStage2Pb = $STAGE2_PB.Replace("'", "''")
$escLogFile  = $LOG_FILE.Replace("'", "''")
$escTaskName = $TASK_NAME.Replace("'", "''")

$stage2Code = @"
`$ErrorActionPreference = 'Continue'
`$host.UI.RawUI.WindowTitle = 'AUTO-RESUME TES FULL MT (TAHAP 3: Z-LAUNCHER -> TAHAP 4: OPEN VM v7.5)'

function LogS2([string]`$m, [ConsoleColor]`$c = [ConsoleColor]::Cyan) {
    `$line = "[`$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')] [PASCA-RESTART] `$m"
    Write-Host `$line -ForegroundColor `$c
    try { Add-Content -Path '$escLogFile' -Value `$line -Encoding UTF8 } catch {}
}

Write-Host '============================================================================' -ForegroundColor Cyan
Write-Host '  AUTO-RESUME PASCA-RESTART WINDOWS (TAHAP 3: Z-LAUNCHER -> TAHAP 4: OPEN VM)' -ForegroundColor Cyan
Write-Host '============================================================================' -ForegroundColor Cyan

# 1. Hapus Scheduled Task One-Shot segera agar TIDAK pernah jalan 2x di restart berikutnya!
try {
    if (Get-Command Unregister-ScheduledTask -ErrorAction SilentlyContinue) {
        Unregister-ScheduledTask -TaskName '$escTaskName' -Confirm:`$false -ErrorAction SilentlyContinue
    }
    cmd.exe /c "schtasks /Delete /TN $escTaskName /F >nul 2>&1" | Out-Null
    LogS2 'Scheduled Task one-shot dihapus bersih (tidak akan terulang di reboot berikutnya).' Green
} catch {}

# 2. Tunggu desktop & layanan VMware stabil setelah boot
LogS2 'Menunggu $BootWaitSec detik agar desktop, driver, & service VMware stabil setelah login...' Yellow
for (`$s = $BootWaitSec; `$s -gt 0; `$s -= 5) {
    `$step = [Math]::Min(5, `$s)
    Write-Host "  ... siap dalam `$s detik" -ForegroundColor DarkGray
    Start-Sleep -Seconds `$step
}

# 3. Tunggu koneksi internet siap (maks 90 detik) agar Z-Launcher tidak gagal konek server!
LogS2 'Mengecek kesiapan koneksi internet (pointblank.id / github)...' Cyan
`$netOk = `$false
for (`$n = 1; `$n -le 30; `$n++) {
    try {
        `$tcp = New-Object System.Net.Sockets.TcpClient
        `$ar = `$tcp.BeginConnect('raw.githubusercontent.com', 443, `$null, `$null)
        if (`$ar.AsyncWaitHandle.WaitOne(2500, `$false) -and `$tcp.Connected) {
            `$tcp.Close()
            `$netOk = `$true
            break
        }
        `$tcp.Close()
    } catch {}
    Write-Host "  [NET] Menunggu internet aktif (`$n/30)..." -ForegroundColor Yellow
    Start-Sleep -Seconds 3
}
if (`$netOk) { LogS2 'Koneksi internet AKTIF (OK)!' Green }
else { LogS2 'WARN: Cek internet timeout 90s, tetap mencoba menjalankan Z-Launcher...' Yellow }

# 4. Jalankan Tahap 3 (Update PB Launcher v2.2) -> langsung sambung Tahap 4 (Open VM v7.5) TANPA prompt!
LogS2 'Memulai TAHAP 3 (Z-Launcher Auto-Update v2.2) -> TAHAP 4 (Open VM v7.5)...' Green
`$runArgs = @{
    DelaySec        = $DelaySec
    RoomDelaySec    = $RoomDelaySec
    StuckTimeoutSec = $StuckTimeoutSec
    MaxRetry        = $MaxRetry
    RetryWaitSec    = $RetryWaitSec
    NoPrompt        = `$true
}
if (-not [string]::IsNullOrWhiteSpace('$escLauncher')) { `$runArgs['LauncherPath'] = '$escLauncher' }
if (-not [string]::IsNullOrWhiteSpace('$escFolders'))  { `$runArgs['Folders']      = '$escFolders' }
if ($MaxFolders -gt 0) { `$runArgs['MaxFolders'] = $MaxFolders }
if ($TargetVm -gt 0)   { `$runArgs['TargetVm']   = $TargetVm }

& '$escStage2Pb' @runArgs
`$exitCode = `$LASTEXITCODE

Write-Host ''
LogS2 "SEMUA 4 TAHAP SELESAI! (ExitCode=`$exitCode | Log: $escLogFile)" `$(if (`$exitCode -eq 0) { [ConsoleColor]::Green } else { [ConsoleColor]::Yellow })
Write-Host '============================================================================' -ForegroundColor Green
Write-Host '  Jendela ini sengaja dibiarkan terbuka agar kamu bisa cek hasil log-nya.' -ForegroundColor Cyan
Write-Host '============================================================================' -ForegroundColor Green
"@

Set-Content -Path $STAGE2_RUN -Value $stage2Code -Encoding UTF8
Write-TestLog "[OK] Skrip auto-resume pasca-restart disimpan: $STAGE2_RUN" Green

# Pasang Scheduled Task One-Shot (ONLOGON + InteractiveToken + HighestAvailable -> TANPA prompt password & TANPA UAC!)
$currentUser = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name
$psArgs = "-NoExit -ExecutionPolicy Bypass -File `"$STAGE2_RUN`""

# Bersihkan task lama tanpa memicu NativeCommandError saat task belum ada!
$prevEap = $ErrorActionPreference
$ErrorActionPreference = "Continue"
try {
    if (Get-Command Unregister-ScheduledTask -ErrorAction SilentlyContinue) {
        Unregister-ScheduledTask -TaskName $TASK_NAME -Confirm:$false -ErrorAction SilentlyContinue
    }
    cmd.exe /c "schtasks /Delete /TN `"$TASK_NAME`" /F >nul 2>&1" | Out-Null
} catch {}
$ErrorActionPreference = $prevEap

$taskRegistered = $false

try {
    if (Get-Command Register-ScheduledTask -ErrorAction SilentlyContinue) {
        $act  = New-ScheduledTaskAction -Execute "powershell.exe" -Argument $psArgs -WorkingDirectory $HOST_DIR
        $trig = New-ScheduledTaskTrigger -AtLogOn -User $currentUser
        $prin = New-ScheduledTaskPrincipal -UserId $currentUser -LogonType Interactive -RunLevel Highest
        $sett = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Hours 4)
        Register-ScheduledTask -TaskName $TASK_NAME -Action $act -Trigger $trig -Principal $prin -Settings $sett -Force | Out-Null
        $taskRegistered = $true
    }
} catch {
    Write-TestLog "[WARN] Register-ScheduledTask gagal ($($_.Exception.Message)) -> fallback XML schtasks..." Yellow
}

if (-not $taskRegistered) {
    $xmlEscUser = [System.Security.SecurityElement]::Escape($currentUser)
    $xmlEscArgs = [System.Security.SecurityElement]::Escape($psArgs)
    $xmlEscDir  = [System.Security.SecurityElement]::Escape($HOST_DIR)
    $xmlPath    = Join-Path $HOST_DIR "stage2_task.xml"
    $taskXml = @"
<?xml version="1.0" encoding="UTF-16"?>
<Task version="1.2" xmlns="http://schemas.microsoft.com/windows/2004/02/mit/task">
  <Triggers>
    <LogonTrigger>
      <Enabled>true</Enabled>
      <UserId>$xmlEscUser</UserId>
    </LogonTrigger>
  </Triggers>
  <Principals>
    <Principal id="Author">
      <UserId>$xmlEscUser</UserId>
      <LogonType>InteractiveToken</LogonType>
      <RunLevel>HighestAvailable</RunLevel>
    </Principal>
  </Principals>
  <Settings>
    <MultipleInstancesPolicy>IgnoreNew</MultipleInstancesPolicy>
    <DisallowStartIfOnBatteries>false</DisallowStartIfOnBatteries>
    <StopIfGoingOnBatteries>false</StopIfGoingOnBatteries>
    <ExecutionTimeLimit>PT4H</ExecutionTimeLimit>
    <Enabled>true</Enabled>
  </Settings>
  <Actions Context="Author">
    <Exec>
      <Command>powershell.exe</Command>
      <Arguments>$xmlEscArgs</Arguments>
      <WorkingDirectory>$xmlEscDir</WorkingDirectory>
    </Exec>
  </Actions>
</Task>
"@
    Set-Content -Path $xmlPath -Value $taskXml -Encoding Unicode
    $prevEap2 = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    $schOut = & schtasks.exe /Create /TN $TASK_NAME /XML $xmlPath /F 2>&1
    $schCode = $LASTEXITCODE
    $ErrorActionPreference = $prevEap2
    Remove-Item $xmlPath -Force -ErrorAction SilentlyContinue
    if ($schCode -eq 0) { $taskRegistered = $true }
    else { Write-TestLog "[ERROR] schtasks XML gagal: $schOut" Red }
}

if (-not $taskRegistered) {
    Write-TestLog "[ERROR] Gagal membuat Scheduled Task '$TASK_NAME'. PC TIDAK direstart agar aman!" Red
    exit 1
}
Write-TestLog "[OK] Scheduled Task One-Shot '$TASK_NAME' terpasang untuk '$currentUser' (Admin + Interaktif, 0 prompt password)!" Green

Write-Host ""
Write-TestLog "PC akan RESTART dalam 8 detik... (Tekan Ctrl+C dalam 8 detik untuk membatalkan restart)" Yellow
for ($c = 8; $c -ge 1; $c--) {
    Write-Host "  Restart dalam $c detik..." -ForegroundColor Yellow
    Start-Sleep -Seconds 1
}

Write-TestLog "Mengirim perintah Restart PC sekarang (shutdown /r /t 2 /f)..." Cyan
& shutdown.exe /r /t 2 /f /c "Bot Tes Full MT: Restart PC -> Auto Z-Launcher -> Auto Open VM v7.5"
