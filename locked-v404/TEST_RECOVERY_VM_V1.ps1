param(
    [switch]$DryRun,
    [switch]$AuditHistoricalLogs,
    [switch]$Watch,
    [int]$WatchIntervalSec = 60,
    [string]$Folders = "",
    [int]$MaxFolders = 0,
    [int]$TargetVm = 0,
    [int]$MaxRetriesPerHour = 2,
    [double]$MaxRamPct = 98.0,
    [int]$MaxRedoLogs = 90,
    [int]$DelaySec = 4,
    [int]$RoomDelaySec = 18,
    [switch]$NoPrompt
)

$ErrorActionPreference = "Stop"
Write-Host "============================================================================" -ForegroundColor Cyan
Write-Host "  SMART CRASH-ONLY VM RECOVERY v1.0 (POIN 3 — ANTI-BENTROK MANUAL POWER OFF)" -ForegroundColor Cyan
Write-Host "  - Pembeda  : Baca vmware.log + .vmx cleanShutdown (CRASH vs MANUAL OFF)" -ForegroundColor Green
Write-Host "  - Prioritas: VM TB (#1) didahulukan sebelum VM JOB" -ForegroundColor Green
Write-Host "  - Guard    : Maks ${MaxRetriesPerHour}x/jam per VM | RAM >= ${MaxRamPct}% STOP | Redo >= $MaxRedoLogs SKIP" -ForegroundColor Green
Write-Host "  - Larangan : 100% skip OUT CLAN, CADANGAN, luar folder aktif, mode MANUAL" -ForegroundColor Green
Write-Host "  - Massal   : >=5 VM mati dicek per-VM (jika CRASH -> start bertahap 1-per-1)" -ForegroundColor Green
Write-Host "============================================================================" -ForegroundColor Cyan
Write-Host ""

$csCode = @'
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Management;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Web.Script.Serialization;

