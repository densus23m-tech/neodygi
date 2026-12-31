param(
    [string]$LauncherPath = "",
    [string]$Folders = "",
    [int]$MaxFolders = 0,
    [int]$TargetVm = 0,
    [int]$DelaySec = 4,
    [int]$RoomDelaySec = 18,
    [int]$MaxRetry = 6,
    [int]$RetryWaitSec = 15,
    [int]$StuckTimeoutSec = 120,
    [int]$MaxPatchMinutes = 35,
    [int]$MtRetryIntervalMin = 10,
    [int]$MaxMtWaitHours = 6,
    [switch]$NoMtWaitLoop,
    [switch]$DryRun,
    [switch]$UpdatePbOnly,
    [switch]$SkipPbUpdate,
    [switch]$ForceOpenVm,
    [switch]$FixViewOnly,
    [switch]$NoPrompt,
    [ValidateSet("OWNER", "MT_PB", "AUTO_REBOOT")]
    [string]$TriggerReason = "OWNER",
    [int]$MaxRebootUptimeSec = 120,
    [int]$InitialUptimeSec = -1,
    [switch]$ElevatedChild,
    [string]$LogMirrorFile = ""
)

$ErrorActionPreference = "Stop"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$V83_COMMIT = "3e42f066ffa451abce9efc73cc2fab89d1385626"
$V83_URL    = "https://raw.githubusercontent.com/densus23m-tech/neodygi/$V83_COMMIT/locked-v404/TEST_OPEN_VM_V8.ps1"

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)

