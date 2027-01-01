<#
.SYNOPSIS
    DEEP_GPU_ROUND2_RO.ps1 — 100% READ-ONLY deep profiling comparing VMware 10 vs VMware 12:
    1) 10-second 1Hz per-VM & per-process 3D GPU Engine % + nvidia-smi (GPU%, Mem%, VRAM, Clock, Power)
    2) Per-VM Dedicated & Shared VRAM breakdown
    3) Windows GraphicsDrivers (HAGS/TDR), NVIDIA DRS hash, Power Plan, vmware.exe GUI state
    4) Inside Guest (Win7 PS 2.0 safe!): PointBlank.exe Window/Client Rect, Config.zpt/EnvSet, Registry, DWM
    5) Host C:\Zepetto\PointBlank ID Config/EnvSet file hashes & BC.log FPSLOG/D3D lines
    6) VM 1 vmware.log post-boot MKS/SVGA/D3D/DX11 lines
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
Log "  DEEP_GPU_ROUND2_RO | HOST=$($env:COMPUTERNAME) | $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')"
Log "============================================================================"

# Map PID -> Process/VM label
$pidLabel = @{}
foreach ($p in @(Get-CimInstance Win32_Process -EA SilentlyContinue)) {
    $id = [int]$p.ProcessId
    if ($p.Name -eq 'vmware-vmx.exe' -and [string]$p.CommandLine -match '([^\\"]+)\.vmx') {
        $pidLabel[$id] = $Matches[1]
    } else {
        $pidLabel[$id] = $p.Name
    }
}

# 1. 10-SECOND 1Hz PER-VM & PER-PROCESS 3D GPU ENGINE % + SIMULTANEOUS NVIDIA-SMI
Log "`n--- [1] 10-SEC PER-VM 3D GPU ENGINE % + NVIDIA-SMI ---"
$perPidSum = @{}
$perPidMax = @{}
$perPidSamples = @{}
$samps = Get-Counter "\GPU Engine(*engtype_3D)\Utilization Percentage" -SampleInterval 1 -MaxSamples 10 -EA SilentlyContinue
$sIdx = 0
foreach ($s in $samps) {
    $sIdx++
    $vmxTot = 0.0; $otherTot = 0.0; $activeVmx = 0
    $curMap = @{}
    foreach ($c in $s.CounterSamples) {
        if ($c.CookedValue -gt 0.05 -and $c.Path -match 'pid_(\d+)_') {
            $id = [int]$Matches[1]
            $curMap[$id] = [double]$curMap[$id] + $c.CookedValue
        }
    }
    foreach ($kv in $curMap.GetEnumerator()) {
        $id = $kv.Key; $v = $kv.Value
        $lbl = if ($pidLabel.ContainsKey($id)) { $pidLabel[$id] } else { "pid_$id" }
        if ($lbl -match '^VM\s*\d+' -or $lbl -match '^(B\d|D\d|VM)') {
            $vmxTot += $v; $activeVmx++
        } else {
            $otherTot += $v
        }
        $perPidSum[$id] = [double]$perPidSum[$id] + $v
        if ($v -gt [double]$perPidMax[$id]) { $perPidMax[$id] = $v }
        if (-not $perPidSamples.ContainsKey($id)) { $perPidSamples[$id] = New-Object System.Collections.Generic.List[string] }
        $perPidSamples[$id].Add(("{0:N1}" -f $v))
    }
    $top5 = ($curMap.GetEnumerator() | Sort-Object Value -Descending | Select-Object -First 5 | ForEach-Object {
        $l = if ($pidLabel.ContainsKey($_.Key)) { $pidLabel[$_.Key] } else { "pid_$($_.Key)" }
        "{0}={1:N1}%" -f $l, $_.Value
    }) -join ", "
    $nvNow = ((nvidia-smi --query-gpu=utilization.gpu,utilization.memory,memory.used,clocks.gr,power.draw,pstate --format=csv,noheader,nounits 2>&1) | Select-Object -First 1)
    Log ("  S#{0,2}: VMX3D={1,5:N1}% (n={2,2}) Oth3D={3,4:N1}% | nv=({4}) | top5: {5}" -f $sIdx, $vmxTot, $activeVmx, $otherTot, $nvNow, $top5)
}
Log "  Per-Process 10-sec Summary (Avg / Max / ActiveSamples):"
foreach ($kv in ($perPidSum.GetEnumerator() | Sort-Object Value -Descending)) {
    $id = $kv.Key
    $lbl = if ($pidLabel.ContainsKey($id)) { $pidLabel[$id] } else { "pid_$id" }
    $avg = $kv.Value / [Math]::Max(1, $sIdx)
    $mx  = [double]$perPidMax[$id]
    $cnt = if ($perPidSamples.ContainsKey($id)) { $perPidSamples[$id].Count } else { 0 }
    if ($avg -ge 0.1 -or $mx -ge 0.5) {
        Log ("    {0,-18} (PID={1,-6}): avg={2,5:N2}% | max={3,5:N2}% | active={4,2}/10" -f $lbl, $id, $avg, $mx, $cnt)
    }
}