public static class SmartVmRecoveryV1
{
    [DllImport("kernel32.dll", CharSet = CharSet.Auto, SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool GlobalMemoryStatusEx(ref MEMORYSTATUSEX lpBuffer);

    [DllImport("user32.dll")] private static extern bool IsWindowVisible(IntPtr hWnd);
    private delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lParam);
    [DllImport("user32.dll")] private static extern bool EnumWindows(EnumWindowsProc lpEnumFunc, IntPtr lParam);
    [DllImport("user32.dll")] private static extern bool EnumChildWindows(IntPtr hWndParent, EnumWindowsProc lpEnumFunc, IntPtr lParam);
    [DllImport("user32.dll")] private static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint lpdwProcessId);
    [DllImport("user32.dll", CharSet = CharSet.Auto)] private static extern int GetWindowText(IntPtr hWnd, StringBuilder lpString, int nMaxCount);
    [DllImport("user32.dll", CharSet = CharSet.Auto)] private static extern int GetClassName(IntPtr hWnd, StringBuilder lpClassName, int nMaxCount);
    [DllImport("user32.dll")] private static extern bool PostMessage(IntPtr hWnd, uint Msg, IntPtr wParam, IntPtr lParam);
    [DllImport("user32.dll")] private static extern int GetDlgCtrlID(IntPtr hwndCtl);

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Auto)]
    private struct MEMORYSTATUSEX
    {
        public uint dwLength;
        public uint dwMemoryLoad;
        public ulong ullTotalPhys;
        public ulong ullAvailPhys;
        public ulong ullTotalPageFile;
        public ulong ullAvailPageFile;
        public ulong ullTotalVirtual;
        public ulong ullAvailVirtual;
        public ulong ullAvailExtendedVirtual;
    }

    private static string _logPath = "";
    private static string _statePath = "";

    public class VmInfo
    {
        public string VmxPath = "";
        public string DisplayName = "";
        public string FolderName = "";
        public bool IsTb = false;
        public int RedoLogs = 0;
    }

    public class FolderGroup
    {
        public string Name = "";
        public List<VmInfo> Vms = new List<VmInfo>();
    }

    public class StopClassification
    {
        public string Verdict = "UNKNOWN"; // CRASH_DETECTED, ABNORMAL_EXIT, MANUAL_CLEAN_OFF, NEVER_BOOTED
        public bool ShouldRecover = false;
        public string Reason = "";
        public string LogFileUsed = "";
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

    private static double GetHostRamPct(out long usedMb, out long totalMb)
    {
        usedMb = 0; totalMb = 0;
        try
        {
            MEMORYSTATUSEX m = new MEMORYSTATUSEX();
            m.dwLength = (uint)Marshal.SizeOf(typeof(MEMORYSTATUSEX));
            if (GlobalMemoryStatusEx(ref m) && m.ullTotalPhys > 0)
            {
                totalMb = (long)(m.ullTotalPhys / (1024UL * 1024UL));
                ulong used = m.ullTotalPhys - m.ullAvailPhys;
                usedMb = (long)(used / (1024UL * 1024UL));
                return Math.Round(((double)used / (double)m.ullTotalPhys) * 100.0, 1);
            }
        }
        catch { }
        return 0.0;
    }

    private static bool IsIgnoredFolderName(string name)
    {
        string s = (name ?? "").Trim().ToLowerInvariant();
        if (string.IsNullOrEmpty(s)) return true;
        return s.Contains("cadangan") || s.Contains("backup") || s.Contains("bak") ||
               s.Contains("off") || s.Contains("mati") || s.Contains("hapus") ||
               s.Contains("unused") || s.Contains("arsip") || s.Contains("nonaktif") ||
               s.Contains("old") || s.Contains("rusak") || s.Contains("master") ||
               s.Contains("template") || s.Contains("sisa") || s.Contains("sampah") ||
               s.Contains("outclan") || s.Contains("out clan") || s.Contains("scrape");
    }

    private static bool IsForbiddenVmName(string dispName, string vmxPath)
    {
        string s = ((dispName ?? "") + " " + Path.GetFileNameWithoutExtension(vmxPath ?? "")).Trim().ToLowerInvariant();
        if (s.Contains("outclan") || s.Contains("out clan") || s.Contains("out_clan")) return true;
        if (s.Contains("scrape") || s.Contains("cadangan") || s.Contains("backup") || s.Contains("master") || s.Contains("template")) return true;
        return Regex.IsMatch(s, @"(^|\b)(00|bak|rusak|off|mati)(\b|$)");
    }

    private static bool IsTbVm(string dispName, string vmxPath)
    {
        string s = ((dispName ?? "") + " " + Path.GetFileNameWithoutExtension(vmxPath ?? "")).Trim();
        return Regex.IsMatch(s, @"(^|\b)(TB\d*|TUMBAL)(\b|$)", RegexOptions.IgnoreCase);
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

    private static string FindVmrunExe()
    {
        foreach (string c in new string[] {
            @"C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe",
            @"C:\Program Files\VMware\VMware Workstation\vmrun.exe"
        }) if (File.Exists(c)) return c;
        return "";
    }

    private static int CountRedoLogs(string vmxPath)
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

    private static List<string> ReadLastLinesSafe(string path, int maxLines)
    {
        List<string> lines = new List<string>();
        try
        {
            using (FileStream fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite))
            {
                long start = Math.Max(0, fs.Length - 32768);
                fs.Seek(start, SeekOrigin.Begin);
                using (StreamReader sr = new StreamReader(fs, Encoding.Default))
                {
                    if (start > 0) sr.ReadLine(); // skip partial line
                    string ln;
                    while ((ln = sr.ReadLine()) != null) lines.Add(ln);
                }
            }
            if (lines.Count > maxLines)
                lines = lines.GetRange(lines.Count - maxLines, maxLines);
        }
        catch { }
        return lines;
    }

    private static string ReadVmxCleanShutdownValue(string vmxPath)
    {
        try
        {
            if (!File.Exists(vmxPath)) return "";
            foreach (string raw in File.ReadAllLines(vmxPath, Encoding.Default))
            {
                Match m = Regex.Match(raw.Trim(), @"^cleanShutdown\s*=\s*""([^""]+)""", RegexOptions.IgnoreCase);
                if (m.Success) return m.Groups[1].Value.Trim().ToUpperInvariant();
            }
        }
        catch { }
        return "";
    }

    // X-Ray Calibrated VMware 10/12 Classifier:
    // Bedakan 100% akurat antara CRASH/MKS/Abnormal Exit vs Clean Manual Power Off!
    public static StopClassification ClassifyStoppedVm(string vmxPath, bool useHistoricalLogForAudit)
    {
        StopClassification res = new StopClassification();
        string dir = Path.GetDirectoryName(vmxPath);
        if (string.IsNullOrEmpty(dir) || !Directory.Exists(dir))
        {
            res.Verdict = "NEVER_BOOTED";
            res.Reason = "Folder VM tidak ditemukan";
            return res;
        }

        string logFile = Path.Combine(dir, useHistoricalLogForAudit ? "vmware-0.log" : "vmware.log");
        if (!File.Exists(logFile))
        {
            res.Verdict = "NEVER_BOOTED";
            res.Reason = Path.GetFileName(logFile) + " tidak ada (belum pernah boot)";
            return res;
        }
        res.LogFileUsed = Path.GetFileName(logFile);

        List<string> tail = ReadLastLinesSafe(logFile, 120);
        if (tail.Count == 0)
        {
            res.Verdict = "NEVER_BOOTED";
            res.Reason = "vmware.log kosong";
            return res;
        }

        string joined = string.Join("\n", tail.ToArray());
        string vmxClean = useHistoricalLogForAudit ? "" : ReadVmxCleanShutdownValue(vmxPath);

        // LAPIS 1: Cek jejak CRASH / MKS / Panic / Exception / Non-zero exit TERLEBIH DAHULU!
        // (Sekalipun Watchdog/User klik OK pada dialog error sehingga VM menutup, jejak crash tetap ada di tail!)
        Regex crashRx = new Regex(
            @"(Panic|CoreDump|Exception\s+0x[0-9A-Fa-f]+|Unexpected\s+signal|unrecoverable\s+error|Backtrace:|msg\.mks|MKS\s+has\s+unexpectedly|SVGA.*fatal|VMX\s+exit\s+\([1-9]\d*\)|Cannot\s+allocate\s+memory|Out\s+of\s+memory|NOT_IMPLEMENTED)",
            RegexOptions.IgnoreCase);
        Match cm = crashRx.Match(joined);
        if (cm.Success)
        {
            res.Verdict = "CRASH_DETECTED";
            res.ShouldRecover = true;
            res.Reason = "Terdeteksi jejak crash di " + res.LogFileUsed + ": '" + cm.Value + "'";
            return res;
        }

        // LAPIS 2: Cek jejak CLEAN MANUAL POWER OFF (terverifikasi X-Ray di VMware 12.0.1!)
        //   - Setting cleanShutdown = "TRUE" / VMAutomationPowerOff: Powering off.
        //   - VMX exit (0). / OBJLIB-LIB: ObjLib cleanup done.
        bool hasCleanSetting = Regex.IsMatch(joined, @"Setting\s+cleanShutdown\s*=\s*""TRUE""", RegexOptions.IgnoreCase);
        bool hasPowerOffOp   = Regex.IsMatch(joined, @"VMAutomationPowerOff:\s*Powering\s+off|SoftPowerOff|HardPowerOff|VMX\s+idle\s+exit", RegexOptions.IgnoreCase);
        bool hasExitZero     = Regex.IsMatch(joined, @"VMX\s+exit\s+\(0\)", RegexOptions.IgnoreCase);
        bool hasObjCleanup   = Regex.IsMatch(joined, @"ObjLib\s+cleanup\s+done", RegexOptions.IgnoreCase);

        if ((hasCleanSetting || hasPowerOffOp) && (hasExitZero || hasObjCleanup))
        {
            if (!useHistoricalLogForAudit && vmxClean == "FALSE")
            {
                res.Verdict = "ABNORMAL_EXIT";
                res.ShouldRecover = true;
                res.Reason = ".vmx masih cleanShutdown=FALSE (keluar tidak bersih)";
                return res;
            }
            res.Verdict = "MANUAL_CLEAN_OFF";
            res.ShouldRecover = false;
            res.Reason = "Clean Power Off / Manual Stop (cleanShutdown=TRUE + VMX exit 0)";
            return res;
        }

        // LAPIS 3: Tidak ada tanda VMX exit (0) maupun cleanShutdown=TRUE -> mati mendadak (OOM / proses hilang / crash keras)!
        res.Verdict = "ABNORMAL_EXIT";
        res.ShouldRecover = true;
        res.Reason = "Proses VM berakhir mendadak tanpa 'VMX exit (0)' / cleanShutdown=TRUE" + (string.IsNullOrEmpty(vmxClean) ? "" : (" (.vmx cleanShutdown=" + vmxClean + ")"));
        return res;
    }

    private static Dictionary<string, List<long>> LoadRetryState()
    {
        Dictionary<string, List<long>> map = new Dictionary<string, List<long>>(StringComparer.OrdinalIgnoreCase);
        try
        {
            if (!File.Exists(_statePath)) return map;
            string raw = File.ReadAllText(_statePath, Encoding.UTF8);
            JavaScriptSerializer js = new JavaScriptSerializer();
            Dictionary<string, object> obj = js.Deserialize<Dictionary<string, object>>(raw);
            if (obj == null) return map;
            long cutoff = DateTimeOffset.UtcNow.ToUnixTimeSeconds() - 3600;
            foreach (KeyValuePair<string, object> kv in obj)
            {
                List<long> ts = new List<long>();
                System.Collections.ArrayList arr = kv.Value as System.Collections.ArrayList;
                if (arr != null)
                {
                    foreach (object item in arr)
                    {
                        long v;
                        if (long.TryParse(Convert.ToString(item), out v) && v >= cutoff) ts.Add(v);
                    }
                }
                if (ts.Count > 0) map[kv.Key] = ts;
            }
        }
        catch { }
        return map;
    }

    private static void SaveRetryState(Dictionary<string, List<long>> map)
    {
        try
        {
            JavaScriptSerializer js = new JavaScriptSerializer();
            File.WriteAllText(_statePath, js.Serialize(map), Encoding.UTF8);
        }
        catch { }
    }

    private static string DismissAnyVmwarePopupIfPresent()
    {
        string found = "";
        HashSet<uint> vmwPids = new HashSet<uint>();
        foreach (string pn in new string[] { "vmware", "vmware-vmx" })
            foreach (Process p in Process.GetProcessesByName(pn))
            { try { vmwPids.Add((uint)p.Id); } catch { } finally { try { p.Dispose(); } catch { } } }

        EnumWindows(delegate(IntPtr hWnd, IntPtr lp)
        {
            if (!IsWindowVisible(hWnd)) return true;
            StringBuilder cls = new StringBuilder(64); GetClassName(hWnd, cls, 64);
            if (!cls.ToString().Equals("#32770", StringComparison.Ordinal)) return true;
            uint pid; GetWindowThreadProcessId(hWnd, out pid);
            StringBuilder title = new StringBuilder(256); GetWindowText(hWnd, title, 256);
            string t = title.ToString();
            if (!vmwPids.Contains(pid) && t.IndexOf("VMware", StringComparison.OrdinalIgnoreCase) < 0) return true;
            IntPtr okBtn = IntPtr.Zero;
            EnumChildWindows(hWnd, delegate(IntPtr ch, IntPtr lp2)
            {
                StringBuilder cCls = new StringBuilder(64); GetClassName(ch, cCls, 64);
                StringBuilder cTxt = new StringBuilder(256); GetWindowText(ch, cTxt, 256);
                if (cCls.ToString().Equals("Button", StringComparison.OrdinalIgnoreCase))
                {
                    int cid = GetDlgCtrlID(ch);
                    string clean = cTxt.ToString().Replace("&", "").Trim();
                    if (cid == 1 || clean.Equals("OK", StringComparison.OrdinalIgnoreCase)) okBtn = ch;
                }
                return true;
            }, IntPtr.Zero);
            found = t;
            if (okBtn != IntPtr.Zero) PostMessage(hWnd, 0x0111, (IntPtr)1, okBtn);
            else PostMessage(hWnd, 0x0010, IntPtr.Zero, IntPtr.Zero);
            return false;
        }, IntPtr.Zero);
        return found;
    }

    private static int CleanupSingleVmLock(string vmxPath)
    {
        int removed = 0;
        try
        {
            string d = Path.GetDirectoryName(vmxPath);
            if (string.IsNullOrEmpty(d) || !Directory.Exists(d)) return 0;
            // RULE PATEN ANTI-BLACKSCREEN: DILARANG menghapus *.vmx.lck saat GUI vmware.exe sedang terbuka!
            bool guiOpen = Process.GetProcessesByName("vmware").Length > 0;
            foreach (string ld in Directory.GetDirectories(d, "*.lck"))
            {
                if (guiOpen && ld.EndsWith(".vmx.lck", StringComparison.OrdinalIgnoreCase)) continue;
                try { Directory.Delete(ld, true); removed++; } catch { }
            }
            foreach (string lf in Directory.GetFiles(d, "*.lck"))
            {
                if (guiOpen && lf.EndsWith(".vmx.lck", StringComparison.OrdinalIgnoreCase)) continue;
                try { File.Delete(lf); removed++; } catch { }
            }
        }
        catch { }
        return removed;
    }

    private static int RunVmrun(string vmrunExe, string args, int timeoutMs, out string combinedOut)
    {
        combinedOut = "";
        try
        {
            ProcessStartInfo psi = new ProcessStartInfo
            {
                FileName = vmrunExe, Arguments = args, UseShellExecute = false, CreateNoWindow = true,
                RedirectStandardOutput = true, RedirectStandardError = true
            };
            using (Process p = Process.Start(psi))
            {
                string so = p.StandardOutput.ReadToEnd();
                string se = p.StandardError.ReadToEnd();
                if (!p.WaitForExit(timeoutMs)) { try { p.Kill(); } catch { } combinedOut = "TIMEOUT"; return -99; }
                combinedOut = (so + " " + se).Trim();
                return p.ExitCode;
            }
        }
        catch (Exception ex) { combinedOut = "EX: " + ex.Message; return -1; }
    }

    private static List<VmInfo> LoadTargetVmsStrict(string explicitFolders, int maxFolders, int targetVm, out List<string> skipped, out List<string> warnings)
    {
        skipped = new List<string>();
        warnings = new List<string>();
        List<VmInfo> result = new List<VmInfo>();

        string invPath = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), @"VMware\inventory.vmls");
        if (!File.Exists(invPath)) { warnings.Add("inventory.vmls tidak ditemukan"); return result; }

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
            if (isFolder && !string.IsNullOrEmpty(itemId) && !string.IsNullOrEmpty(disp)) folderIdToName[itemId] = disp;
        }

        Dictionary<string, List<VmInfo>> byFolder = new Dictionary<string, List<VmInfo>>(StringComparer.OrdinalIgnoreCase);
        List<VmInfo> roots = new List<VmInfo>();
        HashSet<string> seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);

        foreach (Dictionary<string, string> props in entries.Values)
        {
            string cfgPath = props.ContainsKey("config") ? props["config"].Trim() : "";
            string parentId = props.ContainsKey("ParentID") ? props["ParentID"].Trim() : "";
            string disp = props.ContainsKey("DisplayName") ? props["DisplayName"].Trim() : "";
            if (string.IsNullOrEmpty(cfgPath) || !cfgPath.EndsWith(".vmx", StringComparison.OrdinalIgnoreCase)) continue;
            if (!File.Exists(cfgPath)) continue;
            string fullPath = cfgPath;
            try { fullPath = Path.GetFullPath(cfgPath); } catch { }
            if (!seen.Add(fullPath)) continue;
            if (string.IsNullOrEmpty(disp)) disp = Path.GetFileNameWithoutExtension(fullPath);

            if (IsForbiddenVmName(disp, fullPath))
            {
                skipped.Add(disp + " [dilarang: OUT CLAN / CADANGAN / MASTER]");
                continue;
            }

            VmInfo vi = new VmInfo
            {
                VmxPath = fullPath,
                DisplayName = disp,
                IsTb = IsTbVm(disp, fullPath),
                RedoLogs = CountRedoLogs(fullPath)
            };

            string fName;
            if (!string.IsNullOrEmpty(parentId) && folderIdToName.TryGetValue(parentId, out fName))
            {
                vi.FolderName = fName;
                List<VmInfo> lst;
                if (!byFolder.TryGetValue(fName, out lst)) { lst = new List<VmInfo>(); byFolder[fName] = lst; }
                lst.Add(vi);
            }
            else roots.Add(vi);
        }

        HashSet<string> expSet = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        if (!string.IsNullOrEmpty(explicitFolders))
            foreach (string p in explicitFolders.Split(new char[] { ',', ';', '|' }, StringSplitOptions.RemoveEmptyEntries))
                if (!string.IsNullOrWhiteSpace(p)) expSet.Add(p.Trim());

        List<FolderGroup> groups = new List<FolderGroup>();
        foreach (KeyValuePair<string, List<VmInfo>> kv in byFolder)
        {
            if (expSet.Count > 0)
            {
                if (expSet.Contains(kv.Key.Trim())) groups.Add(new FolderGroup { Name = kv.Key, Vms = kv.Value });
                else skipped.Add("Folder '" + kv.Key + "' (" + kv.Value.Count + " VM) [tidak masuk -Folders]");
            }
            else
            {
                if (IsIgnoredFolderName(kv.Key)) skipped.Add("Folder '" + kv.Key + "' (" + kv.Value.Count + " VM) [folder nonaktif/cadangan/outclan]");
                else groups.Add(new FolderGroup { Name = kv.Key, Vms = kv.Value });
            }
        }

        groups.Sort(delegate(FolderGroup a, FolderGroup b) { int c = b.Vms.Count.CompareTo(a.Vms.Count); return c != 0 ? c : NaturalCompare(a.Name, b.Name); });
        if (expSet.Count == 0 && maxFolders == 0 && groups.Count >= 3)
            warnings.Add("MULTI-FOLDER GUARD: Terdeteksi " + groups.Count + " folder aktif -> wajib tentukan -Folders!");

        int cap = (maxFolders > 0 && maxFolders <= 2) ? maxFolders : 2;
        if (groups.Count > cap) groups = groups.GetRange(0, cap);
        if (targetVm > 0 && groups.Count >= 2 && groups[0].Vms.Count >= targetVm) groups = groups.GetRange(0, 1);

        if (groups.Count > 0)
        {
            foreach (FolderGroup fg in groups) result.AddRange(fg.Vms);
        }
        else result.AddRange(roots);

        return result;
    }

    private static bool CheckManualPauseConfig(out string reason, ref string foldersArg)
    {
        reason = "";
        try
        {
            string cfgPath = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments), @"VMwareBot\Host\config.ini");
            if (!File.Exists(cfgPath)) return false;
            foreach (string raw in File.ReadAllLines(cfgPath, Encoding.UTF8))
            {
                string t = raw.Trim();
                if (Regex.IsMatch(t, @"^(AutoBootManual|AutoRecoverPaused)\s*=\s*true$", RegexOptions.IgnoreCase) ||
                    Regex.IsMatch(t, @"^FolderAktif\s*=\s*MANUAL$", RegexOptions.IgnoreCase) ||
                    Regex.IsMatch(t, @"^AutoBootTargetVm\s*=\s*0$", RegexOptions.IgnoreCase))
                {
                    reason = t;
                    return true;
                }
                if (string.IsNullOrEmpty(foldersArg))
                {
                    Match fm = Regex.Match(t, @"^AutoBootFolders\s*=\s*(.+)$", RegexOptions.IgnoreCase);
                    if (fm.Success) foldersArg = fm.Groups[1].Value.Trim();
                }
            }
        }
        catch { }
        return false;
    }

    public static void RunPass(
        bool dryRun, bool auditHistorical, string foldersArg, int maxFoldersArg, int targetVmArg,
        int maxRetriesPerHour, double maxRamPct, int maxRedoLogs, int delaySec, int roomDelaySec, bool noPrompt)
    {
        string hostDir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments), @"VMwareBot\Host");
        Directory.CreateDirectory(hostDir);
        _logPath = Path.Combine(hostDir, "vm_recovery_v1.log");
        _statePath = Path.Combine(hostDir, "recovery_state.json");

        string pauseReason;
        if (CheckManualPauseConfig(out pauseReason, ref foldersArg))
        {
            Log("[STOP AMAN - MODE MANUAL/PAUSED] Terdeteksi '" + pauseReason + "' di config.ini -> 0 VM disentuh!", ConsoleColor.Yellow);
            return;
        }

        List<string> skipped, warnings;
        List<VmInfo> targets = LoadTargetVmsStrict(foldersArg, maxFoldersArg, targetVmArg, out skipped, out warnings);

        // GUARD KHUSUS PC SCRAPE 2: Hanya boleh recovery VM yang termasuk daftar aktif dipakai (scrape2_active_vms.json, maks 10 VM; default PB VM 1..8) -> 0% menyalakan VM WEB idle!
        bool isScrape2Rec = false;
        try
        {
            if (Regex.IsMatch(Environment.MachineName ?? "", @"\bSCRAPE\s*2\b", RegexOptions.IgnoreCase)) isScrape2Rec = true;
            string s2CfgP = Path.Combine(hostDir, "config.ini");
            if (!isScrape2Rec && File.Exists(s2CfgP))
            {
                foreach (string raw in File.ReadAllLines(s2CfgP, Encoding.UTF8))
                {
                    Match sm = Regex.Match(raw.Trim(), @"^PcName\s*=\s*(.+)$", RegexOptions.IgnoreCase);
                    if (sm.Success && Regex.IsMatch(sm.Groups[1].Value.Trim(), @"\bSCRAPE\s*2\b", RegexOptions.IgnoreCase)) { isScrape2Rec = true; break; }
                }
            }
        }
        catch { }
        if (isScrape2Rec && targets.Count > 0)
        {
            HashSet<string> s2Allow = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            string s2JsonP = Path.Combine(hostDir, "scrape2_active_vms.json");
            if (File.Exists(s2JsonP))
            {
                try
                {
                    JavaScriptSerializer jss = new JavaScriptSerializer();
                    Dictionary<string, object> obj = jss.Deserialize<Dictionary<string, object>>(File.ReadAllText(s2JsonP, Encoding.UTF8));
                    if (obj != null && obj.ContainsKey("vmxPaths") && obj["vmxPaths"] is System.Collections.IEnumerable)
                    {
                        List<string> tmp = new List<string>();
                        foreach (object it in (System.Collections.IEnumerable)obj["vmxPaths"])
                        {
                            string vp = (it == null ? "" : it.ToString()).Trim();
                            if (!string.IsNullOrEmpty(vp) && File.Exists(vp)) { try { tmp.Add(Path.GetFullPath(vp)); } catch { tmp.Add(vp); } }
                        }
                        if (tmp.Count >= 1 && tmp.Count <= 10) foreach (string vp in tmp) s2Allow.Add(vp);
                    }
                }
                catch { }
            }
            if (s2Allow.Count == 0)
            {
                foreach (VmInfo vm in targets)
                {
                    if (!Regex.IsMatch((vm.DisplayName ?? "") + " " + (vm.VmxPath ?? ""), @"(^|[\s\\/_-])VM[\s_-]*WEB\b", RegexOptions.IgnoreCase))
                    {
                        s2Allow.Add(vm.VmxPath);
                        if (s2Allow.Count >= 8) break;
                    }
                }
            }
            List<VmInfo> filteredRec = new List<VmInfo>();
            foreach (VmInfo vm in targets) if (s2Allow.Contains(vm.VmxPath)) filteredRec.Add(vm);
            Log(string.Format("  [PC SCRAPE 2 GUARD] Recovery dibatasi ke {0}/{1} VM aktif dipakai (VM WEB idle 100% di-skip).", filteredRec.Count, targets.Count), ConsoleColor.Magenta);
            targets = filteredRec;
        }

        long usedMb, totalMb;
        double ramPct = GetHostRamPct(out usedMb, out totalMb);
        HashSet<string> running = GetRunningVmxPaths();

        Log(string.Format("[1/3] Status Host: RAM={0}% ({1}/{2} GB) | Target={3} VM | Menyala={4} VM | Mati={5} VM",
            ramPct, Math.Round(usedMb / 1024.0, 1), Math.Round(totalMb / 1024.0, 1),
            targets.Count, running.Count, Math.Max(0, targets.Count - running.Count)), ConsoleColor.Cyan);

        foreach (string w in warnings) Log("  [WARN] " + w, ConsoleColor.Red);
        if (warnings.Exists(delegate(string s) { return s.StartsWith("MULTI-FOLDER GUARD"); }) && string.IsNullOrEmpty(foldersArg))
        {
            Log("[STOP AMAN] Multi-Folder Guard aktif -> tentukan -Folders!", ConsoleColor.Red);
            return;
        }
        if (targets.Count > 36 && string.IsNullOrEmpty(foldersArg))
        {
            Log("[STOP AMAN] Hard-Cap 36 VM terlewati (" + targets.Count + " VM) -> tentukan -Folders!", ConsoleColor.Red);
            return;
        }

        // Mode Audit Historical Logs (read-only verifikasi akurasi klasifikasi vmware-0.log tanpa matikan VM!)
        if (auditHistorical)
        {
            Log("\n[AUDIT READ-ONLY] Menguji akurasi detektor vmware-0.log pada " + targets.Count + " VM target...", ConsoleColor.Cyan);
            int cManual = 0, cCrash = 0, cAbn = 0, cNever = 0;
            foreach (VmInfo vm in targets)
            {
                StopClassification cl = ClassifyStoppedVm(vm.VmxPath, true);
                if (cl.Verdict == "MANUAL_CLEAN_OFF") cManual++;
                else if (cl.Verdict == "CRASH_DETECTED") cCrash++;
                else if (cl.Verdict == "ABNORMAL_EXIT") cAbn++;
                else cNever++;
                if (cl.Verdict != "MANUAL_CLEAN_OFF")
                    Log(string.Format("  [{0}] {1} ({2}) -> {3}", cl.Verdict, vm.DisplayName, vm.IsTb ? "TB" : "JOB", cl.Reason), ConsoleColor.Yellow);
            }
            Log(string.Format("[HASIL AUDIT] MANUAL_CLEAN_OFF={0} | CRASH={1} | ABNORMAL={2} | NEVER_BOOTED={3}",
                cManual, cCrash, cAbn, cNever), ConsoleColor.Green);
            return;
        }

        List<VmInfo> deadVms = new List<VmInfo>();
        foreach (VmInfo vm in targets)
            if (!running.Contains(vm.VmxPath)) deadVms.Add(vm);

        if (deadVms.Count == 0)
        {
            Log("[OK] Semua " + targets.Count + " VM target sedang MENYALA (0 VM mati, 0 aksi).", ConsoleColor.Green);
            return;
        }

        // Klasifikasi setiap VM mati & filter circuit breaker / redo logs
        Dictionary<string, List<long>> retryMap = LoadRetryState();
        List<VmInfo> toRecover = new List<VmInfo>();
        int manualOffCount = 0, breakerSkipCount = 0, redoSkipCount = 0;

        Log("\n[2/3] Analisa " + deadVms.Count + " VM mati lewat vmware.log + .vmx cleanShutdown:", ConsoleColor.Cyan);
        foreach (VmInfo vm in deadVms)
        {
            StopClassification cl = ClassifyStoppedVm(vm.VmxPath, false);
            int triesLastHr = retryMap.ContainsKey(vm.VmxPath) ? retryMap[vm.VmxPath].Count : 0;

            if (!cl.ShouldRecover)
            {
                manualOffCount++;
                Log(string.Format("  [SKIP {0}] {1} ({2}) -> {3}", cl.Verdict, vm.DisplayName, vm.IsTb ? "TB" : "JOB", cl.Reason), ConsoleColor.DarkYellow);
                continue;
            }
            if (triesLastHr >= maxRetriesPerHour)
            {
                breakerSkipCount++;
                Log(string.Format("  [ALERT CIRCUIT BREAKER] {0} ({1}) sudah {2}/{3}x retry dalam 1 jam -> STOP, butuh cek manual!",
                    vm.DisplayName, vm.IsTb ? "TB" : "JOB", triesLastHr, maxRetriesPerHour), ConsoleColor.Red);
                continue;
            }
            if (vm.RedoLogs >= maxRedoLogs)
            {
                redoSkipCount++;
                Log(string.Format("  [ALERT REDO LOG] {0} punya {1} redo logs (>={2}) -> SKIP, butuh konsolidasi snapshot!",
                    vm.DisplayName, vm.RedoLogs, maxRedoLogs), ConsoleColor.Red);
                continue;
            }

            toRecover.Add(vm);
            Log(string.Format("  [SIAP PULIHKAN - {0}] {1} ({2}, retry={3}/{4}) -> {5}",
                cl.Verdict, vm.DisplayName, vm.IsTb ? "PRIORITAS #1 TB" : "JOB", triesLastHr, maxRetriesPerHour, cl.Reason), ConsoleColor.Green);
        }

        if (toRecover.Count == 0)
        {
            Log(string.Format("\n[SELESAI] 0 VM perlu dinyalakan (ManualOff={0}, CircuitBreaker={1}, RedoLog={2}).",
                manualOffCount, breakerSkipCount, redoSkipCount), ConsoleColor.Cyan);
            return;
        }

        // PRIORITAS #1: TB didahulukan paling awal sebelum JOB!
        toRecover.Sort(delegate(VmInfo a, VmInfo b)
        {
            if (a.IsTb != b.IsTb) return a.IsTb ? -1 : 1;
            return NaturalCompare(a.DisplayName, b.DisplayName);
        });

        if (toRecover.Count >= 5)
            Log("\n[MASS-CRASH TERDETEKSI] " + toRecover.Count + " VM terkonfirmasi CRASH (bukan Power Off manual) -> pulihkan bertahap 1-per-1 (TB dulu, jeda aman)!", ConsoleColor.Yellow);

        if (ramPct >= maxRamPct)
        {
            Log(string.Format("\n[STOP AMAN - RAM KRITIS] RAM Host {0}% (>= {1}%) -> TAHAN recovery {2} VM agar tidak memicu OOM/DC massal!",
                ramPct, maxRamPct, toRecover.Count), ConsoleColor.Red);
            return;
        }

        if (dryRun)
        {
            Log("\n[DRY-RUN SELESAI] " + toRecover.Count + " VM siap dipulihkan (0 VM dinyalakan).", ConsoleColor.Cyan);
            return;
        }

        if (!noPrompt)
        {
            Console.Write("\nPulihkan " + toRecover.Count + " VM crash lewat background (nogui, TB dulu)? Ketik Y lalu Enter: ");
            string ans = (Console.ReadLine() ?? "").Trim();
            if (!ans.Equals("Y", StringComparison.OrdinalIgnoreCase))
            {
                Log("[DIBATALKAN USER] 0 VM dinyalakan.", ConsoleColor.Yellow);
                return;
            }
        }

        string vmrunExe = FindVmrunExe();
        if (string.IsNullOrEmpty(vmrunExe)) { Log("[ERROR] vmrun.exe tidak ditemukan!", ConsoleColor.Red); return; }

        Log("\n[3/3] Memulihkan " + toRecover.Count + " VM crash 1-per-1 lewat background (nogui)...", ConsoleColor.Cyan);
        int okCount = 0;
        for (int i = 0; i < toRecover.Count; i++)
        {
            VmInfo vm = toRecover[i];
            long u2, t2; double rNow = GetHostRamPct(out u2, out t2);
            if (rNow >= maxRamPct)
            {
                Log(string.Format("  [STOP RAM KRITIS] RAM mencapai {0}% (>= {1}%) di tengah recovery -> berhenti aman!", rNow, maxRamPct), ConsoleColor.Red);
                break;
            }

            string pop = DismissAnyVmwarePopupIfPresent();
            if (!string.IsNullOrEmpty(pop)) Log("  [POPUP DISMISSED]: " + pop, ConsoleColor.Yellow);

            if (GetRunningVmxPaths().Contains(vm.VmxPath))
            {
                Log(string.Format("  [{0}/{1}] {2} sudah menyala -> skip.", i + 1, toRecover.Count, vm.DisplayName), ConsoleColor.DarkGreen);
                okCount++;
                continue;
            }

            CleanupSingleVmLock(vm.VmxPath);

            // Catat percobaan ke Circuit Breaker SEBELUM start agar tidak pernah bisa loop tak terbatas!
            List<long> lst;
            if (!retryMap.TryGetValue(vm.VmxPath, out lst)) { lst = new List<long>(); retryMap[vm.VmxPath] = lst; }
            lst.Add(DateTimeOffset.UtcNow.ToUnixTimeSeconds());
            SaveRetryState(retryMap);

            string outTxt;
            int ec = RunVmrun(vmrunExe, string.Format("-T ws start \"{0}\" nogui", vm.VmxPath), 120000, out outTxt);
            if (ec == 0 && outTxt.IndexOf("Error:", StringComparison.OrdinalIgnoreCase) < 0)
            {
                okCount++;
                Log(string.Format("  [{0}/{1}] OK! {2} ({3}) pulih menyala (nogui) | retry 1 jam={4}/{5}",
                    i + 1, toRecover.Count, vm.DisplayName, vm.IsTb ? "TB" : "JOB", lst.Count, maxRetriesPerHour), ConsoleColor.Green);
            }
            else
            {
                Log(string.Format("  [{0}/{1}] GAGAL {2} (exit={3}): {4}", i + 1, toRecover.Count, vm.DisplayName, ec, outTxt), ConsoleColor.Red);
            }

            if (i + 1 < toRecover.Count)
            {
                if ((i + 1) % 9 == 0)
                {
                    Log("  --- Selesai " + (i + 1) + " VM -> jeda napas " + roomDelaySec + "s ---", ConsoleColor.Cyan);
                    Thread.Sleep(roomDelaySec * 1000);
                }
                else Thread.Sleep(Math.Max(2, delaySec) * 1000);
            }
        }

        Log(string.Format("\n[SELESAI RECOVERY v1.0] Berhasil pulih: {0}/{1} VM | ManualOff diabaikan: {2} | CircuitBreaker: {3}",
            okCount, toRecover.Count, manualOffCount, breakerSkipCount), okCount == toRecover.Count ? ConsoleColor.Green : ConsoleColor.Yellow);
    }
}
'@

