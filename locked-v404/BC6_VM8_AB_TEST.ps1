<#
.SYNOPSIS
    BC6_VM8_AB_TEST.ps1 — Controlled single-VM A/B benchmark on PC BC 6 (VMware 10.0.1).
    Modifies ONLY VM 8 (slot 8 of Room 1, with atomic .orig_ab backup) and compares VM 8
    directly against unmodified VM 2..7 in the EXACT SAME Room 1 at the EXACT SAME second!
    Args:
      exp1    = D3D9Ex + GDI-Backend + SVGA Cap (autodetect=FALSE, 1 display, 64MB) + 30FPS cap + Lazy creation
      exp2    = OpenGL Renderer (GLRenderer / nvoglv64.dll) + GDI-Backend + SVGA Cap + 30FPS cap
      exp3    = D3D9Ex + GDI-Backend + SVGA Cap + 20FPS cap (50000us) (no lazy flags)
      restore = Restore pristine VM 8.vmx.orig_ab and start VM 8
#>
param(
    [string]$Mode = "exp1"
)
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
Log "  BC6_VM8_AB_TEST | MODE=$Mode | HOST=$($env:COMPUTERNAME) | $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')"
Log "============================================================================"

if (-not (Test-Path -LiteralPath $vmx)) { Log "ERROR: VM 8.vmx not found at $vmx"; exit 1 }
if (-not $vmrun) { Log "ERROR: vmrun.exe not found"; exit 1 }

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

# 1. Create pristine backup once
if (-not (Test-Path -LiteralPath $bak)) {
    Copy-Item -LiteralPath $vmx -Destination $bak -Force
    Log "  Backup created: $bak"
} else {
    Log "  Using existing pristine backup: $bak"
}

# 1b. Pre-stop 20s live A/B check of CURRENT VM 8 vs VM 2..7 (captures settled in-match stats!)
if ($Mode -eq "exp2" -or $Mode -eq "restore") {
    Log "`n--- [0] PRE-STOP 20s SETTLED IN-MATCH CHECK OF CURRENT VM 8 vs VM 2..7 ---"
    $cur8 = Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe'" -EA SilentlyContinue | Where-Object { $_.CommandLine -like '*\VM 8\VM 8.vmx*' } | Select-Object -First 1
    $ctrl0 = @{}
    foreach ($p in @(Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe'" -EA SilentlyContinue)) {
        if ([string]$p.CommandLine -match '\\(VM\s*[2-7])\\') { $ctrl0[[int]$p.ProcessId] = $Matches[1] }
    }
    if ($cur8 -and $ctrl0.Count -gt 0) {
        $c8id = [int]$cur8.ProcessId
        $glPre = Run-Vmrun "-T ws -gu Administrator -gp `"`" listProcessesInGuest `"$vmx`"" 10000
        $pbPre = ($glPre -split "`r?`n" | Where-Object { $_ -match 'PointBlank\.exe' } | Select-Object -First 1)
        Log ("  Pre-check VM 8 PID=$c8id | Guest PB: " + $(if($pbPre){$pbPre.Trim()}else{"NONE"}))
        if ($pbPre -match 'pid=(\d+)') {
            $gpid0 = $Matches[1]
            $ev0 = @(Get-Content "C:\Zepetto\PointBlank ID\BC.log" -Tail 500 -EA SilentlyContinue | Where-Object { $_ -match "\[p$gpid0\]" -and $_ -match 'PHASE|FPSLOG|PRESTART|RESPAWN|NetThrow|EndBattle|OnLoad' } | Select-Object -Last 6)
            Log "  Pre-check VM 8 BC.log events (count=$($ev0.Count)):"
            foreach ($e in $ev0) { Log ("    " + $e.Substring(0, [Math]::Min(150, $e.Length))) }
        }
        $p8s = New-Object System.Collections.Generic.List[double]; $pCs = New-Object System.Collections.Generic.List[double]
        for ($i = 1; $i -le 20; $i++) {
            $c = (Get-Counter "\GPU Engine(*engtype_3D)\Utilization Percentage" -SampleInterval 1 -MaxSamples 1 -EA SilentlyContinue).CounterSamples
            $bm = @{}; foreach ($s in $c) { if ($s.CookedValue -gt 0.01 -and $s.Path -match 'pid_(\d+)_') { $bm[[int]$Matches[1]] = [double]$bm[[int]$Matches[1]] + $s.CookedValue } }
            $v8 = [double]$bm[$c8id]; $csum = 0.0; foreach ($k in $ctrl0.Keys) { $csum += [double]$bm[$k] }; $cavg = $csum / $ctrl0.Count
            $p8s.Add($v8); $pCs.Add($cavg)
            Log ("  PRE#{0,2}: VM8={1,5:N2}% | CTRL(VM2-7)={2,5:N2}% | diff={3}%" -f $i, $v8, $cavg, ("{0:+0.00;-0.00;0.00}" -f ($v8-$cavg)))
        }
        $m8 = ($p8s | Measure-Object -Average -Maximum); $mC = ($pCs | Measure-Object -Average -Maximum)
        Log ("  PRE SUMMARY (20s): VM8_Avg={0:N2}% (max={1:N2}%) vs CTRL_Avg={2:N2}% (max={3:N2}%)" -f $m8.Average, $m8.Maximum, $mC.Average, $mC.Maximum)
    }
}

# 2. Stop VM 8 cleanly (hard stop if soft takes >6s)
Log "`n--- [1] STOPPING VM 8 & APPLYING MODE=$Mode ---"
$stOut = Run-Vmrun "-T ws stop `"$vmx`" hard" 15000
Log "  vmrun stop => $stOut"
for ($w = 0; $w -lt 12; $w++) {
    $still = @(Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe'" -EA SilentlyContinue | Where-Object { $_.CommandLine -like '*\VM 8\VM 8.vmx*' })
    if ($still.Count -eq 0) { break }
    Start-Sleep -Milliseconds 500
}
# Ensure no lock remains
Start-Sleep -Milliseconds 800

# Read from pristine backup so experiments NEVER contaminate each other!
$lines = New-Object System.Collections.Generic.List[string]
foreach ($l in (Get-Content -LiteralPath $bak -EA SilentlyContinue)) { $lines.Add($l) }

function Set-VmxKey([System.Collections.Generic.List[string]]$arr, [string]$k, [string]$v) {
    $pat = '^\s*' + [regex]::Escape($k) + '\s*='
    for ($i = $arr.Count - 1; $i -ge 0; $i--) {
        if ($arr[$i] -match $pat) { $arr.RemoveAt($i) }
    }
    if ($null -ne $v) { $arr.Add("$k = `"$v`"") }
}

