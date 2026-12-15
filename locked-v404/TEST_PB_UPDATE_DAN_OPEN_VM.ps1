param(
    [string]$LauncherPath = "",
    [string]$Folders = "",
    [int]$MaxFolders = 0,
    [int]$TargetVm = 0,
    [int]$DelaySec = 4,
    [int]$RoomDelaySec = 18,
    [int]$MaxRetry = 3,
    [int]$RetryWaitSec = 60,
    [int]$MaxPatchMinutes = 25,
    [switch]$DryRun,
    [switch]$UpdatePbOnly,
    [switch]$SkipPbUpdate,
    [switch]$ForceOpenVm,
    [switch]$FixViewOnly,
    [switch]$NoPrompt
)

$ErrorActionPreference = "Stop"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$V74_COMMIT = "350d90d"
$V74_URL    = "https://raw.githubusercontent.com/densus23m-tech/neodygi/$V74_COMMIT/locked-v404/TEST_OPEN_VM_V74.ps1"

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)

Write-Host "============================================================================" -ForegroundColor Cyan
Write-Host "  BOT TESTING PASCA-MT: UPDATE PB LAUNCHER (Z-LAUNCHER) -> OPEN VM v7.4" -ForegroundColor Cyan
Write-Host "  - Tahap 1 : Buka Z-Launcher -> Auto-Klik UPDATE / Cek 100% START -> Tutup" -ForegroundColor Green
Write-Host "              (Deteksi 2 Progress Bar + Log + File Write + Anti-Popup MT)" -ForegroundColor Green
Write-Host "  - Tahap 2 : Otomatis buka VM pakai Open VM v7.4 (0% Blackscreen + Thumb)" -ForegroundColor Green
Write-Host "  - Admin   : $(if ($isAdmin) { 'YA' } else { 'TIDAK (disarankan Run as Administrator!)' })" -ForegroundColor $(if ($isAdmin) { "Cyan" } else { "Yellow" })
Write-Host "============================================================================" -ForegroundColor Cyan
Write-Host ""

# Unduh Open VM v7.4 (commit pinned) dulu agar bisa dipakai untuk Preview & Tahap 2
$v74Local = Join-Path $env:TEMP "TEST_OPEN_VM_V74_$V74_COMMIT.ps1"
if (-not $UpdatePbOnly) {
    try {
        Invoke-WebRequest -Uri $V74_URL -OutFile $v74Local -UseBasicParsing -TimeoutSec 60 -ErrorAction Stop
    } catch {
        Write-Host "[ERROR] Gagal mengunduh TEST_OPEN_VM_V74.ps1: $($_.Exception.Message)" -ForegroundColor Red
        exit 1
    }
}

# Jika -FixViewOnly -> langsung rapikan tampilan tanpa sentuh PB Launcher
if ($FixViewOnly) {
    Write-Host "[MODE -FixViewOnly] Skip PB Launcher, langsung rapikan Small Thumbnails + Resize..." -ForegroundColor Cyan
    $fvArgs = @{ FixViewOnly = $true }
    if (-not [string]::IsNullOrWhiteSpace($Folders)) { $fvArgs["Folders"] = $Folders }
    if ($MaxFolders -gt 0) { $fvArgs["MaxFolders"] = $MaxFolders }
    & $v74Local @fvArgs
    exit $LASTEXITCODE
}

# Engine C# untuk Auto-Update PB Launcher (Z-Launcher / PBLauncher) dengan DPI-Aware + Multi-Point Progress Bar + Popup Reader + Self-Update Handler
$csPbUpdater = @'
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using Microsoft.Win32;

