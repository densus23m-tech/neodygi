param(
    [switch]$DryRun
)

$ErrorActionPreference = "Stop"
Write-Host "========================================================================" -ForegroundColor Cyan
Write-Host "  TEST BUKA VM OTOMATIS v2 (UIAutomation Akurat + Gate Verifikasi PowerOn)" -ForegroundColor Cyan
Write-Host "  Alur: Bersihkan Tab -> Folder 1 (Open -> Power On -> Cek VM Nyala!)" -ForegroundColor Cyan
Write-Host "        -> Folder 2 (Open -> Power On) -> Resize 2 Jendela -> Small Thumb" -ForegroundColor Cyan
Write-Host "========================================================================" -ForegroundColor Cyan
Write-Host ""

# Resolve UIAutomation DLL paths (.NET 4.0 WPF built-in on Windows 7/10/11)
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

public static class VmNativeOpenerV2
{
    [DllImport("user32.dll")] private static extern bool SetProcessDPIAware();
    [DllImport("user32.dll")] private static extern bool IsHungAppWindow(IntPtr hWnd);
    [DllImport("user32.dll")] private static extern bool GetWindowRect(IntPtr hWnd, out RECT lpRect);
    [DllImport("user32.dll")] private static extern bool SetForegroundWindow(IntPtr hWnd);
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
    [DllImport("user32.dll")] private static extern IntPtr SendMessage(IntPtr hWnd, uint Msg, IntPtr wParam, IntPtr lParam);

    [StructLayout(LayoutKind.Sequential)] private struct RECT { public int Left; public int Top; public int Right; public int Bottom; }

    public class FolderGroup
    {
        public string Name = "";
        public List<string> VmxList = new List<string>();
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

    public static List<FolderGroup> DetectFoldersAndSaveMemory(out int totalVms, out string savedPath)
    {
        totalVms = 0; savedPath = "";
        List<FolderGroup> groups = new List<FolderGroup>();
        Dictionary<string, List<string>> byFolder = new Dictionary<string, List<string>>(StringComparer.OrdinalIgnoreCase);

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
                totalVms++;
                string folderName;
                if (!string.IsNullOrEmpty(parentId) && folderIdToName.TryGetValue(parentId, out folderName))
                {
                    List<string> lst;
                    if (!byFolder.TryGetValue(folderName, out lst)) { lst = new List<string>(); byFolder[folderName] = lst; }
                    if (!lst.Contains(cfgPath)) lst.Add(cfgPath);
                }
            }
        }

        foreach (KeyValuePair<string, List<string>> kv in byFolder)
            groups.Add(new FolderGroup { Name = kv.Key, VmxList = kv.Value });

        groups.Sort(delegate(FolderGroup a, FolderGroup b)
        {
            int c = b.VmxList.Count.CompareTo(a.VmxList.Count);
            return c != 0 ? c : NaturalCompare(a.Name, b.Name);
        });

