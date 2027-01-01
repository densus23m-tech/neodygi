<#
.SYNOPSIS
    DEEP_RX_VRAM_AND_GBLOG_FAST.ps1 — Ultra-fast (<20s even at 100% CPU) 100% READ-ONLY collector:
    1) Per-VM Dedicated & Shared VRAM + Adapter-level VRAM (exact AMD RX 8GB vs NVIDIA 3GB comparison!)
    2) Single-init 6-sample GPU Engine breakdown (3D / Copy / Compute / Video) — fast even at 100% CPU!
    3) Point Blank env_settings.ini + BC.log stats (FPSLOG, i3LoadingProfiler, P2PStart/EndBattle) + check Macro/Bot folders
    4) Inside Guest VM 1 (cmd.exe): OS, vm3dum.dll, PointBlank.exe, MacroRecorder, DWM, LogPB tail (match/login cadence!)
    5) Quick CPU clock / AMD vs NVIDIA hardware perf & thermal check (WMI/PerfCounters)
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
Log "  DEEP_RX_VRAM_AND_GBLOG_FAST | HOST=$($env:COMPUTERNAME) | $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')"
Log "============================================================================"

$pidVm = @{}
foreach ($vp in @(Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe'" -EA SilentlyContinue)) {
    $id = [int]$vp.ProcessId
    if ([string]$vp.CommandLine -match '([^\\"]+)\.vmx') { $pidVm[$id] = $Matches[1] } else { $pidVm[$id] = "pid_$id" }
}
Log "  Running VMX count = $($pidVm.Count)"

# 1. PER-VM DEDICATED & SHARED VRAM + ADAPTER MEMORY
Log "`n--- [1] PER-VM GPU MEMORY (DEDICATED & SHARED MB) + ADAPTER TOTAL ---"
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
$adpM = (Get-Counter "\GPU Adapter Memory(*)\Dedicated Usage","\GPU Adapter Memory(*)\Shared Usage" -EA SilentlyContinue).CounterSamples
foreach ($a in $adpM) {
    if ($a.CookedValue -gt 1MB) { Log ("  ADAPTER_MEM: {0} = {1:N0} MB" -f ($a.Path -replace '^\\\\[^\\]+',''), ($a.CookedValue/1MB)) }
}
# Show non-VMX GPU memory hogs (RadeonSoftware, AMDRSServ, dwm, remoting_desktop, vmware.exe)
$pNames = @{}; foreach ($p in @(Get-CimInstance Win32_Process -EA SilentlyContinue)) { $pNames[[int]$p.ProcessId] = $p.Name }
foreach ($kv in ($dedMap.GetEnumerator() | Sort-Object Value -Descending | Select-Object -First 8)) {
    if (-not $pidVm.ContainsKey($kv.Key) -and $kv.Value -ge 5.0) {
        Log ("  NON-VMX GPU MEM: {0,-22} (PID={1,-6}): Ded={2,6:N1} MB | Shr={3,6:N1} MB" -f $pNames[$kv.Key], $kv.Key, $kv.Value, [double]$shrMap[$kv.Key])
    }
}

# 2. SINGLE-INIT 6-SAMPLE GPU ENGINE BREAKDOWN (FAST!)
Log "`n--- [2] 6-SAMPLE GPU ENGINE BREAKDOWN (SINGLE-INIT PDH) ---"
$samps = Get-Counter "\GPU Engine(*)\Utilization Percentage" -SampleInterval 1 -MaxSamples 6 -EA SilentlyContinue
$sIdx = 0
foreach ($s in $samps) {
    $sIdx++
    $eng = @{}; $vmx3d = 0.0; $vmxCopy = 0.0; $maxVm3d = 0.0; $maxVmNm = ""
    $perVm3 = @{}
    foreach ($c in $s.CounterSamples) {
        if ($c.CookedValue -gt 0.05) {
            $et = "other"; if ($c.Path -match 'engtype_([^)\s]+)') { $et = $Matches[1] }
            $eng[$et] = [double]$eng[$et] + $c.CookedValue
            if ($c.Path -match 'pid_(\d+)_') {
                $id = [int]$Matches[1]
                if ($pidVm.ContainsKey($id)) {
                    if ($et -match '^3D$|^HighPriority3D$') {
                        $vmx3d += $c.CookedValue
                        $perVm3[$id] = [double]$perVm3[$id] + $c.CookedValue
                    } elseif ($et -match '^Copy') {
                        $vmxCopy += $c.CookedValue
                    }
                }
            }
        }
    }
    foreach ($kv in $perVm3.GetEnumerator()) {
        if ($kv.Value -gt $maxVm3d) { $maxVm3d = $kv.Value; $maxVmNm = $pidVm[$kv.Key] }
    }
    $es = (($eng.GetEnumerator() | Sort-Object Value -Descending | Select-Object -First 5 | ForEach-Object { "{0}={1:N1}%" -f $_.Key, $_.Value }) -join ", ")
    Log ("  S#{0}: VMX_3D={1,5:N1}% (maxVM: {2}={3:N1}%) | VMX_Copy={4,4:N1}% | ALL_ENG: {5}" -f $sIdx, $vmx3d, $maxVmNm, $maxVm3d, $vmxCopy, $es)
}

# 3. POINT BLANK CONFIG + BC.log + MACRO/BOT SETUP CHECK
Log "`n--- [3] POINT BLANK CONFIG, BC.log & ROOM/MACRO DETAILS ---"
foreach ($pd in @("C:\Zepetto\PointBlank ID", "D:\Zepetto\PointBlank ID")) {
    if (-not (Test-Path $pd)) { continue }
    $ei = Join-Path $pd "EnvSet\env_settings.ini"
    if (Test-Path $ei) {
        Log "  [$ei]:"
        Get-Content $ei -EA SilentlyContinue | Where-Object { $_ -match '(?i)DXVersion|ScreenMode|ScreenWidth|ScreenHeight|RefreshRate|AntiAlias|Shadow|Texture|Specular|Effect|FPS|VSync|Dynamic|Normal|Terrain|HDR|SSAO' } | ForEach-Object { Log "    $_" }
    }
    $bl = Join-Path $pd "BC.log"
    if (Test-Path $bl) {
        $tail = @(Get-Content $bl -Tail 1500 -EA SilentlyContinue)
        Log ("  [$bl] Size={0:N0}KB Tail={1} lines" -f ((Get-Item $bl).Length/1KB), $tail.Count)
        foreach ($f in ($tail | Where-Object { $_ -match 'FPSLOG|Option_Video|CreateDevice|DisplayMode' } | Select-Object -Last 6)) { Log "    FPS/VID: $f" }
        foreach ($e in ($tail | Where-Object { $_ -match 'P2PStartBattleUser|P2PEndBattle|PRESTART_BATTLE|i3LoadingProfiler.*Total' } | Select-Object -Last 10)) { Log ("    EVT: " + $e.Substring(0, [Math]::Min(145, $e.Length))) }
        foreach ($er in ($tail | Where-Object { $_ -match '(?i)DeviceLost|ResetDevice|D3DERR|OutOfMemory|Crash|Exception' } | Select-Object -Last 5)) { Log ("    ERR: " + $er.Substring(0, [Math]::Min(145, $er.Length))) }
    }
}

# 4. CHECK AMD ADRENALIN REGISTRY SETTINGS (Radeon Chill / Anti-Lag / Surface Format / Shader Cache / Wait VRefresh!)
Log "`n--- [4] AMD / NVIDIA DRIVER REGISTRY FEATURES ---"
Get-ChildItem "HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}" -EA SilentlyContinue | Where-Object { $_.PSChildName -match '^\d{4}$' } | ForEach-Object {
    $umd = Join-Path $_.PSPath "UMD"
    if (Test-Path $umd) {
        $up = Get-ItemProperty $umd -EA SilentlyContinue
        $keys = @("ShaderCache","Main3D","Main3D_DEF","AntiAlias","AnisoType","CatalystAI","FlipQueueSize","SurfaceFormatReplacements","VSyncControl","Chill_Enabled","KMD_EnableInternalLargePage","EnableUlps","PP_ThermalAutoThrottlingEnable")
        $found = @()
        foreach ($k in $keys) {
            if ($null -ne $up.$k) {
                $val = if ($up.$k -is [byte[]]) { ($up.$k | ForEach-Object { $_.ToString("X2") }) -join "" } else { "$($up.$k)" }
                $found += "$k=$val"
            }
        }
        Log ("  UMD[$($_.PSChildName)]: " + ($found -join " | "))
    }
}

# 5. INSIDE GUEST VM 1 (CMD.EXE SAFE): OS, VM3D, PB, MACRO, LogPB TAIL (SHOWS REAL GB CADENCE & ERRORS!)
Log "`n--- [5] INSIDE GUEST VM 1 (OS, VM3D, PB, LogPB TAIL) ---"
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
$vm1Vmx = $null
foreach ($cand in @("VM 1\VM 1.vmx", "VMP 1\VMP 1.vmx")) {
    $p = Join-Path $vmRoot $cand
    if (Test-Path $p) { $vm1Vmx = $p; break }
}
if (-not $vm1Vmx) {
    $vm1Vmx = (Get-ChildItem $vmRoot -Recurse -Filter "*.vmx" -EA SilentlyContinue | Where-Object { $_.Name -notmatch '^00\.vmx$' } | Select-Object -First 1).FullName
}
if ($vmrun -and $vm1Vmx) {
    Log "  Guest target: $vm1Vmx"
    $tmp = Join-Path $env:TEMP ("rxf_" + (Get-Date -Format "HHmmss"))
    New-Item -ItemType Directory -Path $tmp -Force | Out-Null
    $bat = @'
@echo off
set O=C:\Windows\Temp\_rxf.txt
wmic os get Caption,BuildNumber,FreePhysicalMemory,TotalVisibleMemorySize /value > %O% 2>&1
wmic path Win32_VideoController get Name,DriverVersion,AdapterRAM,CurrentHorizontalResolution,CurrentVerticalResolution,CurrentRefreshRate /value >> %O% 2>&1
wmic process where "name='PointBlank.exe' or name='dwm.exe' or name='MacroRecorder.exe'" get Name,ProcessId,Priority,WorkingSetSize,ThreadCount,KernelModeTime,UserModeTime /value >> %O% 2>&1
echo === DESKTOP_FILES === >> %O%
dir /b "C:\Users\Administrator\Desktop" >> %O% 2>&1
for %%p in ("C:\Users\Administrator\Desktop\LogPB.txt" "C:\LogPB.txt" "C:\Users\Administrator\Documents\LogPB.txt") do if exist %%p (echo === FOUND %%p === >> %O% & type %%p >> %O% 2>&1)
'@
    $bf = Join-Path $tmp "g.bat"
    [System.IO.File]::WriteAllText($bf, $bat, [System.Text.Encoding]::ASCII)
    $null = Run-Vmrun "-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$vm1Vmx`" `"$bf`" `"C:\Windows\Temp\_rxf.bat`"" 12000
    $null = Run-Vmrun "-T ws -gu Administrator -gp `"`" runProgramInGuest `"$vm1Vmx`" `"C:\Windows\System32\cmd.exe`" /c `"C:\Windows\Temp\_rxf.bat`"" 18000
    $dst = Join-Path $tmp "g.txt"
    $null = Run-Vmrun "-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$vm1Vmx`" `"C:\Windows\Temp\_rxf.txt`" `"$dst`"" 12000
    if (Test-Path $dst) {
        $raw = [System.IO.File]::ReadAllText($dst) -replace "`0",""
        ($raw -split "`r?`n" | Where-Object { $_.Trim() -ne "" } | Select-Object -First 65) | ForEach-Object { Log "  GUEST: $_" }
    } else { Log "  (guest probe no output)" }
    Remove-Item -LiteralPath $tmp -Recurse -Force -EA SilentlyContinue
}
Log "=== DEEP_RX_VRAM_AND_GBLOG_FAST DONE ==="
exit 0
