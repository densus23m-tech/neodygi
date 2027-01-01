<#
.SYNOPSIS
    DEEP_GPU_FORENSIC_VM10_VS_VM12.ps1 — 100% READ-ONLY Deep Full-Stack GPU Forensics:
    Layer 1: 40-sec 1Hz nvidia-smi time-series (min/avg/p50/p95/max/stddev + waveform + clocks + throttle + power)
    Layer 2: Multi-sample Windows GPU Engine breakdown by engine type (3D/Copy/Video/Compute) & process (vmware-vmx/vmware/dwm)
    Layer 3: VMware MKS renderer logs (vmware.log), loaded graphics DLLs, FULL VM 1.vmx, config.ini, preferences.ini,
             NVIDIA driver registry/DRS, and binary MKS/SVGA config keys supported by vmware-vmx.exe!
    Layer 4: Deep inside-guest inspection of VM 1 & VM 10 (OS, Aero/DWM, VMware Tools + SVGA 3D driver version,
             guest display res/Hz/BPP, PointBlank.exe window/CPU/RAM, PB Config.zpt / EnvSet / BC.log D3D init!).
#>
$ErrorActionPreference = "Continue"
$ProgressPreference = "SilentlyContinue"
function Log([string]$m) { [Console]::WriteLine($m) }

$docsDir = [Environment]::GetFolderPath("MyDocuments")
$vmRoot  = Join-Path $docsDir "Virtual Machines"
$vmrun   = @(
    "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe",
    "C:\Program Files\VMware\VMware Workstation\vmrun.exe"
) | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
$vmwExe  = @(
    "C:\Program Files (x86)\VMware\VMware Workstation\vmware.exe",
    "C:\Program Files\VMware\VMware Workstation\vmware.exe"
) | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
$vmxBin  = @(
    "C:\Program Files (x86)\VMware\VMware Workstation\x64\vmware-vmx.exe",
    "C:\Program Files\VMware\VMware Workstation\x64\vmware-vmx.exe"
) | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
$nvSmi   = "C:\Windows\System32\nvidia-smi.exe"
if (-not (Test-Path $nvSmi)) { $nvSmi = "C:\Program Files\NVIDIA Corporation\NVSMI\nvidia-smi.exe" }

Log "============================================================================"
Log "  DEEP_GPU_FORENSIC_VM10_VS_VM12 v1.0 | HOST=$($env:COMPUTERNAME) | $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')"
Log "============================================================================"
if ($vmwExe) { Log "vmware.exe     : $((Get-Item $vmwExe).VersionInfo.FileVersion) | $((Get-Item $vmwExe).VersionInfo.ProductVersion)" }
if ($vmxBin) { Log "vmware-vmx.exe : $((Get-Item $vmxBin).VersionInfo.FileVersion) | $((Get-Item $vmxBin).VersionInfo.ProductVersion)" }
Log "Running vmware-vmx count: $(@(Get-Process -Name 'vmware-vmx' -EA SilentlyContinue).Count) | vmware.exe GUI: $(@(Get-Process -Name 'vmware' -EA SilentlyContinue).Count)"