        string vmwVer; int vmwMaj;
        DetectVmwareVersion(out vmwVer, out vmwMaj);
        bool use2Win = (vmwMaj >= 12 || vmwMaj == 0) && groups.Count >= 2 && totalVms > 27;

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
        mem["vmwareVersion"] = vmwVer; mem["vmwareMajor"] = vmwMaj; mem["totalVms"] = totalVms;
        mem["windowMode"] = use2Win ? "2_WINDOWS_NATIVE_FOLDER" : "1_WINDOW_NATIVE_FOLDER";
        mem["folders"] = fOut; mem["savedAt"] = DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss");
        File.WriteAllText(savedPath, new JavaScriptSerializer().Serialize(mem), Encoding.UTF8);
        return groups;
    }

    private static void ClickPoint(int x, int y)
    {
        SetCursorPos(x, y);
        Thread.Sleep(90);
        mouse_event(0x0002, 0, 0, 0, UIntPtr.Zero);
        Thread.Sleep(60);
        mouse_event(0x0004, 0, 0, 0, UIntPtr.Zero);
    }

    private static void RightClickPoint(int x, int y)
    {
        SetCursorPos(x, y);
        Thread.Sleep(90);
        mouse_event(0x0008, 0, 0, 0, UIntPtr.Zero);
        Thread.Sleep(60);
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

    private static void FindLibraryControls(IntPtr frameHwnd, out IntPtr hEdit, out IntPtr hTree)
    {
        hEdit = IntPtr.Zero; hTree = IntPtr.Zero;
        IntPtr fE = IntPtr.Zero, fT = IntPtr.Zero;
        RECT fr; if (!GetWindowRect(frameHwnd, out fr)) return;
        EnumChildWindows(frameHwnd, delegate(IntPtr child, IntPtr lp)
        {
            if (!IsWindowVisible(child)) return true;
            StringBuilder sc = new StringBuilder(64); GetClassName(child, sc, 64);
            string cls = sc.ToString();
            RECT cr; if (!GetWindowRect(child, out cr)) return true;
            if (fE == IntPtr.Zero && cls.Equals("Edit", StringComparison.OrdinalIgnoreCase) && cr.Left < fr.Left + 260 && cr.Top < fr.Top + 200 && (cr.Right - cr.Left) >= 60) fE = child;
            else if (fT == IntPtr.Zero && cls.Equals("SysTreeView32", StringComparison.OrdinalIgnoreCase) && cr.Left < fr.Left + 260 && (cr.Bottom - cr.Top) >= 100) fT = child;
            return true;
        }, IntPtr.Zero);
        hEdit = fE; hTree = fT;
    }

    private static bool EnsureLibraryVisible(IntPtr frameHwnd, bool wantOpen)
    {
        IntPtr hE, hT;
        FindLibraryControls(frameHwnd, out hE, out hT);
        if ((hT != IntPtr.Zero || hE != IntPtr.Zero) == wantOpen) return true;
        SetForegroundWindow(frameHwnd);
        Thread.Sleep(250);
        SendKeys.SendWait("{F9}");
        Thread.Sleep(600);
        FindLibraryControls(frameHwnd, out hE, out hT);
        if ((hT != IntPtr.Zero || hE != IntPtr.Zero) == wantOpen) return true;
        RECT r;
        if (GetWindowRect(frameHwnd, out r))
        {
            ClickPoint(r.Left + 462, r.Top + 47);
            Thread.Sleep(600);
            FindLibraryControls(frameHwnd, out hE, out hT);
        }
        return ((hT != IntPtr.Zero || hE != IntPtr.Zero) == wantOpen);
    }

    // 1) TUTUP SEMUA TAB LAMA PAKAI UI AUTOMATION (menutup tab VM maupun tab Folder lama!)
    private static void CloseAllTabsClean(IntPtr frameHwnd)
    {
        SetForegroundWindow(frameHwnd);
        Thread.Sleep(300);
        try
        {
            AutomationElement win = AutomationElement.FromHandle(frameHwnd);
            for (int round = 0; round < 40; round++)
            {
                AutomationElementCollection tabs = win.FindAll(TreeScope.Descendants, new PropertyCondition(AutomationElement.ControlTypeProperty, ControlType.TabItem));
                AutomationElement toClose = null;
                foreach (AutomationElement t in tabs)
                {
                    string nm = (t.Current.Name ?? "").Trim();
                    if (nm.Length > 0 && !nm.Equals("Home", StringComparison.OrdinalIgnoreCase))
                    {
                        toClose = t;
                        break;
                    }
                }
                if (toClose == null) break;
                Rect tr = toClose.Current.BoundingRectangle;
                if (!tr.IsEmpty && tr.Width > 10 && tr.Height > 5)
                {
                    // Klik tab lalu tekan Ctrl+W (menutup tab dengan bersih!)
                    ClickPoint((int)(tr.Left + Math.Min(30, tr.Width / 2)), (int)(tr.Top + tr.Height / 2));
                    Thread.Sleep(100);
                    SendKeys.SendWait("^w");
                    Thread.Sleep(130);
                }
                else
                {
                    SendKeys.SendWait("^w");
                    Thread.Sleep(130);
                }
            }
        }
        catch (Exception ex)
        {
            Console.WriteLine("  [WARN] CloseAllTabs UIA: " + ex.Message);
        }
    }

    // 2) PILIH FOLDER DI LIBRARY PAKAI UI AUTOMATION (0 OpenProcess, 100% akurat "1" vs "2"!)
    private static bool SelectFolderByUia(IntPtr frameHwnd, string folderName)
    {
        SetForegroundWindow(frameHwnd);
        Thread.Sleep(250);
        EnsureLibraryVisible(frameHwnd, true);

        // Kosongkan kotak Search Library dulu jika ada isi
        IntPtr hE, hT;
        FindLibraryControls(frameHwnd, out hE, out hT);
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

        string targetName = string.IsNullOrEmpty(folderName) ? "My Computer" : folderName.Trim();
        try
        {
            AutomationElement win = AutomationElement.FromHandle(frameHwnd);
            // Cari Tree Library di sisi kiri
            AutomationElement tree = null;
            if (hT != IntPtr.Zero) tree = AutomationElement.FromHandle(hT);
            if (tree == null) tree = win.FindFirst(TreeScope.Descendants, new PropertyCondition(AutomationElement.ControlTypeProperty, ControlType.Tree));
            if (tree == null) { Console.WriteLine("  [ERROR] TreeView Library tidak ditemukan via UIA."); return false; }

            // Collapse dulu semua subfolder supaya Folder 1 & Folder 2 langsung kelihatan dekat atas!
            AutomationElementCollection items = tree.FindAll(TreeScope.Descendants, new PropertyCondition(AutomationElement.ControlTypeProperty, ControlType.TreeItem));
            AutomationElement matched = null;
            foreach (AutomationElement it in items)
            {
                string nm = (it.Current.Name ?? "").Trim();
                if (nm.Equals(targetName, StringComparison.OrdinalIgnoreCase))
                {
                    matched = it;
                    break;
                }
            }
            if (matched == null)
            {
                // Print semua TreeItem yang terlihat untuk diagnostik!
                Console.WriteLine("  [ERROR] Folder '" + targetName + "' tidak ditemukan di Library UIA! Item terdeteksi:");
                int shown = 0;
                foreach (AutomationElement it in items)
                {
                    if (shown++ < 15) Console.WriteLine("     - '" + (it.Current.Name ?? "") + "'");
                }
                return false;
            }

            // Scroll ke item & Select via UIA, lalu klik koordinat tengahnya supaya tab folder terbuka di kanan!
            object patObj;
            if (matched.TryGetCurrentPattern(ScrollItemPattern.Pattern, out patObj))
            {
                try { ((ScrollItemPattern)patObj).ScrollIntoView(); Thread.Sleep(200); } catch { }
            }
            if (matched.TryGetCurrentPattern(SelectionItemPattern.Pattern, out patObj))
            {
                try { ((SelectionItemPattern)patObj).Select(); Thread.Sleep(200); } catch { }
            }
            Rect br = matched.Current.BoundingRectangle;
            if (!br.IsEmpty && br.Width > 4 && br.Height > 4)
            {
                ClickPoint((int)(br.Left + Math.Min(30, br.Width / 2)), (int)(br.Top + br.Height / 2));
                Thread.Sleep(550);
                return true;
            }
            Console.WriteLine("  [WARN] BoundingRectangle kosong untuk '" + targetName + "', coba klik via Selection.");
            return true;
        }
        catch (Exception ex)
        {
            Console.WriteLine("  [ERROR] SelectFolderByUia(" + targetName + "): " + ex.Message);
            return false;
        }
    }

    // 3) KLIK ITEM LIST KANAN -> CTRL+A -> KLIK KANAN -> KLIK MENU "Open" / "Power On" VIA UIA + KEYBOARD FALLBACK!
    private static bool InvokeFolderListActionUia(IntPtr frameHwnd, string actionLabel)
    {
        SetForegroundWindow(frameHwnd);
        Thread.Sleep(300);

        RECT fr; GetWindowRect(frameHwnd, out fr);
        int clickX = fr.Left + Math.Min(390, (fr.Right - fr.Left) / 2);
        int clickY = fr.Top + 178; // Baris ke-1 di bawah kolom Name|Status

        try
        {
            AutomationElement win = AutomationElement.FromHandle(frameHwnd);
            // Cari ListItem pertama di pane kanan (x > fr.Left + 240)
            AutomationElementCollection listItems = win.FindAll(TreeScope.Descendants, new PropertyCondition(AutomationElement.ControlTypeProperty, ControlType.ListItem));
            foreach (AutomationElement li in listItems)
            {
                Rect lr = li.Current.BoundingRectangle;
                if (!lr.IsEmpty && lr.Left >= fr.Left + 220 && lr.Top >= fr.Top + 120 && lr.Width > 30 && lr.Height > 10)
                {
                    clickX = (int)(lr.Left + Math.Min(70, lr.Width / 2));
                    clickY = (int)(lr.Top + lr.Height / 2);
                    break;
                }
            }
        }
        catch { }

        // Klik item ke-1 -> Ctrl+A (blok semua VM) -> Klik Kanan
        ClickPoint(clickX, clickY);
        Thread.Sleep(300);
        SendKeys.SendWait("^a");
        Thread.Sleep(450);
        RightClickPoint(clickX, clickY);
        Thread.Sleep(600);

        // Cari MenuItem "Open" atau "Power On" secara global di Desktop via UI Automation!
        try
        {
            AutomationElementCollection menuItems = AutomationElement.RootElement.FindAll(
                TreeScope.Descendants,
                new PropertyCondition(AutomationElement.ControlTypeProperty, ControlType.MenuItem));
            foreach (AutomationElement mi in menuItems)
            {
                string nm = (mi.Current.Name ?? "").Replace("&", "").Trim();
                if (nm.Equals(actionLabel, StringComparison.OrdinalIgnoreCase) ||
                    nm.StartsWith(actionLabel, StringComparison.OrdinalIgnoreCase))
                {
                    Rect mr = mi.Current.BoundingRectangle;
                    if (!mr.IsEmpty && mr.Width > 10 && mr.Height > 5)
                    {
                        Console.WriteLine("     [OK] Klik menu UIA '" + nm + "' di (" + (int)(mr.Left + mr.Width / 2) + "," + (int)(mr.Top + mr.Height / 2) + ")");
                        ClickPoint((int)(mr.Left + mr.Width / 2), (int)(mr.Top + mr.Height / 2));
                        Thread.Sleep(450);
                        return true;
                    }
                }
            }
        }
        catch { }

        // Fallback keyboard pasti: di menu klik kanan folder VMware, item 1 = Open, item 2 = Power On!
        Console.WriteLine("     [INFO] Menu UIA tidak terdeteksi -> pakai klik posisi menu relatif untuk '" + actionLabel + "'...");
        int offsetY = actionLabel.Equals("Open", StringComparison.OrdinalIgnoreCase) ? 14 : 38;
        ClickPoint(clickX + 35, clickY + offsetY);
        Thread.Sleep(450);
        return true;
    }

    // 4) UBAH KE SMALL THUMBNAILS VIA UIA (aman di kiri maupun kanan layar!)
    private static void ApplySmallThumbnailsUia(IntPtr frameHwnd)
    {
        SetForegroundWindow(frameHwnd);
        Thread.Sleep(250);
        EnsureLibraryVisible(frameHwnd, false);
        Thread.Sleep(300);
        RECT r; if (!GetWindowRect(frameHwnd, out r)) return;
        int btnX = r.Right - 36, btnY = r.Top + 114;
        ClickPoint(btnX, btnY);
        Thread.Sleep(550);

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
                    if (!mr.IsEmpty && mr.Width > 10 && mr.Height > 5)
                    {
                        ClickPoint((int)(mr.Left + mr.Width / 2), (int)(mr.Top + mr.Height / 2));
                        Thread.Sleep(450);
                        Console.WriteLine("     [OK] Small Thumbnails aktif (via UIA '" + nm + "').");
                        return;
                    }
                }
            }
        }
        catch { }

        // Fallback keyboard: di dropdown View Switcher, panah UP 1x -> ENTER memilih item paling bawah ("Small Thumbnails")!
        SendKeys.SendWait("{UP}{ENTER}");
        Thread.Sleep(450);
        Console.WriteLine("     [OK] Small Thumbnails aktif (via {UP}{ENTER}).");
    }

    private static bool OpenAndPowerOnFolder(IntPtr frameHwnd, string folderName, int vmCount, int vmxBefore)
    {
        string disp = string.IsNullOrEmpty(folderName) ? "My Computer" : ("Folder '" + folderName + "'");

        Console.WriteLine("  [Step A] Klik " + disp + " di Library...");
        if (!SelectFolderByUia(frameHwnd, folderName)) return false;

        Console.WriteLine("  [Step B] Ctrl+A -> Klik Kanan -> Open (" + vmCount + " VM)...");
        if (!InvokeFolderListActionUia(frameHwnd, "Open")) return false;

        int minWaitMs = Math.Max(5000, Math.Min(35000, vmCount * 700));
        Console.WriteLine("  [Step C] Menunggu SEMUA tab " + disp + " selesai terbuka (~" + (minWaitMs / 1000) + " detik)...");
        Thread.Sleep(minWaitMs);
        int stableMs = 0; string lastT = "";
        for (int s = 0; s < 30; s++)
        {
            if (IsHungAppWindow(frameHwnd)) { stableMs = 0; Thread.Sleep(500); continue; }
            StringBuilder sb = new StringBuilder(256); GetWindowText(frameHwnd, sb, 256);
            string curT = sb.ToString();
            if (curT == lastT) { stableMs += 500; if (stableMs >= 2000) break; }
            else { lastT = curT; stableMs = 0; }
            Thread.Sleep(500);
        }

        Console.WriteLine("  [Step D] Balik ke " + disp + " -> Ctrl+A -> Klik Kanan -> Power On!");
        if (!SelectFolderByUia(frameHwnd, folderName)) return false;
        if (!InvokeFolderListActionUia(frameHwnd, "Power On")) return false;

        // GATE VERIFIKASI: pastikan minimal 1 proses vmware-vmx BARU benar-benar mulai menyala sebelum lanjut Jendela 2!
        Console.WriteLine("  [Step E] Verifikasi Power On benar-benar mulai menyalakan VM...");
        bool started = false;
        for (int w = 0; w < 20; w++)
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
        if (!started)
        {
            Console.WriteLine("  [WARN] Belum terdeteksi proses vmware-vmx baru setelah klik Power On!");
            return false;
        }
        return true;
    }

    public static void RunTest(bool dryRun)
    {
        try { SetProcessDPIAware(); } catch { }
        string vmwExe = FindVmwareExe();
        string vmwVer; int vmwMaj;
        DetectVmwareVersion(out vmwVer, out vmwMaj);

        int totalVms; string savedPath;
        List<FolderGroup> folders = DetectFoldersAndSaveMemory(out totalVms, out savedPath);
        bool isVmw10 = (vmwMaj > 0 && vmwMaj <= 10);
        bool need2Win = (!isVmw10) && (folders.Count >= 2) && (totalVms > 27);

        Console.WriteLine("[1/6] Versi VMware  : " + vmwVer + " (" + (isVmw10 ? "Mode 1 Jendela maks 36 VM" : (need2Win ? "Mode 2 Jendela (4 Room)" : "Mode 1 Jendela (3 Room)")) + ")");
        Console.WriteLine("[2/6] Total VM      : " + totalVms + " VM di " + folders.Count + " folder Library:");
        for (int i = 0; i < folders.Count; i++)
            Console.WriteLine("      - Folder '" + folders[i].Name + "' : " + folders[i].VmxList.Count + " VM" + (i == 0 ? "  <-- TERBANYAK (Jendela 1)" : (i == 1 ? "  <-- Jendela 2" : "")));
        Console.WriteLine("      Ingatan PC disimpan di: " + savedPath);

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

        Console.WriteLine("\n[3/6] Membuka Jendela 1 VMware & menutup SEMUA tab lama...");
        List<IntPtr> frames = FindVmwareWindows();
        if (frames.Count == 0)
        {
            Process.Start(new ProcessStartInfo(vmwExe) { UseShellExecute = false });
            for (int w = 0; w < 24; w++) { Thread.Sleep(500); frames = FindVmwareWindows(); if (frames.Count > 0) break; }
        }
        if (frames.Count == 0) { Console.WriteLine("[ERROR] Jendela VMware tidak muncul."); return; }
        IntPtr h1 = frames[0];
        for (int ex = 1; ex < frames.Count; ex++) PostMessage(frames[ex], 0x0010, IntPtr.Zero, IntPtr.Zero);

        Rectangle wa = Screen.PrimaryScreen.WorkingArea;
        if (wa.Width < 800 || wa.Height < 500) wa = new Rectangle(0, 0, 1920, 1040);
        if (IsIconic(h1) || IsZoomed(h1)) ShowWindow(h1, 9);
        MoveWindow(h1, wa.Left + 40, wa.Top + 20, Math.Min(1200, wa.Width - 80), Math.Min(820, wa.Height - 40), true);
        Thread.Sleep(500);
        CloseAllTabsClean(h1);

        Console.WriteLine("\n[4/6] JENDELA 1: Memproses Folder '" + (string.IsNullOrEmpty(f1) ? "My Computer" : f1) + "' (" + f1c + " VM)...");
        bool ok1 = OpenAndPowerOnFolder(h1, f1, f1c, 0);
        if (!ok1)
        {
            Console.WriteLine("\n[STOP] Jendela 1 belum berhasil Power On! Proses dihentikan agar tidak miss (lihat pesan log di atas).");
            return;
        }

        if (isVmw10 && folders.Count >= 2 && !string.IsNullOrEmpty(f2))
        {
            Console.WriteLine("\n[4b/6] VMware 10 (1 Jendela): Lanjut Folder '" + f2 + "' (" + f2c + " VM) di Jendela 1...");
            OpenAndPowerOnFolder(h1, f2, f2c, Process.GetProcessesByName("vmware-vmx").Length);
        }

        IntPtr h2 = IntPtr.Zero;
        if (need2Win && !string.IsNullOrEmpty(f2))
        {
            Console.WriteLine("\n[5/6] JENDELA 2: Membuka jendela baru (-n) untuk Folder '" + f2 + "' (" + f2c + " VM)...");
            HashSet<IntPtr> known = new HashSet<IntPtr>(FindVmwareWindows());
            Process.Start(new ProcessStartInfo(vmwExe, "-n") { UseShellExecute = false });
            for (int w = 0; w < 24; w++)
            {
                Thread.Sleep(500);
                foreach (IntPtr f in FindVmwareWindows()) if (!known.Contains(f)) { h2 = f; break; }
                if (h2 != IntPtr.Zero) break;
            }
            if (h2 != IntPtr.Zero)
            {
                if (IsIconic(h2) || IsZoomed(h2)) ShowWindow(h2, 9);
                MoveWindow(h2, wa.Left + 80, wa.Top + 40, Math.Min(1100, wa.Width - 100), Math.Min(800, wa.Height - 60), true);
                Thread.Sleep(500);
                CloseAllTabsClean(h2);
                OpenAndPowerOnFolder(h2, f2, f2c, Process.GetProcessesByName("vmware-vmx").Length);
            }
        }

        Console.WriteLine("\n[6/6] Finishing: Resize 2 Jendela -> Small Thumbnails Tiap Jendela...");
        Thread.Sleep(800);
        if (h2 != IntPtr.Zero)
        {
            int w1 = (int)Math.Round(wa.Width * 0.62);
            int w2 = wa.Width - w1;
            MoveWindow(h1, wa.Left, wa.Top, w1, wa.Height, true);
            MoveWindow(h2, wa.Left + w1, wa.Top, w2, wa.Height, true);
            Thread.Sleep(500);
            ApplySmallThumbnailsUia(h1);
            ApplySmallThumbnailsUia(h2);
        }
        else
        {
            MoveWindow(h1, wa.Left, wa.Top, wa.Width, wa.Height, true);
            Thread.Sleep(500);
            ApplySmallThumbnailsUia(h1);
        }
        Console.WriteLine("\n[SELESAI] Jendela 1 & 2 sudah Power On -> Resize -> Small Thumbnails!");
    }
}
'@

Add-Type -TypeDefinition $csCode -ReferencedAssemblies @("System.Drawing", "System.Windows.Forms", "System.Web.Extensions", "WindowsBase", $uiaClient, $uiaTypes)
[VmNativeOpenerV2]::RunTest([bool]$DryRun)
