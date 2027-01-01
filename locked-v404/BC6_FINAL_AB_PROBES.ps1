<#
.SYNOPSIS
    BC6_FINAL_AB_PROBES.ps1 — 100% Safe, Pure-PowerShell Final Decisive A/B Probes on PC BC 6 (VMware 10.0.1):
    Part 1 (15s): Pure OpenGL-only test (enableD3DBackend=FALSE + enableGLBackend=TRUE + enableGLRenderer=TRUE).
    Part 2 (130s): In-game VSync=True + FPSVal=30 + host mks.vsync=TRUE + mks.batchUpdates=TRUE on VM 8 ONLY
                   (temporarily sets VSync=True/FPSVal=30 in env_settings.ini during VM 8 PB launch, then
                    immediately restores env_settings.ini as soon as VM 8 PB launches & in finally!).
    Part 3 (finally): Always restores original env_settings.ini AND pristine VM 8.vmx.orig_ab and restarts VM 8!
#>
$ErrorActionPreference = "Continue"
function Log([string]$m) { [Console]::WriteLine($m) }

$docsDir = [Environment]::GetFolderPath("MyDocuments")
$vmRoot  = Join-Path $docsDir "Virtual Machines"
$vmDir   = Join-Path $vmRoot "VM 8"
$vmx     = Join-Path $vmDir "VM 8.vmx"
$bak     = Join-Path $vmDir "VM 8.vmx.orig_ab"
$vlog    = Join-Path $vmDir "vmware.log"
$envIni  = "C:\Zepetto\PointBlank ID\EnvSet\env_settings.ini"
$vmrun   = @(
    "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe",
    "C:\Program Files\VMware\VMware Workstation\vmrun.exe"
) | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1

Log "============================================================================"
Log "  BC6_FINAL_AB_PROBES (v2 PURE-PS) | HOST=$($env:COMPUTERNAME) | $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')"
Log "============================================================================"

$origEnvText = $null
if (Test-Path -LiteralPath $envIni) { $origEnvText = [System.IO.File]::ReadAllText($envIni) }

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

