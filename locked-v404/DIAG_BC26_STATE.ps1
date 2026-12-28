<#
.SYNOPSIS
    DIAG_BC26_STATE.ps1 — 100% Read-Only deep diagnostic untuk investigasi PC BC 26:
    HostSheetBridge, Open VM ("malah buka folder 1"), koneksi dashboard/Hub/GAS,
    jendela terbuka, inventory.vmls, logs (bridge.log, open_vm_v8_test.log, watchdog.log),
    Scheduled Tasks, Startup, Desktop shortcuts, dan profil user lain.
    0% perubahan file, 0% restart VM/Host.
#>
$ErrorActionPreference = "Continue"

function Log([string]$m) { [Console]::WriteLine($m) }

if (-not ("DiagWinApi26" -as [type])) {
    Add-Type -TypeDefinition @"
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text;
public static class DiagWinApi26 {
    [DllImport("kernel32.dll")] public static extern ulong GetTickCount64();
    private delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lParam);
    [DllImport("user32.dll")] private static extern bool EnumWindows(EnumWindowsProc lpEnumFunc, IntPtr lParam);
    [DllImport("user32.dll")] private static extern bool IsWindowVisible(IntPtr hWnd);
    [DllImport("user32.dll")] private static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint pid);
    [DllImport("user32.dll", CharSet = CharSet.Auto)] private static extern int GetWindowText(IntPtr hWnd, StringBuilder sb, int max);
    [DllImport("user32.dll", CharSet = CharSet.Auto)] private static extern int GetClassName(IntPtr hWnd, StringBuilder sb, int max);
    [DllImport("user32.dll")] private static extern bool GetWindowRect(IntPtr hWnd, out RECT r);
    [StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left; public int Top; public int Right; public int Bottom; }

    public static List<string> ListVisibleWindows() {
        var res = new List<string>();
        EnumWindows(delegate(IntPtr h, IntPtr lp) {
            if (!IsWindowVisible(h)) return true;
            RECT r; GetWindowRect(h, out r);
            int w = r.Right - r.Left, ht = r.Bottom - r.Top;
            if (w < 50 || ht < 25) return true;
            uint pid; GetWindowThreadProcessId(h, out pid);
            var st = new StringBuilder(256); GetWindowText(h, st, 256);
            var sc = new StringBuilder(128); GetClassName(h, sc, 128);
            string title = st.ToString().Trim();
            string cls = sc.ToString().Trim();
            if (string.IsNullOrEmpty(title) && cls != "CabinetWClass" && cls != "VMUIFrame") return true;
            string pname = "?";
            try { using (var p = Process.GetProcessById((int)pid)) { pname = p.ProcessName; } } catch {}
            res.Add(string.Format("HWND=0x{0:X} PID={1} PROC={2} CLS={3} RECT=({4},{5},{6}x{7}) TITLE='{8}'",
                h.ToInt64(), pid, pname, cls, r.Left, r.Top, w, ht, title));
            return true;
        }, IntPtr.Zero);
        return res;
    }
}
"@
}

$docsDir = [Environment]::GetFolderPath("MyDocuments")
$deskDir = [Environment]::GetFolderPath("Desktop")
$appData = [Environment]::GetFolderPath("ApplicationData")
$botDir  = Join-Path $docsDir "VMwareBot"
$hostDir = Join-Path $botDir "Host"
$uptimeSec = [int][Math]::Floor(([DiagWinApi26]::GetTickCount64()) / 1000.0)
$curSess = try { (Get-Process -Id $PID).SessionId } catch { -1 }
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)

Log "=== DIAG_BC26_STATE @ $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') ==="
Log "HOST=$env:COMPUTERNAME | USER=$(whoami) | SESS=$curSess | ADMIN=$isAdmin | UPTIME=${uptimeSec}s"
Log "USERPROFILE=$env:USERPROFILE | DOCS=$docsDir | DESK=$deskDir | APPDATA=$appData"

Log "`n--- [1] C:\Users PROFILES & OTHER VMWAREBOT FOLDERS ---"
foreach ($u in @(Get-ChildItem "C:\Users" -Directory -EA SilentlyContinue)) {
    $hasBot = Test-Path -LiteralPath (Join-Path $u.FullName "Documents\VMwareBot")
    $hasInv = Test-Path -LiteralPath (Join-Path $u.FullName "AppData\Roaming\VMware\inventory.vmls")
    Log ("  USERDIR: {0} | VMwareBot={1} | inventory.vmls={2}" -f $u.FullName, $hasBot, $hasInv)
}

