<#
.SYNOPSIS
    SYNC_LIVE_KODE_HUB.ps1 v2 — Ultra-fast Zero-VM-Restart Live C:\ Code Scanner
    Reads the ACTUAL current C:\ code filename directly inside every running VM (capturing manual edits!),
    resolves QueueDir from active HostSheetBridge\config.ini (fallback MyDocuments\VMwareBot\queue\pongs),
    refreshes local queue\pongs\*.pong so HostSheetBridge & FAST_APPLY_HUB stay 100% in sync,
    logs clear diagnostics if guest access/Tools/VMQueueAgent is missing,
    and outputs LIVE_KODE_JSON:[...] for instant Live Hub Dashboard refresh.
#>
$ErrorActionPreference = "Continue"

$utf8NoBom = New-Object System.Text.UTF8Encoding($false)

# Resolve HostDir & QueueDir accurately (from running HostSheetBridge.exe + config.ini, fallback MyDocuments)
$hostDir = ""
try {
    $hp = Get-Process -Name "HostSheetBridge" -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($hp -and $hp.MainModule -and $hp.MainModule.FileName) {
        $hostDir = Split-Path -Parent $hp.MainModule.FileName
    }
} catch {}
$docsDir = [Environment]::GetFolderPath("MyDocuments")
$rootDir = if ($hostDir) { Split-Path -Parent $hostDir } else { Join-Path $docsDir "VMwareBot" }
$queueDir = Join-Path $rootDir "queue"

if ($hostDir) {
    $cfgFile = Join-Path $hostDir "config.ini"
    if (Test-Path -LiteralPath $cfgFile) {
        try {
            foreach ($ln in [System.IO.File]::ReadAllLines($cfgFile)) {
                if ($ln -match '^\s*QueueDir\s*=\s*(.+)$') {
                    $qv = $Matches[1].Trim()
                    if ($qv -and $qv -ne "auto" -and (Test-Path -LiteralPath $qv)) {
                        $queueDir = $qv
                    }
                    break
                }
            }
        } catch {}
    }
}
$pongsDir = Join-Path $queueDir "pongs"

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

function Is-CandidateCodeName([string]$name) {
    if ([string]::IsNullOrWhiteSpace($name)) { return $false }
    $up = $name.Trim().ToUpperInvariant()
    if ($up.StartsWith("$") -or $up.StartsWith(".") -or $up -in @("WINDOWS","USERS","PROGRAM FILES","PROGRAM FILES (X86)","PROGRAMDATA","ID","SSC","ZEPETTO","PERFLOGS","DOCUMENTS AND SETTINGS","RECOVERY","SYSTEM VOLUME INFORMATION")) {
        return $false
    }
    $ext = [System.IO.Path]::GetExtension($name).ToLowerInvariant()
    if ($ext -in @(".sys",".dll",".exe",".ini",".log",".bat",".vbs",".msi",".bin",".tmp")) { return $false }
    return ($up -match 'JOB|TB|LIMIT|BUNDIR|GLASS|TRAINING|PUBLIC|PUBLIK|BEGINNER|EXPERT|MASMED|TUTOR|ABSEN|IVOS|CLAN|PLAYTIME|LOGIN|BP')
}

function Extract-RoomKey([string]$code) {
    if ([string]::IsNullOrWhiteSpace($code) -or $code.Trim() -eq "-") { return "-" }
    $u = ($code -replace '\s+', ' ').Trim().ToUpperInvariant()
    $srv = ""
    $ch = ""
    if ($u -match '\b(PUBLIC|PUBLIK|BEGINNER|TRAINING|EXPERT|CLAN)\s+0*(\d{1,3})\b') {
        $srv = if ($Matches[1] -eq "PUBLIK") { "PUBLIC" } else { $Matches[1] }
        $ch = $Matches[2].PadLeft(3, '0')
    } elseif ($u -match '\b(PUBLIC|PUBLIK|BEGINNER|TRAINING|EXPERT|CLAN)\b') {
        $srv = if ($Matches[1] -eq "PUBLIK") { "PUBLIC" } else { $Matches[1] }
    }
    $pw = ""
    if ($u -match '\bPW\s*([A-Z0-9]{1,8})\b') {
        $pw = "PW" + $Matches[1]
    }
    if ($srv -and $ch -and $pw) { return "$srv-$ch-$pw" }
    if ($srv -and $ch) { return "$srv-$ch" }
    if ($srv -and $pw) { return "$srv-$pw" }
    if ($srv) { return $srv }
    if ($pw) { return $pw }
    return "-"
}

