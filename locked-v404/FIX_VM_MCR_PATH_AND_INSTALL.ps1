<#
.SYNOPSIS
    FIX_VM_MCR_PATH_AND_INSTALL.ps1 v1.3 — Auto-Fix Lokasi Script .mcr di Startup/Desktop/Registry Semua VM + Install VMQueueAgent v3.9.13 (0% Rombak VM!)
    - Mendukung SEMUA lokasi subfolder .mcr non-standar (mis. Documents\MACRO\_Single X-Code AIO.mcr, Documents\FILE GB LENGKAP DISINI\3. Copy isi folder ke dokumen\_Single X-Code AIO.mcr, dll.)
    - Memanfaatkan path .mcr salah yang saat ini dibuka VM sebagai pemicu sekali jalan di seluruh VM aktif!
    - Di dalam tiap VM:
      1) Catat CommandLine MacroRecorder.exe awal untuk audit, lalu tutup Jitbit sementara agar tidak menimpa Registry saat shutdown
      2) Perbaiki SEMUA shortcut .lnk / .bat / .cmd / .vbs / raw .mcr di Startup (User & All Users) & Desktop -> Z:\Documents\_Single X-Code AIO.mcr
      3) Perbaiki Registry HKCU/HKLM/Wow6432Node Run + HKCU\Software\Jitbit\* + AppData Jitbit -> Z:\Documents\_Single X-Code AIO.mcr
      4) Jalankan 1_KLIK_INSTALL_VM.bat --from-macro (install VMQueueAgent v3.9.13 + autostart + LimitBlankPasswordUse=0 + reset vmtoolsd clipboard + lapor .pong!)
      5) Kirim log audit fixpath_<MAC>.log + .pong ke Host
    - Di Host:
      - Permanent Vault + Backup individual tiap file .mcr non-standar + Anti-SSD 100%
      - Matikan semua VM -> tutup GUI kosong -> swap bebas lock -> start bertahap 9 VM/gelombang (+ Retry & Post-Verify Sweep utk 36 VM di 32GB RAM!)
      - Verifikasi 100% fixpath_*.log + .pong -> matikan semua -> kembalikan Master .mcr asli ke Documents\_Single X-Code AIO.mcr (arsipkan copy MACRO\ jika 100% VM terkonfirmasi diperbaiki, fallback hardlink jika ada yang tertinggal)
      - Start bertahap semua VM -> tata GUI Workstation SOP v9.0 (-FixViewOnly) -> Verifikasi LIVE proses MacroRecorder.exe & VMQueueAgent.exe di seluruh VM via vmrun!
#>
param(
    [int]$WaitInstallSec = 120,
    [string]$PreferredSourceSubpath = "",
    [switch]$ArchiveWrongMacroIfAllFixed,
    [switch]$IncludeAllInventoryVms,
    [string]$OpenVmV8Url = "https://raw.githubusercontent.com/densus23m-tech/neodygi/19c803e948f351e25c5e38adfb3641c4cbdbbb8c/locked-v404/TEST_OPEN_VM_V8.ps1"
)

$ErrorActionPreference = "Continue"
try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch {}

$VM_AGENT_SHA = "8b9d04d091e942d23950e7e47829926b6baf26952e075db144c4e80e9afb5b22"
$HELPER_BASE  = "https://raw.githubusercontent.com/densus23m-tech/neodygi/2f2fa807776dceccb2a2f9ed69b6746ff7219644/locked-v404"
$VM_AGENT_URL = "https://raw.githubusercontent.com/densus23m-tech/neodygi/ea230ea1def2559c6efffca397c3e14e9dca1790/locked-v404/VMQueueAgent_v3913.exe"
$utf8NoBom    = New-Object System.Text.UTF8Encoding($false)

function Log([string]$m) {
    [Console]::WriteLine("[" + (Get-Date -Format "HH:mm:ss") + "] " + $m)
}

function Safe-DeleteFile([string]$p) {
    try { if ($p -and [System.IO.File]::Exists($p)) { [System.IO.File]::Delete($p) } } catch {}
}

function Test-IsRealGbMacro([string]$path) {
    if (-not $path -or -not (Test-Path -LiteralPath $path)) { return $false }
    $fi = Get-Item -LiteralPath $path -ErrorAction SilentlyContinue
    if (-not $fi -or $fi.Length -lt 20000) { return $false }
    $head = (Get-Content -LiteralPath $path -TotalCount 5 -ErrorAction SilentlyContinue) -join "`n"
    if ($head -match 'Auto-Install VMQueueAgent|1_KLIK_INSTALL_VM\.bat|1_KLIK_FIX_MCR_PATH') { return $false }
    return $true
}

function Resolve-Vmrun {
    foreach ($c in @(
        "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe",
        "C:\Program Files\VMware\VMware Workstation\vmrun.exe",
        "C:\Program Files (x86)\VMware\VMware VIX\vmrun.exe",
        "C:\Program Files\VMware\VMware VIX\vmrun.exe"
    )) {
        if (Test-Path -LiteralPath $c) { return $c }
    }
    return ""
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
        Start-Sleep -Milliseconds 700
    }
    return $false
}

