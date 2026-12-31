<#
.SYNOPSIS
    BACKUP_AND_DOWNGRADE_ROOM4.ps1 v1.0 — Backup ID Room 4 + Matikan 9 VM Room 4 + Pindah Folder 2 -> CADANGAN (0% Ganggu Room 1-3!)
    Alur Aman & Atomik:
      1) Identifikasi Folder 1 (27 VM / Room 1-3) & Folder 2 (9 VM / Room 4) dari inventory.vmls (Hard Guard: harus 25-28 & 8-10 VM!)
      2) Baca LIVE C:\ID\idpw.txt & file kode C:\ dari seluruh 9 VM Room 4 (jika ada yg mati & -ReadStopped aktif, nyalakan ringan nogui -> baca -> matikan!)
      3) Matikan HANYA 9 VM Room 4 (soft -> hard -> PID kill spesifik 9 vmx) & verifikasi 0/9 Room 4 menyala (Room 1-3 27 VM 100% TETAP JALAN!)
      4) Tutup GUI vmware.exe dengan disconnect-safe -> Rename Folder 2 di inventory.vmls menjadi "CADANGAN" (0 BOM) ->
         Update inventory_golden.vmls + active_vms_snapshot.txt (27 VM saja) + config.ini (AutoBootFolders=<Folder1>) ->
         Buka kembali GUI 1 Jendela Penuh 27 Small Thumbnails via OPEN_VM_V85.ps1 -FixViewOnly (0 VM restart!)
      5) Kirim payload backup Room 4 ke Hub (/api/agent/room4-downgrade-ingest) SETELAH 0/9 Room 4 terkonfirmasi mati ->
         ID JOB balik ke stok stage (PRIORITAS) / kelar -> OUT CLAN, ID TB dilepas AVAILABLE, Target VM -> 27, Routing Room 4 dihapus!