function Clean-DisplayName([string]$name) {
    if ([string]::IsNullOrWhiteSpace($name)) { return "" }
    return ($name -replace '\|7C', '|').Trim()
}

function Sanitize-FileName([string]$s) {
    if ([string]::IsNullOrWhiteSpace($s)) { return "VM" }
    $bad = [System.IO.Path]::GetInvalidFileNameChars()
    $out = $s
    foreach ($ch in $bad) { $out = $out.Replace($ch, '_') }
    return ($out -replace '\s+', '_').Trim('_')
}

$vmrun = Resolve-Vmrun
if (-not $vmrun) {
    Write-Output "[ERROR] vmrun.exe tidak ditemukan!"
    exit 1
}

# 1. Read existing local .pong files (also check fallback MyDocuments\VMwareBot\queue\pongs)
$pongDirsToScan = @($pongsDir)
$altPongs = Join-Path $docsDir "VMwareBot\queue\pongs"
if ($altPongs -ne $pongsDir) { $pongDirsToScan += $altPongs }

$pongByMac = @{}
$pongByName = @{}
$totalPongFiles = 0
foreach ($pd in $pongDirsToScan) {
    if (-not (Test-Path -LiteralPath $pd)) { continue }
    $files = @(Get-ChildItem -LiteralPath $pd -Filter "*.pong" -EA SilentlyContinue)
    $totalPongFiles += $files.Count
    foreach ($pf in $files) {
        try {
            $kv = @{}
            foreach ($line in [System.IO.File]::ReadAllLines($pf.FullName)) {
                $eq = $line.IndexOf('=')
                if ($eq -gt 0) {
                    $kv[$line.Substring(0, $eq).Trim().ToUpperInvariant()] = $line.Substring($eq + 1).Trim()
                }
            }
            $rec = [PSCustomObject]@{
                Path     = $pf.FullName
                VmName   = [string]$kv["VMNAME"]
                Mac      = ([string]$kv["MAC"] -replace '[:\-]', '').ToUpperInvariant()
                Room     = [string]$kv["ROOM"]
                CodeFile = [string]$kv["CODEFILE"]
            }
            if ($rec.Mac -and -not $pongByMac.ContainsKey($rec.Mac)) { $pongByMac[$rec.Mac] = $rec }
            if ($rec.VmName -and -not $pongByName.ContainsKey($rec.VmName.ToUpperInvariant())) { $pongByName[$rec.VmName.ToUpperInvariant()] = $rec }
        } catch {}
    }
}

# 2. List all currently running VMs via vmrun -T ws list + WMI fallback
$psiList = New-Object System.Diagnostics.ProcessStartInfo
$psiList.FileName = $vmrun
$psiList.Arguments = "-T ws list"
$psiList.UseShellExecute = $false
$psiList.CreateNoWindow = $true
$psiList.RedirectStandardOutput = $true
$psiList.RedirectStandardError = $true
$pList = [System.Diagnostics.Process]::Start($psiList)
$tOutL = $pList.StandardOutput.ReadToEndAsync()
$tErrL = $pList.StandardError.ReadToEndAsync()
if (-not $pList.WaitForExit(15000)) { try { $pList.Kill() } catch {} }
$listTxt = ""
try { $listTxt = $tOutL.GetAwaiter().GetResult() } catch {}
try { $pList.Dispose() } catch {}

$vmxSet = New-Object System.Collections.Generic.HashSet[string]([System.StringComparer]::OrdinalIgnoreCase)
$vmxList = New-Object System.Collections.Generic.List[string]
foreach ($raw in ($listTxt -split "\r?\n")) {
    $vp = $raw.Trim()
    if ($vp -match '\.vmx$' -and (Test-Path -LiteralPath $vp)) {
        if ($vmxSet.Add($vp)) { $vmxList.Add($vp) }
    }
}
try {
    $wmiVms = Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe'" -ErrorAction SilentlyContinue
    foreach ($wp in $wmiVms) {
        $cl = [string]$wp.CommandLine
        if ($cl -match '"([^"]+\.vmx)"' -or $cl -match '([^\s"]+\.vmx)') {
            $vp = $Matches[1]
            if ((Test-Path -LiteralPath $vp) -and $vmxSet.Add($vp)) { $vmxList.Add($vp) }
        }
    }
} catch {}

