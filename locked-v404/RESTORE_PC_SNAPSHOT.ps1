<#
.SYNOPSIS
    RESTORE_PC_SNAPSHOT.ps1 v1.0 — 1-Klik Restore Backup PC (ID Customer + ID TB + Kode C:\ + Clan) ke PC Baru/Habis Instal Ulang!
    - Mengunduh payload backup resmi dari PB Command Center Server (via BackupId)
    - Mendukung pilih Room tertentu (mis. PC 4 room turun jadi 3 room -> cukup restore Room 1,2,3!)
    - Memetakan tiap slot JOB (VM 1..8, 10..17, 19..26, 28..35) & TB (VM 9, 18, 27, 36) secara presisi
    - Menulis C:\ID\idpw.txt (+ idpw.last_backup.txt) & C:\<kode> langsung via Native VBScript + vmrun (6 paralel!)
    - Fallback otomatis ke queue\batch_cmds\*.batch jika vmrun gagal di VM tertentu
    - Opsional: sekalian update Master Script _Single X-Code AIO.mcr + Clan dari backup!
    - Restart lembut 4 VM/gelombang (jeda 5 detik) agar SSD tidak lonjak 100% & semua VM langsung lanjut GB!
#>
param(
    [Parameter(Mandatory = $true)]
    [string]$BackupId,
    [string]$RoomsFilter = "",
    [int]$RestoreIdpw = 1,
    [int]$RestoreKode = 1,
    [int]$RestoreMcrClan = 1,
    [int]$RestartVms = 1,
    [int]$RenameVms = 1,
    [int]$IncludeIdInVmName = -1,
    [int]$MasmedMode = 0,
    [string]$Topology = "",
    [int]$StopExtraVms = 0,
    [string]$ClanOverride = "",
    [string]$ClanOverrideB64 = "",
    [string]$HubHttpUrl = "",
    [string]$HubSecret = "",
    [string]$OpenVmV8Url = "https://raw.githubusercontent.com/densus23m-tech/neodygi/63f0bbc7e8daaaa8c41e797ed0c369fee7a2e1d6/locked-v404/TEST_OPEN_VM_V8.ps1"
)

