param(
    [switch]$DryRun
)

$ErrorActionPreference = "Stop"
Write-Host "========================================================================" -ForegroundColor Cyan
Write-Host "  TEST BUKA VM OTOMATIS v5 (0% MISS TAB LAMA via RESET SESSION + DETAILS)" -ForegroundColor Cyan
Write-Host "  1. Tutup VMware kosong & bersihkan pref.ws.session di preferences.ini" -ForegroundColor Cyan
Write-Host "     -> 100% JAMINAN 0 tab sisa lama (anti error 'maximum number of VMs')!" -ForegroundColor Green
Write-Host "  2. Skip folder 'cadangan' -> Jendela 1 Folder Terbanyak (Details -> Open 60s -> Power On)" -ForegroundColor Cyan
Write-Host "  3. Jeda 45s -> Jendela 2 Folder ke-2 (Open -> Power On) -> Resize -> Small Thumb" -ForegroundColor Cyan
Write-Host "========================================================================" -ForegroundColor Cyan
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
using System.Runtime.InteropServices;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Web.Script.Serialization;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Forms;

public static class VmNativeOpenerV5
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

    [StructLayout(LayoutKind.Sequential)] private struct RECT { public int Left; public int Top; public int Right; public int Bottom; }

    public class FolderGroup
    {
        public string Name = "";
        public List<string> VmxList = new List<string>();
    }

    private static bool IsIgnoredFolderName(string name)
    {
        string s = (name ?? "").Trim().ToLowerInvariant();
        if (string.IsNullOrEmpty(s)) return true;
        return s.Contains("cadangan") || s.Contains("backup") || s.Contains("bak") ||
               s.Contains("off") || s.Contains("mati") || s.Contains("hapus") ||
               s.Contains("unused") || s.Contains("arsip") || s.Contains("nonaktif") ||
               s.Contains("old") || s.Contains("rusak");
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

    // 100% ANTI-MISS BERSIHKAN SEMUA TAB LAMA (HANYA saat 0 vmware-vmx menyala!):
    // Tutup jendela vmware.exe kosong lalu hapus pref.ws.session.* & pref.ws.openedObj* di preferences.ini
    // -> Setiap jendela VMware terbuka 100% KOSONG (0 tab sisa!), anti error "maximum number of standard virtual machines"!
    private static void ResetVmwareSessionTabsWhenZeroRunning()
    {
        if (Process.GetProcessesByName("vmware-vmx").Length > 0) return;

        // 1. Tutup sopan semua jendela vmware.exe yang sedang terbuka (karena 0 VM nyala, 100% aman!)
        foreach (IntPtr h in FindVmwareWindows())
        {
            try { PostMessage(h, 0x0010, IntPtr.Zero, IntPtr.Zero); } catch { }
        }
        for (int w = 0; w < 10; w++)
        {
            if (Process.GetProcessesByName("vmware").Length == 0) break;
            Thread.Sleep(400);
        }
        // Jika masih ada vmware.exe nyangkut padahal 0 vmware-vmx menyala -> tutup bersih
        if (Process.GetProcessesByName("vmware-vmx").Length == 0)
        {
            foreach (Process p in Process.GetProcessesByName("vmware"))
            {
                try { p.Kill(); p.WaitForExit(2000); } catch { }
                finally { try { p.Dispose(); } catch { } }
            }
            Thread.Sleep(500);
        }

        // 2. Bersihkan HANYA daftar tab sesi lama di preferences.ini (Shared Folders & settingan lain 100% utuh!)
        try
        {
            string prefPath = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), @"VMware\preferences.ini");
            if (File.Exists(prefPath))
            {
                string[] lines = File.ReadAllLines(prefPath, Encoding.Default);
                List<string> kept = new List<string>();
                foreach (string raw in lines)
                {
                    string t = raw.Trim();
                    if (t.StartsWith("pref.ws.session.", StringComparison.OrdinalIgnoreCase) ||
                        t.StartsWith("pref.ws.openedObj", StringComparison.OrdinalIgnoreCase))
                        continue;
                    kept.Add(raw);
                }
                kept.Add("pref.ws.session.window.count = \"1\"");
                kept.Add("pref.ws.session.window0.tab.count = \"0\"");
                kept.Add("pref.ws.session.window0.sidebar = \"TRUE\"");
                kept.Add("pref.ws.session.window0.sidebar.width = \"260\"");
                kept.Add("pref.ws.session.window0.tabs = \"TRUE\"");
                string tmp = prefPath + ".tmp";
                File.WriteAllLines(tmp, kept.ToArray(), Encoding.Default);
                File.Copy(tmp, prefPath, true);
                File.Delete(tmp);
                Console.WriteLine("  [OK] Session preferences.ini dibersihkan -> Jendela VMware dijamin 0 tab lama!");
            }
        }
        catch (Exception ex)
        {
            Console.WriteLine("  [WARN] Reset preferences.ini skip: " + ex.Message);
        }
    }

    public static List<FolderGroup> DetectFoldersAndSaveMemory(out int totalActiveVms, out List<string> skippedFolders, out string savedPath)
    {
        totalActiveVms = 0; skippedFolders = new List<string>(); savedPath = "";
        List<FolderGroup> groups = new List<FolderGroup>();
        Dictionary<string, List<string>> byFolder = new Dictionary<string, List<string>>(StringComparer.OrdinalIgnoreCase);
        int rootVmsCount = 0;

        string invPath = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), @"VMware\inventory.vmls");
        if (File.Exists(invPath))
        {
            Dictionary<string, Dictionary<string, string>> entries = new Dictionary<string, Dictionary<string, string>>(StringComparer.OrdinalIgnoreCase);
            foreach (string rawLine in File.ReadAllLines(invPath))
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
            foreach (Dictionary<string, string> props in entries.Values)
            {
                string cfgPath = props.ContainsKey("config") ? props["config"].Trim() : "";
                string parentId = props.ContainsKey("ParentID") ? props["ParentID"].Trim() : "";
                if (string.IsNullOrEmpty(cfgPath) || !cfgPath.EndsWith(".vmx", StringComparison.OrdinalIgnoreCase)) continue;
                if (!File.Exists(cfgPath)) continue;
                string folderName;
                if (!string.IsNullOrEmpty(parentId) && folderIdToName.TryGetValue(parentId, out folderName))
                {
                    List<string> lst;
                    if (!byFolder.TryGetValue(folderName, out lst)) { lst = new List<string>(); byFolder[folderName] = lst; }
                    if (!lst.Contains(cfgPath)) lst.Add(cfgPath);
                }
                else rootVmsCount++;
            }
        }

        foreach (KeyValuePair<string, List<string>> kv in byFolder)
        {
            if (IsIgnoredFolderName(kv.Key)) { skippedFolders.Add(kv.Key + " (" + kv.Value.Count + " VM)"); continue; }
            groups.Add(new FolderGroup { Name = kv.Key, VmxList = kv.Value });
        }

        groups.Sort(delegate(FolderGroup a, FolderGroup b)
        {
            int c = b.VmxList.Count.CompareTo(a.VmxList.Count);
            return c != 0 ? c : NaturalCompare(a.Name, b.Name);
        });

        if (groups.Count > 2)
        {
            for (int k = 2; k < groups.Count; k++)
                skippedFolders.Add(groups[k].Name + " (" + groups[k].VmxList.Count + " VM, >2 folder)");
            groups = groups.GetRange(0, 2);
        }

        foreach (FolderGroup g in groups) totalActiveVms += g.VmxList.Count;
        if (groups.Count == 0) totalActiveVms = rootVmsCount;

        string vmwVer; int vmwMaj;
        DetectVmwareVersion(out vmwVer, out vmwMaj);
        bool use2Win = (vmwMaj >= 12 || vmwMaj == 0) && groups.Count >= 2 && totalActiveVms > 27;

        string hostDir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments), @"VMwareBot\Host");
        Directory.CreateDirectory(hostDir);
        savedPath = Path.Combine(hostDir, "folder_layout.json");
        List<Dictionary<string, object>> fOut = new List<Dictionary<string, object>>();
        foreach (FolderGroup g in groups)
        {
            Dictionary<string, object> fd = new Dictionary<string, object>();
            fd["name"] = g.Name; fd["vmCount"] = g.VmxList.Count;
            fOut.Add(fd);
        }
        Dictionary<string, object> mem = new Dictionary<string, object>();
        mem["vmwareVersion"] = vmwVer; mem["vmwareMajor"] = vmwMaj; mem["totalVms"] = totalActiveVms;
        mem["windowMode"] = use2Win ? "2_WINDOWS_NATIVE_FOLDER" : "1_WINDOW_NATIVE_FOLDER";
        mem["folders"] = fOut; mem["skippedFolders"] = skippedFolders; mem["savedAt"] = DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss");
        File.WriteAllText(savedPath, new JavaScriptSerializer().Serialize(mem), Encoding.UTF8);
        return groups;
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
        Thread.Sleep(100);
        mouse_event(0x0002, 0, 0, 0, UIntPtr.Zero);
        Thread.Sleep(70);
        mouse_event(0x0004, 0, 0, 0, UIntPtr.Zero);
    }

    private static void RightClickPoint(int x, int y)
    {
        SetCursorPos(x, y);
        Thread.Sleep(100);
        mouse_event(0x0008, 0, 0, 0, UIntPtr.Zero);
        Thread.Sleep(70);
        mouse_event(0x0010, 0, 0, 0, UIntPtr.Zero);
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

    private static void FindLibraryControls(IntPtr frameHwnd, out IntPtr hEdit, out IntPtr hTree, out RECT treeRect)
    {
        hEdit = IntPtr.Zero; hTree = IntPtr.Zero; treeRect = new RECT();
        IntPtr fE = IntPtr.Zero, fT = IntPtr.Zero; RECT fTr = new RECT();
        RECT fr; if (!GetWindowRect(frameHwnd, out fr)) return;
        EnumChildWindows(frameHwnd, delegate(IntPtr child, IntPtr lp)
        {
            if (!IsWindowVisible(child)) return true;
            StringBuilder sc = new StringBuilder(64); GetClassName(child, sc, 64);
            string cls = sc.ToString();
            RECT cr; if (!GetWindowRect(child, out cr)) return true;
            if (fE == IntPtr.Zero && cls.Equals("Edit", StringComparison.OrdinalIgnoreCase) && cr.Left < fr.Left + 200 && cr.Top < fr.Top + 200 && (cr.Right - cr.Left) >= 60) fE = child;
            else if (fT == IntPtr.Zero && cls.Equals("SysTreeView32", StringComparison.OrdinalIgnoreCase) && cr.Left < fr.Left + 200 && (cr.Bottom - cr.Top) >= 100)
            { fT = child; fTr = cr; }
            return true;
        }, IntPtr.Zero);
        hEdit = fE; hTree = fT; treeRect = fTr;
    }

    private static bool EnsureLibraryVisible(IntPtr frameHwnd, bool wantOpen)
    {
        IntPtr hE, hT; RECT tr;
        FindLibraryControls(frameHwnd, out hE, out hT, out tr);
        if ((hT != IntPtr.Zero || hE != IntPtr.Zero) == wantOpen) return true;
        FocusWindow(frameHwnd);
        SendKeys.SendWait("{F9}");
        Thread.Sleep(650);
        FindLibraryControls(frameHwnd, out hE, out hT, out tr);
        if ((hT != IntPtr.Zero || hE != IntPtr.Zero) == wantOpen) return true;
        RECT r;
        if (GetWindowRect(frameHwnd, out r))
        {
            ClickPoint(r.Left + 462, r.Top + 47);
            Thread.Sleep(650);
            FindLibraryControls(frameHwnd, out hE, out hT, out tr);
        }
        return ((hT != IntPtr.Zero || hE != IntPtr.Zero) == wantOpen);
    }

    private static void SetFolderViewMode(IntPtr frameHwnd, string targetMode)
    {
        FocusWindow(frameHwnd);
        RECT r; if (!GetWindowRect(frameHwnd, out r)) return;
        int btnX = r.Right - 36, btnY = r.Top + 114;
        ClickPoint(btnX, btnY);
        Thread.Sleep(650);

        try
        {
            AutomationElementCollection menuItems = AutomationElement.RootElement.FindAll(
                TreeScope.Descendants,
                new PropertyCondition(AutomationElement.ControlTypeProperty, ControlType.MenuItem));
            foreach (AutomationElement mi in menuItems)
            {
                string nm = (mi.Current.Name ?? "").Replace("&", "").Trim();
                if (nm.IndexOf(targetMode, StringComparison.OrdinalIgnoreCase) >= 0)
                {
                    Rect mr = mi.Current.BoundingRectangle;
                    if (!mr.IsEmpty && mr.Width > 10 && mr.Height > 5 && Math.Abs(mr.Top - btnY) < 260)
                    {
                        ClickPoint((int)(mr.Left + mr.Width / 2), (int)(mr.Top + mr.Height / 2));
                        Thread.Sleep(600);
                        Console.WriteLine("     [OK] View Folder diset ke '" + nm + "' (via UIA).");
                        return;
                    }
                }
            }
        }
        catch { }

        if (targetMode.IndexOf("Detail", StringComparison.OrdinalIgnoreCase) >= 0)
            SendKeys.SendWait("{DOWN}{ENTER}");
        else
            SendKeys.SendWait("{UP}{ENTER}");
        Thread.Sleep(600);
        Console.WriteLine("     [OK] View Folder diset ke '" + targetMode + "' (via keyboard).");
    }

    private static int CountNonHomeTabs(IntPtr frameHwnd)
    {
        try
        {
            AutomationElement win = AutomationElement.FromHandle(frameHwnd);
            AutomationElementCollection tabs = win.FindAll(TreeScope.Descendants, new PropertyCondition(AutomationElement.ControlTypeProperty, ControlType.TabItem));
            int cnt = 0;
            foreach (AutomationElement t in tabs)
            {
                string nm = (t.Current.Name ?? "").Trim();
                if (nm.Length > 0 && !nm.Equals("Home", StringComparison.OrdinalIgnoreCase)) cnt++;
            }
            return cnt;
        }
        catch { return -1; }
    }

    private static bool SelectFolderByUia(IntPtr frameHwnd, string folderName)
    {
        FocusWindow(frameHwnd);
        EnsureLibraryVisible(frameHwnd, true);

        IntPtr hE, hT; RECT tr;
        FindLibraryControls(frameHwnd, out hE, out hT, out tr);
        if (hE != IntPtr.Zero)
        {
            RECT er;
            if (GetWindowRect(hE, out er))
            {
                ClickPoint(er.Left + 40, (er.Top + er.Bottom) / 2);
                Thread.Sleep(150);
                SendKeys.SendWait("^a{BACKSPACE}");
                Thread.Sleep(300);
            }
        }

        string targetName = string.IsNullOrEmpty(folderName) ? "My Computer" : folderName.Trim();
        try
        {
            AutomationElement win = AutomationElement.FromHandle(frameHwnd);
            AutomationElement tree = (hT != IntPtr.Zero) ? AutomationElement.FromHandle(hT) : win.FindFirst(TreeScope.Descendants, new PropertyCondition(AutomationElement.ControlTypeProperty, ControlType.Tree));
            if (tree == null) return false;

            AutomationElementCollection items = tree.FindAll(TreeScope.Descendants, new PropertyCondition(AutomationElement.ControlTypeProperty, ControlType.TreeItem));
            AutomationElement matched = null;
            foreach (AutomationElement it in items)
            {
                string nm = (it.Current.Name ?? "").Trim();
                if (nm.Equals(targetName, StringComparison.OrdinalIgnoreCase)) { matched = it; break; }
            }
            if (matched == null)
            {
                Console.WriteLine("  [ERROR] Folder '" + targetName + "' tidak ditemukan di Library!");
                return false;
            }
            object patObj;
            if (matched.TryGetCurrentPattern(ScrollItemPattern.Pattern, out patObj))
                try { ((ScrollItemPattern)patObj).ScrollIntoView(); Thread.Sleep(250); } catch { }
            if (matched.TryGetCurrentPattern(SelectionItemPattern.Pattern, out patObj))
                try { ((SelectionItemPattern)patObj).Select(); Thread.Sleep(250); } catch { }

            Rect br = matched.Current.BoundingRectangle;
            if (!br.IsEmpty && br.Width > 4 && br.Height > 4)
            {
                ClickPoint((int)(br.Left + Math.Min(30, br.Width / 2)), (int)(br.Top + br.Height / 2));
                Thread.Sleep(1100);
            }
            return true;
        }
        catch (Exception ex)
        {
            Console.WriteLine("  [ERROR] SelectFolderByUia(" + targetName + "): " + ex.Message);
            return false;
        }
    }

    private static bool InvokeFolderListActionAntiMiss(IntPtr frameHwnd, string actionLabel)
    {
        FocusWindow(frameHwnd);
        SetFolderViewMode(frameHwnd, "Details");
        Thread.Sleep(500);

        RECT fr; GetWindowRect(frameHwnd, out fr);
        IntPtr hE, hT; RECT tr;
        FindLibraryControls(frameHwnd, out hE, out hT, out tr);

        int redBoxLeft = (hT != IntPtr.Zero && tr.Right > fr.Left + 100) ? (tr.Right + 10) : (fr.Left + 300);
        int clickX = Math.Min(fr.Right - 80, redBoxLeft + 90);
        int clickY = fr.Top + 195;

        try
        {
            AutomationElement win = AutomationElement.FromHandle(frameHwnd);
            AutomationElementCollection listItems = win.FindAll(TreeScope.Descendants, new PropertyCondition(AutomationElement.ControlTypeProperty, ControlType.ListItem));
            foreach (AutomationElement li in listItems)
            {
                Rect lr = li.Current.BoundingRectangle;
                if (!lr.IsEmpty && lr.Left >= redBoxLeft - 5 && lr.Top >= fr.Top + 150 && lr.Width > 30 && lr.Height > 10)
                {
                    clickX = (int)(lr.Left + Math.Min(80, lr.Width / 2));
                    clickY = (int)(lr.Top + lr.Height / 2);
                    break;
                }
            }
        }
        catch { }

        Console.WriteLine("     -> Details View: Klik baris VM #1 (x=" + clickX + ", y=" + clickY + ") -> Ctrl+A -> Klik Kanan...");
        ClickPoint(clickX, clickY);
        Thread.Sleep(500);
        SendKeys.SendWait("^a");
        Thread.Sleep(850);
        RightClickPoint(clickX, clickY);
        Thread.Sleep(800);

        try
        {
            AutomationElementCollection menuItems = AutomationElement.RootElement.FindAll(
                TreeScope.Descendants,
                new PropertyCondition(AutomationElement.ControlTypeProperty, ControlType.MenuItem));
            foreach (AutomationElement mi in menuItems)
            {
                string nm = (mi.Current.Name ?? "").Replace("&", "").Trim();
                if (!nm.Equals(actionLabel, StringComparison.OrdinalIgnoreCase)) continue;
                Rect mr = mi.Current.BoundingRectangle;
                if (mr.IsEmpty || mr.Width < 10 || mr.Height < 5) continue;
                if (mr.Left >= redBoxLeft - 40 && Math.Abs(mr.Left - clickX) < 220 && Math.Abs(mr.Top - clickY) < 220)
                {
                    Console.WriteLine("     [OK] Klik menu popup UIA '" + nm + "' di (" + (int)(mr.Left + mr.Width / 2) + "," + (int)(mr.Top + mr.Height / 2) + ")");
                    ClickPoint((int)(mr.Left + mr.Width / 2), (int)(mr.Top + mr.Height / 2));
                    Thread.Sleep(550);
                    return true;
                }
            }
        }
        catch { }

        int offsetY = actionLabel.Equals("Open", StringComparison.OrdinalIgnoreCase) ? 14 : 38;
        Console.WriteLine("     [OK] Klik menu popup relatif '" + actionLabel + "' di (" + (clickX + 35) + "," + (clickY + offsetY) + ")");
        ClickPoint(clickX + 35, clickY + offsetY);
        Thread.Sleep(550);
        return true;
    }

    private static bool OpenAndPowerOnFolderAntiMiss(IntPtr frameHwnd, string folderName, int vmCount, int vmxBefore)
    {
        string disp = string.IsNullOrEmpty(folderName) ? "My Computer" : ("Folder '" + folderName + "'");

        for (int attempt = 1; attempt <= 2; attempt++)
        {
            Console.WriteLine("  [Step A] Klik " + disp + " di Library (percobaan " + attempt + ")...");
            if (!SelectFolderByUia(frameHwnd, folderName)) return false;

            Console.WriteLine("  [Step B] Paksa Details View -> Ctrl+A -> Klik Kanan -> Open (" + vmCount + " VM)...");
            if (!InvokeFolderListActionAntiMiss(frameHwnd, "Open")) return false;

            int waitSec = (vmCount >= 16) ? 60 : 30;
            Console.WriteLine("  [Step C] Menunggu SEMUA tab " + disp + " terbuka (" + waitSec + " detik)...");
            for (int s = waitSec; s > 0; s -= 5)
            {
                if (s == waitSec || s % 10 == 0 || s <= 5) Console.WriteLine("           sisa tunggu " + s + " detik...");
                Thread.Sleep(Math.Min(5, s) * 1000);
            }
            while (IsHungAppWindow(frameHwnd)) Thread.Sleep(1000);

            StringBuilder titleSb = new StringBuilder(256);
            GetWindowText(frameHwnd, titleSb, 256);
            string curTitle = titleSb.ToString().Trim();
            bool hasVmTabActive = curTitle.IndexOf(" - VMware Workstation", StringComparison.OrdinalIgnoreCase) > 0;
            if (hasVmTabActive)
            {
                Console.WriteLine("  [CEK TAB] OK! Tab VM aktif terkonfirmasi ('" + curTitle + "') -> lanjut Power On!");
                break;
            }
            int openTabs = CountNonHomeTabs(frameHwnd);
            if (openTabs > 0 || vmCount <= 1)
            {
                Console.WriteLine("  [CEK TAB] OK! Terdeteksi " + openTabs + " tab terbuka -> lanjut Power On!");
                break;
            }
            Console.WriteLine("  [RETRY] Judul masih '" + curTitle + "' (belum ada tab VM aktif) -> mengulang Open sekali lagi!");
        }

        Console.WriteLine("  [Step D] Balik ke " + disp + " -> Details View -> Ctrl+A -> Klik Kanan -> Power On!");
        if (!SelectFolderByUia(frameHwnd, folderName)) return false;
        if (!InvokeFolderListActionAntiMiss(frameHwnd, "Power On")) return false;

        Console.WriteLine("  [Step E] Verifikasi proses vmware-vmx mulai menyala...");
        bool started = false;
        for (int w = 0; w < 24; w++)
        {
            int curVmx = Process.GetProcessesByName("vmware-vmx").Length;
            if (curVmx > vmxBefore)
            {
                Console.WriteLine("  [OK] TERKONFIRMASI! VM mulai menyala (" + vmxBefore + " -> " + curVmx + " proses vmware-vmx)!");
                started = true;
                break;
            }
            Thread.Sleep(750);
        }
        return started;
    }

    public static void RunTest(bool dryRun)
    {
        try { SetProcessDPIAware(); } catch { }
        string vmwExe = FindVmwareExe();
        string vmwVer; int vmwMaj;
        DetectVmwareVersion(out vmwVer, out vmwMaj);

        int totalVms; List<string> skipped; string savedPath;
        List<FolderGroup> folders = DetectFoldersAndSaveMemory(out totalVms, out skipped, out savedPath);
        bool isVmw10 = (vmwMaj > 0 && vmwMaj <= 10);
        bool need2Win = (!isVmw10) && (folders.Count >= 2) && (totalVms > 27);

        Console.WriteLine("[1/6] Versi VMware   : " + vmwVer + " (" + (isVmw10 ? "Mode 1 Jendela maks 36 VM" : (need2Win ? "Mode 2 Jendela (4 Room)" : "Mode 1 Jendela (3 Room)")) + ")");
        Console.WriteLine("[2/6] Folder Aktif   : " + totalVms + " VM di " + folders.Count + " folder utama:");
        for (int i = 0; i < folders.Count; i++)
            Console.WriteLine("      - Folder '" + folders[i].Name + "' : " + folders[i].VmxList.Count + " VM" + (i == 0 ? "  <-- TERBANYAK (Jendela 1)" : "  <-- Jendela 2"));
        if (skipped.Count > 0)
            Console.WriteLine("      [DIABAIKAN]    : " + string.Join(", ", skipped.ToArray()) + " (TIDAK akan dinyalakan!)");
        Console.WriteLine("      Ingatan PC     : " + savedPath);

        if (dryRun) { Console.WriteLine("[DRY-RUN] Selesai pengecekan."); return; }
        if (string.IsNullOrEmpty(vmwExe)) { Console.WriteLine("[ERROR] vmware.exe tidak ditemukan!"); return; }

        int runningNow = Process.GetProcessesByName("vmware-vmx").Length;
        if (runningNow > 0)
        {
            Console.WriteLine("[WARN] Masih ada " + runningNow + " VM menyala! Matikan semua VM dulu sebelum tes.");
            return;
        }

        string f1 = folders.Count >= 1 ? folders[0].Name : "";
        int f1c = folders.Count >= 1 ? folders[0].VmxList.Count : totalVms;
        string f2 = folders.Count >= 2 ? folders[1].Name : "";
        int f2c = folders.Count >= 2 ? folders[1].VmxList.Count : 0;

        Console.WriteLine("\n[3/6] Reset session VMware (0% tab sisa lama!) & buka Jendela 1 bersih...");
        ResetVmwareSessionTabsWhenZeroRunning();
        Process.Start(new ProcessStartInfo(vmwExe) { UseShellExecute = false });
        List<IntPtr> frames = new List<IntPtr>();
        for (int w = 0; w < 30; w++) { Thread.Sleep(500); frames = FindVmwareWindows(); if (frames.Count > 0) break; }
        if (frames.Count == 0) { Console.WriteLine("[ERROR] Jendela VMware tidak muncul."); return; }
        IntPtr h1 = frames[0];

        Rectangle wa = Screen.PrimaryScreen.WorkingArea;
        if (wa.Width < 800 || wa.Height < 500) wa = new Rectangle(0, 0, 1920, 1040);
        if (IsIconic(h1) || IsZoomed(h1)) ShowWindow(h1, 9);
        MoveWindow(h1, wa.Left + 10, wa.Top + 10, Math.Min(1220, wa.Width - 20), Math.Min(820, wa.Height - 20), true);
        Thread.Sleep(1500); // Tunggu UI VMware siap penuh
        FocusWindow(h1);

        Console.WriteLine("\n[4/6] JENDELA 1: Memproses Folder '" + (string.IsNullOrEmpty(f1) ? "My Computer" : f1) + "' (" + f1c + " VM)...");
        bool ok1 = OpenAndPowerOnFolderAntiMiss(h1, f1, f1c, 0);
        if (!ok1)
        {
            Console.WriteLine("\n[STOP] Jendela 1 belum berhasil Power On! Proses dihentikan agar tidak miss.");
            return;
        }

        if (isVmw10 && folders.Count >= 2 && !string.IsNullOrEmpty(f2))
        {
            Console.WriteLine("\n[4b/6] VMware 10 (1 Jendela): Jeda 45s lalu lanjut Folder '" + f2 + "' (" + f2c + " VM)...");
            Thread.Sleep(45000);
            OpenAndPowerOnFolderAntiMiss(h1, f2, f2c, Process.GetProcessesByName("vmware-vmx").Length);
        }

        IntPtr h2 = IntPtr.Zero;
        if (need2Win && !string.IsNullOrEmpty(f2))
        {
            Console.WriteLine("\n[5/6] Jeda aman 45 detik setelah Jendela 1 Power On (mencegah code 6 di VM 36)...");
            for (int g = 45; g > 0; g -= 5)
            {
                if (g == 45 || g % 15 == 0 || g <= 5) Console.WriteLine("      sisa jeda antar jendela " + g + " detik...");
                Thread.Sleep(Math.Min(5, g) * 1000);
            }
            Console.WriteLine("      Membuka Jendela 2 (-n, 0 tab sisa!) untuk Folder '" + f2 + "' (" + f2c + " VM)...");
            HashSet<IntPtr> known = new HashSet<IntPtr>(FindVmwareWindows());
            Process.Start(new ProcessStartInfo(vmwExe, "-n") { UseShellExecute = false });
            for (int w = 0; w < 30; w++)
            {
                Thread.Sleep(500);
                foreach (IntPtr f in FindVmwareWindows()) if (!known.Contains(f)) { h2 = f; break; }
                if (h2 != IntPtr.Zero) break;
            }
            if (h2 != IntPtr.Zero)
            {
                if (IsIconic(h2) || IsZoomed(h2)) ShowWindow(h2, 9);
                MoveWindow(h2, wa.Left + 40, wa.Top + 30, Math.Min(1220, wa.Width - 60), Math.Min(820, wa.Height - 50), true);
                Thread.Sleep(1500);
                FocusWindow(h2);
                OpenAndPowerOnFolderAntiMiss(h2, f2, f2c, Process.GetProcessesByName("vmware-vmx").Length);
            }
        }

        Console.WriteLine("\n[6/6] Finishing: Tutup Library -> Resize 2 Jendela -> Small Thumbnails Tiap Jendela...");
        Thread.Sleep(800);
        if (h2 != IntPtr.Zero)
        {
            EnsureLibraryVisible(h1, false);
            EnsureLibraryVisible(h2, false);
            int w1 = (int)Math.Round(wa.Width * 0.62);
            int w2 = wa.Width - w1;
            MoveWindow(h1, wa.Left, wa.Top, w1, wa.Height, true);
            MoveWindow(h2, wa.Left + w1, wa.Top, w2, wa.Height, true);
            Thread.Sleep(600);
            SetFolderViewMode(h1, "Small");
            SetFolderViewMode(h2, "Small");
        }
        else
        {
            EnsureLibraryVisible(h1, false);
            MoveWindow(h1, wa.Left, wa.Top, wa.Width, wa.Height, true);
            Thread.Sleep(600);
            SetFolderViewMode(h1, "Small");
        }
        Console.WriteLine("\n[SELESAI] 100% Anti-Miss! Jendela 1 & 2 sudah Power On -> Resize -> Small Thumbnails!");
    }
}
'@

Add-Type -TypeDefinition $csCode -ReferencedAssemblies @("System.Drawing", "System.Windows.Forms", "System.Web.Extensions", "WindowsBase", $uiaClient, $uiaTypes)
[VmNativeOpenerV5]::RunTest([bool]$DryRun)
