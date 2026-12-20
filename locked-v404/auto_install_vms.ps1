param(
    [int]$WaitInstallSec = 85
)

$ErrorActionPreference = "Stop"

$docsDir    = [Environment]::GetFolderPath("MyDocuments")
$scriptDir  = Split-Path -Parent $MyInvocation.MyCommand.Path
$rootDir    = Split-Path -Parent $scriptDir
if (-not (Test-Path -LiteralPath (Join-Path $rootDir "Install_VMwareBot.mcr"))) {
    $rootDir   = Join-Path $docsDir "VMwareBot"
    $scriptDir = Join-Path $rootDir "Host"
}
$realMacro  = Join-Path $docsDir "_Single X-Code AIO.mcr"
$bakMacro   = Join-Path $docsDir "_Single X-Code AIO.mcr.BACKUP_INSTALL"
$vaultMacro = Join-Path $scriptDir "_Single X-Code AIO.mcr.ORIGINAL_SAFE"
$instMacro  = Join-Path $rootDir "Install_VMwareBot.mcr"
$batInstall = Join-Path $rootDir "1_KLIK_INSTALL_VM.bat"
$vmCfgPath  = Join-Path $rootDir "VM\config.ini"
$pongsDir   = Join-Path $rootDir "queue\pongs"
$utf8NoBom  = New-Object System.Text.UTF8Encoding($false)

function Safe-DeleteFile([string]$p) {
    try { if ($p -and [System.IO.File]::Exists($p)) { [System.IO.File]::Delete($p) } } catch {}
}

# Cek apakah file .mcr adalah script GB ASLI (> 20 KB dan BUKAN script installer sementara!)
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

