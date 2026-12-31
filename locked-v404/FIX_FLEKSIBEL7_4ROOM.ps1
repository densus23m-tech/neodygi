<#
.SYNOPSIS
    FIX_FLEKSIBEL7_4ROOM.ps1 v1.0 — Tata ulang total PC FLEKSIBEL 7 (Nama 36 VM + Kode 4 Room + 4 Room Jalan)
    - 0% ubah C:\ID\idpw.txt (seluruh akun JOB & TB tetap utuh!)
    - Peta 4 Room (0% bentrok PW di seluruh armada server public):
        Room 1 (VM KE 1): VM 1..8  + VM 9 TB  -> public 062 PW2060
        Room 2 (VM KE 1): VM 10..17 + VM 18 TB -> public 065 PW1716
        Room 3 (VM KE 1): VM 19..26 + VM 27 TB -> public 063 PW8468
        Room 4 (VM KE 2): VM 28..35 + VM 36 TB -> public 067 PW4552
    - Alur aman & permanen:
        [1/5] Update file kode C:\ & hapus C:\Ssc\SRP pada seluruh VM yang sedang menyala (32 VM)
        [2/5] Stop bersih semua VM -> tutup GUI -> kunci permanen displayName di 36 .vmx + rebuild inventory.vmls & inventory_golden.vmls + bersihkan .lck/.vmss/.vmxf & .pong lama
        [3/5] Workstation SOP v9.5 PreStart (-SkipStartVm) -> 2 Jendela (VM KE 1 = 27 VM | VM KE 2 = 9 VM) -> Wave Start 36/36 VM (4 gelombang x 9 VM, Anti-SSD & Anti-Zombie)
        [4/5] Verifikasi & samakan kode C:\ pada VM 32..35 (yang sebelumnya mati) + audit 36/36 VM + restart MacroRecorder khusus VM yg berubah pasca-boot
        [5/5] Rule Paten GUI PostStart (verifikasi 36/36 thumbnail LIVE, 0 black screen!)
#>
param(
    [string]$OpenVmUrl = "https://raw.githubusercontent.com/densus23m-tech/neodygi/173064b3822a30e4936a3bfff426946317700ec8/locked-v404/TEST_OPEN_VM_V8.ps1",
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

$docsDir   = [Environment]::GetFolderPath("MyDocuments")
$appData   = [Environment]::GetFolderPath("ApplicationData")
$rootBot   = Join-Path $docsDir "VMwareBot"
$hostDir   = Join-Path $rootBot "Host"
$pongsDir  = Join-Path $rootBot "queue\pongs"
$vmwAppDir = Join-Path $appData "VMware"
$invPath   = Join-Path $vmwAppDir "inventory.vmls"
$goldenInv = Join-Path $hostDir "inventory_golden.vmls"
$ansiEnc   = [System.Text.Encoding]::GetEncoding(1252)
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
$tmpWork   = Join-Path ([System.IO.Path]::GetFullPath($env:TEMP)) ("flx7_reorg_" + (Get-Date -Format "HHmmss"))
New-Item -ItemType Directory -Path $tmpWork -Force | Out-Null

function Invoke-Vmrun([string]$argStr, [int]$timeoutMs = 15000) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $vmrun
    $psi.Arguments = $argStr
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $p = [System.Diagnostics.Process]::Start($psi)
    $tO = $p.StandardOutput.ReadToEndAsync()
    $tE = $p.StandardError.ReadToEndAsync()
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
    if ($env:APPDATA) { $null = $prefPaths.Add((Join-Path $env:APPDATA "VMware\preferences.ini")) }
    $null = $prefPaths.Add("C:\Users\Administrator\AppData\Roaming\VMware\preferences.ini")
    foreach ($pp in $prefPaths) {
        if (-not (Test-Path -LiteralPath $pp)) { continue }
        try {
            $rawLines = Get-Content -LiteralPath $pp -EA SilentlyContinue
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
            [System.IO.File]::WriteAllLines($pp, $kept.ToArray(), [System.Text.Encoding]::Default)
        } catch {}
    }
}

