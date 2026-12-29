$ErrorActionPreference = "Continue"
$vmrun = "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe"
function Run-VmrunSafe([string]$argsStr, [int]$timeoutMs = 10000) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $vmrun; $psi.Arguments = $argsStr
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $proc = [System.Diagnostics.Process]::Start($psi)
    $outTask = $proc.StandardOutput.ReadToEndAsync(); $errTask = $proc.StandardError.ReadToEndAsync()
    $exited = $proc.WaitForExit($timeoutMs)
    if (-not $exited) { try { $proc.Kill() } catch {} }
    $outStr = if ($exited) { ($outTask.GetAwaiter().GetResult() + " " + $errTask.GetAwaiter().GetResult()).Trim() } else { "TIMEOUT" }
    try { $proc.Dispose() } catch {}
    return $outStr
}
$vmRoot = "C:\Users\Administrator\Documents\Virtual Machines"
$tmp = Join-Path $env:TEMP ("r4_chk_" + (Get-Date -Format "HHmmss"))
New-Item -ItemType Directory -Path $tmp -Force | Out-Null

# Check listProcessesInGuest on VM 28..36 (super fast, zero disk write inside guest!)
for ($n = 28; $n -le 36; $n++) {
    $vn = "VM $n"; $vmx = Join-Path $vmRoot "$vn\$vn.vmx"
    $pl = Run-VmrunSafe "-T ws -gu Administrator -gp `"`" listProcessesInGuest `"$vmx`"" 8000
    $hits = @($pl -split "`r?`n" | Where-Object { $_ -match 'PointBlank|ZLauncher|MacroRecorder|CB\.exe|xcoronahost|PBLauncher' } | ForEach-Object { ($_ -replace '.*cmd=','').Trim() })
    Write-Host ("  {0,-6} : {1}" -f $vn, ($hits -join ' | '))
}
# Check exact popup text on VM 34 if still present
$vmx34 = Join-Path $vmRoot "VM 34\VM 34.vmx"
$r = Run-VmrunSafe "-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$vmx34`" `"C:\Ssc\LogPB.txt`" `"$tmp\log34.txt`"" 7000
if (Test-Path "$tmp\log34.txt") {
    Write-Host "`nVM 34 LogPB TOP 5:"
    Get-Content "$tmp\log34.txt" -TotalCount 5 | ForEach-Object { Write-Host "  $_" }
}
Remove-Item -LiteralPath $tmp -Recurse -Force -EA SilentlyContinue
