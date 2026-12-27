<#
.SYNOPSIS
    INSTALL_VMQUEUE_VMWEB_SCRAPE2.ps1 v1.0 — Install VMQueueAgent v3.9.13 Khusus VM WEB (1..8) di PC SCRAPE 2
    - 0% sentuh VM ingame (VM 1..8 tetap menyala & _Single X-Code AIO.mcr tidak disentuh sama sekali!)
    - Vault backup permanen ChP-CNP.mcr (SHA256 verified sebelum & sesudah swap!)
    - Tidak menyentuh C:\ID\id_PB.xlsx di dalam VM WEB
    - Membuka izin vmrun (LimitBlankPasswordUse = 0), memasang VMQueueAgent v3.9.13 + Autostart HIGHEST,
      dan memverifikasi live 8/8 VM WEB via vmrun + .pong!
#>
param(
    [int]$WaitInstallSec = 105
)

$ErrorActionPreference = "Continue"
try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch {}

$VM_AGENT_SHA = "8b9d04d091e942d23950e7e47829926b6baf26952e075db144c4e80e9afb5b22"
$VM_AGENT_URL = "https://raw.githubusercontent.com/densus23m-tech/neodygi/ea230ea1def2559c6efffca397c3e14e9dca1790/locked-v404/VMQueueAgent_v3913.exe"
$utf8NoBom    = New-Object System.Text.UTF8Encoding($false)

function Log([string]$msg) {
    [Console]::WriteLine("[" + (Get-Date -Format "HH:mm:ss") + "] " + $msg)
}