#>
param(
    [string]$HubHttpUrl = "https://pb.kasirdygi.xyz",
    [string]$HubSecret = "50f189b187faec6ad5981c2f7f3bcd86",
    [switch]$ReadStopped,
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

$docsDir = [Environment]::GetFolderPath("MyDocuments")
$hostDir = Join-Path $docsDir "VMwareBot\Host"
$invPath = Join-Path ([Environment]::GetFolderPath("ApplicationData")) "VMware\inventory.vmls"
$pcName = $env:COMPUTERNAME
try {
    $cfgP = Join-Path $hostDir "config.ini"
    if (Test-Path -LiteralPath $cfgP) {
        foreach ($ln in [System.IO.File]::ReadAllLines($cfgP, [System.Text.Encoding]::UTF8)) {
            if ($ln.Trim() -match '^PcName\s*=\s*(.+)$') { $pcName = $Matches[1].Trim(); break }
        }
    }
} catch {}

Log "=== BACKUP & DOWNGRADE ROOM 4 -> CADANGAN v1.0 | PC=$pcName | DryRun=$DryRun | ReadStopped=$ReadStopped ==="

function Invoke-Vmrun([string]$argStr, [int]$timeoutMs = 15000) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $vmrun
    $psi.Arguments = $argStr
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

function Is-IgnoredFolder([string]$nm) {
    $s = ($nm -as [string]).Trim().ToLowerInvariant()
    if (-not $s) { return $true }
    return ($s -match 'cadangan|backup|bak|off|mati|hapus|unused|arsip|nonaktif|old|rusak|master|template|sisa|sampah')
}

function Parse-IdpwLines([string]$rawText) {
    $accs = @()
    if ([string]::IsNullOrWhiteSpace($rawText)) { return $accs }
    foreach ($rawLn in ($rawText -split "`r?`n")) {
        $ln = $rawLn.Trim()
        if (-not $ln) { continue }
        $status = "idpb"
        $rest = $ln
        if ($ln -match '^(?i)(idpb|id_kelar|id_error|id_red|id_minpoin|id_nonick)\s*[:|]\s*(.+)$') {
            $status = $Matches[1].Trim()
            $rest = $Matches[2].Trim()
        }
        $parts = @($rest -split '[\t\s]+' | Where-Object { $_ -ne "" })
        if ($parts.Count -ge 1) {
            $idVal = $parts[0].Trim()
            $pwVal = if ($parts.Count -ge 2) { $parts[1].Trim() } else { "" }
            if ($idVal -and $idVal -notmatch '^(?i)(idpb|id_kelar|kosong)$') {
                $accs += [ordered]@{
                    status  = $status
                    id      = $idVal
                    pw      = $pwVal
                    rawLine = $ln
                }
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
        if ($t -match '(?i)\b(BUNDIR|MASMED|TUTOR|KILL|ACEMODE|IVOS|JOB|TB1|TB2|PUBLIC|BEGINNER|TRAINING|EXPERT|CLAN)\b') {
            $cands += $t
        }
    }
    if ($cands.Count -gt 0) {
        return ($cands | Sort-Object { -$_.Length } | Select-Object -First 1)
    }
    return ""
}

function Extract-RoomKey([string]$kode) {
    if ($kode -match '(?i)\b(public|publik|expert|beginner|training|clan|war|premium)\s+(\d{1,3})\s+pw\s*([a-z0-9]+)\b') {
        $srv = $Matches[1].ToUpperInvariant(); if ($srv -eq "PUBLIK") { $srv = "PUBLIC" }
        return "$srv-$($Matches[2].PadLeft(3,'0'))-PW$($Matches[3].ToUpperInvariant())"
    }
    return ""
}

# [1/6] Parse inventory.vmls -> pastikan Folder 1 (27 VM) & Folder 2 (9 VM / Room 4)
if (-not (Test-Path -LiteralPath $invPath)) { Log "[ERROR] inventory.vmls tidak ditemukan: $invPath"; exit 1 }
$invLines = [System.IO.File]::ReadAllLines($invPath, [System.Text.Encoding]::Default)
$entries = @{}
foreach ($ln in $invLines) {
    if ($ln -match '^(vmlist\d+)\.([A-Za-z0-9_]+)\s*=\s*"(.*)"\s*$') {
        $id = $Matches[1]; $k = $Matches[2]; $v = $Matches[3]
        if (-not $entries.ContainsKey($id)) { $entries[$id] = @{} }
        $entries[$id][$k] = $v
    }
}

$folderById = @{}
foreach ($kv in $entries.GetEnumerator()) {
    $e = $kv.Value
    $cfg = [string]$e["config"]; $typ = [string]$e["Type"]; $iid = [string]$e["ItemID"]; $dn = [string]$e["DisplayName"]; $uu = [string]$e["UUID"]
    $isF = ($typ -eq "2") -or ($cfg -match '^folder') -or ($uu -match '^folder:') -or (-not $cfg)
    if ($isF -and $iid -and $dn) {
        $folderById[$iid] = [PSCustomObject]@{ Slot = $kv.Key; ItemID = $iid; Name = $dn; Vms = New-Object 'System.Collections.Generic.List[object]' }
    }
}

foreach ($e in $entries.Values) {
    $cfg = ([string]$e["config"]).Trim()
    if (-not $cfg -or -not $cfg.EndsWith(".vmx", [System.StringComparison]::OrdinalIgnoreCase)) { continue }
    if (-not (Test-Path -LiteralPath $cfg)) { continue }
    $fp = [System.IO.Path]::GetFullPath($cfg)
    $pid0 = [string]$e["ParentID"]
    $dn = [string]$e["DisplayName"]
    if (-not $dn) { $dn = [System.IO.Path]::GetFileNameWithoutExtension($fp) }
    if ($pid0 -and $folderById.ContainsKey($pid0)) {
        $folderById[$pid0].Vms.Add([PSCustomObject]@{ DisplayName = $dn; VmxPath = $fp })
    }
}

$activeFolders = @($folderById.Values | Where-Object { $_.Vms.Count -gt 0 -and -not (Is-IgnoredFolder $_.Name) } | Sort-Object { -$_.Vms.Count }, { $_.Name })
if ($activeFolders.Count -lt 2) {
    $alreadyCad = @($folderById.Values | Where-Object { $_.Name -match '(?i)CADANGAN' -and $_.Vms.Count -ge 8 })
    if ($activeFolders.Count -eq 1 -and $activeFolders[0].Vms.Count -le 28 -and $alreadyCad.Count -ge 1) {
        Log "[ALREADY-DONE] PC ini sudah 3 Room ($($activeFolders[0].Name)=$($activeFolders[0].Vms.Count) VM, $($alreadyCad[0].Name)=$($alreadyCad[0].Vms.Count) VM)!"
        exit 0
    }
    Log "[STOP AMAN] Struktur folder aktif bukan 2 folder (ditemukan $($activeFolders.Count) folder aktif) -> batal agar aman!"
    exit 1
}

$f1 = $activeFolders[0]
$f2 = $activeFolders[1]
if ($f1.Vms.Count -lt 24 -or $f1.Vms.Count -gt 28 -or $f2.Vms.Count -lt 8 -or $f2.Vms.Count -gt 10) {
    Log "[STOP AMAN] Jumlah VM tidak sesuai pola 3R+1R (Folder1 '$($f1.Name)'=$($f1.Vms.Count), Folder2 '$($f2.Name)'=$($f2.Vms.Count)) -> batal!"
    exit 1
}

$runSet = Get-RunningVmxSet
$f2Vms = @($f2.Vms | Sort-Object {
    if ($_.DisplayName -match '(\d+)') { [int]$Matches[1] } else { 9999 }
}, { $_.DisplayName })
$f2On  = @($f2Vms | Where-Object { $runSet.Contains($_.VmxPath) })
$f2Off = @($f2Vms | Where-Object { -not $runSet.Contains($_.VmxPath) })
$f1On  = @($f1.Vms | Where-Object { $runSet.Contains($_.VmxPath) })

Log "[1/6] Layout Valid: Folder1='$($f1.Name)' ($($f1.Vms.Count) VM, ON=$($f1On.Count)) | Folder2='$($f2.Name)' ($($f2Vms.Count) VM Room 4, ON=$($f2On.Count), OFF=$($f2Off.Count))"

if ($DryRun) {
    Log "[DRY-RUN] Akan backup & matikan $($f2Vms.Count) VM di '$($f2.Name)' lalu rename '$($f2.Name)' -> 'CADANGAN'. 0 aksi dilakukan."
    exit 0
}

# [2/6] Baca LIVE C:\ID\idpw.txt & kode C:\ dari SEMUA 9 VM Room 4 (Folder 2)
$tmpDir = Join-Path $env:TEMP ("r4_bak_" + (Get-Random -Maximum 99999))
New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null
$vmRecords = @()
$tempStarted = New-Object 'System.Collections.Generic.List[string]'

function Read-Room4VmLive([object]$vmObj, [int]$idx) {
    $vp = $vmObj.VmxPath
    $dn = $vmObj.DisplayName
    $dstId = Join-Path $tmpDir ("idpw_$idx.txt")
    $cp = Invoke-Vmrun ("-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$vp`" `"C:\ID\idpw.txt`" `"$dstId`"") 14000
    if ($cp.ExitCode -ne 0 -or -not (Test-Path -LiteralPath $dstId)) {
        Start-Sleep -Milliseconds 1200
        $cp = Invoke-Vmrun ("-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$vp`" `"C:\ID\idpw.txt`" `"$dstId`"") 14000
    }
    if ($cp.ExitCode -ne 0 -or -not (Test-Path -LiteralPath $dstId)) {
        $cp = Invoke-Vmrun ("-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$vp`" `"C:\ID\idpb.txt`" `"$dstId`"") 14000
    }
    $idRaw = if (Test-Path -LiteralPath $dstId) { [System.IO.File]::ReadAllText($dstId, [System.Text.Encoding]::UTF8) } else { "" }
    $ls = Invoke-Vmrun ("-T ws -gu Administrator -gp `"`" listDirectoryInGuest `"$vp`" `"C:\\`"" ) 12000
    $kode = if ($ls.ExitCode -eq 0) { Pick-KodeFromCList $ls.Out } else { "" }
    $isTb = ($kode -match '(?i)\bTB\d*\b') -or ($dn -match '(?i)\b(TB\d*|TUMBAL)\b')
    $role = if ($isTb) { "TB" } else { "JOB" }
    $roomKey = Extract-RoomKey $kode
    $accs = @(Parse-IdpwLines $idRaw)
    $vmNum = 0
    if ($dn -match '(\d+)') { $vmNum = [int]$Matches[1] }
    elseif ([System.IO.Path]::GetFileNameWithoutExtension($vp) -match '(\d+)') { $vmNum = [int]$Matches[1] }

    return [ordered]@{
        vmName       = $dn
        displayName  = $dn
        vmxPath      = $vp
        vmNum        = $vmNum
        roomIndex    = 4
        room         = $roomKey
        role         = $role
        kode         = $kode
        idpwRaw      = $idRaw.Trim()
        accountCount = $accs.Count
        accounts     = $accs
        readOk       = ($cp.ExitCode -eq 0 -or $ls.ExitCode -eq 0)
    }
}

Log "[2/6] Membaca LIVE C:\ID\idpw.txt & C:\ kode dari $($f2On.Count) VM Room 4 yang sedang menyala..."
$idxCounter = 0
foreach ($v in $f2On) {
    $idxCounter++
    $rec = Read-Room4VmLive $v $idxCounter
    $vmRecords += $rec
    $idsStr = (@($rec.accounts | ForEach-Object { "$($_.status):$($_.id)" }) -join ", ")
    Log ("      [READ] $($v.DisplayName) | role=$($rec.role) | acc=$($rec.accountCount) [$idsStr] | kode=$($rec.kode)")
}

# Jika ada VM Room 4 yang mati & -ReadStopped aktif -> nyalakan ringan batch 3-4 nogui -> baca -> langsung ikut dimatikan di step 3
if ($f2Off.Count -gt 0 -and $ReadStopped) {
    Log "      Menyalakan sementara $($f2Off.Count) VM Room 4 yang mati (-ReadStopped, nogui) untuk tarik ID..."
    for ($b = 0; $b -lt $f2Off.Count; $b += 4) {
        $eIdx = [Math]::Min($b + 3, $f2Off.Count - 1)
        $sub = @($f2Off[$b..$eIdx])
        foreach ($sv in $sub) {
            $null = Invoke-Vmrun ("-T ws start `"$($sv.VmxPath)`" nogui") 35000
            $tempStarted.Add($sv.VmxPath)
            Start-Sleep -Seconds 3
        }
        # Tunggu Tools siap (maks 70s)
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        $pendingSub = New-Object 'System.Collections.Generic.List[object]'
        foreach ($sv in $sub) { $pendingSub.Add($sv) }
        while ($pendingSub.Count -gt 0 -and $sw.Elapsed.TotalSeconds -lt 70) {
            Start-Sleep -Seconds 4
            for ($pi = $pendingSub.Count - 1; $pi -ge 0; $pi--) {
                $sv = $pendingSub[$pi]
                $chk = Invoke-Vmrun ("-T ws -gu Administrator -gp `"`" listDirectoryInGuest `"$($sv.VmxPath)`" `"C:\ID`"" ) 8000
                if ($chk.ExitCode -eq 0) {
                    $idxCounter++
                    $rec = Read-Room4VmLive $sv $idxCounter
                    $vmRecords += $rec
                    $idsStr = (@($rec.accounts | ForEach-Object { "$($_.status):$($_.id)" }) -join ", ")
                    Log ("      [READ-OFF] $($sv.DisplayName) | role=$($rec.role) | acc=$($rec.accountCount) [$idsStr] | kode=$($rec.kode)")
                    $pendingSub.RemoveAt($pi)
                }
            }
        }
        foreach ($miss in $pendingSub) {
            Log "      [WARN] $($miss.DisplayName) VMware Tools tidak siap dalam 70s (dilewati)."
        }
        # Matikan batch sementara ini sebelum batch berikutnya agar RAM tetap lega
        foreach ($sv in $sub) {
            $null = Invoke-Vmrun ("-T ws stop `"$($sv.VmxPath)`" hard") 15000
        }
        Start-Sleep -Seconds 2
    }
}

# Simpan backup lokal JSON di Host terlebih dahulu (anti hilang data!)
$bakDir = Join-Path $hostDir "backups"
New-Item -ItemType Directory -Path $bakDir -Force | Out-Null
$localBakPath = Join-Path $bakDir ("room4_downgrade_" + (Get-Date -Format "yyyyMMdd_HHmmss") + ".json")
$localBakJson = [ordered]@{
    pcName       = $pcName
    createdAt    = (Get-Date -Format "yyyy-MM-dd HH:mm:ss")
    folder1Name  = $f1.Name
    folder2Old   = $f2.Name
    vms          = $vmRecords
} | ConvertTo-Json -Depth 6
[System.IO.File]::WriteAllText($localBakPath, $localBakJson, (New-Object System.Text.UTF8Encoding($false)))
Log "      Backup lokal disimpan: $localBakPath ($($vmRecords.Count) VM Room 4 terbaca)."

# [3/6] Matikan HANYA 9 VM Room 4 (soft -> hard -> PID kill spesifik) — 0% sentuh 27 VM Room 1-3!
Log "[3/6] Mematikan HANYA $($f2Vms.Count) VM Room 4 ('$($f2.Name)') — 27 VM Room 1-3 100% TETAP JALAN..."
$f2PathSet = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
foreach ($v in $f2Vms) { $null = $f2PathSet.Add($v.VmxPath) }

$stillOnR4 = @($f2Vms | Where-Object { (Get-RunningVmxSet).Contains($_.VmxPath) })
if ($stillOnR4.Count -gt 0) {
    # Soft stop paralel (maks 9)
    $sProcs = @()
    foreach ($v in $stillOnR4) {
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $vmrun; $psi.Arguments = "-T ws stop `"$($v.VmxPath)`" soft"
        $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
        $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
        $sProcs += [System.Diagnostics.Process]::Start($psi)
    }
    foreach ($sp in $sProcs) {
        if (-not $sp.WaitForExit(14000)) { try { $sp.Kill() } catch {} }
        try { $sp.Dispose() } catch {}
    }
    Start-Sleep -Seconds 2

    # Fallback hard stop untuk yang masih nyala
    $remHard = @($f2Vms | Where-Object { (Get-RunningVmxSet).Contains($_.VmxPath) })
    foreach ($v in $remHard) {
        $null = Invoke-Vmrun ("-T ws stop `"$($v.VmxPath)`" hard") 15000
    }
    Start-Sleep -Seconds 2

    # Fallback terakhir: bunuh PID vmware-vmx.exe SPESIFIK milik 9 VM Room 4 saja!
    foreach ($wp in @(Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe' OR Name='vmware-vmx-debug.exe'" -EA SilentlyContinue)) {
        $cl = [string]$wp.CommandLine
        $vp = ""
        if ($cl -match '"([A-Za-z]:\\[^"]+\.vmx)"') { $vp = [System.IO.Path]::GetFullPath($Matches[1].Trim()) }
        elseif ($cl -match '([A-Za-z]:\\[^\r\n"]+?\.vmx)') { $vp = [System.IO.Path]::GetFullPath($Matches[1].Trim()) }
        if ($vp -and $f2PathSet.Contains($vp)) {
            try { Stop-Process -Id ([int]$wp.ProcessId) -Force -EA SilentlyContinue } catch {}
        }
    }
    Start-Sleep -Seconds 2
}

$afterStopSet = Get-RunningVmxSet
$r4LeftOn = @($f2Vms | Where-Object { $afterStopSet.Contains($_.VmxPath) }).Count
$r13Alive = @($f1.Vms | Where-Object { $afterStopSet.Contains($_.VmxPath) }).Count
if ($r4LeftOn -gt 0) {
    Log "[ERROR] Masih ada $r4LeftOn VM Room 4 belum mati -> STOP AMAN (ID tidak dilepas ke stok agar 0% bentrok)!"
    exit 1
}

# Bersihkan .lck / .vmss / non-snapshot .vmem khusus di 9 folder VM Room 4 yg sudah 100% mati
foreach ($v in $f2Vms) {
    $vDir = Split-Path -Parent $v.VmxPath
    if ($vDir -and (Test-Path -LiteralPath $vDir)) {
        foreach ($lf in @(Get-ChildItem -LiteralPath $vDir -Force -EA SilentlyContinue | Where-Object { $_.Name -match '(?i)\.(lck|vmss|vmx~)$' -or ($_.Name -match '(?i)\.vmem$' -and $_.Name -notmatch '(?i)snapshot') })) {
            try { Remove-Item -LiteralPath $lf.FullName -Recurse -Force -EA SilentlyContinue } catch {}
        }
    }
}
Log "      [OK] Terverifikasi 0/$($f2Vms.Count) VM Room 4 menyala | Room 1-3 tetap menyala utuh: $r13Alive/$($f1.Vms.Count) VM!"

# [4/6] Kunci Permanen inventory.vmls (Folder 2 -> CADANGAN) + Golden Inventory + active_vms_snapshot + config.ini
Log "[4/6] Mengunci permanen Folder '$($f2.Name)' -> 'CADANGAN' (disconnect-safe GUI, 0% restart 27 VM Room 1-3)..."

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
        [System.IO.File]::WriteAllLines($pp, $kept.ToArray(), [System.Text.Encoding]::Default)
    } catch {}
}

# Tutup HANYA jendela vmware.exe GUI (0% sentuh vmware-vmx.exe!) agar inventory.vmls tidak ditimpa balik oleh GUI
foreach ($gp in @(Get-Process -Name "vmware" -EA SilentlyContinue)) {
    try { $null = $gp.CloseMainWindow() } catch {}
}
Start-Sleep -Seconds 3
foreach ($gp in @(Get-Process -Name "vmware", "vmware-tray" -EA SilentlyContinue)) {
    try { Stop-Process -Id $gp.Id -Force -EA SilentlyContinue } catch {}
}
Start-Sleep -Seconds 1

# Edit inventory.vmls: ganti DisplayName slot Folder 2 -> "CADANGAN" (encoding ANSI/Default, 0 UTF-8 BOM!)
$f2SlotKey = $f2.Slot
$newInvLines = New-Object 'System.Collections.Generic.List[string]'
$renamedInVmls = $false
foreach ($ln in [System.IO.File]::ReadAllLines($invPath, [System.Text.Encoding]::Default)) {
    if ($ln -match ('^' + [regex]::Escape($f2SlotKey) + '\.DisplayName\s*=')) {
        $newInvLines.Add("$f2SlotKey.DisplayName = `"CADANGAN`"")
        $renamedInVmls = $true
    } else {
        $newInvLines.Add($ln)
    }
}
if (-not $renamedInVmls) {
    Log "[WARN] Baris $f2SlotKey.DisplayName tidak ditemukan di inventory.vmls!"
} else {
    $invBak = Join-Path $hostDir ("inventory_pre_3r_" + (Get-Date -Format "yyyyMMdd_HHmmss") + ".vmls")
    Copy-Item -LiteralPath $invPath -Destination $invBak -Force -EA SilentlyContinue
    [System.IO.File]::WriteAllLines($invPath, $newInvLines.ToArray(), [System.Text.Encoding]::Default)
    # Sinkronkan Golden Inventory Guardian agar TIDAK PERNAH mengembalikan versi 4-room lama!
    Copy-Item -LiteralPath $invPath -Destination (Join-Path $hostDir "inventory_golden.vmls") -Force
    Log "      [OK] inventory.vmls & inventory_golden.vmls dikunci: '$($f2.Name)' -> 'CADANGAN' (Folder aktif tunggal: '$($f1.Name)' = $($f1.Vms.Count) VM)!"
}

# Update active_vms_snapshot.txt -> HANYA 27 VM Folder 1!
$f1Paths = @($f1.Vms | ForEach-Object { $_.VmxPath })
[System.IO.File]::WriteAllLines((Join-Path $hostDir "active_vms_snapshot.txt"), $f1Paths, (New-Object System.Text.UTF8Encoding($false)))

# Kunci ganda di config.ini: AutoBootFolders=<Folder1Name>
try {
    $cfgP = Join-Path $hostDir "config.ini"
    if (Test-Path -LiteralPath $cfgP) {
        $cfgLines = [System.IO.File]::ReadAllLines($cfgP, [System.Text.Encoding]::UTF8)
        $outCfg = New-Object 'System.Collections.Generic.List[string]'
        $foundAbf = $false
        foreach ($cl in $cfgLines) {
            if ($cl -match '^\s*AutoBootFolders\s*=') {
                if (-not $foundAbf) { $outCfg.Add("AutoBootFolders=$($f1.Name)"); $foundAbf = $true }
            } else {
                $outCfg.Add($cl)
            }
        }
        if (-not $foundAbf) { $outCfg.Add("AutoBootFolders=$($f1.Name)") }
        [System.IO.File]::WriteAllLines($cfgP, $outCfg.ToArray(), (New-Object System.Text.UTF8Encoding($false)))
        Log "      [OK] config.ini AutoBootFolders=$($f1.Name) & active_vms_snapshot.txt ($($f1Paths.Count) VM) diperbarui!"
    }
} catch {}

# [5/6] Kirim Backup Room 4 ke Hub (reconcile ID JOB -> stok stage / OUT CLAN, TB -> AVAILABLE, Target VM -> 27, Routing -> 3R!)
Log "[5/6] Mengirim Backup Room 4 ke Hub untuk tarik ID ke stok & update Target VM = 27..."
$postBody = [ordered]@{
    secret                = $HubSecret
    pcName                = $pcName
    folder1Name           = $f1.Name
    folder2OldName        = $f2.Name
    targetVm              = $f1.Vms.Count
    stoppedCount          = $f2Vms.Count
    remainingRunningCount = $r13Alive
    vms                   = $vmRecords
} | ConvertTo-Json -Depth 7 -Compress

$retCnt = 0; $harvCnt = 0; $tbRelCnt = 0; $ingestOk = $false
for ($try = 1; $try -le 3; $try++) {
    try {
        $resp = Invoke-RestMethod -Uri ($HubHttpUrl.TrimEnd('/') + "/api/agent/room4-downgrade-ingest") -Method Post -ContentType "application/json; charset=utf-8" -Headers @{ "x-hub-secret" = $HubSecret } -Body ([System.Text.Encoding]::UTF8.GetBytes($postBody)) -TimeoutSec 45
        if ($resp -and $resp.ok) {
            $ingestOk = $true
            $retCnt   = [int]($resp.reconcile.returnedCount)
            $harvCnt  = [int]($resp.reconcile.harvestedCount)
            $tbRelCnt = [int]($resp.reconcile.tumbalReleasedCount)
            if ($tbRelCnt -eq 0 -and $resp.reconcile.tumbalSavedCount) { $tbRelCnt = [int]$resp.reconcile.tumbalSavedCount }
            Log "      [HUB OK] Reconcile sukses! JOB balik stok=$retCnt | Kelar->OUT_CLAN=$harvCnt | TB AVAILABLE=$tbRelCnt | TargetVM=27 | Routing R4 dihapus=$($resp.deletedRoutes)"
            break
        }
    } catch {
        Log "      [WARN] POST Hub gagal (try $try/3): $($_.Exception.Message)"
        Start-Sleep -Seconds 3
    }
}

# [6/6] Buka kembali GUI VMware Workstation 1 Jendela Penuh (27 Live Small Thumbnails, 0 VM Restart!) — RULE PATEN GUI!
if (-not $SkipFixView) {
    $rpUrl = "https://raw.githubusercontent.com/densus23m-tech/neodygi/f19796e1d42f37a8b0427fa338e9ac2f677dba1d/locked-v404/ENFORCE_GUI_LIVE_RULE_PATEN.ps1"
    $rpFile = Join-Path $tmpDir "ENFORCE_GUI_LIVE_RULE_PATEN.ps1"
    $rpRan = $false
    try {
        $wcRp = New-Object System.Net.WebClient
        $wcRp.Headers.Add("User-Agent", "PB-Command-Center/Room4DowngradeGui")
        try { $wcRp.DownloadFile($rpUrl, $rpFile) } finally { $wcRp.Dispose() }
        if (Test-Path -LiteralPath $rpFile) {
            Log "[6/6] Membuka ulang GUI 1 Jendela Penuh (27 Live Small Thumbnails, 0 VM restart) via RULE PATEN GUI..."
            & powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $rpFile -Phase PostStart -ForceFixView 1 -TimeoutSec 180
            $rpRan = $true
        }
    } catch {}
    if (-not $rpRan) {
        $openVmLocal = Join-Path $hostDir "OPEN_VM_V85.ps1"
        if (Test-Path -LiteralPath $openVmLocal) {
            Log "[6/6] Fallback: membuka ulang GUI via OPEN_VM_V85.ps1 -FixViewOnly..."
            & powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $openVmLocal -FixViewOnly -NoPrompt
        }
    }
}

$finalSet = Get-RunningVmxSet
$finalR13 = @($f1.Vms | Where-Object { $finalSet.Contains($_.VmxPath) }).Count
$finalR4  = @($f2Vms | Where-Object { $finalSet.Contains($_.VmxPath) }).Count
try { Remove-Item -LiteralPath $tmpDir -Recurse -Force -EA SilentlyContinue } catch {}

Write-Output "ROOM4_DOWNGRADE_OK|PC=$pcName|Folder1=$($f1.Name)|Folder2Old=$($f2.Name)|StoppedR4=$($f2Vms.Count)|LeftR4=$finalR4|AliveR13=$finalR13|ReadVMs=$($vmRecords.Count)|IngestOk=$ingestOk|Returned=$retCnt|Harvested=$harvCnt|TbReleased=$tbRelCnt"
exit $(if ($ingestOk -and $finalR4 -eq 0) { 0 } else { 1 })
