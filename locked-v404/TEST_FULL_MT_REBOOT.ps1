param(
    [string]$LauncherPath = "",
    [string]$Folders = "",
    [int]$MaxFolders = 0,
    [int]$TargetVm = 0,
    [int]$DelaySec = 4,
    [int]$RoomDelaySec = 18,
    [int]$BootWaitSec = 35,
    [int]$StuckTimeoutSec = 120,
    [int]$MaxRetry = 6,
    [int]$RetryWaitSec = 15,
    [int]$MtRetryIntervalMin = 10,
    [int]$MaxRebootUptimeSec = 120,
    [ValidateSet("MT_PB", "OWNER", "AUTO_REBOOT")]
    [string]$TriggerReason = "MT_PB",
    [switch]$InstallPermanentAutoBoot,
    [switch]$UninstallPermanentAutoBoot,
    [switch]$SkipReboot,
    [switch]$DryRun,
    [switch]$NoPrompt
)

$ErrorActionPreference = "Stop"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$PB_OPEN_COMMIT = "f19796e1d42f37a8b0427fa338e9ac2f677dba1d"
$PB_OPEN_SHORT  = $PB_OPEN_COMMIT.Substring(0,7)
$PB_OPEN_URL    = "https://raw.githubusercontent.com/densus23m-tech/neodygi/$PB_OPEN_COMMIT/locked-v404/TEST_PB_UPDATE_DAN_OPEN_VM.ps1"
$V83_COMMIT     = "3e42f066ffa451abce9efc73cc2fab89d1385626"
$V83_SHORT      = $V83_COMMIT.Substring(0,7)
$V83_URL        = "https://raw.githubusercontent.com/densus23m-tech/neodygi/$V83_COMMIT/locked-v404/TEST_OPEN_VM_V8.ps1"
$SAFE_HOST_SHAS = @(
    "c4f16a3eca320902df7f19c6fcdb52c520ceadd28eb029388fc5ce593d1ed55c", # v4.1.12
    "e3cfcb47377dddf4b70e96af209c74ecbf9c30677907667f4af52cd6f8dc9c5d", # v4.1.13
    "c6b925d36a4c31767dfb49cf571ff8ea358d9a96d340ed28507675ebf27ec842", # v4.1.14
    "344248508214794af70917ffc8d8c8fc9e3f4b0bec7996e2e232de566328423a", # v4.1.15
    "7b8d98e811f30ffdbd4234da8b1e7e595976491c17938054e34c909e9a6fdc1c", # v4.1.25
    "d9c494218ce2950221c48fd237745974ba4bcb4945215dee1414199c0368b2b1", # v4.1.27
    "cda92289b8372be2f2799a9236298a76e0d35807caf1170a3841a3d616055684", # v4.1.29
    "11ebd8175c1d938c269d45c8a89afa10599b9379a63406cf25a7bdb08070c02e"  # v4.1.30
)

$DOCS_DIR   = [Environment]::GetFolderPath("MyDocuments")
$HOST_DIR   = Join-Path $DOCS_DIR "VMwareBot\Host"
$TASK_NAME  = if ($InstallPermanentAutoBoot -or $UninstallPermanentAutoBoot) { "PB_AutoBoot_PbOpenVm_V85" } else { "PB_TestFullMt_OneShot" }
$STAGE2_PB  = Join-Path $HOST_DIR "stage2_pb_open_vm_$PB_OPEN_SHORT.ps1"
$STAGE2_RUN = Join-Path $HOST_DIR $(if ($InstallPermanentAutoBoot) { "autoboot_pb_open_vm_v85.ps1" } else { "stage2_resume_mt.ps1" })
$LOG_FILE   = Join-Path $HOST_DIR "test_full_mt_reboot.log"

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)

