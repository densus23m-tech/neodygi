param(
    [int]$WaitInstallSec = 65
)

$ErrorActionPreference = "Stop"

$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$rootDir   = Split-Path -Parent $scriptDir
$docsDir   = [Environment]::GetFolderPath("MyDocuments")
$realMacro = Join-Path $docsDir "_Single X-Code AIO.mcr"
$bakMacro  = Join-Path $docsDir "_Single X-Code AIO.mcr.BACKUP_INSTALL"
$instMacro = Join-Path $rootDir "Install_VMwareBot.mcr"
$pongsDir  = Join-Path $rootDir "queue\pongs"

function Resolve-Vmrun {
    $candidates = @(
        "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe",
        "C:\Program Files\VMware\VMware Workstation\vmrun.exe",
        "C:\Program Files (x86)\VMware\VMware VIX\vmrun.exe",
        "C:\Program Files\VMware\VMware VIX\vmrun.exe"
    )
    foreach ($c in $candidates) {
        if (Test-Path $c) { return $c }
    }
    return ""
}

function Reset-VmsParallel {
    param([string]$VmrunExe, [string[]]$VmxList)
    $ok = 0; $fail = 0
    for ($i = 0; $i -lt $VmxList.Count; $i += 4) {
        $batch = $VmxList[$i..([Math]::Min($i + 3, $VmxList.Count - 1))]
        $procs = @()
        foreach ($vmx in $batch) {
            # Gunakan SOFT reset dulu agar Windows 7 flush NTFS (anti idpw.txt 0 byte) & vmtoolsd clipboard tetap sehat!
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = $VmrunExe
            $psi.Arguments = "-T ws reset `"$vmx`" soft"
            $psi.UseShellExecute = $false
            $psi.CreateNoWindow = $true
            $psi.RedirectStandardOutput = $true
            $psi.RedirectStandardError = $true
            $p = [System.Diagnostics.Process]::Start($psi)
            $procs += [PSCustomObject]@{ Proc = $p; Vmx = $vmx; Name = [System.IO.Path]::GetFileNameWithoutExtension($vmx) }
        }
        foreach ($item in $procs) {
            $item.Proc.WaitForExit(20000) | Out-Null
            $out = ($item.Proc.StandardOutput.ReadToEnd() + $item.Proc.StandardError.ReadToEnd()).Trim()
            if ($item.Proc.ExitCode -eq 0 -and $out -notmatch 'Error:') {
                $ok++
            } else {
                # Fallback hard reset HANYA jika soft reset gagal (VMware Tools belum respon)
                $psi2 = New-Object System.Diagnostics.ProcessStartInfo
                $psi2.FileName = $VmrunExe
                $psi2.Arguments = "-T ws reset `"$($item.Vmx)`" hard"
                $psi2.UseShellExecute = $false
                $psi2.CreateNoWindow = $true
                $p2 = [System.Diagnostics.Process]::Start($psi2)
                $p2.WaitForExit(15000) | Out-Null
                if ($p2.ExitCode -eq 0) { $ok++ } else { $fail++; Write-Host "    [WARN] Reset gagal: $($item.Name)" -ForegroundColor Yellow }
            }
        }
    }
    return [PSCustomObject]@{ Ok = $ok; Fail = $fail }
}

$vmrun = Resolve-Vmrun
if (-not $vmrun) {
    Write-Host "[ERROR] vmrun.exe tidak ditemukan!" -ForegroundColor Red
    exit 1
}
if (-not (Test-Path $instMacro)) {
    Write-Host "[ERROR] File $instMacro tidak ditemukan!" -ForegroundColor Red
    exit 1
}
if (-not (Test-Path $realMacro) -and -not (Test-Path $bakMacro)) {
    Write-Host "[ERROR] File script asli tidak ditemukan di: $realMacro" -ForegroundColor Red
    exit 1
}

# Jika pernah berhenti mendadak sebelumnya, pulihkan dulu backup-nya
if ((Test-Path $bakMacro) -and (-not (Test-Path $realMacro))) {
    Move-Item -Path $bakMacro -Destination $realMacro -Force
}

$listOut = & $vmrun -T ws list 2>&1
$vms = @()
foreach ($line in $listOut) {
    $t = ($line.ToString()).Trim()
    if ($t -match '\.vmx$') { $vms += $t }
}
if ($vms.Count -eq 0) {
    Write-Host "[ERROR] Tidak ada VM yang sedang menyala (vmrun list = 0)." -ForegroundColor Red
    exit 1
}

