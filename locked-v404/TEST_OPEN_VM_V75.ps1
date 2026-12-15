param(
    [switch]$DryRun,
    [switch]$FixViewOnly,
    [string]$Folders = "",
    [int]$MaxFolders = 0,
    [int]$TargetVm = 0,
    [int]$DelaySec = 4,
    [int]$RoomDelaySec = 18,
    [switch]$NoPrompt
)

$ErrorActionPreference = "Stop"
Write-Host "============================================================================" -ForegroundColor Cyan
Write-Host "  BOT TESTING OPEN VM v7.5 (ANTI-AUTOFIT + ANTI-STUCK TAB + SMALL THUMB)" -ForegroundColor Cyan
Write-Host "  - Jendela 1 : Start 1-per-1 GUI | Jendela 2 : -n kosong + 1-per-1 nogui" -ForegroundColor Green
Write-Host "  - Anti-Visual Bug: Matikan Autofit Window, tombol Library UIA (kebal VM)" -ForegroundColor Green
Write-Host "  - Anti-Home/VM Tab: Pelebaran sementara saat pilih folder + re-snap akhir" -ForegroundColor Green
Write-Host "  - Bonus: pakai -FixViewOnly untuk rapikan tampilan + folder instan!" -ForegroundColor Green
Write-Host "============================================================================" -ForegroundColor Cyan
Write-Host ""

$wpfDir = "C:\Windows\Microsoft.NET\Framework64\v4.0.30319\WPF"
if (-not (Test-Path "$wpfDir\UIAutomationClient.dll")) {
    $wpfDir = "C:\Windows\Microsoft.NET\Framework\v4.0.30319\WPF"
}
$uiaClient = Join-Path $wpfDir "UIAutomationClient.dll"
$uiaTypes  = Join-Path $wpfDir "UIAutomationTypes.dll"

$csCode = @'
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Management;
using System.Runtime.InteropServices;
using System.Security.Principal;
using System.ServiceProcess;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Web.Script.Serialization;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Forms;
using Microsoft.Win32;