function Invoke-ScriptInteractive([string]$ScriptPath, [string]$ArgsString, [int]$MaxSec, [string]$TaskTag) {
    $curSess = try { (Get-Process -Id $PID).SessionId } catch { 1 }
    if ($curSess -eq 0) {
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
        if (-not $activeUser) { Log "  [WARN] Session 0 tanpa explorer.exe -> skip GUI interactive."; return $false }
        $flag = Join-Path $tmpWork ("done_" + $TaskTag + ".flag")
        $wrap = Join-Path $tmpWork ("wrap_" + $TaskTag + ".ps1")
        [System.IO.File]::WriteAllText($wrap, "& `"$ScriptPath`" $ArgsString`r`nSet-Content -LiteralPath `"$flag`" -Value `"EXIT=`$LASTEXITCODE`" -Encoding UTF8 -Force", [System.Text.Encoding]::UTF8)
        $tn = "PB_FLX7_" + $TaskTag
        try { Unregister-ScheduledTask -TaskName $tn -Confirm:$false -EA SilentlyContinue } catch {}
        $act = New-ScheduledTaskAction -Execute "powershell.exe" -Argument "-NoProfile -NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$wrap`""
        $princ = New-ScheduledTaskPrincipal -UserId $activeUser -LogonType Interactive -RunLevel Highest
        $sett = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Minutes ([Math]::Max(3, [int][Math]::Ceiling($MaxSec / 60.0) + 1)))
        Register-ScheduledTask -TaskName $tn -Action $act -Principal $princ -Settings $sett -Force | Out-Null
        Start-ScheduledTask -TaskName $tn
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        $done = $false
        while ($sw.Elapsed.TotalSeconds -lt $MaxSec) {
            if (Test-Path -LiteralPath $flag) { $done = $true; break }
            Start-Sleep -Seconds 2
        }
        $sw.Stop()
        if (-not $done) { try { Stop-ScheduledTask -TaskName $tn -EA SilentlyContinue } catch {} }
        try { Unregister-ScheduledTask -TaskName $tn -Confirm:$false -EA SilentlyContinue } catch {}
        Log "  [S1-BRIDGE:$TaskTag] Selesai dalam $([int]$sw.Elapsed.TotalSeconds)s (Done=$done)"
        return $done
    } else {
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = "powershell.exe"
        $psi.Arguments = "-NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$ScriptPath`" $ArgsString"
        $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
        $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        $p = [System.Diagnostics.Process]::Start($psi)
        $tO = $p.StandardOutput.ReadToEndAsync(); $tE = $p.StandardError.ReadToEndAsync()
        $ex = $p.WaitForExit($MaxSec * 1000)
        $sw.Stop()
        if (-not $ex) { try { $p.Kill() } catch {} }
        $outTxt = if ($ex) { try { $tO.GetAwaiter().GetResult() } catch { "" } } else { "" }
        try { $p.Dispose() } catch {}
        foreach ($ln in ($outTxt -split "`r?`n")) {
            if ($ln -match 'Jendela|EVALUASI|FIX-VIEW|SKIP-START-VM|RULE PATEN|SELESAI|WARN|ERROR') {
                [Console]::WriteLine("    " + $ln.Trim())
            }
        }
        Log "  [S1-DIRECT:$TaskTag] Selesai dalam $([int]$sw.Elapsed.TotalSeconds)s (Exited=$ex)"
        return $ex
    }
}

# === PLAN 36 VM / 4 ROOM BERSIH & BEBAS BENTROK ===
$rooms = @(
    @{ Room = 1; Folder = "VM KE 1"; Ch = "062"; Pw = "2060"; Slots = @(1..8);   TbSlot = 9  }
    @{ Room = 2; Folder = "VM KE 1"; Ch = "065"; Pw = "1716"; Slots = @(10..17); TbSlot = 18 }
    @{ Room = 3; Folder = "VM KE 1"; Ch = "063"; Pw = "8468"; Slots = @(19..26); TbSlot = 27 }
    @{ Room = 4; Folder = "VM KE 2"; Ch = "067"; Pw = "4552"; Slots = @(28..35); TbSlot = 36 }
)

$slotPlan = New-Object 'System.Collections.Generic.List[object]'
foreach ($rm in $rooms) {
    $kJob = "BUNDIR JOB public $($rm.Ch) PW$($rm.Pw) UXP UPN JOIN LOG 3R LIMIT M11"
    $kTb  = "BUNDIR TB1 public $($rm.Ch) PW$($rm.Pw) 32R JP9 DLY6 OPS"
    foreach ($s in $rm.Slots) {
        $slotPlan.Add([PSCustomObject]@{ Slot = $s; Name = "VM $s"; Kode = $kJob; Room = $rm.Room; Folder = $rm.Folder; Role = "JOB" })
    }
    $slotPlan.Add([PSCustomObject]@{ Slot = $rm.TbSlot; Name = "VM $($rm.TbSlot) TB"; Kode = $kTb; Room = $rm.Room; Folder = $rm.Folder; Role = "TB" })
}

