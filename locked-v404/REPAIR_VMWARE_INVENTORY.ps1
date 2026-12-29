<#
.SYNOPSIS
    REPAIR_VMWARE_INVENTORY.ps1 v1.0 — Pulihkan & Rapikan VMware Workstation Library (inventory.vmls) + Golden Backup
    - 100% bebas UTF-8 BOM (pure windows-1252), 0 duplikat .vmx, 0 entry invalid, 0 VM tercecer di root!
    - Mode -RestoreFromGolden : pulihkan dari Host\inventory_golden.vmls (jika ada & sehat)
    - Mode Auto-Rebuild (default) : scan semua .vmx aktif (punya uuid.bios valid, slot 1..MaxVms) lalu susun rapi
      ke Folder 1 (default 'VM 1', 27 VM) & Folder 2 (default 'VM 2', 9 VM).
    - Mode -FixViewOnly : 0 VM restart! Tutup GUI vmware.exe saja -> bersihkan dead GUI lock (*.vmx.lck) ->
      tulis inventory.vmls bersih -> simpan inventory_golden.vmls -> buka ulang 2 jendela VMware (Small Thumbnails).
    - Mode -StartVms : tulis inventory.vmls bersih + simpan inventory_golden.vmls -> jalankan OPEN_VM_V85.ps1 untuk
      menyalakan semua VM secara bertahap (Anti-SSD, 2 jendela Small Thumbnails, nogui).
#>
param(
    [string]$Folder1Name = "VM 1",
    [int]$Folder1Count = 27,
    [string]$Folder2Name = "VM 2",
    [int]$MaxVms = 36,
    [switch]$RestoreFromGolden,
    [switch]$FixViewOnly,
    [switch]$StartVms,
    [switch]$TopUpMissingOnly,
    [string]$ReattachSlots = "",
    [switch]$DryRun
)

$ErrorActionPreference = "Continue"
function Log([string]$m) { [Console]::WriteLine("[" + (Get-Date -Format "HH:mm:ss") + "] " + $m) }

$docsDir   = [Environment]::GetFolderPath("MyDocuments")
$appData   = [Environment]::GetFolderPath("ApplicationData")
$hostDir   = Join-Path $docsDir "VMwareBot\Host"
$vmwAppDir = Join-Path $appData "VMware"
$invPath   = Join-Path $vmwAppDir "inventory.vmls"
$prefPath  = Join-Path $vmwAppDir "preferences.ini"
$goldenInv = Join-Path $hostDir "inventory_golden.vmls"
$goldenMeta = Join-Path $hostDir "inventory_golden.json"
$ansiEnc   = [System.Text.Encoding]::GetEncoding(1252)

function New-VmwareFolderUuid {
    $rng = New-Object System.Security.Cryptography.RNGCryptoServiceProvider
    $b = New-Object byte[] 16
    $rng.GetBytes($b)
    $rng.Dispose()
    $b[0] = 0x52
    $p1 = (($b[0..7]  | ForEach-Object { "{0:x2}" -f $_ }) -join " ")
    $p2 = (($b[8..15] | ForEach-Object { "{0:x2}" -f $_ }) -join " ")
    return "folder:$p1-$p2"
}

function Get-GuestIndexLabel([string]$guestOs) {
    $g = [string]$guestOs
    if ($g -match '(?i)windows10|windows9') { return "windows 10" }
    if ($g -match '(?i)windows8') { return "windows 8" }
    if ($g -match '(?i)winxp') { return "windows xp" }
    return "windows 7"
}

function Get-VmSlotNumber([string]$displayName, [string]$vmxBaseName, [string]$dirName) {
    # Prioritas 1: displayName seperti "VM 1 DYGIXNEO_3569", "VMP 9 TB", "VM 31"
    if ($displayName -match '(?i)\bVMP?\s*(\d{1,2})\b') {
        $n = [int]$Matches[1]
        if ($n -ge 1) { return $n }
    }
    # Prioritas 2: nama file .vmx atau folder (penting untuk "VM TB DYGIXNEO_5021" di folder "VM 9")
    foreach ($cand in @($vmxBaseName, $dirName)) {
        if ($cand -match '(?i)^VMP?\s*(\d{1,2})(?:\b|_)') {
            $n = [int]$Matches[1]
            if ($n -ge 1) { return $n }
        }
    }
    return 0
}

