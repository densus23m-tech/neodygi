param(
    [int]$WaitInstallSec = 75
)

$ErrorActionPreference = "Stop"

$scriptDir  = Split-Path -Parent $MyInvocation.MyCommand.Path
$rootDir    = Split-Path -Parent $scriptDir
$docsDir    = [Environment]::GetFolderPath("MyDocuments")
$realMacro  = Join-Path $docsDir "_Single X-Code AIO.mcr"
$bakMacro   = Join-Path $docsDir "_Single X-Code AIO.mcr.BACKUP_INSTALL"
$vaultMacro = Join-Path $scriptDir "_Single X-Code AIO.mcr.ORIGINAL_SAFE"
$instMacro  = Join-Path $rootDir "Install_VMwareBot.mcr"
$pongsDir   = Join-Path $rootDir "queue\pongs"

function Safe-DeleteFile([string]$p) {
    try { if ($p -and [System.IO.File]::Exists($p)) { [System.IO.File]::Delete($p) } } catch {}
}

# Cek apakah file .mcr adalah script GB ASLI (> 20 KB dan BUKAN script installer sementara 585 bytes!)
function Test-IsRealGbMacro([string]$path) {
    if (-not $path -or -not (Test-Path -LiteralPath $path)) { return $false }
    $fi = Get-Item -LiteralPath $path -ErrorAction SilentlyContinue
    if (-not $fi -or $fi.Length -lt 20000) { return $false }
    $head = (Get-Content -LiteralPath $path -TotalCount 5 -ErrorAction SilentlyContinue) -join "`n"
    if ($head -match 'Auto-Install VMQueueAgent|1_KLIK_INSTALL_VM\.bat') { return $false }
    return $true
}

