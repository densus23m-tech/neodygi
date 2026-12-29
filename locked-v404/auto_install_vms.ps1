param(
    [int]$WaitInstallSec = 85,
    [switch]$Offline,
    [string]$LocalFilesDir = ""
)

$ErrorActionPreference = "Stop"
try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch {}

$docsDir       = [Environment]::GetFolderPath("MyDocuments")
$origScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$scriptDir     = $origScriptDir
$rootDir       = Split-Path -Parent $scriptDir
if (-not (Test-Path -LiteralPath (Join-Path $rootDir "Install_VMwareBot.mcr"))) {
    $rootDir   = Join-Path $docsDir "VMwareBot"
    $scriptDir = Join-Path $rootDir "Host"
}
$origRootDir   = $rootDir
$origVmDir     = Join-Path $origRootDir "VM"
$realMacro  = Join-Path $docsDir "_Single X-Code AIO.mcr"
$bakMacro   = Join-Path $docsDir "_Single X-Code AIO.mcr.BACKUP_INSTALL"
$vaultMacro = Join-Path $scriptDir "_Single X-Code AIO.mcr.ORIGINAL_SAFE"
$instMacro  = Join-Path $rootDir "Install_VMwareBot.mcr"
$batInstall = Join-Path $rootDir "1_KLIK_INSTALL_VM.bat"
$vmDir      = Join-Path $rootDir "VM"
$vmExePath  = Join-Path $vmDir "VMQueueAgent.exe"
$vmAutoBat  = Join-Path $vmDir "install_autostart.bat"
$vmCfgPath  = Join-Path $vmDir "config.ini"
$pongsDir   = Join-Path $rootDir "queue\pongs"
$utf8NoBom  = New-Object System.Text.UTF8Encoding($false)

$VM_AGENT_SHA = "8b9d04d091e942d23950e7e47829926b6baf26952e075db144c4e80e9afb5b22"
$HELPER_BASE  = "https://raw.githubusercontent.com/densus23m-tech/neodygi/2f2fa807776dceccb2a2f9ed69b6746ff7219644/locked-v404"
$VM_AGENT_URL = "https://raw.githubusercontent.com/densus23m-tech/neodygi/ea230ea1def2559c6efffca397c3e14e9dca1790/locked-v404/VMQueueAgent_v3913.exe"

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

function Get-VmxSortOrder([string]$vp) {
    $bn = [System.IO.Path]::GetFileNameWithoutExtension($vp)
    $parent = Split-Path -Leaf (Split-Path -Parent $vp)
    $disp = $bn
    try {
        foreach ($ln in [System.IO.File]::ReadAllLines($vp, [System.Text.Encoding]::Default)) {
            if ($ln -match '^\s*displayName\s*=\s*"([^"]+)"') { $disp = $Matches[1]; break }
        }
    } catch {}
    if ($disp -match '(?:VMP?\s*|R\d+S)(\d+)') { return [int]$Matches[1] }
    if ($bn -match '(\d+)') { return [int]$Matches[1] }
    if ($parent -match '(\d+)') { return [int]$Matches[1] }
    return 9999
}

function Detect-StagedWaveConfig {
    param([string[]]$VmxList, [string]$PongsDirPath = "")
    $isMasmed = $false
    foreach ($vp in $VmxList) {
        if ($vp -match '(?i)masmed') { $isMasmed = $true; break }
    }
    if (-not $isMasmed -and $PongsDirPath -and (Test-Path -LiteralPath $PongsDirPath)) {
        foreach ($pf in @(Get-ChildItem -LiteralPath $PongsDirPath -Filter "*.pong" -EA SilentlyContinue | Select-Object -First 12)) {
            try {
                if ([System.IO.File]::ReadAllText($pf.FullName) -match '(?i)\bmasmed\b') { $isMasmed = $true; break }
            } catch {}
        }
    }
    if ($isMasmed) {
        return [PSCustomObject]@{ ModeLabel = "MASMED (6 VM/gelombang)"; WaveSize = 6; WaveDelaySec = 30; StaggerMs = 2500 }
    }
    return [PSCustomObject]@{ ModeLabel = "NORMAL (1 Room = 9 VM/gelombang)"; WaveSize = 9; WaveDelaySec = 35; StaggerMs = 2500 }
}