function Detect-GuestShareSubpaths([string[]]$VmxList, [string]$HostDocsDir) {
    $normDocs = $HostDocsDir.TrimEnd('\').ToLowerInvariant()
    $direct = New-Object 'System.Collections.Generic.List[string]'
    $prefix = New-Object 'System.Collections.Generic.List[string]'
    $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($vp in @($VmxList | Select-Object -First 6)) {
        if (-not (Test-Path -LiteralPath $vp)) { continue }
        $byIdx = @{}
        try {
            foreach ($ln in [System.IO.File]::ReadAllLines($vp)) {
                if ($ln -match '^\s*sharedFolder(\d+)\.(hostPath|guestName|enabled)\s*=\s*"([^"]*)"') {
                    $idx = $Matches[1]; $prop = $Matches[2].ToLowerInvariant(); $val = $Matches[3]
                    if (-not $byIdx.ContainsKey($idx)) { $byIdx[$idx] = @{ hostPath = ""; guestName = ""; enabled = "TRUE" } }
                    $byIdx[$idx][$prop] = $val
                }
            }
        } catch {}
        foreach ($k in $byIdx.Keys) {
            $sf = $byIdx[$k]
            if ($sf.enabled -and $sf.enabled.ToUpperInvariant() -eq "FALSE") { continue }
            $hp = [string]$sf.hostPath; $gn = ([string]$sf.guestName).Trim().Trim('\')
            if (-not $hp -or -not $gn) { continue }
            $hpNorm = $hp.TrimEnd('\').ToLowerInvariant()
            if ($hpNorm -eq $normDocs) { if ($seen.Add($gn)) { $direct.Add($gn) } }
            elseif ($normDocs.StartsWith($hpNorm + "\")) {
                $rel = $HostDocsDir.Substring($hp.TrimEnd('\').Length).TrimStart('\')
                $cand = ($gn + "\" + $rel).Trim('\')
                if ($seen.Add($cand)) { $prefix.Add($cand) }
            }
        }
    }
    $res = New-Object 'System.Collections.Generic.List[string]'
    foreach ($x in $direct) { $res.Add($x) }
    foreach ($x in $prefix) { $res.Add($x) }
    if ($seen.Add("Documents")) { $res.Add("Documents") }
    return @($res)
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

function Test-VmxIsAlive([string]$VmxPath) {
    try {
        foreach ($p in @(Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe' OR Name='vmware-vmx-debug.exe'" -EA SilentlyContinue)) {
            if ([string]$p.CommandLine -and ([string]$p.CommandLine).IndexOf($VmxPath, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) { return $true }
        }
    } catch {}
    return $false
}

function Clear-DeadVmxLocksOnly([string]$VmxPath) {
    if (Test-VmxIsAlive $VmxPath) { return }
    try {
        $vDir = Split-Path -Parent $VmxPath
        if ($vDir -and (Test-Path -LiteralPath $vDir)) {
            foreach ($f in @(Get-ChildItem -LiteralPath $vDir -Force -EA SilentlyContinue | Where-Object { $_.Name -match '(?i)\.(lck|vmss|vmx~)$' })) {
                try { Remove-Item -LiteralPath $f.FullName -Recurse -Force -EA SilentlyContinue } catch {}
            }
        }
    } catch {}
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
        Start-Sleep -Milliseconds 1000
        $vDir = Split-Path -Parent $VmxPath
        if ($vDir -and (Test-Path -LiteralPath $vDir)) {
            foreach ($f in @(Get-ChildItem -LiteralPath $vDir -Force -EA SilentlyContinue | Where-Object { $_.Name -match '(?i)\.(lck|vmss|vmx~)$' -or ($_.Name -match '(?i)\.vmem$' -and $_.Name -notmatch '(?i)snapshot') })) {
                try { Remove-Item -LiteralPath $f.FullName -Recurse -Force -EA SilentlyContinue } catch {}
            }
        }
    } catch {}
    return $killed
}

function Stop-VmsAllSafe([string]$VmrunExe, [string[]]$VmxList) {
    $ok = 0; $fail = 0; $total = $VmxList.Count
    if ($total -eq 0) { return [PSCustomObject]@{ Ok = 0; Fail = 0 } }
    $aliveBefore = @(Get-Process -Name "vmware-vmx" -EA SilentlyContinue).Count
    if ($aliveBefore -eq 0) {
        Log "      [SHUTDOWN] Semua $total VM sudah dalam kondisi MATI (0 vmware-vmx) -> bersihkan .lck yatim & tutup GUI kosong..."
        foreach ($vx in $VmxList) { Clear-DeadVmxLocksOnly $vx }
        $guis = @(Get-Process -Name "vmware" -EA SilentlyContinue)
        if ($guis.Count -gt 0) {
            Log "      [GUI-CLEAN] Menutup $($guis.Count) jendela vmware.exe sementara (nanti dibuka rapi lagi di Tahap 5)..."
            foreach ($g in $guis) { try { Stop-Process -Id $g.Id -Force -EA SilentlyContinue } catch {} }
            Start-Sleep -Seconds 2
        }
        return [PSCustomObject]@{ Ok = $total; Fail = 0 }
    }
    Log "      [SHUTDOWN] Mematikan semua $total VM (8 paralel, Anti-SSD)..."
    for ($i = 0; $i -lt $total; $i += 8) {
        $endIdx = [Math]::Min($i + 7, $total - 1)
        $batch = @($VmxList[$i..$endIdx])
        $procs = @()
        foreach ($vmx in $batch) {
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = $VmrunExe; $psi.Arguments = "-T ws stop `"$vmx`" soft"
            $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
            $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
            $p = [System.Diagnostics.Process]::Start($psi)
            $procs += [PSCustomObject]@{ Proc = $p; OutT = $p.StandardOutput.ReadToEndAsync(); ErrT = $p.StandardError.ReadToEndAsync(); Vmx = $vmx; Name = [System.IO.Path]::GetFileNameWithoutExtension($vmx) }
        }
        foreach ($it in $procs) {
            $ex = $it.Proc.WaitForExit(16000)
            if (-not $ex) { try { $it.Proc.Kill() } catch {} }
            $out = if ($ex) { try { (($it.OutT.GetAwaiter().GetResult()) + " " + ($it.ErrT.GetAwaiter().GetResult())).Trim() } catch { "" } } else { "" }
            $ec = if ($ex) { $it.Proc.ExitCode } else { -99 }
            try { $it.Proc.Dispose() } catch {}
            if (($ec -eq 0 -and $out -notmatch 'Error:') -or $out -match 'not running|is not powered on') { $ok++ }
            else {
                $psi2 = New-Object System.Diagnostics.ProcessStartInfo
                $psi2.FileName = $VmrunExe; $psi2.Arguments = "-T ws stop `"$($it.Vmx)`" hard"
                $psi2.UseShellExecute = $false; $psi2.CreateNoWindow = $true
                $p2 = [System.Diagnostics.Process]::Start($psi2)
                if ($p2.WaitForExit(15000) -and $p2.ExitCode -eq 0) { $ok++ }
                elseif (Force-KillAndCleanSingleVmx $it.Vmx) { $ok++ }
                else { $fail++ }
                try { $p2.Dispose() } catch {}
            }
        }
        Log ("      [SHUTDOWN] Progres: {0}/{1} mati (gagal={2})" -f $ok, $total, $fail)
    }
    Start-Sleep -Seconds 4
    # Jika 0 VM berjalan, tutup jendela GUI vmware.exe sementara agar 0% lock contention saat start 36 VM!
    $aliveNow = @(Get-Process -Name "vmware-vmx" -EA SilentlyContinue).Count
    if ($aliveNow -eq 0) {
        $guis = @(Get-Process -Name "vmware" -EA SilentlyContinue)
        if ($guis.Count -gt 0) {
            Log "      [GUI-CLEAN] 0 VM berjalan -> menutup $($guis.Count) jendela vmware.exe sementara (nanti dibuka rapi lagi di Tahap 5)..."
            foreach ($g in $guis) { try { Stop-Process -Id $g.Id -Force -EA SilentlyContinue } catch {} }
            Start-Sleep -Seconds 2
        }
    }
    return [PSCustomObject]@{ Ok = $ok; Fail = $fail }
}

function Start-VmsStaged([string]$VmrunExe, [string[]]$VmxList, [int]$WaveSize = 9, [int]$WaveDelaySec = 30, [int]$StaggerMs = 2200, [int]$StartTimeoutMs = 45000) {
    $sorted = @($VmxList | Sort-Object { Get-VmxSortOrder $_ }, { $_ })
    $total = $sorted.Count
    $totalWaves = [int][Math]::Ceiling($total / [double]$WaveSize)
    $ok = 0; $fail = 0
    $failedList = New-Object 'System.Collections.Generic.List[object]'
    for ($w = 0; $w -lt $totalWaves; $w++) {
        $sI = $w * $WaveSize; $eI = [Math]::Min($sI + $WaveSize - 1, $total - 1)
        $wave = @($sorted[$sI..$eI]); $wNum = $w + 1
        Log "      [GELOMBANG $wNum/$totalWaves] Menyalakan $($wave.Count) VM (slot $($sI + 1)-$($eI + 1), nogui)..."
        foreach ($vx in $wave) {
            $started = $false; $lastErr = ""
            for ($try = 1; $try -le 2; $try++) {
                if (Test-VmxIsAlive $vx) { $started = $true; break }
                Clear-DeadVmxLocksOnly $vx
                $psi = New-Object System.Diagnostics.ProcessStartInfo
                $psi.FileName = $VmrunExe; $psi.Arguments = "-T ws start `"$vx`" nogui"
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
                Start-Sleep -Milliseconds 1200
                if (Test-VmxIsAlive $vx) { $started = $true; break }
                $lastErr = ($out -replace '\r?\n', ' ').Trim()
                if ($try -eq 1) { Start-Sleep -Milliseconds 4000 }
            }
            if ($started) { $ok++ }
            else {
                $fail++
                $nm = [System.IO.Path]::GetFileNameWithoutExtension($vx)
                $failedList.Add([PSCustomObject]@{ Vmx = $vx; Name = $nm; Err = $lastErr })
                Log "      [WARN] Start gagal sementara: $nm ($lastErr)"
            }
            $effStagger = if ($ok -ge 24) { $StaggerMs + 1500 } else { $StaggerMs }
            Start-Sleep -Milliseconds $effStagger
        }
        Log "      [GELOMBANG $wNum/$totalWaves SELESAI] Total menyala: $ok/$total VM (gagal=$fail)"
        if ($wNum -lt $totalWaves) { Start-Sleep -Seconds $WaveDelaySec }
    }

    # Auto-Sweep Retry 2x (tangkap VM gelombang akhir pada PC 36 VM / 32 GB RAM)
    if ($failedList.Count -gt 0) {
        $pending = @($failedList)
        for ($round = 1; $round -le 2 -and $pending.Count -gt 0; $round++) {
            Log "      [RETRY SWEEP #$round] Menunggu 16s agar RAM/VMAuthd reda -> menyalakan ulang $($pending.Count) VM..."
            Start-Sleep -Seconds 16
            $stillFail = @()
            foreach ($fi in $pending) {
                if (Test-VmxIsAlive $fi.Vmx) {
                    $ok++; $fail = [Math]::Max(0, $fail - 1)
                    Log "      [OK RETRY] $($fi.Name) sudah menyala!"
                    continue
                }
                Clear-DeadVmxLocksOnly $fi.Vmx
                $psi = New-Object System.Diagnostics.ProcessStartInfo
                $psi.FileName = $VmrunExe; $psi.Arguments = "-T ws start `"$($fi.Vmx)`" nogui"
                $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
                $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
                $p = [System.Diagnostics.Process]::Start($psi)
                $tO = $p.StandardOutput.ReadToEndAsync(); $tE = $p.StandardError.ReadToEndAsync()
                $ex = $p.WaitForExit($StartTimeoutMs)
                if (-not $ex) { try { $p.Kill() } catch {} }
                $out = if ($ex) { try { (($tO.GetAwaiter().GetResult()) + " " + ($tE.GetAwaiter().GetResult())).Trim() } catch { "" } } else { "timeout" }
                $ec = if ($ex) { $p.ExitCode } else { -99 }
                try { $p.Dispose() } catch {}
                if (($ec -eq 0 -and $out -notmatch 'Error:') -or $out -match 'already running|is powered on' -or (Test-VmxIsAlive $fi.Vmx)) {
                    $ok++; $fail = [Math]::Max(0, $fail - 1)
                    Log "      [OK RETRY] $($fi.Name) berhasil menyala ($ok/$total VM)!"
                } else {
                    $stillFail += $fi
                    Log "      [WARN RETRY #$round] $($fi.Name) masih gagal: $(($out -replace '\r?\n',' ').Trim())"
                }
                Start-Sleep -Seconds 5
            }
            $pending = $stillFail
        }
    }

    # Post-Verify Sweep 2x (tangkap VM yang sempat start lalu mati / premature exit)
    for ($vRound = 1; $vRound -le 2; $vRound++) {
        $waitSec = if ($vRound -eq 1) { 15 } else { 12 }
        Log "      [POST-VERIFY #$vRound] Menunggu ${waitSec}s untuk verifikasi semua $total VM bertahan hidup..."
        Start-Sleep -Seconds $waitSec
        $dropped = @($sorted | Where-Object { -not (Test-VmxIsAlive $_) })
        if ($dropped.Count -eq 0) {
            Log "      [POST-VERIFY #$vRound OK] 100% ($total/$total) VM terverifikasi bertahan hidup!"
            break
        }
        $dropNames = ($dropped | ForEach-Object { [System.IO.Path]::GetFileNameWithoutExtension($_) }) -join ", "
        Log "      [POST-VERIFY #$vRound] Terdeteksi $($dropped.Count) VM belum hidup ($dropNames) -> bersihkan lock & nyalakan ulang..."
        foreach ($dv in $dropped) {
            if (Test-VmxIsAlive $dv) { continue }
            $dnm = [System.IO.Path]::GetFileNameWithoutExtension($dv)
            Clear-DeadVmxLocksOnly $dv
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = $VmrunExe; $psi.Arguments = "-T ws start `"$dv`" nogui"
            $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
            $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
            $p = [System.Diagnostics.Process]::Start($psi)
            $tO = $p.StandardOutput.ReadToEndAsync(); $tE = $p.StandardError.ReadToEndAsync()
            $ex = $p.WaitForExit($StartTimeoutMs)
            if (-not $ex) { try { $p.Kill() } catch {} }
            $out = if ($ex) { try { (($tO.GetAwaiter().GetResult()) + " " + ($tE.GetAwaiter().GetResult())).Trim() } catch { "" } } else { "timeout" }
            $ec = if ($ex) { $p.ExitCode } else { -99 }
            try { $p.Dispose() } catch {}
            if (($ec -eq 0 -and $out -notmatch 'Error:') -or $out -match 'already running|is powered on' -or (Test-VmxIsAlive $dv)) {
                Log "      [POST-VERIFY OK] $dnm berhasil dinyalakan ulang!"
            } else {
                Log "      [POST-VERIFY WARN #$vRound] $dnm gagal: $(($out -replace '\r?\n',' ').Trim())"
            }
            Start-Sleep -Seconds 5
        }
    }
    $aliveFinal = @($sorted | Where-Object { Test-VmxIsAlive $_ }).Count
    return [PSCustomObject]@{ Ok = $aliveFinal; Fail = ($total - $aliveFinal) }
}

$vmrun = Resolve-Vmrun
if (-not $vmrun) { Log "[ERROR] vmrun.exe tidak ditemukan!"; exit 1 }

# Hentikan proses installer lain (mis. auto_install_vms.ps1 lokal yang sempat macet) agar tidak bentrok vmrun / swap .mcr!
try {
    foreach ($ps in @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -EA SilentlyContinue)) {
        if ([int]$ps.ProcessId -eq $PID) { continue }
        $cl = [string]$ps.CommandLine
        if ($cl -match '(?i)auto_install_vms\.ps1|2_KLIK_INSTALL_VM|FIX_VM_MCR_PATH|hub_repo_.*\.ps1') {
            Log "[PRE-CLEAN] Menghentikan proses installer lama PID=$($ps.ProcessId) agar tidak bentrok..."
            try { Stop-Process -Id ([int]$ps.ProcessId) -Force -EA SilentlyContinue } catch {}
        }
    }
    foreach ($vr in @(Get-Process -Name "vmrun" -EA SilentlyContinue)) {
        try { Stop-Process -Id $vr.Id -Force -EA SilentlyContinue } catch {}
    }
    Start-Sleep -Milliseconds 1200
} catch {}

# Kumpulkan semua VM aktif (atau gabungkan dengan inventory.vmls jika sedang mati / -IncludeAllInventoryVms)
$vmxSet = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
$vms = @()
foreach ($line in (& $vmrun -T ws list 2>&1)) {
    $t = ($line.ToString()).Trim()
    if ($t -match '\.vmx$' -and (Test-Path -LiteralPath $t) -and $vmxSet.Add($t)) { $vms += $t }
}
try {
    foreach ($wp in @(Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe'" -EA SilentlyContinue)) {
        $cl = [string]$wp.CommandLine
        if ($cl -match '"([^"]+\.vmx)"' -or $cl -match '([^\s"]+\.vmx)') {
            if ((Test-Path -LiteralPath $Matches[1]) -and $vmxSet.Add($Matches[1])) { $vms += $Matches[1] }
        }
    }
} catch {}
if ($vms.Count -eq 0 -or $IncludeAllInventoryVms) {
    $invPath = Join-Path ([Environment]::GetFolderPath("ApplicationData")) "VMware\inventory.vmls"
    if (Test-Path -LiteralPath $invPath) {
        foreach ($ln in [System.IO.File]::ReadAllLines($invPath, [System.Text.Encoding]::Default)) {
            if ($ln -match '^\s*vmlist\d+\.config\s*=\s*"([^"]+\.vmx)"') {
                $vp = $Matches[1].Trim() -replace '\\\\', '\'
                if ($vp -notmatch '(?i)cadangan|master|backup|template|00' -and (Test-Path -LiteralPath $vp) -and $vmxSet.Add($vp)) { $vms += $vp }
            }
        }
    }
}
if ($vms.Count -eq 0) { Log "[ERROR] Tidak ditemukan VM di PC ini!"; exit 1 }

$docsDir    = [Environment]::GetFolderPath("MyDocuments")
$rootDir    = Join-Path $docsDir "VMwareBot"
$hostDir    = Join-Path $rootDir "Host"
$vmDir      = Join-Path $rootDir "VM"
$pongsDir   = Join-Path $rootDir "queue\pongs"
$fixLogsDir = Join-Path $rootDir "queue\fixpath_logs"
$realMacro  = Join-Path $docsDir "_Single X-Code AIO.mcr"
$bakMacro   = Join-Path $docsDir "_Single X-Code AIO.mcr.BACKUP_FIXPATH"
$vaultMacro = Join-Path $hostDir "_Single X-Code AIO.mcr.ORIGINAL_SAFE"
$vmExePath  = Join-Path $vmDir "VMQueueAgent.exe"
$vmAutoBat  = Join-Path $vmDir "install_autostart.bat"
$vmCfgPath  = Join-Path $vmDir "config.ini"
$batInstall = Join-Path $rootDir "1_KLIK_INSTALL_VM.bat"
$batFixAll  = Join-Path $rootDir "1_KLIK_FIX_MCR_PATH_AND_VMQUEUE.bat"
$vbsFixPath = Join-Path $rootDir "fix_jitbit_startup.vbs"
$trigMacro  = Join-Path $rootDir "FixPath_And_Install.mcr"

foreach ($d in @($rootDir, $hostDir, $vmDir, $pongsDir, $fixLogsDir)) {
    if (-not (Test-Path -LiteralPath $d)) { New-Item -ItemType Directory -Path $d -Force | Out-Null }
}

Log "========================================================================"
Log "  AUTO-FIX PATH JITBIT STARTUP + INSTALL VMQUEUEAGENT v1.5 ($env:COMPUTERNAME)"
Log "========================================================================"
Log "Total VM target : $($vms.Count) VM"
Log "Documents Host  : $docsDir"

# 1. Cari SEMUA file _Single X-Code*.mcr yang nyasar di subfolder Documents (mis. Documents\MACRO\, Documents\FILE GB LENGKAP DISINI\...)
$wrongMacros = New-Object 'System.Collections.Generic.List[string]'
try {
    foreach ($f in @(Get-ChildItem -LiteralPath $docsDir -Filter "*.mcr" -Recurse -Depth 5 -EA SilentlyContinue)) {
        if ($f.FullName.Equals($realMacro, [System.StringComparison]::OrdinalIgnoreCase)) { continue }
        if ($f.FullName -match '(?i)\\(VMwareBot|Virtual Machines)\\') { continue }
        if ($f.Name -match '(?i)_?Single\s+X-Code.*\.mcr$') {
            $wrongMacros.Add($f.FullName)
        }
    }
} catch {}

# 2. Pastikan Master .mcr asli utuh di Documents\_Single X-Code AIO.mcr & aman di Permanent Vault!
$masterSourcePath = $realMacro
$bakInstallMacro = Join-Path $docsDir "_Single X-Code AIO.mcr.BACKUP_INSTALL"
if (-not (Test-IsRealGbMacro $realMacro)) {
    $chosenSrc = ""
    if ($PreferredSourceSubpath) {
        $prefFull = if ([System.IO.Path]::IsPathRooted($PreferredSourceSubpath)) { $PreferredSourceSubpath } else { Join-Path $docsDir $PreferredSourceSubpath }
        if (Test-IsRealGbMacro $prefFull) { $chosenSrc = $prefFull }
    }
    if (-not $chosenSrc -and (Test-IsRealGbMacro $bakInstallMacro)) {
        $chosenSrc = $bakInstallMacro
    }
    if (-not $chosenSrc -and (Test-IsRealGbMacro $vaultMacro)) {
        $chosenSrc = $vaultMacro
    }
    if (-not $chosenSrc) {
        $macroSub = Join-Path $docsDir "MACRO\_Single X-Code AIO.mcr"
        if (Test-IsRealGbMacro $macroSub) { $chosenSrc = $macroSub }
    }
    if (-not $chosenSrc) {
        $bestSub = @($wrongMacros | Where-Object { Test-IsRealGbMacro $_ } | Sort-Object { (Get-Item -LiteralPath $_).Length } -Descending | Select-Object -First 1)
        if ($bestSub.Count -gt 0) { $chosenSrc = $bestSub[0] }
    }
    if ($chosenSrc) {
        $null = Replace-FileSafe $chosenSrc $realMacro
        $masterSourcePath = $chosenSrc
        Log "[AUTO-COPY] Menyalin Master .mcr asli ke lokasi standar: $chosenSrc -> $realMacro"
    } else {
        Log "[ERROR] $realMacro tidak ditemukan dan tidak ada Master .mcr asli di Vault maupun subfolder!"
        exit 1
    }
}
[System.IO.File]::WriteAllBytes($vaultMacro, (Read-AllBytesShared $realMacro))
[System.IO.File]::WriteAllBytes($bakMacro, (Read-AllBytesShared $realMacro))
if (Test-Path -LiteralPath $bakInstallMacro) { Safe-DeleteFile $bakInstallMacro }
$origSize = (Get-Item -LiteralPath $realMacro).Length
$origSha  = (Get-FileHash -LiteralPath $realMacro -Algorithm SHA256).Hash.ToLowerInvariant().Substring(0, 16)
$headLines = @(Get-Content -LiteralPath $realMacro -TotalCount 10 -EA SilentlyContinue)
$revLine = if ($headLines.Count -ge 1) { $headLines[0] } else { "" }
$clanLine = ($headLines | Where-Object { $_ -match '^SET CLIPBOARD\s*:' } | Select-Object -Skip 1 -First 1)
Log "Master .mcr OK  : $realMacro ($origSize B | SHA=$origSha | $revLine | ClanSlot=$clanLine)"
Log "Path .mcr nyasar: $($wrongMacros.Count) file ditemukan:"

# Backup individual setiap file .mcr nyasar sebelum swap agar 100% lossless!
$wrongBackups = @{}
$wIdx = 0
foreach ($wm in $wrongMacros) {
    $wIdx++
    $wSize = (Get-Item -LiteralPath $wm -EA SilentlyContinue).Length
    $wRev  = [string](Get-Content -LiteralPath $wm -TotalCount 1 -EA SilentlyContinue)
    Log "  -> [$wIdx] $wm ($wSize B | $wRev)"
    if (Test-IsRealGbMacro $wm) {
        $wBak = Join-Path $hostDir ("bak_wrong_mcr_" + $wIdx + ".mcr")
        [System.IO.File]::WriteAllBytes($wBak, (Read-AllBytesShared $wm))
        $wrongBackups[$wm] = $wBak
    }
}

# 3. Bootstrap VMQueueAgent v3.9.13 + 1_KLIK_INSTALL_VM.bat + install_autostart.bat + config.ini
$needVmExe = $true
if (Test-Path -LiteralPath $vmExePath) {
    try { if (((Get-FileHash -LiteralPath $vmExePath -Algorithm SHA256).Hash.ToLowerInvariant()) -eq $VM_AGENT_SHA) { $needVmExe = $false } } catch {}
}
if ($needVmExe) {
    Log "[BOOTSTRAP] Mengunduh VMQueueAgent v3.9.13..."
    $tmpDl = Join-Path ([System.IO.Path]::GetFullPath($env:TEMP)) ("pb_vmq_" + [System.IO.Path]::GetRandomFileName() + ".exe")
    try {
        Invoke-WebRequest -Uri $VM_AGENT_URL -OutFile $tmpDl -UseBasicParsing -TimeoutSec 60
        $gotSha = (Get-FileHash -LiteralPath $tmpDl -Algorithm SHA256).Hash.ToLowerInvariant()
        if ($gotSha -ne $VM_AGENT_SHA) { throw "SHA256 mismatch ($gotSha)" }
        [System.IO.File]::Copy($tmpDl, $vmExePath, $true)
        Log "  [OK] VMQueueAgent v3.9.13 siap (SHA256 valid)."
    } finally { Safe-DeleteFile $tmpDl }
} else {
    Log "[OK] VMQueueAgent v3.9.13 sudah siap (SHA256 valid)."
}
if (-not (Test-Path -LiteralPath $batInstall)) {
    Invoke-WebRequest -Uri "$HELPER_BASE/1_KLIK_INSTALL_VM.bat" -OutFile $batInstall -UseBasicParsing -TimeoutSec 30
}
if (-not (Test-Path -LiteralPath $vmAutoBat)) {
    Invoke-WebRequest -Uri "$HELPER_BASE/install_autostart.bat" -OutFile $vmAutoBat -UseBasicParsing -TimeoutSec 30
}
$guestSubpaths = Detect-GuestShareSubpaths -VmxList $vms -HostDocsDir $docsDir
$primaryShare  = $guestSubpaths[0]
$targetGuestMcr = "Z:\$primaryShare\_Single X-Code AIO.mcr"
Log "Target Guest MCR: $targetGuestMcr (Shared Folder: $($guestSubpaths -join ' | '))"

if (-not (Test-Path -LiteralPath $vmCfgPath)) {
    $qDirVal = if ($primaryShare -ne "Documents") { "\\vmware-host\Shared Folders\$primaryShare\VMwareBot\queue" } else { "auto" }
    $defaultCfg = @"
[General]
IdpwPath=C:\ID\idpw.txt
QuickChangePath=C:\ID\QuickChange.txt
QueueDir=$qDirVal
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
    [System.IO.File]::WriteAllText($vmCfgPath, $defaultCfg, $utf8NoBom)
}

# 4. Buat VBScript Guest Fixer v1.3 (fix_jitbit_startup.vbs) — tangkap CommandLine MacroRecorder awal, matikan Jitbit, perbaiki SEMUA path _Single X-Code*.mcr nyasar (\MACRO\, FILE GB, dll.) di Startup/Desktop/Registry/AppData!
$vbsCode = @'
On Error Resume Next
Dim sh, fso, rxWrong, rxLegacy, targetMcr, targetDir, logDir, outLog, changedCnt, scannedCnt
Set sh = CreateObject("WScript.Shell")
Set fso = CreateObject("Scripting.FileSystemObject")

targetMcr = "Z:\Documents\_Single X-Code AIO.mcr"
logDir = "Z:\Documents\VMwareBot\queue\fixpath_logs"
If WScript.Arguments.Count >= 1 And Trim(WScript.Arguments(0)) <> "" Then targetMcr = Trim(WScript.Arguments(0))
If WScript.Arguments.Count >= 2 And Trim(WScript.Arguments(1)) <> "" Then logDir = Trim(WScript.Arguments(1))
targetDir = fso.GetParentFolderName(targetMcr)

' Regex 1: Cocokkan SEMUA path _Single X-Code*.mcr (drive letter atau UNC vmware-host, termasuk \MACRO\, \FILE GB..., dll.) tanpa melintasi tanda petik atau titik dua (:)
Set rxWrong = New RegExp
rxWrong.IgnoreCase = True
rxWrong.Global = True
rxWrong.Pattern = "([A-Za-z]:\\|\\\\vmware-host\\Shared Folders\\)(?:[^"":\r\n]*?\\)?[^"":\r\n\\]*Single\s+X-Code[^"":\r\n\\]*\.mcr"

' Regex 2: Fallback legacy untuk subfolder FILE GB / Copy isi folder / dokumen\
Set rxLegacy = New RegExp
rxLegacy.IgnoreCase = True
rxLegacy.Global = True
rxLegacy.Pattern = "([A-Za-z]:\\|\\\\vmware-host\\Shared Folders\\)[^"":\r\n]*?(FILE GB|Copy isi folder|dokumen\\)[^"":\r\n]*?\.mcr"

changedCnt = 0
scannedCnt = 0
outLog = "=== FIX JITBIT STARTUP v1.3 @ " & Now & " | HOST=" & sh.ExpandEnvironmentStrings("%COMPUTERNAME%") & " | TARGET=" & targetMcr & " ===" & vbCrLf

' 0. Audit CommandLine MacroRecorder.exe saat berjalan, lalu tutup Jitbit agar tidak menimpa Registry saat shutdown!
Dim wmiCim, mrProcs, mrP
Err.Clear
Set wmiCim = GetObject("winmgmts:\\.\root\cimv2")
If Err.Number = 0 Then
  Set mrProcs = wmiCim.ExecQuery("SELECT ProcessId, CommandLine FROM Win32_Process WHERE Name='MacroRecorder.exe'")
  For Each mrP In mrProcs
    outLog = outLog & "[BEFORE_PROC] PID=" & mrP.ProcessId & " | CMD=" & CStr(mrP.CommandLine) & vbCrLf
  Next
End If
sh.Run "taskkill /F /IM MacroRecorder.exe", 0, True
WScript.Sleep 1200

Function FixStringPath(ByVal s)
  Dim res
  res = s
  If rxWrong.Test(res) Then
    res = rxWrong.Replace(res, targetMcr)
  End If
  If rxLegacy.Test(res) Then
    res = rxLegacy.Replace(res, targetMcr)
  End If
  FixStringPath = res
End Function

Function IsWrongMcrPath(ByVal s)
  Dim low
  low = LCase(Trim(s))
  IsWrongMcrPath = False
  If InStr(low, ".mcr") = 0 Then Exit Function
  If low = LCase(targetMcr) Then Exit Function
  If rxWrong.Test(s) Or rxLegacy.Test(s) Or InStr(low, "single x-code") > 0 Or InStr(low, "file gb") > 0 Or InStr(low, "copy isi folder") > 0 Then
    IsWrongMcrPath = True
  End If
End Function

Sub FixTextFile(ByVal fPath)
  On Error Resume Next
  If Not fso.FileExists(fPath) Then Exit Sub
  Dim fObj, ts, txt, newTxt
  Set fObj = fso.GetFile(fPath)
  If fObj.Size > 131072 Then Exit Sub
  Err.Clear
  Set ts = fso.OpenTextFile(fPath, 1, False)
  If Err.Number <> 0 Then Exit Sub
  txt = ts.ReadAll
  ts.Close
  newTxt = FixStringPath(txt)
  If newTxt <> txt Then
    Set ts = fso.OpenTextFile(fPath, 2, True)
    ts.Write newTxt
    ts.Close
    changedCnt = changedCnt + 1
    outLog = outLog & "         [FIXED TARGET SCRIPT!] " & fPath & vbCrLf
  End If
End Sub

Sub ScanFolder(ByVal fldPath, ByVal isStartup)
  If Not fso.FolderExists(fldPath) Then Exit Sub
  outLog = outLog & "[DIR] " & fldPath & vbCrLf
  Dim fld, f, ext, sc, tp, ar, wd, newTp, newAr, newWd, ts, txt, newTxt, didFix
  Set fld = fso.GetFolder(fldPath)
  For Each f In fld.Files
    scannedCnt = scannedCnt + 1
    ext = LCase(fso.GetExtensionName(f.Name))
    If isStartup Then outLog = outLog & "  [ITEM] " & f.Name & vbCrLf

    If ext = "lnk" Then
      Err.Clear
      Set sc = sh.CreateShortcut(f.Path)
      If Err.Number = 0 Then
        tp = CStr(sc.TargetPath)
        ar = CStr(sc.Arguments)
        wd = CStr(sc.WorkingDirectory)
        If isStartup Then outLog = outLog & "         Target=" & tp & " | Args=" & ar & " | WorkDir=" & wd & vbCrLf
        didFix = False
        newTp = tp : newAr = ar : newWd = wd

        ' Kasus 1: Shortcut langsung mengarah ke file .mcr yang salah
        If IsWrongMcrPath(tp) Then
          newTp = targetMcr
          didFix = True
        ElseIf rxWrong.Test(tp) Or rxLegacy.Test(tp) Then
          newTp = FixStringPath(tp)
          If newTp <> tp Then didFix = True
        End If

        ' Kasus 2: Shortcut ke MacroRecorder.exe / cmd.exe dengan argumen .mcr yang salah
        If rxWrong.Test(ar) Or rxLegacy.Test(ar) Then
          newAr = FixStringPath(ar)
          If newAr <> ar Then didFix = True
        ElseIf InStr(LCase(ar), ".mcr") > 0 And (InStr(LCase(ar), "single x-code") > 0 Or InStr(LCase(ar), "file gb") > 0 Or InStr(LCase(ar), "copy isi folder") > 0) Then
          newAr = """" & targetMcr & """"
          didFix = True
        End If

        ' Kasus 3: Shortcut di Startup bernama _Single X-Code atau target .mcr lain yang masih salah subfolder
        If isStartup And Not didFix And InStr(LCase(tp), "single x-code") > 0 And LCase(Trim(tp)) <> LCase(targetMcr) Then
          newTp = targetMcr
          didFix = True
        End If

        ' Kasus 4: Jika shortcut di Startup/Desktop menunjuk ke file .bat/.cmd/.vbs di luar folder -> cek & perbaiki isi file target tersebut juga!
        If tp <> "" Then
          Dim tpExt
          tpExt = LCase(fso.GetExtensionName(tp))
          If (tpExt = "bat" Or tpExt = "cmd" Or tpExt = "vbs") And fso.FileExists(tp) Then
            FixTextFile tp
          End If
        End If

        ' Perbaiki WorkingDirectory jika sebelumnya mengarah ke \MACRO atau FILE GB
        If didFix Or (InStr(LCase(newTp & " " & newAr), "single x-code") > 0 And (InStr(LCase(wd), "\macro") > 0 Or InStr(LCase(wd), "file gb") > 0)) Then
          If InStr(LCase(newTp), ".mcr") > 0 Or InStr(LCase(wd), "\macro") > 0 Or InStr(LCase(wd), "file gb") > 0 Then
            newWd = targetDir
            If newWd <> wd Then didFix = True
          End If
        End If

        If didFix Then
          sc.TargetPath = newTp
          sc.Arguments = newAr
          sc.WorkingDirectory = newWd
          sc.Save
          changedCnt = changedCnt + 1
          outLog = outLog & "         [FIXED LNK!] -> Target=" & newTp & " | Args=" & newAr & " | WorkDir=" & newWd & vbCrLf
        End If
      End If

    ElseIf (ext = "bat" Or ext = "cmd" Or ext = "vbs" Or ext = "ini" Or ext = "reg" Or ext = "xml" Or ext = "config") And f.Size < 131072 Then
      Err.Clear
      Set ts = fso.OpenTextFile(f.Path, 1, False)
      If Err.Number = 0 Then
        txt = ts.ReadAll
        ts.Close
        newTxt = FixStringPath(txt)
        If newTxt <> txt Then
          Set ts = fso.OpenTextFile(f.Path, 2, True)
          ts.Write newTxt
          ts.Close
          changedCnt = changedCnt + 1
          outLog = outLog & "         [FIXED SCRIPT!] " & f.Path & vbCrLf
        End If
      End If

    ElseIf isStartup And ext = "mcr" Then
      fso.DeleteFile f.Path, True
      Set sc = sh.CreateShortcut(fldPath & "\_Single X-Code AIO.lnk")
      sc.TargetPath = targetMcr
      sc.WorkingDirectory = targetDir
      sc.Save
      changedCnt = changedCnt + 1
      outLog = outLog & "         [REPLACED RAW MCR IN STARTUP!] -> Shortcut ke " & targetMcr & vbCrLf
    End If
  Next
End Sub

' 1. Scan semua lokasi Startup & Desktop
Dim userStartup, commonStartup, userDesk, pubDesk
userStartup = sh.SpecialFolders("Startup")
commonStartup = sh.SpecialFolders("AllUsersStartup")
userDesk = sh.SpecialFolders("Desktop")
pubDesk = sh.SpecialFolders("AllUsersDesktop")

ScanFolder userStartup, True
If LCase(commonStartup) <> LCase(userStartup) Then ScanFolder commonStartup, True
ScanFolder userDesk, False
If LCase(pubDesk) <> LCase(userDesk) Then ScanFolder pubDesk, False

' 2. Scan & perbaiki Registry Run + Jitbit Macro Recorder (HKCU & HKLM) via WMI StdRegProv
Const HKEY_CURRENT_USER = &H80000001
Const HKEY_LOCAL_MACHINE = &H80000002
Dim oReg
Set oReg = GetObject("winmgmts:{impersonationLevel=impersonate}!\\.\root\default:StdRegProv")

Sub FixRegKey(ByVal hHive, ByVal hiveLbl, ByVal subKey, ByVal recurse)
  Dim arrNames, arrTypes, i, valStr, newStr, arrSubs, sk
  arrNames = Null : arrTypes = Null
  If oReg.EnumValues(hHive, subKey, arrNames, arrTypes) = 0 Then
    If Not IsNull(arrNames) Then
      For i = 0 To UBound(arrNames)
        If arrTypes(i) = 1 Or arrTypes(i) = 2 Then
          valStr = ""
          If arrTypes(i) = 1 Then oReg.GetStringValue hHive, subKey, arrNames(i), valStr
          If arrTypes(i) = 2 Then oReg.GetExpandedStringValue hHive, subKey, arrNames(i), valStr
          If Not IsNull(valStr) And valStr <> "" Then
            If InStr(LCase(valStr), ".mcr") > 0 Or InStr(LCase(valStr), "jitbit") > 0 Or InStr(LCase(valStr), "macrorecorder") > 0 Then
              outLog = outLog & "[REG] " & hiveLbl & "\" & subKey & " -> " & arrNames(i) & " = " & valStr & vbCrLf
            End If
            newStr = FixStringPath(valStr)
            If newStr = valStr And IsWrongMcrPath(valStr) Then newStr = targetMcr
            If newStr <> valStr Then
              If arrTypes(i) = 1 Then oReg.SetStringValue hHive, subKey, arrNames(i), newStr
              If arrTypes(i) = 2 Then oReg.SetExpandedStringValue hHive, subKey, arrNames(i), newStr
              changedCnt = changedCnt + 1
              outLog = outLog & "      [FIXED REG!] -> " & newStr & vbCrLf
            End If
          End If
        End If
      Next
    End If
  End If
  If recurse Then
    arrSubs = Null
    If oReg.EnumKey(hHive, subKey, arrSubs) = 0 Then
      If Not IsNull(arrSubs) Then
        For Each sk In arrSubs
          FixRegKey hHive, hiveLbl, subKey & "\" & sk, True
        Next
      End If
    End If
  End If
End Sub

FixRegKey HKEY_CURRENT_USER, "HKCU", "Software\Microsoft\Windows\CurrentVersion\Run", False
FixRegKey HKEY_LOCAL_MACHINE, "HKLM", "Software\Microsoft\Windows\CurrentVersion\Run", False
FixRegKey HKEY_LOCAL_MACHINE, "HKLM", "Software\Wow6432Node\Microsoft\Windows\CurrentVersion\Run", False
FixRegKey HKEY_CURRENT_USER, "HKCU", "Software\Jitbit", True
FixRegKey HKEY_CURRENT_USER, "HKCU", "Software\Jitbit Software", True
FixRegKey HKEY_CURRENT_USER, "HKCU", "Software\MacroRecorder", True

' Juga cek folder config Jitbit di AppData/LocalAppData
Dim appD, locAppD
appD = sh.ExpandEnvironmentStrings("%APPDATA%")
locAppD = sh.ExpandEnvironmentStrings("%LOCALAPPDATA%")
ScanFolder appD & "\Jitbit", False
ScanFolder appD & "\Jitbit\Macro Recorder", False
ScanFolder locAppD & "\Jitbit", False
ScanFolder locAppD & "\Jitbit\Macro Recorder", False

outLog = outLog & "=== SUMMARY: scanned=" & scannedCnt & " | fixed=" & changedCnt & " ===" & vbCrLf

' Simpan log per VM berdasarkan MAC address agar unik di Shared Folder
Dim uniqId, nic, nics
uniqId = sh.ExpandEnvironmentStrings("%COMPUTERNAME%")
Err.Clear
Set nics = GetObject("winmgmts:\\.\root\cimv2").ExecQuery("SELECT MACAddress FROM Win32_NetworkAdapterConfiguration WHERE IPEnabled=True")
If Err.Number = 0 Then
  For Each nic In nics
    If Not IsNull(nic.MACAddress) And nic.MACAddress <> "" Then
      uniqId = Replace(nic.MACAddress, ":", "")
      Exit For
    End If
  Next
End If
If Not fso.FolderExists(logDir) Then fso.CreateFolder(logDir)
Dim logFile, tsOut
logFile = logDir & "\fixpath_" & uniqId & ".log"
Set tsOut = fso.CreateTextFile(logFile, True)
tsOut.Write outLog
tsOut.Close
'@
[System.IO.File]::WriteAllText($vbsFixPath, $vbsCode, [System.Text.Encoding]::Default)

# 5. Buat 1_KLIK_FIX_MCR_PATH_AND_VMQUEUE.bat (fix_jitbit_startup.vbs catat cmdline + tutup Jitbit + fix path -> 1_KLIK_INSTALL_VM.bat --from-macro!)
$batFixContent = @"
@echo off
setlocal
set "BOT_DIR=%~dp0"
set "TARGET_MCR=$targetGuestMcr"
set "LOG_DIR=%BOT_DIR%queue\fixpath_logs"

:: 1. Catat CommandLine MacroRecorder awal, tutup Jitbit, lalu perbaiki semua Startup shortcut, Desktop & Registry Jitbit ke lokasi seharusnya!
ping -n 2 127.0.0.1 >nul
if exist "%BOT_DIR%fix_jitbit_startup.vbs" (
    cscript.exe //nologo "%BOT_DIR%fix_jitbit_startup.vbs" "%TARGET_MCR%" "%LOG_DIR%"
)
taskkill /F /IM MacroRecorder.exe >nul 2>&1

:: 2. Install VMQueueAgent v3.9.13 + autostart + LimitBlankPasswordUse=0 + reset vmtoolsd clipboard + lapor .pong!
if exist "%BOT_DIR%1_KLIK_INSTALL_VM.bat" (
    call "%BOT_DIR%1_KLIK_INSTALL_VM.bat" --from-macro
)
exit /b 0
"@
[System.IO.File]::WriteAllText($batFixAll, $batFixContent, [System.Text.Encoding]::Default)

# 6. Bangun Macro Trigger Sementara (FixPath_And_Install.mcr)
$mcrLines = New-Object 'System.Collections.Generic.List[string]'
$mcrLines.Add("COMMENT : === 1_KLIK_FIX_MCR_PATH_AND_VMQUEUE v1.3 (Sementara, otomatis kembali ke Master .mcr asli!) ===")
$mcrLines.Add("DELAY : 3500")
foreach ($sp in $guestSubpaths) {
    $zBat = "Z:\$sp\VMwareBot\1_KLIK_FIX_MCR_PATH_AND_VMQUEUE.bat"
    $zArg = if ($zBat -match '\s') { "`"$zBat`"" } else { $zBat }
    $uBat = "\\vmware-host\Shared Folders\$sp\VMwareBot\1_KLIK_FIX_MCR_PATH_AND_VMQUEUE.bat"
    $mcrLines.Add("IF FILE EXISTS : $zBat")
    $mcrLines.Add("OPEN FILE : C:\Windows\System32\cmd.exe : /c $zArg : 0")
    $mcrLines.Add("DELAY : 6000")
    $mcrLines.Add("GOTO : DONE_FIX")
    $mcrLines.Add("ENDIF")
    $mcrLines.Add("IF FILE EXISTS : $uBat")
    $mcrLines.Add("OPEN FILE : C:\Windows\System32\cmd.exe : /c `"$uBat`" : 0")
    $mcrLines.Add("DELAY : 6000")
    $mcrLines.Add("GOTO : DONE_FIX")
    $mcrLines.Add("ENDIF")
}
$mcrLines.Add("LABEL : DONE_FIX")
[System.IO.File]::WriteAllLines($trigMacro, $mcrLines.ToArray(), $utf8NoBom)

# Bersihkan log fixpath lama agar hitungan 100% akurat untuk run kali ini
try { Get-ChildItem -LiteralPath $fixLogsDir -Filter "fixpath_*.log" -EA SilentlyContinue | Remove-Item -Force -EA SilentlyContinue } catch {}

$swappedPaths = New-Object 'System.Collections.Generic.List[string]'
$waitStart = Get-Date
try {
    # TAHAP 1: Matikan semua VM dulu (0% HGFS lock + Anti-SSD)
    Log "[1/5] Mematikan semua $($vms.Count) VM dulu agar bebas lock & SSD aman..."
    $stp1 = Stop-VmsAllSafe -VmrunExe $vmrun -VmxList $vms
    Log "      [OK] Shutdown tahap 1: $($stp1.Ok)/$($vms.Count) mati (gagal=$($stp1.Fail))"

    # Pasang macro trigger di SEMUA lokasi (.mcr utama + semua .mcr nyasar di subfolder Documents!)
    $allSwapTargets = New-Object 'System.Collections.Generic.List[string]'
    $allSwapTargets.Add($realMacro)
    foreach ($wm in $wrongMacros) { $allSwapTargets.Add($wm) }

    foreach ($tPath in $allSwapTargets) {
        if (Replace-FileSafe $trigMacro $tPath) {
            $swappedPaths.Add($tPath)
            Log "      [SWAP OK] Trigger terpasang di: $tPath"
        } else {
            Log "      [WARN] Gagal pasang trigger di: $tPath"
        }
    }
    if ($swappedPaths.Count -eq 0) { throw "Gagal memasang trigger di semua lokasi .mcr!" }

    # TAHAP 2: Nyalakan semua VM bertahap (9 VM / gelombang, jeda 22s) untuk menjalankan auto-fix Startup + install VMQueueAgent
    $waitStart = Get-Date
    Log "[2/5] Menyalakan $($vms.Count) VM bertahap (9 VM/gelombang) untuk perbaiki Startup Jitbit & install VMQueueAgent..."
    $r1 = Start-VmsStaged -VmrunExe $vmrun -VmxList $vms -WaveSize 9 -WaveDelaySec 22 -StaggerMs 2200
    Log "      [OK] Start tahap 1: $($r1.Ok)/$($vms.Count) menyala (gagal=$($r1.Fail))"

    # TAHAP 3: Tunggu semua VM melapor fixpath_*.log + .pong
    Log "[3/5] Menunggu $($vms.Count) VM selesai fix Startup + install VMQueueAgent (min 35s, maks ${WaitInstallSec}s)..."
    for ($s = 1; $s -le $WaitInstallSec; $s++) {
        Start-Sleep -Seconds 1
        $fixCnt  = @(Get-ChildItem -LiteralPath $fixLogsDir -Filter "fixpath_*.log" -EA SilentlyContinue | Where-Object { $_.LastWriteTime -ge $waitStart }).Count
        $pongCnt = @(Get-ChildItem -LiteralPath $pongsDir -Filter "*.pong" -EA SilentlyContinue | Where-Object { $_.LastWriteTime -ge $waitStart }).Count
        if ($s % 10 -eq 0 -or ($s -ge 35 -and $fixCnt -ge $vms.Count -and $pongCnt -ge $vms.Count)) {
            Log "      Detik ke-$s/${WaitInstallSec}: FixStartup=$fixCnt/$($vms.Count) | VMQueuePong=$pongCnt/$($vms.Count)"
        }
        if ($s -ge 35 -and $fixCnt -ge $vms.Count -and $pongCnt -ge $vms.Count) {
            Log "      [OK] 100% ($($vms.Count)/$($vms.Count)) VM terkonfirmasi selesai fix Startup & terpasang VMQueueAgent!"
            Start-Sleep -Seconds 5
            break
        }
    }
}
finally {
    # TAHAP 4 (DIJAMIN 100%): Matikan semua VM dulu -> kembalikan Master .mcr ASLI ke Documents\_Single X-Code AIO.mcr!
    if ($swappedPaths.Count -gt 0) {
        Log "[4/5] Mematikan semua VM dulu -> mengembalikan Master _Single X-Code AIO.mcr ASLI ($origSize B)..."
        $stp2 = Stop-VmsAllSafe -VmrunExe $vmrun -VmxList $vms
        Log "      [OK] Shutdown tahap 2: $($stp2.Ok)/$($vms.Count) mati (gagal=$($stp2.Fail))"

        # Hitung status fix semua VM dulu sebelum memutuskan arsip vs hardlink pada path nyasar
        $fixLogsNow = @(Get-ChildItem -LiteralPath $fixLogsDir -Filter "fixpath_*.log" -EA SilentlyContinue | Where-Object { $_.LastWriteTime -ge $waitStart })
        $vmsWithFixNow = 0
        foreach ($fl in $fixLogsNow) {
            try {
                $t = [System.IO.File]::ReadAllText($fl.FullName, [System.Text.Encoding]::Default)
                if ($t -match 'fixed=(\d+)' -and [int]$Matches[1] -ge 1) { $vmsWithFixNow++ }
            } catch {}
        }
        $allVmsConfirmedFixed = ($fixLogsNow.Count -ge $vms.Count -and $vmsWithFixNow -ge $vms.Count)

        $restoreSrc = if (Test-IsRealGbMacro $bakMacro) { $bakMacro } elseif (Test-IsRealGbMacro $vaultMacro) { $vaultMacro } else { "" }
        if ($restoreSrc) {
            $okMain = Replace-FileSafe $restoreSrc $realMacro
            if ($okMain -and (Test-IsRealGbMacro $realMacro)) {
                Safe-DeleteFile $bakMacro
                Log "      [OK] Master .mcr ASLI kembali 100% utuh di $realMacro ($((Get-Item -LiteralPath $realMacro).Length) B)!"
            } else {
                Log "      [ERROR] Gagal mengembalikan $realMacro! Cek Vault: $vaultMacro"
            }

            foreach ($wm in $wrongMacros) {
                $isActiveSource = $wm.Equals($masterSourcePath, [System.StringComparison]::OrdinalIgnoreCase) -or ($wm -match '(?i)\\MACRO\\_Single\s+X-Code')
                if ($isActiveSource -and $ArchiveWrongMacroIfAllFixed -and $allVmsConfirmedFixed) {
                    $archPath = Join-Path $hostDir "_Single X-Code AIO.mcr.ARCHIVED_FROM_MACRO"
                    if ($wrongBackups.ContainsKey($wm) -and (Test-Path -LiteralPath $wrongBackups[$wm])) {
                        [System.IO.File]::Copy($wrongBackups[$wm], $archPath, $true)
                    } else {
                        [System.IO.File]::Copy($realMacro, $archPath, $true)
                    }
                    Safe-DeleteFile $wm
                    Log "      [ARCHIVED CLEAN] $wm dipindah ke arsip $archPath (100% $vmsWithFixNow/$($vms.Count) VM sudah pindah ke $targetGuestMcr!)"
                } elseif (-not $isActiveSource -and $wrongBackups.ContainsKey($wm) -and (Test-IsRealGbMacro $wrongBackups[$wm]) -and $allVmsConfirmedFixed) {
                    # File arsip di folder lain (mis. FILE GB LENGKAP DISINI) dikembalikan ke versi aslinya sendiri!
                    $null = Replace-FileSafe $wrongBackups[$wm] $wm
                    Log "      [RESTORED ORIGINAL] $wm dikembalikan ke file aslinya ($((Get-Item -LiteralPath $wm).Length) B)"
                } else {
                    # Fallback aman: NTFS Hardlink ke $realMacro (atau copy asli) agar TIDAK PERNAH berisi stub installer & selalu sinkron!
                    try {
                        if (Test-Path -LiteralPath $wm) { [System.IO.File]::Delete($wm) }
                        $hlOut = & cmd.exe /c "mklink /H `"$wm`" `"$realMacro`"" 2>&1
                        if ($LASTEXITCODE -eq 0 -and (Test-IsRealGbMacro $wm)) {
                            Log "      [HARDLINK OK] $wm -> terikat langsung ke $realMacro"
                        } else {
                            $null = Replace-FileSafe $realMacro $wm
                            Log "      [SYNC COPY OK] $wm -> disalin dari Master .mcr asli"
                        }
                    } catch {
                        $null = Replace-FileSafe $realMacro $wm
                    }
                }
            }
        }
        # Bersihkan file temp bak_wrong_mcr_*.mcr
        foreach ($bk in $wrongBackups.Values) { Safe-DeleteFile $bk }
    }
}

# Cetak hasil audit fix Startup dari fixpath_*.log
$fixLogs = @(Get-ChildItem -LiteralPath $fixLogsDir -Filter "fixpath_*.log" -EA SilentlyContinue | Where-Object { $_.LastWriteTime -ge $waitStart } | Sort-Object Name)
$totalFixedFiles = 0
$vmsFixedCount = 0
Log "=== LAPORAN AUDIT FIX STARTUP DALAM VM ($($fixLogs.Count)/$($vms.Count) VM melapor) ==="
foreach ($fl in $fixLogs) {
    $txt = [System.IO.File]::ReadAllText($fl.FullName, [System.Text.Encoding]::Default)
    if ($txt -match 'fixed=(\d+)') {
        $n = [int]$Matches[1]
        $totalFixedFiles += $n
        if ($n -ge 1) { $vmsFixedCount++ }
    }
}
Log "VM terperbaiki: $vmsFixedCount/$($fixLogs.Count) | Total item Startup/Desktop/Registry diperbaiki: $totalFixedFiles item"
if ($fixLogs.Count -gt 0) {
    Log "--- Sampel Detail VM #1 ($($fixLogs[0].Name)) ---"
    foreach ($ln in (Get-Content -LiteralPath $fixLogs[0].FullName -EA SilentlyContinue)) {
        Log ("  " + $ln)
    }
}

if (-not (Test-IsRealGbMacro $realMacro)) {
    Log "[STOP AMAN] Master .mcr utama belum utuh -> batalkan start tahap akhir!"
    exit 1
}

# TAHAP 5: Nyalakan kembali seluruh VM bertahap Anti-SSD (9 VM / gelombang, jeda 30s) SEBELUM membuka GUI Workstation, lalu tata GUI via -FixViewOnly!
Log "[5/5] Menyalakan $($vms.Count) VM bertahap (9 VM/gelombang, Anti-SSD) untuk jalan GB normal..."
$r2 = Start-VmsStaged -VmrunExe $vmrun -VmxList $vms -WaveSize 9 -WaveDelaySec 30 -StaggerMs 2200

# Tata GUI Workstation SOP v9.2 (-FixViewOnly, 0% restart VM, hard timeout 140s) setelah semua VM menyala!
$localSop = Join-Path $hostDir "OPEN_VM_V85.ps1"
$tmpSop = Join-Path ([System.IO.Path]::GetFullPath($env:TEMP)) "OPEN_VM_V92_FIXPATH.ps1"
$sopToRun = ""
try {
    if (Test-Path -LiteralPath $localSop) {
        $sopToRun = $localSop
    } else {
        $wc = New-Object System.Net.WebClient
        $wc.DownloadFile($OpenVmV8Url, $tmpSop)
        $wc.Dispose()
        $sopToRun = $tmpSop
    }
    $psiSop = New-Object System.Diagnostics.ProcessStartInfo
    $psiSop.FileName = "powershell.exe"
    $psiSop.Arguments = "-NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$sopToRun`" -FixViewOnly -NoPrompt"
    $psiSop.UseShellExecute = $false; $psiSop.CreateNoWindow = $true
    $psiSop.RedirectStandardOutput = $true; $psiSop.RedirectStandardError = $true
    $pSop = [System.Diagnostics.Process]::Start($psiSop)
    $null = $pSop.StandardOutput.ReadToEndAsync(); $null = $pSop.StandardError.ReadToEndAsync()
    $exSop = $pSop.WaitForExit(140000)
    if (-not $exSop) { try { $pSop.Kill() } catch {} }
    Log "      [WORKSTATION SOP v9.2 -FixViewOnly] Selesai (Exited=$exSop | Script=$(Split-Path -Leaf $sopToRun))"
    try { $pSop.Dispose() } catch {}
} catch {}
Safe-DeleteFile $tmpSop

# LIVE POST-BOOT VERIFICATION (sekarang LimitBlankPasswordUse=0 sudah aktif -> audit semua VM via vmrun!)
Log "[VERIFY] Menunggu 20s agar semua VM selesai login Windows & start Jitbit + VMQueueAgent..."
Start-Sleep -Seconds 20
$sortedVerify = @($vms | Sort-Object { Get-VmxSortOrder $_ }, { $_ })
$vAgentOk = 0; $vMacroOk = 0; $vPathStdOk = 0; $vPathWrong = 0; $vGuestFail = 0
$sampleCmds = New-Object 'System.Collections.Generic.List[string]'
$missingMacroVms = New-Object 'System.Collections.Generic.List[string]'
$missingAgentVms = New-Object 'System.Collections.Generic.List[string]'

foreach ($vp in $sortedVerify) {
    $nm = [System.IO.Path]::GetFileNameWithoutExtension($vp)
    $psiV = New-Object System.Diagnostics.ProcessStartInfo
    $psiV.FileName = $vmrun
    $psiV.Arguments = "-T ws -gu Administrator -gp `"`" listProcessesInGuest `"$vp`""
    $psiV.UseShellExecute = $false; $psiV.CreateNoWindow = $true
    $psiV.RedirectStandardOutput = $true; $psiV.RedirectStandardError = $true
    $pV = [System.Diagnostics.Process]::Start($psiV)
    $tOV = $pV.StandardOutput.ReadToEndAsync(); $tEV = $pV.StandardError.ReadToEndAsync()
    $exV = $pV.WaitForExit(8000)
    if (-not $exV) { try { $pV.Kill() } catch {} }
    $outV = if ($exV) { try { ($tOV.GetAwaiter().GetResult() + "`n" + $tEV.GetAwaiter().GetResult()).Trim() } catch { "" } } else { "TIMEOUT" }
    $ecV = if ($exV) { $pV.ExitCode } else { -99 }
    try { $pV.Dispose() } catch {}

    if ($ecV -ne 0 -or $outV -match 'Error:') {
        $vGuestFail++
        continue
    }
    $linesV = $outV -split "`r?`n"
    $hasAgent = $false; $hasMacro = $false; $macroLine = ""
    foreach ($lv in $linesV) {
        if ($lv -match 'VMQueueAgent\.exe') { $hasAgent = $true }
        if ($lv -match 'MacroRecorder\.exe') { $hasMacro = $true; $macroLine = $lv.Trim() }
    }
    if ($hasAgent) { $vAgentOk++ } else { $missingAgentVms.Add($nm) }
    if ($hasMacro) {
        $vMacroOk++
        if ($macroLine -match '(?i)\\MACRO\\|FILE GB|Copy isi folder') { $vPathWrong++ }
        elseif ($macroLine -match '(?i)Documents\\_Single X-Code AIO\.mcr') { $vPathStdOk++ }
        if ($sampleCmds.Count -lt 5) { $sampleCmds.Add("  $nm => $macroLine") }
    } else {
        $missingMacroVms.Add($nm)
    }
}

$finalPongs = @(Get-ChildItem -LiteralPath $pongsDir -Filter "*.pong" -EA SilentlyContinue | Where-Object { $_.LastWriteTime -ge $waitStart }).Count
$remBatch = @(Get-ChildItem -LiteralPath (Join-Path $rootDir "queue\batch_cmds") -Filter "*.batch" -EA SilentlyContinue).Count
Log "=== VERIFIKASI LIVE PASCA-BOOT ==="
Log "  GuestProbeOK=$($vms.Count - $vGuestFail)/$($vms.Count) (fail=$vGuestFail)"
Log "  VMQueueAgent Hidup=$vAgentOk/$($vms.Count) | Fresh Pongs=$finalPongs/$($vms.Count)"
Log "  MacroRecorder Hidup=$vMacroOk/$($vms.Count) | PathStandarOK=$vPathStdOk | PathMasihSalah=$vPathWrong"
foreach ($sc in $sampleCmds) { Log $sc }
if ($missingAgentVms.Count -gt 0) { Log "  [WARN] Belum terlihat VMQueueAgent: $($missingAgentVms -join ', ')" }
if ($missingMacroVms.Count -gt 0) { Log "  [WARN] Belum terlihat MacroRecorder: $($missingMacroVms -join ', ')" }
Log "  Status file MACRO\_Single X-Code AIO.mcr ada? $(Test-Path -LiteralPath (Join-Path $docsDir 'MACRO\_Single X-Code AIO.mcr'))"
Log "  Status file Documents\_Single X-Code AIO.mcr ada? $(Test-Path -LiteralPath $realMacro) ($((Get-Item -LiteralPath $realMacro).Length) B)"
Log "========================================================================"
Log "  [SELESAI!] VM Menyala=$($r2.Ok)/$($vms.Count) | FixStartup=$($fixLogs.Count)/$($vms.Count) ($totalFixedFiles item) | VMQueueAktif=$finalPongs/$($vms.Count) | SisaBatch=$remBatch"
Log "  Master .mcr: $realMacro ($origSize B) 100% UTUH!"
Log "========================================================================"
exit 0
