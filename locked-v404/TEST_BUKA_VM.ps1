param(
    [switch]$DryRun
)

$ErrorActionPreference = "Stop"
Write-Host "========================================================================" -ForegroundColor Cyan
Write-Host "  TEST BUKA VM OTOMATIS (VMware 10 & 12 + Deteksi Folder + Ingatan PC)" -ForegroundColor Cyan
Write-Host "  Alur: Close Tabs -> Folder Terbanyak (Open -> Power On) -> Folder 2" -ForegroundColor Cyan
Write-Host "        -> Resize Jendela -> Small Thumbnails Tiap Jendela" -ForegroundColor Cyan
Write-Host "========================================================================" -ForegroundColor Cyan
Write-Host ""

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
using System.Windows.Forms;

public static class VmNativeOpener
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
    [DllImport("user32.dll", CharSet = CharSet.Auto)] private static extern IntPtr FindWindow(string lpClassName, string lpWindowName);
    [DllImport("user32.dll")] private static extern bool ClientToScreen(IntPtr hWnd, ref POINT lpPoint);
    [DllImport("user32.dll")] private static extern int GetMenuItemCount(IntPtr hMenu);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern int GetMenuString(IntPtr hMenu, uint uIDItem, StringBuilder lpString, int nMaxCount, uint uFlag);
    [DllImport("user32.dll")] private static extern bool GetMenuItemRect(IntPtr hWnd, IntPtr hMenu, uint uItem, out RECT lprcItem);
    [DllImport("kernel32.dll", SetLastError = true)] private static extern IntPtr OpenProcess(uint dwDesiredAccess, bool bInheritHandle, uint dwProcessId);
    [DllImport("kernel32.dll", SetLastError = true)] private static extern bool CloseHandle(IntPtr hObject);
    [DllImport("kernel32.dll", SetLastError = true)] private static extern IntPtr VirtualAllocEx(IntPtr hProcess, IntPtr lpAddress, uint dwSize, uint flAllocationType, uint flProtect);
    [DllImport("kernel32.dll", SetLastError = true)] private static extern bool VirtualFreeEx(IntPtr hProcess, IntPtr lpAddress, uint dwSize, uint dwFreeType);
    [DllImport("kernel32.dll", SetLastError = true)] private static extern bool WriteProcessMemory(IntPtr hProcess, IntPtr lpBaseAddress, byte[] lpBuffer, uint nSize, out UIntPtr lpNumberOfBytesWritten);
    [DllImport("kernel32.dll", SetLastError = true)] private static extern bool ReadProcessMemory(IntPtr hProcess, IntPtr lpBaseAddress, byte[] lpBuffer, uint nSize, out UIntPtr lpNumberOfBytesRead);
    [DllImport("kernel32.dll", SetLastError = true)] private static extern bool IsWow64Process(IntPtr hProcess, out bool wow64Process);

    [StructLayout(LayoutKind.Sequential)] private struct RECT { public int Left; public int Top; public int Right; public int Bottom; }
    [StructLayout(LayoutKind.Sequential)] private struct POINT { public int X; public int Y; }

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
        totalVms = 0;
        savedPath = "";
        List<FolderGroup> groups = new List<FolderGroup>();
        Dictionary<string, List<string>> byFolder = new Dictionary<string, List<string>>(StringComparer.OrdinalIgnoreCase);
        List<string> rootVms = new List<string>();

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
                else
                {
                    if (!rootVms.Contains(cfgPath)) rootVms.Add(cfgPath);
                }
            }
        }

        foreach (KeyValuePair<string, List<string>> kv in byFolder)
        {
            FolderGroup g = new FolderGroup();
            g.Name = kv.Key;
            g.VmxList = kv.Value;
            groups.Add(g);
        }
        // Urutkan dari folder yang PALING BANYAK isi VM-nya -> Jendela 1!
        groups.Sort(delegate(FolderGroup a, FolderGroup b)
        {
            int c = b.VmxList.Count.CompareTo(a.VmxList.Count);
            if (c != 0) return c;
            return NaturalCompare(a.Name, b.Name);
        });

        string vmwVer; int vmwMaj;
        DetectVmwareVersion(out vmwVer, out vmwMaj);
        bool use2Win = (vmwMaj >= 12 || vmwMaj == 0) && groups.Count >= 2 && totalVms > 27;

        string docsDir = Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments);
        string hostDir = Path.Combine(docsDir, @"VMwareBot\Host");
        Directory.CreateDirectory(hostDir);
        savedPath = Path.Combine(hostDir, "folder_layout.json");

        List<Dictionary<string, object>> fOut = new List<Dictionary<string, object>>();
        foreach (FolderGroup g in groups)
        {
            Dictionary<string, object> fd = new Dictionary<string, object>();
            fd["name"] = g.Name;
            fd["vmCount"] = g.VmxList.Count;
            fOut.Add(fd);
        }
        Dictionary<string, object> mem = new Dictionary<string, object>();
        mem["vmwareVersion"] = vmwVer;
        mem["vmwareMajor"] = vmwMaj;
        mem["totalVms"] = totalVms;
        mem["windowMode"] = use2Win ? "2_WINDOWS_NATIVE_FOLDER" : "1_WINDOW_NATIVE_FOLDER";
        mem["folders"] = fOut;
        mem["savedAt"] = DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss");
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

    private static bool EnsureLibraryVisible(IntPtr frameHwnd, bool wantOpen, out IntPtr hEdit, out IntPtr hTree)
    {
        FindLibraryControls(frameHwnd, out hEdit, out hTree);
        if ((hTree != IntPtr.Zero || hEdit != IntPtr.Zero) == wantOpen) return true;
        SetForegroundWindow(frameHwnd);
        Thread.Sleep(200);
        SendKeys.SendWait("{F9}");
        Thread.Sleep(550);
        FindLibraryControls(frameHwnd, out hEdit, out hTree);
        if ((hTree != IntPtr.Zero || hEdit != IntPtr.Zero) == wantOpen) return true;
        RECT r;
        if (GetWindowRect(frameHwnd, out r))
        {
            ClickPoint(r.Left + 462, r.Top + 47);
            Thread.Sleep(550);
            FindLibraryControls(frameHwnd, out hEdit, out hTree);
        }
        return ((hTree != IntPtr.Zero || hEdit != IntPtr.Zero) == wantOpen);
    }

    private static string ReadTreeItemText(IntPtr hTree, IntPtr hItem)
    {
        IntPtr hProc = IntPtr.Zero, rItem = IntPtr.Zero, rText = IntPtr.Zero;
        try
        {
            uint pid; GetWindowThreadProcessId(hTree, out pid);
            if (pid == 0) return "";
            hProc = OpenProcess(0x0438, false, pid);
            if (hProc == IntPtr.Zero) return "";
            bool is32 = (IntPtr.Size == 4);
            if (IntPtr.Size == 8) { bool w64; if (IsWow64Process(hProc, out w64) && w64) is32 = true; }
            rText = VirtualAllocEx(hProc, IntPtr.Zero, 520, 0x1000, 0x04);
            rItem = VirtualAllocEx(hProc, IntPtr.Zero, 64, 0x1000, 0x04);
            if (rText == IntPtr.Zero || rItem == IntPtr.Zero) return "";
            byte[] buf = new byte[is32 ? 40 : 56];
            Buffer.BlockCopy(BitConverter.GetBytes((uint)1), 0, buf, 0, 4);
            if (is32)
            {
                Buffer.BlockCopy(BitConverter.GetBytes((uint)hItem.ToInt64()), 0, buf, 4, 4);
                Buffer.BlockCopy(BitConverter.GetBytes((uint)rText.ToInt64()), 0, buf, 16, 4);
                Buffer.BlockCopy(BitConverter.GetBytes(250), 0, buf, 20, 4);
            }
            else
            {
                Buffer.BlockCopy(BitConverter.GetBytes((ulong)hItem.ToInt64()), 0, buf, 8, 8);
                Buffer.BlockCopy(BitConverter.GetBytes((ulong)rText.ToInt64()), 0, buf, 24, 8);
                Buffer.BlockCopy(BitConverter.GetBytes(250), 0, buf, 32, 4);
            }
            UIntPtr wr; WriteProcessMemory(hProc, rItem, buf, (uint)buf.Length, out wr);
            SendMessage(hTree, 0x113E, IntPtr.Zero, rItem);
            byte[] tb = new byte[500]; UIntPtr rd; ReadProcessMemory(hProc, rText, tb, (uint)tb.Length, out rd);
            string s = Encoding.Unicode.GetString(tb);
            int n = s.IndexOf('\0');
            return (n >= 0 ? s.Substring(0, n) : s).Trim();
        }
        catch { return ""; }
        finally
        {
            if (hProc != IntPtr.Zero)
            {
                if (rItem != IntPtr.Zero) VirtualFreeEx(hProc, rItem, 0, 0x8000);
                if (rText != IntPtr.Zero) VirtualFreeEx(hProc, rText, 0, 0x8000);
                CloseHandle(hProc);
            }
        }
    }

    private static bool GetTreeItemCenter(IntPtr hTree, IntPtr hItem, out int sx, out int sy)
    {
        sx = 0; sy = 0;
        IntPtr hProc = IntPtr.Zero, rRect = IntPtr.Zero;
        try
        {
            uint pid; GetWindowThreadProcessId(hTree, out pid);
            hProc = OpenProcess(0x0438, false, pid);
            if (hProc == IntPtr.Zero) return false;
            bool is32 = (IntPtr.Size == 4);
            if (IntPtr.Size == 8) { bool w64; if (IsWow64Process(hProc, out w64) && w64) is32 = true; }
            rRect = VirtualAllocEx(hProc, IntPtr.Zero, 32, 0x1000, 0x04);
            byte[] buf = new byte[16];
            if (is32) Buffer.BlockCopy(BitConverter.GetBytes((uint)hItem.ToInt64()), 0, buf, 0, 4);
            else Buffer.BlockCopy(BitConverter.GetBytes((ulong)hItem.ToInt64()), 0, buf, 0, 8);
            UIntPtr wr; WriteProcessMemory(hProc, rRect, buf, 16, out wr);
            if (SendMessage(hTree, 0x1104, (IntPtr)1, rRect) == IntPtr.Zero) return false;
            byte[] rb = new byte[16]; UIntPtr rd; ReadProcessMemory(hProc, rRect, rb, 16, out rd);
            int l = BitConverter.ToInt32(rb, 0), t = BitConverter.ToInt32(rb, 4), r = BitConverter.ToInt32(rb, 8), b = BitConverter.ToInt32(rb, 12);
            if (b <= t) return false;
            POINT pt = new POINT { X = l + Math.Min(35, Math.Max(10, (r - l) / 2)), Y = (t + b) / 2 };
            ClientToScreen(hTree, ref pt);
            sx = pt.X; sy = pt.Y;
            return true;
        }
        catch { return false; }
        finally
        {
            if (hProc != IntPtr.Zero) { if (rRect != IntPtr.Zero) VirtualFreeEx(hProc, rRect, 0, 0x8000); CloseHandle(hProc); }
        }
    }

    private static bool GetListItem0Center(IntPtr hList, out int sx, out int sy)
    {
        sx = 0; sy = 0;
        IntPtr hProc = IntPtr.Zero, rRect = IntPtr.Zero;
        try
        {
            uint pid; GetWindowThreadProcessId(hList, out pid);
            hProc = OpenProcess(0x0438, false, pid);
            if (hProc == IntPtr.Zero) return false;
            rRect = VirtualAllocEx(hProc, IntPtr.Zero, 32, 0x1000, 0x04);
            byte[] buf = new byte[16]; // LVIR_BOUNDS = 0
            UIntPtr wr; WriteProcessMemory(hProc, rRect, buf, 16, out wr);
            if (SendMessage(hList, 0x100E, IntPtr.Zero, rRect) == IntPtr.Zero) return false;
            byte[] rb = new byte[16]; UIntPtr rd; ReadProcessMemory(hProc, rRect, rb, 16, out rd);
            int l = BitConverter.ToInt32(rb, 0), t = BitConverter.ToInt32(rb, 4), r = BitConverter.ToInt32(rb, 8), b = BitConverter.ToInt32(rb, 12);
            if (b <= t || r <= l) return false;
            POINT pt = new POINT { X = l + Math.Min(60, (r - l) / 2), Y = (t + b) / 2 };
            ClientToScreen(hList, ref pt);
            sx = pt.X; sy = pt.Y;
            return true;
        }
        catch { return false; }
        finally
        {
            if (hProc != IntPtr.Zero) { if (rRect != IntPtr.Zero) VirtualFreeEx(hProc, rRect, 0, 0x8000); CloseHandle(hProc); }
        }
    }

    private static bool SelectFolderExact(IntPtr frameHwnd, string folderName)
    {
        SetForegroundWindow(frameHwnd);
        Thread.Sleep(250);
        IntPtr hEdit, hTree;
        EnsureLibraryVisible(frameHwnd, true, out hEdit, out hTree);
        if (hTree == IntPtr.Zero) return false;

        if (hEdit != IntPtr.Zero)
        {
            RECT er;
            if (GetWindowRect(hEdit, out er))
            {
                ClickPoint(er.Left + 40, (er.Top + er.Bottom) / 2);
                Thread.Sleep(120);
                SendKeys.SendWait("^a{BACKSPACE}");
                Thread.Sleep(250);
            }
        }

        IntPtr hRoot = SendMessage(hTree, 0x110A, IntPtr.Zero, IntPtr.Zero);
        if (hRoot == IntPtr.Zero) return false;
        IntPtr target = hRoot;

        if (!string.IsNullOrEmpty(folderName))
        {
            SendMessage(hTree, 0x1102, (IntPtr)2, hRoot);
            Thread.Sleep(250);
            IntPtr hChild = SendMessage(hTree, 0x110A, (IntPtr)4, hRoot);
            IntPtr matched = IntPtr.Zero;
            int guard = 0;
            while (hChild != IntPtr.Zero && guard++ < 200)
            {
                string txt = ReadTreeItemText(hTree, hChild);
                if (string.Equals(txt, folderName.Trim(), StringComparison.OrdinalIgnoreCase)) { matched = hChild; break; }
                hChild = SendMessage(hTree, 0x110A, (IntPtr)1, hChild);
            }
            if (matched == IntPtr.Zero) return false;
            target = matched;
        }

        SendMessage(hTree, 0x1114, IntPtr.Zero, target);
        SendMessage(hTree, 0x110B, (IntPtr)9, target);
        Thread.Sleep(200);
        int sx, sy;
        if (GetTreeItemCenter(hTree, target, out sx, out sy))
        {
            ClickPoint(sx, sy);
            Thread.Sleep(450);
        }
        return true;
    }

    private static void CloseAllTabs(IntPtr frameHwnd)
    {
        SetForegroundWindow(frameHwnd);
        Thread.Sleep(250);
        for (int i = 0; i < 40; i++)
        {
            StringBuilder sb = new StringBuilder(256); GetWindowText(frameHwnd, sb, 256);
            string title = sb.ToString().Trim();
            if (title.Equals("VMware Workstation", StringComparison.OrdinalIgnoreCase) ||
                title.Equals("Home - VMware Workstation", StringComparison.OrdinalIgnoreCase)) break;
            SendKeys.SendWait("^w");
            Thread.Sleep(110);
        }
    }

    private static IntPtr FindRightListView(IntPtr frameHwnd)
    {
        IntPtr found = IntPtr.Zero;
        RECT fr; if (!GetWindowRect(frameHwnd, out fr)) return IntPtr.Zero;
        EnumChildWindows(frameHwnd, delegate(IntPtr child, IntPtr lp)
        {
            if (!IsWindowVisible(child)) return true;
            StringBuilder sc = new StringBuilder(64); GetClassName(child, sc, 64);
            if (sc.ToString().Equals("SysListView32", StringComparison.OrdinalIgnoreCase))
            {
                RECT cr;
                if (GetWindowRect(child, out cr) && cr.Left >= fr.Left + 150 && (cr.Right - cr.Left) >= 180 && (cr.Bottom - cr.Top) >= 100)
                { found = child; return false; }
            }
            return true;
        }, IntPtr.Zero);
        return found;
    }

    private static bool InvokeContextAction(IntPtr frameHwnd, string actionLabel)
    {
        SetForegroundWindow(frameHwnd);
        Thread.Sleep(250);
        IntPtr hList = FindRightListView(frameHwnd);
        int cx, cy;
        if (hList != IntPtr.Zero && GetListItem0Center(hList, out cx, out cy))
        {
            ClickPoint(cx, cy);
        }
        else if (hList != IntPtr.Zero)
        {
            RECT lr; GetWindowRect(hList, out lr);
            cx = lr.Left + 110; cy = lr.Top + 42;
            ClickPoint(cx, cy);
        }
        else
        {
            RECT fr; GetWindowRect(frameHwnd, out fr);
            cx = fr.Left + 400; cy = fr.Top + 185;
            ClickPoint(cx, cy);
        }
        Thread.Sleep(250);
        SendKeys.SendWait("^a");
        Thread.Sleep(400);
        RightClickPoint(cx, cy);
        Thread.Sleep(500);

        IntPtr hMenuWnd = FindWindow("#32768", null);
        if (hMenuWnd == IntPtr.Zero) return false;

        IntPtr hMenu = SendMessage(hMenuWnd, 0x01E1, IntPtr.Zero, IntPtr.Zero);
        if (hMenu != IntPtr.Zero)
        {
            int cnt = GetMenuItemCount(hMenu);
            for (uint i = 0; i < cnt; i++)
            {
                StringBuilder sb = new StringBuilder(128);
                GetMenuString(hMenu, i, sb, sb.Capacity, 0x0400);
                string txt = sb.ToString().Replace("&", "").Trim();
                if (txt.IndexOf(actionLabel, StringComparison.OrdinalIgnoreCase) >= 0)
                {
                    RECT ir;
                    if (GetMenuItemRect(IntPtr.Zero, hMenu, i, out ir) && ir.Bottom > ir.Top)
                    {
                        ClickPoint((ir.Left + ir.Right) / 2, (ir.Top + ir.Bottom) / 2);
                        Thread.Sleep(400);
                        return true;
                    }
                }
            }
        }
        RECT mr;
        if (GetWindowRect(hMenuWnd, out mr) && mr.Bottom > mr.Top)
        {
            int mh = mr.Bottom - mr.Top;
            int mx = (mr.Left + mr.Right) / 2;
            int my = actionLabel.Equals("Open", StringComparison.OrdinalIgnoreCase) ? (mr.Top + (int)(mh * 0.14)) : (mr.Top + (int)(mh * 0.38));
            ClickPoint(mx, my);
            Thread.Sleep(400);
            return true;
        }
        return false;
    }

    private static void ApplySmallThumbnails(IntPtr frameHwnd)
    {
        SetForegroundWindow(frameHwnd);
        Thread.Sleep(250);
        IntPtr hEdit, hTree;
        EnsureLibraryVisible(frameHwnd, false, out hEdit, out hTree);
        Thread.Sleep(300);
        RECT r; if (!GetWindowRect(frameHwnd, out r)) return;
        int btnX = r.Right - 36, btnY = r.Top + 114;
        ClickPoint(btnX, btnY);
        Thread.Sleep(500);

        IntPtr hMenuWnd = FindWindow("#32768", null);
        if (hMenuWnd != IntPtr.Zero)
        {
            IntPtr hMenu = SendMessage(hMenuWnd, 0x01E1, IntPtr.Zero, IntPtr.Zero);
            if (hMenu != IntPtr.Zero)
            {
                int cnt = GetMenuItemCount(hMenu);
                for (uint i = 0; i < cnt; i++)
                {
                    StringBuilder sb = new StringBuilder(128);
                    GetMenuString(hMenu, i, sb, sb.Capacity, 0x0400);
                    string txt = sb.ToString().Replace("&", "").Trim();
                    if (txt.IndexOf("Small", StringComparison.OrdinalIgnoreCase) >= 0)
                    {
                        RECT ir;
                        if (GetMenuItemRect(IntPtr.Zero, hMenu, i, out ir) && ir.Bottom > ir.Top)
                        {
                            ClickPoint((ir.Left + ir.Right) / 2, (ir.Top + ir.Bottom) / 2);
                            Thread.Sleep(450);
                            return;
                        }
                    }
                }
            }
            RECT mr;
            if (GetWindowRect(hMenuWnd, out mr) && mr.Bottom > mr.Top)
            {
                ClickPoint((mr.Left + mr.Right) / 2, mr.Bottom - 16);
                Thread.Sleep(450);
                return;
            }
        }
    }

    private static bool OpenAndPowerOnFolder(IntPtr frameHwnd, string folderName, int vmCount)
    {
        string disp = string.IsNullOrEmpty(folderName) ? "My Computer" : ("Folder '" + folderName + "'");
        Console.WriteLine("  -> Klik " + disp + " di Library...");
        if (!SelectFolderExact(frameHwnd, folderName)) { Console.WriteLine("  [ERROR] Gagal pilih " + disp); return false; }
        Thread.Sleep(450);

        Console.WriteLine("  -> Ctrl+A -> Klik Kanan -> Open (" + vmCount + " VM)...");
        if (!InvokeContextAction(frameHwnd, "Open")) { Console.WriteLine("  [ERROR] Gagal klik Open"); return false; }

        int minWaitMs = Math.Max(4500, Math.Min(30000, vmCount * 550));
        Console.WriteLine("  -> Menunggu semua tab selesai terbuka (~" + (minWaitMs / 1000) + " detik)...");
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

        Console.WriteLine("  -> Balik ke " + disp + " -> Ctrl+A -> Klik Kanan -> Power On!");
        if (!SelectFolderExact(frameHwnd, folderName)) return false;
        Thread.Sleep(450);
        if (!InvokeContextAction(frameHwnd, "Power On")) { Console.WriteLine("  [ERROR] Gagal klik Power On"); return false; }
        Thread.Sleep(2000);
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

        if (dryRun) { Console.WriteLine("[DRY-RUN] Selesai pengecekan tanpa membuka VMware."); return; }
        if (string.IsNullOrEmpty(vmwExe)) { Console.WriteLine("[ERROR] vmware.exe tidak ditemukan!"); return; }

        int alreadyRunning = Process.GetProcessesByName("vmware-vmx").Length;
        if (alreadyRunning > 0)
        {
            Console.WriteLine("[WARN] Saat ini masih ada " + alreadyRunning + " VM sedang menyala! Matikan semua VM dulu untuk tes bersih dari 0.");
            return;
        }

        string f1 = folders.Count >= 1 ? folders[0].Name : "";
        int f1c = folders.Count >= 1 ? folders[0].VmxList.Count : totalVms;
        string f2 = folders.Count >= 2 ? folders[1].Name : "";
        int f2c = folders.Count >= 2 ? folders[1].VmxList.Count : 0;

        Console.WriteLine("\n[3/6] Membuka Jendela 1 VMware & membersihkan semua tab lama...");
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
        CloseAllTabs(h1);

        Console.WriteLine("\n[4/6] JENDELA 1: Memproses " + (string.IsNullOrEmpty(f1) ? "My Computer" : "Folder '" + f1 + "'") + " (" + f1c + " VM)...");
        OpenAndPowerOnFolder(h1, f1, f1c);

        if (isVmw10 && folders.Count >= 2 && !string.IsNullOrEmpty(f2))
        {
            Console.WriteLine("\n[4b/6] VMware 10 (1 Jendela): Lanjut Folder '" + f2 + "' (" + f2c + " VM) di Jendela 1...");
            OpenAndPowerOnFolder(h1, f2, f2c);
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
                CloseAllTabs(h2);
                OpenAndPowerOnFolder(h2, f2, f2c);
            }
        }

        Console.WriteLine("\n[6/6] Finishing: Resize Jendela -> Atur Small Thumbnails tiap jendela...");
        Thread.Sleep(800);
        if (h2 != IntPtr.Zero)
        {
            int w1 = (int)Math.Round(wa.Width * 0.62);
            int w2 = wa.Width - w1;
            MoveWindow(h1, wa.Left, wa.Top, w1, wa.Height, true);
            MoveWindow(h2, wa.Left + w1, wa.Top, w2, wa.Height, true);
            Thread.Sleep(500);
            ApplySmallThumbnails(h1);
            ApplySmallThumbnails(h2);
        }
        else
        {
            MoveWindow(h1, wa.Left, wa.Top, wa.Width, wa.Height, true);
            Thread.Sleep(500);
            ApplySmallThumbnails(h1);
        }
        Console.WriteLine("\n[SELESAI] Semua langkah berhasil dijalankan! Silakan pantau VM menyala 1-1 dengan mulus.");
    }
}
'@

Add-Type -TypeDefinition $csCode -ReferencedAssemblies @("System.Drawing", "System.Windows.Forms", "System.Web.Extensions")
[VmNativeOpener]::RunTest([bool]$DryRun)
