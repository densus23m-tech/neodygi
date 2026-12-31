<#
.SYNOPSIS
    LOCK_2ROOM_CADANGAN.ps1 v1.0 — Kunci Permanen PC 3 Room -> 2 Room (18 VM) untuk PC VGA 3GB (0% Ganggu Room 1-2!)
    + Mode -Restore3R (1-Klik Balik ke 3 Room / 27 VM setelah upgrade VGA!)

    Alur Aman & Atomik (Mode Kunci 2R - default):
      1) Parse inventory.vmls (preserving exact DisplayName, UUID, guestOS, VMX path — aman untuk PC Customer/BC/MAJ!)
      2) Pilih 18 VM untuk Folder 1 ('AKTIF 2R') & sisa 7-9 VM untuk Folder 2 ('CADANGAN'):
         - Jika -CadanganVmxSlots diisi (mis. "2,4,6,21,22,23,24,25,26"), slot VMX tersebut masuk CADANGAN.
         - Jika kosong (otomatis): semua VM yg SEDANG MENYALA diprioritaskan tetap di AKTIF 2R, dilengkapi dari slot VMX terkecil s/d 18 VM; sisanya (VM 19..27) masuk CADANGAN!
      3) Jika ada VM yg masuk CADANGAN tapi sedang menyala (mis. PC BC 17):
         - Baca LIVE C:\ID\idpw.txt & kode C:\ -> simpan backup lokal + kirim ke Hub (ID balik ke stok, 0% hilang!)
         - Matikan HANYA VM CADANGAN tsb (soft -> hard -> PID kill spesifik) — 0% sentuh VM AKTIF 2R!
      4) Disconnect-safe GUI close (0% restart VM berjalan!) -> Tulis inventory.vmls (pure windows-1252, 0 UTF-8 BOM):
         - Folder 1: 'AKTIF 2R' (18 VM, Expanded=TRUE)
         - Folder 2: 'CADANGAN' (7-9 VM, Expanded=FALSE)
         -> Sync inventory_golden.vmls + active_vms_snapshot.txt (18 VM saja) + config.ini (AutoBootFolders=AKTIF 2R, AutoBootTargetVm=18)
         -> Update Host\OPEN_VM_V85.ps1 ke v9.5 (honors CADANGAN + AutoBootFolders pada cold reboot!)
      5) Kirim sync ke Hub (/api/agent/room4-downgrade-ingest) -> Target VM = 18 (2R), routing Room 3+ dibersihkan!
      6) Buka ulang GUI 1 Jendela Penuh 18 Small Thumbnails via OPEN_VM_V85.ps1 -FixViewOnly (0% VM restart!)

    Mode -Restore3R (setelah PC upgrade VGA >= 6GB):
      - Gabungkan semua VM AKTIF 2R + CADANGAN kembali ke 1 Folder 'AKTIF 3R' (27 VM)
      - Update inventory.vmls + inventory_golden.vmls + active_vms_snapshot.txt (27 VM) + config.ini (AutoBootFolders=AKTIF 3R, AutoBootTargetVm=27)
      - Update Hub Target VM -> 27 (3R) & buka ulang GUI (-FixViewOnly) [+ opsional nyalakan VM Room 3 yg mati jika -StartMissingAfterRestore]
#>
param(
    [string]$ActiveFolderName = "AKTIF 2R",
    [string]$CadanganFolderName = "CADANGAN",
    [int]$TargetActiveCount = 18,
    [string]$CadanganVmxSlots = "",
    [switch]$Restore3R,
    [switch]$StartMissingAfterRestore,
    [string]$OpenVmV8Url = "https://raw.githubusercontent.com/densus23m-tech/neodygi/173064b3822a30e4936a3bfff426946317700ec8/locked-v404/TEST_OPEN_VM_V8.ps1",
    [string]$HubHttpUrl = "https://pb.kasirdygi.xyz",
    [string]$HubSecret = "50f189b187faec6ad5981c2f7f3bcd86",
    [switch]$SkipFixView,
    [switch]$DryRun
)

$ErrorActionPreference = "Continue"
try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch {}
function Log([string]$m) { Write-Output ("[" + (Get-Date -Format "HH:mm:ss") + "] " + $m) }

$vmrun = @(
    "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe",
    "C:\Program Files\VMware\VMware Workstation\vmrun.exe"
) | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
if (-not $vmrun) { Log "[FATAL] vmrun.exe tidak ditemukan!"; exit 1 }

$docsDir   = [Environment]::GetFolderPath("MyDocuments")
$appData   = [Environment]::GetFolderPath("ApplicationData")
$hostDir   = Join-Path $docsDir "VMwareBot\Host"
$vmwAppDir = Join-Path $appData "VMware"
$invPath   = Join-Path $vmwAppDir "inventory.vmls"
$goldenInv = Join-Path $hostDir "inventory_golden.vmls"
$ansiEnc   = [System.Text.Encoding]::GetEncoding(1252)

