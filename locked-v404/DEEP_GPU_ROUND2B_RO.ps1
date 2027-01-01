<#
.SYNOPSIS
    DEEP_GPU_ROUND2B_RO.ps1 — 100% READ-ONLY deep diff of:
    1) Full content of Host EnvSet\env_settings.ini & LocalConfig.json (verify PB graphics parity!)
    2) Inside Guest VM 1 via cmd.exe (Win7 32-bit guaranteed): PB path, EnvSet, Documents\PointBlank, BC.log FPSLOG
    3) VM 1.vmx key lines (virtualHW, mks, svga, memsize, numvcpus, guestOS) + early vmware.log WDDM/SVGA/Renderer init
    4) Host GPU/NVIDIA config (nvidia-smi -q summary, PCIe link, WDDM driver model, NVIDIA registry tweaks)
    5) 12 synced 1-second samples pairing Get-Counter VMX 3D% with nvidia-smi GPU% at the SAME second!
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
Log "  DEEP_GPU_ROUND2B_RO | HOST=$($env:COMPUTERNAME) | $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')"
Log "============================================================================"

# 1. FULL CONTENT OF PB ENV_SETTINGS.INI & LOCALCONFIG.JSON
Log "`n--- [1] HOST PB GRAPHICS CONFIG (env_settings.ini & LocalConfig.json) ---"
$envIni = "C:\Zepetto\PointBlank ID\EnvSet\env_settings.ini"
if (Test-Path -LiteralPath $envIni) {
    Log "  [env_settings.ini]:"
    Get-Content -LiteralPath $envIni -EA SilentlyContinue | ForEach-Object { Log "    $_" }
} else { Log "  env_settings.ini NOT FOUND" }

$locCfg = "C:\Zepetto\PointBlank ID\LocalConfig.json"
if (Test-Path -LiteralPath $locCfg) {
    Log "  [LocalConfig.json]:"
    Get-Content -LiteralPath $locCfg -EA SilentlyContinue | ForEach-Object { Log "    $_" }
}

# 2. INSIDE GUEST VM 1 VIA CMD.EXE (100% WIN7 32-BIT SAFE)
Log "`n--- [2] INSIDE GUEST VM 1 (CMD.EXE SAFE): PB PATH, ENVSET, FPSLOG, DISPLAY ---"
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
$tmp = Join-Path $env:TEMP ("gpu_r2b_" + (Get-Date -Format "HHmmss"))
New-Item -ItemType Directory -Path $tmp -Force | Out-Null
$bat = @'
@echo off
set O=C:\Windows\Temp\_g2b.txt
echo === PB_PROC === > %O%
wmic process where "name='PointBlank.exe'" get ProcessId,ExecutablePath,CommandLine,Priority,WorkingSetSize,ThreadCount /format:list >> %O% 2>&1
echo === DOC_PB === >> %O%
dir /s /b "C:\Users\Administrator\Documents\PointBlank" >> %O% 2>&1
echo === GUEST_ENV_INI === >> %O%
if exist "C:\Users\Administrator\Documents\PointBlank\EnvSet\env_settings.ini" type "C:\Users\Administrator\Documents\PointBlank\EnvSet\env_settings.ini" >> %O% 2>&1
if exist "C:\Zepetto\PointBlank ID\EnvSet\env_settings.ini" (echo [C_ZEPETTO] >> %O% & type "C:\Zepetto\PointBlank ID\EnvSet\env_settings.ini" >> %O% 2>&1)
if exist "Z:\PointBlank ID\EnvSet\env_settings.ini" (echo [Z_PB] >> %O% & type "Z:\PointBlank ID\EnvSet\env_settings.ini" >> %O% 2>&1)
echo === PB_FPSLOG === >> %O%
if exist "C:\Zepetto\PointBlank ID\BC.log" findstr /C:"FPSLOG" /C:"Option_Video" /C:"CreateDevice" "C:\Zepetto\PointBlank ID\BC.log" >> %O% 2>&1
if exist "Z:\PointBlank ID\BC.log" findstr /C:"FPSLOG" /C:"Option_Video" /C:"CreateDevice" "Z:\PointBlank ID\BC.log" >> %O% 2>&1
echo === WDDM_REG === >> %O%
reg query "HKLM\SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}\0000" /v DriverDesc >> %O% 2>&1
reg query "HKLM\SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}\0000" /v DriverVersion >> %O% 2>&1
echo === DONE === >> %O%
'@
$batFile = Join-Path $tmp "g2b.bat"
[System.IO.File]::WriteAllText($batFile, $bat, [System.Text.Encoding]::ASCII)

