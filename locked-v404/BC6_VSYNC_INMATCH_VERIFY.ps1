<#
.SYNOPSIS
    BC6_VSYNC_INMATCH_VERIFY.ps1 — Definitive IN-MATCH Room 1 A/B verification of:
      env_settings.ini: VSync = True, FPSVal = 30 (applied only during VM 8 PB launch, immediately restored!)
      VM 8.vmx: mks.vsync = "TRUE", mks.batchUpdates = "TRUE", priority.ungrabbed = "normal"
    Waits until VM 8 PointBlank.exe is actually IN-MATCH (verified in BC.log!) OR 210s max,
    recording BOTH startup black-screen peak AND 35-second synchronized IN-MATCH A/B vs VM 2..7!
    Always restores env_settings.ini and pristine VM 8.vmx.orig_ab in finally.
#>
$ErrorActionPreference = "Continue"
function Log([string]$m) { [Console]::WriteLine($m) }

$docsDir = [Environment]::GetFolderPath("MyDocuments")
$vmRoot  = Join-Path $docsDir "Virtual Machines"
$vmDir   = Join-Path $vmRoot "VM 8"
$vmx     = Join-Path $vmDir "VM 8.vmx"
$bak     = Join-Path $vmDir "VM 8.vmx.orig_ab"
$envIni  = "C:\Zepetto\PointBlank ID\EnvSet\env_settings.ini"
$bcLog   = "C:\Zepetto\PointBlank ID\BC.log"
$vmrun   = @(
    "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe",
    "C:\Program Files\VMware\VMware Workstation\vmrun.exe"
) | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1

Add-Type -AssemblyName System.Drawing
Log "============================================================================"
Log "  BC6_VSYNC_INMATCH_VERIFY | HOST=$($env:COMPUTERNAME) | $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')"
Log "============================================================================"

$origEnvText = [System.IO.File]::ReadAllText($envIni)
$envRestored = $true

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

function Restore-EnvIni {
    if ($null -ne $origEnvText) {
        [System.IO.File]::WriteAllText($envIni, $origEnvText)
        Log "  [env_settings.ini] Restored to original."
    }
}

