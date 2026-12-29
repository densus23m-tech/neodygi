param(
    [Parameter(Mandatory = $true)]
    [string]$JobUrl
)

$ErrorActionPreference = "Stop"

try {
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
} catch {}

$utf8NoBom = New-Object System.Text.UTF8Encoding($false)

function Get-FileSha256Lower([string]$path) {
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $fs = [System.IO.File]::OpenRead($path)
        try {
            $hash = $sha.ComputeHash($fs)
            return ([BitConverter]::ToString($hash) -replace "-", "").ToLowerInvariant()
        } finally { $fs.Close() }
    } finally { $sha.Dispose() }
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
            Start-Sleep -Milliseconds 800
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

function Parse-VmxMeta([string]$vmxPath, [bool]$isRunning) {
    $base = [System.IO.Path]::GetFileNameWithoutExtension($vmxPath)
    $disp = $base
    $mac = ""
    try {
        if (Test-Path -LiteralPath $vmxPath) {
            foreach ($line in [System.IO.File]::ReadAllLines($vmxPath)) {
                if ($line -match '^\s*displayName\s*=\s*"([^"]+)"') {
                    $disp = $Matches[1].Trim()
                } elseif (-not $mac -and $line -match '^\s*ethernet0\.(?:generatedAddress|address)\s*=\s*"([0-9A-Fa-f:\-]{12,17})"') {
                    $mac = ($Matches[1] -replace '[:\-]', '').ToUpperInvariant()
                }
            }
        }
    } catch {}

    $vmNum = 0
    if ($base -match '(\d+)') {
        $vmNum = [int]$Matches[1]
    } elseif ($disp -match '(\d+)') {
        $vmNum = [int]$Matches[1]
    }

    return [PSCustomObject]@{
        VmxPath     = $vmxPath
        BaseName    = $base
        DisplayName = $disp
        VmNum       = $vmNum
        Mac         = $mac
        IsRunning   = $isRunning
        CodeFile    = ""
        SnapRoom    = ""
    }
}

function Test-IsTbVm([object]$v) {
    if ($v.CodeFile -match '\bTB\d*\b') { return $true }
    if ($v.CodeFile -match '\bJOB\b') { return $false }
    if ($v.DisplayName -match '(^|[\s\-_|])TB\d*($|[\s\-_|])') { return $true }
    if ($v.VmNum -gt 0 -and ($v.VmNum % 9 -eq 0)) { return $true }
    return $false
}

function Is-CandidateCodeName([string]$name) {
    if ([string]::IsNullOrWhiteSpace($name)) { return $false }
    $up = $name.Trim().ToUpperInvariant()
    if ($up.StartsWith("$") -or $up.StartsWith(".") -or $up -in @("WINDOWS","USERS","PROGRAM FILES","PROGRAM FILES (X86)","PROGRAMDATA","ID","SSC","ZEPETTO","PERFLOGS","DOCUMENTS AND SETTINGS","RECOVERY","SYSTEM VOLUME INFORMATION")) {
        return $false
    }
    $ext = [System.IO.Path]::GetExtension($name).ToLowerInvariant()
    if ($ext -in @(".sys",".dll",".exe",".ini",".log",".bat",".vbs",".msi",".bin",".tmp")) { return $false }
    return ($up -match 'JOB|TB|LIMIT|BUNDIR|GLASSMODE|TRAINING|PUBLIC|PUBLIK|BEGINNER|EXPERT|MASMED|TUTOR|ABSEN|IVOS')
}

