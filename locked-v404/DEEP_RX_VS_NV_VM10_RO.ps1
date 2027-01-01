<#
.SYNOPSIS
    DEEP_RX_VS_NV_VM10_RO.ps1 — 100% READ-ONLY deep forensic comparing AMD RX vs NVIDIA on VMware 10 (and RX on VMware 12):
    1) Host GPU/CPU/RAM/VMware hardware, driver, AMD/NVIDIA overlay processes, .vmem count, VMX priorities
    2) Loaded GPU DLLs inside vmware-vmx.exe (VM 1) + VM 1.vmx & config.ini + VM 1\vmware.log MKS/SVGA/D3D/GL/WDDM lines
    3) 18-second 1Hz per-engine (3D/Copy/Compute/Video) & per-VM/per-Room GPU 3D% waveform + per-VM Dedicated/Shared VRAM
    4) Point Blank GB process metrics: EnvSet\env_settings.ini + BC.log FPSLOG, i3LoadingProfiler load times, P2PStart/EndBattle cycle timings
    5) Inside Guest VM 1 (cmd.exe safe): OS, GPU driver/vm3dum.dll, PointBlank.exe WS/CPU/Prio, DWM, MacroRecorder
#>
$ErrorActionPreference = "Continue"
function Log([string]$m) { [Console]::WriteLine($m) }

$docsDir = [Environment]::GetFolderPath("MyDocuments")
$vmRoot  = Join-Path $docsDir "Virtual Machines"
$vmrun   = @(
    "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe",
    "C:\Program Files\VMware\VMware Workstation\vmrun.exe"
) | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1

Log "============================================================================"
Log "  DEEP_RX_VS_NV_VM10_RO | HOST=$($env:COMPUTERNAME) | $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')"
Log "============================================================================"

# 1. HARDWARE, GPU, VMWARE VERSION, OVERLAY/BLOAT PROCESSES, VMX PRIORITIES, .VMEM
Log "`n--- [1] HOST HARDWARE, GPU DRIVER, VMWARE, OVERLAYS & VMX STATE ---"
$gpu = @(Get-CimInstance Win32_VideoController -EA SilentlyContinue)
foreach ($g in $gpu) {
    Log ("  GPU: {0} | Drv={1} ({2}) | AdapterRAM={3:N0}MB | Mode={4}x{5}@{6}Hz | PNP={7}" -f $g.Name, $g.DriverVersion, $g.DriverDate, ($g.AdapterRAM/1MB), $g.CurrentHorizontalResolution, $g.CurrentVerticalResolution, $g.CurrentRefreshRate, $g.PNPDeviceID)
}
# Check actual 64-bit DedicatedVideoMemory from registry (AdapterRAM caps at 4GB in WMI!)
Get-ChildItem "HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}" -EA SilentlyContinue | Where-Object { $_.PSChildName -match '^\d{4}$' } | ForEach-Object {
    $p = Get-ItemProperty $_.PSPath -EA SilentlyContinue
    if ($p.DriverDesc) {
        $qw = $p.'HardwareInformation.qwMemorySize'
        $mb = if ($qw -is [byte[]]) { [BitConverter]::ToUInt64($qw,0)/1MB } elseif ($qw) { [double]$qw/1MB } else { 0 }
        Log ("  REG_GPU[$($_.PSChildName)]: $($p.DriverDesc) | Ver=$($p.DriverVersion) | qwVRAM={0:N0}MB | Catalyst=$($p.Catalyst_Version) | RadeonSW=$($p.RadeonSoftwareVersion)" -f $mb)
    }
}
$vmxExe = @(
    "C:\Program Files (x86)\VMware\VMware Workstation\x64\vmware-vmx.exe",
    "C:\Program Files\VMware\VMware Workstation\x64\vmware-vmx.exe"
) | Where-Object { Test-Path $_ } | Select-Object -First 1
if ($vmxExe) {
    $vi = (Get-Item $vmxExe).VersionInfo
    Log ("  VMware: {0} | Product={1} | FileVer={2}" -f $vmxExe, $vi.ProductVersion, $vi.FileVersion)
}
# Check AMD/NVIDIA software & overlay processes
$ovProcs = @(Get-Process -EA SilentlyContinue | Where-Object { $_.ProcessName -match '(?i)radeon|amdrs|amdow|atieclxx|atiesrxx|cncmd|nvcontainer|nvdisplay|nvidia|shadowplay|overlay|presentmon|rtss|afterburner' })
Log ("  GPU Vendor Services/Overlays ($($ovProcs.Count)): " + (($ovProcs | ForEach-Object { "$($_.ProcessName)(WS=$([Math]::Round($_.WorkingSet64/1MB))M,CPU=$([Math]::Round($_.CPU,1))s)" }) -join "; "))