if ($Mode -eq "restore") {
    Copy-Item -LiteralPath $bak -Destination $vmx -Force
    Log "  Restored pristine VM 8.vmx from backup."
} elseif ($Mode -eq "exp1") {
    # D3D9Ex + SVGA Cap + 30 FPS FrameRateLimit + Lazy Creation (keep D3D-Backend enabled!)
    Set-VmxKey $lines "svga.autodetect" "FALSE"
    Set-VmxKey $lines "svga.numDisplays" "1"
    Set-VmxKey $lines "svga.maxWidth" "1024"
    Set-VmxKey $lines "svga.maxHeight" "768"
    Set-VmxKey $lines "svga.vramSize" "67108864"
    Set-VmxKey $lines "mks.d3d.use9Ex" "TRUE"
    Set-VmxKey $lines "svga.frameRateLimitUS" "33333"
    Set-VmxKey $lines "mks.maxRefreshRate" "30"
    Set-VmxKey $lines "mks.rateLimitedWindowMaxFPS" "15"
    Set-VmxKey $lines "mks.thumb.updatePeriodSecs" "15"
    Set-VmxKey $lines "svga.lazyShaderCreation" "TRUE"
    Set-VmxKey $lines "svga.lazySurfaceCreation" "TRUE"
    Set-VmxKey $lines "svga.lazyContextCreation" "TRUE"
    Set-VmxKey $lines "priority.ungrabbed" "normal"
    [System.IO.File]::WriteAllLines($vmx, $lines.ToArray(), [System.Text.Encoding]::ASCII)
    Log "  Applied EXP1 (D3D9Ex + SVGA Cap + 30FPS + Lazy) to VM 8.vmx"
} elseif ($Mode -eq "exp2") {
    # OpenGL Renderer (nvoglv64.dll) + SVGA Cap + 30 FPS
    Set-VmxKey $lines "svga.autodetect" "FALSE"
    Set-VmxKey $lines "svga.numDisplays" "1"
    Set-VmxKey $lines "svga.maxWidth" "1024"
    Set-VmxKey $lines "svga.maxHeight" "768"
    Set-VmxKey $lines "svga.vramSize" "67108864"
    Set-VmxKey $lines "mks.enableGLRenderer" "TRUE"
    Set-VmxKey $lines "mks.enableD3DRenderer" "FALSE"
    Set-VmxKey $lines "mks.enableGLBackend" "TRUE"
    Set-VmxKey $lines "svga.frameRateLimitUS" "33333"
    Set-VmxKey $lines "mks.maxRefreshRate" "30"
    Set-VmxKey $lines "mks.rateLimitedWindowMaxFPS" "15"
    Set-VmxKey $lines "mks.thumb.updatePeriodSecs" "15"
    Set-VmxKey $lines "priority.ungrabbed" "normal"
    [System.IO.File]::WriteAllLines($vmx, $lines.ToArray(), [System.Text.Encoding]::ASCII)
    Log "  Applied EXP2 (GLRenderer OpenGL + SVGA Cap + 30FPS) to VM 8.vmx"
} elseif ($Mode -eq "exp3") {
    # D3D9Ex + SVGA Cap + Aggressive 15FPS (66667us)
    Set-VmxKey $lines "svga.autodetect" "FALSE"
    Set-VmxKey $lines "svga.numDisplays" "1"
    Set-VmxKey $lines "svga.maxWidth" "1024"
    Set-VmxKey $lines "svga.maxHeight" "768"
    Set-VmxKey $lines "svga.vramSize" "67108864"
    Set-VmxKey $lines "mks.d3d.use9Ex" "TRUE"
    Set-VmxKey $lines "svga.frameRateLimitUS" "66667"
    Set-VmxKey $lines "mks.maxRefreshRate" "15"
    Set-VmxKey $lines "mks.rateLimitedWindowMaxFPS" "10"
    Set-VmxKey $lines "mks.thumb.updatePeriodSecs" "15"
    Set-VmxKey $lines "priority.ungrabbed" "normal"
    [System.IO.File]::WriteAllLines($vmx, $lines.ToArray(), [System.Text.Encoding]::ASCII)
    Log "  Applied EXP3 (D3D9Ex + SVGA Cap + 15FPS) to VM 8.vmx"
} elseif ($Mode -eq "exp4") {
    # OpenGL Renderer PURE (no frameRateLimitUS)
    Set-VmxKey $lines "svga.autodetect" "FALSE"
    Set-VmxKey $lines "svga.numDisplays" "1"
    Set-VmxKey $lines "svga.maxWidth" "1024"
    Set-VmxKey $lines "svga.maxHeight" "768"
    Set-VmxKey $lines "svga.vramSize" "67108864"
    Set-VmxKey $lines "mks.enableGLRenderer" "TRUE"
    Set-VmxKey $lines "mks.enableD3DRenderer" "FALSE"
    Set-VmxKey $lines "mks.enableGLBackend" "TRUE"
    Set-VmxKey $lines "priority.ungrabbed" "normal"
    [System.IO.File]::WriteAllLines($vmx, $lines.ToArray(), [System.Text.Encoding]::ASCII)
    Log "  Applied EXP4 (GLRenderer PURE + SVGA Cap) to VM 8.vmx"
}

