<#
.SYNOPSIS
    BACKUP_PC_SNAPSHOT.ps1 v1.0 — Backup Lengkap 1 PC (ID Customer + ID TB + Kode C:\ + Clan) — 0 VM Restart!
    - Membaca langsung isi C:\ID\idpw.txt & file kode C:\ dari SETIAP VM aktif via Native VBScript + vmrun (6 paralel)
    - Fallback otomatis ke queue\snapshots\*.snap & queue\pongs\*.pong jika ada VM mati / vmrun busy
    - Mengekstrak Nama Clan aktif dari Documents\_Single X-Code AIO.mcr
    - Menyimpan cadangan lokal (JSON + TXT) di Documents\VMwareBot\Host\backups\
    - Mengunggah snapshot utuh ke PB Command Center Hub (SQLite + file data/backups/ di PC Server!)
#>
param(
    [string]$Note = "",
    [string]$NoteB64 = "",
    [string]$HubHttpUrl = "",
    [string]$HubSecret = ""
)

$ErrorActionPreference = "Continue"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
if (-not $Note -and $NoteB64) {
    try { $Note = ([System.Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($NoteB64))).Trim() } catch {}
}

function Resolve-Vmrun {
    foreach ($p in @(
        "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe",
        "C:\Program Files\VMware\VMware Workstation\vmrun.exe",
        "C:\Program Files (x86)\VMware\VMware VIX\vmrun.exe",
        "C:\Program Files\VMware\VMware VIX\vmrun.exe"
    )) {
        if (Test-Path -LiteralPath $p) { return $p }
    }
    return ""
}

function Clean-DispName([string]$s) {
    if ([string]::IsNullOrWhiteSpace($s)) { return "" }
    return ($s -replace '\|7C', '|' -replace '\s{2,}', ' ').Trim()
}

function Extract-RoomFromCode([string]$code) {
    if ([string]::IsNullOrWhiteSpace($code) -or $code.Trim() -eq "-") { return "-" }
    $c = ($code -replace '\bpw\s+([a-z0-9]+)', 'pw$1')
    $srv = ""; $ch = ""; $pw = ""
    if ($c -match '(?i)\b(public|publik|training|beginner|clan|vip|expert|server)\b(?:\s+(\d{1,3}))?') {
        $srv = $Matches[1].ToUpperInvariant().Replace("PUBLIK", "PUBLIC")
        if ($Matches[2]) { $ch = $Matches[2].PadLeft(3, '0') }
    }
    if ($c -match '(?i)\bpw\s*([a-z0-9]+)\b') { $pw = "PW" + $Matches[1].ToUpperInvariant() }
    if ($srv -and $ch -and $pw) { return "$srv-$ch-$pw" }
    if ($srv -and $pw) { return "$srv-$pw" }
    if ($srv -and $ch) { return "$srv-$ch" }
    return "-"
}

function Parse-IdpwAccounts([string]$rawText) {
    $accs = @()
    if ([string]::IsNullOrWhiteSpace($rawText)) { return $accs }
    foreach ($ln in ($rawText -split "`r?`n")) {
        $t = $ln.Trim()
        if (-not $t) { continue }
        $st = "RAW"; $id = ""; $pw = ""
        if ($t -match '^\s*(idpb|id_[A-Za-z0-9]+)\s*:?\s*(\S+)\s+(\S+)') {
            $st = $Matches[1]
            $id = $Matches[2]
            $pw = $Matches[3]
        } elseif ($t -match '^\s*(\S+)\s+(\S+)') {
            $st = "PLAIN"
            $id = $Matches[1]
            $pw = $Matches[2]
        } else {
            $id = $t
        }
        $accs += [PSCustomObject]@{
            status  = $st
            id      = $id
            pw      = $pw
            rawLine = $t
        }
    }
    return $accs
}

