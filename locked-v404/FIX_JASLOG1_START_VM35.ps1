# ============================================================================
# FIX_JASLOG1_START_VM35.ps1 — Check why VM 35 stopped, start it cleanly in GUI,
# verify VM 27 (TB 3) & VM 36 (TB 4) PB status, and verify 36/36 VMs running!
# ============================================================================
$ErrorActionPreference = 'SilentlyContinue'
$vmrun = "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe"

function Run-VmrunSafe([string]$argsStr, [int]$timeoutMs = 20000) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $vmrun
    $psi.Arguments = $argsStr
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $proc = [System.Diagnostics.Process]::Start($psi)
    $outTask = $proc.StandardOutput.ReadToEndAsync()
    $errTask = $proc.StandardError.ReadToEndAsync()
    $exited = $proc.WaitForExit($timeoutMs)
    if (-not $exited) { try { $proc.Kill() } catch {} }
    $outStr = if ($exited) { ($outTask.GetAwaiter().GetResult() + " " + $errTask.GetAwaiter().GetResult()).Trim() } else { "TIMEOUT" }
    $ec = if ($exited) { $proc.ExitCode } else { -99 }
    try { $proc.Dispose() } catch {}
    return [PSCustomObject]@{ ExitCode = $ec; Out = $outStr }
}

Write-Output "=== FIX_JASLOG1_START_VM35 @ $(Get-Date -Format 'HH:mm:ss') ==="
$vmRoot = "C:\Users\Administrator\Documents\Virtual Machines"
$vm35 = Join-Path $vmRoot "VM 35\VM 35.vmx"
$vm27 = Join-Path $vmRoot "VM 27\VM 27.vmx"

# Check VM 35 vmware.log tail why it powered off
$v35log = Join-Path $vmRoot "VM 35\vmware.log"
if (Test-Path $v35log) {
    Write-Output "--- VM 35 vmware.log tail 12 ---"
    Get-Content $v35log -Tail 12 | ForEach-Object { Write-Output "  $_" }
}

# Check currently running
$running = @((Run-VmrunSafe "list" 12000).Out -split "`r?`n" | Where-Object { $_ -match '\.vmx$' })
Write-Output "Running BEFORE: $($running.Count)"

if (-not ($running | Where-Object { $_ -match '\\VM 35\.vmx$' })) {
    if (Test-Path $vm35) {
        Write-Output "Starting VM 35 in GUI mode..."
        $rs = Run-VmrunSafe "-T ws start `"$vm35`" gui" 35000
        Write-Output "vmrun start VM 35: exit=$($rs.ExitCode) out=$($rs.Out)"
    } else {
        Write-Output "ERR: $vm35 not found!"
    }
} else {
    Write-Output "VM 35 is ALREADY running!"
}

# Wait 25s for VM 35 to boot cleanly
Start-Sleep -Seconds 25

# Verify running count & PB TCP established
$runningAfter = @((Run-VmrunSafe "list" 12000).Out -split "`r?`n" | Where-Object { $_ -match '\.vmx$' })
Write-Output "Running AFTER: $($runningAfter.Count)/36"

$tcps = @(Get-NetTCPConnection -EA SilentlyContinue | Where-Object { $_.RemotePort -in @(39190,39100,40000,40001,40002,40003,40004,40005,40006,40007,40008,40009,40010,49100) })
$est = @($tcps | Where-Object { $_.State -eq 'Established' }).Count
$tw  = @($tcps | Where-Object { $_.State -eq 'TimeWait' }).Count
Write-Output "PB-Ports: Total=$($tcps.Count) (Established=$est, TimeWait=$tw)"

# Quick check VM 27 (TB 3) and VM 36 (TB 4) processes
$tmp = "C:\Windows\Temp\chk_tbs"
New-Item -ItemType Directory -Path $tmp -Force | Out-Null
$bat = Join-Path $tmp "t.bat"
[System.IO.File]::WriteAllText($bat, "@echo off`r`ntasklist /nh > C:\Windows\Temp\t.txt`r`n", [System.Text.Encoding]::ASCII)
foreach ($sn in @('VM 27', 'VM 35', 'VM 36')) {
    $vx = Join-Path $vmRoot "$sn\$sn.vmx"
    $out = Join-Path $tmp "$($sn -replace ' ','_').txt"
    Run-VmrunSafe "-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$vx`" `"$bat`" `"C:\Windows\Temp\t.bat`"" 6000 | Out-Null
    Run-VmrunSafe "-T ws -gu Administrator -gp `"`" runProgramInGuest `"$vx`" `"C:\Windows\System32\cmd.exe`" /c C:\Windows\Temp\t.bat" 8000 | Out-Null
    Run-VmrunSafe "-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$vx`" `"C:\Windows\Temp\t.txt`" `"$out`"" 6000 | Out-Null
    if (Test-Path $out) {
        $p = (Get-Content $out | Where-Object { $_ -match 'PointBlank|ZLauncher|MacroRecorder|VMQueueAgent' } | ForEach-Object { ($_ -split '\s+')[0] }) -join ', '
        Write-Output "  [$sn] Procs: $p"
    } else {
        Write-Output "  [$sn] (still booting / guest tools warming up)"
    }
}
Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
Write-Output "=== FIX_JASLOG1_START_VM35 DONE @ $(Get-Date -Format 'HH:mm:ss') ==="