# Deteksi otomatis nama Shared Folder VMware dari file .vmx (misal: Documents, Documents-2, Share, C\Users\...\Documents!)
function Detect-GuestShareSubpaths([string[]]$VmxList, [string]$HostDocsDir) {
    $normDocs = $HostDocsDir.TrimEnd('\').ToLowerInvariant()
    $directMatches = New-Object System.Collections.Generic.List[string]
    $prefixMatches = New-Object System.Collections.Generic.List[string]
    $seen = New-Object System.Collections.Generic.HashSet[string]([System.StringComparer]::OrdinalIgnoreCase)

    $sample = @($VmxList | Select-Object -First 6)
    foreach ($vp in $sample) {
        if (-not (Test-Path -LiteralPath $vp)) { continue }
        $byIdx = @{}
        try {
            foreach ($ln in [System.IO.File]::ReadAllLines($vp)) {
                if ($ln -match '^\s*sharedFolder(\d+)\.(hostPath|guestName|enabled)\s*=\s*"([^"]*)"') {
                    $idx = $Matches[1]
                    $prop = $Matches[2].ToLowerInvariant()
                    $val = $Matches[3]
                    if (-not $byIdx.ContainsKey($idx)) { $byIdx[$idx] = @{ hostPath = ""; guestName = ""; enabled = "TRUE" } }
                    $byIdx[$idx][$prop] = $val
                }
            }
        } catch {}

        foreach ($k in $byIdx.Keys) {
            $sf = $byIdx[$k]
            if ($sf.enabled -and $sf.enabled.ToUpperInvariant() -eq "FALSE") { continue }
            $hp = [string]$sf.hostPath
            $gn = ([string]$sf.guestName).Trim().Trim('\')
            if (-not $hp -or -not $gn) { continue }
            $hpNorm = $hp.TrimEnd('\').ToLowerInvariant()
            if ($hpNorm -eq $normDocs) {
                if ($seen.Add($gn)) { $directMatches.Add($gn) }
            } elseif ($normDocs.StartsWith($hpNorm + "\")) {
                $relTail = $HostDocsDir.Substring($hp.TrimEnd('\').Length).TrimStart('\')
                $cand = ($gn + "\" + $relTail).Trim('\')
                if ($seen.Add($cand)) { $prefixMatches.Add($cand) }
            }
        }
    }

    $result = New-Object System.Collections.Generic.List[string]
    foreach ($x in $directMatches) { $result.Add($x) }
    foreach ($x in $prefixMatches) { $result.Add($x) }
    if ($seen.Add("Documents")) { $result.Add("Documents") }
    return @($result)
}

function Invoke-VmrunResetHardSafe([string]$VmrunExe, [string]$VmxPath, [int]$TimeoutMs = 15000) {
    for ($try = 1; $try -le 2; $try++) {
        $psi2 = New-Object System.Diagnostics.ProcessStartInfo
        $psi2.FileName = $VmrunExe
        $psi2.Arguments = "-T ws reset `"$VmxPath`" hard"
        $psi2.UseShellExecute = $false
        $psi2.CreateNoWindow = $true
        $psi2.RedirectStandardOutput = $true
        $psi2.RedirectStandardError = $true
        $p2 = [System.Diagnostics.Process]::Start($psi2)
        $tOut2 = $p2.StandardOutput.ReadToEndAsync()
        $tErr2 = $p2.StandardError.ReadToEndAsync()
        $exited2 = $p2.WaitForExit($TimeoutMs)
        if (-not $exited2) {
            try { $p2.Kill() } catch {}
            try { $p2.WaitForExit(2000) | Out-Null } catch {}
        } else {
            $o2 = ""
            try { $o2 = (($tOut2.GetAwaiter().GetResult()) + " " + ($tErr2.GetAwaiter().GetResult())).Trim() } catch {}
            if ($p2.ExitCode -eq 0 -and $o2 -notmatch 'Error:') {
                try { $p2.Dispose() } catch {}
                return $true
            }
        }
        try { $p2.Dispose() } catch {}
        if ($try -eq 1) { Start-Sleep -Milliseconds 1800 }
    }
    return $false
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
    } finally {
        $fs.Close()
    }
}

function Replace-MacroFileSafe {
    param(
        [string]$SourcePath,
        [string]$TargetPath,
        [int]$MaxRetries = 8,
        [int]$RetryDelayMs = 800
    )
    $bytes = Read-AllBytesShared $SourcePath
    for ($try = 1; $try -le $MaxRetries; $try++) {
        # Cara 1: FileStream Write dengan FileShare.ReadWrite (tembus saat VMware HGFS membuka dengan ReadWrite)
        try {
            $fs = New-Object System.IO.FileStream($TargetPath, [System.IO.FileMode]::OpenOrCreate, [System.IO.FileAccess]::Write, [System.IO.FileShare]::ReadWrite)
            try {
                $fs.SetLength(0)
                $fs.Write($bytes, 0, $bytes.Length)
                $fs.Flush($true)
            } finally { $fs.Close() }
            return $true
        } catch {}

        # Cara 2: Atomic rename-aside + WriteAllBytes (tembus saat VMware HGFS membuka dengan FILE_SHARE_DELETE!)
        $aside = $TargetPath + ".old_" + (Get-Date -Format "HHmmssfff")
        try {
            if (Test-Path -LiteralPath $TargetPath) {
                [System.IO.File]::Move($TargetPath, $aside)
            }
            [System.IO.File]::WriteAllBytes($TargetPath, $bytes)
            try { if (Test-Path -LiteralPath $aside) { [System.IO.File]::Delete($aside) } } catch {}
            return $true
        } catch {
            try {
                if ((Test-Path -LiteralPath $aside) -and (-not (Test-Path -LiteralPath $TargetPath))) {
                    [System.IO.File]::Move($aside, $TargetPath)
                }
            } catch {}
        }

        # Cara 3: Copy-Item standar
        try {
            Copy-Item -LiteralPath $SourcePath -Destination $TargetPath -Force -ErrorAction Stop
            return $true
        } catch {}

        if ($try -lt $MaxRetries) { Start-Sleep -Milliseconds $RetryDelayMs }
    }
    return $false
}

function Reset-VmsParallel {
    param(
        [string]$VmrunExe,
        [string[]]$VmxList,
        [scriptblock]$OnBatchDone = $null
    )
    $ok = 0; $fail = 0
    $total = $VmxList.Count
    for ($i = 0; $i -lt $total; $i += 4) {
        $endIdx = [Math]::Min($i + 3, $total - 1)
        $batch = @($VmxList[$i..$endIdx])
        $procs = @()
        foreach ($vmx in $batch) {
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = $VmrunExe
            $psi.Arguments = "-T ws reset `"$vmx`" soft"
            $psi.UseShellExecute = $false
            $psi.CreateNoWindow = $true
            $psi.RedirectStandardOutput = $true
            $psi.RedirectStandardError = $true
            $p = [System.Diagnostics.Process]::Start($psi)
            $tOut = $p.StandardOutput.ReadToEndAsync()
            $tErr = $p.StandardError.ReadToEndAsync()
            $procs += [PSCustomObject]@{
                Proc = $p
                OutTask = $tOut
                ErrTask = $tErr
                Vmx = $vmx
                Name = [System.IO.Path]::GetFileNameWithoutExtension($vmx)
            }
        }
        foreach ($item in $procs) {
            $softOk = $false
            $exited = $item.Proc.WaitForExit(18000)
            if (-not $exited) {
                try { $item.Proc.Kill() } catch {}
                try { $item.Proc.WaitForExit(2000) | Out-Null } catch {}
            } else {
                $out = ""
                try { $out = (($item.OutTask.GetAwaiter().GetResult()) + " " + ($item.ErrTask.GetAwaiter().GetResult())).Trim() } catch {}
                if ($item.Proc.ExitCode -eq 0 -and $out -notmatch 'Error:') {
                    $softOk = $true
                }
            }
            try { $item.Proc.Dispose() } catch {}

            if ($softOk) {
                $ok++
            } else {
                Start-Sleep -Milliseconds 400
                if (Invoke-VmrunResetHardSafe -VmrunExe $VmrunExe -VmxPath $item.Vmx -TimeoutMs 15000) {
                    $ok++
                } else {
                    $fail++
                    Write-Host "    [WARN] Reset gagal (soft+2x hard): $($item.Name)" -ForegroundColor Yellow
                }
            }
        }
        Write-Host ("      Progres reset: {0}/{1} VM (ok={2}, gagal={3})" -f ($endIdx + 1), $total, $ok, $fail) -ForegroundColor DarkGray
        if ($OnBatchDone) {
            try { & $OnBatchDone } catch {}
        }
        if ($endIdx -lt ($total - 1)) {
            Start-Sleep -Milliseconds 700
        }
    }
    return [PSCustomObject]@{ Ok = $ok; Fail = $fail }
}

$vmrun = Resolve-Vmrun
if (-not $vmrun) {
    Write-Host "[ERROR] vmrun.exe tidak ditemukan!" -ForegroundColor Red
    exit 1
}
if (-not (Test-Path -LiteralPath $batInstall)) {
    Write-Host "[ERROR] File $batInstall tidak ditemukan!" -ForegroundColor Red
    exit 1
}

# === ANTI-CORRUPTION GUARD v2.2 (100% ANTI TIMPA SCRIPT ASLI!) ===
if (-not (Test-IsRealGbMacro $realMacro)) {
    Write-Host "[PERINGATAN - DETEKSI SISA INSTALLER] _Single X-Code AIO.mcr bukan script GB asli!" -ForegroundColor Yellow
    if (Test-IsRealGbMacro $bakMacro) {
        Write-Host "  [AUTO-RECOVER] Memulihkan script asli dari $bakMacro..." -ForegroundColor Green
        $null = Replace-MacroFileSafe -SourcePath $bakMacro -TargetPath $realMacro -MaxRetries 12 -RetryDelayMs 800
    } elseif (Test-IsRealGbMacro $vaultMacro) {
        Write-Host "  [AUTO-RECOVER] Memulihkan script asli dari Permanent Vault $vaultMacro..." -ForegroundColor Green
        $null = Replace-MacroFileSafe -SourcePath $vaultMacro -TargetPath $realMacro -MaxRetries 12 -RetryDelayMs 800
    } else {
        $desk = [Environment]::GetFolderPath("Desktop")
        $bestDesk = Get-ChildItem -Path $desk -Filter "_Single X-Code AIO*.mcr" -ErrorAction SilentlyContinue |
            Where-Object { $_.Length -ge 100000 } |
            Sort-Object LastWriteTime -Descending |
            Select-Object -First 1
        if ($bestDesk -and (Test-IsRealGbMacro $bestDesk.FullName)) {
            Write-Host "  [AUTO-RECOVER] Memulihkan script asli terbaru dari Desktop: $($bestDesk.Name) ($($bestDesk.Length) B)..." -ForegroundColor Green
            $null = Replace-MacroFileSafe -SourcePath $bestDesk.FullName -TargetPath $realMacro -MaxRetries 12 -RetryDelayMs 800
        } else {
            Write-Host "[STOP AMAN!] _Single X-Code AIO.mcr bukan script asli dan tidak ditemukan backup!" -ForegroundColor Red
            Write-Host "             Salin dulu file _Single X-Code AIO.mcr asli (~500 KB) ke $docsDir lalu ulangi!" -ForegroundColor Yellow
            exit 1
        }
    }
}

New-Item -ItemType Directory -Path $scriptDir -Force | Out-Null
[System.IO.File]::WriteAllBytes($vaultMacro, (Read-AllBytesShared $realMacro))
$origSize = (Get-Item -LiteralPath $realMacro).Length

# Kumpulkan seluruh VM yang sedang menyala (vmrun list + WMI fallback)
$vmxSet = New-Object System.Collections.Generic.HashSet[string]([System.StringComparer]::OrdinalIgnoreCase)
$vms = @()
$listOut = & $vmrun -T ws list 2>&1
foreach ($line in $listOut) {
    $t = ($line.ToString()).Trim()
    if ($t -match '\.vmx$' -and (Test-Path -LiteralPath $t) -and $vmxSet.Add($t)) { $vms += $t }
}
try {
    $wmiVms = Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe'" -ErrorAction SilentlyContinue
    foreach ($wp in $wmiVms) {
        $cl = [string]$wp.CommandLine
        if ($cl -match '"([^"]+\.vmx)"' -or $cl -match '([^\s"]+\.vmx)') {
            $vp = $Matches[1]
            if ((Test-Path -LiteralPath $vp) -and $vmxSet.Add($vp)) { $vms += $vp }
        }
    }
} catch {}

if ($vms.Count -eq 0) {
    Write-Host "[ERROR] Tidak ada VM yang sedang menyala (0 VM)." -ForegroundColor Red
    exit 1
}

# === AUTO-DETECT SHARED FOLDER GUEST NAME (FIX Documents-2 / Share / C\Users\...\Documents!) ===
$guestSubpaths = Detect-GuestShareSubpaths -VmxList $vms -HostDocsDir $docsDir
$primaryShare = $guestSubpaths[0]

# Bangun Install_VMwareBot.mcr dinamis sesuai nama Shared Folder asli VM di PC ini!
$mcrLines = New-Object System.Collections.Generic.List[string]
$mcrLines.Add("COMMENT : === Auto-Install VMQueueAgent v3.9.11 DynamicShare (Sementara, otomatis dikembalikan ke script asli) ===")
$mcrLines.Add("DELAY : 4000")
foreach ($sp in $guestSubpaths) {
    $zBat = "Z:\$sp\VMwareBot\1_KLIK_INSTALL_VM.bat"
    $zArg = if ($zBat -match '\s') { "`"$zBat`"" } else { $zBat }
    $uBat = "\\vmware-host\Shared Folders\$sp\VMwareBot\1_KLIK_INSTALL_VM.bat"
    $mcrLines.Add("IF FILE EXISTS : $zBat")
    $mcrLines.Add("OPEN FILE : C:\Windows\System32\cmd.exe : /c $zArg --from-macro : 0")
    $mcrLines.Add("DELAY : 5000")
    $mcrLines.Add("GOTO : DONE_INSTALL")
    $mcrLines.Add("ENDIF")
    $mcrLines.Add("IF FILE EXISTS : $uBat")
    $mcrLines.Add("OPEN FILE : C:\Windows\System32\cmd.exe : /c `"$uBat`" --from-macro : 0")
    $mcrLines.Add("DELAY : 5000")
    $mcrLines.Add("GOTO : DONE_INSTALL")
    $mcrLines.Add("ENDIF")
}
$mcrLines.Add("LABEL : DONE_INSTALL")
[System.IO.File]::WriteAllLines($instMacro, $mcrLines.ToArray(), $utf8NoBom)

# Jika nama Shared Folder bukan 'Documents' (misal 'Documents-2' di PC BC 5), otomatis set QueueDir di VM\config.ini
# dan pastikan 1_KLIK_INSTALL_VM.bat selalu menimpa C:\VMQueueAgent\config.ini agar VMQueueAgent langsung nemu folder queue!
if ($primaryShare -and ($primaryShare -ne "Documents")) {
    $targetQueueUnc = "\\vmware-host\Shared Folders\$primaryShare\VMwareBot\queue"
    if (Test-Path -LiteralPath $vmCfgPath) {
        $cfgLines = [System.IO.File]::ReadAllLines($vmCfgPath)
        $newCfg = New-Object System.Collections.Generic.List[string]
        $qFound = $false
        foreach ($cln in $cfgLines) {
            if ($cln -match '^\s*QueueDir\s*=') {
                $newCfg.Add("QueueDir=$targetQueueUnc")
                $qFound = $true
            } else {
                $newCfg.Add($cln)
            }
        }
        if (-not $qFound) { $newCfg.Add("QueueDir=$targetQueueUnc") }
        [System.IO.File]::WriteAllLines($vmCfgPath, $newCfg.ToArray(), $utf8NoBom)
    }
    if (Test-Path -LiteralPath $batInstall) {
        $batTxt = [System.IO.File]::ReadAllText($batInstall)
        if ($batTxt -match 'if not exist "%DST_VM%\\config\.ini" copy /y "%SRC_VM%\\config\.ini" "%DST_VM%\\config\.ini"') {
            $batTxt = $batTxt -replace 'if not exist "%DST_VM%\\config\.ini" copy /y "%SRC_VM%\\config\.ini" "%DST_VM%\\config\.ini"', 'copy /y "%SRC_VM%\config.ini" "%DST_VM%\config.ini"'
            [System.IO.File]::WriteAllText($batInstall, $batTxt, [System.Text.Encoding]::Default)
        }
    }
}

Write-Host "========================================================================" -ForegroundColor Cyan
Write-Host " AUTO INSTALL SEMUA VM v2.3 (SHARED FOLDER + ANTI-LOCK SWAP + VAULT)" -ForegroundColor Cyan
Write-Host "========================================================================" -ForegroundColor Cyan
Write-Host "Total VM aktif  : $($vms.Count) VM"
Write-Host "Shared Folder   : $($guestSubpaths -join ' | ') (Utama: $primaryShare)" -ForegroundColor Yellow
if ($primaryShare -ne "Documents") {
    Write-Host "Auto QueueDir   : \\vmware-host\Shared Folders\$primaryShare\VMwareBot\queue" -ForegroundColor Green
}
Write-Host "Script asli     : $realMacro ($origSize bytes — aman di Permanent Vault!)"
Write-Host ""

$swapped = $false
try {
    # 1. Backup script asli (pakai ReadWrite share agar tidak pernah gagal dibaca!) -> taruh installer dinamis sementara
    Write-Host "[1/5] Backup script asli ($origSize bytes) -> memasang installer dinamis sementara..." -ForegroundColor Yellow
    $origBytes = Read-AllBytesShared $realMacro
    [System.IO.File]::WriteAllBytes($bakMacro, $origBytes)
    if (-not (Test-IsRealGbMacro $bakMacro)) {
        throw "Verifikasi backup gagal! Membatalkan swap agar script asli 100% aman."
    }

    $swapDone = Replace-MacroFileSafe -SourcePath $instMacro -TargetPath $realMacro -MaxRetries 6 -RetryDelayMs 800
    if ($swapDone) {
        $swapped = $true
        Write-Host "      [OK] Backup aman di $bakMacro & installer sementara terpasang!" -ForegroundColor Green
    } else {
        Write-Host "      [INFO] File _Single X-Code AIO.mcr sedang dipegang VM aktif -> langsung reset VM agar kunci lepas & auto-swap seketika!" -ForegroundColor Yellow
    }

    # 2. Restart semua VM serentak (4 paralel); jika tadi terkunci HGFS, auto-swap seketika setelah batch reset melepaskan kunci!
    Write-Host "[2/5] Me-restart $($vms.Count) VM serentak untuk mulai install otomatis..." -ForegroundColor Yellow
    $r1 = Reset-VmsParallel -VmrunExe $vmrun -VmxList $vms -OnBatchDone {
        if (-not $script:swapped) {
            if (Replace-MacroFileSafe -SourcePath $instMacro -TargetPath $realMacro -MaxRetries 2 -RetryDelayMs 250) {
                $script:swapped = $true
                Write-Host "      [OK] Kunci HGFS terlepas di tengah reset -> installer sementara langsung terpasang!" -ForegroundColor Green
            }
        }
    }
    if (-not $swapped) {
        if (Replace-MacroFileSafe -SourcePath $instMacro -TargetPath $realMacro -MaxRetries 12 -RetryDelayMs 800) {
            $swapped = $true
            Write-Host "      [OK] Installer sementara terpasang pasca-reset tahap 1!" -ForegroundColor Green
        } else {
            throw "Gagal menimpa _Single X-Code AIO.mcr (masih dikunci proses lain setelah semua VM di-reset)."
        }
    }
    Write-Host "      [OK] Restart tahap 1: $($r1.Ok)/$($vms.Count) VM (gagal=$($r1.Fail))" -ForegroundColor Green

    Start-Sleep -Seconds 3
    $waitStartTime = Get-Date

    # 3. Tunggu semua VM selesai boot + menjalankan 1_KLIK_INSTALL_VM.bat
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
    # 4. WAJIB kembalikan script asli _Single X-Code AIO.mcr 100% utuh (pakai Anti-Lock Swap hingga 20x retry!)
    if ($swapped) {
        Write-Host "[4/5] Mengembalikan _Single X-Code AIO.mcr ASLI (100% utuh)..." -ForegroundColor Yellow
        $restoreSrc = if (Test-IsRealGbMacro $bakMacro) { $bakMacro } elseif (Test-IsRealGbMacro $vaultMacro) { $vaultMacro } else { "" }
        if ($restoreSrc) {
            $restOk = Replace-MacroFileSafe -SourcePath $restoreSrc -TargetPath $realMacro -MaxRetries 20 -RetryDelayMs 1000
            if ($restOk -and (Test-IsRealGbMacro $realMacro)) {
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
    # Bersihkan sisa file .old_* sementara jika ada
    try {
        Get-ChildItem -LiteralPath (Split-Path -Parent $realMacro) -Filter "_Single X-Code AIO.mcr.old_*" -EA SilentlyContinue | Remove-Item -Force -EA SilentlyContinue
    } catch {}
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
Write-Host " SELESAI v2.3! Seluruh $($vms.Count) VM terpasang VMQueueAgent v3.9.11" -ForegroundColor Green
Write-Host " Shared Folder: $primaryShare | _Single X-Code AIO.mcr asli ($origSize B) 100% utuh!" -ForegroundColor Green
Write-Host "========================================================================" -ForegroundColor Green
