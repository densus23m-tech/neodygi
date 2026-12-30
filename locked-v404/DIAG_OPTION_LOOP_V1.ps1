<#
.SYNOPSIS
    DIAG_OPTION_LOOP_V1.ps1 — Read-only diagnostic for VMs stuck opening PB Option->Video/Control or crashing every ~4 minutes.
#>
param([Parameter(Mandatory=$true)][string]$VmName)
$ErrorActionPreference = "SilentlyContinue"
$vmrun = "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe"
$tmp = "C:\Windows\Temp\dopt_" + (Get-Date -Format "HHmmss")
New-Item -ItemType Directory -Path $tmp -Force | Out-Null

function Invoke-Vmrun([string]$a, [int]$ms = 12000) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $vmrun; $psi.Arguments = $a
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $p = [System.Diagnostics.Process]::Start($psi)
    $ot = $p.StandardOutput.ReadToEndAsync(); $et = $p.StandardError.ReadToEndAsync()
    $ok = $p.WaitForExit($ms)
    if (-not $ok) { try { $p.Kill() } catch {} }
    $ec = if ($ok) { $p.ExitCode } else { -99 }
    $msg = if ($ok) { ($ot.GetAwaiter().GetResult() + " " + $et.GetAwaiter().GetResult()).Trim() } else { "TIMEOUT" }
    try { $p.Dispose() } catch {}
    return [PSCustomObject]@{ ec = $ec; msg = $msg }
}

$lr = Invoke-Vmrun "list" 10000
$vmx = @($lr.msg -split "`r?`n" | Where-Object { $_ -match '\.vmx$' -and [System.IO.Path]::GetFileNameWithoutExtension($_) -eq $VmName }) | Select-Object -First 1
if (-not $vmx) { Write-Output "ERR:NO_VMX:$VmName"; exit 0 }

$bat = Join-Path $tmp "dopt.bat"
$code = @'
@echo off
echo ===HOST=== > C:\Windows\Temp\dopt.txt
echo DATE=%date% TIME=%time% >> C:\Windows\Temp\dopt.txt
echo ===C_FLAGS=== >> C:\Windows\Temp\dopt.txt
dir /b C:\ >> C:\Windows\Temp\dopt.txt 2>nul
echo ===DESKTOP=== >> C:\Windows\Temp\dopt.txt
dir /b "C:\Users\Administrator\Desktop" >> C:\Windows\Temp\dopt.txt 2>nul
echo ===SSC=== >> C:\Windows\Temp\dopt.txt
dir /b "C:\Ssc" >> C:\Windows\Temp\dopt.txt 2>nul
echo ===DOCS_MCR=== >> C:\Windows\Temp\dopt.txt
dir /tw "C:\Users\Administrator\Documents\*.mcr" "C:\Users\Administrator\Desktop\*.mcr" "C:\Ssc\*.mcr" >> C:\Windows\Temp\dopt.txt 2>nul
echo ===ENVSET=== >> C:\Windows\Temp\dopt.txt
for %%P in ("C:\Zepetto\PointBlank ID\Config\EnvSet.ini" "C:\Zepetto\PointBlank\Config\EnvSet.ini" "C:\Users\Administrator\Documents\PointBlank\EnvSet.ini" "Z:\PointBlank ID\Config\EnvSet.ini" "Z:\PointBlank\Config\EnvSet.ini") do (
  if exist %%P (
    echo FILE=%%~P >> C:\Windows\Temp\dopt.txt
    attrib %%P >> C:\Windows\Temp\dopt.txt 2>nul
    findstr /i "Window Full Screen Width Height DirectX DX Render Refresh" %%P >> C:\Windows\Temp\dopt.txt 2>nul
  )
)
echo ===MCR_OPT_FLAGS=== >> C:\Windows\Temp\dopt.txt
if exist "C:\Ssc\LogPB.txt" (
  type "C:\Ssc\LogPB.txt" >> C:\Windows\Temp\dopt.txt 2>nul
)
echo ===TASKS_V=== >> C:\Windows\Temp\dopt.txt
tasklist /v /fo csv | findstr /i "MacroRecorder PointBlank ZLauncher notepad VMQueueAgent" >> C:\Windows\Temp\dopt.txt 2>nul
echo ===AGENT_TAIL=== >> C:\Windows\Temp\dopt.txt
if exist "C:\VMQueueAgent\agent.log" (
  powershell -NoP -C "Get-Content 'C:\VMQueueAgent\agent.log' -Tail 18" >> C:\Windows\Temp\dopt.txt 2>nul
)
'@
[System.IO.File]::WriteAllText($bat, $code, [System.Text.Encoding]::ASCII)
$r1 = Invoke-Vmrun "-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$vmx`" `"$bat`" `"C:\Windows\Temp\dopt.bat`"" 10000
$r2 = Invoke-Vmrun "-T ws -gu Administrator -gp `"`" runProgramInGuest `"$vmx`" `"C:\Windows\System32\cmd.exe`" /c C:\Windows\Temp\dopt.bat" 15000
$loc = Join-Path $tmp "dopt.txt"
$r3 = Invoke-Vmrun "-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$vmx`" `"C:\Windows\Temp\dopt.txt`" `"$loc`"" 10000
Write-Output "HOST=$env:COMPUTERNAME VM=$VmName r1=$($r1.ec) r2=$($r2.ec) r3=$($r3.ec)"
if (Test-Path $loc) {
    $lines = Get-Content $loc
    foreach ($l in ($lines | Select-Object -First 120)) { Write-Output $l }
}
Remove-Item $tmp -Recurse -Force -EA SilentlyContinue