Write-Host "============================================================================" -ForegroundColor Cyan
Write-Host "  BOT PASCA-RESTART (<2 MNT) & FULL MT v2.1 (Z-LAUNCHER v2.2 -> OPEN VM v8.5)" -ForegroundColor Cyan
Write-Host "  Aturan Resmi Open Semua VM HANYA diizinkan saat:" -ForegroundColor Yellow
Write-Host "    1) PC habis restart dengan CPU Up Time < ${MaxRebootUptimeSec} detik (2 menit)" -ForegroundColor Green
Write-Host "    2) Maintenance PB (MT_PB)" -ForegroundColor Green
Write-Host "    3) Perintah langsung Owner (OWNER)" -ForegroundColor Green
Write-Host "  - Opsi  : -InstallPermanentAutoBoot untuk pasang otomatis pasca-restart (<2m)!" -ForegroundColor Yellow
Write-Host "  - Admin : $(if ($isAdmin) { 'YA' } else { 'TIDAK!' })" -ForegroundColor $(if ($isAdmin) { "Cyan" } else { "Red" })
Write-Host "============================================================================" -ForegroundColor Cyan
Write-Host ""

if ($UninstallPermanentAutoBoot) {
    $prevEapU = $ErrorActionPreference; $ErrorActionPreference = "Continue"
    foreach ($tn in @("PB_AutoBoot_PbOpenVm_V85", "PB_AutoBoot_PbOpenVm_V83")) {
        try {
            if (Get-Command Unregister-ScheduledTask -ErrorAction SilentlyContinue) {
                Unregister-ScheduledTask -TaskName $tn -Confirm:$false -ErrorAction SilentlyContinue
            }
            cmd.exe /c "schtasks /Delete /TN `"$tn`" /F >nul 2>&1" | Out-Null
        } catch {}
    }
    $ErrorActionPreference = $prevEapU
    Write-Host "[OK] Jadwal Auto-Boot permanen (V85/V83) sudah dihapus." -ForegroundColor Green
    exit 0
}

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
        if ($SAFE_HOST_SHAS -contains $hSha) {
            $hostStatus = "v4.1.12+ (AutoOpenVm=OFF -> AMAN tidak bentrok saat boot!)"
        } else {
            $hostStatus = "Versi lama (SHA berbeda dari v4.1.12+ -> hati-hati AutoOpenVm mungkin masih ON!)"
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

# Konfirmasi 1x di awal sebelum mematikan VM & restart PC (tidak perlu tanya jika hanya -InstallPermanentAutoBoot!)
if (-not $NoPrompt -and -not $InstallPermanentAutoBoot) {
    Write-Host ""
    Write-Host "============================================================================" -ForegroundColor Yellow
    Write-Host "  PERHATIAN: PC ini akan:" -ForegroundColor Yellow
    Write-Host "   1) Mematikan $($runningVms.Count) VM yang sedang menyala" -ForegroundColor Yellow
    if (-not $SkipReboot) {
        Write-Host "   2) MERESTART WINDOWS secara otomatis!" -ForegroundColor Yellow
        Write-Host "   3) Setelah masuk Windows, otomatis buka Z-Launcher -> update PB -> Open VM v8.5" -ForegroundColor Yellow
    } else {
        Write-Host "   2) (Skip Restart PC) Langsung buka Z-Launcher -> update PB -> Open VM v8.5" -ForegroundColor Yellow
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
# TAHAP 1: MATIKAN SEMUA VM (SKIP jika -InstallPermanentAutoBoot -> 0 VM disentuh!)
# ============================================================================
if (-not $InstallPermanentAutoBoot) {
Write-Host ""
Write-TestLog "================ [TAHAP 1/4: MATIKAN SEMUA VM] ================" Cyan

# GUARD KHUSUS PC SCRAPE 2: Simpan daftar VM aktif (1..10 VM) sebelum dimatikan & reboot PC!
try {
    $s2PcNm = ""
    $s2CfgP = Join-Path $HOST_DIR "config.ini"
    if (Test-Path -LiteralPath $s2CfgP) {
        foreach ($cln in [System.IO.File]::ReadAllLines($s2CfgP, [System.Text.Encoding]::UTF8)) {
            if ($cln.Trim() -match '^PcName\s*=\s*(.+)$') { $s2PcNm = $Matches[1].Trim(); break }
        }
    }
    if ((($s2PcNm -match '(?i)\bSCRAPE\s*2\b') -or ($env:COMPUTERNAME -match '(?i)\bSCRAPE\s*2\b')) -and $runningVms.Count -ge 1 -and $runningVms.Count -le 10) {
        $cleanVmx = @($runningVms | Where-Object { $_ -and (Test-Path -LiteralPath $_) } | ForEach-Object { [System.IO.Path]::GetFullPath($_) } | Select-Object -Unique)
        if ($cleanVmx.Count -ge 1 -and $cleanVmx.Count -le 10) {
            $s2Payload = [ordered]@{ pcName = "PC SCRAPE 2"; maxVms = 10; updatedAt = (Get-Date -Format "yyyy-MM-dd HH:mm:ss"); source = "FULL_MT_REBOOT"; vmxPaths = $cleanVmx } | ConvertTo-Json -Depth 4
            [System.IO.File]::WriteAllText((Join-Path $HOST_DIR "scrape2_active_vms.json"), $s2Payload, (New-Object System.Text.UTF8Encoding($false)))
            [System.IO.File]::WriteAllLines((Join-Path $HOST_DIR "active_vms_snapshot.txt"), $cleanVmx, (New-Object System.Text.UTF8Encoding($false)))
            Write-TestLog "[PC SCRAPE 2 GUARD] Tersimpan $($cleanVmx.Count) VM aktif ke scrape2_active_vms.json sebelum reboot!" Magenta
        }
    }
} catch {}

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
} # end if (-not $InstallPermanentAutoBoot)

# ============================================================================
# TAHAP 2: PASANG ONE-SHOT / PERMANEN AUTO-BOOT & RESTART PC
# ============================================================================
if ($SkipReboot -and -not $InstallPermanentAutoBoot) {
    Write-Host ""
    Write-TestLog "================ [TAHAP 2/4: SKIP RESTART (-SkipReboot)] ================" Yellow
    Write-TestLog "Langsung menjalankan Tahap 3 (Z-Launcher) -> Tahap 4 (Open VM v8.3)..." Cyan
    $runArgs = @{
        DelaySec           = $DelaySec
        RoomDelaySec       = $RoomDelaySec
        StuckTimeoutSec    = $StuckTimeoutSec
        MaxRetry           = $MaxRetry
        RetryWaitSec       = $RetryWaitSec
        TriggerReason      = $TriggerReason
        MaxRebootUptimeSec = $MaxRebootUptimeSec
        NoPrompt           = $true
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

# Cache juga TEST_OPEN_VM_V8.ps1 (v8.3) ke Host folder sebelum reboot
$cachedV83 = Join-Path $HOST_DIR "stage2_open_vm_v83_$V83_SHORT.ps1"
try { Invoke-WebRequest -Uri $V83_URL -OutFile $cachedV83 -UseBasicParsing -TimeoutSec 60 -ErrorAction Stop } catch {}

$escLauncher = $LauncherPath.Replace("'", "''")
$escFolders  = $Folders.Replace("'", "''")
$escStage2Pb = $STAGE2_PB.Replace("'", "''")
$escLogFile  = $LOG_FILE.Replace("'", "''")
$escTaskName = $TASK_NAME.Replace("'", "''")
$keepPermanent = [bool]$InstallPermanentAutoBoot

$stage2Trigger = if ($keepPermanent) { "AUTO_REBOOT" } else { $TriggerReason }
$deleteSelfBlock = if ($keepPermanent) {
    "LogS2 'Mode Auto-Boot PERMANEN aktif (SYARAT KERAS: hanya jalan jika PC habis restart CPU Up Time < $MaxRebootUptimeSec detik & 0 VM nyala).' Cyan"
} else {
@"
try {
    if (Get-Command Unregister-ScheduledTask -ErrorAction SilentlyContinue) {
        Unregister-ScheduledTask -TaskName '$escTaskName' -Confirm:`$false -ErrorAction SilentlyContinue
    }
    cmd.exe /c "schtasks /Delete /TN $escTaskName /F >nul 2>&1" | Out-Null
    LogS2 'Scheduled Task one-shot dihapus bersih (tidak akan terulang di reboot berikutnya).' Green
} catch {}
"@
}