public static class PbLauncherAutoUpdater
{
    [DllImport("user32.dll")] private static extern bool SetProcessDPIAware();
    [DllImport("user32.dll")] private static extern bool GetWindowRect(IntPtr hWnd, out RECT lpRect);
    [DllImport("user32.dll")] private static extern bool SetForegroundWindow(IntPtr hWnd);
    [DllImport("user32.dll")] private static extern bool BringWindowToTop(IntPtr hWnd);
    [DllImport("user32.dll")] private static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] private static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
    [DllImport("user32.dll")] private static extern bool IsIconic(IntPtr hWnd);
    [DllImport("user32.dll")] private static extern bool IsWindowVisible(IntPtr hWnd);
    [DllImport("user32.dll")] private static extern bool SetCursorPos(int X, int Y);
    [DllImport("user32.dll")] private static extern bool GetCursorPos(out POINT lpPoint);
    [DllImport("user32.dll")] private static extern void mouse_event(uint dwFlags, uint dx, uint dy, uint dwData, UIntPtr dwExtraInfo);
    [DllImport("user32.dll")] private static extern bool PostMessage(IntPtr hWnd, uint Msg, IntPtr wParam, IntPtr lParam);
    [DllImport("user32.dll")] private static extern int GetClassName(IntPtr hWnd, StringBuilder lpClassName, int nMaxCount);
    [DllImport("user32.dll")] private static extern int GetWindowText(IntPtr hWnd, StringBuilder lpString, int nMaxCount);
    [DllImport("user32.dll")] private static extern int GetDlgCtrlID(IntPtr hwndCtl);
    [DllImport("user32.dll")] private static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint lpdwProcessId);
    private delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lParam);
    [DllImport("user32.dll")] private static extern bool EnumWindows(EnumWindowsProc lpEnumFunc, IntPtr lParam);
    [DllImport("user32.dll")] private static extern bool EnumChildWindows(IntPtr hWndParent, EnumWindowsProc lpEnumFunc, IntPtr lParam);

    [StructLayout(LayoutKind.Sequential)]
    public struct RECT { public int Left, Top, Right, Bottom; }

    [StructLayout(LayoutKind.Sequential)]
    public struct POINT { public int X, Y; }

    private static string _logPath = "";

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
    }

    public static string ResolveLauncherPath(string overridePath)
    {
        if (!string.IsNullOrWhiteSpace(overridePath) && File.Exists(overridePath))
            return overridePath.Trim();

        List<string> candidates = new List<string>();

        // 1) Baca PbLauncherPath dari config.ini Host jika ada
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

        // 2) Path standar C/D/E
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

        // 3) Cek shortcut Desktop user & Public Desktop ("Point Blank ID.lnk", dll)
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
                            if (!string.IsNullOrEmpty(target) && File.Exists(target) &&
                                target.EndsWith(".exe", StringComparison.OrdinalIgnoreCase))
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
               n.IndexOf("Z-Uploader", StringComparison.OrdinalIgnoreCase) >= 0 ||
               n.IndexOf("ZUploader", StringComparison.OrdinalIgnoreCase) >= 0;
    }

    private static void CloseAndKillLauncherProcesses()
    {
        try
        {
            RECT r;
            IntPtr h = FindZLauncherMainWindow(out r);
            if (h != IntPtr.Zero)
            {
                PostMessage(h, 0x0010, IntPtr.Zero, IntPtr.Zero); // WM_CLOSE bersih dulu
                Thread.Sleep(1500);
            }
        }
        catch { }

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
                try
                {
                    if (IsLauncherProcName(p.ProcessName)) return true;
                }
                catch { }
                finally { try { p.Dispose(); } catch { } }
            }
        }
        catch { }
        return false;
    }

    private static IntPtr FindZLauncherMainWindow(out RECT winRect)
    {
        winRect = new RECT();
        try
        {
            foreach (Process p in Process.GetProcesses())
            {
                try
                {
                    if (!IsLauncherProcName(p.ProcessName)) continue;
                    IntPtr hwnd = p.MainWindowHandle;
                    if (hwnd == IntPtr.Zero || !IsWindowVisible(hwnd)) continue;
                    RECT r;
                    if (!GetWindowRect(hwnd, out r)) continue;
                    int w = r.Right - r.Left;
                    int h = r.Bottom - r.Top;
                    if (w >= 400 && h >= 250)
                    {
                        winRect = r;
                        return hwnd;
                    }
                }
                catch { }
                finally { try { p.Dispose(); } catch { } }
            }
        }
        catch { }
        return IntPtr.Zero;
    }

    private static string DetectAndDismissLauncherPopup(out bool isMtOrError)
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

            bool ownedByLauncher = launcherPids.Contains(pid);
            bool looksLikeLauncherDlg =
                t.IndexOf("ZLauncher", StringComparison.OrdinalIgnoreCase) >= 0 ||
                t.IndexOf("Z-Launcher", StringComparison.OrdinalIgnoreCase) >= 0 ||
                t.IndexOf("PBLauncher", StringComparison.OrdinalIgnoreCase) >= 0 ||
                t.IndexOf("Point Blank", StringComparison.OrdinalIgnoreCase) >= 0 ||
                t.IndexOf("PointBlank", StringComparison.OrdinalIgnoreCase) >= 0;

            if (!ownedByLauncher && !looksLikeLauncherDlg) return true;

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

            string bodyStr = body.ToString().Trim();
            string full = "[" + t + "] " + bodyStr;
            string low = full.ToLowerInvariant();

            if (low.Contains("gagal") || low.Contains("fail") || low.Contains("error") ||
                low.Contains("maintenance") || low.Contains("perbaikan") || low.Contains("server") ||
                low.Contains("disconnect") || low.Contains("timeout") || low.Contains("cannot"))
            {
                errFlag = true;
            }

            found = full;
            if (okBtn != IntPtr.Zero) PostMessage(hWnd, 0x0111, (IntPtr)1, okBtn);
            else PostMessage(hWnd, 0x0010, IntPtr.Zero, IntPtr.Zero);
            return false;
        }, IntPtr.Zero);

        isMtOrError = errFlag;
        return found;
    }

    private static Color GetScreenPixelColor(int x, int y)
    {
        using (Bitmap bmp = new Bitmap(1, 1))
        using (Graphics g = Graphics.FromImage(bmp))
        {
            g.CopyFromScreen(x, y, 0, 0, new Size(1, 1));
            return bmp.GetPixel(0, 0);
        }
    }

    private static bool IsSkyBlue(Color c)
    {
        // Live-verified Z-Launcher(ID): kosong = RGB(4,29,51), 100% START = RGB(91,180,255)
        return (c.B >= 165 && c.G >= 120);
    }

    private static void InspectZLauncherBars(RECT r, out bool bothFull, out int estPct, out string debugRgb)
    {
        bothFull = false; estPct = 0; debugRgb = "";
        try
        {
            int w = r.Right - r.Left;
            int h = r.Bottom - r.Top;
            double[] xFracs = new double[] { 0.25, 0.45, 0.60, 0.72 };
            int y1 = r.Top + (int)(h * 0.85);
            int y2 = r.Top + (int)(h * 0.91);

            int hit1 = 0, hit2 = 0;
            Color c1Mid = Color.Black, c2Mid = Color.Black;
            for (int i = 0; i < xFracs.Length; i++)
            {
                int px = r.Left + (int)(w * xFracs[i]);
                Color c1 = GetScreenPixelColor(px, y1);
                Color c2 = GetScreenPixelColor(px, y2);
                if (i == 2) { c1Mid = c1; c2Mid = c2; }
                if (IsSkyBlue(c1)) hit1++;
                if (IsSkyBlue(c2)) hit2++;
            }

            Color cBtn = GetScreenPixelColor(r.Left + (int)(w * 0.87), r.Top + (int)(h * 0.88));
            // Kedua bar penuh bila titik 0.60 (dan minimal 3/4 titik) sudah SkyBlue
            bothFull = IsSkyBlue(c1Mid) && IsSkyBlue(c2Mid) && hit1 >= 3 && hit2 >= 3;
            estPct = (int)Math.Round(((hit1 + hit2) / 8.0) * 100.0);
            debugRgb = string.Format("Bar1({0}/4, mid={1},{2},{3}) Bar2({4}/4, mid={5},{6},{7}) Btn({8},{9},{10})",
                hit1, c1Mid.R, c1Mid.G, c1Mid.B,
                hit2, c2Mid.R, c2Mid.G, c2Mid.B,
                cBtn.R, cBtn.G, cBtn.B);
        }
        catch (Exception ex)
        {
            debugRgb = "ERR:" + ex.Message;
        }
    }

    private static bool ClickUpdateButtonSafe(IntPtr hwnd)
    {
        try
        {
            if (hwnd == IntPtr.Zero) return false;
            if (IsIconic(hwnd)) ShowWindow(hwnd, 9);
            BringWindowToTop(hwnd);
            SetForegroundWindow(hwnd);
            Thread.Sleep(250);

            // Pengaman keras: wajib ZLauncher di paling depan layar!
            if (GetForegroundWindow() != hwnd) return false;

            RECT r;
            if (!GetWindowRect(hwnd, out r)) return false;
            int w = r.Right - r.Left;
            int h = r.Bottom - r.Top;
            if (w < 450 || h < 250) return false;

            // Cek ulang detik terakhir: JANGAN klik jika bar sudah 100% START!
            bool bothFull; int pct; string rgb;
            InspectZLauncherBars(r, out bothFull, out pct, out rgb);
            if (bothFull) return false;

            int absX = r.Left + (int)(w * 0.87);
            int absY = r.Top + (int)(h * 0.88);
            int safeHeaderX = r.Left + (int)(w * 0.50);
            int safeHeaderY = r.Top + 18;

            SetCursorPos(absX, absY);
            Thread.Sleep(120);
            mouse_event(0x0002, 0, 0, 0, UIntPtr.Zero);
            Thread.Sleep(80);
            mouse_event(0x0004, 0, 0, 0, UIntPtr.Zero);
            Thread.Sleep(100);
            SetCursorPos(safeHeaderX, safeHeaderY);
            return true;
        }
        catch { return false; }
    }

    private static DateTime GetLatestFileWriteUtcInDir(string dir)
    {
        DateTime latest = DateTime.MinValue;
        if (string.IsNullOrEmpty(dir) || !Directory.Exists(dir)) return latest;
        try
        {
            foreach (string f in Directory.GetFiles(dir, "*", SearchOption.TopDirectoryOnly))
            {
                if (f.EndsWith(".log", StringComparison.OrdinalIgnoreCase)) continue;
                DateTime t = File.GetLastWriteTimeUtc(f);
                if (t > latest) latest = t;
            }
            string[] subDirs = new string[] { "Pack", "Shader", "UI", "Chara", "Weapon", "Script" };
            foreach (string sd in subDirs)
            {
                string fullSub = Path.Combine(dir, sd);
                if (!Directory.Exists(fullSub)) continue;
                foreach (string f in Directory.GetFiles(fullSub, "*", SearchOption.TopDirectoryOnly))
                {
                    DateTime t = File.GetLastWriteTimeUtc(f);
                    if (t > latest) latest = t;
                }
            }
        }
        catch { }
        return latest;
    }

    private static string ReadLogDelta(string path, ref long offset)
    {
        if (string.IsNullOrEmpty(path) || !File.Exists(path)) return "";
        try
        {
            using (FileStream fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite))
            {
                if (fs.Length < offset) offset = 0;
                if (fs.Length == offset) return "";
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

    public static bool RunAutoUpdate(string launcherExe, string pbGameDir, int maxRetry, int retryWaitSec, int maxPatchMinutes)
    {
        try { SetProcessDPIAware(); } catch { }
        if (maxRetry < 1) maxRetry = 1;
        if (retryWaitSec < 10) retryWaitSec = 10;
        if (maxPatchMinutes < 5) maxPatchMinutes = 5;

        string hostDir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments), @"VMwareBot\Host");
        Directory.CreateDirectory(hostDir);
        _logPath = Path.Combine(hostDir, "pb_update_open_vm.log");
        try { File.WriteAllText(_logPath, "=== PB LAUNCHER UPDATE + OPEN VM STARTED " + DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss") + " ===" + Environment.NewLine, Encoding.UTF8); } catch { }

        string launcherDir = Path.GetDirectoryName(launcherExe);
        string pbLogPath = Path.Combine(pbGameDir, "PBLauncher.log");
        string zLogPath  = Path.Combine(launcherDir, "ZLauncher.log");
        if (!File.Exists(zLogPath) && File.Exists(Path.Combine(pbGameDir, "ZLauncher.log")))
            zLogPath = Path.Combine(pbGameDir, "ZLauncher.log");

        DateTime beforeRunGameWrite = GetLatestFileWriteUtcInDir(pbGameDir);
        bool anyFilePatchedOverall = false;

        for (int attempt = 1; attempt <= maxRetry; attempt++)
        {
            Log(string.Format("[PB-UPDATE] Percobaan {0}/{1}: Membuka {2}...", attempt, maxRetry, launcherExe), ConsoleColor.Cyan);
            CloseAndKillLauncherProcesses();
            Thread.Sleep(1000);

            long pbLogOff = 0, zLogOff = 0;
            try { if (File.Exists(pbLogPath)) pbLogOff = new FileInfo(pbLogPath).Length; } catch { }
            try { if (File.Exists(zLogPath))  zLogOff  = new FileInfo(zLogPath).Length;  } catch { }
            DateTime launcherExeMtimeBefore = DateTime.MinValue;
            try { launcherExeMtimeBefore = File.GetLastWriteTimeUtc(launcherExe); } catch { }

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

            DateTime startedUtc = DateTime.UtcNow;
            DateTime windowFirstSeenUtc = DateTime.MinValue;
            DateTime clickedAtUtc = DateTime.MinValue;
            DateTime lastStatusPrintUtc = DateTime.MinValue;
            StringBuilder accLog = new StringBuilder();
            bool clickedUpdate = false;
            bool clickedRetry = false;
            bool sawGameFilePatch = false;
            bool failedMtOrPopup = false;
            bool needSelfUpdatePass = false;
            bool patchReady = false;
            int fullBarStreak = 0;
            int goneStreak = 0;

            while ((DateTime.UtcNow - startedUtc).TotalMinutes < maxPatchMinutes)
            {
                Thread.Sleep(3000);
                double elapsedSec = (DateTime.UtcNow - startedUtc).TotalSeconds;

                // Safety guard: jika PointBlank.exe sempat terbuka di Host -> berarti tombol SUDAH START (patch 100% siap!)
                if (KillAccidentalPointBlankOnHost())
                {
                    Log("  [OK] PointBlank.exe sempat terbuka di Host (= tombol sudah START / PB sudah 100% update) -> langsung ditutup bersih!", ConsoleColor.Green);
                    patchReady = true;
                    break;
                }

                // Cek popup dialog (#32770) milik ZLauncher / PBLauncher
                bool isErrPopup;
                string popTxt = DetectAndDismissLauncherPopup(out isErrPopup);
                if (!string.IsNullOrEmpty(popTxt))
                {
                    Log("  [POPUP LAUNCHER] " + popTxt, isErrPopup ? ConsoleColor.Red : ConsoleColor.Yellow);
                    if (isErrPopup)
                    {
                        failedMtOrPopup = true;
                        break;
                    }
                }

                // Baca delta log PBLauncher.log & ZLauncher.log
                string d1 = ReadLogDelta(pbLogPath, ref pbLogOff);
                string d2 = ReadLogDelta(zLogPath, ref zLogOff);
                string delta = (d1 + "\n" + d2).Trim();
                if (!string.IsNullOrEmpty(delta))
                {
                    accLog.AppendLine(delta);
                    foreach (string rawLine in delta.Split(new char[] { '\r', '\n' }, StringSplitOptions.RemoveEmptyEntries))
                    {
                        string ln = rawLine.Trim();
                        if (ln.IndexOf("UPDATER_STATE", StringComparison.OrdinalIgnoreCase) >= 0 ||
                            ln.IndexOf("PATCH", StringComparison.OrdinalIgnoreCase) >= 0 ||
                            ln.IndexOf("FAIL", StringComparison.OrdinalIgnoreCase) >= 0 ||
                            ln.IndexOf("ERROR", StringComparison.OrdinalIgnoreCase) >= 0)
                        {
                            Log("  [LOG] " + (ln.Length > 140 ? ln.Substring(0, 140) : ln), ConsoleColor.DarkGray);
                        }
                    }
                }
                string fullLog = accLog.ToString();

                // Cek aktivitas tulis file di folder PointBlank
                DateTime latestGameWrite = GetLatestFileWriteUtcInDir(pbGameDir);
                if (latestGameWrite > startedUtc)
                {
                    if (!sawGameFilePatch)
                        Log("  [PATCH AKTIF] Terdeteksi file PointBlank sedang didownload / diekstrak...", ConsoleColor.Cyan);
                    sawGameFilePatch = true;
                    anyFilePatchedOverall = true;
                }

                if (fullLog.IndexOf("UPDATER_STATE_FAIL", StringComparison.OrdinalIgnoreCase) >= 0 ||
                    fullLog.IndexOf("UPDATER_STATE_ERROR", StringComparison.OrdinalIgnoreCase) >= 0)
                {
                    failedMtOrPopup = true;
                    Log("  [WARN] Launcher melapor UPDATER_STATE_FAIL/ERROR (kemungkinan server PB masih MT / jaringan putus).", ConsoleColor.Red);
                    break;
                }

                bool isDownloadingLog =
                    fullLog.IndexOf("UPDATER_STATE_PATCH_FILE_DOWNLOAD", StringComparison.OrdinalIgnoreCase) >= 0 ||
                    fullLog.IndexOf("UPDATER_STATE_PATCH_FILEUNZIP", StringComparison.OrdinalIgnoreCase) >= 0 ||
                    fullLog.IndexOf("UPDATER_STATE_PRE_UPDATER_UPDATE", StringComparison.OrdinalIgnoreCase) >= 0;

                double idleGameSec = sawGameFilePatch ? (DateTime.UtcNow - latestGameWrite).TotalSeconds : 999.0;

                // Sinyal 1: Cek window + 2 progress bar ZLauncher (SkyBlue 100%!)
                RECT zRect;
                IntPtr zHwnd = FindZLauncherMainWindow(out zRect);
                double winVisSec = 0.0;
                if (zHwnd != IntPtr.Zero)
                {
                    goneStreak = 0;
                    if (windowFirstSeenUtc == DateTime.MinValue)
                    {
                        windowFirstSeenUtc = DateTime.UtcNow;
                        Log(string.Format("  [WINDOW] Z-Launcher tampil ({0}x{1}) setelah {2:0}s -> menunggu stabilisasi 10s...",
                            zRect.Right - zRect.Left, zRect.Bottom - zRect.Top, elapsedSec), ConsoleColor.Cyan);
                    }
                    winVisSec = (DateTime.UtcNow - windowFirstSeenUtc).TotalSeconds;
                    if (winVisSec >= 9.0)
                    {
                        if (IsIconic(zHwnd)) ShowWindow(zHwnd, 9);
                        BringWindowToTop(zHwnd);
                        SetForegroundWindow(zHwnd);
                        Thread.Sleep(180);

                        bool bothFull; int pct; string rgb;
                        InspectZLauncherBars(zRect, out bothFull, out pct, out rgb);

                        if ((DateTime.UtcNow - lastStatusPrintUtc).TotalSeconds >= 6.0 || bothFull)
                        {
                            lastStatusPrintUtc = DateTime.UtcNow;
                            string patchNote = sawGameFilePatch ? string.Format(" | FilePatch=YA (idle {0:0}s)", idleGameSec) : "";
                            Log(string.Format("  [MONITOR {0:0}s] Bar~{1}% | {2}{3}", elapsedSec, pct, rgb, patchNote),
                                bothFull ? ConsoleColor.Green : ConsoleColor.DarkCyan);
                        }

                        if (bothFull && (!sawGameFilePatch || idleGameSec >= 8.0))
                        {
                            fullBarStreak++;
                            if (fullBarStreak >= 2)
                            {
                                patchReady = true;
                                Log("  [OK] 2 Progress Bar Z-Launcher 100% penuh (SkyBlue 2x konfirmasi) -> tombol sudah START!", ConsoleColor.Green);
                                break;
                            }
                            continue;
                        }
                        else
                        {
                            fullBarStreak = 0;
                        }
                    }
                }

                // Sinyal 2: Log eksplisit UPDATER_STATE_PATCH_END & file idle >= 10s
                if (fullLog.IndexOf("UPDATER_STATE_PATCH_END", StringComparison.OrdinalIgnoreCase) >= 0 &&
                    fullLog.IndexOf("UPDATER_STATE_PRE_UPDATER_UPDATE", StringComparison.OrdinalIgnoreCase) < 0)
                {
                    if (!sawGameFilePatch || idleGameSec >= 10.0)
                    {
                        patchReady = true;
                        Log("  [OK] Log melapor UPDATER_STATE_PATCH_END & file idle -> patch PB selesai!", ConsoleColor.Green);
                        break;
                    }
                }

                // Klik tombol UPDATE setelah window tampil >= 12 detik jika belum penuh & belum download otomatis
                if (zHwnd != IntPtr.Zero && !clickedUpdate && !isDownloadingLog && !sawGameFilePatch && winVisSec >= 12.0)
                {
                    clickedUpdate = true;
                    clickedAtUtc = DateTime.UtcNow;
                    bool clicked = ClickUpdateButtonSafe(zHwnd);
                    Log(clicked
                        ? "  [AKSI] Klik tombol UPDATE pada Z-Launcher (0.87, 0.88)..."
                        : "  [INFO] Skip klik UPDATE (bar sudah penuh atau window belum fokus).", ConsoleColor.Yellow);
                }
                else if (zHwnd != IntPtr.Zero && clickedUpdate && !clickedRetry && !isDownloadingLog && !sawGameFilePatch &&
                         (DateTime.UtcNow - clickedAtUtc).TotalSeconds >= 21.0)
                {
                    clickedRetry = true;
                    bool clicked2 = ClickUpdateButtonSafe(zHwnd);
                    Log(clicked2
                        ? "  [AKSI] Retry 1x klik tombol UPDATE pada Z-Launcher..."
                        : "  [INFO] Skip retry klik UPDATE (bar sudah penuh / fokus berubah).", ConsoleColor.Yellow);
                }
                else if (clickedUpdate && sawGameFilePatch && idleGameSec >= 35.0 &&
                         fullLog.IndexOf("UPDATER_STATE_PATCH_FILE_DOWNLOAD", StringComparison.OrdinalIgnoreCase) < 0 &&
                         fullLog.IndexOf("UPDATER_STATE_PATCH_FILEUNZIP", StringComparison.OrdinalIgnoreCase) < 0)
                {
                    patchReady = true;
                    Log("  [OK] Download & ekstrak file PointBlank selesai (file idle >= 35 detik)!", ConsoleColor.Green);
                    break;
                }

                // Cek apakah Z-Launcher menutup dirinya sendiri (mis. setelah self-update launcher!)
                if (!IsAnyPbLauncherRunning() && elapsedSec > 15.0)
                {
                    goneStreak++;
                    if (goneStreak >= 2)
                    {
                        DateTime launcherExeMtimeAfter = DateTime.MinValue;
                        try { launcherExeMtimeAfter = File.GetLastWriteTimeUtc(launcherExe); } catch { }

                        if (fullLog.IndexOf("UPDATER_STATE_PRE_UPDATER_UPDATE", StringComparison.OrdinalIgnoreCase) >= 0 ||
                            launcherExeMtimeAfter > launcherExeMtimeBefore)
                        {
                            Log("  [SELF-UPDATE] Z-Launcher baru saja mengupdate dirinya sendiri -> membuka ulang untuk verifikasi/patch game!", ConsoleColor.Cyan);
                            needSelfUpdatePass = true;
                            break;
                        }
                        if (sawGameFilePatch)
                        {
                            patchReady = true;
                            Log("  [OK] Z-Launcher menutup sendiri setelah patch file PointBlank selesai.", ConsoleColor.Green);
                            break;
                        }
                        Log("  [WARN] Z-Launcher tertutup sebelum mencapai 100% START -> akan dibuka ulang untuk memastikan!", ConsoleColor.Yellow);
                        needSelfUpdatePass = true;
                        break;
                    }
                }
            }

            CloseAndKillLauncherProcesses();
            Thread.Sleep(2500); // Pastikan seluruh file lock di folder PointBlank benar-benar lepas!

            if (patchReady)
            {
                DateTime afterRunGameWrite = GetLatestFileWriteUtcInDir(pbGameDir);
                bool patchedNow = anyFilePatchedOverall || (afterRunGameWrite > beforeRunGameWrite);
                Log(patchedNow
                    ? "[TAHAP 1 SUKSES] Patch PB baru selesai diunduh & Z-Launcher sudah ditutup bersih!"
                    : "[TAHAP 1 SUKSES] PB sudah versi terbaru (100% START) & Z-Launcher sudah ditutup bersih!",
                    ConsoleColor.Green);
                return true;
            }

            if (needSelfUpdatePass)
            {
                Log("  [INFO] Tunggu 5 detik lalu buka ulang Z-Launcher untuk tahap patch game...", ConsoleColor.Cyan);
                Thread.Sleep(5000);
                continue;
            }

            if (attempt < maxRetry)
            {
                Log(string.Format("[WARN] Percobaan {0}/{1} belum berhasil ({2}). Menunggu {3} detik sebelum coba lagi...",
                    attempt, maxRetry, failedMtOrPopup ? "error/MT popup" : "timeout", retryWaitSec), ConsoleColor.Yellow);
                Thread.Sleep(retryWaitSec * 1000);
            }
        }

        Log("[TAHAP 1 GAGAL] Update PB Launcher belum berhasil setelah " + maxRetry + " percobaan.", ConsoleColor.Red);
        return false;
    }
}
'@

Add-Type -TypeDefinition $csPbUpdater -ReferencedAssemblies @("System.Drawing")

# 1. Deteksi PB Launcher + GameDir
$resolvedLauncher = [PbLauncherAutoUpdater]::ResolveLauncherPath($LauncherPath)
$resolvedGameDir  = if ($resolvedLauncher) { [PbLauncherAutoUpdater]::ResolvePbGameDir($resolvedLauncher) } else { "" }

# Cek VM yang sedang menyala saat ini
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
    Write-Host "  - Retry/Wait : maks $MaxRetry percobaan (jeda ${RetryWaitSec}s jika MT/error, maks ${MaxPatchMinutes}m/sesi)" -ForegroundColor DarkGray
} else {
    Write-Host "  - Launcher   : TIDAK DITEMUKAN di Host (kemungkinan PB berada di dalam VM -> Tahap 1 dilewati)" -ForegroundColor Yellow
}
Write-Host "  - VM Menyala : $runningVmCount VM saat ini" -ForegroundColor $(if ($runningVmCount -gt 0 -and -not $SkipPbUpdate) { "Yellow" } else { "Cyan" })
if ($runningVmCount -gt 0 -and -not $SkipPbUpdate -and $resolvedLauncher) {
    Write-Host "  [PERINGATAN] Ada $runningVmCount VM sedang menyala! Patch PB di Host bisa bentrok jika folder PB di-share ke VM." -ForegroundColor Yellow
}
Write-Host ""