$pcName = $env:COMPUTERNAME
try {
    $cfgP = Join-Path $hostDir "config.ini"
    if (Test-Path -LiteralPath $cfgP) {
        foreach ($ln in [System.IO.File]::ReadAllLines($cfgP, [System.Text.Encoding]::UTF8)) {
            if ($ln.Trim() -match '^PcName\s*=\s*(.+)$') { $pcName = $Matches[1].Trim(); break }
        }
    }
} catch {}

Log "=== LOCK_2ROOM_CADANGAN v1.0 | PC=$pcName | Restore3R=$Restore3R | DryRun=$DryRun ==="

function New-VmwareFolderUuid {
    $rng = New-Object System.Security.Cryptography.RNGCryptoServiceProvider
    $b = New-Object byte[] 16; $rng.GetBytes($b); $rng.Dispose()
    $b[0] = 0x52
    $p1 = (($b[0..7]  | ForEach-Object { "{0:x2}" -f $_ }) -join " ")
    $p2 = (($b[8..15] | ForEach-Object { "{0:x2}" -f $_ }) -join " ")
    return "folder:$p1-$p2"
}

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

function Get-VmxPathSlot([string]$vmxPath) {
    $bn = [System.IO.Path]::GetFileNameWithoutExtension($vmxPath)
    $dir = Split-Path -Leaf (Split-Path -Parent $vmxPath)
    if ($bn -match '(\d+)') { return [int]$Matches[1] }
    if ($dir -match '(\d+)') { return [int]$Matches[1] }
    return 9999
}

function Get-GuestIndexLabel([string]$guestOs) {
    $g = [string]$guestOs
    if ($g -match '(?i)windows10|windows9') { return "windows 10" }
    if ($g -match '(?i)windows8') { return "windows 8" }
    if ($g -match '(?i)winxp') { return "windows xp" }
    return "windows 7"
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
    if ($lckFiles.Count -eq 0) {
        try { Remove-Item -LiteralPath $vmxLckDir -Recurse -Force -EA Stop; return "cleaned_dir" } catch { return "skipped" }
    }
    $dead = @(); $live = 0
    foreach ($lf in $lckFiles) { if (Test-IsDeadGuiLckFile $lf.FullName) { $dead += $lf } else { $live++ } }
    if ($dead.Count -eq $lckFiles.Count -and $live -eq 0) {
        try { Remove-Item -LiteralPath $vmxLckDir -Recurse -Force -EA Stop; return "cleaned_dir" } catch { return "skipped" }
    }
    if ($dead.Count -gt 0) {
        foreach ($df in $dead) { try { Remove-Item -LiteralPath $df.FullName -Force -EA Stop } catch {} }
        return "cleaned_files"
    }
    return "skipped"
}

function Parse-IdpwLines([string]$rawText) {
    $accs = @()
    if ([string]::IsNullOrWhiteSpace($rawText)) { return $accs }
    foreach ($rawLn in ($rawText -split "`r?`n")) {
        $ln = $rawLn.Trim()
        if (-not $ln) { continue }
        $status = "idpb"; $rest = $ln
        if ($ln -match '^(?i)(idpb|id_kelar|id_error|id_red|id_minpoin|id_nonick)\s*[:|]\s*(.+)$') {
            $status = $Matches[1].Trim(); $rest = $Matches[2].Trim()
        }
        $parts = @($rest -split '[\t\s]+' | Where-Object { $_ -ne "" })
        if ($parts.Count -ge 1) {
            $idVal = $parts[0].Trim()
            $pwVal = if ($parts.Count -ge 2) { $parts[1].Trim() } else { "" }
            if ($idVal -and $idVal -notmatch '^(?i)(idpb|id_kelar|kosong)$') {
                $accs += [ordered]@{ status = $status; id = $idVal; pw = $pwVal; rawLine = $ln }
            }
        }
    }
    return $accs
}

function Pick-KodeFromCList([string]$listOut) {
    if (-not $listOut) { return "" }
    $cands = @()
    foreach ($ln in ($listOut -split "`r?`n")) {
        $t = $ln.Trim()
        if (-not $t -or $t -match '^Directory list' -or $t.StartsWith('$') -or $t.StartsWith('.')) { continue }
        if ($t -match '^(?i)(Windows|Users|Program Files|Program Files \(x86\)|ProgramData|ID|Ssc|Zepetto|PerfLogs|Recovery|System Volume Information|VMQueueAgent|VMwareBot|Documents and Settings|VBS|Temp|bootmgr|BOOTNXT|pagefile|hiberfil|swapfile|autoexec|config|SV[0-8])$') { continue }
        if ($t -match '\.[A-Za-z0-9]{1,5}$') { continue }
        if ($t -match '(?i)\b(BUNDIR|MASMED|TUTOR|KILL|ACEMODE|IVOS|JOB|TB1|TB2|PUBLIC|BEGINNER|TRAINING|EXPERT|CLAN)\b') { $cands += $t }
    }
    if ($cands.Count -gt 0) { return ($cands | Sort-Object { -$_.Length } | Select-Object -First 1) }
    return ""
}

