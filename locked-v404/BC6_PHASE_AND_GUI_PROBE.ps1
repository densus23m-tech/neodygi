<#
.SYNOPSIS
    BC6_PHASE_AND_GUI_PROBE.ps1 — Safe, zero-VM-restart probe on PC BC 6:
    1) Correlates VM 1 3D GPU% second-by-second against BC.log events & vmrun captureScreen brightness/sample
       to identify the EXACT Point Blank phase that triggers 10-12%/VM (95-99% total) on VMware 10!
    2) Measures 15s GPU 3D% + nvidia-smi with VMware Workstation GUI VISIBLE (AKTIF 2R thumbnails)
       vs 15s with VMware Workstation GUI MINIMIZED (SW_MINIMIZE), then immediately RESTORES GUI!
    3) Also checks whether VM 1..8 black thumbnails in AKTIF 2R are actually black inside guest or D3D9 thumbnail bug.
#>
$ErrorActionPreference = "Continue"
function Log([string]$m) { [Console]::WriteLine($m) }

$docsDir = [Environment]::GetFolderPath("MyDocuments")
$vmRoot  = Join-Path $docsDir "Virtual Machines"
$vmrun   = @(
    "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe",
    "C:\Program Files\VMware\VMware Workstation\vmrun.exe"
) | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1