try {
    Stop-Vm8
    $modEnv = ($origEnvText -replace 'VSync\s*=\s*False', 'VSync = True') -replace 'FPSVal\s*=\s*\d+', 'FPSVal = 30'
    [System.IO.File]::WriteAllText($envIni, $modEnv)
    $envRestored = $false
    Log "  Set env_settings.ini temporarily -> VSync = True, FPSVal = 30"

    $lines = New-Object System.Collections.Generic.List[string]
    foreach ($l in (Get-Content -LiteralPath $bak -EA SilentlyContinue)) { $lines.Add($l) }
    foreach ($kv in @{ "mks.vsync"="TRUE"; "mks.batchUpdates"="TRUE"; "priority.ungrabbed"="normal" }.GetEnumerator()) {
        $pat = '^\s*' + [regex]::Escape($kv.Key) + '\s*='
        for ($i = $lines.Count - 1; $i -ge 0; $i--) { if ($lines[$i] -match $pat) { $lines.RemoveAt($i) } }
        $lines.Add("$($kv.Key) = `"$($kv.Value)`"")
    }
    [System.IO.File]::WriteAllLines($vmx, $lines.ToArray(), [System.Text.Encoding]::ASCII)

    $pid8 = Start-Vm8AndGetPid
    Log "  VM 8 started PID=$pid8 (VSync=True + FPSVal=30 + mks.vsync=TRUE)"

    $ctrlPids = @{}
    foreach ($p in @(Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe'" -EA SilentlyContinue)) {
        if ([string]$p.CommandLine -match '\\(VM\s*[2-7])\\') { $ctrlPids[[int]$p.ProcessId] = $Matches[1] }
    }

    # Phase 1: Monitor startup & loading until VM 8 joins Room 1 battle (in BC.log) or max 205s!
    Log "`n--- [1] STARTUP + LOADING + WAIT FOR ROOM 1 IN-MATCH (MAX 205s) ---"
    $t0 = Get-Date
    $gPbPid = ""
    $pbLaunchedAt = -1
    $inMatch = $false
    $startupPeak = 0.0
    $startupSamples = New-Object System.Collections.Generic.List[double]

    while (((Get-Date) - $t0).TotalSeconds -lt 205) {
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
        $el = [int]((Get-Date) - $t0).TotalSeconds

        if (-not $gPbPid) {
            $gl = Run-Vmrun "-T ws -gu Administrator -gp `"`" listProcessesInGuest `"$vmx`"" 8000
            $pl = ($gl -split "`r?`n" | Where-Object { $_ -match 'PointBlank\.exe' } | Select-Object -First 1)
            if ($pl -and $pl -match 'pid=(\d+)') {
                $gPbPid = $Matches[1]
                $pbLaunchedAt = $el
                Log "  *** PointBlank.exe LAUNCHED in VM 8 (guest PID=$gPbPid) at +${el}s ***"
            }
        }
        if (-not $envRestored -and $pbLaunchedAt -ge 0 -and ($el - $pbLaunchedAt) -ge 18) {
            Restore-EnvIni
            $envRestored = $true
        }
        if ($gPbPid) {
            $startupSamples.Add($v8)
            if ($v8 -gt $startupPeak) { $startupPeak = $v8 }
            # Check BC.log for guest PID entering battle!
            $ev = @(Get-Content -LiteralPath $bcLog -Tail 250 -EA SilentlyContinue | Where-Object { $_ -match "\[p$gPbPid\]" -and $_ -match 'PRESTART_BATTLE|RESPAWN|NetThrow|P2PStartBattle|OnLoadCommon|FPSLOG' } | Select-Object -Last 1)
            if ($ev.Count -gt 0) {
                $inMatch = $true
                Log ("  *** VM 8 IN-MATCH DETECTED at +${el}s! Event: " + $ev[0].Substring(0, [Math]::Min(130, $ev[0].Length)))
                break
            }
        }
        if (($el % 4) -lt 2 -or $v8 -ge 5.0) {
            Log ("  +{0,3}s | gPB={1,-5} | VM8={2,5:N2}% (Ded={3,5:N1}MB Shr={4,5:N1}MB) | CTRL={5,5:N2}%" -f $el, $(if($gPbPid){$gPbPid}else{"none"}), $v8, $d8, $s8, $cavg)
        }
        Start-Sleep -Milliseconds 1200
    }
    Log ("  STARTUP/LOAD SUMMARY: inMatch=$inMatch | VM8_StartupPeak={0:N2}% (vs 35.8%-48.9% without VSync!)" -f $startupPeak)

    # Phase 2: 35-second synchronized IN-MATCH A/B vs VM 2..7!
    Log "`n--- [2] 35-SEC SYNCED IN-MATCH A/B: VM 8 (VSync+FPS30) vs VM 2..7 (VSync=False) ---"
    $v8All = New-Object System.Collections.Generic.List[double]
    $ctAll = New-Object System.Collections.Generic.List[double]
    $v8St  = New-Object System.Collections.Generic.List[double]
    $ctSt  = New-Object System.Collections.Generic.List[double]
    $v8Sp  = New-Object System.Collections.Generic.List[double]
    $ctSp  = New-Object System.Collections.Generic.List[double]

    for ($i = 1; $i -le 35; $i++) {
        $c = (Get-Counter "\GPU Engine(*engtype_3D)\Utilization Percentage" -SampleInterval 1 -MaxSamples 1 -EA SilentlyContinue).CounterSamples
        $bm = @{}; foreach ($s in $c) { if ($s.CookedValue -gt 0.01 -and $s.Path -match 'pid_(\d+)_') { $bm[[int]$Matches[1]] = [double]$bm[[int]$Matches[1]] + $s.CookedValue } }
        $v8 = [double]$bm[$pid8]
        $csum = 0.0; $cmax = 0.0; $cmin = 999.0
        foreach ($k in $ctrlPids.Keys) {
            $cv = [double]$bm[$k]; $csum += $cv
            if ($cv -gt $cmax) { $cmax = $cv }; if ($cv -lt $cmin) { $cmin = $cv }
        }
        $cavg = if ($ctrlPids.Count) { $csum / $ctrlPids.Count } else { 0.0 }
        $v8All.Add($v8); $ctAll.Add($cavg)
        if ($cavg -ge 5.0) { $v8Sp.Add($v8); $ctSp.Add($cavg) } else { $v8St.Add($v8); $ctSt.Add($cavg) }
        $nv = ((nvidia-smi --query-gpu=utilization.gpu,memory.used,power.draw --format=csv,noheader,nounits 2>&1) | Select-Object -First 1)
        Log ("  M#{0,2}: VM8(VSync)={1,5:N2}% | CTRL(VM2-7)={2,5:N2}% [min={3,4:N1} max={4,4:N1}] | diff={5}% | nv=({6})" -f $i, $v8, $cavg, $cmin, $cmax, ("{0:+0.00;-0.00;0.00}" -f ($v8-$cavg)), $nv)
    }

    # Check VRAM & BC.log events for VM 8 during the 35s in-match window!
    $d8f = 0.0; $s8f = 0.0; $cd = New-Object System.Collections.Generic.List[double]; $cs = New-Object System.Collections.Generic.List[double]
    $mAll = (Get-Counter "\GPU Process Memory(*)\Dedicated Usage","\GPU Process Memory(*)\Shared Usage" -EA SilentlyContinue).CounterSamples
    $dm = @{}; $sm = @{}
    foreach ($x in $mAll) {
        if ($x.Path -match 'pid_(\d+)_') {
            $id = [int]$Matches[1]
            if ($x.Path -match 'dedicated') { $dm[$id] = [double]$dm[$id] + ($x.CookedValue / 1MB) }
            elseif ($x.Path -match 'shared') { $sm[$id] = [double]$sm[$id] + ($x.CookedValue / 1MB) }
        }
    }
    $d8f = [double]$dm[$pid8]; $s8f = [double]$sm[$pid8]
    $cDedAvg = (($ctrlPids.Keys | ForEach-Object { [double]$dm[$_] }) | Measure-Object -Average).Average
    $cShrAvg = (($ctrlPids.Keys | ForEach-Object { [double]$sm[$_] }) | Measure-Object -Average).Average

    if ($gPbPid) {
        $evEnd = @(Get-Content -LiteralPath $bcLog -Tail 400 -EA SilentlyContinue | Where-Object { $_ -match "\[p$gPbPid\]" -and $_ -match 'PHASE|FPSLOG|PRESTART|RESPAWN|NetThrow|EndBattle|OnLoad' } | Select-Object -Last 8)
        Log ("  VM 8 BC.log events [p$gPbPid] (count=$($evEnd.Count)):")
        foreach ($e in $evEnd) { Log ("    " + $e.Substring(0, [Math]::Min(155, $e.Length))) }
    }
    # Visual capture
    $capPng = Join-Path $env:TEMP "vm8_vsync_cap.png"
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

    $a8 = ($v8All | Measure-Object -Average -Maximum); $aC = ($ctAll | Measure-Object -Average -Maximum)
    $st8 = if ($v8St.Count) { ($v8St | Measure-Object -Average).Average } else { -1 }
    $stC = if ($ctSt.Count) { ($ctSt | Measure-Object -Average).Average } else { -1 }
    $sp8 = if ($v8Sp.Count) { ($v8Sp | Measure-Object -Average).Average } else { -1 }
    $spC = if ($ctSp.Count) { ($ctSp | Measure-Object -Average).Average } else { -1 }
    Log "`n============================================================================"
    Log ("  IN-MATCH VSYNC VERDICT (inMatch=$inMatch):")
    Log ("    STARTUP : VM8_Peak={0:N2}% (without VSync was 35.8%-48.9%)" -f $startupPeak)
    Log ("    OVERALL : VM8(VSync)={0:N2}% (max={1:N2}%) vs CTRL={2:N2}% (max={3:N2}%)" -f $a8.Average, $a8.Maximum, $aC.Average, $aC.Maximum)
    Log ("    STEADY  : n={0} | VM8={1:N2}% vs CTRL={2:N2}%" -f $v8St.Count, $st8, $stC)
    Log ("    SPIKE   : n={0} | VM8={1:N2}% vs CTRL={2:N2}%" -f $v8Sp.Count, $sp8, $spC)
    Log ("    VRAM    : VM8 Ded={0:N1}MB Shr={1:N1}MB vs CTRL Ded={2:N1}MB Shr={3:N1}MB" -f $d8f, $s8f, $cDedAvg, $cShrAvg)
    Log "============================================================================"
} finally {
    Log "`n--- [3] CLEANUP: RESTORING env_settings.ini & PRISTINE VM 8.vmx ---"
    if (-not $envRestored) { Restore-EnvIni; $envRestored = $true }
    if (Test-Path -LiteralPath $bak) {
        Stop-Vm8
        Copy-Item -LiteralPath $bak -Destination $vmx -Force
        $pRest = Start-Vm8AndGetPid
        Log "  Restored pristine VM 8.vmx and started VM 8 (PID=$pRest) cleanly."
    }
}
Log "=== BC6_VSYNC_INMATCH_VERIFY DONE ==="
exit 0