function Test-IsDeadGuiLckFile([string]$filePath) {
    $txt = [string](Get-Content -LiteralPath $filePath -Raw -EA SilentlyContinue)
    if ([string]::IsNullOrWhiteSpace($txt)) { return $false }
    if ($txt -match 'vmware-vmx\.exe') { return $false }
    $ms = [regex]::Matches($txt, '\b(\d+)-\d+\(vmware\.exe\)', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
    if ($ms.Count -eq 0) { return $false }
    foreach ($m in $ms) {
        $ownerPid = [int]$m.Groups[1].Value
        $alive = Get-Process -Id $ownerPid -EA SilentlyContinue
        if ($alive -and $alive.ProcessName -eq 'vmware') { return $false }
    }
    return $true
}

function Clear-DeadVmwareGuiLock([string]$vmxLckDir) {
    if (-not $vmxLckDir -or -not (Test-Path -LiteralPath $vmxLckDir)) { return "none" }
    if ($vmxLckDir -notmatch '\.vmx\.lck$') { return "skipped" }
    $lckFiles = @(Get-ChildItem -LiteralPath $vmxLckDir -File -EA SilentlyContinue)
    if ($lckFiles.Count -eq 0) {
        try { Remove-Item -LiteralPath $vmxLckDir -Recurse -Force -EA Stop; return "cleaned_dir" } catch { return "skipped" }
    }
    $dead = @(); $live = 0
    foreach ($lf in $lckFiles) {
        if (Test-IsDeadGuiLckFile $lf.FullName) { $dead += $lf } else { $live++ }
    }
    if ($dead.Count -eq $lckFiles.Count -and $live -eq 0) {
        try { Remove-Item -LiteralPath $vmxLckDir -Recurse -Force -EA Stop; return "cleaned_dir" } catch { return "skipped" }
    }
    if ($dead.Count -gt 0) {
        $ok = $false
        foreach ($df in $dead) { try { Remove-Item -LiteralPath $df.FullName -Force -EA Stop; $ok = $true } catch {} }
        if ($ok) { return "cleaned_files" }
    }
    return "skipped"
}

function Read-InventorySummary([string]$path) {
    if (-not (Test-Path -LiteralPath $path)) { return $null }
    $bytes = [System.IO.File]::ReadAllBytes($path)
    $hasBom = ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF)
    $entries = @{}
    foreach ($raw in [System.IO.File]::ReadAllLines($path, $ansiEnc)) {
        if ($raw -match '^(vmlist\d+)\.([A-Za-z0-9_]+)\s*=\s*"(.*)"\s*$') {
            $id = $Matches[1]; $k = $Matches[2]; $v = $Matches[3]
            if (-not $entries.ContainsKey($id)) { $entries[$id] = @{} }
            $entries[$id][$k] = $v
        }
    }
    $folders = @{}; $folderUuids = @{}
    foreach ($id in $entries.Keys) {
        $p = $entries[$id]
        if ($p["Type"] -eq "2" -or [string]$p["config"] -match '^folder' -or [string]$p["UUID"] -match '^folder:') {
            if ($p["ItemID"]) { $folders[[string]$p["ItemID"]] = [string]$p["DisplayName"] }
            if ($p["DisplayName"] -and $p["UUID"] -match '^folder:') { $folderUuids[[string]$p["DisplayName"]] = [string]$p["UUID"] }
        }
    }
    $byFolder = @{}; $rootCnt = 0; $invalidCnt = 0; $inFldCnt = 0
    foreach ($id in $entries.Keys) {
        $p = $entries[$id]
        if ($p["Type"] -eq "2" -or [string]$p["config"] -match '^folder' -or [string]$p["UUID"] -match '^folder:') { continue }
        $cfg = [string]$p["config"]; $pid2 = [string]$p["ParentID"]
        if ([string]::IsNullOrWhiteSpace($cfg)) { $invalidCnt++; continue }
        if ($pid2 -and $folders.ContainsKey($pid2)) {
            $inFldCnt++
            $fn = $folders[$pid2]
            if (-not $byFolder.ContainsKey($fn)) { $byFolder[$fn] = 0 }
            $byFolder[$fn]++
        } else { $rootCnt++ }
    }
    return [PSCustomObject]@{
        Size = $bytes.Length; HasBom = $hasBom; Folders = $folders; FolderUuids = $folderUuids;
        ByFolder = $byFolder; InFolderVMs = $inFldCnt; RootVMs = $rootCnt; Invalid = $invalidCnt
    }
}

Log "=========================================================================="
Log "  REPAIR_VMWARE_INVENTORY v1.0 ($env:COMPUTERNAME)"
Log "  Target: '$Folder1Name' ($Folder1Count VM) + '$Folder2Name' (sisa s/d $MaxVms VM)"
Log "  Mode  : RestoreFromGolden=$RestoreFromGolden | FixViewOnly=$FixViewOnly | StartVms=$StartVms | DryRun=$DryRun"
Log "=========================================================================="

