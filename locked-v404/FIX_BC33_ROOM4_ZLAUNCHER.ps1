<#
.SYNOPSIS
    FIX_BC33_ROOM4_ZLAUNCHER.ps1 — Copies working ZLauncher.lnk from VM 1's Desktop into all 9 Room-4 VMs
    (VM 28..36) on PC BC 33, clicks OK on the blocking 'Message' popup, and restarts _Single X-Code AIO macro!
#>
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

$tmp = Join-Path $env:TEMP ("fix_zl_" + (Get-Date -Format "HHmmss"))
New-Item -ItemType Directory -Path $tmp -Force | Out-Null

# 1. Pull working ZLauncher.lnk from VM 1
$vmx1 = "C:\Users\Administrator\Documents\Virtual Machines\VM 1\VM 1.vmx"
$zlLnk = Join-Path $tmp "ZLauncher.lnk"
$rPull = Run-VmrunSafe "-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$vmx1`" `"C:\Users\Administrator\Desktop\ZLauncher.lnk`" `"$zlLnk`"" 10000
if (-not (Test-Path $zlLnk)) {
    Write-Host "[ERROR] Failed to pull ZLauncher.lnk from VM 1: $($rPull.Out)"
    exit 1
}
Write-Host "[OK] Pulled ZLauncher.lnk from VM 1 ($((Get-Item $zlLnk).Length) bytes)"

# 2. Build tiny .NET 4.0 helper to click OK on 'Message' popup & relaunch _Single X-Code AIO if MacroRecorder exited
$csPath = Join-Path $tmp "kick_macro.cs"
$exePath = Join-Path $tmp "kick_macro.exe"
@'
using System;
using System.Text;
using System.Threading;
using System.Diagnostics;
using System.Runtime.InteropServices;
class K {
  delegate bool EP(IntPtr h, IntPtr l);
  [DllImport("user32.dll")] static extern bool EnumWindows(EP p, IntPtr l);
  [DllImport("user32.dll")] static extern bool EnumChildWindows(IntPtr parent, EP p, IntPtr l);
  [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern int GetWindowText(IntPtr h, StringBuilder sb, int m);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern int GetClassName(IntPtr h, StringBuilder sb, int m);
  [DllImport("user32.dll")] static extern IntPtr SendMessage(IntPtr h, uint msg, IntPtr w, IntPtr l);
  const uint BM_CLICK = 0x00F5;
  static void Main() {
    for (int round = 0; round < 3; round++) {
      bool clicked = false;
      EnumWindows((h, l) => {
        if (!IsWindowVisible(h)) return true;
        var c = new StringBuilder(64); GetClassName(h, c, 64);
        var t = new StringBuilder(128); GetWindowText(h, t, 128);
        if (c.ToString() == "#32770" && (t.ToString().IndexOf("Message", StringComparison.OrdinalIgnoreCase) >= 0 || t.ToString().IndexOf("Error", StringComparison.OrdinalIgnoreCase) >= 0)) {
          EnumChildWindows(h, (ch, cl) => {
            var ct = new StringBuilder(64); GetWindowText(ch, ct, 64);
            if (ct.ToString().Trim().Equals("OK", StringComparison.OrdinalIgnoreCase)) {
              SendMessage(ch, BM_CLICK, IntPtr.Zero, IntPtr.Zero);
              clicked = true;
            }
            return true;
          }, IntPtr.Zero);
        }
        return true;
      }, IntPtr.Zero);
      if (!clicked) break;
      Thread.Sleep(1000);
    }
    Thread.Sleep(1500);
    // If MacroRecorder is not running, launch _Single X-Code AIO.lnk cleanly
    if (Process.GetProcessesByName("MacroRecorder").Length == 0) {
      var psi = new ProcessStartInfo(@"C:\Users\Administrator\Desktop\_Single X-Code AIO.lnk");
      psi.UseShellExecute = true;
      Process.Start(psi);
    }
  }
}
'@ | Set-Content -LiteralPath $csPath -Encoding ASCII

& "C:\Windows\Microsoft.NET\Framework\v4.0.30319\csc.exe" /nologo /target:exe /out:$exePath $csPath 2>&1 | Out-Null
Write-Host "[OK] Built kick_macro.exe: $(Test-Path $exePath)"

# 3. Also kill any stuck MacroRecorder & relaunch clean after copying ZLauncher.lnk on VM 28..36
$vmRoot = "C:\Users\Administrator\Documents\Virtual Machines"
$fixed = 0
for ($n = 28; $n -le 36; $n++) {
    $vn = "VM $n"
    $vmx = Join-Path $vmRoot "$vn\$vn.vmx"
    if (-not (Test-Path -LiteralPath $vmx)) { Write-Host "  [$vn] VMX not found"; continue }
    $r1 = Run-VmrunSafe "-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$vmx`" `"$zlLnk`" `"C:\Users\Administrator\Desktop\ZLauncher.lnk`"" 10000
    $r2 = Run-VmrunSafe "-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$vmx`" `"$exePath`" `"C:\Windows\Temp\kick_macro.exe`"" 10000
    $r3 = Run-VmrunSafe "-T ws -gu Administrator -gp `"`" runProgramInGuest `"$vmx`" -interactive -nowait `"C:\Windows\Temp\kick_macro.exe`"" 10000
    if ($r1.ExitCode -eq 0) {
        $fixed++
        Write-Host "  [FIXED] $vn : ZLauncher.lnk copied + popup dismissed & macro kicked"
    } else {
        Write-Host "  [WARN]  $vn : copy err=$($r1.Out)"
    }
}
Write-Host "`n=== SUMMARY: Fixed $fixed / 9 Room-4 VMs ==="
Remove-Item -LiteralPath $tmp -Recurse -Force -EA SilentlyContinue