$docsDir   = [Environment]::GetFolderPath("MyDocuments")
$botRoot   = Join-Path $docsDir "VMwareBot"
$hostDir   = Join-Path $botRoot "Host"
$cfgPath   = Join-Path $hostDir "config.ini"
$queueDir  = Join-Path $botRoot "queue"
$snapDir   = Join-Path $queueDir "snapshots"
$pongsDir  = Join-Path $queueDir "pongs"
$bakLocal  = Join-Path $hostDir "backups"
if (-not (Test-Path -LiteralPath $bakLocal)) { New-Item -ItemType Directory -Path $bakLocal -Force | Out-Null }

# 1. Baca config.ini Host (PcName, Stage, HubWsUrl, SecretToken)
$pcName = $env:COMPUTERNAME
$stage  = ""
$cfgHubWs = ""
$cfgSecret = ""
if (Test-Path -LiteralPath $cfgPath) {
    foreach ($ln in [System.IO.File]::ReadAllLines($cfgPath, [System.Text.Encoding]::UTF8)) {
        $t = $ln.Trim()
        if ($t -match '^(PcName|PCName|HostName|HostLabel)\s*=\s*(.+)$') { $pcName = $Matches[2].Trim() }
        elseif ($t -match '^Stage\s*=\s*(.+)$') { $stage = $Matches[1].Trim() }
        elseif ($t -match '^HubWsUrl\s*=\s*(.+)$') { $cfgHubWs = $Matches[1].Trim() }
        elseif ($t -match '^(HubSecret|SecretToken)\s*=\s*(.+)$') {
            if (-not $cfgSecret -or $Matches[1] -eq "HubSecret") { $cfgSecret = $Matches[2].Trim() }
        }
    }
}
if (-not $HubSecret) { $HubSecret = $cfgSecret }
if (-not $HubHttpUrl -and $cfgHubWs) {
    $u = $cfgHubWs -replace '^wss://', 'https://' -replace '^ws://', 'http://'
    $u = $u -replace '/ws/agent.*$', ''
    $HubHttpUrl = $u.TrimEnd('/')
}
if (-not $HubHttpUrl) { $HubHttpUrl = "https://pb.kasirdygi.xyz" }