# 2. Preview Tahap 2 (Open VM v7.4 -DryRun) agar user lihat daftar VM sebelum menekan Y 1x
if (-not $UpdatePbOnly) {
    Write-Host "[PREVIEW TAHAP 2 - OPEN VM v7.4]" -ForegroundColor Cyan
    $previewArgs = @{
        DryRun       = $true
        DelaySec     = $DelaySec
        RoomDelaySec = $RoomDelaySec
    }
    if (-not [string]::IsNullOrWhiteSpace($Folders)) { $previewArgs["Folders"] = $Folders }
    if ($MaxFolders -gt 0) { $previewArgs["MaxFolders"] = $MaxFolders }
    if ($TargetVm -gt 0)   { $previewArgs["TargetVm"]   = $TargetVm }
    & $v74Local @previewArgs
    Write-Host ""
}

if ($DryRun) {
    Write-Host "[DRY-RUN SELESAI] 0 PB Launcher dibuka, 0 VM dinyalakan." -ForegroundColor Cyan
    exit 0
}

# Konfirmasi 1x di awal -> setelah Y, Tahap 1 (Update PB) + Tahap 2 (Open VM v7.4) jalan nyambung otomatis!
if (-not $NoPrompt) {
    $summaryTxt = if ($UpdatePbOnly) { "Update PB Launcher saja" }
                  elseif ($SkipPbUpdate -or -not $resolvedLauncher) { "Open VM v7.4" }
                  else { "Update PB Launcher -> lalu otomatis Open VM v7.4" }
    Write-Host ""
    $ans = Read-Host "Siap jalankan [$summaryTxt]? Ketik Y lalu Enter (selain Y = batal)"
    if ($ans.Trim() -notmatch '^[Yy]$') {
        Write-Host "[DIBATALKAN USER] Tidak ada aksi yang dijalankan." -ForegroundColor Yellow
        exit 0
    }
}

