$ErrorActionPreference = "Continue"
Write-Output "=== SURGICAL TEST ON VMP 18 (PC FLEKSIBEL 9 | 0 VM RESTART) ==="

# 1. Check if PID 3888 exists!
$p3888 = Get-Process -Id 3888 -EA SilentlyContinue
Write-Output "PID 3888 alive? $(if($p3888){"YES: $($p3888.ProcessName)"}else{"NO (DEAD!)"})"

# 2. List ALL .lck directories inside VMP 18 folder and their contents
$v18Dir = "C:\Users\FLEKSIBEL 9\Documents\Virtual Machines\VMP 18"
$v18Vmx = Join-Path $v18Dir "VMP 18.vmx"
Get-ChildItem -LiteralPath $v18Dir -Directory -Filter "*.lck" -EA SilentlyContinue | ForEach-Object {
    $dn = $_.Name
    $files = Get-ChildItem -LiteralPath $_.FullName -File -EA SilentlyContinue
    foreach ($f in $files) {
        $txt = ((Get-Content -LiteralPath $f.FullName -Raw -EA SilentlyContinue) -replace '\r?\n', ' | ').Trim()
        Write-Output "  LCK_DIR=$dn | FILE=$($f.Name) | $txt"
    }
}

# 3. Verify VMP 18 vmware-vmx.exe PID before
$beforeVmx = @(Get-Process -Name "vmware-vmx" -EA SilentlyContinue).Count
Write-Output "BEFORE vmware-vmx count = $beforeVmx"

# 4. Close the hung modal popup + vmware.exe ONLY (never vmware-vmx!)
Get-Process -Name "vmware", "vmware-tray" -EA SilentlyContinue | Stop-Process -Force -EA SilentlyContinue
Start-Sleep -Seconds 2

# 5. ONLY remove VMP 18.vmx.lck IF EVERY file inside is owned by a DEAD vmware.exe PID (NEVER touch .vmdk.lck / .vmem.lck!)
$vmxLckDir = "$v18Vmx.lck"
if (Test-Path -LiteralPath $vmxLckDir) {
    $lckFiles = @(Get-ChildItem -LiteralPath $vmxLckDir -File -EA SilentlyContinue)
    $allDeadGui = ($lckFiles.Count -gt 0)
    foreach ($lf in $lckFiles) {
        $txt = [string](Get-Content -LiteralPath $lf.FullName -Raw -EA SilentlyContinue)
        if ($txt -match '\b(\d+)-\d+\(vmware\.exe\)') {
            $ownerPid = [int]$Matches[1]
            $alive = Get-Process -Id $ownerPid -EA SilentlyContinue
            if ($alive -and $alive.ProcessName -eq 'vmware') { $allDeadGui = $false }
        } else {
            $allDeadGui = $false
        }
    }
    Write-Output "VMP 18.vmx.lck allDeadGui=$allDeadGui"
    if ($allDeadGui) {
        Remove-Item -LiteralPath $vmxLckDir -Recurse -Force -EA Stop
        Write-Output "[OK] Removed stale dead-vmware.exe lock: $vmxLckDir"
    }
}

# 6. Start fresh Admin vmware.exe and attach ONLY VMP 18.vmx!
$vmwExe = "C:\Program Files (x86)\VMware\VMware Workstation\vmware.exe"
Start-Process -FilePath $vmwExe
Start-Sleep -Seconds 5
Start-Process -FilePath $vmwExe -ArgumentList "`"$v18Vmx`""
Start-Sleep -Seconds 5

# 7. Check if any modal dialog popped up + inspect vmware.exe MainWindowTitle + vmware-vmx count!
Add-Type @"
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;
public class WinProbe {
    public delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lParam);
    [DllImport("user32.dll")] public static extern bool EnumWindows(EnumWindowsProc lpEnumFunc, IntPtr lParam);
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr hWnd);
    [DllImport("user32.dll")] public static extern int GetWindowText(IntPtr hWnd, StringBuilder sb, int maxCount);
    [DllImport("user32.dll")] public static extern int GetClassName(IntPtr hWnd, StringBuilder sb, int maxCount);
    [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint pid);
    public static List<string> ListForPid(int targetPid) {
        var res = new List<string>();
        EnumWindows((h, l) => {
            if (!IsWindowVisible(h)) return true;
            uint p; GetWindowThreadProcessId(h, out p);
            if ((int)p == targetPid) {
                var t = new StringBuilder(256); GetWindowText(h, t, 256);
                var c = new StringBuilder(128); GetClassName(h, c, 128);
                res.Add("CLS=" + c + " | TITLE=" + t);
            }
            return true;
        }, IntPtr.Zero);
        return res;
    }
}
"@
$gp = Get-Process -Name "vmware" -EA SilentlyContinue | Select-Object -First 1
if ($gp) {
    Write-Output "AFTER vmware.exe PID=$($gp.Id) Responding=$($gp.Responding) MainTitle='$($gp.MainWindowTitle)'"
    foreach ($w in [WinProbe]::ListForPid($gp.Id)) { Write-Output "  WIN: $w" }
}
$afterVmx = @(Get-Process -Name "vmware-vmx" -EA SilentlyContinue).Count
Write-Output "AFTER vmware-vmx count = $afterVmx (before=$beforeVmx)"
exit 0