# VMX count, priorities, .vmem count
$vmxProcs = @(Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe'" -EA SilentlyContinue)
$pidVm = @{}
$prioCounts = @{}
foreach ($vp in $vmxProcs) {
    $id = [int]$vp.ProcessId
    if ([string]$vp.CommandLine -match '([^\\"]+)\.vmx') { $pidVm[$id] = $Matches[1] } else { $pidVm[$id] = "pid_$id" }
    try {
        $pr = [string](Get-Process -Id $id -EA Stop).PriorityClass
        $prioCounts[$pr] = [int]$prioCounts[$pr] + 1
    } catch {}
}
$vmemFiles = @(Get-ChildItem $vmRoot -Recurse -Filter "*.vmem" -EA SilentlyContinue)
$vmemGB = (($vmemFiles | Measure-Object Length -Sum).Sum) / 1GB
Log ("  Running VMX=$($vmxProcs.Count) | Priorities=" + (($prioCounts.GetEnumerator() | ForEach-Object { "$($_.Key):$($_.Value)" }) -join ",") + (" | .vmem=$($vmemFiles.Count) ({0:N2} GB)" -f $vmemGB))
$mm = Get-MMAgent -EA SilentlyContinue
$sysm = (Get-Service SysMain -EA SilentlyContinue).Status
Log ("  SysMain=$sysm | MMAgent: MemComp=$($mm.MemoryCompression) PageComb=$($mm.PageCombining)")
$gd = Get-ItemProperty "HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers" -EA SilentlyContinue
Log ("  GraphicsDrivers: HwSchMode=$($gd.HwSchMode) TdrLevel=$($gd.TdrLevel) TdrDelay=$($gd.TdrDelay)")
Log ("  PowerPlan: " + ((powercfg /getactivescheme 2>&1) -join ' '))
foreach ($vg in @(Get-Process -Name "vmware" -EA SilentlyContinue)) {
    Log ("  GUI vmware.exe: PID=$($vg.Id) WS=$([Math]::Round($vg.WorkingSet64/1MB))MB Threads=$($vg.Threads.Count) CPU=$([Math]::Round($vg.CPU,1))s Title='$($vg.MainWindowTitle)'")
}

# 2. LOADED GPU DLLs IN VM 1 + VM 1.vmx + config.ini + VM 1\vmware.log MKS/SVGA/WDDM LINES
Log "`n--- [2] VM 1 LOADED GPU DLLs, VMX CONFIG & vmware.log RENDERER/WDDM ---"
$firstVm = ($pidVm.GetEnumerator() | Sort-Object { if ($_.Value -match '(\d+)') { [int]$Matches[1] } else { 999 } } | Select-Object -First 1)
if ($firstVm) {
    Log "  Inspecting $($firstVm.Value) (PID=$($firstVm.Key)):"
    try {
        $mods = (Get-Process -Id $firstVm.Key -EA Stop).Modules | Where-Object { $_.ModuleName -match '(?i)d3d|dxgi|ati|amd|nv|opengl|gl|gdi|vulkan|vk|ovl|cap' } | Select-Object -ExpandProperty ModuleName
        Log ("  GPU DLLs: " + ($mods -join ", "))
    } catch { Log "  DLL err: $($_.Exception.Message)" }
    # Check CPU times of top threads inside this vmware-vmx.exe
    try {
        $thrs = (Get-Process -Id $firstVm.Key -EA Stop).Threads | Sort-Object TotalProcessorTime -Descending | Select-Object -First 6
        Log ("  Top6 Threads CPU(s): " + (($thrs | ForEach-Object { "TID=$($_.Id):$([Math]::Round($_.TotalProcessorTime.TotalSeconds,1))s(prio=$($_.CurrentPriority))" }) -join ", "))
    } catch {}
}
$vm1Dir = Join-Path $vmRoot "VM 1"
if (-not (Test-Path $vm1Dir)) { $vm1Dir = (Get-ChildItem $vmRoot -Directory -EA SilentlyContinue | Select-Object -First 1).FullName }
if ($vm1Dir) {
    $vmxFile = Get-ChildItem $vm1Dir -Filter "*.vmx" -EA SilentlyContinue | Select-Object -First 1
    if ($vmxFile) {
        Log "  [VMX: $($vmxFile.Name)]"
        Get-Content $vmxFile.FullName -EA SilentlyContinue | Where-Object { $_ -match '(?i)virtualHW|guestOS|memsize|numvcpus|mks\.|svga\.|mainMem|MemTrim|priority|sched\.mem|cpuid' } | ForEach-Object { Log "    $_" }
    }
    $vl = Join-Path $vm1Dir "vmware.log"
    if (Test-Path $vl) {
        Log "  [vmware.log MKS/SVGA/Renderer/WDDM lines]:"
        Get-Content $vl -EA SilentlyContinue | Where-Object { $_ -match '(?i)D3D-Backend|GDI-Backend|GL-Backend|DX11Renderer|GLRenderer|OpenGL Renderer|vm3d:|WDDM|Ignoring svga|SVGA: Number|Maximum display|gfbSize|Adapter|Device|MKS-RenderMain|MKS-HWinCompMux|notEnumAndNoDefault|D3D9|Reset' } | Select-Object -First 45 | ForEach-Object {
            Log ("    " + $_.Substring(0, [Math]::Min(180, $_.Length)))
        }
        Log "  [vmware.log RECENT Renderer/Warn/Reset tail]:"
        Get-Content $vl -Tail 150 -EA SilentlyContinue | Where-Object { $_ -match '(?i)D3D|DX11|GL-|GDI-|mks|svga|warn|error|fail|reset|lost|stall|timeout' } | Select-Object -Last 15 | ForEach-Object {
            Log ("    " + $_.Substring(0, [Math]::Min(180, $_.Length)))
        }
    }
}
$cfgIni = "C:\ProgramData\VMware\VMware Workstation\config.ini"
if (Test-Path $cfgIni) {
    Log "  [Global config.ini]:"
    Get-Content $cfgIni -EA SilentlyContinue | Where-Object { $_.Trim() -ne "" } | ForEach-Object { Log "    $_" }
}

# 3. 18-SEC 1Hz ALL-ENGINE GPU WAVEFORM + PER-ROOM 3D% + PER-VM DEDICATED & SHARED VRAM
Log "`n--- [3] 18-SEC 1Hz GPU ENGINE BREAKDOWN & PER-ROOM 3D% WAVEFORM ---"
$allEngMax = @{}; $allEngSum = @{}
$vmx3dSeries = New-Object System.Collections.Generic.List[double]
$perPidSum = @{}; $perPidMax = @{}

for ($i = 1; $i -le 18; $i++) {
    $c = (Get-Counter "\GPU Engine(*)\Utilization Percentage" -SampleInterval 1 -MaxSamples 1 -EA SilentlyContinue).CounterSamples
    $engCur = @{}
    $byPid3d = @{}
    foreach ($s in $c) {
        if ($s.CookedValue -gt 0.05) {
            $et = "other"
            if ($s.Path -match 'engtype_([^)\s]+)') { $et = $Matches[1] }
            $engCur[$et] = [double]$engCur[$et] + $s.CookedValue
            if ($et -match '^3D$|^HighPriority3D$' -and $s.Path -match 'pid_(\d+)_') {
                $id = [int]$Matches[1]
                $byPid3d[$id] = [double]$byPid3d[$id] + $s.CookedValue
            }
        }
    }
    foreach ($kv in $engCur.GetEnumerator()) {
        $allEngSum[$kv.Key] = [double]$allEngSum[$kv.Key] + $kv.Value
        if ($kv.Value -gt [double]$allEngMax[$kv.Key]) { $allEngMax[$kv.Key] = $kv.Value }
    }
    $r1 = 0.0; $r2 = 0.0; $r3 = 0.0; $oth3d = 0.0; $r1Max = 0.0; $r2Max = 0.0; $r3Max = 0.0; $nAct = 0
    foreach ($kv in $byPid3d.GetEnumerator()) {
        $id = $kv.Key; $v = $kv.Value
        $perPidSum[$id] = [double]$perPidSum[$id] + $v
        if ($v -gt [double]$perPidMax[$id]) { $perPidMax[$id] = $v }
        if ($pidVm.ContainsKey($id)) {
            $nAct++
            $num = 0; if ($pidVm[$id] -match '(\d+)') { $num = [int]$Matches[1] }
            if ($num -ge 1 -and $num -le 8)       { $r1 += $v; if ($v -gt $r1Max) { $r1Max = $v } }
            elseif ($num -ge 9 -and $num -le 17)  { $r2 += $v; if ($v -gt $r2Max) { $r2Max = $v } }
            else                                  { $r3 += $v; if ($v -gt $r3Max) { $r3Max = $v } }
        } else { $oth3d += $v }
    }
    $totVmx = $r1 + $r2 + $r3
    $vmx3dSeries.Add($totVmx)
    $engStr = (($engCur.GetEnumerator() | Sort-Object Value -Descending | Select-Object -First 4 | ForEach-Object { "{0}={1:N1}%" -f $_.Key, $_.Value }) -join " ")
    Log ("  T#{0,2}: VMX3D={1,5:N1}% (n={2,2}) | R1(1-8)={3,5:N1}%(mx={4,4:N1}) R2(9-17)={5,5:N1}%(mx={6,4:N1}) R3(18+)={7,5:N1}%(mx={8,4:N1}) Oth={9,4:N1}% | Eng: {10}" -f $i, $totVmx, $nAct, $r1, $r1Max, $r2, $r2Max, $r3, $r3Max, $oth3d, $engStr)
}
$sorted3d = @($vmx3dSeries | Sort-Object)
$avg3d = ($vmx3dSeries | Measure-Object -Average).Average
$p50 = $sorted3d[[int]($sorted3d.Count * 0.50)]
$p95 = $sorted3d[[Math]::Min($sorted3d.Count-1, [int]($sorted3d.Count * 0.95))]
$ge80 = @($vmx3dSeries | Where-Object { $_ -ge 80 }).Count
$ge90 = @($vmx3dSeries | Where-Object { $_ -ge 90 }).Count
Log ("  VMX3D 18s STATS: MIN={0:N1}% | AVG={1:N1}% | P50={2:N1}% | P95={3:N1}% | MAX={4:N1}% | >=80%: {5}/18 | >=90%: {6}/18" -f $sorted3d[0], $avg3d, $p50, $p95, $sorted3d[-1], $ge80, $ge90)
Log "  Engine 18s Averages:"
foreach ($kv in ($allEngSum.GetEnumerator() | Sort-Object Value -Descending)) {
    Log ("    {0,-18}: avg={1,5:N1}% | max={2,5:N1}%" -f $kv.Key, ($kv.Value/18.0), [double]$allEngMax[$kv.Key])
}
Log "  Top 12 Processes by 18s Avg 3D%:"
$allProcsMap = @{}; foreach ($p in @(Get-CimInstance Win32_Process -EA SilentlyContinue)) { $allProcsMap[[int]$p.ProcessId] = $p.Name }
foreach ($kv in ($perPidSum.GetEnumerator() | Sort-Object Value -Descending | Select-Object -First 12)) {
    $lbl = if ($pidVm.ContainsKey($kv.Key)) { $pidVm[$kv.Key] } elseif ($allProcsMap.ContainsKey($kv.Key)) { $allProcsMap[$kv.Key] } else { "pid_$($kv.Key)" }
    Log ("    {0,-20} (PID={1,-6}): avg={2,5:N2}% | max={3,5:N2}%" -f $lbl, $kv.Key, ($kv.Value/18.0), [double]$perPidMax[$kv.Key])
}

# 4. PER-VM DEDICATED & SHARED VRAM BREAKDOWN
Log "`n--- [4] PER-VM GPU MEMORY (DEDICATED & SHARED MB) ---"
$dedMap = @{}; $shrMap = @{}
$mSamps = (Get-Counter "\GPU Process Memory(*)\Dedicated Usage","\GPU Process Memory(*)\Shared Usage" -EA SilentlyContinue).CounterSamples
foreach ($c in $mSamps) {
    if ($c.Path -match 'pid_(\d+)_') {
        $id = [int]$Matches[1]
        if ($c.Path -match 'dedicated usage') { $dedMap[$id] = [double]$dedMap[$id] + ($c.CookedValue / 1MB) }
        elseif ($c.Path -match 'shared usage') { $shrMap[$id] = [double]$shrMap[$id] + ($c.CookedValue / 1MB) }
    }
}
$dedL = New-Object System.Collections.Generic.List[double]; $shrL = New-Object System.Collections.Generic.List[double]
foreach ($kv in ($pidVm.GetEnumerator() | Sort-Object { if ($_.Value -match '(\d+)') { [int]$Matches[1] } else { 999 } })) {
    $d = [double]$dedMap[$kv.Key]; $s = [double]$shrMap[$kv.Key]
    $dedL.Add($d); $shrL.Add($s)
    Log ("  {0,-12} (PID={1,-6}): Ded={2,6:N1} MB | Shr={3,6:N1} MB" -f $kv.Value, $kv.Key, $d, $s)
}
if ($dedL.Count -gt 0) {
    $dm = $dedL | Measure-Object -Minimum -Maximum -Average -Sum
    $sm = $shrL | Measure-Object -Minimum -Maximum -Average -Sum
    Log ("  TOTAL VMX ({0} VMs): Ded Sum={1:N0} MB (min={2:N1}, avg={3:N1}, max={4:N1}) | Shr Sum={5:N0} MB (min={6:N1}, avg={7:N1}, max={8:N1})" -f $dedL.Count, $dm.Sum, $dm.Minimum, $dm.Average, $dm.Maximum, $sm.Sum, $sm.Minimum, $sm.Average, $sm.Maximum)
}
# Adapter-level GPU memory counters
$adpM = (Get-Counter "\GPU Adapter Memory(*)\Dedicated Usage","\GPU Adapter Memory(*)\Shared Usage" -EA SilentlyContinue).CounterSamples
foreach ($a in $adpM) {
    if ($a.CookedValue -gt 1MB) { Log ("  ADAPTER_MEM: {0} = {1:N0} MB" -f ($a.Path -replace '^\\\\[^\\]+',''), ($a.CookedValue/1MB)) }
}

# 5. POINT BLANK GB PROCESS TIMINGS: env_settings.ini & BC.log (FPSLOG, LOADING TIME, MATCH DURATION!)
Log "`n--- [5] POINT BLANK CONFIG & GB PROCESS TIMINGS (BC.log) ---"
$pbDirs = @("C:\Zepetto\PointBlank ID", "D:\Zepetto\PointBlank ID") | Where-Object { Test-Path $_ }
foreach ($pd in $pbDirs) {
    $ei = Join-Path $pd "EnvSet\env_settings.ini"
    if (Test-Path $ei) {
        Log "  [$ei]:"
        Get-Content $ei -EA SilentlyContinue | Where-Object { $_ -match '(?i)DXVersion|ScreenMode|ScreenWidth|ScreenHeight|RefreshRate|AntiAlias|Shadow|Texture|Specular|Effect|FPS|VSync|Dynamic|Normal|Terrain|HDR|SSAO' } | ForEach-Object { Log "    $_" }
    }
    $bl = Join-Path $pd "BC.log"
    if (Test-Path $bl) {
        $blInfo = Get-Item $bl
        $tail = @(Get-Content $bl -Tail 2500 -EA SilentlyContinue)
        Log ("  [$bl] Size={0:N0}KB Tail={1} lines" -f ($blInfo.Length/1KB), $tail.Count)
        $fps = @($tail | Where-Object { $_ -match 'FPSLOG' } | Select-Object -Last 8)
        Log "  [Recent FPSLOG ($($fps.Count))]:"
        foreach ($f in $fps) { Log "    $f" }
        # Extract i3LoadingProfiler total load ms lines
        $loads = @($tail | Where-Object { $_ -match 'i3LoadingProfiler.*(Total|Elapsed|Stage|ms|sec)|LoadStage|OnLoadCommon' } | Select-Object -Last 10)
        Log "  [Recent Loading lines ($($loads.Count))]:"
        foreach ($ld in $loads) { Log ("    " + $ld.Substring(0, [Math]::Min(160, $ld.Length))) }
        # Extract P2PEndBattle / P2PStartBattleUser timestamps to compute match cadence!
        $ends = @($tail | Where-Object { $_ -match 'P2PEndBattle|P2PStartBattleUser' } | Select-Object -Last 16)
        Log "  [Recent Start/EndBattle events ($($ends.Count))]:"
        foreach ($eb in $ends) { Log ("    " + $eb.Substring(0, [Math]::Min(140, $eb.Length))) }
        # Check any D3D / DeviceLost / Reset / Error lines in BC.log!
        $errs = @($tail | Where-Object { $_ -match '(?i)DeviceLost|ResetDevice|D3DERR|CreateDevice|OutOfMemory|Crash|Exception|Fail' } | Select-Object -Last 8)
        Log "  [Recent D3D/Error lines in BC.log ($($errs.Count))]:"
        foreach ($er in $errs) { Log ("    " + $er.Substring(0, [Math]::Min(150, $er.Length))) }
    }
}

# 6. INSIDE GUEST VM 1 (CMD.EXE SAFE): OS, VM3D DRIVER, PB, DWM, MACRO
Log "`n--- [6] INSIDE GUEST VM 1 (READ-ONLY) ---"
function Run-Vmrun([string]$a, [int]$ms = 18000) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $vmrun; $psi.Arguments = $a
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $p = [System.Diagnostics.Process]::Start($psi)
    $o = $p.StandardOutput.ReadToEndAsync(); $e = $p.StandardError.ReadToEndAsync()
    $ok = $p.WaitForExit($ms)
    if (-not $ok) { try { $p.Kill() } catch {} }
    $t = if ($ok) { ($o.GetAwaiter().GetResult() + " " + $e.GetAwaiter().GetResult()).Trim() } else { "TIMEOUT" }
    try { $p.Dispose() } catch {}
    return $t
}
$vp1 = if ($vm1Dir) { (Get-ChildItem $vm1Dir -Filter "*.vmx" -EA SilentlyContinue | Select-Object -First 1).FullName } else { $null }
if ($vmrun -and $vp1) {
    $tmp = Join-Path $env:TEMP ("rx_g_" + (Get-Date -Format "HHmmss"))
    New-Item -ItemType Directory -Path $tmp -Force | Out-Null
    $bat = @'
@echo off
set O=C:\Windows\Temp\_rxg.txt
wmic os get Caption,BuildNumber,OSArchitecture,FreePhysicalMemory,TotalVisibleMemorySize /value > %O% 2>&1
wmic path Win32_VideoController get Name,DriverVersion,AdapterRAM,CurrentHorizontalResolution,CurrentVerticalResolution,CurrentRefreshRate /value >> %O% 2>&1
wmic process where "name='PointBlank.exe' or name='dwm.exe' or name='MacroRecorder.exe' or name='vmtoolsd.exe'" get Name,ProcessId,Priority,WorkingSetSize,ThreadCount,KernelModeTime,UserModeTime /value >> %O% 2>&1
reg query "HKCU\Software\Microsoft\Windows\DWM" /v Composition >> %O% 2>&1
'@
    $bf = Join-Path $tmp "g.bat"
    [System.IO.File]::WriteAllText($bf, $bat, [System.Text.Encoding]::ASCII)
    $null = Run-Vmrun "-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$vp1`" `"$bf`" `"C:\Windows\Temp\_rxg.bat`"" 12000
    $null = Run-Vmrun "-T ws -gu Administrator -gp `"`" runProgramInGuest `"$vp1`" `"C:\Windows\System32\cmd.exe`" /c `"C:\Windows\Temp\_rxg.bat`"" 20000
    $dst = Join-Path $tmp "g.txt"
    $null = Run-Vmrun "-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$vp1`" `"C:\Windows\Temp\_rxg.txt`" `"$dst`"" 12000
    if (Test-Path $dst) {
        $raw = [System.IO.File]::ReadAllText($dst) -replace "`0",""
        ($raw -split "`r?`n" | Where-Object { $_.Trim() -ne "" } | Select-Object -First 60) | ForEach-Object { Log "  GUEST: $_" }
    } else { Log "  (guest probe no output)" }
    Remove-Item -LiteralPath $tmp -Recurse -Force -EA SilentlyContinue
}

Log "=== DEEP_RX_VS_NV_VM10_RO DONE ==="
exit 0