# 3. Start VM 8
$startOut = Run-Vmrun "-T ws start `"$vmx`"" 25000
Log "  vmrun start => $startOut"

# Wait for VM 8 vmware-vmx.exe PID & set BelowNormal
$vm8Pid = 0
for ($w = 0; $w -lt 20; $w++) {
    $p8 = Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe'" -EA SilentlyContinue | Where-Object { $_.CommandLine -like '*\VM 8\VM 8.vmx*' } | Select-Object -First 1
    if ($p8) { $vm8Pid = [int]$p8.ProcessId; break }
    Start-Sleep -Milliseconds 500
}
Log "  VM 8 new host PID = $vm8Pid"
if ($vm8Pid -gt 0) {
    try { (Get-Process -Id $vm8Pid).PriorityClass = [System.Diagnostics.ProcessPriorityClass]::BelowNormal } catch {}
}

if ($Mode -eq "restore") {
    Log "  Restore complete; waiting 15s to confirm VM 8 boots cleanly..."
    Start-Sleep -Seconds 15
    Log "=== RESTORE DONE ==="
    exit 0
}

# 4. Wait up to 120s for PointBlank.exe to launch & settle inside VM 8
Log "`n--- [2] WAITING FOR VM 8 BOOT + POINTBLANK.EXE LAUNCH (MAX 120s) ---"
$pbReady = $false
$t0 = Get-Date
for ($s = 1; $s -le 24; $s++) {
    Start-Sleep -Seconds 5
    $el = [int]((Get-Date) - $t0).TotalSeconds
    $gl = Run-Vmrun "-T ws -gu Administrator -gp `"`" listProcessesInGuest `"$vmx`"" 10000
    $hasPb = ($gl -match 'PointBlank\.exe')
    $hasMac = ($gl -match 'MacroRecorder\.exe')
    $hasQa = ($gl -match 'VMQueueAgent\.exe')
    # Check VM 8 Dedicated VRAM as proxy for PB 3D initialized!
    $d8 = 0.0
    if ($vm8Pid -gt 0) {
        $cs = (Get-Counter "\GPU Process Memory(pid_${vm8Pid}_*)\Dedicated Usage" -EA SilentlyContinue).CounterSamples
        foreach ($x in $cs) { $d8 += ($x.CookedValue / 1MB) }
    }
    Log ("  +{0,3}s | QA={1} Macro={2} PB={3} | VM8_DedVRAM={4:N1}MB" -f $el, $hasQa, $hasMac, $hasPb, $d8)
    if ($hasPb -and $d8 -ge 40.0) {
        $pbReady = $true
        Log "  PB 3D is ACTIVE in VM 8! Waiting 50s for VM 8 to finish loading & join Room 1 match..."
        Start-Sleep -Seconds 50
        break
    }
}