# 2. PER-VM DEDICATED & SHARED VRAM BREAKDOWN
Log "`n--- [2] PER-VM GPU MEMORY (DEDICATED & SHARED MB) ---"
$dedMap = @{}; $shrMap = @{}
$mSamps = (Get-Counter "\GPU Process Memory(*)\Dedicated Usage","\GPU Process Memory(*)\Shared Usage" -EA SilentlyContinue).CounterSamples
foreach ($c in $mSamps) {
    if ($c.Path -match 'pid_(\d+)_') {
        $id = [int]$Matches[1]
        if ($c.Path -match 'dedicated usage') { $dedMap[$id] = [double]$dedMap[$id] + ($c.CookedValue / 1MB) }
        elseif ($c.Path -match 'shared usage') { $shrMap[$id] = [double]$shrMap[$id] + ($c.CookedValue / 1MB) }
    }
}
$vmxPids = @($pidLabel.GetEnumerator() | Where-Object { $_.Value -match '^VM\s*\d+' } | Sort-Object { [int]($_.Value -replace '\D','') })
$dedList = New-Object System.Collections.Generic.List[double]
$shrList = New-Object System.Collections.Generic.List[double]
foreach ($kv in $vmxPids) {
    $d = [double]$dedMap[$kv.Key]; $s = [double]$shrMap[$kv.Key]
    $dedList.Add($d); $shrList.Add($s)
    Log ("  {0,-8} (PID={1,-6}): Ded={2,6:N1} MB | Shr={3,6:N1} MB" -f $kv.Value, $kv.Key, $d, $s)
}
if ($dedList.Count -gt 0) {
    $dm = $dedList | Measure-Object -Minimum -Maximum -Average -Sum
    $sm = $shrList | Measure-Object -Minimum -Maximum -Average -Sum
    Log ("  TOTAL VMX ({0} VMs): Ded Sum={1:N0} MB (min={2:N1}, avg={3:N1}, max={4:N1}) | Shr Sum={5:N0} MB (avg={6:N1}, max={7:N1})" -f $dedList.Count, $dm.Sum, $dm.Minimum, $dm.Average, $dm.Maximum, $sm.Sum, $sm.Average, $sm.Maximum)
}
# Also show vmware.exe & dwm.exe VRAM
foreach ($name in @("vmware.exe", "dwm.exe")) {
    foreach ($kv in ($pidLabel.GetEnumerator() | Where-Object { $_.Value -eq $name })) {
        Log ("  HOST {0,-12} (PID={1,-6}): Ded={2,6:N1} MB | Shr={3,6:N1} MB" -f $name, $kv.Key, [double]$dedMap[$kv.Key], [double]$shrMap[$kv.Key])
    }
}

# 3. GRAPHICS DRIVERS / HAGS / TDR / NVIDIA DRS / POWER PLAN / VMWARE GUI
Log "`n--- [3] HOST GRAPHICS REGISTRY, NVIDIA DRS & POWER PLAN ---"
$gd = Get-ItemProperty "HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers" -EA SilentlyContinue
Log ("  GraphicsDrivers: HwSchMode={0} TdrLevel={1} TdrDelay={2}" -f $gd.HwSchMode, $gd.TdrLevel, $gd.TdrDelay)
Log ("  PowerPlan: " + ((powercfg /getactivescheme 2>&1) -join ' '))
foreach ($f in @("C:\ProgramData\NVIDIA Corporation\Drs\nvdrsdb0.bin", "C:\ProgramData\NVIDIA Corporation\Drs\nvdrsdb1.bin")) {
    if (Test-Path $f) {
        $fi = Get-Item $f
        $h = (Get-FileHash $f -Algorithm SHA256 -EA SilentlyContinue).Hash
        Log ("  DRS: {0} | {1}B | {2} | sha={3}" -f $fi.Name, $fi.Length, $fi.LastWriteTime.ToString('yyyy-MM-dd HH:mm'), $(if($h){$h.Substring(0,12)}else{'?'}))
    }
}
foreach ($vgui in @(Get-Process -Name "vmware" -EA SilentlyContinue)) {
    Log ("  GUI vmware.exe: PID={0} Title='{1}' WS={2:N0}MB Threads={3} CPU={4:N1}s" -f $vgui.Id, $vgui.MainWindowTitle, ($vgui.WorkingSet64/1MB), $vgui.Threads.Count, $vgui.CPU)
}