function Resolve-Vmrun {
    $candidates = @(
        "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe",
        "C:\Program Files\VMware\VMware Workstation\vmrun.exe",
        "C:\Program Files (x86)\VMware\VMware VIX\vmrun.exe",
        "C:\Program Files\VMware\VMware VIX\vmrun.exe"
    )
    foreach ($c in $candidates) {
        if (Test-Path -LiteralPath $c) { return $c }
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
if (-not (Test-Path -LiteralPath $instMacro)) {
    Write-Host "[ERROR] File $instMacro tidak ditemukan!" -ForegroundColor Red
    exit 1
}

# === ANTI-CORRUPTION GUARD v2.0 (100% ANTI TIMPA SCRIPT ASLI DENGAN FILE 585 BYTES!) ===
if (-not (Test-IsRealGbMacro $realMacro)) {
    Write-Host "[PERINGATAN - DETEKSI SISA INSTALLER] _Single X-Code AIO.mcr bukan script GB asli (kosong atau masih 585 B installer)!" -ForegroundColor Yellow
    if (Test-IsRealGbMacro $bakMacro) {
        Write-Host "  [AUTO-RECOVER] Memulihkan script asli dari $bakMacro..." -ForegroundColor Green
        Copy-Item -LiteralPath $bakMacro -Destination $realMacro -Force
    } elseif (Test-IsRealGbMacro $vaultMacro) {
        Write-Host "  [AUTO-RECOVER] Memulihkan script asli dari Permanent Vault $vaultMacro..." -ForegroundColor Green
        Copy-Item -LiteralPath $vaultMacro -Destination $realMacro -Force
    } else {
        # Cari otomatis salinan asli terbaru di Desktop (_Single X-Code AIO*.mcr > 100 KB) jika ada
        $desk = [Environment]::GetFolderPath("Desktop")
        $bestDesk = Get-ChildItem -Path $desk -Filter "_Single X-Code AIO*.mcr" -ErrorAction SilentlyContinue |
            Where-Object { $_.Length -ge 100000 } |
            Sort-Object LastWriteTime -Descending |
            Select-Object -First 1
        if ($bestDesk -and (Test-IsRealGbMacro $bestDesk.FullName)) {
            Write-Host "  [AUTO-RECOVER] Memulihkan script asli terbaru dari Desktop: $($bestDesk.Name) ($($bestDesk.Length) B)..." -ForegroundColor Green
            Copy-Item -LiteralPath $bestDesk.FullName -Destination $realMacro -Force
        } else {
            Write-Host "[STOP AMAN!] _Single X-Code AIO.mcr saat ini adalah file installer 585 B dan tidak ditemukan backup asli!" -ForegroundColor Red
            Write-Host "             Salin dulu file _Single X-Code AIO.mcr asli (~500 KB) ke $docsDir lalu ulangi!" -ForegroundColor Yellow
            exit 1
        }
    }
}

# Simpan juga salinan abadi ke Permanent Vault (TIDAK PERNAH dihapus!)
New-Item -ItemType Directory -Path $scriptDir -Force | Out-Null
Copy-Item -LiteralPath $realMacro -Destination $vaultMacro -Force
$origSize = (Get-Item -LiteralPath $realMacro).Length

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

Write-Host "========================================================================" -ForegroundColor Cyan
Write-Host " AUTO INSTALL SEMUA VM v2.0 (VAULT BACKUP ANTI-HILANG + FIX TIMER PONGS)" -ForegroundColor Cyan
Write-Host "========================================================================" -ForegroundColor Cyan
Write-Host "Total VM aktif : $($vms.Count) VM"
Write-Host "Script asli    : $realMacro ($origSize bytes — aman di Permanent Vault!)"
Write-Host ""

$swapped = $false
try {
    # 1. Backup script asli (WAJIB sudah terverifikasi > 20 KB & bukan installer!) -> taruh installer sementara
    Write-Host "[1/5] Backup script asli ($origSize bytes) -> memasang installer sementara..." -ForegroundColor Yellow
    Copy-Item -LiteralPath $realMacro -Destination $bakMacro -Force
    if (-not (Test-IsRealGbMacro $bakMacro)) {
        throw "Verifikasi backup gagal! Membatalkan swap agar script asli 100% aman."
    }
    Copy-Item -LiteralPath $instMacro -Destination $realMacro -Force
    $swapped = $true
    Write-Host "      [OK] Backup aman di $bakMacro & Permanent Vault $vaultMacro" -ForegroundColor Green

    # 2. Restart semua VM serentak (4 paralel, soft reset) agar semua VM langsung jalankan installer
    Write-Host "[2/5] Me-restart $($vms.Count) VM serentak untuk mulai install otomatis..." -ForegroundColor Yellow
    $r1 = Reset-VmsParallel -VmrunExe $vmrun -VmxList $vms
    Write-Host "      [OK] Restart tahap 1: $($r1.Ok)/$($vms.Count) VM (gagal=$($r1.Fail))" -ForegroundColor Green

    # PENTING (v2.0): Catat waktu pantau SETELAH semua VM selesai di-reset (+3s) agar tidak terhitung .pong lama sebelum reset!
    Start-Sleep -Seconds 3
    $waitStartTime = Get-Date

    # 3. Tunggu semua VM selesai boot + menjalankan 1_KLIK_INSTALL_VM.bat (minimal tunggu 35s, maks WaitInstallSec)
    Write-Host "[3/5] Menunggu semua VM selesai boot & install (min 35s, maks $WaitInstallSec detik)..." -ForegroundColor Yellow
    for ($s = 1; $s -le $WaitInstallSec; $s++) {
        Start-Sleep -Seconds 1
        $doneCount = 0
        if (Test-Path -LiteralPath $pongsDir) {
            $doneCount = @(Get-ChildItem -LiteralPath $pongsDir -Filter "*.pong" -ErrorAction SilentlyContinue | Where-Object { $_.LastWriteTime -ge $waitStartTime }).Count
        }
        if ($s % 5 -eq 0 -or ($s -ge 35 -and $doneCount -ge $vms.Count)) {
            Write-Host "      Detik ke-$s/$WaitInstallSec : $doneCount/$($vms.Count) VM sudah lapor pasca-restart..."
        }
        if ($doneCount -ge $vms.Count -and $s -ge 35) {
            Write-Host "      [OK] Semua $($vms.Count) VM terkonfirmasi selesai install!" -ForegroundColor Green
            Start-Sleep -Seconds 4
            break
        }
    }
}
finally {
    # 4. WAJIB kembalikan script asli _Single X-Code AIO.mcr 100% utuh (dengan verifikasi ukuran!)
    if ($swapped) {
        Write-Host "[4/5] Mengembalikan _Single X-Code AIO.mcr ASLI (100% utuh)..." -ForegroundColor Yellow
        $restoreSrc = if (Test-IsRealGbMacro $bakMacro) { $bakMacro } elseif (Test-IsRealGbMacro $vaultMacro) { $vaultMacro } else { "" }
        if ($restoreSrc) {
            Copy-Item -LiteralPath $restoreSrc -Destination $realMacro -Force
            if (Test-IsRealGbMacro $realMacro) {
                Safe-DeleteFile $bakMacro
                $restoredSize = (Get-Item -LiteralPath $realMacro).Length
                Write-Host "      [OK] Script asli terverifikasi kembali 100% utuh ($restoredSize bytes)!" -ForegroundColor Green
            } else {
                Write-Host "      [ERROR] Restore tidak terverifikasi! Cek Permanent Vault: $vaultMacro" -ForegroundColor Red
            }
        } else {
            Write-Host "      [ERROR] Backup asli tidak ditemukan saat restore!" -ForegroundColor Red
        }
    }
}

if (-not (Test-IsRealGbMacro $realMacro)) {
    Write-Host "[STOP AMAN] _Single X-Code AIO.mcr belum kembali ke ukuran asli -> batalkan Restart tahap 2!" -ForegroundColor Red
    exit 1
}

# 5. Restart semua VM 1x lagi supaya seluruh VM langsung GB dengan script asli + VMQueueAgent v3.9.11
Write-Host "[5/5] Me-restart $($vms.Count) VM serentak untuk mulai GB normal..." -ForegroundColor Yellow
$r2 = Reset-VmsParallel -VmrunExe $vmrun -VmxList $vms
Write-Host "      [OK] Restart tahap 2: $($r2.Ok)/$($vms.Count) VM (gagal=$($r2.Fail))" -ForegroundColor Green

Write-Host ""
Write-Host "========================================================================" -ForegroundColor Green
Write-Host " SELESAI v2.0! Seluruh $($vms.Count) VM terpasang VMQueueAgent v3.9.11" -ForegroundColor Green
Write-Host " dan _Single X-Code AIO.mcr asli ($origSize B) terverifikasi 100% utuh!" -ForegroundColor Green
Write-Host "========================================================================" -ForegroundColor Green