Log "`n--- [2] KEY PROCESSES (PID, SESS, START, CMDLINE) ---"
$targetProcs = "HostSheetBridge.exe","VMwareWatchdog.exe","vmware.exe","vmware-vmx.exe","powershell.exe","cmd.exe","explorer.exe","MacroRecorder.exe"
foreach ($p in @(Get-CimInstance Win32_Process -EA SilentlyContinue | Where-Object { $targetProcs -contains $_.Name } | Sort-Object Name, ProcessId)) {
    $sess = try { (Get-Process -Id $p.ProcessId -EA SilentlyContinue).SessionId } catch { -1 }
    $st = try { $p.CreationDate.ToString("yyyy-MM-dd HH:mm:ss") } catch { "?" }
    $cl = [string]$p.CommandLine
    if ($cl.Length -gt 220) { $cl = $cl.Substring(0, 220) + "..." }
    Log ("  {0,-20} PID={1,-6} SESS={2} START={3} CMD={4}" -f $p.Name, $p.ProcessId, $sess, $st, $cl)
}

Log "`n--- [3] VISIBLE WINDOWS ---"
try {
    foreach ($w in [DiagWinApi26]::ListVisibleWindows()) { Log "  $w" }
} catch { Log "  ERR: $_" }

Log "`n--- [4] DESKTOP FILES & SHORTCUTS ---"
foreach ($f in @(Get-ChildItem -LiteralPath $deskDir -Force -EA SilentlyContinue | Sort-Object @{Expression='PSIsContainer';Descending=$true}, Name)) {
    $t = if ($f.PSIsContainer) { "<DIR>" } else { "$($f.Length) B" }
    Log ("  {0,-12} {1}  {2}" -f $t, $f.LastWriteTime.ToString("yyyy-MM-dd HH:mm"), $f.Name)
    if ($f.Extension -eq ".lnk") {
        try {
            $sh = New-Object -ComObject WScript.Shell
            $sc = $sh.CreateShortcut($f.FullName)
            Log ("      -> LNK Target='{0}' Args='{1}' WorkDir='{2}'" -f $sc.TargetPath, $sc.Arguments, $sc.WorkingDirectory)
        } catch {}
    } elseif ($f.Extension -in @(".bat", ".cmd") -and $f.Length -le 4096) {
        $txt = (Get-Content -LiteralPath $f.FullName -EA SilentlyContinue | Select-Object -First 15) -join " | "
        Log "      -> BAT: $txt"
    }
}

Log "`n--- [5] HOST DIR FILES & HASHES ---"
if (Test-Path -LiteralPath $hostDir) {
    foreach ($f in @(Get-ChildItem -LiteralPath $hostDir -Force -EA SilentlyContinue | Sort-Object LastWriteTime -Descending)) {
        $t = if ($f.PSIsContainer) { "<DIR>" } else { "$($f.Length) B" }
        $extra = ""
        if (-not $f.PSIsContainer -and $f.Name -in @("HostSheetBridge.exe","OPEN_VM_V85.ps1","PB_UPDATE_OPEN_V31.ps1","stage2_open_vm_v83_731b80e.ps1")) {
            try { $extra = " SHA=" + (Get-FileHash -LiteralPath $f.FullName -Algorithm SHA256).Hash.Substring(0, 16) } catch {}
        }
        Log ("  {0,-12} {1}  {2}{3}" -f $t, $f.LastWriteTime.ToString("yyyy-MM-dd HH:mm:ss"), $f.Name, $extra)
    }
}

Log "`n--- [6] Host\config.ini (MASKED) & folder_layout.json ---"
$cfgPath = Join-Path $hostDir "config.ini"
if (Test-Path -LiteralPath $cfgPath) {
    foreach ($ln in (Get-Content -LiteralPath $cfgPath -EA SilentlyContinue)) {
        if ($ln -match '(?i)secret|token|password') { Log "  $($ln.Split('=')[0])=***" } else { Log "  $ln" }
    }
} else { Log "  config.ini NOT FOUND" }
$flPath = Join-Path $hostDir "folder_layout.json"
if (Test-Path -LiteralPath $flPath) {
    Log "  folder_layout.json: $(Get-Content -LiteralPath $flPath -Raw -EA SilentlyContinue)"
} else { Log "  folder_layout.json: NOT FOUND" }