$vms = @()
foreach ($vp in $vmxList) {
    $base = [System.IO.Path]::GetFileNameWithoutExtension($vp)
    $disp = $base
    $mac = ""
    try {
        foreach ($ln in [System.IO.File]::ReadAllLines($vp)) {
            if ($ln -match '^\s*displayName\s*=\s*"([^"]+)"') {
                $disp = Clean-DisplayName $Matches[1]
            } elseif (-not $mac -and $ln -match '^\s*ethernet0\.(?:generatedAddress|address)\s*=\s*"([0-9A-Fa-f:\-]{12,17})"') {
                $mac = ($Matches[1] -replace '[:\-]', '').ToUpperInvariant()
            }
        }
    } catch {}
    $vms += [PSCustomObject]@{
        VmxPath     = $vp
        BaseName    = $base
        DisplayName = $disp
        Mac         = $mac
        CodeFile    = ""
        LiveRead    = $false
        DiagMsg     = ""
    }
}

Write-Output "=== TARIK KODE C:\ LIVE v2 ($($vms.Count) VM MENYALA, 0 VM DIRESTART | pongs=$totalPongFiles di $pongsDir) ==="

# 3. Scan C:\ directly inside ALL running VMs in parallel batches of 6 (ReadToEndAsync + 10s Kill anti-deadlock!)
$liveOk = 0
$fallbackOk = 0
$sampleErrors = New-Object System.Collections.Generic.List[string]

for ($i = 0; $i -lt $vms.Count; $i += 6) {
    $endIdx = [Math]::Min($i + 5, $vms.Count - 1)
    $batch = @($vms[$i..$endIdx])
    $procs = @()
    foreach ($v in $batch) {
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $vmrun
        $psi.Arguments = "-T ws -gu Administrator -gp `"`" listDirectoryInGuest `"$($v.VmxPath)`" `"C:\\`""
        $psi.UseShellExecute = $false
        $psi.CreateNoWindow = $true
        $psi.RedirectStandardOutput = $true
        $psi.RedirectStandardError = $true
        $p = [System.Diagnostics.Process]::Start($psi)
        $procs += [PSCustomObject]@{
            Proc    = $p
            OutTask = $p.StandardOutput.ReadToEndAsync()
            ErrTask = $p.StandardError.ReadToEndAsync()
            Vm      = $v
        }
    }
    foreach ($it in $procs) {
        $ex = $it.Proc.WaitForExit(10000)
        if (-not $ex) {
            try { $it.Proc.Kill() } catch {}
            try { $it.Proc.WaitForExit(1500) | Out-Null } catch {}
            $it.Vm.DiagMsg = "vmrun timeout 10s"
        } else {
            $out = ""
            $err = ""
            try { $out = $it.OutTask.GetAwaiter().GetResult() } catch {}
            try { $err = $it.ErrTask.GetAwaiter().GetResult() } catch {}
            $combined = (($out + "`n" + $err).Trim())
            if ($out -and $out -notmatch 'Error:') {
                $entries = @()
                foreach ($line in ($out -split "\r?\n")) {
                    $t = $line.Trim()
                    if (-not $t -or $t.StartsWith("Directory list:")) { continue }
                    $entries += $t
                    if (Is-CandidateCodeName $t) {
                        $it.Vm.CodeFile = $t
                        $it.Vm.LiveRead = $true
                        $liveOk++
                        break
                    }
                }
                if (-not $it.Vm.LiveRead) {
                    $it.Vm.DiagMsg = "C:\ terbaca ($($entries.Count) item) tapi tdk ada file kode cocok: " + (($entries | Select-Object -First 8) -join ", ")
                }
            } else {
                $oneLine = ($combined -replace '\r?\n', ' ').Trim()
                if ($oneLine.Length -gt 160) { $oneLine = $oneLine.Substring(0, 160) }
                $it.Vm.DiagMsg = if ($oneLine) { $oneLine } else { "Exit=$($it.Proc.ExitCode) output kosong" }
            }
        }
        if (-not $it.Vm.LiveRead -and $it.Vm.DiagMsg -and $sampleErrors.Count -lt 3) {
            $sampleErrors.Add("$($it.Vm.DisplayName): $($it.Vm.DiagMsg)")
        }
        try { $it.Proc.Dispose() } catch {}
    }
}

# 4. Build final rows + refresh local queue\pongs\*.pong (100% MAC-safe: zero duplicate .pong & zero collision on 3x "TB"!)
if (-not (Test-Path -LiteralPath $pongsDir)) {
    try { New-Item -ItemType Directory -Path $pongsDir -Force | Out-Null } catch {}
}
$dispCounts = @{}
foreach ($v in $vms) {
    $dk = $v.DisplayName.ToUpperInvariant()
    $dispCounts[$dk] = if ($dispCounts.ContainsKey($dk)) { $dispCounts[$dk] + 1 } else { 1 }
}

