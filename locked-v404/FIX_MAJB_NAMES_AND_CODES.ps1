<#
.SYNOPSIS
    FIX_MAJB_NAMES_AND_CODES.ps1 — Urutkan nama 18 VM AKTIF 2R di PC MAJ B (VM 1..8, VM 9 TB, VM 10..17, VM 18 TB)
    + Samakan kode Room 1 (public 061 PW5982 + JOIN) & Room 2 (public 062 PW5982 + JOIN)
    + Restart MacroRecorder/PB di dalam VM yg kodenya berubah (0% ubah ID, 0% restart VM OS!)
    + Reopen GUI 1 Jendela Penuh Small Thumbnails secara disconnect-safe!
#>
$ErrorActionPreference = "Continue"
try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch {}
function Log([string]$m) { Write-Output ("[" + (Get-Date -Format "HH:mm:ss") + "] " + $m) }

$vmrun = @("C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe","C:\Program Files\VMware\VMware Workstation\vmrun.exe") | Where-Object { Test-Path $_ } | Select-Object -First 1
if (-not $vmrun) { Log "[FATAL] vmrun.exe tidak ditemukan!"; exit 1 }

$docsDir   = [Environment]::GetFolderPath("MyDocuments")
$appData   = [Environment]::GetFolderPath("ApplicationData")
$hostDir   = Join-Path $docsDir "VMwareBot\Host"
$vmwAppDir = Join-Path $appData "VMware"
$invPath   = Join-Path $vmwAppDir "inventory.vmls"
$goldenInv = Join-Path $hostDir "inventory_golden.vmls"
$ansiEnc   = [System.Text.Encoding]::GetEncoding(1252)

function Invoke-Vmrun([string]$argStr, [int]$timeoutMs = 15000) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $vmrun; $psi.Arguments = $argStr
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $p = [System.Diagnostics.Process]::Start($psi)
    $tO = $p.StandardOutput.ReadToEndAsync(); $tE = $p.StandardError.ReadToEndAsync()
    if (-not $p.WaitForExit($timeoutMs)) { try { $p.Kill() } catch {}; try { $p.Dispose() } catch {}; return [PSCustomObject]@{ ExitCode = -999; Out = "[TIMEOUT]" } }
    $ec = $p.ExitCode; $txt = (($tO.GetAwaiter().GetResult()) + "`n" + ($tE.GetAwaiter().GetResult())).Trim()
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
    return ($t -match '(?i)\b(BUNDIR|MASMED|TUTOR|KILL|ACEMODE|IVOS|JOB|TB1|TB2|PUBLIC|BEGINNER|TRAINING|EXPERT|CLAN|PW\d+)\b')
}

# Exact mapping untuk 18 VM AKTIF 2R di PC MAJ B:
#   Order 1..8  = Room 1 JOB (public 061 PW5982)
#   Order 9     = Room 1 TB  (public 061 PW5982)
#   Order 10..17= Room 2 JOB (public 062 PW5982)
#   Order 18    = Room 2 TB  (public 062 PW5982)
$kodeR1Job = "BUNDIR JOB public 061 PW5982 UXP UPN JOIN LOG 3R LIMIT M11"
$kodeR1Tb  = "BUNDIR TB1 public 061 PW5982 32R JP9 DLY6 OPS"
$kodeR2Job = "BUNDIR JOB public 062 PW5982 UXP UPN JOIN LOG 3R LIMIT M11"
$kodeR2Tb  = "BUNDIR TB1 public 062 PW5982 32R JP9 DLY6 OPS"

