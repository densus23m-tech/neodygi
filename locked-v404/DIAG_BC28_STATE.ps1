<#
.SYNOPSIS
    DIAG_BC28_STATE.ps1 — 100% Read-Only diagnostic untuk PC BC 28
    Memeriksa lokasi Documents, folder MACRO, semua file .mcr, Shared Folder .vmx,
    status VMQueueAgent/pongs, VMwareBot, dan sample guest check (0% perubahan / 0% restart VM).
#>
$ErrorActionPreference = "Continue"

function Log([string]$m) { [Console]::WriteLine($m) }

$docsDir = [Environment]::GetFolderPath("MyDocuments")
$deskDir = [Environment]::GetFolderPath("Desktop")
$appData = [Environment]::GetFolderPath("ApplicationData")
Log "=== DIAG_BC28_STATE @ $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') ==="
Log "HOST=$env:COMPUTERNAME | USER=$(whoami) | DOCS=$docsDir | DESK=$deskDir"

# 1. List top-level Documents & Documents\MACRO
Log "`n--- [1] DOCUMENTS TOP LEVEL ---"
foreach ($it in @(Get-ChildItem -LiteralPath $docsDir -Force -EA SilentlyContinue | Sort-Object PSIsContainer -Descending | Select-Object -First 40)) {
    $t = if ($it.PSIsContainer) { "<DIR>" } else { "$($it.Length) B" }
    Log ("  {0,-12} {1}  {2}" -f $t, $it.LastWriteTime.ToString("yyyy-MM-dd HH:mm"), $it.Name)
}

$macroDir = Join-Path $docsDir "MACRO"
if (Test-Path -LiteralPath $macroDir) {
    Log "`n--- [2] ISI FOLDER $macroDir ---"
    foreach ($it in @(Get-ChildItem -LiteralPath $macroDir -Recurse -Depth 3 -Force -EA SilentlyContinue)) {
        $t = if ($it.PSIsContainer) { "<DIR>" } else { "$($it.Length) B" }
        Log ("  {0,-12} {1}  {2}" -f $t, $it.LastWriteTime.ToString("yyyy-MM-dd HH:mm"), $it.FullName)
    }
} else {
    Log "`n--- [2] $macroDir TIDAK ADA ---"
}

# 2. Cari SEMUA file .mcr di Documents (depth 5, exclude Virtual Machines) & Desktop
Log "`n--- [3] SEMUA FILE .MCR DI DOCUMENTS & DESKTOP ---"
$mcrFiles = New-Object 'System.Collections.Generic.List[object]'
foreach ($root in @($docsDir, $deskDir)) {
    if (-not (Test-Path -LiteralPath $root)) { continue }
    foreach ($f in @(Get-ChildItem -LiteralPath $root -Filter "*.mcr" -Recurse -Depth 5 -EA SilentlyContinue)) {
        if ($f.FullName -match '(?i)\\Virtual Machines\\') { continue }
        $mcrFiles.Add($f)
    }
}
foreach ($f in $mcrFiles) {
    $sha = ""
    try { $sha = (Get-FileHash -LiteralPath $f.FullName -Algorithm SHA256).Hash.Substring(0, 16) } catch {}
    $l1 = ""
    try { $l1 = [string](Get-Content -LiteralPath $f.FullName -TotalCount 1 -EA SilentlyContinue) } catch {}
    if ($l1.Length -gt 80) { $l1 = $l1.Substring(0, 80) }
    Log ("  FILE: {0} | {1} B | {2} | SHA={3} | L1={4}" -f $f.FullName, $f.Length, $f.LastWriteTime.ToString("yyyy-MM-dd HH:mm"), $sha, $l1)
}

# 3. Cek VMwareBot structure, pongs, batch_cmds, Host\config.ini, VM\config.ini
$botDir = Join-Path $docsDir "VMwareBot"
Log "`n--- [4] VMWAREBOT ($botDir) ---"
if (Test-Path -LiteralPath $botDir) {
    foreach ($it in @(Get-ChildItem -LiteralPath $botDir -Recurse -Depth 2 -EA SilentlyContinue | Where-Object { $_.FullName -notmatch '\\sensors\\' } | Select-Object -First 60)) {
        $t = if ($it.PSIsContainer) { "<DIR>" } else { "$($it.Length) B" }
        Log ("  {0,-12} {1}  {2}" -f $t, $it.LastWriteTime.ToString("yyyy-MM-dd HH:mm"), $it.FullName.Substring($botDir.Length))
    }
    $pongsDir = Join-Path $botDir "queue\pongs"
    $pongs = @(Get-ChildItem -LiteralPath $pongsDir -Filter "*.pong" -EA SilentlyContinue)
    Log "  PONGS COUNT: $($pongs.Count)"
    foreach ($pf in @($pongs | Sort-Object LastWriteTime -Descending | Select-Object -First 5)) {
        Log "    PONG: $($pf.Name) | $($pf.LastWriteTime.ToString('yyyy-MM-dd HH:mm:ss'))"
    }
    $batchDir = Join-Path $botDir "queue\batch_cmds"
    $batches = @(Get-ChildItem -LiteralPath $batchDir -Filter "*.batch" -EA SilentlyContinue)
    Log "  BATCH_CMDS COUNT: $($batches.Count)"
    $vmCfg = Join-Path $botDir "VM\config.ini"
    if (Test-Path -LiteralPath $vmCfg) {
        Log "  --- VM\config.ini ---"
        foreach ($ln in (Get-Content -LiteralPath $vmCfg -EA SilentlyContinue)) { Log "    $ln" }
    }
    $hostCfg = Join-Path $botDir "Host\config.ini"
    if (Test-Path -LiteralPath $hostCfg) {
        Log "  --- Host\config.ini (masked) ---"
        foreach ($ln in (Get-Content -LiteralPath $hostCfg -EA SilentlyContinue)) {
            if ($ln -match '(?i)secret|token|password') { Log "    $($ln.Split('=')[0])=***" } else { Log "    $ln" }
        }
    }
} else {
    Log "  VMwareBot folder TIDAK ADA di $botDir"
}

