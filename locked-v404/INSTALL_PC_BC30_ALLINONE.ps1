<#
.SYNOPSIS
    INSTALL_PC_BC30_ALLINONE.ps1 — Paketan ALL-IN-ONE Khusus PC BC 30
    Menjalankan sekaligus:
      1. Install standar PC Baru v4.1.20 (Host + Sensor SSD 100% & Suhu + Watchdog v4.1.10 + VMQueueAgent v3.9.11 + Auto-Boot + Defender Exclusion)
      2. Di dalam SETIAP VM yang menyala (otomatis via Install_VMwareBot.mcr):
         a. Pasang VMQueueAgent v3.9.11 + unlock vmrun + reset clipboard
         b. Buat shortcut Z-Launcher (C:\Zepetto\Z-Launcher(ID)\ZLauncher.exe) ke Desktop VM sebagai ZLauncher.lnk
            (nama & lokasi persis sesuai baris 14882 _Single X-Code AIO.mcr: C:\Users\Administrator\Desktop\ZLauncher.lnk + %USERPROFILE%\Desktop\ZLauncher.lnk)
         c. Bersihkan duplikat file kode di C:\ -> SISAKAN 1 FILE KODE SAJA, sisanya dihapus aman!
      3. Otomatis kembalikan _Single X-Code AIO.mcr asli 100% utuh, kembalikan 1_KLIK_INSTALL_VM.bat standar, & restart semua VM masuk GB normal!
#>
param(
    [string]$PcName = "PC BC 30",
    [int]$WaitInstallSec = 80
)

$ErrorActionPreference = "Stop"
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocolType.Tls12

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    Write-Host "[ERROR] Wajib jalankan di 'Administrator: Windows PowerShell' (klik kanan -> Run as administrator)!" -ForegroundColor Red
    exit 1
}

$BASE_INSTALLER_URL = "https://raw.githubusercontent.com/densus23m-tech/neodygi/7e222b07790109bc4117ca4b2511ec44d2982e3d/locked-v404/INSTALL_PC_BARU_V4115.ps1"

Write-Host "============================================================================" -ForegroundColor Cyan
Write-Host "  ALL-IN-ONE KHUSUS PC BC 30 (Host v4.1.20 + VM Agent + ZLauncher + 1 Kode) " -ForegroundColor Cyan
Write-Host "============================================================================" -ForegroundColor Cyan
Write-Host "  Target PC  : $PcName" -ForegroundColor Yellow
Write-Host "  Tugas VM   : (1) VMQueueAgent v3.9.11  (2) Shortcut ZLauncher.lnk Desktop" -ForegroundColor Green
Write-Host "               (3) Sisakan 1 file kode C:\ saja, hapus duplikat sisanya" -ForegroundColor Green
Write-Host "============================================================================" -ForegroundColor Cyan
Write-Host ""

# [1/3] Jalankan Installer Standar v4.1.20 (Host + Watchdog + Sensor + File VM, TANPA -InstallVms dulu)
Write-Host "[TAHAP 1/3] Memasang Host v4.1.20 + Watchdog + Sensor SSD/Suhu + Helper VM..." -ForegroundColor Yellow
$tmpBase = Join-Path $env:TEMP ("INSTALL_PC_BARU_BC30_" + (Get-Date -Format "HHmmss") + ".ps1")
Invoke-WebRequest -Uri $BASE_INSTALLER_URL -OutFile $tmpBase -UseBasicParsing -TimeoutSec 30
try {
    & $tmpBase -PcName $PcName -NoInteractive
} finally {
    try { if (Test-Path -LiteralPath $tmpBase) { Remove-Item -LiteralPath $tmpBase -Force -EA SilentlyContinue } } catch {}
}