Log "============================================================================"
Log "  FIX_FLEKSIBEL7_4ROOM v1.0 | PC=$env:COMPUTERNAME | 36 VM / 4 ROOM"
Log "  R1: public 062 PW2060 | R2: public 065 PW1716"
Log "  R3: public 063 PW8468 | R4: public 067 PW4552"
Log "============================================================================"

# Parse inventory.vmls untuk peta path .vmx, UUID, guestOS, dan UUID folder existing
$entries = @{}
foreach ($ln in [System.IO.File]::ReadAllLines($invPath, $ansiEnc)) {
    if ($ln -match '^(vmlist\d+)\.([A-Za-z0-9_]+)\s*=\s*"(.*)"\s*$') {
        if (-not $entries.ContainsKey($Matches[1])) { $entries[$Matches[1]] = @{} }
        $entries[$Matches[1]][$Matches[2]] = $Matches[3]
    }
}
$folderUuids = @{}
foreach ($e in $entries.Values) {
    if (($e["Type"] -eq "2" -or [string]$e["config"] -match '^folder') -and $e["DisplayName"] -and [string]$e["UUID"] -match '^folder:') {
        $folderUuids[[string]$e["DisplayName"]] = [string]$e["UUID"]
    }
}

$vmBySlot = @{}
foreach ($e in $entries.Values) {
    $cfg = ([string]$e["config"]).Trim() -replace '\\\\', '\'
    if (-not $cfg.EndsWith(".vmx", [System.StringComparison]::OrdinalIgnoreCase)) { continue }
    if (-not (Test-Path -LiteralPath $cfg)) { continue }
    $fp = [System.IO.Path]::GetFullPath($cfg)
    $slot = Get-VmxPathSlot $fp
    $uu = [string]$e["UUID"]; $guest = "windows7"
    try {
        foreach ($vl in [System.IO.File]::ReadAllLines($fp, $ansiEnc)) {
            if ($vl -match '^\s*uuid\.bios\s*=\s*"([^"]*)"' -and -not $uu) { $uu = $Matches[1].Trim() }
            elseif ($vl -match '^\s*guestOS\s*=\s*"([^"]*)"') { $guest = $Matches[1].Trim() }
        }
    } catch {}
    $vmBySlot[$slot] = [PSCustomObject]@{ Slot = $slot; Path = $fp; OldName = [string]$e["DisplayName"]; Uuid = $uu; Guest = (Get-GuestIndexLabel $guest) }
}

$allPlanVms = New-Object 'System.Collections.Generic.List[object]'
foreach ($sp in $slotPlan) {
    if (-not $vmBySlot.ContainsKey($sp.Slot)) { Log "[FATAL] Slot VM #$($sp.Slot) tidak ditemukan di inventory.vmls!"; exit 1 }
    $vo = $vmBySlot[$sp.Slot]
    $allPlanVms.Add([PSCustomObject]@{
        Slot    = $sp.Slot
        Path    = $vo.Path
        OldName = $vo.OldName
        NewName = $sp.Name
        Kode    = $sp.Kode
        Room    = $sp.Room
        Folder  = $sp.Folder
        Role    = $sp.Role
        Uuid    = $vo.Uuid
        Guest   = $vo.Guest
    })
}

$tmpEmpty = Join-Path $tmpWork "empty_kode.tmp"
[System.IO.File]::WriteAllText($tmpEmpty, "", [System.Text.Encoding]::ASCII)