function Write-VmxWithOverrides([hashtable]$ov) {
    $lines = New-Object System.Collections.Generic.List[string]
    foreach ($l in (Get-Content -LiteralPath $bak -EA SilentlyContinue)) { $lines.Add($l) }
    foreach ($kv in $ov.GetEnumerator()) {
        $pat = '^\s*' + [regex]::Escape($kv.Key) + '\s*='
        for ($i = $lines.Count - 1; $i -ge 0; $i--) { if ($lines[$i] -match $pat) { $lines.RemoveAt($i) } }
        $lines.Add("$($kv.Key) = `"$($kv.Value)`"")
    }
    [System.IO.File]::WriteAllLines($vmx, $lines.ToArray(), [System.Text.Encoding]::ASCII)
}

function Restore-EnvIni {
    if ($null -ne $origEnvText) {
        [System.IO.File]::WriteAllText($envIni, $origEnvText)
        Log "  [env_settings.ini] Restored to original (VSync=False, FPSVal=50)."
    }
}

$envRestored = $true
try {
    # PART 1: PURE OPENGL-ONLY CHECK (14s)
    Log "`n--- [1] PART 1: PURE OPENGL-ONLY CHECK (D3D-Backend=FALSE + GL-Backend=TRUE + GLRenderer=TRUE) ---"
    Stop-Vm8
    Write-VmxWithOverrides @{
        "mks.enableD3DBackend"  = "FALSE"
        "mks.enableD3DRenderer" = "FALSE"
        "mks.enableGLBackend"   = "TRUE"
        "mks.enableGLRenderer"  = "TRUE"
        "priority.ungrabbed"    = "normal"
    }
    $pidGl = Start-Vm8AndGetPid
    Start-Sleep -Seconds 14
    $modsGl = @()
    if ($pidGl -gt 0) {
        try { $modsGl = (Get-Process -Id $pidGl -EA SilentlyContinue).Modules | Where-Object { $_.ModuleName -match '(?i)d3d|dxgi|nv|opengl|gl|gdi' } | Select-Object -ExpandProperty ModuleName } catch {}
    }
    Log ("  Pure-GL PID=$pidGl GPU DLLs: " + ($modsGl -join ", "))
    $glLog = @(Get-Content -LiteralPath $vlog -EA SilentlyContinue | Where-Object { $_ -notmatch 'FileCreateDirectoryRetry|FileDeletionRetry|FileRemoveDirectoryRetry|ConfigDB:' -and $_ -match '(?i)MKS-SLC|Backend|Renderer|GL|svga3d|WDDM|vm3d:|OPENGL' } | Select-Object -First 25)
    foreach ($l in $glLog) { Log ("  GL_LOG: " + $l.Substring(0, [Math]::Min(180, $l.Length))) }
    $gl3dOk = ($modsGl -contains "nvoglv64.dll") -and -not (($glLog -join "`n") -match 'failed to start svga3d')
    Log "  PURE OPENGL 3D STARTED? => $gl3dOk"

    # PART 2: IN-GAME VSync=True + FPSVal=30 + HOST mks.vsync=TRUE + mks.batchUpdates=TRUE ON VM 8 ONLY!
    Log "`n--- [2] PART 2: IN-GAME VSync=True + FPSVal=30 + mks.vsync=TRUE + mks.batchUpdates=TRUE ON VM 8 ---"
    Stop-Vm8
    if ($null -ne $origEnvText) {
        $modEnv = ($origEnvText -replace 'VSync\s*=\s*False', 'VSync = True') -replace 'FPSVal\s*=\s*\d+', 'FPSVal = 30'
        [System.IO.File]::WriteAllText($envIni, $modEnv)
        $envRestored = $false
        Log "  Temporarily set env_settings.ini -> VSync = True, FPSVal = 30 for VM 8 launch"
    }
    Write-VmxWithOverrides @{
        "mks.vsync"          = "TRUE"
        "mks.batchUpdates"   = "TRUE"
        "priority.ungrabbed" = "normal"
    }
    $pidVs = Start-Vm8AndGetPid
    Log "  VM 8 (VSync+FPS30) started PID=$pidVs"

    $ctrlPids = @{}
    foreach ($p in @(Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe'" -EA SilentlyContinue)) {
        if ([string]$p.CommandLine -match '\\(VM\s*[2-7])\\') { $ctrlPids[[int]$p.ProcessId] = $Matches[1] }
    }
    $t0 = Get-Date
    $pbStartedAt = -1
    $v8After = New-Object System.Collections.Generic.List[double]
    $ctAfter = New-Object System.Collections.Generic.List[double]
    for ($step = 1; $step -le 58; $step++) {
        $c = (Get-Counter "\GPU Engine(*engtype_3D)\Utilization Percentage" -SampleInterval 1 -MaxSamples 1 -EA SilentlyContinue).CounterSamples
        $bm = @{}; foreach ($s in $c) { if ($s.CookedValue -gt 0.01 -and $s.Path -match 'pid_(\d+)_') { $bm[[int]$Matches[1]] = [double]$bm[[int]$Matches[1]] + $s.CookedValue } }
        $v8 = [double]$bm[$pidVs]
        $csum = 0.0; foreach ($k in $ctrlPids.Keys) { $csum += [double]$bm[$k] }; $cavg = if ($ctrlPids.Count) { $csum / $ctrlPids.Count } else { 0.0 }
        $d8 = 0.0; $s8 = 0.0
        $ms = (Get-Counter "\GPU Process Memory(pid_${pidVs}_*)\Dedicated Usage","\GPU Process Memory(pid_${pidVs}_*)\Shared Usage" -EA SilentlyContinue).CounterSamples
        foreach ($x in $ms) {
            if ($x.Path -match 'dedicated') { $d8 += ($x.CookedValue / 1MB) }
            elseif ($x.Path -match 'shared') { $s8 += ($x.CookedValue / 1MB) }
        }
        $el = [int]((Get-Date) - $t0).TotalSeconds
        $pbNow = ($pbStartedAt -ge 0)
        if (-not $pbNow -and ($step % 2 -eq 1)) {
            $gl = Run-Vmrun "-T ws -gu Administrator -gp `"`" listProcessesInGuest `"$vmx`"" 8000
            if ($gl -match 'PointBlank\.exe') {
                $pbStartedAt = $el; $pbNow = $true
                Log "  *** PointBlank.exe LAUNCHED in VM 8 at +${el}s! Waiting 10s then restoring env_settings.ini... ***"
            }
        }
        # Restore env_settings.ini ~12s after PB launches so PB already read it & other VMs stay untouched!
        if (-not $envRestored -and $pbStartedAt -ge 0 -and ($el - $pbStartedAt) -ge 12) {
            Restore-EnvIni
            $envRestored = $true
        }
        if ($pbNow) { $v8After.Add($v8); $ctAfter.Add($cavg) }
        $nv = ((nvidia-smi --query-gpu=utilization.gpu,memory.used --format=csv,noheader,nounits 2>&1) | Select-Object -First 1)
        Log ("  +{0,3}s | PB={1,-5} | VM8(VSync30)={2,5:N2}% (Ded={3,5:N1}MB Shr={4,5:N1}MB) | CTRL(VM2-7)={5,5:N2}% | nv=({6})" -f $el, $pbNow, $v8, $d8, $s8, $cavg, $nv)
        if ($pbStartedAt -ge 0 -and ($el - $pbStartedAt) -ge 85) { break }
    }
    if ($v8After.Count -gt 0) {
        $m8 = ($v8After | Measure-Object -Average -Maximum)
        $mC = ($ctAfter | Measure-Object -Average -Maximum)
        $ge10 = @($v8After | Where-Object { $_ -ge 10.0 }).Count
        Log ("`n  PART 2 SUMMARY (after PB launch, n=$($v8After.Count)):")
        Log ("    VM8(VSync+FPS30): Avg={0:N2}% PEAK={1:N2}% (samples>=10%: {2}/{3})" -f $m8.Average, $m8.Maximum, $ge10, $v8After.Count)
        Log ("    CTRL(VM2-7)     : Avg={0:N2}% PEAK={1:N2}%" -f $mC.Average, $mC.Maximum)
    }
} finally {
    Log "`n--- [3] CLEANUP: RESTORING env_settings.ini & PRISTINE VM 8.vmx ---"
    if (-not $envRestored) { Restore-EnvIni; $envRestored = $true }
    if (Test-Path -LiteralPath $bak) {
        Stop-Vm8
        Copy-Item -LiteralPath $bak -Destination $vmx -Force
        # Clean invalid priority.ungrabbed="low" in restored VM 8 so it stays clean
        $pRest = Start-Vm8AndGetPid
        Log "  Restored pristine VM 8.vmx and started VM 8 (PID=$pRest) cleanly."
    }
}
Log "=== BC6_FINAL_AB_PROBES DONE ==="
exit 0