$ErrorActionPreference = "Continue"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
if (-not $ClanOverride -and $ClanOverrideB64) {
    try { $ClanOverride = ([System.Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($ClanOverrideB64))).Trim() } catch {}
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

function Get-PrimaryIdFromBackupVm([object]$bv) {
    $rawId = ""
    if ($bv -and $bv.accounts -and @($bv.accounts).Count -gt 0) {
        foreach ($ac in @($bv.accounts)) {
            $cand = ([string]$ac.id).Trim()
            if ($cand) { $rawId = $cand; break }
        }
    }
    if (-not $rawId -and $bv -and (-not [string]::IsNullOrWhiteSpace([string]$bv.idpwRaw))) {
        foreach ($ln in (([string]$bv.idpwRaw) -split "\r?\n")) {
            $t = $ln.Trim()
            if (-not $t -or $t.StartsWith("#") -or $t.StartsWith(";")) { continue }
            $tClean = ($t -replace '^(?i)(idpb|id_[A-Za-z0-9]+)\s*:?\s*', '').Trim()
            $tok = ($tClean -split '[\t\|:;,\s]+')[0].Trim()
            if ($tok) { $rawId = $tok; break }
        }
    }
    if (-not $rawId) { return "" }
    $safe = ($rawId -replace '[^A-Za-z0-9_\-\.]', '').Trim()
    if (-not $safe) { return "" }
    return $safe.ToUpperInvariant()
}

function Build-RestoredVmDisplayName([object]$pair, [bool]$isMasmed1v1 = $false, [bool]$includeId = $false, [string]$topologyMode = "NORMAL") {
    $primaryId = if ($includeId) { Get-PrimaryIdFromBackupVm $pair.BackupVm } else { "" }
    $topo = ([string]$topologyMode).Trim().ToUpperInvariant()
    if ($topo -eq "CLAN_JOB_8VM") {
        $slotNumC = (($pair.TargetRoomIdx - 1) * 8) + [int]$pair.SlotInRoom
        if ($primaryId) { return "VM $slotNumC $primaryId" }
        return "VM $slotNumC"
    }
    if ($topo -eq "CLAN_TB_4VM") {
        $slotNumT = (($pair.TargetRoomIdx - 1) * 4) + [int]$pair.SlotInRoom
        if ($primaryId) { return "VM $slotNumT $primaryId" }
        return "VM $slotNumT"
    }
    if ($isMasmed1v1 -or $topo -eq "MASMED_1V1") {
        if ($pair.IsTb) {
            if ($primaryId) { return "VM TB $($pair.TargetRoomIdx) $primaryId" }
            return "VM TB $($pair.TargetRoomIdx)"
        }
        if ($primaryId) { return "VM $($pair.TargetRoomIdx) $primaryId" }
        return "VM $($pair.TargetRoomIdx)"
    }
    if ($pair.IsTb) {
        if ($primaryId) { return "VM TB $primaryId" }
        return "VM TB $($pair.TargetRoomIdx)"
    }
    $slotNum = (($pair.TargetRoomIdx - 1) * 9) + [int]$pair.SlotInRoom
    if ($primaryId) { return "VM $slotNum $primaryId" }
    return "VM $slotNum"
}

function Write-LiveVmIdsArtifacts([object[]]$pairs, [string]$hostDirPath, [string]$pcLabel, [bool]$isMasmed1v1, [string]$topologyMode = "NORMAL") {
    try {
        if (-not $pairs -or $pairs.Count -eq 0) { return }
        $topo = ([string]$topologyMode).Trim().ToUpperInvariant()
        $nowStr = (Get-Date).ToString("yyyy-MM-dd HH:mm:ss")
        $entries = New-Object 'System.Collections.Generic.List[object]'
        foreach ($rp in $pairs) {
            if ($topo -eq "CLAN_JOB_8VM") {
                $slotNum = (([int]$rp.TargetRoomIdx - 1) * 8) + [int]$rp.SlotInRoom
                $slotKey = "VM $slotNum"
                $roleStr = "JOB"
                $stageStr = "CLAN_JOB"
            } elseif ($topo -eq "CLAN_TB_4VM") {
                $slotNum = (([int]$rp.TargetRoomIdx - 1) * 4) + [int]$rp.SlotInRoom
                $slotKey = "VM $slotNum"
                $roleStr = if ([int]$rp.SlotInRoom -eq 1) { "TB1" } else { "TB2" }
                $stageStr = "CLAN_TB"
            } elseif ($isMasmed1v1 -or $topo -eq "MASMED_1V1") {
                $slotNum = if ($rp.IsTb) { 100 + [int]$rp.TargetRoomIdx } else { [int]$rp.TargetRoomIdx }
                $slotKey = if ($rp.IsTb) { "VM TB $($rp.TargetRoomIdx)" } else { "VM $slotNum" }
                $roleStr = if ($rp.IsTb) { "TB" } else { "JOB" }
                $stageStr = "MASMED"
            } else {
                $slotNum = if ($rp.IsTb) { ([int]$rp.TargetRoomIdx) * 9 } else { (([int]$rp.TargetRoomIdx - 1) * 9) + [int]$rp.SlotInRoom }
                $slotKey = if ($rp.IsTb) { "VM TB $($rp.TargetRoomIdx)" } else { "VM $slotNum" }
                $roleStr = if ($rp.IsTb) { "TB" } else { "JOB" }
                $stageStr = ""
            }
            $idList = New-Object 'System.Collections.Generic.List[string]'
            if ($rp.BackupVm -and $rp.BackupVm.accounts) {
                foreach ($ac in @($rp.BackupVm.accounts)) {
                    $aid = ([string]$ac.id).Trim()
                    if ($aid -and (-not $idList.Contains($aid))) { $idList.Add($aid) }
                }
            }
            if ($idList.Count -eq 0) {
                $pid1 = Get-PrimaryIdFromBackupVm $rp.BackupVm
                if ($pid1) { $idList.Add($pid1) }
            }
            if ($idList.Count -eq 0) { continue }
            $entries.Add([PSCustomObject]@{
                slotKey   = $slotKey
                slotNum   = $slotNum
                vmName    = [string]$rp.LocalVm.DisplayName
                vmxPath   = [string]$rp.LocalVm.VmxPath
                role      = $roleStr
                primaryId = $idList[0]
                ids       = $idList.ToArray()
                stage     = $stageStr
                source    = "RESTORE"
                updatedAt = $nowStr
            })
        }
        if ($entries.Count -eq 0) { return }
        $sorted = @($entries | Sort-Object slotNum, slotKey)

        # 1. Simpan live_vm_ids.json untuk HostSheetBridge v4.1.30 (otomatis disinkronkan ke Dashboard Hub)
        $jsonPath = Join-Path $hostDirPath "live_vm_ids.json"
        $jsonPayload = ([PSCustomObject]@{
            pcName    = $pcLabel
            updatedAt = $nowStr
            slots     = $sorted
        }) | ConvertTo-Json -Depth 6
        [System.IO.File]::WriteAllText($jsonPath, $jsonPayload, [System.Text.Encoding]::UTF8)

        # 2. Simpan DAFTAR_ID_VM_LIVE.txt di Desktop user aktif (mudah Ctrl+F tanpa buka VM!)
        $txt = New-Object 'System.Collections.Generic.List[string]'
        $txt.Add("======================================================================")
        $txt.Add("  DAFTAR ID VM LIVE - $pcLabel")
        $txt.Add("  Update Terakhir: $nowStr (Total $($sorted.Count) VM)")
        $txt.Add("  Tips: Tekan Ctrl+F untuk cari ID akun tanpa harus buka VM!")
        $txt.Add("======================================================================")
        foreach ($e in $sorted) {
            $idJoined = ($e.ids -join ", ")
            $txt.Add(("{0,-10} | {1,-4} | {2}" -f $e.slotKey, $e.role, $idJoined))
        }
        $txtBody = ($txt.ToArray() -join "`r`n") + "`r`n"
        $writtenDesk = $false
        foreach ($pr in (Get-OperatorProfileDirs)) {
            $desk = Join-Path $pr "Desktop"
            if (Test-Path -LiteralPath $desk) {
                try {
                    [System.IO.File]::WriteAllText((Join-Path $desk "DAFTAR_ID_VM_LIVE.txt"), $txtBody, [System.Text.Encoding]::UTF8)
                    $writtenDesk = $true
                    break
                } catch {}
            }
        }
        if ($writtenDesk) {
            Write-Output "      [LIVE ID MAP] DAFTAR_ID_VM_LIVE.txt (Desktop) & live_vm_ids.json diperbarui ($($sorted.Count) VM)."
        }
    } catch {
        Write-Output ("      [WARN] Gagal tulis DAFTAR_ID_VM_LIVE.txt: " + $_.Exception.Message)
    }
}

function Update-VmxDisplayName([string]$VmxPath, [string]$NewName) {
    if (-not $VmxPath -or -not $NewName -or -not (Test-Path -LiteralPath $VmxPath)) { return $false }
    if ([System.IO.Path]::GetExtension($VmxPath) -ine ".vmx") { return $false }
    try {
        $raw = [System.IO.File]::ReadAllText($VmxPath, [System.Text.Encoding]::Default)
        $nl = if ($raw.Contains("`r`n")) { "`r`n" } else { "`n" }
        $lines = New-Object 'System.Collections.Generic.List[string]'
        $replaced = $false
        foreach ($ln in ($raw -split "\r?\n")) {
            if ($ln -match '^\s*displayName\s*=') {
                if (-not $replaced) {
                    $lines.Add("displayName = `"$NewName`"")
                    $replaced = $true
                }
            } else {
                $lines.Add($ln)
            }
        }
        if (-not $replaced) { $lines.Add("displayName = `"$NewName`"") }
        $outText = ($lines.ToArray() -join $nl)
        if (-not $outText.EndsWith($nl)) { $outText += $nl }
        [System.IO.File]::WriteAllText($VmxPath, $outText, [System.Text.Encoding]::Default)
        return $true
    } catch {
        return $false
    }
}

function Get-OperatorProfileDirs {
    $profs = New-Object 'System.Collections.Generic.List[string]'
    $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    $addP = {
        param([string]$d)
        if ([string]::IsNullOrWhiteSpace($d)) { return }
        $full = try { [System.IO.Path]::GetFullPath($d.Trim()) } catch { $d.Trim() }
        if ($full -and (Test-Path -LiteralPath $full) -and $seen.Add($full)) { $profs.Add($full) }
    }
    try {
        foreach ($exp in @(Get-CimInstance Win32_Process -Filter "Name='explorer.exe'" -EA SilentlyContinue)) {
            $own = Invoke-CimMethod -InputObject $exp -MethodName GetOwner -EA SilentlyContinue
            if ($own -and $own.User) { & $addP (Join-Path "C:\Users" ([string]$own.User)) }
        }
    } catch {}
    if ($env:USERPROFILE) { & $addP $env:USERPROFILE }
    try {
        foreach ($ud in @(Get-ChildItem -LiteralPath "C:\Users" -Directory -EA SilentlyContinue)) {
            if ($ud.Name -match '^(?i)(Public|Default|Default User|All Users|WDAGUtilityAccount)$') { continue }
            & $addP $ud.FullName
        }
    } catch {}
    return $profs.ToArray()
}

function Update-VmwareInventoryDisplayNames([hashtable]$RenameByVmxNorm) {
    if (-not $RenameByVmxNorm -or $RenameByVmxNorm.Count -eq 0) { return 0 }
    $invCands = New-Object 'System.Collections.Generic.List[string]'
    foreach ($pr in (Get-OperatorProfileDirs)) { $invCands.Add((Join-Path $pr "AppData\Roaming\VMware\inventory.vmls")) }
    if ($env:APPDATA) { $invCands.Add((Join-Path $env:APPDATA "VMware\inventory.vmls")) }
    $seenInv = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    $totalUpdated = 0
    foreach ($invPath in $invCands) {
        $normInv = try { [System.IO.Path]::GetFullPath($invPath) } catch { $invPath }
        if (-not $normInv -or -not $seenInv.Add($normInv) -or -not (Test-Path -LiteralPath $normInv)) { continue }
        try {
            $raw = [System.IO.File]::ReadAllText($normInv, [System.Text.Encoding]::Default)
            $nl = if ($raw.Contains("`r`n")) { "`r`n" } else { "`n" }
            $arr = @($raw -split "\r?\n")
            $idxToName = @{}
            foreach ($ln in $arr) {
                if ($ln -match '^\s*(vmlist\d+)\.config\s*=\s*"([^"]+)"') {
                    $k = $Matches[1]
                    $cfgRaw = $Matches[2].Trim() -replace '\\\\', '\'
                    $norm = try { [System.IO.Path]::GetFullPath($cfgRaw).ToLowerInvariant() } catch { $cfgRaw.ToLowerInvariant() }
                    if ($RenameByVmxNorm.ContainsKey($norm)) {
                        $idxToName[$k] = $RenameByVmxNorm[$norm]
                    }
                }
            }
            if ($idxToName.Count -eq 0) { continue }
            $seenDisp = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
            $outLines = New-Object 'System.Collections.Generic.List[string]'
            $updated = 0
            foreach ($ln in $arr) {
                if ($ln -match '^\s*(vmlist\d+)\.DisplayName\s*=') {
                    $k = $Matches[1]
                    if ($idxToName.ContainsKey($k)) {
                        $outLines.Add("$k.DisplayName = `"$($idxToName[$k])`"")
                        $null = $seenDisp.Add($k)
                        $updated++
                        continue
                    }
                }
                $outLines.Add($ln)
            }
            foreach ($k in $idxToName.Keys) {
                if (-not $seenDisp.Contains($k)) {
                    $outLines.Add("$k.DisplayName = `"$($idxToName[$k])`"")
                    $updated++
                }
            }
            $outText = ($outLines.ToArray() -join $nl)
            if (-not $outText.EndsWith($nl)) { $outText += $nl }
            [System.IO.File]::WriteAllText($normInv, $outText, [System.Text.Encoding]::Default)
            $totalUpdated += $updated
        } catch {}
    }
    return $totalUpdated
}

function Resolve-VmwareGuiExe {
    foreach ($c in @(
        "C:\Program Files (x86)\VMware\VMware Workstation\vmware.exe",
        "C:\Program Files\VMware\VMware Workstation\vmware.exe"
    )) {
        if (Test-Path -LiteralPath $c) { return $c }
    }
    return ""
}

function Replace-FileAntiLock([string]$TargetPath, [byte[]]$Bytes) {
    for ($try = 1; $try -le 10; $try++) {
        try {
            $fs = New-Object System.IO.FileStream($TargetPath, [System.IO.FileMode]::OpenOrCreate, [System.IO.FileAccess]::Write, [System.IO.FileShare]::ReadWrite)
            try { $fs.SetLength(0); $fs.Write($Bytes, 0, $Bytes.Length); $fs.Flush($true) } finally { $fs.Close() }
            return $true
        } catch {}
        $aside = $TargetPath + ".old_" + (Get-Date -Format "HHmmssfff")
        try {
            if (Test-Path -LiteralPath $TargetPath) { [System.IO.File]::Move($TargetPath, $aside) }
            [System.IO.File]::WriteAllBytes($TargetPath, $Bytes)
            try { if (Test-Path -LiteralPath $aside) { [System.IO.File]::Delete($aside) } } catch {}
            return $true
        } catch {
            try { if ((Test-Path -LiteralPath $aside) -and (-not (Test-Path -LiteralPath $TargetPath))) { [System.IO.File]::Move($aside, $TargetPath) } } catch {}
        }
        Start-Sleep -Milliseconds 800
    }
    return $false
}

$docsDir  = [Environment]::GetFolderPath("MyDocuments")
$botRoot  = Join-Path $docsDir "VMwareBot"
$hostDir  = Join-Path $botRoot "Host"
$cfgPath  = Join-Path $hostDir "config.ini"
$batchDir = Join-Path $botRoot "queue\batch_cmds"
if (-not (Test-Path -LiteralPath $batchDir)) { New-Item -ItemType Directory -Path $batchDir -Force | Out-Null }

$cfgHubWs = ""; $cfgSecret = ""; $cfgPcName = ""
if (Test-Path -LiteralPath $cfgPath) {
    foreach ($ln in [System.IO.File]::ReadAllLines($cfgPath, [System.Text.Encoding]::UTF8)) {
        $t = $ln.Trim()
        if ($t -match '^HubWsUrl\s*=\s*(.+)$') { $cfgHubWs = $Matches[1].Trim() }
        elseif ($t -match '^PcName\s*=\s*(.+)$') { $cfgPcName = $Matches[1].Trim() }
        elseif ($t -match '^(HubSecret|SecretToken)\s*=\s*(.+)$') {
            if (-not $cfgSecret -or $Matches[1] -eq "HubSecret") { $cfgSecret = $Matches[2].Trim() }
        }
    }
}
$effectivePcLabel = if ($cfgPcName) { $cfgPcName } else { $env:COMPUTERNAME }
$effectiveIncludeIdInVmName = if ($IncludeIdInVmName -ge 0) {
    $IncludeIdInVmName -eq 1
} else {
    ($effectivePcLabel -match '(?i)CUSTOMER')
}
if (-not $HubSecret) { $HubSecret = $cfgSecret }
if (-not $HubHttpUrl -and $cfgHubWs) {
    $u = $cfgHubWs -replace '^wss://', 'https://' -replace '^ws://', 'http://'
    $u = $u -replace '/ws/agent.*$', ''
    $HubHttpUrl = $u.TrimEnd('/')
}
if (-not $HubHttpUrl) { $HubHttpUrl = "https://pb.kasirdygi.xyz" }

Write-Output "======================================================================"
Write-Output "  RESTORE SNAPSHOT PC v1.9 ANTI-MISS ($env:COMPUTERNAME <- $BackupId)"
Write-Output "  Opsi: ID/PW=$RestoreIdpw | Kode=$RestoreKode | MCR+Clan=$RestoreMcrClan | RenameVM=$RenameVms | Restart=$RestartVms | Masmed=$MasmedMode | Topo=$(if ($Topology) { $Topology } else { 'AUTO' }) | StopExtra=$StopExtraVms | Rooms=$(if ($RoomsFilter) { $RoomsFilter } else { 'ALL' })"
Write-Output "======================================================================"

# Buat lock file agar CB Auto-Fix / Auto-Heal di HostSheetBridge TIDAK bentrok mematikan VM di tengah proses restore!
$restoreLockPath = Join-Path $hostDir "restore_in_progress.lock"
try {
    $lockBody = "PID=$PID`r`nBackupId=$BackupId`r`nStartedAt=$((Get-Date).ToString('yyyy-MM-dd HH:mm:ss'))"
    [System.IO.File]::WriteAllText($restoreLockPath, $lockBody, [System.Text.Encoding]::UTF8)
} catch {}
$cbTrigDir = Join-Path $botRoot "queue\cb_restart"
function Clear-RestoreLockAndStaleCb {
    try { if (Test-Path -LiteralPath $restoreLockPath) { Remove-Item -LiteralPath $restoreLockPath -Force -EA SilentlyContinue } } catch {}
    try {
        if (Test-Path -LiteralPath $cbTrigDir) {
            foreach ($tf in @(Get-ChildItem -LiteralPath $cbTrigDir -Filter "*.trig" -File -EA SilentlyContinue)) {
                Remove-Item -LiteralPath $tf.FullName -Force -EA SilentlyContinue
            }
        }
    } catch {}
}
trap { Clear-RestoreLockAndStaleCb; break }

# 1. Unduh payload backup resmi dari PB Command Center Server
Write-Output "[1/5] Mengunduh arsip backup $BackupId dari Server..."
$headers = @{ "x-hub-secret" = $HubSecret }
$encId = [System.Uri]::EscapeDataString($BackupId)
$encTok = [System.Uri]::EscapeDataString($HubSecret)
$resp = Invoke-RestMethod -Uri "$HubHttpUrl/api/agent/backup-payload?id=$encId&token=$encTok" -Method Get -Headers $headers -TimeoutSec 35
if (-not $resp -or -not $resp.ok -or -not $resp.data) {
    Write-Output "[ERROR] Gagal mengunduh arsip backup $BackupId dari server!"
    exit 1
}
$bak = $resp.data
$bakVms = @($bak.vms)
$effectiveClan = if (-not [string]::IsNullOrWhiteSpace($ClanOverride)) { $ClanOverride.Trim() } else { ([string]$bak.clanName).Trim() }
Write-Output "      [OK] Arsip dari $($bak.pcName) ($($bak.createdAt)): $($bakVms.Count) VM ($($bak.jobVms) JOB + $($bak.tbVms) TB), $($bak.totalAccounts) akun, Clan='$(if ($effectiveClan) { $effectiveClan } else { '-' })'"

# Filter room jika diminta (misal "1,2,3" saat turun dari 4 room -> 3 room)
$allowedRooms = $null
if (-not [string]::IsNullOrWhiteSpace($RoomsFilter)) {
    $allowedRooms = New-Object 'System.Collections.Generic.HashSet[int]'
    foreach ($tok in ($RoomsFilter -split '[,\s;]+')) {
        $n = 0
        if ([int]::TryParse($tok.Trim(), [ref]$n) -and $n -ge 1) { $null = $allowedRooms.Add($n) }
    }
    if ($allowedRooms.Count -gt 0) {
        $bakVms = @($bakVms | Where-Object { $allowedRooms.Contains([int]$_.roomIndex) })
        Write-Output "      [FILTER] Dipilih room $($RoomsFilter) -> $($bakVms.Count) VM arsip siap di-restore."
    }
}

# 2. Opsional: Restore Master Script _Single X-Code AIO.mcr + Nama Clan dari backup (persis metode LABEL : 7_ofcLn)
$pendingMcrBytes = $null
if ($RestoreMcrClan -eq 1 -and (-not [string]::IsNullOrWhiteSpace($effectiveClan))) {
    Write-Output "[2/5] Memasang Master Script _Single X-Code AIO.mcr dengan Clan='$effectiveClan'..."
    try {
        $tmpMcr = Join-Path ([System.IO.Path]::GetFullPath($env:TEMP)) ("mcr_restore_" + (Get-Date -Format "HHmmss") + ".mcr")
        $wc = New-Object System.Net.WebClient
        try {
            $wc.DownloadFile("$HubHttpUrl/api/agent/mcr-master?token=$encTok", $tmpMcr)
        } finally { $wc.Dispose() }
        $rawText = [System.IO.File]::ReadAllText($tmpMcr, [System.Text.Encoding]::UTF8)
        if ($rawText.Length -ge 50000) {
            $useCrlf = $rawText.Contains("`r`n")
            $nl = if ($useCrlf) { "`r`n" } else { "`n" }
            $mcrLines = $rawText -split "\r?\n"
            $patchedClan = $false
            for ($li = 0; $li -lt ($mcrLines.Count - 1); $li++) {
                if ($mcrLines[$li] -match '^\s*LABEL\s*:\s*7_ofcLn\s*$') {
                    for ($lj = $li + 1; $lj -le [Math]::Min($li + 3, $mcrLines.Count - 1); $lj++) {
                        if ($mcrLines[$lj] -match '^(\s*SET CLIPBOARD\s*:\s*)(.*?)(\s*:\s*0\s*:\s*)$') {
                            $mcrLines[$lj] = $Matches[1] + $effectiveClan + $Matches[3]
                            $patchedClan = $true
                            break
                        }
                    }
                    break
                }
            }
            if ($patchedClan) {
                $utf8NoBomMcr = New-Object System.Text.UTF8Encoding($false)
                $mcrBytes = $utf8NoBomMcr.GetBytes(($mcrLines -join $nl))
                $realMcr = Join-Path $docsDir "_Single X-Code AIO.mcr"
                if (Replace-FileAntiLock $realMcr $mcrBytes) {
                    Write-Output "      [OK] Master .mcr + Clan '$effectiveClan' terpasang ($($mcrBytes.Length) bytes)."
                    try {
                        $vaultMcr = Join-Path $hostDir "_Single X-Code AIO.mcr.ORIGINAL_SAFE"
                        [System.IO.File]::WriteAllBytes($vaultMcr, $mcrBytes)
                    } catch {}
                } else {
                    $pendingMcrBytes = $mcrBytes
                    Write-Output "      [INFO] _Single X-Code AIO.mcr sedang dikunci VM -> otomatis ditimpa tepat setelah semua VM dimatikan!"
                }
            } else {
                Write-Output "      [WARN] Blok LABEL : 7_ofcLn tidak ditemukan pada master .mcr."
            }
        }
        try { if ([System.IO.File]::Exists($tmpMcr)) { [System.IO.File]::Delete($tmpMcr) } } catch {}
    } catch {
        Write-Output "      [WARN] Lewati update Master .mcr: $($_.Exception.Message)"
    }
} else {
    Write-Output "[2/5] Lewati update Master .mcr (tidak diminta atau Clan kosong di arsip)."
}

# 3. Kumpulkan seluruh VM aktif & standby di VMware Workstation (dukung 100% VM NYALA, SEBAGIAN NYALA, maupun 0 VM NYALA!)
$vmrun = Resolve-Vmrun
if (-not $vmrun) { Write-Output "[ERROR] vmrun.exe tidak ditemukan!"; exit 1 }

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

function New-LocalVmRecord([string]$VmxPath, [bool]$IsRunning) {
    $vp = try { [System.IO.Path]::GetFullPath($VmxPath) } catch { $VmxPath }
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
    if ($disp -match '(?i)R([1-4])S(\d{1,2})\b') { $vmNum = (([int]$Matches[1] - 1) * 9) + [int]$Matches[2] }
    elseif ($disp -match '(?i)\bVMP?\s*(\d+)') { $vmNum = [int]$Matches[1] }
    elseif ($base -match '(?i)R([1-4])S(\d{1,2})\b') { $vmNum = (([int]$Matches[1] - 1) * 9) + [int]$Matches[2] }
    elseif ($base -match '(\d+)') { $vmNum = [int]$Matches[1] }
    elseif ($parentDir -match '(\d+)') { $vmNum = [int]$Matches[1] }
    return [PSCustomObject]@{
        VmNum       = $vmNum
        BaseName    = $base
        DisplayName = $disp
        VmxPath     = $vp
        Mac         = $mac
        IsRunning   = $IsRunning
        IsTbHint    = ($disp -match '(?i)(^|[\s\-_|])TB\d*($|[\s\-_|])') -or ($base -match '(?i)(^|[\s\-_|])TB\d*($|[\s\-_|])') -or ($parentDir -match '(?i)(^|[\s\-_|])TB\d*($|[\s\-_|])')
    }
}

$liveVms = @()
$seenVmx = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
$runningSet = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)

# 3A. VM yang sedang NYALA (vmware-vmx.exe)
foreach ($p in @(Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe' OR Name='vmware-vmx-debug.exe'" -EA SilentlyContinue)) {
    $cl = [string]$p.CommandLine
    $m = [regex]::Match($cl, '"([^"]+\.vmx)"', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
    if (-not $m.Success) { $m = [regex]::Match($cl, '([A-Za-z]:\\[^\s"]+\.vmx)', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase) }
    if ($m.Success) {
        $vp = try { [System.IO.Path]::GetFullPath($m.Groups[1].Value) } catch { $m.Groups[1].Value }
        if ((Test-Path -LiteralPath $vp) -and $seenVmx.Add($vp)) {
            $null = $runningSet.Add($vp)
            $liveVms += (New-LocalVmRecord -VmxPath $vp -IsRunning $true)
        }
    }
}

# 3B. Jika VM nyala lebih sedikit dari jumlah VM di arsip (termasuk 0 VM nyala!), lengkapi dari VMware Workstation inventory.vmls (hanya VM standby aktif, 0% cadangan/master!)
if ($liveVms.Count -lt $bakVms.Count) {
    $vmlsCands = New-Object 'System.Collections.Generic.List[string]'
    foreach ($pr in (Get-OperatorProfileDirs)) { $vmlsCands.Add((Join-Path $pr "AppData\Roaming\VMware\inventory.vmls")) }
    if ($env:APPDATA) { $vmlsCands.Add((Join-Path $env:APPDATA "VMware\inventory.vmls")) }
    $seenVmls = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    $bestVmls = $null; $bestScore = -1
    foreach ($vmls in $vmlsCands) {
        $nv = try { [System.IO.Path]::GetFullPath($vmls) } catch { $vmls }
        if (-not $nv -or -not $seenVmls.Add($nv) -or -not (Test-Path -LiteralPath $nv)) { continue }
        try {
            $entries = @{}
            foreach ($ln in [System.IO.File]::ReadAllLines($nv, [System.Text.Encoding]::Default)) {
                if ($ln -match '^(vmlist\d+)\.([A-Za-z0-9_]+)\s*=\s*"(.*)"\s*$') {
                    if (-not $entries.ContainsKey($Matches[1])) { $entries[$Matches[1]] = @{} }
                    $entries[$Matches[1]][$Matches[2]] = $Matches[3]
                }
            }
            $validCnt = 0; $runMatch = 0
            foreach ($props in $entries.Values) {
                $cp = if ($props.ContainsKey("config")) { ([string]$props["config"]).Trim() } else { "" }
                if ($cp -and $cp.EndsWith(".vmx", [System.StringComparison]::OrdinalIgnoreCase)) {
                    $fp = try { [System.IO.Path]::GetFullPath($cp) } catch { $cp }
                    if ($fp -and (Test-Path -LiteralPath $fp)) {
                        $validCnt++
                        if ($runningSet.Contains($fp)) { $runMatch++ }
                    }
                }
            }
            $sc = ($runMatch * 1000) + $validCnt
            if ($validCnt -gt 0 -and $sc -gt $bestScore) {
                $bestScore = $sc
                $bestVmls = $entries
            }
        } catch {}
    }

    if ($bestVmls) {
        $folderMap = @{}
        foreach ($props in $bestVmls.Values) {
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
        $byFolder = @{}; $rootItems = @(); $seenInv = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
        foreach ($props in $bestVmls.Values) {
            $cp   = if ($props.ContainsKey("config"))      { ([string]$props["config"]).Trim() }      else { "" }
            $pid0 = if ($props.ContainsKey("ParentID"))    { ([string]$props["ParentID"]).Trim() }    else { "" }
            $dn   = if ($props.ContainsKey("DisplayName")) { Clean-DispName ([string]$props["DisplayName"]) } else { "" }
            if (-not $cp -or -not $cp.EndsWith(".vmx", [System.StringComparison]::OrdinalIgnoreCase)) { continue }
            $fp = try { [System.IO.Path]::GetFullPath($cp) } catch { $cp }
            if (-not $fp -or -not (Test-Path -LiteralPath $fp) -or -not $seenInv.Add($fp)) { continue }
            if (-not $dn) { $dn = [System.IO.Path]::GetFileNameWithoutExtension($fp) }

            $chain = New-Object 'System.Collections.Generic.List[string]'
            $cur = $pid0; $g = 0; $vis = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
            while ($cur -and $folderMap.ContainsKey($cur) -and $g -lt 12 -and $vis.Add($cur)) {
                $chain.Insert(0, $folderMap[$cur].Name); $cur = $folderMap[$cur].ParentId; $g++
            }
            $it = [PSCustomObject]@{ VmxPath = $fp; DisplayName = $dn; IsRunning = $runningSet.Contains($fp) }
            if ($chain.Count -gt 0) {
                $fk = ($chain.ToArray() -join " / ")
                if (-not $byFolder.ContainsKey($fk)) {
                    $anyIgn = $false
                    foreach ($cn in $chain) { if (Test-IsIgnoredFolderName $cn) { $anyIgn = $true; break } }
                    $byFolder[$fk] = [PSCustomObject]@{ Key = $fk; IsIgnored = $anyIgn; RunningCount = 0; Items = (New-Object 'System.Collections.Generic.List[object]') }
                }
                $byFolder[$fk].Items.Add($it)
                if ($it.IsRunning) { $byFolder[$fk].RunningCount++ }
            } else {
                $rootItems += $it
            }
        }
        $nonIgnF = @($byFolder.Values | Where-Object { -not $_.IsIgnored })
        $stopToAdd = New-Object 'System.Collections.Generic.List[object]'
        $seenStop = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
        $addStopItem = {
            param([object]$it)
            if (-not $it.IsRunning -and (-not (Test-IsIgnoredVmName $it.DisplayName $it.VmxPath)) -and $seenStop.Add($it.VmxPath)) {
                $stopToAdd.Add($it)
            }
        }
        # Prioritas 1: folder non-ignored yang sedang punya VM menyala
        $runF = @($nonIgnF | Where-Object { $_.RunningCount -gt 0 })
        foreach ($fg in $runF) {
            foreach ($it in $fg.Items) { & $addStopItem $it }
        }
        # Prioritas 2: SELALU lengkapi dari folder non-ignored lain (mis. 'VM KE 2' Room 4 yang sedang mati!) bila jumlah VM belum memenuhi target arsip!
        if (($liveVms.Count + $stopToAdd.Count) -lt $bakVms.Count) {
            foreach ($fg in $nonIgnF) {
                if ($fg.RunningCount -gt 0) { continue }
                foreach ($it in $fg.Items) { & $addStopItem $it }
            }
        }
        # Prioritas 3: lengkapi dari rootItems (VM langsung di bawah My Computer) bila masih kurang dari target arsip!
        if (($liveVms.Count + $stopToAdd.Count) -lt $bakVms.Count) {
            foreach ($it in $rootItems) { & $addStopItem $it }
        }
        foreach ($st in $stopToAdd) {
            if ($seenVmx.Add($st.VmxPath)) {
                $liveVms += (New-LocalVmRecord -VmxPath $st.VmxPath -IsRunning $false)
            }
        }
        if ($nonIgnF.Count -gt 0) {
            $fSummary = ($nonIgnF | ForEach-Object { "'$($_.Key)'=$($_.Items.Count)($($_.RunningCount) run)" }) -join ", "
            Write-Output "      [INVENTORY] Folder aktif: $fSummary | Root=$($rootItems.Count)"
        }
    }
}

# 3C. Fallback Disk Scan jika running + inventory.vmls masih kurang dari target arsip (mis. PC 4 Room baru clone / VM KE 2 belum terdaftar di inventory!)
if ($liveVms.Count -lt $bakVms.Count) {
    $scanDirs = New-Object 'System.Collections.Generic.List[string]'
    $seenScan = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    $addScanDir = {
        param([string]$d)
        if ([string]::IsNullOrWhiteSpace($d)) { return }
        $full = try { [System.IO.Path]::GetFullPath($d.Trim()) } catch { $d.Trim() }
        if ($full -and (Test-Path -LiteralPath $full) -and $seenScan.Add($full)) { $scanDirs.Add($full) }
    }
    if (Test-Path -LiteralPath $cfgPath) {
        foreach ($ln in [System.IO.File]::ReadAllLines($cfgPath, [System.Text.Encoding]::UTF8)) {
            if ($ln.Trim() -match '^ScanFolders\s*=\s*(.+)$') {
                foreach ($sd in ($Matches[1] -split '[;|]+')) { & $addScanDir $sd }
            }
        }
    }
    foreach ($pr in (Get-OperatorProfileDirs)) { & $addScanDir (Join-Path $pr "Documents\Virtual Machines") }
    foreach ($defD in @("D:\Virtual Machines", "E:\Virtual Machines", "C:\Virtual Machines")) { & $addScanDir $defD }
    $diskAdded = 0
    foreach ($sd in $scanDirs) {
        if ($liveVms.Count -ge $bakVms.Count) { break }
        try {
            foreach ($vf in @(Get-ChildItem -LiteralPath $sd -Filter "*.vmx" -Recurse -Depth 3 -File -EA SilentlyContinue)) {
                if ($vf.Extension -ine ".vmx") { continue }
                $fp = try { [System.IO.Path]::GetFullPath($vf.FullName) } catch { $vf.FullName }
                if (-not $fp -or $seenVmx.Contains($fp)) { continue }
                $pDirNm = Split-Path -Leaf (Split-Path -Parent $fp)
                if ((Test-IsIgnoredFolderName $pDirNm) -or (Test-IsIgnoredVmName $vf.BaseName $fp)) { continue }
                if ($seenVmx.Add($fp)) {
                    $liveVms += (New-LocalVmRecord -VmxPath $fp -IsRunning $false)
                    $diskAdded++
                }
            }
        } catch {}
    }
    if ($diskAdded -gt 0) {
        Write-Output "      [DISK SCAN FALLBACK] Menemukan +$diskAdded VM tambahan dari disk (total kini $($liveVms.Count) VM)."
    }
}

$liveVms = @($liveVms | Sort-Object VmNum, VmxPath, BaseName)
$runCntInit = @($liveVms | Where-Object { $_.IsRunning }).Count
$offCntInit = $liveVms.Count - $runCntInit
Write-Output "[3/5] Terdeteksi $($liveVms.Count) VM target di PC tujuan ($runCntInit NYALA | $offCntInit MATI STANDBY) -> memetakan slot Room & Role (JOB/TB)..."
if ($liveVms.Count -eq 0) {
    Write-Output "[ERROR] 0 VM ditemukan di PC tujuan (baik menyala maupun di VMware Workstation inventory.vmls)!"
    exit 1
}

# Petakan tiap Room arsip -> Room lokal (mendukung Normal 9 VM/Room, Masmed 1v1, Clan JOB 8 VM/Room, dan Clan TB 4 VM/Room!)
$bakRoomNums = @($bakVms | ForEach-Object { [int]$_.roomIndex } | Sort-Object -Unique)
$topoParamUp = ([string]$Topology).Trim().ToUpperInvariant()
$bakStageUp  = ([string]$bak.stage).Trim().ToUpperInvariant()
$allBakJobsCount = @($bakVms | Where-Object { $_.role -notlike "TB*" }).Count
$allBakTbsCount  = @($bakVms | Where-Object { $_.role -like "TB*" }).Count
$hasClanCodeAny  = (@($bakVms | Where-Object { ([string]$_.kode) -match '(?i)\bclan\b' }).Count -gt 0)

$isClanTbArchive = ($topoParamUp -eq "CLAN_TB_4VM") -or ($bakStageUp -in @("CLAN_TB", "CLAN_TB_4VM")) -or ($bakVms.Count -gt 0 -and $allBakJobsCount -eq 0 -and $allBakTbsCount -gt 0 -and $hasClanCodeAny)
$isClanJobArchive = (-not $isClanTbArchive) -and (($topoParamUp -eq "CLAN_JOB_8VM") -or ($bakStageUp -in @("CLAN_JOB", "CLAN_JOB_8VM")) -or ($bakVms.Count -gt 0 -and $allBakTbsCount -eq 0 -and $allBakJobsCount -gt 0 -and $hasClanCodeAny))

$isMasmedArchive = (-not $isClanTbArchive -and -not $isClanJobArchive) -and (($MasmedMode -eq 1) -or ($topoParamUp -eq "MASMED_1V1") -or ($bakStageUp -eq "MASMED"))
if (-not $isMasmedArchive -and -not $isClanTbArchive -and -not $isClanJobArchive -and $bakRoomNums.Count -ge 2) {
    $maxJobInAnyRoom = 0
    $hasMasmedCode = $false
    foreach ($brChk in $bakRoomNums) {
        $rmListChk = @($bakVms | Where-Object { [int]$_.roomIndex -eq $brChk })
        $jCntChk = @($rmListChk | Where-Object { $_.role -notlike "TB*" }).Count
        if ($jCntChk -gt $maxJobInAnyRoom) { $maxJobInAnyRoom = $jCntChk }
        foreach ($vv in $rmListChk) {
            if (([string]$vv.kode) -match '(?i)\bmasmed\b') { $hasMasmedCode = $true }
        }
    }
    if ($hasMasmedCode -and ($bakRoomNums.Count -gt 4 -or $maxJobInAnyRoom -le 1)) {
        $isMasmedArchive = $true
    }
}
$effectiveTopology = if ($isClanTbArchive) { "CLAN_TB_4VM" } elseif ($isClanJobArchive) { "CLAN_JOB_8VM" } elseif ($isMasmedArchive) { "MASMED_1V1" } else { "NORMAL" }

$restorePairs = @()
$usedLocalVmx = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
$allNamedTbs  = @($liveVms | Where-Object { $_.IsTbHint } | Sort-Object VmNum, VmxPath)
$allNamedJobs = @($liveVms | Where-Object { -not $_.IsTbHint } | Sort-Object VmNum, VmxPath)

if ($isClanTbArchive) {
    Write-Output "      [CLAN TB 4VM] Mode PC TB CLAN aktif ($($bakRoomNums.Count) Room | 4 VM/Room: VM 1=TB1 3R, VM 2-4=TB2 | Total VM lokal=$($liveVms.Count))"
    $localRoomCursor = 0
    $seqCursor = 0
    foreach ($br in $bakRoomNums) {
        $localRoomCursor++
        $bakRoomVms = @($bakVms | Where-Object { [int]$_.roomIndex -eq $br } | Sort-Object vmNum)
        $mappedInRoom = 0
        for ($si = 0; $si -lt $bakRoomVms.Count; $si++) {
            while ($seqCursor -lt $liveVms.Count -and $usedLocalVmx.Contains($liveVms[$seqCursor].VmxPath)) { $seqCursor++ }
            if ($seqCursor -ge $liveVms.Count) { break }
            $candVm = $liveVms[$seqCursor]; $seqCursor++
            if ($usedLocalVmx.Add($candVm.VmxPath)) {
                $restorePairs += [PSCustomObject]@{ LocalVm = $candVm; BackupVm = $bakRoomVms[$si]; TargetRoomIdx = $localRoomCursor; SlotInRoom = ($si + 1); IsTb = $true }
                $mappedInRoom++
            }
        }
        Write-Output "      [MAP CLAN TB] Room #$localRoomCursor -> $mappedInRoom/$($bakRoomVms.Count) VM (VM 1=TB1 3R | VM 2-4=TB2)"
    }
} elseif ($isClanJobArchive) {
    Write-Output "      [CLAN JOB 8VM] Mode PC JOB CLAN aktif ($($bakRoomNums.Count) Room | 8 VM/Room: VM 1-2=3R, VM 3-8=Non-3R | Total VM lokal=$($liveVms.Count))"
    $localRoomCursor = 0
    $seqCursor = 0
    foreach ($br in $bakRoomNums) {
        $localRoomCursor++
        $bakRoomVms = @($bakVms | Where-Object { [int]$_.roomIndex -eq $br } | Sort-Object vmNum)
        $mappedInRoom = 0
        for ($si = 0; $si -lt $bakRoomVms.Count; $si++) {
            while ($seqCursor -lt $liveVms.Count -and $usedLocalVmx.Contains($liveVms[$seqCursor].VmxPath)) { $seqCursor++ }
            if ($seqCursor -ge $liveVms.Count) { break }
            $candVm = $liveVms[$seqCursor]; $seqCursor++
            if ($usedLocalVmx.Add($candVm.VmxPath)) {
                $restorePairs += [PSCustomObject]@{ LocalVm = $candVm; BackupVm = $bakRoomVms[$si]; TargetRoomIdx = $localRoomCursor; SlotInRoom = ($si + 1); IsTb = $false }
                $mappedInRoom++
            }
        }
        Write-Output "      [MAP CLAN JOB] Room #$localRoomCursor -> $mappedInRoom/$($bakRoomVms.Count) VM (VM 1-2=3R | VM 3-8=Non-3R)"
    }
} elseif ($isMasmedArchive) {
    $usePreSeparatedM = ($allNamedTbs.Count -ge $bakRoomNums.Count -and $allNamedJobs.Count -ge $bakRoomNums.Count)
    $mStrat = if ($usePreSeparatedM) { "TERPISAH (JOB & TB eksisting)" } else { "BERPASANGAN URUT (2 VM/Room: VM ganjil=JOB, VM genap=TB)" }
    Write-Output "      [MASMED 1v1] Mode PC MASMED aktif ($($bakRoomNums.Count) Room | 1 JOB + 1 TB/Room | Strategi: $mStrat)"
    $localRoomCursor = 0
    $seqCursor = 0
    foreach ($br in $bakRoomNums) {
        $localRoomCursor++
        $bakRoomVms = @($bakVms | Where-Object { [int]$_.roomIndex -eq $br } | Sort-Object vmNum)
        $bakTbs  = @($bakRoomVms | Where-Object { $_.role -like "TB*" })
        $bakJobs = @($bakRoomVms | Where-Object { $_.role -notlike "TB*" })

        $locJobs = @()
        $locTbs  = @()
        if ($usePreSeparatedM) {
            if ($bakJobs.Count -gt 0 -and ($localRoomCursor - 1) -lt $allNamedJobs.Count) {
                $candJ = $allNamedJobs[$localRoomCursor - 1]
                if ($usedLocalVmx.Add($candJ.VmxPath)) { $locJobs += $candJ }
            }
            if ($bakTbs.Count -gt 0 -and ($localRoomCursor - 1) -lt $allNamedTbs.Count) {
                $candT = $allNamedTbs[$localRoomCursor - 1]
                if ($usedLocalVmx.Add($candT.VmxPath)) { $locTbs += $candT }
            }
        } else {
            if ($bakJobs.Count -gt 0) {
                while ($seqCursor -lt $liveVms.Count -and $usedLocalVmx.Contains($liveVms[$seqCursor].VmxPath)) { $seqCursor++ }
                if ($seqCursor -lt $liveVms.Count) {
                    $candJ = $liveVms[$seqCursor]; $seqCursor++
                    if ($usedLocalVmx.Add($candJ.VmxPath)) { $locJobs += $candJ }
                }
            }
            if ($bakTbs.Count -gt 0) {
                while ($seqCursor -lt $liveVms.Count -and $usedLocalVmx.Contains($liveVms[$seqCursor].VmxPath)) { $seqCursor++ }
                if ($seqCursor -lt $liveVms.Count) {
                    $candT = $liveVms[$seqCursor]; $seqCursor++
                    if ($usedLocalVmx.Add($candT.VmxPath)) { $locTbs += $candT }
                }
            }
        }

        if ($locJobs.Count -eq 0 -and $locTbs.Count -eq 0) {
            Write-Output "      [WARN] Masmed Room #$br dilewati karena slot VM di PC tujuan sudah habis."
            continue
        }
        for ($ji = 0; $ji -lt [Math]::Min($bakJobs.Count, $locJobs.Count); $ji++) {
            $restorePairs += [PSCustomObject]@{ LocalVm = $locJobs[$ji]; BackupVm = $bakJobs[$ji]; TargetRoomIdx = $localRoomCursor; SlotInRoom = 1; IsTb = $false }
        }
        for ($ti = 0; $ti -lt [Math]::Min($bakTbs.Count, $locTbs.Count); $ti++) {
            $restorePairs += [PSCustomObject]@{ LocalVm = $locTbs[$ti]; BackupVm = $bakTbs[$ti]; TargetRoomIdx = $localRoomCursor; SlotInRoom = 2; IsTb = $true }
        }
        $jNameShow = if ($locJobs.Count -gt 0) { $locJobs[0].BaseName } else { "-" }
        $tNameShow = if ($locTbs.Count -gt 0) { $locTbs[0].BaseName } else { "-" }
        Write-Output "      [MAP MASMED] Room #$localRoomCursor -> JOB=$jNameShow | TB=$tNameShow"
    }
} else {
$localRoomCursor = 0
foreach ($br in $bakRoomNums) {
    $localRoomCursor++
    $minL = ($localRoomCursor - 1) * 9 + 1
    $maxL = $localRoomCursor * 9

    $bakRoomVms = @($bakVms | Where-Object { [int]$_.roomIndex -eq $br } | Sort-Object vmNum)
    $bakTbs  = @($bakRoomVms | Where-Object { $_.role -like "TB*" })
    $bakJobs = @($bakRoomVms | Where-Object { $_.role -notlike "TB*" })

    # 1) Pilih TB lokal untuk room ini
    $locTbs = @()
    if ($bakTbs.Count -gt 0) {
        # Prioritas A: VM bertanda TB yang nomornya berada di rentang room ini
        $candTbRange = @($allNamedTbs | Where-Object { (-not $usedLocalVmx.Contains($_.VmxPath)) -and $_.VmNum -ge $minL -and $_.VmNum -le $maxL })
        foreach ($tbv in $candTbRange) {
            if ($locTbs.Count -lt $bakTbs.Count) { $locTbs += $tbv; $null = $usedLocalVmx.Add($tbv.VmxPath) }
        }
        # Prioritas B: VM bertanda TB tanpa nomor (mis. displayName="TB") secara urut
        if ($locTbs.Count -lt $bakTbs.Count) {
            $candTbAny = @($allNamedTbs | Where-Object { -not $usedLocalVmx.Contains($_.VmxPath) })
            foreach ($tbv in $candTbAny) {
                if ($locTbs.Count -lt $bakTbs.Count) { $locTbs += $tbv; $null = $usedLocalVmx.Add($tbv.VmxPath) }
            }
        }
        # Prioritas C: PC baru semua bernama VM 1..27 -> jadikan slot ke-9 (VM 9, 18, 27, 36) sebagai penerima TB!
        if ($locTbs.Count -lt $bakTbs.Count) {
            $slot9 = @($allNamedJobs | Where-Object { (-not $usedLocalVmx.Contains($_.VmxPath)) -and $_.VmNum -eq $maxL } | Select-Object -First 1)
            if ($slot9.Count -eq 0) {
                $remJobs = @($allNamedJobs | Where-Object { -not $usedLocalVmx.Contains($_.VmxPath) })
                if ($remJobs.Count -ge 9) { $slot9 = @($remJobs[8]) }
                elseif ($remJobs.Count -ge 2) { $slot9 = @($remJobs[$remJobs.Count - 1]) }
            }
            foreach ($tbv in $slot9) {
                if ($locTbs.Count -lt $bakTbs.Count) { $locTbs += $tbv; $null = $usedLocalVmx.Add($tbv.VmxPath) }
            }
        }
    }

    # 2) Pilih JOB lokal untuk room ini
    $locJobs = @()
    if ($bakJobs.Count -gt 0) {
        # Prioritas A: JOB yang nomornya berada di rentang room ini (1..9, 10..18, 19..27, 28..36)
        $candJobRange = @($allNamedJobs | Where-Object { (-not $usedLocalVmx.Contains($_.VmxPath)) -and $_.VmNum -ge $minL -and $_.VmNum -le $maxL })
        foreach ($jv in $candJobRange) {
            if ($locJobs.Count -lt $bakJobs.Count) { $locJobs += $jv; $null = $usedLocalVmx.Add($jv.VmxPath) }
        }
        # Prioritas B: sisa JOB yang belum terpakai secara urut
        if ($locJobs.Count -lt $bakJobs.Count) {
            $candJobRem = @($allNamedJobs | Where-Object { -not $usedLocalVmx.Contains($_.VmxPath) })
            foreach ($jv in $candJobRem) {
                if ($locJobs.Count -lt $bakJobs.Count) { $locJobs += $jv; $null = $usedLocalVmx.Add($jv.VmxPath) }
            }
        }
    }

    if ($locJobs.Count -eq 0 -and $locTbs.Count -eq 0) {
        Write-Output "      [WARN] Room arsip #$br dilewati karena slot VM di PC tujuan sudah habis."
        continue
    }

    for ($ji = 0; $ji -lt [Math]::Min($bakJobs.Count, $locJobs.Count); $ji++) {
        $restorePairs += [PSCustomObject]@{ LocalVm = $locJobs[$ji]; BackupVm = $bakJobs[$ji]; TargetRoomIdx = $localRoomCursor; SlotInRoom = ($ji + 1); IsTb = $false }
    }
    for ($ti = 0; $ti -lt [Math]::Min($bakTbs.Count, $locTbs.Count); $ti++) {
        $restorePairs += [PSCustomObject]@{ LocalVm = $locTbs[$ti]; BackupVm = $bakTbs[$ti]; TargetRoomIdx = $localRoomCursor; SlotInRoom = 9; IsTb = $true }
    }
    Write-Output "      [MAP] Arsip Room #$br -> Lokal Room #$localRoomCursor ($minL..$maxL): $([Math]::Min($bakJobs.Count, $locJobs.Count)) JOB + $([Math]::Min($bakTbs.Count, $locTbs.Count)) TB"
}
}

if ($restorePairs.Count -eq 0) {
    Write-Output "[ERROR] Tidak ada pasangan VM yang dapat di-restore!"
    exit 1
}

# 4. Tulis ID/PW + Kode C:\ ke setiap VM target (Native VBScript via vmrun, 6 paralel + fallback .batch!)
Write-Output "[4/5] Menulis ID/PW & Kode C:\ ke $($restorePairs.Count) VM target (6 paralel)..."
$tmpWork = Join-Path ([System.IO.Path]::GetFullPath($env:TEMP)) ("pb_restore_" + (Get-Date -Format "yyyyMMdd_HHmmss"))
New-Item -ItemType Directory -Path $tmpWork -Force | Out-Null
$hostVbs = Join-Path $tmpWork "pb_restore_vm.vbs"
$vbsRestore = @'
On Error Resume Next
Dim fso, sh, rx, args, doIdpw, doKode, kodeName, expectedId, rootFld, f, nm, lowNm, ext, skip, tsOut, tsIn
Set fso = CreateObject("Scripting.FileSystemObject")
Set sh  = CreateObject("WScript.Shell")
Set args = WScript.Arguments
doIdpw = 0 : doKode = 0 : kodeName = "" : expectedId = ""
If args.Count >= 1 Then doIdpw = CInt(args(0))
If args.Count >= 2 Then doKode = CInt(args(1))
If args.Count >= 3 Then kodeName = Trim(args(2))
If args.Count >= 4 Then expectedId = Trim(args(3))

If Not fso.FolderExists("C:\VMQueueAgent") Then fso.CreateFolder("C:\VMQueueAgent")
If Not fso.FolderExists("C:\ID") Then fso.CreateFolder("C:\ID")

Dim logTxt, fatalErr
logTxt = "RESTORE_AT=" & Now & vbCrLf
fatalErr = 0

' WAJIB: Tutup paksa MacroRecorder & Notepad SEBELUM tulis idpw.txt agar Notepad yang sedang membuka idpw.txt lama
' TIDAK bisa menekan Ctrl+S dan menimpa balik ID lama (mis. pebe86) di atas ID restore baru!
If doIdpw = 1 Then
  sh.Run "taskkill /F /IM MacroRecorder.exe /IM MacroRecorder64.exe /IM notepad.exe /IM PointBlank.exe /IM PBlackout.exe /T", 0, True
  WScript.Sleep 350
  ' Bersihkan sisa file flag error lama di C:\Ssc agar tidak langsung menandai id_ERROR saat boot baru
  Dim staleFlags, sf
  staleFlags = Array("C:\Ssc\iDPwErr", "C:\Ssc\DEL", "C:\Ssc\RDNT", "C:\Ssc\NON", "C:\Ssc\MINPOIN")
  For Each sf In staleFlags
    If fso.FileExists(sf) Then
      Err.Clear
      fso.DeleteFile sf, True
    End If
  Next
End If

If doIdpw = 1 Then
  If Not fso.FileExists("C:\Windows\Temp\_restore_idpw.txt") Then
    logTxt = logTxt & "IDPW=FAIL_SRC_MISSING" & vbCrLf
    fatalErr = 11
  Else
    Dim srcText
    Err.Clear
    Set tsIn = fso.OpenTextFile("C:\Windows\Temp\_restore_idpw.txt", 1)
    srcText = ""
    If Not tsIn.AtEndOfStream Then srcText = tsIn.ReadAll
    tsIn.Close
    If Trim(Replace(Replace(srcText, vbCr, ""), vbLf, "")) = "" Then
      logTxt = logTxt & "IDPW=FAIL_SRC_EMPTY" & vbCrLf
      fatalErr = 12
    Else
      ' Hapus atribut ReadOnly / Hidden / System pada file tujuan jika ada
      If fso.FileExists("C:\ID\idpw.txt") Then
        Set f = fso.GetFile("C:\ID\idpw.txt")
        If (f.Attributes And 7) <> 0 Then f.Attributes = 0
        Err.Clear
        fso.CopyFile "C:\ID\idpw.txt", "C:\ID\idpw.pre_restore.bak", True
      End If
      If fso.FileExists("C:\ID\idpw.last_backup.txt") Then
        Set f = fso.GetFile("C:\ID\idpw.last_backup.txt")
        If (f.Attributes And 7) <> 0 Then f.Attributes = 0
      End If

      ' Tulis langsung konten terverifikasi ke C:\ID\idpw.txt dan C:\ID\idpw.last_backup.txt (retry 2x)
      Dim wOk, wTry, verifyTxt
      wOk = False
      For wTry = 1 To 2
        Err.Clear
        Set tsOut = fso.CreateTextFile("C:\ID\idpw.txt", True)
        tsOut.Write srcText
        tsOut.Close
        If Err.Number = 0 And fso.FileExists("C:\ID\idpw.txt") Then
          Set tsIn = fso.OpenTextFile("C:\ID\idpw.txt", 1)
          verifyTxt = ""
          If Not tsIn.AtEndOfStream Then verifyTxt = tsIn.ReadAll
          tsIn.Close
          If Len(Trim(verifyTxt)) > 0 Then
            If expectedId = "" Or InStr(1, LCase(verifyTxt), LCase(expectedId), 1) > 0 Then
              wOk = True
              Exit For
            End If
          End If
        End If
        WScript.Sleep 400
      Next

      If wOk Then
        Err.Clear
        Set tsOut = fso.CreateTextFile("C:\ID\idpw.last_backup.txt", True)
        tsOut.Write srcText
        tsOut.Close
        Err.Clear
        fso.DeleteFile "C:\Windows\Temp\_restore_idpw.txt", True
        logTxt = logTxt & "IDPW=VERIFIED_OK (expected=" & expectedId & ", bytes=" & Len(verifyTxt) & ")" & vbCrLf
      Else
        logTxt = logTxt & "IDPW=FAIL_VERIFY (err=" & Err.Number & ", expected=" & expectedId & ")" & vbCrLf
        fatalErr = 13
      End If
    End If
  End If
End If

If doKode = 1 And kodeName <> "" Then
  ' Bersihkan karakter ilegal nama file Windows jika ada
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

  ' 1) Kumpulkan dulu SEMUA file kode lama di C:\ (aman: jangan hapus sambil iterasi For Each!)
  '    Menangkap file kode berpola PB maupun file tanpa ekstensi (bukan file sistem Windows)
  Set rx = New RegExp
  rx.IgnoreCase = True
  rx.Pattern = "(^|\s)(bundir|masmed|absen[0-9]*|playtime|ffa2?|tutor|bpr|ivos|gb|job|tb[0-9]*|public|publik|training|beginner|clan|vip|expert|glass|lbp|kode|code)(\s|$)|\bpw[0-9]{2,}\b|\bjp[0-9]+\b|\b(uxp|upn|joinn|dly[0-9]+|32r|mx[0-9]+|scb|inv|ops)\b"

  Dim delList(), delCnt, di
  delCnt = 0
  Set rootFld = fso.GetFolder("C:\")
  For Each f In rootFld.Files
    skip = False
    ' Skip Hidden (2) atau System (4)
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

  ' 2) Hapus semua file kode lama/ganda (termasuk jika ReadOnly) -> dijamin sisa 0 sebelum tulis kode baru!
  For di = 0 To delCnt - 1
    If fso.FileExists(delList(di)) Then
      Set f = fso.GetFile(delList(di))
      If (f.Attributes And 1) <> 0 Then f.Attributes = f.Attributes - 1
      fso.DeleteFile delList(di), True
    End If
  Next

  ' 3) Buat TEPAT 1 file kode restore di C:\ (baik awalnya 0 file, 1 file, maupun >1 file!)
  Err.Clear
  Set tsOut = fso.CreateTextFile("C:\" & kodeName, True)
  tsOut.WriteLine kodeName
  tsOut.Close
  If fso.FileExists("C:\" & kodeName) Then
    logTxt = logTxt & "KODE=OK (cleaned=" & delCnt & ", active=" & kodeName & ")" & vbCrLf
  Else
    logTxt = logTxt & "KODE=FAIL (err=" & Err.Number & ", target=" & kodeName & ")" & vbCrLf
    If fatalErr = 0 Then fatalErr = 14
  End If
End If

Set tsOut = fso.CreateTextFile("C:\VMQueueAgent\restore_ok.log", True)
tsOut.Write logTxt
tsOut.Close
WScript.Sleep 350
If fatalErr <> 0 Then WScript.Quit fatalErr
'@
[System.IO.File]::WriteAllText($hostVbs, $vbsRestore, [System.Text.Encoding]::Default)

$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
$directOk = 0; $batchFallback = 0; $failVms = @()

function Write-BatchFallbackForPair([object]$fp) {
    $lv = $fp.LocalVm; $bv = $fp.BackupVm
    try {
        $hasId = ($RestoreIdpw -eq 1 -and $bv.accounts -and @($bv.accounts).Count -gt 0)
        $hasKd = ($RestoreKode -eq 1 -and (-not [string]::IsNullOrWhiteSpace([string]$bv.kode)))
        $mAksi = if ($hasId -and $hasKd) { "GANTI_ID_DAN_KODE" } elseif ($hasId) { "GANTI_ID" } else { "GANTI_KODE" }
        $sb = New-Object System.Text.StringBuilder
        [void]$sb.AppendLine("CmdId=$BackupId")
        [void]$sb.AppendLine("BatchId=RESTORE-$($fp.TargetRoomIdx)")
        [void]$sb.AppendLine("RowNum=0")
        [void]$sb.AppendLine("RoomLabel=ROOM $($fp.TargetRoomIdx)")
        [void]$sb.AppendLine("Role=$(if ($bv.role -like 'TB*') { 'TB' } else { 'JOB' })")
        [void]$sb.AppendLine("TipeRoom=CUSTOMER")
        [void]$sb.AppendLine("ModeAksi=$mAksi")
        [void]$sb.AppendLine("SumberId=MANUAL_LIST")
        [void]$sb.AppendLine("IdPerVm=$([Math]::Max(1, @($bv.accounts).Count))")
        [void]$sb.AppendLine("NewCode=$([string]$bv.kode)")
        [void]$sb.AppendLine("[ManualAccounts]")
        if ($hasId) {
            foreach ($a in @($bv.accounts)) {
                if ($a.id -and $a.pw) { [void]$sb.AppendLine("$($a.id)`t$($a.pw)") }
            }
        }
        $fn = if ($lv.Mac) { "MAC_$($lv.Mac).batch" } else { "VM_$($lv.VmNum).batch" }
        [System.IO.File]::WriteAllText((Join-Path $batchDir $fn), $sb.ToString(), $utf8NoBom)
        return $true
    } catch {
        return $false
    }
}

function Invoke-InjectChunkDirect([object[]]$chunk) {
    $okPairs = @(); $failedPairs = @()
    $copyJobs = @(); $chunkIdx = 0
    foreach ($pair in $chunk) {
        $chunkIdx++
        $lv = $pair.LocalVm; $bv = $pair.BackupVm
        $idpwLocal = Join-Path $tmpWork ("idpw_r" + $pair.TargetRoomIdx + "_s" + $pair.SlotInRoom + "_" + $chunkIdx + "_" + ([Guid]::NewGuid().ToString("N").Substring(0,4)) + ".txt")
        $hasIdpwToWrite = ($RestoreIdpw -eq 1 -and (-not [string]::IsNullOrWhiteSpace([string]$bv.idpwRaw)))
        if ($hasIdpwToWrite) {
            # Anti-Pipe Guard: pastikan format idpw.txt TIDAK PERNAH memakai '|' (harus spasi/tab: idpb: id pw)
            $cleanIdpw = ([string]$bv.idpwRaw) -replace '(?m)^(\s*(?:idpb|id_kelar|id_error|id_red|id_minpoin|id_nonick)\s*:[\t ]*)([^|\r\n]+)\|([^\r\n]+)$', '$1$2 $3'
            [System.IO.File]::WriteAllText($idpwLocal, ($cleanIdpw + "`r`n"), $utf8NoBom)
        }
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $vmrun
        $psi.Arguments = "-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$($lv.VmxPath)`" `"$hostVbs`" `"C:\Windows\Temp\_pb_restore_vm.vbs`""
        $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
        $pr = [System.Diagnostics.Process]::Start($psi)
        $copyJobs += [PSCustomObject]@{ Pair = $pair; Proc = $pr; IdpwFile = $idpwLocal; HasIdpw = $hasIdpwToWrite; Out = $pr.StandardOutput.ReadToEndAsync(); Err = $pr.StandardError.ReadToEndAsync() }
    }
    $readyForIdpw = @()
    foreach ($j in $copyJobs) {
        $ex = $j.Proc.WaitForExit(14000)
        if (-not $ex) { try { $j.Proc.Kill() } catch {} }
        $ec = if ($ex) { $j.Proc.ExitCode } else { -99 }
        try { $j.Proc.Dispose() } catch {}
        if ($ec -eq 0) { $readyForIdpw += $j } else { $failedPairs += $j.Pair }
    }
    $idJobs = @()
    foreach ($j in $readyForIdpw) {
        if ($j.HasIdpw) {
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = $vmrun
            $psi.Arguments = "-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$($j.Pair.LocalVm.VmxPath)`" `"$($j.IdpwFile)`" `"C:\Windows\Temp\_restore_idpw.txt`""
            $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
            $pr = [System.Diagnostics.Process]::Start($psi)
            $idJobs += [PSCustomObject]@{ Job = $j; Proc = $pr; Out = $pr.StandardOutput.ReadToEndAsync(); Err = $pr.StandardError.ReadToEndAsync() }
        }
    }
    $readyRun = @($readyForIdpw | Where-Object { -not $_.HasIdpw })
    foreach ($ij in $idJobs) {
        $ex = $ij.Proc.WaitForExit(14000)
        if (-not $ex) { try { $ij.Proc.Kill() } catch {} }
        $ec = if ($ex) { $ij.Proc.ExitCode } else { -99 }
        try { $ij.Proc.Dispose() } catch {}
        if ($ec -eq 0) { $readyRun += $ij.Job } else { $failedPairs += $ij.Job.Pair }
    }
    $runJobs = @()
    foreach ($j in $readyRun) {
        $lv = $j.Pair.LocalVm; $bv = $j.Pair.BackupVm
        $doId = if ($j.HasIdpw) { 1 } else { 0 }
        $kodeClean = ([string]$bv.kode).Trim()
        $doKd = if ($RestoreKode -eq 1 -and $kodeClean) { 1 } else { 0 }
        $expId = if ($j.HasIdpw) { Get-PrimaryIdFromBackupVm $bv } else { "" }
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $vmrun
        $psi.Arguments = "-T ws -gu Administrator -gp `"`" runProgramInGuest `"$($lv.VmxPath)`" `"C:\Windows\System32\cscript.exe`" //nologo `"C:\Windows\Temp\_pb_restore_vm.vbs`" $doId $doKd `"$kodeClean`" `"$expId`""
        $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
        $pr = [System.Diagnostics.Process]::Start($psi)
        $runJobs += [PSCustomObject]@{ Pair = $j.Pair; Proc = $pr; Out = $pr.StandardOutput.ReadToEndAsync(); Err = $pr.StandardError.ReadToEndAsync() }
    }
    foreach ($rj in $runJobs) {
        $ex = $rj.Proc.WaitForExit(18000)
        if (-not $ex) { try { $rj.Proc.Kill() } catch {} }
        $ec = if ($ex) { $rj.Proc.ExitCode } else { -99 }
        try { $rj.Proc.Dispose() } catch {}
        if ($ec -eq 0) {
            $okPairs += $rj.Pair
            # Hapus sisa file .batch lama agar VMQueueAgent tidak menimpa balik idpw.txt saat boot baru!
            try {
                if ($rj.Pair.LocalVm.Mac) {
                    $staleB = Join-Path $batchDir ("MAC_" + $rj.Pair.LocalVm.Mac + ".batch")
                    if (Test-Path -LiteralPath $staleB) { Remove-Item -LiteralPath $staleB -Force -EA SilentlyContinue }
                }
                if ($rj.Pair.LocalVm.VmNum) {
                    $staleV = Join-Path $batchDir ("VM_" + $rj.Pair.LocalVm.VmNum + ".batch")
                    if (Test-Path -LiteralPath $staleV) { Remove-Item -LiteralPath $staleV -Force -EA SilentlyContinue }
                }
            } catch {}
        } else {
            $failedPairs += $rj.Pair
        }
    }
    return [PSCustomObject]@{ Ok = $okPairs; Failed = $failedPairs }
}

function Stop-VmxBatchCleanSafe([string[]]$VmxPaths, [int]$SoftTimeoutMs = 32000) {
    $okC = 0; $failC = 0
    $sJobs = @()
    foreach ($vx in $VmxPaths) {
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $vmrun
        $psi.Arguments = "-T ws stop `"$vx`" soft"
        $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
        $pr = [System.Diagnostics.Process]::Start($psi)
        $sJobs += [PSCustomObject]@{ Vmx = $vx; Proc = $pr; Out = $pr.StandardOutput.ReadToEndAsync(); Err = $pr.StandardError.ReadToEndAsync() }
    }
    $swS = [System.Diagnostics.Stopwatch]::StartNew()
    while ($swS.ElapsedMilliseconds -lt $SoftTimeoutMs) {
        $anyLeft = $false
        foreach ($sj in $sJobs) { if (-not $sj.Proc.HasExited) { $anyLeft = $true; break } }
        if (-not $anyLeft) { break }
        Start-Sleep -Milliseconds 500
    }
    $swS.Stop()
    # Beri 1.5s agar proses vmware-vmx.exe benar-benar selesai flush disk (.vmdk) pasca soft-shutdown!
    Start-Sleep -Milliseconds 1500
    $aliveCmds = @()
    try { $aliveCmds = @(Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe' OR Name='vmware-vmx-debug.exe'" -EA SilentlyContinue) } catch {}
    foreach ($sj in $sJobs) {
        $ex = $sj.Proc.HasExited
        if (-not $ex) { try { $sj.Proc.Kill() } catch {} }
        try { $sj.Proc.Dispose() } catch {}
        $stillUp = $false
        foreach ($pp in $aliveCmds) {
            if ([string]$pp.CommandLine -and ([string]$pp.CommandLine).IndexOf($sj.Vmx, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) {
                $stillUp = $true; break
            }
        }
        if (-not $stillUp) {
            $okC++
            continue
        }
        # Hanya pakai stop hard bila VM BENAR-BENAR masih menyala setelah soft-shutdown habis timeout!
        $psi2 = New-Object System.Diagnostics.ProcessStartInfo
        $psi2.FileName = $vmrun
        $psi2.Arguments = "-T ws stop `"$($sj.Vmx)`" hard"
        $psi2.UseShellExecute = $false; $psi2.CreateNoWindow = $true
        $p2 = [System.Diagnostics.Process]::Start($psi2)
        if ($p2.WaitForExit(15000) -and $p2.ExitCode -eq 0) {
            $okC++
        } else {
            try { if (-not $p2.HasExited) { $p2.Kill() } } catch {}
            $fkOk = $false
            try {
                foreach ($pp in @(Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe'" -EA SilentlyContinue)) {
                    if ([string]$pp.CommandLine -and ([string]$pp.CommandLine).IndexOf($sj.Vmx, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) {
                        Stop-Process -Id ([int]$pp.ProcessId) -Force -EA SilentlyContinue
                        & taskkill.exe /F /PID ([int]$pp.ProcessId) 2>&1 | Out-Null
                        $fkOk = $true
                    }
                }
                $vd = Split-Path -Parent $sj.Vmx
                $guiAliveStop = (@(Get-Process -Name "vmware" -EA SilentlyContinue).Count -gt 0)
                if ($vd -and (Test-Path -LiteralPath $vd)) {
                    foreach ($lf in @(Get-ChildItem -LiteralPath $vd -Force -EA SilentlyContinue | Where-Object { $_.Name -match '(?i)\.(lck|vmss|vmx~)$' -or ($_.Name -match '(?i)\.vmem$' -and $_.Name -notmatch '(?i)snapshot') })) {
                        if ($guiAliveStop -and $lf.Name -match '(?i)\.vmx\.lck$') { continue }
                        Remove-Item -LiteralPath $lf.FullName -Recurse -Force -EA SilentlyContinue
                    }
                }
            } catch {}
            if ($fkOk) { $okC++ } else { $failC++ }
        }
        try { $p2.Dispose() } catch {}
    }
    return [PSCustomObject]@{ Ok = $okC; Fail = $failC }
}

$runningPairs = @($restorePairs | Where-Object { $_.LocalVm.IsRunning })
$stoppedPairs = @($restorePairs | Where-Object { -not $_.LocalVm.IsRunning })

# 4A. Inject langsung ke VM yang sedang NYALA (6 paralel + 1x auto-retry anti-CPU-spike + readback verify!)
if ($runningPairs.Count -gt 0) {
    Write-Output "      [4A] Mengisi $($runningPairs.Count) VM yang sedang NYALA (6 paralel, kill Macro/Notepad + verifikasi baca balik)..."
    for ($i = 0; $i -lt $runningPairs.Count; $i += 6) {
        $endIdx = [Math]::Min($i + 5, $runningPairs.Count - 1)
        $chunk = @($runningPairs[$i..$endIdx])
        $res = Invoke-InjectChunkDirect $chunk
        $directOk += $res.Ok.Count
        $remFailed = @($res.Failed)
        if ($remFailed.Count -gt 0) {
            Start-Sleep -Seconds 3
            $res2 = Invoke-InjectChunkDirect $remFailed
            $directOk += $res2.Ok.Count
            $remFailed = @($res2.Failed)
        }
        foreach ($fp in $remFailed) {
            if (Write-BatchFallbackForPair $fp) { $batchFallback++ } else { $failVms += $fp.LocalVm.BaseName }
        }
        Write-Output ("      Batch Nyala {0}-{1}/{2}: direct_ok={3} batch_fallback={4} fail={5}" -f ($i + 1), ($endIdx + 1), $runningPairs.Count, $directOk, $batchFallback, $failVms.Count)
    }
    # Jeda 4 detik sebelum shutdown agar NTFS write-cache guest benar-benar tersimpan ke .vmdk!
    Start-Sleep -Seconds 4
}

# 4B. Untuk VM yang awalnya MATI -> bangunkan ringan 6 VM/batch -> inject + readback verify -> soft-shutdown bersih paralel (0% NTFS hilang!)
if ($stoppedPairs.Count -gt 0) {
    $offBatchSz = 6
    $totOffB = [int][Math]::Ceiling($stoppedPairs.Count / [double]$offBatchSz)
    Write-Output "      [4B] Mengisi $($stoppedPairs.Count) VM yang awalnya MATI (Rolling Batch $offBatchSz VM x $totOffB gelombang, Anti-SSD + Soft-Flush)..."
    for ($bi = 0; $bi -lt $totOffB; $bi++) {
        $sI = $bi * $offBatchSz
        $eI = [Math]::Min($sI + $offBatchSz - 1, $stoppedPairs.Count - 1)
        $bPairs = @($stoppedPairs[$sI..$eI])
        Write-Output "      [BATCH MATI $($bi + 1)/$totOffB] Menyalakan sementara $($bPairs.Count) VM (nogui) untuk isi ID/PW & Kode..."
        $booted = @()
        foreach ($bp in $bPairs) {
            $vx = $bp.LocalVm.VmxPath
            try {
                $vd = Split-Path -Parent $vx
                if ($vd -and (Test-Path -LiteralPath $vd)) {
                    foreach ($lf in @(Get-ChildItem -LiteralPath $vd -Force -EA SilentlyContinue | Where-Object { $_.Name -match '(?i)\.(lck|vmss|vmx~)$' })) {
                        Remove-Item -LiteralPath $lf.FullName -Recurse -Force -EA SilentlyContinue
                    }
                }
            } catch {}
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = $vmrun
            $psi.Arguments = "-T ws start `"$vx`" nogui"
            $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
            $p = [System.Diagnostics.Process]::Start($psi)
            $ex = $p.WaitForExit(45000)
            if (-not $ex) { try { $p.Kill() } catch {} }
            try { $p.Dispose() } catch {}
            $booted += $bp
            Start-Sleep -Milliseconds 1500
        }
        Start-Sleep -Seconds 12
        $swB = [System.Diagnostics.Stopwatch]::StartNew()
        $pendB = @($booted)
        while ($pendB.Count -gt 0 -and $swB.Elapsed.TotalSeconds -lt 85) {
            $res = Invoke-InjectChunkDirect $pendB
            if ($res.Ok.Count -gt 0) {
                $directOk += $res.Ok.Count
                Write-Output ("        -> Terisi & terverifikasi {0}/{1} VM pada batch {2} ({3}s)" -f ($booted.Count - $res.Failed.Count), $booted.Count, ($bi + 1), [int]$swB.Elapsed.TotalSeconds)
            }
            $pendB = @($res.Failed)
            if ($pendB.Count -gt 0) { Start-Sleep -Seconds 4 }
        }
        $swB.Stop()
        foreach ($fp in $pendB) {
            if (Write-BatchFallbackForPair $fp) { $batchFallback++ } else { $failVms += $fp.LocalVm.BaseName }
        }
        # Beri jeda 3s agar NTFS write-cache guest commit ke disk, lalu matikan batch secara PARALEL (soft-first 30s!)
        Start-Sleep -Seconds 3
        $bVmxStop = @($booted | ForEach-Object { $_.LocalVm.VmxPath })
        $null = Stop-VmxBatchCleanSafe -VmxPaths $bVmxStop -SoftTimeoutMs 30000
        Start-Sleep -Seconds 2
    }
}

# 5. METODE ANTI-SSD 100%: Matikan semua VM target (+ VM sisa jika mode PC MASMED!) dulu -> Nyalakan bertahap per Room (9 VM) / Masmed (6 VM)!
if ($RestartVms -eq 1) {
    $vmxTargets = @($restorePairs | Sort-Object TargetRoomIdx, { $_.SlotInRoom }, { $_.LocalVm.VmNum } | ForEach-Object { $_.LocalVm.VmxPath })
    $isMasmed = $isMasmedArchive
    if (-not $isMasmed) {
        foreach ($rp in $restorePairs) {
            if (([string]$rp.BackupVm.kode) -match '(?i)\bmasmed\b' -or ([string]$rp.LocalVm.VmxPath) -match '(?i)masmed') {
                $isMasmed = $true; break
            }
        }
    }
    $extraRunningToStop = @()
    if ($StopExtraVms -eq 1 -or $isMasmedArchive) {
        $targetSetCheck = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
        foreach ($tx in $vmxTargets) { $null = $targetSetCheck.Add($tx) }
        foreach ($lv in $liveVms) {
            if ($lv.IsRunning -and (-not $targetSetCheck.Contains($lv.VmxPath))) {
                $extraRunningToStop += $lv.VmxPath
            }
        }
    }
    $allShutdownList = @($vmxTargets) + @($extraRunningToStop)
    $waveSize = if ($isMasmed) { 6 } elseif ($isClanTbArchive -or $isClanJobArchive) { 8 } else { 9 }
    $waveDelaySec = if ($isMasmed) { 30 } else { 35 }
    $modeLbl = if ($isMasmed) { "MASMED (6 VM/gelombang)" } elseif ($isClanTbArchive) { "CLAN TB (8 VM/gelombang)" } elseif ($isClanJobArchive) { "CLAN JOB (8 VM/gelombang)" } else { "NORMAL (1 Room = 9 VM/gelombang)" }
    $extraMsg = if ($extraRunningToStop.Count -gt 0) { " (+ $($extraRunningToStop.Count) VM sisa dimatikan agar sesuai kapasitas target)" } else { "" }

    Write-Output "[5/5] Metode Anti-SSD 100%: Mematikan semua $($allShutdownList.Count) VM$extraMsg (soft-first 32s anti-korup NTFS) -> Nyalakan bertahap $($vmxTargets.Count) VM target ($modeLbl)..."
    # Phase A: Stop all target VMs (+ surplus VMs if Masmed) (6 parallel, soft-first 32s agar NTFS commit sempurna!)
    $stpOk = 0; $stpFail = 0
    for ($i = 0; $i -lt $allShutdownList.Count; $i += 6) {
        $endIdx = [Math]::Min($i + 5, $allShutdownList.Count - 1)
        $bVmx = @($allShutdownList[$i..$endIdx])
        $sRes = Stop-VmxBatchCleanSafe -VmxPaths $bVmx -SoftTimeoutMs 32000
        $stpOk += $sRes.Ok
        $stpFail += $sRes.Fail
        Write-Output ("      [SHUTDOWN] Progres matikan VM: {0}/{1} mati (gagal={2})" -f $stpOk, $allShutdownList.Count, $stpFail)
    }
    Start-Sleep -Seconds 4

    # Jika Master .mcr tadi sempat dikunci VM, sekarang 0 VM nyala -> timpa langsung 100% bebas lock!
    if ($null -ne $pendingMcrBytes) {
        $realMcrRetry = Join-Path $docsDir "_Single X-Code AIO.mcr"
        if (Replace-FileAntiLock $realMcrRetry $pendingMcrBytes) {
            Write-Output "      [OK] Master .mcr + Clan '$effectiveClan' berhasil ditimpa pasca-shutdown (0% lock)!"
            try { [System.IO.File]::WriteAllBytes((Join-Path $hostDir "_Single X-Code AIO.mcr.ORIGINAL_SAFE"), $pendingMcrBytes) } catch {}
        }
    }

    # Phase A1.5 (AUTO-TUNE PATEN): Saat semua VM mati (0% lock!), otomatis tuning semua .vmx target
    # (svga.vramSize=64MB, sched.mem.pshare.enable=TRUE, MemTrimRate=30) + optimasi Host (PageCombining, HighPerf, ShadowPlay OFF, NIC Eco OFF)!
    try {
        $tunedVmx = 0
        foreach ($tvp in $vmxTargets) {
            if (-not $tvp -or -not (Test-Path -LiteralPath $tvp)) { continue }
            try {
                $rawV = [System.IO.File]::ReadAllText($tvp, [System.Text.Encoding]::Default)
                $linesV = @($rawV -split "`r?`n")
                $kv = [ordered]@{
                    "svga.vramSize"            = '"67108864"'
                    "sched.mem.pshare.enable"  = '"TRUE"'
                    "MemTrimRate"              = '"30"'
                }
                $seenKeys = @{}
                $changedV = $false
                $newLines = New-Object System.Collections.Generic.List[string]
                foreach ($lnV in $linesV) {
                    $matchedK = $null
                    foreach ($k in $kv.Keys) {
                        if ($lnV -match ("^\s*" + [regex]::Escape($k) + "\s*=")) { $matchedK = $k; break }
                    }
                    if ($matchedK) {
                        if (-not $seenKeys.ContainsKey($matchedK)) {
                            $seenKeys[$matchedK] = $true
                            $desired = "$matchedK = $($kv[$matchedK])"
                            if ($lnV.Trim() -ne $desired) { $changedV = $true }
                            $newLines.Add($desired)
                        } else {
                            $changedV = $true
                        }
                    } else {
                        $newLines.Add($lnV)
                    }
                }
                foreach ($k in $kv.Keys) {
                    if (-not $seenKeys.ContainsKey($k)) {
                        $newLines.Add("$k = $($kv[$k])")
                        $changedV = $true
                    }
                }
                if ($changedV) {
                    [System.IO.File]::WriteAllText($tvp, ($newLines -join "`r`n"), [System.Text.Encoding]::Default)
                    $tunedVmx++
                }
            } catch {}
        }
        # Optimasi Host Zero-Risk sebelum VM menyala (PageCombining, HighPerf, ShadowPlay OFF, NIC Eco OFF -NoRestart)
        try {
            $mmA = Get-MMAgent -EA SilentlyContinue
            if ($mmA) {
                if (-not $mmA.MemoryCompression) { Enable-MMAgent -MemoryCompression -EA SilentlyContinue }
                if (-not $mmA.PageCombining) { Enable-MMAgent -PageCombining -EA SilentlyContinue }
            }
            powercfg /setactive 8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c 2>$null
            powercfg /setacvalueindex SCHEME_CURRENT SUB_PROCESSOR PROCTHROTTLEMAX 100 2>$null
            powercfg /setactive SCHEME_CURRENT 2>$null
            powercfg /change standby-timeout-ac 0 2>$null
            powercfg /change hibernate-timeout-ac 0 2>$null
            powercfg /change disk-timeout-ac 0 2>$null
            $spKey = "HKCU:\Software\NVIDIA Corporation\Global\ShadowPlay\NVSPCAPS"
            if (Test-Path $spKey) {
                $spP = Get-ItemProperty -LiteralPath $spKey -EA SilentlyContinue
                foreach ($vn in @('IsShadowPlayEnabled','RecEnabled','DwmDvrEnabledV1')) {
                    $cur = $spP.$vn
                    if ($cur -is [byte[]] -and $cur.Length -ge 1 -and $cur[0] -ne 0) {
                        Set-ItemProperty -LiteralPath $spKey -Name $vn -Value ([byte[]](New-Object byte[] $cur.Length)) -Type Binary -EA SilentlyContinue
                    } elseif ($null -ne $cur -and -not ($cur -is [byte[]]) -and [int]$cur -ne 0) {
                        Set-ItemProperty -LiteralPath $spKey -Name $vn -Value 0 -EA SilentlyContinue
                    }
                }
            }
            Get-Process -Name "NVIDIA Overlay","nvsphelper64","NVIDIA Share","chrome" -EA SilentlyContinue | Stop-Process -Force -EA SilentlyContinue
            # Permanently disable Chrome & Edge Background Mode so browser tray never eats RAM
            foreach ($cp in @("HKLM:\SOFTWARE\Policies\Google\Chrome","HKCU:\SOFTWARE\Policies\Google\Chrome")) {
                if (-not (Test-Path $cp)) { New-Item -Path $cp -Force | Out-Null }
                Set-ItemProperty -LiteralPath $cp -Name "BackgroundModeEnabled" -Value 0 -Type DWord -EA SilentlyContinue
            }
            foreach ($ep in @("HKLM:\SOFTWARE\Policies\Microsoft\Edge","HKCU:\SOFTWARE\Policies\Microsoft\Edge")) {
                if (-not (Test-Path $ep)) { New-Item -Path $ep -Force | Out-Null }
                Set-ItemProperty -LiteralPath $ep -Name "BackgroundModeEnabled" -Value 0 -Type DWord -EA SilentlyContinue
                Set-ItemProperty -LiteralPath $ep -Name "StartupBoostEnabled" -Value 0 -Type DWord -EA SilentlyContinue
            }
            foreach ($rk in @("HKCU:\Software\Microsoft\Windows\CurrentVersion\Run","HKLM:\Software\Microsoft\Windows\CurrentVersion\Run")) {
                if (Test-Path $rk) {
                    foreach ($pr in (Get-ItemProperty -LiteralPath $rk -EA SilentlyContinue).PSObject.Properties) {
                        if ($pr.Name -match '^GoogleChromeAutoLaunch|^MicrosoftEdgeAutoLaunch') {
                            Remove-ItemProperty -LiteralPath $rk -Name $pr.Name -EA SilentlyContinue
                        }
                    }
                }
            }
            $nicA = Get-NetAdapter -EA SilentlyContinue | Where-Object { $_.Status -eq 'Up' -and $_.InterfaceDescription -notmatch 'VMware|Virtual|Loopback|TAP|VPN' } | Select-Object -First 1
            if ($nicA) {
                $advA = Get-NetAdapterAdvancedProperty -Name $nicA.Name -EA SilentlyContinue
                foreach ($kw in @('*EEE','EnableGreenEthernet','PowerSavingMode','AdvancedEEE','GigaLite','EEELinkAdvertisement','ULPMode')) {
                    $prA = $advA | Where-Object { $_.RegistryKeyword -eq $kw } | Select-Object -First 1
                    if ($prA -and $prA.DisplayValue -match 'Enabled|On|1') {
                        Set-NetAdapterAdvancedProperty -Name $nicA.Name -RegistryKeyword $kw -RegistryValue "0" -NoRestart -EA SilentlyContinue
                    }
                }
            }
            # VMware NAT + DHCP Self-Heal (mencegah semua VM boot dengan internet silang merah X pasca instal ulang VMware!)
            $sDhcpR = Get-Service -Name "VMnetDHCP" -EA SilentlyContinue
            $sNatR  = Get-Service -Name "VMware NAT Service" -EA SilentlyContinue
            if ($sDhcpR -and $sNatR) {
                $pvR = "C:\ProgramData\VMware"
                $dfR = Join-Path $pvR "vmnetdhcp.conf"
                $nfR = Join-Path $pvR "vmnetnat.conf"
                $v8k = "HKLM:\SYSTEM\CurrentControlSet\Services\VMnetDHCP\Parameters\VirtualEthernetSegments\8"
                $v8i = (Get-NetIPAddress -InterfaceAlias "*VMnet8*" -AddressFamily IPv4 -EA SilentlyContinue | Select-Object -First 1).IPAddress
                $needVmnetFix = (-not ((Test-Path $dfR) -and ((Get-Item $dfR -EA SilentlyContinue).Length -gt 100))) -or
                                (-not ((Test-Path $nfR) -and ((Get-Item $nfR -EA SilentlyContinue).Length -gt 100))) -or
                                (-not ((Test-Path $v8k) -and ((Get-ItemProperty -LiteralPath $v8k -Name "ListenTo" -EA SilentlyContinue).ListenTo -eq 1))) -or
                                (-not ($v8i -and ($v8i -notmatch '^169\.254\.'))) -or
                                ($sDhcpR.Status -ne 'Running') -or ($sNatR.Status -ne 'Running') -or
                                ($sDhcpR.StartType -eq 'Disabled') -or ($sNatR.StartType -eq 'Disabled')
                if ($needVmnetFix) {
                    $uOct = New-Object 'System.Collections.Generic.HashSet[int]'
                    foreach ($pipR in @(Get-NetIPAddress -AddressFamily IPv4 -EA SilentlyContinue | Where-Object { $_.InterfaceAlias -notmatch 'VMnet|Loopback' })) {
                        if ($pipR.IPAddress -match '^192\.168\.(\d+)\.') { $null = $uOct.Add([int]$Matches[1]) }
                    }
                    $o8 = 188; while ($uOct.Contains($o8)) { $o8++ }; $null = $uOct.Add($o8)
                    $o1 = 184; while ($uOct.Contains($o1)) { $o1++ }
                    $m8 = ((Get-NetAdapter -Name "*VMnet8*" -EA SilentlyContinue | Select-Object -First 1).MacAddress -replace '-', ':'); if (-not $m8) { $m8 = "00:50:56:C0:00:08" }
                    $m1 = ((Get-NetAdapter -Name "*VMnet1*" -EA SilentlyContinue | Select-Object -First 1).MacAddress -replace '-', ':'); if (-not $m1) { $m1 = "00:50:56:C0:00:01" }
                    Stop-Service -Name "VMnetDHCP","VMware NAT Service" -Force -EA SilentlyContinue
                    Start-Sleep -Seconds 1
                    if (-not (Test-Path $pvR)) { New-Item -ItemType Directory -Path $pvR -Force | Out-Null }
                    if (-not ((Test-Path $dfR) -and ((Get-Item $dfR -EA SilentlyContinue).Length -gt 100))) {
                        $dBody = "allow unknown-clients;`r`ndefault-lease-time 1800;`r`nmax-lease-time 7200;`r`nsubnet 192.168.$o1.0 netmask 255.255.255.0 {`r`nrange 192.168.$o1.128 192.168.$o1.254;`r`noption broadcast-address 192.168.$o1.255;`r`noption domain-name-servers 192.168.$o1.1;`r`noption domain-name `"localdomain`";`r`ndefault-lease-time 1800;`r`nmax-lease-time 7200;`r`n}`r`nhost VMnet1 { hardware ethernet $m1; fixed-address 192.168.$o1.1; option domain-name-servers 0.0.0.0; option domain-name `"`"; }`r`nsubnet 192.168.$o8.0 netmask 255.255.255.0 {`r`nrange 192.168.$o8.128 192.168.$o8.254;`r`noption broadcast-address 192.168.$o8.255;`r`noption domain-name-servers 192.168.$o8.2;`r`noption domain-name `"localdomain`";`r`noption netbios-name-servers 192.168.$o8.2;`r`noption routers 192.168.$o8.2;`r`ndefault-lease-time 1800;`r`nmax-lease-time 7200;`r`n}`r`nhost VMnet8 { hardware ethernet $m8; fixed-address 192.168.$o8.1; option domain-name-servers 0.0.0.0; option domain-name `"`"; option routers 0.0.0.0; }`r`n"
                        [System.IO.File]::WriteAllText($dfR, $dBody, [System.Text.Encoding]::ASCII)
                    }
                    if (-not ((Test-Path $nfR) -and ((Get-Item $nfR -EA SilentlyContinue).Length -gt 100))) {
                        $nBody = "[host]`r`nip = 192.168.$o8.2/24`r`nhostMAC = $m8`r`ndevice = vmnet8`r`nactiveFTP = 1`r`nallowAnyOUI = 1`r`nresetConnectionOnLinkDown = 1`r`nresetConnectionOnDestLocalHost = 1`r`nnatIp6Enable = 0`r`n[udp]`r`ntimeout = 60`r`n[netbios]`r`nnbnsTimeout = 2`r`nnbnsRetries = 3`r`nnbdsTimeout = 3`r`n[dns]`r`npolicy = order,rotate`r`ntimeout = 2`r`nretries = 3`r`nautodetect = 1`r`n[incomingtcp]`r`n[incomingudp]`r`n"
                        [System.IO.File]::WriteAllText($nfR, $nBody, [System.Text.Encoding]::ASCII)
                    }
                    $lfR = Join-Path $pvR "vmnetdhcp.leases"; if (-not (Test-Path $lfR)) { [System.IO.File]::WriteAllText($lfR, "", [System.Text.Encoding]::ASCII) }
                    $rbR = "HKLM:\SOFTWARE\WOW6432Node\VMware, Inc.\VMnetLib\VMnetConfig"
                    foreach ($rkR in @("$rbR\vmnet1","$rbR\vmnet1\DHCP","$rbR\vmnet8","$rbR\vmnet8\DHCP","$rbR\vmnet8\NAT")) { if (-not (Test-Path $rkR)) { New-Item -Path $rkR -Force | Out-Null } }
                    Set-ItemProperty -LiteralPath "$rbR\vmnet1" -Name "IPSubnetAddress" -Value "192.168.$o1.0" -Type String -EA SilentlyContinue
                    Set-ItemProperty -LiteralPath "$rbR\vmnet1\DHCP" -Name "UseDHCP" -Value 1 -Type DWord -EA SilentlyContinue
                    Set-ItemProperty -LiteralPath "$rbR\vmnet8" -Name "IPSubnetAddress" -Value "192.168.$o8.0" -Type String -EA SilentlyContinue
                    Set-ItemProperty -LiteralPath "$rbR\vmnet8\DHCP" -Name "UseDHCP" -Value 1 -Type DWord -EA SilentlyContinue
                    Set-ItemProperty -LiteralPath "$rbR\vmnet8\NAT" -Name "UseNAT" -Value 1 -Type DWord -EA SilentlyContinue
                    $vrR = "HKLM:\SYSTEM\CurrentControlSet\Services\VMnetDHCP\Parameters\VirtualEthernetSegments"
                    foreach ($sgR in @(@{id="1";ip="192.168.$o1.1"},@{id="8";ip="192.168.$o8.1"})) {
                        $kpR = "$vrR\$($sgR.id)"; if (-not (Test-Path $kpR)) { New-Item -Path $kpR -Force | Out-Null }
                        Set-ItemProperty -LiteralPath $kpR -Name "HostIpAddress" -Value ([BitConverter]::ToInt32([System.Net.IPAddress]::Parse($sgR.ip).GetAddressBytes(), 0)) -Type DWord -EA SilentlyContinue
                        Set-ItemProperty -LiteralPath $kpR -Name "ListenTo" -Value 1 -Type DWord -EA SilentlyContinue
                    }
                    Set-Service -Name "VMnetDHCP","VMware NAT Service" -StartupType Automatic -EA SilentlyContinue
                    Start-Service -Name "VMnetDHCP","VMware NAT Service" -EA SilentlyContinue
                    Start-Sleep -Seconds 2
                    ipconfig /renew "VMware Network Adapter VMnet8" >$null 2>&1
                    ipconfig /renew "VMware Network Adapter VMnet1" >$null 2>&1
                    Write-Output "      [VMNET8 SELF-HEAL] VMware NAT+DHCP otomatis diperbaiki sebelum boot VM (192.168.$o8.0/24)."
                }
            }
        } catch {}
        Write-Output "      [AUTO-TUNE PATEN] VMX dituning (vram64+pshare+MemTrim=30): $tunedVmx/$($vmxTargets.Count) file | Host: PageCombining+HighPerf+NoOverlay+NIC-EcoOff OK"
    } catch {}

    # Phase A2: Rename nama VM (.vmx displayName + inventory.vmls) saat semua VM mati (0% lock!)
    # Aturan baru: ID hanya ditulis di nama VM khusus PC CUSTOMER; non-CUSTOMER pakai nama slot bersih tanpa ID (VM 1, VM TB 1, dst.)!
    if ($RestoreIdpw -eq 1) {
        Write-LiveVmIdsArtifacts -pairs $restorePairs -hostDirPath $hostDir -pcLabel $effectivePcLabel -isMasmed1v1 $isMasmedArchive -topologyMode $effectiveTopology
    }
    if ($RenameVms -eq 1) {
        $renameList = @()
        $renameByNorm = @{}
        foreach ($rp in $restorePairs) {
            $newNm = Build-RestoredVmDisplayName -pair $rp -isMasmed1v1 $isMasmedArchive -includeId $effectiveIncludeIdInVmName -topologyMode $effectiveTopology
            if ($newNm) {
                $vp = [string]$rp.LocalVm.VmxPath
                $norm = try { [System.IO.Path]::GetFullPath($vp).ToLowerInvariant() } catch { $vp.ToLowerInvariant() }
                $renameList += [PSCustomObject]@{ VmxPath = $vp; OldName = $rp.LocalVm.DisplayName; NewName = $newNm }
                $renameByNorm[$norm] = $newNm
            }
        }
        if ($renameList.Count -gt 0) {
            $stillAliveVmx = @(Get-Process -Name "vmware-vmx" -EA SilentlyContinue).Count
            $guiProcs = @(Get-Process -Name "vmware" -EA SilentlyContinue)
            $reopenGui = $false
            if ($stillAliveVmx -eq 0 -and $guiProcs.Count -gt 0) {
                # Tutup sementara vmware.exe saat 0 VM menyala agar inventory.vmls tidak ditimpa balik oleh cache RAM vmware.exe!
                foreach ($gp in $guiProcs) { try { $null = $gp.CloseMainWindow() } catch {} }
                Start-Sleep -Seconds 2
                foreach ($gp in @(Get-Process -Name "vmware", "vmware-tray" -EA SilentlyContinue)) {
                    try { Stop-Process -Id $gp.Id -Force -EA SilentlyContinue } catch {}
                }
                Start-Sleep -Milliseconds 1200
                $reopenGui = $true
            }
            $renOk = 0; $renFail = 0; $samples = @()
            foreach ($ri in $renameList) {
                if (Update-VmxDisplayName -VmxPath $ri.VmxPath -NewName $ri.NewName) {
                    $renOk++
                    if ($samples.Count -lt 4) { $samples += $ri.NewName }
                } else {
                    $renFail++
                }
            }
            $invUpd = Update-VmwareInventoryDisplayNames -RenameByVmxNorm $renameByNorm
            $renModeTxt = if ($effectiveIncludeIdInVmName) { "DENGAN ID (PC CUSTOMER)" } else { "SLOT BERSIH TANPA ID (NON-CUSTOMER)" }
            Write-Output ("      [RENAME VM - {5}] Nama VM diperbarui: {0}/{1} .vmx sukses (gagal={2}, inventory={3}) | Contoh: {4}" -f $renOk, $renameList.Count, $renFail, $invUpd, ($samples -join ", "), $renModeTxt)
        }
    }

    # RULE PATEN ANTI-BLACKSCREEN:
    # Bersihkan .lck/.vmss yatim & sembuhkan .vmxf XML korup WAJIB SEBELUM membuka vmware.exe (WORKSTATION SOP)!
    # DILARANG menghapus *.vmx.lck SETELAH vmware.exe membuka tab (memutus tab ownership -> semua thumbnail jadi BLACK SCREEN!).
    $testAlive = {
        param([string]$VmxPath)
        try {
            foreach ($pr0 in @(Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe' OR Name='vmware-vmx-debug.exe'" -EA SilentlyContinue)) {
                if ([string]$pr0.CommandLine -and ([string]$pr0.CommandLine).IndexOf($VmxPath, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) { return $true }
            }
        } catch {}
        return $false
    }
    $aliveBeforeClean = @(Get-Process -Name "vmware-vmx" -EA SilentlyContinue).Count
    if ($aliveBeforeClean -eq 0) {
        $guiPre = @(Get-Process -Name "vmware" -EA SilentlyContinue)
        if ($guiPre.Count -gt 0) {
            foreach ($gp in $guiPre) { try { $null = $gp.CloseMainWindow() } catch {} }
            Start-Sleep -Seconds 2
            foreach ($gp in @(Get-Process -Name "vmware", "vmware-tray" -EA SilentlyContinue)) {
                try { Stop-Process -Id $gp.Id -Force -EA SilentlyContinue } catch {}
            }
            Start-Sleep -Milliseconds 800
        }
    }
    $guiStillOpen = (@(Get-Process -Name "vmware" -EA SilentlyContinue).Count -gt 0)
    $preLocks = 0
    $healedVmxf = 0
    foreach ($vxClean in $vmxTargets) {
        if (& $testAlive $vxClean) { continue }
        try {
            $vdC = Split-Path -Parent $vxClean
            if ($vdC -and (Test-Path -LiteralPath $vdC)) {
                foreach ($lf in @(Get-ChildItem -LiteralPath $vdC -Force -EA SilentlyContinue | Where-Object { $_.Name -match '(?i)\.(lck|vmss|vmx~)$' })) {
                    if ($guiStillOpen -and $lf.Name -match '(?i)\.vmx\.lck$') { continue }
                    Remove-Item -LiteralPath $lf.FullName -Recurse -Force -EA SilentlyContinue
                    $preLocks++
                }
                foreach ($xf in @(Get-ChildItem -LiteralPath $vdC -File -Force -EA SilentlyContinue | Where-Object { $_.Extension -ieq '.vmxf' })) {
                    $xRaw = [System.IO.File]::ReadAllText($xf.FullName, [System.Text.Encoding]::UTF8)
                    $xIdx = $xRaw.IndexOf("</Foundry>", [System.StringComparison]::OrdinalIgnoreCase)
                    if ($xIdx -gt 0) {
                        $xClean = $xRaw.Substring(0, $xIdx + "</Foundry>".Length) + "`r`n"
                        if ($xRaw.Trim() -ne $xClean.Trim()) {
                            [System.IO.File]::WriteAllText($xf.FullName, $xClean, (New-Object System.Text.UTF8Encoding($false)))
                            $healedVmxf++
                        }
                    }
                }
            }
        } catch {}
    }
    if ($preLocks -gt 0 -or $healedVmxf -gt 0) {
        Write-Output "      [PRE-GUI CLEAN] Dibersihkan $preLocks lock (.lck/.vmss) & diperbaiki $healedVmxf file .vmxf korup SEBELUM buka GUI VMware."
    }

    # Phase A3: SOP Tampilan Workstation Owner v9.0 (saat 0 VM menyala -> Anti-Hang 110s Hard Timeout + Auto-Bridge Session 1!):
    # 2 Jendela (70%|30% jika 2 folder VMware 11/12+) atau 1 Jendela Full (VMware 10 / 1 folder) -> Pre-Open All Tabs -> Tutup Library -> Small Thumbnails -> Resize Edge-to-Edge!
    $sopGuiReady = $false
    $sopScriptPath = ""
    $aliveBeforeGui = @(Get-Process -Name "vmware-vmx" -EA SilentlyContinue).Count
    if ($aliveBeforeGui -eq 0) {
        $curSessId = try { (Get-Process -Id $PID).SessionId } catch { 1 }
        Write-Output "      [WORKSTATION SOP v9.0] Menata tampilan VMware (Session=$curSessId | hard timeout 110s -> 2/1 Jendela -> Pre-Open Tabs -> Tutup Library -> Small Thumbnails -> Resize) sebelum menyalakan VM..."
        $sopScriptPath = ""
        try {
            $tmpSop = Join-Path $tmpWork "OPEN_VM_V88_SOP.ps1"
            $wcSop = New-Object System.Net.WebClient
            $wcSop.Headers.Add("User-Agent", "PB-Command-Center/RestoreV16")
            try { $wcSop.DownloadFile($OpenVmV8Url, $tmpSop) } finally { $wcSop.Dispose() }
            if ((Test-Path -LiteralPath $tmpSop) -and (Get-Item -LiteralPath $tmpSop).Length -gt 20000) {
                $sopScriptPath = $tmpSop
                # Juga perbarui salinan lokal OPEN_VM_V85.ps1 agar tombol/skrip lokal ikut versi v9.0
                try { Copy-Item -LiteralPath $tmpSop -Destination (Join-Path $hostDir "OPEN_VM_V85.ps1") -Force -EA SilentlyContinue } catch {}
            }
        } catch {
            Write-Output "      [WARN] Gagal unduh TEST_OPEN_VM_V8.ps1 ($($_.Exception.Message)) -> cek salinan lokal..."
        }
        if (-not $sopScriptPath) {
            $localSop = Join-Path $hostDir "OPEN_VM_V85.ps1"
            if (Test-Path -LiteralPath $localSop) { $sopScriptPath = $localSop }
        }
        if ($sopScriptPath) {
            $sopTimeoutSec = 110
            try {
                if ($curSessId -eq 0) {
                    # HostSheetBridge sedang di Session 0 -> jalankan GUI SOP melalui Interactive Scheduled Task (Session 1) + hard timeout 110s!
                    $activeUser = ""
                    try {
                        foreach ($exp in @(Get-CimInstance Win32_Process -Filter "Name='explorer.exe'" -EA SilentlyContinue)) {
                            $own = Invoke-CimMethod -InputObject $exp -MethodName GetOwner -EA SilentlyContinue
                            if ($own -and $own.User) {
                                $activeUser = if ($own.Domain) { "$($own.Domain)\$($own.User)" } else { [string]$own.User }
                                break
                            }
                        }
                    } catch {}
                    if ($activeUser) {
                        Write-Output "      [SESSION-1 BRIDGE] HostSheetBridge di Session 0 -> meluncurkan SOP Workstation di Interactive Session 1 ($activeUser, maks ${sopTimeoutSec}s)..."
                        $sopDoneFlag = Join-Path $tmpWork "sop_done.flag"
                        $sopWrap = Join-Path $tmpWork "run_sop_s1.ps1"
                        $wrapBody = @"
& "$sopScriptPath" -SkipStartVm -NoPrompt
Set-Content -LiteralPath "$sopDoneFlag" -Value "EXIT=`$LASTEXITCODE" -Encoding UTF8 -Force
"@
                        [System.IO.File]::WriteAllText($sopWrap, $wrapBody, [System.Text.Encoding]::UTF8)
                        $tn = "PB_Restore_GuiSop_Temp"
                        try { Unregister-ScheduledTask -TaskName $tn -Confirm:$false -EA SilentlyContinue } catch {}
                        $act = New-ScheduledTaskAction -Execute "powershell.exe" -Argument "-NoProfile -NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$sopWrap`""
                        $princ = New-ScheduledTaskPrincipal -UserId $activeUser -LogonType Interactive -RunLevel Highest
                        $sett = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Minutes 3)
                        Register-ScheduledTask -TaskName $tn -Action $act -Principal $princ -Settings $sett -Force | Out-Null
                        Start-ScheduledTask -TaskName $tn
                        $swSop = [System.Diagnostics.Stopwatch]::StartNew()
                        $sopDone = $false
                        while ($swSop.Elapsed.TotalSeconds -lt $sopTimeoutSec) {
                            if (Test-Path -LiteralPath $sopDoneFlag) { $sopDone = $true; break }
                            Start-Sleep -Seconds 2
                        }
                        $swSop.Stop()
                        if ($sopDone) {
                            $flagVal = try { (Get-Content -LiteralPath $sopDoneFlag -Raw -EA SilentlyContinue).Trim() } catch { "OK" }
                            $sopGuiReady = $true
                            Write-Output "      [WORKSTATION SOP OK] Penataan GUI Workstation di Session 1 selesai dalam $([int]$swSop.Elapsed.TotalSeconds)s ($flagVal) -> siap menyalakan VM!"
                        } else {
                            Write-Output "      [WORKSTATION SOP TIMEOUT ${sopTimeoutSec}s] Session-1 task melebihi batas -> hentikan SOP & lanjut menyalakan semua VM!"
                            try { Stop-ScheduledTask -TaskName $tn -EA SilentlyContinue } catch {}
                            try {
                                foreach ($op in @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -EA SilentlyContinue)) {
                                    if ([string]$op.CommandLine -match '(?i)OPEN_VM_V88_SOP\.ps1|run_sop_s1\.ps1') {
                                        Stop-Process -Id ([int]$op.ProcessId) -Force -EA SilentlyContinue
                                    }
                                }
                            } catch {}
                        }
                        try { Unregister-ScheduledTask -TaskName $tn -Confirm:$false -EA SilentlyContinue } catch {}
                    } else {
                        Write-Output "      [SESSION-0 WARN] Tidak ada sesi desktop interaktif (explorer.exe) -> lewati GUI SOP & langsung menyalakan semua VM!"
                    }
                } else {
                    # Interactive Session 1: jalankan langsung dengan ProcessStartInfo + hard timeout 110 detik (0% risiko hang selamanya!)
                    $psiSop = New-Object System.Diagnostics.ProcessStartInfo
                    $psiSop.FileName = "powershell.exe"
                    $psiSop.Arguments = "-NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$sopScriptPath`" -SkipStartVm -NoPrompt"
                    $psiSop.UseShellExecute = $false
                    $psiSop.CreateNoWindow = $true
                    $psiSop.RedirectStandardOutput = $true
                    $psiSop.RedirectStandardError = $true
                    $swSop = [System.Diagnostics.Stopwatch]::StartNew()
                    $pSop = [System.Diagnostics.Process]::Start($psiSop)
                    $tSopOut = $pSop.StandardOutput.ReadToEndAsync()
                    $tSopErr = $pSop.StandardError.ReadToEndAsync()
                    $exSop = $pSop.WaitForExit($sopTimeoutSec * 1000)
                    $swSop.Stop()
                    if ($exSop) {
                        $sopEc = $pSop.ExitCode
                        try { $pSop.Dispose() } catch {}
                        if ($sopEc -eq 0) { $sopGuiReady = $true }
                        Write-Output "      [WORKSTATION SOP OK] Penataan GUI Workstation selesai dalam $([int]$swSop.Elapsed.TotalSeconds)s (Exit=$sopEc) -> siap menyalakan VM (tab ter-attach, thumbnail LIVE)!"
                    } else {
                        try { $pSop.Kill() } catch {}
                        try { $pSop.Dispose() } catch {}
                        Write-Output "      [WORKSTATION SOP TIMEOUT ${sopTimeoutSec}s] Penataan GUI melebihi batas -> paksa stop SOP & lanjut langsung menyalakan semua VM!"
                    }
                }
                $sopLog = Join-Path $hostDir "open_vm_v8_test.log"
                if (Test-Path -LiteralPath $sopLog) {
                    foreach ($sl in @(Get-Content -LiteralPath $sopLog -Tail 14 -EA SilentlyContinue)) {
                        if ($sl -match 'Jendela|EVALUASI|WARN|ERROR|STOP AMAN|SELESAI') { Write-Output ("        " + $sl.Trim()) }
                    }
                }
            } catch {
                Write-Output "      [WARN] Gagal menjalankan penataan SOP Workstation: $($_.Exception.Message) -> tetap lanjut menyalakan semua VM!"
            }
        } else {
            $vmwGui = Resolve-VmwareGuiExe
            if ($vmwGui) { try { Start-Process -FilePath $vmwGui | Out-Null; Start-Sleep -Seconds 3 } catch {} }
        }
    }

    # Phase B: Staged wave start (nogui pada tab yang sudah ter-attach oleh WORKSTATION SOP -> Small Thumbnails LIVE, 0% hapus .vmx.lck!)
    # Anti-Zombie v1.9: timeout 90s-120s (jangan pernah bunuh vmrun di 45s saat Wave 4 RAM 99%!) + verifikasi vmware.log baru terisi!
    $phaseBStart = Get-Date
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

    $totalWaves = [int][Math]::Ceiling($vmxTargets.Count / [double]$waveSize)
    $stOk = 0; $stFail = 0
    $failedStart = New-Object 'System.Collections.Generic.List[object]'
    for ($w = 0; $w -lt $totalWaves; $w++) {
        $startIdx = $w * $waveSize
        $endIdx = [Math]::Min($startIdx + $waveSize - 1, $vmxTargets.Count - 1)
        $wave = @($vmxTargets[$startIdx..$endIdx])
        $waveNum = $w + 1
        $waveTimeoutMs = if ($endIdx -ge 24) { 120000 } else { 90000 }
        Write-Output "      [GELOMBANG $waveNum/$totalWaves] Menyalakan $($wave.Count) VM (slot $($startIdx + 1)-$($endIdx + 1), timeout $([int]($waveTimeoutMs/1000))s anti-zombie)..."
        foreach ($vx in $wave) {
            $started = $false; $lastErr = ""
            for ($try = 1; $try -le 2; $try++) {
                if ((& $testAlive $vx) -and (& $testLogFresh $vx $phaseBStart)) { $started = $true; break }
                $attemptStart = Get-Date
                $psi = New-Object System.Diagnostics.ProcessStartInfo
                $psi.FileName = $vmrun
                $psi.Arguments = "-T ws start `"$vx`" nogui"
                $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
                $p = [System.Diagnostics.Process]::Start($psi)
                $tO = $p.StandardOutput.ReadToEndAsync(); $tE = $p.StandardError.ReadToEndAsync()
                $ex = $p.WaitForExit($waveTimeoutMs)
                if (-not $ex) { try { $p.Kill() } catch {} }
                $out = if ($ex) { try { (($tO.GetAwaiter().GetResult()) + " " + ($tE.GetAwaiter().GetResult())).Trim() } catch { "" } } else { "timeout $([int]($waveTimeoutMs/1000))s" }
                $ec = if ($ex) { $p.ExitCode } else { -99 }
                try { $p.Dispose() } catch {}
                if (($ec -eq 0 -and $out -notmatch 'Error:') -or $out -match 'already running|is powered on') { $started = $true; break }
                Start-Sleep -Milliseconds 1500
                if ((& $testAlive $vx) -and (& $testLogFresh $vx $attemptStart)) { $started = $true; break }
                # Anti-Zombie: jika vmrun di-kill timeout namun vmware-vmx.exe menggantung tanpa menulis vmware.log -> bersihkan zombie!
                if ((-not $ex) -and (& $testAlive $vx) -and (-not (& $testLogFresh $vx $attemptStart))) {
                    & $killZombieVmx $vx
                    Start-Sleep -Milliseconds 2000
                    $out = "$out (zombie vmx tanpa vmware.log dibersihkan)"
                }
                $lastErr = ($out -replace '\r?\n', ' ').Trim()
                if ($try -eq 1) { Start-Sleep -Milliseconds 4000 }
            }
            if ($started) {
                $stOk++
            } else {
                $stFail++
                $nm = [System.IO.Path]::GetFileNameWithoutExtension($vx)
                $failedStart.Add([PSCustomObject]@{ Vmx = $vx; Name = $nm; Err = $lastErr })
                Write-Output "      [WARN] Start tunda/gagal sementara: $nm ($lastErr)"
            }
            Start-Sleep -Milliseconds $(if ($stOk -ge 24) { 4000 } else { 2500 })
        }
        Write-Output "      [GELOMBANG $waveNum/$totalWaves SELESAI] Total menyala: $stOk/$($vmxTargets.Count) VM (gagal=$stFail)"
        if ($waveNum -lt $totalWaves) {
            Write-Output "      [JEDA ANTI-SSD] Menunggu ${waveDelaySec} detik sebelum Gelombang $($waveNum + 1)..."
            for ($rem = $waveDelaySec; $rem -gt 0; $rem -= 10) { Start-Sleep -Seconds ([Math]::Min(10, $rem)) }
        }
    }
    if ($failedStart.Count -gt 0) {
        $pending = @($failedStart.ToArray())
        for ($round = 1; $round -le 2 -and $pending.Count -gt 0; $round++) {
            Write-Output "      [RETRY SWEEP #$round] Menunggu 18 detik agar RAM/VMAuthd reda -> menyalakan ulang $($pending.Count) VM..."
            Start-Sleep -Seconds 18
            $stillFail = @()
            foreach ($fi in $pending) {
                if ((& $testAlive $fi.Vmx) -and (& $testLogFresh $fi.Vmx $phaseBStart)) {
                    $stOk++; $stFail = [Math]::Max(0, $stFail - 1)
                    Write-Output "      [OK RETRY] $($fi.Name) sudah menyala!"
                    continue
                }
                if ((& $testAlive $fi.Vmx) -and (-not (& $testLogFresh $fi.Vmx $phaseBStart))) {
                    & $killZombieVmx $fi.Vmx
                    Start-Sleep -Seconds 2
                }
                try {
                    $vd = Split-Path -Parent $fi.Vmx
                    $guiAliveR = (@(Get-Process -Name "vmware" -EA SilentlyContinue).Count -gt 0)
                    if ($vd -and (Test-Path -LiteralPath $vd)) {
                        foreach ($lf in @(Get-ChildItem -LiteralPath $vd -Force -EA SilentlyContinue | Where-Object { $_.Name -match '(?i)\.(lck|vmss|vmx~)$' })) {
                            # JANGAN hapus *.vmx.lck saat vmware.exe terbuka (merusak tab ownership -> thumbnail gelap / exclusive lock!)
                            if ($guiAliveR -and $lf.Name -match '(?i)\.vmx\.lck$') { continue }
                            Remove-Item -LiteralPath $lf.FullName -Recurse -Force -EA SilentlyContinue
                        }
                    }
                } catch {}
                $attemptStart = Get-Date
                $psi = New-Object System.Diagnostics.ProcessStartInfo
                $psi.FileName = $vmrun
                $psi.Arguments = "-T ws start `"$($fi.Vmx)`" nogui"
                $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
                $p = [System.Diagnostics.Process]::Start($psi)
                $tO = $p.StandardOutput.ReadToEndAsync(); $tE = $p.StandardError.ReadToEndAsync()
                $ex = $p.WaitForExit(120000)
                if (-not $ex) { try { $p.Kill() } catch {} }
                $out = if ($ex) { try { (($tO.GetAwaiter().GetResult()) + " " + ($tE.GetAwaiter().GetResult())).Trim() } catch { "" } } else { "timeout 120s" }
                $ec = if ($ex) { $p.ExitCode } else { -99 }
                try { $p.Dispose() } catch {}
                if (($ec -eq 0 -and $out -notmatch 'Error:') -or $out -match 'already running|is powered on' -or ((& $testAlive $fi.Vmx) -and (& $testLogFresh $fi.Vmx $attemptStart))) {
                    $stOk++; $stFail = [Math]::Max(0, $stFail - 1)
                    Write-Output "      [OK RETRY] $($fi.Name) berhasil menyala ($stOk/$($vmxTargets.Count) VM)!"
                } else {
                    if ((-not $ex) -and (& $testAlive $fi.Vmx) -and (-not (& $testLogFresh $fi.Vmx $attemptStart))) { & $killZombieVmx $fi.Vmx }
                    $errClean = ($out -replace '\r?\n', ' ').Trim()
                    $stillFail += [PSCustomObject]@{ Vmx = $fi.Vmx; Name = $fi.Name; Err = $errClean }
                    Write-Output "      [WARN RETRY #$round] $($fi.Name) masih gagal: $errClean"
                }
                Start-Sleep -Seconds 5
            }
            $pending = $stillFail
        }
    }

    # Post-Start Verification Sweep (25s + cek vmware.log baru terisi -> tangkap VM zombie VMHS KeyLocator yang mati 60s kemudian!)
    for ($vRound = 1; $vRound -le 2; $vRound++) {
        $waitSec = if ($vRound -eq 1) { 25 } else { 20 }
        Write-Output "      [POST-VERIFY #$vRound] Menunggu ${waitSec}s untuk verifikasi semua $($vmxTargets.Count) VM bertahan hidup + vmware.log aktif..."
        Start-Sleep -Seconds $waitSec
        $dropped = @($vmxTargets | Where-Object { (-not (& $testAlive $_)) -or (-not (& $testLogFresh $_ $phaseBStart)) })
        if ($dropped.Count -eq 0) {
            Write-Output "      [POST-VERIFY #$vRound OK] 100% ($($vmxTargets.Count)/$($vmxTargets.Count)) VM terverifikasi boot nyata & bertahan hidup!"
            break
        }
        $dropNames = ($dropped | ForEach-Object { [System.IO.Path]::GetFileNameWithoutExtension($_) }) -join ", "
        Write-Output "      [POST-VERIFY #$vRound] Terdeteksi $($dropped.Count) VM mati/zombie belum boot ($dropNames) -> bersihkan & nyalakan ulang..."
        foreach ($dv in $dropped) {
            if ((& $testAlive $dv) -and (& $testLogFresh $dv $phaseBStart)) { continue }
            if ((& $testAlive $dv) -and (-not (& $testLogFresh $dv $phaseBStart))) {
                & $killZombieVmx $dv
                Start-Sleep -Seconds 2
            }
            $dnm = [System.IO.Path]::GetFileNameWithoutExtension($dv)
            try {
                $vd = Split-Path -Parent $dv
                $guiAliveV = (@(Get-Process -Name "vmware" -EA SilentlyContinue).Count -gt 0)
                if ($vd -and (Test-Path -LiteralPath $vd)) {
                    foreach ($lf in @(Get-ChildItem -LiteralPath $vd -Force -EA SilentlyContinue | Where-Object { $_.Name -match '(?i)\.(lck|vmss|vmx~)$' })) {
                        # JANGAN hapus *.vmx.lck saat vmware.exe terbuka (merusak tab ownership -> thumbnail gelap / exclusive lock!)
                        if ($guiAliveV -and $lf.Name -match '(?i)\.vmx\.lck$') { continue }
                        Remove-Item -LiteralPath $lf.FullName -Recurse -Force -EA SilentlyContinue
                    }
                }
            } catch {}
            $attemptStart = Get-Date
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = $vmrun
            $psi.Arguments = "-T ws start `"$dv`" nogui"
            $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
            $p = [System.Diagnostics.Process]::Start($psi)
            $tO = $p.StandardOutput.ReadToEndAsync(); $tE = $p.StandardError.ReadToEndAsync()
            $ex = $p.WaitForExit(120000)
            if (-not $ex) { try { $p.Kill() } catch {} }
            $out = if ($ex) { try { (($tO.GetAwaiter().GetResult()) + " " + ($tE.GetAwaiter().GetResult())).Trim() } catch { "" } } else { "timeout 120s" }
            $ec = if ($ex) { $p.ExitCode } else { -99 }
            try { $p.Dispose() } catch {}
            if (($ec -eq 0 -and $out -notmatch 'Error:') -or $out -match 'already running|is powered on' -or ((& $testAlive $dv) -and (& $testLogFresh $dv $attemptStart))) {
                Write-Output "      [POST-VERIFY OK] $dnm berhasil dinyalakan ulang!"
            } else {
                if ((-not $ex) -and (& $testAlive $dv) -and (-not (& $testLogFresh $dv $attemptStart))) { & $killZombieVmx $dv }
                $errClean = ($out -replace '\r?\n', ' ').Trim()
                Write-Output "      [POST-VERIFY WARN #$vRound] $dnm gagal: $errClean"
            }
            Start-Sleep -Seconds 5
        }
    }

    # Phase C — 1 ATURAN PATEN TUNGGAL GUI WAJIB MUNCUL LIVE (Verifikasi live vmware.exe + .vmx.lck PID ownership -> auto-heal black screen / detached 0 VM restart!):
    try {
        $rpUrl = "https://raw.githubusercontent.com/densus23m-tech/neodygi/c86c782e24591cf86c3d4dfef42a2339da73d81e/locked-v404/ENFORCE_GUI_LIVE_RULE_PATEN.ps1"
        $rpFile = Join-Path $tmpWork "ENFORCE_GUI_LIVE_RULE_PATEN.ps1"
        $wcRp = New-Object System.Net.WebClient
        $wcRp.Headers.Add("User-Agent", "PB-Command-Center/RestoreRulePaten")
        try { $wcRp.DownloadFile($rpUrl, $rpFile) } finally { $wcRp.Dispose() }
        if (Test-Path -LiteralPath $rpFile) {
            $forceFv = if (-not $sopGuiReady) { 1 } else { 0 }
            & powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $rpFile -Phase PostStart -ForceFixView $forceFv -TimeoutSec 240
        }
    } catch {
        Write-Output "      [RULE PATEN GUI WARN] Fallback cek GUI: $($_.Exception.Message)"
    }
} else {
    Write-Output "[5/5] Restart VM dilewati (sesuai pilihan — rename displayName butuh VM mati/restart agar tidak ditimpa balik oleh VMware)."
}

try { if ([System.IO.Directory]::Exists($tmpWork)) { [System.IO.Directory]::Delete($tmpWork, $true) } } catch {}
Clear-RestoreLockAndStaleCb

Write-Output "======================================================================"
Write-Output "  [RESTORE SELESAI!] Direct=$directOk | BatchFallback=$batchFallback | Fail=$($failVms.Count) / $($restorePairs.Count) VM"
Write-Output "======================================================================"
exit 0