# 1. Inspect running VMs (NEVER kill running vmware-vmx.exe in FixViewOnly mode!)
$runningVmxSet = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
foreach ($p in @(Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe'" -EA SilentlyContinue)) {
    $cl = [string]$p.CommandLine
    $m = [regex]::Match($cl, '"([^"]+\.vmx)"', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
    if (-not $m.Success) { $m = [regex]::Match($cl, '([A-Za-z]:\\[^\s"]+\.vmx)', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase) }
    if ($m.Success) {
        try { $null = $runningVmxSet.Add([System.IO.Path]::GetFullPath($m.Groups[1].Value)) } catch {}
    }
}
$vmxBefore = $runningVmxSet.Count
Log "[1/6] VM menyala saat ini: $vmxBefore proses vmware-vmx.exe"

$oldSum = Read-InventorySummary $invPath
if ($oldSum) {
    $oldF = (($oldSum.ByFolder.Keys | Sort-Object) | ForEach-Object { "'$_'=$($oldSum.ByFolder[$_])" }) -join ", "
    Log "      Inventory SEBELUM: Size=$($oldSum.Size)B | BOM=$($oldSum.HasBom) | Folders=[$oldF] | InFolder=$($oldSum.InFolderVMs) | Root=$($oldSum.RootVMs) | Invalid=$($oldSum.Invalid)"
}

# MODE BEDAH -ReattachSlots "9,18,27,36":
# Pulihkan VM yang thumbnailnya gelap/abu-abu ("Failed to get exclusive lock") TANPA menyentuh VM JOB lain!
# Alur 100% aman:
#   1) Soft-stop KHUSUS slot VM yang detached (0% sentuh VM sehat lain!)
#   2) Tutup GUI vmware.exe -> bersihkan dead GUI lock (0% sentuh lock VM sehat!) + lock sisa slot yg mati
#   3) Reset preferences.ini -> OPEN_VM_V85.ps1 -FixViewOnly (attach ulang VM hidup + buka tab baru bersih untuk slot mati)
#   4) Start KHUSUS slot mati via vmrun start nogui (120s, TANPA hapus .lck!) -> thumbnail 100% LIVE & 0% exclusive lock!
if (-not [string]::IsNullOrWhiteSpace($ReattachSlots)) {
    $vmrun = @(
        "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe",
        "C:\Program Files\VMware\VMware Workstation\vmrun.exe"
    ) | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
    if (-not $vmrun) { Log "[ERROR] vmrun.exe tidak ditemukan!"; exit 1 }

    $wantSlots = New-Object 'System.Collections.Generic.HashSet[int]'
    foreach ($tok in ($ReattachSlots -split '[,;\s]+')) {
        $n = 0
        if ([int]::TryParse($tok.Trim(), [ref]$n) -and $n -gt 0) { $null = $wantSlots.Add($n) }
    }
    if ($wantSlots.Count -eq 0) { Log "[ERROR] -ReattachSlots kosong/tidak valid!"; exit 1 }

    # Petakan semua VM dari inventory.vmls berdasarkan nomor slot (file/dir/displayName)
    $slotToVmx = @{}
    if (Test-Path -LiteralPath $invPath) {
        $rawI = [System.IO.File]::ReadAllText($invPath, $ansiEnc)
        $ent = @{}
        foreach ($ln in ($rawI -split "`r?`n")) {
            if ($ln -match '^(vmlist\d+)\.([A-Za-z0-9_]+)\s*=\s*"(.*)"\s*$') {
                if (-not $ent.ContainsKey($Matches[1])) { $ent[$Matches[1]] = @{} }
                $ent[$Matches[1]][$Matches[2]] = $Matches[3]
            }
        }
        foreach ($p in $ent.Values) {
            $cp = [string]$p["config"]
            if ($cp -and $cp -like "*.vmx" -and (Test-Path -LiteralPath $cp)) {
                $fp = [System.IO.Path]::GetFullPath($cp)
                $bn = [System.IO.Path]::GetFileNameWithoutExtension($fp)
                $dn = Split-Path -Leaf (Split-Path -Parent $fp)
                $disp = [string]$p["DisplayName"]
                $sl = Get-VmSlotNumber -displayName $disp -vmxBaseName $bn -dirName $dn
                if ($sl -gt 0 -and (-not $slotToVmx.ContainsKey($sl))) { $slotToVmx[$sl] = $fp }
            }
        }
    }

    $targetVmxList = @()
    foreach ($s in ($wantSlots | Sort-Object)) {
        if ($slotToVmx.ContainsKey($s)) { $targetVmxList += [PSCustomObject]@{ Slot = $s; Path = $slotToVmx[$s] } }
        else { Log "[WARN] Slot $s tidak ditemukan di inventory.vmls!" }
    }
    if ($targetVmxList.Count -eq 0) { Log "[ERROR] Tidak ada VM cocok untuk -ReattachSlots $ReattachSlots"; exit 1 }

    Log "=========================================================================="
    Log ("  REATTACH DETACHED VMS v1.2 | Target=$($targetVmxList.Count) VM ($ReattachSlots) | Hidup Awal=$vmxBefore")
    Log "=========================================================================="

    # 1) Soft-stop KHUSUS VM detached yang sedang berjalan
    $toStop = @($targetVmxList | Where-Object { $runningVmxSet.Contains($_.Path) })
    if ($toStop.Count -gt 0) {
        Log "[1/4] Soft-stop KHUSUS $($toStop.Count) VM detached (0% menyentuh $($vmxBefore - $toStop.Count) VM sehat lain)..."
        $sProcs = @()
        foreach ($tv in $toStop) {
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = $vmrun
            $psi.Arguments = "-T ws stop `"$($tv.Path)`" soft"
            $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
            $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
            $pr = [System.Diagnostics.Process]::Start($psi)
            $sProcs += [PSCustomObject]@{ Tv = $tv; Proc = $pr }
        }
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        while ($sw.ElapsedMilliseconds -lt 32000) {
            if (-not ($sProcs | Where-Object { -not $_.Proc.HasExited })) { break }
            Start-Sleep -Milliseconds 500
        }
        foreach ($sp in $sProcs) {
            if (-not $sp.Proc.HasExited) {
                try { $sp.Proc.Kill() } catch {}
                Log "      [WARN] Soft-stop slot $($sp.Tv.Slot) lambat -> hard stop..."
                $psiH = New-Object System.Diagnostics.ProcessStartInfo
                $psiH.FileName = $vmrun; $psiH.Arguments = "-T ws stop `"$($sp.Tv.Path)`" hard"
                $psiH.UseShellExecute = $false; $psiH.CreateNoWindow = $true
                $ph = [System.Diagnostics.Process]::Start($psiH); $null = $ph.WaitForExit(15000); $ph.Dispose()
            }
            try { $sp.Proc.Dispose() } catch {}
        }
        Start-Sleep -Seconds 3
    }

    # 2) Tutup GUI vmware.exe saja (0% mematikan VM sehat!) + bersihkan dead GUI lock & lock sisa slot mati
    $aliveNow = @(Get-Process -Name "vmware-vmx" -EA SilentlyContinue).Count
    Log "[2/4] Menutup GUI vmware.exe saja (VM sehat tetap hidup=$aliveNow) & membersihkan lock yatim..."
    Get-Process -Name "vmware", "vmware-tray" -EA SilentlyContinue | Stop-Process -Force -EA SilentlyContinue
    Start-Sleep -Seconds 2

    # Refresh daftar running pasca stop
    $stillRunSet = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($p in @(Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe' OR Name='vmware-vmx-debug.exe'" -EA SilentlyContinue)) {
        $m = [regex]::Match([string]$p.CommandLine, '"?([A-Za-z]:\\[^"\r\n]+?\.vmx)"?', 'IgnoreCase')
        if ($m.Success) { try { $null = $stillRunSet.Add([System.IO.Path]::GetFullPath($m.Groups[1].Value)) } catch {} }
    }
    $cleanedGui = 0
    foreach ($rv in $stillRunSet) {
        $rc = Clear-DeadVmwareGuiLock "$rv.lck"
        if ($rc -eq "cleaned_dir" -or $rc -eq "cleaned_files") { $cleanedGui++ }
    }
    foreach ($tv in $targetVmxList) {
        if (-not $stillRunSet.Contains($tv.Path)) {
            $vd = Split-Path -Parent $tv.Path
            foreach ($lf in @(Get-ChildItem -LiteralPath $vd -Force -EA SilentlyContinue | Where-Object { $_.Name -match '(?i)\.(lck|vmss)$' })) {
                try { Remove-Item -LiteralPath $lf.FullName -Recurse -Force -EA SilentlyContinue } catch {}
            }
        }
    }
    Log "      VM sehat tetap hidup=$($stillRunSet.Count) | Dead GUI locks dibersihkan=$cleanedGui"

    # Reset preferences.ini agar tidak memulihkan state error/popup tab lama
    try {
        $kept = New-Object 'System.Collections.Generic.List[string]'
        if (Test-Path -LiteralPath $prefPath) {
            foreach ($raw in [System.IO.File]::ReadAllLines($prefPath, $ansiEnc)) {
                $t = $raw.Trim()
                if ($t -match '^(pref\.ws\.session\.|pref\.ws\.openedObj|pref\.openedObj|pref\.autoFit\s*=)') { continue }
                $kept.Add($raw)
            }
        } else { $kept.Add('.encoding = "windows-1252"') }
        $kept.Add('pref.autoFit = "FALSE"')
        $kept.Add('pref.ws.session.window.count = "1"')
        $kept.Add('pref.ws.session.window0.tab.count = "0"')
        $kept.Add('pref.ws.session.window0.sidebar = "TRUE"')
        $kept.Add('pref.ws.session.window0.sidebar.width = "220"')
        $kept.Add('pref.ws.session.window0.statusBar = "TRUE"')
        $kept.Add('pref.ws.session.window0.tabs = "TRUE"')
        $kept.Add('pref.ws.session.window0.thumbnailBar = "FALSE"')
        $tmpP = "$prefPath.new_tmp"
        [System.IO.File]::WriteAllLines($tmpP, $kept.ToArray(), $ansiEnc)
        [System.IO.File]::Copy($tmpP, $prefPath, $true)
        [System.IO.File]::Delete($tmpP)
    } catch {}

    # 3) Buka ulang 2 jendela VMware + semua tab + Small Thumbnails (sebelum start 4 VM TB agar 100% ter-attach!)
    $openVmScript = Join-Path $hostDir "OPEN_VM_V85.ps1"
    if (Test-Path -LiteralPath $openVmScript) {
        Log "[3/4] Menjalankan OPEN_VM_V85.ps1 -FixViewOnly (attach ulang VM sehat + pre-open tab bersih untuk $($targetVmxList.Count) VM TB)..."
        & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $openVmScript -FixViewOnly -NoPrompt
        Log "      OPEN_VM_V85.ps1 -FixViewOnly selesai (Exit=$LASTEXITCODE)."
    }
    Start-Sleep -Seconds 3

    # 4) Start KHUSUS VM TB dengan nogui (120s timeout, TANPA sentuh/hapus .lck milik vmware.exe!)
    Log "[4/4] Menyalakan $($targetVmxList.Count) VM TB yang sudah ter-attach tab-nya (nogui, 120s timeout, 0% hapus .lck)..."
    foreach ($tv in $targetVmxList) {
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $vmrun
        $psi.Arguments = "-T ws start `"$($tv.Path)`" nogui"
        $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
        $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
        $pr = [System.Diagnostics.Process]::Start($psi)
        $tO = $pr.StandardOutput.ReadToEndAsync(); $tE = $pr.StandardError.ReadToEndAsync()
        $doneP = $pr.WaitForExit(120000)
        if (-not $doneP) { try { $pr.Kill() } catch {} }
        $outTxt = if ($doneP) { (($tO.GetAwaiter().GetResult()) + " " + ($tE.GetAwaiter().GetResult())).Trim() } else { "TIMEOUT_120s" }
        $ecVal = if ($doneP) { $pr.ExitCode } else { -99 }
        Log "      [START ATTACHED] Slot $($tv.Slot) -> Exit=$ecVal $outTxt"
        try { $pr.Dispose() } catch {}
        Start-Sleep -Seconds 5
    }

    Start-Sleep -Seconds 8
    $finalVmxCnt = @(Get-Process -Name "vmware-vmx" -EA SilentlyContinue).Count
    $finalGuiCnt = @(Get-Process -Name "vmware" -EA SilentlyContinue).Count
    Log "=========================================================================="
    Log ("  [REATTACH SELESAI] vmware-vmx.exe=$finalVmxCnt | vmware.exe=$finalGuiCnt (0% restart VM sehat!)")
    Log "=========================================================================="
    exit 0
}

# MODE CEPAT -TopUpMissingOnly: 0% sentuh GUI / VM hidup! Hanya nyalakan VM dalam folder inventory.vmls yang mati (nogui)!
# PENTING (v1.2): JANGAN PERNAH hapus *.vmx.lck saat vmware.exe sedang berjalan (merusak tab ownership -> layar gelap/exclusive lock!).
if ($TopUpMissingOnly) {
    $vmrun = @(
        "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe",
        "C:\Program Files\VMware\VMware Workstation\vmrun.exe"
    ) | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
    if (-not $vmrun) { Log "[ERROR] vmrun.exe tidak ditemukan!"; exit 1 }
    $targets = New-Object 'System.Collections.Generic.List[object]'
    $seenT = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    if (Test-Path -LiteralPath $invPath) {
        $rawI = [System.IO.File]::ReadAllText($invPath, $ansiEnc)
        $ent = @{}
        foreach ($ln in ($rawI -split "`r?`n")) {
            if ($ln -match '^(vmlist\d+)\.([A-Za-z0-9_]+)\s*=\s*"(.*)"\s*$') {
                if (-not $ent.ContainsKey($Matches[1])) { $ent[$Matches[1]] = @{} }
                $ent[$Matches[1]][$Matches[2]] = $Matches[3]
            }
        }
        $fMap = @{}
        foreach ($p in $ent.Values) {
            if (($p["Type"] -eq "2" -or [string]$p["config"] -like "folder*") -and $p["ItemID"] -and $p["DisplayName"]) {
                $fMap[[string]$p["ItemID"]] = [string]$p["DisplayName"]
            }
        }
        foreach ($p in $ent.Values) {
            $cp = [string]$p["config"]
            $pid2 = [string]$p["ParentID"]
            if ($cp -and $cp -like "*.vmx" -and (Test-Path -LiteralPath $cp)) {
                if ($fMap.Count -gt 0 -and (-not $fMap.ContainsKey($pid2))) { continue }
                $fp = [System.IO.Path]::GetFullPath($cp)
                if ($seenT.Add($fp)) {
                    $dn = if ($p["DisplayName"]) { [string]$p["DisplayName"] } else { [System.IO.Path]::GetFileNameWithoutExtension($fp) }
                    $targets.Add([PSCustomObject]@{ Path = $fp; Name = $dn })
                }
            }
        }
    }
    $missing = @($targets | Where-Object { -not $runningVmxSet.Contains($_.Path) })
    Log ("[TOP-UP] Target Library=$($targets.Count) | Hidup=$($runningVmxSet.Count) | Mati=$($missing.Count)")
    foreach ($m in $missing) {
        Log ("  -> Menyalakan VM mati: $($m.Name) ($($m.Path)) [nogui]...")
        $vd = Split-Path -Parent $m.Path
        $guiAlive = (@(Get-Process -Name "vmware" -EA SilentlyContinue).Count -gt 0)
        foreach ($lf in @(Get-ChildItem -LiteralPath $vd -Force -EA SilentlyContinue | Where-Object { $_.Name -match '(?i)\.(lck|vmss)$' })) {
            # JANGAN PERNAH hapus *.vmx.lck milik vmware.exe yang masih berjalan -> memicu "Failed to get exclusive lock" & thumbnail gelap!
            if ($guiAlive -and $lf.Name -match '(?i)\.vmx\.lck$') {
                $null = Clear-DeadVmwareGuiLock $lf.FullName
                continue
            }
            try { Remove-Item -LiteralPath $lf.FullName -Recurse -Force -EA SilentlyContinue } catch {}
        }
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $vmrun
        $psi.Arguments = "-T ws start `"$($m.Path)`" nogui"
        $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
        $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
        $pr = [System.Diagnostics.Process]::Start($psi)
        $tO = $pr.StandardOutput.ReadToEndAsync(); $tE = $pr.StandardError.ReadToEndAsync()
        $doneP = $pr.WaitForExit(120000)
        if (-not $doneP) { try { $pr.Kill() } catch {} }
        $outTxt = if ($doneP) { (($tO.GetAwaiter().GetResult()) + " " + ($tE.GetAwaiter().GetResult())).Trim() } else { "TIMEOUT_120s" }
        $ecVal = if ($doneP) { $pr.ExitCode } else { -99 }
        Log ("     Exit=$ecVal Out=$outTxt")
        try { $pr.Dispose() } catch {}
        Start-Sleep -Seconds 6
    }
    Start-Sleep -Seconds 10
    $afterCnt = @(Get-Process -Name "vmware-vmx" -EA SilentlyContinue).Count
    $guiCnt = @(Get-Process -Name "vmware" -EA SilentlyContinue).Count
    Log ("[TOP-UP SELESAI] vmware-vmx.exe=$afterCnt/$($targets.Count) | vmware.exe=$guiCnt")
    exit 0
}

# 2. Build target inventory content (either from Golden Backup or Clean Auto-Rebuild from disk .vmx!)
$newInvText = ""
$f1List = @()
$f2List = @()

if ($RestoreFromGolden -and (Test-Path -LiteralPath $goldenInv)) {
    $gSum = Read-InventorySummary $goldenInv
    if ($gSum -and $gSum.InFolderVMs -gt 0 -and -not $gSum.HasBom) {
        Log "[2/6] Memuat Golden Backup valid dari $goldenInv (InFolder=$($gSum.InFolderVMs) VM)..."
        $newInvText = [System.IO.File]::ReadAllText($goldenInv, $ansiEnc)
    } else {
        Log "[2/6] Golden Backup tidak valid/kosong -> lanjut Auto-Rebuild dari disk .vmx!"
    }
}

if ([string]::IsNullOrEmpty($newInvText)) {
    Log "[2/6] Scanning file .vmx aktif di disk (slot 1..$MaxVms)..."
    $roots = @(
        (Join-Path $docsDir "Virtual Machines"),
        (Join-Path $docsDir "Virtual Machine"),
        "D:\Virtual Machines",
        "D:\Virtual Machine"
    ) | Where-Object { Test-Path -LiteralPath $_ }

    $bySlot = @{}
    foreach ($r in $roots) {
        foreach ($f in @(Get-ChildItem -LiteralPath $r -Filter "*.vmx" -File -Recurse -Depth 2 -EA SilentlyContinue)) {
            if ($f.Extension -ine ".vmx") { continue }
            $full = [System.IO.Path]::GetFullPath($f.FullName)
            $base = [System.IO.Path]::GetFileNameWithoutExtension($full)
            $dirNm = Split-Path -Leaf (Split-Path -Parent $full)
            $disp = ""; $uuid = ""; $guest = "windows7"
            try {
                foreach ($ln in [System.IO.File]::ReadAllLines($full, $ansiEnc)) {
                    if ($ln -match '^\s*displayName\s*=\s*"([^"]*)"') { $disp = $Matches[1].Trim() }
                    elseif ($ln -match '^\s*uuid\.bios\s*=\s*"([^"]*)"') { $uuid = $Matches[1].Trim() }
                    elseif ($ln -match '^\s*guestOS\s*=\s*"([^"]*)"') { $guest = $Matches[1].Trim() }
                }
            } catch {}
            if ([string]::IsNullOrWhiteSpace($disp)) { $disp = $base }

            # Skip master/template VM (mis. "00", "master", "template") dan clone cadangan belum pernah boot (UUID kosong)
            if ($disp -match '^(?i)(0+|master|template|base|cadangan|backup)$') { continue }
            if ([string]::IsNullOrWhiteSpace($uuid) -and -not $runningVmxSet.Contains($full)) { continue }

            $slot = Get-VmSlotNumber $disp $base $dirNm
            if ($slot -lt 1 -or $slot -gt $MaxVms) { continue }

            $isRun = $runningVmxSet.Contains($full)
            $score = $(if ($isRun) { 100 } else { 0 }) + $(if (-not [string]::IsNullOrWhiteSpace($uuid)) { 50 } else { 0 }) + $(if ($dirNm -notmatch '(?i)^Clone') { 5 } else { 0 })
            $cand = [PSCustomObject]@{
                Slot = $slot; Path = $full; DisplayName = $disp; Uuid = $uuid;
                Guest = (Get-GuestIndexLabel $guest); Running = $isRun; Score = $score
            }
            if (-not $bySlot.ContainsKey($slot) -or $cand.Score -gt $bySlot[$slot].Score) {
                $bySlot[$slot] = $cand
            }
        }
    }

    $sortedSlots = @($bySlot.Keys | Sort-Object)
    Log "      Ditemukan $($sortedSlots.Count) VM aktif valid (slot $($sortedSlots[0])..$($sortedSlots[-1]))."
    if ($sortedSlots.Count -eq 0) {
        Log "[ERROR] 0 VM aktif ditemukan di disk! Batal demi keamanan."
        exit 1
    }

    $allOrdered = @($sortedSlots | ForEach-Object { $bySlot[$_] })
    if ($allOrdered.Count -gt $Folder1Count) {
        $f1List = @($allOrdered[0..($Folder1Count - 1)])
        $f2List = @($allOrdered[$Folder1Count..($allOrdered.Count - 1)])
    } else {
        $f1List = @($allOrdered)
        $f2List = @()
    }

    Log ("      -> Folder 1 '{0}' ({1} VM): {2}" -f $Folder1Name, $f1List.Count, (($f1List | ForEach-Object { $_.DisplayName }) -join ", "))
    if ($f2List.Count -gt 0) {
        Log ("      -> Folder 2 '{0}' ({1} VM): {2}" -f $Folder2Name, $f2List.Count, (($f2List | ForEach-Object { $_.DisplayName }) -join ", "))
    }

    # Build exact VMware Workstation 12 windows-1252 inventory.vmls
    $f1Uuid = if ($oldSum -and $oldSum.FolderUuids.ContainsKey($Folder1Name)) { $oldSum.FolderUuids[$Folder1Name] } else { New-VmwareFolderUuid }
    $f2Uuid = if ($oldSum -and $oldSum.FolderUuids.ContainsKey($Folder2Name)) { $oldSum.FolderUuids[$Folder2Name] } else { New-VmwareFolderUuid }

    $sb = New-Object System.Text.StringBuilder
    [void]$sb.AppendLine('.encoding = "windows-1252"')

    # Folder 1 (ItemID = 1) + anak-anaknya (ItemID = 3..29)
    [void]$sb.AppendLine('vmlist1.config = "folder1"')
    [void]$sb.AppendLine('vmlist1.Type = "2"')
    [void]$sb.AppendLine(('vmlist1.DisplayName = "{0}"' -f $Folder1Name))
    [void]$sb.AppendLine('vmlist1.ParentID = "0"')
    [void]$sb.AppendLine('vmlist1.ItemID = "1"')
    [void]$sb.AppendLine('vmlist1.SeqID = "0"')
    [void]$sb.AppendLine('vmlist1.IsFavorite = "FALSE"')
    [void]$sb.AppendLine(('vmlist1.UUID = "{0}"' -f $f1Uuid))
    [void]$sb.AppendLine('vmlist1.Expanded = "TRUE"')

    $nextId = 3
    $seq = 0
    $indexItems = New-Object 'System.Collections.Generic.List[object]'
    foreach ($v in $f1List) {
        $id = $nextId++
        [void]$sb.AppendLine(('vmlist{0}.config = "{1}"' -f $id, $v.Path))
        [void]$sb.AppendLine(('vmlist{0}.DisplayName = "{1}"' -f $id, $v.DisplayName))
        [void]$sb.AppendLine('vmlist' + $id + '.ParentID = "1"')
        [void]$sb.AppendLine(('vmlist{0}.ItemID = "{0}"' -f $id))
        [void]$sb.AppendLine(('vmlist{0}.SeqID = "{1}"' -f $id, $seq))
        [void]$sb.AppendLine(('vmlist{0}.IsFavorite = "FALSE"' -f $id))
        [void]$sb.AppendLine(('vmlist{0}.IsClone = "TRUE"' -f $id))
        [void]$sb.AppendLine(('vmlist{0}.CfgVersion = "8"' -f $id))
        [void]$sb.AppendLine(('vmlist{0}.State = "normal"' -f $id))
        if ($v.Uuid) { [void]$sb.AppendLine(('vmlist{0}.UUID = "{1}"' -f $id, $v.Uuid)) }
        [void]$sb.AppendLine(('vmlist{0}.IsCfgPathNormalized = "TRUE"' -f $id))
        $indexItems.Add($v)
        $seq++
    }

    if ($f2List.Count -gt 0) {
        # Folder 2 (ItemID = 2) + anak-anaknya
        [void]$sb.AppendLine('vmlist2.config = "folder2"')
        [void]$sb.AppendLine('vmlist2.Type = "2"')
        [void]$sb.AppendLine(('vmlist2.DisplayName = "{0}"' -f $Folder2Name))
        [void]$sb.AppendLine('vmlist2.ParentID = "0"')
        [void]$sb.AppendLine('vmlist2.ItemID = "2"')
        [void]$sb.AppendLine('vmlist2.SeqID = "1"')
        [void]$sb.AppendLine('vmlist2.IsFavorite = "FALSE"')
        [void]$sb.AppendLine(('vmlist2.UUID = "{0}"' -f $f2Uuid))
        [void]$sb.AppendLine('vmlist2.Expanded = "TRUE"')

        $seq2 = 0
        foreach ($v in $f2List) {
            $id = $nextId++
            [void]$sb.AppendLine(('vmlist{0}.config = "{1}"' -f $id, $v.Path))
            [void]$sb.AppendLine(('vmlist{0}.DisplayName = "{1}"' -f $id, $v.DisplayName))
            [void]$sb.AppendLine('vmlist' + $id + '.ParentID = "2"')
            [void]$sb.AppendLine(('vmlist{0}.ItemID = "{0}"' -f $id))
            [void]$sb.AppendLine(('vmlist{0}.SeqID = "{1}"' -f $id, $seq2))
            [void]$sb.AppendLine(('vmlist{0}.IsFavorite = "FALSE"' -f $id))
            [void]$sb.AppendLine(('vmlist{0}.IsClone = "TRUE"' -f $id))
            [void]$sb.AppendLine(('vmlist{0}.CfgVersion = "8"' -f $id))
            [void]$sb.AppendLine(('vmlist{0}.State = "normal"' -f $id))
            if ($v.Uuid) { [void]$sb.AppendLine(('vmlist{0}.UUID = "{1}"' -f $id, $v.Uuid)) }
            [void]$sb.AppendLine(('vmlist{0}.IsCfgPathNormalized = "TRUE"' -f $id))
            $indexItems.Add($v)
            $seq2++
        }
    }

    # Index entries (sesuai standar VMware Workstation 12)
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
}

if ($DryRun) {
    Log "[DRY-RUN] Preview selesai. 0 file diubah."
    exit 0
}

# 3. Tutup HANYA GUI vmware.exe & vmware-tray.exe agar tidak menimpa inventory.vmls (0 vmware-vmx.exe disentuh!)
Log "[3/6] Menutup GUI vmware.exe & vmware-tray.exe saja (0 VM dimatikan)..."
Get-Process -Name "vmware", "vmware-tray" -EA SilentlyContinue | Stop-Process -Force -EA SilentlyContinue
Start-Sleep -Seconds 2
$vmxAfterGuiClose = @(Get-Process -Name "vmware-vmx" -EA SilentlyContinue).Count
Log "      Verifikasi vmware-vmx.exe tetap hidup: $vmxAfterGuiClose/$vmxBefore"

# Bersihkan dead GUI lock (*.vmx.lck milik PID vmware.exe mati saja; vmdk/vmem/vmx hidup 100% aman!)
$cleanedGuiLocks = 0
foreach ($rv in $runningVmxSet) {
    $rc = Clear-DeadVmwareGuiLock "$rv.lck"
    if ($rc -eq "cleaned_dir" -or $rc -eq "cleaned_files") { $cleanedGuiLocks++ }
}
Log "      Surgical dead GUI lock (*.vmx.lck) dibersihkan: $cleanedGuiLocks"

# 4. Backup inventory lama -> tulis inventory.vmls baru (pure windows-1252, NO BOM) + simpan Golden Backup!
Log "[4/6] Menyimpan inventory.vmls bersih (windows-1252, 0 BOM) + Golden Backup..."
if (-not (Test-Path -LiteralPath $vmwAppDir)) { New-Item -ItemType Directory -Path $vmwAppDir -Force | Out-Null }
if (-not (Test-Path -LiteralPath $hostDir))   { New-Item -ItemType Directory -Path $hostDir -Force | Out-Null }

$ts = Get-Date -Format "yyyyMMdd_HHmmss"
if (Test-Path -LiteralPath $invPath) {
    Copy-Item -LiteralPath $invPath -Destination "$invPath.bak_repair_$ts" -Force -EA SilentlyContinue
}
foreach ($stale in @("$invPath~", "$invPath.tmp", "$invPath.lck")) {
    if (Test-Path -LiteralPath $stale) { Remove-Item -LiteralPath $stale -Recurse -Force -EA SilentlyContinue }
}

$tmpInv = "$invPath.new_tmp"
[System.IO.File]::WriteAllText($tmpInv, $newInvText, $ansiEnc)
[System.IO.File]::Copy($tmpInv, $invPath, $true)
[System.IO.File]::Delete($tmpInv)

# Simpan Golden Backup di Host\inventory_golden.vmls agar bisa auto-heal di masa depan!
[System.IO.File]::WriteAllText($goldenInv, $newInvText, $ansiEnc)
$verSum = Read-InventorySummary $invPath
$verFolders = (($verSum.ByFolder.Keys | Sort-Object) | ForEach-Object { "'$_'=$($verSum.ByFolder[$_])" }) -join ", "
$metaObj = [PSCustomObject]@{
    savedAt = (Get-Date -Format "yyyy-MM-dd HH:mm:ss")
    pcHost = $env:COMPUTERNAME
    inFolderVms = $verSum.InFolderVMs
    rootVms = $verSum.RootVMs
    folders = $verSum.ByFolder
    sizeBytes = $verSum.Size
}
[System.IO.File]::WriteAllText($goldenMeta, ($metaObj | ConvertTo-Json -Depth 4), [System.Text.Encoding]::UTF8)
Log "      [OK] inventory.vmls ditulis: Size=$($verSum.Size)B | BOM=$($verSum.HasBom) | Folders=[$verFolders] | Root=$($verSum.RootVMs) | Invalid=$($verSum.Invalid)"
Log "      [OK] Golden Backup tersimpan: $goldenInv"

# 5. Reset preferences.ini session agar tidak memuat tab lama/korup
Log "[5/6] Mereset session preferences.ini (Autofit=OFF, Sidebar=ON, 0 tab lama)..."
try {
    $kept = New-Object 'System.Collections.Generic.List[string]'
    if (Test-Path -LiteralPath $prefPath) {
        Copy-Item -LiteralPath $prefPath -Destination "$prefPath.bak_repair_$ts" -Force -EA SilentlyContinue
        foreach ($raw in [System.IO.File]::ReadAllLines($prefPath, $ansiEnc)) {
            $t = $raw.Trim()
            if ($t -match '^(pref\.ws\.session\.|pref\.ws\.openedObj|pref\.openedObj|pref\.autoFit\s*=)') { continue }
            $kept.Add($raw)
        }
    } else {
        $kept.Add('.encoding = "windows-1252"')
    }
    $kept.Add('pref.autoFit = "FALSE"')
    $kept.Add('pref.ws.session.window.count = "1"')
    $kept.Add('pref.ws.session.window0.tab.count = "0"')
    $kept.Add('pref.ws.session.window0.sidebar = "TRUE"')
    $kept.Add('pref.ws.session.window0.sidebar.width = "220"')
    $kept.Add('pref.ws.session.window0.statusBar = "TRUE"')
    $kept.Add('pref.ws.session.window0.tabs = "TRUE"')
    $kept.Add('pref.ws.session.window0.thumbnailBar = "FALSE"')
    $tmpPref = "$prefPath.new_tmp"
    [System.IO.File]::WriteAllLines($tmpPref, $kept.ToArray(), $ansiEnc)
    [System.IO.File]::Copy($tmpPref, $prefPath, $true)
    [System.IO.File]::Delete($tmpPref)
    Log "      [OK] preferences.ini siap."
} catch {
    Log "      [WARN] Reset preferences.ini: $($_.Exception.Message)"
}

# 6. Buka ulang GUI VMware (FixViewOnly = 0 VM restart, atau StartVms = nyalakan semua 36 VM bertahap)
$openVmScript = Join-Path $hostDir "OPEN_VM_V85.ps1"
if ($StartVms -and (Test-Path -LiteralPath $openVmScript)) {
    Log "[6/6] Menjalankan OPEN_VM_V85.ps1 untuk menyalakan seluruh VM (2 Jendela, Small Thumbnails, Anti-SSD)..."
    & powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $openVmScript -TriggerReason OWNER -NoPrompt -RoomDelaySec 20
    Log "      OPEN_VM_V85.ps1 selesai (Exit=$LASTEXITCODE)."
} elseif ($FixViewOnly -and (Test-Path -LiteralPath $openVmScript)) {
    Log "[6/6] Menjalankan OPEN_VM_V85.ps1 -FixViewOnly (2 Jendela Small Thumbnails, 0 VM restart)..."
    & powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $openVmScript -FixViewOnly -NoPrompt
    Log "      OPEN_VM_V85.ps1 -FixViewOnly selesai (Exit=$LASTEXITCODE)."
} else {
    Log "[6/6] Membuka VMware Workstation GUI..."
    $vmwExe = "C:\Program Files (x86)\VMware\VMware Workstation\vmware.exe"
    if (-not (Test-Path -LiteralPath $vmwExe)) { $vmwExe = "C:\Program Files\VMware\VMware Workstation\vmware.exe" }
    if (Test-Path -LiteralPath $vmwExe) { Start-Process -FilePath $vmwExe; Start-Sleep -Seconds 3 }
}

# Verifikasi final pasca-eksekusi
Start-Sleep -Seconds 2
$finalSum = Read-InventorySummary $invPath
$finalFolders = if ($finalSum) { (($finalSum.ByFolder.Keys | Sort-Object) | ForEach-Object { "'$_'=$($finalSum.ByFolder[$_])" }) -join ", " } else { "MISSING" }
$finalVmx = @(Get-Process -Name "vmware-vmx" -EA SilentlyContinue).Count
$finalGui = @(Get-Process -Name "vmware" -EA SilentlyContinue).Count
Log "=========================================================================="
Log "  VERIFIKASI AKHIR ($env:COMPUTERNAME):"
Log "  - inventory.vmls : Size=$($finalSum.Size)B | BOM=$($finalSum.HasBom) | Folders=[$finalFolders] | Root=$($finalSum.RootVMs) | Invalid=$($finalSum.Invalid)"
Log "  - Proses aktif   : vmware-vmx.exe=$finalVmx (sebelum=$vmxBefore) | vmware.exe=$finalGui"
Log "  - Golden Backup  : $(Test-Path -LiteralPath $goldenInv) ($goldenInv)"
Log "=========================================================================="
exit 0