Log "`n--- [7] VMWARE INVENTORY.VMLS (FOLDERS & COUNTS) ---"
$invPath = Join-Path $appData "VMware\inventory.vmls"
if (Test-Path -LiteralPath $invPath) {
    $entries = @{}
    foreach ($raw in [System.IO.File]::ReadAllLines($invPath, [System.Text.Encoding]::Default)) {
        if ($raw -match '^(vmlist\d+)\.([A-Za-z0-9_]+)\s*=\s*"(.*)"\s*$') {
            $id = $Matches[1]; $k = $Matches[2]; $v = $Matches[3]
            if (-not $entries.ContainsKey($id)) { $entries[$id] = @{} }
            $entries[$id][$k] = $v
        }
    }
    $folders = @{}
    foreach ($id in ($entries.Keys | Sort-Object)) {
        $p = $entries[$id]
        $cfg = [string]$p["config"]; $typ = [string]$p["Type"]; $iid = [string]$p["ItemID"]; $disp = [string]$p["DisplayName"]; $pid2 = [string]$p["ParentID"]; $uuid = [string]$p["UUID"]
        $isF = ($typ -eq "2") -or ($cfg -match '^folder') -or ($uuid -match '^folder:') -or ([string]::IsNullOrEmpty($cfg))
        if ($isF) {
            $folders[$iid] = $disp
            Log ("  FOLDER: {0} | ItemID='{1}' | ParentID='{2}' | DisplayName='{3}' | Type='{4}' | config='{5}'" -f $id, $iid, $pid2, $disp, $typ, $cfg)
        }
    }
    $byParent = @{}
    $missingFiles = 0
    foreach ($id in ($entries.Keys | Sort-Object)) {
        $p = $entries[$id]
        $cfg = [string]$p["config"]; $pid2 = [string]$p["ParentID"]; $disp = [string]$p["DisplayName"]
        if ($cfg -notmatch '\.vmx$') { continue }
        $ex = Test-Path -LiteralPath $cfg
        if (-not $ex) { $missingFiles++ }
        $fName = if ($pid2 -and $folders.ContainsKey($pid2)) { $folders[$pid2] } else { "<ROOT/My Computer> (ParentID=$pid2)" }
        if (-not $byParent.ContainsKey($fName)) { $byParent[$fName] = New-Object 'System.Collections.Generic.List[string]' }
        $byParent[$fName].Add("$disp" + $(if (-not $ex) { "[MISSING]" } else { "" }))
    }
    foreach ($fn in ($byParent.Keys | Sort-Object)) {
        $arr = $byParent[$fn].ToArray()
        Log ("  GROUP '{0}' ({1} VMs): {2}" -f $fn, $arr.Count, (($arr | Select-Object -First 30) -join ", "))
    }
    Log "  TOTAL MISSING .vmx IN INVENTORY: $missingFiles"
} else { Log "  inventory.vmls NOT FOUND at $invPath" }

Log "`n--- [8] VMWARE PREFERENCES.INI (SESSION/SIDEBAR/TABS) ---"
$prefPath = Join-Path $appData "VMware\preferences.ini"
if (Test-Path -LiteralPath $prefPath) {
    foreach ($ln in ([System.IO.File]::ReadAllLines($prefPath, [System.Text.Encoding]::Default) | Where-Object { $_ -match '(?i)pref\.(ws\.session|openedObj|autoFit|vmplayer|tray)' } | Select-Object -First 60)) {
        Log "  $ln"
    }
}

Log "`n--- [9] SCHEDULED TASKS & STARTUP ---"
foreach ($t in @(Get-ScheduledTask -EA SilentlyContinue | Where-Object { $_.TaskName -match '(?i)PB|VMware|Host|Open|Boot|Watchdog' })) {
    $inf = try { Get-ScheduledTaskInfo -TaskName $t.TaskName -TaskPath $t.TaskPath -EA SilentlyContinue } catch { $null }
    $act = ($t.Actions | ForEach-Object { "$($_.Execute) $($_.Arguments)" }) -join " ; "
    Log ("  TASK: {0} | State={1} | User={2} | Logon={3} | RunLvl={4} | LastRun={5} | LastRes={6}" -f $t.TaskName, $t.State, $t.Principal.UserId, $t.Principal.LogonType, $t.Principal.RunLevel, $(if($inf){$inf.LastRunTime}else{"?"}), $(if($inf){$inf.LastTaskResult}else{"?"}))
    Log ("        ACT: $act")
}
foreach ($sd in @("$appData\Microsoft\Windows\Start Menu\Programs\Startup", "C:\ProgramData\Microsoft\Windows\Start Menu\Programs\Startup")) {
    if (Test-Path -LiteralPath $sd) {
        $items = @(Get-ChildItem -LiteralPath $sd -Force -EA SilentlyContinue | Where-Object { $_.Name -ne "desktop.ini" })
        Log "  STARTUP [$sd]: $($items.Count) items"
        foreach ($it in $items) { Log "    - $($it.Name)" }
    }
}