Add-Type -AssemblyName System.Drawing
Add-Type @"
using System;
using System.Runtime.InteropServices;
public static class GuiWin {
    [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
    [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr hWnd);
}
"@

Log "============================================================================"
Log "  BC6_PHASE_AND_GUI_PROBE | HOST=$($env:COMPUTERNAME) | $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')"
Log "============================================================================"

$pidVm = @{}
$vm1Pid = 0
foreach ($p in @(Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe'" -EA SilentlyContinue)) {
    if ([string]$p.CommandLine -match '([^\\"]+)\.vmx') {
        $pidVm[[int]$p.ProcessId] = $Matches[1]
        if ($Matches[1] -eq 'VM 1') { $vm1Pid = [int]$p.ProcessId }
    }
}
Log "  VM 1 host PID = $vm1Pid (total VMX=$($pidVm.Count))"

function Sample-GpuOnce {
    $c = (Get-Counter "\GPU Engine(*engtype_3D)\Utilization Percentage" -SampleInterval 1 -MaxSamples 1 -EA SilentlyContinue).CounterSamples
    $nv = ((nvidia-smi --query-gpu=utilization.gpu,utilization.memory,memory.used,clocks.gr,power.draw --format=csv,noheader,nounits 2>&1) | Select-Object -First 1)
    $r1 = 0.0; $r2 = 0.0; $v1 = 0.0; $oth = 0.0
    $byPid = @{}
    foreach ($s in $c) {
        if ($s.CookedValue -gt 0.05 -and $s.Path -match 'pid_(\d+)_') {
            $id = [int]$Matches[1]
            $byPid[$id] = [double]$byPid[$id] + $s.CookedValue
        }
    }
    foreach ($kv in $byPid.GetEnumerator()) {
        $id = $kv.Key; $v = $kv.Value
        if ($id -eq $vm1Pid) { $v1 = $v }
        if ($pidVm.ContainsKey($id)) {
            $num = 0; if ($pidVm[$id] -match '(\d+)') { $num = [int]$Matches[1] }
            if ($num -ge 1 -and $num -le 8) { $r1 += $v } else { $r2 += $v }
        } else { $oth += $v }
    }
    return [PSCustomObject]@{ VM1=$v1; R1=$r1; R2=$r2; VMX=($r1+$r2); Oth=$oth; NV=$nv }
}

function Capture-ScreenStats([string]$vmName, [string]$outPng) {
    $vp = Join-Path $vmRoot "$vmName\$vmName.vmx"
    if (-not $vmrun -or -not (Test-Path $vp)) { return "NO_VMRUN" }
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $vmrun
    $psi.Arguments = "-T ws captureScreen `"$vp`" `"$outPng`""
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
    $p = [System.Diagnostics.Process]::Start($psi)
    if (-not $p.WaitForExit(8000)) { try { $p.Kill() } catch {}; return "TIMEOUT" }
    if (-not (Test-Path $outPng)) { return "NO_FILE" }
    try {
        $bmp = [System.Drawing.Bitmap]::FromFile($outPng)
        $w = $bmp.Width; $h = $bmp.Height
        $sumLum = 0.0; $n = 0; $blackPx = 0
        for ($y = 40; $y -lt $h - 40; $y += 32) {
            for ($x = 40; $x -lt $w - 40; $x += 32) {
                $px = $bmp.GetPixel($x, $y)
                $lum = (0.299*$px.R + 0.587*$px.G + 0.114*$px.B)
                $sumLum += $lum; $n++
                if ($lum -lt 8) { $blackPx++ }
            }
        }
        $bmp.Dispose()
        $sz = (Get-Item $outPng).Length
        return ("{0}x{1} {2}KB avgLum={3:N1} blackPct={4:N0}%" -f $w, $h, [Math]::Round($sz/1KB,1), ($sumLum/[Math]::Max(1,$n)), (100.0*$blackPx/[Math]::Max(1,$n)))
    } catch { return "BMP_ERR: $($_.Exception.Message)" }
}

# 1. PHASE CORRELATION (15s) WITH GUI VISIBLE + SCREEN CAPTURE ON HIGH & LOW STATE
Log "`n--- [1] PHASE A: GUI VISIBLE (AKTIF 2R) - 15 SECONDS + BC.log + SCREEN CAPTURE ---"
$bcLog = "C:\Zepetto\PointBlank ID\BC.log"
$tmp = Join-Path $env:TEMP ("bc6_probe_" + (Get-Date -Format "HHmmss"))
New-Item -ItemType Directory -Path $tmp -Force | Out-Null
$capHigh = $false; $capLow = $false
$visVmx = New-Object System.Collections.Generic.List[double]
$visNv  = New-Object System.Collections.Generic.List[double]

for ($i = 1; $i -le 15; $i++) {
    $st = Sample-GpuOnce
    $visVmx.Add($st.VMX)
    $nvNum = 0.0; if ($st.NV -match '^(\d+)') { $nvNum = [double]$Matches[1] }; $visNv.Add($nvNum)
    $bcTail = ""
    if (Test-Path $bcLog) {
        $bcTail = ((Get-Content $bcLog -Tail 3 -EA SilentlyContinue | Where-Object { $_ -match 'Stage|Battle|Lobby|FPSLOG|Ready|Intrude|EndBattle|Respawn|Loading|NetThrow' }) -join ' | ')
        if ($bcTail.Length -gt 140) { $bcTail = $bcTail.Substring(0, 140) }
    }
    $capNote = ""
    if (-not $capHigh -and $st.VM1 -ge 7.0) {
        $capHigh = $true
        $capNote = " | CAP_VM1_HIGH: " + (Capture-ScreenStats "VM 1" (Join-Path $tmp "vm1_high.png"))
    } elseif (-not $capLow -and $st.VM1 -le 3.5) {
        $capLow = $true
        $capNote = " | CAP_VM1_LOW: " + (Capture-ScreenStats "VM 1" (Join-Path $tmp "vm1_low.png"))
    }
    Log ("  VIS#{0,2}: VM1={1,4:N1}% R1={2,5:N1}% R2={3,5:N1}% VMX={4,5:N1}% | nv=({5}){6}" -f $i, $st.VM1, $st.R1, $st.R2, $st.VMX, $st.NV, $capNote)
    if ($bcTail) { Log "          BC: $bcTail" }
}
# Also capture VM 9 right now for comparison
Log ("  CAP_VM9_NOW: " + (Capture-ScreenStats "VM 9" (Join-Path $tmp "vm9_now.png")))

# 2. PHASE B: MINIMIZE VMWARE WORKSTATION GUI (15 SECONDS) THEN IMMEDIATELY RESTORE!
Log "`n--- [2] PHASE B: MINIMIZE vmware.exe GUI (15 SECONDS) -> MEASURE THUMBNAIL/HWINMUX IMPACT ---"
$vgui = Get-Process -Name "vmware" -EA SilentlyContinue | Where-Object { $_.MainWindowHandle -ne [IntPtr]::Zero } | Select-Object -First 1
$minVmx = New-Object System.Collections.Generic.List[double]
$minNv  = New-Object System.Collections.Generic.List[double]
if ($vgui) {
    $wasMin = [GuiWin]::IsIconic($vgui.MainWindowHandle)
    Log ("  Found vmware.exe PID=$($vgui.Id) HWND=$($vgui.MainWindowHandle) wasMinimized=$wasMin -> Minimizing now...")
    [void][GuiWin]::ShowWindow($vgui.MainWindowHandle, 6) # SW_MINIMIZE
    Start-Sleep -Seconds 2
    for ($i = 1; $i -le 15; $i++) {
        $st = Sample-GpuOnce
        $minVmx.Add($st.VMX)
        $nvNum = 0.0; if ($st.NV -match '^(\d+)') { $nvNum = [double]$Matches[1] }; $minNv.Add($nvNum)
        Log ("  MIN#{0,2}: VM1={1,4:N1}% R1={2,5:N1}% R2={3,5:N1}% VMX={4,5:N1}% | nv=({5})" -f $i, $st.VM1, $st.R1, $st.R2, $st.VMX, $st.NV)
    }
    if (-not $wasMin) {
        [void][GuiWin]::ShowWindow($vgui.MainWindowHandle, 9) # SW_RESTORE
        Log "  Restored vmware.exe GUI window cleanly."
    }
} else {
    Log "  vmware.exe MainWindowHandle not found (session 0 or already hidden?)"
}

# Summary comparison
$visAvgVmx = ($visVmx | Measure-Object -Average).Average
$visAvgNv  = ($visNv  | Measure-Object -Average).Average
$minAvgVmx = if ($minVmx.Count) { ($minVmx | Measure-Object -Average).Average } else { -1 }
$minAvgNv  = if ($minNv.Count)  { ($minNv  | Measure-Object -Average).Average } else { -1 }
Log ("`n=== SUMMARY: VISIBLE(15s) VMX_Avg={0:N1}% NV_Avg={1:N1}% | MINIMIZED(15s) VMX_Avg={2:N1}% NV_Avg={3:N1}% ===" -f $visAvgVmx, $visAvgNv, $minAvgVmx, $minAvgNv)
Remove-Item -LiteralPath $tmp -Recurse -Force -EA SilentlyContinue
exit 0