# 4. INSIDE GUEST VM 1 & VM 10 (WIN7 PS 2.0 SAFE!): PB WINDOW RECT, CONFIG, REGISTRY, DWM
Log "`n--- [4] INSIDE GUEST (WIN7 PS2 SAFE): PB WINDOW / CONFIG / DWM (VM 1 & VM 10) ---"
$tmp = Join-Path $env:TEMP ("gpu_r2_" + (Get-Date -Format "HHmmss"))
New-Item -ItemType Directory -Path $tmp -Force | Out-Null
$psGuest = @'
$ErrorActionPreference = "SilentlyContinue"
$out = New-Object System.Collections.ArrayList
Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
public static class WinRect2 {
    [StructLayout(LayoutKind.Sequential)] public struct RECT { public int L,T,R,B; }
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
    [DllImport("user32.dll")] public static extern bool GetClientRect(IntPtr h, out RECT r);
}
"@
[void]$out.Add("PSVER=$($PSVersionTable.PSVersion)")
foreach ($p in @(Get-Process -Name "PointBlank" -EA SilentlyContinue)) {
    $rW = New-Object WinRect2+RECT; $rC = New-Object WinRect2+RECT
    [void][WinRect2]::GetWindowRect($p.MainWindowHandle, [ref]$rW)
    [void][WinRect2]::GetClientRect($p.MainWindowHandle, [ref]$rC)
    [void]$out.Add(("PB_WIN: PID={0} Title='{1}' Win={2}x{3} Client={4}x{5} CPU={6:N1}s Thr={7} Path={8}" -f $p.Id, $p.MainWindowTitle, ($rW.R-$rW.L), ($rW.B-$rW.T), ($rC.R-$rC.L), ($rC.B-$rC.T), $p.CPU, $p.Threads.Count, $p.Path))
}
foreach ($d in @(Get-Process -Name "dwm" -EA SilentlyContinue)) {
    [void]$out.Add(("DWM: PID={0} WS={1:N1}MB CPU={2:N1}s" -f $d.Id, ($d.WorkingSet64/1MB), $d.CPU))
}
foreach ($dir in @("C:\Users\Administrator\Documents\PointBlank", "C:\Users\Administrator\Documents\PointBlank\EnvSet", "C:\Zepetto\PointBlank ID", "C:\Zepetto\PointBlank ID\EnvSet", "Z:\PointBlank ID", "Z:\PointBlank ID\EnvSet")) {
    if (Test-Path $dir) {
        Get-ChildItem $dir -EA SilentlyContinue | Where-Object { -not $_.PSIsContainer -and $_.Name -match '(?i)config|envset|video|option|bc\.log|\.zpt$|\.env$|\.ini$' } | Select-Object -First 12 | ForEach-Object {
            [void]$out.Add(("GFILE: {0} ({1}B, {2})" -f $_.FullName, $_.Length, $_.LastWriteTime.ToString("yyyy-MM-dd HH:mm")))
        }
    }
}
foreach ($envPath in @("C:\Users\Administrator\Documents\PointBlank\EnvSet\EnvSet.env", "C:\Zepetto\PointBlank ID\EnvSet\EnvSet.env", "Z:\PointBlank ID\EnvSet\EnvSet.env")) {
    if (Test-Path $envPath) {
        $bytes = [System.IO.File]::ReadAllBytes($envPath)
        $sha = [BitConverter]::ToString((New-Object System.Security.Cryptography.SHA256Managed).ComputeHash($bytes)).Replace("-","").Substring(0,16)
        [void]$out.Add(("ENVSET_SHA: {0} len={1} sha={2}" -f $envPath, $bytes.Length, $sha))
    }
}
foreach ($bcP in @("C:\Zepetto\PointBlank ID\BC.log", "Z:\PointBlank ID\BC.log")) {
    if (Test-Path $bcP) {
        $lines = @(Get-Content $bcP -EA SilentlyContinue | Select-String -Pattern "FPSLOG|Option_Video|i3RenderContext|CreateDevice|DisplayMode|ScreenWidth|FullScreen|Adapter" | Select-Object -Last 10)
        foreach ($m in $lines) { [void]$out.Add("GBCLOG: " + $m.Line) }
    }
}
[System.IO.File]::WriteAllLines("C:\Windows\Temp\_pb_r2.txt", [string[]]$out.ToArray([string]))
'@
$gBat = Join-Path $tmp "run_r2.ps1"
[System.IO.File]::WriteAllText($gBat, $psGuest, [System.Text.Encoding]::ASCII)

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

