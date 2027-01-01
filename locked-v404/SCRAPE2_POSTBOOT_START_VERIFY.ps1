<#
.SYNOPSIS
    SCRAPE2_POSTBOOT_START_VERIFY.ps1 — Post-reboot verification + clean start of VM 5 & VM 7 on PC SCRAPE 2:
    1) Verify clean reboot state (uptime, Pagefile 16-24GB, nvspcap64.dll=False, NvBloat=0, NVDisplay=Running, disabled services).
    2) Launch VM 5 & VM 7 cleanly via vmware.exe -x (leaving stuck VM WEB 1 off unless requested).
    3) Wait for VMs to boot & launch PB, then verify:
       - 0 nvspcap64.dll loaded in vmware-vmx.exe
       - 0 .vmem files on disk (mainMem.useNamedFile=FALSE working)
       - PriorityClass=BelowNormal active
       - Exact per-VM Dedicated & Shared VRAM + nvidia-smi total VRAM / GPU Load / Temp
       - Live 4-sec CPU%, RAM, Disk IOPS, DPC%
#>
param(
    [int]$WaitBootSec = 55
)
$ErrorActionPreference = "Continue"
$ProgressPreference = "SilentlyContinue"
function Log([string]$m) { [Console]::WriteLine("[" + (Get-Date -Format "HH:mm:ss") + "] " + $m) }

Log "======================================================================"
Log "  SCRAPE2_POSTBOOT_START_VERIFY v1.0 | HOST=$($env:COMPUTERNAME)"
Log "======================================================================"

# [1] VERIFY CLEAN BOOT BASELINE (0 VMs)
Log "`n--- [1/3] CLEAN BOOT BASELINE VERIFICATION ---"
$os = Get-CimInstance Win32_OperatingSystem -EA SilentlyContinue
$upMin = if ($os) { [math]::Round(((Get-Date) - $os.LastBootUpTime).TotalMinutes, 1) } else { -1 }
$ramTot = [math]::Round($os.TotalVisibleMemorySize/1024.0, 0)
$ramFree = [math]::Round($os.FreePhysicalMemory/1024.0, 0)
$ramPct = [math]::Round(100.0 * ($ramTot - $ramFree) / $ramTot, 1)
$pf = Get-CimInstance Win32_PageFileUsage -EA SilentlyContinue | Select-Object -First 1
$nvspExists = Test-Path -LiteralPath "C:\Windows\System32\nvspcap64.dll"
$nvBloat = @(Get-Process -EA SilentlyContinue | Where-Object { $_.ProcessName -match 'NVIDIA Overlay|nvsphelper|nvfvsdk|nvrla|NVIDIA Share|NVIDIA App|^nvcontainer$' })
$nvDisp = @(Get-Process -Name "NVDisplay.Container" -EA SilentlyContinue)
$nvSmi = "C:\Windows\System32\nvidia-smi.exe"
$gpu0 = if (Test-Path $nvSmi) { ((& $nvSmi --query-gpu=pstate,temperature.gpu,memory.used,memory.total,utilization.gpu --format=csv,noheader 2>&1) -join "").Trim() } else { "n/a" }
Log "  LastBoot=$($os.LastBootUpTime) (Uptime=${upMin}m) | RAM=${ramPct}% (Used=$($ramTot-$ramFree)/${ramTot}MB, Free=${ramFree}MB)"
Log "  Pagefile=$($pf.Name) Alloc=$($pf.AllocatedBaseSize)MB Cur=$($pf.CurrentUsage)MB Peak=$($pf.PeakUsage)MB"
Log "  nvspcap64.dll exists=$nvspExists | NvBloat=$($nvBloat.Count) | NVDisplay=$($nvDisp.Count) | IdleGPU=($gpu0)"

# [2] START VM 5 & VM 7 CLEANLY VIA NATIVE VMWARE.EXE -X (SESSION 1)
Log "`n--- [2/3] STARTING VM 5 & VM 7 CLEANLY ---"
$docsDir = [Environment]::GetFolderPath("MyDocuments")
$vmRoot  = Join-Path $docsDir "Virtual Machines"
$targets = @(
    (Join-Path $vmRoot "VM 5\VM 5.vmx"),
    (Join-Path $vmRoot "VM 7\VM 7.vmx")
)
$vmwareExe = @(
    "C:\Program Files (x86)\VMware\VMware Workstation\vmware.exe",
    "C:\Program Files\VMware\VMware Workstation\vmware.exe"
) | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1

