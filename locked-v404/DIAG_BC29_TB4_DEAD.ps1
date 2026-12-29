<#
.SYNOPSIS
    DIAG_BC29_TB4_DEAD.ps1 — 100% Read-Only Forensic Diagnostic untuk menyelidiki VM mati (khususnya VM TB 4 / VM 36) di PC BC 29.
    Zero perubahan, zero start/stop VM, zero sentuh GUI.
#>
$ErrorActionPreference = "Continue"
function Log([string]$m) { [Console]::WriteLine($m) }

$docsDir = [Environment]::GetFolderPath("MyDocuments")
$appData = [Environment]::GetFolderPath("ApplicationData")
$botDir  = Join-Path $docsDir "VMwareBot"
$hostDir = Join-Path $botDir "Host"
$wdDir   = Join-Path $botDir "Watchdog"

Log "============================================================================"
Log "  DIAG_BC29_TB4_DEAD (READ-ONLY) @ $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')"
Log "  HOST=$env:COMPUTERNAME | USER=$(whoami)"
Log "============================================================================"

# 1. Host RAM / Commit / Pagefile / Procs
Log "`n--- [1] HOST MEMORY, COMMIT CHARGE & PROCESSES ---"
try {
    $os = Get-CimInstance Win32_OperatingSystem -EA SilentlyContinue
    if ($os) {
        $totRam = [math]::Round($os.TotalVisibleMemorySize / 1024, 1)
        $freeRam = [math]::Round($os.FreePhysicalMemory / 1024, 1)
        $usedRam = [math]::Round($totRam - $freeRam, 1)
        $ramPct = [math]::Round(($usedRam / $totRam) * 100, 1)
        $totVirt = [math]::Round($os.TotalVirtualMemorySize / 1024, 1)
        $freeVirt = [math]::Round($os.FreeVirtualMemory / 1024, 1)
        $usedVirt = [math]::Round($totVirt - $freeVirt, 1)
        $virtPct = [math]::Round(($usedVirt / $totVirt) * 100, 1)
        Log "  RAM    : ${usedRam} / ${totRam} MB (${ramPct}% used, free=${freeRam} MB)"
        Log "  COMMIT : ${usedVirt} / ${totVirt} MB (${virtPct}% used, free=${freeVirt} MB)"
    }
    foreach ($pf in @(Get-CimInstance Win32_PageFileUsage -EA SilentlyContinue)) {
        Log "  PAGEFILE: $($pf.Name) | Alloc=$($pf.AllocatedBaseSize)MB | Cur=$($pf.CurrentUsage)MB | Peak=$($pf.PeakUsage)MB"
    }
} catch { Log "  [MEM ERR] $_" }

foreach ($pn in @("vmware", "vmware-vmx", "HostSheetBridge", "VMwareWatchdog")) {
    $ps = @(Get-Process -Name $pn -EA SilentlyContinue)
    $startTimes = ($ps | Select-Object -First 4 | ForEach-Object { try { "$($_.Id)@$($_.StartTime.ToString('HH:mm:ss'))" } catch { "$($_.Id)" } }) -join ", "
    Log "  PROC ${pn}: count=$($ps.Count) [$startTimes]"
}