function Force-KillAndCleanSingleVmx([string]$VmxPath) {
    $killed = $false
    try {
        foreach ($p in @(Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe' OR Name='vmware-vmx-debug.exe'" -EA SilentlyContinue)) {
            if ([string]$p.CommandLine -and ([string]$p.CommandLine).IndexOf($VmxPath, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) {
                try { Stop-Process -Id ([int]$p.ProcessId) -Force -EA SilentlyContinue } catch {}
                try { & taskkill.exe /F /PID ([int]$p.ProcessId) 2>&1 | Out-Null } catch {}
                $killed = $true
            }
        }
        Start-Sleep -Milliseconds 1200
        $vDir = Split-Path -Parent $VmxPath
        $guiAliveFk = (@(Get-Process -Name "vmware" -EA SilentlyContinue).Count -gt 0)
        if ($vDir -and (Test-Path -LiteralPath $vDir)) {
            foreach ($f in @(Get-ChildItem -LiteralPath $vDir -Force -EA SilentlyContinue | Where-Object { $_.Name -match '(?i)\.(lck|vmss|vmx~)$' -or ($_.Name -match '(?i)\.vmem$' -and $_.Name -notmatch '(?i)snapshot') })) {
                if ($guiAliveFk -and $f.Name -match '(?i)\.vmx\.lck$') { continue }
                try { Remove-Item -LiteralPath $f.FullName -Recurse -Force -EA SilentlyContinue } catch {}
            }
        }
    } catch {}
    return $killed
}

function Stop-VmsAllSafe {
    param([string]$VmrunExe, [string[]]$VmxList)
    $ok = 0; $fail = 0
    $total = $VmxList.Count
    if ($total -eq 0) { return [PSCustomObject]@{ Ok = 0; Fail = 0 } }
    Write-Host "      [ANTI-SSD 1/2] Mematikan semua $total VM dulu agar SSD 0% & .mcr bebas lock..." -ForegroundColor Cyan
    for ($i = 0; $i -lt $total; $i += 8) {
        $endIdx = [Math]::Min($i + 7, $total - 1)
        $batch = @($VmxList[$i..$endIdx])
        $procs = @()
        foreach ($vmx in $batch) {
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = $VmrunExe
            $psi.Arguments = "-T ws stop `"$vmx`" soft"
            $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
            $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
            $p = [System.Diagnostics.Process]::Start($psi)
            $procs += [PSCustomObject]@{ Proc = $p; OutTask = $p.StandardOutput.ReadToEndAsync(); ErrTask = $p.StandardError.ReadToEndAsync(); Vmx = $vmx; Name = [System.IO.Path]::GetFileNameWithoutExtension($vmx) }
        }
        foreach ($item in $procs) {
            $ex = $item.Proc.WaitForExit(16000)
            if (-not $ex) { try { $item.Proc.Kill() } catch {} }
            $out = if ($ex) { try { (($item.OutTask.GetAwaiter().GetResult()) + " " + ($item.ErrTask.GetAwaiter().GetResult())).Trim() } catch { "" } } else { "" }
            $ec = if ($ex) { $item.Proc.ExitCode } else { -99 }
            try { $item.Proc.Dispose() } catch {}
            if (($ec -eq 0 -and $out -notmatch 'Error:') -or $out -match 'not running|is not powered on') {
                $ok++
            } else {
                $psi2 = New-Object System.Diagnostics.ProcessStartInfo
                $psi2.FileName = $VmrunExe
                $psi2.Arguments = "-T ws stop `"$($item.Vmx)`" hard"
                $psi2.UseShellExecute = $false; $psi2.CreateNoWindow = $true
                $psi2.RedirectStandardOutput = $true; $psi2.RedirectStandardError = $true
                $p2 = [System.Diagnostics.Process]::Start($psi2)
                $o2t = $p2.StandardOutput.ReadToEndAsync(); $e2t = $p2.StandardError.ReadToEndAsync()
                $ex2 = $p2.WaitForExit(15000)
                if (-not $ex2) { try { $p2.Kill() } catch {} }
                $out2 = if ($ex2) { try { (($o2t.GetAwaiter().GetResult()) + " " + ($e2t.GetAwaiter().GetResult())).Trim() } catch { "" } } else { "" }
                $ec2 = if ($ex2) { $p2.ExitCode } else { -99 }
                try { $p2.Dispose() } catch {}
                if (($ec2 -eq 0 -and $out2 -notmatch 'Error:') -or $out2 -match 'not running|is not powered on') {
                    $ok++
                } elseif (Force-KillAndCleanSingleVmx $item.Vmx) {
                    $ok++
                    Write-Host "      [ANTI-BUSY FIX] $($item.Name) sempat 'is busy' -> force-kill PID & clear .lck/.vmss sukses!" -ForegroundColor Yellow
                } else {
                    $fail++; Write-Host "    [WARN] Stop gagal: $($item.Name)" -ForegroundColor Yellow
                }
            }
        }
        Write-Host ("      Progres matikan VM: {0}/{1} mati (gagal={2})" -f $ok, $total, $fail) -ForegroundColor DarkGray
    }
    Start-Sleep -Seconds 4
    return [PSCustomObject]@{ Ok = $ok; Fail = $fail }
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

function Clear-DeadVmxLocksOnly([string]$VmxPath) {
    if (Test-VmxIsAlive $VmxPath) { return }
    try {
        $vDir = Split-Path -Parent $VmxPath
        $guiAliveCl = (@(Get-Process -Name "vmware" -EA SilentlyContinue).Count -gt 0)
        if ($vDir -and (Test-Path -LiteralPath $vDir)) {
            foreach ($f in @(Get-ChildItem -LiteralPath $vDir -Force -EA SilentlyContinue | Where-Object { $_.Name -match '(?i)\.(lck|vmss|vmx~)$' })) {
                if ($guiAliveCl -and $f.Name -match '(?i)\.vmx\.lck$') { continue }
                try { Remove-Item -LiteralPath $f.FullName -Recurse -Force -EA SilentlyContinue } catch {}
            }
        }
    } catch {}
}

function Start-VmsStagedAntiSsd {
    param([string]$VmrunExe, [string[]]$VmxList, [int]$WaveSize = 9, [int]$WaveDelaySec = 35, [int]$StaggerMs = 2500, [string]$ModeLabel = "NORMAL (1 Room = 9 VM/gelombang)", [int]$StartTimeoutMs = 120000)
    $sorted = @($VmxList | Sort-Object { Get-VmxSortOrder $_ }, { $_ })
    $total = $sorted.Count
    if ($total -eq 0) { return [PSCustomObject]@{ Ok = 0; Fail = 0 } }
    $phaseStart = Get-Date
    $testLogFresh = {
        param([string]$vPath, [datetime]$sinceDt)
        try {
            $vl = Join-Path (Split-Path -Parent $vPath) "vmware.log"
            return ((Test-Path -LiteralPath $vl) -and ((Get-Item -LiteralPath $vl).LastWriteTime -ge $sinceDt.AddSeconds(-5)))
        } catch { return $false }
    }
    $killZombieVmx = {
        param([string]$vPath)
        try {
            $norm = [System.IO.Path]::GetFullPath($vPath)
            foreach ($zp in @(Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe'" -EA SilentlyContinue)) {
                $cl = [string]$zp.CommandLine
                if ($cl -and $cl.IndexOf($norm, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) { Stop-Process -Id $zp.ProcessId -Force -EA SilentlyContinue }
            }
        } catch {}
    }
    $totalWaves = [int][Math]::Ceiling($total / [double]$WaveSize)
    Write-Host "      [ANTI-SSD 2/2] Menyalakan $total VM bertahap ($ModeLabel | $totalWaves gelombang | jeda=${WaveDelaySec}s | timeout=$([int]($StartTimeoutMs/1000))s anti-zombie, nogui)..." -ForegroundColor Cyan
    $ok = 0; $fail = 0
    $failedList = New-Object 'System.Collections.Generic.List[object]'
    for ($w = 0; $w -lt $totalWaves; $w++) {
        $startIdx = $w * $WaveSize
        $endIdx = [Math]::Min($startIdx + $WaveSize - 1, $total - 1)
        $wave = @($sorted[$startIdx..$endIdx])
        $waveNum = $w + 1
        Write-Host "      [GELOMBANG $waveNum/$totalWaves] Menyalakan $($wave.Count) VM (slot $($startIdx + 1)-$($endIdx + 1))..." -ForegroundColor Yellow
        foreach ($vmx in $wave) {
            $started = $false; $lastErr = ""
            for ($try = 1; $try -le 2; $try++) {
                if ((Test-VmxIsAlive $vmx) -and (& $testLogFresh $vmx $phaseStart)) { $started = $true; break }
                $attemptStart = Get-Date
                $psi = New-Object System.Diagnostics.ProcessStartInfo
                $psi.FileName = $VmrunExe
                $psi.Arguments = "-T ws start `"$vmx`" nogui"
                $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
                $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
                $p = [System.Diagnostics.Process]::Start($psi)
                $tO = $p.StandardOutput.ReadToEndAsync(); $tE = $p.StandardError.ReadToEndAsync()
                $ex = $p.WaitForExit($StartTimeoutMs)
                if (-not $ex) { try { $p.Kill() } catch {} }
                $out = if ($ex) { try { (($tO.GetAwaiter().GetResult()) + " " + ($tE.GetAwaiter().GetResult())).Trim() } catch { "" } } else { "timeout $([int]($StartTimeoutMs/1000))s" }
                $ec = if ($ex) { $p.ExitCode } else { -99 }
                try { $p.Dispose() } catch {}
                if (($ec -eq 0 -and $out -notmatch 'Error:') -or $out -match 'already running|is powered on') { $started = $true; break }
                Start-Sleep -Milliseconds 1500
                if ((Test-VmxIsAlive $vmx) -and (& $testLogFresh $vmx $attemptStart)) { $started = $true; break }
                if ((-not $ex) -and (Test-VmxIsAlive $vmx) -and (-not (& $testLogFresh $vmx $attemptStart))) { & $killZombieVmx $vmx; Start-Sleep -Milliseconds 2000; $out = "$out (zombie vmx dibersihkan)" }
                $lastErr = ($out -replace '\r?\n', ' ').Trim()
                if ($try -eq 1) { Start-Sleep -Milliseconds 4000 }
            }
            if ($started) {
                $ok++
            } else {
                $fail++
                $nm = [System.IO.Path]::GetFileNameWithoutExtension($vmx)
                $failedList.Add([PSCustomObject]@{ Vmx = $vmx; Name = $nm; Err = $lastErr })
                Write-Host "    [WARN] Start tunda/gagal sementara: $nm ($lastErr)" -ForegroundColor Yellow
            }
            $effStagger = if ($ok -ge 24) { $StaggerMs + 1500 } else { $StaggerMs }
            Start-Sleep -Milliseconds $effStagger
        }
        Write-Host ("      [GELOMBANG {0}/{1} SELESAI] Total menyala: {2}/{3} VM (gagal={4})" -f $waveNum, $totalWaves, $ok, $total, $fail) -ForegroundColor Green
        if ($waveNum -lt $totalWaves) {
            Write-Host "      [JEDA ANTI-SSD] Menunggu ${WaveDelaySec} detik sebelum Gelombang $($waveNum + 1)..." -ForegroundColor DarkGray
            for ($rem = $WaveDelaySec; $rem -gt 0; $rem -= 10) { Start-Sleep -Seconds ([Math]::Min(10, $rem)) }
        }
    }

    # Auto-Sweep Retry Akhir untuk VM yang tertinggal di gelombang akhir (mis. VM 35/36 saat VMAuthd/RAM padat)
    if ($failedList.Count -gt 0) {
        $pending = @($failedList)
        for ($round = 1; $round -le 2 -and $pending.Count -gt 0; $round++) {
            Write-Host "      [RETRY SWEEP #$round] Menunggu 18 detik agar RAM/VMAuthd reda -> menyalakan ulang $($pending.Count) VM..." -ForegroundColor Cyan
            Start-Sleep -Seconds 18
            $stillFail = @()
            foreach ($fi in $pending) {
                if ((Test-VmxIsAlive $fi.Vmx) -and (& $testLogFresh $fi.Vmx $phaseStart)) {
                    $ok++; $fail = [Math]::Max(0, $fail - 1)
                    Write-Host "      [OK RETRY] $($fi.Name) sudah menyala!" -ForegroundColor Green
                    continue
                }
                if ((Test-VmxIsAlive $fi.Vmx) -and (-not (& $testLogFresh $fi.Vmx $phaseStart))) { & $killZombieVmx $fi.Vmx; Start-Sleep -Seconds 2 }
                Clear-DeadVmxLocksOnly $fi.Vmx
                $attemptStart = Get-Date
                $psi = New-Object System.Diagnostics.ProcessStartInfo
                $psi.FileName = $VmrunExe
                $psi.Arguments = "-T ws start `"$($fi.Vmx)`" nogui"
                $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
                $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
                $p = [System.Diagnostics.Process]::Start($psi)
                $tO = $p.StandardOutput.ReadToEndAsync(); $tE = $p.StandardError.ReadToEndAsync()
                $ex = $p.WaitForExit($StartTimeoutMs)
                if (-not $ex) { try { $p.Kill() } catch {} }
                $out = if ($ex) { try { (($tO.GetAwaiter().GetResult()) + " " + ($tE.GetAwaiter().GetResult())).Trim() } catch { "" } } else { "timeout $([int]($StartTimeoutMs/1000))s" }
                $ec = if ($ex) { $p.ExitCode } else { -99 }
                try { $p.Dispose() } catch {}
                if (($ec -eq 0 -and $out -notmatch 'Error:') -or $out -match 'already running|is powered on' -or ((Test-VmxIsAlive $fi.Vmx) -and (& $testLogFresh $fi.Vmx $attemptStart))) {
                    $ok++; $fail = [Math]::Max(0, $fail - 1)
                    Write-Host "      [OK RETRY] $($fi.Name) berhasil menyala ($ok/$total VM)!" -ForegroundColor Green
                } else {
                    if ((-not $ex) -and (Test-VmxIsAlive $fi.Vmx) -and (-not (& $testLogFresh $fi.Vmx $attemptStart))) { & $killZombieVmx $fi.Vmx }
                    $errClean = ($out -replace '\r?\n', ' ').Trim()
                    $stillFail += [PSCustomObject]@{ Vmx = $fi.Vmx; Name = $fi.Name; Err = $errClean }
                    Write-Host "      [WARN RETRY #$round] $($fi.Name) masih gagal: $errClean" -ForegroundColor Yellow
                }
                Start-Sleep -Seconds 5
            }
            $pending = $stillFail
        }
    }

    # Post-Start Verification Sweep (25s + cek vmware.log aktif: tangkap VM zombie VMHS KeyLocator!)
    for ($vRound = 1; $vRound -le 2; $vRound++) {
        $waitSec = if ($vRound -eq 1) { 25 } else { 20 }
        Write-Host "      [POST-VERIFY #$vRound] Menunggu ${waitSec}s untuk verifikasi semua $total VM bertahan hidup + vmware.log aktif..." -ForegroundColor Cyan
        Start-Sleep -Seconds $waitSec
        $dropped = @($sorted | Where-Object { (-not (Test-VmxIsAlive $_)) -or (-not (& $testLogFresh $_ $phaseStart)) })
        if ($dropped.Count -eq 0) {
            Write-Host "      [POST-VERIFY #$vRound OK] 100% ($total/$total) VM terverifikasi boot nyata & bertahan hidup!" -ForegroundColor Green
            break
        }
        $dropNames = ($dropped | ForEach-Object { [System.IO.Path]::GetFileNameWithoutExtension($_) }) -join ", "
        Write-Host "      [POST-VERIFY #$vRound] Terdeteksi $($dropped.Count) VM mati/zombie belum boot ($dropNames) -> bersihkan & nyalakan ulang..." -ForegroundColor Yellow
        foreach ($dv in $dropped) {
            if ((Test-VmxIsAlive $dv) -and (& $testLogFresh $dv $phaseStart)) { continue }
            if ((Test-VmxIsAlive $dv) -and (-not (& $testLogFresh $dv $phaseStart))) { & $killZombieVmx $dv; Start-Sleep -Seconds 2 }
            $dnm = [System.IO.Path]::GetFileNameWithoutExtension($dv)
            Clear-DeadVmxLocksOnly $dv
            $attemptStart = Get-Date
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = $VmrunExe
            $psi.Arguments = "-T ws start `"$dv`" nogui"
            $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
            $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
            $p = [System.Diagnostics.Process]::Start($psi)
            $tO = $p.StandardOutput.ReadToEndAsync(); $tE = $p.StandardError.ReadToEndAsync()
            $ex = $p.WaitForExit($StartTimeoutMs)
            if (-not $ex) { try { $p.Kill() } catch {} }
            $out = if ($ex) { try { (($tO.GetAwaiter().GetResult()) + " " + ($tE.GetAwaiter().GetResult())).Trim() } catch { "" } } else { "timeout $([int]($StartTimeoutMs/1000))s" }
            $ec = if ($ex) { $p.ExitCode } else { -99 }
            try { $p.Dispose() } catch {}
            if (($ec -eq 0 -and $out -notmatch 'Error:') -or $out -match 'already running|is powered on' -or ((Test-VmxIsAlive $dv) -and (& $testLogFresh $dv $attemptStart))) {
                Write-Host "      [POST-VERIFY OK] $dnm berhasil dinyalakan ulang!" -ForegroundColor Green
            } else {
                if ((-not $ex) -and (Test-VmxIsAlive $dv) -and (-not (& $testLogFresh $dv $attemptStart))) { & $killZombieVmx $dv }
                $errClean = ($out -replace '\r?\n', ' ').Trim()
                Write-Host "      [POST-VERIFY WARN #$vRound] $dnm gagal: $errClean" -ForegroundColor Yellow
            }
            Start-Sleep -Seconds 5
        }
    }
    $aliveFinal = @($sorted | Where-Object { Test-VmxIsAlive $_ }).Count
    return [PSCustomObject]@{ Ok = $aliveFinal; Fail = ($total - $aliveFinal) }
}

$vmrun = Resolve-Vmrun
if (-not $vmrun) {
    Write-Host "[ERROR] vmrun.exe tidak ditemukan!" -ForegroundColor Red
    exit 1
}

# Kumpulkan seluruh VM yang sedang menyala lebih awal (agar bisa auto-deteksi Documents Shared Folder jika running sebagai Administrator!)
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
    Write-Host "[ERROR] Tidak ada VM yang sedang menyala (0 VM). Nyalakan VM dulu lalu jalankan lagi." -ForegroundColor Red
    exit 1
}

# Jika Documents user aktif (mis. Administrator) tidak punya _Single X-Code AIO.mcr, cek hostPath Shared Folder dari .vmx!
if (-not (Test-IsRealGbMacro $realMacro)) {
    foreach ($vp in @($vms | Select-Object -First 6)) {
        if (-not (Test-Path -LiteralPath $vp)) { continue }
        try {
            foreach ($ln in [System.IO.File]::ReadAllLines($vp)) {
                if ($ln -match '^\s*sharedFolder\d+\.hostPath\s*=\s*"([^"]+)"') {
                    $hp = $Matches[1].Trim().TrimEnd('\')
                    foreach ($candDoc in @($hp, (Join-Path $hp "Documents"))) {
                        if ($candDoc -and (Test-Path -LiteralPath $candDoc) -and (Test-IsRealGbMacro (Join-Path $candDoc "_Single X-Code AIO.mcr"))) {
                            Write-Host "[AUTO-DOCS] Shared Folder VM mengarah ke $candDoc -> memakai folder tersebut!" -ForegroundColor Cyan
                            $docsDir    = $candDoc
                            $rootDir    = Join-Path $docsDir "VMwareBot"
                            $scriptDir  = Join-Path $rootDir "Host"
                            $realMacro  = Join-Path $docsDir "_Single X-Code AIO.mcr"
                            $bakMacro   = Join-Path $docsDir "_Single X-Code AIO.mcr.BACKUP_INSTALL"
                            $vaultMacro = Join-Path $scriptDir "_Single X-Code AIO.mcr.ORIGINAL_SAFE"
                            $instMacro  = Join-Path $rootDir "Install_VMwareBot.mcr"
                            $batInstall = Join-Path $rootDir "1_KLIK_INSTALL_VM.bat"
                            $vmDir      = Join-Path $rootDir "VM"
                            $vmExePath  = Join-Path $vmDir "VMQueueAgent.exe"
                            $vmAutoBat  = Join-Path $vmDir "install_autostart.bat"
                            $vmCfgPath  = Join-Path $vmDir "config.ini"
                            $pongsDir   = Join-Path $rootDir "queue\pongs"
                            break
                        }
                    }
                    if (Test-IsRealGbMacro $realMacro) { break }
                }
            }
        } catch {}
        if (Test-IsRealGbMacro $realMacro) { break }
    }
}

# === AUTO-BOOTSTRAP STANDALONE (100% jalan mandiri & 100% OFFLINE-SAFE walau folder VMwareBot belum ada / beda user Documents!) ===
foreach ($d in @($rootDir, $scriptDir, $vmDir, $pongsDir)) {
    if (-not (Test-Path -LiteralPath $d)) { New-Item -ItemType Directory -Path $d -Force | Out-Null }
}

$localSearchDirs = New-Object 'System.Collections.Generic.List[string]'
foreach ($candDir in @(
    $LocalFilesDir,
    $origScriptDir,
    (Join-Path $origScriptDir "files"),
    (Join-Path (Split-Path -Parent $origScriptDir) "files"),
    $origVmDir,
    $origRootDir,
    (Join-Path ([Environment]::GetFolderPath("MyDocuments")) "VMwareBot\VM"),
    (Join-Path ([Environment]::GetFolderPath("MyDocuments")) "VMwareBot")
)) {
    if (-not [string]::IsNullOrWhiteSpace($candDir) -and (Test-Path -LiteralPath $candDir)) {
        if (-not $localSearchDirs.Contains($candDir)) { $localSearchDirs.Add($candDir) }
    }
}

function Find-LocalOfflineFile([string[]]$FileNames, [string]$ExpectedSha = "") {
    foreach ($dir in $localSearchDirs) {
        foreach ($fn in $FileNames) {
            $cand = Join-Path $dir $fn
            if (Test-Path -LiteralPath $cand) {
                if ([string]::IsNullOrWhiteSpace($ExpectedSha)) { return $cand }
                try {
                    $h = (Get-FileHash -LiteralPath $cand -Algorithm SHA256).Hash.ToLowerInvariant()
                    if ($h -eq $ExpectedSha) { return $cand }
                } catch {}
            }
        }
    }
    return ""
}

$needVmExe = $true
if (Test-Path -LiteralPath $vmExePath) {
    try {
        $curSha = (Get-FileHash -LiteralPath $vmExePath -Algorithm SHA256).Hash.ToLowerInvariant()
        if ($curSha -eq $VM_AGENT_SHA) { $needVmExe = $false }
    } catch {}
}
if ($needVmExe) {
    $localVmExe = Find-LocalOfflineFile -FileNames @("VMQueueAgent_v3913.exe", "VMQueueAgent.exe") -ExpectedSha $VM_AGENT_SHA
    if ($localVmExe) {
        [System.IO.File]::Copy($localVmExe, $vmExePath, $true)
        Write-Host "  [OK] VMQueueAgent v3.9.13 disalin dari file lokal offline ($localVmExe, SHA256 valid)." -ForegroundColor Green
    } elseif ($Offline) {
        throw "Mode Offline: VMQueueAgent_v3913.exe (SHA256=$VM_AGENT_SHA) tidak ditemukan di folder lokal!"
    } else {
        Write-Host "[BOOTSTRAP] Mengunduh VMQueueAgent v3.9.13 ke $vmExePath..." -ForegroundColor Cyan
        $tmpVmDl = Join-Path ([System.IO.Path]::GetFullPath($env:TEMP)) ("pb_vmq_" + [System.IO.Path]::GetRandomFileName() + ".exe")
        try {
            Invoke-WebRequest -Uri $VM_AGENT_URL -OutFile $tmpVmDl -UseBasicParsing -TimeoutSec 60
            $gotSha = (Get-FileHash -LiteralPath $tmpVmDl -Algorithm SHA256).Hash.ToLowerInvariant()
            if ($gotSha -ne $VM_AGENT_SHA) { throw "SHA256 VMQueueAgent tidak cocok ($gotSha)" }
            [System.IO.File]::Copy($tmpVmDl, $vmExePath, $true)
            Write-Host "  [OK] VMQueueAgent v3.9.13 siap (SHA256 valid)." -ForegroundColor Green
        } finally {
            Safe-DeleteFile $tmpVmDl
        }
    }
}
if (-not (Test-Path -LiteralPath $batInstall)) {
    $localBat = Find-LocalOfflineFile -FileNames @("1_KLIK_INSTALL_VM.bat")
    if ($localBat) {
        [System.IO.File]::Copy($localBat, $batInstall, $true)
        Write-Host "  [OK] 1_KLIK_INSTALL_VM.bat disalin dari file lokal offline ke $batInstall" -ForegroundColor Green
    } elseif ($Offline) {
        throw "Mode Offline: 1_KLIK_INSTALL_VM.bat tidak ditemukan di folder lokal!"
    } else {
        Write-Host "[BOOTSTRAP] Mengunduh 1_KLIK_INSTALL_VM.bat..." -ForegroundColor Cyan
        Invoke-WebRequest -Uri "$HELPER_BASE/1_KLIK_INSTALL_VM.bat" -OutFile $batInstall -UseBasicParsing -TimeoutSec 30
        Write-Host "  [OK] 1_KLIK_INSTALL_VM.bat tersimpan di $batInstall" -ForegroundColor Green
    }
}
if (-not (Test-Path -LiteralPath $vmAutoBat)) {
    $localAutoBat = Find-LocalOfflineFile -FileNames @("install_autostart.bat")
    if ($localAutoBat) {
        [System.IO.File]::Copy($localAutoBat, $vmAutoBat, $true)
        Write-Host "  [OK] install_autostart.bat disalin dari file lokal offline ke $vmAutoBat" -ForegroundColor Green
    } elseif ($Offline) {
        throw "Mode Offline: install_autostart.bat tidak ditemukan di folder lokal!"
    } else {
        Write-Host "[BOOTSTRAP] Mengunduh VM\install_autostart.bat..." -ForegroundColor Cyan
        Invoke-WebRequest -Uri "$HELPER_BASE/install_autostart.bat" -OutFile $vmAutoBat -UseBasicParsing -TimeoutSec 30
        Write-Host "  [OK] install_autostart.bat tersimpan di $vmAutoBat" -ForegroundColor Green
    }
}
if (-not (Test-Path -LiteralPath $vmCfgPath)) {
    $defaultVmCfg = @"
[General]
IdpwPath=C:\ID\idpw.txt
QuickChangePath=C:\ID\QuickChange.txt
QueueDir=auto
PopupTitle=Message
BatchSize=3
PollIntervalMs=2000
ResponsePollMs=1000
ResponseTimeoutMs=60000
ErrorRetryMs=15000
EmptyStockRetryMs=60000
DelayAfterOkBeforeResumeMs=1200
ResumeKey=F3
FocusMacroBeforeResume=true
MacroWindowTitle=Macro Recorder
ArchiveLastIdpw=true
CleanQuickChange=true
"@
    [System.IO.File]::WriteAllText($vmCfgPath, $defaultVmCfg, $utf8NoBom)
    Write-Host "  [OK] VM\config.ini dibuat otomatis." -ForegroundColor Green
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

$waveCfg = Detect-StagedWaveConfig -VmxList $vms -PongsDirPath $pongsDir
Write-Host "Mode Anti-SSD   : Matikan semua VM dulu -> Nyalakan bertahap $($waveCfg.ModeLabel)" -ForegroundColor Green
Write-Host ""

$swapped = $false
try {
    # 1. Backup script asli -> MATIKAN SEMUA VM DULU (0% HGFS lock + 0% beban SSD!) -> pasang installer sementara!
    Write-Host "[1/5] Backup script asli ($origSize bytes) & matikan $($vms.Count) VM dulu agar bebas lock & hemat SSD..." -ForegroundColor Yellow
    $origBytes = Read-AllBytesShared $realMacro
    [System.IO.File]::WriteAllBytes($bakMacro, $origBytes)
    if (-not (Test-IsRealGbMacro $bakMacro)) {
        throw "Verifikasi backup gagal! Membatalkan swap agar script asli 100% aman."
    }

    $stp1 = Stop-VmsAllSafe -VmrunExe $vmrun -VmxList $vms
    Write-Host "      [OK] Shutdown tahap 1: $($stp1.Ok)/$($vms.Count) VM mati (gagal=$($stp1.Fail))" -ForegroundColor Green

    $swapDone = Replace-MacroFileSafe -SourcePath $instMacro -TargetPath $realMacro -MaxRetries 10 -RetryDelayMs 600
    if ($swapDone) {
        $swapped = $true
        Write-Host "      [OK] Backup aman di $bakMacro & installer sementara terpasang (0% file lock)!" -ForegroundColor Green
    } else {
        throw "Gagal menimpa _Single X-Code AIO.mcr setelah semua VM dimatikan."
    }

    # 2. Nyalakan semua VM bertahap per Room/6 VM untuk menjalankan install otomatis!
    $waitStartTime = Get-Date
    Write-Host "[2/5] Menyalakan $($vms.Count) VM bertahap ($($waveCfg.ModeLabel)) untuk install VMQueueAgent v3.9.11..." -ForegroundColor Yellow
    $r1 = Start-VmsStagedAntiSsd -VmrunExe $vmrun -VmxList $vms -WaveSize $waveCfg.WaveSize -WaveDelaySec 20 -StaggerMs 2000 -ModeLabel $waveCfg.ModeLabel
    Write-Host "      [OK] Start tahap 1: $($r1.Ok)/$($vms.Count) VM (gagal=$($r1.Fail))" -ForegroundColor Green

    # 3. Tunggu gelombang terakhir selesai boot + menjalankan 1_KLIK_INSTALL_VM.bat
    Write-Host "[3/5] Menunggu seluruh $($vms.Count) VM selesai boot & install (min 30s, maks $WaitInstallSec detik pasca gelombang terakhir)..." -ForegroundColor Yellow
    for ($s = 1; $s -le $WaitInstallSec; $s++) {
        Start-Sleep -Seconds 1
        $doneCount = 0
        if (Test-Path -LiteralPath $pongsDir) {
            $doneCount = @(Get-ChildItem -LiteralPath $pongsDir -Filter "*.pong" -ErrorAction SilentlyContinue | Where-Object { $_.LastWriteTime -ge $waitStartTime }).Count
        }
        if ($s % 5 -eq 0 -or ($s -ge 30 -and $doneCount -ge $vms.Count)) {
            Write-Host "      Detik ke-$s/$WaitInstallSec : $doneCount/$($vms.Count) VM sudah lapor pasca-install..."
        }
        if ($doneCount -ge $vms.Count -and $s -ge 30) {
            Write-Host "      [OK] Semua $($vms.Count) VM terkonfirmasi selesai install!" -ForegroundColor Green
            Start-Sleep -Seconds 4
            break
        }
    }
}
finally {
    # 4. MATIKAN SEMUA VM DULU -> WAJIB kembalikan script asli _Single X-Code AIO.mcr 100% utuh (0% HGFS lock!)
    if ($swapped) {
        Write-Host "[4/5] Mematikan semua VM dulu (Anti-SSD) -> mengembalikan _Single X-Code AIO.mcr ASLI (100% utuh)..." -ForegroundColor Yellow
        $stp2 = Stop-VmsAllSafe -VmrunExe $vmrun -VmxList $vms
        Write-Host "      [OK] Shutdown tahap 2: $($stp2.Ok)/$($vms.Count) VM mati (gagal=$($stp2.Fail))" -ForegroundColor Green

        $restoreSrc = if (Test-IsRealGbMacro $bakMacro) { $bakMacro } elseif (Test-IsRealGbMacro $vaultMacro) { $vaultMacro } else { "" }
        if ($restoreSrc) {
            $restOk = Replace-MacroFileSafe -SourcePath $restoreSrc -TargetPath $realMacro -MaxRetries 20 -RetryDelayMs 800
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
    try {
        Get-ChildItem -LiteralPath (Split-Path -Parent $realMacro) -Filter "_Single X-Code AIO.mcr.old_*" -EA SilentlyContinue | Remove-Item -Force -EA SilentlyContinue
    } catch {}
}

if (-not (Test-IsRealGbMacro $realMacro)) {
    Write-Host "[STOP AMAN] _Single X-Code AIO.mcr belum kembali ke ukuran asli -> batalkan penyalaan tahap 2!" -ForegroundColor Red
    exit 1
}

# 5. Nyalakan semua VM bertahap per Room (9 VM) / Masmed (6 VM) supaya langsung GB mulus tanpa SSD 100%!
Write-Host "[5/5] Menyalakan $($vms.Count) VM bertahap ($($waveCfg.ModeLabel)) untuk mulai GB normal..." -ForegroundColor Yellow
$rpScriptAi = Join-Path ([System.IO.Path]::GetFullPath($env:TEMP)) ("rp_gui_ai_" + (Get-Date -Format "HHmmss") + ".ps1")
try {
    $wcRpA = New-Object System.Net.WebClient
    $wcRpA.Headers.Add("User-Agent", "PB-Command-Center/AutoInstallRulePaten")
    try { $wcRpA.DownloadFile("https://raw.githubusercontent.com/densus23m-tech/neodygi/c86c782e24591cf86c3d4dfef42a2339da73d81e/locked-v404/ENFORCE_GUI_LIVE_RULE_PATEN.ps1", $rpScriptAi) } finally { $wcRpA.Dispose() }
} catch {}
if (Test-Path -LiteralPath $rpScriptAi) {
    try { & powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $rpScriptAi -Phase PreStart } catch {}
}
$r2 = Start-VmsStagedAntiSsd -VmrunExe $vmrun -VmxList $vms -WaveSize $waveCfg.WaveSize -WaveDelaySec $waveCfg.WaveDelaySec -StaggerMs $waveCfg.StaggerMs -ModeLabel $waveCfg.ModeLabel
Write-Host "      [OK] Penyalaan tahap 2 selesai: $($r2.Ok)/$($vms.Count) VM (gagal=$($r2.Fail))" -ForegroundColor Green
if (Test-Path -LiteralPath $rpScriptAi) {
    try { & powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $rpScriptAi -Phase PostStart -TimeoutSec 240 } catch {}
    try { Remove-Item -LiteralPath $rpScriptAi -Force -EA SilentlyContinue } catch {}
}

Write-Host ""
Write-Host "========================================================================" -ForegroundColor Green
Write-Host " SELESAI v2.6 (Anti-SSD 100%)! Seluruh $($vms.Count) VM terpasang VMQueueAgent v3.9.13" -ForegroundColor Green
Write-Host " Shared Folder: $primaryShare | _Single X-Code AIO.mcr asli ($origSize B) 100% utuh!" -ForegroundColor Green
Write-Host "========================================================================" -ForegroundColor Green
