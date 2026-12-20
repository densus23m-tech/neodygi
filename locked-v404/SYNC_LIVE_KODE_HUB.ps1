<#
.SYNOPSIS
    SYNC_LIVE_KODE_HUB.ps1 — Ultra-fast Zero-VM-Restart Live C:\ Code Scanner
    Reads the ACTUAL current C:\ code filename directly inside every running VM (capturing manual edits!),
    refreshes local queue\pongs\*.pong so HostSheetBridge & FAST_APPLY_HUB stay 100% in sync,
    and outputs LIVE_KODE_JSON:[...] for instant Live Hub Dashboard refresh.
#>
$ErrorActionPreference = "Continue"

$docsDir  = [Environment]::GetFolderPath("MyDocuments")
$rootDir  = Join-Path $docsDir "VMwareBot"
$pongsDir = Join-Path $rootDir "queue\pongs"
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)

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
    return ($up -match 'JOB|TB|LIMIT|BUNDIR|GLASSMODE|TRAINING|PUBLIC|PUBLIK|BEGINNER|EXPERT|MASMED|TUTOR|ABSEN|IVOS')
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

# 1. Read existing local .pong files (for fallback if a VM's VMware Tools is temporarily busy)
$pongByMac = @{}
$pongByName = @{}
if (Test-Path -LiteralPath $pongsDir) {
    foreach ($pf in (Get-ChildItem -LiteralPath $pongsDir -Filter "*.pong" -EA SilentlyContinue)) {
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
            if ($rec.Mac) { $pongByMac[$rec.Mac] = $rec }
            if ($rec.VmName) { $pongByName[$rec.VmName.ToUpperInvariant()] = $rec }
        } catch {}
    }
}

# 2. List all currently running VMs via vmrun -T ws list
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

$vms = @()
foreach ($raw in ($listTxt -split "\r?\n")) {
    $vp = $raw.Trim()
    if ($vp -notmatch '\.vmx$') { continue }
    $base = [System.IO.Path]::GetFileNameWithoutExtension($vp)
    $disp = $base
    $mac = ""
    try {
        if (Test-Path -LiteralPath $vp) {
            foreach ($ln in [System.IO.File]::ReadAllLines($vp)) {
                if ($ln -match '^\s*displayName\s*=\s*"([^"]+)"') {
                    $disp = Clean-DisplayName $Matches[1]
                } elseif (-not $mac -and $ln -match '^\s*ethernet0\.(?:generatedAddress|address)\s*=\s*"([0-9A-Fa-f:\-]{12,17})"') {
                    $mac = ($Matches[1] -replace '[:\-]', '').ToUpperInvariant()
                }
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
    }
}

Write-Output "=== TARIK KODE C:\ LIVE ($($vms.Count) VM MENYALA, 0 VM DIRESTART) ==="

# 3. Scan C:\ directly inside ALL running VMs in parallel batches of 6 (ReadToEndAsync + 10s Kill anti-deadlock!)
$liveOk = 0
$fallbackOk = 0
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
        } else {
            $out = ""
            try { $out = $it.OutTask.GetAwaiter().GetResult() } catch {}
            if ($out -and $out -notmatch 'Error:') {
                foreach ($line in ($out -split "\r?\n")) {
                    $t = $line.Trim()
                    if ($t -and -not $t.StartsWith("Directory list:") -and (Is-CandidateCodeName $t)) {
                        $it.Vm.CodeFile = $t
                        $it.Vm.LiveRead = $true
                        $liveOk++
                        break
                    }
                }
            }
        }
        try { $it.Proc.Dispose() } catch {}
    }
}

# 4. Build final rows + refresh local queue\pongs\*.pong so HostSheetBridge & FAST_APPLY_HUB stay 100% synced!
if (-not (Test-Path -LiteralPath $pongsDir)) {
    try { New-Item -ItemType Directory -Path $pongsDir -Force | Out-Null } catch {}
}
$nowWib = (Get-Date).ToString("yyyy-MM-dd HH:mm:ss")
$nowUtc = (Get-Date).ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ssZ")
$rows = @()

foreach ($v in $vms) {
    $code = $v.CodeFile
    $existingPong = $null
    if ($v.Mac -and $pongByMac.ContainsKey($v.Mac)) { $existingPong = $pongByMac[$v.Mac] }
    elseif ($pongByName.ContainsKey($v.DisplayName.ToUpperInvariant())) { $existingPong = $pongByName[$v.DisplayName.ToUpperInvariant()] }
    elseif ($pongByName.ContainsKey($v.BaseName.ToUpperInvariant())) { $existingPong = $pongByName[$v.BaseName.ToUpperInvariant()] }

    if ([string]::IsNullOrWhiteSpace($code) -and $existingPong -and $existingPong.CodeFile -and $existingPong.CodeFile -ne "-") {
        $code = $existingPong.CodeFile
        $fallbackOk++
    }
    if ([string]::IsNullOrWhiteSpace($code)) { $code = "-" }
    $room = Extract-RoomKey $code

    # Update local .pong file ONLY when we got a valid real code (never overwrite valid .pong with "-")
    if ($v.LiveRead -and $code -and $code -ne "-") {
        try {
            $pongPath = if ($existingPong -and $existingPong.Path) { $existingPong.Path } else { Join-Path $pongsDir ((Sanitize-FileName $v.DisplayName) + ".pong") }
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
$json = ConvertTo-Json -InputObject @($rows) -Depth 4 -Compress
Write-Output ("LIVE_KODE_JSON:" + $json)
exit 0
