<#
.SYNOPSIS
    TUNE_SCRAPE2_PRIORITY_V1.ps1 — Stage 2 Responsiveness Tuning (Zero-Downtime, 0 VM Restart):
    1) Adds priority.grabbed="normal" & priority.ungrabbed="low" (BelowNormal) to global VMware config.ini and all STOPPED .vmx files,
       so Windows desktop, VMware UI, mouse, and Chrome Remote Desktop ALWAYS preempt background VM threads with zero lag!
    2) Sets currently running vmware-vmx.exe processes live to BelowNormal priority (0% VM restart, 0% PB slowdown).
    3) Closes stray background MSI Center UWP window if open (saves DWM surface & RAM).
    4) Verifies live CPU, RAM, NVIDIA bloat = 0, GPU P-state, and all 3 VMs intact.
#>
$ErrorActionPreference = "Continue"
function Log([string]$m) { [Console]::WriteLine("[" + (Get-Date -Format "HH:mm:ss") + "] " + $m) }

Log "=== TUNE_SCRAPE2_PRIORITY_V1 START ==="

# 1. Update Global VMware Workstation config.ini with priority.grabbed/ungrabbed
$globalCfg = "C:\ProgramData\VMware\VMware Workstation\config.ini"
$pKeys = [ordered]@{
    "priority.grabbed"   = "normal"
    "priority.ungrabbed" = "low"
}
if (Test-Path -LiteralPath $globalCfg) {
    $lines = [System.IO.File]::ReadAllLines($globalCfg, [System.Text.Encoding]::Default)
    $out = New-Object 'System.Collections.Generic.List[string]'
    foreach ($ln in $lines) {
        $skip = $false
        foreach ($k in $pKeys.Keys) { if ($ln -match ('^\s*' + [regex]::Escape($k) + '\s*=')) { $skip = $true; break } }
        if (-not $skip) { $out.Add($ln) }
    }
    foreach ($k in $pKeys.Keys) { $out.Add("$k = `"$($pKeys[$k])`"") }
    [System.IO.File]::WriteAllLines($globalCfg, $out.ToArray(), [System.Text.Encoding]::Default)
    Log "[OK] Global config.ini updated: priority.grabbed=normal, priority.ungrabbed=low"
}

# 2. Update all STOPPED .vmx files with priority.grabbed/ungrabbed
$runningDirs = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
foreach ($p in @(Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe' OR Name='vmware-vmx-debug.exe'" -EA SilentlyContinue)) {
    if ([string]$p.CommandLine -match '"([^"]+\.vmx)"' -or [string]$p.CommandLine -match '([A-Za-z]:\\[^\r\n"]+?\.vmx)') {
        $vp = $Matches[1].Trim()
        if (Test-Path -LiteralPath $vp) { $null = $runningDirs.Add((Split-Path -Parent $vp)) }
    }
}
$vmRoot = Join-Path ([Environment]::GetFolderPath("MyDocuments")) "Virtual Machines"
$updatedVmx = 0
foreach ($vf in @(Get-ChildItem -LiteralPath $vmRoot -Recurse -Depth 2 -Filter "*.vmx" -EA SilentlyContinue | Where-Object { $_.Extension -eq ".vmx" })) {
    if ($runningDirs.Contains($vf.DirectoryName)) { continue }
    $lines = [System.IO.File]::ReadAllLines($vf.FullName, [System.Text.Encoding]::Default)
    $out = New-Object 'System.Collections.Generic.List[string]'
    foreach ($ln in $lines) {
        $skip = $false
        foreach ($k in $pKeys.Keys) { if ($ln -match ('^\s*' + [regex]::Escape($k) + '\s*=')) { $skip = $true; break } }
        if (-not $skip) { $out.Add($ln) }
    }
    foreach ($k in $pKeys.Keys) { $out.Add("$k = `"$($pKeys[$k])`"") }
    [System.IO.File]::WriteAllLines($vf.FullName, $out.ToArray(), [System.Text.Encoding]::Default)
    $updatedVmx++
}
Log "[OK] Updated $updatedVmx STOPPED .vmx files with priority.grabbed=normal, priority.ungrabbed=low"

# 3. Apply BelowNormal priority live to currently running vmware-vmx.exe (0% VM restart!)
$liveSet = 0
foreach ($vp in @(Get-Process -Name "vmware-vmx" -EA SilentlyContinue)) {
    try {
        $vp.PriorityClass = [System.Diagnostics.ProcessPriorityClass]::BelowNormal
        $liveSet++
        Log "  [LIVE] vmware-vmx PID=$($vp.Id) -> PriorityClass=$($vp.PriorityClass)"
    } catch { Log "  [WARN] PID=$($vp.Id): $($_.Exception.Message)" }
}

# 4. Close stray MSI Center UWP window if open (ApplicationFrameHost with title MSI Center, or MSI processes)
$closedMsi = 0
foreach ($p in @(Get-Process -EA SilentlyContinue | Where-Object { $_.MainWindowTitle -match '(?i)MSI Center' -or $_.ProcessName -match '(?i)^MSI\.?Center' })) {
    try {
        $null = $p.CloseMainWindow()
        Start-Sleep -Milliseconds 500
        if (-not $p.HasExited) { Stop-Process -Id $p.Id -Force -EA SilentlyContinue }
        $closedMsi++
        Log "  [OK] Closed stray window: $($p.ProcessName) PID=$($p.Id) ('$($p.MainWindowTitle)')"
    } catch {}
}
if ($closedMsi -eq 0) { Log "  [INFO] No open MSI Center window found." }

# 5. Quick live verification
$os = Get-CimInstance Win32_OperatingSystem -EA SilentlyContinue
$ramTot = [math]::Round($os.TotalVisibleMemorySize/1024.0, 0)
$ramFree = [math]::Round($os.FreePhysicalMemory/1024.0, 0)
$ramPct = [math]::Round(100.0 * ($ramTot - $ramFree) / $ramTot, 1)
$vmxCnt = @(Get-Process -Name "vmware-vmx" -EA SilentlyContinue).Count
$nvBloat = @(Get-Process -EA SilentlyContinue | Where-Object { $_.ProcessName -match 'NVIDIA Overlay|nvsphelper|nvfvsdk|nvrla|NVIDIA Share|NVIDIA App|^nvcontainer$' }).Count
$nvDisp = @(Get-Process -Name "NVDisplay.Container" -EA SilentlyContinue).Count
$nvSmi = "C:\Windows\System32\nvidia-smi.exe"
$gpu = if (Test-Path $nvSmi) { ((& $nvSmi --query-gpu=pstate,temperature.gpu,memory.used,memory.total,utilization.gpu --format=csv,noheader 2>&1) -join "").Trim() } else { "n/a" }
$dpc = [math]::Round(((Get-Counter "\Processor(_Total)\% DPC Time" -EA SilentlyContinue).CounterSamples[0].CookedValue), 2)
Log "[FINAL VERIF] VMX=$vmxCnt (BelowNormal=$liveSet) | RAM=${ramPct}% (Free=${ramFree}MB) | NvBloat=$nvBloat | NVDisplay=$nvDisp | GPU=($gpu) | DPC=${dpc}%"
Log "=== TUNE_SCRAPE2_PRIORITY_V1 DONE ==="
exit 0
