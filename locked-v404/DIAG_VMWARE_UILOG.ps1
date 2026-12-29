<#
.SYNOPSIS
    DIAG_VMWARE_UILOG.ps1 — Read-Only dump of VMware UI logs (inventory/vmls/error/warning) + raw invalid/folder blocks in inventory.vmls
#>
$ErrorActionPreference = "Continue"
function Log([string]$m) { [Console]::WriteLine($m) }

$appData = [Environment]::GetFolderPath("ApplicationData")
$docsDir = [Environment]::GetFolderPath("MyDocuments")
$invPath = Join-Path $appData "VMware\inventory.vmls"

Log "=== DIAG_VMWARE_UILOG ($env:COMPUTERNAME) @ $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') ==="

Log "`n--- [1] VMWARE UI LOGS (SKIPPING CDS/CreateDir NOISE) ---"
$uDir = Join-Path $env:LOCALAPPDATA "Temp\vmware-Administrator"
if (-not (Test-Path -LiteralPath $uDir)) {
    $uDir = @(Get-ChildItem -LiteralPath (Join-Path $env:LOCALAPPDATA "Temp") -Directory -Filter "vmware-*" -EA SilentlyContinue | Select-Object -First 1).FullName
}
if ($uDir -and (Test-Path -LiteralPath $uDir)) {
    $logs = @(Get-ChildItem -LiteralPath $uDir -File -Filter "vmware-ui-*.log" -EA SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 5)
    foreach ($lf in $logs) {
        # Open with FileShare.ReadWrite so we can read active vmware.exe logs!
        $allLines = @()
        try {
            $fs = New-Object System.IO.FileStream($lf.FullName, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
            $sr = New-Object System.IO.StreamReader($fs)
            while (-not $sr.EndOfStream) { $allLines += $sr.ReadLine() }
            $sr.Close(); $fs.Close()
        } catch {
            Log "  [ERR READ $($lf.Name)]: $($_.Exception.Message)"
        }
        Log ("  === {0} (DiskLen={1} B, ReadLines={2}, MTime={3}) ===" -f $lf.Name, $lf.Length, $allLines.Count, $lf.LastWriteTime.ToString("yyyy-MM-dd HH:mm:ss"))
        $shown = 0
        for ($i = 0; $i -lt $allLines.Count; $i++) {
            $ln = $allLines[$i]
            if ($ln -match 'CDS_UNKNOWN_PRODUCT_ERROR|FileCreateDirectoryRetry|ComponentMgrCDS|CreateFile.*config\.ini|preferences-private\.ini|USB|HID|Sound|Printer|Serial') { continue }
            if ($ln -match '(?i)inventory|vmls|W115|E105|E110|corrupt|invalid|folder|tree|My Computer|ParentID|ItemID|duplicate|vmlist|Load|Save|Read|Write|lock|IPC|mutex|session|openedObj|vmrun|start|VM 1|VM 2|VMP|abort|panic|assert|error|fail|warn') {
                Log ("    L{0}: {1}" -f ($i + 1), $(if ($ln.Length -gt 240) { $ln.Substring(0, 240) + "..." } else { $ln }))
                $shown++
                if ($shown -ge 55) { Log "    ... (capped at 55 matches)"; break }
            }
        }
        if ($shown -eq 0 -and $allLines.Count -gt 0) {
            Log "    (No filtered hits; showing lines 50..120):"
            for ($i = 49; $i -lt [Math]::Min(120, $allLines.Count); $i++) {
                $ln = $allLines[$i]
                if ($ln -match 'CDS_UNKNOWN_PRODUCT_ERROR|FileCreateDirectoryRetry') { continue }
                Log ("    L{0}: {1}" -f ($i + 1), $(if ($ln.Length -gt 220) { $ln.Substring(0, 220) + "..." } else { $ln }))
            }
        }
    }
}

Log "`n--- [2] CHECK CURRENT VMWARE.EXE PROCESS ENV & SECURITY & OPEN HANDLES ---"
foreach ($p in @(Get-CimInstance Win32_Process -Filter "Name='vmware.exe' OR Name='HostSheetBridge.exe'" -EA SilentlyContinue)) {
    $pp = try { (Get-CimInstance Win32_Process -Filter "ProcessId=$($p.ParentProcessId)" -EA SilentlyContinue).Name } catch { "?" }
    $sess = try { (Get-Process -Id $p.ProcessId -EA SilentlyContinue).SessionId } catch { -1 }
    Log ("  {0,-20} PID={1,-6} PPID={2,-6} ({3}) SESS={4} START={5} CMD={6}" -f $p.Name, $p.ProcessId, $p.ParentProcessId, $pp, $sess, $p.CreationDate, $p.CommandLine)
}

Log "`n--- [3] CHECK BRIDGE.LOG AROUND 14:20-14:35 (IF BC 36) OR 02:45-03:05 (IF BC 28) ---"
$brLog = Join-Path $docsDir "VMwareBot\Host\bridge.log"
if (Test-Path -LiteralPath $brLog) {
    $pat = if ($env:COMPUTERNAME -match '832B3TI0FBH') { '2026-12-29 14:(2[0-9]|3[0-5])' } else { '2026-12-29 (02:5|03:0|11:0[2-6])' }
    $bh = @(Select-String -LiteralPath $brLog -Pattern $pat -EA SilentlyContinue | Where-Object { $_.Line -notmatch 'Heartbeat OK|Request failed|PollFastCommand|Hub Local Pipeline POST' } | Select-Object -First 60)
    foreach ($b in $bh) { Log ("  " + $b.Line.Trim()) }
}

Log "`n--- [4] CHECK inventory.vmls RAW LINES FOR vmlist30..45 & index.* ---"
if (Test-Path -LiteralPath $invPath) {
    $raw = [System.IO.File]::ReadAllLines($invPath, [System.Text.Encoding]::Default)
    foreach ($ln in $raw) {
        if ($ln -match '^(vmlist(28|29|30|31|32|33|34|35|36|37|38|39|40|41|42)\.|index\.count)') {
            Log "  $ln"
        }
    }
}

Log "`n=== DIAG_VMWARE_UILOG END ==="
exit 0
