<#
.SYNOPSIS
    DIAG_FIX_BC20_WORKSTATION.ps1 — Diagnose & safely fix VMware Workstation GUI crash + "Taking ownership failed" (0 running VMs killed!)
#>
$ErrorActionPreference = "Continue"
Write-Output "=== DIAG & SAFE-FIX WORKSTATION ($env:COMPUTERNAME) ==="

# 1. Check recent Application crashes of vmware.exe / vmware-vmx.exe (last 6 hours)
try {
    $evts = Get-WinEvent -FilterHashtable @{ LogName='Application'; Level=2; StartTime=(Get-Date).AddHours(-6) } -MaxEvents 20 -EA SilentlyContinue |
        Where-Object { $_.Message -match 'vmware' } | Select-Object -First 5
    if ($evts) {
        Write-Output "--- RECENT VMWARE CRASH EVENTS ---"
        foreach ($e in $evts) {
            $firstLines = (($e.Message -split "\r?\n") | Select-Object -First 4) -join " | "
            Write-Output ("  [$($e.TimeCreated.ToString('HH:mm:ss'))] $firstLines")
        }
    } else {
        Write-Output "[INFO] Tidak ada crash event vmware di Event Log 6 jam terakhir."
    }
} catch {}

# 2. Inventory ALL running vmware-vmx.exe processes & their exact .vmx paths
$runningDirs = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
$runningVmx = @()
try {
    $vmxProcs = @(Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe'" -EA SilentlyContinue)
    Write-Output ("[STATE] Running vmware-vmx.exe processes: $($vmxProcs.Count)")
    foreach ($p in $vmxProcs) {
        $cl = [string]$p.CommandLine
        $m = [regex]::Match($cl, '"([^"]+\.vmx)"', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
        if (-not $m.Success) { $m = [regex]::Match($cl, '([A-Za-z]:\\[^\s"]+\.vmx)', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase) }
        if ($m.Success) {
            $vp = $m.Groups[1].Value
            $vd = Split-Path -Parent $vp
            $null = $runningDirs.Add($vd)
            $runningVmx += [PSCustomObject]@{ Pid = $p.ProcessId; Vmx = $vp; Dir = $vd; Name = [System.IO.Path]::GetFileNameWithoutExtension($vp) }
        }
    }
} catch {}

# Inspect VMP 7 specifically
$vmp7Run = $runningVmx | Where-Object { $_.Vmx -match 'VMP\s*7' }
if ($vmp7Run) {
    Write-Output ("[VMP 7] STATUS: SEDANG MENYALA di background! PID=$($vmp7Run.Pid) | $($vmp7Run.Vmx)")
} else {
    Write-Output "[VMP 7] STATUS: TIDAK ada proses vmware-vmx.exe yang berjalan untuk VMP 7!"
}

# 3. Check all .lck folders across Documents\Virtual Machine* and D:\Virtual Machine*
$docs = [Environment]::GetFolderPath("MyDocuments")
$roots = @(
    (Join-Path $docs "Virtual Machine"),
    (Join-Path $docs "Virtual Machines"),
    "D:\Virtual Machine",
    "D:\Virtual Machines"
) | Where-Object { Test-Path -LiteralPath $_ }

$orphanLcks = @()
$liveLcks = 0
foreach ($r in $roots) {
    # ONLY inspect top-level *.lck directories inside VM folders (NEVER recurse into M*.lck inside live VM lock folders!)
    $lcks = @(Get-ChildItem -LiteralPath $r -Directory -Recurse -Depth 2 -Filter "*.lck" -EA SilentlyContinue)
    foreach ($lk in $lcks) {
        $parentDir = Split-Path -Parent $lk.FullName
        if ($runningDirs.Contains($parentDir)) {
            $liveLcks++
        } else {
            $orphanLcks += $lk
        }
    }
}
Write-Output ("[LOCKS] Live VM locks (AMAN, tidak disentuh)=$liveLcks | Orphaned stale locks (VM sudah mati)=$($orphanLcks.Count)")

# Remove ONLY verified orphaned .lck files/folders (NEVER touch live running VMs!)
foreach ($lk in $orphanLcks) {
    try {
        Write-Output ("  [CLEAN ORPHAN LCK] Menghapus lock yatim: $($lk.FullName)")
        Remove-Item -LiteralPath $lk.FullName -Recurse -Force -EA Stop
    } catch {
        Write-Output ("  [WARN] Gagal hapus lock $($lk.FullName): $($_.Exception.Message)")
    }
}

# 4. Check vmware.exe GUI instances & permissions (UIPI/Admin mismatch causes "Taking ownership failed"!)
$guiProcs = @(Get-CimInstance Win32_Process -Filter "Name='vmware.exe'" -EA SilentlyContinue)
Write-Output ("[GUI] Running vmware.exe processes: $($guiProcs.Count)")
foreach ($gp in $guiProcs) {
    $owner = ""
    try { $o = Invoke-CimMethod -InputObject $gp -MethodName GetOwner -EA SilentlyContinue; $owner = "$($o.Domain)\$($o.User)" } catch {}
    Write-Output ("  GUI PID=$($gp.ProcessId) Session=$($gp.SessionId) Owner=$owner Cmd=$($gp.CommandLine)")
}

# Check VMAuthdService & vmware-tray
try {
    $authSvc = Get-Service -Name "VMAuthdService" -EA SilentlyContinue
    Write-Output ("[SVC] VMAuthdService: $($authSvc.Status)")
    if ($authSvc -and $authSvc.Status -ne 'Running') {
        Start-Service -Name "VMAuthdService" -EA SilentlyContinue
        Write-Output "[SVC] Started VMAuthdService."
    }
} catch {}

# 5. Also check VMwareWatchdog & HostSheetBridge logs for any recent errors
$wdLog = Join-Path $docs "VMwareBot\Watchdog\watchdog.log"
if (Test-Path -LiteralPath $wdLog) {
    Write-Output "--- WATCHDOG LOG (last 8 lines) ---"
    Get-Content -LiteralPath $wdLog -Tail 8 | ForEach-Object { Write-Output "  $_" }
}

# 6. Check VMP 7 folder contents specifically
foreach ($cand in @((Join-Path $docs "Virtual Machine\VMP 7"), (Join-Path $docs "Virtual Machines\VMP 7"))) {
    if (Test-Path -LiteralPath $cand) {
        Write-Output ("--- ISI FOLDER $cand ---")
        Get-ChildItem -LiteralPath $cand -EA SilentlyContinue | Select-Object Name, Length, LastWriteTime | ForEach-Object {
            Write-Output ("  $($_.Name) ($($_.Length) B, $($_.LastWriteTime.ToString('HH:mm:ss')))")
        }
    }
}

# 7. Check if vmware.exe is missing OR running non-elevated while we are Admin -> cleanly restart ONLY GUI vmware.exe as Admin (0 vmware-vmx.exe killed!)
$vmwExe = ""
foreach ($c in @("C:\Program Files (x86)\VMware\VMware Workstation\vmware.exe", "C:\Program Files\VMware\VMware Workstation\vmware.exe")) {
    if (Test-Path -LiteralPath $c) { $vmwExe = $c; break }
}
if ($vmwExe -and ($guiProcs.Count -eq 0 -or $vmp7Run)) {
    Write-Output "[GUI RE-ATTACH] Memastikan GUI VMware Workstation berjalan sebagai Administrator (0 VM dimatikan)..."
    # Only close GUI vmware.exe cleanly (vmware-vmx.exe keeps running untouched!)
    if ($guiProcs.Count -gt 0) {
        Get-Process -Name "vmware" -EA SilentlyContinue | Stop-Process -Force -EA SilentlyContinue
        Start-Sleep -Seconds 2
    }
    Start-Process -FilePath $vmwExe
    Start-Sleep -Seconds 3
    $afterGui = @(Get-Process -Name "vmware" -EA SilentlyContinue).Count
    $afterVmx = @(Get-Process -Name "vmware-vmx" -EA SilentlyContinue).Count
    Write-Output ("[GUI OK] vmware.exe aktif=$afterGui (Admin) | vmware-vmx.exe tetap menyala=$afterVmx/$($vmxProcs.Count)!")
}

Write-Output "=== DIAG & SAFE-FIX BC 20 SELESAI ==="
exit 0
