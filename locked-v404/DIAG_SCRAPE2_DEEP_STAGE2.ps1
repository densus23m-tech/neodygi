<#
.SYNOPSIS
    DIAG_SCRAPE2_DEEP_STAGE2.ps1 — 5-second 100% READ-ONLY deep latency & bloat probe for PC SCRAPE 2:
    1) MSI Center / Dragon Center / cFosSpeed / LAN Manager processes, services, drivers, startup entries
    2) Per-core CPU usage, DPC %, Interrupt %, Processor Queue Length, Context Switches/sec
    3) Exact per-PID CPU% for each vmware-vmx.exe (VM 5, VM 7, VM WEB 1) + top 15 all processes by CPU%
    4) Display resolution, refresh rate, GPU Engine util (3D / Copy / Video Encode / Video Decode)
    5) Non-Microsoft / third-party running services & startup apps
#>
$ErrorActionPreference = "Continue"
function Log([string]$m) { [Console]::WriteLine($m) }

Log "======================================================================"
Log "  DIAG_SCRAPE2_DEEP_STAGE2 (READ-ONLY) | $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')"
Log "======================================================================"

# 1. MSI CENTER / CFOSSPEED / THIRD-PARTY BLOAT CHECK
Log "`n--- [1] MSI CENTER / CFOSSPEED / 3RD-PARTY SERVICES & PROCESSES ---"
$msiProcs = @(Get-Process -EA SilentlyContinue | Where-Object { $_.ProcessName -match '(?i)MSI|Central|Companion|Mystic|LightKeeper|CC_Engine|VoiceControl|cfos|Dragon|Nahimic|Realtek|RtkAud|GameFirst|A-Volute|OneDC|SDK|Update|LHM|LibreHardware' })
Log "Matched Procs ($($msiProcs.Count)):"
foreach ($p in ($msiProcs | Sort-Object WorkingSet64 -Descending)) {
    Log ("  PID={0,-6} {1,-30} WS={2,6:N1}MB Priv={3,6:N1}MB CPU={4,6:N1}s Win='{5}'" -f $p.Id, $p.ProcessName, ($p.WorkingSet64/1MB), ($p.PrivateMemorySize64/1MB), $(try{$p.CPU}catch{0}), $p.MainWindowTitle)
}

Log "MSI / NVIDIA / 3rd-party Running Services:"
Get-CimInstance Win32_Service -Filter "State='Running'" -EA SilentlyContinue | Where-Object {
    $_.PathName -notmatch '^C:\\Windows\\system32\\(svchost|lsass|services|wininit|spoolsv|lsm)' -and
    $_.Name -notmatch '^(WinDefend|WdNisSvc|SecurityHealthService)$'
} | Sort-Object Name | ForEach-Object {
    Log ("  SVC {0,-32} ({1}) | Start={2} | Path={3}" -f $_.Name, $_.DisplayName, $_.StartMode, $_.PathName)
}

# Check MSI / cFosSpeed network filter drivers
Log "Active NIC Bindings (check for cFosSpeed / MSI LAN Manager / filter bloat):"
Get-NetAdapterBinding -Name "Ethernet" -EA SilentlyContinue | Where-Object { $_.Enabled -eq $true } | ForEach-Object {
    Log ("  Bind: {0,-38} | ComponentID={1}" -f $_.DisplayName, $_.ComponentID)
}

# 2. DPC, INTERRUPTS, PER-CORE CPU, PROCESSOR QUEUE, CONTEXT SWITCHES
Log "`n--- [2] DPC / INTERRUPT / QUEUE / PER-CORE CPU ---"
try {
    $sysC = Get-Counter @(
        "\Processor(_Total)\% Processor Time",
        "\Processor(_Total)\% DPC Time",
        "\Processor(_Total)\% Interrupt Time",
        "\Processor(_Total)\DPCs Queued/sec",
        "\Processor(_Total)\Interrupts/sec",
        "\System\Processor Queue Length",
        "\System\Context Switches/sec"
    ) -SampleInterval 1 -MaxSamples 2 -EA SilentlyContinue
    if ($sysC) {
        $last = $sysC | Select-Object -Last 1
        foreach ($s in $last.CounterSamples) {
            $nm = ($s.Path -replace '^\\\\[^\\]+\\','')
            Log ("  {0,-44} = {1,10:N2}" -f $nm, $s.CookedValue)
        }
    }
    $cores = Get-Counter "\Processor(*)\% Processor Time" -SampleInterval 1 -MaxSamples 1 -EA SilentlyContinue
    if ($cores) {
        $cStr = @($cores.CounterSamples | Where-Object { $_.InstanceName -ne '_total' } | Sort-Object { [int]$_.InstanceName } | ForEach-Object { "C$($_.InstanceName)=$([math]::Round($_.CookedValue,0))%" })
        Log "  Per-Thread CPU: $($cStr -join ' ')"
    }
} catch { Log "  [ERR2] $($_.Exception.Message)" }