$vp1 = Join-Path $vmRoot "VM 1\VM 1.vmx"
if ($vmrun -and (Test-Path $vp1)) {
    $r1 = Run-Vmrun "-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$vp1`" `"$batFile`" `"C:\Windows\Temp\_g2b.bat`"" 12000
    $r2 = Run-Vmrun "-T ws -gu Administrator -gp `"`" runProgramInGuest `"$vp1`" `"C:\Windows\System32\cmd.exe`" /c `"C:\Windows\Temp\_g2b.bat`"" 20000
    $dst = Join-Path $tmp "vm1_g2b.txt"
    $r3 = Run-Vmrun "-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$vp1`" `"C:\Windows\Temp\_g2b.txt`" `"$dst`"" 12000
    if (Test-Path $dst) {
        Get-Content $dst -EA SilentlyContinue | Select-Object -First 120 | ForEach-Object { Log "  $_" }
    } else { Log "  (guest fail: c=$r1 r=$r2 g=$r3)" }
}
Remove-Item -LiteralPath $tmp -Recurse -Force -EA SilentlyContinue

# 3. VM 1.vmx & EARLY vmware.log WDDM / SVGA CAPABILITIES
Log "`n--- [3] VM 1.vmx & EARLY vmware.log WDDM / SVGA INIT ---"
if (Test-Path $vp1) {
    Get-Content $vp1 -EA SilentlyContinue | Where-Object { $_ -match '(?i)virtualHW|guestOS|memsize|numvcpus|mks\.|svga\.|mainMem|priority|MemTrim|sched\.' } | ForEach-Object { Log "  VMX: $_" }
}
$vl1 = Join-Path $vmRoot "VM 1\vmware.log"
if (Test-Path $vl1) {
    Log "  [vmware.log WDDM/SVGA/Renderer init lines]:"
    Get-Content $vl1 -TotalCount 1200 -EA SilentlyContinue | Where-Object { $_ -match '(?i)vm3d:|WDDM|DX11Renderer|D3D-Backend|GDI-Backend|MKS-RenderMain|MKS-HWinCompMux|SVGA:|gfbSize|FIFO capabilities|Device capabilities|ShaderModel|Shim3D' } | Select-Object -First 55 | ForEach-Object {
        Log ("    " + $_.Substring(0, [Math]::Min(185, $_.Length)))
    }
}

# 4. NVIDIA DRIVER MODEL / POWER / CLOCK / REGISTRY CHECK
Log "`n--- [4] NVIDIA-SMI -Q SUMMARY & NVIDIA REGISTRY ---"
$nq = nvidia-smi -q -d PERFORMANCE,CLOCK,POWER,MEMORY 2>&1
$nq | Where-Object { $_ -match 'Performance State|Clocks Throttle|Power Management|Power Draw|Power Limit|Max Power Limit|Graphics\s+:|SM\s+:|Memory\s+:|Video\s+:|Used\s+:|Total\s+:|Driver Model|Link Gen|Link Width|Idle|Active' } | Select-Object -First 35 | ForEach-Object { Log "  $_" }
# Check NVIDIA global registry tweaks (PowerMizer, ThreadedOpt, etc.)
$nvKey = "HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}\0000"
if (Test-Path $nvKey) {
    $p = Get-ItemProperty $nvKey -EA SilentlyContinue
    foreach ($k in @("DriverDesc","DriverVersion","PowerMizerEnable","PowerMizerLevel","PowerMizerLevelAC","PerfLevelSrc","RmHdcpKeyglobZero","EnableMsHybrid","RmGpsPsEnablePerCpuCoreDpc")) {
        if ($null -ne $p.$k) { Log "  NVREG $k = $($p.$k)" }
    }
}

# 5. 12 SYNCED 1-SEC SAMPLES: VMX 3D% + NVIDIA-SMI AT THE EXACT SAME SECOND!
Log "`n--- [5] 12 SYNCED 1-SEC SAMPLES (VMX3D + ROOM1/ROOM2 + NVIDIA-SMI SAME SECOND) ---"
$pidVm = @{}
foreach ($p in @(Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe'" -EA SilentlyContinue)) {
    if ([string]$p.CommandLine -match '([^\\"]+)\.vmx') { $pidVm[[int]$p.ProcessId] = $Matches[1] }
}
for ($i = 1; $i -le 12; $i++) {
    $c = (Get-Counter "\GPU Engine(*engtype_3D)\Utilization Percentage" -SampleInterval 1 -MaxSamples 1 -EA SilentlyContinue).CounterSamples
    $nv = ((nvidia-smi --query-gpu=utilization.gpu,utilization.memory,memory.used,clocks.gr,power.draw --format=csv,noheader,nounits 2>&1) | Select-Object -First 1)
    $r1Sum = 0.0; $r1N = 0; $r2Sum = 0.0; $r2N = 0; $oth = 0.0
    $r1Max = 0.0; $r2Max = 0.0
    $byPid = @{}
    foreach ($s in $c) {
        if ($s.CookedValue -gt 0.05 -and $s.Path -match 'pid_(\d+)_') {
            $id = [int]$Matches[1]
            $byPid[$id] = [double]$byPid[$id] + $s.CookedValue
        }
    }
    foreach ($kv in $byPid.GetEnumerator()) {
        $id = $kv.Key; $v = $kv.Value
        if ($pidVm.ContainsKey($id)) {
            $nm = $pidVm[$id]
            $num = 0; if ($nm -match '(\d+)') { $num = [int]$Matches[1] }
            if ($num -ge 1 -and $num -le 8) { $r1Sum += $v; $r1N++; if ($v -gt $r1Max) { $r1Max = $v } }
            else { $r2Sum += $v; $r2N++; if ($v -gt $r2Max) { $r2Max = $v } }
        } else { $oth += $v }
    }
    $tot = $r1Sum + $r2Sum
    Log ("  T#{0,2}: R1(1-8)={1,5:N1}% (avg={2,4:N1}%,max={3,4:N1}%) | R2(9-18)={4,5:N1}% (avg={5,4:N1}%,max={6,4:N1}%) | VMX={7,5:N1}% Oth={8,3:N1}% | nv=({9})" -f $i, $r1Sum, $(if($r1N){$r1Sum/$r1N}else{0}), $r1Max, $r2Sum, $(if($r2N){$r2Sum/$r2N}else{0}), $r2Max, $tot, $oth, $nv)
}
Log "=== DEEP_GPU_ROUND2B_RO DONE ==="
exit 0
