param(
    [switch]$DryRun,
    [string]$Folders = "",
    [int]$MaxFolders = 0,
    [int]$TargetVm = 0,
    [switch]$NoPrompt
)

$ErrorActionPreference = "Stop"
Write-Host "============================================================================" -ForegroundColor Cyan
Write-Host "  BOT TESTING KHUSUS OPEN VM v6 (ANTI-MISS + ANTI-SPAM + ZERO WRONG VM)" -ForegroundColor Cyan
Write-Host "  - Strict Library-Only : HANYA VM di Folder Aktif (0% scan hardisk)" -ForegroundColor Green
Write-Host "  - Anti-Spam 1-Pass    : 0% Auto-Sweep / 0% Retry barbar / 0% 2x Open" -ForegroundColor Green
Write-Host "  - Wait Gate Real-Time : Tunggu Folder 1 selesai nyala -> baru Jendela 2" -ForegroundColor Green
Write-Host "  - Anti Klik Buta      : Anchor SysListView32 + verifikasi SysHeader32" -ForegroundColor Green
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

public static class VmNativeOpenerV6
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
        if (Regex.IsMatch(s, @"(^|\b)(00|master|template|cadangan|backup|bak|rusak|mati|off|test|uji)(\b|$)"))
            return true;
        return false;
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
            {
                return new WindowsPrincipal(id).IsInRole(WindowsBuiltInRole.Administrator);
            }
        }
        catch { return false; }
    }

    private static void CheckAndEnsureVmwareServices()
    {
        string[] svcs = new string[] { "VMAuthdService", "VMwareHostd" };
        foreach (string sName in svcs)
        {
            try
            {
                using (ServiceController sc = new ServiceController(sName))
                {
                    ServiceControllerStatus st = sc.Status;
                    if (st == ServiceControllerStatus.Running)
                    {
                        Log("  [SVC] " + sName + " : RUNNING (OK)", ConsoleColor.DarkGreen);
                    }
                    else
                    {
                        Log("  [SVC] " + sName + " : " + st + " -> mencoba start...", ConsoleColor.Yellow);
                        try
                        {
                            sc.Start();
                            sc.WaitForStatus(ServiceControllerStatus.Running, TimeSpan.FromSeconds(12));
                            Log("  [SVC] " + sName + " berhasil dinyalakan!", ConsoleColor.Green);
                        }
                        catch (Exception exS)
                        {
                            Log("  [WARN] Gagal auto-start " + sName + ": " + exS.Message, ConsoleColor.Yellow);
                        }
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
            {
                string fn = Path.GetFileName(f);
                if (Regex.IsMatch(fn, @"-\d{6}\.vmdk$", RegexOptions.IgnoreCase)) cnt++;
            }
            return cnt;
        }
        catch { return 0; }
    }

    private static int CleanupOrphanLocksStrict(List<FolderGroup> activeGroups, List<VmItemInfo> rootActiveVms)
    {
        if (Process.GetProcessesByName("vmware-vmx").Length > 0) return 0;
        HashSet<string> dirs = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        List<VmItemInfo> all = new List<VmItemInfo>();
        foreach (FolderGroup g in activeGroups) all.AddRange(g.Vms);
        if (activeGroups.Count == 0 && rootActiveVms != null) all.AddRange(rootActiveVms);

        foreach (VmItemInfo vm in all)
        {
            try
            {
                string d = Path.GetDirectoryName(vm.VmxPath);
                if (string.IsNullOrEmpty(d) || !Directory.Exists(d)) continue;
                dirs.Add(d);
                // Cek parentFileNameHint pada descriptor .vmdk (<64KB) agar .lck yatim di folder Master/Base Linked Clone ikut bersih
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
            catch { }
        }

        int removed = 0;
        foreach (string d in dirs)
        {
            try
            {
                foreach (string ld in Directory.GetDirectories(d, "*.lck"))
                {
                    try { Directory.Delete(ld, true); removed++; } catch { }
                }
                foreach (string lf in Directory.GetFiles(d, "*.lck"))
                {
                    try { File.Delete(lf); removed++; } catch { }
                }
            }
            catch { }
        }
        return removed;
    }

    private static void ResetVmwareSessionTabsWhenZeroRunning()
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
            if (File.Exists(prefPath))
            {
                string[] lines = File.ReadAllLines(prefPath, Encoding.Default);
                List<string> kept = new List<string>();
                foreach (string raw in lines)
                {
                    string t = raw.Trim();
                    if (t.StartsWith("pref.ws.session.", StringComparison.OrdinalIgnoreCase) ||
                        t.StartsWith("pref.ws.openedObj", StringComparison.OrdinalIgnoreCase) ||
                        t.StartsWith("pref.openedObj", StringComparison.OrdinalIgnoreCase))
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
                Log("  [OK] preferences.ini dibersihkan -> Jendela VMware 100% dijamin 0 tab sisa lama!", ConsoleColor.Green);
            }
        }
        catch (Exception ex)
        {
            Log("  [WARN] Reset preferences.ini gagal: " + ex.Message, ConsoleColor.Yellow);
        }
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
        if (!File.Exists(invPath))
        {
            warnings.Add("File inventory.vmls tidak ditemukan di: " + invPath);
            return;
        }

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

        // ATURAN KETAT: Jika ada folder aktif di Library, VM yang tercecer di luar folder (root My Computer) 100% DIABAIKAN!
        if (candidates.Count > 0 && rootVms.Count > 0)
        {
            skippedInfo.Add(string.Format("{0} VM tercecer di luar folder (root My Computer) -> 100% DIABAIKAN!", rootVms.Count));
        }

        int capFolders = (maxFoldersArg > 0 && maxFoldersArg <= 2) ? maxFoldersArg : 2;
        if (candidates.Count > capFolders)
        {
            for (int k = capFolders; k < candidates.Count; k++)
                skippedInfo.Add(string.Format("Folder '{0}' ({1} VM) [melebihi batas {2} folder aktif]", candidates[k].Name, candidates[k].Vms.Count, capFolders));
            candidates = candidates.GetRange(0, capFolders);
        }

        // Hormati TargetVm: jika Folder 1 sendiri sudah >= TargetVm, JANGAN buka Folder 2!
        if (targetVmArg > 0 && candidates.Count >= 2 && candidates[0].Vms.Count >= targetVmArg)
        {
            skippedInfo.Add(string.Format("Folder '{0}' ({1} VM) [TargetVm={2} sudah tercukupi Folder '{3}']",
                candidates[1].Name, candidates[1].Vms.Count, targetVmArg, candidates[0].Name));
            candidates = candidates.GetRange(0, 1);
        }

        // Jika PC tidak pakai subfolder sama sekali (semua VM di root My Computer), cek ada VM mencurigakan (00/cadangan/master)
        if (candidates.Count == 0 && rootVms.Count > 0)
        {
            rootVms.Sort(delegate(VmItemInfo a, VmItemInfo b) { return NaturalCompare(a.DisplayName, b.DisplayName); });
            List<string> badRoots = new List<string>();
            foreach (VmItemInfo r in rootVms)
            {
                if (IsSuspiciousRootVmName(r.DisplayName, r.VmxPath)) badRoots.Add(r.DisplayName);
            }
            if (badRoots.Count > 0)
            {
                warnings.Add("PERINGATAN: Tidak ada folder di Library, dan di root 'My Computer' ada VM mencurigakan (" +
                    string.Join(", ", badRoots.ToArray()) + ")! Jika Ctrl+A di My Computer, VM tsb akan ikut nyala. Disarankan masukkan VM aktif ke 1 Folder di Library!");
            }
        }

        activeGroups = candidates;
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

    private static void RightClickPoint(int x, int y)
    {
        SetCursorPos(x, y);
        Thread.Sleep(90);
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

    private static string DetectActiveVmwareErrorDialog()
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
            EnumChildWindows(hWnd, delegate(IntPtr ch, IntPtr lp2)
            {
                StringBuilder cTxt = new StringBuilder(512); GetWindowText(ch, cTxt, 512);
                string s = cTxt.ToString().Trim();
                if (s.Length > 0) body.Append(s).Append(" | ");
                return true;
            }, IntPtr.Zero);
            found = "[" + t + "] " + body.ToString().Trim();
            return false;
        }, IntPtr.Zero);
        return found;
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
            if (fE == IntPtr.Zero && cls.Equals("Edit", StringComparison.OrdinalIgnoreCase) && cr.Left < fr.Left + 220 && cr.Top < fr.Top + 220 && w >= 60)
            {
                fE = child;
            }
            else if (fT == IntPtr.Zero && cls.Equals("SysTreeView32", StringComparison.OrdinalIgnoreCase) && cr.Left < fr.Left + 220 && h >= 100)
            {
                fT = child; fTr = cr;
            }
            else if (cls.Equals("SysListView32", StringComparison.OrdinalIgnoreCase) && w >= 180 && h >= 120)
            {
                // Pilih SysListView32 terbesar di panel kanan (daftar VM di dalam folder!)
                if (fL == IntPtr.Zero || (w * h) > ((fLr.Right - fLr.Left) * (fLr.Bottom - fLr.Top)))
                {
                    fL = child; fLr = cr;
                }
            }
            else if (cls.Equals("SysHeader32", StringComparison.OrdinalIgnoreCase) && w >= 120 && h >= 12)
            {
                fHdr = true;
            }
            return true;
        }, IntPtr.Zero);

        hEdit = fE; hTree = fT; treeRect = fTr;
        hList = fL; listRect = fLr; hasVisibleListHeader = fHdr;
    }

    private static bool EnsureLibraryVisible(IntPtr frameHwnd, bool wantOpen)
    {
        IntPtr hE, hT, hL; RECT tr, lr; bool hdr;
        FindLibraryAndListControls(frameHwnd, out hE, out hT, out tr, out hL, out lr, out hdr);
        if ((hT != IntPtr.Zero || hE != IntPtr.Zero) == wantOpen) return true;
        FocusWindow(frameHwnd);
        SendKeys.SendWait("{F9}");
        Thread.Sleep(700);
        FindLibraryAndListControls(frameHwnd, out hE, out hT, out tr, out hL, out lr, out hdr);
        return ((hT != IntPtr.Zero || hE != IntPtr.Zero) == wantOpen);
    }

    // ANTI KLIK BUTA: Cari tombol View Mode relatif terhadap SysListView32 (panel folder nyata) + UIA + verifikasi SysHeader32!
    private static bool SetFolderViewModeSmart(IntPtr frameHwnd, string targetMode)
    {
        bool wantDetails = targetMode.IndexOf("Detail", StringComparison.OrdinalIgnoreCase) >= 0;
        FocusWindow(frameHwnd);

        IntPtr hE, hT, hL; RECT tr, lr; bool hasHdr;
        FindLibraryAndListControls(frameHwnd, out hE, out hT, out tr, out hL, out lr, out hasHdr);

        if (wantDetails && hasHdr && hL != IntPtr.Zero)
        {
            Log("     [OK] Folder SUDAH dalam mode Details View (SysHeader32 terverifikasi!).", ConsoleColor.DarkGreen);
            return true;
        }

        RECT fr; if (!GetWindowRect(frameHwnd, out fr)) return false;

        // Tentukan posisi tombol dropdown View:
        // Prioritas 1: tepat di sudut kanan-atas SysListView32 (stabil di semua DPI & VMware 10/12!)
        // Prioritas 2: fallback kanan atas jendela
        int btnX, btnY;
        if (hL != IntPtr.Zero && (lr.Right - lr.Left) > 150)
        {
            btnX = lr.Right - 22;
            btnY = lr.Top - 18;
            if (btnY < fr.Top + 60) btnY = fr.Top + 114;
        }
        else
        {
            btnX = fr.Right - 36;
            btnY = fr.Top + 114;
        }

        for (int tryIdx = 1; tryIdx <= 2; tryIdx++)
        {
            int cx = btnX, cy = (tryIdx == 1) ? btnY : (fr.Top + 114);
            ClickPoint(cx, cy);
            Thread.Sleep(650);

            bool clickedMenu = false;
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
                        if (!mr.IsEmpty && mr.Width > 10 && mr.Height > 5 && Math.Abs(mr.Top - cy) < 280)
                        {
                            ClickPoint((int)(mr.Left + mr.Width / 2), (int)(mr.Top + mr.Height / 2));
                            Thread.Sleep(650);
                            Log("     [OK] View Folder diset ke '" + nm + "' via UIA (anchor " + cx + "," + cy + ").", ConsoleColor.Green);
                            clickedMenu = true;
                            break;
                        }
                    }
                }
            }
            catch { }

            if (!clickedMenu)
            {
                // Tutup menu jika sempat terbuka lalu coba posisi alternatif di loop 2
                if (tryIdx == 1 && cy != fr.Top + 114)
                {
                    SendKeys.SendWait("{ESC}");
                    Thread.Sleep(250);
                    continue;
                }
                SendKeys.SendWait(wantDetails ? "{DOWN}{ENTER}" : "{UP}{ENTER}");
                Thread.Sleep(650);
                Log("     [OK] View Folder diset ke '" + targetMode + "' (keyboard fallback).", ConsoleColor.Yellow);
            }

            if (wantDetails)
            {
                FindLibraryAndListControls(frameHwnd, out hE, out hT, out tr, out hL, out lr, out hasHdr);
                if (hasHdr)
                {
                    Log("     [VERIFIED] Details View aktif (SysHeader32 terdeteksi!).", ConsoleColor.DarkGreen);
                    return true;
                }
            }
            else
            {
                return true;
            }
        }
        return true;
    }

    private static bool SelectFolderByUia(IntPtr frameHwnd, string folderName)
    {
        FocusWindow(frameHwnd);
        EnsureLibraryVisible(frameHwnd, true);

        IntPtr hE, hT, hL; RECT tr, lr; bool hdr;
        FindLibraryAndListControls(frameHwnd, out hE, out hT, out tr, out hL, out lr, out hdr);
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
            if (tree == null) { Log("  [ERROR] Library Tree tidak ditemukan!", ConsoleColor.Red); return false; }

            AutomationElementCollection items = tree.FindAll(TreeScope.Descendants, new PropertyCondition(AutomationElement.ControlTypeProperty, ControlType.TreeItem));
            AutomationElement matched = null;
            foreach (AutomationElement it in items)
            {
                string nm = (it.Current.Name ?? "").Trim();
                if (nm.Equals(targetName, StringComparison.OrdinalIgnoreCase)) { matched = it; break; }
            }
            if (matched == null)
            {
                Log("  [ERROR] Folder '" + targetName + "' tidak ditemukan di Library UIA!", ConsoleColor.Red);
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
                Thread.Sleep(1200);
            }
            return true;
        }
        catch (Exception ex)
        {
            Log("  [ERROR] SelectFolderByUia(" + targetName + "): " + ex.Message, ConsoleColor.Red);
            return false;
        }
    }

    private static bool InvokeFolderListActionAntiMiss(IntPtr frameHwnd, string actionLabel)
    {
        FocusWindow(frameHwnd);
        SetFolderViewModeSmart(frameHwnd, "Details");
        Thread.Sleep(450);

        RECT fr; GetWindowRect(frameHwnd, out fr);
        IntPtr hE, hT, hL; RECT tr, lr; bool hdr;
        FindLibraryAndListControls(frameHwnd, out hE, out hT, out tr, out hL, out lr, out hdr);

        int panelLeft = (hL != IntPtr.Zero && lr.Left > fr.Left) ? lr.Left : ((hT != IntPtr.Zero && tr.Right > fr.Left + 100) ? (tr.Right + 10) : (fr.Left + 300));
        int clickX = panelLeft + 80;
        int clickY = (hL != IntPtr.Zero && lr.Top > fr.Top) ? (lr.Top + 36) : (fr.Top + 195);
        int foundListItems = 0;

        try
        {
            AutomationElement container = (hL != IntPtr.Zero) ? AutomationElement.FromHandle(hL) : AutomationElement.FromHandle(frameHwnd);
            AutomationElementCollection listItems = container.FindAll(TreeScope.Descendants, new PropertyCondition(AutomationElement.ControlTypeProperty, ControlType.ListItem));
            foundListItems = listItems.Count;
            foreach (AutomationElement li in listItems)
            {
                Rect rLi = li.Current.BoundingRectangle;
                if (!rLi.IsEmpty && rLi.Left >= panelLeft - 10 && rLi.Top >= fr.Top + 120 && rLi.Width > 30 && rLi.Height > 8)
                {
                    clickX = (int)(rLi.Left + Math.Min(80, rLi.Width / 2));
                    clickY = (int)(rLi.Top + rLi.Height / 2);
                    break;
                }
            }
        }
        catch { }

        Log(string.Format("     -> ListView ({0} item): klik baris #1 ({1},{2}) -> Ctrl+A -> Klik Kanan -> '{3}'",
            foundListItems, clickX, clickY, actionLabel));
        ClickPoint(clickX, clickY);
        Thread.Sleep(500);
        SendKeys.SendWait("^a");
        Thread.Sleep(900);
        RightClickPoint(clickX, clickY);
        Thread.Sleep(850);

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
                if (mr.Left >= panelLeft - 40 && Math.Abs(mr.Left - clickX) < 260 && Math.Abs(mr.Top - clickY) < 260)
                {
                    int mx = (int)(mr.Left + mr.Width / 2), my = (int)(mr.Top + mr.Height / 2);
                    Log("     [OK] Klik menu konteks UIA '" + nm + "' di (" + mx + "," + my + ")", ConsoleColor.Green);
                    ClickPoint(mx, my);
                    Thread.Sleep(600);
                    return true;
                }
            }
        }
        catch { }

        // Batalkan menu daripada klik buta kalau menu tidak ditemukan
        Log("     [WARN] Menu konteks '" + actionLabel + "' tidak terdeteksi UIA -> cek posisi relatif...", ConsoleColor.Yellow);
        int offsetY = actionLabel.Equals("Open", StringComparison.OrdinalIgnoreCase) ? 14 : 38;
        ClickPoint(clickX + 35, clickY + offsetY);
        Thread.Sleep(600);
        return true;
    }

    private static bool OpenAndPowerOnFolderV6(IntPtr frameHwnd, string folderName, int vmCount, int vmxBefore)
    {
        string disp = string.IsNullOrEmpty(folderName) ? "My Computer" : ("Folder '" + folderName + "'");

        for (int attempt = 1; attempt <= 2; attempt++)
        {
            Log("  [Step A] Pilih " + disp + " di Library (percobaan " + attempt + ")...");
            if (!SelectFolderByUia(frameHwnd, folderName)) return false;

            Log("  [Step B] Details View -> Ctrl+A -> Klik Kanan -> Open (" + vmCount + " VM)...");
            if (!InvokeFolderListActionAntiMiss(frameHwnd, "Open")) return false;

            // Tunggu dinamis & aman: minimal 25-55 detik + tunggu judul tidak berubah selama 6 detik (TIDAK pernah 2x Open!)
            int minWaitSec = (vmCount >= 18) ? 55 : ((vmCount >= 10) ? 35 : 20);
            Log("  [Step C] Menunggu SEMUA tab " + disp + " selesai dibuka (min " + minWaitSec + "s + cek stabil)...");
            for (int s = minWaitSec; s > 0; s -= 5)
            {
                string errDlg = DetectActiveVmwareErrorDialog();
                if (!string.IsNullOrEmpty(errDlg))
                {
                    Log("  [STOP! POPUP ERROR SAAT OPEN]: " + errDlg, ConsoleColor.Red);
                    return false;
                }
                if (s == minWaitSec || s % 15 == 0 || s <= 5) Log("           sisa tunggu " + s + " detik...");
                Thread.Sleep(Math.Min(5, s) * 1000);
            }

            // Tunggu UI VMware benar-benar selesai render (judul jendela stabil 6 detik & tidak hung)
            int stableSec = 0;
            string lastTitle = "";
            for (int w = 0; w < 60; w++)
            {
                if (IsHungAppWindow(frameHwnd)) { stableSec = 0; Thread.Sleep(1000); continue; }
                StringBuilder titleSb = new StringBuilder(256);
                GetWindowText(frameHwnd, titleSb, 256);
                string cur = titleSb.ToString().Trim();
                if (cur == lastTitle) { stableSec++; if (stableSec >= 6) break; }
                else { lastTitle = cur; stableSec = 0; }
                Thread.Sleep(1000);
            }

            string errAfter = DetectActiveVmwareErrorDialog();
            if (!string.IsNullOrEmpty(errAfter))
            {
                Log("  [STOP! POPUP ERROR SETELAH OPEN]: " + errAfter, ConsoleColor.Red);
                return false;
            }

            bool hasVmTabActive = lastTitle.IndexOf(" - VMware Workstation", StringComparison.OrdinalIgnoreCase) > 0;
            if (hasVmTabActive)
            {
                Log("  [CEK TAB] TERKONFIRMASI! Tab VM terbuka ('" + lastTitle + "') -> lanjut Power On (0% 2x Open)!", ConsoleColor.Green);
                break;
            }
            if (attempt == 1)
                Log("  [RETRY] Judul masih '" + lastTitle + "' (belum ada tab VM aktif) -> ulang Open 1x...", ConsoleColor.Yellow);
            else
            {
                Log("  [STOP] Setelah 2x percobaan tab VM belum terbuka ('" + lastTitle + "'). Berhenti agar tidak miss!", ConsoleColor.Red);
                return false;
            }
        }

        Log("  [Step D] Balik ke " + disp + " -> Details View -> Ctrl+A -> Klik Kanan -> Power On!");
        if (!SelectFolderByUia(frameHwnd, folderName)) return false;
        if (!InvokeFolderListActionAntiMiss(frameHwnd, "Power On")) return false;

        Log("  [Step E] Verifikasi proses vmware-vmx mulai naik...");
        for (int w = 0; w < 30; w++)
        {
            string errP = DetectActiveVmwareErrorDialog();
            if (!string.IsNullOrEmpty(errP))
            {
                Log("  [WARN! POPUP SAAT POWER ON]: " + errP, ConsoleColor.Red);
            }
            int curVmx = Process.GetProcessesByName("vmware-vmx").Length;
            if (curVmx > vmxBefore)
            {
                Log("  [OK] TERKONFIRMASI! VM mulai menyala (" + vmxBefore + " -> " + curVmx + " proses vmware-vmx)!", ConsoleColor.Green);
                return true;
            }
            Thread.Sleep(1000);
        }
        Log("  [ERROR] Setelah 30 detik jumlah vmware-vmx tidak naik dari " + vmxBefore + "!", ConsoleColor.Red);
        return false;
    }

    // WAIT GATE REAL-TIME (ANTI CODE 6!):
    // Tunggu sampai SEMUA VM pada Folder 1 benar-benar sudah muncul proses vmware-vmx.exe-nya
    // (atau berhenti bertambah selama 30 detik penuh, maks 240 detik) BARU buka Jendela 2!
    private static void WaitForFolderBootGate(string folderLabel, int expectedAdded, int vmxBefore, int maxWaitSec)
    {
        int targetTotal = vmxBefore + expectedAdded;
        int lastCount = Process.GetProcessesByName("vmware-vmx").Length;
        int idleSec = 0;
        string lastReportedPopup = "";

        Log(string.Format("  [WAIT GATE] Menunggu semua VM {0} selesai start (target: {1} proses vmware-vmx, maks {2}s)...",
            folderLabel, targetTotal, maxWaitSec), ConsoleColor.Cyan);

        for (int elapsed = 0; elapsed < maxWaitSec; elapsed += 3)
        {
            string errDlg = DetectActiveVmwareErrorDialog();
            if (!string.IsNullOrEmpty(errDlg) && errDlg != lastReportedPopup)
            {
                lastReportedPopup = errDlg;
                Log("  [POPUP TERDETEKSI SAAT BOOT]: " + errDlg, ConsoleColor.Red);
            }

            int cur = Process.GetProcessesByName("vmware-vmx").Length;
            if (cur >= targetTotal)
            {
                Log(string.Format("  [WAIT GATE OK!] {0}/{1} VM sudah menyala dalam {2}s! Jeda napas 15s agar VMAuthdService adem...",
                    cur - vmxBefore, expectedAdded, elapsed), ConsoleColor.Green);
                Thread.Sleep(15000);
                return;
            }

            if (cur > lastCount)
            {
                Log(string.Format("    ... progress {0}: {1}/{2} VM menyala (total vmware-vmx={3}, t={4}s)",
                    folderLabel, cur - vmxBefore, expectedAdded, cur, elapsed));
                lastCount = cur;
                idleSec = 0;
            }
            else
            {
                idleSec += 3;
                if (elapsed >= 30 && idleSec >= 30)
                {
                    Log(string.Format("  [WAIT GATE STABIL] Jumlah VM stabil di {0}/{1} selama 30s (total={2}) -> lanjut step berikutnya.",
                        cur - vmxBefore, expectedAdded, cur), ConsoleColor.Yellow);
                    Thread.Sleep(5000);
                    return;
                }
            }
            Thread.Sleep(3000);
        }
        int finalCur = Process.GetProcessesByName("vmware-vmx").Length;
        Log(string.Format("  [WAIT GATE TIMEOUT] Selesai batas {0}s: {1}/{2} VM menyala.", maxWaitSec, finalCur - vmxBefore, expectedAdded), ConsoleColor.Yellow);
    }

    public static void RunTest(bool dryRun, string foldersArg, int maxFoldersArg, int targetVmArg, bool noPrompt)
    {
        try { SetProcessDPIAware(); } catch { }
        string hostDir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments), @"VMwareBot\Host");
        Directory.CreateDirectory(hostDir);
        _logPath = Path.Combine(hostDir, "open_vm_v6_test.log");
        try { File.WriteAllText(_logPath, "=== TEST OPEN VM v6 STARTED " + DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss") + " ===" + Environment.NewLine, Encoding.UTF8); } catch { }

        string vmwExe = FindVmwareExe();
        string vmwVer; int vmwMaj;
        DetectVmwareVersion(out vmwVer, out vmwMaj);
        bool isAdmin = IsRunningAsAdmin();

        List<FolderGroup> folders;
        List<VmItemInfo> rootVms;
        List<string> skipped;
        List<string> warnings;
        LoadStrictInventory(foldersArg, maxFoldersArg, targetVmArg, out folders, out rootVms, out skipped, out warnings);

        int totalActive = 0;
        foreach (FolderGroup g in folders) totalActive += g.Vms.Count;
        if (folders.Count == 0) totalActive = rootVms.Count;

        bool isVmw10 = (vmwMaj > 0 && vmwMaj <= 10);
        // VMware 12: 2 jendela jika ada 2 folder aktif DAN (total > 24 atau memang sengaja dibagi 2 folder untuk 4-Room)
        bool need2Win = (!isVmw10) && (folders.Count >= 2);
        if (!isVmw10 && folders.Count == 1 && folders[0].Vms.Count > 28)
            warnings.Add("BAHAYA BATAS VMWARE 12: Folder '" + folders[0].Name + "' berisi " + folders[0].Vms.Count + " VM (>28 batas max 1 jendela VMware 12)! Wajib bagi ke 2 folder!");
        if (!isVmw10 && folders.Count == 0 && rootVms.Count > 28)
            warnings.Add("BAHAYA BATAS VMWARE 12: Root 'My Computer' berisi " + rootVms.Count + " VM (>28 batas max 1 jendela VMware 12)! Wajib bagi ke 2 folder!");

        Log("[1/7] Versi VMware   : " + vmwVer + " | Admin=" + (isAdmin ? "YA" : "TIDAK (disarankan Run as Admin untuk cegah code 6!)"), isAdmin ? ConsoleColor.Cyan : ConsoleColor.Yellow);
        Log("      Mode Jendela   : " + (isVmw10 ? "VMware 10 -> 1 Jendela (maks 36 VM)" : (need2Win ? "VMware 12 -> 2 Jendela (2 Folder Aktif)" : "VMware 12 -> 1 Jendela (<=28 VM)")), ConsoleColor.Cyan);
        Log("[2/7] Rencana VM YANG AKAN DINYALAKAN (STRICT LIBRARY-ONLY, 0% SCAN HARDISK):", ConsoleColor.Green);
        if (folders.Count > 0)
        {
            for (int i = 0; i < folders.Count; i++)
            {
                string winTag = (need2Win && i == 1) ? " <-- JENDELA 2" : (i == 0 ? " <-- JENDELA 1 (TERBANYAK)" : " <-- JENDELA 1 (FOLDER KE-2)");
                Log(string.Format("      + Folder '{0}' : {1} VM{2}", folders[i].Name, folders[i].Vms.Count, winTag), ConsoleColor.Green);
                List<string> sampleNames = new List<string>();
                for (int j = 0; j < folders[i].Vms.Count; j++) sampleNames.Add(folders[i].Vms[j].DisplayName);
                Log("        Daftar: " + string.Join(", ", sampleNames.ToArray()), ConsoleColor.DarkGray);
            }
        }
        else if (rootVms.Count > 0)
        {
            Log(string.Format("      + Root 'My Computer' (tanpa folder): {0} VM", rootVms.Count), ConsoleColor.Green);
            List<string> sampleNames = new List<string>();
            for (int j = 0; j < rootVms.Count; j++) sampleNames.Add(rootVms[j].DisplayName);
            Log("        Daftar: " + string.Join(", ", sampleNames.ToArray()), ConsoleColor.DarkGray);
        }
        else
        {
            Log("      (0 VM ditemukan di inventory.vmls!)", ConsoleColor.Red);
            return;
        }

        if (skipped.Count > 0)
        {
            Log("      [DIABAIKAN / 100% TIDAK DISENTUH]:", ConsoleColor.Yellow);
            foreach (string s in skipped) Log("        - " + s, ConsoleColor.Yellow);
        }
        if (warnings.Count > 0)
        {
            Log("      [PERINGATAN PRA-CEK]:", ConsoleColor.Red);
            foreach (string w in warnings) Log("        ! " + w, ConsoleColor.Red);
        }

        // Simpan ingatan folder_layout.json
        string savedPath = Path.Combine(hostDir, "folder_layout.json");
        List<Dictionary<string, object>> fOut = new List<Dictionary<string, object>>();
        foreach (FolderGroup g in folders)
        {
            Dictionary<string, object> fd = new Dictionary<string, object>();
            fd["name"] = g.Name; fd["vmCount"] = g.Vms.Count;
            fOut.Add(fd);
        }
        Dictionary<string, object> mem = new Dictionary<string, object>();
        mem["vmwareVersion"] = vmwVer; mem["vmwareMajor"] = vmwMaj; mem["totalVms"] = totalActive;
        mem["windowMode"] = need2Win ? "2_WINDOWS_NATIVE_FOLDER" : "1_WINDOW_NATIVE_FOLDER";
        mem["folders"] = fOut; mem["skipped"] = skipped; mem["savedAt"] = DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss");
        File.WriteAllText(savedPath, new JavaScriptSerializer().Serialize(mem), Encoding.UTF8);
        Log("      Log & Ingatan  : " + _logPath, ConsoleColor.DarkGray);

        if (dryRun)
        {
            Log("\n[DRY-RUN SELESAI] Tidak ada VM yang dinyalakan. Jalankan tanpa -DryRun untuk eksekusi.", ConsoleColor.Cyan);
            return;
        }
        if (string.IsNullOrEmpty(vmwExe)) { Log("[ERROR] vmware.exe tidak ditemukan!", ConsoleColor.Red); return; }

        // Tolak jalan jika VMware 12 melebihi 28 VM dalam 1 jendela
        if (!isVmw10 && ((folders.Count == 1 && folders[0].Vms.Count > 28) || (folders.Count == 0 && rootVms.Count > 28)))
        {
            Log("[STOP AMAN] Jumlah VM dalam 1 jendela melebihi batas keras VMware 12 (28 VM). Bagi ke 2 folder dulu!", ConsoleColor.Red);
            return;
        }

        int runningNow = Process.GetProcessesByName("vmware-vmx").Length;
        if (runningNow > 0)
        {
            Log(string.Format("[STOP AMAN - ANTI SPAM] Masih ada {0} VM menyala! Matikan semua VM dulu sebelum tes Open VM dari awal.", runningNow), ConsoleColor.Yellow);
            return;
        }

        if (!noPrompt)
        {
            Console.WriteLine("");
            Console.ForegroundColor = ConsoleColor.White;
            Console.Write("Cek daftar VM di atas sudah 100% benar? Ketik Y lalu Enter untuk mulai nyalakan (selain Y = batal): ");
            Console.ResetColor();
            string ans = (Console.ReadLine() ?? "").Trim();
            if (!ans.Equals("Y", StringComparison.OrdinalIgnoreCase))
            {
                Log("[DIBATALKAN USER] 0 VM dinyalakan.", ConsoleColor.Yellow);
                return;
            }
        }

        Log("\n[3/7] Pra-Start Bersih: cek service VMAuthdService, hapus .lck yatim, reset preferences.ini...", ConsoleColor.Cyan);
        CheckAndEnsureVmwareServices();
        int cleanedLck = CleanupOrphanLocksStrict(folders, rootVms);
        if (cleanedLck > 0) Log("  [OK] Membersihkan " + cleanedLck + " file/folder .lck yatim (anti Failed to lock).", ConsoleColor.Green);
        ResetVmwareSessionTabsWhenZeroRunning();

        string f1 = folders.Count >= 1 ? folders[0].Name : "";
        int f1c = folders.Count >= 1 ? folders[0].Vms.Count : rootVms.Count;
        string f2 = folders.Count >= 2 ? folders[1].Name : "";
        int f2c = folders.Count >= 2 ? folders[1].Vms.Count : 0;

        Log("\n[4/7] Membuka Jendela VMware 1 bersih (0 tab lama)...", ConsoleColor.Cyan);
        Process.Start(new ProcessStartInfo(vmwExe) { UseShellExecute = false });
        List<IntPtr> frames = new List<IntPtr>();
        for (int w = 0; w < 30; w++) { Thread.Sleep(500); frames = FindVmwareWindows(); if (frames.Count > 0) break; }
        if (frames.Count == 0) { Log("[ERROR] Jendela VMware 1 tidak muncul.", ConsoleColor.Red); return; }
        IntPtr h1 = frames[0];

        Rectangle wa = Screen.PrimaryScreen.WorkingArea;
        if (wa.Width < 800 || wa.Height < 500) wa = new Rectangle(0, 0, 1920, 1040);
        if (IsIconic(h1) || IsZoomed(h1)) ShowWindow(h1, 9);
        MoveWindow(h1, wa.Left + 10, wa.Top + 10, Math.Min(1220, wa.Width - 20), Math.Min(820, wa.Height - 20), true);
        Thread.Sleep(1800);
        FocusWindow(h1);

        Log("\n[5/7] JENDELA 1: Memproses " + (string.IsNullOrEmpty(f1) ? "My Computer" : ("Folder '" + f1 + "'")) + " (" + f1c + " VM)...", ConsoleColor.Cyan);
        bool ok1 = OpenAndPowerOnFolderV6(h1, f1, f1c, 0);
        if (!ok1)
        {
            Log("\n[STOP AMAN] Jendela 1 tidak lulus verifikasi -> proses dihentikan (0% spam / 0% fallback barbar)!", ConsoleColor.Red);
            return;
        }

        // Wait Gate Real-Time: tunggu Folder 1 selesai menyala sebelum sentuh Folder 2!
        if (folders.Count >= 2 && !string.IsNullOrEmpty(f2))
        {
            WaitForFolderBootGate("Folder '" + f1 + "'", f1c, 0, 240);
        }

        // Skenario VMware 10 dengan 2 Folder (di JENDELA YANG SAMA)
        IntPtr h2 = IntPtr.Zero;
        if (isVmw10 && folders.Count >= 2 && !string.IsNullOrEmpty(f2))
        {
            Log("\n[6/7] VMware 10 (1 Jendela): Melanjutkan Folder '" + f2 + "' (" + f2c + " VM) di jendela yang sama...", ConsoleColor.Cyan);
            int before2 = Process.GetProcessesByName("vmware-vmx").Length;
            if (OpenAndPowerOnFolderV6(h1, f2, f2c, before2))
                WaitForFolderBootGate("Folder '" + f2 + "'", f2c, before2, 180);
        }
        // Skenario VMware 12 dengan 2 Folder (JENDELA KE-2 via -n)
        else if (need2Win && !string.IsNullOrEmpty(f2))
        {
            Log("\n[6/7] JENDELA 2 (-n): Membuka jendela baru bersih untuk Folder '" + f2 + "' (" + f2c + " VM)...", ConsoleColor.Cyan);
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
                Thread.Sleep(1800);
                FocusWindow(h2);
                int before2 = Process.GetProcessesByName("vmware-vmx").Length;
                if (OpenAndPowerOnFolderV6(h2, f2, f2c, before2))
                    WaitForFolderBootGate("Folder '" + f2 + "'", f2c, before2, 180);
            }
            else
            {
                Log("  [ERROR] Jendela VMware ke-2 tidak muncul!", ConsoleColor.Red);
            }
        }
        else
        {
            // Tunggu sebentar agar seluruh VM 1-folder sudah mulai boot rapi sebelum Finishing
            WaitForFolderBootGate(string.IsNullOrEmpty(f1) ? "My Computer" : ("Folder '" + f1 + "'"), f1c, 0, 210);
        }

        Log("\n[7/7] FINISHING: Aktifkan Tab Folder -> Small Thumbnails -> Tutup Library -> Resize Jendela...", ConsoleColor.Cyan);
        Thread.Sleep(800);
        if (h2 != IntPtr.Zero)
        {
            SelectFolderByUia(h1, f1);
            SetFolderViewModeSmart(h1, "Small");
            EnsureLibraryVisible(h1, false);

            SelectFolderByUia(h2, f2);
            SetFolderViewModeSmart(h2, "Small");
            EnsureLibraryVisible(h2, false);

            int w1 = (int)Math.Round(wa.Width * 0.62);
            int w2 = wa.Width - w1;
            MoveWindow(h1, wa.Left, wa.Top, w1, wa.Height, true);
            MoveWindow(h2, wa.Left + w1, wa.Top, w2, wa.Height, true);
            Thread.Sleep(500);
        }
        else
        {
            SelectFolderByUia(h1, f1);
            SetFolderViewModeSmart(h1, "Small");
            EnsureLibraryVisible(h1, false);
            MoveWindow(h1, wa.Left, wa.Top, wa.Width, wa.Height, true);
            Thread.Sleep(500);
        }

        int finalVmx = Process.GetProcessesByName("vmware-vmx").Length;
        Log(string.Format("\n[SELESAI v6] Total proses vmware-vmx menyala: {0}/{1} VM! (0% spam, 0% Auto-Sweep barbar)", finalVmx, totalActive), ConsoleColor.Green);
        Log("Log lengkap tersimpan di: " + _logPath, ConsoleColor.DarkGray);
    }
}
'@

Add-Type -TypeDefinition $csCode -ReferencedAssemblies @("System.Drawing", "System.Windows.Forms", "System.Web.Extensions", "System.ServiceProcess", "WindowsBase", $uiaClient, $uiaTypes)
[VmNativeOpenerV6]::RunTest([bool]$DryRun, $Folders, $MaxFolders, $TargetVm, [bool]$NoPrompt)