Log "`n--- [10] CHECK ANY FOLDER NAMED '1' OR SHORTCUTS IN DOCUMENTS/VMWAREBOT ---"
foreach ($chk in @("C:\1", (Join-Path $docsDir "1"), (Join-Path $deskDir "1"), (Join-Path $docsDir "Virtual Machines\1"))) {
    if (Test-Path -LiteralPath $chk) { Log "  EXISTS: $chk" }
}
Log "  Virtual Machines top-level dirs (first 15):"
foreach ($d in @(Get-ChildItem -LiteralPath (Join-Path $docsDir "Virtual Machines") -Directory -EA SilentlyContinue | Select-Object -First 15)) {
    Log "    - $($d.Name)"
}

Log "`n--- [11] open_vm_v8_test.log (FULL, max 160 lines) ---"
$ovLog = Join-Path $hostDir "open_vm_v8_test.log"
if (Test-Path -LiteralPath $ovLog) {
    Log ("  LastWriteTime=" + (Get-Item -LiteralPath $ovLog).LastWriteTime.ToString("yyyy-MM-dd HH:mm:ss") + " Size=" + (Get-Item -LiteralPath $ovLog).Length)
    foreach ($ln in (Get-Content -LiteralPath $ovLog -Tail 160 -EA SilentlyContinue)) { Log "  $ln" }
} else { Log "  NOT FOUND" }

Log "`n--- [12] pb_update_open_vm_v2.log & test_full_mt_reboot.log ---"
foreach ($lf in @("pb_update_open_vm_v2.log", "test_full_mt_reboot.log")) {
    $fp = Join-Path $hostDir $lf
    if (Test-Path -LiteralPath $fp) {
        Log "  [$lf] LastWrite=$((Get-Item -LiteralPath $fp).LastWriteTime.ToString('yyyy-MM-dd HH:mm:ss')):"
        foreach ($ln in (Get-Content -LiteralPath $fp -Tail 40 -EA SilentlyContinue)) { Log "    $ln" }
    }
}

Log "`n--- [13] bridge.log (LAST 100 LINES) ---"
$brLog = Join-Path $hostDir "bridge.log"
if (Test-Path -LiteralPath $brLog) {
    Log ("  LastWriteTime=" + (Get-Item -LiteralPath $brLog).LastWriteTime.ToString("yyyy-MM-dd HH:mm:ss") + " Size=" + (Get-Item -LiteralPath $brLog).Length)
    foreach ($ln in (Get-Content -LiteralPath $brLog -Tail 100 -EA SilentlyContinue)) { Log "  $ln" }
} else { Log "  NOT FOUND" }

Log "`n--- [14] Watchdog\watchdog.log (LAST 30 LINES) ---"
$wdLog = Join-Path $botDir "Watchdog\watchdog.log"
if (Test-Path -LiteralPath $wdLog) {
    foreach ($ln in (Get-Content -LiteralPath $wdLog -Tail 30 -EA SilentlyContinue)) { Log "  $ln" }
}

Log "`n--- [15] VMRUN LIST & CONNECTIVITY ---"
$vmrun = "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe"
if (-not (Test-Path -LiteralPath $vmrun)) { $vmrun = "C:\Program Files\VMware\VMware Workstation\vmrun.exe" }
if (Test-Path -LiteralPath $vmrun) {
    Log ("  vmrun list: " + ((& $vmrun -T ws list 2>&1) -join " | "))
}
try {
    $hr = Invoke-RestMethod -Uri "https://pb.kasirdygi.xyz/api/health" -TimeoutSec 8
    Log ("  HUB /api/health: ok=$($hr.ok) agents=$($hr.agents) uptime=$($hr.uptimeSec)")
} catch { Log "  HUB /api/health ERR: $_" }

Log "`n=== DIAG_BC26_STATE END ==="
exit 0
