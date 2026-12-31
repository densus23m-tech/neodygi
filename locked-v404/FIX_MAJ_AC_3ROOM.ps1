<#
.SYNOPSIS
    FIX_MAJ_AC_3ROOM.ps1 v1.0 — Penataan presisi 3 Room (27 VM) untuk PC MAJ A & PC MAJ C:
    - 0% menyentuh C:\ID\idpw.txt (seluruh akun JOB & TB 100% utuh!)
    - Memindahkan Room 1 & Room 3 PC MAJ A dari public 057 (penuh) ke channel sepi (034 & 038) sambil membiarkan Room 2 (035) jalan nonstop!
    - Menyeragamkan 3 Room PC MAJ C ke PW unik Anti-Bentrok Hub (051 PW2017, 055 PW4984, 053 PW4359) & memindahkan dari (ROOT) ke folder AKTIF 3R!
    - Mengurutkan nama VM secara permanen: VM 1..8, VM 9 TB, VM 10..17, VM 18 TB, VM 19..26, VM 27 TB (hanya restart OS pada VM yg berubah nama!).
    - Menghapus folder nyasar (VM 26 & VM 33 di PC MAJ A), mengunci inventory.vmls + inventory_golden.vmls + active_vms_snapshot.txt + AutoBootFolders/AutoBootTargetVm=27 + update OPEN_VM_V85.ps1 v9.5.
    - Membuka ulang GUI 1 Jendela Penuh 27 Small Thumbnails secara disconnect-safe (0 black screen!).
#>
param(
    [Parameter(Mandatory = $true)]
    [ValidateSet("MAJA", "MAJC")]
    [string]$TargetPc,
    [string]$OpenVmUrl = "https://raw.githubusercontent.com/densus23m-tech/neodygi/62edc027e4affd4f986f78d5f4371663901417e7/locked-v404/TEST_OPEN_VM_V8.ps1",
    [string]$RulePatenGuiUrl = "https://raw.githubusercontent.com/densus23m-tech/neodygi/62edc027e4affd4f986f78d5f4371663901417e7/locked-v404/ENFORCE_GUI_LIVE_RULE_PATEN.ps1"
)

$ErrorActionPreference = "Continue"
try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch {}
function Log([string]$m) { [Console]::WriteLine("[" + (Get-Date -Format "HH:mm:ss") + "] " + $m) }

$vmrun = @(
    "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe",
    "C:\Program Files\VMware\VMware Workstation\vmrun.exe"
) | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
if (-not $vmrun) { Log "[FATAL] vmrun.exe tidak ditemukan!"; exit 1 }

# Resolve HostDir & DocsDir safely (even if username contains spaces like 'PC MAJ')
$docsDir   = [Environment]::GetFolderPath("MyDocuments")
$appData   = [Environment]::GetFolderPath("ApplicationData")
$hostDir   = ""
try {
    $hp = Get-Process -Name "HostSheetBridge" -EA SilentlyContinue | Select-Object -First 1
    if ($hp -and $hp.MainModule -and $hp.MainModule.FileName) {
        $hostDir = Split-Path -Parent $hp.MainModule.FileName
    }
} catch {}
if (-not $hostDir -or -not (Test-Path -LiteralPath $hostDir)) { $hostDir = Join-Path $docsDir "VMwareBot\Host" }
$rootBot   = Split-Path -Parent $hostDir
$pongsDir  = Join-Path $rootBot "queue\pongs"
$vmwAppDir = Join-Path $appData "VMware"
$invPath   = Join-Path $vmwAppDir "inventory.vmls"
$goldenInv = Join-Path $hostDir "inventory_golden.vmls"
$ansiEnc   = [System.Text.Encoding]::GetEncoding(1252)
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
$tmpWork   = "C:\Windows\Temp\fix_majac_" + $TargetPc.ToLower() + "_" + (Get-Date -Format "HHmmss")
New-Item -ItemType Directory -Path $tmpWork -Force | Out-Null

function Invoke-Vmrun([string]$argStr, [int]$timeoutMs = 15000) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $vmrun; $psi.Arguments = $argStr
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $p = [System.Diagnostics.Process]::Start($psi)
    $tO = $p.StandardOutput.ReadToEndAsync(); $tE = $p.StandardError.ReadToEndAsync()
    if (-not $p.WaitForExit($timeoutMs)) {
        try { $p.Kill() } catch {}
        try { $p.Dispose() } catch {}
        return [PSCustomObject]@{ ExitCode = -999; Out = "[TIMEOUT]" }
    }
    $ec = $p.ExitCode
    $txt = (($tO.GetAwaiter().GetResult()) + "`n" + ($tE.GetAwaiter().GetResult())).Trim()
    try { $p.Dispose() } catch {}
    return [PSCustomObject]@{ ExitCode = $ec; Out = $txt }
}