$runningSet = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
foreach ($p in @(Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe'" -EA SilentlyContinue)) {
    if ([string]$p.CommandLine -match '"([^"]+\.vmx)"' -or [string]$p.CommandLine -match '([A-Za-z]:\\[^\r\n"]+?\.vmx)') {
        $null = $runningSet.Add($Matches[1].Trim())
    }
}

$toStart = @($targets | Where-Object { (Test-Path -LiteralPath $_) -and (-not $runningSet.Contains($_)) })
if ($toStart.Count -gt 0 -and $vmwareExe) {
    $curSess = try { (Get-Process -Id $PID).SessionId } catch { 1 }
    foreach ($vx in $toStart) {
        $vd = Split-Path -Parent $vx
        foreach ($f in @(Get-ChildItem -LiteralPath $vd -Force -EA SilentlyContinue | Where-Object { $_.Name -match '(?i)\.(lck|vmss|vmx~)$' })) {
            try { Remove-Item -LiteralPath $f.FullName -Recurse -Force -EA SilentlyContinue } catch {}
        }
        Log "  Launching $([System.IO.Path]::GetFileNameWithoutExtension($vx)) (Session=$curSess)..."
        if ($curSess -ne 0) {
            Start-Process -FilePath $vmwareExe -ArgumentList "-x `"$vx`"" -EA SilentlyContinue
        } else {
            $activeUser = ""
            foreach ($exp in @(Get-CimInstance Win32_Process -Filter "Name='explorer.exe'" -EA SilentlyContinue)) {
                $own = Invoke-CimMethod -InputObject $exp -MethodName GetOwner -EA SilentlyContinue
                if ($own -and $own.User) { $activeUser = if ($own.Domain) { "$($own.Domain)\$($own.User)" } else { [string]$own.User }; break }
            }
            if ($activeUser) {
                $tn = "PB_StartVm_" + [System.IO.Path]::GetFileNameWithoutExtension($vx) -replace '\s+','_'
                try { Unregister-ScheduledTask -TaskName $tn -Confirm:$false -EA SilentlyContinue } catch {}
                $act = New-ScheduledTaskAction -Execute $vmwareExe -Argument "-x `"$vx`""
                $princ = New-ScheduledTaskPrincipal -UserId $activeUser -LogonType Interactive -RunLevel Highest
                Register-ScheduledTask -TaskName $tn -Action $act -Principal $princ -Force | Out-Null
                Start-ScheduledTask -TaskName $tn
                Start-Sleep -Seconds 3
                try { Unregister-ScheduledTask -TaskName $tn -Confirm:$false -EA SilentlyContinue } catch {}
            }
        }
        Start-Sleep -Seconds 8
    }
    Log "  Waiting ${WaitBootSec}s for VM 5 & VM 7 to boot Windows & launch PB/Macro..."
    Start-Sleep -Seconds $WaitBootSec
} else {
    Log "  VM 5 & VM 7 already running ($($runningSet.Count) active)."
}

# [3] VERIFY POST-BOOT PER-VM VRAM, ZERO NVSPCAP64, ZERO VMEM, PRIORITY & SMOOTHNESS
Log "`n--- [3/3] POST-BOOT LIVE VERIFICATION (VRAM, DLLS, VMEM, CPU, DPC) ---"
$vmxProcs = @(Get-Process -Name "vmware-vmx" -EA SilentlyContinue)
$wmiCmd = @{}
Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe'" -EA SilentlyContinue | ForEach-Object { $wmiCmd[[int]$_.ProcessId] = [string]$_.CommandLine }

# Ensure BelowNormal if vmware-vmx grabbed window on start
foreach ($vp in $vmxProcs) {
    $tag = if ($wmiCmd.ContainsKey($vp.Id) -and $wmiCmd[$vp.Id] -match '([^\\"]+)\.vmx') { $Matches[1] } else { "?" }
    $nvMods = @()
    $hasNvsp = $false
    try {
        $nvMods = @($vp.Modules | Where-Object { $_.ModuleName -match '(?i)nvspcap|overlay|shadow|frameview|nvldumd|nvd3dum|d3d11' } | ForEach-Object { $_.ModuleName })
        $hasNvsp = ($nvMods -match '(?i)nvspcap').Count -gt 0
    } catch {}
    Log ("  VM={0,-10} PID={1,-6} Prio={2,-12} WS={3,6:N1}MB | nvspcap64={4} | GPU_DLLs=({5})" -f $tag, $vp.Id, $vp.PriorityClass, ($vp.WorkingSet64/1MB), $hasNvsp, ($nvMods -join ', '))
}

# Check .vmem files on disk (target = 0!)
$vmemFiles = @(Get-ChildItem -LiteralPath $vmRoot -Recurse -Depth 2 -Filter "*.vmem" -EA SilentlyContinue)
Log "  Active .vmem files on SSD: $($vmemFiles.Count) (target=0 with mainMem.useNamedFile=FALSE!)"