function Sync-GuestKode([object]$v, [switch]$CleanSrpAlways) {
    $rList = Invoke-Vmrun ("-T ws -gu Administrator -gp `"`" listDirectoryInGuest `"$($v.Path)`" `"C:\\`"") 12000
    if ($rList.ExitCode -ne 0) { return [PSCustomObject]@{ Status = "ERR_LIST"; Changed = $false; Detail = "ec=$($rList.ExitCode)" } }
    $existingCodes = @($rList.Out -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { Is-CandidateCodeName $_ })
    if ($CleanSrpAlways) {
        $null = Invoke-Vmrun ("-T ws -gu Administrator -gp `"`" deleteFileInGuest `"$($v.Path)`" `"C:\Ssc\SRP`"") 6000
    }
    if ($existingCodes.Count -eq 1 -and $existingCodes[0] -ceq $v.Kode) {
        return [PSCustomObject]@{ Status = "OK_SAME"; Changed = $false; Detail = $v.Kode }
    }
    $null = Invoke-Vmrun ("-T ws -gu Administrator -gp `"`" deleteFileInGuest `"$($v.Path)`" `"C:\Ssc\SRP`"") 6000
    foreach ($ec in $existingCodes) {
        $del = Invoke-Vmrun ("-T ws -gu Administrator -gp `"`" deleteFileInGuest `"$($v.Path)`" `"C:\$ec`"") 10000
        if ($del.ExitCode -ne 0) {
            $null = Invoke-Vmrun ("-T ws -gu Administrator -gp `"`" deleteDirectoryInGuest `"$($v.Path)`" `"C:\$ec`"") 10000
        }
    }
    $cp = Invoke-Vmrun ("-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$($v.Path)`" `"$tmpEmpty`" `"C:\$($v.Kode)`"") 12000
    if ($cp.ExitCode -eq 0) {
        return [PSCustomObject]@{ Status = "UPDATED"; Changed = $true; Detail = ("[$($existingCodes -join ', ')] -> '$($v.Kode)'") }
    }
    return [PSCustomObject]@{ Status = "ERR_COPY"; Changed = $false; Detail = "ec=$($cp.ExitCode)" }
}

# ============================================================================
# [1/5] UPDATE FILE KODE C:\ PADA SELURUH VM YANG SEDANG MENYALA (SEBELUM STOP)
# ============================================================================
$runSet1 = Get-RunningVmxSet
Log "[1/5] Menyamakan kode C:\ pada $($runSet1.Count)/36 VM yang sedang menyala (0% ubah ID)..."
$p1Ok = 0; $p1Upd = 0; $p1Off = 0; $p1Err = 0
foreach ($v in $allPlanVms) {
    if (-not $runSet1.Contains($v.Path)) { $p1Off++; continue }
    $res = Sync-GuestKode $v -CleanSrpAlways
    if ($res.Status -eq "OK_SAME") { $p1Ok++ }
    elseif ($res.Status -eq "UPDATED") { $p1Upd++; Log "  [KODE R$($v.Room)] $($v.NewName) (#$($v.Slot)): $($res.Detail)" }
    else { $p1Err++; Log "  [WARN R$($v.Room)] $($v.NewName) (#$($v.Slot)): $($res.Status) $($res.Detail)" }
}
Log "[1/5] Selesai Phase 1: Same=$p1Ok | Updated=$p1Upd | Off(nanti Phase 4)=$p1Off | Err=$p1Err"

# ============================================================================
# [2/5] STOP BERSIH SEMUA VM -> TUTUP GUI -> RENAME 36 .VMX + GOLDEN INVENTORY
# ============================================================================
Log "[2/5] Mematikan semua VM menyala secara paralel (batch 8 soft -> hard) agar rename displayName 100% permanen..."
$runningNow = @($allPlanVms | Where-Object { (Get-RunningVmxSet).Contains($_.Path) })
for ($i = 0; $i -lt $runningNow.Count; $i += 8) {
    $eI = [Math]::Min($i + 7, $runningNow.Count - 1)
    $batch = @($runningNow[$i..$eI])
    $procs = @()
    foreach ($bv in $batch) {
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $vmrun; $psi.Arguments = "-T ws stop `"$($bv.Path)`" soft"
        $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
        $procs += [System.Diagnostics.Process]::Start($psi)
    }
    $swStop = [System.Diagnostics.Stopwatch]::StartNew()
    while ($swStop.Elapsed.TotalSeconds -lt 14) {
        if (@($procs | Where-Object { -not $_.HasExited }).Count -eq 0) { break }
        Start-Sleep -Milliseconds 500
    }
    foreach ($pr in $procs) { try { if (-not $pr.HasExited) { $pr.Kill() }; $pr.Dispose() } catch {} }
}
Start-Sleep -Seconds 3
$stillRun = @(Get-RunningVmxSet)
if ($stillRun.Count -gt 0) {
    Log "  Masih ada $($stillRun.Count) VM menyala -> stop hard paralel..."
    $procsH = @()
    foreach ($vp in $stillRun) {
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $vmrun; $psi.Arguments = "-T ws stop `"$vp`" hard"
        $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
        $procsH += [System.Diagnostics.Process]::Start($psi)
    }
    $swH = [System.Diagnostics.Stopwatch]::StartNew()
    while ($swH.Elapsed.TotalSeconds -lt 15) {
        if (@($procsH | Where-Object { -not $_.HasExited }).Count -eq 0) { break }
        Start-Sleep -Milliseconds 500
    }
    foreach ($pr in $procsH) { try { if (-not $pr.HasExited) { $pr.Kill() }; $pr.Dispose() } catch {} }
    Start-Sleep -Seconds 2
}
# Paksa bersihkan sisa vmware-vmx jika masih membandel
foreach ($zp in @(Get-Process -Name "vmware-vmx", "vmware-vmx-debug" -EA SilentlyContinue)) {
    try { Stop-Process -Id $zp.Id -Force -EA SilentlyContinue } catch {}
}
Start-Sleep -Seconds 2
Log "  VM menyala saat ini: $((Get-RunningVmxSet).Count) (target 0)."

# Tutup GUI vmware.exe saat 0 VM menyala & reset session tabs lama
Set-DisconnectSafePreferences -ResetSessionTabs
foreach ($gp in @(Get-Process -Name "vmware" -EA SilentlyContinue)) { try { $null = $gp.CloseMainWindow() } catch {} }
Start-Sleep -Seconds 2
foreach ($gp in @(Get-Process -Name "vmware", "vmware-tray", "vmrun" -EA SilentlyContinue)) {
    try { Stop-Process -Id $gp.Id -Force -EA SilentlyContinue } catch {}
}
Start-Sleep -Seconds 1

# Tulis displayName permanen ke 36 .vmx + bersihkan lock & heal .vmxf SEBELUM membuka GUI!
$renOk = 0; $cleanLocks = 0; $healedVmxf = 0
foreach ($v in $allPlanVms) {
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
        $renOk++
    } catch {
        Log "  [ERR VMX] $($v.NewName): $($_.Exception.Message)"
    }
    try {
        $vDir = Split-Path -Parent $v.Path
        foreach ($lf in @(Get-ChildItem -LiteralPath $vDir -Force -EA SilentlyContinue | Where-Object { $_.Name -match '(?i)\.(lck|vmss|vmx~)$' })) {
            Remove-Item -LiteralPath $lf.FullName -Recurse -Force -EA SilentlyContinue
            $cleanLocks++
        }
        foreach ($xf in @(Get-ChildItem -LiteralPath $vDir -File -Force -EA SilentlyContinue | Where-Object { $_.Extension -ieq '.vmxf' })) {
            $xRaw = [System.IO.File]::ReadAllText($xf.FullName, [System.Text.Encoding]::UTF8)
            $xIdx = $xRaw.IndexOf("</Foundry>", [System.StringComparison]::OrdinalIgnoreCase)
            if ($xIdx -gt 0) {
                $xClean = $xRaw.Substring(0, $xIdx + "</Foundry>".Length) + "`r`n"
                if ($xRaw.Trim() -ne $xClean.Trim()) {
                    [System.IO.File]::WriteAllText($xf.FullName, $xClean, $utf8NoBom)
                    $healedVmxf++
                }
            }
        }
    } catch {}
}

# Rebuild inventory.vmls & inventory_golden.vmls (VM KE 1 = 27 VM urut 1..27 | VM KE 2 = 9 VM urut 28..36)
$f1Uuid = if ($folderUuids.ContainsKey("VM KE 1")) { $folderUuids["VM KE 1"] } else { "folder:52 11 22 33 44 55 66 77-88 99 aa bb cc dd ee 01" }
$f2Uuid = if ($folderUuids.ContainsKey("VM KE 2")) { $folderUuids["VM KE 2"] } else { "folder:52 11 22 33 44 55 66 77-88 99 aa bb cc dd ee 02" }

$f1Vms = @($allPlanVms | Where-Object { $_.Folder -eq "VM KE 1" })
$f2Vms = @($allPlanVms | Where-Object { $_.Folder -eq "VM KE 2" })

$sb = New-Object System.Text.StringBuilder
[void]$sb.AppendLine('.encoding = "windows-1252"')
[void]$sb.AppendLine('vmlist1.config = "folder1"')
[void]$sb.AppendLine('vmlist1.Type = "2"')
[void]$sb.AppendLine('vmlist1.DisplayName = "VM KE 1"')
[void]$sb.AppendLine('vmlist1.ParentID = "0"')
[void]$sb.AppendLine('vmlist1.ItemID = "1"')
[void]$sb.AppendLine('vmlist1.SeqID = "0"')
[void]$sb.AppendLine('vmlist1.IsFavorite = "FALSE"')
[void]$sb.AppendLine(('vmlist1.UUID = "{0}"' -f $f1Uuid))
[void]$sb.AppendLine('vmlist1.Expanded = "TRUE"')

[void]$sb.AppendLine('vmlist2.config = "folder2"')
[void]$sb.AppendLine('vmlist2.Type = "2"')
[void]$sb.AppendLine('vmlist2.DisplayName = "VM KE 2"')
[void]$sb.AppendLine('vmlist2.ParentID = "0"')
[void]$sb.AppendLine('vmlist2.ItemID = "2"')
[void]$sb.AppendLine('vmlist2.SeqID = "1"')
[void]$sb.AppendLine('vmlist2.IsFavorite = "FALSE"')
[void]$sb.AppendLine(('vmlist2.UUID = "{0}"' -f $f2Uuid))
[void]$sb.AppendLine('vmlist2.Expanded = "TRUE"')

$nextId = 3
$indexItems = New-Object 'System.Collections.Generic.List[object]'
$seq1 = 0
foreach ($v in $f1Vms) {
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
$seq2 = 0
foreach ($v in $f2Vms) {
    $id = $nextId++
    [void]$sb.AppendLine(('vmlist{0}.config = "{1}"' -f $id, $v.Path))
    [void]$sb.AppendLine(('vmlist{0}.DisplayName = "{1}"' -f $id, $v.NewName))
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
    [System.IO.File]::WriteAllLines((Join-Path $hostDir "active_vms_snapshot.txt"), @($allPlanVms | ForEach-Object { $_.Path }), $utf8NoBom)
}
# Bersihkan stale .pong lama agar nama lama (DYGI-8035 dll) tidak nyangkut
$cleanedPongs = 0
if (Test-Path -LiteralPath $pongsDir) {
    foreach ($pf in @(Get-ChildItem -LiteralPath $pongsDir -Filter "*.pong" -EA SilentlyContinue)) {
        try { Remove-Item -LiteralPath $pf.FullName -Force -EA SilentlyContinue; $cleanedPongs++ } catch {}
    }
}
Log "[2/5] Rename .vmx=$renOk/36 | Locks dibersihkan=$cleanLocks | .vmxf=$healedVmxf | Pongs lama dibersihkan=$cleanedPongs | inventory.vmls & golden terkunci!"

# ============================================================================
# [3/5] WORKSTATION SOP v9.5 PRESTART (2 JENDELA) + WAVE START 36/36 VM
# ============================================================================
Log "[3/5] Membuka GUI Workstation SOP v9.5 (2 Jendela: VM KE 1 [27 VM] + VM KE 2 [9 VM], Small Thumbnails) saat 0 VM menyala..."
$sopLocal = Join-Path $tmpWork "OPEN_VM_SOP.ps1"
$sopReady = $false
try {
    $wc = New-Object System.Net.WebClient
    $wc.Headers.Add("User-Agent", "PB-Command-Center/FLX7Reorg")
    try { $wc.DownloadFile($OpenVmUrl, $sopLocal) } finally { $wc.Dispose() }
    if ((Test-Path -LiteralPath $sopLocal) -and (Get-Item -LiteralPath $sopLocal).Length -gt 20000) {
        try { if (Test-Path -LiteralPath $hostDir) { Copy-Item -LiteralPath $sopLocal -Destination (Join-Path $hostDir "OPEN_VM_V85.ps1") -Force -EA SilentlyContinue } } catch {}
        $sopReady = Invoke-ScriptInteractive -ScriptPath $sopLocal -ArgsString "-SkipStartVm -NoPrompt" -MaxSec 135 -TaskTag "PreStartGui"
    }
} catch {
    Log "  [WARN] Gagal download OpenVM SOP: $($_.Exception.Message)"
}

Log "[3B/5] Menyalakan 36 VM secara bertahap (4 Gelombang x 9 VM / per Room, Anti-SSD & Anti-Zombie)..."
$phaseBStart = Get-Date
function Test-LogFresh([string]$vPath, [datetime]$sinceDt) {
    try {
        $vl = Join-Path (Split-Path -Parent $vPath) "vmware.log"
        return ((Test-Path -LiteralPath $vl) -and ((Get-Item -LiteralPath $vl).LastWriteTime -ge $sinceDt.AddSeconds(-5)))
    } catch { return $false }
}
function Kill-ZombieVmx([string]$vPath) {
    try {
        $norm = [System.IO.Path]::GetFullPath($vPath)
        foreach ($zp in @(Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe'" -EA SilentlyContinue)) {
            if ([string]$zp.CommandLine -and ([string]$zp.CommandLine).IndexOf($norm, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) {
                Stop-Process -Id $zp.ProcessId -Force -EA SilentlyContinue
            }
        }
    } catch {}
}

$stOk = 0
$failedList = New-Object 'System.Collections.Generic.List[object]'
for ($rNum = 1; $rNum -le 4; $rNum++) {
    $wave = @($allPlanVms | Where-Object { $_.Room -eq $rNum })
    $wTimeout = if ($rNum -eq 4) { 120000 } else { 90000 }
    Log "  [GELOMBANG $rNum/4 — ROOM $rNum] Menyalakan $($wave.Count) VM ($($wave[0].NewName) .. $($wave[-1].NewName))..."
    foreach ($v in $wave) {
        $started = $false; $lastErr = ""
        for ($try = 1; $try -le 2; $try++) {
            $rs = Get-RunningVmxSet
            if ($rs.Contains($v.Path) -and (Test-LogFresh $v.Path $phaseBStart)) { $started = $true; break }
            $attStart = Get-Date
            $res = Invoke-Vmrun ("-T ws start `"$($v.Path)`" nogui") $wTimeout
            if (($res.ExitCode -eq 0 -and $res.Out -notmatch 'Error:') -or $res.Out -match 'already running|is powered on') { $started = $true; break }
            Start-Sleep -Milliseconds 1500
            $rs2 = Get-RunningVmxSet
            if ($rs2.Contains($v.Path) -and (Test-LogFresh $v.Path $attStart)) { $started = $true; break }
            if ($res.ExitCode -eq -999 -and $rs2.Contains($v.Path) -and (-not (Test-LogFresh $v.Path $attStart))) {
                Kill-ZombieVmx $v.Path
                Start-Sleep -Seconds 2
            }
            $lastErr = ($res.Out -replace '\r?\n', ' ').Trim()
            if ($try -eq 1) { Start-Sleep -Seconds 3 }
        }
        if ($started) { $stOk++ }
        else { $failedList.Add($v); Log "    [WARN] Gagal sementara $($v.NewName): $lastErr" }
        Start-Sleep -Milliseconds $(if ($rNum -eq 4) { 3000 } else { 2000 })
    }
    Log "  [GELOMBANG $rNum/4 SELESAI] Menyala: $((Get-RunningVmxSet).Count)/36 VM"
    if ($rNum -lt 4) { Start-Sleep -Seconds 22 }
}

