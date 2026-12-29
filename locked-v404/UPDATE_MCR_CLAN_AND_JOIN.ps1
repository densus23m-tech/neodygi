param(
    [Parameter(Mandatory = $true)]
    [string]$McrUrl,

    [Parameter(Mandatory = $true)]
    [string]$ExpectedSha256,

    [Parameter(Mandatory = $true)]
    [string]$ClanB64,

    [switch]$RestartVms,

    [switch]$EnsureJoin,

    [switch]$EnsureTb32R
)

$ErrorActionPreference = "Stop"

try {
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
} catch {}

function Get-FileSha256Lower([string]$path) {
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $fs = [System.IO.File]::OpenRead($path)
        try {
            $hash = $sha.ComputeHash($fs)
            return ([BitConverter]::ToString($hash) -replace "-", "").ToLowerInvariant()
        } finally {
            $fs.Close()
        }
    } finally {
        $sha.Dispose()
    }
}

function Copy-WithRetry([string]$src, [string]$dst, [int]$maxTries = 6) {
    $parent = Split-Path -Parent $dst
    if ($parent -and -not (Test-Path -LiteralPath $parent)) {
        New-Item -ItemType Directory -Path $parent -Force | Out-Null
    }
    for ($t = 1; $t -le $maxTries; $t++) {
        try {
            [System.IO.File]::Copy($src, $dst, $true)
            return
        } catch {
            if ($t -ge $maxTries) { throw }
            Start-Sleep -Milliseconds 900
        }
    }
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

function Is-CandidateCodeName([string]$name) {
    if ([string]::IsNullOrWhiteSpace($name)) { return $false }
    $up = $name.Trim().ToUpperInvariant()
    if ($up.StartsWith("$") -or $up.StartsWith(".") -or $up -in @("WINDOWS","USERS","PROGRAM FILES","PROGRAM FILES (X86)","PROGRAMDATA","ID","SSC","ZEPETTO","PERFLOGS","DOCUMENTS AND SETTINGS","RECOVERY","SYSTEM VOLUME INFORMATION","VMQUEUEAGENT","BOOTMGR","BOOTNXT","PAGEFILE.SYS","HIBERFIL.SYS","SWAPFILE.SYS","NTLDR")) {
        return $false
    }
    $ext = [System.IO.Path]::GetExtension($name).ToLowerInvariant()
    if ($ext -in @(".sys",".dll",".exe",".ini",".log",".bat",".vbs",".msi",".bin",".tmp",".txt")) { return $false }
    return ($up -match 'JOB|TB|LIMIT|BUNDIR|GLASSMODE|TRAINING|PUBLIC|PUBLIK|BEGINNER|EXPERT|CLAN|MASMED|TUTOR|ABSEN|IVOS|PW')
}

function Ensure-JoinAndTb32RInRunningVms {
    param([string]$VmrunExe, [string[]]$VmxList, [bool]$DoJoin = $false, [bool]$DoTb32R = $false)
    $joinRenamed = 0; $joinAlreadyOk = 0; $tbRenamed = 0; $tbAlreadyOk = 0; $skipped = 0; $failed = 0
    if (-not $VmrunExe -or $VmxList.Count -eq 0 -or (-not $DoJoin -and -not $DoTb32R)) {
        return [PSCustomObject]@{ JoinRenamed = 0; JoinAlreadyOk = 0; TbRenamed = 0; TbAlreadyOk = 0; Skipped = 0; Failed = 0 }
    }
    [Console]::WriteLine("[0/5] [ENSURE-KODE] Memeriksa kode di $($VmxList.Count) VM menyala (DoJoin=$DoJoin | DoTb32R=$DoTb32R | 0% ubah idpw.txt)...")
    for ($i = 0; $i -lt $VmxList.Count; $i += 6) {
        $endIdx = [Math]::Min($i + 5, $VmxList.Count - 1)
        $batch = @($VmxList[$i..$endIdx])
        $procs = @()
        foreach ($vmx in $batch) {
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = $VmrunExe
            $psi.Arguments = "-T ws -gu Administrator -gp `"`" listDirectoryInGuest `"$vmx`" `"C:\\`""
            $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
            $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
            $p = [System.Diagnostics.Process]::Start($psi)
            $procs += [PSCustomObject]@{ Vmx = $vmx; Name = [System.IO.Path]::GetFileNameWithoutExtension($vmx); Proc = $p; OutT = $p.StandardOutput.ReadToEndAsync() }
        }
        $toRename = @()
        foreach ($pr in $procs) {
            $ok = $pr.Proc.WaitForExit(14000)
            if (-not $ok) { try { $pr.Proc.Kill() } catch {} }
            $outStr = ""
            if ($ok -and $pr.Proc.ExitCode -eq 0) {
                try { $outStr = $pr.OutT.GetAwaiter().GetResult() } catch {}
            }
            try { $pr.Proc.Dispose() } catch {}
            if (-not $outStr) { $failed++; continue }
            $cands = @()
            foreach ($ln in ($outStr -split "`r?`n")) {
                $t = $ln.Trim()
                if (Is-CandidateCodeName $t) { $cands += $t }
            }
            if ($cands.Count -eq 0) { $skipped++; continue }
            foreach ($cf in $cands) {
                # Skip GB-CLAN server VMs or IVOS/ABSEN utility VMs
                if ($cf -match '(?i)\bCLAN\b' -or $cf -match '(?i)\bIVOS\b|\bABSEN\b') {
                    $skipped++
                    continue
                }
                # Case 1: TB VM (ensure 32R when -EnsureTb32R is active!)
                if ($cf -match '(?i)\bTB\d*\b') {
                    if (-not $DoTb32R) { $skipped++; continue }
                    if ($cf -match '(?i)\b32R\b') {
                        $tbAlreadyOk++
                        continue
                    }
                    $newTb = $cf
                    if ($cf -match '(?i)\bJP9\b') {
                        $newTb = [Regex]::Replace($cf, '(?i)\bJP9\b', '32R JP9', 1)
                    } elseif ($cf -match '(?i)\bPW[A-Z0-9]+\b') {
                        $newTb = [Regex]::Replace($cf, '(?i)(\bPW[A-Z0-9]+\b)', '$1 32R', 1)
                    } else {
                        $newTb = ($cf.Trim() + ' 32R')
                    }
                    $toRename += [PSCustomObject]@{ Kind = "TB32R"; Vmx = $pr.Vmx; Name = $pr.Name; Old = $cf; New = $newTb }
                    continue
                }
                # Case 2: JOB VM (ensure JOIN when -EnsureJoin is active!)
                if ($cf -match '(?i)\bJOB\b') {
                    if (-not $DoJoin) { $skipped++; continue }
                    $newName = $cf
                    if ($cf -match '(?i)\bJOINN+\b') {
                        $newName = [Regex]::Replace($cf, '(?i)\bJOINN+\b', 'JOIN')
                    } elseif ($cf -notmatch '(?i)\bJOIN\b') {
                        if ($cf -match '(?i)\bLOG\b') {
                            $newName = [Regex]::Replace($cf, '(?i)\bLOG\b', 'JOIN LOG', 1)
                        } else {
                            $newName = ($cf.Trim() + ' JOIN')
                        }
                    }
                    if ($newName -ceq $cf -or ($newName.ToUpperInvariant() -eq $cf.ToUpperInvariant() -and $cf -notmatch '(?i)\bJOINN+\b')) {
                        $joinAlreadyOk++
                    } else {
                        $toRename += [PSCustomObject]@{ Kind = "JOIN"; Vmx = $pr.Vmx; Name = $pr.Name; Old = $cf; New = $newName }
                    }
                    continue
                }
                $skipped++
            }
        }
        $rProcs = @()
        foreach ($rn in $toRename) {
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = $VmrunExe
            $psi.Arguments = "-T ws -gu Administrator -gp `"`" renameFileInGuest `"$($rn.Vmx)`" `"C:\$($rn.Old)`" `"C:\$($rn.New)`""
            $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
            $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
            $p = [System.Diagnostics.Process]::Start($psi)
            $rProcs += [PSCustomObject]@{ Rn = $rn; Proc = $p }
        }
        foreach ($rp in $rProcs) {
            $ok = $rp.Proc.WaitForExit(14000)
            if (-not $ok) { try { $rp.Proc.Kill() } catch {} }
            $ec = if ($ok) { $rp.Proc.ExitCode } else { -99 }
            try { $rp.Proc.Dispose() } catch {}
            if ($ec -eq 0) {
                if ($rp.Rn.Kind -eq "TB32R") { $tbRenamed++ } else { $joinRenamed++ }
                [Console]::WriteLine("      [$($rp.Rn.Kind) OK] $($rp.Rn.Name): '$($rp.Rn.Old)' -> '$($rp.Rn.New)'")
            } else {
                $failed++
                [Console]::WriteLine("      [$($rp.Rn.Kind) WARN] $($rp.Rn.Name) rename exit=$ec")
            }
        }
    }
    [Console]::WriteLine("      [ENSURE-KODE SUMMARY] joinRenamed=$joinRenamed joinOk=$joinAlreadyOk tb32rRenamed=$tbRenamed tb32rOk=$tbAlreadyOk skipped=$skipped failed=$failed")
    return [PSCustomObject]@{ JoinRenamed = $joinRenamed; JoinAlreadyOk = $joinAlreadyOk; TbRenamed = $tbRenamed; TbAlreadyOk = $tbAlreadyOk; Skipped = $skipped; Failed = $failed }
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
    param([string[]]$VmxList, [string]$PongsDir = "")
    $isMasmed = $false
    foreach ($vp in $VmxList) {
        if ($vp -match '(?i)masmed') { $isMasmed = $true; break }
    }
    if (-not $isMasmed -and $PongsDir -and (Test-Path -LiteralPath $PongsDir)) {
        foreach ($pf in @(Get-ChildItem -LiteralPath $PongsDir -Filter "*.pong" -EA SilentlyContinue | Select-Object -First 12)) {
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
    if ($VmxList.Count -eq 0) { return [PSCustomObject]@{ Ok = 0; Fail = 0 } }
    [Console]::WriteLine("      [ANTI-SSD 1/2] Mematikan semua $($VmxList.Count) VM terlebih dahulu agar SSD 0% & file .mcr bebas lock...")
    for ($i = 0; $i -lt $VmxList.Count; $i += 8) {
        $endIdx = [Math]::Min($i + 7, $VmxList.Count - 1)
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
                    [Console]::WriteLine("      [ANTI-BUSY FIX] $($item.Name) sempat 'is busy' -> force-kill PID & clear .lck/.vmss sukses!")
                } else {
                    $fail++; [Console]::WriteLine("      [WARN] Stop gagal: $($item.Name)")
                }
            }
        }
        [Console]::WriteLine("      [SHUTDOWN] Progres matikan VM: $ok/$($VmxList.Count) mati (gagal=$fail)")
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
    $sorted = @($VmxList | Sort-Object @{ Expression = { try { [int](Get-VmxSortOrder ([string]$_)) } catch { 9999 } } }, @{ Expression = { [string]$_ } })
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
    [Console]::WriteLine("      [ANTI-SSD 2/2] Menyalakan $total VM bertahap ($ModeLabel | $totalWaves gelombang | jeda=${WaveDelaySec}s | timeout=$([int]($StartTimeoutMs/1000))s anti-zombie, nogui)...")
    $ok = 0; $fail = 0
    $failedList = New-Object 'System.Collections.Generic.List[object]'
    for ($w = 0; $w -lt $totalWaves; $w++) {
        $startIdx = $w * $WaveSize
        $endIdx = [Math]::Min($startIdx + $WaveSize - 1, $total - 1)
        $wave = @($sorted[$startIdx..$endIdx])
        $waveNum = $w + 1
        [Console]::WriteLine("      [GELOMBANG $waveNum/$totalWaves] Menyalakan $($wave.Count) VM (slot $($startIdx + 1)-$($endIdx + 1))...")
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
                [Console]::WriteLine("      [WARN] Start tunda/gagal sementara: $nm ($lastErr)")
            }
            $effStagger = if ($ok -ge 24) { $StaggerMs + 1500 } else { $StaggerMs }
            Start-Sleep -Milliseconds $effStagger
        }
        [Console]::WriteLine("      [GELOMBANG $waveNum/$totalWaves SELESAI] Total menyala: $ok/$total VM (gagal=$fail)")
        if ($waveNum -lt $totalWaves) {
            [Console]::WriteLine("      [JEDA ANTI-SSD] Menunggu ${WaveDelaySec} detik sebelum Gelombang $($waveNum + 1)...")
            for ($rem = $WaveDelaySec; $rem -gt 0; $rem -= 10) {
                Start-Sleep -Seconds ([Math]::Min(10, $rem))
            }
        }
    }

    if ($failedList.Count -gt 0) {
        $pending = @($failedList)
        for ($round = 1; $round -le 2 -and $pending.Count -gt 0; $round++) {
            [Console]::WriteLine("      [RETRY SWEEP #$round] Menunggu 18 detik agar RAM/VMAuthd reda -> menyalakan ulang $($pending.Count) VM...")
            Start-Sleep -Seconds 18
            $stillFail = @()
            foreach ($fi in $pending) {
                if ((Test-VmxIsAlive $fi.Vmx) -and (& $testLogFresh $fi.Vmx $phaseStart)) {
                    $ok++; $fail = [Math]::Max(0, $fail - 1)
                    [Console]::WriteLine("      [OK RETRY] $($fi.Name) sudah menyala!")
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
                    [Console]::WriteLine("      [OK RETRY] $($fi.Name) berhasil menyala ($ok/$total VM)!")
                } else {
                    if ((-not $ex) -and (Test-VmxIsAlive $fi.Vmx) -and (-not (& $testLogFresh $fi.Vmx $attemptStart))) { & $killZombieVmx $fi.Vmx }
                    $errClean = ($out -replace '\r?\n', ' ').Trim()
                    $stillFail += [PSCustomObject]@{ Vmx = $fi.Vmx; Name = $fi.Name; Err = $errClean }
                    [Console]::WriteLine("      [WARN RETRY #$round] $($fi.Name) masih gagal: $errClean")
                }
                Start-Sleep -Seconds 5
            }
            $pending = $stillFail
        }
    }

    for ($vRound = 1; $vRound -le 2; $vRound++) {
        $waitSec = if ($vRound -eq 1) { 25 } else { 20 }
        [Console]::WriteLine("      [POST-VERIFY #$vRound] Menunggu ${waitSec}s untuk verifikasi semua $total VM bertahan hidup + vmware.log aktif...")
        Start-Sleep -Seconds $waitSec
        $dropped = @($sorted | Where-Object { (-not (Test-VmxIsAlive $_)) -or (-not (& $testLogFresh $_ $phaseStart)) })
        if ($dropped.Count -eq 0) {
            [Console]::WriteLine("      [POST-VERIFY #$vRound OK] 100% ($total/$total) VM terverifikasi boot nyata & bertahan hidup!")
            break
        }
        $dropNames = ($dropped | ForEach-Object { [System.IO.Path]::GetFileNameWithoutExtension($_) }) -join ", "
        [Console]::WriteLine("      [POST-VERIFY #$vRound] Terdeteksi $($dropped.Count) VM mati/zombie belum boot ($dropNames) -> bersihkan & nyalakan ulang...")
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
                [Console]::WriteLine("      [POST-VERIFY OK] $dnm berhasil dinyalakan ulang!")
            } else {
                if ((-not $ex) -and (Test-VmxIsAlive $dv) -and (-not (& $testLogFresh $dv $attemptStart))) { & $killZombieVmx $dv }
                $errClean = ($out -replace '\r?\n', ' ').Trim()
                [Console]::WriteLine("      [POST-VERIFY WARN #$vRound] $dnm gagal: $errClean")
            }
            Start-Sleep -Seconds 5
        }
    }
    $aliveFinal = @($sorted | Where-Object { Test-VmxIsAlive $_ }).Count
    return [PSCustomObject]@{ Ok = $aliveFinal; Fail = ($total - $aliveFinal) }
}

$tmpRaw = ""
$tmpPatched = ""

try {
    $clanBytes = [Convert]::FromBase64String($ClanB64)
    $clanName = ([System.Text.Encoding]::UTF8.GetString($clanBytes)).Trim()
    if ([string]::IsNullOrWhiteSpace($clanName)) {
        Write-Output "[ERROR] Nama Clan kosong! Membatalkan."
        exit 1
    }
    if ($clanName -match '[\r\n]') {
        Write-Output "[ERROR] Nama Clan tidak boleh mengandung newline."
        exit 1
    }

    $docsDir   = [Environment]::GetFolderPath("MyDocuments")
    $botRoot   = Join-Path $docsDir "VMwareBot"
    $hostDir   = Join-Path $botRoot "Host"
    $bakDir    = Join-Path $botRoot "Backup_MCR_Asli"
    $realMacro = Join-Path $docsDir "_Single X-Code AIO.mcr"
    $bakMacro  = Join-Path $bakDir "_Single X-Code AIO.mcr"
    $vaultMcr  = Join-Path $hostDir "_Single X-Code AIO.mcr.ORIGINAL_SAFE"
    $instBak   = Join-Path $docsDir "_Single X-Code AIO.mcr.BACKUP_INSTALL"

    Write-Output "================================================================"
    Write-Output " UPDATE SCRIPT _Single X-Code AIO.mcr + CLAN + ENSURE JOIN"
    Write-Output "================================================================"
    Write-Output "Target Documents : $realMacro"
    Write-Output "Clan PC Ini      : $clanName"
    Write-Output "Ensure JOIN Kode : $(if ($EnsureJoin) { 'YA (JOINN -> JOIN pada VM JOB)' } else { 'TIDAK' })"
    Write-Output "Ensure TB 32R    : $(if ($EnsureTb32R) { 'YA (+32R pada VM TB V2/D1)' } else { 'TIDAK' })"
    Write-Output "Restart Semua VM : $(if ($RestartVms) { 'YA' } else { 'TIDAK' })"

    # 0. Deteksi VM menyala + (jika -EnsureJoin / -EnsureTb32R aktif) rapikan kode saat VM masih hidup (sebelum shutdown!)
    $vmrun = Resolve-Vmrun
    $vmsToRestart = @()
    if ($vmrun) {
        $listOut = & $vmrun -T ws list 2>&1
        foreach ($l in $listOut) {
            $t = ($l.ToString()).Trim()
            if ($t -match '\.vmx$') { $vmsToRestart += $t }
        }
    }
    if (($EnsureJoin -or $EnsureTb32R) -and $vmrun -and $vmsToRestart.Count -gt 0) {
        $jRes = Ensure-JoinAndTb32RInRunningVms -VmrunExe $vmrun -VmxList $vmsToRestart -DoJoin ([bool]$EnsureJoin) -DoTb32R ([bool]$EnsureTb32R)
        Write-Output ("      [KODE RESULT] joinRenamed=$($jRes.JoinRenamed) joinOk=$($jRes.JoinAlreadyOk) tb32rRenamed=$($jRes.TbRenamed) tb32rOk=$($jRes.TbAlreadyOk) skipped=$($jRes.Skipped) failed=$($jRes.Failed)")
    }

    # 1. Download Master .mcr terbaru dari Hub
    $ts = Get-Date -Format "yyyyMMdd_HHmmss"
    $tmpRaw = Join-Path $env:TEMP "pb_mcr_raw_$ts.mcr"
    $tmpPatched = Join-Path $env:TEMP "pb_mcr_patched_$ts.mcr"

    Write-Output "[1/5] Mengunduh master script terbaru..."
    $wc = New-Object System.Net.WebClient
    try {
        $wc.DownloadFile($McrUrl, $tmpRaw)
    } finally {
        $wc.Dispose()
    }

    $fiRaw = Get-Item -LiteralPath $tmpRaw
    if ($fiRaw.Length -lt 50000) {
        throw "Ukuran file master terlalu kecil ($($fiRaw.Length) bytes) - batal menimpa!"
    }
    $actualSha = Get-FileSha256Lower $tmpRaw
    if ($actualSha -ne $ExpectedSha256.Trim().ToLowerInvariant()) {
        throw "SHA256 tidak cocok! Expected=$ExpectedSha256 Actual=$actualSha"
    }
    Write-Output "      [OK] Master terunduh ($($fiRaw.Length) bytes, SHA256 cocok)"

    # 2. Edit HANYA baris SET CLIPBOARD di bawah LABEL : 7_ofcLn -> Nama Clan PC ini
    Write-Output "[2/5] Menyisipkan Clan '$clanName' ke LABEL 7_ofcLn..."
    $rawText = [System.IO.File]::ReadAllText($tmpRaw, [System.Text.Encoding]::UTF8)
    $useCrlf = $rawText.Contains("`r`n")
    $nl = if ($useCrlf) { "`r`n" } else { "`n" }
    $lines = $rawText -split "\r?\n"

    $revisiLine = if ($lines.Count -gt 0) { $lines[0].Trim() } else { "-" }
    $replaced = $false
    $oldClanVal = ""
    for ($idx = 0; $idx -lt ($lines.Count - 1); $idx++) {
        if ($lines[$idx] -match '^\s*LABEL\s*:\s*7_ofcLn\s*$') {
            for ($j = $idx + 1; $j -le [Math]::Min($idx + 3, $lines.Count - 1); $j++) {
                if ($lines[$j] -match '^(\s*SET CLIPBOARD\s*:\s*)(.*?)(\s*:\s*0\s*:\s*)$') {
                    $oldClanVal = $Matches[2]
                    $lines[$j] = $Matches[1] + $clanName + $Matches[3]
                    $replaced = $true
                    break
                }
            }
            break
        }
    }
    if (-not $replaced) {
        throw "Tidak ditemukan blok 'LABEL : 7_ofcLn' + 'SET CLIPBOARD : ... : 0 :' pada master script!"
    }

    $patchedText = ($lines -join $nl)
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($tmpPatched, $patchedText, $utf8NoBom)

    $fiPatched = Get-Item -LiteralPath $tmpPatched
    if ($fiPatched.Length -lt 50000) {
        throw "Hasil patch tidak valid ($($fiPatched.Length) bytes)!"
    }
    Write-Output "      [OK] $revisiLine | Clan: '$oldClanVal' -> '$clanName' ($($fiPatched.Length) bytes)"

    # 3. Jika -RestartVms aktif: matikan semua VM aktif DULU (Anti-SSD 100% + 0% HGFS lock!) sebelum menimpa .mcr!
    if ($RestartVms -and $vmrun -and $vmsToRestart.Count -gt 0) {
        Write-Output "[3A/5] Metode Anti-SSD 100%: Mematikan semua $($vmsToRestart.Count) VM aktif sebelum menimpa .mcr..."
        $stp = Stop-VmsAllSafe -VmrunExe $vmrun -VmxList $vmsToRestart
        Write-Output "      [OK] Shutdown selesai: $($stp.Ok)/$($vmsToRestart.Count) VM mati (gagal=$($stp.Fail))"
    }

    Write-Output "[3B/5] Backup script lama & menimpa Documents\_Single X-Code AIO.mcr..."
    if (-not (Test-Path -LiteralPath $bakDir)) {
        New-Item -ItemType Directory -Path $bakDir -Force | Out-Null
    }
    if (Test-Path -LiteralPath $realMacro) {
        $oldFi = Get-Item -LiteralPath $realMacro
        if ($oldFi.Length -ge 20000) {
            $datedBak = Join-Path $bakDir "_Single X-Code AIO.mcr.prev_$ts"
            Copy-WithRetry $realMacro $datedBak
            Get-ChildItem -LiteralPath $bakDir -Filter "_Single X-Code AIO.mcr.prev_*" -ErrorAction SilentlyContinue |
                Sort-Object LastWriteTime -Descending |
                Select-Object -Skip 3 |
                ForEach-Object { try { Remove-Item -LiteralPath $_.FullName -Force -EA SilentlyContinue } catch {} }
        }
    }

    Copy-WithRetry $tmpPatched $realMacro
    Copy-WithRetry $tmpPatched $bakMacro
    if (Test-Path -LiteralPath $hostDir) {
        Copy-WithRetry $tmpPatched $vaultMcr
    }
    if (Test-Path -LiteralPath $instBak) {
        Copy-WithRetry $tmpPatched $instBak
    }

    # 4. Verifikasi baca-ulang isi file yang sudah ditimpa di Documents!
    Write-Output "[4/5] Verifikasi ulang file di Documents..."
    $verifyHead = Get-Content -LiteralPath $realMacro -TotalCount 12 -ErrorAction Stop
    $verifyOk = $false
    foreach ($vl in $verifyHead) {
        if ($vl -match ('^\s*SET CLIPBOARD\s*:\s*' + [Regex]::Escape($clanName) + '\s*:\s*0\s*:\s*$')) {
            $verifyOk = $true
            break
        }
    }
    $verifyLen = (Get-Item -LiteralPath $realMacro).Length
    if (-not $verifyOk -or $verifyLen -lt 50000) {
        throw "Verifikasi pasca-timpa gagal! Size=$verifyLen ClanFound=$verifyOk"
    }
    Write-Output "      [OK] Terverifikasi di Documents ($verifyLen bytes, Clan='$clanName', Backup_MCR_Asli ikut diperbarui)"

    # 5. Nyalakan kembali semua VM secara bertahap per Room (9 VM) / Masmed (6 VM) + RULE PATEN GUI WAJIB MUNCUL!
    if ($RestartVms) {
        if (-not $vmrun) {
            Write-Output "[5/5] [WARN] vmrun.exe tidak ditemukan - file sudah terpasang tapi VM tidak dinyalakan."
        } elseif ($vmsToRestart.Count -eq 0) {
            Write-Output "[5/5] [INFO] 0 VM sedang menyala sebelumnya (script baru sudah siap saat VM dibuka)."
        } else {
            $waveCfg = Detect-StagedWaveConfig -VmxList $vmsToRestart -PongsDir (Join-Path $botRoot "queue\pongs")
            Write-Output "[5/5] Menyalakan kembali $($vmsToRestart.Count) VM bertahap ($($waveCfg.ModeLabel))..."
            $rpScriptMcr = Join-Path ([System.IO.Path]::GetFullPath($env:TEMP)) ("rp_gui_mcr_" + (Get-Date -Format "HHmmss") + ".ps1")
            try {
                $wcRpM = New-Object System.Net.WebClient
                $wcRpM.Headers.Add("User-Agent", "PB-Command-Center/McrRulePaten")
                try { $wcRpM.DownloadFile("https://raw.githubusercontent.com/densus23m-tech/neodygi/c86c782e24591cf86c3d4dfef42a2339da73d81e/locked-v404/ENFORCE_GUI_LIVE_RULE_PATEN.ps1", $rpScriptMcr) } finally { $wcRpM.Dispose() }
            } catch {}
            if (Test-Path -LiteralPath $rpScriptMcr) {
                try { & powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $rpScriptMcr -Phase PreStart } catch {}
            }
            $res = Start-VmsStagedAntiSsd -VmrunExe $vmrun -VmxList $vmsToRestart -WaveSize $waveCfg.WaveSize -WaveDelaySec $waveCfg.WaveDelaySec -StaggerMs $waveCfg.StaggerMs -ModeLabel $waveCfg.ModeLabel
            Write-Output "      [OK] Penyalaan bertahap selesai: $($res.Ok)/$($vmsToRestart.Count) VM menyala (gagal=$($res.Fail))"
            if (Test-Path -LiteralPath $rpScriptMcr) {
                try { & powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $rpScriptMcr -Phase PostStart -TimeoutSec 240 } catch {}
                try { Remove-Item -LiteralPath $rpScriptMcr -Force -EA SilentlyContinue } catch {}
            }
            if ($res.Fail -gt 0 -and $res.Ok -eq 0) {
                throw "Semua start VM gagal ($($res.Fail) gagal)."
            }
        }
    } else {
        Write-Output "[5/5] Selesai (mode timpa saja, tanpa restart VM)."
    }

    Write-Output "=== SUKSES: $revisiLine | Clan=$clanName | EnsureJoin=$EnsureJoin ==="
    exit 0
}
catch {
    Write-Output "[ERROR] $($_.Exception.Message)"
    exit 1
}
finally {
    try { if ($tmpRaw -and (Test-Path -LiteralPath $tmpRaw)) { Remove-Item -LiteralPath $tmpRaw -Force -EA SilentlyContinue } } catch {}
    try { if ($tmpPatched -and (Test-Path -LiteralPath $tmpPatched)) { Remove-Item -LiteralPath $tmpPatched -Force -EA SilentlyContinue } } catch {}
}
