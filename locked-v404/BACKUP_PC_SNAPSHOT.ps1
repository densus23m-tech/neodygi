<#
.SYNOPSIS
    BACKUP_PC_SNAPSHOT.ps1 v2.1 — Smart Workstation-Only Backup PC (100% Efisien, Anti-Master/Cadangan, 0 Scan Disk Liar!)
    - HANYA membackup VM yang sedang NYALA + VM standby aktif di VMware Workstation (inventory.vmls)!
    - OTOMATIS MELEWATI:
        * VM sampah/cadangan/master yang tercecer di disk/SSD di luar VMware Workstation (0% scan disk liar!)
        * Folder Workstation cadangan/master/backup/template/off/mati/old/lama/arsip/rusak
        * VM mati bernama master/template/cadangan/backup/00/kosong/rusak/old/clone/base
        * Folder Workstation lain yang 100% mati saat folder aktif sudah menyala (>= 6 VM)
    - VM yang sedang NYALA: langsung dibaca LIVE via Native VBScript + vmrun (6 paralel, 0 VM restart, ~15-20 detik!)
    - VM standby Workstation yang MATI: otomatis dinyalakan ringan (rolling batch 4-6 VM, nogui, polling cerdas max 65s) -> baca LIVE -> matikan kembali rapi!
    - Deteksi nama PC otomatis via config.ini -> KTP Fisik Hardware Hub (/api/agent/identify) -> pola nama VM -> COMPUTERNAME
    - Ekstrak Nama Clan aktif dari Documents\_Single X-Code AIO.mcr
    - Simpan cadangan lokal (JSON + TXT) di Documents\VMwareBot\Host\backups\ (+ salinan rapi di Desktop\HASIL_BACKUP_PC saat mode 1-Klik!)
    - Unggah snapshot utuh ke PB Command Center Dashboard (https://pb.kasirdygi.xyz) dengan retry otomatis
    - Mode -ShowNotice: tampilkan Popup Windows TopMost + suara notifikasi + banner hasil agar 100% yakin sudah ter-backup sebelum instal ulang!
    - Mode -InstallShortcut: otomatis pasang tombol 1-Klik 'BACKUP_PC_1KLIK.bat' di Desktop & Documents\VMwareBot!
#>
param(
    [string]$Note = "",
    [string]$NoteB64 = "",
    [string]$HubHttpUrl = "",
    [string]$HubSecret = "",
    [string]$PcNameOverride = "",
    [string]$Folders = "",
    [switch]$ShowNotice,
    [switch]$InstallShortcut,
    [switch]$RunningOnly,
    [switch]$AllFolders,
    [switch]$AllDisk,
    [int]$StoppedBatchSize = 6
)

$ErrorActionPreference = "Continue"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$DEFAULT_HUB_URL    = "https://pb.kasirdygi.xyz"
$DEFAULT_HUB_SECRET = "50f189b187faec6ad5981c2f7f3bcd86"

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

function Normalize-FullPath([string]$p) {
    if ([string]::IsNullOrWhiteSpace($p)) { return "" }
    try { return [System.IO.Path]::GetFullPath($p.Trim().Trim('"')) } catch { return $p.Trim().Trim('"') }
}

function Resolve-OperatorProfiles {
    $profiles = New-Object 'System.Collections.Generic.List[string]'
    $seenProf = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    $addProf = {
        param([string]$dir)
        if ([string]::IsNullOrWhiteSpace($dir)) { return }
        $full = Normalize-FullPath $dir
        if ($full -and (Test-Path -LiteralPath $full) -and $seenProf.Add($full)) {
            $profiles.Add($full)
        }
    }

    # 1. Pemilik proses explorer.exe (user desktop asli walau PowerShell dijalankan RunAs Administrator!)
    try {
        foreach ($exp in @(Get-CimInstance Win32_Process -Filter "Name='explorer.exe'" -EA SilentlyContinue)) {
            $own = Invoke-CimMethod -InputObject $exp -MethodName GetOwner -EA SilentlyContinue
            if ($own -and $own.User) {
                $cand = Join-Path "C:\Users" ([string]$own.User)
                & $addProf $cand
            }
        }
    } catch {}

    # 2. Current user profile
    if ($env:USERPROFILE) { & $addProf $env:USERPROFILE }

    # 3. Scan C:\Users\* selain sistem
    try {
        foreach ($ud in @(Get-ChildItem -LiteralPath "C:\Users" -Directory -EA SilentlyContinue)) {
            if ($ud.Name -match '^(?i)(Public|Default|Default User|All Users|WDAGUtilityAccount)$') { continue }
            & $addProf $ud.FullName
        }
    } catch {}

    # Pilih Documents terbaik (yang punya VMwareBot\Host\config.ini atau _Single X-Code AIO.mcr)
    $bestDocs = ""
    foreach ($pr in $profiles) {
        $d = Join-Path $pr "Documents"
        if (Test-Path -LiteralPath (Join-Path $d "VMwareBot\Host\config.ini")) { $bestDocs = $d; break }
    }
    if (-not $bestDocs) {
        foreach ($pr in $profiles) {
            $d = Join-Path $pr "Documents"
            if (Test-Path -LiteralPath (Join-Path $d "_Single X-Code AIO.mcr")) { $bestDocs = $d; break }
        }
    }
    if (-not $bestDocs) {
        foreach ($pr in $profiles) {
            $d = Join-Path $pr "Documents"
            if (Test-Path -LiteralPath (Join-Path $d "VMwareBot")) { $bestDocs = $d; break }
        }
    }
    if (-not $bestDocs) {
        $myDocs = [Environment]::GetFolderPath("MyDocuments")
        if ($myDocs -and (Test-Path -LiteralPath $myDocs)) { $bestDocs = $myDocs }
        elseif ($profiles.Count -gt 0) { $bestDocs = Join-Path $profiles[0] "Documents" }
    }

    # Desktop utama (explorer owner dulu, lalu current desktop jika berbeda)
    $desktops = New-Object 'System.Collections.Generic.List[string]'
    $seenDesk = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    $addDesk = {
        param([string]$dd)
        if ([string]::IsNullOrWhiteSpace($dd)) { return }
        $full = Normalize-FullPath $dd
        if ($full -and (Test-Path -LiteralPath $full) -and $seenDesk.Add($full)) { $desktops.Add($full) }
    }
    if ($profiles.Count -gt 0) { & $addDesk (Join-Path $profiles[0] "Desktop") }
    $curDesk = [Environment]::GetFolderPath("Desktop")
    if ($curDesk) { & $addDesk $curDesk }
    if ($bestDocs) {
        $docParent = Split-Path -Parent $bestDocs
        if ($docParent) { & $addDesk (Join-Path $docParent "Desktop") }
    }

    return [PSCustomObject]@{
        Profiles       = $profiles.ToArray()
        DocsDir        = $bestDocs
        PrimaryDesktop = if ($desktops.Count -gt 0) { $desktops[0] } else { $curDesk }
        Desktops       = $desktops.ToArray()
    }
}

function Get-LocalHwFingerprintQuick {
    $clean = {
        param([string]$v, [bool]$isMac = $false)
        if ([string]::IsNullOrWhiteSpace($v)) { return "" }
        $s = $v.Trim()
        if ($isMac) {
            $m = ($s -replace '[^0-9A-Fa-f]', '').ToUpperInvariant()
            if ($m.Length -ne 12 -or $m -match '^0{12}$|^F{12}$') { return "" }
            return $m
        }
        $s = ($s -replace '\s+', ' ').Trim().ToUpperInvariant()
        if ($s.Length -lt 4) { return "" }
        if ($s -match '^(NONE|N/A|NULL|UNKNOWN|DEFAULT(\s+STRING)?)$|TO\s+BE\s+FILLED|NOT\s+SPECIFIED|SYSTEM\s+SERIAL|BASE\s+BOARD|O\.?E\.?M\.?|^0+([-:]0+)*$|^F+([-:]F+)*$|^123456789|^00020003-0004-0005-0006-000700080009$') { return "" }
        return $s
    }
    $uuid = ""; $mobo = ""; $mac = ""; $ssd = ""
    try { $c = Get-CimInstance Win32_ComputerSystemProduct -EA SilentlyContinue | Select-Object -First 1; if ($c) { $uuid = & $clean ([string]$c.UUID) $false } } catch {}
    try { $b = Get-CimInstance Win32_BaseBoard -EA SilentlyContinue | Select-Object -First 1; if ($b) { $mobo = & $clean ([string]$b.SerialNumber) $false } } catch {}
    try {
        $nics = @(Get-CimInstance Win32_NetworkAdapter -Filter "PhysicalAdapter=True" -EA SilentlyContinue |
            Where-Object { $_.MACAddress -and ([string]$_.Name) -notmatch '(?i)VMware|Virtual|Hyper-V|TAP|VPN|Bluetooth|Loopback|WAN Miniport|Pseudo|WireGuard|Tailscale|ZeroTier' -and ([string]$_.PNPDeviceID) -notmatch '(?i)^(ROOT|SWD|BTH)\\' } |
            Sort-Object @{ Expression = { if ([string]$_.PNPDeviceID -match '^PCI\\') { 0 } else { 1 } } }, DeviceID)
        foreach ($n in $nics) { $cand = & $clean ([string]$n.MACAddress) $true; if ($cand) { $mac = $cand; break } }
    } catch {}
    try {
        $disks = @(Get-CimInstance Win32_DiskDrive -EA SilentlyContinue |
            Where-Object { ([string]$_.InterfaceType) -notmatch '(?i)USB' -and ([string]$_.PNPDeviceID) -notmatch '(?i)^USBSTOR' -and ([string]$_.MediaType) -notmatch '(?i)Removable' } |
            Sort-Object Index)
        foreach ($d in $disks) { $cand = & $clean ([string]$d.SerialNumber) $false; if ($cand) { $ssd = $cand; break } }
    } catch {}
    $seed = "$uuid|$mobo|$mac|$ssd"
    $hash = ""
    if ($seed.Replace("|", "").Length -ge 6) {
        $sha = [System.Security.Cryptography.SHA256]::Create()
        try { $hash = ([BitConverter]::ToString($sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($seed))) -replace '-', '').ToLowerInvariant() } finally { $sha.Dispose() }
    }
    return [PSCustomObject]@{ biosUuid = $uuid; moboSerial = $mobo; lanMac = $mac; ssdSerial = $ssd; fpHash = $hash }
}

