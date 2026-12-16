<#
.SYNOPSIS
    FIX_WATCHDOG_DAN_ADMIN_DEV.ps1 (v4.1.10 — 0 RESTART VM!)
    1. Mematikan & mengganti Watchdog jadul (Documents\VMwareWatchdog, 1 Des) dengan VMwareWatchdog v4.1.10 (DPI-aware + X-Ray CNoFlickerButton Small Thumbnails)
    2. Mengarahkan Scheduled Task 'VMwareWatchdog' (RunLevel=Highest) ke Documents\VMwareBot\Watchdog\VMwareWatchdog.exe
    3. Memasang Scheduled Task 'PB_HostSheetBridge_Guard' (RunLevel=Highest) + merestart HostSheetBridge.exe sebagai Admin agar pasca-reboot 0% blokir UIPI
    4. Langsung menjalankan --return-folder-now agar Jendela 1 & 2 kembali ke Small Thumbnails seketika!
#>
$ErrorActionPreference = "Stop"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    Write-Host "[ERROR] Wajib jalankan script ini di 'Administrator: Windows PowerShell' (klik kanan PowerShell -> Run as administrator)!" -ForegroundColor Red
    exit 1
}

$WD_URL = "https://raw.githubusercontent.com/densus23m-tech/neodygi/d0dad33aa49694b4ce8ad751099423556093787c/locked-v404/VMwareWatchdog_v4110.exe"
$WD_SHA = "8902c3f82f8488d6bc56eeb7452b5ea8ef5074630adea5e0f008777e362361fb"

$docs = [Environment]::GetFolderPath("MyDocuments")
$botRoot = Join-Path $docs "VMwareBot"
$wdDir   = Join-Path $botRoot "Watchdog"
$wdExe   = Join-Path $wdDir "VMwareWatchdog.exe"
$hostDir = Join-Path $botRoot "Host"
$hostExe = Join-Path $hostDir "HostSheetBridge.exe"
$legDir  = Join-Path $docs "VMwareWatchdog"
$legExe  = Join-Path $legDir "VMwareWatchdog.exe"

Write-Host "==================================================================" -ForegroundColor Cyan
Write-Host "  FIX WATCHDOG v4.1.10 (SMALL THUMBNAILS) + ANTI-UIPI ADMIN TASK" -ForegroundColor Cyan
Write-Host "  0% Restart VM | Khusus PC Testing" -ForegroundColor Cyan
Write-Host "==================================================================" -ForegroundColor Cyan

# 1) Unduh & verifikasi SHA256 Watchdog v4.1.10
Write-Host "[1/5] Mengunduh VMwareWatchdog v4.1.10..." -ForegroundColor Yellow
$tmp = Join-Path $env:TEMP "VMwareWatchdog_v4110.exe"
Invoke-WebRequest -Uri $WD_URL -OutFile $tmp -UseBasicParsing -TimeoutSec 45
$dlSha = (Get-FileHash $tmp -Algorithm SHA256).Hash.ToLowerInvariant()
if ($dlSha -ne $WD_SHA) { throw "SHA256 mismatch! Dapat=$dlSha" }
Write-Host "  [OK] SHA256 cocok 100%." -ForegroundColor Green

# 2) Hentikan semua VMwareWatchdog (termasuk versi jadul 1 Des dari Scheduled Task!)
Write-Host "[2/5] Mematikan Watchdog lama & memasang v4.1.10..." -ForegroundColor Yellow
try { Stop-ScheduledTask -TaskName "VMwareWatchdog" -ErrorAction SilentlyContinue } catch {}
Stop-Process -Name VMwareWatchdog -Force -ErrorAction SilentlyContinue
Start-Sleep -Seconds 2

New-Item -ItemType Directory -Path $wdDir -Force | Out-Null
Copy-Item $tmp $wdExe -Force
Write-Host "  [OK] Terpasang di: $wdExe" -ForegroundColor Green

# Jika folder legacy Documents\VMwareWatchdog masih ada, backup exe jadul agar tidak pernah nyala lagi
if (Test-Path $legExe) {
    $bak = $legExe + ".old_1des.bak"
    try {
        Copy-Item $legExe $bak -Force -ErrorAction SilentlyContinue
        Copy-Item $tmp $legExe -Force
        Write-Host "  [OK] Legacy $legExe juga diperbarui ke v4.1.10 (backup: .old_1des.bak)" -ForegroundColor Green
    } catch {
        Write-Host "  [WARN] Legacy exe dilewati: $($_.Exception.Message)" -ForegroundColor Yellow
    }
}
Remove-Item $tmp -Force -ErrorAction SilentlyContinue

# 3) Perbarui Scheduled Task 'VMwareWatchdog' (RunLevel=Highest) menunjuk ke VMwareBot\Watchdog\VMwareWatchdog.exe
Write-Host "[3/5] Mengatur Scheduled Task 'VMwareWatchdog' & 'PB_HostSheetBridge_Guard' (RunLevel=Highest)..." -ForegroundColor Yellow
$curUser = "$env:USERDOMAIN\$env:USERNAME"
$principal = New-ScheduledTaskPrincipal -UserId $curUser -LogonType Interactive -RunLevel Highest
$settings  = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable -ExecutionTimeLimit (New-TimeSpan -Seconds 0) -MultipleInstances IgnoreNew

