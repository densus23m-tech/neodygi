<#
.SYNOPSIS
    FIX_MACRO_DIRECT.ps1 — Launches MacroRecorder.exe directly via vmrun -interactive (no cmd wrapper) + verifies Z: & process.
#>
param([string]$TargetVm = "VM 13")
$ErrorActionPreference = "SilentlyContinue"
$vmrun = "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe"
$tmp = "C:\Windows\Temp\fmd_" + (Get-Date -Format "HHmmss")
New-Item -ItemType Directory -Path $tmp -Force | Out-Null
function RunV([string]$a, [int]$ms = 10000) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $vmrun; $psi.Arguments = $a
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $p = [System.Diagnostics.Process]::Start($psi)
    $ot = $p.StandardOutput.ReadToEndAsync(); $et = $p.StandardError.ReadToEndAsync()
    $ok = $p.WaitForExit($ms); if (-not $ok) { try { $p.Kill() } catch {} }
    $ec = if ($ok) { $p.ExitCode } else { -99 }
    $msg = if ($ok) { ($ot.GetAwaiter().GetResult() + "`n" + $et.GetAwaiter().GetResult()).Trim() } else { "TIMEOUT" }
    try { $p.Dispose() } catch {}
    return [PSCustomObject]@{ ec = $ec; msg = $msg }
}
$lr = RunV "list" 10000
$tgt = ($lr.msg -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ -match '\.vmx$' -and [System.IO.Path]::GetFileNameWithoutExtension($_) -eq $TargetVm }) | Select-Object -First 1
if (-not $tgt) { Write-Output "NOT_RUNNING"; exit 0 }
# Launch MacroRecorder directly in Session 1 with -interactive -nowait
$r1 = RunV "-T ws -gu Administrator -gp `"`" runProgramInGuest -interactive -nowait `"$tgt`" `"C:\Program Files\MacroRecorder\MacroRecorder.exe`" `"Z:\Documents\_Single X-Code AIO.mcr`"" 10000
Start-Sleep -Seconds 3
$lp = RunV "-T ws -gu Administrator -gp `"`" listProcessesInGuest `"$tgt`"" 8000
$hasMac = ($lp.msg -match 'MacroRecorder\.exe')
$hasPb  = ($lp.msg -match 'PointBlank\.exe')
if (-not $hasMac) {
    # Fallback: try UNC path \\vmware-host\Shared Folders\Documents\_Single X-Code AIO.mcr
    RunV "-T ws -gu Administrator -gp `"`" runProgramInGuest -interactive -nowait `"$tgt`" `"C:\Program Files\MacroRecorder\MacroRecorder.exe`" `"\\vmware-host\Shared Folders\Documents\_Single X-Code AIO.mcr`"" 10000 | Out-Null
    Start-Sleep -Seconds 3
    $lp = RunV "-T ws -gu Administrator -gp `"`" listProcessesInGuest `"$tgt`"" 8000
    $hasMac = ($lp.msg -match 'MacroRecorder\.exe')
}
Write-Output "RESULT_$TargetVm : launchEc=$($r1.ec) MacroOn=$hasMac PbOn=$hasPb"
Remove-Item $tmp -Recurse -Force -EA SilentlyContinue