function Peek-MissingCodesParallel {
    param([string]$VmrunExe, [object[]]$MissingVms)
    if (-not $MissingVms -or $MissingVms.Count -eq 0) { return }
    Write-Output "      [FALLBACK] Mengintip paralel $($MissingVms.Count) VM yang belum punya snapshot..."
    for ($i = 0; $i -lt $MissingVms.Count; $i += 6) {
        $endIdx = [Math]::Min($i + 5, $MissingVms.Count - 1)
        $batch = @($MissingVms[$i..$endIdx])
        $procs = @()
        foreach ($v in $batch) {
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = $VmrunExe
            $psi.Arguments = "-T ws -gu Administrator -gp `"`" listDirectoryInGuest `"$($v.VmxPath)`" `"C:\\`""
            $psi.UseShellExecute = $false
            $psi.CreateNoWindow = $true
            $psi.RedirectStandardOutput = $true
            $psi.RedirectStandardError = $true
            $p = [System.Diagnostics.Process]::Start($psi)
            $procs += [PSCustomObject]@{ Proc = $p; Vm = $v }
        }
        foreach ($it in $procs) {
            $it.Proc.WaitForExit(10000) | Out-Null
            if (-not $it.Proc.HasExited) { try { $it.Proc.Kill() } catch {} }
            $out = ""
            try { $out = $it.Proc.StandardOutput.ReadToEnd() } catch {}
            if ($out -and $out -notmatch 'Error:') {
                foreach ($raw in ($out -split "\r?\n")) {
                    $t = $raw.Trim()
                    if ($t -and -not $t.StartsWith("Directory list:") -and (Is-CandidateCodeName $t)) {
                        $it.Vm.CodeFile = $t
                        break
                    }
                }
            }
        }
    }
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
    param([string[]]$VmxList, [string[]]$CodeHints = @(), [string]$PongsDir = "")
    $isMasmed = $false
    foreach ($c in $CodeHints) {
        if ($c -match '(?i)\bmasmed\b') { $isMasmed = $true; break }
    }
    if (-not $isMasmed) {
        foreach ($vp in $VmxList) {
            if ($vp -match '(?i)masmed') { $isMasmed = $true; break }
        }
    }
    if (-not $isMasmed -and $PongsDir -and (Test-Path -LiteralPath $PongsDir)) {
        foreach ($pf in @(Get-ChildItem -LiteralPath $PongsDir -Filter "*.pong" -EA SilentlyContinue | Select-Object -First 12)) {
            try {
                $txt = [System.IO.File]::ReadAllText($pf.FullName)
                if ($txt -match '(?i)\bmasmed\b') { $isMasmed = $true; break }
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

function Apply-DirectKodeCleanupParallel {
    param([string]$VmrunExe, [object[]]$Items)
    $ok = 0; $fail = 0
    if (-not $Items -or $Items.Count -eq 0) { return [PSCustomObject]@{ Ok = 0; Fail = 0 } }
    $tmpRoot = Join-Path ([System.IO.Path]::GetFullPath($env:TEMP)) ("pb_fast_kode_" + (Get-Date -Format "yyyyMMdd_HHmmss"))
    New-Item -ItemType Directory -Path $tmpRoot -Force | Out-Null
    $hostVbs = Join-Path $tmpRoot "pb_apply_kode.vbs"
    $vbsSrc = @'
On Error Resume Next
Dim fso, rx, args, kodeName, rootFld, f, nm, lowNm, ext, skip, tsOut
Set fso = CreateObject("Scripting.FileSystemObject")
Set args = WScript.Arguments
kodeName = ""
If args.Count >= 1 Then kodeName = Trim(args(0))
If kodeName = "" Then WScript.Quit 2

kodeName = Replace(kodeName, "/", " ")
kodeName = Replace(kodeName, "\", " ")
kodeName = Replace(kodeName, ":", " ")
kodeName = Replace(kodeName, "*", " ")
kodeName = Replace(kodeName, "?", " ")
kodeName = Replace(kodeName, """", "")
kodeName = Replace(kodeName, "<", " ")
kodeName = Replace(kodeName, ">", " ")
kodeName = Replace(kodeName, "|", " ")
Do While InStr(kodeName, "  ") > 0
  kodeName = Replace(kodeName, "  ", " ")
Loop
kodeName = Trim(kodeName)

Set rx = New RegExp
rx.IgnoreCase = True
rx.Pattern = "(^|\s)(bundir|masmed|absen[0-9]*|playtime|ffa2?|tutor|bpr|ivos|gb|job|tb[0-9]*|public|publik|training|beginner|clan|vip|expert|glass|lbp|kode|code)(\s|$)|\bpw[0-9]{2,}\b|\bjp[0-9]+\b|\b(uxp|upn|joinn|dly[0-9]+|32r|mx[0-9]+|scb|inv|ops)\b"

Dim delList(), delCnt, di
delCnt = 0
Set rootFld = fso.GetFolder("C:\")
For Each f In rootFld.Files
  skip = False
  If (f.Attributes And 6) <> 0 Then skip = True
  nm = f.Name : lowNm = LCase(nm) : ext = LCase(fso.GetExtensionName(nm))
  If f.Size > 65536 Then skip = True
  If lowNm = "bootmgr" Or lowNm = "bootnxt" Or lowNm = "bootsect.bak" Or lowNm = "pagefile.sys" Or lowNm = "hiberfil.sys" Or lowNm = "swapfile.sys" Or lowNm = "ntldr" Or lowNm = "idpw.txt" Or lowNm = "autoexec.bat" Or lowNm = "config.sys" Or lowNm = "io.sys" Or lowNm = "msdos.sys" Then skip = True
  If ext = "exe" Or ext = "dll" Or ext = "sys" Or ext = "bat" Or ext = "cmd" Or ext = "ps1" Or ext = "vbs" Or ext = "lnk" Or ext = "ini" Or ext = "cfg" Or ext = "mcr" Or ext = "log" Or ext = "zip" Or ext = "rar" Or ext = "7z" Or ext = "bak" Or ext = "dat" Or ext = "bin" Or ext = "tmp" Or ext = "msi" Then skip = True
  If Not skip Then
    If rx.Test(nm) Or ext = "" Then
      ReDim Preserve delList(delCnt)
      delList(delCnt) = f.Path
      delCnt = delCnt + 1
    End If
  End If
Next

For di = 0 To delCnt - 1
  If fso.FileExists(delList(di)) Then
    Set f = fso.GetFile(delList(di))
    If (f.Attributes And 1) <> 0 Then f.Attributes = f.Attributes - 1
    fso.DeleteFile delList(di), True
  End If
Next

Set tsOut = fso.CreateTextFile("C:\" & kodeName, True)
tsOut.WriteLine kodeName
tsOut.Close
'@
    [System.IO.File]::WriteAllText($hostVbs, $vbsSrc, [System.Text.Encoding]::Default)

    try {
        for ($i = 0; $i -lt $Items.Count; $i += 6) {
            $endIdx = [Math]::Min($i + 5, $Items.Count - 1)
            $chunk = @($Items[$i..$endIdx])
            $cJobs = @()
            foreach ($it in $chunk) {
                $psi = New-Object System.Diagnostics.ProcessStartInfo
                $psi.FileName = $VmrunExe
                $psi.Arguments = "-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$($it.VmxPath)`" `"$hostVbs`" `"C:\Windows\Temp\_pb_apply_kode.vbs`""
                $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
                $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
                $pr = [System.Diagnostics.Process]::Start($psi)
                $cJobs += [PSCustomObject]@{ Item = $it; Proc = $pr; Out = $pr.StandardOutput.ReadToEndAsync(); Err = $pr.StandardError.ReadToEndAsync() }
            }
            $copied = @()
            foreach ($cj in $cJobs) {
                $ex = $cj.Proc.WaitForExit(14000)
                if (-not $ex) { try { $cj.Proc.Kill() } catch {} }
                $ec = if ($ex) { $cj.Proc.ExitCode } else { -99 }
                try { $cj.Proc.Dispose() } catch {}
                if ($ec -eq 0) { $copied += $cj.Item } else { $fail++ }
            }

            $rJobs = @()
            foreach ($it in $copied) {
                $psi = New-Object System.Diagnostics.ProcessStartInfo
                $psi.FileName = $VmrunExe
                $psi.Arguments = "-T ws -gu Administrator -gp `"`" runProgramInGuest `"$($it.VmxPath)`" `"C:\Windows\System32\cscript.exe`" //nologo `"C:\Windows\Temp\_pb_apply_kode.vbs`" `"$($it.NewCode)`""
                $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
                $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
                $pr = [System.Diagnostics.Process]::Start($psi)
                $rJobs += [PSCustomObject]@{ Item = $it; Proc = $pr; Out = $pr.StandardOutput.ReadToEndAsync(); Err = $pr.StandardError.ReadToEndAsync() }
            }
            foreach ($rj in $rJobs) {
                $ex = $rj.Proc.WaitForExit(14000)
                if (-not $ex) { try { $rj.Proc.Kill() } catch {} }
                $ec = if ($ex) { $rj.Proc.ExitCode } else { -99 }
                try { $rj.Proc.Dispose() } catch {}
                if ($ec -eq 0) {
                    $ok++
                    # Jika mode murni GANTI_KODE (tanpa ganti ID), kode C:\ sudah 100% beres -> hapus .batch agar tidak nunggu VMQueueAgent!
                    if (-not $rj.Item.NeedBatchForId -and $rj.Item.BatchPath) {
                        try { if ([System.IO.File]::Exists($rj.Item.BatchPath)) { [System.IO.File]::Delete($rj.Item.BatchPath) } } catch {}
                    }
                } else {
                    $fail++
                }
            }
        }
    } finally {
        try { if ([System.IO.Directory]::Exists($tmpRoot)) { [System.IO.Directory]::Delete($tmpRoot, $true) } } catch {}
    }
    return [PSCustomObject]@{ Ok = $ok; Fail = $fail }
}

function Stop-VmsAllSafe {
    param([string]$VmrunExe, [string[]]$VmxList)
    $ok = 0; $fail = 0
    if ($VmxList.Count -eq 0) { return [PSCustomObject]@{ Ok = 0; Fail = 0 } }
    [Console]::WriteLine("      [ANTI-SSD 1/2] Mematikan semua $($VmxList.Count) VM target terlebih dahulu agar beban SSD & RAM turun ke 0%...")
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
            $procs += [PSCustomObject]@{ Proc = $p; Out = $p.StandardOutput.ReadToEndAsync(); Err = $p.StandardError.ReadToEndAsync(); Vmx = $vmx; Name = [System.IO.Path]::GetFileNameWithoutExtension($vmx) }
        }
        foreach ($item in $procs) {
            $ex = $item.Proc.WaitForExit(16000)
            if (-not $ex) { try { $item.Proc.Kill() } catch {} }
            $out = ""
            if ($ex) { try { $out = (($item.Out.GetAwaiter().GetResult()) + " " + ($item.Err.GetAwaiter().GetResult())).Trim() } catch {} }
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
    # Tunggu sebentar sampai proses vmware-vmx target benar-benar keluar & SSD reda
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
    param(
        [string]$VmrunExe,
        [string[]]$VmxList,
        [int]$WaveSize = 9,
        [int]$WaveDelaySec = 35,
        [int]$StaggerMs = 2500,
        [string]$ModeLabel = "NORMAL (1 Room = 9 VM/gelombang)",
        [int]$StartTimeoutMs = 120000
    )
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
                if ($cl -and $cl.IndexOf($norm, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) {
                    Stop-Process -Id $zp.ProcessId -Force -EA SilentlyContinue
                }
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
                if (($ec -eq 0 -and $out -notmatch 'Error:') -or $out -match 'already running|is powered on') {
                    $started = $true; break
                }
                Start-Sleep -Milliseconds 1500
                if ((Test-VmxIsAlive $vmx) -and (& $testLogFresh $vmx $attemptStart)) { $started = $true; break }
                if ((-not $ex) -and (Test-VmxIsAlive $vmx) -and (-not (& $testLogFresh $vmx $attemptStart))) {
                    & $killZombieVmx $vmx
                    Start-Sleep -Milliseconds 2000
                    $out = "$out (zombie vmx tanpa vmware.log dibersihkan)"
                }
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
            [Console]::WriteLine("      [JEDA ANTI-SSD] Menunggu ${WaveDelaySec} detik agar Gelombang $waveNum selesai boot & SSD tetap ringan...")
            for ($rem = $WaveDelaySec; $rem -gt 0; $rem -= 10) {
                $step = [Math]::Min(10, $rem)
                Start-Sleep -Seconds $step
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

    # Post-Start Verification Sweep (25s + cek vmware.log aktif: tangkap VM zombie VMHS KeyLocator yang mati 60s kemudian!)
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

function Apply-McrUpdateIfRequested {
    param([object]$mcrInfo, [string]$docsDir, [string]$botRoot)
    if (-not $mcrInfo -or -not $mcrInfo.mcrUrl) { return }
    $clanName = [string]$mcrInfo.clanName
    if ([string]::IsNullOrWhiteSpace($clanName)) { throw "Nama Clan kosong untuk update Master Script .mcr!" }
    if ($clanName -match '[\r\n]') { throw "Nama Clan tidak boleh mengandung newline." }

    $ts = Get-Date -Format "yyyyMMdd_HHmmss"
    $tmpRaw = Join-Path $env:TEMP "pb_fast_mcr_raw_$ts.mcr"
    $tmpPat = Join-Path $env:TEMP "pb_fast_mcr_pat_$ts.mcr"
    try {
        Write-Output "[1/5] Update Master Script _Single X-Code AIO.mcr (Clan='$clanName')..."
        $wc = New-Object System.Net.WebClient
        try { $wc.DownloadFile([string]$mcrInfo.mcrUrl, $tmpRaw) } finally { $wc.Dispose() }
        $fiRaw = Get-Item -LiteralPath $tmpRaw
        if ($fiRaw.Length -lt 50000) { throw "File master .mcr terlalu kecil ($($fiRaw.Length) B)." }
        $actSha = Get-FileSha256Lower $tmpRaw
        if ($mcrInfo.expectedSha256 -and $actSha -ne ([string]$mcrInfo.expectedSha256).Trim().ToLowerInvariant()) {
            throw "SHA256 Master .mcr tidak cocok! Actual=$actSha"
        }

        $rawText = [System.IO.File]::ReadAllText($tmpRaw, [System.Text.Encoding]::UTF8)
        $nl = if ($rawText.Contains("`r`n")) { "`r`n" } else { "`n" }
        $lines = $rawText -split "\r?\n"
        $revisiLine = if ($lines.Count -gt 0) { $lines[0].Trim() } else { "-" }
        $replaced = $false
        for ($idx = 0; $idx -lt ($lines.Count - 1); $idx++) {
            if ($lines[$idx] -match '^\s*LABEL\s*:\s*7_ofcLn\s*$') {
                for ($j = $idx + 1; $j -le [Math]::Min($idx + 3, $lines.Count - 1); $j++) {
                    if ($lines[$j] -match '^(\s*SET CLIPBOARD\s*:\s*)(.*?)(\s*:\s*0\s*:\s*)$') {
                        $lines[$j] = $Matches[1] + $clanName.Trim() + $Matches[3]
                        $replaced = $true
                        break
                    }
                }
                break
            }
        }
        if (-not $replaced) { throw "Blok LABEL : 7_ofcLn tidak ditemukan pada master .mcr!" }

        [System.IO.File]::WriteAllText($tmpPat, ($lines -join $nl), $utf8NoBom)

        $hostDir   = Join-Path $botRoot "Host"
        $bakDir    = Join-Path $botRoot "Backup_MCR_Asli"
        $realMacro = Join-Path $docsDir "_Single X-Code AIO.mcr"
        $bakMacro  = Join-Path $bakDir "_Single X-Code AIO.mcr"
        $vaultMcr  = Join-Path $hostDir "_Single X-Code AIO.mcr.ORIGINAL_SAFE"
        $instBak   = Join-Path $docsDir "_Single X-Code AIO.mcr.BACKUP_INSTALL"

        if (-not (Test-Path -LiteralPath $bakDir)) { New-Item -ItemType Directory -Path $bakDir -Force | Out-Null }
        if (Test-Path -LiteralPath $realMacro) {
            if ((Get-Item -LiteralPath $realMacro).Length -ge 20000) {
                Copy-WithRetry $realMacro (Join-Path $bakDir "_Single X-Code AIO.mcr.prev_$ts")
                Get-ChildItem -LiteralPath $bakDir -Filter "_Single X-Code AIO.mcr.prev_*" -EA SilentlyContinue |
                    Sort-Object LastWriteTime -Descending | Select-Object -Skip 3 |
                    ForEach-Object { try { Remove-Item -LiteralPath $_.FullName -Force -EA SilentlyContinue } catch {} }
            }
        }
        Copy-WithRetry $tmpPat $realMacro
        Copy-WithRetry $tmpPat $bakMacro
        if (Test-Path -LiteralPath $hostDir) { Copy-WithRetry $tmpPat $vaultMcr }
        if (Test-Path -LiteralPath $instBak) { Copy-WithRetry $tmpPat $instBak }

        $verifyLen = (Get-Item -LiteralPath $realMacro).Length
        Write-Output "      [OK] Master MCR terpasang ($revisiLine | Clan='$clanName' | $verifyLen bytes)"
    } finally {
        try { if (Test-Path -LiteralPath $tmpRaw) { Remove-Item -LiteralPath $tmpRaw -Force -EA SilentlyContinue } } catch {}
        try { if (Test-Path -LiteralPath $tmpPat) { Remove-Item -LiteralPath $tmpPat -Force -EA SilentlyContinue } } catch {}
    }
}

$swAll = [System.Diagnostics.Stopwatch]::StartNew()
try {
    Write-Output "================================================================"
    Write-Output " JALUR KILAT LIVE HUB — FAST APPLY KODE / IDPW / MASTER MCR"
    Write-Output "================================================================"

    $wcJob = New-Object System.Net.WebClient
    $wcJob.Encoding = [System.Text.Encoding]::UTF8
    try {
        $jobJson = $wcJob.DownloadString($JobUrl)
    } finally { $wcJob.Dispose() }
    $job = $jobJson | ConvertFrom-Json

    $cmdId   = if ($job.cmdId) { [string]$job.cmdId } else { "HF_" + (Get-Date -Format "yyyyMMddHHmmss") }
    $docsDir = [Environment]::GetFolderPath("MyDocuments")
    $botRoot = Join-Path $docsDir "VMwareBot"
    $qDir    = Join-Path $botRoot "queue"
    $snapDir = Join-Path $qDir "snapshots"
    $batchDir = Join-Path $qDir "batch_cmds"
    if (-not (Test-Path -LiteralPath $batchDir)) { New-Item -ItemType Directory -Path $batchDir -Force | Out-Null }

    # 1. Cek rencana update Master Script .mcr + Clan (dieksekusi tepat setelah semua VM mati -> 0% HGFS lock!)
    if ($job.mcrUpdate) {
        Write-Output "[1/5] Update Master Script .mcr + Clan dijadwalkan tepat setelah VM target dimatikan (0% file lock!)."
    } else {
        Write-Output "[1/5] Master Script .mcr tidak diubah (mode ganti kode/ID saja)."
    }

    # 2. Bangun katalog VM + baca snapshots lokal (< 0.5 detik, ZERO 162x vmrun!)
    Write-Output "[2/5] Memetakan VM & Room dari snapshot lokal Host..."
    $vmrun = Resolve-Vmrun
    if (-not $vmrun) { throw "vmrun.exe tidak ditemukan di PC ini!" }

    $runningSet = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    $allVmxList = New-Object 'System.Collections.Generic.List[string]'
    $seenVmx    = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)

    $listOut = & $vmrun -T ws list 2>&1
    foreach ($l in $listOut) {
        $t = ($l.ToString()).Trim()
        if ($t -match '\.vmx$') {
            $full = try { [System.IO.Path]::GetFullPath($t) } catch { $t }
            $runningSet.Add($full) | Out-Null
            if ($seenVmx.Add($full)) { $allVmxList.Add($full) }
        }
    }

    # Tambah VM dari inventory.vmls jika ada yang mati (agar bisa auto-start bila perlu; aman jika $env:APPDATA kosong)
    $appDataDir = $env:APPDATA
    if ([string]::IsNullOrWhiteSpace($appDataDir)) {
        try { $appDataDir = [Environment]::GetFolderPath("ApplicationData") } catch {}
    }
    if ([string]::IsNullOrWhiteSpace($appDataDir) -and $env:USERPROFILE) {
        $appDataDir = Join-Path $env:USERPROFILE "AppData\Roaming"
    }
    $invFile = if (-not [string]::IsNullOrWhiteSpace($appDataDir)) { Join-Path $appDataDir "VMware\inventory.vmls" } else { "" }
    if ($invFile -and (Test-Path -LiteralPath $invFile)) {
        foreach ($line in [System.IO.File]::ReadAllLines($invFile)) {
            if ($line -match '\.config\s*=\s*"([^"]+\.vmx)"') {
                $p = $Matches[1].Trim()
                if (Test-Path -LiteralPath $p) {
                    $full = try { [System.IO.Path]::GetFullPath($p) } catch { $p }
                    if ($seenVmx.Add($full)) { $allVmxList.Add($full) }
                }
            }
        }
    }

    $catalog = @()
    foreach ($vmx in $allVmxList) {
        $catalog += Parse-VmxMeta -vmxPath $vmx -isRunning ($runningSet.Contains($vmx))
    }

    # Baca semua snapshots lokal Host + fallback pongs terbaru per MAC (0.05 detik untuk 36 VM!)
    $snapByMac = @{}
    $snapByVm  = @{}
    if (Test-Path -LiteralPath $snapDir) {
        foreach ($sf in (Get-ChildItem -LiteralPath $snapDir -Filter "*.snap" -EA SilentlyContinue | Sort-Object LastWriteTime -Descending)) {
            try {
                $sMac = ""; $sVm = ""; $sCode = ""; $sRoom = ""
                foreach ($line in [System.IO.File]::ReadAllLines($sf.FullName, [System.Text.Encoding]::UTF8)) {
                    if ($line -eq "[Idpw]") { break }
                    $eq = $line.IndexOf('=')
                    if ($eq -le 0) { continue }
                    $k = $line.Substring(0, $eq).Trim()
                    $v = $line.Substring($eq + 1).Trim()
                    if ($k -eq "Mac") { $sMac = ($v -replace '[:\-]', '').ToUpperInvariant() }
                    elseif ($k -eq "VmName") { $sVm = $v }
                    elseif ($k -eq "CodeFile") { $sCode = $v }
                    elseif ($k -eq "Room") { $sRoom = $v }
                }
                if ($sMac -and $sCode -and -not $snapByMac.ContainsKey($sMac)) { $snapByMac[$sMac] = @{ Code = $sCode; Room = $sRoom } }
                if ($sVm -and $sCode -and -not $snapByVm.ContainsKey($sVm.ToUpperInvariant())) { $snapByVm[$sVm.ToUpperInvariant()] = @{ Code = $sCode; Room = $sRoom } }
            } catch {}
        }
    }
    $pongsDirLocal = Join-Path $qDir "pongs"
    if (Test-Path -LiteralPath $pongsDirLocal) {
        foreach ($pf in (Get-ChildItem -LiteralPath $pongsDirLocal -Filter "*.pong" -EA SilentlyContinue | Sort-Object LastWriteTime -Descending)) {
            try {
                $pMac = ""; $pVm = ""; $pCode = ""; $pRoom = ""
                foreach ($line in [System.IO.File]::ReadAllLines($pf.FullName, [System.Text.Encoding]::UTF8)) {
                    $eq = $line.IndexOf('=')
                    if ($eq -le 0) { continue }
                    $k = $line.Substring(0, $eq).Trim()
                    $v = $line.Substring($eq + 1).Trim()
                    if ($k -eq "Mac") { $pMac = ($v -replace '[:\-]', '').ToUpperInvariant() }
                    elseif ($k -eq "VmName") { $pVm = $v }
                    elseif ($k -eq "CodeFile") { $pCode = $v }
                    elseif ($k -eq "Room") { $pRoom = $v }
                }
                if ($pMac -and $pCode -and $pCode -ne "-" -and -not $snapByMac.ContainsKey($pMac)) {
                    $snapByMac[$pMac] = @{ Code = $pCode; Room = $pRoom }
                }
            } catch {}
        }
    }

    # Hitung DisplayName yang dipakai > 1 VM (misal 3x "TB" di 3 room berbeda -> JANGAN pernah fallback pakai DisplayName!)
    $catDispCounts = @{}
    foreach ($v in $catalog) {
        $dk = $v.DisplayName.ToUpperInvariant()
        $catDispCounts[$dk] = if ($catDispCounts.ContainsKey($dk)) { $catDispCounts[$dk] + 1 } else { 1 }
    }

    $missingSnapVms = @()
    foreach ($v in $catalog) {
        $isUniqueDisp = ($catDispCounts[$v.DisplayName.ToUpperInvariant()] -eq 1)
        if ($v.Mac -and $snapByMac.ContainsKey($v.Mac)) {
            $v.CodeFile = $snapByMac[$v.Mac].Code
            $v.SnapRoom = $snapByMac[$v.Mac].Room
        } elseif ($isUniqueDisp -and $snapByVm.ContainsKey($v.DisplayName.ToUpperInvariant())) {
            $v.CodeFile = $snapByVm[$v.DisplayName.ToUpperInvariant()].Code
            $v.SnapRoom = $snapByVm[$v.DisplayName.ToUpperInvariant()].Room
        } elseif ($snapByVm.ContainsKey($v.BaseName.ToUpperInvariant())) {
            $v.CodeFile = $snapByVm[$v.BaseName.ToUpperInvariant()].Code
            $v.SnapRoom = $snapByVm[$v.BaseName.ToUpperInvariant()].Room
        } elseif ($v.IsRunning) {
            $missingSnapVms += $v
        }
    }

    # Cek apakah ada room pakai tag dinamis & ada VM nyala tanpa snapshot -> peek paralel 1x saja!
    $roomsList = @($job.rooms)
    $needsDynamicMatch = $false
    foreach ($rm in $roomsList) {
        $rt = ([string]$rm.roomTarget).Trim().ToUpperInvariant()
        if ($rt -and $rt -notin @("ALL","SEMUA","*") -and $rt -notmatch '^ROOM\s*[1-4](?:\b|\s|\()') {
            $needsDynamicMatch = $true
        }
    }
    if ($needsDynamicMatch -and $missingSnapVms.Count -gt 0) {
        Peek-MissingCodesParallel -VmrunExe $vmrun -MissingVms $missingSnapVms
    }

    Write-Output "      [OK] Katalog siap: $($catalog.Count) VM ($($runningSet.Count) nyala, snapshot terbaca=$($catalog.Count - $missingSnapVms.Count)) dalam $([Math]::Round($swAll.Elapsed.TotalSeconds, 1)) dtk"

    # 3. Cocokkan tiap room & tulis file .batch ke queue\batch_cmds
    Write-Output "[3/5] Menyusun & menulis file .batch ke queue\batch_cmds..."
    $writtenFiles = @()
    $directKodeItems = New-Object 'System.Collections.Generic.List[object]'
    $targetRunningVmx = New-Object 'System.Collections.Generic.List[string]'
    $targetDeadVmx    = New-Object 'System.Collections.Generic.List[string]'
    $addedVmxSet      = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    $hasIdChange      = $false

    $jobTopology = if ($job.topology) { ([string]$job.topology).Trim().ToUpperInvariant() } else { "" }
    $stopExtraVms = if ($null -ne $job.stopExtraVms) { [bool]$job.stopExtraVms } else { $false }
    $isMasmed1v1   = ($jobTopology -eq "MASMED_1V1")
    $isClanJob8Vm  = ($jobTopology -eq "CLAN_JOB_8VM")
    $isClanTb4Vm   = ($jobTopology -eq "CLAN_TB_4VM")
    if (-not $isMasmed1v1 -and -not $isClanJob8Vm -and -not $isClanTb4Vm -and $roomsList.Count -gt 4) {
        $allMasmedHints = $true
        foreach ($rmCheck in $roomsList) {
            if (([string]$rmCheck.kodeJobBaru) -notmatch '(?i)\bmasmed\b' -and ([string]$rmCheck.kodeTbBaru) -notmatch '(?i)\bmasmed\b') {
                $allMasmedHints = $false; break
            }
        }
        if ($allMasmedHints) { $isMasmed1v1 = $true }
    }

    $sortedAllCat = @($catalog | Sort-Object { try { [int](Get-VmxSortOrder ([string]$_.VmxPath)) } catch { 9999 } }, VmNum, VmxPath)

    # Pre-build Masmed 1v1 pairing map (1 JOB + 1 TB per room, mendukung 1..16 Room!)
    $masmedRoomPairs = @{}
    if ($isMasmed1v1) {
        $namedTbsM  = @($sortedAllCat | Where-Object { Test-IsTbVm $_ })
        $namedJobsM = @($sortedAllCat | Where-Object { -not (Test-IsTbVm $_) })
        $maxRoomIdxReq = $roomsList.Count
        foreach ($rmM in $roomsList) {
            $rNumTry = 0
            if ($rmM.roomIndex -and [int]$rmM.roomIndex -ge 1) { $rNumTry = [int]$rmM.roomIndex }
            elseif (([string]$rmM.roomTarget).Trim() -match '(?i)^ROOM\s*(\d{1,2})(?:\b|\s|\()') { $rNumTry = [int]$Matches[1] }
            if ($rNumTry -gt $maxRoomIdxReq) { $maxRoomIdxReq = $rNumTry }
        }
        $usePreSeparated = ($namedTbsM.Count -ge $maxRoomIdxReq -and $namedJobsM.Count -ge $maxRoomIdxReq)
        $pairStrategy = if ($usePreSeparated) { "TERPISAH (JOB & TB eksisting)" } else { "BERPASANGAN URUT (2 VM/Room: VM ganjil=JOB, VM genap=TB)" }
        Write-Output "      [MASMED 1v1] Mode PC MASMED aktif ($($roomsList.Count) Room | 1 JOB + 1 TB/Room | Strategi: $pairStrategy | Total katalog=$($sortedAllCat.Count) VM)"
        for ($ri = 1; $ri -le $maxRoomIdxReq; $ri++) {
            $jPick = $null; $tPick = $null
            if ($usePreSeparated) {
                $jPick = $namedJobsM[$ri - 1]
                $tPick = $namedTbsM[$ri - 1]
            } else {
                $jIdx = ($ri - 1) * 2
                $tIdx = $jIdx + 1
                if ($jIdx -lt $sortedAllCat.Count) { $jPick = $sortedAllCat[$jIdx] }
                if ($tIdx -lt $sortedAllCat.Count) { $tPick = $sortedAllCat[$tIdx] }
            }
            $masmedRoomPairs[$ri] = @{ Job = $jPick; Tb = $tPick }
        }
    }
    if ($isClanJob8Vm) {
        Write-Output "      [CLAN JOB 8VM] Mode PC JOB CLAN aktif ($($roomsList.Count) Room | 8 VM/Room: VM 1-2 pakai 3R, VM 3-8 tanpa 3R | Total katalog=$($sortedAllCat.Count) VM)"
    } elseif ($isClanTb4Vm) {
        Write-Output "      [CLAN TB 4VM] Mode PC TB CLAN aktif ($($roomsList.Count) Room | 4 VM/Room: VM 1 pakai TB1 3R, VM 2-4 pakai TB2 tanpa 3R | Total katalog=$($sortedAllCat.Count) VM)"
    }

    $peekedAllOnce = $false
    $rmLoopIdx = 0
    foreach ($rm in $roomsList) {
        $rmLoopIdx++
        $rtRaw     = ([string]$rm.roomTarget).Trim()
        $rtUp      = $rtRaw.ToUpperInvariant()
        $modeAksi  = if ($rm.modeAksi) { ([string]$rm.modeAksi).Trim().ToUpperInvariant() } else { "GANTI_KODE" }
        $tipeRoom  = if ($rm.tipeRoom) { ([string]$rm.tipeRoom).Trim().ToUpperInvariant() } else { "TERNAK" }
        $sumberId  = if ($rm.sumberId) { ([string]$rm.sumberId).Trim().ToUpperInvariant() } else { "MANUAL_LIST" }
        $idPerVm   = if ($rm.idPerVm -and [int]$rm.idPerVm -ge 1) { [int]$rm.idPerVm } else { 3 }
        $kodeJob   = ([string]$rm.kodeJobBaru).Trim()
        $kodeJobSec = if ($rm.kodeJobSecondaryBaru) { ([string]$rm.kodeJobSecondaryBaru).Trim() } else { "" }
        $kodeTb    = ([string]$rm.kodeTbBaru).Trim()
        $kodeTb2   = if ($rm.kodeTb2Baru) { ([string]$rm.kodeTb2Baru).Trim() } else { "" }
        $batchId   = if ($rm.batchId) { ([string]$rm.batchId).Trim() } else { $cmdId }
        $stage     = ([string]$rm.stage).Trim()
        $refillFrm = ([string]$rm.refillFrom).Trim()
        $manAccs   = if ($rm.manualAccounts) { @($rm.manualAccounts) } else { @() }
        $tbAcc     = $rm.tbAccount

        if ($modeAksi -eq "GANTI_ID" -or $modeAksi -eq "GANTI_ID_DAN_KODE") { $hasIdChange = $true }

        # Jalur khusus GB CLAN JOB (8 VM/Room: slot 1-2 = kodeJob [3R], slot 3-8 = kodeJobSec [tanpa 3R])
        if ($isClanJob8Vm) {
            $rIdxC = $rmLoopIdx
            if ($rm.roomIndex -and [int]$rm.roomIndex -ge 1) { $rIdxC = [int]$rm.roomIndex }
            elseif ($rtUp -match '^ROOM\s*(\d{1,2})(?:\b|\s|\()') { $rIdxC = [int]$Matches[1] }
            $startOff = ($rIdxC - 1) * 8
            $sliceVms = @()
            for ($si = 0; $si -lt 8; $si++) {
                if (($startOff + $si) -lt $sortedAllCat.Count) { $sliceVms += $sortedAllCat[$startOff + $si] }
            }
            $effJob3R  = $kodeJob
            $effJobStd = if ($kodeJobSec) { $kodeJobSec } else { (($kodeJob -replace '(?i)\b3R\b', '') -replace '\s{2,}', ' ').Trim() }
            Write-Output "      [CLAN JOB] ROOM $rIdxC ($rtRaw) -> $($sliceVms.Count) VM (VM 1-2=3R | VM 3-8=Non-3R)"
            for ($vi = 0; $vi -lt $sliceVms.Count; $vi++) {
                $jv = $sliceVms[$vi]
                $vmCode = if ($vi -lt 2) { $effJob3R } else { $effJobStd }
                if ([string]::IsNullOrWhiteSpace($vmCode)) { continue }
                $sb = New-Object System.Text.StringBuilder
                [void]$sb.AppendLine("CmdId=$cmdId")
                [void]$sb.AppendLine("BatchId=$batchId")
                [void]$sb.AppendLine("RowNum=0")
                [void]$sb.AppendLine("RoomLabel=$rtRaw")
                [void]$sb.AppendLine("Role=JOB")
                [void]$sb.AppendLine("TipeRoom=$tipeRoom")
                [void]$sb.AppendLine("ModeAksi=$modeAksi")
                [void]$sb.AppendLine("SumberId=$sumberId")
                [void]$sb.AppendLine("IdPerVm=$idPerVm")
                [void]$sb.AppendLine("NewCode=$vmCode")
                [void]$sb.AppendLine("Stage=$stage")
                [void]$sb.AppendLine("RefillFrom=$refillFrm")
                [void]$sb.AppendLine("[ManualAccounts]")
                $fName = if ($jv.Mac) { "MAC_$($jv.Mac).batch" } else { "VM_$($jv.VmNum).batch" }
                $fPath = Join-Path $batchDir $fName
                [System.IO.File]::WriteAllText($fPath, $sb.ToString(), $utf8NoBom)
                $writtenFiles += [PSCustomObject]@{ Path = $fPath; Name = $jv.BaseName; Role = if ($vi -lt 2) { "JOB_3R" } else { "JOB" }; Room = $rtRaw }
                if ($jv.IsRunning) {
                    $directKodeItems.Add([PSCustomObject]@{ VmxPath = $jv.VmxPath; BaseName = $jv.BaseName; NewCode = $vmCode; BatchPath = $fPath; NeedBatchForId = $false })
                }
                if ($addedVmxSet.Add($jv.VmxPath)) {
                    if ($jv.IsRunning) { $targetRunningVmx.Add($jv.VmxPath) } else { $targetDeadVmx.Add($jv.VmxPath) }
                }
            }
            continue
        }

        # Jalur khusus GB CLAN TB (4 VM/Room: slot 1 = kodeTb [tb1 3R], slot 2-4 = kodeTb2 [tb2 tanpa 3R])
        if ($isClanTb4Vm) {
            $rIdxT = $rmLoopIdx
            if ($rm.roomIndex -and [int]$rm.roomIndex -ge 1) { $rIdxT = [int]$rm.roomIndex }
            elseif ($rtUp -match '^ROOM\s*(\d{1,2})(?:\b|\s|\()') { $rIdxT = [int]$Matches[1] }
            $startOff = ($rIdxT - 1) * 4
            $sliceVms = @()
            for ($si = 0; $si -lt 4; $si++) {
                if (($startOff + $si) -lt $sortedAllCat.Count) { $sliceVms += $sortedAllCat[$startOff + $si] }
            }
            $effTb1 = $kodeTb
            $effTb2 = if ($kodeTb2) { $kodeTb2 } else { ((($kodeTb -replace '(?i)\btb1\b', 'tb2') -replace '(?i)\b3R\b', '') -replace '\s{2,}', ' ').Trim() }
            Write-Output "      [CLAN TB] ROOM $rIdxT ($rtRaw) -> $($sliceVms.Count) VM (VM 1=TB1 3R | VM 2-4=TB2)"
            for ($vi = 0; $vi -lt $sliceVms.Count; $vi++) {
                $tv = $sliceVms[$vi]
                $vmCode = if ($vi -eq 0) { $effTb1 } else { $effTb2 }
                if ([string]::IsNullOrWhiteSpace($vmCode)) { continue }
                $sb = New-Object System.Text.StringBuilder
                [void]$sb.AppendLine("CmdId=$cmdId")
                [void]$sb.AppendLine("BatchId=$batchId")
                [void]$sb.AppendLine("RowNum=0")
                [void]$sb.AppendLine("RoomLabel=$rtRaw")
                [void]$sb.AppendLine("Role=TB")
                [void]$sb.AppendLine("TipeRoom=$tipeRoom")
                [void]$sb.AppendLine("ModeAksi=$modeAksi")
                [void]$sb.AppendLine("SumberId=MANUAL_LIST")
                [void]$sb.AppendLine("IdPerVm=1")
                [void]$sb.AppendLine("NewCode=$vmCode")
                [void]$sb.AppendLine("Stage=$stage")
                [void]$sb.AppendLine("RefillFrom=$refillFrm")
                [void]$sb.AppendLine("[ManualAccounts]")
                $fName = if ($tv.Mac) { "MAC_$($tv.Mac).batch" } else { "VM_$($tv.VmNum).batch" }
                $fPath = Join-Path $batchDir $fName
                [System.IO.File]::WriteAllText($fPath, $sb.ToString(), $utf8NoBom)
                $writtenFiles += [PSCustomObject]@{ Path = $fPath; Name = $tv.BaseName; Role = if ($vi -eq 0) { "TB1_3R" } else { "TB2" }; Room = $rtRaw }
                if ($tv.IsRunning) {
                    $directKodeItems.Add([PSCustomObject]@{ VmxPath = $tv.VmxPath; BaseName = $tv.BaseName; NewCode = $vmCode; BatchPath = $fPath; NeedBatchForId = $false })
                }
                if ($addedVmxSet.Add($tv.VmxPath)) {
                    if ($tv.IsRunning) { $targetRunningVmx.Add($tv.VmxPath) } else { $targetDeadVmx.Add($tv.VmxPath) }
                }
            }
            continue
        }

        $matchedJobs = @()
        $matchedTbs  = @()

        if ($isMasmed1v1) {
            $rIdxM = $rmLoopIdx
            if ($rm.roomIndex -and [int]$rm.roomIndex -ge 1) { $rIdxM = [int]$rm.roomIndex }
            elseif ($rtUp -match '^ROOM\s*(\d{1,2})(?:\b|\s|\()') { $rIdxM = [int]$Matches[1] }
            if ($masmedRoomPairs.ContainsKey($rIdxM)) {
                $pr = $masmedRoomPairs[$rIdxM]
                if ($pr.Job) { $matchedJobs = @($pr.Job) }
                if ($pr.Tb)  { $matchedTbs  = @($pr.Tb) }
            }
        } elseif ($rtUp -in @("ALL","SEMUA","*")) {
            foreach ($v in $catalog) {
                if (-not $v.IsRunning) { continue }
                if (Test-IsTbVm $v) { $matchedTbs += $v } else { $matchedJobs += $v }
            }
        } elseif ($rtUp -match '^ROOM\s*([1-4])(?:\b|\s|\()') {
            $rIdx = [int]$Matches[1]
            $minV = ($rIdx - 1) * 9 + 1
            $maxV = $rIdx * 9
            $unnumberedTbs = @($catalog | Where-Object { (Test-IsTbVm $_) -and ($_.VmNum -lt 1 -or $_.VmNum -gt 45) -and ($_.DisplayName -notmatch '(?i)R[1-4]S\d+') } | Sort-Object VmxPath)
            foreach ($v in $catalog) {
                $vmRoom = 0
                if ($v.DisplayName -match '(?i)\b(?:PC\d+)?R([1-4])S\d+\b') {
                    $vmRoom = [int]$Matches[1]
                } elseif ($v.VmNum -ge 1 -and $v.VmNum -le 45) {
                    $vmRoom = [int][Math]::Ceiling($v.VmNum / 9.0)
                }
                if ($vmRoom -eq $rIdx) {
                    if (Test-IsTbVm $v) { $matchedTbs += $v } else { $matchedJobs += $v }
                }
            }
            # Pasangkan VM bernama "TB" tanpa nomor (VmNum=9999) berdasarkan urutan folder/VmxPath ke Room $rIdx!
            if ($matchedTbs.Count -eq 0 -and $unnumberedTbs.Count -ge $rIdx) {
                $matchedTbs = @($unnumberedTbs[$rIdx - 1])
            }
            # Jika Room 1..4 belum punya 1 pun VM TB (mis. PC baru clone 1 kode semua spt PC BC 30),
            # otomatis promosikan slot ke-9 room tsb (VM 9 / 18 / 27 / 36) menjadi TB1 bila kodeTb diisi!
            if ($matchedTbs.Count -eq 0 -and $matchedJobs.Count -ge 2 -and (-not [string]::IsNullOrWhiteSpace($kodeTb))) {
                $slot9Vm = $matchedJobs | Where-Object { $_.VmNum -eq $maxV } | Select-Object -First 1
                if (-not $slot9Vm) {
                    $slot9Vm = ($matchedJobs | Sort-Object VmNum, BaseName | Select-Object -Last 1)
                }
                if ($slot9Vm) {
                    $matchedTbs = @($slot9Vm)
                    $matchedJobs = @($matchedJobs | Where-Object { $_.VmxPath -ne $slot9Vm.VmxPath })
                }
            }
        } else {
            $cTagLow = (($rtRaw.ToLowerInvariant() -replace '\bpw\s+([a-z0-9]+)', 'pw$1') -replace '\s+', '-')
            $cTagSp  = ($cTagLow -replace '-', ' ')
            $tSrv = ""; $tCh = ""; $tPw = ""
            if ($cTagSp -match '\b(public|publik|training|beginner|clan|vip|expert|server)\b(?:\s+(\d{1,3}))?') {
                $tSrv = $Matches[1].Replace('publik','public')
                if ($Matches[2]) { $tCh = $Matches[2].PadLeft(3, '0') }
            }
            if ($cTagSp -match '\bpw\s*([a-z0-9]+)\b') { $tPw = $Matches[1] }

            for ($attempt = 0; $attempt -lt 2; $attempt++) {
                $matchedJobs = @()
                $matchedTbs  = @()
                foreach ($v in $catalog) {
                    $codeClean = ($v.CodeFile.ToLowerInvariant() -replace '\bpw\s+([a-z0-9]+)', 'pw$1')
                    $normC = ($codeClean -replace '\s+', '-')
                    $normR = (($v.SnapRoom.ToLowerInvariant() -replace '\bpw\s+([a-z0-9]+)', 'pw$1') -replace '\s+', '-')
                    $hit = ($normC.Contains($cTagLow)) -or ($codeClean.Contains($cTagSp)) -or ($normR -eq $cTagLow) -or ($normR.Contains($cTagLow))
                    if (-not $hit -and $tSrv -and $tCh) {
                        $vSrv = ""; $vCh = ""; $vPw = ""
                        if ($codeClean -match '\b(public|publik|training|beginner|clan|vip|expert|server)\b(?:\s+(\d{1,3}))?') {
                            $vSrv = $Matches[1].Replace('publik','public')
                            if ($Matches[2]) { $vCh = $Matches[2].PadLeft(3, '0') }
                        }
                        if ($codeClean -match '\bpw\s*([a-z0-9]+)\b') { $vPw = $Matches[1] }
                        if ($vSrv -eq $tSrv -and $vCh -eq $tCh -and (-not $tPw -or $vPw -eq $tPw)) {
                            $hit = $true
                        }
                    }
                    if (-not $hit) { continue }
                    if (Test-IsTbVm $v) { $matchedTbs += $v } else { $matchedJobs += $v }
                }
                if (($matchedJobs.Count + $matchedTbs.Count) -gt 0 -or $peekedAllOnce) { break }
                # Snapshot lokal mungkin belum sinkron -> peek paralel 1x untuk seluruh VM nyala (~5 detik)!
                $peekedAllOnce = $true
                $runVms = @($catalog | Where-Object { $_.IsRunning })
                if ($runVms.Count -gt 0) {
                    Peek-MissingCodesParallel -VmrunExe $vmrun -MissingVms $runVms
                }
            }
        }

        $matchedJobs = @($matchedJobs | Sort-Object VmNum, BaseName)
        $matchedTbs  = @($matchedTbs  | Sort-Object VmNum, BaseName)
        Write-Output "      [ROOM] $rtRaw ($modeAksi) -> $($matchedJobs.Count) JOB + $($matchedTbs.Count) TB"

        # Distribusi akun manual (prioritas targetVm dulu, lalu bagi rata idPerVm)
        $usedAccIdx = New-Object 'System.Collections.Generic.HashSet[int]'
        foreach ($jv in $matchedJobs) {
            $vmAccs = @()
            if ($sumberId -eq "MANUAL_LIST" -and ($modeAksi -eq "GANTI_ID" -or $modeAksi -eq "GANTI_ID_DAN_KODE")) {
                for ($ai = 0; $ai -lt $manAccs.Count; $ai++) {
                    if ($usedAccIdx.Contains($ai)) { continue }
                    $tv = ([string]$manAccs[$ai].targetVm).Trim()
                    if ($tv -and ($tv -match '(\d+)') -and ([int]$Matches[1] -eq $jv.VmNum)) {
                        $vmAccs += $manAccs[$ai]
                        $usedAccIdx.Add($ai) | Out-Null
                    }
                }
                for ($ai = 0; $ai -lt $manAccs.Count -and $vmAccs.Count -lt $idPerVm; $ai++) {
                    if ($usedAccIdx.Contains($ai)) { continue }
                    $tv = ([string]$manAccs[$ai].targetVm).Trim()
                    if ($tv) { continue }
                    $vmAccs += $manAccs[$ai]
                    $usedAccIdx.Add($ai) | Out-Null
                }
            }

            $hasIdWork = ($modeAksi -eq "GANTI_ID" -or $modeAksi -eq "GANTI_ID_DAN_KODE") -and ($sumberId -eq "AUTO_PIPELINE" -or $vmAccs.Count -gt 0)
            $hasCdWork = ($modeAksi -eq "GANTI_KODE" -or $modeAksi -eq "GANTI_ID_DAN_KODE") -and (-not [string]::IsNullOrWhiteSpace($kodeJob))
            if (-not $hasIdWork -and -not $hasCdWork) { continue }

            $sb = New-Object System.Text.StringBuilder
            [void]$sb.AppendLine("CmdId=$cmdId")
            [void]$sb.AppendLine("BatchId=$batchId")
            [void]$sb.AppendLine("RowNum=0")
            [void]$sb.AppendLine("RoomLabel=$rtRaw")
            [void]$sb.AppendLine("Role=JOB")
            [void]$sb.AppendLine("TipeRoom=$tipeRoom")
            [void]$sb.AppendLine("ModeAksi=$modeAksi")
            [void]$sb.AppendLine("SumberId=$sumberId")
            [void]$sb.AppendLine("IdPerVm=$idPerVm")
            [void]$sb.AppendLine("NewCode=$kodeJob")
            [void]$sb.AppendLine("Stage=$stage")
            [void]$sb.AppendLine("RefillFrom=$refillFrm")
            [void]$sb.AppendLine("[ManualAccounts]")
            foreach ($ac in $vmAccs) {
                if ($ac.id) { [void]$sb.AppendLine("$($ac.id)`t$($ac.pw)") }
            }

            $fName = if ($jv.Mac) { "MAC_$($jv.Mac).batch" } else { "VM_$($jv.VmNum).batch" }
            $fPath = Join-Path $batchDir $fName
            [System.IO.File]::WriteAllText($fPath, $sb.ToString(), $utf8NoBom)
            $writtenFiles += [PSCustomObject]@{ Path = $fPath; Name = $jv.BaseName; Role = "JOB"; Room = $rtRaw }
            if ($hasCdWork -and $jv.IsRunning) {
                $directKodeItems.Add([PSCustomObject]@{ VmxPath = $jv.VmxPath; BaseName = $jv.BaseName; NewCode = $kodeJob; BatchPath = $fPath; NeedBatchForId = $hasIdWork })
            }

            if ($addedVmxSet.Add($jv.VmxPath)) {
                if ($jv.IsRunning) { $targetRunningVmx.Add($jv.VmxPath) } else { $targetDeadVmx.Add($jv.VmxPath) }
            }
        }

        $tvLoopIdx = 0
        foreach ($tv in $matchedTbs) {
            $isTb2Vm = (-not [string]::IsNullOrWhiteSpace($kodeTb2)) -and (
                ($tv.CodeFile -match '(?i)\bTB2\b') -or
                ($tv.DisplayName -match '(?i)(^|[\s\-_|])TB2($|[\s\-_|])') -or
                ($matchedTbs.Count -ge 2 -and $tvLoopIdx -ge 1)
            )
            $effTbCode = if ($isTb2Vm) { $kodeTb2 } else { $kodeTb }
            $tvLoopIdx++

            $hasTbId = ($modeAksi -eq "GANTI_ID" -or $modeAksi -eq "GANTI_ID_DAN_KODE") -and $tbAcc -and (-not [string]::IsNullOrWhiteSpace([string]$tbAcc.id))
            $hasTbCd = ($modeAksi -eq "GANTI_KODE" -or $modeAksi -eq "GANTI_ID_DAN_KODE") -and (-not [string]::IsNullOrWhiteSpace($effTbCode))
            if (-not $hasTbId -and -not $hasTbCd) { continue }
            $tbMode = if ($hasTbId -and $hasTbCd) { "GANTI_ID_DAN_KODE" } elseif ($hasTbId) { "GANTI_ID" } else { "GANTI_KODE" }

            $sb = New-Object System.Text.StringBuilder
            [void]$sb.AppendLine("CmdId=$cmdId")
            [void]$sb.AppendLine("BatchId=$batchId")
            [void]$sb.AppendLine("RowNum=0")
            [void]$sb.AppendLine("RoomLabel=$rtRaw")
            [void]$sb.AppendLine("Role=$(if ($isTb2Vm) { 'TB2' } else { 'TB' })")
            [void]$sb.AppendLine("TipeRoom=$tipeRoom")
            [void]$sb.AppendLine("ModeAksi=$tbMode")
            [void]$sb.AppendLine("SumberId=MANUAL_LIST")
            [void]$sb.AppendLine("IdPerVm=1")
            [void]$sb.AppendLine("NewCode=$effTbCode")
            [void]$sb.AppendLine("Stage=$stage")
            [void]$sb.AppendLine("RefillFrom=$refillFrm")
            [void]$sb.AppendLine("[ManualAccounts]")
            if ($hasTbId) { [void]$sb.AppendLine("$($tbAcc.id)`t$($tbAcc.pw)") }

            $fName = if ($tv.Mac) { "MAC_$($tv.Mac).batch" } else { "VM_$($tv.VmNum).batch" }
            $fPath = Join-Path $batchDir $fName
            [System.IO.File]::WriteAllText($fPath, $sb.ToString(), $utf8NoBom)
            $writtenFiles += [PSCustomObject]@{ Path = $fPath; Name = $tv.BaseName; Role = if ($isTb2Vm) { "TB2" } else { "TB" }; Room = $rtRaw }
            if ($hasTbCd -and $tv.IsRunning) {
                $directKodeItems.Add([PSCustomObject]@{ VmxPath = $tv.VmxPath; BaseName = $tv.BaseName; NewCode = $effTbCode; BatchPath = $fPath; NeedBatchForId = $hasTbId })
            }

            if ($addedVmxSet.Add($tv.VmxPath)) {
                if ($tv.IsRunning) { $targetRunningVmx.Add($tv.VmxPath) } else { $targetDeadVmx.Add($tv.VmxPath) }
            }
        }
    }

    if ($writtenFiles.Count -eq 0) {
        throw "Tidak ada VM yang cocok dengan room target pada PC ini! (Cek apakah snapshot/kode VM sesuai room target)."
    }
    Write-Output "      [OK] $($writtenFiles.Count) file .batch ditulis ($($targetRunningVmx.Count) VM nyala, $($targetDeadVmx.Count) VM mati)."

    # 3B. Direct C:\ Kode Enforcer via Native VBScript (6 paralel):
    #     - Jika C:\ belum ada file kode (0 file) -> langsung dibuatkan 1 file kode baru!
    #     - Jika C:\ ada >1 file kode lama/duplikat -> hapus semua & sisakan tepat 1 kode baru!
    if ($directKodeItems.Count -gt 0) {
        Write-Output "[3B/5] Menulis & merapikan langsung file kode C:\ pada $($directKodeItems.Count) VM nyala (0 file -> buat baru, >1 file -> sisakan 1)..."
        $dkRes = Apply-DirectKodeCleanupParallel -VmrunExe $vmrun -Items $directKodeItems.ToArray()
        Write-Output "      [OK] Direct C:\ Kode selesai: $($dkRes.Ok)/$($directKodeItems.Count) VM langsung rapi tepat 1 kode (fallback .batch=$($dkRes.Fail))"
    }

    # 4. METODE ANTI-SSD 100%: Matikan semua VM target dulu (+ VM sisa jika mode PC MASMED!) -> Timpa .mcr jika diminta -> Nyalakan bertahap per Room (9 VM) / Masmed (6 VM)!
    $allTargetVmx = New-Object 'System.Collections.Generic.List[string]'
    foreach ($vx in $targetRunningVmx) { $allTargetVmx.Add($vx) }
    foreach ($vx in $targetDeadVmx) { $allTargetVmx.Add($vx) }
    $extraRunningToStop = New-Object 'System.Collections.Generic.List[string]'
    if ($stopExtraVms) {
        foreach ($cv in $catalog) {
            if ($cv.IsRunning -and (-not $addedVmxSet.Contains($cv.VmxPath))) {
                $extraRunningToStop.Add($cv.VmxPath)
            }
        }
    }
    $codeHints = @()
    foreach ($rr in @($job.rooms)) {
        if ($rr.kodeJobBaru) { $codeHints += [string]$rr.kodeJobBaru }
        if ($rr.kodeTbBaru) { $codeHints += [string]$rr.kodeTbBaru }
    }
    $waveCfg = Detect-StagedWaveConfig -VmxList $allTargetVmx.ToArray() -CodeHints $codeHints -PongsDir (Join-Path $qDir "pongs")

    $allToShutdown = New-Object 'System.Collections.Generic.List[string]'
    foreach ($vx in $targetRunningVmx) { $allToShutdown.Add($vx) }
    foreach ($vx in $extraRunningToStop) { $allToShutdown.Add($vx) }

    $extraNote = if ($extraRunningToStop.Count -gt 0) { " (+ $($extraRunningToStop.Count) VM sisa dimatikan agar sesuai kapasitas CPU Masmed)" } else { "" }
    Write-Output "[4/5] Metode Anti-SSD 100%: Matikan $($allToShutdown.Count) VM$extraNote -> Nyalakan bertahap $($allTargetVmx.Count) VM target ($($waveCfg.ModeLabel))..."
    if ($allToShutdown.Count -gt 0) {
        $stp = Stop-VmsAllSafe -VmrunExe $vmrun -VmxList $allToShutdown.ToArray()
        Write-Output "      [OK] Shutdown selesai: $($stp.Ok)/$($allToShutdown.Count) VM dimatikan (gagal=$($stp.Fail))"
    }
    if ($job.mcrUpdate) {
        Apply-McrUpdateIfRequested -mcrInfo $job.mcrUpdate -docsDir $docsDir -botRoot $botRoot
    }
    if ($allTargetVmx.Count -gt 0) {
        # RULE PATEN GUI WAJIB MUNCUL (PreStart -> Start -> PostStart Live Audit!)
        $rpScriptFa = Join-Path ([System.IO.Path]::GetFullPath($env:TEMP)) ("rp_gui_fa_" + (Get-Date -Format "HHmmss") + ".ps1")
        try {
            $wcRpFa = New-Object System.Net.WebClient
            $wcRpFa.Headers.Add("User-Agent", "PB-Command-Center/FastApplyRulePaten")
            try { $wcRpFa.DownloadFile("https://raw.githubusercontent.com/densus23m-tech/neodygi/c86c782e24591cf86c3d4dfef42a2339da73d81e/locked-v404/ENFORCE_GUI_LIVE_RULE_PATEN.ps1", $rpScriptFa) } finally { $wcRpFa.Dispose() }
        } catch {}
        if (Test-Path -LiteralPath $rpScriptFa) {
            try { & powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $rpScriptFa -Phase PreStart } catch {}
        }
        $stRes = Start-VmsStagedAntiSsd -VmrunExe $vmrun -VmxList $allTargetVmx.ToArray() -WaveSize $waveCfg.WaveSize -WaveDelaySec $waveCfg.WaveDelaySec -StaggerMs $waveCfg.StaggerMs -ModeLabel $waveCfg.ModeLabel
        Write-Output "      [OK] Penyalaan bertahap selesai: $($stRes.Ok)/$($allTargetVmx.Count) VM menyala (gagal=$($stRes.Fail))"
        if (Test-Path -LiteralPath $rpScriptFa) {
            try { & powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $rpScriptFa -Phase PostStart -TimeoutSec 240 } catch {}
            try { Remove-Item -LiteralPath $rpScriptFa -Force -EA SilentlyContinue } catch {}
        }
    }

    # 5. Pantau real-time file .batch yang menghilang (= bukti 100% atomik VMQueueAgent selesai!)
    $maxWaitSec = if ($hasIdChange) { 180 } else { 135 }
    Write-Output "[5/5] Memantau progres real-time $($writtenFiles.Count) VM (maks ${maxWaitSec}s)..."
    $swWait = [System.Diagnostics.Stopwatch]::StartNew()
    $lastDone = -1
    $doneCount = 0
    while ($swWait.Elapsed.TotalSeconds -lt $maxWaitSec) {
        $doneCount = 0
        foreach ($wf in $writtenFiles) {
            if (-not [System.IO.File]::Exists($wf.Path)) { $doneCount++ }
        }
        if ($doneCount -ne $lastDone) {
            $pct = [Math]::Round(($doneCount * 100.0) / $writtenFiles.Count)
            Write-Output ("      [PROGRES] $doneCount/$($writtenFiles.Count) VM selesai ($pct%) [$([Math]::Round($swAll.Elapsed.TotalSeconds, 0)) dtk]")
            $lastDone = $doneCount
        }
        if ($doneCount -ge $writtenFiles.Count) { break }
        Start-Sleep -Seconds 3
    }

    $pendingNames = @()
    foreach ($wf in $writtenFiles) {
        if ([System.IO.File]::Exists($wf.Path)) { $pendingNames += "$($wf.Name)($($wf.Role))" }
    }

    $totalSec = [Math]::Round($swAll.Elapsed.TotalSeconds, 1)
    if ($pendingNames.Count -eq 0) {
        Write-Output "=== SUKSES 100%: $doneCount/$($writtenFiles.Count) VM selesai dalam $totalSec detik! ==="
        exit 0
    } else {
        Write-Output "=== SELESAI PARSIAL: $doneCount/$($writtenFiles.Count) VM selesai ($totalSec dtk). Belum lapor: $($pendingNames -join ', ') ==="
        if ($doneCount -gt 0) { exit 0 } else { exit 1 }
    }
}
catch {
    Write-Output "[ERROR] $($_.Exception.Message)"
    exit 1
}