$slotPlan = @(
    @{ Slot = 1;  Name = "VM 1";     Kode = $kodeR1Job; Room = 1 }
    @{ Slot = 2;  Name = "VM 2";     Kode = $kodeR1Job; Room = 1 }
    @{ Slot = 3;  Name = "VM 3";     Kode = $kodeR1Job; Room = 1 }
    @{ Slot = 4;  Name = "VM 4";     Kode = $kodeR1Job; Room = 1 }
    @{ Slot = 5;  Name = "VM 5";     Kode = $kodeR1Job; Room = 1 }
    @{ Slot = 6;  Name = "VM 6";     Kode = $kodeR1Job; Room = 1 }
    @{ Slot = 7;  Name = "VM 7";     Kode = $kodeR1Job; Room = 1 }
    @{ Slot = 9;  Name = "VM 8";     Kode = $kodeR1Job; Room = 1 }
    @{ Slot = 22; Name = "VM 9 TB";  Kode = $kodeR1Tb;  Room = 1 }
    @{ Slot = 12; Name = "VM 10";    Kode = $kodeR2Job; Room = 2 }
    @{ Slot = 13; Name = "VM 11";    Kode = $kodeR2Job; Room = 2 }
    @{ Slot = 15; Name = "VM 12";    Kode = $kodeR2Job; Room = 2 }
    @{ Slot = 16; Name = "VM 13";    Kode = $kodeR2Job; Room = 2 }
    @{ Slot = 14; Name = "VM 14";    Kode = $kodeR2Job; Room = 2 }
    @{ Slot = 17; Name = "VM 15";    Kode = $kodeR2Job; Room = 2 }
    @{ Slot = 10; Name = "VM 16";    Kode = $kodeR2Job; Room = 2 }
    @{ Slot = 11; Name = "VM 17";    Kode = $kodeR2Job; Room = 2 }
    @{ Slot = 25; Name = "VM 18 TB"; Kode = $kodeR2Tb;  Room = 2 }
)

Log "=== FIX_MAJB_NAMES_AND_CODES v1.0 | PC=$env:COMPUTERNAME ==="