# 2. Ekstrak Nama Clan aktif dari Documents\_Single X-Code AIO.mcr (SET CLIPBOARD setelah LABEL : 7_ofcLn)
$clanName = ""
$mcrPath = Join-Path $docsDir "_Single X-Code AIO.mcr"
if (Test-Path -LiteralPath $mcrPath) {
    try {
        $fs = New-Object System.IO.FileStream($mcrPath, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
        $sr = New-Object System.IO.StreamReader($fs, [System.Text.Encoding]::UTF8)
        try {
            $seenLbl = $false
            $afterLbl = 0
            for ($li = 0; $li -lt 80; $li++) {
                $ln = $sr.ReadLine()
                if ($null -eq $ln) { break }
                if ($seenLbl) {
                    $afterLbl++
                    if ($ln -match '^\s*SET CLIPBOARD\s*:\s*(.*?)\s*:\s*0\s*:\s*$') {
                        $candClan = $Matches[1].Trim()
                        if ($candClan -and $candClan -notmatch 'NAMACLANDISINI') { $clanName = $candClan }
                        break
                    } elseif ($ln -match 'TYPE TEXT\s*:\s*([^:\r\n]+)') {
                        $candClan = $Matches[1].Trim()
                        if ($candClan -and $candClan -notmatch 'NAMACLANDISINI') { $clanName = $candClan }
                        break
                    }
                    if ($afterLbl -ge 4) { break }
                } elseif ($ln -match '^\s*LABEL\s*:\s*7_ofcLn\s*$') {
                    $seenLbl = $true
                }
            }
        } finally { $sr.Close(); $fs.Close() }
    } catch {}
}

Write-Output "======================================================================"
Write-Output "  BACKUP SNAPSHOT PC v1.0 ($pcName | 0 VM RESTART | ID + TB + KODE)"
Write-Output "  Clan aktif (.mcr): $(if ($clanName) { $clanName } else { '-' }) | Stage: $(if ($stage) { $stage } else { '-' })"
Write-Output "======================================================================"

# 3. Kumpulkan katalog semua VM menyala (WMI) + baca local snapshots & pongs sebagai fallback
$vmrun = Resolve-Vmrun
$snapByMac = @{}; $snapByVm = @{}
if (Test-Path -LiteralPath $snapDir) {
    foreach ($sf in @(Get-ChildItem -LiteralPath $snapDir -Filter "*.snap" -EA SilentlyContinue | Sort-Object LastWriteTime -Descending)) {
        try {
            $sMac = ""; $sVm = ""; $sCode = ""; $sRoom = ""; $inIdpw = $false
            $idpwLines = New-Object 'System.Collections.Generic.List[string]'
            foreach ($line in [System.IO.File]::ReadAllLines($sf.FullName, [System.Text.Encoding]::UTF8)) {
                if ($line.Trim() -eq "[Idpw]") { $inIdpw = $true; continue }
                if ($inIdpw) {
                    if ($line.Trim().StartsWith("[")) { $inIdpw = $false; continue }
                    if ($line.Trim()) { $idpwLines.Add($line) }
                    continue
                }
                $eq = $line.IndexOf('=')
                if ($eq -le 0) { continue }
                $k = $line.Substring(0, $eq).Trim(); $v = $line.Substring($eq + 1).Trim()
                if ($k -eq "Mac") { $sMac = ($v -replace '[^0-9A-Fa-f]', '').ToUpperInvariant() }
                elseif ($k -eq "VmName") { $sVm = Clean-DispName $v }
                elseif ($k -eq "CodeFile") { $sCode = $v }
                elseif ($k -eq "Room") { $sRoom = $v }
            }
            $obj = @{ Mac = $sMac; Vm = $sVm; Code = $sCode; Room = $sRoom; Idpw = ($idpwLines.ToArray() -join "`r`n") }
            if ($sMac -and -not $snapByMac.ContainsKey($sMac)) { $snapByMac[$sMac] = $obj }
            if ($sVm -and -not $snapByVm.ContainsKey($sVm.ToUpperInvariant())) { $snapByVm[$sVm.ToUpperInvariant()] = $obj }
        } catch {}
    }
}

$pongByMac = @{}; $pongByVm = @{}
if (Test-Path -LiteralPath $pongsDir) {
    foreach ($pf in @(Get-ChildItem -LiteralPath $pongsDir -Filter "*.pong" -EA SilentlyContinue | Sort-Object LastWriteTime -Descending)) {
        try {
            $pMac = ""; $pVm = ""; $pCode = ""; $pRoom = ""
            foreach ($line in [System.IO.File]::ReadAllLines($pf.FullName, [System.Text.Encoding]::UTF8)) {
                $eq = $line.IndexOf('=')
                if ($eq -le 0) { continue }
                $k = $line.Substring(0, $eq).Trim(); $v = $line.Substring($eq + 1).Trim()
                if ($k -eq "Mac") { $pMac = ($v -replace '[^0-9A-Fa-f]', '').ToUpperInvariant() }
                elseif ($k -eq "VmName") { $pVm = Clean-DispName $v }
                elseif ($k -eq "CodeFile") { $pCode = $v }
                elseif ($k -eq "Room") { $pRoom = $v }
            }
            $obj = @{ Mac = $pMac; Vm = $pVm; Code = $pCode; Room = $pRoom }
            if ($pMac -and -not $pongByMac.ContainsKey($pMac)) { $pongByMac[$pMac] = $obj }
            if ($pVm -and -not $pongByVm.ContainsKey($pVm.ToUpperInvariant())) { $pongByVm[$pVm.ToUpperInvariant()] = $obj }
        } catch {}
    }
}

$vms = @()
$seenVmx = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
foreach ($p in @(Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe'" -EA SilentlyContinue)) {
    $cl = [string]$p.CommandLine
    $m = [regex]::Match($cl, '"([^"]+\.vmx)"', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
    if (-not $m.Success) { $m = [regex]::Match($cl, '([A-Za-z]:\\[^\s"]+\.vmx)', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase) }
    if ($m.Success) {
        $vp = $m.Groups[1].Value
        if ((Test-Path -LiteralPath $vp) -and $seenVmx.Add($vp)) {
            $base = [System.IO.Path]::GetFileNameWithoutExtension($vp)
            $disp = $base; $mac = ""
            try {
                foreach ($ln in [System.IO.File]::ReadAllLines($vp, [System.Text.Encoding]::Default)) {
                    if ($ln -match '^\s*displayName\s*=\s*"([^"]+)"') { $disp = Clean-DispName $Matches[1] }
                    elseif ($ln -match '^\s*ethernet0\.(generatedAddress|address)\s*=\s*"([^"]+)"') {
                        $candMac = ($Matches[2] -replace '[^0-9A-Fa-f]', '').ToUpperInvariant()
                        if ($candMac.Length -eq 12) { $mac = $candMac }
                    }
                }
            } catch {}
            $parentDir = Split-Path -Leaf (Split-Path -Parent $vp)
            $vmNum = 9999
            if ($disp -match '(?:VMP?\s*|R\d+S)(\d+)') { $vmNum = [int]$Matches[1] }
            elseif ($base -match '(\d+)') { $vmNum = [int]$Matches[1] }
            elseif ($parentDir -match '(\d+)') { $vmNum = [int]$Matches[1] }
            $vms += [PSCustomObject]@{
                VmNum       = $vmNum
                BaseName    = $base
                DisplayName = $disp
                VmxPath     = $vp
                Mac         = $mac
                IsRunning   = $true
                Kode        = ""
                IdpwRaw     = ""
                Source      = ""
            }
        }
    }
}
$vms = @($vms | Sort-Object VmNum, BaseName)
Write-Output "[1/4] Terdeteksi $($vms.Count) VM menyala di $pcName."

# 4. Baca LIVE C:\ID\idpw.txt & C:\<kode> langsung dari dalam setiap VM aktif via Native VBScript (6 paralel!)
$tmpWork = Join-Path $env:TEMP ("pb_backup_" + (Get-Date -Format "yyyyMMdd_HHmmss"))
New-Item -ItemType Directory -Path $tmpWork -Force | Out-Null
$hostVbs = Join-Path $tmpWork "pb_bak_dump.vbs"
$vbsDump = @'
On Error Resume Next
Dim fso, rx, rootFld, f, nm, lowNm, ext, skip, bestCode, idpwText, tsIn, tsOut, outPath
Set fso = CreateObject("Scripting.FileSystemObject")
outPath = "C:\Windows\Temp\_pb_bak_dump.txt"

Set rx = New RegExp
rx.IgnoreCase = True
rx.Pattern = "(^|\s)(bundir|masmed|absen[0-9]*|playtime|ffa2?|tutor|bpr|ivos|gb)(\s|$)|\bpw[0-9]{2,}\b|\bjp[0-9]+\b|\b(uxp|upn|joinn|tb1|tb2)\b"

bestCode = ""
Set rootFld = fso.GetFolder("C:\")
For Each f In rootFld.Files
  skip = False
  If (f.Attributes And 6) <> 0 Then skip = True
  nm = f.Name : lowNm = LCase(nm) : ext = LCase(fso.GetExtensionName(nm))
  If f.Size > 65536 Then skip = True
  If lowNm = "bootmgr" Or lowNm = "bootnxt" Or lowNm = "pagefile.sys" Or lowNm = "hiberfil.sys" Or lowNm = "swapfile.sys" Or lowNm = "ntldr" Or lowNm = "idpw.txt" Then skip = True
  If ext = "exe" Or ext = "dll" Or ext = "sys" Or ext = "bat" Or ext = "cmd" Or ext = "ps1" Or ext = "vbs" Or ext = "lnk" Or ext = "ini" Or ext = "cfg" Or ext = "mcr" Or ext = "log" Or ext = "zip" Or ext = "rar" Or ext = "7z" Or ext = "bak" Or ext = "dat" Or ext = "bin" Or ext = "tmp" Or ext = "msi" Then skip = True
  If Not skip Then
    If rx.Test(nm) Then
      If bestCode = "" Then bestCode = nm
    End If
  End If
Next

idpwText = ""
If fso.FileExists("C:\ID\idpw.txt") Then
  Set tsIn = fso.OpenTextFile("C:\ID\idpw.txt", 1)
  If Not tsIn.AtEndOfStream Then idpwText = tsIn.ReadAll
  tsIn.Close
End If
If Trim(Replace(Replace(idpwText, vbCr, ""), vbLf, "")) = "" And fso.FileExists("C:\ID\idpw.last_backup.txt") Then
  Set tsIn = fso.OpenTextFile("C:\ID\idpw.last_backup.txt", 1)
  If Not tsIn.AtEndOfStream Then idpwText = tsIn.ReadAll
  tsIn.Close
End If

Set tsOut = fso.CreateTextFile(outPath, True)
tsOut.WriteLine "CODE=" & bestCode
tsOut.WriteLine "===IDPW_START==="
tsOut.Write idpwText
tsOut.Close
'@
[System.IO.File]::WriteAllText($hostVbs, $vbsDump, [System.Text.Encoding]::Default)

$liveOk = 0; $fallbackSnap = 0
if ($vmrun -and $vms.Count -gt 0) {
    Write-Output "[2/4] Membaca LIVE C:\ID\idpw.txt + C:\<kode> langsung dari $($vms.Count) VM (6 paralel, 0 VM restart)..."
    for ($i = 0; $i -lt $vms.Count; $i += 6) {
        $endIdx = [Math]::Min($i + 5, $vms.Count - 1)
        $batch = @($vms[$i..$endIdx])

        # Copy VBS to guest
        $cJobs = @()
        foreach ($v in $batch) {
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = $vmrun
            $psi.Arguments = "-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$($v.VmxPath)`" `"$hostVbs`" `"C:\Windows\Temp\_pb_bak_dump.vbs`""
            $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
            $pr = [System.Diagnostics.Process]::Start($psi)
            $cJobs += [PSCustomObject]@{ Vm = $v; Proc = $pr; Out = $pr.StandardOutput.ReadToEndAsync(); Err = $pr.StandardError.ReadToEndAsync() }
        }
        $copied = @()
        foreach ($j in $cJobs) {
            $ex = $j.Proc.WaitForExit(14000)
            if (-not $ex) { try { $j.Proc.Kill() } catch {} }
            $ec = if ($ex) { $j.Proc.ExitCode } else { -99 }
            try { $j.Proc.Dispose() } catch {}
            if ($ec -eq 0) { $copied += $j.Vm }
        }

        # Run VBS inside guest (wait for completion — runs in <0.2s!)
        $rJobs = @()
        foreach ($v in $copied) {
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = $vmrun
            $psi.Arguments = "-T ws -gu Administrator -gp `"`" runProgramInGuest `"$($v.VmxPath)`" `"C:\Windows\System32\cscript.exe`" //nologo `"C:\Windows\Temp\_pb_bak_dump.vbs`""
            $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
            $pr = [System.Diagnostics.Process]::Start($psi)
            $rJobs += [PSCustomObject]@{ Vm = $v; Proc = $pr; Out = $pr.StandardOutput.ReadToEndAsync(); Err = $pr.StandardError.ReadToEndAsync() }
        }
        $ran = @()
        foreach ($j in $rJobs) {
            $ex = $j.Proc.WaitForExit(14000)
            if (-not $ex) { try { $j.Proc.Kill() } catch {} }
            $ec = if ($ex) { $j.Proc.ExitCode } else { -99 }
            try { $j.Proc.Dispose() } catch {}
            if ($ec -eq 0) { $ran += $j.Vm }
        }

        # Pull dump back to host
        $gJobs = @()
        foreach ($v in $ran) {
            $dstDump = Join-Path $tmpWork ("dump_" + $v.VmNum + "_" + ($v.BaseName -replace '[^a-zA-Z0-9]', '_') + ".txt")
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = $vmrun
            $psi.Arguments = "-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$($v.VmxPath)`" `"C:\Windows\Temp\_pb_bak_dump.txt`" `"$dstDump`""
            $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
            $pr = [System.Diagnostics.Process]::Start($psi)
            $gJobs += [PSCustomObject]@{ Vm = $v; Proc = $pr; Dump = $dstDump; Out = $pr.StandardOutput.ReadToEndAsync(); Err = $pr.StandardError.ReadToEndAsync() }
        }
        foreach ($j in $gJobs) {
            $ex = $j.Proc.WaitForExit(14000)
            if (-not $ex) { try { $j.Proc.Kill() } catch {} }
            try { $j.Proc.Dispose() } catch {}
            if (Test-Path -LiteralPath $j.Dump) {
                $rawDump = [System.IO.File]::ReadAllText($j.Dump, [System.Text.Encoding]::Default)
                $marker = "===IDPW_START==="
                $mIdx = $rawDump.IndexOf($marker)
                if ($mIdx -ge 0) {
                    $hdr = $rawDump.Substring(0, $mIdx)
                    if ($hdr -match '(?m)^CODE=(.*)$') { $j.Vm.Kode = $Matches[1].Trim() }
                    $body = $rawDump.Substring($mIdx + $marker.Length) -replace '^(\r?\n)', ''
                    $j.Vm.IdpwRaw = $body.Trim()
                    $j.Vm.Source = "LIVE_VM"
                    $liveOk++
                }
            }
        }
        Write-Output ("      Batch {0}-{1}/{2}: live_ok={3}" -f ($i + 1), ($endIdx + 1), $vms.Count, $liveOk)
    }
}

# Fallback ke .snap / .pong untuk VM mana pun yang belum terbaca live
foreach ($v in $vms) {
    if (-not $v.Source) {
        $sn = $null
        if ($v.Mac -and $snapByMac.ContainsKey($v.Mac)) { $sn = $snapByMac[$v.Mac] }
        elseif ($snapByVm.ContainsKey($v.DisplayName.ToUpperInvariant())) { $sn = $snapByVm[$v.DisplayName.ToUpperInvariant()] }
        if ($sn) {
            if (-not $v.Kode -and $sn.Code) { $v.Kode = $sn.Code }
            if (-not $v.IdpwRaw -and $sn.Idpw) { $v.IdpwRaw = $sn.Idpw }
            $v.Source = "SNAPSHOT"
            $fallbackSnap++
        } else {
            $pg = $null
            if ($v.Mac -and $pongByMac.ContainsKey($v.Mac)) { $pg = $pongByMac[$v.Mac] }
            elseif ($pongByVm.ContainsKey($v.DisplayName.ToUpperInvariant())) { $pg = $pongByVm[$v.DisplayName.ToUpperInvariant()] }
            if ($pg -and $pg.Code) { $v.Kode = $pg.Code; $v.Source = "PONG_ONLY" }
            else { $v.Source = "MISSING" }
        }
    }
}

# 5. Bangun payload backup terstruktur (Room-aware: cocokkan TB & JOB satu room berdasarkan kode C:\!)
$roomKeyStats = @{}
foreach ($v in $vms) {
    $rk = Extract-RoomFromCode $v.Kode
    if ($rk -and $rk -ne "-") {
        if (-not $roomKeyStats.ContainsKey($rk)) {
            $roomKeyStats[$rk] = @{ Count = 0; MinVm = 9999 }
        }
        $roomKeyStats[$rk].Count++
        if ($v.VmNum -lt $roomKeyStats[$rk].MinVm) { $roomKeyStats[$rk].MinVm = $v.VmNum }
    }
}
$useRoomKeyGrouping = ($roomKeyStats.Count -ge 2) -or ($roomKeyStats.Count -eq 1 -and $vms.Count -le 13)
$roomOrderMap = @{}
$nextRoomIdx = 1
if ($useRoomKeyGrouping) {
    $orderedKeys = @($roomKeyStats.Keys | Sort-Object { $roomKeyStats[$_].MinVm }, { $_ })
    foreach ($ok in $orderedKeys) {
        $roomOrderMap[$ok] = $nextRoomIdx
        $nextRoomIdx++
    }
}

$vmEntries = @()
$jobCount = 0; $tbCount = 0; $totalAccs = 0; $emptyVms = 0

foreach ($v in $vms) {
    $roomKey = Extract-RoomFromCode $v.Kode
    $role = if ($v.Kode -match '(?i)\bTB2\b') { "TB2" }
            elseif ($v.Kode -match '(?i)\bTB1\b') { "TB1" }
            elseif ($v.Kode -match '(?i)\bTB\b' -or $v.DisplayName -match '(?i)(^|[\s\-_|])TB\d*($|[\s\-_|])') { "TB" }
            else { "JOB" }

    $rIdx = 0
    if ($useRoomKeyGrouping -and $roomKey -and $roomKey -ne "-" -and $roomOrderMap.ContainsKey($roomKey)) {
        $rIdx = $roomOrderMap[$roomKey]
    }
    if ($rIdx -eq 0) {
        if ($v.VmNum -ge 1 -and $v.VmNum -le 36) { $rIdx = [int][Math]::Ceiling($v.VmNum / 9.0) }
        else { $rIdx = 1 }
    }

    $accs = @(Parse-IdpwAccounts $v.IdpwRaw)
    if ($role -like "TB*") { $tbCount++ } else { $jobCount++ }
    $totalAccs += $accs.Count
    if ($accs.Count -eq 0 -and [string]::IsNullOrWhiteSpace($v.Kode)) { $emptyVms++ }

    $vmEntries += [PSCustomObject]@{
        vmNum        = $v.VmNum
        roomIndex    = $rIdx
        baseName     = $v.BaseName
        displayName  = $v.DisplayName
        mac          = $v.Mac
        role         = $role
        room         = $roomKey
        kode         = $v.Kode
        idpwRaw      = $v.IdpwRaw
        accountCount = $accs.Count
        accounts     = @($accs)
        source       = $v.Source
    }
}
$vmEntries = @($vmEntries | Sort-Object roomIndex, @{ Expression = { if ($_.role -like "TB*") { 1 } else { 0 } } }, vmNum, baseName)

$uniqueRooms = @($vmEntries | ForEach-Object { $_.roomIndex } | Select-Object -Unique)
$stampId = Get-Date -Format "yyyyMMdd_HHmmss"
$safePc = ($pcName -replace '[^a-zA-Z0-9_-]', '_')
$backupId = "BAK_${safePc}_${stampId}"
$createdAt = Get-Date -Format "yyyy-MM-dd HH:mm:ss"

$payloadObj = [PSCustomObject]@{
    backupId      = $backupId
    pcName        = $pcName
    note          = $Note
    clanName      = $clanName
    stage         = $stage
    createdAt     = $createdAt
    totalVms      = $vmEntries.Count
    jobVms        = $jobCount
    tbVms         = $tbCount
    totalAccounts = $totalAccs
    emptyVms      = $emptyVms
    roomsCount    = $uniqueRooms.Count
    vms           = $vmEntries
}

# 6. Simpan cadangan lokal (JSON + TXT mudah dibaca Notepad!) di Documents\VMwareBot\Host\backups\
Write-Output "[3/4] Menyimpan cadangan lokal (JSON + TXT) di $bakLocal..."
$jsonStr = $payloadObj | ConvertTo-Json -Depth 8
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
$localJson = Join-Path $bakLocal "$backupId.json"
$localTxt  = Join-Path $bakLocal "$backupId.txt"
[System.IO.File]::WriteAllText($localJson, $jsonStr, $utf8NoBom)

$txtLines = New-Object 'System.Collections.Generic.List[string]'
$txtLines.Add("======================================================================")
$txtLines.Add("  BACKUP PC: $pcName | Waktu: $createdAt | ID: $backupId")
$txtLines.Add("  Clan: $(if ($clanName) { $clanName } else { '-' }) | VM: $($vmEntries.Count) ($jobCount JOB + $tbCount TB) | Total Akun: $totalAccs")
if ($Note) { $txtLines.Add("  Catatan: $Note") }
$txtLines.Add("======================================================================")
foreach ($ve in $vmEntries) {
    $txtLines.Add("")
    $txtLines.Add("[ROOM $($ve.roomIndex) | $($ve.role)] $($ve.baseName) ($($ve.displayName)) | Room=$($ve.room) | Src=$($ve.source)")
    $txtLines.Add("  KODE : $($ve.kode)")
    $txtLines.Add("  AKUN ($($ve.accountCount)):")
    if ($ve.idpwRaw) {
        foreach ($al in ($ve.idpwRaw -split "`r?`n")) {
            if ($al.Trim()) { $txtLines.Add("    $al") }
        }
    } else {
        $txtLines.Add("    (kosong)")
    }
}
[System.IO.File]::WriteAllLines($localTxt, $txtLines.ToArray(), $utf8NoBom)
Write-Output "      [OK] Tersimpan lokal: $localJson & $localTxt"

# 7. Unggah ke PB Command Center Hub (SQLite + file data/backups/ di PC Server!)
Write-Output "[4/4] Mengunggah backup ke PB Command Center Server ($HubHttpUrl/api/agent/backup-ingest)..."
$uploadOk = $false
try {
    $encTok = [System.Uri]::EscapeDataString($HubSecret)
    $headers = @{ "x-hub-secret" = $HubSecret }
    $bodyBytes = $utf8NoBom.GetBytes($jsonStr)
    $resp = Invoke-RestMethod -Uri "$HubHttpUrl/api/agent/backup-ingest?token=$encTok" -Method Post -Headers $headers -ContentType "application/json; charset=utf-8" -Body $bodyBytes -TimeoutSec 35
    if ($resp -and $resp.ok) {
        $uploadOk = $true
        Write-Output "      [OK] Tersimpan permanen di Server PB Command Center! (BackupID=$($resp.backupId))"
    } else {
        Write-Output "      [WARN] Respon server: $($resp | ConvertTo-Json -Compress)"
    }
} catch {
    Write-Output "      [WARN] Gagal unggah ke Hub ($($_.Exception.Message)) — cadangan lokal tetap 100% aman di $localJson!"
}

try { Remove-Item -LiteralPath $tmpWork -Recurse -Force -EA SilentlyContinue } catch {}

Write-Output "======================================================================"
Write-Output "  [BACKUP SELESAI!] $pcName -> $($vmEntries.Count) VM ($jobCount JOB + $tbCount TB) | $totalAccs akun ID/PW | Live=$liveOk Snap=$fallbackSnap Empty=$emptyVms | ServerSync=$uploadOk"
Write-Output "======================================================================"
exit 0