function Get-Sha256Lower([string]$path) {
    return (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLowerInvariant()
}

function Test-IsRealChpMacro([string]$path) {
    if (-not $path -or -not (Test-Path -LiteralPath $path)) { return $false }
    $fi = Get-Item -LiteralPath $path -EA SilentlyContinue
    if (-not $fi -or $fi.Length -lt 20000) { return $false }
    $head = (Get-Content -LiteralPath $path -TotalCount 6 -EA SilentlyContinue) -join "`n"
    if ($head -match 'Auto-Install VMQueueAgent VM_WEB|1_KLIK_INSTALL_VM_WEB\.bat') { return $false }
    return $true
}

function Read-AllBytesShared([string]$FilePath) {
    $fs = New-Object System.IO.FileStream($FilePath, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
    try {
        $buf = New-Object byte[] $fs.Length
        $off = 0
        while ($off -lt $buf.Length) {
            $n = $fs.Read($buf, $off, $buf.Length - $off)
            if ($n -le 0) { break }
            $off += $n
        }
        return $buf
    } finally { $fs.Close() }
}

function Replace-FileSafe([string]$SourcePath, [string]$TargetPath, [int]$MaxRetries = 12) {
    $bytes = Read-AllBytesShared $SourcePath
    for ($try = 1; $try -le $MaxRetries; $try++) {
        try {
            $fs = New-Object System.IO.FileStream($TargetPath, [System.IO.FileMode]::OpenOrCreate, [System.IO.FileAccess]::Write, [System.IO.FileShare]::ReadWrite)
            try { $fs.SetLength(0); $fs.Write($bytes, 0, $bytes.Length); $fs.Flush($true) } finally { $fs.Close() }
            return $true
        } catch {}
        $aside = $TargetPath + ".old_" + (Get-Date -Format "HHmmssfff")
        try {
            if (Test-Path -LiteralPath $TargetPath) { [System.IO.File]::Move($TargetPath, $aside) }
            [System.IO.File]::WriteAllBytes($TargetPath, $bytes)
            try { if (Test-Path -LiteralPath $aside) { [System.IO.File]::Delete($aside) } } catch {}
            return $true
        } catch {
            try { if ((Test-Path -LiteralPath $aside) -and (-not (Test-Path -LiteralPath $TargetPath))) { [System.IO.File]::Move($aside, $TargetPath) } } catch {}
        }
        Start-Sleep -Milliseconds 800
    }
    return $false
}

function Resolve-Vmrun {
    foreach ($c in @(
        "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe",
        "C:\Program Files\VMware\VMware Workstation\vmrun.exe"
    )) { if (Test-Path -LiteralPath $c) { return $c } }
    return ""
}

function Resolve-VmwareExe {
    foreach ($c in @(
        "C:\Program Files (x86)\VMware\VMware Workstation\vmware.exe",
        "C:\Program Files\VMware\VMware Workstation\vmware.exe"
    )) { if (Test-Path -LiteralPath $c) { return $c } }
    return ""
}

function Invoke-Vmrun([string]$vmrun, [string]$argStr, [int]$timeoutMs = 20000) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $vmrun
    $psi.Arguments = $argStr
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $p = [System.Diagnostics.Process]::Start($psi)
    $tO = $p.StandardOutput.ReadToEndAsync()
    $tE = $p.StandardError.ReadToEndAsync()
    $ex = $p.WaitForExit($timeoutMs)
    if (-not $ex) {
        try { $p.Kill() } catch {}
        try { $p.Dispose() } catch {}
        return [PSCustomObject]@{ Ok = $false; Code = -99; Out = "[TIMEOUT]" }
    }
    $txt = (($tO.GetAwaiter().GetResult()) + "`n" + ($tE.GetAwaiter().GetResult())).Trim()
    $ec = $p.ExitCode
    try { $p.Dispose() } catch {}
    return [PSCustomObject]@{ Ok = ($ec -eq 0 -and $txt -notmatch 'Error:'); Code = $ec; Out = $txt }
}

function Test-VmxIsAlive([string]$VmxPath) {
    try {
        foreach ($p in @(Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe' OR Name='vmware-vmx-debug.exe'" -EA SilentlyContinue)) {
            if ([string]$p.CommandLine -and ([string]$p.CommandLine).IndexOf($VmxPath, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) {
                return $true
            }
        }
    } catch {}
    return $false
}

function Force-KillSingleVmx([string]$VmxPath) {
    try {
        foreach ($p in @(Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe' OR Name='vmware-vmx-debug.exe'" -EA SilentlyContinue)) {
            if ([string]$p.CommandLine -and ([string]$p.CommandLine).IndexOf($VmxPath, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) {
                try { Stop-Process -Id ([int]$p.ProcessId) -Force -EA SilentlyContinue } catch {}
                try { & taskkill.exe /F /PID ([int]$p.ProcessId) 2>&1 | Out-Null } catch {}
            }
        }
        Start-Sleep -Milliseconds 1200
        $vDir = Split-Path -Parent $VmxPath
        if ($vDir -and (Test-Path -LiteralPath $vDir)) {
            foreach ($f in @(Get-ChildItem -LiteralPath $vDir -Force -EA SilentlyContinue | Where-Object { $_.Name -match '(?i)\.(lck|vmss|vmx~)$' })) {
                try { Remove-Item -LiteralPath $f.FullName -Recurse -Force -EA SilentlyContinue } catch {}
            }
        }
    } catch {}
}

function Get-VmxNum([string]$vp) {
    $bn = [System.IO.Path]::GetFileNameWithoutExtension($vp)
    if ($bn -match '(\d+)') { return [int]$Matches[1] }
    return 999
}

Log "=== INSTALL_VMQUEUE_VMWEB_SCRAPE2 v1.0 START ==="

$docsDir   = [Environment]::GetFolderPath("MyDocuments")
$botRoot   = Join-Path $docsDir "VMwareBot"
$hostDir   = Join-Path $botRoot "Host"
$vmDir     = Join-Path $botRoot "VM"
$pongsDir  = Join-Path $botRoot "queue\pongs"
$chpMacro  = Join-Path $docsDir "ChP-CNP.mcr"
$chpVault  = Join-Path $hostDir "ChP-CNP.mcr.ORIGINAL_SAFE"
$chpBak    = Join-Path $docsDir "ChP-CNP.mcr.BACKUP_INSTALL"
$instMcr   = Join-Path $botRoot "Install_VMWEB.mcr"
$instBat   = Join-Path $botRoot "1_KLIK_INSTALL_VM_WEB.bat"
$vmExe     = Join-Path $vmDir "VMQueueAgent.exe"

$vmrun = Resolve-Vmrun
$vmwareExe = Resolve-VmwareExe
if (-not $vmrun) { Log "[FATAL] vmrun.exe tidak ditemukan!"; exit 1 }
if (-not (Test-Path -LiteralPath $pongsDir)) { New-Item -ItemType Directory -Path $pongsDir -Force | Out-Null }

# [1/6] Kumpulkan HANYA VM WEB (*.vmx) yang sedang aktif / ada di Virtual Machines
Log "[1/6] Memindai daftar VM WEB (0 sentuh VM 1..8 ingame!)..."
$vmWebSet = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
$vmIngameBefore = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)

foreach ($pr in @(Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe' OR Name='vmware-vmx-debug.exe'" -EA SilentlyContinue)) {
    if ([string]$pr.CommandLine -match '([A-Za-z]:\\[^"]*?\.vmx)(?="|\s|$)') {
        $vp = $Matches[1].Trim()
        if ((Test-Path -LiteralPath $vp) -and ([System.IO.Path]::GetExtension($vp) -ieq ".vmx")) {
            $bn = [System.IO.Path]::GetFileNameWithoutExtension($vp)
            if ($bn -match '(?i)^VM[\s_-]*WEB[\s_-]*\d+$') { [void]$vmWebSet.Add($vp) }
            else { [void]$vmIngameBefore.Add($vp) }
        }
    }
}
$vmRootCand = Join-Path $docsDir "Virtual Machines"
if (Test-Path -LiteralPath $vmRootCand) {
    Get-ChildItem -LiteralPath $vmRootCand -Recurse -Depth 2 -Filter "*.vmx" -EA SilentlyContinue | Where-Object {
        $_.Extension -ieq ".vmx" -and $_.BaseName -match '(?i)^VM[\s_-]*WEB[\s_-]*\d+$'
    } | ForEach-Object { [void]$vmWebSet.Add($_.FullName) }
}

$vmWebList = @($vmWebSet | Sort-Object { Get-VmxNum $_ }, { $_ })
Log ("      Target VM WEB: {0} VM ({1}) | VM Ingame aktif (tidak disentuh): {2} VM" -f $vmWebList.Count, (($vmWebList | ForEach-Object { [System.IO.Path]::GetFileNameWithoutExtension($_) }) -join ", "), $vmIngameBefore.Count)
if ($vmWebList.Count -eq 0) { Log "[FATAL] Tidak ada VM WEB ditemukan!"; exit 1 }

# [2/6] Pastikan VMQueueAgent v3.9.13 siap & Vault ChP-CNP.mcr aman
Log "[2/6] Memverifikasi VMQueueAgent v3.9.13 & Vault Backup ChP-CNP.mcr..."
$needDl = $true
if (Test-Path -LiteralPath $vmExe) {
    if ((Get-Sha256Lower $vmExe) -eq $VM_AGENT_SHA) { $needDl = $false; Log "      [OK] VMQueueAgent.exe v3.9.13 sudah valid (SHA256 cocok)." }
}
if ($needDl) {
    Log "      Mengunduh VMQueueAgent_v3913.exe..."
    $tmpDl = $vmExe + ".dl"
    $wc = New-Object System.Net.WebClient
    try { $wc.DownloadFile($VM_AGENT_URL, $tmpDl) } finally { $wc.Dispose() }
    if ((Get-Sha256Lower $tmpDl) -ne $VM_AGENT_SHA) { Remove-Item -LiteralPath $tmpDl -Force -EA SilentlyContinue; Log "[FATAL] SHA256 VMQueueAgent v3.9.13 tidak cocok!"; exit 1 }
    Move-Item -LiteralPath $tmpDl -Destination $vmExe -Force
    Log "      [OK] VMQueueAgent_v3913.exe terunduh & terverifikasi."
}

if (Test-IsRealChpMacro $chpMacro) {
    if (-not (Test-IsRealChpMacro $chpVault)) {
        Copy-Item -LiteralPath $chpMacro -Destination $chpVault -Force
        Log "      [VAULT] ChP-CNP.mcr asli diamankan ke $chpVault"
    } else {
        # Update vault jika ChP-CNP.mcr di Documents lebih baru & asli
        $fDoc = Get-Item -LiteralPath $chpMacro
        $fVlt = Get-Item -LiteralPath $chpVault
        if ($fDoc.LastWriteTime -gt $fVlt.LastWriteTime) {
            Copy-Item -LiteralPath $chpMacro -Destination $chpVault -Force
            Log "      [VAULT] Vault ChP-CNP.mcr diperbarui dari versi terbaru Documents ($($fDoc.Length) B)"
        }
    }
    Copy-Item -LiteralPath $chpMacro -Destination $chpBak -Force
} elseif (Test-IsRealChpMacro $chpVault) {
    Log "      [VAULT] Memakai ChP-CNP.mcr asli dari Vault ($chpVault)"
} else {
    Log "[FATAL] ChP-CNP.mcr asli tidak ditemukan di Documents maupun Vault!"; exit 1
}
$origChpSha  = Get-Sha256Lower $chpVault
$origChpSize = (Get-Item -LiteralPath $chpVault).Length
Log "      [OK] ChP-CNP.mcr Vault verified: $origChpSize B | SHA256=$($origChpSha.Substring(0,16))..."

# [3/6] Buat 1_KLIK_INSTALL_VM_WEB.bat & Install_VMWEB.mcr
Log "[3/6] Menyiapkan 1_KLIK_INSTALL_VM_WEB.bat & Install_VMWEB.mcr..."
$batContent = @'
@echo off
setlocal
set "SRC_VM=%~dp0VM"
if not exist "%SRC_VM%\VMQueueAgent.exe" set "SRC_VM=\\vmware-host\Shared Folders\Documents\VMwareBot\VM"
if not exist "%SRC_VM%\VMQueueAgent.exe" set "SRC_VM=Z:\Documents\VMwareBot\VM"
set "DST_VM=C:\VMQueueAgent"
set "PONGS_DIR=%~dp0queue\pongs"
if not exist "%PONGS_DIR%" set "PONGS_DIR=\\vmware-host\Shared Folders\Documents\VMwareBot\queue\pongs"
if not exist "%PONGS_DIR%" set "PONGS_DIR=Z:\Documents\VMwareBot\queue\pongs"

if not exist "%SRC_VM%\VMQueueAgent.exe" (
    echo [ERROR] VMQueueAgent.exe tidak ditemukan!
    exit /b 1
)

:: 1. Tutup MacroRecorder agar tidak looping installer macro + tutup VMQueueAgent lama jika ada
taskkill /im MacroRecorder.exe /f >nul 2>&1
taskkill /im MacroRecorder64.exe /f >nul 2>&1
taskkill /im VMQueueAgent.exe /f >nul 2>&1

:: 2. Buka izin vmrun blank password (LimitBlankPasswordUse = 0)
reg add "HKLM\SYSTEM\CurrentControlSet\Control\Lsa" /v LimitBlankPasswordUse /t REG_DWORD /d 0 /f >nul 2>&1

:: 3. Copy VMQueueAgent v3.9.13 & config (0% sentuh C:\ID\id_PB.xlsx!)
if not exist "%DST_VM%" mkdir "%DST_VM%"
copy /y "%SRC_VM%\VMQueueAgent.exe" "%DST_VM%\VMQueueAgent.exe" >nul
copy /y "%SRC_VM%\install_autostart.bat" "%DST_VM%\install_autostart.bat" >nul
if not exist "%DST_VM%\config.ini" copy /y "%SRC_VM%\config.ini" "%DST_VM%\config.ini" >nul

:: 4. Refresh VMware Tools user clipboard daemon (jangan sentuh SYSTEM service)
taskkill /F /FI "USERNAME ne NT AUTHORITY\SYSTEM" /IM vmtoolsd.exe >nul 2>&1
ping -n 2 127.0.0.1 >nul
if exist "C:\Program Files\VMware\VMware Tools\vmtoolsd.exe" start "" "C:\Program Files\VMware\VMware Tools\vmtoolsd.exe" -n vmusr >nul 2>&1
if exist "C:\Program Files (x86)\VMware\VMware Tools\vmtoolsd.exe" start "" "C:\Program Files (x86)\VMware\VMware Tools\vmtoolsd.exe" -n vmusr >nul 2>&1

:: 5. Daftarkan Autostart (Task Scheduler HIGHEST + fallback Startup .lnk) & jalankan VMQueueAgent
call "%DST_VM%\install_autostart.bat" --nopause --from-macro >nul 2>&1
echo installed_vmweb_v3913 > "%DST_VM%\vmweb_v3913.ok"
"%DST_VM%\VMQueueAgent.exe" --check --quiet >nul 2>&1

:: 6. Tulis marker bukti sukses ke Host queue\pongs
if exist "%PONGS_DIR%" (
    echo OK %COMPUTERNAME% %DATE% %TIME% > "%PONGS_DIR%\vmweb_ok_%COMPUTERNAME%_%RANDOM%.txt"
)
exit /b 0
'@
[System.IO.File]::WriteAllText($instBat, $batContent, [System.Text.Encoding]::ASCII)

$mcrContent = @'
COMMENT : === Auto-Install VMQueueAgent VM_WEB v3.9.13 (Sementara, otomatis dikembalikan ke ChP-CNP.mcr asli) ===
DELAY : 4000
IF FILE EXISTS : Z:\Documents\VMwareBot\1_KLIK_INSTALL_VM_WEB.bat
OPEN FILE : C:\Windows\System32\cmd.exe : /c Z:\Documents\VMwareBot\1_KLIK_INSTALL_VM_WEB.bat : 0
DELAY : 5000
GOTO : DONE_INSTALL
ENDIF
IF FILE EXISTS : \\vmware-host\Shared Folders\Documents\VMwareBot\1_KLIK_INSTALL_VM_WEB.bat
OPEN FILE : C:\Windows\System32\cmd.exe : /c "\\vmware-host\Shared Folders\Documents\VMwareBot\1_KLIK_INSTALL_VM_WEB.bat" : 0
DELAY : 5000
GOTO : DONE_INSTALL
ENDIF
IF FILE EXISTS : \\vmware-host\Shared Folders\C\Users\Administrator\Documents\VMwareBot\1_KLIK_INSTALL_VM_WEB.bat
OPEN FILE : C:\Windows\System32\cmd.exe : /c "\\vmware-host\Shared Folders\C\Users\Administrator\Documents\VMwareBot\1_KLIK_INSTALL_VM_WEB.bat" : 0
DELAY : 5000
ENDIF
LABEL : DONE_INSTALL
'@
[System.IO.File]::WriteAllText($instMcr, $mcrContent, [System.Text.Encoding]::ASCII)

# Bersihkan marker lama vmweb_ok_*.txt
Get-ChildItem -LiteralPath $pongsDir -Filter "vmweb_ok_*.txt" -EA SilentlyContinue | Remove-Item -Force -EA SilentlyContinue
$pongsBefore = @(Get-ChildItem -LiteralPath $pongsDir -Filter "*.pong" -EA SilentlyContinue).Count
Log "      Pongs sebelum install VM WEB: $pongsBefore"

$swapped = $false
try {
    # [4/6] Matikan HANYA VM WEB 1..8 -> Swap ChP-CNP.mcr -> Nyalakan bertahap 2 gelombang x 4 VM
    Log "[4/6] Mematikan HANYA $($vmWebList.Count) VM WEB agar ChP-CNP.mcr bebas lock (VM 1..8 tidak disentuh)..."
    foreach ($vp in $vmWebList) {
        $nm = [System.IO.Path]::GetFileNameWithoutExtension($vp)
        if (-not (Test-VmxIsAlive $vp)) { Log "      $nm sudah mati."; continue }
        $rSoft = Invoke-Vmrun $vmrun "-T ws stop `"$vp`" soft" 14000
        if (-not $rSoft.Ok -and (Test-VmxIsAlive $vp)) {
            $rHard = Invoke-Vmrun $vmrun "-T ws stop `"$vp`" hard" 14000
            if (-not $rHard.Ok -and (Test-VmxIsAlive $vp)) {
                Force-KillSingleVmx $vp
                Log "      [FORCE-KILL] $nm dimatikan paksa & bersihkan .lck"
            }
        }
    }
    Start-Sleep -Seconds 4
    $stillAlive = @($vmWebList | Where-Object { Test-VmxIsAlive $_ })
    if ($stillAlive.Count -gt 0) {
        foreach ($vp in $stillAlive) { Force-KillSingleVmx $vp }
        Start-Sleep -Seconds 2
    }
    Log "      Semua $($vmWebList.Count) VM WEB sudah mati."

    if (-not (Replace-FileSafe $instMcr $chpMacro 12)) {
        throw "Gagal menukar ChP-CNP.mcr dengan Install_VMWEB.mcr!"
    }
    $swapped = $true
    Log "      [SWAP OK] ChP-CNP.mcr sementara ditukar ke Install_VMWEB.mcr."

    # Nyalakan VM WEB 1..8 dalam 2 gelombang x 4 VM (VMware 10 friendly: vmrun gui + fallback vmware.exe -x!)
    Log "      Menyalakan $($vmWebList.Count) VM WEB bertahap (2 gelombang x 4 VM)..."
    for ($i = 0; $i -lt $vmWebList.Count; $i++) {
        $vp = $vmWebList[$i]
        $nm = [System.IO.Path]::GetFileNameWithoutExtension($vp)
        $rStart = Invoke-Vmrun $vmrun "-T ws start `"$vp`" gui" 28000
        if (-not $rStart.Ok -and -not (Test-VmxIsAlive $vp)) {
            Log "      [FALLBACK] $nm vmrun start gagal ($($rStart.Out -replace '`r?`n',' ')) -> launch via vmware.exe -x"
            if ($vmwareExe) {
                Start-Process -FilePath $vmwareExe -ArgumentList "-x `"$vp`"" -WindowStyle Normal
                Start-Sleep -Seconds 3
            }
        }
        Log ("      Start [{0}/{1}] {2} => alive={3}" -f ($i + 1), $vmWebList.Count, $nm, (Test-VmxIsAlive $vp))
        Start-Sleep -Milliseconds 2500
        if ($i -eq 3 -and $vmWebList.Count -gt 4) {
            Log "      [JEDA GELOMBANG] Tunggu 15 detik sebelum Gelombang 2 (VM WEB 5..8)..."
            Start-Sleep -Seconds 15
        }
    }

    # [5/6] Tunggu & pantau hasil instalasi real-time pada ke-8 VM WEB
    Log "[5/6] Menunggu instalasi VMQueueAgent di dalam $($vmWebList.Count) VM WEB (maks ${WaitInstallSec}s)..."
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $verifiedMap = @{}
    while ($sw.Elapsed.TotalSeconds -lt $WaitInstallSec) {
        Start-Sleep -Seconds 6
        $okMarkers = @(Get-ChildItem -LiteralPath $pongsDir -Filter "vmweb_ok_*.txt" -EA SilentlyContinue).Count
        $pongsNow  = @(Get-ChildItem -LiteralPath $pongsDir -Filter "*.pong" -EA SilentlyContinue).Count
        $vmrunOkCount = 0
        $agentRunCount = 0
        foreach ($vp in $vmWebList) {
            $nm = [System.IO.Path]::GetFileNameWithoutExtension($vp)
            if ($verifiedMap[$nm] -eq $true) { $vmrunOkCount++; $agentRunCount++; continue }
            $pr = Invoke-Vmrun $vmrun ('-T ws -gu Administrator -gp "" listProcessesInGuest "' + $vp + '"') 10000
            if ($pr.Ok) {
                $vmrunOkCount++
                if ($pr.Out -match 'VMQueueAgent') {
                    $agentRunCount++
                    $verifiedMap[$nm] = $true
                }
            }
        }
        Log ("      [POLL {0}s] vmweb_ok={1}/{2} | vmrun_unlocked={3}/{2} | VMQueueAgent_running={4}/{2} | total_pongs={5}" -f [int]$sw.Elapsed.TotalSeconds, $okMarkers, $vmWebList.Count, $vmrunOkCount, $agentRunCount, $pongsNow)
        if ($agentRunCount -ge $vmWebList.Count) {
            Log "      [SEMUA OK!] $($vmWebList.Count)/$($vmWebList.Count) VM WEB sudah terpasang & menjalankan VMQueueAgent!"
            break
        }
    }
} finally {
    # [RESTORE WAJIB] Kembalikan ChP-CNP.mcr ASLI dari Vault & verifikasi SHA256!
    if ($swapped -or -not (Test-IsRealChpMacro $chpMacro)) {
        Log "[RESTORE] Mengembalikan ChP-CNP.mcr ASLI dari Vault ($origChpSize B)..."
        $restored = Replace-FileSafe $chpVault $chpMacro 15
        if (-not $restored) {
            Log "      [WARN] ChP-CNP.mcr masih dikunci -> tunggu 3s & coba ulang..."
            Start-Sleep -Seconds 3
            $restored = Replace-FileSafe $chpVault $chpMacro 15
        }
        if ($restored -and (Get-Sha256Lower $chpMacro) -eq $origChpSha) {
            Log "      [RESTORE OK!] ChP-CNP.mcr asli 100% kembali ($origChpSize B | SHA256 cocok!)."
        } else {
            Log "      [PERINGATAN] Restore ChP-CNP.mcr gagal/SHA beda! Vault tetap aman di $chpVault"
        }
    }
    try { if (Test-Path -LiteralPath $chpBak) { Remove-Item -LiteralPath $chpBak -Force -EA SilentlyContinue } } catch {}
    try { if (Test-Path -LiteralPath $instMcr) { Remove-Item -LiteralPath $instMcr -Force -EA SilentlyContinue } } catch {}
}

# [6/6] Audit Akhir Lengkap per VM WEB + Cek VM Ingame tetap utuh!
Log "[6/6] Audit Akhir Lengkap VM WEB & VM Ingame..."
$okFinal = 0
$failNames = New-Object 'System.Collections.Generic.List[string]'
foreach ($vp in $vmWebList) {
    $nm = [System.IO.Path]::GetFileNameWithoutExtension($vp)
    $alive = Test-VmxIsAlive $vp
    $pr = Invoke-Vmrun $vmrun ('-T ws -gu Administrator -gp "" listProcessesInGuest "' + $vp + '"') 12000
    $vmrunStatus = if ($pr.Ok) { "OK" } else { "FAIL(" + ($pr.Out -replace '`r?`n',' ') + ")" }
    $hasAgent = ($pr.Ok -and ($pr.Out -match 'VMQueueAgent'))
    $hasExe = $false
    $hasXlsx = $false
    if ($pr.Ok) {
        $dA = Invoke-Vmrun $vmrun ('-T ws -gu Administrator -gp "" listDirectoryInGuest "' + $vp + '" "C:\VMQueueAgent"') 10000
        $hasExe = ($dA.Ok -and ($dA.Out -match 'VMQueueAgent\.exe'))
        $dId = Invoke-Vmrun $vmrun ('-T ws -gu Administrator -gp "" listDirectoryInGuest "' + $vp + '" "C:\ID"') 10000
        $hasXlsx = ($dId.Ok -and ($dId.Out -match 'id_PB\.xlsx'))
    }
    if ($alive -and $hasAgent -and $hasExe) { $okFinal++ } else { $failNames.Add($nm) }
    Log ("  AUDIT {0,-10} | alive={1,-5} | vmrun={2,-4} | AgentRun={3,-5} | Exe={4,-5} | id_PB.xlsx={5}" -f $nm, $alive, $vmrunStatus, $hasAgent, $hasExe, $hasXlsx)
}

$ingameAliveAfter = @($vmIngameBefore | Where-Object { Test-VmxIsAlive $_ }).Count
$pongsFinal = @(Get-ChildItem -LiteralPath $pongsDir -Filter "*.pong" -EA SilentlyContinue)
$chpCurSha = if (Test-Path -LiteralPath $chpMacro) { Get-Sha256Lower $chpMacro } else { "MISSING" }
Log "--------------------------------------------------------------------"
Log ("RINGKASAN: VM_WEB_OK={0}/{1} | VM_INGAME_UTUH={2}/{3} | TOTAL_PONGS={4} (sebelum={5}) | CHP_RESTORED={6}" -f $okFinal, $vmWebList.Count, $ingameAliveAfter, $vmIngameBefore.Count, $pongsFinal.Count, $pongsBefore, ($chpCurSha -eq $origChpSha))
if ($failNames.Count -gt 0) {
    Log ("VM WEB BELUM LENGKAP: " + ($failNames -join ", "))
}
Log "=== INSTALL_VMQUEUE_VMWEB_SCRAPE2 END ==="
if ($okFinal -lt $vmWebList.Count -or $chpCurSha -ne $origChpSha) { exit 2 }
exit 0