# 3. EXACT PER-PID CPU% (4-SEC DELTA) INCLUDING EACH VMWARE-VMX & TOP 15 OVERALL
Log "`n--- [3] TOP 15 PROCESSES BY EXACT 4-SEC CPU% (PER-PID) ---"
$cpuCnt = [Environment]::ProcessorCount
$wmiCmd = @{}
Get-CimInstance Win32_Process -EA SilentlyContinue | ForEach-Object { $wmiCmd[[int]$_.ProcessId] = [string]$_.CommandLine }

$s1 = @{}
foreach ($p in @(Get-Process -EA SilentlyContinue)) {
    try { $s1[$p.Id] = @{ Name=$p.ProcessName; Cpu=$p.TotalProcessorTime.TotalMilliseconds; Ws=($p.WorkingSet64/1MB); Thr=$p.Threads.Count; Hnd=$p.HandleCount; Prio=([string]$p.PriorityClass) } } catch {}
}
$sw = [System.Diagnostics.Stopwatch]::StartNew()
Start-Sleep -Seconds 4
$cap = $sw.ElapsedMilliseconds * $cpuCnt
$rows = @()
foreach ($p in @(Get-Process -EA SilentlyContinue)) {
    if ($p.ProcessName -eq "Idle") { continue }
    try {
        $curCpu = $p.TotalProcessorTime.TotalMilliseconds
        $prevCpu = if ($s1.ContainsKey($p.Id)) { $s1[$p.Id].Cpu } else { $curCpu }
        $pct = (($curCpu - $prevCpu) * 100.0) / $cap
        $tag = ""
        if ($p.ProcessName -eq "vmware-vmx" -and $wmiCmd.ContainsKey($p.Id) -and $wmiCmd[$p.Id] -match '([^\\"]+)\.vmx') { $tag = $Matches[1] }
        $rows += [PSCustomObject]@{
            PID=$p.Id; Name=$p.ProcessName; Tag=$tag; CpuPct=[math]::Round($pct,2);
            WsMb=[math]::Round($p.WorkingSet64/1MB,1); Thr=$p.Threads.Count; Hnd=$p.HandleCount;
            Prio=try{[string]$p.PriorityClass}catch{"?"}
        }
    } catch {}
}
$rows | Sort-Object CpuPct -Descending | Select-Object -First 15 | ForEach-Object {
    Log ("  PID={0,-6} {1,-22} {2,-12} CPU={3,6:N2}% | WS={4,7:N1}MB | Thr={5,3} Hnd={6,5} | Prio={7}" -f $_.PID, $_.Name, $_.Tag, $_.CpuPct, $_.WsMb, $_.Thr, $_.Hnd, $_.Prio)
}

# 4. DISPLAY RESOLUTION, REFRESH RATE & GPU ENGINE UTILIZATION
Log "`n--- [4] DISPLAY MODE & GPU ENGINES ---"
Get-CimInstance Win32_VideoController -EA SilentlyContinue | ForEach-Object {
    Log "  Display: $($_.Name) | Res=$($_.CurrentHorizontalResolution)x$($_.CurrentVerticalResolution) @ $($_.CurrentRefreshRate)Hz | BPP=$($_.CurrentBitsPerPixel) | Status=$($_.Status)"
}
try {
    $ge = Get-Counter "\GPU Engine(*)\Utilization Percentage" -SampleInterval 1 -MaxSamples 1 -EA SilentlyContinue
    if ($ge) {
        $byEng = @{}
        foreach ($c in $ge.CounterSamples) {
            if ($c.CookedValue -ge 0.5 -and $c.Path -match 'pid_(\d+)_.*engtype_([^)]+)') {
                $k = "PID=$($Matches[1])($($Matches[2]))"
                $byEng[$k] = [double]$byEng[$k] + $c.CookedValue
            }
        }
        $byEng.GetEnumerator() | Sort-Object Value -Descending | Select-Object -First 10 | ForEach-Object {
            $pidN = if ($_.Key -match 'PID=(\d+)') { [int]$Matches[1] } else { 0 }
            $pn = try { (Get-Process -Id $pidN -EA Stop).ProcessName } catch { "?" }
            Log ("  GPU Eng: {0,-26} {1,-20} = {2,5:N1}%" -f $_.Key, $pn, $_.Value)
        }
    }
} catch {}

# 5. TIMER RESOLUTION & STARTUP ITEMS
Log "`n--- [5] STARTUP RUN & TASKBAR/APPS ---"
foreach ($rk in @("HKCU:\Software\Microsoft\Windows\CurrentVersion\Run", "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run", "HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Run")) {
    if (Test-Path $rk) {
        $props = (Get-ItemProperty -LiteralPath $rk -EA SilentlyContinue).PSObject.Properties | Where-Object { $_.Name -notlike 'PS*' }
        foreach ($pr in $props) { Log "  RUN [$rk] $($pr.Name) = $($pr.Value)" }
    }
}
Log "=== DIAG_SCRAPE2_DEEP_STAGE2 DONE ==="
exit 0