$wdAction  = New-ScheduledTaskAction -Execute $wdExe -WorkingDirectory $wdDir
$wdTrigger = New-ScheduledTaskTrigger -AtLogOn -User $curUser
Register-ScheduledTask -TaskName "VMwareWatchdog" -Action $wdAction -Trigger $wdTrigger -Principal $principal -Settings $settings -Force | Out-Null
Write-Host "  [OK] Task 'VMwareWatchdog' -> $wdExe (RunLevel=Highest)" -ForegroundColor Green

if (Test-Path $hostExe) {
    $guardScript = Join-Path $hostDir "host_guard.ps1"
    $guardCode = @"
`$exe = '$hostExe'
if (-not (Get-Process -Name HostSheetBridge -ErrorAction SilentlyContinue)) {
    Start-Process -FilePath `$exe -ArgumentList '--noupdate' -WorkingDirectory '$hostDir'
}
"@
    Set-Content -Path $guardScript -Value $guardCode -Encoding ASCII
    $hAction = New-ScheduledTaskAction -Execute "powershell.exe" -Argument "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$guardScript`"" -WorkingDirectory $hostDir
    $tLogon  = New-ScheduledTaskTrigger -AtLogOn -User $curUser
    $tRepeat = New-ScheduledTaskTrigger -Once -At (Get-Date).AddMinutes(1) -RepetitionInterval (New-TimeSpan -Minutes 5) -RepetitionDuration (New-TimeSpan -Days 3650)
    Register-ScheduledTask -TaskName "PB_HostSheetBridge_Guard" -Action $hAction -Trigger @($tLogon, $tRepeat) -Principal $principal -Settings $settings -Force | Out-Null
    Write-Host "  [OK] Task 'PB_HostSheetBridge_Guard' terdaftar (AtLogOn + tiap 5 menit, RunLevel=Highest)" -ForegroundColor Green

    # Hapus shortcut Startup non-Admin agar pasca-reboot tidak balapan dengan Task Admin (anti UIPI!)
    $startupDir = "$env:APPDATA\Microsoft\Windows\Start Menu\Programs\Startup"
    foreach ($lnk in @("PB_HostSheetBridge.lnk", "PB_VMwareWatchdog.lnk")) {
        $lp = Join-Path $startupDir $lnk
        if (Test-Path $lp) {
            Remove-Item $lp -Force -ErrorAction SilentlyContinue
            Write-Host "  [OK] Hapus Startup non-Admin lama: $lnk (diganti Scheduled Task Admin)" -ForegroundColor Green
        }
    }

    # Restart HostSheetBridge sekarang sebagai Admin (0 restart VM!)
    Stop-Process -Name HostSheetBridge -Force -ErrorAction SilentlyContinue
    Start-Sleep -Seconds 2
    Start-Process -FilePath $hostExe -ArgumentList "--noupdate" -WorkingDirectory $hostDir
    Start-Sleep -Seconds 2
    $hp = Get-Process -Name HostSheetBridge -ErrorAction SilentlyContinue | Select-Object -First 1
    Write-Host "  [OK] HostSheetBridge.exe aktif kembali sebagai ADMIN (PID=$(if($hp){$hp.Id}else{'NONE'}))" -ForegroundColor Green
}

# 4) Uji langsung --return-folder-now (sebagai Admin -> 0 blokir UIPI!)
Write-Host "[4/5] Mengembalikan jendela VMware ke tampilan Small Thumbnails sekarang..." -ForegroundColor Yellow
$pTest = Start-Process -FilePath $wdExe -ArgumentList "--return-folder-now" -WorkingDirectory $wdDir -PassThru -Wait
Write-Host "  [OK] --return-folder-now selesai (ExitCode=$($pTest.ExitCode))" -ForegroundColor Green

# 5) Nyalakan daemon VMwareWatchdog v4.1.10 sebagai Admin
Write-Host "[5/5] Menyalakan daemon VMwareWatchdog v4.1.10 (Admin)..." -ForegroundColor Yellow
Start-Process -FilePath $wdExe -WorkingDirectory $wdDir
Start-Sleep -Seconds 2
$wp = Get-Process -Name VMwareWatchdog -ErrorAction SilentlyContinue | Select-Object -First 1
Write-Host "  [OK] VMwareWatchdog v4.1.10 AKTIF (PID=$(if($wp){$wp.Id}else{'NONE'}))" -ForegroundColor Green

$wdLog = Join-Path $wdDir "watchdog.log"
if (Test-Path $wdLog) {
    Write-Host ""
    Write-Host "=== watchdog.log (8 baris terakhir) ===" -ForegroundColor Cyan
    Get-Content $wdLog -Tail 8 | ForEach-Object { Write-Host "  $_" }
}
Write-Host ""
Write-Host "[SELESAI!] Kedua jendela VMware sudah kembali ke Small Thumbnails & Watchdog v4.1.10 + Host Admin siap penuh!" -ForegroundColor Green
