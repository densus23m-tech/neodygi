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

function Reset-VmsFastParallel {
    param([string]$VmrunExe, [string[]]$VmxList)
    $ok = 0; $fail = 0
    for ($i = 0; $i -lt $VmxList.Count; $i += 6) {
        $endIdx = [Math]::Min($i + 5, $VmxList.Count - 1)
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
            $procs += [PSCustomObject]@{ Proc = $p; Vmx = $vmx; Name = [System.IO.Path]::GetFileNameWithoutExtension($vmx) }
        }
        foreach ($item in $procs) {
            $item.Proc.WaitForExit(18000) | Out-Null
            if (-not $item.Proc.HasExited) { try { $item.Proc.Kill() } catch {} }
            $out = ""
            try { $out = ($item.Proc.StandardOutput.ReadToEnd() + $item.Proc.StandardError.ReadToEnd()).Trim() } catch {}
            if ($item.Proc.HasExited -and $item.Proc.ExitCode -eq 0 -and $out -notmatch 'Error:') {
                $ok++
            } else {
                $psi2 = New-Object System.Diagnostics.ProcessStartInfo
                $psi2.FileName = $VmrunExe
                $psi2.Arguments = "-T ws reset `"$($item.Vmx)`" hard"
                $psi2.UseShellExecute = $false
                $psi2.CreateNoWindow = $true
                $p2 = [System.Diagnostics.Process]::Start($psi2)
                $p2.WaitForExit(15000) | Out-Null
                if ($p2.HasExited -and $p2.ExitCode -eq 0) {
                    $ok++
                } else {
                    $fail++
                    Write-Output "      [WARN] Reset gagal: $($item.Name)"
                }
            }
        }
        Write-Output "      [RESTART] Gelombang $([Math]::Floor($i / 6) + 1): $ok/$($VmxList.Count) VM di-reset"
        if ($endIdx -lt ($VmxList.Count - 1)) {
            Start-Sleep -Milliseconds 3500
        }
    }
    return [PSCustomObject]@{ Ok = $ok; Fail = $fail }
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

    # 1. Opsional: Update Master Script .mcr + Clan DULU sebelum VM restart!
    if ($job.mcrUpdate) {
        Apply-McrUpdateIfRequested -mcrInfo $job.mcrUpdate -docsDir $docsDir -botRoot $botRoot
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

    # Tambah VM dari inventory.vmls jika ada yang mati (agar bisa auto-start bila perlu)
    $invFile = Join-Path $env:APPDATA "VMware\inventory.vmls"
    if (Test-Path -LiteralPath $invFile) {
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
        if ($rt -and $rt -notin @("ALL","SEMUA","*") -and $rt -notmatch '^ROOM\s*[1-4]$') {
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
    $targetRunningVmx = New-Object 'System.Collections.Generic.List[string]'
    $targetDeadVmx    = New-Object 'System.Collections.Generic.List[string]'
    $addedVmxSet      = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    $hasIdChange      = $false

    $peekedAllOnce = $false
    foreach ($rm in $roomsList) {
        $rtRaw     = ([string]$rm.roomTarget).Trim()
        $rtUp      = $rtRaw.ToUpperInvariant()
        $modeAksi  = if ($rm.modeAksi) { ([string]$rm.modeAksi).Trim().ToUpperInvariant() } else { "GANTI_KODE" }
        $tipeRoom  = if ($rm.tipeRoom) { ([string]$rm.tipeRoom).Trim().ToUpperInvariant() } else { "TERNAK" }
        $sumberId  = if ($rm.sumberId) { ([string]$rm.sumberId).Trim().ToUpperInvariant() } else { "MANUAL_LIST" }
        $idPerVm   = if ($rm.idPerVm -and [int]$rm.idPerVm -ge 1) { [int]$rm.idPerVm } else { 3 }
        $kodeJob   = ([string]$rm.kodeJobBaru).Trim()
        $kodeTb    = ([string]$rm.kodeTbBaru).Trim()
        $batchId   = if ($rm.batchId) { ([string]$rm.batchId).Trim() } else { $cmdId }
        $stage     = ([string]$rm.stage).Trim()
        $refillFrm = ([string]$rm.refillFrom).Trim()
        $manAccs   = if ($rm.manualAccounts) { @($rm.manualAccounts) } else { @() }
        $tbAcc     = $rm.tbAccount

        if ($modeAksi -eq "GANTI_ID" -or $modeAksi -eq "GANTI_ID_DAN_KODE") { $hasIdChange = $true }

        $matchedJobs = @()
        $matchedTbs  = @()

        if ($rtUp -in @("ALL","SEMUA","*")) {
            foreach ($v in $catalog) {
                if (-not $v.IsRunning) { continue }
                if (Test-IsTbVm $v) { $matchedTbs += $v } else { $matchedJobs += $v }
            }
        } elseif ($rtUp -match '^ROOM\s*([1-4])$') {
            $rIdx = [int]$Matches[1]
            $minV = ($rIdx - 1) * 9 + 1
            $maxV = $rIdx * 9
            foreach ($v in $catalog) {
                if ($v.VmNum -ge $minV -and $v.VmNum -le $maxV) {
                    if (Test-IsTbVm $v) { $matchedTbs += $v } else { $matchedJobs += $v }
                }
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

            if ($addedVmxSet.Add($jv.VmxPath)) {
                if ($jv.IsRunning) { $targetRunningVmx.Add($jv.VmxPath) } else { $targetDeadVmx.Add($jv.VmxPath) }
            }
        }

        foreach ($tv in $matchedTbs) {
            $hasTbId = ($modeAksi -eq "GANTI_ID" -or $modeAksi -eq "GANTI_ID_DAN_KODE") -and $tbAcc -and (-not [string]::IsNullOrWhiteSpace([string]$tbAcc.id))
            $hasTbCd = ($modeAksi -eq "GANTI_KODE" -or $modeAksi -eq "GANTI_ID_DAN_KODE") -and (-not [string]::IsNullOrWhiteSpace($kodeTb))
            if (-not $hasTbId -and -not $hasTbCd) { continue }
            $tbMode = if ($hasTbId -and $hasTbCd) { "GANTI_ID_DAN_KODE" } elseif ($hasTbId) { "GANTI_ID" } else { "GANTI_KODE" }

            $sb = New-Object System.Text.StringBuilder
            [void]$sb.AppendLine("CmdId=$cmdId")
            [void]$sb.AppendLine("BatchId=$batchId")
            [void]$sb.AppendLine("RowNum=0")
            [void]$sb.AppendLine("RoomLabel=$rtRaw")
            [void]$sb.AppendLine("Role=TB")
            [void]$sb.AppendLine("TipeRoom=$tipeRoom")
            [void]$sb.AppendLine("ModeAksi=$tbMode")
            [void]$sb.AppendLine("SumberId=MANUAL_LIST")
            [void]$sb.AppendLine("IdPerVm=1")
            [void]$sb.AppendLine("NewCode=$kodeTb")
            [void]$sb.AppendLine("Stage=$stage")
            [void]$sb.AppendLine("RefillFrom=$refillFrm")
            [void]$sb.AppendLine("[ManualAccounts]")
            if ($hasTbId) { [void]$sb.AppendLine("$($tbAcc.id)`t$($tbAcc.pw)") }

            $fName = if ($tv.Mac) { "MAC_$($tv.Mac).batch" } else { "VM_$($tv.VmNum).batch" }
            $fPath = Join-Path $batchDir $fName
            [System.IO.File]::WriteAllText($fPath, $sb.ToString(), $utf8NoBom)
            $writtenFiles += [PSCustomObject]@{ Path = $fPath; Name = $tv.BaseName; Role = "TB"; Room = $rtRaw }

            if ($addedVmxSet.Add($tv.VmxPath)) {
                if ($tv.IsRunning) { $targetRunningVmx.Add($tv.VmxPath) } else { $targetDeadVmx.Add($tv.VmxPath) }
            }
        }
    }

    if ($writtenFiles.Count -eq 0) {
        throw "Tidak ada VM yang cocok dengan room target pada PC ini! (Cek apakah snapshot/kode VM sesuai room target)."
    }
    Write-Output "      [OK] $($writtenFiles.Count) file .batch ditulis ($($targetRunningVmx.Count) VM nyala, $($targetDeadVmx.Count) VM mati)."

    # 4. Restart cepat 6 paralel hanya untuk VM target (+ start VM mati bila ada)
    Write-Output "[4/5] Me-restart $($targetRunningVmx.Count) VM target secara cepat (6 paralel, soft reset)..."
    if ($targetRunningVmx.Count -gt 0) {
        $rst = Reset-VmsFastParallel -VmrunExe $vmrun -VmxList $targetRunningVmx.ToArray()
        Write-Output "      [OK] Restart selesai: $($rst.Ok)/$($targetRunningVmx.Count) sukses (gagal=$($rst.Fail))"
    }
    if ($targetDeadVmx.Count -gt 0) {
        Write-Output "      [AUTO-START] Menyalakan $($targetDeadVmx.Count) VM target yang sedang mati..."
        foreach ($dv in $targetDeadVmx) {
            try {
                $psiS = New-Object System.Diagnostics.ProcessStartInfo
                $psiS.FileName = $vmrun
                $psiS.Arguments = "-T ws start `"$dv`" gui"
                $psiS.UseShellExecute = $false
                $psiS.CreateNoWindow = $true
                [System.Diagnostics.Process]::Start($psiS) | Out-Null
                Start-Sleep -Milliseconds 1200
            } catch {}
        }
    }

    # 5. Pantau real-time file .batch yang menghilang (= bukti 100% atomik VMQueueAgent selesai!)
    $maxWaitSec = if ($hasIdChange) { 170 } else { 125 }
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