function Test-VmxIsAlive([string]$VmxPath) {
    if ([string]::IsNullOrWhiteSpace($VmxPath)) { return $false }
    $tailKey = ""
    try {
        $pDir = Split-Path -Leaf (Split-Path -Parent $VmxPath)
        $fNm  = Split-Path -Leaf $VmxPath
        if ($pDir -and $fNm) { $tailKey = "$pDir\$fNm" }
    } catch {}
    try {
        foreach ($pr0 in @(Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe' OR Name='vmware-vmx-debug.exe'" -EA SilentlyContinue)) {
            $cl0 = [string]$pr0.CommandLine
            if (-not $cl0) { continue }
            if ($cl0.IndexOf($VmxPath, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) { return $true }
            if ($tailKey -and $cl0.IndexOf($tailKey, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) { return $true }
        }
    } catch {}
    return $false
}

function Clear-DeadVmLocks([string]$VmxPath) {
    if (Test-VmxIsAlive $VmxPath) { return }
    try {
        $vd = Split-Path -Parent $VmxPath
        if ($vd -and (Test-Path -LiteralPath $vd)) {
            foreach ($lf in @(Get-ChildItem -LiteralPath $vd -Force -EA SilentlyContinue | Where-Object { $_.Name -match '(?i)\.(lck|vmss|vmx~)$' })) {
                Remove-Item -LiteralPath $lf.FullName -Recurse -Force -EA SilentlyContinue
            }
        }
    } catch {}
}

function Invoke-VmrunProc {
    param(
        [string]$VmrunPath,
        [string]$Arguments,
        [int]$TimeoutMs = 15000
    )
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $VmrunPath
    $psi.Arguments = $Arguments
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $p = [System.Diagnostics.Process]::Start($psi)
    $tO = $p.StandardOutput.ReadToEndAsync()
    $tE = $p.StandardError.ReadToEndAsync()
    $ex = $p.WaitForExit($TimeoutMs)
    if (-not $ex) { try { $p.Kill() } catch {} }
    $out = if ($ex) { try { (($tO.GetAwaiter().GetResult()) + " " + ($tE.GetAwaiter().GetResult())).Trim() } catch { "" } } else { "timeout ${TimeoutMs}ms" }
    $ec = if ($ex) { $p.ExitCode } else { -99 }
    try { $p.Dispose() } catch {}
    return [PSCustomObject]@{ ExitCode = $ec; Output = ($out -replace '\r?\n', ' ').Trim(); TimedOut = (-not $ex) }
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

function Compute-VmSlotNum([string]$disp, [string]$base, [string]$parentDir) {
    if ($disp -match '(?i)R(\d+)\s*S(\d+)') {
        return ([int]$Matches[1] - 1) * 9 + [int]$Matches[2]
    }
    if ($disp -match '(?i)(?:^|[\s\-_|])VMP?\s*(\d+)') { return [int]$Matches[1] }
    if ($base -match '(?i)R(\d+)\s*S(\d+)') {
        return ([int]$Matches[1] - 1) * 9 + [int]$Matches[2]
    }
    if ($base -match '(\d+)') { return [int]$Matches[1] }
    if ($parentDir -match '(\d+)') { return [int]$Matches[1] }
    return 9999
}

function New-VmEntryObj([string]$VmxPath, [bool]$IsRunning) {
    $base = [System.IO.Path]::GetFileNameWithoutExtension($VmxPath)
    $disp = $base; $mac = ""
    try {
        foreach ($ln in [System.IO.File]::ReadAllLines($VmxPath, [System.Text.Encoding]::Default)) {
            if ($ln -match '^\s*displayName\s*=\s*"([^"]+)"') { $disp = Clean-DispName $Matches[1] }
            elseif ($ln -match '^\s*ethernet0\.(generatedAddress|address)\s*=\s*"([^"]+)"') {
                $candMac = ($Matches[2] -replace '[^0-9A-Fa-f]', '').ToUpperInvariant()
                if ($candMac.Length -eq 12) { $mac = $candMac }
            }
        }
    } catch {}
    $parentDir = Split-Path -Leaf (Split-Path -Parent $VmxPath)
    $vmNum = Compute-VmSlotNum $disp $base $parentDir
    return [PSCustomObject]@{
        VmNum        = $vmNum
        BaseName     = $base
        DisplayName  = $disp
        VmxPath      = $VmxPath
        Mac          = $mac
        IsRunning    = $IsRunning
        WasRunning   = $IsRunning
        Kode         = ""
        IdpwRaw      = ""
        Source       = ""
        LastError    = ""
    }
}

function Read-LocalSnapPongCache([string]$snapDir, [string]$pongsDir) {
    $snapByMac = @{}; $snapByVm = @{}
    if ($snapDir -and (Test-Path -LiteralPath $snapDir)) {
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
    if ($pongsDir -and (Test-Path -LiteralPath $pongsDir)) {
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
    return [PSCustomObject]@{ SnapByMac = $snapByMac; SnapByVm = $snapByVm; PongByMac = $pongByMac; PongByVm = $pongByVm }
}

function Invoke-PullBatchFromRunningVms {
    param(
        [string]$VmrunPath,
        [object[]]$BatchVms,
        [string]$HostVbsPath,
        [string]$TmpWorkDir,
        [string]$SourceTag = "LIVE_VM",
        [int]$VmrunTimeoutMs = 15000
    )
    $okList = @()
    if (-not $BatchVms -or $BatchVms.Count -eq 0) { return $okList }

    # 1. Copy VBS to guest (paralel)
    $cJobs = @()
    foreach ($v in $BatchVms) {
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $VmrunPath
        $psi.Arguments = "-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$($v.VmxPath)`" `"$HostVbsPath`" `"C:\Windows\Temp\_pb_bak_dump.vbs`""
        $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
        $pr = [System.Diagnostics.Process]::Start($psi)
        $cJobs += [PSCustomObject]@{ Vm = $v; Proc = $pr; Out = $pr.StandardOutput.ReadToEndAsync(); Err = $pr.StandardError.ReadToEndAsync() }
    }
    $copied = @()
    foreach ($j in $cJobs) {
        $ex = $j.Proc.WaitForExit($VmrunTimeoutMs)
        if (-not $ex) { try { $j.Proc.Kill() } catch {} }
        $out = if ($ex) { try { (($j.Out.GetAwaiter().GetResult()) + " " + ($j.Err.GetAwaiter().GetResult())).Trim() } catch { "" } } else { "copy timeout" }
        $ec = if ($ex) { $j.Proc.ExitCode } else { -99 }
        try { $j.Proc.Dispose() } catch {}
        if ($ec -eq 0) {
            $copied += $j.Vm
        } else {
            $j.Vm.LastError = ($out -replace '\r?\n', ' ').Trim()
        }
    }
    if ($copied.Count -eq 0) { return $okList }

    # 2. Run VBS inside guest (paralel)
    $rJobs = @()
    foreach ($v in $copied) {
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $VmrunPath
        $psi.Arguments = "-T ws -gu Administrator -gp `"`" runProgramInGuest `"$($v.VmxPath)`" `"C:\Windows\System32\cscript.exe`" //nologo `"C:\Windows\Temp\_pb_bak_dump.vbs`""
        $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
        $pr = [System.Diagnostics.Process]::Start($psi)
        $rJobs += [PSCustomObject]@{ Vm = $v; Proc = $pr; Out = $pr.StandardOutput.ReadToEndAsync(); Err = $pr.StandardError.ReadToEndAsync() }
    }
    $ran = @()
    foreach ($j in $rJobs) {
        $ex = $j.Proc.WaitForExit($VmrunTimeoutMs)
        if (-not $ex) { try { $j.Proc.Kill() } catch {} }
        $out = if ($ex) { try { (($j.Out.GetAwaiter().GetResult()) + " " + ($j.Err.GetAwaiter().GetResult())).Trim() } catch { "" } } else { "run timeout" }
        $ec = if ($ex) { $j.Proc.ExitCode } else { -99 }
        try { $j.Proc.Dispose() } catch {}
        if ($ec -eq 0) {
            $ran += $j.Vm
        } else {
            $j.Vm.LastError = ($out -replace '\r?\n', ' ').Trim()
        }
    }
    if ($ran.Count -eq 0) { return $okList }

    # 3. Pull dump back to host (paralel)
    $gJobs = @()
    $gIdx = 0
    foreach ($v in $ran) {
        $gIdx++
        $dstDump = Join-Path $TmpWorkDir ("dump_" + $gIdx + "_" + $v.VmNum + "_" + ([Guid]::NewGuid().ToString("N").Substring(0, 6)) + ".txt")
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $VmrunPath
        $psi.Arguments = "-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$($v.VmxPath)`" `"C:\Windows\Temp\_pb_bak_dump.txt`" `"$dstDump`""
        $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
        $pr = [System.Diagnostics.Process]::Start($psi)
        $gJobs += [PSCustomObject]@{ Vm = $v; Proc = $pr; Dump = $dstDump; Out = $pr.StandardOutput.ReadToEndAsync(); Err = $pr.StandardError.ReadToEndAsync() }
    }
    foreach ($j in $gJobs) {
        $ex = $j.Proc.WaitForExit($VmrunTimeoutMs)
        if (-not $ex) { try { $j.Proc.Kill() } catch {} }
        $out = if ($ex) { try { (($j.Out.GetAwaiter().GetResult()) + " " + ($j.Err.GetAwaiter().GetResult())).Trim() } catch { "" } } else { "pull timeout" }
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
                $j.Vm.Source = $SourceTag
                $j.Vm.LastError = ""
                $okList += $j.Vm
            } else {
                $j.Vm.LastError = "dump marker missing"
            }
        } else {
            $j.Vm.LastError = ($out -replace '\r?\n', ' ').Trim()
        }
    }
    return $okList
}

function Install-BackupDesktopButton {
    param(
        [string]$BotRoot,
        [string]$HostDir,
        [string[]]$DesktopDirs,
        [string]$HubUrl
    )
    try {
        if (-not (Test-Path -LiteralPath $HostDir)) { New-Item -ItemType Directory -Path $HostDir -Force | Out-Null }
        $localPs1 = Join-Path $HostDir "BACKUP_PC_SNAPSHOT.ps1"
        $selfPath = $PSCommandPath
        if ($selfPath -and (Test-Path -LiteralPath $selfPath)) {
            $normSelf = Normalize-FullPath $selfPath
            $normDest = Normalize-FullPath $localPs1
            if ($normSelf -ne $normDest) {
                Copy-Item -LiteralPath $selfPath -Destination $localPs1 -Force -EA SilentlyContinue
            }
        }
        $batBody = @"
@echo off
title 1-KLIK BACKUP PC (VM NYALA / MATI -> DASHBOARD + NOTICE)
net session >nul 2>&1
if %errorLevel% neq 0 (
    powershell -NoProfile -Command "Start-Process '%~f0' -Verb RunAs"
    exit /b
)
echo ============================================================================
echo   1-KLIK BACKUP PC (OTOMATIS VM NYALA ^& MATI -^> DASHBOARD + POPUP NOTICE)
echo ============================================================================
powershell -NoProfile -ExecutionPolicy Bypass -Command "[Net.ServicePointManager]::SecurityProtocol=[Net.SecurityProtocolType]::Tls12; `$dst='$localPs1'; `$tmp=Join-Path ([System.IO.Path]::GetFullPath(`$env:TEMP)) 'PB_BAK_1KLIK.ps1'; try { `$u=('$HubUrl/install/raw/backup?t=' + ([DateTimeOffset]::UtcNow.ToUnixTimeSeconds())); Invoke-WebRequest -Uri `$u -OutFile `$tmp -UseBasicParsing -TimeoutSec 12; if ((Get-Item -LiteralPath `$tmp).Length -gt 2000) { `$dDir=Split-Path -Parent `$dst; if (`$dDir -and -not (Test-Path -LiteralPath `$dDir)) { New-Item -ItemType Directory -Path `$dDir -Force | Out-Null }; Copy-Item -LiteralPath `$tmp -Destination `$dst -Force -EA SilentlyContinue; `$run=`$tmp } else { `$run=`$dst } } catch { `$run=`$dst }; if (Test-Path -LiteralPath `$run) { & `$run -Note '1-Klik Backup Desktop' -HubHttpUrl '$HubUrl' -ShowNotice } else { Write-Host '[ERROR] File backup tidak ditemukan dan tidak ada koneksi server!' -ForegroundColor Red }; try { if ([System.IO.File]::Exists(`$tmp)) { [System.IO.File]::Delete(`$tmp) } } catch {}"
echo.
pause
"@
        $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
        if ($BotRoot -and (Test-Path -LiteralPath $BotRoot)) {
            [System.IO.File]::WriteAllText((Join-Path $BotRoot "BACKUP_PC_1KLIK.bat"), $batBody, $utf8NoBom)
        }
        $writtenDesks = @()
        foreach ($dd in $DesktopDirs) {
            if ($dd -and (Test-Path -LiteralPath $dd)) {
                $targetBat = Join-Path $dd "BACKUP_PC_1KLIK.bat"
                [System.IO.File]::WriteAllText($targetBat, $batBody, $utf8NoBom)
                $writtenDesks += $targetBat
            }
        }
        if ($writtenDesks.Count -gt 0) {
            Write-Output "[TOOL] Tombol 1-Klik 'BACKUP_PC_1KLIK.bat' terpasang di Desktop: $($writtenDesks -join ', ')"
        }
    } catch {
        Write-Output "[WARN] Gagal pasang tombol Desktop: $($_.Exception.Message)"
    }
}

# === 0. Resolve Path User Asli & Konfigurasi Host ===
$envInfo   = Resolve-OperatorProfiles
$docsDir   = $envInfo.DocsDir
$botRoot   = Join-Path $docsDir "VMwareBot"
$hostDir   = Join-Path $botRoot "Host"
$cfgPath   = Join-Path $hostDir "config.ini"
$queueDir  = Join-Path $botRoot "queue"
$snapDir   = Join-Path $queueDir "snapshots"
$pongsDir  = Join-Path $queueDir "pongs"
$bakLocal  = Join-Path $hostDir "backups"
if (-not (Test-Path -LiteralPath $bakLocal)) { New-Item -ItemType Directory -Path $bakLocal -Force | Out-Null }

$pcName      = ""
$stage       = ""
$cfgHubWs    = ""
$cfgSecret   = ""
$scanFolders = @()

if (Test-Path -LiteralPath $cfgPath) {
    foreach ($ln in [System.IO.File]::ReadAllLines($cfgPath, [System.Text.Encoding]::UTF8)) {
        $t = $ln.Trim()
        if ($t -match '^(PcName|PCName|HostName|HostLabel)\s*=\s*(.+)$') { $pcName = $Matches[2].Trim() }
        elseif ($t -match '^Stage\s*=\s*(.+)$') { $stage = $Matches[1].Trim() }
        elseif ($t -match '^HubWsUrl\s*=\s*(.+)$') { $cfgHubWs = $Matches[1].Trim() }
        elseif ($t -match '^ScanFolders\s*=\s*(.+)$') {
            foreach ($sf in ($Matches[1] -split '[;,]')) {
                $sft = $sf.Trim().Trim('"')
                if ($sft) { $scanFolders += $sft }
            }
        }
        elseif ($t -match '^(HubSecret|SecretToken)\s*=\s*(.+)$') {
            if (-not $cfgSecret -or $Matches[1] -eq "HubSecret") { $cfgSecret = $Matches[2].Trim() }
        }
    }
}

if (-not $HubSecret) { $HubSecret = if ($cfgSecret) { $cfgSecret } else { $DEFAULT_HUB_SECRET } }
if (-not $HubHttpUrl -and $cfgHubWs) {
    $u = $cfgHubWs -replace '^wss://', 'https://' -replace '^ws://', 'http://'
    $u = $u -replace '/ws/agent.*$', ''
    $HubHttpUrl = $u.TrimEnd('/')
}
if (-not $HubHttpUrl) { $HubHttpUrl = $DEFAULT_HUB_URL }
$HubHttpUrl = $HubHttpUrl.TrimEnd('/')

if ($InstallShortcut) {
    Install-BackupDesktopButton -BotRoot $botRoot -HostDir $hostDir -DesktopDirs $envInfo.Desktops -HubUrl $HubHttpUrl
}

# Identifikasi Nama PC secara akurat (Override -> config.ini -> KTP Fisik Hub -> Komputer)
if (-not [string]::IsNullOrWhiteSpace($PcNameOverride)) {
    $pcName = $PcNameOverride.Trim()
}
if ([string]::IsNullOrWhiteSpace($pcName)) {
    try {
        $fp = Get-LocalHwFingerprintQuick
        if ($fp -and ($fp.fpHash -or $fp.lanMac -or $fp.biosUuid)) {
            $idBody = @{
                action     = "lookup"
                biosUuid   = $fp.biosUuid
                moboSerial = $fp.moboSerial
                lanMac     = $fp.lanMac
                ssdSerial  = $fp.ssdSerial
                fpHash     = $fp.fpHash
            } | ConvertTo-Json -Compress
            $idResp = Invoke-RestMethod -Uri "$HubHttpUrl/api/agent/identify" -Method Post -Headers @{ "x-hub-secret" = $HubSecret } -ContentType "application/json; charset=utf-8" -Body $idBody -TimeoutSec 8
            if ($idResp -and $idResp.ok -and $idResp.matched -and $idResp.pcName) {
                $pcName = ([string]$idResp.pcName).Trim()
                Write-Output "[KTP FISIK] Identitas PC dikenali otomatis dari Hub: $pcName ($($idResp.matchedBy))"
            }
        }
    } catch {}
}

# Ekstrak Nama Clan aktif dari Documents\_Single X-Code AIO.mcr
$clanName = ""
$mcrPath = Join-Path $docsDir "_Single X-Code AIO.mcr"
if (Test-Path -LiteralPath $mcrPath) {
    try {
        $fs = New-Object System.IO.FileStream($mcrPath, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
        $sr = New-Object System.IO.StreamReader($fs, [System.Text.Encoding]::UTF8)
        try {
            $seenLbl = $false; $afterLbl = 0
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

# === 1. Deteksi VM AKTIF / STANDBY DI VMWARE WORKSTATION (v2.1: 0% Scan Disk Liar, Anti Master/Cadangan!) ===
$vmrun = Resolve-Vmrun
$vms = New-Object 'System.Collections.Generic.List[object]'
$seenVmx = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
$runningSet = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
$skippedReasons = New-Object 'System.Collections.Generic.List[string]'
$selectedFolderNames = New-Object 'System.Collections.Generic.List[string]'
$discoverySource = "WORKSTATION"

function Test-IsIgnoredFolderName([string]$name) {
    if ([string]::IsNullOrWhiteSpace($name)) { return $false }
    $s = $name.Trim().ToLowerInvariant()
    if ($s -match 'cadangan|cadang|backup|master|template|nonaktif|non-aktif|sampah|rusak|arsip|archive|kosong|unused|dummy|mentah') { return $true }
    if ($s -match '(^|[\s_\-\./\\|])(bak|off|mati|hapus|old|lama|sisa|base|clone|raw|test|uji|simpan|contoh)($|[\s_\-\./\\|])') { return $true }
    return $false
}

function Test-IsIgnoredVmName([string]$dispName, [string]$vmxPath) {
    $base = if ($vmxPath) { [System.IO.Path]::GetFileNameWithoutExtension($vmxPath) } else { "" }
    $pDir = if ($vmxPath) { Split-Path -Leaf (Split-Path -Parent $vmxPath) } else { "" }
    $s = ("$dispName $base $pDir").Trim().ToLowerInvariant()
    if ($s -match 'cadangan|cadang|backup|master|template|sampah|kosong|nonaktif|arsip|archive|dummy|mentah') { return $true }
    if ($s -match '(^|[\s_\-\./\\|])(00|bak|rusak|mati|off|test|uji|base|clone|raw|sisa|old|lama|simpan)($|[\s_\-\./\\|])') { return $true }
    return $false
}

function Test-IsRoomFolderName([string]$name) {
    if ([string]::IsNullOrWhiteSpace($name)) { return $false }
    return ($name.Trim() -match '(?i)^(room\s*\d+|r\s*\d+|ruang\s*\d+)$')
}

function Test-IsTbFolderName([string]$name) {
    if ([string]::IsNullOrWhiteSpace($name)) { return $false }
    return ($name.Trim() -match '(?i)(^|[\s_\-])tb(\d*|[\s_\-]|$)')
}

# 1A. VM yang sedang NYALA (vmware-vmx.exe) -> SELALU diikutkan (0% restart!)
foreach ($p in @(Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe' OR Name='vmware-vmx-debug.exe'" -EA SilentlyContinue)) {
    $cl = [string]$p.CommandLine
    $m = [regex]::Match($cl, '"([^"]+\.vmx)"', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
    if (-not $m.Success) { $m = [regex]::Match($cl, '([A-Za-z]:\\[^\s"]+\.vmx)', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase) }
    if ($m.Success) {
        $vp = Normalize-FullPath $m.Groups[1].Value
        if ($vp -and (Test-Path -LiteralPath $vp) -and $seenVmx.Add($vp)) {
            $null = $runningSet.Add($vp)
            $vms.Add((New-VmEntryObj -VmxPath $vp -IsRunning $true))
        }
    }
}

# 1B. VM STANDBY di VMware Workstation (inventory.vmls — persis tampilan Library Workstation!)
$invFoundAndParsed = $false
$invTotalEntries = 0
if (-not $RunningOnly) {
    $vmlsCandidates = New-Object 'System.Collections.Generic.List[string]'
    foreach ($pr in $envInfo.Profiles) {
        $vmlsCandidates.Add((Join-Path $pr "AppData\Roaming\VMware\inventory.vmls"))
    }
    if ($env:APPDATA) { $vmlsCandidates.Add((Join-Path $env:APPDATA "VMware\inventory.vmls")) }

    $seenVmls = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    $bestVmls = $null
    $bestScore = -1

    foreach ($vmls in $vmlsCandidates) {
        $nv = Normalize-FullPath $vmls
        if (-not $nv -or -not $seenVmls.Add($nv) -or -not (Test-Path -LiteralPath $nv)) { continue }
        try {
            $lines = [System.IO.File]::ReadAllLines($nv, [System.Text.Encoding]::Default)
            $entries = @{}
            foreach ($ln in $lines) {
                if ($ln -match '^(vmlist\d+)\.([A-Za-z0-9_]+)\s*=\s*"(.*)"\s*$') {
                    $eid = $Matches[1]; $ek = $Matches[2]; $ev = $Matches[3]
                    if (-not $entries.ContainsKey($eid)) { $entries[$eid] = @{} }
                    $entries[$eid][$ek] = $ev
                }
            }
            $validCnt = 0; $runMatch = 0
            foreach ($props in $entries.Values) {
                $cp = if ($props.ContainsKey("config")) { ([string]$props["config"]).Trim() } else { "" }
                if ($cp -and $cp.EndsWith(".vmx", [System.StringComparison]::OrdinalIgnoreCase)) {
                    $fp = Normalize-FullPath $cp
                    if ($fp -and (Test-Path -LiteralPath $fp)) {
                        $validCnt++
                        if ($runningSet.Contains($fp)) { $runMatch++ }
                    }
                }
            }
            $score = ($runMatch * 1000) + $validCnt
            if ($validCnt -gt 0 -and $score -gt $bestScore) {
                $bestScore = $score
                $bestVmls = [PSCustomObject]@{ Path = $nv; Entries = $entries; ValidCount = $validCnt }
            }
        } catch {}
    }

    if ($bestVmls) {
        $invFoundAndParsed = $true
        $invTotalEntries = $bestVmls.ValidCount
        $entries = $bestVmls.Entries

        # Map seluruh folder Workstation (termasuk nested parent chain!)
        $folderMap = @{}
        foreach ($props in $entries.Values) {
            $cp   = if ($props.ContainsKey("config"))      { ([string]$props["config"]).Trim() }      else { "" }
            $tp   = if ($props.ContainsKey("Type"))        { ([string]$props["Type"]).Trim() }        else { "" }
            $iid  = if ($props.ContainsKey("ItemID"))      { ([string]$props["ItemID"]).Trim() }      else { "" }
            $pid0 = if ($props.ContainsKey("ParentID"))    { ([string]$props["ParentID"]).Trim() }    else { "" }
            $dn   = if ($props.ContainsKey("DisplayName")) { Clean-DispName ([string]$props["DisplayName"]) } else { "" }
            $uu   = if ($props.ContainsKey("UUID"))        { ([string]$props["UUID"]).Trim() }        else { "" }
            $isFld = ($tp -eq "2") -or ($cp -match '(?i)^folder') -or ($uu -match '(?i)^folder:') -or [string]::IsNullOrEmpty($cp)
            if ($isFld -and $iid -and $dn) {
                $folderMap[$iid] = [PSCustomObject]@{ Id = $iid; Name = $dn; ParentId = $pid0 }
            }
        }

        $getFolderChain = {
            param([string]$startParent)
            $chain = New-Object 'System.Collections.Generic.List[string]'
            $cur = $startParent
            $guard = 0
            $vis = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
            while ($cur -and $folderMap.ContainsKey($cur) -and $guard -lt 12 -and $vis.Add($cur)) {
                $fObj = $folderMap[$cur]
                $chain.Insert(0, $fObj.Name)
                $cur = $fObj.ParentId
                $guard++
            }
            return $chain.ToArray()
        }

        $byFolder = @{}
        $rootItems = New-Object 'System.Collections.Generic.List[object]'
        $seenInv = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)

        foreach ($props in $entries.Values) {
            $cp   = if ($props.ContainsKey("config"))      { ([string]$props["config"]).Trim() }      else { "" }
            $pid0 = if ($props.ContainsKey("ParentID"))    { ([string]$props["ParentID"]).Trim() }    else { "" }
            $dn   = if ($props.ContainsKey("DisplayName")) { Clean-DispName ([string]$props["DisplayName"]) } else { "" }
            if (-not $cp -or -not $cp.EndsWith(".vmx", [System.StringComparison]::OrdinalIgnoreCase)) { continue }
            $fp = Normalize-FullPath $cp
            if (-not $fp -or -not (Test-Path -LiteralPath $fp) -or -not $seenInv.Add($fp)) { continue }
            if (-not $dn) { $dn = [System.IO.Path]::GetFileNameWithoutExtension($fp) }

            $chain = @(& $getFolderChain $pid0)
            $item = [PSCustomObject]@{
                VmxPath     = $fp
                DisplayName = $dn
                FolderChain = $chain
                LeafFolder  = if ($chain.Count -gt 0) { $chain[$chain.Count - 1] } else { "" }
                IsRunning   = $runningSet.Contains($fp)
            }

            if ($chain.Count -gt 0) {
                $fKey = ($chain -join " / ")
                if (-not $byFolder.ContainsKey($fKey)) {
                    $anyIgn = $false
                    foreach ($cn in $chain) { if (Test-IsIgnoredFolderName $cn) { $anyIgn = $true; break } }
                    $byFolder[$fKey] = [PSCustomObject]@{
                        Key          = $fKey
                        LeafName     = $item.LeafFolder
                        IsIgnored    = $anyIgn
                        RunningCount = 0
                        Items        = (New-Object 'System.Collections.Generic.List[object]')
                    }
                }
                $byFolder[$fKey].Items.Add($item)
                if ($item.IsRunning) { $byFolder[$fKey].RunningCount++ }
            } else {
                $rootItems.Add($item)
            }
        }

        # Filter eksplisit -Folders jika diberikan user
        $explicitSet = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
        if (-not [string]::IsNullOrWhiteSpace($Folders)) {
            foreach ($pf in ($Folders -split '[,;|]')) {
                $pft = $pf.Trim()
                if ($pft) { $null = $explicitSet.Add($pft) }
            }
        }

        $nonIgnoredFolders = New-Object 'System.Collections.Generic.List[object]'
        foreach ($fg in $byFolder.Values) {
            if ($explicitSet.Count -gt 0) {
                if ($explicitSet.Contains($fg.LeafName) -or $explicitSet.Contains($fg.Key)) {
                    $nonIgnoredFolders.Add($fg)
                } else {
                    $skippedReasons.Add("Folder '$($fg.Key)' ($($fg.Items.Count) VM) [di luar filter -Folders]")
                }
            } elseif ($fg.IsIgnored) {
                $stopCnt = $fg.Items.Count - $fg.RunningCount
                if ($stopCnt -gt 0) {
                    $skippedReasons.Add("Folder '$($fg.Key)' ($stopCnt VM mati) [folder cadangan/master/nonaktif]")
                }
            } else {
                $nonIgnoredFolders.Add($fg)
            }
        }

        $chosenStopped = New-Object 'System.Collections.Generic.List[object]'
        if ($nonIgnoredFolders.Count -gt 0) {
            # Ada folder aktif di Workstation -> VM mati tercecer di luar folder (root My Computer) diabaikan!
            $strayRootStop = @($rootItems | Where-Object { -not $_.IsRunning })
            if ($strayRootStop.Count -gt 0) {
                $skippedReasons.Add("$($strayRootStop.Count) VM mati di luar folder (root My Computer) [diabaikan]")
            }

            $activeRunningFolders = @($nonIgnoredFolders | Where-Object { $_.RunningCount -gt 0 })
            $activeHasRoomPattern = $false
            foreach ($af in $activeRunningFolders) { if (Test-IsRoomFolderName $af.LeafName) { $activeHasRoomPattern = $true; break } }

            $targetFolders = New-Object 'System.Collections.Generic.List[object]'
            if ($explicitSet.Count -eq 0 -and (-not $AllFolders) -and $activeRunningFolders.Count -gt 0 -and $runningSet.Count -ge 6) {
                # Mode cerdas: sudah ada folder aktif yang berjalan (>= 6 VM nyala) -> hindari ikut membangunkan folder lama/arsip lain yang 100% mati!
                foreach ($fg in $nonIgnoredFolders) {
                    if ($fg.RunningCount -gt 0) {
                        $targetFolders.Add($fg)
                    } elseif ((Test-IsTbFolderName $fg.LeafName) -and $fg.Items.Count -le 8) {
                        $targetFolders.Add($fg)
                    } elseif ($activeHasRoomPattern -and (Test-IsRoomFolderName $fg.LeafName)) {
                        $targetFolders.Add($fg)
                    } else {
                        $skippedReasons.Add("Folder '$($fg.Key)' ($($fg.Items.Count) VM, 0 menyala) [folder non-aktif karena folder lain sedang jalan]")
                    }
                }
            } else {
                foreach ($fg in $nonIgnoredFolders) { $targetFolders.Add($fg) }
            }

            foreach ($tf in $targetFolders) {
                $selectedFolderNames.Add("$($tf.Key) ($($tf.Items.Count) VM)")
                foreach ($it in $tf.Items) {
                    if ($it.IsRunning) { continue }
                    if (Test-IsIgnoredVmName $it.DisplayName $it.VmxPath) {
                        $skippedReasons.Add("VM '$($it.DisplayName)' [nama master/cadangan/00]")
                        continue
                    }
                    $chosenStopped.Add($it)
                }
            }
        } elseif ($rootItems.Count -gt 0) {
            # PC tanpa folder (semua VM di root My Computer, mis. PC 3-Room VM 1..27)
            $selectedFolderNames.Add("My Computer ($($rootItems.Count) VM)")
            foreach ($it in $rootItems) {
                if ($it.IsRunning) { continue }
                if (Test-IsIgnoredVmName $it.DisplayName $it.VmxPath) {
                    $skippedReasons.Add("VM '$($it.DisplayName)' [nama master/cadangan/00]")
                    continue
                }
                $chosenStopped.Add($it)
            }
        }

        foreach ($stIt in $chosenStopped) {
            if ($seenVmx.Add($stIt.VmxPath)) {
                $vms.Add((New-VmEntryObj -VmxPath $stIt.VmxPath -IsRunning $false))
            }
        }
    }

    # 1C. Fallback scan disk HANYA jika -AllDisk diaktifkan ATAU inventory.vmls kosong & 0 VM menyala!
    if ($AllDisk -or ((-not $invFoundAndParsed) -and $vms.Count -eq 0)) {
        $discoverySource = if ($AllDisk) { "ALL_DISK (Manual)" } else { "DISK_FALLBACK (inventory.vmls kosong)" }
        $dirScanList = New-Object 'System.Collections.Generic.List[string]'
        $seenDirs = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
        $addScanDir = {
            param([string]$d)
            $nd = Normalize-FullPath $d
            if ($nd -and (Test-Path -LiteralPath $nd) -and $seenDirs.Add($nd)) { $dirScanList.Add($nd) }
        }
        foreach ($sf in $scanFolders) { & $addScanDir $sf }
        if ($dirScanList.Count -eq 0) {
            foreach ($sd in @(
                (Join-Path $docsDir "Virtual Machines"),
                (Join-Path $docsDir "Virtual Machine"),
                "D:\Virtual Machines", "D:\Virtual Machine",
                "C:\Virtual Machines", "C:\Virtual Machine",
                "E:\Virtual Machines", "F:\Virtual Machines",
                "D:\VM", "E:\VM", "C:\VM"
            )) {
                if ($sd -and (Test-Path -LiteralPath $sd)) {
                    $hasVmx = Get-ChildItem -LiteralPath $sd -Filter "*.vmx" -Recurse -Depth 2 -EA SilentlyContinue | Select-Object -First 1
                    if ($hasVmx) { & $addScanDir $sd; if (-not $AllDisk) { break } }
                }
            }
        }
        foreach ($sd in $dirScanList) {
            try {
                foreach ($vf in @(Get-ChildItem -LiteralPath $sd -Filter "*.vmx" -Recurse -Depth 2 -EA SilentlyContinue)) {
                    if ($vf.Extension -ine ".vmx") { continue }
                    $vp = Normalize-FullPath $vf.FullName
                    if (-not $vp -or $seenVmx.Contains($vp)) { continue }
                    if ($vp -match '(?i)\\(\$RECYCLE\.BIN|System Volume Information|recycle|trash)\\') { continue }
                    $bn = [System.IO.Path]::GetFileNameWithoutExtension($vp)
                    if ((-not $AllDisk) -and (Test-IsIgnoredVmName $bn $vp)) {
                        $skippedReasons.Add("VM disk '$bn' [nama master/cadangan/00]")
                        continue
                    }
                    if ($seenVmx.Add($vp)) {
                        $vms.Add((New-VmEntryObj -VmxPath $vp -IsRunning $false))
                    }
                }
            } catch {}
        }
    }
} else {
    $discoverySource = "RUNNING_ONLY"
}

$allVms = @($vms.ToArray() | Sort-Object VmNum, BaseName)

# Fallback nama PC dari nama VM (misal PC4R1S1 -> PC 4) jika config.ini & KTP belum ada
if ([string]::IsNullOrWhiteSpace($pcName)) {
    $inferredPc = ""
    foreach ($v in $allVms) {
        if ($v.DisplayName -match '(?i)\bPC\s*(\d{1,2})\s*R\d+S\d+') {
            $inferredPc = "PC " + $Matches[1]
            break
        }
    }
    $pcName = if ($inferredPc) { $inferredPc } else { $env:COMPUTERNAME }
}

$runningVms = @($allVms | Where-Object { $_.WasRunning })
$stoppedVms = @($allVms | Where-Object { -not $_.WasRunning })

Write-Output "======================================================================"
Write-Output "  BACKUP SNAPSHOT PC v2.1 ($pcName | SMART WORKSTATION-ONLY)"
Write-Output "  Sumber VM : $discoverySource $(if ($selectedFolderNames.Count -gt 0) { '| ' + ($selectedFolderNames.ToArray() -join ', ') } else { '' })"
Write-Output "  Total VM  : $($allVms.Count) ($($runningVms.Count) NYALA | $($stoppedVms.Count) MATI STANDBY) | Clan: $(if ($clanName) { $clanName } else { '-' })"
if ($skippedReasons.Count -gt 0) {
    Write-Output "  Dilewati  : $($skippedReasons.Count) item cadangan/master/non-aktif (0% scan disk liar!)"
    foreach ($sr in ($skippedReasons.ToArray() | Select-Object -First 6)) {
        Write-Output "              - $sr"
    }
}
Write-Output "======================================================================"

if ($allVms.Count -eq 0) {
    Write-Output "[WARN] Tidak ditemukan satu pun VM (nyala maupun mati) di PC ini!"
}

# === 2. Siapkan VBScript Dump Guest ===
$tmpWork = Join-Path ([System.IO.Path]::GetFullPath($env:TEMP)) ("pb_backup_" + (Get-Date -Format "yyyyMMdd_HHmmss") + "_" + ([Guid]::NewGuid().ToString("N").Substring(0, 5)))
[System.IO.Directory]::CreateDirectory($tmpWork) | Out-Null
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

$liveRunningOk = 0
$liveOffBootOk = 0
$fallbackSnap  = 0

# === 3. FASE A — Baca Semua VM yang SEDANG NYALA (0 Restart, 6 paralel + retry 1x!) ===
if ($vmrun -and $runningVms.Count -gt 0) {
    Write-Output "[1/5] Membaca LIVE $($runningVms.Count) VM yang sedang NYALA (6 paralel, 0 VM restart)..."
    for ($i = 0; $i -lt $runningVms.Count; $i += 6) {
        $endIdx = [Math]::Min($i + 5, $runningVms.Count - 1)
        $batch = @($runningVms[$i..$endIdx])
        $got = @(Invoke-PullBatchFromRunningVms -VmrunPath $vmrun -BatchVms $batch -HostVbsPath $hostVbs -TmpWorkDir $tmpWork -SourceTag "LIVE_VM" -VmrunTimeoutMs 15000)
        $liveRunningOk += $got.Count
        Write-Output ("      Batch Nyala {0}-{1}/{2}: live_ok={3}" -f ($i + 1), ($endIdx + 1), $runningVms.Count, $liveRunningOk)
    }
    # Retry 1x bagi VM nyala yang sempat sibuk/timeout
    $retryRun = @($runningVms | Where-Object { -not $_.Source })
    if ($retryRun.Count -gt 0) {
        Write-Output "      [RETRY] Mencoba ulang $($retryRun.Count) VM nyala yang sempat sibuk..."
        Start-Sleep -Seconds 3
        for ($i = 0; $i -lt $retryRun.Count; $i += 4) {
            $endIdx = [Math]::Min($i + 3, $retryRun.Count - 1)
            $batch = @($retryRun[$i..$endIdx])
            $got = @(Invoke-PullBatchFromRunningVms -VmrunPath $vmrun -BatchVms $batch -HostVbsPath $hostVbs -TmpWorkDir $tmpWork -SourceTag "LIVE_VM" -VmrunTimeoutMs 20000)
            $liveRunningOk += $got.Count
        }
    }
} elseif ($runningVms.Count -eq 0) {
    Write-Output "[1/5] Saat ini 0 VM sedang menyala (semua VM mati -> otomatis lanjut ke Fase B rolling-batch!)."
}

# === 4. FASE B — Smart Rolling-Batch untuk VM yang SEDANG MATI (Nyalakan 4-6 VM -> Baca Live -> Matikan Kembali!) ===
if ($vmrun -and $stoppedVms.Count -gt 0 -and (-not $RunningOnly)) {
    $effBatch = if ($runningVms.Count -ge 20) { [Math]::Min(4, [Math]::Max(2, $StoppedBatchSize)) } else { [Math]::Max(2, [Math]::Min(8, $StoppedBatchSize)) }
    $totalBatches = [int][Math]::Ceiling($stoppedVms.Count / [double]$effBatch)
    Write-Output "[2/5] Menangani $($stoppedVms.Count) VM yang sedang MATI (Rolling Batch $effBatch VM x $totalBatches gelombang, ringan Anti-SSD, otomatis dimatikan kembali setelah dibaca)..."

    for ($bIdx = 0; $bIdx -lt $totalBatches; $bIdx++) {
        $sIdx = $bIdx * $effBatch
        $eIdx = [Math]::Min($sIdx + $effBatch - 1, $stoppedVms.Count - 1)
        $bVms = @($stoppedVms[$sIdx..$eIdx])
        $bNum = $bIdx + 1
        Write-Output "      [BATCH MATI $bNum/$totalBatches] Menyalakan sementara $($bVms.Count) VM (slot $($sIdx + 1)-$($eIdx + 1), nogui)..."

        $bootedByUs = New-Object 'System.Collections.Generic.List[object]'
        foreach ($v in $bVms) {
            if (Test-VmxIsAlive $v.VmxPath) {
                $v.IsRunning = $true
                continue
            }
            Clear-DeadVmLocks $v.VmxPath
            $started = $false
            for ($tr = 1; $tr -le 2; $tr++) {
                $rStart = Invoke-VmrunProc -VmrunPath $vmrun -Arguments "-T ws start `"$($v.VmxPath)`" nogui" -TimeoutMs 45000
                if (($rStart.ExitCode -eq 0 -and $rStart.Output -notmatch 'Error:') -or $rStart.Output -match 'already running|is powered on') {
                    $started = $true; break
                }
                Start-Sleep -Milliseconds 1200
                if (Test-VmxIsAlive $v.VmxPath) { $started = $true; break }
                $v.LastError = "start gagal: $($rStart.Output)"
                if ($tr -eq 1) { Clear-DeadVmLocks $v.VmxPath; Start-Sleep -Seconds 3 }
            }
            if ($started) {
                $v.IsRunning = $true
                $bootedByUs.Add($v)
            } else {
                Write-Output "        [WARN] Gagal menyalakan $($v.DisplayName): $($v.LastError)"
            }
            Start-Sleep -Milliseconds 1500
        }

        if ($bootedByUs.Count -gt 0) {
            Write-Output "        Menunggu guest VMware Tools siap pada $($bootedByUs.Count) VM (polling cerdas, max 65s)..."
            Start-Sleep -Seconds 8
            $swPoll = [System.Diagnostics.Stopwatch]::StartNew()
            $authFailCounts = @{}
            $pending = @($bootedByUs.ToArray())

            while ($pending.Count -gt 0 -and $swPoll.Elapsed.TotalSeconds -lt 65) {
                $got = @(Invoke-PullBatchFromRunningVms -VmrunPath $vmrun -BatchVms $pending -HostVbsPath $hostVbs -TmpWorkDir $tmpWork -SourceTag "LIVE_VM_OFFBOOT" -VmrunTimeoutMs 15000)
                if ($got.Count -gt 0) {
                    $liveOffBootOk += $got.Count
                    Write-Output ("        -> Terbaca LIVE {0}/{1} VM pada batch {2} ({3}s)" -f ($bootedByUs.Count - ($pending.Count - $got.Count)), $bootedByUs.Count, $bNum, [int]$swPoll.Elapsed.TotalSeconds)
                }
                $nextPend = @()
                foreach ($pv in $pending) {
                    if ($pv.Source) { continue }
                    if ($pv.LastError -match '(?i)Logon failure|empty password|account restriction|Invalid user name') {
                        $cnt = if ($authFailCounts.ContainsKey($pv.VmxPath)) { $authFailCounts[$pv.VmxPath] + 1 } else { 1 }
                        $authFailCounts[$pv.VmxPath] = $cnt
                        if ($cnt -ge 2 -and $swPoll.Elapsed.TotalSeconds -ge 20) { continue }
                    }
                    $nextPend += $pv
                }
                $pending = $nextPend
                if ($pending.Count -gt 0) { Start-Sleep -Seconds 3 }
            }
            $swPoll.Stop()

            # Matikan kembali HANYA VM yang kita nyalakan di batch ini agar kembali ke kondisi semula (MATI BERSIH!)
            Write-Output "        Mematikan kembali $($bootedByUs.Count) VM batch $bNum ke kondisi MATI bersih..."
            $softJobs = @()
            foreach ($bv in $bootedByUs) {
                if (-not (Test-VmxIsAlive $bv.VmxPath)) { $bv.IsRunning = $false; continue }
                $psi = New-Object System.Diagnostics.ProcessStartInfo
                $psi.FileName = $vmrun
                $psi.Arguments = "-T ws stop `"$($bv.VmxPath)`" soft"
                $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
                $pr = [System.Diagnostics.Process]::Start($psi)
                $softJobs += [PSCustomObject]@{ Vm = $bv; Proc = $pr }
            }
            foreach ($sj in $softJobs) {
                $ex = $sj.Proc.WaitForExit(10000)
                if (-not $ex) { try { $sj.Proc.Kill() } catch {} }
                try { $sj.Proc.Dispose() } catch {}
            }
            Start-Sleep -Seconds 2

            # Hard stop untuk yang masih hidup
            $hardJobs = @()
            foreach ($bv in $bootedByUs) {
                if (-not (Test-VmxIsAlive $bv.VmxPath)) { $bv.IsRunning = $false; continue }
                $psi = New-Object System.Diagnostics.ProcessStartInfo
                $psi.FileName = $vmrun
                $psi.Arguments = "-T ws stop `"$($bv.VmxPath)`" hard"
                $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
                $pr = [System.Diagnostics.Process]::Start($psi)
                $hardJobs += [PSCustomObject]@{ Vm = $bv; Proc = $pr }
            }
            foreach ($hj in $hardJobs) {
                $ex = $hj.Proc.WaitForExit(15000)
                if (-not $ex) { try { $hj.Proc.Kill() } catch {} }
                try { $hj.Proc.Dispose() } catch {}
            }
            Start-Sleep -Seconds 1

            # Kill exact PID hanya untuk VM batch ini yang benar-benar nyangkut, lalu bersihkan lock mati
            foreach ($bv in $bootedByUs) {
                if (Test-VmxIsAlive $bv.VmxPath) {
                    try {
                        foreach ($pr0 in @(Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe' OR Name='vmware-vmx-debug.exe'" -EA SilentlyContinue)) {
                            $cl0 = [string]$pr0.CommandLine
                            if ($cl0 -and $cl0.IndexOf($bv.VmxPath, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) {
                                Stop-Process -Id $pr0.ProcessId -Force -EA SilentlyContinue
                            }
                        }
                    } catch {}
                    Start-Sleep -Milliseconds 600
                }
                Clear-DeadVmLocks $bv.VmxPath
                $bv.IsRunning = $false
            }
            if ($bNum -lt $totalBatches) { Start-Sleep -Seconds 3 }
        }
    }
} else {
    Write-Output "[2/5] Tidak ada VM mati yang perlu diproses (semua VM sudah menyala atau mode RunningOnly)."
}

# === 5. Fallback ke .snap / .pong terbaru (setelah Fase B!) hanya untuk VM yang belum terbaca live ===
$cache = Read-LocalSnapPongCache -snapDir $snapDir -pongsDir $pongsDir
$missingNames = New-Object 'System.Collections.Generic.List[string]'
foreach ($v in $allVms) {
    if (-not $v.Source) {
        $sn = $null
        if ($v.Mac -and $cache.SnapByMac.ContainsKey($v.Mac)) { $sn = $cache.SnapByMac[$v.Mac] }
        elseif ($cache.SnapByVm.ContainsKey($v.DisplayName.ToUpperInvariant())) { $sn = $cache.SnapByVm[$v.DisplayName.ToUpperInvariant()] }
        if ($sn -and ($sn.Idpw -or $sn.Code)) {
            if (-not $v.Kode -and $sn.Code) { $v.Kode = $sn.Code }
            if (-not $v.IdpwRaw -and $sn.Idpw) { $v.IdpwRaw = $sn.Idpw }
            $v.Source = "SNAPSHOT"
            $fallbackSnap++
        } else {
            $pg = $null
            if ($v.Mac -and $cache.PongByMac.ContainsKey($v.Mac)) { $pg = $cache.PongByMac[$v.Mac] }
            elseif ($cache.PongByVm.ContainsKey($v.DisplayName.ToUpperInvariant())) { $pg = $cache.PongByVm[$v.DisplayName.ToUpperInvariant()] }
            if ($pg -and $pg.Code) {
                $v.Kode = $pg.Code
                $v.Source = "PONG_ONLY"
                $missingNames.Add("$($v.DisplayName) (ID kosong)")
            } else {
                $v.Source = "MISSING"
                $missingNames.Add($v.DisplayName)
            }
        }
    }
}

# === 6. Bangun Payload Backup Terstruktur (Room-aware) ===
$roomKeyStats = @{}
foreach ($v in $allVms) {
    $rk = Extract-RoomFromCode $v.Kode
    if ($rk -and $rk -ne "-") {
        if (-not $roomKeyStats.ContainsKey($rk)) { $roomKeyStats[$rk] = @{ Count = 0; MinVm = 9999 } }
        $roomKeyStats[$rk].Count++
        if ($v.VmNum -lt $roomKeyStats[$rk].MinVm) { $roomKeyStats[$rk].MinVm = $v.VmNum }
    }
}
$useRoomKeyGrouping = ($roomKeyStats.Count -ge 2) -or ($roomKeyStats.Count -eq 1 -and $allVms.Count -le 13)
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

foreach ($v in $allVms) {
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

$noteFinal = $Note
if ([string]::IsNullOrWhiteSpace($noteFinal)) {
    $noteFinal = if ($stoppedVms.Count -gt 0) { "1-Klik Backup Hybrid ($($runningVms.Count) nyala, $($stoppedVms.Count) mati)" } else { "1-Klik Backup Live" }
}

$payloadObj = [PSCustomObject]@{
    backupId      = $backupId
    pcName        = $pcName
    note          = $noteFinal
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

# === 7. Simpan Cadangan Lokal (Documents\VMwareBot\Host\backups\ + Desktop\HASIL_BACKUP_PC saat ShowNotice) ===
Write-Output "[3/5] Menyimpan cadangan lokal (JSON + TXT) di $bakLocal..."
$jsonStr = $payloadObj | ConvertTo-Json -Depth 8
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
$localJson = Join-Path $bakLocal "$backupId.json"
$localTxt  = Join-Path $bakLocal "$backupId.txt"
[System.IO.File]::WriteAllText($localJson, $jsonStr, $utf8NoBom)

$txtLines = New-Object 'System.Collections.Generic.List[string]'
$txtLines.Add("======================================================================")
$txtLines.Add("  BACKUP PC: $pcName | Waktu: $createdAt WIB | ID: $backupId")
$txtLines.Add("  Clan: $(if ($clanName) { $clanName } else { '-' }) | VM: $($vmEntries.Count) ($jobCount JOB + $tbCount TB) | Total Akun: $totalAccs")
$txtLines.Add("  Sumber: LiveNyala=$liveRunningOk | LiveDariMati=$liveOffBootOk | Snap=$fallbackSnap | Gagal=$($missingNames.Count)")
if ($noteFinal) { $txtLines.Add("  Catatan: $noteFinal") }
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

$deskBakDir = ""
if ($ShowNotice -and $envInfo.PrimaryDesktop -and (Test-Path -LiteralPath $envInfo.PrimaryDesktop)) {
    try {
        $deskBakDir = Join-Path $envInfo.PrimaryDesktop "HASIL_BACKUP_PC"
        if (-not (Test-Path -LiteralPath $deskBakDir)) { New-Item -ItemType Directory -Path $deskBakDir -Force | Out-Null }
        [System.IO.File]::WriteAllText((Join-Path $deskBakDir "$backupId.json"), $jsonStr, $utf8NoBom)
        [System.IO.File]::WriteAllLines((Join-Path $deskBakDir "$backupId.txt"), $txtLines.ToArray(), $utf8NoBom)
    } catch {}
}

# === 8. Unggah ke PB Command Center Dashboard (Retry 2x!) ===
Write-Output "[4/5] Mengunggah backup ke PB Command Center Server ($HubHttpUrl/api/agent/backup-ingest)..."
$uploadOk = $false
$uploadErr = ""
$serverBackupId = $backupId
$bodyBytes = $utf8NoBom.GetBytes($jsonStr)
$encTok = [System.Uri]::EscapeDataString($HubSecret)
$headers = @{ "x-hub-secret" = $HubSecret }

for ($uTry = 1; $uTry -le 2; $uTry++) {
    try {
        $resp = Invoke-RestMethod -Uri "$HubHttpUrl/api/agent/backup-ingest?token=$encTok" -Method Post -Headers $headers -ContentType "application/json; charset=utf-8" -Body $bodyBytes -TimeoutSec 35
        if ($resp -and $resp.ok) {
            $uploadOk = $true
            if ($resp.backupId) { $serverBackupId = [string]$resp.backupId }
            Write-Output "      [OK] Tersimpan permanen di Server PB Command Center! (BackupID=$serverBackupId)"
            break
        } else {
            $uploadErr = "Respon server tidak OK"
        }
    } catch {
        $uploadErr = $_.Exception.Message
        if ($uTry -eq 1) {
            Write-Output "      [RETRY UPLOAD] Percobaan 1 gagal ($uploadErr), mencoba lagi dalam 3 detik..."
            Start-Sleep -Seconds 3
        }
    }
}
if (-not $uploadOk) {
    Write-Output "      [WARN] Gagal unggah ke Hub ($uploadErr) — cadangan lokal tetap 100% aman di $localJson!"
}

# Simpan file penanda status terakhir di Desktop\HASIL_BACKUP_PC
if ($deskBakDir) {
    try {
        $stFlag = if ($uploadOk -and $missingNames.Count -eq 0 -and $vmEntries.Count -gt 0) { "SUKSES_100_PERSEN_AMAN_INSTAL_ULANG" } else { "PERLU_CEK_ULANG" }
        $stBody = @(
            "STATUS        : $stFlag",
            "PC            : $pcName",
            "WAKTU         : $createdAt WIB",
            "BACKUP ID     : $serverBackupId",
            "TOTAL VM      : $($vmEntries.Count) ($jobCount JOB + $tbCount TB)",
            "TOTAL AKUN    : $totalAccs akun ID/PW",
            "SUMBER        : Nyala=$liveRunningOk | MatiAutoBaca=$liveOffBootOk | Snap=$fallbackSnap | Gagal=$($missingNames.Count)",
            "CLAN (.mcr)   : $(if ($clanName) { $clanName } else { '-' })",
            "SERVER HUB    : $(if ($uploadOk) { 'TERSIMPAN DI ' + $HubHttpUrl } else { 'GAGAL UPLOAD (' + $uploadErr + ')' })"
        )
        [System.IO.File]::WriteAllLines((Join-Path $deskBakDir "STATUS_BACKUP_TERAKHIR.txt"), $stBody, $utf8NoBom)
    } catch {}
}

try { if ([System.IO.Directory]::Exists($tmpWork)) { [System.IO.Directory]::Delete($tmpWork, $true) } } catch {}

# === 9. Ringkasan Konsol + Popup Windows Notice (jika -ShowNotice) ===
$isPerfect = ($uploadOk -and $vmEntries.Count -gt 0 -and $missingNames.Count -eq 0)
Write-Output ""
Write-Output "======================================================================"
Write-Output "  [5/5] [BACKUP SELESAI!] $pcName -> $($vmEntries.Count) VM ($jobCount JOB + $tbCount TB) | $totalAccs akun ID/PW"
Write-Output "        LiveNyala=$liveRunningOk | LiveDariMati=$liveOffBootOk | Snap=$fallbackSnap | Gagal=$($missingNames.Count) | ServerSync=$uploadOk"
if ($missingNames.Count -gt 0) {
    Write-Output "        [PERHATIAN] VM belum terbaca lengkap: $($missingNames.ToArray() -join ', ')"
}
Write-Output "======================================================================"

if ($ShowNotice) {
    try {
        if ($isPerfect) {
            [System.Media.SystemSounds]::Asterisk.Play()
        } else {
            [System.Media.SystemSounds]::Exclamation.Play()
        }
    } catch {}

    $clanShow = if ($clanName) { $clanName } else { "(tidak terdeteksi)" }
    $srvShow  = if ($uploadOk) { "TERSIMPAN DI DASHBOARD ($HubHttpUrl)" } else { "GAGAL UPLOAD ($uploadErr) - AMAN DI LOKAL!" }
    $locShow  = if ($deskBakDir) { $deskBakDir } else { $bakLocal }

    if ($isPerfect) {
        $nTitle = "SUDAH KE-BACKUP! - $pcName"
        $nFlags = 0x41040  # TopMost + SystemModal + OK + Info icon
        $nBody  = @"
BACKUP SUDAH SELESAI & TERSIMPAN DI DASHBOARD!
PC '$pcName' SUDAH AMAN untuk lanjut instal ulang.

- Nama PC        : $pcName
- Total VM       : $($vmEntries.Count) VM ($jobCount JOB + $tbCount TB)
- Total Akun     : $totalAccs akun ID/PW
- Kondisi VM     : $liveRunningOk Nyala (0 restart) | $liveOffBootOk Mati (auto-baca & matikan lagi)
- Fallback Cache : $fallbackSnap VM
- Clan (.mcr)    : $clanShow
- Backup ID      : $serverBackupId
- Waktu Backup   : $createdAt WIB
- Dashboard Hub  : $srvShow
- Salinan Lokal  : $locShow
"@
    } else {
        $nTitle = "PERINGATAN BACKUP - $pcName"
        $nFlags = 0x41030  # TopMost + SystemModal + OK + Warning icon
        $warnLines = New-Object 'System.Collections.Generic.List[string]'
        if ($vmEntries.Count -eq 0) { $warnLines.Add("- Tidak ada VM yang terdeteksi di PC ini!") }
        if (-not $uploadOk) { $warnLines.Add("- Upload ke Server Dashboard gagal: $uploadErr (cek internet, file lokal tetap aman)") }
        if ($missingNames.Count -gt 0) {
            $previewMiss = ($missingNames.ToArray() | Select-Object -First 8) -join ", "
            if ($missingNames.Count -gt 8) { $previewMiss += " (+$($missingNames.Count - 8) lainnya)" }
            $warnLines.Add("- $($missingNames.Count) VM belum terbaca lengkap: $previewMiss")
        }
        $nBody = @"
BACKUP SELESAI DENGAN CATATAN — MOHON CEK DULU SEBELUM FORMAT!

$($warnLines.ToArray() -join "`r`n")

- Nama PC        : $pcName
- Total VM       : $($vmEntries.Count) VM ($jobCount JOB + $tbCount TB)
- Total Akun     : $totalAccs akun ID/PW
- Kondisi VM     : $liveRunningOk Nyala | $liveOffBootOk Mati (auto-baca) | $fallbackSnap Snap
- Backup ID      : $serverBackupId
- Dashboard Hub  : $srvShow
- Salinan Lokal  : $locShow
"@
    }

    try {
        $wsh = New-Object -ComObject WScript.Shell
        $null = $wsh.Popup($nBody, 0, $nTitle, $nFlags)
    } catch {
        Write-Output "[NOTICE] $nTitle"
        Write-Output $nBody
    }
}

exit 0