# 5. Inspect VM 8 loaded GPU DLLs & vmware.log MKS/SVGA lines!
Log "`n--- [3] VM 8 LOADED GPU DLLs & vmware.log MKS/SVGA VERIFICATION ---"
if ($vm8Pid -gt 0) {
    try {
        $mods = (Get-Process -Id $vm8Pid -EA SilentlyContinue).Modules | Where-Object { $_.ModuleName -match '(?i)d3d|dxgi|nv|opengl|gl|gdi|mks|svga' } | Select-Object -ExpandProperty ModuleName
        Log ("  VM 8 GPU DLLs: " + ($mods -join ", "))
    } catch { Log "  DLL read err: $($_.Exception.Message)" }
}
if (Test-Path -LiteralPath $vlog) {
    Get-Content -LiteralPath $vlog -EA SilentlyContinue | Where-Object { $_ -notmatch 'FileCreateDirectoryRetry|FileDeletionRetry|FileRemoveDirectoryRetry|ConfigDB:' -and $_ -match '(?i)Renderer|D3D-Backend|GDI-Backend|GL-Backend|use9Ex|Ignoring svga|SVGA: Number|Maximum display|WDDM|vm3d:|notEnumAndNoDefault|frameRateLimit|MKS-SLC|MKS-Render|svga3d|D3D9|OpenGL|GLRenderer' } | Select-Object -First 45 | ForEach-Object {
        Log ("  LOG: " + $_.Substring(0, [Math]::Min(185, $_.Length)))
    }
}

# 6. Capture VM 8 screen visually (with -gu Administrator -gp "") to verify PB renders cleanly!
Log "`n--- [4] VISUAL VERIFICATION (vmrun captureScreen WITH CREDENTIALS) ---"
$capPng = Join-Path $env:TEMP "vm8_${Mode}_cap.png"
Remove-Item -LiteralPath $capPng -Force -EA SilentlyContinue
$capOut = Run-Vmrun "-T ws -gu Administrator -gp `"`" captureScreen `"$vmx`" `"$capPng`"" 12000
if (Test-Path -LiteralPath $capPng) {
    try {
        $bmp = [System.Drawing.Bitmap]::FromFile($capPng)
        $w = $bmp.Width; $h = $bmp.Height
        $sumLum = 0.0; $n = 0; $blackPx = 0; $nonBlackPx = 0
        for ($y = 30; $y -lt $h - 30; $y += 24) {
            for ($x = 30; $x -lt $w - 30; $x += 24) {
                $px = $bmp.GetPixel($x, $y)
                $lum = (0.299*$px.R + 0.587*$px.G + 0.114*$px.B)
                $sumLum += $lum; $n++
                if ($lum -lt 8) { $blackPx++ } else { $nonBlackPx++ }
            }
        }
        $bmp.Dispose()
        $sz = (Get-Item $capPng).Length
        Log ("  CAPTURE OK: {0}x{1} {2}KB | avgLum={3:N1} | blackPct={4:N0}% | nonBlack={5}/{6}" -f $w, $h, [Math]::Round($sz/1KB,1), ($sumLum/[Math]::Max(1,$n)), (100.0*$blackPx/[Math]::Max(1,$n)), $nonBlackPx, $n)
    } catch { Log "  BMP_ERR: $($_.Exception.Message)" }
} else {
    Log "  CAPTURE FAIL: $capOut"
}