# Retry sweep jika ada VM gagal/drop
$pending = @($allPlanVms | Where-Object { -not ((Get-RunningVmxSet).Contains($_.Path) -and (Test-LogFresh $_.Path $phaseBStart)) })
if ($pending.Count -gt 0) {
    Log "  [RETRY SWEEP] Menyalakan ulang $($pending.Count) VM yang belum aktif..."
    Start-Sleep -Seconds 15
    foreach ($pv in $pending) {
        if ((Get-RunningVmxSet).Contains($pv.Path) -and (Test-LogFresh $pv.Path $phaseBStart)) { continue }
        if ((Get-RunningVmxSet).Contains($pv.Path)) { Kill-ZombieVmx $pv.Path; Start-Sleep -Seconds 2 }
        $res = Invoke-Vmrun ("-T ws start `"$($pv.Path)`" nogui") 120000
        Log "    [RETRY] $($pv.NewName) -> ec=$($res.ExitCode)"
        Start-Sleep -Seconds 4
    }
}
Log "[3/5] Total VM menyala: $((Get-RunningVmxSet).Count)/36"

# ============================================================================
# [4/5] ENFORCE KODE C:\ PADA VM 32..35 (YG SEBELUMNYA OFF) + AUDIT 36/36 VM
# ============================================================================
Log "[4/5] Menunggu 45 detik agar seluruh VM (terutama Room 4 / VM 32..35) selesai boot & VMware Tools siap..."
Start-Sleep -Seconds 45

$stopBat = Join-Path $tmpWork "flx7_stop.bat"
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

$launchVbs = Join-Path $tmpWork "flx7_launch.vbs"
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

# Pastikan seluruh 36 VM punya kode C:\ 100% seragam (terutama VM 32..35 yang baru menyala!)
$needRelaunch = New-Object 'System.Collections.Generic.List[object]'
$unchecked = New-Object 'System.Collections.Generic.List[object]'
foreach ($v in $allPlanVms) { $unchecked.Add($v) }

for ($pass = 1; $pass -le 3 -and $unchecked.Count -gt 0; $pass++) {
    if ($pass -gt 1) {
        Log "  [PASS #$pass] Menunggu 18 detik untuk $($unchecked.Count) VM yang Tools-nya masih booting..."
        Start-Sleep -Seconds 18
    }
    $nextUnchecked = New-Object 'System.Collections.Generic.List[object]'
    foreach ($v in $unchecked) {
        $res = Sync-GuestKode $v
        if ($res.Status -eq "OK_SAME") {
            if ($v.Slot -ge 32 -and $v.Slot -le 35) { Log "  [R4 OK] $($v.NewName): $($res.Detail)" }
        } elseif ($res.Status -eq "UPDATED") {
            Log "  [POST-BOOT KODE FIXED] $($v.NewName): $($res.Detail)"
            $needRelaunch.Add($v)
        } else {
            $nextUnchecked.Add($v)
        }
    }
    $unchecked = $nextUnchecked
}
if ($unchecked.Count -gt 0) {
    Log "  [WARN] $($unchecked.Count) VM belum merespons guest tools: $(($unchecked | ForEach-Object { $_.NewName }) -join ', ')"
}

# Cek isi C:\ID\idpw.txt pada VM 32..35 agar terkonfirmasi 100% terisi ID!
foreach ($v in @($allPlanVms | Where-Object { $_.Slot -ge 32 -and $_.Slot -le 35 })) {
    $tmpId = Join-Path $tmpWork ("id_" + $v.Slot + ".txt")
    $rId = Invoke-Vmrun ("-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$($v.Path)`" `"C:\ID\idpw.txt`" `"$tmpId`"") 10000
    $idTxt = if ($rId.ExitCode -eq 0 -and (Test-Path -LiteralPath $tmpId)) {
        (@([System.IO.File]::ReadAllLines($tmpId) | Where-Object { $_.Trim() -ne "" } | Select-Object -First 2) -join " ; ")
    } else { "[UNREADABLE ec=$($rId.ExitCode)]" }
    Log "  [ID CHECK R4] $($v.NewName) -> ID=[$idTxt]"
}

# Restart MacroRecorder + PB khusus VM yang kodenya baru diubah pasca-boot (VM 32..35)
if ($needRelaunch.Count -gt 0) {
    Log "  [4B] Menjalankan ulang MacroRecorder + PB pada $($needRelaunch.Count) VM yang baru diperbarui kodenya..."
    foreach ($v in $needRelaunch) {
        $null = Invoke-Vmrun ("-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$($v.Path)`" `"$stopBat`" `"C:\Windows\Temp\flx7_stop.bat`"") 10000
        $null = Invoke-Vmrun ("-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$($v.Path)`" `"$launchVbs`" `"C:\Windows\Temp\flx7_launch.vbs`"") 10000
        $null = Invoke-Vmrun ("-T ws -gu Administrator -gp `"`" runProgramInGuest `"$($v.Path)`" `"C:\Windows\System32\cmd.exe`" /c `"C:\Windows\Temp\flx7_stop.bat`"") 12000
    }
    Start-Sleep -Seconds 2
    foreach ($v in $needRelaunch) {
        $lr = Invoke-Vmrun ("-T ws -gu Administrator -gp `"`" runProgramInGuest `"$($v.Path)`" -noWait -interactive `"C:\Windows\System32\wscript.exe`" //nologo `"C:\Windows\Temp\flx7_launch.vbs`"") 12000
        Log "    [RELAUNCH] $($v.NewName) -> ec=$($lr.ExitCode)"
    }
}

# ============================================================================
# [5/5] RULE PATEN GUI POSTSTART (36/36 THUMBNAIL LIVE, 0 BLACK SCREEN!)
# ============================================================================
Log "[5/5] Menjalankan Rule Paten GUI PostStart (verifikasi 2 Jendela & 36/36 thumbnail LIVE)..."
try {
    $rpLocal = Join-Path $tmpWork "ENFORCE_GUI_LIVE_RULE_PATEN.ps1"
    $wcRp = New-Object System.Net.WebClient
    $wcRp.Headers.Add("User-Agent", "PB-Command-Center/FLX7RulePaten")
    try { $wcRp.DownloadFile($RulePatenGuiUrl, $rpLocal) } finally { $wcRp.Dispose() }
    if (Test-Path -LiteralPath $rpLocal) {
        $forceFv = if (-not $sopReady) { 1 } else { 0 }
        & powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $rpLocal -Phase PostStart -ForceFixView $forceFv -TimeoutSec 240
    }
} catch {
    Log "  [WARN] Rule Paten PostStart: $($_.Exception.Message)"
}

try { if (Test-Path -LiteralPath $tmpWork) { Remove-Item -LiteralPath $tmpWork -Recurse -Force -EA SilentlyContinue } } catch {}

$finalRun = (Get-RunningVmxSet).Count
$guiCnt = @(Get-Process -Name "vmware" -EA SilentlyContinue).Count
Log "============================================================================"
Log "  SELESAI FIX_FLEKSIBEL7_4ROOM | Running=$finalRun/36 | GUI=$guiCnt | PostBootFixed=$($needRelaunch.Count)"
Log "============================================================================"
exit 0