# ============================================================================
# EKSEKUSI TAHAP 1: UPDATE PB LAUNCHER
# ============================================================================
$pbOk = $true
if (-not $SkipPbUpdate) {
    if ($resolvedLauncher) {
        Write-Host ""
        Write-Host "================ [TAHAP 1/2: UPDATE PB LAUNCHER] ================" -ForegroundColor Cyan
        $pbOk = [PbLauncherAutoUpdater]::RunAutoUpdate($resolvedLauncher, $resolvedGameDir, $MaxRetry, $RetryWaitSec, $MaxPatchMinutes)
    } else {
        Write-Host "[TAHAP 1/2] Z-Launcher tidak ditemukan di Host -> skip update Host, lanjut Open VM..." -ForegroundColor Yellow
        $pbOk = $true
    }
}

if ($UpdatePbOnly) {
    Write-Host ""
    Write-Host "[SELESAI -UpdatePbOnly] Status Update PB Launcher: $(if ($pbOk) { 'SUKSES' } else { 'GAGAL' })" -ForegroundColor $(if ($pbOk) { "Green" } else { "Red" })
    exit $(if ($pbOk) { 0 } else { 1 })
}

if (-not $pbOk -and -not $ForceOpenVm) {
    Write-Host ""
    Write-Host "[STOP AMAN] Tahap 1 (Update PB Launcher) belum berhasil -> 0 VM dinyalakan agar tidak buang resource / error massal!" -ForegroundColor Red
    Write-Host "            (Jika memang ingin tetap buka VM tanpa peduli PB Launcher, tambahkan -ForceOpenVm)" -ForegroundColor Yellow
    exit 1
}

# ============================================================================
# EKSEKUSI TAHAP 2: LANGSUNG OPEN VM v7.4 (OTOMATIS, -NoPrompt)
# ============================================================================
Write-Host ""
Write-Host "================ [TAHAP 2/2: OPEN VM v7.4] ================" -ForegroundColor Cyan
Start-Sleep -Seconds 2

$openArgs = @{
    DelaySec     = $DelaySec
    RoomDelaySec = $RoomDelaySec
    NoPrompt     = $true
}
if (-not [string]::IsNullOrWhiteSpace($Folders)) { $openArgs["Folders"] = $Folders }
if ($MaxFolders -gt 0) { $openArgs["MaxFolders"] = $MaxFolders }
if ($TargetVm -gt 0)   { $openArgs["TargetVm"]   = $TargetVm }

& $v74Local @openArgs