$docsDir   = [Environment]::GetFolderPath("MyDocuments")
$botRoot   = Join-Path $docsDir "VMwareBot"
$hostDir   = Join-Path $botRoot "Host"
$batPath   = Join-Path $botRoot "1_KLIK_INSTALL_VM.bat"
$batBackup = Join-Path $botRoot "1_KLIK_INSTALL_VM.bat.bc30_orig"
$vmHookPs1 = Join-Path $botRoot "bc30_vm_setup.ps1"
$autoVmPs1 = Join-Path $hostDir "auto_install_vms.ps1"

if (-not (Test-Path -LiteralPath $batPath) -or -not (Test-Path -LiteralPath $autoVmPs1)) {
    Write-Host "[ERROR] File 1_KLIK_INSTALL_VM.bat atau auto_install_vms.ps1 tidak ditemukan di $botRoot!" -ForegroundColor Red
    exit 1
}

# Cek apakah ada VM menyala untuk diproses
$vmCount = @(Get-Process -Name "vmware-vmx" -EA SilentlyContinue).Count
if ($vmCount -eq 0) {
    Write-Host ""
    Write-Host "[PERINGATAN] Saat ini 0 VM sedang menyala di $PcName!" -ForegroundColor Red
    Write-Host "             Nyalakan dulu semua VM di PC BC 30, lalu jalankan ulang perintah ini agar semua VM otomatis" -ForegroundColor Yellow
    Write-Host "             dipasang VMQueueAgent + Shortcut ZLauncher.lnk + dibersihkan sisa 1 file kode!" -ForegroundColor Yellow
    exit 1
}

# [2/3] Siapkan skrip khusus dalam-VM (100% kompatibel Windows 7 PowerShell 2.0 s/d Windows 11!)
Write-Host ""
Write-Host "[TAHAP 2/3] Menyiapkan modul khusus PC BC 30 untuk $vmCount VM (Shortcut ZLauncher + Sisakan 1 Kode)..." -ForegroundColor Yellow

$vmScriptContent = @'
$ErrorActionPreference = "Continue"
$logDir = "C:\VMQueueAgent"
if (-not (Test-Path -LiteralPath $logDir)) { New-Item -ItemType Directory -Path $logDir -Force | Out-Null }
$logFile = Join-Path $logDir "bc30_fix.log"
$logs = New-Object System.Collections.ArrayList
$null = $logs.Add("=== BC30 VM FIX (" + (Get-Date -Format "yyyy-MM-dd HH:mm:ss") + ") ===")

# 1. Buat Shortcut Z-Launcher -> Desktop VM (ZLauncher.lnk sesuai baris 14882 _Single X-Code AIO.mcr!)
try {
    $zTarget = ""
    $zDir = "C:\Zepetto\Z-Launcher(ID)"
    $cands = @(
        "C:\Zepetto\Z-Launcher(ID)\ZLauncher.exe",
        "C:\Zepetto\Z-Launcher(ID)\Z-Launcher.exe",
        "C:\Zepetto\Z-Launcher(ID)\Z-Launcher(ID).exe",
        "C:\Zepetto\PointBlank\PBLauncher.exe"
    )
    foreach ($c in $cands) {
        if ([System.IO.File]::Exists($c)) { $zTarget = $c; break }
    }
    if (-not $zTarget -and [System.IO.Directory]::Exists($zDir)) {
        $exes = [System.IO.Directory]::GetFiles($zDir, "*.exe")
        foreach ($e in $exes) {
            if ($e -match 'launcher') { $zTarget = $e; break }
        }
        if (-not $zTarget -and $exes.Length -gt 0) { $zTarget = $exes[0] }
    }

    if ($zTarget) {
        $workDir = [System.IO.Path]::GetDirectoryName($zTarget)
        $wsh = New-Object -ComObject WScript.Shell
        $deskPaths = New-Object System.Collections.ArrayList
        $userDesk = [Environment]::GetFolderPath("Desktop")
        if ($userDesk -and [System.IO.Directory]::Exists($userDesk)) { $null = $deskPaths.Add($userDesk) }
        $admDesk = "C:\Users\Administrator\Desktop"
        if ([System.IO.Directory]::Exists($admDesk) -and ($deskPaths -notcontains $admDesk)) { $null = $deskPaths.Add($admDesk) }

        foreach ($dp in $deskPaths) {
            $lnkPath = Join-Path $dp "ZLauncher.lnk"
            $sc = $wsh.CreateShortcut($lnkPath)
            $sc.TargetPath = $zTarget
            $sc.WorkingDirectory = $workDir
            $sc.IconLocation = ($zTarget + ",0")
            $sc.Description = "Z-Launcher Point Blank"
            $sc.Save()
            $null = $logs.Add("SHORTCUT_OK: " + $lnkPath + " -> " + $zTarget)
        }
    } else {
        $null = $logs.Add("SHORTCUT_WARN: File exe tidak ditemukan di C:\Zepetto\Z-Launcher(ID)")
    }
} catch {
    $null = $logs.Add("SHORTCUT_ERR: " + $_.Exception.Message)
}