# ==============================================================================
# [1] 40-SECOND 1Hz NVIDIA-SMI TIME-SERIES + HARDWARE CLOCKS / THROTTLE / VBIOS
# ==============================================================================
Log "`n--- [1] 40-SECOND 1Hz NVIDIA-SMI TIME-SERIES ---"
if (Test-Path $nvSmi) {
    $staticGpu = (& $nvSmi --query-gpu=name,vbios_version,driver_version,pcie.link.gen.current,pcie.link.gen.max,pcie.link.width.current,pcie.link.width.max,clocks.max.gr,clocks.max.mem,power.limit,power.default_limit,memory.total --format=csv,noheader 2>&1) -join ""
    Log "GPU Static: $staticGpu"

    $samples = New-Object System.Collections.Generic.List[object]
    $gpuWave = New-Object System.Collections.Generic.List[int]
    $memWave = New-Object System.Collections.Generic.List[int]
    $vramWave = New-Object System.Collections.Generic.List[int]
    $clkWave = New-Object System.Collections.Generic.List[int]
    $pwrWave = New-Object System.Collections.Generic.List[double]
    $thrSet  = New-Object 'System.Collections.Generic.HashSet[string]'

    for ($i = 0; $i -lt 40; $i++) {
        $line = ((& $nvSmi --query-gpu=utilization.gpu,utilization.memory,memory.used,clocks.gr,clocks.mem,power.draw,temperature.gpu,pstate,clocks_throttle_reasons.active --format=csv,noheader,nounits 2>&1) | Select-Object -First 1)
        if ($line) {
            $parts = $line -split ',\s*'
            if ($parts.Count -ge 9) {
                $gu = [int]$parts[0]; $mu = [int]$parts[1]; $vr = [int]$parts[2]
                $cg = [int]$parts[3]; $cm = [int]$parts[4]; $pw = [double]$parts[5]
                $tp = [int]$parts[6]; $ps = $parts[7].Trim(); $tr = $parts[8].Trim()
                $gpuWave.Add($gu); $memWave.Add($mu); $vramWave.Add($vr); $clkWave.Add($cg); $pwrWave.Add($pw)
                $null = $thrSet.Add("$ps|$tr")
            }
        }
        Start-Sleep -Milliseconds 920
    }
    if ($gpuWave.Count -gt 0) {
        $sortedG = @($gpuWave | Sort-Object)
        $n = $sortedG.Count
        $avgG = ($gpuWave | Measure-Object -Average).Average
        $varG = 0.0; foreach ($x in $gpuWave) { $varG += [math]::Pow($x - $avgG, 2) }
        $stdG = [math]::Sqrt($varG / $n)
        $p50G = $sortedG[[int]($n * 0.50)]
        $p95G = $sortedG[[math]::Min($n - 1, [int]($n * 0.95))]
        $hi80 = @($gpuWave | Where-Object { $_ -ge 80 }).Count
        $hi90 = @($gpuWave | Where-Object { $_ -ge 90 }).Count
        $avgM = ($memWave | Measure-Object -Average).Average
        $minV = ($vramWave | Measure-Object -Minimum).Minimum
        $maxV = ($vramWave | Measure-Object -Maximum).Maximum
        $avgV = ($vramWave | Measure-Object -Average).Average
        $minC = ($clkWave | Measure-Object -Minimum).Minimum
        $maxC = ($clkWave | Measure-Object -Maximum).Maximum
        $avgC = ($clkWave | Measure-Object -Average).Average
        $avgP = ($pwrWave | Measure-Object -Average).Average

        Log ("GPU Util % (n=$n): MIN=$($sortedG[0])% | AVG={0:N1}% | P50=$p50G% | P95=$p95G% | MAX=$($sortedG[$n-1])% | STDDEV={1:N1}% | >=80%=$hi80/$n | >=90%=$hi90/$n" -f $avgG, $stdG)
        Log ("Mem Ctrl % (n=$n): AVG={0:N1}% | VRAM: MIN=${minV}MB AVG={1:N0}MB MAX=${maxV}MB" -f $avgM, $avgV)
        Log ("Clocks/Pwr (n=$n): Core=${minC}-${maxC}MHz (avg={0:N0}MHz) | PowerAvg={1:N1}W | PState|Throttle: $(($thrSet | Sort-Object) -join ', ')" -f $avgC, $avgP)
        Log ("GPU 1Hz Waveform (40s): " + ($gpuWave -join ','))
        Log ("MemCtrl 1Hz Wave (40s): " + ($memWave -join ','))
        Log ("VRAM MB 1Hz Wave (40s): " + ($vramWave -join ','))
    }
}