# 7. 35-SECOND SYNCHRONIZED A/B BENCHMARK: VM 8 (TEST) vs VM 2..7 (CONTROL IN SAME ROOM 1!)
Log "`n--- [5] 35-SEC SYNCED A/B BENCHMARK: VM 8 ($Mode) vs VM 2..7 (CONTROL, SAME ROOM 1) ---"
$ctrlPids = @{}
foreach ($p in @(Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe'" -EA SilentlyContinue)) {
    if ([string]$p.CommandLine -match '\\(VM\s*[2-7])\\') {
        $ctrlPids[[int]$p.ProcessId] = $Matches[1]
    }
}
Log ("  Control group (VM 2..7): " + (($ctrlPids.Values | Sort-Object) -join ", ") + " (n=$($ctrlPids.Count))")

$v8All = New-Object System.Collections.Generic.List[double]
$ctAll = New-Object System.Collections.Generic.List[double]
$v8Steady = New-Object System.Collections.Generic.List[double]
$ctSteady = New-Object System.Collections.Generic.List[double]
$v8Spike  = New-Object System.Collections.Generic.List[double]
$ctSpike  = New-Object System.Collections.Generic.List[double]

for ($i = 1; $i -le 35; $i++) {
    $c = (Get-Counter "\GPU Engine(*engtype_3D)\Utilization Percentage" -SampleInterval 1 -MaxSamples 1 -EA SilentlyContinue).CounterSamples
    $byPid = @{}
    foreach ($s in $c) {
        if ($s.CookedValue -gt 0.01 -and $s.Path -match 'pid_(\d+)_') {
            $id = [int]$Matches[1]
            $byPid[$id] = [double]$byPid[$id] + $s.CookedValue
        }
    }
    $v8 = [double]$byPid[$vm8Pid]
    $cSum = 0.0; $cMax = 0.0; $cMin = 999.0
    foreach ($cid in $ctrlPids.Keys) {
        $cv = [double]$byPid[$cid]
        $cSum += $cv
        if ($cv -gt $cMax) { $cMax = $cv }
        if ($cv -lt $cMin) { $cMin = $cv }
    }
    $cAvg = if ($ctrlPids.Count -gt 0) { $cSum / $ctrlPids.Count } else { 0.0 }
    $v8All.Add($v8); $ctAll.Add($cAvg)
    if ($cAvg -ge 5.0) { $v8Spike.Add($v8); $ctSpike.Add($cAvg) }
    else { $v8Steady.Add($v8); $ctSteady.Add($cAvg) }
    $nv = ((nvidia-smi --query-gpu=utilization.gpu,memory.used,power.draw --format=csv,noheader,nounits 2>&1) | Select-Object -First 1)
    $dStr = ("{0:+0.00;-0.00;0.00}" -f ($v8 - $cAvg))
    Log ("  T#{0,2}: VM8({1})={2,5:N2}% | CTRL_AVG(VM2-7)={3,5:N2}% [min={4,4:N1} max={5,4:N1}] | diff={6}% | nv=({7})" -f $i, $Mode, $v8, $cAvg, $cMin, $cMax, $dStr, $nv)
}

# 8. GPU MEMORY COMPARISON (VM 8 vs VM 2..7)
Log "`n--- [6] GPU MEMORY (DEDICATED & SHARED MB): VM 8 ($Mode) vs VM 2..7 ---"
$dedMap = @{}; $shrMap = @{}
$mSamps = (Get-Counter "\GPU Process Memory(*)\Dedicated Usage","\GPU Process Memory(*)\Shared Usage" -EA SilentlyContinue).CounterSamples
foreach ($c in $mSamps) {
    if ($c.Path -match 'pid_(\d+)_') {
        $id = [int]$Matches[1]
        if ($c.Path -match 'dedicated usage') { $dedMap[$id] = [double]$dedMap[$id] + ($c.CookedValue / 1MB) }
        elseif ($c.Path -match 'shared usage') { $shrMap[$id] = [double]$shrMap[$id] + ($c.CookedValue / 1MB) }
    }
}
$cDedAvg = (($ctrlPids.Keys | ForEach-Object { [double]$dedMap[$_] }) | Measure-Object -Average).Average
$cShrAvg = (($ctrlPids.Keys | ForEach-Object { [double]$shrMap[$_] }) | Measure-Object -Average).Average
Log ("  VM 8 ($Mode): Ded={0:N1} MB | Shr={1:N1} MB" -f [double]$dedMap[$vm8Pid], [double]$shrMap[$vm8Pid])
Log ("  CTRL (VM2-7): DedAvg={0:N1} MB | ShrAvg={1:N1} MB" -f $cDedAvg, $cShrAvg)

# Also verify PB still alive in VM 8 after 35s benchmark + check VM 8 PB PID in BC.log!
$glEnd = Run-Vmrun "-T ws -gu Administrator -gp `"`" listProcessesInGuest `"$vmx`"" 10000
$pbLine = ($glEnd -split "`r?`n" | Where-Object { $_ -match 'PointBlank\.exe' } | Select-Object -First 1)
Log ("  VM 8 PointBlank.exe after test: " + $(if($pbLine){$pbLine.Trim()}else{"NOT_RUNNING"}))
if ($pbLine -match 'pid=(\d+)') {
    $gPbPid = $Matches[1]
    $bcLog = "C:\Zepetto\PointBlank ID\BC.log"
    if (Test-Path -LiteralPath $bcLog) {
        $evts = @(Get-Content -LiteralPath $bcLog -Tail 400 -EA SilentlyContinue | Where-Object { $_ -match "\[p$gPbPid\]" -and $_ -match 'PHASE|FPSLOG|PRESTART|RESPAWN|NetThrow|EndBattle|OnLoad|Loading' } | Select-Object -Last 8)
        Log ("  VM 8 BC.log events for [p$gPbPid] (count=$($evts.Count)):")
        foreach ($ev in $evts) { Log ("    " + $ev.Substring(0, [Math]::Min(160, $ev.Length))) }
    }
}

# Final A/B Summary
$aV8 = ($v8All | Measure-Object -Average -Maximum); $aCt = ($ctAll | Measure-Object -Average -Maximum)
$stV8 = if ($v8Steady.Count) { ($v8Steady | Measure-Object -Average).Average } else { -1 }
$stCt = if ($ctSteady.Count) { ($ctSteady | Measure-Object -Average).Average } else { -1 }
$spV8 = if ($v8Spike.Count)  { ($v8Spike  | Measure-Object -Average).Average } else { -1 }
$spCt = if ($ctSpike.Count)  { ($ctSpike  | Measure-Object -Average).Average } else { -1 }
$pctDiff = if ($aCt.Average -gt 0.01) { (100.0 * ($aV8.Average - $aCt.Average) / $aCt.Average) } else { 0 }
Log "`n============================================================================"
Log ("  A/B RESULT ($Mode) OVER 35s (pbReady=$pbReady):")
Log ("    OVERALL : VM8_Avg={0:N2}% (max={1:N2}%) vs CTRL_Avg={2:N2}% (max={3:N2}%) => {4:+0.0;-0.0}%" -f $aV8.Average, $aV8.Maximum, $aCt.Average, $aCt.Maximum, $pctDiff)
Log ("    STEADY  : n={0} | VM8={1:N2}% vs CTRL={2:N2}%" -f $v8Steady.Count, $stV8, $stCt)
Log ("    SPIKE   : n={0} | VM8={1:N2}% vs CTRL={2:N2}%" -f $v8Spike.Count, $spV8, $spCt)
Log ("    VRAM    : VM8 Ded={0:N1}MB Shr={1:N1}MB vs CTRL Ded={2:N1}MB Shr={3:N1}MB" -f [double]$dedMap[$vm8Pid], [double]$shrMap[$vm8Pid], $cDedAvg, $cShrAvg)
Log "============================================================================"
exit 0
