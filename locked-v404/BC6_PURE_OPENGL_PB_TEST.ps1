<#
.SYNOPSIS
    BC6_PURE_OPENGL_PB_TEST.ps1 — Final missing cell in our VMware 10.0.1 fixability matrix!
    Tests TRUE Pure OpenGL 3.2 (mks.enableD3DBackend=FALSE + mks.enableD3DRenderer=FALSE +
    mks.enableGLBackend=TRUE + mks.enableGLRenderer=TRUE -> loads ONLY nvoglv64.dll, ZERO D3D9.DLL!)
    with PointBlank.exe launching & running on VM 8, capturing visual screen + GPU 3D% + Ded/Shr VRAM
    vs VM 2..7, and ALWAYS restoring pristine VM 8.vmx.orig_ab in finally!
#>
$ErrorActionPreference = "Continue"
function Log([string]$m) { [Console]::WriteLine($m) }

$docsDir = [Environment]::GetFolderPath("MyDocuments")
$vmRoot  = Join-Path $docsDir "Virtual Machines"
$vmDir   = Join-Path $vmRoot "VM 8"
$vmx     = Join-Path $vmDir "VM 8.vmx"
$bak     = Join-Path $vmDir "VM 8.vmx.orig_ab"
$vlog    = Join-Path $vmDir "vmware.log"
$vmrun   = @(
    "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe",
    "C:\Program Files\VMware\VMware Workstation\vmrun.exe"
) | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1

Add-Type -AssemblyName System.Drawing
Log "============================================================================"
Log "  BC6_PURE_OPENGL_PB_TEST | HOST=$($env:COMPUTERNAME) | $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')"
Log "============================================================================"