# Bersihkan file .pong duplikat bermac sama (simpan 1 file terbaru per MAC agar DATABASE KODE tidak pernah dobel!)
$allPongByMac = @{}
foreach ($pf in (Get-ChildItem -LiteralPath $pongsDir -Filter "*.pong" -EA SilentlyContinue | Sort-Object LastWriteTime -Descending)) {
    try {
        $pm = ""
        foreach ($ln in [System.IO.File]::ReadAllLines($pf.FullName)) {
            if ($ln -match '^\s*Mac\s*=\s*(.+)$') { $pm = ($Matches[1].Trim() -replace '[:\-]', '').ToUpperInvariant(); break }
        }
        if ($pm) {
            if (-not $allPongByMac.ContainsKey($pm)) {
                $allPongByMac[$pm] = $pf.FullName
            } else {
                try { [System.IO.File]::Delete($pf.FullName) } catch {}
            }
        }
    } catch {}
}

$nowWib = (Get-Date).ToString("yyyy-MM-dd HH:mm:ss")
$nowUtc = (Get-Date).ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ssZ")
$rows = @()

foreach ($v in $vms) {
    $code = $v.CodeFile
    $isUniqueName = ($dispCounts[$v.DisplayName.ToUpperInvariant()] -eq 1)
    $existingPong = $null
    if ($v.Mac -and $pongByMac.ContainsKey($v.Mac)) { $existingPong = $pongByMac[$v.Mac] }
    elseif ($isUniqueName -and $pongByName.ContainsKey($v.DisplayName.ToUpperInvariant())) { $existingPong = $pongByName[$v.DisplayName.ToUpperInvariant()] }
    elseif ($pongByName.ContainsKey($v.BaseName.ToUpperInvariant())) { $existingPong = $pongByName[$v.BaseName.ToUpperInvariant()] }

    if ([string]::IsNullOrWhiteSpace($code) -and $existingPong -and $existingPong.CodeFile -and $existingPong.CodeFile -ne "-") {
        $code = $existingPong.CodeFile
        $fallbackOk++
    }
    if ([string]::IsNullOrWhiteSpace($code)) { $code = "-" }
    $room = Extract-RoomKey $code

    # Update local .pong file ONLY when we got a valid real code (always key by MAC -> VM-00_<MAC>.pong matching VMQueueAgent!)
    if ($v.LiveRead -and $code -and $code -ne "-") {
        try {
            $pongPath = if ($v.Mac -and $allPongByMac.ContainsKey($v.Mac)) {
                $allPongByMac[$v.Mac]
            } elseif ($v.Mac) {
                Join-Path $pongsDir ("VM-00_" + $v.Mac + ".pong")
            } elseif ($existingPong -and $existingPong.Path) {
                $existingPong.Path
            } else {
                Join-Path $pongsDir ((Sanitize-FileName $v.BaseName) + ".pong")
            }
            $pongTmp = $pongPath + ".tmp"
            $pongLines = @(
                "VmName=$($v.DisplayName)"
            )
            if ($v.Mac) { $pongLines += "Mac=$($v.Mac)" }
            $pongLines += "Utc=$nowUtc"
            $pongLines += "Room=$room"
            $pongLines += "CodeFile=$code"
            [System.IO.File]::WriteAllText($pongTmp, ($pongLines -join "`r`n") + "`r`n", $utf8NoBom)
            [System.IO.File]::Copy($pongTmp, $pongPath, $true)
            [System.IO.File]::Delete($pongTmp)
        } catch {}
    }

    $rows += [PSCustomObject]@{
        vmName     = $v.DisplayName
        room       = $room
        kode       = $code
        status     = if ($v.LiveRead) { "LIVE" } else { "PONG" }
        lastUpdate = $nowWib
    }
}

Write-Output "[OK] Tarik selesai: $($rows.Count) VM ($liveOk baca langsung C:\, $fallbackOk fallback .pong) -> .pong lokal diperbarui!"
if ($liveOk -eq 0 -and $sampleErrors.Count -gt 0) {
    Write-Output "[DIAG] Sampel penyebab C:\ belum terbaca:"
    foreach ($se in $sampleErrors) {
        Write-Output "  - $se"
    }
}
$json = ConvertTo-Json -InputObject @($rows) -Depth 4 -Compress
Write-Output ("LIVE_KODE_JSON:" + $json)
exit 0
