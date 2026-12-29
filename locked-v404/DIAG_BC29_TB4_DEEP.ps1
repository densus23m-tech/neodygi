<#
.SYNOPSIS
    DIAG_BC29_TB4_DEEP.ps1 — 100% Read-Only deep check for VM 36 / VM TB 4 on PC BC 29.
#>
$ErrorActionPreference = "Continue"
function Log([string]$m) { [Console]::WriteLine($m) }

$docsDir = [Environment]::GetFolderPath("MyDocuments")
$botDir  = Join-Path $docsDir "VMwareBot"
$hostDir = Join-Path $botDir "Host"
$vm36Dir = Join-Path $docsDir "Virtual Machines\VM 36"
$vm36Vmx = Join-Path $vm36Dir "VM 36.vmx"

Log "=== DIAG_BC29_TB4_DEEP @ $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') ==="

Log "`n--- [1] FULL VM 36.vmx ---"
if (Test-Path -LiteralPath $vm36Vmx) {
    foreach ($l in (Get-Content -LiteralPath $vm36Vmx)) { Log "  $l" }
}

Log "`n--- [2] ALL 35+ RUNNING vmware-vmx.exe (PID, StartTime, VMX) ---"
$vmxProcs = @(Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe'" -EA SilentlyContinue | Sort-Object CreationDate)
Log "  Count=$($vmxProcs.Count)"
foreach ($p in $vmxProcs) {
    $cmd = [string]$p.CommandLine
    $v = if ($cmd -match '"([^"]+\.vmx)"') { $Matches[1] } elseif ($cmd -match '([^\s"]+\.vmx)') { $Matches[1] } else { $cmd }
    $ct = try { $p.CreationDate.ToString("HH:mm:ss") } catch { "?" }
    Log "  PID=$($p.ProcessId) | Start=$ct | $(Split-Path -Leaf $v) | $v"
}

Log "`n--- [3] COMPARE VM 35 vs VM 36 vmware.log timestamps ---"
foreach ($n in @("VM 34", "VM 35", "VM 36")) {
    $d = Join-Path $docsDir "Virtual Machines\$n"
    if (Test-Path -LiteralPath $d) {
        $lf = Join-Path $d "vmware.log"
        $l0 = Join-Path $d "vmware-0.log"
        $s1 = if (Test-Path $lf) { $fi=Get-Item $lf; "vmware.log=$($fi.Length)B@$($fi.LastWriteTime.ToString('HH:mm:ss'))" } else { "no vmware.log" }
        $s0 = if (Test-Path $l0) { $fi=Get-Item $l0; "vmware-0.log=$($fi.Length)B@$($fi.LastWriteTime.ToString('HH:mm:ss'))" } else { "no vmware-0.log" }
        $first = if (Test-Path $lf) { (Get-Content $lf -TotalCount 1) } else { "" }
        Log "  $n : $s1 | $s0 | First=$first"
    }
}

Log "`n--- [4] ALL FOLDERS IN Virtual Machines ---"
foreach ($d in @(Get-ChildItem -LiteralPath (Join-Path $docsDir "Virtual Machines") -Directory -EA SilentlyContinue | Sort-Object Name)) {
    $vmxs = @(Get-ChildItem -LiteralPath $d.FullName -Filter "*.vmx" -EA SilentlyContinue | Where-Object { $_.Extension -eq ".vmx" })
    $lcks = @(Get-ChildItem -LiteralPath $d.FullName -Filter "*.lck" -EA SilentlyContinue)
    $lf = Join-Path $d.FullName "vmware.log"
    $lt = if (Test-Path $lf) { (Get-Item $lf).LastWriteTime.ToString("MM-dd HH:mm:ss") } else { "-" }
    Log ("  {0,-12} | vmx={1} | lck={2} | logWrite={3}" -f $d.Name, $vmxs.Count, $lcks.Count, $lt)
}

Log "`n--- [5] bridge.log BETWEEN 17:25 AND 18:10 ---"
$bLog = Join-Path $hostDir "bridge.log"
if (Test-Path -LiteralPath $bLog) {
    $lines = @(Get-Content -LiteralPath $bLog -EA SilentlyContinue | Where-Object { $_ -match '^\[2026-12-29 (17:(2[5-9]|[3-5]\d)|18:0\d)' })
    Log "  Matched lines: $($lines.Count)"
    foreach ($l in $lines) { Log "  $l" }
}

Log "`n--- [6] VMWARE UI / VIX / TEMP LOGS (TODAY >= 17:25) ---"
$tempDirs = @($env:TEMP, "C:\Windows\Temp", "C:\Users\Administrator\AppData\Local\Temp\vmware-Administrator", "C:\ProgramData\VMware\logs")
foreach ($td in $tempDirs) {
    if (-not (Test-Path -LiteralPath $td)) { continue }
    $fs = @(Get-ChildItem -LiteralPath $td -Filter "*vmware*" -File -EA SilentlyContinue | Where-Object { $_.LastWriteTime -ge (Get-Date).Date.AddHours(17).AddMinutes(25) } | Sort-Object LastWriteTime -Descending | Select-Object -First 10)
    foreach ($f in $fs) {
        Log "  [TEMP LOG] $($f.FullName) | $($f.Length) B | $($f.LastWriteTime.ToString('HH:mm:ss'))"
        $hits = @(Get-Content -LiteralPath $f.FullName -EA SilentlyContinue | Where-Object { $_ -match '(?i)(VM 36|TB 4|error|fail|crash|panic|power|oom|memory|exit|abort|vix|mks|svga|17:4[0-5])' } | Select-Object -Last 30)
        foreach ($h in $hits) { Log "    $h" }
    }
}

Log "`n--- [7] DUPLICATE HostSheetBridge / VMwareWatchdog SESSIONS ---"
foreach ($pn in @("HostSheetBridge.exe", "VMwareWatchdog.exe", "vmware.exe")) {
    foreach ($p in @(Get-CimInstance Win32_Process -Filter "Name='$pn'" -EA SilentlyContinue)) {
        $owner = ""
        try { $o = Invoke-CimMethod -InputObject $p -MethodName GetOwner -EA SilentlyContinue; $owner = "$($o.Domain)\$($o.User)" } catch {}
        Log "  $pn | PID=$($p.ProcessId) | Sess=$($p.SessionId) | Start=$($p.CreationDate.ToString('MM-dd HH:mm:ss')) | Owner=$owner | Cmd=$($p.CommandLine)"
    }
}

Log "`n--- [8] ACTIVE USER SESSIONS (query user) ---"
try { (& query user 2>&1) | ForEach-Object { Log "  $_" } } catch {}

Log "`n--- [9] CHECK VM 36 MAC vs PONG FILES ---"
$mac36 = ""
if (Test-Path $vm36Vmx) {
    $ml = Get-Content $vm36Vmx | Where-Object { $_ -match 'ethernet0\.(generatedAddress|address)\s*=' } | Select-Object -First 1
    Log "  VM 36 MAC line: $ml"
    if ($ml -match '"([^"]+)"') { $mac36 = ($Matches[1] -replace '[:\-]', '').ToUpper() }
}
Log "  Normalized MAC36: $mac36"
$pongDir = Join-Path $botDir "queue\pongs"
if ($mac36 -and (Test-Path $pongDir)) {
    foreach ($pg in @(Get-ChildItem -LiteralPath $pongDir -Filter "*$mac36*" -EA SilentlyContinue)) {
        Log "  MATCH PONG: $($pg.Name) | LastWrite=$($pg.LastWriteTime.ToString('yyyy-MM-dd HH:mm:ss'))"
        Get-Content $pg.FullName | ForEach-Object { Log "    $_" }
    }
}

Log "`n--- [10] CHECK RECENT WINDOWS WER CRASH REPORTS ---"
foreach ($werDir in @("C:\ProgramData\Microsoft\Windows\WER\ReportArchive", "C:\ProgramData\Microsoft\Windows\WER\ReportQueue")) {
    if (-not (Test-Path $werDir)) { continue }
    $items = @(Get-ChildItem -LiteralPath $werDir -EA SilentlyContinue | Where-Object { $_.LastWriteTime -ge (Get-Date).AddDays(-2) } | Sort-Object LastWriteTime -Descending | Select-Object -First 15)
    foreach ($it in $items) {
        Log "  WER: $($it.LastWriteTime.ToString('MM-dd HH:mm:ss')) | $($it.Name)"
    }
}

Log "=== DIAG_BC29_TB4_DEEP END ==="
exit 0