public static class VmHybridOpenerV75
{
    [DllImport("user32.dll")] private static extern bool SetProcessDPIAware();
    [DllImport("user32.dll")] private static extern bool IsHungAppWindow(IntPtr hWnd);
    [DllImport("user32.dll")] private static extern bool GetWindowRect(IntPtr hWnd, out RECT lpRect);
    [DllImport("user32.dll")] private static extern bool SetForegroundWindow(IntPtr hWnd);
    [DllImport("user32.dll")] private static extern bool BringWindowToTop(IntPtr hWnd);
    [DllImport("user32.dll")] private static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
    [DllImport("user32.dll")] private static extern bool IsIconic(IntPtr hWnd);
    [DllImport("user32.dll")] private static extern bool IsZoomed(IntPtr hWnd);
    [DllImport("user32.dll")] private static extern bool IsWindowVisible(IntPtr hWnd);
    [DllImport("user32.dll")] private static extern bool MoveWindow(IntPtr hWnd, int X, int Y, int nWidth, int nHeight, bool bRepaint);
    private delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lParam);
    [DllImport("user32.dll")] private static extern bool EnumWindows(EnumWindowsProc lpEnumFunc, IntPtr lParam);
    [DllImport("user32.dll")] private static extern bool EnumChildWindows(IntPtr hWndParent, EnumWindowsProc lpEnumFunc, IntPtr lParam);
    [DllImport("user32.dll")] private static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint lpdwProcessId);
    [DllImport("user32.dll", CharSet = CharSet.Auto)] private static extern int GetWindowText(IntPtr hWnd, StringBuilder lpString, int nMaxCount);
    [DllImport("user32.dll", CharSet = CharSet.Auto)] private static extern int GetClassName(IntPtr hWnd, StringBuilder lpClassName, int nMaxCount);
    [DllImport("user32.dll")] private static extern bool SetCursorPos(int X, int Y);
    [DllImport("user32.dll")] private static extern void mouse_event(uint dwFlags, uint dx, uint dy, uint dwData, UIntPtr dwExtraInfo);
    [DllImport("user32.dll")] private static extern bool PostMessage(IntPtr hWnd, uint Msg, IntPtr wParam, IntPtr lParam);
    [DllImport("user32.dll")] private static extern int GetDlgCtrlID(IntPtr hwndCtl);

    [StructLayout(LayoutKind.Sequential)] private struct RECT { public int Left; public int Top; public int Right; public int Bottom; }

    private static string _logPath = "";

    public class VmItemInfo
    {
        public string VmxPath = "";
        public string DisplayName = "";
        public string FolderName = "";
        public int RedoLogCount = 0;
    }

    public class FolderGroup
    {
        public string Name = "";
        public List<VmItemInfo> Vms = new List<VmItemInfo>();
    }

    private static void Log(string msg, ConsoleColor color = ConsoleColor.Gray)
    {
        string line = "[" + DateTime.Now.ToString("HH:mm:ss") + "] " + msg;
        try
        {
            ConsoleColor prev = Console.ForegroundColor;
            Console.ForegroundColor = color;
            Console.WriteLine(line);
            Console.ForegroundColor = prev;
        }
        catch { Console.WriteLine(line); }
        try
        {
            if (!string.IsNullOrEmpty(_logPath))
                File.AppendAllText(_logPath, "[" + DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss") + "] " + msg + Environment.NewLine, Encoding.UTF8);
        }
        catch { }
    }

    private static bool IsIgnoredFolderName(string name)
    {
        string s = (name ?? "").Trim().ToLowerInvariant();
        if (string.IsNullOrEmpty(s)) return true;
        return s.Contains("cadangan") || s.Contains("backup") || s.Contains("bak") ||
               s.Contains("off") || s.Contains("mati") || s.Contains("hapus") ||
               s.Contains("unused") || s.Contains("arsip") || s.Contains("nonaktif") ||
               s.Contains("old") || s.Contains("rusak") || s.Contains("master") ||
               s.Contains("template") || s.Contains("sisa") || s.Contains("sampah");
    }

    private static bool IsSuspiciousRootVmName(string dispName, string vmxPath)
    {
        string s = ((dispName ?? "") + " " + Path.GetFileNameWithoutExtension(vmxPath ?? "")).Trim().ToLowerInvariant();
        return Regex.IsMatch(s, @"(^|\b)(00|master|template|cadangan|backup|bak|rusak|mati|off|test|uji)(\b|$)");
    }

    private static int NaturalCompare(string a, string b)
    {
        string sa = a ?? "", sb = b ?? "";
        int ia = 0, ib = 0;
        while (ia < sa.Length && ib < sb.Length)
        {
            if (char.IsDigit(sa[ia]) && char.IsDigit(sb[ib]))
            {
                long na = 0, nb = 0;
                while (ia < sa.Length && char.IsDigit(sa[ia])) { na = na * 10 + (sa[ia] - '0'); ia++; }
                while (ib < sb.Length && char.IsDigit(sb[ib])) { nb = nb * 10 + (sb[ib] - '0'); ib++; }
                if (na != nb) return na.CompareTo(nb);
            }
            else
            {
                char ca = char.ToUpperInvariant(sa[ia]), cb = char.ToUpperInvariant(sb[ib]);
                if (ca != cb) return ca.CompareTo(cb);
                ia++; ib++;
            }
        }
        return sa.Length.CompareTo(sb.Length);
    }

    public static string FindVmwareExe()
    {
        string[] cands = new string[] {
            @"C:\Program Files (x86)\VMware\VMware Workstation\vmware.exe",
            @"C:\Program Files\VMware\VMware Workstation\vmware.exe"
        };
        foreach (string c in cands) if (File.Exists(c)) return c;
        return "";
    }

    public static void DetectVmwareVersion(out string label, out int major)
    {
        label = "Unknown"; major = 0;
        string exe = FindVmwareExe();
        if (!string.IsNullOrEmpty(exe))
        {
            try
            {
                FileVersionInfo fvi = FileVersionInfo.GetVersionInfo(exe);
                string ver = !string.IsNullOrEmpty(fvi.ProductVersion) ? fvi.ProductVersion : fvi.FileVersion;
                if (!string.IsNullOrEmpty(ver))
                {
                    Match m = Regex.Match(ver, @"(\d+)\.(\d+)(?:\.(\d+))?");
                    if (m.Success)
                    {
                        int.TryParse(m.Groups[1].Value, out major);
                        label = "VMware " + m.Value;
                    }
                }
            }
            catch { }
        }
    }

    private static bool IsRunningAsAdmin()
    {
        try
        {
            using (WindowsIdentity id = WindowsIdentity.GetCurrent())
                return new WindowsPrincipal(id).IsInRole(WindowsBuiltInRole.Administrator);
        }
        catch { return false; }
    }

    private static string ReadNonInteractiveDesktopHeapInfo()
    {
        try
        {
            using (RegistryKey rk = Registry.LocalMachine.OpenSubKey(@"SYSTEM\CurrentControlSet\Control\Session Manager\SubSystems"))
            {
                if (rk == null) return "";
                string w = Convert.ToString(rk.GetValue("Windows") ?? "");
                Match m = Regex.Match(w, @"SharedSection=(\d+),(\d+),(\d+)", RegexOptions.IgnoreCase);
                if (m.Success) return m.Groups[3].Value + " KB (" + m.Value + ")";
            }
        }
        catch { }
        return "";
    }

    private static void CheckAndEnsureVmwareServices()
    {
        foreach (string sName in new string[] { "VMAuthdService", "VMwareHostd" })
        {
            try
            {
                using (ServiceController sc = new ServiceController(sName))
                {
                    if (sc.Status == ServiceControllerStatus.Running)
                        Log("  [SVC] " + sName + " : RUNNING (OK)", ConsoleColor.DarkGreen);
                    else
                    {
                        Log("  [SVC] " + sName + " : " + sc.Status + " -> mencoba start...", ConsoleColor.Yellow);
                        try { sc.Start(); sc.WaitForStatus(ServiceControllerStatus.Running, TimeSpan.FromSeconds(12)); }
                        catch { }
                    }
                }
            }
            catch { }
        }
    }

    private static int CountRedoLogsInVmDir(string vmxPath)
    {
        try
        {
            string dir = Path.GetDirectoryName(vmxPath);
            if (string.IsNullOrEmpty(dir) || !Directory.Exists(dir)) return 0;
            int cnt = 0;
            foreach (string f in Directory.GetFiles(dir, "*-000*.vmdk", SearchOption.TopDirectoryOnly))
                if (Regex.IsMatch(Path.GetFileName(f), @"-\d{6}\.vmdk$", RegexOptions.IgnoreCase)) cnt++;
            return cnt;
        }
        catch { return 0; }
    }

    private static HashSet<string> GetRunningVmxPaths()
    {
        HashSet<string> set = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        try
        {
            using (ManagementObjectSearcher s = new ManagementObjectSearcher("SELECT CommandLine FROM Win32_Process WHERE Name='vmware-vmx.exe'"))
            {
                foreach (ManagementObject obj in s.Get())
                {
                    string cmd = obj["CommandLine"] as string;
                    if (string.IsNullOrEmpty(cmd)) continue;
                    Match m = Regex.Match(cmd, @"""?([A-Za-z]:\\[^""\r\n]+?\.vmx)""?", RegexOptions.IgnoreCase);
                    if (m.Success)
                    {
                        try { set.Add(Path.GetFullPath(m.Groups[1].Value)); }
                        catch { set.Add(m.Groups[1].Value); }
                    }
                }
            }
        }
        catch { }
        return set;
    }

    private static int CleanupOrphanLocksStrict(List<VmItemInfo> vms, HashSet<string> runningSet)
    {
        HashSet<string> dirs = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        bool anyRunning = (runningSet != null && runningSet.Count > 0);
        foreach (VmItemInfo vm in vms)
        {
            if (runningSet != null && runningSet.Contains(vm.VmxPath)) continue;
            try
            {
                string d = Path.GetDirectoryName(vm.VmxPath);
                if (string.IsNullOrEmpty(d) || !Directory.Exists(d)) continue;
                dirs.Add(d);
                if (!anyRunning)
                {
                    foreach (string vmdk in Directory.GetFiles(d, "*.vmdk", SearchOption.TopDirectoryOnly))
                    {
                        try
                        {
                            if (new FileInfo(vmdk).Length >= 65536) continue;
                            string txt = File.ReadAllText(vmdk, Encoding.UTF8);
                            Match pm = Regex.Match(txt, "parentFileNameHint\\s*=\\s*\"([^\"]+)\"", RegexOptions.IgnoreCase);
                            if (pm.Success)
                            {
                                string hint = pm.Groups[1].Value.Trim();
                                string pFull = Path.IsPathRooted(hint) ? hint : Path.GetFullPath(Path.Combine(d, hint));
                                string pDir = Path.GetDirectoryName(pFull);
                                if (!string.IsNullOrEmpty(pDir) && Directory.Exists(pDir)) dirs.Add(pDir);
                            }
                        }
                        catch { }
                    }
                }
            }
            catch { }
        }
        int removed = 0;
        foreach (string d in dirs)
        {
            try
            {
                foreach (string ld in Directory.GetDirectories(d, "*.lck")) { try { Directory.Delete(ld, true); removed++; } catch { } }
                foreach (string lf in Directory.GetFiles(d, "*.lck")) { try { File.Delete(lf); removed++; } catch { } }
            }
            catch { }
        }
        return removed;
    }

    private static HashSet<IntPtr> SnapshotVisibleWindows()
    {
        HashSet<IntPtr> set = new HashSet<IntPtr>();
        EnumWindows(delegate(IntPtr hWnd, IntPtr lp)
        {
            if (IsWindowVisible(hWnd)) set.Add(hWnd);
            return true;
        }, IntPtr.Zero);
        return set;
    }

    private static bool FindNewlyAppearedPopupMenu(HashSet<IntPtr> beforeWins, out RECT menuRect, out string clsName)
    {
        menuRect = new RECT();
        clsName = "";
        RECT bestRect = new RECT();
        string bestCls = "";
        bool found = false;
        EnumWindows(delegate(IntPtr hWnd, IntPtr lp)
        {
            if (!IsWindowVisible(hWnd)) return true;
            StringBuilder cls = new StringBuilder(64); GetClassName(hWnd, cls, 64);
            string cn = cls.ToString();
            bool isNew = !beforeWins.Contains(hWnd);
            bool isMenuCls = cn.Equals("#32768", StringComparison.Ordinal);
            if (!isNew && !isMenuCls) return true;
            RECT r;
            if (GetWindowRect(hWnd, out r))
            {
                int w = r.Right - r.Left, h = r.Bottom - r.Top;
                if (w >= 80 && w <= 380 && h >= 60 && h <= 280)
                {
                    bestRect = r;
                    bestCls = cn;
                    found = true;
                    return false;
                }
            }
            return true;
        }, IntPtr.Zero);
        menuRect = bestRect;
        clsName = bestCls;
        return found;
    }

    private static bool TryClickUiaSmallThumbnailsMenuItem(int refY)
    {
        try
        {
            AutomationElementCollection menuItems = AutomationElement.RootElement.FindAll(
                TreeScope.Descendants,
                new PropertyCondition(AutomationElement.ControlTypeProperty, ControlType.MenuItem));
            foreach (AutomationElement mi in menuItems)
            {
                string nm = (mi.Current.Name ?? "").Replace("&", "").Trim();
                if (nm.IndexOf("Small", StringComparison.OrdinalIgnoreCase) >= 0)
                {
                    Rect mr = mi.Current.BoundingRectangle;
                    if (!mr.IsEmpty && mr.Width > 20 && mr.Height > 8 && Math.Abs(mr.Top - refY) < 320)
                    {
                        int mx = (int)(mr.Left + mr.Width / 2);
                        int my = (int)(mr.Top + mr.Height / 2);
                        Log("  [VIEW] UIA MenuItem '" + nm + "' ketemu -> klik (" + mx + "," + my + ")!", ConsoleColor.Green);
                        ClickPoint(mx, my);
                        Thread.Sleep(600);
                        return true;
                    }
                }
            }
        }
        catch { }
        return false;
    }

    private static void SwitchFolderTabToSmallThumbnailsUniversal(IntPtr frameHwnd, string targetName)
    {
        FocusWindow(frameHwnd);
        Thread.Sleep(300);
        RECT fr; if (!GetWindowRect(frameHwnd, out fr)) return;
        IntPtr hE, hT, hL; RECT tr, lr; bool hasHdr;
        FindLibraryAndListControls(frameHwnd, out hE, out hT, out tr, out hL, out lr, out hasHdr);

        List<int[]> anchors = new List<int[]>();
        if (hL != IntPtr.Zero && lr.Top > fr.Top + 80)
            anchors.Add(new int[] { lr.Right - 22, lr.Top - 22 });
        anchors.Add(new int[] { fr.Right - 30, fr.Top + 128 });
        anchors.Add(new int[] { fr.Right - 36, fr.Top + 114 });
        anchors.Add(new int[] { fr.Right - 32, fr.Top + 144 });

        foreach (int[] pt in anchors)
        {
            int bx = pt[0], by = pt[1];
            if (bx <= fr.Left + 100 || bx >= fr.Right - 4 || by <= fr.Top + 60 || by >= fr.Top + 210) continue;

            HashSet<IntPtr> before = SnapshotVisibleWindows();
            FocusWindow(frameHwnd);
            ClickPoint(bx, by);
            Thread.Sleep(600);

            // Prioritas 1: UIA exact MenuItem "Small Thumbnails"
            if (TryClickUiaSmallThumbnailsMenuItem(by))
            {
                Log("  [VIEW] OK! '" + targetName + "' diset ke Small Thumbnails via UIA (anchor " + bx + "," + by + ").", ConsoleColor.Green);
                return;
            }

            // Prioritas 2: Universal Diff — tangkap jendela popup APAPUN class-nya yg baru muncul!
            RECT menuRect; string popCls;
            if (FindNewlyAppearedPopupMenu(before, out menuRect, out popCls))
            {
                int mw = menuRect.Right - menuRect.Left;
                int mh = menuRect.Bottom - menuRect.Top;
                // 5 baris sama tinggi: [1] Extra Large (10%), [2] Large (30%), [3] Medium (50%), [4] Small Thumbnails (70%), [5] Details (90%)
                int smallX = menuRect.Left + (mw / 2);
                int smallY = menuRect.Top + (int)Math.Round(mh * 0.70);
                Log(string.Format("  [VIEW] Popup baru terdeteksi [class={0}, rect={1},{2} {3}x{4}] -> klik tepat baris 'Small Thumbnails' ({5},{6})!",
                    popCls, menuRect.Left, menuRect.Top, mw, mh, smallX, smallY), ConsoleColor.Green);
                ClickPoint(smallX, smallY);
                Thread.Sleep(650);
                return;
            }
            Log(string.Format("  [VIEW] Anchor ({0},{1}) belum memunculkan popup menu -> coba anchor berikutnya...", bx, by), ConsoleColor.DarkYellow);
        }
        Log("  [VIEW] WARN: Semua anchor belum memunculkan popup menu untuk '" + targetName + "'.", ConsoleColor.Yellow);
    }

    private static void LoadStrictInventory(
        string explicitFoldersArg, int maxFoldersArg, int targetVmArg,
        out List<FolderGroup> activeGroups,
        out List<VmItemInfo> rootVms,
        out List<string> skippedInfo,
        out List<string> warnings)
    {
        activeGroups = new List<FolderGroup>();
        rootVms = new List<VmItemInfo>();
        skippedInfo = new List<string>();
        warnings = new List<string>();

        Dictionary<string, List<VmItemInfo>> byFolder = new Dictionary<string, List<VmItemInfo>>(StringComparer.OrdinalIgnoreCase);
        string invPath = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), @"VMware\inventory.vmls");
        if (!File.Exists(invPath)) { warnings.Add("inventory.vmls tidak ditemukan: " + invPath); return; }

        Dictionary<string, Dictionary<string, string>> entries = new Dictionary<string, Dictionary<string, string>>(StringComparer.OrdinalIgnoreCase);
        foreach (string rawLine in File.ReadAllLines(invPath, Encoding.Default))
        {
            Match m = Regex.Match(rawLine, @"^(vmlist\d+)\.([A-Za-z0-9_]+)\s*=\s*""(.*)""\s*$");
            if (!m.Success) continue;
            string id = m.Groups[1].Value, key = m.Groups[2].Value, val = m.Groups[3].Value;
            Dictionary<string, string> props;
            if (!entries.TryGetValue(id, out props)) { props = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase); entries[id] = props; }
            props[key] = val;
        }

        Dictionary<string, string> folderIdToName = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        foreach (Dictionary<string, string> props in entries.Values)
        {
            string cfgPath = props.ContainsKey("config") ? props["config"].Trim() : "";
            string typeVal = props.ContainsKey("Type") ? props["Type"].Trim() : "";
            string itemId = props.ContainsKey("ItemID") ? props["ItemID"].Trim() : "";
            string disp = props.ContainsKey("DisplayName") ? props["DisplayName"].Trim() : "";
            string uuid = props.ContainsKey("UUID") ? props["UUID"].Trim() : "";
            bool isFolder = typeVal == "2" || cfgPath.StartsWith("folder", StringComparison.OrdinalIgnoreCase) || uuid.StartsWith("folder:", StringComparison.OrdinalIgnoreCase) || string.IsNullOrEmpty(cfgPath);
            if (isFolder && !string.IsNullOrEmpty(itemId) && !string.IsNullOrEmpty(disp))
                folderIdToName[itemId] = disp;
        }

        HashSet<string> seenVmx = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        foreach (Dictionary<string, string> props in entries.Values)
        {
            string cfgPath = props.ContainsKey("config") ? props["config"].Trim() : "";
            string parentId = props.ContainsKey("ParentID") ? props["ParentID"].Trim() : "";
            string disp = props.ContainsKey("DisplayName") ? props["DisplayName"].Trim() : "";
            if (string.IsNullOrEmpty(cfgPath) || !cfgPath.EndsWith(".vmx", StringComparison.OrdinalIgnoreCase)) continue;
            if (!File.Exists(cfgPath))
            {
                skippedInfo.Add("[MISSING FILE] " + (string.IsNullOrEmpty(disp) ? Path.GetFileNameWithoutExtension(cfgPath) : disp));
                continue;
            }
            string fullPath = cfgPath;
            try { fullPath = Path.GetFullPath(cfgPath); } catch { }
            if (!seenVmx.Add(fullPath)) continue;

            if (string.IsNullOrEmpty(disp)) disp = Path.GetFileNameWithoutExtension(fullPath);
            VmItemInfo item = new VmItemInfo
            {
                VmxPath = fullPath,
                DisplayName = disp,
                RedoLogCount = CountRedoLogsInVmDir(fullPath)
            };
            if (item.RedoLogCount >= 50)
                warnings.Add(string.Format("VM '{0}' punya {1} redo logs (.vmdk snapshot chain) -> berisiko error >100 redo logs!", disp, item.RedoLogCount));

            string folderName;
            if (!string.IsNullOrEmpty(parentId) && folderIdToName.TryGetValue(parentId, out folderName))
            {
                item.FolderName = folderName;
                List<VmItemInfo> lst;
                if (!byFolder.TryGetValue(folderName, out lst)) { lst = new List<VmItemInfo>(); byFolder[folderName] = lst; }
                lst.Add(item);
            }
            else
            {
                item.FolderName = "";
                rootVms.Add(item);
            }
        }

        HashSet<string> explicitSet = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        if (!string.IsNullOrEmpty(explicitFoldersArg))
        {
            foreach (string p in explicitFoldersArg.Split(new char[] { ',', ';', '|' }, StringSplitOptions.RemoveEmptyEntries))
            {
                string pt = p.Trim();
                if (!string.IsNullOrEmpty(pt)) explicitSet.Add(pt);
            }
        }

        List<FolderGroup> candidates = new List<FolderGroup>();
        foreach (KeyValuePair<string, List<VmItemInfo>> kv in byFolder)
        {
            kv.Value.Sort(delegate(VmItemInfo a, VmItemInfo b) { return NaturalCompare(a.DisplayName, b.DisplayName); });
            if (explicitSet.Count > 0)
            {
                if (explicitSet.Contains(kv.Key.Trim()))
                    candidates.Add(new FolderGroup { Name = kv.Key, Vms = kv.Value });
                else
                    skippedInfo.Add(string.Format("Folder '{0}' ({1} VM) [tidak masuk filter -Folders]", kv.Key, kv.Value.Count));
            }
            else
            {
                if (IsIgnoredFolderName(kv.Key))
                {
                    skippedInfo.Add(string.Format("Folder '{0}' ({1} VM) [folder cadangan/nonaktif]", kv.Key, kv.Value.Count));
                    continue;
                }
                candidates.Add(new FolderGroup { Name = kv.Key, Vms = kv.Value });
            }
        }

        candidates.Sort(delegate(FolderGroup a, FolderGroup b)
        {
            int c = b.Vms.Count.CompareTo(a.Vms.Count);
            return c != 0 ? c : NaturalCompare(a.Name, b.Name);
        });

        if (candidates.Count > 0 && rootVms.Count > 0)
            skippedInfo.Add(string.Format("{0} VM tercecer di luar folder (root My Computer) -> 100% DIABAIKAN!", rootVms.Count));

        int rawCandidateCount = candidates.Count;
        List<string> allCandidateSummary = new List<string>();
        foreach (FolderGroup cg in candidates) allCandidateSummary.Add("'" + cg.Name + "' (" + cg.Vms.Count + " VM)");

        if (explicitSet.Count == 0 && maxFoldersArg == 0 && rawCandidateCount >= 3)
        {
            warnings.Add("MULTI-FOLDER GUARD: Terdeteksi " + rawCandidateCount + " folder non-cadangan sekaligus: " +
                string.Join(", ", allCandidateSummary.ToArray()) +
                "! Wajib pilih folder aktif dengan -Folders \"Nama1,Nama2\" agar tidak menyalakan folder yang salah!");
        }

        int capFolders = (maxFoldersArg > 0 && maxFoldersArg <= 2) ? maxFoldersArg : 2;
        if (candidates.Count > capFolders)
        {
            for (int k = capFolders; k < candidates.Count; k++)
                skippedInfo.Add(string.Format("Folder '{0}' ({1} VM) [melebihi batas {2} folder aktif]", candidates[k].Name, candidates[k].Vms.Count, capFolders));
            candidates = candidates.GetRange(0, capFolders);
        }

        if (targetVmArg > 0 && candidates.Count >= 2 && candidates[0].Vms.Count >= targetVmArg)
        {
            skippedInfo.Add(string.Format("Folder '{0}' ({1} VM) [TargetVm={2} sudah tercukupi Folder '{3}']",
                candidates[1].Name, candidates[1].Vms.Count, targetVmArg, candidates[0].Name));
            candidates = candidates.GetRange(0, 1);
        }

        if (candidates.Count == 0 && rootVms.Count > 0)
        {
            rootVms.Sort(delegate(VmItemInfo a, VmItemInfo b) { return NaturalCompare(a.DisplayName, b.DisplayName); });
            List<VmItemInfo> cleanRoots = new List<VmItemInfo>();
            foreach (VmItemInfo r in rootVms)
            {
                if (IsSuspiciousRootVmName(r.DisplayName, r.VmxPath))
                    skippedInfo.Add(string.Format("VM '{0}' di My Computer [nama cadangan/00/master -> DIABAIKAN!]", r.DisplayName));
                else
                    cleanRoots.Add(r);
            }
            rootVms = cleanRoots;
        }

        activeGroups = candidates;
    }

    private static List<IntPtr> FindVmwareWindows()
    {
        List<IntPtr> list = new List<IntPtr>();
        HashSet<uint> pids = new HashSet<uint>();
        foreach (Process p in Process.GetProcessesByName("vmware"))
        {
            try { pids.Add((uint)p.Id); } catch { } finally { try { p.Dispose(); } catch { } }
        }
        if (pids.Count == 0) return list;
        EnumWindows(delegate(IntPtr hWnd, IntPtr lp)
        {
            if (!IsWindowVisible(hWnd)) return true;
            uint pid; GetWindowThreadProcessId(hWnd, out pid);
            if (!pids.Contains(pid)) return true;
            StringBuilder sb = new StringBuilder(256); GetWindowText(hWnd, sb, 256);
            if (sb.ToString().IndexOf("VMware Workstation", StringComparison.OrdinalIgnoreCase) < 0) return true;
            RECT r; if (GetWindowRect(hWnd, out r) && (r.Right - r.Left) >= 300 && (r.Bottom - r.Top) >= 250) list.Add(hWnd);
            return true;
        }, IntPtr.Zero);
        return list;
    }

    private static string DismissAnyVmwarePopupIfPresent()
    {
        string found = "";
        HashSet<uint> vmwPids = new HashSet<uint>();
        foreach (string pn in new string[] { "vmware", "vmware-vmx" })
        {
            foreach (Process p in Process.GetProcessesByName(pn))
            {
                try { vmwPids.Add((uint)p.Id); } catch { } finally { try { p.Dispose(); } catch { } }
            }
        }
        EnumWindows(delegate(IntPtr hWnd, IntPtr lp)
        {
            if (!IsWindowVisible(hWnd)) return true;
            StringBuilder cls = new StringBuilder(64); GetClassName(hWnd, cls, 64);
            if (!cls.ToString().Equals("#32770", StringComparison.Ordinal)) return true;
            uint pid; GetWindowThreadProcessId(hWnd, out pid);
            StringBuilder title = new StringBuilder(256); GetWindowText(hWnd, title, 256);
            string t = title.ToString();
            if (!vmwPids.Contains(pid) && t.IndexOf("VMware", StringComparison.OrdinalIgnoreCase) < 0) return true;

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
                    if (cid == 1 || clean.Equals("OK", StringComparison.OrdinalIgnoreCase)) okBtn = ch;
                }
                return true;
            }, IntPtr.Zero);

            found = "[" + t + "] " + body.ToString().Trim();
            if (okBtn != IntPtr.Zero) PostMessage(hWnd, 0x0111, (IntPtr)1, okBtn);
            else PostMessage(hWnd, 0x0010, IntPtr.Zero, IntPtr.Zero);
            return false;
        }, IntPtr.Zero);
        return found;
    }

    private static void CloseEmptyVmwareAndResetSession(Rectangle wa, bool twoWindows, int w1Width)
    {
        if (Process.GetProcessesByName("vmware-vmx").Length > 0) return;
        foreach (IntPtr h in FindVmwareWindows())
        {
            try { PostMessage(h, 0x0010, IntPtr.Zero, IntPtr.Zero); } catch { }
        }
        for (int w = 0; w < 12; w++)
        {
            if (Process.GetProcessesByName("vmware").Length == 0) break;
            Thread.Sleep(400);
        }
        if (Process.GetProcessesByName("vmware-vmx").Length == 0)
        {
            foreach (Process p in Process.GetProcessesByName("vmware"))
            {
                try { p.Kill(); p.WaitForExit(2500); } catch { }
                finally { try { p.Dispose(); } catch { } }
            }
            Thread.Sleep(600);
        }

        try
        {
            string prefPath = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), @"VMware\preferences.ini");
            List<string> kept = new List<string>();
            if (File.Exists(prefPath))
            {
                foreach (string raw in File.ReadAllLines(prefPath, Encoding.Default))
                {
                    string t = raw.Trim();
                    if (t.StartsWith("pref.ws.session.", StringComparison.OrdinalIgnoreCase) ||
                        t.StartsWith("pref.ws.openedObj", StringComparison.OrdinalIgnoreCase) ||
                        t.StartsWith("pref.openedObj", StringComparison.OrdinalIgnoreCase) ||
                        t.StartsWith("pref.autoFit =", StringComparison.OrdinalIgnoreCase) ||
                        t.StartsWith("pref.autoFit=", StringComparison.OrdinalIgnoreCase))
                        continue;
                    kept.Add(raw);
                }
            }
            else
            {
                Directory.CreateDirectory(Path.GetDirectoryName(prefPath));
                kept.Add(".encoding = \"windows-1252\"");
            }

            int w1 = twoWindows ? w1Width : wa.Width;
            // MATIKAN Autofit Window (pref.autoFit = FALSE) agar VM yg menjalankan PB 1024x768 TIDAK menciutkan jendela VMware!
            kept.Add("pref.autoFit = \"FALSE\"");
            kept.Add("pref.ws.session.window.count = \"1\"");
            kept.Add("pref.ws.session.window0.tab.count = \"0\"");
            kept.Add("pref.ws.session.window0.sidebar = \"TRUE\"");
            kept.Add("pref.ws.session.window0.sidebar.width = \"220\"");
            kept.Add("pref.ws.session.window0.statusBar = \"TRUE\"");
            kept.Add("pref.ws.session.window0.tabs = \"TRUE\"");
            kept.Add("pref.ws.session.window0.thumbnailBar = \"FALSE\"");
            kept.Add("pref.ws.session.window0.maximized = \"FALSE\"");
            kept.Add("pref.ws.session.window0.placement.left = \"" + wa.Left + "\"");
            kept.Add("pref.ws.session.window0.placement.top = \"" + wa.Top + "\"");
            kept.Add("pref.ws.session.window0.placement.right = \"" + (wa.Left + w1) + "\"");
            kept.Add("pref.ws.session.window0.placement.bottom = \"" + (wa.Top + wa.Height) + "\"");

            string tmp = prefPath + ".tmp";
            File.WriteAllLines(tmp, kept.ToArray(), Encoding.Default);
            File.Copy(tmp, prefPath, true);
            File.Delete(tmp);
            Log("  [OK] Session preferences.ini direset bersih (0 tab lama, Autofit Window=OFF, posisi Jendela 1 siap).", ConsoleColor.Green);
        }
        catch (Exception ex)
        {
            Log("  [WARN] Reset preferences.ini: " + ex.Message, ConsoleColor.Yellow);
        }
    }

    private static void FocusWindow(IntPtr hWnd)
    {
        if (IsIconic(hWnd)) ShowWindow(hWnd, 9);
        BringWindowToTop(hWnd);
        SetForegroundWindow(hWnd);
        Thread.Sleep(250);
    }

    private static void ClickPoint(int x, int y)
    {
        SetCursorPos(x, y);
        Thread.Sleep(90);
        mouse_event(0x0002, 0, 0, 0, UIntPtr.Zero);
        Thread.Sleep(70);
        mouse_event(0x0004, 0, 0, 0, UIntPtr.Zero);
    }

    private static void DoubleClickPoint(int x, int y)
    {
        ClickPoint(x, y);
        Thread.Sleep(80);
        ClickPoint(x, y);
    }

    private static void FindLibraryAndListControls(
        IntPtr frameHwnd,
        out IntPtr hEdit, out IntPtr hTree, out RECT treeRect,
        out IntPtr hList, out RECT listRect, out bool hasVisibleListHeader)
    {
        hEdit = IntPtr.Zero; hTree = IntPtr.Zero; treeRect = new RECT();
        hList = IntPtr.Zero; listRect = new RECT(); hasVisibleListHeader = false;
        IntPtr fE = IntPtr.Zero, fT = IntPtr.Zero, fL = IntPtr.Zero;
        RECT fTr = new RECT(), fLr = new RECT();
        bool fHdr = false;
        RECT fr; if (!GetWindowRect(frameHwnd, out fr)) return;

        EnumChildWindows(frameHwnd, delegate(IntPtr child, IntPtr lp)
        {
            if (!IsWindowVisible(child)) return true;
            StringBuilder sc = new StringBuilder(64); GetClassName(child, sc, 64);
            string cls = sc.ToString();
            RECT cr; if (!GetWindowRect(child, out cr)) return true;
            int w = cr.Right - cr.Left, h = cr.Bottom - cr.Top;
            if (fE == IntPtr.Zero && cls.Equals("Edit", StringComparison.OrdinalIgnoreCase) && cr.Left < fr.Left + 260 && cr.Top < fr.Top + 220 && w >= 50)
                fE = child;
            else if (fT == IntPtr.Zero && cls.Equals("SysTreeView32", StringComparison.OrdinalIgnoreCase) && cr.Left < fr.Left + 260 && h >= 100)
            { fT = child; fTr = cr; }
            else if (cls.Equals("SysListView32", StringComparison.OrdinalIgnoreCase) && w >= 140 && h >= 100)
            {
                if (fL == IntPtr.Zero || (w * h) > ((fLr.Right - fLr.Left) * (fLr.Bottom - fLr.Top)))
                { fL = child; fLr = cr; }
            }
            else if (cls.Equals("SysHeader32", StringComparison.OrdinalIgnoreCase) && w >= 100 && h >= 10)
                fHdr = true;
            return true;
        }, IntPtr.Zero);

        hEdit = fE; hTree = fT; treeRect = fTr;
        hList = fL; listRect = fLr; hasVisibleListHeader = fHdr;
    }

    private static bool TryClickLibraryToolbarButton(IntPtr frameHwnd)
    {
        try
        {
            AutomationElement win = AutomationElement.FromHandle(frameHwnd);
            if (win == null) return false;
            RECT fr; if (!GetWindowRect(frameHwnd, out fr)) return false;
            AutomationElementCollection btns = win.FindAll(TreeScope.Descendants,
                new PropertyCondition(AutomationElement.ControlTypeProperty, ControlType.Button));
            foreach (AutomationElement b in btns)
            {
                string nm = (b.Current.Name ?? "").Trim();
                if (nm.IndexOf("Library", StringComparison.OrdinalIgnoreCase) >= 0 &&
                    nm.IndexOf("Close", StringComparison.OrdinalIgnoreCase) < 0)
                {
                    Rect br = b.Current.BoundingRectangle;
                    if (!br.IsEmpty && br.Width >= 12 && br.Height >= 12 && br.Top >= fr.Top && br.Top <= fr.Top + 120)
                    {
                        ClickPoint((int)(br.Left + br.Width / 2), (int)(br.Top + br.Height / 2));
                        Thread.Sleep(650);
                        return true;
                    }
                }
            }
        }
        catch { }
        return false;
    }

    private static bool TryClickExistingFolderTab(IntPtr frameHwnd, string targetName)
    {
        try
        {
            AutomationElement win = AutomationElement.FromHandle(frameHwnd);
            if (win == null) return false;
            AutomationElementCollection tabs = win.FindAll(TreeScope.Descendants,
                new PropertyCondition(AutomationElement.ControlTypeProperty, ControlType.TabItem));
            foreach (AutomationElement tab in tabs)
            {
                string nm = (tab.Current.Name ?? "").Trim();
                if (nm.Equals(targetName, StringComparison.OrdinalIgnoreCase))
                {
                    Rect tr = tab.Current.BoundingRectangle;
                    if (!tr.IsEmpty && tr.Width > 10 && tr.Height > 8)
                    {
                        ClickPoint((int)(tr.Left + tr.Width / 2), (int)(tr.Top + tr.Height / 2));
                        Thread.Sleep(600);
                        return true;
                    }
                }
            }
        }
        catch { }
        return false;
    }

    private static bool EnsureLibraryVisible(IntPtr frameHwnd, bool wantOpen)
    {
        IntPtr hE, hT, hL; RECT tr, lr; bool hdr;
        FindLibraryAndListControls(frameHwnd, out hE, out hT, out tr, out hL, out lr, out hdr);
        if ((hT != IntPtr.Zero || hE != IntPtr.Zero) == wantOpen) return true;

        for (int tries = 1; tries <= 3; tries++)
        {
            FocusWindow(frameHwnd);
            // Klik aman di title bar atas agar keyboard focus TIDAK ditelan oleh layar VM aktif (seperti VM 27 TB)!
            RECT fr;
            if (GetWindowRect(frameHwnd, out fr))
            {
                ClickPoint(fr.Left + Math.Min(180, (fr.Right - fr.Left) / 3), fr.Top + 14);
                Thread.Sleep(180);
            }

            // Prioritas 1: Klik tombol native Toolbar "Show or hide the Library" (100% kebal VM keyboard grab!)
            if (TryClickLibraryToolbarButton(frameHwnd))
            {
                FindLibraryAndListControls(frameHwnd, out hE, out hT, out tr, out hL, out lr, out hdr);
                if ((hT != IntPtr.Zero || hE != IntPtr.Zero) == wantOpen) return true;
            }

            // Prioritas 2: Kirim F9 setelah title bar aktif
            FocusWindow(frameHwnd);
            SendKeys.SendWait("{F9}");
            Thread.Sleep(750);
            FindLibraryAndListControls(frameHwnd, out hE, out hT, out tr, out hL, out lr, out hdr);
            if ((hT != IntPtr.Zero || hE != IntPtr.Zero) == wantOpen) return true;
        }
        return false;
    }

    // FIX v7.5: Anti-Squish lebar sementara (>=760px) -> tombol Library UIA kebal VM -> pilih Folder + verifikasi SysListView32 -> Small Thumb -> Final Edge-to-Edge Resize!
    private static bool SelectFolderAndEnsureSmallThumbnails(IntPtr frameHwnd, string folderName, int finalX, int finalY, int finalW, int finalH, Rectangle wa)
    {
        string targetName = string.IsNullOrEmpty(folderName) ? "My Computer" : folderName.Trim();
        FocusWindow(frameHwnd);
        if (IsIconic(frameHwnd) || IsZoomed(frameHwnd)) ShowWindow(frameHwnd, 9);

        // Lebarkan sementara jika jendela terlalu sempit (<760px, mis. Jendela 2 di layar 1366px) agar Library & Folder Tree tidak tergencet / menu tidak kolaps ke 'Workstation'!
        int workW = Math.Min(wa.Width, Math.Max(finalW, 760));
        int workX = Math.Max(wa.Left, Math.Min(finalX, wa.Right - workW));
        MoveWindow(frameHwnd, workX, finalY, workW, finalH, true);
        Thread.Sleep(450);

        IntPtr hE, hT, hL; RECT tr, lr; bool hasHdr;
        bool folderOpened = false;

        // Jalur cepat: jika tab Folder target sudah ada di Tab Bar -> langsung klik!
        if (TryClickExistingFolderTab(frameHwnd, targetName))
        {
            FindLibraryAndListControls(frameHwnd, out hE, out hT, out tr, out hL, out lr, out hasHdr);
            if (hL != IntPtr.Zero)
            {
                folderOpened = true;
                Log("  [TAB] Langsung klik tab folder '" + targetName + "' yang sudah terbuka.", ConsoleColor.Green);
            }
        }

        if (!folderOpened)
        {
            EnsureLibraryVisible(frameHwnd, true);
            Thread.Sleep(550);

            FindLibraryAndListControls(frameHwnd, out hE, out hT, out tr, out hL, out lr, out hasHdr);

            // Bersihkan kotak search Library jika ada teks tersisa
            if (hE != IntPtr.Zero)
            {
                RECT er;
                if (GetWindowRect(hE, out er))
                {
                    ClickPoint(er.Left + 40, (er.Top + er.Bottom) / 2);
                    Thread.Sleep(120);
                    SendKeys.SendWait("^a{BACKSPACE}");
                    Thread.Sleep(250);
                }
            }

            for (int attempt = 1; attempt <= 3 && !folderOpened; attempt++)
            {
                try
                {
                    if (hT == IntPtr.Zero)
                    {
                        EnsureLibraryVisible(frameHwnd, true);
                        Thread.Sleep(500);
                        FindLibraryAndListControls(frameHwnd, out hE, out hT, out tr, out hL, out lr, out hasHdr);
                    }
                    AutomationElement win = AutomationElement.FromHandle(frameHwnd);
                    AutomationElement tree = (hT != IntPtr.Zero) ? AutomationElement.FromHandle(hT) : win.FindFirst(TreeScope.Descendants, new PropertyCondition(AutomationElement.ControlTypeProperty, ControlType.Tree));
                    if (tree == null)
                    {
                        Log("  [WARN] Library Tree belum ketemu untuk '" + targetName + "' (attempt " + attempt + "/3)...", ConsoleColor.Yellow);
                        Thread.Sleep(700);
                        continue;
                    }

                    // 1) Pastikan "My Computer" di-EXPAND (UIA Expand + fallback DoubleClick jika masih Collapsed!)
                    AutomationElementCollection items0 = tree.FindAll(TreeScope.Descendants, new PropertyCondition(AutomationElement.ControlTypeProperty, ControlType.TreeItem));
                    if (!targetName.Equals("My Computer", StringComparison.OrdinalIgnoreCase))
                    {
                        foreach (AutomationElement it0 in items0)
                        {
                            if ((it0.Current.Name ?? "").Trim().Equals("My Computer", StringComparison.OrdinalIgnoreCase))
                            {
                                object ecPat;
                                if (it0.TryGetCurrentPattern(ExpandCollapsePattern.Pattern, out ecPat))
                                {
                                    try
                                    {
                                        ExpandCollapsePattern ecp = (ExpandCollapsePattern)ecPat;
                                        if (ecp.Current.ExpandCollapseState == ExpandCollapseState.Collapsed)
                                        {
                                            ecp.Expand();
                                            Thread.Sleep(550);
                                            if (ecp.Current.ExpandCollapseState == ExpandCollapseState.Collapsed)
                                            {
                                                Rect mcR = it0.Current.BoundingRectangle;
                                                if (!mcR.IsEmpty && mcR.Width > 4)
                                                {
                                                    DoubleClickPoint((int)(mcR.Left + Math.Min(35, mcR.Width / 2)), (int)(mcR.Top + mcR.Height / 2));
                                                    Thread.Sleep(600);
                                                }
                                            }
                                        }
                                    }
                                    catch { }
                                }
                                break;
                            }
                        }
                    }

                    // 2) Cari exact folder target di Library Tree
                    AutomationElementCollection items = tree.FindAll(TreeScope.Descendants, new PropertyCondition(AutomationElement.ControlTypeProperty, ControlType.TreeItem));
                    AutomationElement matched = null;
                    foreach (AutomationElement it in items)
                    {
                        if ((it.Current.Name ?? "").Trim().Equals(targetName, StringComparison.OrdinalIgnoreCase)) { matched = it; break; }
                    }
                    if (matched != null)
                    {
                        object patObj;
                        if (matched.TryGetCurrentPattern(ScrollItemPattern.Pattern, out patObj))
                            try { ((ScrollItemPattern)patObj).ScrollIntoView(); Thread.Sleep(200); } catch { }
                        if (matched.TryGetCurrentPattern(SelectionItemPattern.Pattern, out patObj))
                            try { ((SelectionItemPattern)patObj).Select(); Thread.Sleep(200); } catch { }
                        Rect br = matched.Current.BoundingRectangle;
                        if (!br.IsEmpty && br.Width > 4 && br.Height > 4)
                        {
                            int cx = (int)(br.Left + Math.Min(35, br.Width / 2));
                            int cy = (int)(br.Top + br.Height / 2);
                            ClickPoint(cx, cy);
                            Thread.Sleep(850);
                            FindLibraryAndListControls(frameHwnd, out hE, out hT, out tr, out hL, out lr, out hasHdr);
                            if (hL == IntPtr.Zero)
                            {
                                // Jika 1x klik masih di Home/VM tab -> tekan Enter & DoubleClick pada item folder!
                                SendKeys.SendWait("{ENTER}");
                                Thread.Sleep(450);
                                DoubleClickPoint(cx, cy);
                                Thread.Sleep(850);
                                FindLibraryAndListControls(frameHwnd, out hE, out hT, out tr, out hL, out lr, out hasHdr);
                            }
                        }
                        if (hL != IntPtr.Zero)
                        {
                            folderOpened = true;
                            Log("  [TAB] OK! Folder '" + targetName + "' terbuka aktif (attempt " + attempt + ").", ConsoleColor.Green);
                        }
                        else
                        {
                            Log("  [WARN] Klik folder '" + targetName + "' belum membuka daftar VM (attempt " + attempt + "/3) -> retry...", ConsoleColor.Yellow);
                            Thread.Sleep(600);
                        }
                    }
                    else
                    {
                        Log("  [WARN] Folder '" + targetName + "' belum muncul di Tree (attempt " + attempt + "/3)...", ConsoleColor.Yellow);
                        Thread.Sleep(800);
                    }
                }
                catch (Exception ex)
                {
                    Log("  [WARN] SelectFolder '" + targetName + "': " + ex.Message, ConsoleColor.Yellow);
                }
            }
        }

        // 3) Tutup Library agar layar penuh untuk thumbnail -> paksa Small Thumbnails -> baru snap ke ukuran final edge-to-edge!
        EnsureLibraryVisible(frameHwnd, false);
        Thread.Sleep(350);
        if (folderOpened)
            SwitchFolderTabToSmallThumbnailsUniversal(frameHwnd, targetName);
        else
            Log("  [WARN] Folder '" + targetName + "' belum berhasil terbuka -> skip klik Small Thumbnails agar tidak salah klik di tab lain.", ConsoleColor.Yellow);

        MoveWindow(frameHwnd, finalX, finalY, finalW, finalH, true);
        Thread.Sleep(300);
        return folderOpened;
    }

    private static int RunVmrunCommand(string vmrunExe, string args, int timeoutMs, out string combinedOut)
    {
        combinedOut = "";
        try
        {
            ProcessStartInfo psi = new ProcessStartInfo
            {
                FileName = vmrunExe,
                Arguments = args,
                UseShellExecute = false,
                CreateNoWindow = true,
                RedirectStandardOutput = true,
                RedirectStandardError = true
            };
            using (Process p = Process.Start(psi))
            {
                string so = p.StandardOutput.ReadToEnd();
                string se = p.StandardError.ReadToEnd();
                if (!p.WaitForExit(timeoutMs))
                {
                    try { p.Kill(); } catch { }
                    combinedOut = "TIMEOUT " + (timeoutMs / 1000) + "s";
                    return -99;
                }
                combinedOut = (so + " " + se).Trim();
                return p.ExitCode;
            }
        }
        catch (Exception ex)
        {
            combinedOut = "EX: " + ex.Message;
            return -1;
        }
    }

    private static int StartVmListStaggered(
        string vmrunExe, List<VmItemInfo> list, string startMode,
        int delaySec, int roomDelaySec, int globalStartIdx, int globalTotal,
        List<VmItemInfo> failedOut)
    {
        int ok = 0;
        for (int i = 0; i < list.Count; i++)
        {
            VmItemInfo vm = list[i];
            int num = globalStartIdx + i + 1;

            string popB = DismissAnyVmwarePopupIfPresent();
            if (!string.IsNullOrEmpty(popB)) Log("  [POPUP AUTO-DISMISSED]: " + popB, ConsoleColor.Yellow);

            HashSet<string> liveNow = GetRunningVmxPaths();
            if (liveNow.Contains(vm.VmxPath))
            {
                Log(string.Format("  [{0}/{1}] {2} -> SUDAH NYALA (skip)", num, globalTotal, vm.DisplayName), ConsoleColor.DarkGreen);
                ok++;
                continue;
            }

            bool startedThis = false;
            for (int attempt = 1; attempt <= 2; attempt++)
            {
                string outTxt;
                int ec = RunVmrunCommand(vmrunExe, string.Format("-T ws start \"{0}\" {1}", vm.VmxPath, startMode), 45000, out outTxt);
                if (ec == 0 && outTxt.IndexOf("Error:", StringComparison.OrdinalIgnoreCase) < 0)
                {
                    startedThis = true;
                    ok++;
                    Log(string.Format("  [{0}/{1}] OK! {2} menyala ({3}){4}",
                        num, globalTotal, vm.DisplayName, startMode, attempt > 1 ? " [retry #2]" : ""), ConsoleColor.Green);
                    break;
                }
                else
                {
                    string popE = DismissAnyVmwarePopupIfPresent();
                    if (!string.IsNullOrEmpty(popE)) Log("    [POPUP]: " + popE, ConsoleColor.Yellow);
                    Log(string.Format("  [{0}/{1}] WARN {2} ({3}, attempt {4}/2, exit={5}): {6}",
                        num, globalTotal, vm.DisplayName, startMode, attempt, ec, outTxt), ConsoleColor.Yellow);
                    if (attempt < 2)
                    {
                        Log("    -> istirahat 10 detik lalu retry 1x khusus VM ini...", ConsoleColor.DarkYellow);
                        Thread.Sleep(10000);
                    }
                }
            }
            if (!startedThis) failedOut.Add(vm);

            if (num < globalTotal)
            {
                if (num % 9 == 0)
                {
                    Log(string.Format("  --- Selesai {0} VM (Room #{1}) -> jeda napas {2} detik agar VMAuthdService & patch PB adem ---",
                        num, num / 9, roomDelaySec), ConsoleColor.Cyan);
                    Thread.Sleep(roomDelaySec * 1000);
                }
                else
                {
                    Thread.Sleep(delaySec * 1000);
                }
            }
        }
        return ok;
    }

    public static void RunTest(bool dryRun, bool fixViewOnly, string foldersArg, int maxFoldersArg, int targetVmArg, int delaySec, int roomDelaySec, bool noPrompt)
    {
        try { SetProcessDPIAware(); } catch { }
        if (delaySec < 2) delaySec = 2;
        if (roomDelaySec < 5) roomDelaySec = 5;

        string hostDir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments), @"VMwareBot\Host");
        Directory.CreateDirectory(hostDir);
        _logPath = Path.Combine(hostDir, "open_vm_v75_test.log");
        try { File.WriteAllText(_logPath, "=== TEST OPEN VM v7.5 STARTED " + DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss") + " ===" + Environment.NewLine, Encoding.UTF8); } catch { }

        string vmwExe = FindVmwareExe();
        string vmrunExe = !string.IsNullOrEmpty(vmwExe) ? Path.Combine(Path.GetDirectoryName(vmwExe), "vmrun.exe") : "";
        string vmwVer; int vmwMaj;
        DetectVmwareVersion(out vmwVer, out vmwMaj);
        bool isAdmin = IsRunningAsAdmin();
        string heapInfo = ReadNonInteractiveDesktopHeapInfo();

        List<FolderGroup> folders;
        List<VmItemInfo> rootVms;
        List<string> skipped;
        List<string> warnings;
        LoadStrictInventory(foldersArg, maxFoldersArg, targetVmArg, out folders, out rootVms, out skipped, out warnings);

        bool isVmw10 = (vmwMaj > 0 && vmwMaj <= 10);
        bool need2Win = (!isVmw10) && (folders.Count >= 2);

        List<List<VmItemInfo>> windowsVms = new List<List<VmItemInfo>>();
        List<string> windowFolderNames = new List<string>();
        List<VmItemInfo> allTargetVms = new List<VmItemInfo>();

        if (folders.Count > 0)
        {
            if (need2Win)
            {
                windowsVms.Add(folders[0].Vms);
                windowFolderNames.Add(folders[0].Name);
                windowsVms.Add(folders[1].Vms);
                windowFolderNames.Add(folders[1].Name);
                allTargetVms.AddRange(folders[0].Vms);
                allTargetVms.AddRange(folders[1].Vms);
            }
            else
            {
                List<VmItemInfo> combined = new List<VmItemInfo>();
                foreach (FolderGroup fg in folders) combined.AddRange(fg.Vms);
                windowsVms.Add(combined);
                windowFolderNames.Add(folders[0].Name);
                allTargetVms.AddRange(combined);
            }
        }
        else if (rootVms.Count > 0)
        {
            windowsVms.Add(rootVms);
            windowFolderNames.Add("");
            allTargetVms.AddRange(rootVms);
        }

        if (!isVmw10 && windowsVms.Count == 1 && windowsVms[0].Count > 28)
            warnings.Add("BATAS VMWARE 12: Jendela 1 berisi " + windowsVms[0].Count + " VM (>28 batas max 1 jendela VMware 12)! Wajib bagi ke 2 folder!");

        HashSet<string> runningNowSet = GetRunningVmxPaths();
        List<VmItemInfo> w1ToStart = new List<VmItemInfo>();
        List<VmItemInfo> w2ToStart = new List<VmItemInfo>();
        int alreadyOnTargetCount = 0;
        if (windowsVms.Count >= 1)
        {
            foreach (VmItemInfo v in windowsVms[0])
            {
                if (runningNowSet.Contains(v.VmxPath)) alreadyOnTargetCount++;
                else w1ToStart.Add(v);
            }
        }
        if (windowsVms.Count >= 2)
        {
            foreach (VmItemInfo v in windowsVms[1])
            {
                if (runningNowSet.Contains(v.VmxPath)) alreadyOnTargetCount++;
                else w2ToStart.Add(v);
            }
        }
        int totalToStart = w1ToStart.Count + w2ToStart.Count;

        Rectangle wa = Screen.PrimaryScreen.WorkingArea;
        if (wa.Width < 800 || wa.Height < 500) wa = new Rectangle(0, 0, 1920, 1040);

        // Resize proporsional otomatis mengikuti rasio jumlah VM Folder 1 : Folder 2 (batas nyaman 50% - 70% kiri, jendela kanan min 420px di layar kecil)!
        double leftRatio = 1.0;
        if (windowsVms.Count == 2)
        {
            double tot2 = Math.Max(1.0, windowsVms[0].Count + windowsVms[1].Count);
            leftRatio = Math.Max(0.50, Math.Min(0.70, windowsVms[0].Count / tot2));
        }
        int w1Width = (windowsVms.Count == 2) ? (int)Math.Round(wa.Width * leftRatio) : wa.Width;
        int w2Width = wa.Width - w1Width;
        if (windowsVms.Count == 2 && w2Width < 420 && wa.Width >= 900)
        {
            w2Width = 420;
            w1Width = wa.Width - w2Width;
            leftRatio = (double)w1Width / wa.Width;
        }

        Log("[1/6] Versi VMware   : " + vmwVer + " | Admin=" + (isAdmin ? "YA" : "TIDAK") + (string.IsNullOrEmpty(heapInfo) ? "" : (" | Heap=" + heapInfo)), isAdmin ? ConsoleColor.Cyan : ConsoleColor.Yellow);
        if (!isAdmin)
            Log("      [TIP ADMIN]    : PowerShell non-Admin -> jika VMware 'Run as Admin', tombol Small Thumbnails & Resize bisa tertahan. Disarankan Run as Administrator!", ConsoleColor.Yellow);
        Log("      Strategi v7.5  : " + (windowsVms.Count == 2 ? ("2 Jendela proporsional " + (int)Math.Round(leftRatio * 100) + "%|" + (100 - (int)Math.Round(leftRatio * 100)) + "% (Autofit=OFF, J1=GUI, J2=-n kosong+nogui)") : "1 Jendela Full (Autofit=OFF, GUI 1-per-1)") + " | jeda " + delaySec + "s/VM, " + roomDelaySec + "s/9 VM", ConsoleColor.Cyan);
        Log(string.Format("      Status Saat Ini: {0} VM menyala | {1}/{2} target ON | {3} target akan dinyalakan",
            runningNowSet.Count, alreadyOnTargetCount, allTargetVms.Count, totalToStart), ConsoleColor.Cyan);

        Log("[2/6] Daftar VM TARGET (STRICT LIBRARY-ONLY):", ConsoleColor.Green);
        for (int wi = 0; wi < windowsVms.Count; wi++)
        {
            string fLbl = string.IsNullOrEmpty(windowFolderNames[wi]) ? "My Computer" : ("Folder '" + windowFolderNames[wi] + "'");
            Log(string.Format("      + Jendela {0} [{1}] : {2} VM", wi + 1, fLbl, windowsVms[wi].Count), ConsoleColor.Green);
            List<string> nms = new List<string>();
            foreach (VmItemInfo v in windowsVms[wi])
                nms.Add(v.DisplayName + (runningNowSet.Contains(v.VmxPath) ? "(ON)" : ""));
            Log("        " + string.Join(", ", nms.ToArray()), ConsoleColor.DarkGray);
        }
        if (skipped.Count > 0)
        {
            Log("      [DIABAIKAN / 100% TIDAK DISENTUH]:", ConsoleColor.Yellow);
            foreach (string s in skipped) Log("        - " + s, ConsoleColor.Yellow);
        }
        if (warnings.Count > 0)
        {
            Log("      [PERINGATAN]:", ConsoleColor.Red);
            foreach (string w in warnings) Log("        ! " + w, ConsoleColor.Red);
        }
        Log("      Log Detail     : " + _logPath, ConsoleColor.DarkGray);

        // MODE CEPAT -FixViewOnly: langsung pindah ke Tab Folder + Small Thumbnails + Resize rapat edge-to-edge (0 restart VM!)
        if (fixViewOnly)
        {
            Log(string.Format("\n[FIX-VIEW-ONLY v7.5] Menata Tab Folder + Small Thumbnails + Resize rapat ({0}% | {1}%) tanpa sentuh VM...",
                (int)Math.Round(leftRatio * 100), 100 - (int)Math.Round(leftRatio * 100)), ConsoleColor.Cyan);
            List<IntPtr> openWins = FindVmwareWindows();
            openWins.Sort(delegate(IntPtr a, IntPtr b) { RECT ra, rb; GetWindowRect(a, out ra); GetWindowRect(b, out rb); return ra.Left.CompareTo(rb.Left); });
            if (openWins.Count >= 2 && windowsVms.Count >= 2)
            {
                SelectFolderAndEnsureSmallThumbnails(openWins[0], windowFolderNames[0], wa.Left, wa.Top, w1Width, wa.Height, wa);
                SelectFolderAndEnsureSmallThumbnails(openWins[1], windowFolderNames[1], wa.Left + w1Width, wa.Top, w2Width, wa.Height, wa);
                Thread.Sleep(1000);
                MoveWindow(openWins[0], wa.Left, wa.Top, w1Width, wa.Height, true);
                MoveWindow(openWins[1], wa.Left + w1Width, wa.Top, w2Width, wa.Height, true);
            }
            else if (openWins.Count >= 1)
            {
                SelectFolderAndEnsureSmallThumbnails(openWins[0], windowFolderNames.Count > 0 ? windowFolderNames[0] : "My Computer", wa.Left, wa.Top, wa.Width, wa.Height, wa);
                Thread.Sleep(800);
                MoveWindow(openWins[0], wa.Left, wa.Top, wa.Width, wa.Height, true);
            }
            else
            {
                Log("  [WARN] Tidak ada jendela VMware yang terbuka.", ConsoleColor.Yellow);
            }
            Log("[SELESAI FIX-VIEW-ONLY]", ConsoleColor.Green);
            return;
        }

        if (dryRun)
        {
            Log("\n[DRY-RUN SELESAI] 0 VM dinyalakan.", ConsoleColor.Cyan);
            return;
        }
        if (allTargetVms.Count == 0) { Log("[ERROR] Tidak ada VM target di inventory.vmls!", ConsoleColor.Red); return; }
        if (string.IsNullOrEmpty(vmwExe) || !File.Exists(vmrunExe)) { Log("[ERROR] vmware.exe / vmrun.exe tidak ditemukan!", ConsoleColor.Red); return; }
        if (allTargetVms.Count > 36 && string.IsNullOrEmpty(foldersArg))
        {
            Log("[STOP AMAN - HARD CAP 36 VM] Total VM terdeteksi " + allTargetVms.Count + " (>36)! Gunakan parameter -Folders \"NamaFolder\" agar tidak salah menyalakan folder!", ConsoleColor.Red);
            return;
        }
        bool hasMultiFolderWarn = warnings.Exists(delegate(string s) { return s.StartsWith("MULTI-FOLDER GUARD"); });
        if (hasMultiFolderWarn && string.IsNullOrEmpty(foldersArg))
        {
            Log("[STOP AMAN - MULTI FOLDER] PC ini punya >=3 folder aktif. Jalankan ulang dengan -Folders \"NamaFolder1,NamaFolder2\" agar 100% sesuai!", ConsoleColor.Red);
            return;
        }
        if (!isVmw10 && windowsVms.Count == 1 && windowsVms[0].Count > 28)
        {
            Log("[STOP AMAN] Jumlah VM 1 jendela > 28 batas keras VMware 12. Bagi ke 2 folder dulu!", ConsoleColor.Red);
            return;
        }
        if (totalToStart == 0)
        {
            Log("\n[SELESAI] Semua " + allTargetVms.Count + " VM target SUDAH menyala (0% spam)!", ConsoleColor.Green);
            return;
        }

        if (!noPrompt)
        {
            Console.WriteLine("");
            Console.ForegroundColor = ConsoleColor.White;
            Console.Write("Siap menyalakan " + totalToStart + " VM (v7.5 anti-visual bug + Small Thumbnails)? Ketik Y lalu Enter (selain Y = batal): ");
            Console.ResetColor();
            string ans = (Console.ReadLine() ?? "").Trim();
            if (!ans.Equals("Y", StringComparison.OrdinalIgnoreCase))
            {
                Log("[DIBATALKAN USER] 0 VM dinyalakan.", ConsoleColor.Yellow);
                return;
            }
        }

        Log("\n[3/6] Pra-Start: cek VMAuthdService + bersihkan .lck yatim...", ConsoleColor.Cyan);
        CheckAndEnsureVmwareServices();
        List<VmItemInfo> allToStart = new List<VmItemInfo>();
        allToStart.AddRange(w1ToStart);
        allToStart.AddRange(w2ToStart);
        int cleanedLck = CleanupOrphanLocksStrict(allToStart, runningNowSet);
        if (cleanedLck > 0) Log("  [OK] Membersihkan " + cleanedLck + " file/folder .lck yatim.", ConsoleColor.Green);

        IntPtr h1 = IntPtr.Zero;
        IntPtr h2 = IntPtr.Zero;
        bool freshStart = (runningNowSet.Count == 0);
        List<VmItemInfo> failedVms = new List<VmItemInfo>();

        if (freshStart)
        {
            CloseEmptyVmwareAndResetSession(wa, windowsVms.Count == 2, w1Width);
            Log("\n[4/6] JENDELA 1: Buka VMware bersih -> start " + w1ToStart.Count + " VM bertahap mode GUI (100% live MKS, 0% blackscreen)...", ConsoleColor.Cyan);
            try { Process.Start(new ProcessStartInfo(vmwExe) { UseShellExecute = true }); }
            catch (Exception exW1)
            {
                Log("  [ERROR] Gagal membuka vmware.exe (" + exW1.Message + "). Buka PowerShell 'Run as Administrator' lalu ulangi!", ConsoleColor.Red);
                return;
            }
            for (int w = 0; w < 30; w++)
            {
                Thread.Sleep(500);
                List<IntPtr> fw = FindVmwareWindows();
                if (fw.Count > 0) { h1 = fw[0]; break; }
            }
            if (h1 != IntPtr.Zero)
            {
                if (IsIconic(h1) || IsZoomed(h1)) ShowWindow(h1, 9);
                MoveWindow(h1, wa.Left, wa.Top, w1Width, wa.Height, true);
                Thread.Sleep(1500);
            }

            StartVmListStaggered(vmrunExe, w1ToStart, "gui", delaySec, roomDelaySec, 0, totalToStart, failedVms);

            if (windowsVms.Count == 2 && w2ToStart.Count > 0)
            {
                Log("\n[5/6] JENDELA 2: Buka jendela baru kosong (-n, 0% concurrent burst!) -> set Folder '" + windowFolderNames[1] + "' -> start " + w2ToStart.Count + " VM 1-per-1 nogui...", ConsoleColor.Cyan);
                HashSet<IntPtr> known = new HashSet<IntPtr>(FindVmwareWindows());
                try { Process.Start(new ProcessStartInfo(vmwExe, "-n") { UseShellExecute = true }); }
                catch (Exception exW2) { Log("  [WARN] Gagal membuka Jendela 2 (-n): " + exW2.Message, ConsoleColor.Yellow); }
                for (int w = 0; w < 30; w++)
                {
                    Thread.Sleep(500);
                    foreach (IntPtr f in FindVmwareWindows()) if (!known.Contains(f)) { h2 = f; break; }
                    if (h2 != IntPtr.Zero) break;
                }
                if (h2 != IntPtr.Zero)
                {
                    if (IsIconic(h2) || IsZoomed(h2)) ShowWindow(h2, 9);
                    Thread.Sleep(2200);
                    SelectFolderAndEnsureSmallThumbnails(h2, windowFolderNames[1], wa.Left + w1Width, wa.Top, w2Width, wa.Height, wa);
                }
                StartVmListStaggered(vmrunExe, w2ToStart, "nogui", delaySec, roomDelaySec, w1ToStart.Count, totalToStart, failedVms);
            }
            else
            {
                Log("\n[5/6] Mode 1 Jendela -> skip Jendela 2.", ConsoleColor.DarkGray);
            }

            Log("\n[6/6] FINISHING v7.5: Tab Folder (kebal VM grab) -> Small Thumbnails -> Tutup Library -> Edge-to-Edge Re-Snap...", ConsoleColor.Cyan);
            Thread.Sleep(1500);
            DismissAnyVmwarePopupIfPresent();

            // Pastikan handle h1/h2 masih valid & terurut kiri -> kanan
            List<IntPtr> liveWins = FindVmwareWindows();
            if (liveWins.Count >= 2 && (h1 == IntPtr.Zero || h2 == IntPtr.Zero || !IsWindowVisible(h1) || !IsWindowVisible(h2)))
            {
                liveWins.Sort(delegate(IntPtr a, IntPtr b) { RECT ra, rb; GetWindowRect(a, out ra); GetWindowRect(b, out rb); return ra.Left.CompareTo(rb.Left); });
                h1 = liveWins[0]; h2 = liveWins[1];
            }

            if (h1 != IntPtr.Zero)
                SelectFolderAndEnsureSmallThumbnails(h1, windowFolderNames[0], wa.Left, wa.Top, w1Width, wa.Height, wa);
            if (h2 != IntPtr.Zero && windowsVms.Count >= 2)
                SelectFolderAndEnsureSmallThumbnails(h2, windowFolderNames[1], wa.Left + w1Width, wa.Top, w2Width, wa.Height, wa);

            // Final anti-drift snap 1.5 detik kemudian agar 0px celah wallpaper & tinggi 100% penuh!
            Thread.Sleep(1500);
            if (h1 != IntPtr.Zero)
            {
                if (IsIconic(h1) || IsZoomed(h1)) ShowWindow(h1, 9);
                MoveWindow(h1, wa.Left, wa.Top, w1Width, wa.Height, true);
            }
            if (h2 != IntPtr.Zero && windowsVms.Count >= 2)
            {
                if (IsIconic(h2) || IsZoomed(h2)) ShowWindow(h2, 9);
                MoveWindow(h2, wa.Left + w1Width, wa.Top, w2Width, wa.Height, true);
            }
        }
        else
        {
            Log("\n[4/6] Mode Recovery Parsial (" + runningNowSet.Count + " VM sudah menyala) -> menyalakan hanya " + totalToStart + " VM yang mati...", ConsoleColor.Cyan);
            StartVmListStaggered(vmrunExe, w1ToStart, "nogui", delaySec, roomDelaySec, 0, totalToStart, failedVms);
            if (w2ToStart.Count > 0)
                StartVmListStaggered(vmrunExe, w2ToStart, "nogui", delaySec, roomDelaySec, w1ToStart.Count, totalToStart, failedVms);
        }

        string popEnd = DismissAnyVmwarePopupIfPresent();
        if (!string.IsNullOrEmpty(popEnd)) Log("  [POPUP AKHIR AUTO-DISMISSED]: " + popEnd, ConsoleColor.Yellow);

        HashSet<string> finalSet = GetRunningVmxPaths();
        int finalTargetOn = 0;
        foreach (VmItemInfo v in allTargetVms) if (finalSet.Contains(v.VmxPath)) finalTargetOn++;

        Log("\n============================================================================", ConsoleColor.Cyan);
        Log(string.Format("[SELESAI v7.5] VM target menyala: {0}/{1} VM | Gagal: {2} VM",
            finalTargetOn, allTargetVms.Count, failedVms.Count), failedVms.Count == 0 ? ConsoleColor.Green : ConsoleColor.Yellow);
        if (failedVms.Count > 0)
        {
            List<string> fNames = new List<string>();
            foreach (VmItemInfo fv in failedVms) fNames.Add(fv.DisplayName);
            Log("  VM gagal start: " + string.Join(", ", fNames.ToArray()), ConsoleColor.Red);
        }
        Log("  Log lengkap: " + _logPath, ConsoleColor.DarkGray);
        Log("============================================================================", ConsoleColor.Cyan);
    }
}
'@

Add-Type -TypeDefinition $csCode -ReferencedAssemblies @("System.Drawing", "System.Windows.Forms", "System.Web.Extensions", "System.ServiceProcess", "System.Management", "WindowsBase", $uiaClient, $uiaTypes)
[VmHybridOpenerV75]::RunTest([bool]$DryRun, [bool]$FixViewOnly, $Folders, $MaxFolders, $TargetVm, $DelaySec, $RoomDelaySec, [bool]$NoPrompt)