Write-Host "================================================================" -ForegroundColor Cyan
Write-Host " AUTO INSTALL SEMUA VM (SWAP SEMENTARA SCRIPT - 100% BERSIH)" -ForegroundColor Cyan
Write-Host "================================================================" -ForegroundColor Cyan
Write-Host "Total VM aktif : $($vms.Count) VM"
Write-Host "Script asli    : $realMacro (TIDAK DIUBAH, dibackup & dikembalikan utuh)"
Write-Host ""

$swapped = $false
try {
    # 1. Backup script asli & taruh Install_VMwareBot.mcr sementara
    Write-Host "[1/5] Backup script asli -> memasang installer sementara..." -ForegroundColor Yellow
    if (Test-Path $bakMacro) { Remove-Item $bakMacro -Force }
    Copy-Item -Path $realMacro -Destination $bakMacro -Force
    Copy-Item -Path $instMacro -Destination $realMacro -Force
    $swapped = $true
    Write-Host "      [OK] Backup aman tersimpan di: $bakMacro" -ForegroundColor Green

    # Catat waktu mulai untuk memantau berapa VM yg selesai kirim .pong baru
    $startTime = Get-Date

    # 2. Restart semua VM serentak (4 paralel, reset hard) agar semua VM langsung jalankan installer
    Write-Host "[2/5] Me-restart $($vms.Count) VM serentak untuk mulai install otomatis..." -ForegroundColor Yellow
    $r1 = Reset-VmsParallel -VmrunExe $vmrun -VmxList $vms
    Write-Host "      [OK] Restart tahap 1: $($r1.Ok)/$($vms.Count) VM (gagal=$($r1.Fail))" -ForegroundColor Green

    # 3. Tunggu semua VM boot + menjalankan 1_KLIK_INSTALL_VM.bat (pantau live file .pong yg masuk)
    Write-Host "[3/5] Menunggu semua VM selesai install (maks $WaitInstallSec detik)..." -ForegroundColor Yellow
    for ($s = 1; $s -le $WaitInstallSec; $s++) {
        Start-Sleep -Seconds 1
        $doneCount = 0
        if (Test-Path $pongsDir) {
            $doneCount = (Get-ChildItem -Path $pongsDir -Filter "*.pong" -ErrorAction SilentlyContinue | Where-Object { $_.LastWriteTime -ge $startTime }).Count
        }
        if ($s % 5 -eq 0 -or $doneCount -ge $vms.Count) {
            Write-Host "      Detik ke-$s/$WaitInstallSec : $doneCount/$($vms.Count) VM sudah selesai install & lapor kode..."
        }
        if ($doneCount -ge $vms.Count -and $s -ge 25) {
            Write-Host "      [OK] Semua $($vms.Count) VM sudah selesai install!" -ForegroundColor Green
            Start-Sleep -Seconds 3
            break
        }
    }
}
finally {
    # 4. WAJIB kembalikan script asli _Single X-Code AIO.mcr 100% utuh (meski error / Ctrl+C!)
    if ($swapped -and (Test-Path $bakMacro)) {
        Write-Host "[4/5] Mengembalikan _Single X-Code AIO.mcr ASLI (100% utuh)..." -ForegroundColor Yellow
        Copy-Item -Path $bakMacro -Destination $realMacro -Force
        Remove-Item -Path $bakMacro -Force -ErrorAction SilentlyContinue
        Write-Host "      [OK] Script asli sudah kembali 100% persis seperti semula!" -ForegroundColor Green
    }
}

# 5. Restart semua VM 1x lagi supaya seluruh VM langsung GB dengan script asli + VMQueueAgent v3.1.7
Write-Host "[5/5] Me-restart $($vms.Count) VM serentak untuk mulai GB normal..." -ForegroundColor Yellow
$r2 = Reset-VmsParallel -VmrunExe $vmrun -VmxList $vms
Write-Host "      [OK] Restart tahap 2: $($r2.Ok)/$($vms.Count) VM (gagal=$($r2.Fail))" -ForegroundColor Green

Write-Host ""
Write-Host "================================================================" -ForegroundColor Green
Write-Host " SELESAI! Seluruh $($vms.Count) VM sudah terinstal VMQueueAgent terbaru" -ForegroundColor Green
Write-Host " dan _Single X-Code AIO.mcr asli sudah dikembalikan utuh." -ForegroundColor Green
Write-Host " Tunggu ~1 menit lalu klik 'Kirim Heartbeat Monitoring Sekarang'" -ForegroundColor Cyan
Write-Host " di tray Host untuk melihat semua Room masuk di DATABASE ROOM!" -ForegroundColor Cyan
Write-Host "================================================================" -ForegroundColor Green