# ==============================================================================
# [2] WINDOWS GPU ENGINE BREAKDOWN (3D vs COPY vs VIDEO vs COMPUTE) & PER-PROC
# ==============================================================================
Log "`n--- [2] WINDOWS GPU ENGINE BREAKDOWN (5 SAMPLES, 1s INTERVAL) ---"
try {
    $geSamples = Get-Counter "\GPU Engine(*)\Utilization Percentage" -SampleInterval 1 -MaxSamples 5 -EA SilentlyContinue
    if ($geSamples) {
        $byEngType = @{}
        $byProcEng = @{}
        $pidNameCache = @{}
        foreach ($p in @(Get-Process -EA SilentlyContinue)) { $pidNameCache[$p.Id] = $p.ProcessName }
        $sIdx = 0
        $perSample3D = @(); $perSampleCopy = @()
        foreach ($samp in $geSamples) {
            $sIdx++
            $s3d = 0.0; $sCp = 0.0
            foreach ($c in $samp.CounterSamples) {
                $v = $c.CookedValue
                if ($v -le 0.01) { continue }
                if ($c.Path -match 'pid_(\d+)_.*engtype_([^)]+)') {
                    $pidN = [int]$Matches[1]; $et = $Matches[2]
                    $pn = if ($pidNameCache.ContainsKey($pidN)) { $pidNameCache[$pidN] } else { "pid_$pidN" }
                    $byEngType[$et] = [double]$byEngType[$et] + $v
                    $k = "$pn|$et"
                    $byProcEng[$k] = [double]$byProcEng[$k] + $v
                    if ($et -eq '3D') { $s3d += $v }
                    elseif ($et -match '^Copy') { $sCp += $v }
                }
            }
            $perSample3D += [math]::Round($s3d, 1)
            $perSampleCopy += [math]::Round($sCp, 1)
        }
        Log "  Per-sample Sum 3D%   : $($perSample3D -join ', ')"
        Log "  Per-sample Sum Copy% : $($perSampleCopy -join ', ')"
        Log "  Average by Engine Type (across 5 samples):"
        $byEngType.GetEnumerator() | Sort-Object Value -Descending | ForEach-Object {
            Log ("    {0,-24} = {1,6:N1}%" -f $_.Key, ($_.Value / 5.0))
        }
        Log "  Average by Process|Engine (Top 12):"
        $byProcEng.GetEnumerator() | Sort-Object Value -Descending | Select-Object -First 12 | ForEach-Object {
            Log ("    {0,-34} = {1,6:N1}%" -f $_.Key, ($_.Value / 5.0))
        }
    }

    # Adapter + Process GPU Memory
    $ga = Get-Counter "\GPU Adapter Memory(*)\Dedicated Usage","\GPU Adapter Memory(*)\Shared Usage","\GPU Adapter Memory(*)\Total Committed" -EA SilentlyContinue
    if ($ga) {
        foreach ($c in $ga.CounterSamples) {
            if ($c.CookedValue -gt 5MB) { Log ("  AdapterMem {0,-58} = {1,7:N1} MB" -f ($c.Path -replace '^\\\\[^\\]+\\',''), ($c.CookedValue/1MB)) }
        }
    }
    $gp = Get-Counter "\GPU Process Memory(*)\Dedicated Usage","\GPU Process Memory(*)\Shared Usage" -EA SilentlyContinue
    if ($gp) {
        $byP = @{}
        foreach ($c in $gp.CounterSamples) {
            if ($c.Path -match 'pid_(\d+)_') {
                $id = [int]$Matches[1]
                if (-not $byP.ContainsKey($id)) { $byP[$id] = @{ D=0.0; S=0.0 } }
                if ($c.Path -like '*\Dedicated Usage') { $byP[$id].D += $c.CookedValue }
                if ($c.Path -like '*\Shared Usage') { $byP[$id].S += $c.CookedValue }
            }
        }
        $vmxD = @(); $vmxS = @()
        $otherLines = @()
        foreach ($kv in ($byP.GetEnumerator() | Sort-Object { $_.Value.D } -Descending)) {
            $pn = try { (Get-Process -Id $kv.Key -EA Stop).ProcessName } catch { "?" }
            if ($pn -eq "vmware-vmx") { $vmxD += ($kv.Value.D/1MB); $vmxS += ($kv.Value.S/1MB) }
            elseif (($kv.Value.D + $kv.Value.S) -gt 5MB) {
                $otherLines += ("{0}(PID={1}):Ded={2:N1}MB,Sha={3:N1}MB" -f $pn, $kv.Key, ($kv.Value.D/1MB), ($kv.Value.S/1MB))
            }
        }
        if ($vmxD.Count -gt 0) {
            Log ("  ALL vmware-vmx ($($vmxD.Count) procs): Ded Sum={0:N0}MB (min={1:N0} avg={2:N0} max={3:N0}) | Sha Sum={4:N0}MB (min={5:N0} avg={6:N0} max={7:N0})" -f ($vmxD|Measure-Object -Sum).Sum, ($vmxD|Measure-Object -Min).Minimum, ($vmxD|Measure-Object -Avg).Average, ($vmxD|Measure-Object -Max).Maximum, ($vmxS|Measure-Object -Sum).Sum, ($vmxS|Measure-Object -Min).Minimum, ($vmxS|Measure-Object -Avg).Average, ($vmxS|Measure-Object -Max).Maximum)
        }
        Log "  Non-VMX GPU Mem (>5MB): $($otherLines -join ' ; ')"
    }
} catch { Log "  [ERR2] $($_.Exception.Message)" }