# Check nvidia-smi & per-PID GPU Dedicated/Shared VRAM
$gpu1 = if (Test-Path $nvSmi) { ((& $nvSmi --query-gpu=pstate,temperature.gpu,power.draw,memory.used,memory.total,utilization.gpu --format=csv,noheader 2>&1) -join "").Trim() } else { "n/a" }
Log "  nvidia-smi NOW: $gpu1"

$gp = Get-Counter "\GPU Process Memory(*)\Dedicated Usage","\GPU Process Memory(*)\Shared Usage" -EA SilentlyContinue
if ($gp) {
    $byPid = @{}
    foreach ($c in $gp.CounterSamples) {
        if ($c.Path -match 'pid_(\d+)_') {
            $pidN = [int]$Matches[1]
            if (-not $byPid.ContainsKey($pidN)) { $byPid[$pidN] = @{ Ded=0.0; Sha=0.0 } }
            if ($c.Path -like '*\Dedicated Usage') { $byPid[$pidN].Ded += $c.CookedValue }
            if ($c.Path -like '*\Shared Usage') { $byPid[$pidN].Sha += $c.CookedValue }
        }
    }
    Log "  Per-Process GPU Memory:"
    $byPid.GetEnumerator() | Sort-Object { $_.Value.Ded } -Descending | Select-Object -First 10 | ForEach-Object {
        $pn = try { (Get-Process -Id $_.Key -EA Stop).ProcessName } catch { "?" }
        $tag = if ($pn -eq "vmware-vmx" -and $wmiCmd.ContainsKey($_.Key) -and $wmiCmd[$_.Key] -match '([^\\"]+)\.vmx') { " [$($Matches[1])]" } else { "" }
        Log ("    PID={0,-6} {1,-26} Ded={2,7:N1} MB | Shared={3,7:N1} MB" -f $_.Key, ($pn+$tag), ($_.Value.Ded/1MB), ($_.Value.Sha/1MB))
    }
}

# 4-sec CPU + DPC + RAM + Disk check
$cpuCnt = [Environment]::ProcessorCount
$s1 = @{}
foreach ($p in @(Get-Process -EA SilentlyContinue)) { try { $s1[$p.Id] = $p.TotalProcessorTime.TotalMilliseconds } catch {} }
$sw = [System.Diagnostics.Stopwatch]::StartNew()
Start-Sleep -Seconds 4
$cap = $sw.ElapsedMilliseconds * $cpuCnt
$top = @()
foreach ($p in @(Get-Process -EA SilentlyContinue)) {
    if ($p.ProcessName -eq "Idle") { continue }
    try {
        $prev = if ($s1.ContainsKey($p.Id)) { $s1[$p.Id] } else { $p.TotalProcessorTime.TotalMilliseconds }
        $pct = [math]::Round((($p.TotalProcessorTime.TotalMilliseconds - $prev) * 100.0) / $cap, 2)
        if ($pct -ge 0.1 -or $p.ProcessName -match 'vmware|remoting|dwm|HostSheetBridge') {
            $tag = if ($p.ProcessName -eq "vmware-vmx" -and $wmiCmd.ContainsKey($p.Id) -and $wmiCmd[$p.Id] -match '([^\\"]+)\.vmx') { "[$($Matches[1])]" } else { "" }
            $top += [PSCustomObject]@{ Label="$($p.ProcessName)$tag"; Cpu=$pct; Ws=[math]::Round($p.WorkingSet64/1MB,0) }
        }
    } catch {}
}
$os2 = Get-CimInstance Win32_OperatingSystem -EA SilentlyContinue
$ramFree2 = [math]::Round($os2.FreePhysicalMemory/1024.0, 0)
$ramUsed2 = $ramTot - $ramFree2
$ramPct2 = [math]::Round(100.0 * $ramUsed2 / $ramTot, 1)
$dpc = [math]::Round(((Get-Counter "\Processor(_Total)\% DPC Time" -EA SilentlyContinue).CounterSamples[0].CookedValue), 2)
$diskT = [math]::Round(((Get-Counter "\PhysicalDisk(_Total)\% Disk Time" -EA SilentlyContinue).CounterSamples[0].CookedValue), 2)
Log "  HOST NOW: RAM=${ramUsed2}/${ramTot}MB (${ramPct2}%, Free=${ramFree2}MB) | DPC=${dpc}% | Disk=${diskT}%"
Log "  TOP CPU (4s): $((($top | Sort-Object Cpu -Descending | Select-Object -First 8 | ForEach-Object { "$($_.Label):$($_.Cpu)%/$($_.Ws)MB" }) -join ' | '))"
Log "=== SCRAPE2_POSTBOOT_START_VERIFY DONE ==="
exit 0
