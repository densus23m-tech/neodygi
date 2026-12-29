<#
.SYNOPSIS
    DIAG_BC36_BC28_DEEP.ps1 — 100% Read-Only forensic audit:
    - Hex header (BOM check) & full parsed tree of inventory.vmls
    - VMware UI logs (%TEMP%\vmware-*\vmware-ui-*.log) for inventory/vmls errors
    - Host active VM snapshot & bridge.log history around incident timestamps
    - Application Event Log crashes for vmware.exe
#>
$ErrorActionPreference = "Continue"
function Log([string]$m) { [Console]::WriteLine($m) }

$docsDir = [Environment]::GetFolderPath("MyDocuments")
$appData = [Environment]::GetFolderPath("ApplicationData")
$hostDir = Join-Path $docsDir "VMwareBot\Host"
$invPath = Join-Path $appData "VMware\inventory.vmls"

Log "=== DIAG_BC36_BC28_DEEP ($env:COMPUTERNAME) @ $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') ==="

Log "`n--- [1] INVENTORY.VMLS HEX HEADER & FULL TREE ---"
if (Test-Path -LiteralPath $invPath) {
    $fi = Get-Item -LiteralPath $invPath
    $bytes = [System.IO.File]::ReadAllBytes($invPath)
    $hexHead = (($bytes | Select-Object -First 24) | ForEach-Object { "{0:X2}" -f $_ }) -join " "
    $hasBom = ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF)
    Log ("  SIZE={0} B | MTIME={1} | HAS_UTF8_BOM={2}" -f $fi.Length, $fi.LastWriteTime.ToString("yyyy-MM-dd HH:mm:ss"), $hasBom)
    Log ("  HEX_HEAD(24): $hexHead")

    $entries = @{}
    $badLines = 0
    $lineNo = 0
    foreach ($raw in [System.IO.File]::ReadAllLines($invPath, [System.Text.Encoding]::Default)) {
        $lineNo++
        if ($raw -match '^(vmlist\d+)\.([A-Za-z0-9_]+)\s*=\s*"(.*)"\s*$') {
            $id = $Matches[1]; $k = $Matches[2]; $v = $Matches[3]
            if (-not $entries.ContainsKey($id)) { $entries[$id] = @{} }
            $entries[$id][$k] = $v
        } elseif ($raw -match '^\s*$' -or $raw -match '^index' -or $raw -match '^\.?encoding') {
            # normal
        } else {
            $badLines++
            if ($badLines -le 10) { Log "  UNPARSED L${lineNo}: $raw" }
        }
    }
    Log "  TOTAL_LINES=$lineNo | VMLIST_BLOCKS=$($entries.Count) | UNPARSED=$badLines"

    $folders = @{}
    foreach ($id in ($entries.Keys | Sort-Object { if ($_ -match '\d+') { [int]$Matches[0] } else { 9999 } })) {
        $p = $entries[$id]
        $cfg = [string]$p["config"]; $typ = [string]$p["Type"]; $iid = [string]$p["ItemID"]; $disp = [string]$p["DisplayName"]; $pid2 = [string]$p["ParentID"]; $uuid = [string]$p["UUID"]
        if ($typ -eq "2" -or $cfg -match '^folder' -or $uuid -match '^folder:') {
            $folders[$iid] = $disp
            Log ("  [FOLDER] {0,-9} ItemID={1,-4} ParentID={2,-4} SeqID={3,-4} Exp={4,-5} Disp='{5}' cfg='{6}' uuid='{7}'" -f $id, $iid, $pid2, $p["SeqID"], $p["Expanded"], $disp, $cfg, $uuid)
        }
    }
    foreach ($id in ($entries.Keys | Sort-Object { if ($_ -match '\d+') { [int]$Matches[0] } else { 9999 } })) {
        $p = $entries[$id]
        $cfg = [string]$p["config"]; $typ = [string]$p["Type"]; $iid = [string]$p["ItemID"]; $disp = [string]$p["DisplayName"]; $pid2 = [string]$p["ParentID"]; $uuid = [string]$p["UUID"]
        if ($typ -eq "2" -or $cfg -match '^folder' -or $uuid -match '^folder:') { continue }
        $fLabel = if ($pid2 -and $folders.ContainsKey($pid2)) { "FOLDER:'$($folders[$pid2])'" } elseif ($pid2 -eq "0") { "ROOT(0)" } else { "ORPHAN_PID($pid2)" }
        $ex = if ($cfg -match '\.vmx$') { Test-Path -LiteralPath $cfg } else { $false }
        Log ("  [VM]     {0,-9} ItemID={1,-4} Parent={2,-18} Seq={3,-3} Ex={4,-5} Disp='{5}' cfg='{6}'" -f $id, $iid, $fLabel, $p["SeqID"], $ex, $disp, $cfg)
    }
} else {
    Log "  inventory.vmls NOT FOUND!"
}