function Get-RunningVmxSet {
    $set = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($p in @(Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe' OR Name='vmware-vmx-debug.exe'" -EA SilentlyContinue)) {
        $cl = [string]$p.CommandLine
        if ($cl -match '"([A-Za-z]:\\[^"]+\.vmx)"') { $null = $set.Add([System.IO.Path]::GetFullPath($Matches[1].Trim())) }
        elseif ($cl -match '([A-Za-z]:\\[^\r\n"]+?\.vmx)') { $null = $set.Add([System.IO.Path]::GetFullPath($Matches[1].Trim())) }
    }
    return $set
}

function Test-IsDeadGuiLckFile([string]$filePath) {
    $txt = [string](Get-Content -LiteralPath $filePath -Raw -EA SilentlyContinue)
    if ([string]::IsNullOrWhiteSpace($txt) -or $txt -match 'vmware-vmx\.exe') { return $false }
    $ms = [regex]::Matches($txt, '\b(\d+)-\d+\(vmware\.exe\)', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
    if ($ms.Count -eq 0) { return $false }
    foreach ($m in $ms) {
        $alive = Get-Process -Id ([int]$m.Groups[1].Value) -EA SilentlyContinue
        if ($alive -and $alive.ProcessName -eq 'vmware') { return $false }
    }
    return $true
}

function Clear-DeadVmwareGuiLock([string]$vmxLckDir) {
    if (-not $vmxLckDir -or -not (Test-Path -LiteralPath $vmxLckDir) -or $vmxLckDir -notmatch '\.vmx\.lck$') { return "none" }
    $lckFiles = @(Get-ChildItem -LiteralPath $vmxLckDir -File -EA SilentlyContinue)
    if ($lckFiles.Count -eq 0) { try { Remove-Item -LiteralPath $vmxLckDir -Recurse -Force -EA Stop; return "cleaned_dir" } catch { return "skipped" } }
    $dead = @(); $live = 0
    foreach ($lf in $lckFiles) { if (Test-IsDeadGuiLckFile $lf.FullName) { $dead += $lf } else { $live++ } }
    if ($dead.Count -eq $lckFiles.Count -and $live -eq 0) { try { Remove-Item -LiteralPath $vmxLckDir -Recurse -Force -EA Stop; return "cleaned_dir" } catch { return "skipped" } }
    if ($dead.Count -gt 0) { foreach ($df in $dead) { try { Remove-Item -LiteralPath $df.FullName -Force -EA Stop } catch {} }; return "cleaned_files" }
    return "skipped"
}

function Get-VmxPathSlot([string]$vmxPath) {
    $bn = [System.IO.Path]::GetFileNameWithoutExtension($vmxPath)
    if ($bn -match '(\d+)') { return [int]$Matches[1] }
    return 9999
}

function Get-GuestIndexLabel([string]$guestOs) {
    $g = [string]$guestOs
    if ($g -match '(?i)windows10|windows9') { return "windows 10" }
    if ($g -match '(?i)windows8') { return "windows 8" }
    if ($g -match '(?i)winxp') { return "windows xp" }
    return "windows 7"
}

function Is-CandidateCodeName([string]$name) {
    if ([string]::IsNullOrWhiteSpace($name)) { return $false }
    $t = $name.Trim()
    if ($t -match '^Directory list' -or $t.StartsWith('$') -or $t.StartsWith('.')) { return $false }
    if ($t -match '^(?i)(Windows|Users|Program Files|Program Files \(x86\)|ProgramData|ID|Ssc|Zepetto|PerfLogs|Recovery|System Volume Information|VMQueueAgent|VMwareBot|Documents and Settings|VBS|Temp|bootmgr|BOOTNXT|pagefile|hiberfil|swapfile|autoexec|config|SV[0-8])$') { return $false }
    if ($t -match '\.[A-Za-z0-9]{1,5}$') { return $false }
    return ($t -match '(?i)\b(BUNDIR|MASMED|TUTOR|KILL|ACEMODE|IVOS|JOB|TB1|TB2|PUBLIC|PUBLIK|BEGINNER|TRAINING|EXPERT|CLAN|PW\d+|LIMIT)\b')
}

function Set-DisconnectSafePreferences([switch]$ResetSessionTabs) {
    $prefPaths = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    $null = $prefPaths.Add((Join-Path $vmwAppDir "preferences.ini"))
    foreach ($pp in $prefPaths) {
        if (-not (Test-Path -LiteralPath $pp)) { continue }
        try {
            $rawLines = [System.IO.File]::ReadAllLines($pp, $ansiEnc)
            $kept = New-Object 'System.Collections.Generic.List[string]'
            foreach ($ln in $rawLines) {
                $s = [string]$ln
                if ($s -match '^\s*pref\.(?:ws|vmplayer)\.exit\.vmAction') { continue }
                if ($ResetSessionTabs -and ($s -match '^\s*pref\.ws\.session\.window\d+\.' -or $s -match '^\s*pref\.ws\.currentObj')) { continue }
                $kept.Add($s)
            }
            $kept.Add('pref.ws.exit.vmAction = "disconnect"')
            $kept.Add('pref.vmplayer.exit.vmAction = "disconnect"')
            if ($ResetSessionTabs) { $kept.Add('pref.ws.session.window0.thumbnailBar = "FALSE"') }
            [System.IO.File]::WriteAllLines($pp, $kept.ToArray(), $ansiEnc)
        } catch {}
    }
}

function Update-HostConfigIni([string]$folderName, [int]$targetVm) {
    $cfgPath = Join-Path $hostDir "config.ini"
    if (-not (Test-Path -LiteralPath $cfgPath)) { return }
    try {
        $lines = [System.IO.File]::ReadAllLines($cfgPath, $utf8NoBom)
        $out = New-Object 'System.Collections.Generic.List[string]'
        $hasF = $false; $hasT = $false
        foreach ($ln in $lines) {
            if ($ln -match '^\s*AutoBootFolders\s*=') {
                $out.Add("AutoBootFolders=$folderName"); $hasF = $true
            } elseif ($ln -match '^\s*AutoBootTargetVm\s*=') {
                $out.Add("AutoBootTargetVm=$targetVm"); $hasT = $true
            } else {
                $out.Add($ln)
            }
        }
        if (-not $hasF) { $out.Add("AutoBootFolders=$folderName") }
        if (-not $hasT) { $out.Add("AutoBootTargetVm=$targetVm") }
        [System.IO.File]::WriteAllLines($cfgPath, $out.ToArray(), $utf8NoBom)
        Log "      [CONFIG] Host\config.ini dikunci: AutoBootFolders=$folderName | AutoBootTargetVm=$targetVm"
    } catch {
        Log "      [CONFIG WARN] Gagal update config.ini: $($_.Exception.Message)"
    }
}

# ============================================================================
# DEFINISI PETA TARGET 27 VM (3 ROOM)
# ============================================================================
$activeFolderName = ""
$slotPlan = @()

if ($TargetPc -eq "MAJA") {
    $activeFolderName = "VM KE 1"
    $kR1J = "BUNDIR JOB public 034 PW8877 UXP UPN JOIN LOG 3R LIMIT M11"
    $kR1T = "BUNDIR TB1 public 034 PW8877 32R JP9 DLY6 OPS"
    $kR2J = "BUNDIR JOB public 035 PW8711 UXP UPN JOIN LOG 3R LIMIT M11"
    $kR2T = "BUNDIR TB1 public 035 PW8711 32R JP9 DLY6 OPS"
    $kR3J = "BUNDIR JOB public 038 PW7788 UXP UPN JOIN LOG 3R LIMIT M11"
    $kR3T = "BUNDIR TB1 public 038 PW7788 32R JP9 DLY6 OPS"
    $slotPlan = @(
        @{ Slot = 1;  Name = "VM 1";     Kode = $kR1J; Room = 1 }
        @{ Slot = 2;  Name = "VM 2";     Kode = $kR1J; Room = 1 }
        @{ Slot = 3;  Name = "VM 3";     Kode = $kR1J; Room = 1 }
        @{ Slot = 4;  Name = "VM 4";     Kode = $kR1J; Room = 1 }
        @{ Slot = 5;  Name = "VM 5";     Kode = $kR1J; Room = 1 }
        @{ Slot = 6;  Name = "VM 6";     Kode = $kR1J; Room = 1 }
        @{ Slot = 7;  Name = "VM 7";     Kode = $kR1J; Room = 1 }
        @{ Slot = 8;  Name = "VM 8";     Kode = $kR1J; Room = 1 }
        @{ Slot = 9;  Name = "VM 9 TB";  Kode = $kR1T; Room = 1 }
        @{ Slot = 10; Name = "VM 10";    Kode = $kR2J; Room = 2 }
        @{ Slot = 11; Name = "VM 11";    Kode = $kR2J; Room = 2 }
        @{ Slot = 12; Name = "VM 12";    Kode = $kR2J; Room = 2 }
        @{ Slot = 13; Name = "VM 13";    Kode = $kR2J; Room = 2 }
        @{ Slot = 14; Name = "VM 14";    Kode = $kR2J; Room = 2 }
        @{ Slot = 15; Name = "VM 15";    Kode = $kR2J; Room = 2 }
        @{ Slot = 16; Name = "VM 16";    Kode = $kR2J; Room = 2 }
        @{ Slot = 17; Name = "VM 17";    Kode = $kR2J; Room = 2 }
        @{ Slot = 18; Name = "VM 18 TB"; Kode = $kR2T; Room = 2 }
        @{ Slot = 19; Name = "VM 19";    Kode = $kR3J; Room = 3 }
        @{ Slot = 20; Name = "VM 20";    Kode = $kR3J; Room = 3 }
        @{ Slot = 21; Name = "VM 21";    Kode = $kR3J; Room = 3 }
        @{ Slot = 22; Name = "VM 22";    Kode = $kR3J; Room = 3 }
        @{ Slot = 23; Name = "VM 23";    Kode = $kR3J; Room = 3 }
        @{ Slot = 24; Name = "VM 24";    Kode = $kR3J; Room = 3 }
        @{ Slot = 25; Name = "VM 25";    Kode = $kR3J; Room = 3 }
        @{ Slot = 26; Name = "VM 26";    Kode = $kR3J; Room = 3 }
        @{ Slot = 27; Name = "VM 27 TB"; Kode = $kR3T; Room = 3 }
    )
} else {
    $activeFolderName = "AKTIF 3R"
    $kR1J = "BUNDIR JOB public 051 PW2017 UXP UPN JOIN LOG 3R LIMIT M11"
    $kR1T = "BUNDIR TB1 public 051 PW2017 32R JP9 DLY6 OPS"
    $kR2J = "BUNDIR JOB public 055 PW4984 UXP UPN JOIN LOG 3R LIMIT M11"
    $kR2T = "BUNDIR TB1 public 055 PW4984 32R JP9 DLY6 OPS"
    $kR3J = "BUNDIR JOB public 053 PW4359 UXP UPN JOIN LOG 3R LIMIT M11"
    $kR3T = "BUNDIR TB1 public 053 PW4359 32R JP9 DLY6 OPS"
    $slotPlan = @(
        @{ Slot = 1;  Name = "VM 1";     Kode = $kR1J; Room = 1 }
        @{ Slot = 2;  Name = "VM 2";     Kode = $kR1J; Room = 1 }
        @{ Slot = 3;  Name = "VM 3";     Kode = $kR1J; Room = 1 }
        @{ Slot = 4;  Name = "VM 4";     Kode = $kR1J; Room = 1 }
        @{ Slot = 5;  Name = "VM 5";     Kode = $kR1J; Room = 1 }
        @{ Slot = 6;  Name = "VM 6";     Kode = $kR1J; Room = 1 }
        @{ Slot = 7;  Name = "VM 7";     Kode = $kR1J; Room = 1 }
        @{ Slot = 10; Name = "VM 8";     Kode = $kR1J; Room = 1 }
        @{ Slot = 11; Name = "VM 9 TB";  Kode = $kR1T; Room = 1 }
        @{ Slot = 19; Name = "VM 10";    Kode = $kR2J; Room = 2 }
        @{ Slot = 20; Name = "VM 11";    Kode = $kR2J; Room = 2 }
        @{ Slot = 12; Name = "VM 12";    Kode = $kR2J; Room = 2 }
        @{ Slot = 13; Name = "VM 13";    Kode = $kR2J; Room = 2 }
        @{ Slot = 14; Name = "VM 14";    Kode = $kR2J; Room = 2 }
        @{ Slot = 15; Name = "VM 15";    Kode = $kR2J; Room = 2 }
        @{ Slot = 16; Name = "VM 16";    Kode = $kR2J; Room = 2 }
        @{ Slot = 17; Name = "VM 17";    Kode = $kR2J; Room = 2 }
        @{ Slot = 18; Name = "VM 18 TB"; Kode = $kR2T; Room = 2 }
        @{ Slot = 28; Name = "VM 19";    Kode = $kR3J; Room = 3 }
        @{ Slot = 29; Name = "VM 20";    Kode = $kR3J; Room = 3 }
        @{ Slot = 21; Name = "VM 21";    Kode = $kR3J; Room = 3 }
        @{ Slot = 22; Name = "VM 22";    Kode = $kR3J; Room = 3 }
        @{ Slot = 23; Name = "VM 23";    Kode = $kR3J; Room = 3 }
        @{ Slot = 24; Name = "VM 24";    Kode = $kR3J; Room = 3 }
        @{ Slot = 25; Name = "VM 25";    Kode = $kR3J; Room = 3 }
        @{ Slot = 26; Name = "VM 26";    Kode = $kR3J; Room = 3 }
        @{ Slot = 27; Name = "VM 27 TB"; Kode = $kR3T; Room = 3 }
    )
}

Log "=== FIX_MAJ_AC_3ROOM v1.0 | TARGET=$TargetPc | HOST=$env:COMPUTERNAME | FOLDER=$activeFolderName ==="

# [1/5] Parse inventory.vmls (+ fallback inventory_golden.vmls + running vmx jika ada gap!)
$entries = @{}
$invSources = @($invPath, $goldenInv) | Where-Object { Test-Path -LiteralPath $_ }
foreach ($srcInv in $invSources) {
    $tmpEntries = @{}
    foreach ($ln in [System.IO.File]::ReadAllLines($srcInv, $ansiEnc)) {
        if ($ln -match '^(vmlist\d+)\.([A-Za-z0-9_]+)\s*=\s*"(.*)"\s*$') {
            if (-not $tmpEntries.ContainsKey($Matches[1])) { $tmpEntries[$Matches[1]] = @{} }
            $tmpEntries[$Matches[1]][$Matches[2]] = $Matches[3]
        }
    }
    $vmCntInSrc = @($tmpEntries.Values | Where-Object { ([string]$_["config"]) -match '(?i)\.vmx$' }).Count
    if ($vmCntInSrc -ge 27) {
        $entries = $tmpEntries
        Log "      [INV] Loaded $vmCntInSrc VMs from $(Split-Path -Leaf $srcInv)"
        break
    }
}
$folderUuids = @{}; $folderIdToName = @{}
foreach ($e in $entries.Values) {
    if (($e["Type"] -eq "2" -or [string]$e["config"] -match '^folder') -and $e["ItemID"]) {
        $folderIdToName[$e["ItemID"]] = [string]$e["DisplayName"]
        if ([string]$e["UUID"] -match '^folder:') { $folderUuids[[string]$e["DisplayName"]] = [string]$e["UUID"] }
    }
}

$vmBySlot = @{}
$cadanganList = New-Object 'System.Collections.Generic.List[object]'
$planSlotSet = New-Object 'System.Collections.Generic.HashSet[int]'
foreach ($sp in $slotPlan) { $null = $planSlotSet.Add([int]$sp.Slot) }

foreach ($e in $entries.Values) {
    $cfg = ([string]$e["config"]).Trim() -replace '\\\\', '\'
    if (-not $cfg.EndsWith(".vmx", [System.StringComparison]::OrdinalIgnoreCase)) { continue }
    if (-not (Test-Path -LiteralPath $cfg)) { continue }
    $fp = [System.IO.Path]::GetFullPath($cfg)
    $slot = Get-VmxPathSlot $fp
    $dn = [string]$e["DisplayName"]; $uu = [string]$e["UUID"]; $guest = "windows7"; $vmxDn = ""
    try {
        foreach ($vl in [System.IO.File]::ReadAllLines($fp, $ansiEnc)) {
            if ($vl -match '^\s*uuid\.bios\s*=\s*"([^"]*)"' -and -not $uu) { $uu = $Matches[1].Trim() }
            elseif ($vl -match '^\s*guestOS\s*=\s*"([^"]*)"') { $guest = $Matches[1].Trim() }
            elseif ($vl -match '^\s*displayName\s*=\s*"([^"]*)"') { $vmxDn = $Matches[1].Trim() }
        }
    } catch {}
    $fn = if ($e["ParentID"] -and $folderIdToName.ContainsKey($e["ParentID"])) { $folderIdToName[$e["ParentID"]] } else { "(ROOT)" }
    $obj = [PSCustomObject]@{ Slot = $slot; Path = $fp; OldName = $dn; VmxName = $vmxDn; Uuid = $uu; Guest = (Get-GuestIndexLabel $guest); Folder = $fn }
    $vmBySlot[$slot] = $obj
    if (($fn -match '(?i)cadangan') -and (-not $planSlotSet.Contains($slot))) { $cadanganList.Add($obj) }
}
# Fallback tambahan: pastikan semua running vmx ikut terpeta walau inventory.vmls sempat terpotong!
foreach ($rp in (Get-RunningVmxSet)) {
    if (-not (Test-Path -LiteralPath $rp)) { continue }
    $slot = Get-VmxPathSlot $rp
    if (-not $vmBySlot.ContainsKey($slot)) {
        $uu = ""; $guest = "windows7"; $vmxDn = [System.IO.Path]::GetFileNameWithoutExtension($rp)
        try {
            foreach ($vl in [System.IO.File]::ReadAllLines($rp, $ansiEnc)) {
                if ($vl -match '^\s*uuid\.bios\s*=\s*"([^"]*)"' -and -not $uu) { $uu = $Matches[1].Trim() }
                elseif ($vl -match '^\s*guestOS\s*=\s*"([^"]*)"') { $guest = $Matches[1].Trim() }
                elseif ($vl -match '^\s*displayName\s*=\s*"([^"]*)"') { $vmxDn = $Matches[1].Trim() }
            }
        } catch {}
        $vmBySlot[$slot] = [PSCustomObject]@{ Slot = $slot; Path = $rp; OldName = $vmxDn; VmxName = $vmxDn; Uuid = $uu; Guest = (Get-GuestIndexLabel $guest); Folder = "(RUNNING)" }
    }
}

$orderedActive = New-Object 'System.Collections.Generic.List[object]'
foreach ($sp in $slotPlan) {
    if (-not $vmBySlot.ContainsKey($sp.Slot)) { Log "[FATAL] Slot VM #$($sp.Slot) tidak ditemukan di inventory.vmls!"; exit 1 }
    $vo = $vmBySlot[$sp.Slot]
    $needsRename = ($vo.OldName -cne $sp.Name) -or ($vo.VmxName -cne $sp.Name)
    $orderedActive.Add([PSCustomObject]@{
        Slot        = $sp.Slot
        Path        = $vo.Path
        OldName     = $vo.OldName
        NewName     = $sp.Name
        NeedsRename = $needsRename
        Kode        = $sp.Kode
        Room        = $sp.Room
        Uuid        = $vo.Uuid
        Guest       = $vo.Guest
    })
}

$runSet = Get-RunningVmxSet
$renameCount = @($orderedActive | Where-Object { $_.NeedsRename }).Count
Log "[1/5] 27 VM aktif dipetakan (Running=$($runSet.Count), RenameOnly=$renameCount, CADANGAN=$($cadanganList.Count))."

# [2/5] Samakan kode LIVE di C:\ semua 27 VM (retry 2x bila guest tools sibuk!)
Log "[2/5] Menyamakan file kode C:\ pada 27 VM..."
$changedNoRename = New-Object 'System.Collections.Generic.List[object]'
$changedTotal = 0
$kodeFailed = New-Object 'System.Collections.Generic.List[object]'
$tmpEmpty = Join-Path $tmpWork "empty_code_file.tmp"
[System.IO.File]::WriteAllText($tmpEmpty, "", [System.Text.Encoding]::ASCII)

function Sync-OneVmKode($v) {
    $rList = Invoke-Vmrun ("-T ws -gu Administrator -gp `"`" listDirectoryInGuest `"$($v.Path)`" `"C:\\`"") 12000
    if ($rList.ExitCode -ne 0) { return [PSCustomObject]@{ Ok = $false; Changed = $false; Msg = "list_ec=$($rList.ExitCode)" } }
    $existingCodes = @($rList.Out -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { Is-CandidateCodeName $_ })
    if ($existingCodes.Count -eq 1 -and $existingCodes[0] -ceq $v.Kode) {
        return [PSCustomObject]@{ Ok = $true; Changed = $false; Msg = "SAME" }
    }
    foreach ($ec in $existingCodes) {
        if ($ec -ceq $v.Kode) { continue }
        $del = Invoke-Vmrun ("-T ws -gu Administrator -gp `"`" deleteFileInGuest `"$($v.Path)`" `"C:\$ec`"") 10000
        if ($del.ExitCode -ne 0) {
            $null = Invoke-Vmrun ("-T ws -gu Administrator -gp `"`" deleteDirectoryInGuest `"$($v.Path)`" `"C:\$ec`"") 10000
        }
    }
    $alreadyThere = ($existingCodes | Where-Object { $_ -ceq $v.Kode }).Count -gt 0
    if (-not $alreadyThere) {
        $cp = Invoke-Vmrun ("-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$($v.Path)`" `"$tmpEmpty`" `"C:\$($v.Kode)`"") 12000
        if ($cp.ExitCode -ne 0) {
            return [PSCustomObject]@{ Ok = $false; Changed = $false; Msg = "copy_ec=$($cp.ExitCode)" }
        }
    }
    $null = Invoke-Vmrun ("-T ws -gu Administrator -gp `"`" deleteFileInGuest `"$($v.Path)`" `"C:\Ssc\SRP`"") 8000
    return [PSCustomObject]@{ Ok = $true; Changed = $true; Msg = "[$($existingCodes -join ', ')] -> '$($v.Kode)'" }
}

foreach ($v in $orderedActive) {
    if (-not $runSet.Contains($v.Path)) { Log "  [SKIP-OFF] $($v.NewName) (#$($v.Slot)) mati"; continue }
    $res = Sync-OneVmKode $v
    if (-not $res.Ok) {
        Start-Sleep -Seconds 2
        $res = Sync-OneVmKode $v
    }
    if (-not $res.Ok) {
        Log "  [KODE ERR] $($v.NewName) (#$($v.Slot)): $($res.Msg)"
        $kodeFailed.Add($v)
    } elseif ($res.Changed) {
        $changedTotal++
        Log "  [KODE FIXED] $($v.NewName) (#$($v.Slot)): $($res.Msg)"
        if (-not $v.NeedsRename) { $changedNoRename.Add($v) }
    } else {
        Log "  [OK] $($v.NewName) (#$($v.Slot)): kode sudah seragam"
    }
}

# [2B] Restart MacroRecorder + PB KHUSUS pada VM yg kodenya diubah DAN tidak akan direstart OS-nya!
if ($changedNoRename.Count -gt 0) {
    Log "[2B] Menjalankan ulang MacroRecorder + PB pada $($changedNoRename.Count) VM yg berubah kode (0% restart OS)..."
    $stopBat = Join-Path $tmpWork "maj_stop.bat"
    [System.IO.File]::WriteAllText($stopBat, @"
@echo off
taskkill /F /IM MacroRecorder.exe >nul 2>&1
taskkill /F /IM MacroRecorder64.exe >nul 2>&1
taskkill /F /IM notepad.exe >nul 2>&1
taskkill /F /IM PointBlank.exe >nul 2>&1
taskkill /F /IM ZLauncher.exe >nul 2>&1
taskkill /F /IM PBLauncher.exe >nul 2>&1
taskkill /F /IM CB.exe >nul 2>&1
taskkill /F /IM WerFault.exe >nul 2>&1
del /f /q C:\Ssc\SRP >nul 2>&1
exit /b 0
"@, [System.Text.Encoding]::ASCII)

    $launchVbs = Join-Path $tmpWork "maj_launch.vbs"
    [System.IO.File]::WriteAllText($launchVbs, @'
Set sh = CreateObject("WScript.Shell")
Set fso = CreateObject("Scripting.FileSystemObject")
Dim p1, p2, m1, m2
p1 = "C:\Users\Administrator\Desktop\_Single X-Code AIO.lnk"
p2 = "C:\Users\Administrator\AppData\Roaming\Microsoft\Windows\Start Menu\Programs\Startup\_Single X-Code AIO.lnk"
m1 = "C:\Program Files\MacroRecorder\MacroRecorder.exe"
m2 = "C:\Program Files (x86)\MacroRecorder\MacroRecorder.exe"
If fso.FileExists(p1) Then
  sh.Run """" & p1 & """", 1, False
ElseIf fso.FileExists(p2) Then
  sh.Run """" & p2 & """", 1, False
ElseIf fso.FileExists(m1) Then
  sh.Run """" & m1 & """ ""Z:\Documents\_Single X-Code AIO.mcr""", 1, False
ElseIf fso.FileExists(m2) Then
  sh.Run """" & m2 & """ ""Z:\Documents\_Single X-Code AIO.mcr""", 1, False
End If
'@, [System.Text.Encoding]::ASCII)

    for ($i = 0; $i -lt $changedNoRename.Count; $i += 4) {
        $eI = [Math]::Min($i + 3, $changedNoRename.Count - 1)
        $batch = @($changedNoRename[$i..$eI])
        foreach ($v in $batch) {
            $null = Invoke-Vmrun ("-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$($v.Path)`" `"$stopBat`" `"C:\Windows\Temp\maj_stop.bat`"") 10000
            $null = Invoke-Vmrun ("-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$($v.Path)`" `"$launchVbs`" `"C:\Windows\Temp\maj_launch.vbs`"") 10000
            $null = Invoke-Vmrun ("-T ws -gu Administrator -gp `"`" runProgramInGuest `"$($v.Path)`" `"C:\Windows\System32\cmd.exe`" /c `"C:\Windows\Temp\maj_stop.bat`"") 12000
        }
        Start-Sleep -Seconds 2
        foreach ($v in $batch) {
            $lr = Invoke-Vmrun ("-T ws -gu Administrator -gp `"`" runProgramInGuest `"$($v.Path)`" -noWait -interactive `"C:\Windows\System32\wscript.exe`" //nologo `"C:\Windows\Temp\maj_launch.vbs`"") 12000
            Log "  [RUN] $($v.NewName) (#$($v.Slot)) -> launch ec=$($lr.ExitCode)"
        }
        Start-Sleep -Seconds 2
    }
}

# [3/5] Surgical Stop-Rename-Rebuild ONLY pada VM yg berubah nama (VM lain tetap menyala nonstop!)
$renameTargets = @($orderedActive | Where-Object { $_.NeedsRename })
$keepAliveCnt = 27 - $renameTargets.Count
Log "[3/5] Mengurutkan & mengunci permanen nama $($renameTargets.Count) VM ($keepAliveCnt VM lain tetap jalan nonstop)..."

$stoppedForRename = New-Object 'System.Collections.Generic.List[object]'
if ($renameTargets.Count -gt 0) {
    $runNow3 = Get-RunningVmxSet
    $toStopRen = @($renameTargets | Where-Object { $runNow3.Contains($_.Path) })
    if ($toStopRen.Count -gt 0) {
        Log "      Mematikan sementara HANYA $($toStopRen.Count) VM yg ganti nama: $(($toStopRen | ForEach-Object { "$($_.OldName)->$($_.NewName)" }) -join ', ')"
        foreach ($rv in $toStopRen) {
            $null = Invoke-Vmrun ("-T ws stop `"$($rv.Path)`" soft") 15000
            $stoppedForRename.Add($rv)
        }
        Start-Sleep -Seconds 4
        foreach ($rv in @($toStopRen | Where-Object { (Get-RunningVmxSet).Contains($_.Path) })) {
            $null = Invoke-Vmrun ("-T ws stop `"$($rv.Path)`" hard") 15000
        }
        Start-Sleep -Seconds 2
        foreach ($rv in $toStopRen) {
            if (-not (Get-RunningVmxSet).Contains($rv.Path)) {
                $vDir = Split-Path -Parent $rv.Path
                foreach ($lf in @(Get-ChildItem -LiteralPath $vDir -Force -EA SilentlyContinue | Where-Object { $_.Name -match '(?i)\.(lck|vmss|vmx~)$' })) {
                    try { Remove-Item -LiteralPath $lf.FullName -Recurse -Force -EA SilentlyContinue } catch {}
                }
            }
        }
    }
}

# Pastikan preferences.ini disconnect-safe & reset tab lama SEBELUM tutup GUI
Set-DisconnectSafePreferences -ResetSessionTabs
$vmxBeforeGui = (Get-RunningVmxSet).Count
foreach ($gp in @(Get-Process -Name "vmware" -EA SilentlyContinue)) { try { $null = $gp.CloseMainWindow() } catch {} }
Start-Sleep -Seconds 3
foreach ($gp in @(Get-Process -Name "vmware", "vmware-tray" -EA SilentlyContinue)) { try { Stop-Process -Id $gp.Id -Force -EA SilentlyContinue } catch {} }
Start-Sleep -Seconds 1
foreach ($rv in (Get-RunningVmxSet)) { $null = Clear-DeadVmwareGuiLock "$rv.lck" }

# Tulis displayName permanen ke .vmx saat VM yg rename sedang mati & GUI tertutup!
foreach ($v in $renameTargets) {
    try {
        $vLines = [System.IO.File]::ReadAllLines($v.Path, $ansiEnc)
        $outV = New-Object 'System.Collections.Generic.List[string]'
        $foundDn = $false
        foreach ($vl in $vLines) {
            if ($vl -match '^\s*displayName\s*=') {
                $outV.Add('displayName = "' + $v.NewName + '"')
                $foundDn = $true
            } else { $outV.Add($vl) }
        }
        if (-not $foundDn) { $outV.Add('displayName = "' + $v.NewName + '"') }
        [System.IO.File]::WriteAllLines($v.Path, $outV.ToArray(), $ansiEnc)
        Log "  [VMX RENAME OK] #$($v.Slot): '$($v.OldName)' -> '$($v.NewName)'"
    } catch {
        Log "  [VMX RENAME ERR] #$($v.Slot): $($_.Exception.Message)"
    }
}

# Rebuild inventory.vmls & inventory_golden.vmls bersih (0 folder nyasar, urut VM 1..27 TB!)
$f1Uuid = if ($folderUuids.ContainsKey($activeFolderName)) { $folderUuids[$activeFolderName] } else { "folder:52 11 22 33 44 55 66 77-88 99 aa bb cc dd ee 01" }
$f2Uuid = if ($folderUuids.ContainsKey("CADANGAN")) { $folderUuids["CADANGAN"] } else { "folder:52 11 22 33 44 55 66 77-88 99 aa bb cc dd ee 02" }

$sb = New-Object System.Text.StringBuilder
[void]$sb.AppendLine('.encoding = "windows-1252"')
[void]$sb.AppendLine('vmlist1.config = "folder1"')
[void]$sb.AppendLine('vmlist1.Type = "2"')
[void]$sb.AppendLine(('vmlist1.DisplayName = "{0}"' -f $activeFolderName))
[void]$sb.AppendLine('vmlist1.ParentID = "0"')
[void]$sb.AppendLine('vmlist1.ItemID = "1"')
[void]$sb.AppendLine('vmlist1.SeqID = "0"')
[void]$sb.AppendLine('vmlist1.IsFavorite = "FALSE"')
[void]$sb.AppendLine(('vmlist1.UUID = "{0}"' -f $f1Uuid))
[void]$sb.AppendLine('vmlist1.Expanded = "TRUE"')

# Penting: VMware Workstation berhenti parsing inventory.vmls jika ada gap nomor vmlistN!
# Jadi jika tidak ada folder CADANGAN, VM langsung mulai dari vmlist2 (0 gap!).
$nextId = if ($cadanganList.Count -gt 0) { 3 } else { 2 }
$seq1 = 0
$indexItems = New-Object 'System.Collections.Generic.List[object]'
foreach ($v in $orderedActive) {
    $id = $nextId++
    [void]$sb.AppendLine(('vmlist{0}.config = "{1}"' -f $id, $v.Path))
    [void]$sb.AppendLine(('vmlist{0}.DisplayName = "{1}"' -f $id, $v.NewName))
    [void]$sb.AppendLine(('vmlist{0}.ParentID = "1"' -f $id))
    [void]$sb.AppendLine(('vmlist{0}.ItemID = "{0}"' -f $id))
    [void]$sb.AppendLine(('vmlist{0}.SeqID = "{1}"' -f $id, $seq1))
    [void]$sb.AppendLine(('vmlist{0}.IsFavorite = "FALSE"' -f $id))
    [void]$sb.AppendLine(('vmlist{0}.IsClone = "TRUE"' -f $id))
    [void]$sb.AppendLine(('vmlist{0}.CfgVersion = "8"' -f $id))
    [void]$sb.AppendLine(('vmlist{0}.State = "normal"' -f $id))
    if ($v.Uuid) { [void]$sb.AppendLine(('vmlist{0}.UUID = "{1}"' -f $id, $v.Uuid)) }
    [void]$sb.AppendLine(('vmlist{0}.IsCfgPathNormalized = "TRUE"' -f $id))
    $indexItems.Add($v); $seq1++
}

if ($cadanganList.Count -gt 0) {
    [void]$sb.AppendLine('vmlist2.config = "folder2"')
    [void]$sb.AppendLine('vmlist2.Type = "2"')
    [void]$sb.AppendLine('vmlist2.DisplayName = "CADANGAN"')
    [void]$sb.AppendLine('vmlist2.ParentID = "0"')
    [void]$sb.AppendLine('vmlist2.ItemID = "2"')
    [void]$sb.AppendLine('vmlist2.SeqID = "1"')
    [void]$sb.AppendLine('vmlist2.IsFavorite = "FALSE"')
    [void]$sb.AppendLine(('vmlist2.UUID = "{0}"' -f $f2Uuid))
    [void]$sb.AppendLine('vmlist2.Expanded = "FALSE"')
    $seq2 = 0
    foreach ($cv in ($cadanganList | Sort-Object Slot)) {
        $id = $nextId++
        [void]$sb.AppendLine(('vmlist{0}.config = "{1}"' -f $id, $cv.Path))
        [void]$sb.AppendLine(('vmlist{0}.DisplayName = "{1}"' -f $id, $cv.OldName))
        [void]$sb.AppendLine(('vmlist{0}.ParentID = "2"' -f $id))
        [void]$sb.AppendLine(('vmlist{0}.ItemID = "{0}"' -f $id))
        [void]$sb.AppendLine(('vmlist{0}.SeqID = "{1}"' -f $id, $seq2))
        [void]$sb.AppendLine(('vmlist{0}.IsFavorite = "FALSE"' -f $id))
        [void]$sb.AppendLine(('vmlist{0}.IsClone = "TRUE"' -f $id))
        [void]$sb.AppendLine(('vmlist{0}.CfgVersion = "8"' -f $id))
        [void]$sb.AppendLine(('vmlist{0}.State = "normal"' -f $id))
        if ($cv.Uuid) { [void]$sb.AppendLine(('vmlist{0}.UUID = "{1}"' -f $id, $cv.Uuid)) }
        [void]$sb.AppendLine(('vmlist{0}.IsCfgPathNormalized = "TRUE"' -f $id))
        $indexItems.Add($cv); $seq2++
    }
}

for ($idx = 0; $idx -lt $indexItems.Count; $idx++) {
    $iv = $indexItems[$idx]
    [void]$sb.AppendLine(('index{0}.field0.name = "guest"' -f $idx))
    [void]$sb.AppendLine(('index{0}.field0.value = "{1}"' -f $idx, $iv.Guest))
    [void]$sb.AppendLine(('index{0}.field0.default = "TRUE"' -f $idx))
    [void]$sb.AppendLine(('index{0}.hostID = "localhost"' -f $idx))
    [void]$sb.AppendLine(('index{0}.id = "{1}"' -f $idx, $iv.Path))
    [void]$sb.AppendLine(('index{0}.field.count = "1"' -f $idx))
}
[void]$sb.AppendLine(('index.count = "{0}"' -f $indexItems.Count))
$newInvText = $sb.ToString()

$tmpInv = "$invPath.new_tmp"
[System.IO.File]::WriteAllText($tmpInv, $newInvText, $ansiEnc)
[System.IO.File]::Copy($tmpInv, $invPath, $true)
[System.IO.File]::Delete($tmpInv)
if (Test-Path -LiteralPath $hostDir) {
    [System.IO.File]::WriteAllText($goldenInv, $newInvText, $ansiEnc)
    [System.IO.File]::WriteAllLines((Join-Path $hostDir "active_vms_snapshot.txt"), @($orderedActive | ForEach-Object { $_.Path }), $utf8NoBom)
}
Update-HostConfigIni $activeFolderName 27

# Bersihkan stale .pong lama agar nama & kode baru langsung tersinkron ke Hub!
$cleanedPongs = 0
if (Test-Path -LiteralPath $pongsDir) {
    foreach ($pf in @(Get-ChildItem -LiteralPath $pongsDir -Filter "*.pong" -EA SilentlyContinue)) {
        try { Remove-Item -LiteralPath $pf.FullName -Force -EA SilentlyContinue; $cleanedPongs++ } catch {}
    }
}
Log "      [OK] inventory.vmls & golden terkunci ($activeFolderName=27, CADANGAN=$($cadanganList.Count), PongsCleared=$cleanedPongs, AliveNow=$((Get-RunningVmxSet).Count)/$vmxBeforeGui)!"

# [4/5] Nyalakan ulang HANYA VM yg baru ganti nama SEBELUM membuka GUI (sehingga vmware-vmx.exe memuat displayName BARU!)
$needStart = @($orderedActive | Where-Object { -not (Get-RunningVmxSet).Contains($_.Path) })
if ($needStart.Count -gt 0) {
    Log "[4/5] Menyalakan kembali $($needStart.Count) VM dengan nama baru (nogui, jeda 4s/VM)..."
    foreach ($rv in $needStart) {
        $st = Invoke-Vmrun ("-T ws start `"$($rv.Path)`" nogui") 45000
        Log "  [START] $($rv.NewName) (#$($rv.Slot)) -> ec=$($st.ExitCode)"
        Start-Sleep -Seconds 4
    }
    Start-Sleep -Seconds 5
    # Retry jika ada 1 VM yg gagal start pertama kali
    $stillOff = @($orderedActive | Where-Object { -not (Get-RunningVmxSet).Contains($_.Path) })
    foreach ($rv in $stillOff) {
        $st2 = Invoke-Vmrun ("-T ws start `"$($rv.Path)`" nogui") 60000
        Log "  [RETRY START] $($rv.NewName) (#$($rv.Slot)) -> ec=$($st2.ExitCode)"
        Start-Sleep -Seconds 4
    }
}

# [5/5] Update OPEN_VM_V85.ps1 ke v9.5 + Buka ulang GUI 1 Jendela Penuh Small Thumbnails (0% restart VM!)
$openVmLocal = Join-Path $hostDir "OPEN_VM_V85.ps1"
try {
    $dlOpen = Join-Path $tmpWork "OPEN_VM_V95.ps1"
    $wc = New-Object System.Net.WebClient
    $wc.Headers.Add("User-Agent", "PB-Command-Center/MajACFix")
    try { $wc.DownloadFile($OpenVmUrl, $dlOpen) } finally { $wc.Dispose() }
    if ((Test-Path -LiteralPath $dlOpen) -and (Get-Item -LiteralPath $dlOpen).Length -gt 20000) {
        Copy-Item -LiteralPath $dlOpen -Destination $openVmLocal -Force -EA SilentlyContinue
        Log "      [OPEN_VM] Updated Host\OPEN_VM_V85.ps1 -> v9.5!"
    }
} catch {
    Log "      [OPEN_VM WARN] Download v9.5 gagal, pakai lokal: $($_.Exception.Message)"
}

if (Test-Path -LiteralPath $openVmLocal) {
    Log "[5/5] Membuka ulang GUI 1 Jendela Penuh '$activeFolderName' (urutan rapi VM 1..27 TB)..."
    $psiFv = New-Object System.Diagnostics.ProcessStartInfo
    $psiFv.FileName = "powershell.exe"
    $psiFv.Arguments = "-NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$openVmLocal`" -FixViewOnly -NoPrompt"
    $psiFv.UseShellExecute = $false; $psiFv.CreateNoWindow = $true
    $psiFv.RedirectStandardOutput = $true; $psiFv.RedirectStandardError = $true
    $pFv = [System.Diagnostics.Process]::Start($psiFv)
    $oFv = $pFv.StandardOutput.ReadToEndAsync(); $eFv = $pFv.StandardError.ReadToEndAsync()
    $doneFv = $pFv.WaitForExit(140000)
    if (-not $doneFv) { try { $pFv.Kill() } catch {} }
    try { $pFv.Dispose() } catch {}
    Log "      [FIX-VIEW] Selesai (Exited=$doneFv)."
}

try { Remove-Item -LiteralPath $tmpWork -Recurse -Force -EA SilentlyContinue } catch {}

$finalRun = (Get-RunningVmxSet).Count
$guiCnt = @(Get-Process -Name "vmware" -EA SilentlyContinue).Count
Log "=== SELESAI FIX_MAJ_AC_3ROOM | TARGET=$TargetPc | Running=$finalRun/27 | GUI=$guiCnt | ChangedKode=$changedTotal | KodeFailed=$($kodeFailed.Count) ==="
exit 0