if ($vmrun) {
    foreach ($vn in @("VM 1", "VM 10")) {
        $vp = Join-Path $vmRoot "$vn\$vn.vmx"
        if (-not (Test-Path $vp)) { continue }
        Log "  === $vn ==="
        $r1 = Run-Vmrun "-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$vp`" `"$gBat`" `"C:\Windows\Temp\_pb_r2.ps1`"" 12000
        $r2 = Run-Vmrun "-T ws -gu Administrator -gp `"`" runProgramInGuest `"$vp`" `"C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe`" -NoProfile -ExecutionPolicy Bypass -File `"C:\Windows\Temp\_pb_r2.ps1`"" 25000
        $dst = Join-Path $tmp ($vn.Replace(" ","_") + "_r2.txt")
        $r3 = Run-Vmrun "-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$vp`" `"C:\Windows\Temp\_pb_r2.txt`" `"$dst`"" 12000
        if (Test-Path $dst) { Get-Content $dst -EA SilentlyContinue | ForEach-Object { Log "    $_" } }
        else { Log "    (no guest output: copy=$r1 | run=$r2 | get=$r3)" }
    }
}
Remove-Item -LiteralPath $tmp -Recurse -Force -EA SilentlyContinue

# 5. HOST C:\Zepetto\PointBlank ID CONFIG FILES, ENVSET & BC.log FPSLOG
Log "`n--- [5] HOST PB CONFIG FILES & BC.log FPSLOG ---"
$pbDir = "C:\Zepetto\PointBlank ID"
if (Test-Path $pbDir) {
    Get-ChildItem $pbDir -Recurse -Depth 2 -File -EA SilentlyContinue | Where-Object { $_.Name -match '(?i)config|envset|video|option|setting|\.env$|\.zpt$|\.ini$' } | Select-Object -First 25 | ForEach-Object {
        $h = (Get-FileHash $_.FullName -Algorithm SHA256 -EA SilentlyContinue).Hash
        Log ("  {0} | {1}B | {2} | sha={3}" -f ($_.FullName -replace '^C:\\Zepetto\\PointBlank ID\\',''), $_.Length, $_.LastWriteTime.ToString('yyyy-MM-dd HH:mm'), $(if($h){$h.Substring(0,12)}else{'?'}))
    }
    $cfgZpt = Join-Path $pbDir "Config.zpt"
    if (Test-Path $cfgZpt) {
        Log "  --- Config.zpt content ---"
        Get-Content $cfgZpt -TotalCount 40 -EA SilentlyContinue | ForEach-Object { Log "    $_" }
    }
}
$bcLog = "C:\Zepetto\PointBlank ID\BC.log"
if (Test-Path $bcLog) {
    $allBc = @(Get-Content -LiteralPath $bcLog -EA SilentlyContinue)
    Log "  Host BC.log lines=$($allBc.Count)"
    $fpsLines = @($allBc | Where-Object { $_ -match 'FPSLOG|Option_Video|i3RenderContext|CreateDevice|DisplayMode|ScreenWidth|ScreenHeight|BackBuffer|FullScreen|Adapter|VideoConfig|fps_val|dx_rt' } | Select-Object -Last 20)
    foreach ($l in $fpsLines) { Log "    $l" }
}

# 6. VM 1 vmware.log ALL SVGA/MKS/D3D/DX11 LINES (POST-BOOT)
Log "`n--- [6] VM 1 vmware.log SVGA/MKS/D3D/DX11 LINES ---"
$vl = Join-Path $vmRoot "VM 1\vmware.log"
if (Test-Path $vl) {
    Get-Content $vl -EA SilentlyContinue | Where-Object { $_ -match '(?i)\| (mks|svga)\||DX11|D3D-Backend|GDI-Backend|Renderer|vm3d|Caps|vram|gfbSize|Shader|ShaderModel|3D' } | Select-Object -Last 45 | ForEach-Object {
        Log ("  " + $_.Substring(0, [Math]::Min(190, $_.Length)))
    }
}
Log "=== DEEP_GPU_ROUND2_RO DONE ==="
exit 0