$uptimeGuardBlock = if ($keepPermanent) {
@"
# 0. CEK CPU UP TIME DI DETIK KE-0 (SYARAT #1: PC HABIS RESTART CPU TIME < $MaxRebootUptimeSec DETIK / 2 MENIT!)
if (`$bootUptimeSec -ge $MaxRebootUptimeSec) {
    LogS2 "[STOP AMAN - ATURAN OPEN SEMUA VM] CPU Up Time saat login = `${bootUptimeSec}s (>= $MaxRebootUptimeSec detik / 2 menit). Bukan kondisi habis restart -> 0 Z-Launcher, 0 VM dinyalakan!" Yellow
    exit 0
}
`$vmNow = @(Get-Process -Name 'vmware-vmx' -ErrorAction SilentlyContinue).Count
if (`$vmNow -gt 0) {
    LogS2 "[STOP AMAN - ATURAN OPEN SEMUA VM] Sudah ada `$vmNow VM menyala -> 0 VM disentuh!" Yellow
    exit 0
}
LogS2 "[LOLOS SYARAT #1] PC terkonfirmasi baru habis restart (CPU Up Time = `${bootUptimeSec}s < $MaxRebootUptimeSec detik, 0 VM nyala)!" Green
"@
} else {
    "LogS2 'Mode One-Shot ($stage2Trigger) | CPU Up Time saat login = ' + `$bootUptimeSec + 's -> lanjut prosedur MT PB...' Cyan"
}