# === FIX v3.3 ANTI-UIPI: Auto-elevate senyap saat HostSheetBridge jalan Medium Integrity (Admin=TIDAK) ===
# ZLauncher.exe berjalan High Integrity (Admin), sehingga proses Medium Integrity diblokir Windows UIPI
# saat membaca UIA maupun mengklik tombol UPDATE! Jika UAC Never-Notify (ConsentPromptBehaviorAdmin=0),
# elevate otomatis tanpa popup UAC sambil tetap mengalirkan log live ke Dashboard!
if (-not $isAdmin -and -not $ElevatedChild -and -not $DryRun -and -not $FixViewOnly -and -not $SkipPbUpdate) {
    $canSilentElevate = $false
    try {
        $uacReg = Get-ItemProperty "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System" -EA SilentlyContinue
        if ($uacReg -and ([int]$uacReg.ConsentPromptBehaviorAdmin -eq 0 -or [int]$uacReg.EnableLUA -eq 0)) {
            $canSilentElevate = $true
        }
    } catch {}

    if ($canSilentElevate -and $PSCommandPath -and (Test-Path -LiteralPath $PSCommandPath)) {
        $elevLog = Join-Path ([System.IO.Path]::GetFullPath($env:TEMP)) ("pb_upd_elev_" + [guid]::NewGuid().ToString("N").Substring(0, 8) + ".log")
        try { [System.IO.File]::WriteAllText($elevLog, "", [System.Text.Encoding]::UTF8) } catch {}
        Write-Host "[AUTO-ELEVATE v3.3] Host non-Admin + UAC Never-Notify -> menaikkan PB Updater ke Admin agar UIA & klik tombol UPDATE 100% tembus UIPI!" -ForegroundColor Cyan

        $argList = New-Object 'System.Collections.Generic.List[string]'
        $argList.Add("-NoProfile")
        $argList.Add("-NonInteractive")
        $argList.Add("-ExecutionPolicy")
        $argList.Add("Bypass")
        $argList.Add("-File")
        $argList.Add("`"$PSCommandPath`"")
        foreach ($kv in $PSBoundParameters.GetEnumerator()) {
            $k = $kv.Key; $v = $kv.Value
            if ($k -in @("ElevatedChild", "LogMirrorFile")) { continue }
            if ($v -is [switch]) {
                if ($v.IsPresent) { $argList.Add("-$k") }
            } elseif ($v -is [string]) {
                if (-not [string]::IsNullOrEmpty($v)) {
                    $esc = $v.Replace('"', '\"')
                    $argList.Add("-$k")
                    $argList.Add("`"$esc`"")
                }
            } else {
                $argList.Add("-$k")
                $argList.Add([string]$v)
            }
        }
        $argList.Add("-ElevatedChild")
        $argList.Add("-LogMirrorFile")
        $argList.Add("`"$elevLog`"")

        try {
            $ep = Start-Process -FilePath "powershell.exe" -ArgumentList ($argList -join " ") -Verb RunAs -WindowStyle Hidden -PassThru
            $readPos = [int64]0
            while (-not $ep.HasExited) {
                Start-Sleep -Milliseconds 600
                if (Test-Path -LiteralPath $elevLog) {
                    try {
                        $fs = New-Object System.IO.FileStream($elevLog, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
                        try {
                            if ($fs.Length -gt $readPos) {
                                $fs.Seek($readPos, [System.IO.SeekOrigin]::Begin) | Out-Null
                                $sr = New-Object System.IO.StreamReader($fs, [System.Text.Encoding]::UTF8)
                                $chunk = $sr.ReadToEnd()
                                $readPos = $fs.Position
                                $sr.Close()
                                if ($chunk) { [Console]::Write($chunk) }
                            }
                        } finally { $fs.Close() }
                    } catch {}
                }
            }
            Start-Sleep -Milliseconds 300
            if (Test-Path -LiteralPath $elevLog) {
                try {
                    $fs = New-Object System.IO.FileStream($elevLog, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
                    try {
                        if ($fs.Length -gt $readPos) {
                            $fs.Seek($readPos, [System.IO.SeekOrigin]::Begin) | Out-Null
                            $sr = New-Object System.IO.StreamReader($fs, [System.Text.Encoding]::UTF8)
                            $chunk = $sr.ReadToEnd()
                            $sr.Close()
                            if ($chunk) { [Console]::Write($chunk) }
                        }
                    } finally { $fs.Close() }
                } catch {}
                try { Remove-Item -LiteralPath $elevLog -Force -EA SilentlyContinue } catch {}
            }
            exit ([int]$ep.ExitCode)
        } catch {
            Write-Host "[AUTO-ELEVATE WARN] Gagal elevate ($($_.Exception.Message)) -> lanjut mode biasa..." -ForegroundColor Yellow
        }
    }
}

if (-not [string]::IsNullOrWhiteSpace($LogMirrorFile)) {
    $env:PB_ELEV_LOG_MIRROR = $LogMirrorFile
}

if (-not ("PbUptimeNative" -as [type])) {
    Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
public static class PbUptimeNative {
    [DllImport("kernel32.dll")]
    public static extern ulong GetTickCount64();
}
"@
}
$currentUptimeSec   = [int][Math]::Floor(([PbUptimeNative]::GetTickCount64()) / 1000.0)
$effectiveUptimeSec = if ($InitialUptimeSec -ge 0) { $InitialUptimeSec } else { $currentUptimeSec }

Write-Host "============================================================================" -ForegroundColor Cyan
Write-Host "  BOT PASCA-RESTART / MT PB v3.3: Z-LAUNCHER v2.3 (AUTO-ADMIN + 3-LAPIS KLIK) -> OPEN VM v9.0" -ForegroundColor Cyan
Write-Host "  - Trigger : $TriggerReason | CPU Up Time: ${effectiveUptimeSec}s (batas reboot: < ${MaxRebootUptimeSec}s / 2 mnt)" -ForegroundColor Yellow
Write-Host "  - Tahap 1 : Wajib cek Z-Launcher PB 1x (Anti-Stuck ${StuckTimeoutSec}s kill & ulang)" -ForegroundColor Green
Write-Host "              Jika server masih MT -> tahan buka VM + cek ulang tiap ${MtRetryIntervalMin} mnt!" -ForegroundColor Green
Write-Host "  - Tahap 2 : Open VM v8.5 (Pre-Open All Tabs -> Small Thumb -> BG nogui)" -ForegroundColor Green
Write-Host "  - Admin   : $(if ($isAdmin) { 'YA' } else { 'TIDAK (disarankan Run as Administrator!)' })" -ForegroundColor $(if ($isAdmin) { "Cyan" } else { "Yellow" })
Write-Host "============================================================================" -ForegroundColor Cyan
Write-Host ""

# Guard keras Aturan 3 Kondisi: AUTO_REBOOT wajib CPU Up Time < 2 menit (120 detik) SEBELUM buka Z-Launcher maupun VM!
if (-not $FixViewOnly -and -not $DryRun -and -not $UpdatePbOnly) {
    if ($TriggerReason -eq "AUTO_REBOOT" -and $effectiveUptimeSec -ge $MaxRebootUptimeSec) {
        Write-Host "[STOP AMAN - ATURAN OPEN SEMUA VM v3.1] Trigger=AUTO_REBOOT ditolak!" -ForegroundColor Red
        Write-Host "  CPU Up Time = ${effectiveUptimeSec} detik (>= ${MaxRebootUptimeSec} detik / 2 menit) -> 0 Z-Launcher dibuka, 0 VM dinyalakan!" -ForegroundColor Yellow
        exit 0
    }
}

# Guard config.ini: jika PC ini diset MANUAL (AutoBootManual=true atau FolderAktif=MANUAL), langsung STOP AMAN!
$cfgFile = Join-Path ([Environment]::GetFolderPath("MyDocuments")) "VMwareBot\Host\config.ini"
if (Test-Path $cfgFile) {
    $cfgLines = Get-Content $cfgFile -ErrorAction SilentlyContinue
    foreach ($cl in $cfgLines) {
        $ct = $cl.Trim()
        if ($ct -match '^(?i)(AutoBootManual\s*=\s*true|FolderAktif\s*=\s*MANUAL|AutoBootTargetVm\s*=\s*0)\s*$') {
            Write-Host "[STOP AMAN - MODE MANUAL] Terdeteksi '$ct' di config.ini -> 0 Z-Launcher dibuka, 0 VM dinyalakan!" -ForegroundColor Yellow
            exit 0
        }
        if ([string]::IsNullOrWhiteSpace($Folders) -and $ct -match '^(?i)AutoBootFolders\s*=\s*(.+)$') {
            $Folders = $Matches[1].Trim()
        }
    }
}

# Unduh Open VM v9.4 (commit pinned) atau pakai cache lokal jika offline sesaat
$hostCacheDir = Join-Path ([Environment]::GetFolderPath("MyDocuments")) "VMwareBot\Host"
$v83Local = Join-Path $env:TEMP "TEST_OPEN_VM_V8_$($V83_COMMIT.Substring(0,7)).ps1"
$v83HostCache = Join-Path $hostCacheDir "stage2_open_vm_v83_$($V83_COMMIT.Substring(0,7)).ps1"
$v85LocalMain = Join-Path $hostCacheDir "OPEN_VM_V85.ps1"
if (-not $UpdatePbOnly) {
    $gotV83 = $false
    try {
        Invoke-WebRequest -Uri $V83_URL -OutFile $v83Local -UseBasicParsing -TimeoutSec 60 -ErrorAction Stop
        $gotV83 = $true
        try {
            if (Test-Path -LiteralPath $hostCacheDir) {
                Copy-Item -LiteralPath $v83Local -Destination $v83HostCache -Force -ErrorAction SilentlyContinue
                Copy-Item -LiteralPath $v83Local -Destination $v85LocalMain -Force -ErrorAction SilentlyContinue
            }
        } catch {}
    } catch {
        if (Test-Path -LiteralPath $v83HostCache) {
            Copy-Item -LiteralPath $v83HostCache -Destination $v83Local -Force
            $gotV83 = $true
            Write-Host "[INFO] Memakai cache lokal Open VM v9.4: $v83HostCache" -ForegroundColor Yellow
        } elseif (Test-Path -LiteralPath $v85LocalMain) {
            Copy-Item -LiteralPath $v85LocalMain -Destination $v83Local -Force
            $gotV83 = $true
            Write-Host "[INFO] Memakai skrip lokal Open VM v9.4: $v85LocalMain" -ForegroundColor Yellow
        } else {
            Write-Host "[ERROR] Gagal mengunduh TEST_OPEN_VM_V8.ps1: $($_.Exception.Message)" -ForegroundColor Red
            exit 1
        }
    }
}

# Jika -FixViewOnly -> langsung rapikan tampilan + pindah tab folder v8.3 tanpa sentuh PB Launcher
if ($FixViewOnly) {
    Write-Host "[MODE -FixViewOnly] Skip PB Launcher, langsung rapikan Tab Folder + Small Thumbnails + Resize v8.3..." -ForegroundColor Cyan
    $fvArgs = @{ FixViewOnly = $true }
    if (-not [string]::IsNullOrWhiteSpace($Folders)) { $fvArgs["Folders"] = $Folders }
    if ($MaxFolders -gt 0) { $fvArgs["MaxFolders"] = $MaxFolders }
    & $v83Local @fvArgs
    exit $LASTEXITCODE
}

$wpfDir = "C:\Windows\Microsoft.NET\Framework64\v4.0.30319\WPF"
if (-not (Test-Path "$wpfDir\UIAutomationClient.dll")) {
    $wpfDir = "C:\Windows\Microsoft.NET\Framework\v4.0.30319\WPF"
}
$uiaClient = Join-Path $wpfDir "UIAutomationClient.dll"
$uiaTypes  = Join-Path $wpfDir "UIAutomationTypes.dll"

# Engine C# v2 untuk Auto-Update PB Launcher:
# - ZLauncher.exe (WPF): BACA ZLauncher.log (GameUpdate.Node_ReadyToPlay.OnEnter) + WPF UIA Text/Button/Progress + GetProcessIoCounters!
#   TIDAK PERNAH mengandalkan warna biru background sebagai sinyal selesai!
# - Legacy PBLauncher.exe: UPDATER_STATE_PATCH_END + GetProcessIoCounters idle + ujung kanan bar (x=0.73)!
$csPbUpdater = @'
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using System.Windows;
using System.Windows.Automation;

public static class PbLauncherAutoUpdaterV2
{
    [DllImport("user32.dll")] private static extern bool SetProcessDPIAware();
    [DllImport("user32.dll")] private static extern bool GetWindowRect(IntPtr hWnd, out RECT lpRect);
    [DllImport("user32.dll")] private static extern bool SetForegroundWindow(IntPtr hWnd);
    [DllImport("user32.dll")] private static extern bool BringWindowToTop(IntPtr hWnd);
    [DllImport("user32.dll")] private static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] private static extern void SwitchToThisWindow(IntPtr hWnd, bool fAltTab);
    [DllImport("user32.dll")] private static extern bool SetWindowPos(IntPtr hWnd, IntPtr hWndInsertAfter, int X, int Y, int cx, int cy, uint uFlags);
    [DllImport("user32.dll")] private static extern bool AttachThreadInput(uint idAttach, uint idAttachTo, bool fAttach);
    [DllImport("kernel32.dll")] private static extern uint GetCurrentThreadId();
    [DllImport("user32.dll")] private static extern void keybd_event(byte bVk, byte bScan, uint dwFlags, UIntPtr dwExtraInfo);
    [DllImport("user32.dll")] private static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
    [DllImport("user32.dll")] private static extern bool IsIconic(IntPtr hWnd);
    [DllImport("user32.dll")] private static extern bool IsWindowVisible(IntPtr hWnd);
    [DllImport("user32.dll")] private static extern bool SetCursorPos(int X, int Y);
    [DllImport("user32.dll")] private static extern void mouse_event(uint dwFlags, uint dx, uint dy, uint dwData, UIntPtr dwExtraInfo);
    [DllImport("user32.dll")] private static extern bool PostMessage(IntPtr hWnd, uint Msg, IntPtr wParam, IntPtr lParam);
    [DllImport("user32.dll")] private static extern int GetClassName(IntPtr hWnd, StringBuilder lpClassName, int nMaxCount);
    [DllImport("user32.dll")] private static extern int GetWindowText(IntPtr hWnd, StringBuilder lpString, int nMaxCount);
    [DllImport("user32.dll")] private static extern int GetDlgCtrlID(IntPtr hwndCtl);
    [DllImport("user32.dll")] private static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint lpdwProcessId);
    private delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lParam);
    [DllImport("user32.dll")] private static extern bool EnumWindows(EnumWindowsProc lpEnumFunc, IntPtr lParam);
    [DllImport("user32.dll")] private static extern bool EnumChildWindows(IntPtr hWndParent, EnumWindowsProc lpEnumFunc, IntPtr lParam);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool GetProcessIoCounters(IntPtr hProcess, out IO_COUNTERS lpIoCounters);

    [StructLayout(LayoutKind.Sequential)]
    public struct RECT { public int Left, Top, Right, Bottom; }

    [StructLayout(LayoutKind.Sequential)]
    private struct IO_COUNTERS
    {
        public ulong ReadOperationCount;
        public ulong WriteOperationCount;
        public ulong OtherOperationCount;
        public ulong ReadTransferCount;
        public ulong WriteTransferCount;
        public ulong OtherTransferCount;
    }

    private class UiaSnapshot
    {
        public string StatusSummary = "";
        public bool IsReadyToPlay = false;
        public bool NeedsUpdate = false;
        public bool IsBusyPatching = false;
        public bool HasSelfUpdatePrompt = false;
        public bool HasErrorOrMt = false;
        public string ErrorText = "";
        public AutomationElement UpdateButton = null;
        public AutomationElement OkButton = null;
        public double ProgressPct = -1.0;
    }

    private static string _logPath = "";
    private static string _mirrorLogPath = "";

    private static void Log(string msg, ConsoleColor color)
    {
        string line = "[" + DateTime.Now.ToString("HH:mm:ss") + "] " + msg;
        try
        {
            Console.ForegroundColor = color;
            Console.WriteLine(line);
            Console.ResetColor();
        }
        catch { Console.WriteLine(line); }
        try
        {
            if (!string.IsNullOrEmpty(_logPath))
                File.AppendAllText(_logPath, line + Environment.NewLine, Encoding.UTF8);
        }
        catch { }
        try
        {
            if (!string.IsNullOrEmpty(_mirrorLogPath))
                File.AppendAllText(_mirrorLogPath, line + Environment.NewLine, Encoding.UTF8);
        }
        catch { }
    }

    private static void ClickPoint(int x, int y)
    {
        SetCursorPos(x, y);
        Thread.Sleep(110);
        mouse_event(0x0002, 0, 0, 0, UIntPtr.Zero);
        Thread.Sleep(75);
        mouse_event(0x0004, 0, 0, 0, UIntPtr.Zero);
        Thread.Sleep(100);
    }

    public static string ResolveLauncherPath(string overridePath)
    {
        if (!string.IsNullOrWhiteSpace(overridePath) && File.Exists(overridePath))
            return overridePath.Trim();

        List<string> candidates = new List<string>();
        try
        {
            string cfgPath = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments), @"VMwareBot\Host\config.ini");
            if (File.Exists(cfgPath))
            {
                foreach (string raw in File.ReadAllLines(cfgPath, Encoding.UTF8))
                {
                    string t = raw.Trim();
                    if (t.StartsWith("PbLauncherPath=", StringComparison.OrdinalIgnoreCase))
                    {
                        string val = t.Substring("PbLauncherPath=".Length).Trim();
                        if (!string.IsNullOrEmpty(val)) candidates.Add(val);
                    }
                }
            }
        }
        catch { }

        string[] drives = new string[] { "C:", "D:", "E:" };
        string[] rels = new string[]
        {
            @"Zepetto\Z-Launcher(ID)\ZLauncher.exe",
            @"Zepetto\PointBlank\PBLauncher.exe",
            @"Zepetto\PointBlank\ZLauncher.exe",
            @"Program Files (x86)\Zepetto\Z-Launcher(ID)\ZLauncher.exe",
            @"Program Files\Zepetto\Z-Launcher(ID)\ZLauncher.exe",
            @"PointBlank\PBLauncher.exe",
            @"PointBlank\ZLauncher.exe"
        };
        foreach (string drv in drives)
            foreach (string rel in rels)
                candidates.Add(drv + "\\" + rel);

        foreach (string c in candidates)
        {
            try { if (!string.IsNullOrEmpty(c) && File.Exists(c)) return c; }
            catch { }
        }

        // Cek shortcut Desktop ("Point Blank ID.lnk", dll)
        try
        {
            string[] desks = new string[]
            {
                Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory),
                Environment.GetFolderPath(Environment.SpecialFolder.CommonDesktopDirectory)
            };
            Type shellType = Type.GetTypeFromProgID("WScript.Shell");
            if (shellType != null)
            {
                object shell = Activator.CreateInstance(shellType);
                foreach (string d in desks)
                {
                    if (string.IsNullOrEmpty(d) || !Directory.Exists(d)) continue;
                    foreach (string lnk in Directory.GetFiles(d, "*.lnk"))
                    {
                        string fn = Path.GetFileNameWithoutExtension(lnk);
                        if (fn.IndexOf("Point Blank", StringComparison.OrdinalIgnoreCase) < 0 &&
                            fn.IndexOf("PointBlank", StringComparison.OrdinalIgnoreCase) < 0 &&
                            fn.IndexOf("ZLauncher", StringComparison.OrdinalIgnoreCase) < 0 &&
                            fn.IndexOf("PBLauncher", StringComparison.OrdinalIgnoreCase) < 0)
                            continue;
                        try
                        {
                            object sc = shellType.InvokeMember("CreateShortcut", System.Reflection.BindingFlags.InvokeMethod, null, shell, new object[] { lnk });
                            string target = sc.GetType().InvokeMember("TargetPath", System.Reflection.BindingFlags.GetProperty, null, sc, null) as string;
                            if (!string.IsNullOrEmpty(target) && File.Exists(target) && target.EndsWith(".exe", StringComparison.OrdinalIgnoreCase))
                                return target;
                        }
                        catch { }
                    }
                }
            }
        }
        catch { }

        return "";
    }

    public static string ResolvePbGameDir(string launcherExe)
    {
        try
        {
            string dir = Path.GetDirectoryName(launcherExe);
            if (!string.IsNullOrEmpty(dir) && dir.IndexOf("PointBlank", StringComparison.OrdinalIgnoreCase) >= 0)
                return dir;
            string parent = !string.IsNullOrEmpty(dir) ? Path.GetDirectoryName(dir) : "";
            if (!string.IsNullOrEmpty(parent))
            {
                string siblingPb = Path.Combine(parent, "PointBlank");
                if (Directory.Exists(siblingPb)) return siblingPb;
            }
            if (Directory.Exists(@"C:\Zepetto\PointBlank")) return @"C:\Zepetto\PointBlank";
            if (Directory.Exists(@"D:\Zepetto\PointBlank")) return @"D:\Zepetto\PointBlank";
            if (Directory.Exists(@"E:\Zepetto\PointBlank")) return @"E:\Zepetto\PointBlank";
            return dir ?? "";
        }
        catch { return ""; }
    }

    private static bool IsLauncherProcName(string n)
    {
        if (string.IsNullOrEmpty(n)) return false;
        return n.IndexOf("ZLauncher", StringComparison.OrdinalIgnoreCase) >= 0 ||
               n.IndexOf("Z-Launcher", StringComparison.OrdinalIgnoreCase) >= 0 ||
               n.IndexOf("PBLauncher", StringComparison.OrdinalIgnoreCase) >= 0 ||
               n.IndexOf("ZSelfUpdater", StringComparison.OrdinalIgnoreCase) >= 0 ||
               n.IndexOf("Z-Uploader", StringComparison.OrdinalIgnoreCase) >= 0 ||
               n.IndexOf("ZUploader", StringComparison.OrdinalIgnoreCase) >= 0;
    }

    private static bool IsSelfUpdaterRunning()
    {
        try { return Process.GetProcessesByName("ZSelfUpdater").Length > 0; }
        catch { return false; }
    }

    private static ulong GetLauncherTotalIoBytes()
    {
        ulong total = 0;
        try
        {
            foreach (Process p in Process.GetProcesses())
            {
                try
                {
                    if (!IsLauncherProcName(p.ProcessName)) continue;
                    IO_COUNTERS io;
                    if (GetProcessIoCounters(p.Handle, out io))
                        total += io.ReadTransferCount + io.WriteTransferCount;
                }
                catch { }
                finally { try { p.Dispose(); } catch { } }
            }
        }
        catch { }
        return total;
    }

    private static void CloseAndKillLauncherProcesses()
    {
        try
        {
            foreach (Process p in Process.GetProcesses())
            {
                try
                {
                    if (IsLauncherProcName(p.ProcessName))
                    {
                        try { p.Kill(); p.WaitForExit(3000); } catch { }
                    }
                }
                catch { }
                finally { try { p.Dispose(); } catch { } }
            }
        }
        catch { }
    }

    private static bool KillAccidentalPointBlankOnHost()
    {
        bool killed = false;
        try
        {
            foreach (Process p in Process.GetProcessesByName("PointBlank"))
            {
                try { p.Kill(); p.WaitForExit(3000); killed = true; } catch { }
                finally { try { p.Dispose(); } catch { } }
            }
        }
        catch { }
        return killed;
    }

    private static bool IsAnyPbLauncherRunning()
    {
        try
        {
            foreach (Process p in Process.GetProcesses())
            {
                try { if (IsLauncherProcName(p.ProcessName)) return true; }
                catch { }
                finally { try { p.Dispose(); } catch { } }
            }
        }
        catch { }
        return false;
    }

    private static List<IntPtr> FindAllLauncherWindows(out IntPtr mainHwnd, out RECT mainRect)
    {
        List<IntPtr> wins = new List<IntPtr>();
        mainHwnd = IntPtr.Zero;
        mainRect = new RECT();
        int bestArea = 0;

        HashSet<uint> pids = new HashSet<uint>();
        try
        {
            foreach (Process p in Process.GetProcesses())
            {
                try { if (IsLauncherProcName(p.ProcessName)) pids.Add((uint)p.Id); }
                catch { }
                finally { try { p.Dispose(); } catch { } }
            }
        }
        catch { }
        if (pids.Count == 0) return wins;

        IntPtr bestH = IntPtr.Zero;
        RECT bestR = new RECT();
        EnumWindows(delegate(IntPtr hWnd, IntPtr lp)
        {
            if (!IsWindowVisible(hWnd)) return true;
            uint pid; GetWindowThreadProcessId(hWnd, out pid);
            if (!pids.Contains(pid)) return true;
            RECT r;
            if (!GetWindowRect(hWnd, out r)) return true;
            int w = r.Right - r.Left, h = r.Bottom - r.Top;
            if (w < 120 || h < 80) return true;
            wins.Add(hWnd);
            int area = w * h;
            if (w >= 450 && h >= 280 && area > bestArea)
            {
                bestArea = area;
                bestH = hWnd;
                bestR = r;
            }
            return true;
        }, IntPtr.Zero);

        mainHwnd = bestH;
        mainRect = bestR;
        return wins;
    }

    private static UiaSnapshot InspectZLauncherUia(List<IntPtr> launcherWindows)
    {
        UiaSnapshot snap = new UiaSnapshot();
        List<string> interestingTexts = new List<string>();

        foreach (IntPtr hwnd in launcherWindows)
        {
            try
            {
                AutomationElement root = AutomationElement.FromHandle(hwnd);
                if (root == null) continue;

                // 1) Baca semua teks WPF
                AutomationElementCollection texts = root.FindAll(TreeScope.Descendants,
                    new PropertyCondition(AutomationElement.ControlTypeProperty, ControlType.Text));
                foreach (AutomationElement te in texts)
                {
                    string s = (te.Current.Name ?? "").Trim();
                    if (string.IsNullOrEmpty(s)) continue;
                    string low = s.ToLowerInvariant();

                    if (low.Contains("siap untuk memainkan game") || low.Contains("ready to play"))
                    {
                        snap.IsReadyToPlay = true;
                        interestingTexts.Add(s);
                    }
                    else if (low.Contains("tekan tombol update") || low.Contains("harus melakukan update") || low.Contains("need to update"))
                    {
                        snap.NeedsUpdate = true;
                        interestingTexts.Add(s);
                    }
                    else if (low.Contains("mengunduh") || low.Contains("mengekstrak") || low.Contains("menghapus file") ||
                             low.Contains("mengecek") || low.Contains("mengupdate") || low.Contains("menunggu untuk mengekstrak") ||
                             low.Contains("harap tunggu") || low.Contains("memulai ulang untuk update") ||
                             low.Contains("sedang menginstal") || low.Contains("menerapkan patch") ||
                             low.Contains("total :") || low.Contains("downloading") || low.Contains("extracting") || low.Contains("checking"))
                    {
                        snap.IsBusyPatching = true;
                        interestingTexts.Add(s);
                    }
                    else if (low.Contains("update terbaru z-launcher telah tersedia"))
                    {
                        snap.HasSelfUpdatePrompt = true;
                        interestingTexts.Add(s);
                    }
                    else if (low.Contains("gagal memulai pengunduhan") || low.Contains("gagal mengunduh") ||
                             low.Contains("gagal menerima data") || low.Contains("tidak dapat tersambung") ||
                             low.Contains("sedang dalam perawatan") || low.Contains("sedang maintenance") ||
                             low.Contains("pengunduhan terhenti") || low.Contains("terjadi error"))
                    {
                        snap.HasErrorOrMt = true;
                        snap.ErrorText = s;
                        interestingTexts.Add(s);
                    }
                }

                // 2) Baca tombol WPF ("UPDATE", "OK") — cek Name tombol DAN child TextBlock di dalam Button (khas WPF StackPanel!)
                AutomationElementCollection btns = root.FindAll(TreeScope.Descendants,
                    new PropertyCondition(AutomationElement.ControlTypeProperty, ControlType.Button));
                foreach (AutomationElement bt in btns)
                {
                    string bn = (bt.Current.Name ?? "").Replace("&", "").Trim();
                    if (string.IsNullOrEmpty(bn))
                    {
                        try
                        {
                            AutomationElement childTxt = bt.FindFirst(TreeScope.Descendants,
                                new PropertyCondition(AutomationElement.ControlTypeProperty, ControlType.Text));
                            if (childTxt != null) bn = (childTxt.Current.Name ?? "").Replace("&", "").Trim();
                        }
                        catch { }
                    }
                    if (string.IsNullOrEmpty(bn)) continue;
                    if (bn.Equals("UPDATE", StringComparison.OrdinalIgnoreCase) && bt.Current.IsEnabled)
                    {
                        snap.NeedsUpdate = true;
                        snap.UpdateButton = bt;
                    }
                    else if ((bn.Equals("OK", StringComparison.OrdinalIgnoreCase) || bn.Equals("Ok", StringComparison.OrdinalIgnoreCase)) && bt.Current.IsEnabled)
                    {
                        snap.OkButton = bt;
                    }
                }

                // 3) Baca ProgressBar WPF jika ada
                AutomationElementCollection pbs = root.FindAll(TreeScope.Descendants,
                    new PropertyCondition(AutomationElement.ControlTypeProperty, ControlType.ProgressBar));
                foreach (AutomationElement pb in pbs)
                {
                    object rvpObj;
                    if (pb.TryGetCurrentPattern(RangeValuePattern.Pattern, out rvpObj))
                    {
                        try
                        {
                            RangeValuePattern rvp = (RangeValuePattern)rvpObj;
                            if (rvp.Current.Maximum > 0)
                            {
                                double pct = (rvp.Current.Value / rvp.Current.Maximum) * 100.0;
                                if (pct >= 0 && pct <= 100.5) snap.ProgressPct = pct;
                            }
                        }
                        catch { }
                    }
                }
            }
            catch { }
        }

        if (interestingTexts.Count > 0)
            snap.StatusSummary = string.Join(" | ", interestingTexts.ToArray());

        // FIX v2.2 (live-verified!): Z-Launcher membiarkan teks file terakhir di Bar 1 (mis. "MENGECEK FILE :SHADER\DEFAULTSHGL")
        // tertinggal meskipun header utama sudah "SIAP UNTUK MEMAINKAN GAME. TEKAN TOMBOL START UNTUK BERMAIN."!
        // Jadi jika header sudah ReadyToPlay & bukan NeedsUpdate, teks sisa Bar 1 TIDAK BOLEH memblokir selesai!
        if (snap.IsReadyToPlay && !snap.NeedsUpdate)
            snap.IsBusyPatching = false;

        return snap;
    }

    private static bool InvokeOrClickUiaButton(AutomationElement btn, IntPtr ownerHwnd)
    {
        if (btn == null) return false;
        try
        {
            if (ownerHwnd != IntPtr.Zero)
            {
                if (IsIconic(ownerHwnd)) ShowWindow(ownerHwnd, 9);
                BringWindowToTop(ownerHwnd);
                SetForegroundWindow(ownerHwnd);
                Thread.Sleep(200);
            }
            object invObj;
            if (btn.TryGetCurrentPattern(InvokePattern.Pattern, out invObj))
            {
                ((InvokePattern)invObj).Invoke();
                return true;
            }
            Rect br = btn.Current.BoundingRectangle;
            if (!br.IsEmpty && br.Width > 8 && br.Height > 8)
            {
                ClickPoint((int)(br.Left + br.Width / 2), (int)(br.Top + br.Height / 2));
                return true;
            }
        }
        catch { }
        return false;
    }

    private static string DetectAndDismissWin32Popup(out bool isMtOrError)
    {
        isMtOrError = false;
        HashSet<uint> launcherPids = new HashSet<uint>();
        try
        {
            foreach (Process p in Process.GetProcesses())
            {
                try { if (IsLauncherProcName(p.ProcessName)) launcherPids.Add((uint)p.Id); }
                catch { }
                finally { try { p.Dispose(); } catch { } }
            }
        }
        catch { }

        string found = "";
        bool errFlag = false;
        EnumWindows(delegate(IntPtr hWnd, IntPtr lParam)
        {
            if (!IsWindowVisible(hWnd)) return true;
            StringBuilder cls = new StringBuilder(64); GetClassName(hWnd, cls, 64);
            if (!cls.ToString().Equals("#32770", StringComparison.OrdinalIgnoreCase)) return true;

            uint pid = 0; GetWindowThreadProcessId(hWnd, out pid);
            StringBuilder title = new StringBuilder(256); GetWindowText(hWnd, title, 256);
            string t = title.ToString().Trim();

            bool owned = launcherPids.Contains(pid);
            bool looksLike = t.IndexOf("ZLauncher", StringComparison.OrdinalIgnoreCase) >= 0 ||
                             t.IndexOf("Z-Launcher", StringComparison.OrdinalIgnoreCase) >= 0 ||
                             t.IndexOf("PBLauncher", StringComparison.OrdinalIgnoreCase) >= 0 ||
                             t.IndexOf("Point Blank", StringComparison.OrdinalIgnoreCase) >= 0;
            if (!owned && !looksLike) return true;

            StringBuilder body = new StringBuilder();
            IntPtr okBtn = IntPtr.Zero;
            EnumChildWindows(hWnd, delegate(IntPtr ch, IntPtr lp2)
            {
                StringBuilder cCls = new StringBuilder(64); GetClassName(ch, cCls, 64);
                StringBuilder cTxt = new StringBuilder(512); GetWindowText(ch, cTxt, 512);
                string s = cTxt.ToString().Trim();
                if (s.Length > 0) body.Append(s).Append(" ");
                if (cCls.ToString().Equals("Button", StringComparison.OrdinalIgnoreCase))
                {
                    int cid = GetDlgCtrlID(ch);
                    string clean = s.Replace("&", "").Trim();
                    if (cid == 1 || clean.Equals("OK", StringComparison.OrdinalIgnoreCase) || clean.Equals("Yes", StringComparison.OrdinalIgnoreCase))
                        okBtn = ch;
                }
                return true;
            }, IntPtr.Zero);

            string full = "[" + t + "] " + body.ToString().Trim();
            string low = full.ToLowerInvariant();
            if (low.Contains("gagal") || low.Contains("fail") || low.Contains("error") ||
                low.Contains("maintenance") || low.Contains("perbaikan") || low.Contains("perawatan") ||
                low.Contains("disconnect") || low.Contains("timeout") || low.Contains("cannot"))
                errFlag = true;

            found = full;
            if (okBtn != IntPtr.Zero) PostMessage(hWnd, 0x0111, (IntPtr)1, okBtn);
            else PostMessage(hWnd, 0x0010, IntPtr.Zero, IntPtr.Zero);
            return false;
        }, IntPtr.Zero);

        isMtOrError = errFlag;
        return found;
    }

    private static bool ForceFocusWindow(IntPtr hwnd)
    {
        if (hwnd == IntPtr.Zero) return false;
        try
        {
            if (IsIconic(hwnd)) ShowWindow(hwnd, 9);
            else ShowWindow(hwnd, 5);
            // Lepaskan ForegroundLock Windows lewat ALT tap + AttachThreadInput + TOPMOST bounce
            keybd_event(0x12, 0, 0, UIntPtr.Zero);
            keybd_event(0x12, 0, 0x0002, UIntPtr.Zero);

            IntPtr fg = GetForegroundWindow();
            uint fgTid = 0, curTid = GetCurrentThreadId(), tgtTid = 0;
            uint dummyPid;
            if (fg != IntPtr.Zero) fgTid = GetWindowThreadProcessId(fg, out dummyPid);
            tgtTid = GetWindowThreadProcessId(hwnd, out dummyPid);

            if (fgTid != 0 && fgTid != curTid) AttachThreadInput(curTid, fgTid, true);
            if (tgtTid != 0 && tgtTid != curTid) AttachThreadInput(curTid, tgtTid, true);

            SetWindowPos(hwnd, new IntPtr(-1), 0, 0, 0, 0, 0x0001 | 0x0002 | 0x0040); // HWND_TOPMOST
            BringWindowToTop(hwnd);
            SwitchToThisWindow(hwnd, true);
            SetForegroundWindow(hwnd);
            Thread.Sleep(160);
            SetWindowPos(hwnd, new IntPtr(-2), 0, 0, 0, 0, 0x0001 | 0x0002 | 0x0040); // HWND_NOTOPMOST

            if (tgtTid != 0 && tgtTid != curTid) AttachThreadInput(curTid, tgtTid, false);
            if (fgTid != 0 && fgTid != curTid) AttachThreadInput(curTid, fgTid, false);
            Thread.Sleep(120);
            return GetForegroundWindow() == hwnd;
        }
        catch { return false; }
    }

    private static bool ClickFallbackUpdateCoord(IntPtr hwnd, int retryNum, out string clickDiag)
    {
        clickDiag = "";
        try
        {
            if (hwnd == IntPtr.Zero) { clickDiag = "hwnd=0"; return false; }
            bool fgOk = ForceFocusWindow(hwnd);

            RECT r;
            if (!GetWindowRect(hwnd, out r)) { clickDiag = "rect_fail"; return false; }
            int w = r.Right - r.Left, h = r.Bottom - r.Top;
            if (w < 450 || h < 250) { clickDiag = "small_win"; return false; }

            // Live-verified Z-Launcher(ID) 1024x586: tombol UPDATE di kanan bawah (X=0.81..0.97, Y=0.82..0.94)
            double rx = (retryNum % 3 == 1) ? 0.89 : ((retryNum % 3 == 2) ? 0.88 : 0.90);
            double ry = (retryNum % 3 == 1) ? 0.88 : ((retryNum % 3 == 2) ? 0.90 : 0.86);
            int relX = (int)(w * rx);
            int relY = (int)(h * ry);
            int absX = r.Left + relX;
            int absY = r.Top + relY;

            // 1) Klik hardware mouse (setelah window dinaikkan TOPMOST -> NOTOPMOST)
            ClickPoint(absX, absY);
            SetCursorPos(r.Left + (int)(w * 0.50), r.Top + 18);

            // 2) Cadangan PostMessage WM_LBUTTONDOWN/UP jika desktop terkunci / foreground tidak berpindah
            if (!fgOk)
            {
                IntPtr lParam = (IntPtr)((relY << 16) | (relX & 0xFFFF));
                PostMessage(hwnd, 0x0201, (IntPtr)1, lParam);
                Thread.Sleep(60);
                PostMessage(hwnd, 0x0202, IntPtr.Zero, lParam);
            }

            clickDiag = string.Format("xy=({0},{1}) rel=({2:0.00},{3:0.00}) fg={4}", absX, absY, rx, ry, fgOk ? "YA" : "POSTMSG");
            return true;
        }
        catch (Exception ex) { clickDiag = ex.Message; return false; }
    }

    private static string ReadSessionLog(string path, ref long offset, DateTime launchUtc, bool resetOnTruncate)
    {
        if (string.IsNullOrEmpty(path) || !File.Exists(path)) return "";
        try
        {
            FileInfo fi = new FileInfo(path);
            if (fi.LastWriteTimeUtc < launchUtc.AddSeconds(-2)) return "";
            using (FileStream fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite))
            {
                if (resetOnTruncate && fs.Length < offset) offset = 0;
                if (fs.Length <= offset) return "";
                fs.Seek(offset, SeekOrigin.Begin);
                using (StreamReader sr = new StreamReader(fs, Encoding.Default))
                {
                    string txt = sr.ReadToEnd();
                    offset = fs.Position;
                    return txt;
                }
            }
        }
        catch { return ""; }
    }

    public static bool RunAutoUpdate(string launcherExe, string pbGameDir, int maxRetry, int retryWaitSec, int stuckTimeoutSec, int maxPatchMinutes)
    {
        try { SetProcessDPIAware(); } catch { }
        if (maxRetry < 1) maxRetry = 1;
        if (retryWaitSec < 5) retryWaitSec = 5;
        if (stuckTimeoutSec < 30) stuckTimeoutSec = 30;
        if (maxPatchMinutes < 5) maxPatchMinutes = 5;

        string hostDir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments), @"VMwareBot\Host");
        Directory.CreateDirectory(hostDir);
        _logPath = Path.Combine(hostDir, "pb_update_open_vm_v2.log");
        _mirrorLogPath = Environment.GetEnvironmentVariable("PB_ELEV_LOG_MIRROR") ?? "";
        try { File.WriteAllText(_logPath, "=== PB LAUNCHER UPDATE v2.3 STARTED " + DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss") + " ===" + Environment.NewLine, Encoding.UTF8); } catch { }

        string launcherDir = Path.GetDirectoryName(launcherExe);
        bool isZLauncher = Path.GetFileName(launcherExe).IndexOf("ZLauncher", StringComparison.OrdinalIgnoreCase) >= 0;
        string zLogPath  = Path.Combine(launcherDir, "ZLauncher.log");
        string pbLogPath = Path.Combine(pbGameDir, "PBLauncher.log");

        Log(string.Format("[ENGINE] Mode={0} | Log={1}", isZLauncher ? "Z-Launcher WPF (Exact State + UIA + I/O)" : "Legacy PBLauncher", isZLauncher ? zLogPath : pbLogPath), ConsoleColor.Cyan);

        for (int attempt = 1; attempt <= maxRetry; attempt++)
        {
            Log(string.Format("[PB-UPDATE] Percobaan {0}/{1}: Membuka {2}...", attempt, maxRetry, launcherExe), ConsoleColor.Cyan);
            CloseAndKillLauncherProcesses();
            Thread.Sleep(1200);

            // ZLauncher.exe membuat ulang ZLauncher.log dari 0 tiap dibuka ("Log file created."), sedangkan PBLauncher.log bersifat append
            long zLogOff  = 0;
            long pbLogOff = 0;
            try { if (File.Exists(zLogPath))  zLogOff  = new FileInfo(zLogPath).Length;  } catch { }
            try { if (File.Exists(pbLogPath)) pbLogOff = new FileInfo(pbLogPath).Length; } catch { }
            DateTime launchUtc = DateTime.UtcNow;

            try
            {
                ProcessStartInfo psi = new ProcessStartInfo(launcherExe);
                psi.WorkingDirectory = launcherDir;
                psi.UseShellExecute = true;
                Process.Start(psi);
            }
            catch (Exception ex)
            {
                Log("[ERROR] Gagal membuka PB Launcher (" + ex.Message + "). Buka PowerShell Run as Administrator!", ConsoleColor.Red);
                return false;
            }

            DateTime windowFirstSeenUtc = DateTime.MinValue;
            DateTime clickedAtUtc = DateTime.MinValue;
            DateTime lastStatusPrintUtc = DateTime.MinValue;
            DateTime lastProgressMoveUtc = DateTime.UtcNow;
            string lastProgressSig = "";
            ulong prevIoBytes = 0;

            StringBuilder sessionZLog = new StringBuilder();
            StringBuilder sessionPbLog = new StringBuilder();
            bool zLogRecreated = false;
            bool sawZCheckingUpdate = false;
            bool sawZReadyToUpdate = false;
            bool sawZReadyToPlay = false;
            bool sawZUpToDateMsg = false;
            bool sawPatchActivity = false;
            int updateClickCount = 0;
            bool failedMtOrError = false;
            bool stuckDetected = false;
            bool needSelfUpdatePass = false;
            bool patchReady = false;
            int quietReadyStreak = 0;
            int uiaReadyOnlyStreak = 0;
            int goneStreak = 0;

            while ((DateTime.UtcNow - launchUtc).TotalMinutes < maxPatchMinutes)
            {
                Thread.Sleep(3000);
                double elapsedSec = (DateTime.UtcNow - launchUtc).TotalSeconds;

                // Safety guard: jika PointBlank.exe sempat terbuka di Host -> tombol SUDAH START (patch 100% siap!)
                if (KillAccidentalPointBlankOnHost())
                {
                    Log("  [OK] PointBlank.exe sempat terbuka di Host (= tombol sudah START / PB 100% siap) -> ditutup bersih!", ConsoleColor.Green);
                    patchReady = true;
                    break;
                }

                // Cek ZSelfUpdater.exe (jangan pernah dianggap selesai jika sedang self-update!)
                bool selfUpdating = IsSelfUpdaterRunning();
                if (selfUpdating)
                {
                    Log("  [SELF-UPDATE] ZSelfUpdater.exe sedang mengupdate Z-Launcher... menunggu selesai...", ConsoleColor.Cyan);
                    needSelfUpdatePass = true;
                    quietReadyStreak = 0;
                    continue;
                }

                // Cek Win32 popup (#32770)
                bool isWin32Err;
                string win32Pop = DetectAndDismissWin32Popup(out isWin32Err);
                if (!string.IsNullOrEmpty(win32Pop))
                {
                    Log("  [POPUP WIN32] " + win32Pop, isWin32Err ? ConsoleColor.Red : ConsoleColor.Yellow);
                    if (isWin32Err) { failedMtOrError = true; break; }
                }

                // Baca delta ZLauncher.log (ZLauncher membuat ulang file dari byte 0 saat start!)
                if (isZLauncher && File.Exists(zLogPath))
                {
                    try
                    {
                        FileInfo zfi = new FileInfo(zLogPath);
                        if (!zLogRecreated && zfi.LastWriteTimeUtc >= launchUtc.AddSeconds(-1))
                        {
                            // ZLauncher.exe selalu membuat ulang ZLauncher.log dari byte 0 ("Log file created.") saat dibuka
                            zLogOff = 0;
                            zLogRecreated = true;
                        }
                    }
                    catch { }
                    string zd = ReadSessionLog(zLogPath, ref zLogOff, launchUtc, true);
                    if (!string.IsNullOrEmpty(zd))
                    {
                        lastProgressMoveUtc = DateTime.UtcNow;
                        sessionZLog.AppendLine(zd);
                        foreach (string rawLn in zd.Split(new char[] { '\r', '\n' }, StringSplitOptions.RemoveEmptyEntries))
                        {
                            string ln = rawLn.Trim();
                            if (ln.IndexOf("GameUpdate.Node_CheckingUpdate.OnEnter", StringComparison.OrdinalIgnoreCase) >= 0)
                                sawZCheckingUpdate = true;
                            if (ln.IndexOf("GameUpdate.Node_ReadyToUpdate.OnEnter", StringComparison.OrdinalIgnoreCase) >= 0 ||
                                ln.IndexOf("Invalid server filelist version", StringComparison.OrdinalIgnoreCase) >= 0)
                                sawZReadyToUpdate = true;
                            if (ln.IndexOf("GameUpdate.Node_ReadyToPlay.OnEnter", StringComparison.OrdinalIgnoreCase) >= 0)
                            {
                                sawZReadyToPlay = true;
                                sawZReadyToUpdate = false;
                            }
                            if (ln.IndexOf("Every file is up to date", StringComparison.OrdinalIgnoreCase) >= 0)
                                sawZUpToDateMsg = true;
                            if (ln.IndexOf("Node_Updating", StringComparison.OrdinalIgnoreCase) >= 0 ||
                                ln.IndexOf("Node_Download", StringComparison.OrdinalIgnoreCase) >= 0 ||
                                ln.IndexOf("Node_Extract", StringComparison.OrdinalIgnoreCase) >= 0 ||
                                ln.IndexOf("Download", StringComparison.OrdinalIgnoreCase) >= 0 ||
                                ln.IndexOf("Unzip", StringComparison.OrdinalIgnoreCase) >= 0 ||
                                ln.IndexOf("Patch", StringComparison.OrdinalIgnoreCase) >= 0)
                            {
                                sawPatchActivity = true;
                                sawZReadyToUpdate = false;
                            }

                            if (ln.IndexOf("Node_", StringComparison.OrdinalIgnoreCase) >= 0 ||
                                ln.IndexOf("CheckNewVersion", StringComparison.OrdinalIgnoreCase) >= 0 ||
                                ln.IndexOf("Gagal", StringComparison.OrdinalIgnoreCase) >= 0 ||
                                ln.IndexOf("Failed", StringComparison.OrdinalIgnoreCase) >= 0 ||
                                ln.IndexOf("SelfUpdate", StringComparison.OrdinalIgnoreCase) >= 0)
                            {
                                Log("  [ZLOG] " + (ln.Length > 130 ? ln.Substring(0, 130) : ln),
                                    ln.IndexOf("ReadyToPlay", StringComparison.OrdinalIgnoreCase) >= 0 ? ConsoleColor.Green : ConsoleColor.DarkGray);
                            }

                            if (ln.IndexOf("Gagal menerima data", StringComparison.OrdinalIgnoreCase) >= 0 ||
                                ln.IndexOf("Gagal memulai pengunduhan", StringComparison.OrdinalIgnoreCase) >= 0 ||
                                ln.IndexOf("Tidak dapat tersambung ke server update", StringComparison.OrdinalIgnoreCase) >= 0)
                            {
                                failedMtOrError = true;
                            }
                        }
                    }
                }

                // Baca delta PBLauncher.log (untuk PC legacy PBLauncher.exe)
                if (!isZLauncher)
                {
                    string pd = ReadSessionLog(pbLogPath, ref pbLogOff, launchUtc, false);
                    if (!string.IsNullOrEmpty(pd))
                    {
                        sessionPbLog.AppendLine(pd);
                        foreach (string rawLn in pd.Split(new char[] { '\r', '\n' }, StringSplitOptions.RemoveEmptyEntries))
                        {
                            string ln = rawLn.Trim();
                            if (ln.IndexOf("UPDATER_STATE", StringComparison.OrdinalIgnoreCase) >= 0)
                                Log("  [PBLOG] " + (ln.Length > 130 ? ln.Substring(0, 130) : ln), ConsoleColor.DarkGray);
                        }
                    }
                }

                if (failedMtOrError) break;

                // Ukur Disk + Network I/O aktif dari proses launcher!
                ulong ioNow = GetLauncherTotalIoBytes();
                ulong ioDeltaKb = (prevIoBytes > 0 && ioNow >= prevIoBytes) ? ((ioNow - prevIoBytes) / 1024UL) : 0UL;
                prevIoBytes = ioNow;
                bool isActiveIo = (ioDeltaKb >= 256UL);

                // Temukan window launcher & inspeksi WPF UIA!
                IntPtr zHwnd; RECT zRect;
                List<IntPtr> allWins = FindAllLauncherWindows(out zHwnd, out zRect);
                double winVisSec = 0.0;
                UiaSnapshot uia = new UiaSnapshot();

                if (allWins.Count > 0)
                {
                    goneStreak = 0;
                    if (zHwnd != IntPtr.Zero)
                    {
                        if (windowFirstSeenUtc == DateTime.MinValue)
                        {
                            windowFirstSeenUtc = DateTime.UtcNow;
                            Log(string.Format("  [WINDOW] Launcher utama tampil ({0}x{1}) setelah {2:0}s",
                                zRect.Right - zRect.Left, zRect.Bottom - zRect.Top, elapsedSec), ConsoleColor.Cyan);
                        }
                        winVisSec = (DateTime.UtcNow - windowFirstSeenUtc).TotalSeconds;
                    }

                    if (isZLauncher)
                    {
                        uia = InspectZLauncherUia(allWins);

                        // Handle popup self-update Z-Launcher ("Update terbaru Z-Launcher telah tersedia. Tekan OK...")
                        if (uia.HasSelfUpdatePrompt)
                        {
                            Log("  [SELF-UPDATE] Terdeteksi notifikasi update Z-Launcher -> klik OK!", ConsoleColor.Yellow);
                            InvokeOrClickUiaButton(uia.OkButton, allWins[0]);
                            needSelfUpdatePass = true;
                            Thread.Sleep(3000);
                            continue;
                        }

                        // Handle popup error / MT pada WPF Z-Launcher
                        if (uia.HasErrorOrMt)
                        {
                            Log("  [POPUP WPF ERROR/MT] " + uia.ErrorText, ConsoleColor.Red);
                            InvokeOrClickUiaButton(uia.OkButton, allWins[0]);
                            failedMtOrError = true;
                            break;
                        }

                        if (uia.IsBusyPatching) sawPatchActivity = true;

                        // Anti-Stuck Watchdog: catat pergerakan nyata (teks UIA berubah / Bar% berubah / IO >= 256KB/3s)
                        string curSig = (uia.StatusSummary ?? "") + "|" + Math.Round(uia.ProgressPct, 1).ToString();
                        if (curSig != lastProgressSig || isActiveIo)
                        {
                            lastProgressSig = curSig;
                            lastProgressMoveUtc = DateTime.UtcNow;
                        }
                        double stuckSec = (DateTime.UtcNow - lastProgressMoveUtc).TotalSeconds;

                        // Print live monitor tiap 6 detik (atau saat status berubah penting)
                        if ((DateTime.UtcNow - lastStatusPrintUtc).TotalSeconds >= 6.0 || sawZReadyToPlay || uia.NeedsUpdate)
                        {
                            lastStatusPrintUtc = DateTime.UtcNow;
                            string pctStr = (uia.ProgressPct >= 0) ? string.Format(" | Bar={0:0}%", uia.ProgressPct) : "";
                            string stuckStr = (stuckSec >= 15.0 && !sawZReadyToPlay && !uia.IsReadyToPlay) ? string.Format(" | Diam={0:0}/{1}s", stuckSec, stuckTimeoutSec) : "";
                            string uiTxt = string.IsNullOrEmpty(uia.StatusSummary) ? "(menunggu teks UIA)" : uia.StatusSummary;
                            if (uiTxt.Length > 95) uiTxt = uiTxt.Substring(0, 95) + "...";
                            Log(string.Format("  [LIVE {0:0}s] ZCheck={1} ZReady={2} | IO={3}KB/3s{4}{5} | UIA: {6}",
                                elapsedSec, sawZCheckingUpdate ? "YA" : "BELUM", sawZReadyToPlay ? "YA" : "BELUM", ioDeltaKb, pctStr, stuckStr, uiTxt),
                                sawZReadyToPlay ? ConsoleColor.Green : (stuckSec >= 60.0 ? ConsoleColor.Yellow : (uia.IsBusyPatching || isActiveIo ? ConsoleColor.Cyan : ConsoleColor.DarkCyan)));
                        }

                        // === GERBANG SELESAI 100% ANTI-PREMATUR UNTUK ZLAUNCHER.EXE ===
                        bool uiaBlocksDone = (!uia.IsReadyToPlay && uia.IsBusyPatching) || uia.NeedsUpdate;
                        if (sawZReadyToPlay && !uiaBlocksDone && !isActiveIo)
                        {
                            quietReadyStreak++;
                            if (quietReadyStreak >= 2)
                            {
                                patchReady = true;
                                Log("  [100% VERIFIED] ZLauncher.log = GameUpdate.Node_ReadyToPlay + I/O tenang 6 detik + UIA SIAP START -> PB 100% SELESAI UPDATE!", ConsoleColor.Green);
                                break;
                            }
                            continue;
                        }
                        else if (uia.IsReadyToPlay && !uiaBlocksDone && !isActiveIo && winVisSec >= 10.0)
                        {
                            uiaReadyOnlyStreak++;
                            if (uiaReadyOnlyStreak >= 2)
                            {
                                patchReady = true;
                                Log("  [100% VERIFIED] UIA 2x konfirmasi 'Siap untuk memainkan game' + I/O tenang -> PB 100% SELESAI UPDATE!", ConsoleColor.Green);
                                break;
                            }
                            continue;
                        }
                        else
                        {
                            quietReadyStreak = 0;
                            uiaReadyOnlyStreak = 0;
                        }

                        // === ANTI-STUCK 2 MENIT: jika tidak ada pergerakan teks/Bar%/IO selama >= stuckTimeoutSec -> KILL & BUKA ULANG! ===
                        if (!sawZReadyToPlay && !uia.IsReadyToPlay && stuckSec >= stuckTimeoutSec)
                        {
                            Log(string.Format("  [STUCK {0:0}s >= {1}s!] Z-Launcher macet tanpa pergerakan (mentok di: {2}) -> KILL ZLauncher & buka ulang otomatis!",
                                stuckSec, stuckTimeoutSec, string.IsNullOrEmpty(uia.StatusSummary) ? "kosong" : uia.StatusSummary), ConsoleColor.Red);
                            stuckDetected = true;
                            break;
                        }

                        // === KLIK TOMBOL UPDATE (3-LAPIS: UIA INVOKE -> FOREGROUND CLICK -> POSTMESSAGE) ===
                        // Jika ZLauncher.log jelas melapor Node_ReadyToUpdate ATAU UIA melihat tombol UPDATE -> LANGSUNG KLIK!
                        if (zHwnd != IntPtr.Zero && !sawZReadyToPlay && !uia.IsReadyToPlay && !uia.IsBusyPatching)
                        {
                            bool needClickSignal = uia.NeedsUpdate || sawZReadyToUpdate;
                            bool canRetryNow = (updateClickCount == 0)
                                ? (needClickSignal || (winVisSec >= 10.0 && !sawZUpToDateMsg && !isActiveIo))
                                : (updateClickCount < 6 && (DateTime.UtcNow - clickedAtUtc).TotalSeconds >= 12.0 && (needClickSignal || (!sawPatchActivity && !isActiveIo)));

                            if (canRetryNow)
                            {
                                updateClickCount++;
                                clickedAtUtc = DateTime.UtcNow;

                                if (uia.UpdateButton != null && InvokeOrClickUiaButton(uia.UpdateButton, zHwnd))
                                {
                                    Log("  [AKSI] Klik tombol WPF UIA 'UPDATE' pada Z-Launcher! (klik #" + updateClickCount + ")", ConsoleColor.Yellow);
                                }
                                else
                                {
                                    string cDiag;
                                    bool clickedOk = ClickFallbackUpdateCoord(zHwnd, updateClickCount, out cDiag);
                                    Log("  [AKSI] Klik tombol UPDATE pada Z-Launcher (klik #" + updateClickCount + ", ok=" + clickedOk + ", " + cDiag + ")...", ConsoleColor.Yellow);
                                }
                            }
                        }
                    }
                    else
                    {
                        // === LEGACY PBLAUNCHER.EXE ===
                        string pFull = sessionPbLog.ToString();
                        if (pFull.IndexOf("UPDATER_STATE_FAIL", StringComparison.OrdinalIgnoreCase) >= 0 ||
                            pFull.IndexOf("UPDATER_STATE_ERROR", StringComparison.OrdinalIgnoreCase) >= 0)
                        {
                            failedMtOrError = true;
                            Log("  [WARN] PBLauncher melapor UPDATER_STATE_FAIL/ERROR.", ConsoleColor.Red);
                            break;
                        }
                        bool pPatchEnd = pFull.IndexOf("UPDATER_STATE_PATCH_END", StringComparison.OrdinalIgnoreCase) >= 0 &&
                                         pFull.IndexOf("UPDATER_STATE_PRE_UPDATER_UPDATE", StringComparison.OrdinalIgnoreCase) < 0;
                        if ((DateTime.UtcNow - lastStatusPrintUtc).TotalSeconds >= 6.0)
                        {
                            lastStatusPrintUtc = DateTime.UtcNow;
                            Log(string.Format("  [LIVE PB {0:0}s] PatchEnd={1} | IO={2}KB/3s", elapsedSec, pPatchEnd ? "YA" : "BELUM", ioDeltaKb), ConsoleColor.DarkCyan);
                        }
                        if (pPatchEnd && !isActiveIo)
                        {
                            quietReadyStreak++;
                            if (quietReadyStreak >= 2)
                            {
                                patchReady = true;
                                Log("  [100% VERIFIED] PBLauncher UPDATER_STATE_PATCH_END + I/O tenang!", ConsoleColor.Green);
                                break;
                            }
                        }
                        else quietReadyStreak = 0;

                        if (zHwnd != IntPtr.Zero && updateClickCount == 0 && !isActiveIo && winVisSec >= 12.0 && !pPatchEnd)
                        {
                            updateClickCount++; clickedAtUtc = DateTime.UtcNow;
                            string legDiag;
                            ClickFallbackUpdateCoord(zHwnd, updateClickCount, out legDiag);
                            Log("  [AKSI] Klik tombol UPDATE pada PBLauncher (" + legDiag + ")...", ConsoleColor.Yellow);
                        }
                    }
                }

                // Cek apakah launcher menutup sendiri (mis. setelah self-update)
                if (!IsAnyPbLauncherRunning() && elapsedSec > 15.0)
                {
                    goneStreak++;
                    if (goneStreak >= 2)
                    {
                        Log("  [INFO] Launcher tertutup sendiri (kemungkinan habis self-update) -> membuka ulang untuk memastikan Node_ReadyToPlay!", ConsoleColor.Yellow);
                        needSelfUpdatePass = true;
                        break;
                    }
                }
            }

            CloseAndKillLauncherProcesses();
            Thread.Sleep(3000); // Lepaskan 100% file lock di C:\Zepetto\PointBlank sebelum VM dinyalakan!

            if (patchReady)
            {
                Log(sawPatchActivity
                    ? "[TAHAP 1 SUKSES 100%] Patch PB baru SELESAI penuh (Node_ReadyToPlay + I/O tenang) & Z-Launcher ditutup bersih!"
                    : "[TAHAP 1 SUKSES 100%] PB sudah versi terbaru (Node_ReadyToPlay) & Z-Launcher ditutup bersih!",
                    ConsoleColor.Green);
                return true;
            }

            if (needSelfUpdatePass)
            {
                Log("  [INFO] Menunggu 5 detik pasca self-update lalu buka ulang Z-Launcher...", ConsoleColor.Cyan);
                Thread.Sleep(5000);
                continue;
            }

            if (stuckDetected && attempt < maxRetry)
            {
                Log("  [RESTART STUCK] Z-Launcher sudah di-kill. Menunggu 4 detik lalu membuka ulang otomatis...", ConsoleColor.Yellow);
                Thread.Sleep(4000);
                continue;
            }

            if (attempt < maxRetry)
            {
                Log(string.Format("[WARN] Percobaan {0}/{1} belum berhasil ({2}). Menunggu {3} detik lalu coba lagi...",
                    attempt, maxRetry, failedMtOrError ? "error/MT" : "timeout", retryWaitSec), ConsoleColor.Yellow);
                Thread.Sleep(retryWaitSec * 1000);
            }
        }

        Log("[TAHAP 1 GAGAL] Update PB Launcher belum selesai setelah " + maxRetry + " percobaan.", ConsoleColor.Red);
        return false;
    }
}
'@

$pbSha = [System.Security.Cryptography.SHA256]::Create()
try {
    $pbTag = ([BitConverter]::ToString($pbSha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($csPbUpdater))) -replace '-', '').Substring(0, 10)
} finally {
    $pbSha.Dispose()
}
$pbUpdaterTypeName = "PbLauncherAutoUpdaterV2_$pbTag"
if (-not ($pbUpdaterTypeName -as [type])) {
    $csPbVersioned = $csPbUpdater.Replace("public static class PbLauncherAutoUpdaterV2", "public static class $pbUpdaterTypeName")
    Add-Type -TypeDefinition $csPbVersioned -ReferencedAssemblies @("System.Drawing", "WindowsBase", $uiaClient, $uiaTypes)
}

# 1. Deteksi PB Launcher + GameDir
$resolvedLauncher = ([type]$pbUpdaterTypeName)::ResolveLauncherPath($LauncherPath)
$resolvedGameDir  = if ($resolvedLauncher) { ([type]$pbUpdaterTypeName)::ResolvePbGameDir($resolvedLauncher) } else { "" }

$vmrun = @(
    "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe",
    "C:\Program Files\VMware\VMware Workstation\vmrun.exe"
) | Where-Object { Test-Path $_ } | Select-Object -First 1

$runningVmCount = 0
if ($vmrun) {
    try {
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $vmrun; $psi.Arguments = "-T ws list"; $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
        $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
        $p = [System.Diagnostics.Process]::Start($psi)
        if ($p.WaitForExit(10000)) {
            $out = $p.StandardOutput.ReadToEnd()
            foreach ($ln in ($out -split "`r?`n")) { if ($ln.Trim() -match '\.vmx$') { $runningVmCount++ } }
        } else { try { $p.Kill() } catch {} }
    } catch {}
}

Write-Host "[PREVIEW TAHAP 1 - PB LAUNCHER]" -ForegroundColor Cyan
if ($SkipPbUpdate) {
    Write-Host "  - Mode       : SKIP (-SkipPbUpdate)" -ForegroundColor Yellow
} elseif ($resolvedLauncher) {
    Write-Host "  - Launcher   : $resolvedLauncher" -ForegroundColor Green
    Write-Host "  - Folder PB  : $resolvedGameDir" -ForegroundColor Green
    Write-Host "  - Retry/Stuck: maks $MaxRetry percobaan | Auto-Kill & buka ulang jika macet > ${StuckTimeoutSec}s (jeda MT ${RetryWaitSec}s)" -ForegroundColor DarkGray
} else {
    Write-Host "  - Launcher   : TIDAK DITEMUKAN di Host (PB di dalam VM -> Tahap 1 dilewati)" -ForegroundColor Yellow
}
Write-Host "  - VM Menyala : $runningVmCount VM saat ini" -ForegroundColor $(if ($runningVmCount -gt 0 -and -not $SkipPbUpdate) { "Yellow" } else { "Cyan" })
if ($runningVmCount -gt 0 -and -not $SkipPbUpdate -and $resolvedLauncher) {
    Write-Host "  [PERINGATAN] Ada $runningVmCount VM sedang menyala! Patch PB di Host bisa bentrok jika folder PB di-share ke VM." -ForegroundColor Yellow
}
Write-Host ""

# 2. Preview Tahap 2 (Open VM v8.3 -DryRun)
if (-not $UpdatePbOnly) {
    Write-Host "[PREVIEW TAHAP 2 - OPEN VM v8.3]" -ForegroundColor Cyan
    $previewArgs = @{
        DryRun       = $true
        DelaySec     = $DelaySec
        RoomDelaySec = $RoomDelaySec
    }
    if (-not [string]::IsNullOrWhiteSpace($Folders)) { $previewArgs["Folders"] = $Folders }
    if ($MaxFolders -gt 0) { $previewArgs["MaxFolders"] = $MaxFolders }
    if ($TargetVm -gt 0)   { $previewArgs["TargetVm"]   = $TargetVm }
    & $v83Local @previewArgs
    Write-Host ""
}

if ($DryRun) {
    Write-Host "[DRY-RUN SELESAI] 0 PB Launcher dibuka, 0 VM dinyalakan." -ForegroundColor Cyan
    exit 0
}

# Konfirmasi 1x di awal -> setelah Y, Tahap 1 (Update PB 100%, auto-tunggu MT tiap 10 mnt) + Tahap 2 (Open VM v8.3) jalan otomatis!
if (-not $NoPrompt) {
    $summaryTxt = if ($UpdatePbOnly) { "Update PB Launcher saja" }
                  elseif ($SkipPbUpdate -or -not $resolvedLauncher) { "Open VM v8.3" }
                  else { "Cek/Update Z-Launcher PB (tunggu MT tiap ${MtRetryIntervalMin}m jika masih MT) -> otomatis Open VM v8.3" }
    Write-Host "----------------------------------------------------------------------------" -ForegroundColor Yellow
    Write-Host "(Info: blok di atas hanya preview daftar VM. Ketik Y di bawah untuk MULAI!)" -ForegroundColor Yellow
    $ans = Read-Host "Siap jalankan [$summaryTxt]? Ketik Y lalu Enter (selain Y = batal)"
    if ($ans.Trim() -notmatch '^[Yy]$') {
        Write-Host "[DIBATALKAN USER] Tidak ada aksi yang dijalankan." -ForegroundColor Yellow
        exit 0
    }
}

# ============================================================================
# EKSEKUSI TAHAP 1: UPDATE PB LAUNCHER (ANTI-PREMATUR + AUTO-RETRY MT TIAP 10 MNT!)
# ============================================================================
$pbOk = $true
if (-not $SkipPbUpdate) {
    if ($resolvedLauncher) {
        $mtDeadline = (Get-Date).AddHours([Math]::Max(1, $MaxMtWaitHours))
        $mtRound = 1
        while ($true) {
            Write-Host ""
            Write-Host "================ [TAHAP 1/2: CEK / UPDATE PB LAUNCHER v2.2 (Sesi #$mtRound)] ================" -ForegroundColor Cyan
            $pbOk = ([type]$pbUpdaterTypeName)::RunAutoUpdate($resolvedLauncher, $resolvedGameDir, $MaxRetry, $RetryWaitSec, $StuckTimeoutSec, $MaxPatchMinutes)
            if ($pbOk) { break }
            if ($NoMtWaitLoop -or $UpdatePbOnly -or $ForceOpenVm -or (Get-Date) -ge $mtDeadline) { break }

            Write-Host ""
            Write-Host "[MT HOLD - TAHAN BUKA VM] Server PB masih Maintenance / gagal update (Sesi #$mtRound) -> 0 VM dinyalakan!" -ForegroundColor Yellow
            Write-Host "                          Akan otomatis cek ulang Z-Launcher dalam $MtRetryIntervalMin menit (sampai $($mtDeadline.ToString('HH:mm')))..." -ForegroundColor Yellow
            Start-Sleep -Seconds ([Math]::Max(60, $MtRetryIntervalMin * 60))
            $mtRound++
        }
    } else {
        Write-Host "[TAHAP 1/2] Z-Launcher tidak ditemukan di Host -> skip update Host, lanjut Open VM v8.3..." -ForegroundColor Yellow
        $pbOk = $true
    }
}

if ($UpdatePbOnly) {
    Write-Host ""
    Write-Host "[SELESAI -UpdatePbOnly] Status Update PB Launcher: $(if ($pbOk) { 'SUKSES 100%' } else { 'GAGAL' })" -ForegroundColor $(if ($pbOk) { "Green" } else { "Red" })
    exit $(if ($pbOk) { 0 } else { 1 })
}

if (-not $pbOk -and -not $ForceOpenVm) {
    Write-Host ""
    Write-Host "[STOP AMAN] Tahap 1 (Update PB Launcher) belum selesai 100% -> 0 VM dinyalakan!" -ForegroundColor Red
    Write-Host "            (Jika memang ingin paksa buka VM, tambahkan -ForceOpenVm)" -ForegroundColor Yellow
    exit 1
}

# ============================================================================
# EKSEKUSI TAHAP 2: LANGSUNG OPEN VM v8.5 (OTOMATIS, -NoPrompt + TriggerReason)
# ============================================================================
Write-Host ""
Write-Host "================ [TAHAP 2/2: OPEN VM v8.5 ($TriggerReason)] ================" -ForegroundColor Cyan
Start-Sleep -Seconds 2

$openArgs = @{
    DelaySec           = $DelaySec
    RoomDelaySec       = $RoomDelaySec
    NoPrompt           = $true
    TriggerReason      = $TriggerReason
    MaxRebootUptimeSec = $MaxRebootUptimeSec
    InitialUptimeSec   = $effectiveUptimeSec
}
if (-not [string]::IsNullOrWhiteSpace($Folders)) { $openArgs["Folders"] = $Folders }
if ($MaxFolders -gt 0) { $openArgs["MaxFolders"] = $MaxFolders }
if ($TargetVm -gt 0)   { $openArgs["TargetVm"]   = $TargetVm }

& $v83Local @openArgs