# 4. Cek proses VMware & semua VM menyala + sharedFolder tiap .vmx
Log "`n--- [5] RUNNING VMS & SHARED FOLDERS ---"
$vmrun = @(
    "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe",
    "C:\Program Files\VMware\VMware Workstation\vmrun.exe"
) | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
Log "  vmrun=$vmrun"
foreach ($pn in @("vmware", "vmware-vmx", "HostSheetBridge", "VMwareWatchdog")) {
    $ps = @(Get-Process -Name $pn -EA SilentlyContinue)
    Log "  PROC $pn : count=$($ps.Count)"
}

$vmxSet = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
$vms = @()
if ($vmrun) {
    foreach ($ln in (& $vmrun -T ws list 2>&1)) {
        $t = $ln.ToString().Trim()
        if ($t -match '\.vmx$' -and $vmxSet.Add($t)) { $vms += $t }
    }
}
foreach ($wp in @(Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe'" -EA SilentlyContinue)) {
    $cl = [string]$wp.CommandLine
    if ($cl -match '"([^"]+\.vmx)"' -or $cl -match '([^\s"]+\.vmx)') {
        if ($vmxSet.Add($Matches[1])) { $vms += $Matches[1] }
    }
}
Log "  TOTAL RUNNING VMS: $($vms.Count)"

$sfSummary = @{}
foreach ($vp in $vms) {
    $disp = ""; $mem = ""; $sfs = @()
    if (Test-Path -LiteralPath $vp) {
        foreach ($ln in [System.IO.File]::ReadAllLines($vp)) {
            if ($ln -match '^\s*displayName\s*=\s*"([^"]+)"') { $disp = $Matches[1] }
            elseif ($ln -match '^\s*memsize\s*=\s*"([^"]+)"') { $mem = $Matches[1] }
            elseif ($ln -match '^\s*sharedFolder\d+\.(hostPath|guestName|enabled)\s*=\s*"([^"]*)"') { $sfs += $ln.Trim() }
        }
    }
    $sfKey = ($sfs -join " ; ")
    if (-not $sfSummary.ContainsKey($sfKey)) { $sfSummary[$sfKey] = 0 }
    $sfSummary[$sfKey]++
}
Log "  SHARED FOLDER CONFIG SUMMARY (across $($vms.Count) VMs):"
foreach ($k in $sfSummary.Keys) {
    Log "    [$($sfSummary[$k]) VMs] $k"
}
Log "  SAMPLE VM PATHS (first 5 & last 3):"
foreach ($vp in (@($vms | Select-Object -First 5) + @($vms | Select-Object -Last 3))) {
    Log "    $vp"
}

# Cek inventory.vmls total
$invPath = Join-Path $appData "VMware\inventory.vmls"
if (Test-Path -LiteralPath $invPath) {
    $invVms = @([System.IO.File]::ReadAllLines($invPath) | Where-Object { $_ -match '^\s*vmlist\d+\.config\s*=' })
    Log "  INVENTORY.VMLS entries: $($invVms.Count)"
}

# 5. Quick read-only probe on VM #1 via vmrun listProcessesInGuest
if ($vmrun -and $vms.Count -gt 0) {
    $sampleVmx = $vms[0]
    Log "`n--- [6] SAMPLE GUEST PROBE: $sampleVmx ---"
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $vmrun
    $psi.Arguments = "-T ws -gu Administrator -gp `"`" listProcessesInGuest `"$sampleVmx`""
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $p = [System.Diagnostics.Process]::Start($psi)
    $tO = $p.StandardOutput.ReadToEndAsync(); $tE = $p.StandardError.ReadToEndAsync()
    $ex = $p.WaitForExit(10000)
    if (-not $ex) { try { $p.Kill() } catch {} }
    $out = if ($ex) { ($tO.GetAwaiter().GetResult() + "`n" + $tE.GetAwaiter().GetResult()).Trim() } else { "TIMEOUT_10s" }
    try { $p.Dispose() } catch {}
    $lines = $out -split "`r?`n"
    Log "  EC=$(if($ex){$p.ExitCode}else{-99}) | Lines=$($lines.Count)"
    foreach ($ln in ($lines | Select-Object -First 25)) {
        if ($ln -match 'Error:|Macro|VMQueue|PB|PointBlank|cmd|explorer|Process list|Guest') {
            Log "    $ln"
        }
    }
    if ($lines.Count -le 6) {
        foreach ($ln in $lines) { Log "    RAW: $ln" }
    }
}

Log "`n=== DIAG_BC28_STATE END ==="
exit 0