# ==============================================================================
# [3] VMWARE MKS RENDERER, LOADED DLLs, vmware.log, FULL VM 1.vmx, CONFIG & BINARY STRINGS
# ==============================================================================
Log "`n--- [3] VMWARE MKS RENDERER, LOADED GRAPHICS DLLs & vmware.log ---"
$vm1Proc = @(Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe'" -EA SilentlyContinue | Where-Object { $_.CommandLine -match 'VM 1\.vmx' } | Select-Object -First 1)
if (-not $vm1Proc) { $vm1Proc = @(Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe'" -EA SilentlyContinue | Select-Object -First 1) }
if ($vm1Proc) {
    try {
        $gpObj = Get-Process -Id $vm1Proc.ProcessId -EA Stop
        $dlls = @($gpObj.Modules | Where-Object { $_.ModuleName -match '(?i)d3d|dxgi|opengl|nv|mks|vulkan|gdi|dwm|wddm' } | ForEach-Object { "$($_.ModuleName)($($_.FileVersionInfo.FileVersion))" } | Sort-Object -Unique)
        Log "Loaded Graphics DLLs in vmware-vmx PID=$($vm1Proc.ProcessId) ($($dlls.Count)):"
        Log "  $($dlls -join ' ; ')"
    } catch { Log "  [WARN] Modules: $($_.Exception.Message)" }
}

foreach ($vn in @("VM 1", "VM 10")) {
    $lp = Join-Path $vmRoot "$vn\vmware.log"
    if (Test-Path -LiteralPath $lp) {
        Log "`n=== $vn\vmware.log MKS / SVGA / RENDERER INIT LINES ==="
        $allL = @(Get-Content -LiteralPath $lp -EA SilentlyContinue)
        $mksInit = @($allL | Where-Object { $_ -match '(?i)\| mks\||DX11|DX9|GLRenderer|SVGA|MKSWin32|Shader|D3D|WDDM|Adapter|Present|Frame|Renderer|vram|VRAM|3D|Flip|VSync|Backdoor.*mks|priority' } | Select-Object -First 65)
        foreach ($l in $mksInit) { Log ("  " + $l.Substring(0, [Math]::Min(200, $l.Length))) }
        $mksTail = @($allL | Select-Object -Last 200 | Where-Object { $_ -match '(?i)\| mks\||DX11|DX9|SVGA|D3D|Error|Warn|Reset|Slow|Fallback|Throttle|Wait|Fail' } | Select-Object -Last 15)
        if ($mksTail.Count -gt 0) {
            Log "=== $vn\vmware.log RECENT MKS/WARN TAIL ==="
            foreach ($l in $mksTail) { Log ("  " + $l.Substring(0, [Math]::Min(200, $l.Length))) }
        }
    }
}

Log "`n=== COMPLETE UNFILTERED VM 1.vmx ==="
$vm1Path = Join-Path $vmRoot "VM 1\VM 1.vmx"
if (Test-Path -LiteralPath $vm1Path) {
    Get-Content -LiteralPath $vm1Path -EA SilentlyContinue | ForEach-Object { Log "  $_" }
}

Log "`n=== HOST VMWARE config.ini & preferences.ini (key lines) ==="
foreach ($cf in @("C:\ProgramData\VMware\VMware Workstation\config.ini", "C:\Users\Administrator\AppData\Roaming\VMware\preferences.ini")) {
    if (Test-Path -LiteralPath $cf) {
        Log "FILE: $cf"
        Get-Content -LiteralPath $cf -EA SilentlyContinue | Where-Object { $_ -notmatch '^\s*(pref\.mruVM|pref\.ws\.session\.window0\.tab|hints\.|pref\.tip)' } | Select-Object -First 50 | ForEach-Object { Log "  $_" }
    }
}

# Extract MKS & SVGA config option strings directly from vmware-vmx.exe binary!
if ($vmxBin -and (Test-Path -LiteralPath $vmxBin)) {
    Log "`n=== MKS / SVGA CONFIG KEYS SUPPORTED BY vmware-vmx.exe BINARY ==="
    try {
        $bytes = [System.IO.File]::ReadAllBytes($vmxBin)
        $ascii = [System.Text.Encoding]::ASCII.GetString($bytes)
        $mksKeys = [regex]::Matches($ascii, '\bmks\.[a-zA-Z0-9_.-]{3,45}\b') | ForEach-Object { $_.Value } | Sort-Object -Unique
        $svgaKeys = [regex]::Matches($ascii, '\bsvga\.[a-zA-Z0-9_.-]{3,45}\b') | ForEach-Object { $_.Value } | Sort-Object -Unique
        Log "  mks.* keys ($($mksKeys.Count)): $($mksKeys -join ', ')"
        Log "  svga.* keys ($($svgaKeys.Count)): $($svgaKeys -join ', ')"
    } catch { Log "  [WARN] Binary scan: $($_.Exception.Message)" }
}

# NVIDIA DRS & GraphicsDrivers Registry
Log "`n=== NVIDIA DRS & GRAPHICS REGISTRY ==="
$drsDir = "C:\ProgramData\NVIDIA Corporation\Drs"
if (Test-Path $drsDir) {
    Get-ChildItem $drsDir -EA SilentlyContinue | ForEach-Object { Log "  DRS: $($_.Name) $($_.Length)B $($_.LastWriteTime.ToString('yyyy-MM-dd HH:mm'))" }
}
$gReg = Get-ItemProperty "HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers" -EA SilentlyContinue
Log "  GraphicsDrivers: HwSchMode=$($gReg.HwSchMode) TdrLevel=$($gReg.TdrLevel) TdrDelay=$($gReg.TdrDelay)"

# ==============================================================================
# [4] DEEP INSIDE-GUEST INSPECTION (VM 1 & VM 10 — 100% READ-ONLY!)
# ==============================================================================
Log "`n--- [4] INSIDE-GUEST FORENSICS (VM 1 & VM 10) ---"
function Run-VmrunSafe([string]$argsStr, [int]$timeoutMs = 15000) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $vmrun; $psi.Arguments = $argsStr
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $proc = [System.Diagnostics.Process]::Start($psi)
    $oT = $proc.StandardOutput.ReadToEndAsync(); $eT = $proc.StandardError.ReadToEndAsync()
    $ok = $proc.WaitForExit($timeoutMs)
    if (-not $ok) { try { $proc.Kill() } catch {} }
    $txt = if ($ok) { ($oT.GetAwaiter().GetResult() + " " + $eT.GetAwaiter().GetResult()).Trim() } else { "TIMEOUT" }
    try { $proc.Dispose() } catch {}
    return $txt
}

if ($vmrun) {
    $tmp = Join-Path $env:TEMP ("gpu_for_" + (Get-Date -Format "HHmmss"))
    New-Item -ItemType Directory -Path $tmp -Force | Out-Null
    $guestVbs = Join-Path $tmp "guest_gpu_ro.vbs"
    $vbsCode = @'
On Error Resume Next
Dim fso, wmi, sh, ts, obj, svc, f
Set fso = CreateObject("Scripting.FileSystemObject")
Set wmi = GetObject("winmgmts:\\.\root\cimv2")
Set sh  = CreateObject("WScript.Shell")
Set ts  = fso.CreateTextFile("C:\Windows\Temp\_gpu_guest_ro.txt", True)

For Each obj In wmi.ExecQuery("SELECT Caption,Version,BuildNumber,OSArchitecture,TotalVisibleMemorySize,FreePhysicalMemory FROM Win32_OperatingSystem")
  ts.WriteLine "GUEST_OS=" & obj.Caption & " | Ver=" & obj.Version & " Build=" & obj.BuildNumber & " | Arch=" & obj.OSArchitecture & " | RAM=" & Round((CDbl(obj.TotalVisibleMemorySize)-CDbl(obj.FreePhysicalMemory))/1024,0) & "/" & Round(CDbl(obj.TotalVisibleMemorySize)/1024,0) & "MB"
Next

For Each obj In wmi.ExecQuery("SELECT Name,DriverVersion,DriverDate,VideoProcessor,AdapterRAM,CurrentHorizontalResolution,CurrentVerticalResolution,CurrentBitsPerPixel,CurrentRefreshRate,VideoModeDescription FROM Win32_VideoController")
  ts.WriteLine "GUEST_GPU=" & obj.Name & " | Drv=" & obj.DriverVersion & " (" & obj.DriverDate & ") | VRAM=" & Round(CDbl(obj.AdapterRAM)/1048576,0) & "MB | Mode=" & obj.CurrentHorizontalResolution & "x" & obj.CurrentVerticalResolution & "x" & obj.CurrentBitsPerPixel & "bpp @" & obj.CurrentRefreshRate & "Hz"
Next

For Each svc In wmi.ExecQuery("SELECT Name,State,StartMode FROM Win32_Service WHERE Name='UxSms' OR Name='Themes' OR Name='VMTools'")
  ts.WriteLine "GUEST_SVC=" & svc.Name & ":" & svc.State & "/" & svc.StartMode
Next

Dim fileList, fn
fileList = Array( _
  "C:\Program Files\VMware\VMware Tools\vmtoolsd.exe", _
  "C:\Windows\System32\vm3dum.dll", _
  "C:\Windows\System32\vm3dum64.dll", _
  "C:\Windows\System32\vm3dgl.dll", _
  "C:\Windows\System32\vm3dgl64.dll", _
  "C:\Windows\System32\drivers\vmx_svga.sys", _
  "C:\Windows\System32\drivers\vm3dmp.sys" _
)
For Each fn In fileList
  If fso.FileExists(fn) Then
    Set f = fso.GetFile(fn)
    ts.WriteLine "GUEST_FILE=" & f.Name & " | Ver=" & fso.GetFileVersion(fn) & " | Size=" & f.Size & " | MTime=" & f.DateLastModified
  End If
Next

For Each obj In wmi.ExecQuery("SELECT Name,ProcessId,WorkingSetSize,Priority,KernelModeTime,UserModeTime,CommandLine FROM Win32_Process WHERE Name='PointBlank.exe' OR Name='dwm.exe' OR Name='MacroRecorder.exe' OR Name='vmtoolsd.exe' OR Name='VMQueueAgent.exe' OR Name='ZLauncher.exe' OR Name='csrss.exe'")
  ts.WriteLine "GUEST_PROC=" & obj.Name & "|PID=" & obj.ProcessId & "|WS=" & Round(CDbl(obj.WorkingSetSize)/1048576,1) & "MB|PRIO=" & obj.Priority & "|CPU_S=" & Round((CDbl(obj.KernelModeTime)+CDbl(obj.UserModeTime))/10000000,1)
Next

' Check Point Blank Config.zpt / EnvSet / Documents\PointBlank inside guest
Dim pbDirs, pd, fld, fl
pbDirs = Array( _
  "C:\Users\Administrator\Documents\PointBlank", _
  "C:\Users\Administrator\Documents\PointBlank\EnvSet", _
  "C:\Zepetto\PointBlank ID", _
  "Z:\PointBlank ID" _
)
For Each pd In pbDirs
  If fso.FolderExists(pd) Then
    Set fld = fso.GetFolder(pd)
    For Each fl In fld.Files
      If InStr(1, fl.Name, "Config", 1) > 0 Or InStr(1, fl.Name, "Env", 1) > 0 Or InStr(1, fl.Name, "BC.log", 1) > 0 Or InStr(1, fl.Name, ".ini", 1) > 0 Then
        ts.WriteLine "PB_FILE=" & fl.Path & " | Size=" & fl.Size & " | MTime=" & fl.DateLastModified
      End If
    Next
  End If
Next

' Dump EnvSet.env if present in Documents\PointBlank\EnvSet
Dim envPath
envPath = "C:\Users\Administrator\Documents\PointBlank\EnvSet\EnvSet.env"
If fso.FileExists(envPath) Then
  ts.WriteLine "=== ENVSET.ENV ==="
  Dim ef, ec
  Set ef = fso.OpenTextFile(envPath, 1)
  ec = ef.ReadAll
  ef.Close
  ts.WriteLine ec
End If

' Check HKCU\Software\Zepetto & HKCU\Software\Microsoft\Windows\DWM
Dim dwmComp
dwmComp = sh.RegRead("HKCU\Software\Microsoft\Windows\DWM\Composition")
ts.WriteLine "REG_DWM_Composition=" & dwmComp

ts.Close
'@
    [System.IO.File]::WriteAllText($guestVbs, $vbsCode, [System.Text.Encoding]::ASCII)

    foreach ($vn in @("VM 1", "VM 10")) {
        $vp = Join-Path $vmRoot "$vn\$vn.vmx"
        if (-not (Test-Path -LiteralPath $vp)) { continue }
        Log "`n=== GUEST PROBE: $vn ==="
        $null = Run-VmrunSafe "-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$vp`" `"$guestVbs`" `"C:\Windows\Temp\_gpu_guest_ro.vbs`"" 12000
        $null = Run-VmrunSafe "-T ws -gu Administrator -gp `"`" runProgramInGuest `"$vp`" `"C:\Windows\System32\cscript.exe`" //nologo `"C:\Windows\Temp\_gpu_guest_ro.vbs`"" 18000
        $dst = Join-Path $tmp ($vn.Replace(" ","_") + "_out.txt")
        $rCopy = Run-VmrunSafe "-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$vp`" `"C:\Windows\Temp\_gpu_guest_ro.txt`" `"$dst`"" 12000
        if (Test-Path -LiteralPath $dst) {
            Get-Content -LiteralPath $dst -EA SilentlyContinue | ForEach-Object { Log "  $_" }
        } else { Log "  [WARN] Guest probe copy failed: $rCopy" }

        # Also pull guest Config.zpt (hex/ASCII summary) if exists in Documents\PointBlank or Zepetto
        $dstEnv = Join-Path $tmp ($vn.Replace(" ","_") + "_Config.zpt")
        foreach ($gCfg in @("C:\Users\Administrator\Documents\PointBlank\Config.zpt", "C:\Zepetto\PointBlank ID\Config.zpt", "C:\Users\Administrator\Documents\PointBlank\EnvSet\EnvSet.env")) {
            Remove-Item -LiteralPath $dstEnv -Force -EA SilentlyContinue
            $rc2 = Run-VmrunSafe "-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$vp`" `"$gCfg`" `"$dstEnv`"" 8000
            if (Test-Path -LiteralPath $dstEnv) {
                $b = [System.IO.File]::ReadAllBytes($dstEnv)
                $sha = ([System.Security.Cryptography.SHA256]::Create().ComputeHash($b) | ForEach-Object { $_.ToString("x2") }) -join ""
                Log "  PULLED $gCfg ($($b.Length)B sha256=$($sha.Substring(0,16)))"
                if ($b.Length -le 4096) {
                    $ascii = ([System.Text.Encoding]::ASCII.GetString($b) -replace '[^\x20-\x7E\r\n]+',' ') -replace '\s+',' '
                    Log "    ASCII: $($ascii.Substring(0, [Math]::Min(400, $ascii.Length)))"
                }
            }
        }
    }
    Remove-Item -LiteralPath $tmp -Recurse -Force -EA SilentlyContinue
}

# Also dump Host C:\Zepetto\PointBlank ID\BC.log D3D/Video init lines!
$bcLog = "C:\Zepetto\PointBlank ID\BC.log"
if (Test-Path -LiteralPath $bcLog) {
    Log "`n=== HOST BC.log VIDEO/D3D/RESOLUTION/ADAPTER LINES ==="
    Get-Content -LiteralPath $bcLog -TotalCount 120 -EA SilentlyContinue | Where-Object { $_ -match '(?i)d3d|video|res|screen|width|height|adapter|render|shader|mode|fps|sync|tex|shadow|depth|bpp|1024|800|1280|window|full|vmware|svga' } | Select-Object -First 35 | ForEach-Object { Log "  $_" }
}

Log "`n=== DEEP_GPU_FORENSIC_VM10_VS_VM12 DONE @ $(Get-Date -Format 'HH:mm:ss') ==="
exit 0