function Run-Vmrun([string]$a, [int]$ms = 25000) {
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

function Stop-Vm8 {
    $null = Run-Vmrun "-T ws stop `"$vmx`" hard" 15000
    for ($w = 0; $w -lt 12; $w++) {
        $still = @(Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe'" -EA SilentlyContinue | Where-Object { $_.CommandLine -like '*\VM 8\VM 8.vmx*' })
        if ($still.Count -eq 0) { break }
        Start-Sleep -Milliseconds 500
    }
    Start-Sleep -Milliseconds 800
}

function Start-Vm8AndGetPid {
    $null = Run-Vmrun "-T ws start `"$vmx`"" 25000
    for ($w = 0; $w -lt 20; $w++) {
        $p8 = Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe'" -EA SilentlyContinue | Where-Object { $_.CommandLine -like '*\VM 8\VM 8.vmx*' } | Select-Object -First 1
        if ($p8) {
            try { (Get-Process -Id $p8.ProcessId).PriorityClass = [System.Diagnostics.ProcessPriorityClass]::BelowNormal } catch {}
            return [int]$p8.ProcessId
        }
        Start-Sleep -Milliseconds 500
    }
    return 0
}

try {
    Stop-Vm8
    $lines = New-Object System.Collections.Generic.List[string]
    foreach ($l in (Get-Content -LiteralPath $bak -EA SilentlyContinue)) { $lines.Add($l) }
    $ov = @{
        "mks.enableD3DBackend"  = "FALSE"
        "mks.enableD3DRenderer" = "FALSE"
        "mks.enableGLBackend"   = "TRUE"
        "mks.enableGLRenderer"  = "TRUE"
        "svga.autodetect"       = "FALSE"
        "svga.numDisplays"      = "1"
        "svga.maxWidth"         = "1024"
        "svga.maxHeight"        = "768"
        "svga.vramSize"         = "67108864"
        "priority.ungrabbed"    = "normal"
    }
    foreach ($kv in $ov.GetEnumerator()) {
        $pat = '^\s*' + [regex]::Escape($kv.Key) + '\s*='
        for ($i = $lines.Count - 1; $i -ge 0; $i--) { if ($lines[$i] -match $pat) { $lines.RemoveAt($i) } }
        $lines.Add("$($kv.Key) = `"$($kv.Value)`"")
    }
    [System.IO.File]::WriteAllLines($vmx, $lines.ToArray(), [System.Text.Encoding]::ASCII)

    $pid8 = Start-Vm8AndGetPid
    Log "  VM 8 (PURE OPENGL 3.2) started PID=$pid8"

    $ctrlPids = @{}
    foreach ($p in @(Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe'" -EA SilentlyContinue)) {
        if ([string]$p.CommandLine -match '\\(VM\s*[2-7])\\') { $ctrlPids[[int]$p.ProcessId] = $Matches[1] }
    }

    $t0 = Get-Date
    $gPbPid = ""
    $pbAt = -1
    $v8After = New-Object System.Collections.Generic.List[double]
    $ctAfter = New-Object System.Collections.Generic.List[double]
    $maxDed = 0.0; $maxShr = 0.0

    Log "`n--- [1] MONITORING PURE OPENGL THROUGH BOOT + PB LAUNCH + LOADING + SETTLED (175s) ---"
    while (((Get-Date) - $t0).TotalSeconds -lt 175) {
        $c = (Get-Counter "\GPU Engine(*engtype_3D)\Utilization Percentage" -SampleInterval 1 -MaxSamples 1 -EA SilentlyContinue).CounterSamples
        $bm = @{}; foreach ($s in $c) { if ($s.CookedValue -gt 0.01 -and $s.Path -match 'pid_(\d+)_') { $bm[[int]$Matches[1]] = [double]$bm[[int]$Matches[1]] + $s.CookedValue } }
        $v8 = [double]$bm[$pid8]
        $csum = 0.0; foreach ($k in $ctrlPids.Keys) { $csum += [double]$bm[$k] }; $cavg = if ($ctrlPids.Count) { $csum / $ctrlPids.Count } else { 0.0 }
        $d8 = 0.0; $s8 = 0.0
        $ms = (Get-Counter "\GPU Process Memory(pid_${pid8}_*)\Dedicated Usage","\GPU Process Memory(pid_${pid8}_*)\Shared Usage" -EA SilentlyContinue).CounterSamples
        foreach ($x in $ms) {
            if ($x.Path -match 'dedicated') { $d8 += ($x.CookedValue / 1MB) }
            elseif ($x.Path -match 'shared') { $s8 += ($x.CookedValue / 1MB) }
        }
        if ($d8 -gt $maxDed) { $maxDed = $d8 }; if ($s8 -gt $maxShr) { $maxShr = $s8 }
        $el = [int]((Get-Date) - $t0).TotalSeconds

        if (-not $gPbPid -and ($el % 5 -lt 2)) {
            $gl = Run-Vmrun "-T ws -gu Administrator -gp `"`" listProcessesInGuest `"$vmx`"" 8000
            $pl = ($gl -split "`r?`n" | Where-Object { $_ -match 'PointBlank\.exe' } | Select-Object -First 1)
            if ($pl -and $pl -match 'pid=(\d+)') {
                $gPbPid = $Matches[1]; $pbAt = $el
                Log "  *** PointBlank.exe LAUNCHED under PURE OPENGL (guest PID=$gPbPid) at +${el}s ***"
            }
        }
        if ($gPbPid) { $v8After.Add($v8); $ctAfter.Add($cavg) }
        $nv = ((nvidia-smi --query-gpu=utilization.gpu,memory.used --format=csv,noheader,nounits 2>&1) | Select-Object -First 1)
        if (($el % 3) -eq 0 -or $v8 -ge 4.0) {
            Log ("  +{0,3}s | gPB={1,-5} | VM8(PureGL)={2,5:N2}% (Ded={3,5:N1}MB Shr={4,5:N1}MB) | CTRL={5,5:N2}% | nv=({6})" -f $el, $(if($gPbPid){$gPbPid}else{"none"}), $v8, $d8, $s8, $cavg, $nv)
        }
        if ($pbAt -ge 0 -and ($el - $pbAt) -ge 115) { break }
        Start-Sleep -Milliseconds 1000
    }

    # Verify loaded DLLs (confirm ZERO D3D9.DLL!) & vmware.log backend lines & visual captureScreen!
    Log "`n--- [2] PURE OPENGL VERIFICATION (DLLs, LOG, VISUAL CAPTURE, PB ALIVE) ---"
    try {
        $mods = (Get-Process -Id $pid8 -EA SilentlyContinue).Modules | Where-Object { $_.ModuleName -match '(?i)d3d|dxgi|nv|opengl|gl|gdi' } | Select-Object -ExpandProperty ModuleName
        Log ("  VM 8 GPU DLLs: " + ($mods -join ", "))
    } catch {}
    Get-Content -LiteralPath $vlog -EA SilentlyContinue | Where-Object { $_ -match '(?i)GL-Backend|D3D-Backend|GDI-Backend|GLRenderer|OpenGL Renderer|WDDM|GL_ERROR|glError|Shader|Crash|Panic|svga3d' } | Select-Object -Last 25 | ForEach-Object {
        Log ("  LOG: " + $_.Substring(0, [Math]::Min(175, $_.Length)))
    }
    $glEnd = Run-Vmrun "-T ws -gu Administrator -gp `"`" listProcessesInGuest `"$vmx`"" 10000
    $pbEnd = ($glEnd -split "`r?`n" | Where-Object { $_ -match 'PointBlank\.exe' } | Select-Object -First 1)
    Log ("  PB still running at end: " + $(if($pbEnd){$pbEnd.Trim()}else{"NO"}))

    $capPng = Join-Path $env:TEMP "vm8_puregl_cap.png"
    Remove-Item -LiteralPath $capPng -Force -EA SilentlyContinue
    $null = Run-Vmrun "-T ws -gu Administrator -gp `"`" captureScreen `"$vmx`" `"$capPng`"" 10000
    if (Test-Path $capPng) {
        $bmp = [System.Drawing.Bitmap]::FromFile($capPng)
        $lum = 0.0; $n = 0; $blk = 0
        for ($y = 30; $y -lt $bmp.Height - 30; $y += 32) {
            for ($x = 30; $x -lt $bmp.Width - 30; $x += 32) {
                $px = $bmp.GetPixel($x, $y); $l = 0.299*$px.R + 0.587*$px.G + 0.114*$px.B; $lum += $l; $n++; if ($l -lt 8) { $blk++ }
            }
        }
        $bmp.Dispose()
        Log ("  CAPTURE: {0}KB avgLum={1:N1} blackPct={2:N0}%" -f [Math]::Round((Get-Item $capPng).Length/1KB,1), ($lum/$n), (100.0*$blk/$n))
    }

    if ($v8After.Count -gt 0) {
        $m8 = ($v8After | Measure-Object -Average -Maximum)
        $mC = ($ctAfter | Measure-Object -Average -Maximum)
        $ge10 = @($v8After | Where-Object { $_ -ge 10.0 }).Count
        Log "`n============================================================================"
        Log ("  PURE OPENGL 3.2 RESULT (n=$($v8After.Count) samples after PB launch):")
        Log ("    VM8(PureGL): Avg={0:N2}% PEAK={1:N2}% (>=10%: {2}/{3}) | MaxDed={4:N1}MB MaxShr={5:N1}MB" -f $m8.Average, $m8.Maximum, $ge10, $v8After.Count, $maxDed, $maxShr)
        Log ("    CTRL(VM2-7): Avg={0:N2}% PEAK={1:N2}%" -f $mC.Average, $mC.Maximum)
        Log "============================================================================"
    }
} finally {
    Log "`n--- [3] CLEANUP: RESTORING PRISTINE VM 8.vmx ---"
    if (Test-Path -LiteralPath $bak) {
        Stop-Vm8
        Copy-Item -LiteralPath $bak -Destination $vmx -Force
        $pRest = Start-Vm8AndGetPid
        Log "  Restored pristine VM 8.vmx and started VM 8 (PID=$pRest) cleanly."
    }
}
Log "=== BC6_PURE_OPENGL_PB_TEST DONE ==="
exit 0
