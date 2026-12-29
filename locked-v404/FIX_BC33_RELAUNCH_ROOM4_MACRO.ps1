$ErrorActionPreference = "Continue"
$vmrun = "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe"
function Run-VmrunSafe([string]$argsStr, [int]$timeoutMs = 12000) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $vmrun; $psi.Arguments = $argsStr
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $proc = [System.Diagnostics.Process]::Start($psi)
    $outTask = $proc.StandardOutput.ReadToEndAsync(); $errTask = $proc.StandardError.ReadToEndAsync()
    $exited = $proc.WaitForExit($timeoutMs)
    if (-not $exited) { try { $proc.Kill() } catch {} }
    $outStr = if ($exited) { ($outTask.GetAwaiter().GetResult() + " " + $errTask.GetAwaiter().GetResult()).Trim() } else { "TIMEOUT" }
    $ec = if ($exited) { $proc.ExitCode } else { -99 }
    try { $proc.Dispose() } catch {}
    return [PSCustomObject]@{ ExitCode=$ec; Out=$outStr }
}

$tmp = Join-Path $env:TEMP ("restart_mcr_" + (Get-Date -Format "HHmmss"))
New-Item -ItemType Directory -Path $tmp -Force | Out-Null

# Small C# launcher: kills any idle MacroRecorder, waits 800ms, launches Desktop\_Single X-Code AIO.lnk in Session 1!
$csPath = Join-Path $tmp "relaunch_mcr.cs"
$exePath = Join-Path $tmp "relaunch_mcr.exe"
@'
using System;
using System.Threading;
using System.Diagnostics;
class R {
  static void Main() {
    foreach (var p in Process.GetProcessesByName("MacroRecorder")) {
      try { p.Kill(); } catch {}
    }
    Thread.Sleep(800);
    var psi = new ProcessStartInfo(@"C:\Users\Administrator\Desktop\_Single X-Code AIO.lnk");
    psi.UseShellExecute = true;
    Process.Start(psi);
  }
}
'@ | Set-Content -LiteralPath $csPath -Encoding ASCII
& "C:\Windows\Microsoft.NET\Framework\v4.0.30319\csc.exe" /nologo /target:exe /out:$exePath $csPath 2>&1 | Out-Null

$vmRoot = "C:\Users\Administrator\Documents\Virtual Machines"
$ok = 0
for ($n = 28; $n -le 36; $n++) {
    $vn = "VM $n"
    $vmx = Join-Path $vmRoot "$vn\$vn.vmx"
    if (-not (Test-Path -LiteralPath $vmx)) { continue }
    $r1 = Run-VmrunSafe "-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$vmx`" `"$exePath`" `"C:\Windows\Temp\relaunch_mcr.exe`"" 10000
    $r2 = Run-VmrunSafe "-T ws -gu Administrator -gp `"`" runProgramInGuest `"$vmx`" -interactive -nowait `"C:\Windows\Temp\relaunch_mcr.exe`"" 10000
    if ($r2.ExitCode -eq 0) { $ok++; Write-Host "  [LAUNCHED] $vn" } else { Write-Host "  [WARN] $vn : $($r2.Out)" }
}
Write-Host "Relaunched macro on $ok / 9 Room-4 VMs."
Remove-Item -LiteralPath $tmp -Recurse -Force -EA SilentlyContinue