# 2. Running VMX vs Inventory
Log "`n--- [2] RUNNING VMX vs INVENTORY.VMLS ---"
$runningSet = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
try {
    foreach ($p in @(Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe'" -EA SilentlyContinue)) {
        $cmd = [string]$p.CommandLine
        if ($cmd -match '"([^"]+\.vmx)"') {
            [void]$runningSet.Add([System.IO.Path]::GetFullPath($Matches[1]))
        } elseif ($cmd -match '([^\s"]+\.vmx)') {
            [void]$runningSet.Add([System.IO.Path]::GetFullPath($Matches[1]))
        }
    }
} catch { Log "  [WMI ERR] $_" }
Log "  Running vmware-vmx paths: $($runningSet.Count)"

$invPath = Join-Path $appData "VMware\inventory.vmls"
$deadVms = @()
$invAllVms = @()
if (Test-Path -LiteralPath $invPath) {
    $byId = @{}
    foreach ($ln in [System.IO.File]::ReadAllLines($invPath, [System.Text.Encoding]::Default)) {
        if ($ln -match '^\s*(vmlist\d+)\.(\w+)\s*=\s*"([^"]*)"') {
            $k = $Matches[1]; $p = $Matches[2]; $v = $Matches[3]
            if (-not $byId.ContainsKey($k)) { $byId[$k] = @{} }
            $byId[$k][$p] = $v
        }
    }
    $folderNames = @{}
    foreach ($kv in $byId.GetEnumerator()) {
        $props = $kv.Value
        $cfg = [string]$props['config']
        $typ = [string]$props['Type']
        $iid = [string]$props['ItemID']
        $dsp = [string]$props['DisplayName']
        if (($typ -eq '2' -or $cfg -like 'folder*' -or [string]::IsNullOrEmpty($cfg)) -and $iid) {
            $folderNames[$iid] = $dsp
        }
    }
    foreach ($vk in ($byId.Keys | Sort-Object { if ($_ -match '(\d+)') { [int]$Matches[1] } else { 999 } })) {
        $props = $byId[$vk]
        $cfg = ([string]$props['config']) -replace '\\\\', '\'
        if ([string]::IsNullOrEmpty($cfg) -or -not $cfg.EndsWith('.vmx', [System.StringComparison]::OrdinalIgnoreCase)) { continue }
        $full = $cfg
        try { $full = [System.IO.Path]::GetFullPath($cfg) } catch {}
        $pid2 = [string]$props['ParentID']
        $fname = if ($pid2 -and $folderNames.ContainsKey($pid2)) { $folderNames[$pid2] } else { "(root)" }
        $disp = [string]$props['DisplayName']
        $isRun = $runningSet.Contains($full)
        $obj = [PSCustomObject]@{ Key=$vk; Folder=$fname; Display=$disp; Path=$full; Exists=(Test-Path -LiteralPath $full); Running=$isRun }
        $invAllVms += $obj
        if (-not $isRun) { $deadVms += $obj }
    }
}
Log "  Inventory total VMs: $($invAllVms.Count) | DEAD (not running): $($deadVms.Count)"
foreach ($dv in $deadVms) {
    Log "  [DEAD] $($dv.Key) | Folder='$($dv.Folder)' | Display='$($dv.Display)' | Exists=$($dv.Exists) | Path=$($dv.Path)"
}

# 3. Deep forensic inspection of each DEAD VM
Log "`n--- [3] DEEP FORENSIC INSPECTION OF DEAD VM(S) ---"
foreach ($dv in $deadVms) {
    if (-not $dv.Exists) { continue }
    $vmDir = Split-Path -Parent $dv.Path
    Log "`n  >>> VM: $($dv.Display) | Dir: $vmDir <<<"
    Log "  [Files in VM dir]"
    foreach ($it in @(Get-ChildItem -LiteralPath $vmDir -Force -EA SilentlyContinue | Sort-Object LastWriteTime -Descending)) {
        $sz = if ($it.PSIsContainer) { "<DIR>" } else { "$($it.Length) B" }
        Log ("    {0,-12} {1}  {2}" -f $sz, $it.LastWriteTime.ToString("yyyy-MM-dd HH:mm:ss"), $it.Name)
    }
    $redoCount = @(Get-ChildItem -LiteralPath $vmDir -Filter "*-000*.vmdk" -EA SilentlyContinue).Count
    Log "  [Redo logs count]: $redoCount"

    Log "  [Key .vmx settings]"
    foreach ($ln in [System.IO.File]::ReadAllLines($dv.Path)) {
        if ($ln -match '^\s*(displayName|memsize|numvcpus|svga\.|mks\.|cleanShutdown|softPowerOff|checkpoint\.|vmx\.|mainMem\.|MemTrimRate|sched\.mem)') {
            Log "    $ln"
        }
    }

    foreach ($logName in @("vmware.log", "vmware-0.log")) {
        $lp = Join-Path $vmDir $logName
        if (-not (Test-Path -LiteralPath $lp)) { continue }
        $lfi = Get-Item -LiteralPath $lp
        Log "`n  [$logName | $($lfi.Length) B | LastWrite=$($lfi.LastWriteTime.ToString('yyyy-MM-dd HH:mm:ss'))]"
        $allLines = @([System.IO.File]::ReadAllLines($lp))
        Log "    TotalLines=$($allLines.Count)"
        if ($allLines.Count -gt 0) {
            Log "    FirstLine: $($allLines[0])"
            Log "    LastLine : $($allLines[$allLines.Count - 1])"
        }
        if ($logName -eq "vmware.log") {
            Log "    --- Matching Error/Crash/Power/OOM/MKS/Exit lines in vmware.log (max 60) ---"
            $hits = @($allLines | Where-Object { $_ -match '(?i)(panic|unrecoverable|exception|access violation|coreDump|backtrace|out of memory|cannot allocate|oom|mks|svga|poweroff|power off|softpoweroff|hardpoweroff|cleanShutdown|vmx exit|terminat|fatal|abort|error|fail|shutdown|suspend|reset|vix|signal|kill|host memory|pagefile|commit|vram|dx11|d3d|wddm)' } | Select-Object -Last 60)
            foreach ($h in $hits) { Log "      $h" }
            Log "    --- Last 80 lines of vmware.log ---"
            foreach ($tl in ($allLines | Select-Object -Last 80)) { Log "      $tl" }
        }
    }
}

# 4. Watchdog logs & config
Log "`n--- [4] WATCHDOG CONFIG & LOGS ---"
$wdCfg = Join-Path $wdDir "config.ini"
if (Test-Path -LiteralPath $wdCfg) {
    Log "  [Watchdog config.ini]"
    foreach ($l in (Get-Content -LiteralPath $wdCfg -EA SilentlyContinue | Where-Object { $_ -notmatch '^\s*#' -and $_.Trim() -ne '' })) {
        Log "    $l"
    }
}
$wdLog = Join-Path $wdDir "watchdog.log"
if (Test-Path -LiteralPath $wdLog) {
    $wfi = Get-Item -LiteralPath $wdLog
    Log "  [watchdog.log | $($wfi.Length) B | LastWrite=$($wfi.LastWriteTime.ToString('yyyy-MM-dd HH:mm:ss'))] (last 80 lines)"
    foreach ($l in (Get-Content -LiteralPath $wdLog -Tail 80 -EA SilentlyContinue)) { Log "    $l" }
}
$wdUnk = Join-Path $wdDir "watchdog_unknown_dialogs.log"
if (Test-Path -LiteralPath $wdUnk) {
    Log "  [watchdog_unknown_dialogs.log] (last 30 lines)"
    foreach ($l in (Get-Content -LiteralPath $wdUnk -Tail 30 -EA SilentlyContinue)) { Log "    $l" }
}

# 5. HostSheetBridge files, config, snapshot, live_vm_ids, logs
Log "`n--- [5] HOSTSHEETBRIDGE FILES, CONFIG, SNAPSHOT & LOGS ---"
if (Test-Path -LiteralPath $hostDir) {
    foreach ($it in @(Get-ChildItem -LiteralPath $hostDir -EA SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 25)) {
        Log ("  {0,-12} {1}  {2}" -f "$($it.Length) B", $it.LastWriteTime.ToString("yyyy-MM-dd HH:mm:ss"), $it.Name)
    }
}
$hCfg = Join-Path $hostDir "config.ini"
if (Test-Path -LiteralPath $hCfg) {
    Log "  [Host config.ini (sanitized)]"
    foreach ($l in (Get-Content -LiteralPath $hCfg -EA SilentlyContinue | Where-Object { $_ -notmatch '^\s*#' -and $_.Trim() -ne '' })) {
        if ($l -match '(?i)(secret|token|password)\s*=') { Log "    $($l.Split('=')[0])=***" }
        else { Log "    $l" }
    }
}
$snapPath = Join-Path $hostDir "active_vms_snapshot.txt"
if (Test-Path -LiteralPath $snapPath) {
    $sLines = @(Get-Content -LiteralPath $snapPath -EA SilentlyContinue | Where-Object { $_.Trim() -ne '' })
    $sfi = Get-Item -LiteralPath $snapPath
    $has36 = ($sLines | Where-Object { $_ -match 'VM 36' }).Count
    Log "  [active_vms_snapshot.txt] count=$($sLines.Count) | LastWrite=$($sfi.LastWriteTime.ToString('yyyy-MM-dd HH:mm:ss')) | containsVM36=$has36"
    foreach ($sl in ($sLines | Select-Object -Last 10)) { Log "    $sl" }
}
$liveIdsPath = Join-Path $hostDir "live_vm_ids.json"
if (Test-Path -LiteralPath $liveIdsPath) {
    $lfi = Get-Item -LiteralPath $liveIdsPath
    Log "  [live_vm_ids.json] size=$($lfi.Length) B | LastWrite=$($lfi.LastWriteTime.ToString('yyyy-MM-dd HH:mm:ss'))"
    try {
        $j = Get-Content -LiteralPath $liveIdsPath -Raw | ConvertFrom-Json
        $slots = @($j.slots)
        Log "    totalSlots=$($slots.Count) | updatedAt=$($j.updatedAt)"
        foreach ($s in ($slots | Where-Object { $_.slotNum -ge 27 -or $_.role -eq 'TB' })) {
            Log "    slot=$($s.slotKey) | num=$($s.slotNum) | vmName=$($s.vmName) | role=$($s.role) | primaryId=$($s.primaryId) | src=$($s.source) | upd=$($s.updatedAt)"
        }
    } catch { Log "    [JSON ERR] $_" }
}
foreach ($hl in @(Get-ChildItem -LiteralPath $hostDir -Filter "*.log" -EA SilentlyContinue | Where-Object { $_.LastWriteTime -ge (Get-Date).AddHours(-6) } | Sort-Object LastWriteTime -Descending)) {
    Log "  [Host Log: $($hl.Name) | $($hl.Length) B | LastWrite=$($hl.LastWriteTime.ToString('yyyy-MM-dd HH:mm:ss'))] (tail 80)"
    foreach ($l in (Get-Content -LiteralPath $hl.FullName -Tail 80 -EA SilentlyContinue)) { Log "    $l" }
}

# 6. Queue pongs & alerts
Log "`n--- [6] QUEUE PONGS & ALERTS ---"
$pongDir = Join-Path $botDir "queue\pongs"
if (Test-Path -LiteralPath $pongDir) {
    $pongs = @(Get-ChildItem -LiteralPath $pongDir -Filter "*.pong" -EA SilentlyContinue | Sort-Object LastWriteTime)
    Log "  Total .pong files: $($pongs.Count)"
    foreach ($pg in $pongs) {
        if ($pg.Name -match '(36|TB.?4|28|29|30|31|32|33|34|35)' -or $pg.LastWriteTime -lt (Get-Date).AddMinutes(-15)) {
            $ageMin = [math]::Round(((Get-Date) - $pg.LastWriteTime).TotalMinutes, 1)
            $content = (Get-Content -LiteralPath $pg.FullName -Raw -EA SilentlyContinue) -replace '[\r\n]+', ' | '
            if ($content.Length -gt 220) { $content = $content.Substring(0, 220) + "..." }
            Log "    $($pg.Name) | LastWrite=$($pg.LastWriteTime.ToString('HH:mm:ss')) (age=${ageMin}m) | $content"
        }
    }
}
$alertDir = Join-Path $botDir "queue\alerts"
if (Test-Path -LiteralPath $alertDir) {
    $alerts = @(Get-ChildItem -LiteralPath $alertDir -EA SilentlyContinue)
    Log "  Pending queue/alerts files: $($alerts.Count)"
    foreach ($a in ($alerts | Select-Object -First 15)) { Log "    $($a.Name) ($($a.LastWriteTime.ToString('HH:mm:ss')))" }
}

# 7. Windows Event Logs (Application & System since 17:25 today)
Log "`n--- [7] WINDOWS EVENT LOGS (17:25 -> NOW) ---"
$since = (Get-Date).Date.AddHours(17).AddMinutes(25)
foreach ($logSrc in @("Application", "System")) {
    try {
        $evs = @(Get-WinEvent -FilterHashtable @{ LogName=$logSrc; StartTime=$since } -EA SilentlyContinue |
            Where-Object {
                $_.Level -le 3 -or
                $_.ProviderName -match '(?i)(Application Error|Windows Error Reporting|Resource-Exhaustion|vmware|vmx86|nvlddmkm|Display|Dwm|Kernel-Power|Service Control|Memory)' -or
                $_.Message -match '(?i)(vmware|vmx|memory|commit|pagefile|display|nvlddmkm|0xc0000005|exhaust|tb\s*4|vm\s*36)'
            } | Select-Object -First 40)
        Log "  [$logSrc] matched=$($evs.Count)"
        foreach ($e in $evs) {
            $msg = ([string]$e.Message -replace '[\r\n\t]+', ' ')
            if ($msg.Length -gt 260) { $msg = $msg.Substring(0, 260) + "..." }
            Log ("    [{0}] Lv={1} Id={2} Src={3} | {4}" -f $e.TimeCreated.ToString("HH:mm:ss"), $e.LevelDisplayName, $e.Id, $e.ProviderName, $msg)
        }
    } catch { Log "  [$logSrc ERR] $_" }
}

Log "`n=== DIAG_BC29_TB4_DEAD END ==="
exit 0