# [1/4] Parse inventory.vmls & peta semua VM (AKTIF 2R + CADANGAN)
$entries = @{}
foreach ($ln in [System.IO.File]::ReadAllLines($invPath, $ansiEnc)) {
    if ($ln -match '^(vmlist\d+)\.([A-Za-z0-9_]+)\s*=\s*"(.*)"\s*$') {
        if (-not $entries.ContainsKey($Matches[1])) { $entries[$Matches[1]] = @{} }
        $entries[$Matches[1]][$Matches[2]] = $Matches[3]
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
foreach ($e in $entries.Values) {
    $cfg = ([string]$e["config"]).Trim() -replace '\\\\', '\'
    if (-not $cfg.EndsWith(".vmx", [System.StringComparison]::OrdinalIgnoreCase)) { continue }
    if (-not (Test-Path -LiteralPath $cfg)) { continue }
    $fp = [System.IO.Path]::GetFullPath($cfg)
    $slot = Get-VmxPathSlot $fp
    $dn = [string]$e["DisplayName"]; $uu = [string]$e["UUID"]; $guest = "windows7"
    try {
        foreach ($vl in [System.IO.File]::ReadAllLines($fp, $ansiEnc)) {
            if ($vl -match '^\s*uuid\.bios\s*=\s*"([^"]*)"' -and -not $uu) { $uu = $Matches[1].Trim() }
            elseif ($vl -match '^\s*guestOS\s*=\s*"([^"]*)"') { $guest = $Matches[1].Trim() }
        }
    } catch {}
    $fn = if ($e["ParentID"] -and $folderIdToName.ContainsKey($e["ParentID"])) { $folderIdToName[$e["ParentID"]] } else { "(ROOT)" }
    $obj = [PSCustomObject]@{ Slot = $slot; Path = $fp; OldName = $dn; Uuid = $uu; Guest = (Get-GuestIndexLabel $guest); Folder = $fn }
    $vmBySlot[$slot] = $obj
    if ($fn -match '(?i)cadangan') { $cadanganList.Add($obj) }
}

$orderedActive = New-Object 'System.Collections.Generic.List[object]'
foreach ($sp in $slotPlan) {
    if (-not $vmBySlot.ContainsKey($sp.Slot)) { Log "[ERROR] Slot VM #$($sp.Slot) tidak ditemukan di inventory!"; exit 1 }
    $vo = $vmBySlot[$sp.Slot]
    $orderedActive.Add([PSCustomObject]@{
        Slot    = $sp.Slot
        Path    = $vo.Path
        OldName = $vo.OldName
        NewName = $sp.Name
        Kode    = $sp.Kode
        Room    = $sp.Room
        Uuid    = $vo.Uuid
        Guest   = $vo.Guest
    })
}

$runSet = Get-RunningVmxSet
Log "[1/4] 18 VM AKTIF 2R dipetakan (Running=$($runSet.Count), CADANGAN=$($cadanganList.Count))."

# [2/4] Samakan kode LIVE di C:\ semua 18 VM + restart MacroRecorder/PB KHUSUS pada VM yg kodenya berubah!
Log "[2/4] Menyamakan file kode C:\ pada 18 VM (Room 1=public 061 PW5982 | Room 2=public 062 PW5982)..."
$changedVms = New-Object 'System.Collections.Generic.List[object]'
$tmpEmpty = Join-Path $env:TEMP "majb_empty_code_file.tmp"
[System.IO.File]::WriteAllText($tmpEmpty, "", [System.Text.Encoding]::ASCII)

foreach ($v in $orderedActive) {
    if (-not $runSet.Contains($v.Path)) { Log "  [SKIP-OFF] $($v.NewName) (#$($v.Slot)) mati"; continue }
    $rList = Invoke-Vmrun ("-T ws -gu Administrator -gp `"`" listDirectoryInGuest `"$($v.Path)`" `"C:\\`"") 12000
    if ($rList.ExitCode -ne 0) { Log "  [ERR] $($v.NewName) (#$($v.Slot)) gagal list C:\"; continue }
    $existingCodes = @($rList.Out -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { Is-CandidateCodeName $_ })
    $exactMatch = ($existingCodes.Count -eq 1 -and $existingCodes[0] -ceq $v.Kode)
    if ($exactMatch) {
        Log "  [OK] $($v.NewName) (#$($v.Slot)): kode sudah seragam '$($v.Kode)'"
        continue
    }
    # Hapus semua kode lama / duplikat
    foreach ($ec in $existingCodes) {
        if ($ec -ceq $v.Kode) { continue }
        $del = Invoke-Vmrun ("-T ws -gu Administrator -gp `"`" deleteFileInGuest `"$($v.Path)`" `"C:\$ec`"") 10000
        if ($del.ExitCode -ne 0) {
            $null = Invoke-Vmrun ("-T ws -gu Administrator -gp `"`" deleteDirectoryInGuest `"$($v.Path)`" `"C:\$ec`"") 10000
        }
    }
    # Pastikan file kode baru ada di C:\
    $alreadyThere = ($existingCodes | Where-Object { $_ -ceq $v.Kode }).Count -gt 0
    if (-not $alreadyThere) {
        $cp = Invoke-Vmrun ("-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$($v.Path)`" `"$tmpEmpty`" `"C:\$($v.Kode)`"") 12000
        if ($cp.ExitCode -eq 0) {
            Log "  [KODE FIXED] $($v.NewName) (#$($v.Slot)): [$($existingCodes -join ', ')] -> '$($v.Kode)'"
            $changedVms.Add($v)
        } else {
            Log "  [KODE ERR] $($v.NewName) (#$($v.Slot)): gagal tulis '$($v.Kode)' (ec=$($cp.ExitCode))"
        }
    } else {
        Log "  [DEDUP OK] $($v.NewName) (#$($v.Slot)): duplikat dihapus, tersisa '$($v.Kode)'"
        $changedVms.Add($v)
    }
}
Remove-Item -LiteralPath $tmpEmpty -Force -EA SilentlyContinue

# Restart MacroRecorder + PB + tutup Notepad nyasar di VM yg kodenya berubah (0% sentuh C:\ID\idpw.txt!)
if ($changedVms.Count -gt 0) {
    Log "[2B] Menjalankan ulang MacroRecorder + PB pada $($changedVms.Count) VM yg kodenya diubah (0% restart VM OS)..."
    $stopBat = Join-Path $env:TEMP "majb_stop.bat"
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

    $launchVbs = Join-Path $env:TEMP "majb_launch.vbs"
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

    for ($i = 0; $i -lt $changedVms.Count; $i += 4) {
        $eI = [Math]::Min($i + 3, $changedVms.Count - 1)
        $batch = @($changedVms[$i..$eI])
        foreach ($v in $batch) {
            $null = Invoke-Vmrun ("-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$($v.Path)`" `"$stopBat`" `"C:\Windows\Temp\majb_stop.bat`"") 10000
            $null = Invoke-Vmrun ("-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$($v.Path)`" `"$launchVbs`" `"C:\Windows\Temp\majb_launch.vbs`"") 10000
            $null = Invoke-Vmrun ("-T ws -gu Administrator -gp `"`" runProgramInGuest `"$($v.Path)`" `"C:\Windows\System32\cmd.exe`" /c `"C:\Windows\Temp\majb_stop.bat`"") 12000
        }
        Start-Sleep -Seconds 2
        foreach ($v in $batch) {
            $lr = Invoke-Vmrun ("-T ws -gu Administrator -gp `"`" runProgramInGuest `"$($v.Path)`" -noWait -interactive `"C:\Windows\System32\wscript.exe`" //nologo `"C:\Windows\Temp\majb_launch.vbs`"") 12000
            Log "  [RUN] $($v.NewName) (#$($v.Slot)) -> launch ec=$($lr.ExitCode)"
        }
        Start-Sleep -Seconds 2
    }
    Remove-Item -LiteralPath $stopBat, $launchVbs -Force -EA SilentlyContinue
}

# [3/4] Untuk VM yg berubah nama (#10->VM 16, #11->VM 17, #22->VM 9 TB, #25->VM 18 TB):
#       Matikan HANYA 4 VM tsb (agar cache displayName di RAM vmware-vmx.exe bersih 100%!) -> update .vmx + inventory.vmls + golden -> nyalakan ulang 4 VM tsb!
#       14 VM lain 100% TETAP MENYALA NONSTOP!
$renameTargets = @($orderedActive | Where-Object { $_.OldName -cne $_.NewName })
Log "[3/4] Mengurutkan & mengunci permanen nama $($renameTargets.Count) VM di .vmx + inventory.vmls + inventory_golden.vmls (14 VM lain tetap jalan)..."

$stoppedForRename = New-Object 'System.Collections.Generic.List[object]'
if ($renameTargets.Count -gt 0) {
    $runNow3 = Get-RunningVmxSet
    $toStopRen = @($renameTargets | Where-Object { $runNow3.Contains($_.Path) })
    if ($toStopRen.Count -gt 0) {
        Log "      Mematikan sementara HANYA $($toStopRen.Count) VM yg ganti nama ($(($toStopRen | ForEach-Object { "$($_.OldName)->$($_.NewName)" }) -join ', '))..."
        foreach ($rv in $toStopRen) {
            $null = Invoke-Vmrun ("-T ws stop `"$($rv.Path)`" soft") 15000
            $stoppedForRename.Add($rv)
        }
        Start-Sleep -Seconds 3
        foreach ($rv in @($toStopRen | Where-Object { (Get-RunningVmxSet).Contains($_.Path) })) {
            $null = Invoke-Vmrun ("-T ws stop `"$($rv.Path)`" hard") 15000
        }
        Start-Sleep -Seconds 2
        # Bersihkan .lck / .vmss pada 4 VM yg sudah mati agar start bersih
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

$vmxBeforeGui = (Get-RunningVmxSet).Count
# Tutup GUI disconnect-safe (0% sentuh 14 vmware-vmx.exe yg tetap menyala!)
foreach ($gp in @(Get-Process -Name "vmware" -EA SilentlyContinue)) { try { $null = $gp.CloseMainWindow() } catch {} }
Start-Sleep -Seconds 3
foreach ($gp in @(Get-Process -Name "vmware", "vmware-tray" -EA SilentlyContinue)) { try { Stop-Process -Id $gp.Id -Force -EA SilentlyContinue } catch {} }
Start-Sleep -Seconds 1
foreach ($rv in (Get-RunningVmxSet)) { $null = Clear-DeadVmwareGuiLock "$rv.lck" }

# Tulis displayName baru ke .vmx SEKARANG saat 4 VM tsb mati & GUI tertutup (100% permanen, 0% ditimpa RAM!)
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

$f1Uuid = if ($folderUuids.ContainsKey("AKTIF 2R")) { $folderUuids["AKTIF 2R"] } else { "folder:52 11 22 33 44 55 66 77-88 99 aa bb cc dd ee 01" }
$f2Uuid = if ($folderUuids.ContainsKey("CADANGAN")) { $folderUuids["CADANGAN"] } else { "folder:52 11 22 33 44 55 66 77-88 99 aa bb cc dd ee 02" }

$sb = New-Object System.Text.StringBuilder
[void]$sb.AppendLine('.encoding = "windows-1252"')
[void]$sb.AppendLine('vmlist1.config = "folder1"')
[void]$sb.AppendLine('vmlist1.Type = "2"')
[void]$sb.AppendLine('vmlist1.DisplayName = "AKTIF 2R"')
[void]$sb.AppendLine('vmlist1.ParentID = "0"')
[void]$sb.AppendLine('vmlist1.ItemID = "1"')
[void]$sb.AppendLine('vmlist1.SeqID = "0"')
[void]$sb.AppendLine('vmlist1.IsFavorite = "FALSE"')
[void]$sb.AppendLine(('vmlist1.UUID = "{0}"' -f $f1Uuid))
[void]$sb.AppendLine('vmlist1.Expanded = "TRUE"')

$nextId = 3; $seq1 = 0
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
[System.IO.File]::WriteAllText($goldenInv, $newInvText, $ansiEnc)
[System.IO.File]::WriteAllLines((Join-Path $hostDir "active_vms_snapshot.txt"), @($orderedActive | ForEach-Object { $_.Path }), (New-Object System.Text.UTF8Encoding($false)))
Log "      [OK] inventory.vmls & inventory_golden.vmls diperbarui urut VM 1..18 (Running=$((Get-RunningVmxSet).Count)/$vmxBeforeGui)!"

# Nyalakan ulang 4 VM yg baru ganti nama SEBELUM membuka GUI (sehingga vmware-vmx.exe memuat displayName BARU ke RAM!)
if ($stoppedForRename.Count -gt 0) {
    Log "[3B] Menyalakan kembali $($stoppedForRename.Count) VM dengan nama baru (nogui, jeda 4s/VM)..."
    foreach ($rv in $stoppedForRename) {
        $st = Invoke-Vmrun ("-T ws start `"$($rv.Path)`" nogui") 35000
        Log "  [START-RENAMED] $($rv.NewName) (#$($rv.Slot)) -> ec=$($st.ExitCode)"
        Start-Sleep -Seconds 4
    }
    Start-Sleep -Seconds 5
}

# [4/4] Buka ulang GUI 1 Jendela Penuh Small Thumbnails via OPEN_VM_V85.ps1 -FixViewOnly (0% restart VM!)
$openVmLocal = Join-Path $hostDir "OPEN_VM_V85.ps1"
if (Test-Path -LiteralPath $openVmLocal) {
    Log "[4/4] Membuka ulang GUI 1 Jendela Penuh 'AKTIF 2R' (urutan rapi VM 1..18)..."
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

$finalRun = (Get-RunningVmxSet).Count
$guiCnt = @(Get-Process -Name "vmware" -EA SilentlyContinue).Count
Log "=== SELESAI FIX_MAJB_NAMES_AND_CODES | Running=$finalRun/18 | GUI=$guiCnt | ChangedKode=$($changedVms.Count) ==="
exit 0