function Extract-RoomKey([string]$kode) {
    if ($kode -match '(?i)\b(public|publik|expert|beginner|training|clan|war|premium)\s+(\d{1,3})\s+pw\s*([a-z0-9]+)\b') {
        $srv = $Matches[1].ToUpperInvariant(); if ($srv -eq "PUBLIK") { $srv = "PUBLIC" }
        return "$srv-$($Matches[2].PadLeft(3,'0'))-PW$($Matches[3].ToUpperInvariant())"
    }
    return ""
}

function Read-VmLiveForBackup($vmObj, [int]$idxNum) {
    $tmpId = Join-Path ([System.IO.Path]::GetFullPath($env:TEMP)) ("r3_idpw_" + $idxNum + "_" + [guid]::NewGuid().ToString("N").Substring(0,6) + ".txt")
    $idRaw = ""; $kodeVal = ""
    try {
        $rCopy = Invoke-Vmrun ("-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$($vmObj.Path)`" `"C:\ID\idpw.txt`" `"$tmpId`"") 15000
        if ($rCopy.ExitCode -eq 0 -and (Test-Path -LiteralPath $tmpId)) {
            $idRaw = [System.IO.File]::ReadAllText($tmpId, [System.Text.Encoding]::UTF8)
        }
    } catch {}
    try { if (Test-Path -LiteralPath $tmpId) { Remove-Item -LiteralPath $tmpId -Force -EA SilentlyContinue } } catch {}
    try {
        $rDir = Invoke-Vmrun ("-T ws -gu Administrator -gp `"`" listDirectoryInGuest `"$($vmObj.Path)`" `"C:\\`"") 12000
        if ($rDir.ExitCode -eq 0) { $kodeVal = Pick-KodeFromCList $rDir.Out }
    } catch {}
    $accs = @(Parse-IdpwLines $idRaw)
    $isTb = ($vmObj.DisplayName -match '(?i)\bTB\b') -or ($kodeVal -match '(?i)\bTB[12]?\b')
    return [ordered]@{
        vmName       = $vmObj.DisplayName
        vmxPath      = $vmObj.Path
        role         = $(if ($isTb) { "TB" } else { "JOB" })
        kode         = $kodeVal
        roomKey      = (Extract-RoomKey $kodeVal)
        accounts     = $accs
        accountCount = $accs.Count
    }
}

# [1/6] Parse inventory.vmls (pertahankan exact DisplayName, UUID, guestOS, path!)
if (-not (Test-Path -LiteralPath $invPath)) { Log "[ERROR] inventory.vmls tidak ditemukan: $invPath"; exit 1 }
$runSet = Get-RunningVmxSet
$entries = @{}
foreach ($ln in [System.IO.File]::ReadAllLines($invPath, $ansiEnc)) {
    if ($ln -match '^(vmlist\d+)\.([A-Za-z0-9_]+)\s*=\s*"(.*)"\s*$') {
        $id = $Matches[1]; $k = $Matches[2]; $v = $Matches[3]
        if (-not $entries.ContainsKey($id)) { $entries[$id] = @{} }
        $entries[$id][$k] = $v
    }
}

$existingFolderUuids = @{}
$folderIdToName = @{}
foreach ($e in $entries.Values) {
    $cfg = [string]$e["config"]; $typ = [string]$e["Type"]; $iid = [string]$e["ItemID"]; $dn = [string]$e["DisplayName"]; $uu = [string]$e["UUID"]
    if (($typ -eq "2" -or $cfg -match '^folder' -or $uu -match '^folder:' -or -not $cfg) -and $iid -and $dn) {
        $folderIdToName[$iid] = $dn
        if ($uu -match '^folder:') { $existingFolderUuids[$dn] = $uu }
    }
}

$allVms = New-Object 'System.Collections.Generic.List[object]'
$seenPath = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
foreach ($e in $entries.Values) {
    $cfg = ([string]$e["config"]).Trim() -replace '\\\\', '\'
    if (-not $cfg -or -not $cfg.EndsWith(".vmx", [System.StringComparison]::OrdinalIgnoreCase)) { continue }
    if (-not (Test-Path -LiteralPath $cfg)) { continue }
    $fp = [System.IO.Path]::GetFullPath($cfg)
    if (-not $seenPath.Add($fp)) { continue }

    $dn = [string]$e["DisplayName"]
    $uu = [string]$e["UUID"]
    $guest = "windows7"
    $vmxDisp = ""
    try {
        foreach ($vl in [System.IO.File]::ReadAllLines($fp, $ansiEnc)) {
            if ($vl -match '^\s*displayName\s*=\s*"([^"]*)"') { $vmxDisp = $Matches[1].Trim() }
            elseif ($vl -match '^\s*uuid\.bios\s*=\s*"([^"]*)"') { if (-not $uu) { $uu = $Matches[1].Trim() } }
            elseif ($vl -match '^\s*guestOS\s*=\s*"([^"]*)"') { $guest = $Matches[1].Trim() }
        }
    } catch {}
    if ([string]::IsNullOrWhiteSpace($dn)) { $dn = if ($vmxDisp) { $vmxDisp } else { [System.IO.Path]::GetFileNameWithoutExtension($fp) } }

    # Skip template/master/00 jika ada
    if ($dn -match '^(?i)(0+|master|template|base)$') { continue }

    $pid0 = [string]$e["ParentID"]
    $curFolder = if ($pid0 -and $folderIdToName.ContainsKey($pid0)) { $folderIdToName[$pid0] } else { "(ROOT)" }
    $allVms.Add([PSCustomObject]@{
        Path        = $fp
        DisplayName = $dn
        Uuid        = $uu
        Guest       = (Get-GuestIndexLabel $guest)
        VmxSlot     = (Get-VmxPathSlot $fp)
        Running     = $runSet.Contains($fp)
        CurFolder   = $curFolder
    })
}

Log "[1/6] Inventory dibaca: Total=$($allVms.Count) VM | Running=$($runSet.Count) VM"
if ($allVms.Count -lt 19 -or $allVms.Count -gt 30) {
    Log "[GUARD STOP] Jumlah VM ($($allVms.Count)) di luar rentang PC 3-Room (19..30 VM) -> batal demi keamanan!"
    exit 1
}

# [2/6] Bangun daftar Folder 1 (Aktif) & Folder 2 (Cadangan)
$f1List = @()
$f2List = @()
$finalFolder1Name = if ($Restore3R) { "AKTIF 3R" } else { $ActiveFolderName }
$finalTargetVm    = if ($Restore3R) { $allVms.Count } else { $TargetActiveCount }

if ($Restore3R) {
    $f1List = @($allVms | Sort-Object VmxSlot, DisplayName)
    $f2List = @()
    Log "[2/6] MODE RESTORE 3R: Menggabungkan semua $($f1List.Count) VM ke Folder '$finalFolder1Name' (0 CADANGAN)!"
} else {
    if (-not [string]::IsNullOrWhiteSpace($CadanganVmxSlots)) {
        $cadSlotSet = New-Object 'System.Collections.Generic.HashSet[int]'
        foreach ($tok in ($CadanganVmxSlots -split '[,\s;|]+' | Where-Object { $_ -match '^\d+$' })) {
            $null = $cadSlotSet.Add([int]$tok)
        }
        $f2List = @($allVms | Where-Object { $cadSlotSet.Contains($_.VmxSlot) } | Sort-Object VmxSlot, DisplayName)
        $f1List = @($allVms | Where-Object { -not $cadSlotSet.Contains($_.VmxSlot) } | Sort-Object VmxSlot, DisplayName)
        if ($f1List.Count -lt 15 -or $f1List.Count -gt 19 -or $f2List.Count -lt 5) {
            Log "[GUARD STOP] Split eksplisit tidak valid: AKTIF=$($f1List.Count), CADANGAN=$($f2List.Count)!"
            exit 1
        }
    } else {
        # Auto Smart Rule: semua VM yg SEDANG MENYALA diprioritaskan tetap di AKTIF 2R, dilengkapi slot VMX terkecil s/d 18 VM!
        $ordered = New-Object 'System.Collections.Generic.List[object]'
        foreach ($v in ($allVms | Where-Object { $_.Running } | Sort-Object VmxSlot, DisplayName)) { $ordered.Add($v) }
        foreach ($v in ($allVms | Where-Object { -not $_.Running } | Sort-Object VmxSlot, DisplayName)) { $ordered.Add($v) }
        $f1List = @($ordered | Select-Object -First $TargetActiveCount | Sort-Object VmxSlot, DisplayName)
        $f1Set = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
        foreach ($v in $f1List) { $null = $f1Set.Add($v.Path) }
        $f2List = @($allVms | Where-Object { -not $f1Set.Contains($_.Path) } | Sort-Object VmxSlot, DisplayName)
    }
    $f1RunCnt = @($f1List | Where-Object { $_.Running }).Count
    $f2RunCnt = @($f2List | Where-Object { $_.Running }).Count
    Log "[2/6] Rencana Split 2-Room:"
    Log ("      Folder 1 '$finalFolder1Name' ($($f1List.Count) VM, ON=$f1RunCnt): " + (($f1List | ForEach-Object { "$($_.DisplayName)[#$($_.VmxSlot)$(if($_.Running){'*'})]" }) -join ", "))
    Log ("      Folder 2 '$CadanganFolderName' ($($f2List.Count) VM, ON=$f2RunCnt): " + (($f2List | ForEach-Object { "$($_.DisplayName)[#$($_.VmxSlot)$(if($_.Running){'*'})]" }) -join ", "))
}

if ($DryRun) {
    Log "[DRY-RUN] Preview selesai. 0 VM disentuh, 0 file diubah."
    exit 0
}

# [3/6] Jika ada VM CADANGAN yang sedang menyala -> Backup LIVE ID dulu lalu matikan HANYA VM CADANGAN!
$vmRecords = @()
$stoppedCadCnt = 0
if (-not $Restore3R -and $f2List.Count -gt 0) {
    $cadRunning = @($f2List | Where-Object { (Get-RunningVmxSet).Contains($_.Path) })
    if ($cadRunning.Count -gt 0) {
        Log "[3/6] Terdeteksi $($cadRunning.Count) VM di '$CadanganFolderName' sedang menyala -> baca backup ID dulu lalu matikan HANYA VM CADANGAN!"
        $ri = 0
        foreach ($cv in $cadRunning) {
            $ri++
            $rec = Read-VmLiveForBackup $cv $ri
            if ($rec.accountCount -gt 0 -or $rec.kode) { $vmRecords += $rec }
            $idsStr = (@($rec.accounts | ForEach-Object { "$($_.status):$($_.id)" }) -join ", ")
            Log "      [BACKUP-R3] $($cv.DisplayName) (#$($cv.VmxSlot)) | role=$($rec.role) | acc=$($rec.accountCount) [$idsStr] | kode=$($rec.kode)"
        }
        if ($vmRecords.Count -gt 0) {
            $bakDir = Join-Path $hostDir "backups"
            New-Item -ItemType Directory -Path $bakDir -Force | Out-Null
            $bakFile = Join-Path $bakDir ("room3_lock2r_" + (Get-Date -Format "yyyyMMdd_HHmmss") + ".json")
            [System.IO.File]::WriteAllText($bakFile, ([ordered]@{ pcName = $pcName; createdAt = (Get-Date -Format "yyyy-MM-dd HH:mm:ss"); vms = $vmRecords } | ConvertTo-Json -Depth 6), (New-Object System.Text.UTF8Encoding($false)))
            Log "      Backup lokal disimpan: $bakFile"
        }

        $cadPathSet = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
        foreach ($cv in $cadRunning) { $null = $cadPathSet.Add($cv.Path) }

        # Soft stop paralel
        $sProcs = @()
        foreach ($cv in $cadRunning) {
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = $vmrun; $psi.Arguments = "-T ws stop `"$($cv.Path)`" soft"
            $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
            $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
            $sProcs += [System.Diagnostics.Process]::Start($psi)
        }
        foreach ($sp in $sProcs) { if (-not $sp.WaitForExit(14000)) { try { $sp.Kill() } catch {} }; try { $sp.Dispose() } catch {} }
        Start-Sleep -Seconds 2

        foreach ($cv in @($cadRunning | Where-Object { (Get-RunningVmxSet).Contains($_.Path) })) {
            $null = Invoke-Vmrun ("-T ws stop `"$($cv.Path)`" hard") 15000
        }
        Start-Sleep -Seconds 2

        foreach ($wp in @(Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe' OR Name='vmware-vmx-debug.exe'" -EA SilentlyContinue)) {
            $cl = [string]$wp.CommandLine; $vp = ""
            if ($cl -match '"([A-Za-z]:\\[^"]+\.vmx)"') { $vp = [System.IO.Path]::GetFullPath($Matches[1].Trim()) }
            elseif ($cl -match '([A-Za-z]:\\[^\r\n"]+?\.vmx)') { $vp = [System.IO.Path]::GetFullPath($Matches[1].Trim()) }
            if ($vp -and $cadPathSet.Contains($vp)) {
                try { Stop-Process -Id ([int]$wp.ProcessId) -Force -EA SilentlyContinue } catch {}
            }
        }
        Start-Sleep -Seconds 2

        $leftOn = @($cadRunning | Where-Object { (Get-RunningVmxSet).Contains($_.Path) }).Count
        if ($leftOn -gt 0) {
            Log "[ERROR] Masih ada $leftOn VM CADANGAN belum mati -> STOP AMAN!"
            exit 1
        }
        foreach ($cv in $cadRunning) {
            $vDir = Split-Path -Parent $cv.Path
            if ($vDir -and (Test-Path -LiteralPath $vDir)) {
                foreach ($lf in @(Get-ChildItem -LiteralPath $vDir -Force -EA SilentlyContinue | Where-Object { $_.Name -match '(?i)\.(lck|vmss|vmx~)$' -or ($_.Name -match '(?i)\.vmem$' -and $_.Name -notmatch '(?i)snapshot') })) {
                    try { Remove-Item -LiteralPath $lf.FullName -Recurse -Force -EA SilentlyContinue } catch {}
                }
            }
        }
        $stoppedCadCnt = $cadRunning.Count
        Log "      [OK] $stoppedCadCnt/$($cadRunning.Count) VM CADANGAN dimatikan bersih! VM AKTIF 2R 100% tetap jalan."
    } else {
        Log "[3/6] 0 VM CADANGAN yang menyala -> 0 VM perlu dimatikan (100% zero downtime)!"
    }
} else {
    Log "[3/6] Mode Restore3R -> 0 VM dimatikan."
}

$vmxBeforeGui = (Get-RunningVmxSet).Count

# [4/6] Bangun & Kunci inventory.vmls (pure windows-1252, 0 BOM) + inventory_golden.vmls + active_vms_snapshot + config.ini + OPEN_VM_V85.ps1 v9.5!
Log "[4/6] Menyusun inventory.vmls 2-Folder ('$finalFolder1Name' + '$CadanganFolderName') secara disconnect-safe..."

# Pastikan disconnect-safe di preferences.ini
$prefPaths = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
if ($env:APPDATA) { $null = $prefPaths.Add((Join-Path $env:APPDATA "VMware\preferences.ini")) }
$null = $prefPaths.Add("C:\Users\Administrator\AppData\Roaming\VMware\preferences.ini")
foreach ($pp in $prefPaths) {
    if (-not (Test-Path -LiteralPath $pp)) { continue }
    try {
        $kept = New-Object 'System.Collections.Generic.List[string]'
        foreach ($ln in (Get-Content -LiteralPath $pp -EA SilentlyContinue)) {
            if ([string]$ln -match '^\s*pref\.(?:ws|vmplayer)\.exit\.vmAction') { continue }
            if ([string]$ln -match '^\s*pref\.ws\.session\.window\d+\.' -or [string]$ln -match '^\s*pref\.ws\.currentObj') { continue }
            $kept.Add([string]$ln)
        }
        $kept.Add('pref.ws.exit.vmAction = "disconnect"')
        $kept.Add('pref.vmplayer.exit.vmAction = "disconnect"')
        [System.IO.File]::WriteAllLines($pp, $kept.ToArray(), $ansiEnc)
    } catch {}
}

# Tutup HANYA GUI vmware.exe (0% sentuh vmware-vmx.exe!)
foreach ($gp in @(Get-Process -Name "vmware" -EA SilentlyContinue)) { try { $null = $gp.CloseMainWindow() } catch {} }
Start-Sleep -Seconds 3
foreach ($gp in @(Get-Process -Name "vmware", "vmware-tray" -EA SilentlyContinue)) { try { Stop-Process -Id $gp.Id -Force -EA SilentlyContinue } catch {} }
Start-Sleep -Seconds 1

$vmxAfterGuiClose = (Get-RunningVmxSet).Count
Log "      GUI vmware.exe ditutup -> verifikasi vmware-vmx.exe tetap hidup: $vmxAfterGuiClose/$vmxBeforeGui"

# Bersihkan dead GUI lock (*.vmx.lck milik PID vmware.exe mati)
$cleanedGui = 0
foreach ($rv in (Get-RunningVmxSet)) {
    $rc = Clear-DeadVmwareGuiLock "$rv.lck"
    if ($rc -eq "cleaned_dir" -or $rc -eq "cleaned_files") { $cleanedGui++ }
}
if ($cleanedGui -gt 0) { Log "      Dead GUI lock dibersihkan: $cleanedGui" }

# Susun konten inventory.vmls bersih (standar VMware Workstation 10/12 windows-1252, 0 BOM)
$f1Uuid = if ($existingFolderUuids.ContainsKey($finalFolder1Name)) { $existingFolderUuids[$finalFolder1Name] } else { New-VmwareFolderUuid }
$f2Uuid = if ($existingFolderUuids.ContainsKey($CadanganFolderName)) { $existingFolderUuids[$CadanganFolderName] } else { New-VmwareFolderUuid }

$sb = New-Object System.Text.StringBuilder
[void]$sb.AppendLine('.encoding = "windows-1252"')
[void]$sb.AppendLine('vmlist1.config = "folder1"')
[void]$sb.AppendLine('vmlist1.Type = "2"')
[void]$sb.AppendLine(('vmlist1.DisplayName = "{0}"' -f $finalFolder1Name))
[void]$sb.AppendLine('vmlist1.ParentID = "0"')
[void]$sb.AppendLine('vmlist1.ItemID = "1"')
[void]$sb.AppendLine('vmlist1.SeqID = "0"')
[void]$sb.AppendLine('vmlist1.IsFavorite = "FALSE"')
[void]$sb.AppendLine(('vmlist1.UUID = "{0}"' -f $f1Uuid))
[void]$sb.AppendLine('vmlist1.Expanded = "TRUE"')

$nextId = 3
$seq1 = 0
$indexItems = New-Object 'System.Collections.Generic.List[object]'
foreach ($v in $f1List) {
    $id = $nextId++
    [void]$sb.AppendLine(('vmlist{0}.config = "{1}"' -f $id, $v.Path))
    [void]$sb.AppendLine(('vmlist{0}.DisplayName = "{1}"' -f $id, $v.DisplayName.Replace('"', '')))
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

if ($f2List.Count -gt 0) {
    [void]$sb.AppendLine('vmlist2.config = "folder2"')
    [void]$sb.AppendLine('vmlist2.Type = "2"')
    [void]$sb.AppendLine(('vmlist2.DisplayName = "{0}"' -f $CadanganFolderName))
    [void]$sb.AppendLine('vmlist2.ParentID = "0"')
    [void]$sb.AppendLine('vmlist2.ItemID = "2"')
    [void]$sb.AppendLine('vmlist2.SeqID = "1"')
    [void]$sb.AppendLine('vmlist2.IsFavorite = "FALSE"')
    [void]$sb.AppendLine(('vmlist2.UUID = "{0}"' -f $f2Uuid))
    [void]$sb.AppendLine('vmlist2.Expanded = "FALSE"')

    $seq2 = 0
    foreach ($v in $f2List) {
        $id = $nextId++
        [void]$sb.AppendLine(('vmlist{0}.config = "{1}"' -f $id, $v.Path))
        [void]$sb.AppendLine(('vmlist{0}.DisplayName = "{1}"' -f $id, $v.DisplayName.Replace('"', '')))
        [void]$sb.AppendLine(('vmlist{0}.ParentID = "2"' -f $id))
        [void]$sb.AppendLine(('vmlist{0}.ItemID = "{0}"' -f $id))
        [void]$sb.AppendLine(('vmlist{0}.SeqID = "{1}"' -f $id, $seq2))
        [void]$sb.AppendLine(('vmlist{0}.IsFavorite = "FALSE"' -f $id))
        [void]$sb.AppendLine(('vmlist{0}.IsClone = "TRUE"' -f $id))
        [void]$sb.AppendLine(('vmlist{0}.CfgVersion = "8"' -f $id))
        [void]$sb.AppendLine(('vmlist{0}.State = "normal"' -f $id))
        if ($v.Uuid) { [void]$sb.AppendLine(('vmlist{0}.UUID = "{1}"' -f $id, $v.Uuid)) }
        [void]$sb.AppendLine(('vmlist{0}.IsCfgPathNormalized = "TRUE"' -f $id))
        $indexItems.Add($v); $seq2++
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

# Backup lama + tulis atomic zero-BOM windows-1252 + sync inventory_golden.vmls!
New-Item -ItemType Directory -Path $hostDir -Force | Out-Null
$tsBak = Get-Date -Format "yyyyMMdd_HHmmss"
Copy-Item -LiteralPath $invPath -Destination (Join-Path $hostDir "inventory_pre_2r_$tsBak.vmls") -Force -EA SilentlyContinue
foreach ($stale in @("$invPath~", "$invPath.tmp", "$invPath.lck")) {
    if (Test-Path -LiteralPath $stale) { Remove-Item -LiteralPath $stale -Recurse -Force -EA SilentlyContinue }
}
$tmpInv = "$invPath.new_tmp"
[System.IO.File]::WriteAllText($tmpInv, $newInvText, $ansiEnc)
[System.IO.File]::Copy($tmpInv, $invPath, $true)
[System.IO.File]::Delete($tmpInv)
[System.IO.File]::WriteAllText($goldenInv, $newInvText, $ansiEnc)

# Update active_vms_snapshot.txt (HANYA VM aktif!)
$f1Paths = @($f1List | ForEach-Object { $_.Path })
[System.IO.File]::WriteAllLines((Join-Path $hostDir "active_vms_snapshot.txt"), $f1Paths, (New-Object System.Text.UTF8Encoding($false)))

# Kunci ganda di Host\config.ini: AutoBootFolders & AutoBootTargetVm
try {
    $cfgP = Join-Path $hostDir "config.ini"
    if (Test-Path -LiteralPath $cfgP) {
        $outCfg = New-Object 'System.Collections.Generic.List[string]'
        $foundF = $false; $foundT = $false
        foreach ($cl in [System.IO.File]::ReadAllLines($cfgP, [System.Text.Encoding]::UTF8)) {
            if ($cl -match '^\s*AutoBootFolders\s*=') {
                if (-not $foundF) { $outCfg.Add("AutoBootFolders=$finalFolder1Name"); $foundF = $true }
            } elseif ($cl -match '^\s*AutoBootTargetVm\s*=') {
                if (-not $foundT) { $outCfg.Add("AutoBootTargetVm=$finalTargetVm"); $foundT = $true }
            } else {
                $outCfg.Add($cl)
            }
        }
        if (-not $foundF) { $outCfg.Add("AutoBootFolders=$finalFolder1Name") }
        if (-not $foundT) { $outCfg.Add("AutoBootTargetVm=$finalTargetVm") }
        [System.IO.File]::WriteAllLines($cfgP, $outCfg.ToArray(), (New-Object System.Text.UTF8Encoding($false)))
    }
} catch {}

# Update lokal Host\OPEN_VM_V85.ps1 ke v9.5 (agar cold reboot offline juga 100% hormati AutoBootFolders & CADANGAN!)
$openVmLocal = Join-Path $hostDir "OPEN_VM_V85.ps1"
try {
    $wc = New-Object System.Net.WebClient
    $tmpOpen = Join-Path ([System.IO.Path]::GetFullPath($env:TEMP)) ("open_vm_v95_" + $tsBak + ".ps1")
    $wc.DownloadFile($OpenVmV8Url, $tmpOpen)
    $wc.Dispose()
    if ((Test-Path -LiteralPath $tmpOpen) -and (Get-Item $tmpOpen).Length -gt 80000) {
        Copy-Item -LiteralPath $tmpOpen -Destination $openVmLocal -Force
        Log "      [OK] Host\OPEN_VM_V85.ps1 disinkronkan ke v9.5 ($((Get-Item $openVmLocal).Length)B)."
    }
    Remove-Item -LiteralPath $tmpOpen -Force -EA SilentlyContinue
} catch {
    Log "      [WARN] Gagal sync OPEN_VM_V85.ps1 v9.5 (pakai lokal yg ada): $($_.Exception.Message)"
}
Log "      [OK] inventory.vmls + inventory_golden.vmls + active_vms_snapshot.txt ($($f1Paths.Count) VM) + config.ini dikunci!"

# [5/6] Sinkronkan Target VM & Backup ID ke Hub
Log "[5/6] Mengirim sync ke Hub (TargetVm=$finalTargetVm, Folder='$finalFolder1Name', BackupVMs=$($vmRecords.Count))..."
$postBody = [ordered]@{
    secret                = $HubSecret
    pcName                = $pcName
    folder1Name           = $finalFolder1Name
    folder2OldName        = $(if ($Restore3R) { "CADANGAN" } else { "Room 3" })
    targetVm              = $finalTargetVm
    stoppedCount          = $stoppedCadCnt
    remainingRunningCount = (Get-RunningVmxSet).Count
    vms                   = $vmRecords
} | ConvertTo-Json -Depth 6
try {
    $hubResp = Invoke-RestMethod -Uri ("$HubHttpUrl/api/agent/room4-downgrade-ingest") -Method Post -ContentType "application/json; charset=utf-8" -Body ([System.Text.Encoding]::UTF8.GetBytes($postBody)) -TimeoutSec 35
    Log ("      [HUB OK] targetVm=$($hubResp.targetVm) | deletedRoutes=$($hubResp.deletedRoutes) | returned=$($hubResp.reconcile.returnedCount) | tbRel=$($hubResp.reconcile.tumbalReleasedCount)")
} catch {
    Log "      [HUB WARN] Gagal kirim ke Hub: $($_.Exception.Message)"
}

# [6/6] Buka kembali GUI 1 Jendela Penuh Small Thumbnails via OPEN_VM_V85.ps1 -FixViewOnly (0% restart VM!)
if (-not $SkipFixView) {
    if (Test-Path -LiteralPath $openVmLocal) {
        Log "[6/6] Membuka ulang GUI 1 Jendela Penuh '$finalFolder1Name' (Small Thumbnails, 0% restart VM)..."
        $psiFv = New-Object System.Diagnostics.ProcessStartInfo
        $psiFv.FileName = "powershell.exe"
        $psiFv.Arguments = "-NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$openVmLocal`" -FixViewOnly -NoPrompt"
        $psiFv.UseShellExecute = $false; $psiFv.CreateNoWindow = $true
        $psiFv.RedirectStandardOutput = $true; $psiFv.RedirectStandardError = $true
        $pFv = [System.Diagnostics.Process]::Start($psiFv)
        $null = $pFv.StandardOutput.ReadToEndAsync(); $null = $pFv.StandardError.ReadToEndAsync()
        $doneFv = $pFv.WaitForExit(115000)
        if (-not $doneFv) { try { $pFv.Kill() } catch {} }
        try { $pFv.Dispose() } catch {}
        Log "      [FIX-VIEW] Selesai (Exited=$doneFv)."
    }
    if ($Restore3R -and $StartMissingAfterRestore) {
        Log "[6B] Menyalakan VM Room 3 yang masih mati secara aman (gelombang Anti-SSD)..."
        $curRun = Get-RunningVmxSet
        foreach ($v in $f1List) {
            if ($curRun.Contains($v.Path)) { continue }
            $null = Invoke-Vmrun ("-T ws start `"$($v.Path)`" nogui") 35000
            Start-Sleep -Seconds 3
        }
    }
}

$finalRunCnt = (Get-RunningVmxSet).Count
$guiAlive = @(Get-Process -Name "vmware" -EA SilentlyContinue).Count
Log "=== SELESAI LOCK_2ROOM_CADANGAN | PC=$pcName | Folder1='$finalFolder1Name' ($($f1List.Count) VM) | CADANGAN=$($f2List.Count) VM | Running=$finalRunCnt | GUI=$guiAlive ==="
exit 0