Log "`n--- [2] VMWARE UI LOGS (LATEST 4 FILES, INVENTORY/VMLS/ERROR LINES) ---"
$tempDirs = @(
    (Join-Path $env:LOCALAPPDATA "Temp"),
    $env:TEMP,
    "C:\Users\Administrator\AppData\Local\Temp"
) | Select-Object -Unique | Where-Object { $_ -and (Test-Path -LiteralPath $_) }

$uiLogs = @()
foreach ($td in $tempDirs) {
    foreach ($sub in @(Get-ChildItem -LiteralPath $td -Directory -Filter "vmware-*" -EA SilentlyContinue)) {
        $uiLogs += @(Get-ChildItem -LiteralPath $sub.FullName -File -Filter "vmware-ui-*.log" -EA SilentlyContinue)
    }
}
$uiLogs = @($uiLogs | Sort-Object LastWriteTime -Descending | Select-Object -First 6)
Log "  Found $($uiLogs.Count) recent vmware-ui logs:"
foreach ($ul in $uiLogs) {
    Log ("  === LOG: {0} ({1} B, {2}) ===" -f $ul.FullName, $ul.Length, $ul.LastWriteTime.ToString("yyyy-MM-dd HH:mm:ss"))
    $hits = @(Select-String -LiteralPath $ul.FullName -Pattern 'inventory|vmls|folder|error|warn|corrupt|parse|dict|encoding|fail|remove|parent|tree|My Computer|crash|sig|abort|terminate' -EA SilentlyContinue | Select-Object -First 45)
    foreach ($h in $hits) {
        Log ("    L$($h.LineNumber): $($h.Line.Trim())")
    }
}

Log "`n--- [3] HOST DIR FILES & ACTIVE VM SNAPSHOT / BACKUP FILES ---"
if (Test-Path -LiteralPath $hostDir) {
    foreach ($f in @(Get-ChildItem -LiteralPath $hostDir -Force -EA SilentlyContinue | Sort-Object LastWriteTime -Descending)) {
        Log ("  {0,-38} {1,10} B  {2}" -f $f.Name, $f.Length, $f.LastWriteTime.ToString("yyyy-MM-dd HH:mm:ss"))
    }
    foreach ($cand in @(Get-ChildItem -LiteralPath $hostDir -Filter "*snapshot*" -EA SilentlyContinue; Get-ChildItem -LiteralPath $hostDir -Filter "*active*" -EA SilentlyContinue; Get-ChildItem -LiteralPath $hostDir -Filter "*vm*" -Include "*.json","*.txt" -EA SilentlyContinue)) {
        Log "  === CONTENT $($cand.Name) ==="
        Get-Content -LiteralPath $cand.FullName -TotalCount 50 -EA SilentlyContinue | ForEach-Object { Log "    $_" }
    }
}

Log "`n--- [4] BRIDGE.LOG KEY EVENTS (Auto-Rename / CB-FIX / inventory / OPEN_VM) ---"
$brLog = Join-Path $hostDir "bridge.log"
if (Test-Path -LiteralPath $brLog) {
    $hits = @(Select-String -LiteralPath $brLog -Pattern 'Auto-Rename|UpdateVmxDisplayName|CB-FIX|CB AUTO-FIX|OPEN_VM|inventory|Snapshot VM aktif|Restore|FAST_APPLY' -EA SilentlyContinue | Select-Object -Last 60)
    foreach ($h in $hits) { Log ("  " + $h.Line.Trim()) }
}

Log "`n--- [5] APPLICATION EVENT LOG VMWARE CRASHES (LAST 48H) ---"
try {
    $evts = @(Get-WinEvent -FilterHashtable @{ LogName='Application'; Level=2; StartTime=(Get-Date).AddHours(-48) } -MaxEvents 40 -EA SilentlyContinue |
        Where-Object { $_.Message -match '(?i)vmware' } | Select-Object -First 8)
    Log "  Crash events found: $($evts.Count)"
    foreach ($e in $evts) {
        $msg = (($e.Message -split "\r?\n") | Select-Object -First 4) -join " | "
        Log ("  [$($e.TimeCreated.ToString('yyyy-MM-dd HH:mm:ss'))] $msg")
    }
} catch {}

Log "`n=== DIAG_BC36_BC28_DEEP END ==="
exit 0