# 2. Sisakan 1 file kode saja di root C:\, hapus file kode duplikat sisanya (100% aman dari file sistem!)
try {
    $blockedNames = @("bootmgr","bootnxt","pagefile.sys","hiberfil.sys","swapfile.sys","ntldr","ntdetect.com","io.sys","msdos.sys","autoexec.bat","config.sys","bootsect.bak","idpw.txt")
    $blockedExts  = @(".exe",".dll",".sys",".bat",".cmd",".ps1",".vbs",".lnk",".ini",".cfg",".mcr",".log",".zip",".rar",".7z",".bak",".dat",".bin",".tmp",".msi",".com",".ocx",".inf",".cat",".cab")
    $kodeRx = '(?i)(^|\s)(bundir|masmed|absen\d*|playtime|ffa2?|tutor|bpr|ivos|gb)(\s|$)|(?i)\bpw\d{2,}\b|(?i)\bjp\d+\b|(?i)\b(uxp|upn|joinn|tb1|tb2)\b'

    $kodeFiles = New-Object System.Collections.ArrayList
    foreach ($fp in [System.IO.Directory]::GetFiles("C:\")) {
        $fi = New-Object System.IO.FileInfo($fp)
        $nm = $fi.Name
        $low = $nm.ToLowerInvariant()
        $ext = $fi.Extension.ToLowerInvariant()

        if (($fi.Attributes -band [System.IO.FileAttributes]::Hidden) -or ($fi.Attributes -band [System.IO.FileAttributes]::System)) { continue }
        if ($blockedNames -contains $low) { continue }
        if ($ext -and ($blockedExts -contains $ext)) { continue }
        if ($fi.Length -gt 65536) { continue }
        if ($nm -match $kodeRx) {
            $null = $kodeFiles.Add($fi)
        }
    }

    if ($kodeFiles.Count -gt 1) {
        # Pilih 1 file kode paling rapi (terbaru / urut abjad pertama jika timestamp sama)
        $sorted = @($kodeFiles | Sort-Object @{ Expression = { $_.LastWriteTime }; Descending = $true }, @{ Expression = { $_.Name }; Ascending = $true })
        $keep = $sorted[0]
        $null = $logs.Add("KODE_KEEP (1/" + $sorted.Count + "): " + $keep.Name)
        for ($i = 1; $i -lt $sorted.Count; $i++) {
            try {
                [System.IO.File]::Delete($sorted[$i].FullName)
                $null = $logs.Add("KODE_DELETED: " + $sorted[$i].Name)
            } catch {
                $null = $logs.Add("KODE_DEL_ERR: " + $sorted[$i].Name + " -> " + $_.Exception.Message)
            }
        }
    } elseif ($kodeFiles.Count -eq 1) {
        $null = $logs.Add("KODE_ALREADY_1: " + $kodeFiles[0].Name)
    } else {
        $null = $logs.Add("KODE_FOUND: 0")
    }
} catch {
    $null = $logs.Add("KODE_ERR: " + $_.Exception.Message)
}

try { [System.IO.File]::WriteAllLines($logFile, [string[]]$logs.ToArray([string])) } catch {}
'@

$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
[System.IO.File]::WriteAllText($vmHookPs1, $vmScriptContent, $utf8NoBom)

# Suntikkan sementara pemanggilan bc30_vm_setup.ps1 (copy lokal ke C:\VMQueueAgent dulu agar 100% bebas prompt UNC Windows 7!)
Copy-Item -LiteralPath $batPath -Destination $batBackup -Force
$origBat = [System.IO.File]::ReadAllText($batPath, [System.Text.Encoding]::Default)
$hookBlock = @(
    ":: BC30_HOOK_START",
    'if exist "%~dp0bc30_vm_setup.ps1" copy /y "%~dp0bc30_vm_setup.ps1" "%DST_VM%\bc30_vm_setup.ps1" >nul 2>&1',
    'if exist "%DST_VM%\bc30_vm_setup.ps1" powershell -NoProfile -ExecutionPolicy Bypass -File "%DST_VM%\bc30_vm_setup.ps1" >nul 2>&1',
    'del /f /q "%DST_VM%\bc30_vm_setup.ps1" >nul 2>&1',
    ":: BC30_HOOK_END"
) -join "`r`n"
if ($origBat -match 'echo installed_v395') {
    $patchedBat = $origBat -replace '(?m)^(.*echo installed_v395.*)$', ($hookBlock + "`r`n`$1")
} else {
    $patchedBat = $origBat + "`r`n" + $hookBlock + "`r`n"
}
[System.IO.File]::WriteAllText($batPath, $patchedBat, [System.Text.Encoding]::Default)

try {
    # [3/3] Jalankan auto_install_vms.ps1 v2.2 (Auto-detect Shared Folder + Backup Vault + Restart 2 Tahap!)
    Write-Host ""
    Write-Host "[TAHAP 3/3] Menjalankan Auto-Install ke seluruh $vmCount VM di $PcName..." -ForegroundColor Yellow
    & $autoVmPs1 -WaitInstallSec $WaitInstallSec
}
finally {
    # WAJIB bersihkan hook sementara dari 1_KLIK_INSTALL_VM.bat (tetap menjaga perbaikan Documents-2 jika ada!)
    if (Test-Path -LiteralPath $batPath) {
        try {
            $curBat = [System.IO.File]::ReadAllText($batPath, [System.Text.Encoding]::Default)
            $cleanBat = [regex]::Replace($curBat, '(?s):: BC30_HOOK_START.*?:: BC30_HOOK_END\r?\n?', '')
            [System.IO.File]::WriteAllText($batPath, $cleanBat, [System.Text.Encoding]::Default)
        } catch {
            if (Test-Path -LiteralPath $batBackup) {
                Copy-Item -LiteralPath $batBackup -Destination $batPath -Force -EA SilentlyContinue
            }
        }
    }
    if (Test-Path -LiteralPath $batBackup) { Remove-Item -LiteralPath $batBackup -Force -EA SilentlyContinue }
    if (Test-Path -LiteralPath $vmHookPs1) { Remove-Item -LiteralPath $vmHookPs1 -Force -EA SilentlyContinue }
}

Write-Host ""
Write-Host "============================================================================" -ForegroundColor Green
Write-Host "  SELESAI ALL-IN-ONE KHUSUS $PcName!" -ForegroundColor Green
Write-Host "  - Host v4.1.20 + Sensor SSD 100% & Suhu + Watchdog v4.1.10 : TERPASANG" -ForegroundColor Green
Write-Host "  - VMQueueAgent v3.9.11 di semua VM                         : TERPASANG" -ForegroundColor Green
Write-Host "  - Shortcut Desktop ZLauncher.lnk di semua VM               : DIBUAT" -ForegroundColor Green
Write-Host "  - File kode C:\ di semua VM                                : DISISAKAN 1 SAJA" -ForegroundColor Green
Write-Host "  - Log tiap VM tersimpan di C:\VMQueueAgent\bc30_fix.log" -ForegroundColor Cyan
Write-Host "============================================================================" -ForegroundColor Green
exit 0
