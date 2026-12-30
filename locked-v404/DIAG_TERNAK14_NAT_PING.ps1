<#
.SYNOPSIS
    DIAG_TERNAK14_NAT_PING.ps1 — Checks exact vmnat TCP connections + raw ping/nslookup/HTTP inside VM 1.
#>
$ErrorActionPreference = "SilentlyContinue"
$vmrun = "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe"
$tmp   = "C:\Windows\Temp\np_" + (Get-Date -Format "HHmmss")
New-Item -ItemType Directory -Path $tmp -Force | Out-Null

function RunProc([string]$exe, [string]$a, [int]$ms = 12000) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $exe; $psi.Arguments = $a
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $p = [System.Diagnostics.Process]::Start($psi)
    $ot = $p.StandardOutput.ReadToEndAsync(); $et = $p.StandardError.ReadToEndAsync()
    $ok = $p.WaitForExit($ms); if (-not $ok) { try { $p.Kill() } catch {} }
    $ec = if ($ok) { $p.ExitCode } else { -99 }
    $msg = if ($ok) { ($ot.GetAwaiter().GetResult() + "`n" + $et.GetAwaiter().GetResult()).Trim() } else { "TIMEOUT($ms)" }
    try { $p.Dispose() } catch {}
    return [PSCustomObject]@{ ec = $ec; msg = $msg }
}

$vp = (Get-Process -Name "vmnat" -EA SilentlyContinue | Select-Object -First 1).Id
Write-Output "=== HOST vmnat PID=$vp TCP CONNECTIONS ==="
if ($vp) {
    Get-NetTCPConnection -OwningProcess $vp -EA SilentlyContinue | Select-Object -First 25 | ForEach-Object {
        Write-Output "  $($_.LocalAddress):$($_.LocalPort) -> $($_.RemoteAddress):$($_.RemotePort) [$($_.State)]"
    }
}
$lr = RunProc $vmrun "list" 10000
$vmxs = @($lr.msg -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ -match '\.vmx$' -and (Test-Path -LiteralPath $_) })
Write-Output "Running VMs: $($vmxs.Count)"
$vm1 = $vmxs | Where-Object { [System.IO.Path]::GetFileNameWithoutExtension($_) -eq "VM 1" } | Select-Object -First 1
if ($vm1) {
    $bat = Join-Path $tmp "t.bat"
    $code = @'
@echo off
echo === PING GW 192.168.188.2 === > C:\Windows\Temp\t.txt
ping -n 2 -w 1500 192.168.188.2 >> C:\Windows\Temp\t.txt 2>&1
echo === PING 1.1.1.1 === >> C:\Windows\Temp\t.txt
ping -n 2 -w 1500 1.1.1.1 >> C:\Windows\Temp\t.txt 2>&1
echo === NSLOOKUP === >> C:\Windows\Temp\t.txt
nslookup pointblank.id >> C:\Windows\Temp\t.txt 2>&1
echo === PROCS === >> C:\Windows\Temp\t.txt
tasklist | findstr /i "PointBlank MacroRecorder ZLauncher VMQueueAgent" >> C:\Windows\Temp\t.txt 2>&1
'@
    [System.IO.File]::WriteAllText($bat, $code, [System.Text.Encoding]::ASCII)
    $loc = Join-Path $tmp "t.txt"
    RunProc $vmrun "-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$vm1`" `"$bat`" `"C:\Windows\Temp\t.bat`"" 10000 | Out-Null
    RunProc $vmrun "-T ws -gu Administrator -gp `"`" runProgramInGuest `"$vm1`" `"C:\Windows\System32\cmd.exe`" /c C:\Windows\Temp\t.bat" 15000 | Out-Null
    RunProc $vmrun "-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$vm1`" `"C:\Windows\Temp\t.txt`" `"$loc`"" 10000 | Out-Null
    Write-Output "=== VM 1 RAW OUTPUT ==="
    if (Test-Path $loc) { Get-Content $loc | ForEach-Object { Write-Output "  $_" } }
}
Remove-Item $tmp -Recurse -Force -EA SilentlyContinue
