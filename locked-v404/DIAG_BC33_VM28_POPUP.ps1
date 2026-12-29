$ErrorActionPreference = "Continue"
$vmrun = "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe"
$vmxProcs = @(Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe'" -EA SilentlyContinue)
$byName = @{}
foreach ($p in $vmxProcs) {
    if ($p.CommandLine -match '"([^"]+\.vmx)"') {
        $vf = $matches[1]; $byName[[System.IO.Path]::GetFileNameWithoutExtension($vf)] = $vf
    }
}
$vmx28 = $byName["VM 28"]
$vmx1  = $byName["VM 1"]
Write-Host "VM 28 path = $vmx28"
Write-Host "VM 1  path = $vmx1"

$tmp = Join-Path $env:TEMP ("vm28_diff_" + (Get-Date -Format "HHmmss"))
New-Item -ItemType Directory -Path $tmp -Force | Out-Null

# Small C# window text dumper (compiles with built-in Win7 .NET csc.exe or we compile on host as .NET 4.0 x86 exe and copy to guest!)
$csPath = Join-Path $tmp "wtxt.cs"
$exePath = Join-Path $tmp "wtxt.exe"
@'
using System;
using System.Text;
using System.IO;
using System.Runtime.InteropServices;
class P {
  delegate bool EP(IntPtr h, IntPtr l);
  [DllImport("user32.dll")] static extern bool EnumWindows(EP p, IntPtr l);
  [DllImport("user32.dll")] static extern bool EnumChildWindows(IntPtr parent, EP p, IntPtr l);
  [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern int GetWindowText(IntPtr h, StringBuilder sb, int m);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern int GetClassName(IntPtr h, StringBuilder sb, int m);
  static void Main(string[] a) {
    var sb = new StringBuilder();
    EnumWindows((h, l) => {
      if (!IsWindowVisible(h)) return true;
      var t = new StringBuilder(256); GetWindowText(h, t, 256);
      var c = new StringBuilder(128); GetClassName(h, c, 128);
      string ts = t.ToString().Trim(), cs = c.ToString().Trim();
      if (ts.Length > 0 || cs == "#32770") {
        sb.AppendLine("WIN [" + cs + "] '" + ts + "'");
        EnumChildWindows(h, (ch, cl) => {
          var ct = new StringBuilder(512); GetWindowText(ch, ct, 512);
          string cts = ct.ToString().Trim();
          if (cts.Length > 0) sb.AppendLine("  CHILD: " + cts.Replace("\r"," ").Replace("\n"," "));
          return true;
        }, IntPtr.Zero);
      }
      return true;
    }, IntPtr.Zero);
    File.WriteAllText(@"C:\Windows\Temp\_wtxt.txt", sb.ToString());
  }
}
'@ | Set-Content -LiteralPath $csPath -Encoding ASCII

$csc = "C:\Windows\Microsoft.NET\Framework\v4.0.30319\csc.exe"
& $csc /nologo /target:exe /out:$exePath $csPath 2>&1 | Out-Null
Write-Host "Built wtxt.exe: $(Test-Path $exePath)"

$bat = Join-Path $tmp "chk.bat"
$batLines = @(
    '@echo off',
    'set O=C:\Windows\Temp\_vdiff.txt',
    'echo === DESKTOP === > %O%',
    'dir /b "C:\Users\Administrator\Desktop" >> %O%',
    'echo === STARTUP === >> %O%',
    'dir /b "C:\Users\Administrator\AppData\Roaming\Microsoft\Windows\Start Menu\Programs\Startup" >> %O%',
    'echo === C:\Ssc === >> %O%',
    'dir /b "C:\Ssc" >> %O%',
    'echo === PROCS === >> %O%',
    'tasklist /FO CSV /NH >> %O%',
    'echo === SHARED FOLDERS === >> %O%',
    'net use >> %O%',
    'if exist Z:\ (echo Z_OK >> %O%) else (echo Z_MISSING >> %O%)',
    'if exist "Z:\C\Zepetto\PointBlank ID\PointBlank.exe" (echo PB_Z_OK >> %O%) else (echo PB_Z_MISSING >> %O%)',
    'if exist "C:\Windows\Temp\wtxt.exe" C:\Windows\Temp\wtxt.exe',
    'echo === VISIBLE WINDOWS === >> %O%',
    'if exist C:\Windows\Temp\_wtxt.txt type C:\Windows\Temp\_wtxt.txt >> %O%',
    'echo === END === >> %O%'
)
[IO.File]::WriteAllLines($bat, $batLines, [System.Text.Encoding]::ASCII)

foreach ($pair in @(@("VM 28", $vmx28), @("VM 1", $vmx1))) {
    $vn = $pair[0]; $vf = $pair[1]
    Write-Host "`n================ $vn ================"
    if (Test-Path $exePath) {
        & $vmrun -T ws -gu Administrator -gp "" copyFileFromHostToGuest "$vf" "$exePath" "C:\Windows\Temp\wtxt.exe" 2>&1 | Out-Null
    }
    $r1 = (& $vmrun -T ws -gu Administrator -gp "" copyFileFromHostToGuest "$vf" "$bat" "C:\Windows\Temp\_chk.bat" 2>&1) -join " "
    # Run interactive so wtxt.exe sees Session 1 desktop windows!
    $r2 = (& $vmrun -T ws -gu Administrator -gp "" runProgramInGuest "$vf" -interactive "C:\Windows\System32\cmd.exe" /c "C:\Windows\Temp\_chk.bat" 2>&1) -join " "
    Start-Sleep -Seconds 2
    $out = Join-Path $tmp "$($vn -replace ' ','_')_diff.txt"
    $r3 = (& $vmrun -T ws -gu Administrator -gp "" copyFileFromGuestToHost "$vf" "C:\Windows\Temp\_vdiff.txt" "$out" 2>&1) -join " "
    if (Test-Path $out) {
        Get-Content $out | Where-Object { $_ -notmatch 'svchost|csrss|lsass|services|smss|wininit|winlogon|System|Idle|conhost|dwm|taskhost|spoolsv|lsm|dllhost|WmiPrvSE|Search' } | ForEach-Object { Write-Host "  $_" }
    } else {
        Write-Host "  ERR r1=$r1 | r2=$r2 | r3=$r3"
    }
}
Remove-Item -LiteralPath $tmp -Recurse -Force -EA SilentlyContinue