$stage2Code = @"
`$ErrorActionPreference = 'Continue'
`$host.UI.RawUI.WindowTitle = 'AUTO-BOOT PASCA-RESTART (<2 MNT) -> Z-LAUNCHER v2.2 -> OPEN VM v8.5'

function LogS2([string]`$m, [ConsoleColor]`$c = [ConsoleColor]::Cyan) {
    `$line = "[`$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')] [PASCA-RESTART] `$m"
    Write-Host `$line -ForegroundColor `$c
    try { Add-Content -Path '$escLogFile' -Value `$line -Encoding UTF8 } catch {}
}

# Ukur CPU Up Time (detik) SEGERA di detik ke-0 sebelum BootWaitSec!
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

Write-Host '============================================================================' -ForegroundColor Cyan
Write-Host '  AUTO-BOOT PASCA-RESTART WINDOWS (Z-LAUNCHER v2.2 -> OPEN VM v8.5)' -ForegroundColor Cyan
Write-Host "  CPU Up Time saat login: `${bootUptimeSec}s | Batas reboot: < $MaxRebootUptimeSec detik (2 mnt)" -ForegroundColor Yellow
Write-Host '============================================================================' -ForegroundColor Cyan

# 0. Gerbang Syarat #1 (CPU Up Time < 2 menit & 0 VM menyala)
$uptimeGuardBlock

# 1. Atur lifecycle Scheduled Task (hapus jika one-shot, pertahankan jika permanen)
$deleteSelfBlock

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

# 4. Jalankan Tahap 3 (Update PB Launcher v2.2 + MT retry ${MtRetryIntervalMin}m) -> langsung sambung Tahap 4 (Open VM v8.5) TANPA prompt!
LogS2 'Memulai TAHAP 3 (Z-Launcher Auto-Update v2.2) -> TAHAP 4 (Open VM v8.5)...' Green
`$runArgs = @{
    DelaySec           = $DelaySec
    RoomDelaySec       = $RoomDelaySec
    StuckTimeoutSec    = $StuckTimeoutSec
    MaxRetry           = $MaxRetry
    RetryWaitSec       = $RetryWaitSec
    MtRetryIntervalMin = $MtRetryIntervalMin
    TriggerReason      = '$stage2Trigger'
    MaxRebootUptimeSec = $MaxRebootUptimeSec
    InitialUptimeSec   = `$bootUptimeSec
    NoPrompt           = `$true
}
if (-not [string]::IsNullOrWhiteSpace('$escLauncher')) { `$runArgs['LauncherPath'] = '$escLauncher' }
if (-not [string]::IsNullOrWhiteSpace('$escFolders'))  { `$runArgs['Folders']      = '$escFolders' }
if ($MaxFolders -gt 0) { `$runArgs['MaxFolders'] = $MaxFolders }
if ($TargetVm -gt 0)   { `$runArgs['TargetVm']   = $TargetVm }

& '$escStage2Pb' @runArgs
`$exitCode = `$LASTEXITCODE

Write-Host ''
LogS2 "SEMUA TAHAP PASCA-RESTART SELESAI! (ExitCode=`$exitCode | Log: $escLogFile)" `$(if (`$exitCode -eq 0) { [ConsoleColor]::Green } else { [ConsoleColor]::Yellow })
Start-Sleep -Seconds 5
"@

Set-Content -Path $STAGE2_RUN -Value $stage2Code -Encoding UTF8
Write-TestLog "[OK] Skrip auto-resume pasca-restart disimpan: $STAGE2_RUN" Green

# Pasang Scheduled Task (ONLOGON + InteractiveToken + HighestAvailable -> TANPA prompt password & TANPA UAC!)
$currentUser = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name
$psArgs = if ($keepPermanent) { "-ExecutionPolicy Bypass -File `"$STAGE2_RUN`"" } else { "-NoExit -ExecutionPolicy Bypass -File `"$STAGE2_RUN`"" }

# Bersihkan task lama (termasuk V83 legacy) tanpa memicu NativeCommandError saat task belum ada!
$prevEap = $ErrorActionPreference
$ErrorActionPreference = "Continue"
$tasksToClean = if ($keepPermanent) { @($TASK_NAME, "PB_AutoBoot_PbOpenVm_V83") } else { @($TASK_NAME) }
foreach ($tnClean in $tasksToClean) {
    try {
        if (Get-Command Unregister-ScheduledTask -ErrorAction SilentlyContinue) {
            Unregister-ScheduledTask -TaskName $tnClean -Confirm:$false -ErrorAction SilentlyContinue
        }
        cmd.exe /c "schtasks /Delete /TN `"$tnClean`" /F >nul 2>&1" | Out-Null
    } catch {}
}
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
Write-TestLog "[OK] Scheduled Task '$TASK_NAME' terpasang untuk '$currentUser' (Admin + Interaktif, 0 prompt password)!" Green

if ($InstallPermanentAutoBoot) {
    Write-Host ""
    Write-TestLog "[SELESAI PASANG AUTO-BOOT PERMANEN v2.1] PC TIDAK direstart sekarang." Green
    Write-TestLog "Aturan aktif: hanya otomatis Z-Launcher + Open VM v8.5 jika PC habis restart (CPU Up Time < ${MaxRebootUptimeSec} detik / 2 menit) & 0 VM nyala!" Cyan
    exit 0
}

Write-Host ""
Write-TestLog "PC akan RESTART dalam 8 detik... (Tekan Ctrl+C dalam 8 detik untuk membatalkan restart)" Yellow
for ($c = 8; $c -ge 1; $c--) {
    Write-Host "  Restart dalam $c detik..." -ForegroundColor Yellow
    Start-Sleep -Seconds 1
}

Write-TestLog "Mengirim perintah Restart PC sekarang (shutdown /r /t 2 /f)..." Cyan
& shutdown.exe /r /t 2 /f /c "Bot Pasca-MT v2.0: Restart PC -> Auto Z-Launcher -> Auto Open VM v8.3"