$recSha = [System.Security.Cryptography.SHA256]::Create()
try {
    $recTag = ([BitConverter]::ToString($recSha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($csCode))) -replace '-', '').Substring(0, 10)
} finally {
    $recSha.Dispose()
}
$recTypeName = "SmartVmRecoveryV1_$recTag"
if (-not ($recTypeName -as [type])) {
    $csCodeVersioned = $csCode.Replace("public static class SmartVmRecoveryV1", "public static class $recTypeName")
    Add-Type -TypeDefinition $csCodeVersioned -ReferencedAssemblies @("System.Web.Extensions", "System.Management")
}

if ($Watch) {
    Write-Host "[MODE WATCH] Memantau VM mati setiap ${WatchIntervalSec} detik (Ctrl+C untuk stop)..." -ForegroundColor Cyan
    while ($true) {
        ([type]$recTypeName)::RunPass([bool]$DryRun, $false, $Folders, $MaxFolders, $TargetVm, $MaxRetriesPerHour, $MaxRamPct, $MaxRedoLogs, $DelaySec, $RoomDelaySec, $true)
        Start-Sleep -Seconds ([Math]::Max(20, $WatchIntervalSec))
    }
} else {
    ([type]$recTypeName)::RunPass([bool]$DryRun, [bool]$AuditHistoricalLogs, $Folders, $MaxFolders, $TargetVm, $MaxRetriesPerHour, $MaxRamPct, $MaxRedoLogs, $DelaySec, $RoomDelaySec, [bool]$NoPrompt)
    if (-not $DryRun) {
        # RULE PATEN GUI WAJIB MUNCUL: pastikan GUI vmware.exe terbuka & live setelah recovery!
        $rpRec = Join-Path ([System.IO.Path]::GetFullPath($env:TEMP)) ("rp_gui_rec_" + (Get-Date -Format "HHmmss") + ".ps1")
        try {
            $wcRec = New-Object System.Net.WebClient
            $wcRec.Headers.Add("User-Agent", "PB-Command-Center/RecoveryRulePaten")
            try { $wcRec.DownloadFile("https://raw.githubusercontent.com/densus23m-tech/neodygi/c86c782e24591cf86c3d4dfef42a2339da73d81e/locked-v404/ENFORCE_GUI_LIVE_RULE_PATEN.ps1", $rpRec) } finally { $wcRec.Dispose() }
            if (Test-Path -LiteralPath $rpRec) {
                & powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $rpRec -Phase PostStart -TimeoutSec 240
                Remove-Item -LiteralPath $rpRec -Force -EA SilentlyContinue
            }
        } catch {}
    }
}
