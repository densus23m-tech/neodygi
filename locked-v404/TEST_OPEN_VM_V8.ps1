param(
    [switch]$DryRun,
    [switch]$FixViewOnly,
    [switch]$SkipStartVm,
    [string]$Folders = "",
    [int]$MaxFolders = 0,
    [int]$TargetVm = 0,
    [int]$DelaySec = 4,
    [int]$RoomDelaySec = 18,
    [int]$TabDelayMs = 900,
    [int]$OpenTabsSettleSec = 3,
    [ValidateSet("nogui", "gui")]
    [string]$StartMode = "nogui",
    [switch]$NoPrompt,
    [ValidateSet("OWNER", "MT_PB", "AUTO_REBOOT")]
    [string]$TriggerReason = "OWNER",
    [int]$MaxRebootUptimeSec = 120,
    [int]$InitialUptimeSec = -1,
    [string]$OnlyVmxList = "",
    [switch]$SimulateZeroRunning
)

$ErrorActionPreference = "Stop"

# Helper akurat membaca Windows CPU Up Time (detik, sama persis dengan Task Manager -> CPU -> Up time)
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
$currentUptimeSec = [int][Math]::Floor(([PbUptimeNative]::GetTickCount64()) / 1000.0)
$effectiveUptimeSec = if ($InitialUptimeSec -ge 0) { $InitialUptimeSec } else { $currentUptimeSec }

Write-Host "============================================================================" -ForegroundColor Cyan
Write-Host "  BOT OPEN VM v9.5 (AUTO-BOOT-FOLDERS CONFIG LOCK + PC SCRAPE 2 SELECTIVE GUARD + GOLDEN INVENTORY GUARDIAN + 3 KONDISI)" -ForegroundColor Cyan
Write-Host "  Aturan Resmi Open Semua VM HANYA diizinkan saat:" -ForegroundColor Yellow
Write-Host "    1) PC habis restart (CPU Up Time < ${MaxRebootUptimeSec} detik / 2 menit)" -ForegroundColor Yellow
Write-Host "    2) Maintenance PB (MT_PB)" -ForegroundColor Yellow
Write-Host "    3) Perintah langsung Owner (OWNER)" -ForegroundColor Yellow
Write-Host "  Trigger Saat Ini : $TriggerReason | CPU Up Time: ${effectiveUptimeSec}s (live=${currentUptimeSec}s)" -ForegroundColor Green
Write-Host "============================================================================" -ForegroundColor Cyan
Write-Host ""

# === CLEANUP PROSES SOP LAMA YANG MUNGKIN NYANGKUT (BUKAN $PID / PARENT, UMUR > 90 DETIK) ===
try {
    $myParentPid = 0
    try {
        $meProc = Get-CimInstance Win32_Process -Filter "ProcessId=$PID" -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($meProc -and $meProc.ParentProcessId) { $myParentPid = [int]$meProc.ParentProcessId }
    } catch {}
    $nowDt = Get-Date
    foreach ($oldPs in @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue)) {
        $opid = [int]$oldPs.ProcessId
        if ($opid -eq $PID -or $opid -eq $myParentPid) { continue }
        $cl = [string]$oldPs.CommandLine
        if ($cl -match '(?i)-File\s+"?[^"]*(OPEN_VM_V88_SOP|TEST_OPEN_VM_V8)\.ps1') {
            $ageSec = 999
            try { if ($oldPs.CreationDate) { $ageSec = ($nowDt - $oldPs.CreationDate).TotalSeconds } } catch {}
            if ($ageSec -ge 90) {
                try { Stop-Process -Id $opid -Force -ErrorAction SilentlyContinue } catch {}
            }
        }
    }
} catch {}

# === SESSION-0 GUARD (Cegah hang GUI di Non-Interactive Session 0) ===
$curSessionId = try { (Get-Process -Id $PID).SessionId } catch { 1 }
if ($curSessionId -eq 0 -and ($FixViewOnly -or $SkipStartVm)) {
    Write-Host "[SESSION-0 GUARD] Proses berjalan di Non-Interactive Session 0 -> skip GUI SOP agar tidak deadlock (jalankan di Interactive Session 1)." -ForegroundColor Yellow
    exit 0
}

# === CEK CEPAT BIOS VIRTUALIZATION (SVM Mode / Intel VT-x) ===
if (-not $FixViewOnly -and -not $DryRun) {
    try {
        $cpuInfo = Get-CimInstance -ClassName Win32_Processor -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($cpuInfo -and ($cpuInfo.VirtualizationFirmwareEnabled -eq $false)) {
            $csInfo = Get-CimInstance -ClassName Win32_ComputerSystem -ErrorAction SilentlyContinue | Select-Object -First 1
            if (-not ($csInfo -and $csInfo.HypervisorPresent)) {
                Write-Host "============================================================================" -ForegroundColor Red
                Write-Host "  [STOP AMAN - BIOS VIRTUALIZATION MATI!]" -ForegroundColor Red
                Write-Host "  CPU: $($cpuInfo.Name)" -ForegroundColor Yellow
                Write-Host "  SVM Mode (AMD) / Intel VT-x di BIOS PC ini masih DISABLED!" -ForegroundColor Yellow
                Write-Host "  Jika dipaksa start, semua VM akan crash 'Error: The operation was canceled' (cpuid.c:376)." -ForegroundColor Yellow
                Write-Host "  Solusi: Restart PC -> masuk BIOS (Del/F2) -> aktifkan SVM Mode / VT-x -> F10 Save!" -ForegroundColor Cyan
                Write-Host "============================================================================" -ForegroundColor Red
                exit 1
            }
        }
    } catch {}
}

# === GERBANG KERAS ATURAN 3 KONDISI (0% kompromi!) ===
if (-not $FixViewOnly -and -not $DryRun) {
    if ($TriggerReason -eq "AUTO_REBOOT" -and $effectiveUptimeSec -ge $MaxRebootUptimeSec) {
        Write-Host "[STOP AMAN - ATURAN OPEN SEMUA VM v8.5] Trigger=AUTO_REBOOT DITOLAK!" -ForegroundColor Red
        Write-Host "  CPU Up Time terdeteksi = ${effectiveUptimeSec} detik (>= ${MaxRebootUptimeSec} detik / 2 menit)." -ForegroundColor Yellow
        Write-Host "  Kondisi bukan PC baru habis restart -> 0 jendela VMware dibuka, 0 VM dinyalakan!" -ForegroundColor Yellow
        try {
            $logDir = Join-Path ([Environment]::GetFolderPath("MyDocuments")) "VMwareBot\Host"
            New-Item -ItemType Directory -Path $logDir -Force | Out-Null
            Add-Content -Path (Join-Path $logDir "open_vm_v8_test.log") -Value ("[" + (Get-Date -Format "yyyy-MM-dd HH:mm:ss") + "] [STOP AMAN - ATURAN 3 KONDISI] AUTO_REBOOT ditolak: CPU Uptime=${effectiveUptimeSec}s >= ${MaxRebootUptimeSec}s (0 VM dinyalakan)") -Encoding UTF8
        } catch {}
        exit 0
    }
}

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

public static class VmHybridOpenerV8
{
    [DllImport("kernel32.dll")] private static extern uint GetCurrentThreadId();
    [DllImport("user32.dll")] private static extern bool SetProcessDPIAware();
    [DllImport("user32.dll")] private static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] private static extern bool AttachThreadInput(uint idAttach, uint idAttachTo, bool fAttach);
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
    [DllImport("user32.dll")] private static extern void keybd_event(byte bVk, byte bScan, uint dwFlags, UIntPtr dwExtraInfo);
    [DllImport("user32.dll")] private static extern bool PostMessage(IntPtr hWnd, uint Msg, IntPtr wParam, IntPtr lParam);
    [DllImport("user32.dll", CharSet = CharSet.Auto)] private static extern IntPtr SendMessage(IntPtr hWnd, uint Msg, IntPtr wParam, IntPtr lParam);
    [DllImport("user32.dll")] private static extern int GetDlgCtrlID(IntPtr hwndCtl);
    [DllImport("user32.dll")] private static extern int GetMenuItemCount(IntPtr hMenu);
    [DllImport("user32.dll", CharSet = CharSet.Auto)] private static extern int GetMenuString(IntPtr hMenu, uint uIDItem, StringBuilder lpString, int nMaxCount, uint uFlag);
    [DllImport("user32.dll")] private static extern bool GetMenuItemRect(IntPtr hWnd, IntPtr hMenu, uint uItem, out RECT lprcItem);
    [DllImport("user32.dll")] private static extern uint GetMenuState(IntPtr hMenu, uint uId, uint uFlags);
    [DllImport("user32.dll")] private static extern bool ClientToScreen(IntPtr hWnd, ref POINT lpPoint);
    [DllImport("kernel32.dll", SetLastError = true)] private static extern IntPtr OpenProcess(uint dwDesiredAccess, bool bInheritHandle, uint dwProcessId);
    [DllImport("kernel32.dll", SetLastError = true)] private static extern bool CloseHandle(IntPtr hObject);
    [DllImport("kernel32.dll", SetLastError = true)] private static extern IntPtr VirtualAllocEx(IntPtr hProcess, IntPtr lpAddress, uint dwSize, uint flAllocationType, uint flProtect);
    [DllImport("kernel32.dll", SetLastError = true)] private static extern bool VirtualFreeEx(IntPtr hProcess, IntPtr lpAddress, uint dwSize, uint dwFreeType);
    [DllImport("kernel32.dll", SetLastError = true)] private static extern bool ReadProcessMemory(IntPtr hProcess, IntPtr lpBaseAddress, byte[] lpBuffer, uint nSize, out UIntPtr lpNumberOfBytesRead);
    [DllImport("kernel32.dll", SetLastError = true)] private static extern bool WriteProcessMemory(IntPtr hProcess, IntPtr lpBaseAddress, byte[] lpBuffer, uint nSize, out UIntPtr lpNumberOfBytesWritten);
    [DllImport("kernel32.dll", SetLastError = true)] private static extern bool IsWow64Process(IntPtr hProcess, out bool wow64Process);

    [StructLayout(LayoutKind.Sequential)] private struct RECT { public int Left; public int Top; public int Right; public int Bottom; }
    [StructLayout(LayoutKind.Sequential)] private struct POINT { public int X; public int Y; }

    private const uint KEYEVENTF_KEYUP = 0x0002;
    private const byte VK_BACK = 0x08;
    private const byte VK_RETURN = 0x0D;
    private const byte VK_CONTROL = 0x11;
    private const byte VK_ESCAPE = 0x1B;
    private const byte VK_END = 0x23;
    private const byte VK_UP = 0x26;
    private const byte VK_RIGHT = 0x27;
    private const byte VK_A = 0x41;
    private const byte VK_F9 = 0x78;

    private static void PressVk(byte vk)
    {
        keybd_event(vk, 0, 0, UIntPtr.Zero);
        Thread.Sleep(45);
        keybd_event(vk, 0, KEYEVENTF_KEYUP, UIntPtr.Zero);
        Thread.Sleep(55);
    }

    private static void SendCtrlKey(byte vk)
    {
        keybd_event(VK_CONTROL, 0, 0, UIntPtr.Zero);
        Thread.Sleep(35);
        keybd_event(vk, 0, 0, UIntPtr.Zero);
        Thread.Sleep(45);
        keybd_event(vk, 0, KEYEVENTF_KEYUP, UIntPtr.Zero);
        Thread.Sleep(35);
        keybd_event(VK_CONTROL, 0, KEYEVENTF_KEYUP, UIntPtr.Zero);
        Thread.Sleep(55);
    }

    // Timeout guard anti-hang untuk semua panggilan UIAutomation (COM/cross-process SendMessage!)
    private static bool RunWithTimeout(int timeoutMs, Action work)
    {
        bool done = false;
        Exception err = null;
        Thread th = new Thread(delegate()
        {
            try { work(); done = true; }
            catch (Exception ex) { err = ex; }
        });
        th.IsBackground = true;
        try { th.SetApartmentState(ApartmentState.MTA); } catch { }
        th.Start();
        if (!th.Join(timeoutMs))
        {
            return false;
        }
        return done && err == null;
    }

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

    // =========================================================================
    // GUARD KHUSUS PC SCRAPE 2 (ANTI CPU BOTTLENECK — MAKS 10 VM AKTIF SAJA!)
    // - PC SCRAPE 2 punya 16 VM di Library (8 PB + 8 VM WEB) di Ryzen 7 1800X.
    // - Saat PC mati (reboot/cold boot) ATAU saat matikan semua VM lalu re-open,
    //   HANYA nyalakan VM yang sedang/terakhir dipakai (<= 10 VM), JANGAN semua 16 VM!
    // =========================================================================
    private const int SCRAPE2_MAX_ACTIVE_VMS = 10;

    private static string GetScrape2ActiveJsonPath(string hostDir)
    {
        return Path.Combine(hostDir, "scrape2_active_vms.json");
    }

    private static bool IsScrape2Host(string hostDir)
    {
        try
        {
            if (Regex.IsMatch(Environment.MachineName ?? "", @"\bSCRAPE\s*2\b", RegexOptions.IgnoreCase))
                return true;
        }
        catch { }
        try
        {
            string cfgPath = Path.Combine(hostDir, "config.ini");
            if (File.Exists(cfgPath))
            {
                foreach (string raw in File.ReadAllLines(cfgPath, Encoding.UTF8))
                {
                    Match m = Regex.Match(raw.Trim(), @"^PcName\s*=\s*(.+)$", RegexOptions.IgnoreCase);
                    if (m.Success && Regex.IsMatch(m.Groups[1].Value.Trim(), @"\bSCRAPE\s*2\b", RegexOptions.IgnoreCase))
                        return true;
                }
            }
        }
        catch { }
        try
        {
            string lastNm = Path.Combine(hostDir, "last_pc_name.txt");
            if (File.Exists(lastNm))
            {
                string txt = File.ReadAllText(lastNm, Encoding.UTF8).Trim();
                if (Regex.IsMatch(txt, @"\bSCRAPE\s*2\b", RegexOptions.IgnoreCase))
                    return true;
            }
        }
        catch { }
        return false;
    }

    private static bool IsScrape2WebVm(VmItemInfo vm)
    {
        if (vm == null) return false;
        string s = (vm.DisplayName ?? "") + " " + (vm.VmxPath ?? "");
        return Regex.IsMatch(s, @"(^|[\s\\/_-])VM[\s_-]*WEB\b|(^|[\s\\/_-])WEB[\s_-]*\d+", RegexOptions.IgnoreCase);
    }

    private static List<string> LoadScrape2SavedVmxList(string hostDir, out string sourceLabel)
    {
        sourceLabel = "";
        string jsonPath = GetScrape2ActiveJsonPath(hostDir);
        if (File.Exists(jsonPath))
        {
            try
            {
                string raw = File.ReadAllText(jsonPath, Encoding.UTF8);
                JavaScriptSerializer jss = new JavaScriptSerializer();
                Dictionary<string, object> obj = jss.Deserialize<Dictionary<string, object>>(raw);
                if (obj != null && obj.ContainsKey("vmxPaths") && obj["vmxPaths"] != null)
                {
                    List<string> valid = new List<string>();
                    HashSet<string> seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
                    System.Collections.IEnumerable arr = obj["vmxPaths"] as System.Collections.IEnumerable;
                    if (arr != null)
                    {
                        foreach (object item in arr)
                        {
                            string p = (item == null ? "" : item.ToString()).Trim();
                            if (string.IsNullOrEmpty(p) || !p.EndsWith(".vmx", StringComparison.OrdinalIgnoreCase)) continue;
                            if (!File.Exists(p)) continue;
                            string fp = p;
                            try { fp = Path.GetFullPath(p); } catch { }
                            if (seen.Add(fp)) valid.Add(fp);
                        }
                    }
                    if (valid.Count >= 1 && valid.Count <= SCRAPE2_MAX_ACTIVE_VMS)
                    {
                        string savedSrc = (obj.ContainsKey("source") && obj["source"] != null) ? obj["source"].ToString() : "";
                        string savedAt = (obj.ContainsKey("updatedAt") && obj["updatedAt"] != null) ? obj["updatedAt"].ToString() : "";
                        sourceLabel = "SCRAPE2_ACTIVE_JSON" + (!string.IsNullOrEmpty(savedSrc) ? ("(" + savedSrc + (string.IsNullOrEmpty(savedAt) ? "" : " @ " + savedAt) + ")") : "");
                        return valid;
                    }
                }
            }
            catch { }
        }

        string snapPath = Path.Combine(hostDir, "active_vms_snapshot.txt");
        if (File.Exists(snapPath))
        {
            try
            {
                List<string> valid = new List<string>();
                HashSet<string> seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
                foreach (string ln in File.ReadAllLines(snapPath, Encoding.UTF8))
                {
                    string p = (ln ?? "").Trim();
                    if (string.IsNullOrEmpty(p) || !p.EndsWith(".vmx", StringComparison.OrdinalIgnoreCase)) continue;
                    if (!File.Exists(p)) continue;
                    string fp = p;
                    try { fp = Path.GetFullPath(p); } catch { }
                    if (seen.Add(fp)) valid.Add(fp);
                }
                if (valid.Count >= 1 && valid.Count <= SCRAPE2_MAX_ACTIVE_VMS)
                {
                    sourceLabel = "ACTIVE_VMS_SNAPSHOT";
                    return valid;
                }
            }
            catch { }
        }
        return new List<string>();
    }

    private static void SaveScrape2ActiveVmxList(string hostDir, IEnumerable<string> vmxPaths, string sourceTag)
    {
        if (vmxPaths == null) return;
        try
        {
            List<string> clean = new List<string>();
            HashSet<string> seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            foreach (string raw in vmxPaths)
            {
                string p = (raw ?? "").Trim();
                if (string.IsNullOrEmpty(p) || !p.EndsWith(".vmx", StringComparison.OrdinalIgnoreCase)) continue;
                if (!File.Exists(p)) continue;
                string fp = p;
                try { fp = Path.GetFullPath(p); } catch { }
                if (seen.Add(fp)) clean.Add(fp);
            }
            // Jangan pernah simpan 0 VM atau >10 VM (anti-corrupt & anti-bottleneck!)
            if (clean.Count < 1 || clean.Count > SCRAPE2_MAX_ACTIVE_VMS) return;
            clean.Sort(delegate(string a, string b) { return NaturalCompare(Path.GetFileNameWithoutExtension(a), Path.GetFileNameWithoutExtension(b)); });

            Dictionary<string, object> payload = new Dictionary<string, object>();
            payload["pcName"] = "PC SCRAPE 2";
            payload["maxVms"] = SCRAPE2_MAX_ACTIVE_VMS;
            payload["updatedAt"] = DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss");
            payload["source"] = string.IsNullOrEmpty(sourceTag) ? "OPEN_VM" : sourceTag;
            payload["vmxPaths"] = clean.ToArray();

            JavaScriptSerializer jss = new JavaScriptSerializer();
            string json = jss.Serialize(payload);
            string jsonPath = GetScrape2ActiveJsonPath(hostDir);
            string tmpPath = jsonPath + ".tmp";
            File.WriteAllText(tmpPath, json, new UTF8Encoding(false));
            File.Copy(tmpPath, jsonPath, true);
            try { File.Delete(tmpPath); } catch { }

            // Sinkronkan juga active_vms_snapshot.txt agar HostSheetBridge tidak menyimpan list 16 VM basi!
            try
            {
                string snapPath = Path.Combine(hostDir, "active_vms_snapshot.txt");
                File.WriteAllLines(snapPath, clean.ToArray(), new UTF8Encoding(false));
            }
            catch { }
        }
        catch { }
    }

    private static void ApplyScrape2SelectiveFilter(
        string hostDir, string onlyVmxListArg, HashSet<string> preRunningSet,
        List<List<VmItemInfo>> windowsVms, List<string> windowFolderNames, List<VmItemInfo> allTargetVms,
        List<string> skipped, out string summaryMsg)
    {
        summaryMsg = "";
        int totalBefore = allTargetVms.Count;
        if (totalBefore == 0) return;

        List<VmItemInfo> allCandidates = new List<VmItemInfo>(allTargetVms);
        HashSet<string> allowedPaths = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        string chosenSource = "";

        // Prioritas 1: Daftar eksplisit -OnlyVmxList dari parameter
        if (!string.IsNullOrWhiteSpace(onlyVmxListArg))
        {
            string[] tokens = onlyVmxListArg.Split(new char[] { ';', '|', ',' }, StringSplitOptions.RemoveEmptyEntries);
            foreach (VmItemInfo vm in allCandidates)
            {
                string vmxBase = Path.GetFileNameWithoutExtension(vm.VmxPath ?? "");
                foreach (string rawTok in tokens)
                {
                    string tok = rawTok.Trim().Trim('"');
                    if (string.IsNullOrEmpty(tok)) continue;
                    bool match = vm.VmxPath.Equals(tok, StringComparison.OrdinalIgnoreCase) ||
                                 vmxBase.Equals(tok, StringComparison.OrdinalIgnoreCase) ||
                                 (vm.DisplayName ?? "").Equals(tok, StringComparison.OrdinalIgnoreCase) ||
                                 (vm.DisplayName ?? "").StartsWith(tok + " ", StringComparison.OrdinalIgnoreCase);
                    if (match)
                    {
                        allowedPaths.Add(vm.VmxPath);
                        break;
                    }
                }
                if (allowedPaths.Count >= SCRAPE2_MAX_ACTIVE_VMS) break;
            }
            if (allowedPaths.Count > 0) chosenSource = "EXPLICIT_ONLY_VMX";
        }

        // Prioritas 2: VM yang SEDANG MENYALA sebelum dimatikan/re-open (jika 1..10 VM!)
        if (allowedPaths.Count == 0 && preRunningSet != null && preRunningSet.Count >= 1 && preRunningSet.Count <= SCRAPE2_MAX_ACTIVE_VMS)
        {
            foreach (VmItemInfo vm in allCandidates)
            {
                if (preRunningSet.Contains(vm.VmxPath))
                {
                    allowedPaths.Add(vm.VmxPath);
                    if (allowedPaths.Count >= SCRAPE2_MAX_ACTIVE_VMS) break;
                }
            }
            if (allowedPaths.Count > 0) chosenSource = "RUNNING_BEFORE_STOP";
        }

        // Prioritas 3: File persisten scrape2_active_vms.json / active_vms_snapshot.txt (untuk PC MATI / REBOOT / PASCA FORCE-STOP!)
        if (allowedPaths.Count == 0)
        {
            string savedSrc;
            List<string> saved = LoadScrape2SavedVmxList(hostDir, out savedSrc);
            if (saved.Count >= 1 && saved.Count <= SCRAPE2_MAX_ACTIVE_VMS)
            {
                HashSet<string> savedSet = new HashSet<string>(saved, StringComparer.OrdinalIgnoreCase);
                foreach (VmItemInfo vm in allCandidates)
                {
                    if (savedSet.Contains(vm.VmxPath))
                    {
                        allowedPaths.Add(vm.VmxPath);
                        if (allowedPaths.Count >= SCRAPE2_MAX_ACTIVE_VMS) break;
                    }
                }
                if (allowedPaths.Count > 0) chosenSource = savedSrc;
            }
        }

        // Prioritas 4 (Fallback Aman Mutlak): HANYA VM PB In-Game (VM 1..8, TANPA VM WEB idle!), maks 8 VM!
        if (allowedPaths.Count == 0)
        {
            List<VmItemInfo> pbOnly = new List<VmItemInfo>();
            foreach (VmItemInfo vm in allCandidates)
            {
                if (!IsScrape2WebVm(vm)) pbOnly.Add(vm);
            }
            pbOnly.Sort(delegate(VmItemInfo a, VmItemInfo b) { return NaturalCompare(a.DisplayName, b.DisplayName); });
            List<VmItemInfo> pickPool = (pbOnly.Count > 0) ? pbOnly : allCandidates;
            int cap = Math.Min(8, Math.Min(SCRAPE2_MAX_ACTIVE_VMS, pickPool.Count));
            for (int i = 0; i < cap; i++) allowedPaths.Add(pickPool[i].VmxPath);
            chosenSource = pbOnly.Count > 0 ? "DEFAULT_PB_ONLY_NO_WEB" : "DEFAULT_SAFE_CAP_8";
        }

        // Terapkan filter ketat ke windowsVms & allTargetVms
        List<string> chosenNames = new List<string>();
        int excludedCount = 0;
        for (int wi = windowsVms.Count - 1; wi >= 0; wi--)
        {
            List<VmItemInfo> kept = new List<VmItemInfo>();
            foreach (VmItemInfo vm in windowsVms[wi])
            {
                if (allowedPaths.Contains(vm.VmxPath))
                {
                    kept.Add(vm);
                    chosenNames.Add(vm.DisplayName);
                }
                else
                {
                    excludedCount++;
                    skipped.Add("[PC SCRAPE 2 GUARD - ANTI BOTTLENECK CPU] " + vm.DisplayName + " (tidak dipakai/idle -> 100% SKIP!)");
                }
            }
            if (kept.Count > 0)
            {
                windowsVms[wi] = kept;
            }
            else
            {
                windowsVms.RemoveAt(wi);
                if (wi < windowFolderNames.Count) windowFolderNames.RemoveAt(wi);
            }
        }

        allTargetVms.Clear();
        foreach (List<VmItemInfo> wl in windowsVms) allTargetVms.AddRange(wl);

        summaryMsg = string.Format("Sumber={0} | Dipilih={1}/{2} VM (Maks={3}) | Di-Skip={4} VM idle -> [{5}]",
            chosenSource, allTargetVms.Count, totalBefore, SCRAPE2_MAX_ACTIVE_VMS, excludedCount, string.Join(", ", chosenNames.ToArray()));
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

    private static string GetWindowTitle(IntPtr hWnd)
    {
        try
        {
            StringBuilder sb = new StringBuilder(512);
            GetWindowText(hWnd, sb, 512);
            return sb.ToString().Trim();
        }
        catch { return ""; }
    }

    private class TabButtonInfo
    {
        public IntPtr Hwnd = IntPtr.Zero;
        public string Name = "";
        public RECT Rect = new RECT();
    }

    // X-Ray Proven: di VMware 12.0.1 tab bar memakai Win32 CNoFlickerButton (0.2ms, akurat 100%!) -> fallback UIA TabItem untuk VMware 10
    private static List<TabButtonInfo> FindVmwareTabs(IntPtr frameHwnd)
    {
        List<TabButtonInfo> tabs = new List<TabButtonInfo>();
        RECT fr; if (!GetWindowRect(frameHwnd, out fr)) return tabs;

        EnumChildWindows(frameHwnd, delegate(IntPtr ch, IntPtr lp)
        {
            if (!IsWindowVisible(ch)) return true;
            StringBuilder sc = new StringBuilder(64); GetClassName(ch, sc, 64);
            if (!sc.ToString().Equals("CNoFlickerButton", StringComparison.OrdinalIgnoreCase)) return true;
            RECT cr; if (!GetWindowRect(ch, out cr)) return true;
            if (cr.Top >= fr.Top + 40 && cr.Top <= fr.Top + 135 && (cr.Right - cr.Left) >= 16 && (cr.Bottom - cr.Top) >= 12)
            {
                StringBuilder st = new StringBuilder(256); GetWindowText(ch, st, 256);
                tabs.Add(new TabButtonInfo { Hwnd = ch, Name = st.ToString().Trim(), Rect = cr });
            }
            return true;
        }, IntPtr.Zero);

        if (tabs.Count > 0) return tabs;

        RunWithTimeout(3500, delegate()
        {
            AutomationElement win = AutomationElement.FromHandle(frameHwnd);
            if (win != null)
            {
                AutomationElementCollection utabs = win.FindAll(TreeScope.Descendants,
                    new PropertyCondition(AutomationElement.ControlTypeProperty, ControlType.TabItem));
                foreach (AutomationElement ut in utabs)
                {
                    Rect tr = ut.Current.BoundingRectangle;
                    if (!tr.IsEmpty && tr.Width >= 10 && tr.Height >= 8)
                    {
                        tabs.Add(new TabButtonInfo
                        {
                            Hwnd = IntPtr.Zero,
                            Name = (ut.Current.Name ?? "").Trim(),
                            Rect = new RECT { Left = (int)tr.Left, Top = (int)tr.Top, Right = (int)tr.Right, Bottom = (int)tr.Bottom }
                        });
                    }
                }
            }
        });
        return tabs;
    }

    private static int CountOpenTabs(IntPtr frameHwnd)
    {
        try
        {
            // Di VMware 12 CNoFlickerButton hanya menghitung tab yang sedang dirender di tab bar ATAU semua tab
            return FindVmwareTabs(frameHwnd).Count;
        }
        catch { return -1; }
    }

    private static bool TryClickHMenuItemByExactName(IntPtr popupHwnd, string[] exactNames, out string dumpAll)
    {
        dumpAll = "";
        if (popupHwnd == IntPtr.Zero) return false;
        try
        {
            IntPtr hMenu = SendMessage(popupHwnd, 0x01E1, IntPtr.Zero, IntPtr.Zero); // MN_GETHMENU
            if (hMenu == IntPtr.Zero) return false;
            int cnt = GetMenuItemCount(hMenu);
            if (cnt <= 0) return false;

            List<string> itemsDump = new List<string>();
            for (uint i = 0; i < cnt; i++)
            {
                StringBuilder sb = new StringBuilder(256);
                GetMenuString(hMenu, i, sb, 256, 0x0400); // MF_BYPOSITION
                uint st = GetMenuState(hMenu, i, 0x0400);
                bool isSep = (st & 0x0800) != 0;
                bool isDis = (st & 0x0003) != 0;
                string rawTxt = sb.ToString();
                string cleanTxt = rawTxt.Replace("&", "").Trim();
                int tabPos = cleanTxt.IndexOf('\t');
                if (tabPos >= 0) cleanTxt = cleanTxt.Substring(0, tabPos).Trim();
                itemsDump.Add(string.Format("[{0}]'{1}'{2}", i, cleanTxt, isDis ? "(DIS)" : ""));

                if (isSep || isDis || string.IsNullOrEmpty(cleanTxt)) continue;
                bool matched = false;
                foreach (string want in exactNames)
                {
                    if (cleanTxt.Equals(want, StringComparison.OrdinalIgnoreCase)) { matched = true; break; }
                }
                if (matched)
                {
                    RECT mr;
                    if (GetMenuItemRect(IntPtr.Zero, hMenu, i, out mr) && (mr.Right - mr.Left) >= 10 && (mr.Bottom - mr.Top) >= 8)
                    {
                        int mx = (mr.Left + mr.Right) / 2;
                        int my = (mr.Top + mr.Bottom) / 2;
                        dumpAll = string.Join(", ", itemsDump.ToArray());
                        Log(string.Format("  [OPEN-TABS] HMENU exact '{0}' (idx={1}, rect={2},{3}-{4},{5}) -> klik ({6},{7})!",
                            cleanTxt, i, mr.Left, mr.Top, mr.Right, mr.Bottom, mx, my), ConsoleColor.Green);
                        ClickPoint(mx, my);
                        return true;
                    }
                }
            }
            dumpAll = string.Join(", ", itemsDump.ToArray());
        }
        catch { }
        return false;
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

    private static bool FindNewlyAppearedPopupMenu(
        HashSet<IntPtr> beforeWins, int refX, int refY,
        out IntPtr popupHwnd, out RECT menuRect, out string clsName)
    {
        popupHwnd = IntPtr.Zero;
        menuRect = new RECT();
        clsName = "";
        IntPtr bestHwnd = IntPtr.Zero;
        RECT bestRect = new RECT();
        string bestCls = "";
        double bestDist = double.MaxValue;
        bool found = false;

        EnumWindows(delegate(IntPtr hWnd, IntPtr lp)
        {
            if (!IsWindowVisible(hWnd)) return true;
            StringBuilder cls = new StringBuilder(64); GetClassName(hWnd, cls, 64);
            string cn = cls.ToString();
            if (cn.Equals("SysShadow", StringComparison.OrdinalIgnoreCase)) return true;
            bool isNew = !beforeWins.Contains(hWnd);
            bool isMenuCls = cn.Equals("#32768", StringComparison.Ordinal);
            if (!isNew && !isMenuCls) return true;
            RECT r;
            if (GetWindowRect(hWnd, out r))
            {
                int w = r.Right - r.Left, h = r.Bottom - r.Top;
                if (w >= 70 && w <= 420 && h >= 32 && h <= 480)
                {
                    double cx = (r.Left + r.Right) / 2.0;
                    double cy = (r.Top + r.Bottom) / 2.0;
                    double dx = Math.Abs(cx - refX);
                    double dy = Math.Abs(cy - refY);
                    if (dx <= 460 && dy <= 460)
                    {
                        double dist = dx + dy;
                        if (isMenuCls) dist -= 50.0;
                        if (!found || dist < bestDist)
                        {
                            bestDist = dist;
                            bestHwnd = hWnd;
                            bestRect = r;
                            bestCls = cn;
                            found = true;
                        }
                    }
                }
            }
            return true;
        }, IntPtr.Zero);

        popupHwnd = bestHwnd;
        menuRect = bestRect;
        clsName = bestCls;
        return found;
    }

    private static bool TryClickUiaMenuItemByKeyword(IntPtr popupHwnd, string keyword, int refY, bool exactOnly)
    {
        int foundX = 0, foundY = 0;
        string foundNm = "";
        bool ok = RunWithTimeout(3500, delegate()
        {
            AutomationElement scope = (popupHwnd != IntPtr.Zero) ? AutomationElement.FromHandle(popupHwnd) : AutomationElement.RootElement;
            if (scope == null) return;
            AutomationElementCollection menuItems = scope.FindAll(
                TreeScope.Descendants,
                new PropertyCondition(AutomationElement.ControlTypeProperty, ControlType.MenuItem));
            foreach (AutomationElement mi in menuItems)
            {
                string nm = (mi.Current.Name ?? "").Replace("&", "").Trim();
                bool match = exactOnly
                    ? nm.Equals(keyword, StringComparison.OrdinalIgnoreCase)
                    : (nm.IndexOf(keyword, StringComparison.OrdinalIgnoreCase) >= 0);
                if (!match) continue;
                Rect mr = mi.Current.BoundingRectangle;
                if (!mr.IsEmpty && mr.Width > 16 && mr.Height > 6 && Math.Abs(mr.Top - refY) < 360)
                {
                    foundX = (int)(mr.Left + mr.Width / 2);
                    foundY = (int)(mr.Top + mr.Height / 2);
                    foundNm = nm;
                    return;
                }
            }
        });
        if (ok && !string.IsNullOrEmpty(foundNm))
        {
            Log("  [VIEW] UIA MenuItem '" + foundNm + "' ketemu -> klik (" + foundX + "," + foundY + ")!", ConsoleColor.Green);
            ClickPoint(foundX, foundY);
            Thread.Sleep(650);
            return true;
        }
        return false;
    }

    // Universal View Switcher v8.1: pakai UIA + Universal Popup Diff terkalibrasi VMware 10/12!
    // Posisi 5 baris pada View Slider VMware 12:
    //   Extra Large (~10%), Large (~33%), Medium (~50%), Small Thumbnails (~73.5%), Details (~90%)
    //   X = 62% lebar popup (tepat di tengah label teks, bebas dari track slider kiri!)
    private static bool SwitchFolderViewModeUniversal(IntPtr frameHwnd, string targetName, string modeKeyword, double heightRatio, bool expectDetailsHeader)
    {
        FocusWindow(frameHwnd);
        Thread.Sleep(300);
        RECT fr; if (!GetWindowRect(frameHwnd, out fr)) return false;
        FolderViewState st0 = DetectActiveFolderView(frameHwnd, targetName);

        if (expectDetailsHeader && st0.HasDetailsHeader)
        {
            Log("  [VIEW] '" + targetName + "' sudah dalam mode Details (siap Ctrl+A).", ConsoleColor.DarkGreen);
            return true;
        }

        List<int[]> anchors = new List<int[]>();
        if (st0.HasViewButton)
            anchors.Add(new int[] { st0.ViewBtnX, st0.ViewBtnY });
        if (st0.HasStatusPane)
            anchors.Add(new int[] { st0.StatusPaneRect.Right - 22, st0.StatusPaneRect.Top + 25 });
        if (st0.ListHwnd != IntPtr.Zero && st0.ListRect.Top > fr.Top + 85)
            anchors.Add(new int[] { st0.ListRect.Right - 22, st0.ListRect.Top - 22 });
        anchors.Add(new int[] { fr.Right - 30, fr.Top + 124 });
        anchors.Add(new int[] { fr.Right - 36, fr.Top + 114 });
        anchors.Add(new int[] { fr.Right - 32, fr.Top + 138 });

        foreach (int[] pt in anchors)
        {
            int bx = pt[0], by = pt[1];
            if (bx <= fr.Left + 100 || bx >= fr.Right - 4 || by <= fr.Top + 60 || by >= fr.Top + 215) continue;

            HashSet<IntPtr> before = SnapshotVisibleWindows();
            FocusWindow(frameHwnd);
            ClickPoint(bx, by);
            Thread.Sleep(650);

            IntPtr popHwnd; RECT menuRect; string popCls;
            bool gotPop = FindNewlyAppearedPopupMenu(before, bx, by, out popHwnd, out menuRect, out popCls);

            // Prioritas 1: UIA exact MenuItem di dalam popup atau RootElement
            if (TryClickUiaMenuItemByKeyword(popHwnd, modeKeyword, by, false) ||
                (!gotPop && TryClickUiaMenuItemByKeyword(IntPtr.Zero, modeKeyword, by, false)))
            {
                Thread.Sleep(500);
                FolderViewState stCheck = DetectActiveFolderView(frameHwnd, targetName);
                if (!gotPop || !IsWindowVisible(popHwnd) || stCheck.HasDetailsHeader == expectDetailsHeader)
                {
                    Log("  [VIEW] OK! '" + targetName + "' diset ke mode '" + modeKeyword + "' via UIA.", ConsoleColor.Green);
                    return true;
                }
            }

            // Prioritas 2: Universal Popup Diff -> klik tepat teks label di sisi kanan slider (X=62%, Y=heightRatio)!
            if (gotPop)
            {
                int mw = menuRect.Right - menuRect.Left;
                int mh = menuRect.Bottom - menuRect.Top;
                int tx = menuRect.Left + (int)Math.Round(mw * 0.62);
                int ty = menuRect.Top + (int)Math.Round(mh * heightRatio);
                Log(string.Format("  [VIEW] Popup terdeteksi [class={0}, {1}x{2}] -> klik '{3}' ({4},{5})!",
                    popCls, mw, mh, modeKeyword, tx, ty), ConsoleColor.Green);
                ClickPoint(tx, ty);
                Thread.Sleep(700);

                // Backup keyboard khusus slider VMware 12 jika popup belum tertutup setelah klik koordinat (pakai Win32 keybd_event, 0% hang!)
                if (IsWindowVisible(popHwnd))
                {
                    Log("  [VIEW] Popup slider masih terbuka -> kirim tombol keyboard slider backup...", ConsoleColor.DarkYellow);
                    PressVk(VK_END);
                    if (!expectDetailsHeader) PressVk(VK_UP);
                    PressVk(VK_RETURN);
                    Thread.Sleep(600);
                }

                if (!IsWindowVisible(popHwnd))
                {
                    Log("  [VIEW] OK! Popup '" + modeKeyword + "' sukses diterapkan untuk '" + targetName + "'.", ConsoleColor.Green);
                    return true;
                }
                FolderViewState stAfter = DetectActiveFolderView(frameHwnd, targetName);
                if (stAfter.HasDetailsHeader == expectDetailsHeader) return true;
            }
            else
            {
                Log(string.Format("  [VIEW] Anchor ({0},{1}) belum memunculkan popup -> coba anchor berikutnya...", bx, by), ConsoleColor.DarkYellow);
            }
        }

        Log("  [VIEW] WARN: Gagal memastikan mode '" + modeKeyword + "' untuk '" + targetName + "'.", ConsoleColor.Yellow);
        return false;
    }

    private class InventoryHealthStats
    {
        public bool Exists = false;
        public long SizeBytes = 0;
        public bool HasUtf8Bom = false;
        public int FolderCount = 0;
        public int InFolderVmCount = 0;
        public int RootVmCount = 0;
        public int TotalValidVmCount = 0;
        public int InvalidSlotCount = 0;
        public string Summary = "";
    }

    private static Encoding GetVmwareAnsiEncoding()
    {
        try { return Encoding.GetEncoding(1252); }
        catch { return Encoding.Default; }
    }

    private static string GetVmwareInventoryPath()
    {
        return Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), @"VMware\inventory.vmls");
    }

    private static string GetGoldenInventoryPath()
    {
        string hostDir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments), @"VMwareBot\Host");
        return Path.Combine(hostDir, "inventory_golden.vmls");
    }

    private static void WriteLinesNoBomAtomic(string targetPath, string[] lines)
    {
        Encoding ansi = GetVmwareAnsiEncoding();
        string dir = Path.GetDirectoryName(targetPath);
        if (!string.IsNullOrEmpty(dir) && !Directory.Exists(dir)) Directory.CreateDirectory(dir);
        string tmp = targetPath + ".tmp";
        List<string> clean = new List<string>(lines.Length);
        for (int i = 0; i < lines.Length; i++)
        {
            string l = lines[i] ?? "";
            if (i == 0 && l.Length > 0 && l[0] == '\uFEFF') l = l.Substring(1);
            clean.Add(l);
        }
        byte[] bytes = ansi.GetBytes(string.Join("\r\n", clean.ToArray()) + "\r\n");
        File.WriteAllBytes(tmp, bytes);
        File.Copy(tmp, targetPath, true);
        try { File.Delete(tmp); } catch { }
    }

    private static string ReadLiveVmxDisplayNameSafe(string vmxPath)
    {
        try
        {
            if (!File.Exists(vmxPath)) return "";
            foreach (string raw in File.ReadAllLines(vmxPath, GetVmwareAnsiEncoding()))
            {
                Match m = Regex.Match(raw, @"^\s*displayName\s*=\s*""([^""]+)""", RegexOptions.IgnoreCase);
                if (m.Success) return m.Groups[1].Value.Trim();
            }
        }
        catch { }
        return "";
    }

    private static InventoryHealthStats InspectInventoryFile(string path)
    {
        InventoryHealthStats st = new InventoryHealthStats();
        try
        {
            if (string.IsNullOrEmpty(path) || !File.Exists(path)) { st.Summary = "MISSING"; return st; }
            byte[] raw = File.ReadAllBytes(path);
            st.Exists = true;
            st.SizeBytes = raw.Length;
            st.HasUtf8Bom = (raw.Length >= 3 && raw[0] == 0xEF && raw[1] == 0xBB && raw[2] == 0xBF);
            string text = GetVmwareAnsiEncoding().GetString(raw, st.HasUtf8Bom ? 3 : 0, raw.Length - (st.HasUtf8Bom ? 3 : 0));
            string[] lines = text.Split(new string[] { "\r\n", "\n" }, StringSplitOptions.None);
            Dictionary<string, Dictionary<string, string>> entries = new Dictionary<string, Dictionary<string, string>>(StringComparer.OrdinalIgnoreCase);
            foreach (string rawLine in lines)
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
                bool isFolder = typeVal == "2" || cfgPath.StartsWith("folder", StringComparison.OrdinalIgnoreCase) || uuid.StartsWith("folder:", StringComparison.OrdinalIgnoreCase);
                if (isFolder && !string.IsNullOrEmpty(itemId) && !string.IsNullOrEmpty(disp)) folderIdToName[itemId] = disp;
            }
            st.FolderCount = folderIdToName.Count;
            HashSet<string> seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            foreach (Dictionary<string, string> props in entries.Values)
            {
                string cfgPath = props.ContainsKey("config") ? props["config"].Trim() : "";
                string typeVal = props.ContainsKey("Type") ? props["Type"].Trim() : "";
                string itemId = props.ContainsKey("ItemID") ? props["ItemID"].Trim() : "";
                string disp = props.ContainsKey("DisplayName") ? props["DisplayName"].Trim() : "";
                string uuid = props.ContainsKey("UUID") ? props["UUID"].Trim() : "";
                string parentId = props.ContainsKey("ParentID") ? props["ParentID"].Trim() : "";
                bool isFolder = typeVal == "2" || cfgPath.StartsWith("folder", StringComparison.OrdinalIgnoreCase) || uuid.StartsWith("folder:", StringComparison.OrdinalIgnoreCase);
                if (isFolder) { if (string.IsNullOrEmpty(itemId) || string.IsNullOrEmpty(disp)) st.InvalidSlotCount++; continue; }
                if (string.IsNullOrEmpty(cfgPath) || !cfgPath.EndsWith(".vmx", StringComparison.OrdinalIgnoreCase)) { st.InvalidSlotCount++; continue; }
                if (!File.Exists(cfgPath)) continue;
                string norm = cfgPath; try { norm = Path.GetFullPath(cfgPath); } catch { }
                if (!seen.Add(norm)) continue;
                st.TotalValidVmCount++;
                if (!string.IsNullOrEmpty(parentId) && folderIdToName.ContainsKey(parentId)) st.InFolderVmCount++;
                else st.RootVmCount++;
            }
            st.Summary = string.Format("Size={0}B BOM={1} Folders={2} InFolder={3} Root={4} Total={5} Invalid={6}",
                st.SizeBytes, st.HasUtf8Bom, st.FolderCount, st.InFolderVmCount, st.RootVmCount, st.TotalValidVmCount, st.InvalidSlotCount);
        }
        catch (Exception ex) { st.Summary = "ERR:" + ex.Message; }
        return st;
    }

    private static bool IsInventoryDegradedVsGolden(InventoryHealthStats cur, InventoryHealthStats gold)
    {
        if (cur == null || !cur.Exists || cur.SizeBytes < 64) return true;
        if (cur.HasUtf8Bom) return true;
        if (gold == null || !gold.Exists || gold.TotalValidVmCount <= 0) return false;
        if (gold.InFolderVmCount >= 1)
        {
            if (cur.InFolderVmCount < gold.InFolderVmCount) return true;
            if (cur.RootVmCount > gold.RootVmCount + 1) return true;
        }
        if (cur.TotalValidVmCount < gold.TotalValidVmCount) return true;
        if (cur.InvalidSlotCount > gold.InvalidSlotCount) return true;
        return false;
    }

    private static void SaveGoldenInventoryIfHealthy()
    {
        try
        {
            string invPath = GetVmwareInventoryPath();
            string goldPath = GetGoldenInventoryPath();
            InventoryHealthStats cur = InspectInventoryFile(invPath);
            if (!cur.Exists || cur.TotalValidVmCount <= 0) return;
            InventoryHealthStats gold = InspectInventoryFile(goldPath);
            if (gold.Exists && gold.TotalValidVmCount > 0)
            {
                if (gold.InFolderVmCount >= 1 && (cur.InFolderVmCount < gold.InFolderVmCount || cur.RootVmCount > gold.RootVmCount + 1)) return;
                if (cur.TotalValidVmCount < gold.TotalValidVmCount) return;
                if (cur.InvalidSlotCount > gold.InvalidSlotCount && cur.TotalValidVmCount <= gold.TotalValidVmCount) return;
            }
            byte[] raw = File.ReadAllBytes(invPath);
            int off = (raw.Length >= 3 && raw[0] == 0xEF && raw[1] == 0xBB && raw[2] == 0xBF) ? 3 : 0;
            byte[] clean = new byte[raw.Length - off];
            Buffer.BlockCopy(raw, off, clean, 0, clean.Length);
            if (File.Exists(goldPath))
            {
                byte[] prev = File.ReadAllBytes(goldPath);
                if (prev.Length == clean.Length)
                {
                    bool same = true;
                    for (int i = 0; i < prev.Length; i++) if (prev[i] != clean[i]) { same = false; break; }
                    if (same) return;
                }
            }
            Directory.CreateDirectory(Path.GetDirectoryName(goldPath));
            string tmp = goldPath + ".tmp";
            File.WriteAllBytes(tmp, clean);
            File.Copy(tmp, goldPath, true);
            try { File.Delete(tmp); } catch { }
            Log("  [GOLDEN INVENTORY] Backup inventory_golden.vmls tersimpan: " + cur.Summary, ConsoleColor.DarkGreen);
        }
        catch { }
    }

    private static bool AutoHealInventoryFromGolden(string reason)
    {
        try
        {
            if (Process.GetProcessesByName("vmware").Length > 0) return false;
            string invPath = GetVmwareInventoryPath();
            string goldPath = GetGoldenInventoryPath();
            InventoryHealthStats cur = InspectInventoryFile(invPath);
            InventoryHealthStats gold = InspectInventoryFile(goldPath);

            if ((!gold.Exists || gold.TotalValidVmCount <= 0) && cur.Exists && cur.HasUtf8Bom)
            {
                byte[] raw = File.ReadAllBytes(invPath);
                byte[] clean = new byte[raw.Length - 3];
                Buffer.BlockCopy(raw, 3, clean, 0, clean.Length);
                string tmpBom = invPath + ".tmp";
                File.WriteAllBytes(tmpBom, clean);
                File.Copy(tmpBom, invPath, true);
                try { File.Delete(tmpBom); } catch { }
                Log("  [INVENTORY AUTO-HEAL] UTF-8 BOM dibersihkan dari inventory.vmls (" + reason + ").", ConsoleColor.Yellow);
                return true;
            }

            if (!gold.Exists || gold.TotalValidVmCount <= 0) return false;
            if (!IsInventoryDegradedVsGolden(cur, gold)) return false;

            try
            {
                if (File.Exists(invPath))
                {
                    string hostDir = Path.GetDirectoryName(goldPath);
                    Directory.CreateDirectory(hostDir);
                    File.Copy(invPath, Path.Combine(hostDir, "inventory_corrupt_" + DateTime.Now.ToString("yyyyMMdd_HHmmss") + ".vmls"), true);
                }
            }
            catch { }

            Encoding ansi = GetVmwareAnsiEncoding();
            string[] gLines = File.ReadAllLines(goldPath, ansi);
            Dictionary<string, string> slotToVmx = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
            foreach (string gl in gLines)
            {
                Match mc = Regex.Match(gl, @"^(vmlist\d+)\.config\s*=\s*""([^""]+\.vmx)""", RegexOptions.IgnoreCase);
                if (mc.Success) slotToVmx[mc.Groups[1].Value] = mc.Groups[2].Value.Trim();
            }
            for (int i = 0; i < gLines.Length; i++)
            {
                Match md = Regex.Match(gLines[i], @"^(vmlist\d+)\.DisplayName\s*=\s*""(.*)""\s*$", RegexOptions.IgnoreCase);
                if (md.Success)
                {
                    string slot = md.Groups[1].Value;
                    string vmxP;
                    if (slotToVmx.TryGetValue(slot, out vmxP))
                    {
                        string liveName = ReadLiveVmxDisplayNameSafe(vmxP);
                        if (!string.IsNullOrEmpty(liveName))
                            gLines[i] = slot + ".DisplayName = \"" + liveName.Replace("\"", "") + "\"";
                    }
                }
            }
            WriteLinesNoBomAtomic(invPath, gLines);
            InventoryHealthStats after = InspectInventoryFile(invPath);
            Log(string.Format("  [INVENTORY AUTO-HEAL] Pulih otomatis dari Golden Backup ({0})! Sebelum=[{1}] -> Sesudah=[{2}]",
                reason, cur.Summary, after.Summary), ConsoleColor.Green);
            return true;
        }
        catch (Exception ex)
        {
            Log("  [INVENTORY AUTO-HEAL WARN] " + ex.Message, ConsoleColor.Yellow);
            return false;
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

        // Urutkan folder dari jumlah VM TERBANYAK -> TERSEDIKIT (Jendela 1 selalu tabs terbanyak!)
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

            int w1 = twoWindows ? Math.Max(w1Width, 820) : wa.Width;
            w1 = Math.Min(w1, wa.Width);
            // Matikan Autofit Window agar layar VM tidak menciutkan ukuran jendela VMware!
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
            Log("  [OK] Session preferences.ini direset bersih (0 tab lama, Autofit=OFF, Sidebar=ON).", ConsoleColor.Green);
        }
        catch (Exception ex)
        {
            Log("  [WARN] Reset preferences.ini: " + ex.Message, ConsoleColor.Yellow);
        }
    }

    private static void FocusWindow(IntPtr hWnd)
    {
        if (IsIconic(hWnd)) ShowWindow(hWnd, 9);
        IntPtr fg = GetForegroundWindow();
        uint dummyPid;
        uint fgTid = (fg != IntPtr.Zero) ? GetWindowThreadProcessId(fg, out dummyPid) : 0;
        uint curTid = GetCurrentThreadId();
        bool attached = (fgTid != 0 && fgTid != curTid) ? AttachThreadInput(curTid, fgTid, true) : false;
        try
        {
            BringWindowToTop(hWnd);
            SetForegroundWindow(hWnd);
        }
        finally
        {
            if (attached) AttachThreadInput(curTid, fgTid, false);
        }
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
        Thread.Sleep(110);
        mouse_event(0x0008, 0, 0, 0, UIntPtr.Zero);
        Thread.Sleep(80);
        mouse_event(0x0010, 0, 0, 0, UIntPtr.Zero);
    }

    private static void DoubleClickPoint(int x, int y)
    {
        ClickPoint(x, y);
        Thread.Sleep(80);
        ClickPoint(x, y);
    }

    private class FolderViewState
    {
        public bool Active = false;
        public string ActiveReason = "";
        public IntPtr ListHwnd = IntPtr.Zero;
        public RECT ListRect = new RECT();
        public bool HasStatusPane = false;
        public RECT StatusPaneRect = new RECT();
        public bool HasFolderDialog = false;
        public int MksThumbCount = 0;
        public bool HasDetailsHeader = false;
        public int HeaderBottom = 0;
        public bool HasFirstItem = false;
        public int FirstItemX = 0;
        public int FirstItemY = 0;
        public bool HasViewButton = false;
        public int ViewBtnX = 0;
        public int ViewBtnY = 0;
        public int PaneLeft = 0;
    }

    private static void FindLibraryAndListControls(
        IntPtr frameHwnd,
        out IntPtr hEdit, out IntPtr hTree, out RECT treeRect,
        out IntPtr hList, out RECT listRect, out bool hasVisibleListHeader)
    {
        int hdrBot; bool hasPane; RECT paneRect; bool hasFolderDlg; int mksCnt;
        FindLibraryAndListControlsEx(frameHwnd, out hEdit, out hTree, out treeRect, out hList, out listRect, out hasVisibleListHeader, out hdrBot, out hasPane, out paneRect, out hasFolderDlg, out mksCnt);
    }

    private static void FindLibraryAndListControlsEx(
        IntPtr frameHwnd,
        out IntPtr hEdit, out IntPtr hTree, out RECT treeRect,
        out IntPtr hList, out RECT listRect, out bool hasVisibleListHeader, out int headerBottom,
        out bool hasStatusPane, out RECT statusPaneRect, out bool hasFolderDialog, out int mksThumbCount)
    {
        hEdit = IntPtr.Zero; hTree = IntPtr.Zero; treeRect = new RECT();
        hList = IntPtr.Zero; listRect = new RECT(); hasVisibleListHeader = false; headerBottom = 0;
        hasStatusPane = false; statusPaneRect = new RECT(); hasFolderDialog = false; mksThumbCount = 0;
        IntPtr fE = IntPtr.Zero, fT = IntPtr.Zero, fL = IntPtr.Zero;
        RECT fTr = new RECT(), fLr = new RECT(), fPane = new RECT();
        bool fHdr = false, fPaneFound = false, fDlg = false;
        int fHdrBot = 0, fMks = 0;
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
            {
                fHdr = true;
                if (cr.Bottom > fHdrBot) fHdrBot = cr.Bottom;
            }
            else if (cls.Equals("CVMUIStatusPane", StringComparison.OrdinalIgnoreCase) && w >= 200 && h >= 150)
            {
                if (!fPaneFound || (w * h) > ((fPane.Right - fPane.Left) * (fPane.Bottom - fPane.Top)))
                { fPaneFound = true; fPane = cr; }
            }
            else if (cls.Equals("#32770", StringComparison.Ordinal) && w >= 200 && h >= 150 && cr.Top >= fr.Top + 70)
            {
                fDlg = true;
            }
            else if (cls.Equals("MKSEmbedded", StringComparison.OrdinalIgnoreCase) && w >= 60 && w <= 260 && h >= 45 && h <= 200)
            {
                fMks++;
            }
            return true;
        }, IntPtr.Zero);

        hEdit = fE; hTree = fT; treeRect = fTr;
        hList = fL; listRect = fLr; hasVisibleListHeader = fHdr; headerBottom = fHdrBot;
        hasStatusPane = fPaneFound; statusPaneRect = fPane; hasFolderDialog = fDlg; mksThumbCount = fMks;
    }

    // X-Ray Proven: Cek apakah Library Sidebar terbuka di VMware 10 MAUPUN VMware 12.0.1!
    private static bool IsLibrarySidebarVisible(IntPtr frameHwnd)
    {
        RECT fr; if (!GetWindowRect(frameHwnd, out fr)) return false;
        IntPtr hE, hT, hL; RECT tr, lr, pr; bool hdr, hasPane, hasDlg; int hdrBot, mks;
        FindLibraryAndListControlsEx(frameHwnd, out hE, out hT, out tr, out hL, out lr, out hdr, out hdrBot, out hasPane, out pr, out hasDlg, out mks);
        if (hT != IntPtr.Zero || hE != IntPtr.Zero) return true;
        // Di VMware 12.0.1, saat Library TERBUKA, CVMUIStatusPane bergeser ke kanan (>= fr.Left + 80px)! Saat TERTUTUP, Left = fr.Left + 10px!
        if (hasPane) return (pr.Left >= fr.Left + 80);
        bool uiaTreeFound = false;
        RunWithTimeout(3000, delegate()
        {
            AutomationElement win = AutomationElement.FromHandle(frameHwnd);
            if (win != null)
            {
                AutomationElement tree = win.FindFirst(TreeScope.Descendants, new PropertyCondition(AutomationElement.ControlTypeProperty, ControlType.Tree));
                if (tree != null)
                {
                    Rect r = tree.Current.BoundingRectangle;
                    if (!r.IsEmpty && r.Width >= 50 && r.Height >= 80 && r.Left < fr.Left + 260) uiaTreeFound = true;
                }
            }
        });
        return uiaTreeFound;
    }

    // Deteksi Folder View 100% X-Ray Calibrated (VMware 10 + VMware 12.0.1 — identik untuk Jendela 1 & Jendela 2!)
    private static FolderViewState DetectActiveFolderView(IntPtr frameHwnd, string targetName)
    {
        FolderViewState st = new FolderViewState();
        RECT fr; if (!GetWindowRect(frameHwnd, out fr)) return st;

        IntPtr hE, hT, hL; RECT tr, lr, pr; bool hasHdr, hasPane, hasDlg; int hdrBot, mksCnt;
        FindLibraryAndListControlsEx(frameHwnd, out hE, out hT, out tr, out hL, out lr, out hasHdr, out hdrBot, out hasPane, out pr, out hasDlg, out mksCnt);

        st.HasStatusPane = hasPane;
        st.StatusPaneRect = pr;
        st.HasFolderDialog = hasDlg;
        st.MksThumbCount = mksCnt;

        if (hasPane)
        {
            st.PaneLeft = pr.Left;
            st.ListRect = pr;
        }
        else
        {
            st.PaneLeft = (hT != IntPtr.Zero && tr.Right > fr.Left + 80) ? (tr.Right + 8) : (fr.Left + 12);
            st.ListRect = new RECT { Left = st.PaneLeft, Top = fr.Top + 99, Right = fr.Right - 10, Bottom = fr.Bottom - 26 };
        }

        if (hL != IntPtr.Zero)
        {
            st.Active = true;
            st.ActiveReason = "Win32-SysListView32";
            st.ListHwnd = hL;
            st.ListRect = lr;
            st.PaneLeft = lr.Left;
        }
        if (hasHdr)
        {
            st.HasDetailsHeader = true;
            st.HeaderBottom = hdrBot;
            if (!st.Active) { st.Active = true; st.ActiveReason = "Win32-SysHeader32"; }
        }

        // X-Ray Proven VMware 10 & 12.0.1 Fingerprint:
        // Saat Folder Tab aktif: title == "VMware Workstation", CNoFlickerButton(effTarget) ada, dan CVMUIStatusPane + #32770 terlihat!
        // PENTING (v8.6): untuk PC tanpa folder (3 Room 27 VM), targetName bisa kosong "" -> WAJIB dinormalisasi ke "My Computer"!
        string effTarget = string.IsNullOrEmpty(targetName) ? "My Computer" : targetName.Trim();
        string wTitle = GetWindowTitle(frameHwnd);
        bool onVmTab = !string.IsNullOrEmpty(wTitle) &&
                       !wTitle.Equals("VMware Workstation", StringComparison.OrdinalIgnoreCase) &&
                       wTitle.EndsWith("- VMware Workstation", StringComparison.OrdinalIgnoreCase);

        List<TabButtonInfo> tabs = FindVmwareTabs(frameHwnd);
        bool hasTargetTab = false;
        foreach (TabButtonInfo tb in tabs)
        {
            if (tb.Name.Equals(effTarget, StringComparison.OrdinalIgnoreCase))
            {
                hasTargetTab = true;
                break;
            }
        }
        if (!st.Active && !onVmTab && hasTargetTab && (hasPane || hasDlg))
        {
            st.Active = true;
            st.ActiveReason = "Win32-FolderTab+StatusPane";
        }
        if (!st.Active && !onVmTab && mksCnt >= 2)
        {
            st.Active = true;
            st.ActiveReason = "Win32-MksThumbGrid(" + mksCnt + ")";
        }

        // Cek UIA ListItem HANYA jika Win32 belum memastikan FolderView+StatusPane (hemat waktu & cegah UIA hang saat 27 tab terbuka!)
        if (!st.Active || !st.HasStatusPane)
        {
            RunWithTimeout(3000, delegate()
            {
                AutomationElement win = AutomationElement.FromHandle(frameHwnd);
                if (win != null)
                {
                    Condition itemCond = new OrCondition(
                        new PropertyCondition(AutomationElement.ControlTypeProperty, ControlType.ListItem),
                        new PropertyCondition(AutomationElement.ControlTypeProperty, ControlType.DataItem));
                    AutomationElementCollection items = win.FindAll(TreeScope.Descendants, itemCond);
                    double bestTop = double.MaxValue;
                    foreach (AutomationElement it in items)
                    {
                        Rect ir = it.Current.BoundingRectangle;
                        if (!ir.IsEmpty && ir.Width >= 20 && ir.Height >= 10 &&
                            ir.Left >= st.PaneLeft - 4 && ir.Top >= st.ListRect.Top + 45 && ir.Bottom <= fr.Bottom - 12)
                        {
                            if (ir.Top < bestTop)
                            {
                                bestTop = ir.Top;
                                st.HasFirstItem = true;
                                st.FirstItemX = (int)(ir.Left + Math.Min(70, Math.Max(18, ir.Width / 3)));
                                st.FirstItemY = (int)(ir.Top + ir.Height / 2);
                                if (!st.Active && !onVmTab) { st.Active = true; st.ActiveReason = "UIA-ListItem"; }
                            }
                        }
                    }
                }
            });
        }

        return st;
    }

    private static bool TryClickLibraryToolbarButton(IntPtr frameHwnd)
    {
        int btnX = 0, btnY = 0;
        RECT fr; if (!GetWindowRect(frameHwnd, out fr)) return false;
        bool ok = RunWithTimeout(3500, delegate()
        {
            AutomationElement win = AutomationElement.FromHandle(frameHwnd);
            if (win == null) return;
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
                        btnX = (int)(br.Left + br.Width / 2);
                        btnY = (int)(br.Top + br.Height / 2);
                        return;
                    }
                }
            }
        });
        if (ok && btnX > 0 && btnY > 0)
        {
            ClickPoint(btnX, btnY);
            Thread.Sleep(650);
            return true;
        }
        return false;
    }

    private static bool TryClickExistingFolderTab(IntPtr frameHwnd, string targetName, int tabDelayMs)
    {
        try
        {
            RECT fr; if (!GetWindowRect(frameHwnd, out fr)) return false;
            List<TabButtonInfo> tabs = FindVmwareTabs(frameHwnd);
            // Jika ada beberapa tab bernama sama (mis. Folder 'VM 1' dan VM 'VM 1'), tab Folder selalu paling KIRI!
            TabButtonInfo bestTab = null;
            foreach (TabButtonInfo tab in tabs)
            {
                if (tab.Name.Equals(targetName, StringComparison.OrdinalIgnoreCase))
                {
                    RECT tr = tab.Rect;
                    int tw = tr.Right - tr.Left, th = tr.Bottom - tr.Top;
                    // Hanya klik jika tab benar-benar terlihat di area tab bar (tidak ter-scroll keluar ke kiri/kanan!)
                    if (tw > 12 && th > 8 &&
                        tr.Left >= fr.Left + 6 && tr.Right <= fr.Right - 42 &&
                        tr.Top >= fr.Top + 40 && tr.Top <= fr.Top + 145)
                    {
                        if (bestTab == null || tr.Left < bestTab.Rect.Left)
                            bestTab = tab;
                    }
                }
            }
            if (bestTab != null)
            {
                RECT tr = bestTab.Rect;
                ClickPoint((tr.Left + tr.Right) / 2, (tr.Top + tr.Bottom) / 2);
                Thread.Sleep(tabDelayMs);
                return true;
            }
        }
        catch { }
        return false;
    }

    private static string ReadRemoteTreeViewItemText(IntPtr hTree, IntPtr hItem, out int cChildrenOut)
    {
        cChildrenOut = 0;
        const uint PROCESS_VM_OPERATION = 0x0008;
        const uint PROCESS_VM_READ = 0x0010;
        const uint PROCESS_VM_WRITE = 0x0020;
        const uint PROCESS_QUERY_INFORMATION = 0x0400;
        const uint MEM_COMMIT = 0x1000;
        const uint MEM_RELEASE = 0x8000;
        const uint PAGE_READWRITE = 0x04;
        const uint TVM_GETITEMW = 0x113E;
        const uint TVIF_TEXT = 0x0001;
        const uint TVIF_CHILDREN = 0x0040;

        IntPtr hProc = IntPtr.Zero;
        IntPtr remoteItem = IntPtr.Zero;
        IntPtr remoteText = IntPtr.Zero;
        try
        {
            uint pid;
            GetWindowThreadProcessId(hTree, out pid);
            if (pid == 0) return "";
            hProc = OpenProcess(PROCESS_VM_OPERATION | PROCESS_VM_READ | PROCESS_VM_WRITE | PROCESS_QUERY_INFORMATION, false, pid);
            if (hProc == IntPtr.Zero) return "";

            bool isTarget32 = (IntPtr.Size == 4);
            if (IntPtr.Size == 8)
            {
                bool wow64 = false;
                if (IsWow64Process(hProc, out wow64) && wow64) isTarget32 = true;
            }

            remoteText = VirtualAllocEx(hProc, IntPtr.Zero, 520, MEM_COMMIT, PAGE_READWRITE);
            remoteItem = VirtualAllocEx(hProc, IntPtr.Zero, 64, MEM_COMMIT, PAGE_READWRITE);
            if (remoteText == IntPtr.Zero || remoteItem == IntPtr.Zero) return "";

            byte[] buf;
            if (isTarget32)
            {
                // TVITEMW 32-bit (40 bytes): mask(0), hItem(4), state(8), stateMask(12), pszText(16), cchTextMax(20), iImage(24), iSelectedImage(28), cChildren(32), lParam(36)
                buf = new byte[40];
                Buffer.BlockCopy(BitConverter.GetBytes((uint)(TVIF_TEXT | TVIF_CHILDREN)), 0, buf, 0, 4);
                Buffer.BlockCopy(BitConverter.GetBytes((uint)hItem.ToInt64()), 0, buf, 4, 4);
                Buffer.BlockCopy(BitConverter.GetBytes((uint)remoteText.ToInt64()), 0, buf, 16, 4);
                Buffer.BlockCopy(BitConverter.GetBytes(250), 0, buf, 20, 4);
            }
            else
            {
                // TVITEMW 64-bit (56 bytes): mask(0), pad(4), hItem(8), state(16), stateMask(20), pszText(24), cchTextMax(32), iImage(36), iSelectedImage(40), cChildren(44), lParam(48)
                buf = new byte[56];
                Buffer.BlockCopy(BitConverter.GetBytes((uint)(TVIF_TEXT | TVIF_CHILDREN)), 0, buf, 0, 4);
                Buffer.BlockCopy(BitConverter.GetBytes((ulong)hItem.ToInt64()), 0, buf, 8, 8);
                Buffer.BlockCopy(BitConverter.GetBytes((ulong)remoteText.ToInt64()), 0, buf, 24, 8);
                Buffer.BlockCopy(BitConverter.GetBytes(250), 0, buf, 32, 4);
            }

            UIntPtr written;
            if (!WriteProcessMemory(hProc, remoteItem, buf, (uint)buf.Length, out written)) return "";
            SendMessage(hTree, TVM_GETITEMW, IntPtr.Zero, remoteItem);

            byte[] itemOut = new byte[buf.Length];
            UIntPtr readItem;
            if (ReadProcessMemory(hProc, remoteItem, itemOut, (uint)itemOut.Length, out readItem))
            {
                cChildrenOut = BitConverter.ToInt32(itemOut, isTarget32 ? 32 : 44);
            }

            byte[] textBytes = new byte[500];
            UIntPtr readBytes;
            if (!ReadProcessMemory(hProc, remoteText, textBytes, (uint)textBytes.Length, out readBytes)) return "";
            string s = Encoding.Unicode.GetString(textBytes);
            int nul = s.IndexOf('\0');
            return (nul >= 0 ? s.Substring(0, nul) : s).Trim();
        }
        catch { return ""; }
        finally
        {
            if (hProc != IntPtr.Zero)
            {
                if (remoteItem != IntPtr.Zero) VirtualFreeEx(hProc, remoteItem, 0, MEM_RELEASE);
                if (remoteText != IntPtr.Zero) VirtualFreeEx(hProc, remoteText, 0, MEM_RELEASE);
                CloseHandle(hProc);
            }
        }
    }

    private static bool GetRemoteTreeViewItemScreenCenter(IntPtr hTree, IntPtr hItem, out int screenX, out int screenY)
    {
        screenX = 0; screenY = 0;
        const uint PROCESS_VM_OPERATION = 0x0008;
        const uint PROCESS_VM_READ = 0x0010;
        const uint PROCESS_VM_WRITE = 0x0020;
        const uint PROCESS_QUERY_INFORMATION = 0x0400;
        const uint MEM_COMMIT = 0x1000;
        const uint MEM_RELEASE = 0x8000;
        const uint PAGE_READWRITE = 0x04;
        const uint TVM_GETITEMRECT = 0x1104;

        IntPtr hProc = IntPtr.Zero;
        IntPtr remoteRect = IntPtr.Zero;
        try
        {
            uint pid;
            GetWindowThreadProcessId(hTree, out pid);
            if (pid == 0) return false;
            hProc = OpenProcess(PROCESS_VM_OPERATION | PROCESS_VM_READ | PROCESS_VM_WRITE | PROCESS_QUERY_INFORMATION, false, pid);
            if (hProc == IntPtr.Zero) return false;

            bool isTarget32 = (IntPtr.Size == 4);
            if (IntPtr.Size == 8)
            {
                bool wow64 = false;
                if (IsWow64Process(hProc, out wow64) && wow64) isTarget32 = true;
            }

            remoteRect = VirtualAllocEx(hProc, IntPtr.Zero, 32, MEM_COMMIT, PAGE_READWRITE);
            if (remoteRect == IntPtr.Zero) return false;

            byte[] buf = new byte[16];
            if (isTarget32) Buffer.BlockCopy(BitConverter.GetBytes((uint)hItem.ToInt64()), 0, buf, 0, 4);
            else Buffer.BlockCopy(BitConverter.GetBytes((ulong)hItem.ToInt64()), 0, buf, 0, 8);

            UIntPtr written;
            if (!WriteProcessMemory(hProc, remoteRect, buf, 16, out written)) return false;
            IntPtr ok = SendMessage(hTree, TVM_GETITEMRECT, (IntPtr)1, remoteRect);
            if (ok == IntPtr.Zero) return false;

            byte[] rBytes = new byte[16];
            UIntPtr readBytes;
            if (!ReadProcessMemory(hProc, remoteRect, rBytes, 16, out readBytes)) return false;
            int left = BitConverter.ToInt32(rBytes, 0);
            int top = BitConverter.ToInt32(rBytes, 4);
            int right = BitConverter.ToInt32(rBytes, 8);
            int bottom = BitConverter.ToInt32(rBytes, 12);
            if (bottom <= top) return false;

            POINT pt = new POINT();
            pt.X = left + Math.Min(35, Math.Max(10, (right - left) / 2));
            pt.Y = (top + bottom) / 2;
            ClientToScreen(hTree, ref pt);
            screenX = pt.X;
            screenY = pt.Y;
            return true;
        }
        catch { return false; }
        finally
        {
            if (hProc != IntPtr.Zero)
            {
                if (remoteRect != IntPtr.Zero) VirtualFreeEx(hProc, remoteRect, 0, MEM_RELEASE);
                CloseHandle(hProc);
            }
        }
    }

    // V9.1 ANTI-COLLISION: Walk HANYA direct-children di bawah "My Computer" via Win32 SysTreeView32!
    // Mencegah 100% tabrakan nama Folder 'VM 2' dengan VM leaf 'VM 2' di dalam Folder 'VM 1'!
    private static bool TrySelectDirectChildFolderWin32(
        IntPtr frameHwnd, IntPtr hTree, string targetName, int tabDelayMs,
        out int clickedX, out int clickedY, out string diag)
    {
        clickedX = 0; clickedY = 0; diag = "";
        if (hTree == IntPtr.Zero) return false;

        const uint TVM_EXPAND = 0x1102;
        const uint TVM_GETNEXTITEM = 0x110A;
        const uint TVM_SELECTITEM = 0x110B;
        const uint TVM_ENSUREVISIBLE = 0x1114;
        const int TVGN_ROOT = 0;
        const int TVGN_NEXT = 1;
        const int TVGN_CHILD = 4;
        const int TVGN_CARET = 9;
        const int TVE_COLLAPSE = 1;
        const int TVE_EXPAND = 2;

        try
        {
            IntPtr hRoot = SendMessage(hTree, TVM_GETNEXTITEM, (IntPtr)TVGN_ROOT, IntPtr.Zero);
            if (hRoot == IntPtr.Zero) return false;

            // 1) Cari node "My Computer" di root level
            IntPtr hMc = IntPtr.Zero;
            IntPtr cur = hRoot;
            int guard = 0;
            while (cur != IntPtr.Zero && guard++ < 40)
            {
                int cc;
                string txt = ReadRemoteTreeViewItemText(hTree, cur, out cc);
                if (txt.Equals("My Computer", StringComparison.OrdinalIgnoreCase))
                {
                    hMc = cur;
                    break;
                }
                cur = SendMessage(hTree, TVM_GETNEXTITEM, (IntPtr)TVGN_NEXT, cur);
            }
            if (hMc == IntPtr.Zero) hMc = hRoot;

            IntPtr hTarget = IntPtr.Zero;
            if (targetName.Equals("My Computer", StringComparison.OrdinalIgnoreCase))
            {
                hTarget = hMc;
            }
            else
            {
                // Expand "My Computer" agar semua direct child folder terdaftar di TreeView
                SendMessage(hTree, TVM_EXPAND, (IntPtr)TVE_EXPAND, hMc);
                Thread.Sleep(250);

                // Walk HANYA level-1 direct children dari "My Computer" (TIDAK PERNAH turun ke isi VM di dalam folder lain!)
                IntPtr child = SendMessage(hTree, TVM_GETNEXTITEM, (IntPtr)TVGN_CHILD, hMc);
                IntPtr bestExactFolder = IntPtr.Zero;
                IntPtr bestExactAny = IntPtr.Zero;
                List<string> lvl1Names = new List<string>();
                List<IntPtr> siblingsToCollapse = new List<IntPtr>();
                int cg = 0;
                while (child != IntPtr.Zero && cg++ < 200)
                {
                    int cCh;
                    string cTxt = ReadRemoteTreeViewItemText(hTree, child, out cCh);
                    IntPtr grandChild = SendMessage(hTree, TVM_GETNEXTITEM, (IntPtr)TVGN_CHILD, child);
                    bool isFolderNode = (cCh > 0 || grandChild != IntPtr.Zero);
                    if (lvl1Names.Count < 16 && !string.IsNullOrEmpty(cTxt))
                        lvl1Names.Add("'" + cTxt + "'" + (isFolderNode ? "(F)" : "(V)"));

                    if (!string.IsNullOrEmpty(cTxt))
                    {
                        if (cTxt.Equals(targetName, StringComparison.OrdinalIgnoreCase))
                        {
                            if (isFolderNode && bestExactFolder == IntPtr.Zero) bestExactFolder = child;
                            if (bestExactAny == IntPtr.Zero) bestExactAny = child;
                        }
                        else if (isFolderNode)
                        {
                            siblingsToCollapse.Add(child);
                        }
                    }
                    child = SendMessage(hTree, TVM_GETNEXTITEM, (IntPtr)TVGN_NEXT, child);
                }

                diag = "Win32Lvl1=[" + string.Join(", ", lvl1Names.ToArray()) + "]";

                // Collapse folder sibling lain (mis. tutup 'VM 1' saat memilih 'VM 2') agar item target pasti di atas & 0% bentrok UIA!
                if (bestExactFolder != IntPtr.Zero || bestExactAny != IntPtr.Zero)
                {
                    foreach (IntPtr sib in siblingsToCollapse)
                    {
                        try { SendMessage(hTree, TVM_EXPAND, (IntPtr)TVE_COLLAPSE, sib); } catch { }
                    }
                    if (siblingsToCollapse.Count > 0) Thread.Sleep(180);
                }

                hTarget = (bestExactFolder != IntPtr.Zero) ? bestExactFolder : bestExactAny;
            }

            if (hTarget == IntPtr.Zero) return false;

            SendMessage(hTree, TVM_ENSUREVISIBLE, IntPtr.Zero, hTarget);
            SendMessage(hTree, TVM_SELECTITEM, (IntPtr)TVGN_CARET, hTarget);
            Thread.Sleep(220);

            int sx, sy;
            if (GetRemoteTreeViewItemScreenCenter(hTree, hTarget, out sx, out sy))
            {
                clickedX = sx; clickedY = sy;
                FocusWindow(frameHwnd);
                ClickPoint(sx, sy);
                Thread.Sleep(tabDelayMs);
                return true;
            }
        }
        catch (Exception ex)
        {
            diag = "Win32Err=" + ex.Message;
        }
        return false;
    }

    private static bool EnsureLibraryVisible(IntPtr frameHwnd, bool wantOpen)
    {
        if (IsLibrarySidebarVisible(frameHwnd) == wantOpen) return true;

        for (int tries = 1; tries <= 3; tries++)
        {
            FocusWindow(frameHwnd);
            RECT fr;
            if (GetWindowRect(frameHwnd, out fr))
            {
                ClickPoint(fr.Left + Math.Min(180, (fr.Right - fr.Left) / 3), fr.Top + 14);
                Thread.Sleep(200);
            }

            // Prioritas 1 (v9.0 Anti-Hang): Win32 keybd_event F9 langsung (5ms, kebal UIA freeze saat 27 tab terbuka!)
            FocusWindow(frameHwnd);
            PressVk(VK_F9);
            Thread.Sleep(650);
            if (IsLibrarySidebarVisible(frameHwnd) == wantOpen) return true;

            // Prioritas 2: Tombol Toolbar Library (dijaga UIA timeout 3.5 detik)
            if (TryClickLibraryToolbarButton(frameHwnd))
            {
                if (IsLibrarySidebarVisible(frameHwnd) == wantOpen) return true;
            }
        }
        return false;
    }

    // Membuka / berpindah ke Tab Folder target (tanpa menutup Library, siap untuk Open All Tabs atau Finishing!)
    private static bool SelectFolderTabOnly(IntPtr frameHwnd, string folderName, int tabDelayMs, bool allowFastTabClick)
    {
        string targetName = string.IsNullOrEmpty(folderName) ? "My Computer" : folderName.Trim();
        FocusWindow(frameHwnd);
        if (IsIconic(frameHwnd) || IsZoomed(frameHwnd)) ShowWindow(frameHwnd, 9);

        IntPtr hE, hT, hL; RECT tr, lr; bool hasHdr;
        bool folderOpened = false;

        if (allowFastTabClick)
        {
            FolderViewState stNow = DetectActiveFolderView(frameHwnd, targetName);
            if (stNow.Active)
            {
                folderOpened = true;
                Log("  [TAB] Tab folder '" + targetName + "' sudah aktif (" + stNow.ActiveReason + ").", ConsoleColor.Green);
            }
            else if (TryClickExistingFolderTab(frameHwnd, targetName, tabDelayMs))
            {
                FolderViewState stClick = DetectActiveFolderView(frameHwnd, targetName);
                if (stClick.Active)
                {
                    folderOpened = true;
                    Log("  [TAB] Pindah cepat ke tab folder '" + targetName + "' di Tab Bar (" + stClick.ActiveReason + ").", ConsoleColor.Green);
                }
            }
        }

        if (!folderOpened)
        {
            EnsureLibraryVisible(frameHwnd, true);
            Thread.Sleep(550);
            FindLibraryAndListControls(frameHwnd, out hE, out hT, out tr, out hL, out lr, out hasHdr);

            if (hE != IntPtr.Zero)
            {
                RECT er;
                if (GetWindowRect(hE, out er))
                {
                    ClickPoint(er.Left + 40, (er.Top + er.Bottom) / 2);
                    Thread.Sleep(150);
                    SendCtrlKey(VK_A);
                    PressVk(VK_BACK);
                    Thread.Sleep(250);
                }
            }

            for (int attempt = 1; attempt <= 3 && !folderOpened; attempt++)
            {
                try
                {
                    string prePop = DismissAnyVmwarePopupIfPresent();
                    if (!string.IsNullOrEmpty(prePop)) Log("  [TAB POPUP AUTO-DISMISSED]: " + prePop, ConsoleColor.Yellow);

                    if (hT == IntPtr.Zero)
                    {
                        EnsureLibraryVisible(frameHwnd, true);
                        Thread.Sleep(550);
                        FindLibraryAndListControls(frameHwnd, out hE, out hT, out tr, out hL, out lr, out hasHdr);
                    }

                    // PRIORITAS 1 (v9.1 Anti-Collision): Win32 SysTreeView32 Direct-Child Walk!
                    // 100% membedakan Folder 'VM 2' (level-1 di bawah My Computer) dari VM 'VM 2' di dalam Folder 'VM 1'!
                    if (hT != IntPtr.Zero)
                    {
                        int wx, wy; string wDiag;
                        if (TrySelectDirectChildFolderWin32(frameHwnd, hT, targetName, tabDelayMs, out wx, out wy, out wDiag))
                        {
                            string pPop1 = DismissAnyVmwarePopupIfPresent();
                            if (!string.IsNullOrEmpty(pPop1)) Log("  [TAB POPUP]: " + pPop1, ConsoleColor.Yellow);
                            FolderViewState stWin32 = DetectActiveFolderView(frameHwnd, targetName);
                            if (!stWin32.Active)
                            {
                                PressVk(VK_RETURN);
                                Thread.Sleep(450);
                                stWin32 = DetectActiveFolderView(frameHwnd, targetName);
                            }
                            if (!stWin32.Active && wx > 0 && wy > 0)
                            {
                                DoubleClickPoint(wx, wy);
                                Thread.Sleep(tabDelayMs);
                                stWin32 = DetectActiveFolderView(frameHwnd, targetName);
                            }
                            if (stWin32.Active)
                            {
                                folderOpened = true;
                                Log("  [TAB] OK! Folder '" + targetName + "' terbuka aktif (Win32-DirectChild -> " + stWin32.ActiveReason + ", attempt " + attempt + ").", ConsoleColor.Green);
                                break;
                            }
                            else
                            {
                                Log("  [TAB] Win32 klik '" + targetName + "' (" + wx + "," + wy + ") belum aktif (" + wDiag + ") -> lanjut fallback UIA folder-only...", ConsoleColor.DarkYellow);
                            }
                        }
                    }

                    AutomationElement tree = null;
                    RunWithTimeout(3500, delegate()
                    {
                        if (hT != IntPtr.Zero) tree = AutomationElement.FromHandle(hT);
                        else
                        {
                            AutomationElement win = AutomationElement.FromHandle(frameHwnd);
                            if (win != null) tree = win.FindFirst(TreeScope.Descendants, new PropertyCondition(AutomationElement.ControlTypeProperty, ControlType.Tree));
                        }
                    });
                    if (tree == null)
                    {
                        Log("  [WARN] Library Tree belum ketemu untuk '" + targetName + "' (attempt " + attempt + "/3)...", ConsoleColor.Yellow);
                        Thread.Sleep(700);
                        continue;
                    }

                    // 1) Paksa expand "My Computer" lewat Win32 TVM_EXPAND + UIA (timeout-guarded)
                    if (!targetName.Equals("My Computer", StringComparison.OrdinalIgnoreCase))
                    {
                        if (hT != IntPtr.Zero)
                        {
                            try
                            {
                                IntPtr hRoot = SendMessage(hT, 0x110A, IntPtr.Zero, IntPtr.Zero); // TVM_GETNEXTITEM / TVGN_ROOT
                                if (hRoot != IntPtr.Zero)
                                {
                                    SendMessage(hT, 0x1102, (IntPtr)2, hRoot); // TVM_EXPAND / TVE_EXPAND
                                    Thread.Sleep(350);
                                }
                            }
                            catch { }
                        }

                        bool hasTargetFolderYet = false;
                        int items0Count = 0;
                        Rect mcRect = Rect.Empty;
                        bool expandedViaUia = false;
                        RunWithTimeout(4000, delegate()
                        {
                            AutomationElementCollection items0 = tree.FindAll(TreeScope.Descendants, new PropertyCondition(AutomationElement.ControlTypeProperty, ControlType.TreeItem));
                            items0Count = items0.Count;
                            AutomationElement mcElem = null;
                            foreach (AutomationElement it0 in items0)
                            {
                                string n0 = (it0.Current.Name ?? "").Trim();
                                if (n0.Equals("My Computer", StringComparison.OrdinalIgnoreCase)) mcElem = it0;
                            }
                            if (mcElem != null)
                            {
                                object ecPat;
                                if (mcElem.TryGetCurrentPattern(ExpandCollapsePattern.Pattern, out ecPat))
                                {
                                    try
                                    {
                                        ExpandCollapsePattern ecp = (ExpandCollapsePattern)ecPat;
                                        if (ecp.Current.ExpandCollapseState == ExpandCollapseState.Collapsed)
                                        {
                                            ecp.Expand();
                                            Thread.Sleep(550);
                                            expandedViaUia = (ecp.Current.ExpandCollapseState != ExpandCollapseState.Collapsed);
                                        }
                                        else
                                        {
                                            expandedViaUia = true;
                                        }
                                    }
                                    catch { }
                                }
                                if (!expandedViaUia) mcRect = mcElem.Current.BoundingRectangle;

                                // Cek apakah target folder sudah ada sebagai direct child / folder node
                                AutomationElementCollection mcKids = mcElem.FindAll(TreeScope.Children, new PropertyCondition(AutomationElement.ControlTypeProperty, ControlType.TreeItem));
                                foreach (AutomationElement k0 in mcKids)
                                {
                                    string kn = (k0.Current.Name ?? "").Trim();
                                    if (kn.Equals(targetName, StringComparison.OrdinalIgnoreCase)) { hasTargetFolderYet = true; break; }
                                }
                            }
                        });

                        if (!hasTargetFolderYet && !expandedViaUia && !mcRect.IsEmpty && mcRect.Width > 4)
                        {
                            FocusWindow(frameHwnd);
                            int mcx = (int)(mcRect.Left + Math.Min(35, mcRect.Width / 2));
                            int mcy = (int)(mcRect.Top + mcRect.Height / 2);
                            ClickPoint(mcx, mcy);
                            Thread.Sleep(150);
                            PressVk(VK_RIGHT);
                            Thread.Sleep(450);
                            int chkCount = items0Count;
                            RunWithTimeout(3000, delegate()
                            {
                                AutomationElementCollection chk = tree.FindAll(TreeScope.Descendants, new PropertyCondition(AutomationElement.ControlTypeProperty, ControlType.TreeItem));
                                chkCount = chk.Count;
                            });
                            if (chkCount <= items0Count)
                            {
                                DoubleClickPoint(mcx, mcy);
                                Thread.Sleep(600);
                            }
                        }
                    }

                    // 2) Fallback UIA Folder-Only (v9.1 Anti-Collision):
                    //    Hanya cari direct children "My Computer" ATAU node yang mendukung ExpandCollapsePattern (Folder),
                    //    serta collapse folder sibling lain agar VM leaf bernama sama (mis. VM 'VM 2' di Folder 'VM 1') 0% bisa terklik!
                    Rect matchedRect = Rect.Empty;
                    bool foundMatched = false;
                    List<string> seenTreeNames = new List<string>();
                    RunWithTimeout(4500, delegate()
                    {
                        AutomationElementCollection allItems = tree.FindAll(TreeScope.Descendants, new PropertyCondition(AutomationElement.ControlTypeProperty, ControlType.TreeItem));
                        AutomationElement mcElem = null;
                        foreach (AutomationElement it in allItems)
                        {
                            string tnm = (it.Current.Name ?? "").Trim();
                            if (tnm.Equals("My Computer", StringComparison.OrdinalIgnoreCase)) { mcElem = it; break; }
                        }

                        AutomationElement matched = null;
                        if (targetName.Equals("My Computer", StringComparison.OrdinalIgnoreCase))
                        {
                            matched = mcElem;
                        }
                        else
                        {
                            // Collapse folder sibling lain dulu agar target folder tidak tergulung jauh di bawah
                            if (mcElem != null)
                            {
                                AutomationElementCollection directKids = mcElem.FindAll(TreeScope.Children, new PropertyCondition(AutomationElement.ControlTypeProperty, ControlType.TreeItem));
                                foreach (AutomationElement dk in directKids)
                                {
                                    string dnm = (dk.Current.Name ?? "").Trim();
                                    object ecObj;
                                    bool isFolderCap = dk.TryGetCurrentPattern(ExpandCollapsePattern.Pattern, out ecObj);
                                    if (seenTreeNames.Count < 12) seenTreeNames.Add("'" + dnm + "'" + (isFolderCap ? "(F)" : "(V)"));
                                    if (!dnm.Equals(targetName, StringComparison.OrdinalIgnoreCase) && isFolderCap)
                                    {
                                        try
                                        {
                                            ExpandCollapsePattern ecp = (ExpandCollapsePattern)ecObj;
                                            if (ecp.Current.ExpandCollapseState == ExpandCollapseState.Expanded) ecp.Collapse();
                                        }
                                        catch { }
                                    }
                                    if (dnm.Equals(targetName, StringComparison.OrdinalIgnoreCase))
                                    {
                                        if (matched == null || isFolderCap) matched = dk;
                                    }
                                }
                                if (matched != null) Thread.Sleep(180);
                            }

                            // Jika UIA VMware menyajikan TreeItem secara datar (directKids kosong), saring KETAT: hanya Folder (ExpandCollapsePattern) / direct child My Computer!
                            if (matched == null)
                            {
                                AutomationElement bestPrio1 = null; // direct child of mcElem + folder
                                AutomationElement bestPrio2 = null; // folder (ExpandCollapsePattern)
                                AutomationElement bestPrio3 = null; // direct child of mcElem
                                foreach (AutomationElement it in allItems)
                                {
                                    string tnm = (it.Current.Name ?? "").Trim();
                                    if (tnm.Equals("My Computer", StringComparison.OrdinalIgnoreCase)) continue;
                                    object ecObj;
                                    bool isFolderCap = it.TryGetCurrentPattern(ExpandCollapsePattern.Pattern, out ecObj);
                                    if (seenTreeNames.Count < 12) seenTreeNames.Add("'" + tnm + "'" + (isFolderCap ? "(F)" : "(V)"));
                                    if (!tnm.Equals(targetName, StringComparison.OrdinalIgnoreCase))
                                    {
                                        if (isFolderCap)
                                        {
                                            try
                                            {
                                                ExpandCollapsePattern ecp = (ExpandCollapsePattern)ecObj;
                                                if (ecp.Current.ExpandCollapseState == ExpandCollapseState.Expanded) ecp.Collapse();
                                            }
                                            catch { }
                                        }
                                        continue;
                                    }
                                    bool isDirectChild = false;
                                    try
                                    {
                                        if (mcElem != null)
                                        {
                                            AutomationElement par = TreeWalker.ControlViewWalker.GetParent(it);
                                            if (par != null && Automation.Compare(par, mcElem)) isDirectChild = true;
                                        }
                                    }
                                    catch { }
                                    if (isDirectChild && isFolderCap && bestPrio1 == null) bestPrio1 = it;
                                    else if (isFolderCap && bestPrio2 == null) bestPrio2 = it;
                                    else if (isDirectChild && bestPrio3 == null) bestPrio3 = it;
                                }
                                matched = bestPrio1 ?? bestPrio2 ?? bestPrio3;
                                if (matched != null) Thread.Sleep(180);
                            }
                        }

                        if (matched != null)
                        {
                            foundMatched = true;
                            object patObj;
                            if (matched.TryGetCurrentPattern(ScrollItemPattern.Pattern, out patObj))
                                try { ((ScrollItemPattern)patObj).ScrollIntoView(); Thread.Sleep(220); } catch { }
                            if (matched.TryGetCurrentPattern(SelectionItemPattern.Pattern, out patObj))
                                try { ((SelectionItemPattern)patObj).Select(); Thread.Sleep(250); } catch { }
                            matchedRect = matched.Current.BoundingRectangle;
                        }
                    });

                    if (foundMatched && !matchedRect.IsEmpty && matchedRect.Width > 4 && matchedRect.Height > 4)
                    {
                        int cx = (int)(matchedRect.Left + Math.Min(35, matchedRect.Width / 2));
                        int cy = (int)(matchedRect.Top + matchedRect.Height / 2);
                        ClickPoint(cx, cy);
                        Thread.Sleep(tabDelayMs);
                        string postPop = DismissAnyVmwarePopupIfPresent();
                        if (!string.IsNullOrEmpty(postPop)) Log("  [TAB POPUP]: " + postPop, ConsoleColor.Yellow);
                        FolderViewState stAfter = DetectActiveFolderView(frameHwnd, targetName);
                        if (!stAfter.Active)
                        {
                            PressVk(VK_RETURN);
                            Thread.Sleep(500);
                            DoubleClickPoint(cx, cy);
                            Thread.Sleep(tabDelayMs);
                            stAfter = DetectActiveFolderView(frameHwnd, targetName);
                        }
                        if (stAfter.Active)
                        {
                            folderOpened = true;
                            Log("  [TAB] OK! Folder '" + targetName + "' terbuka aktif (" + stAfter.ActiveReason + ", attempt " + attempt + ").", ConsoleColor.Green);
                        }
                        else
                        {
                            Log("  [WARN] Klik folder '" + targetName + "' belum menampilkan isi folder (attempt " + attempt + "/3) -> retry...", ConsoleColor.Yellow);
                            Thread.Sleep(600);
                        }
                    }
                    else
                    {
                        Log("  [WARN] Folder '" + targetName + "' belum muncul di Tree (attempt " + attempt + "/3) | visibleTree=[" + string.Join(", ", seenTreeNames.ToArray()) + "]...", ConsoleColor.Yellow);
                        Thread.Sleep(800);
                    }
                }
                catch (Exception ex)
                {
                    Log("  [WARN] SelectFolderTabOnly '" + targetName + "': " + ex.Message, ConsoleColor.Yellow);
                }
            }
        }

        return folderOpened;
    }

    // V8.3 INTI (X-Ray Calibrated): Tutup Library dulu -> Details View -> CVMUIStatusPane+75,+77 -> Ctrl+A -> Right-Click -> MN_GETHMENU exact 'Open'!
    private static bool OpenAllTabsInActiveFolder(IntPtr frameHwnd, string folderName, int expectedVmCount, int tabDelayMs, int settleSec)
    {
        string targetName = string.IsNullOrEmpty(folderName) ? "My Computer" : folderName.Trim();
        FocusWindow(frameHwnd);
        Thread.Sleep(350);

        // Tutup Library Sidebar dulu sebelum Ctrl+A -> Klik Kanan agar 0.00% risiko salah klik sidebar kiri!
        EnsureLibraryVisible(frameHwnd, false);
        Thread.Sleep(450);

        RECT fr; if (!GetWindowRect(frameHwnd, out fr)) return false;
        FolderViewState st = DetectActiveFolderView(frameHwnd, targetName);
        if (!st.Active)
        {
            Log("  [OPEN-TABS] ERROR: Tab folder '" + targetName + "' tidak terdeteksi aktif!", ConsoleColor.Red);
            return false;
        }

        // 1) WAJIB Details View SEBELUM Ctrl+A -> Klik Kanan!
        //    (Pada fresh start VMware 12 sudah Details, tapi tetap cek jika SysHeader32 / MKSEmbedded menunjukkan bukan Details)
        if (!st.HasDetailsHeader && st.MksThumbCount > 0)
        {
            Log("  [OPEN-TABS] Folder '" + targetName + "' dalam mode Thumbnail -> paksa ke Details View dulu...", ConsoleColor.Cyan);
            SwitchFolderViewModeUniversal(frameHwnd, targetName, "Detail", 0.90, true);
            Thread.Sleep(550);
            st = DetectActiveFolderView(frameHwnd, targetName);
        }

        for (int openTry = 1; openTry <= 2; openTry++)
        {
            FocusWindow(frameHwnd);
            GetWindowRect(frameHwnd, out fr);
            st = DetectActiveFolderView(frameHwnd, targetName);

            // Koordinat baris #1 X-Ray proven pada CVMUIStatusPane: (PaneLeft + 75, PaneTop + 77)
            int clickX = st.HasFirstItem
                ? st.FirstItemX
                : (st.HasStatusPane ? (st.StatusPaneRect.Left + 75) : (st.PaneLeft + 75));
            int clickY = st.HasFirstItem
                ? st.FirstItemY
                : (st.HasStatusPane
                    ? (st.StatusPaneRect.Top + 77)
                    : ((st.HasDetailsHeader && st.HeaderBottom > fr.Top + 120) ? (st.HeaderBottom + 11) : (fr.Top + 176)));

            int tabsBefore = CountOpenTabs(frameHwnd);
            string titleBefore = GetWindowTitle(frameHwnd);

            Log(string.Format("  [OPEN-TABS] Active={0} | Pane=({1},{2}) | Klik #1 ({3},{4}) -> Ctrl+A (jeda {5}ms) -> Klik Kanan -> Open ({6} VM, tab awal={7})...",
                st.ActiveReason, st.ListRect.Left, st.ListRect.Top,
                clickX, clickY, tabDelayMs, expectedVmCount, tabsBefore), ConsoleColor.Cyan);

            // Klik baris pertama -> Ctrl+A (Win32 keybd_event, 0% hang!) -> tunggu aman agar SEMUA VM terblok biru 100%
            ClickPoint(clickX, clickY);
            Thread.Sleep(500);
            SendCtrlKey(VK_A);
            Thread.Sleep(Math.Max(900, tabDelayMs));

            // Snapshot jendela sebelum Klik Kanan untuk deteksi Universal Popup Menu!
            HashSet<IntPtr> beforePopup = SnapshotVisibleWindows();
            RightClickPoint(clickX, clickY);
            Thread.Sleep(800);

            IntPtr popHwnd; RECT popRect; string popCls;
            bool gotPop = FindNewlyAppearedPopupMenu(beforePopup, clickX, clickY, out popHwnd, out popRect, out popCls);

            bool clickedOpen = false;
            string menuDump = "";

            // Prioritas 1 (X-Ray Proven!): MN_GETHMENU (0x01E1) baca teks asli + exact GetMenuItemRect dari menu #32768!
            if (gotPop && TryClickHMenuItemByExactName(popHwnd, new string[] { "Open", "Open Tab", "Open Tabs" }, out menuDump))
            {
                clickedOpen = true;
            }
            else if (!string.IsNullOrEmpty(menuDump))
            {
                Log("  [OPEN-TABS] HMENU items: " + menuDump, ConsoleColor.DarkYellow);
            }

            // Prioritas 2: UIA MenuItem persis "Open" / "Open Tab" / "Open Tabs" di dalam popup (timeout-guarded!)
            if (!clickedOpen)
            {
                int uiaOpenX = 0, uiaOpenY = 0;
                string uiaOpenNm = "";
                RunWithTimeout(3500, delegate()
                {
                    AutomationElement scope = (popHwnd != IntPtr.Zero) ? AutomationElement.FromHandle(popHwnd) : AutomationElement.RootElement;
                    if (scope == null) return;
                    AutomationElementCollection mis = scope.FindAll(TreeScope.Descendants,
                        new PropertyCondition(AutomationElement.ControlTypeProperty, ControlType.MenuItem));
                    foreach (AutomationElement mi in mis)
                    {
                        string nm = (mi.Current.Name ?? "").Replace("&", "").Trim();
                        bool isOpenExact = nm.Equals("Open", StringComparison.OrdinalIgnoreCase) ||
                                           nm.Equals("Open Tab", StringComparison.OrdinalIgnoreCase) ||
                                           nm.Equals("Open Tabs", StringComparison.OrdinalIgnoreCase);
                        if (!isOpenExact) continue;
                        Rect mr = mi.Current.BoundingRectangle;
                        if (mr.IsEmpty || mr.Width < 10 || mr.Height < 5) continue;
                        if (popHwnd != IntPtr.Zero || (mr.Left >= st.PaneLeft - 40 && Math.Abs(mr.Left - clickX) < 260 && Math.Abs(mr.Top - clickY) < 260))
                        {
                            uiaOpenX = (int)(mr.Left + mr.Width / 2);
                            uiaOpenY = (int)(mr.Top + mr.Height / 2);
                            uiaOpenNm = nm;
                            return;
                        }
                    }
                });
                if (!string.IsNullOrEmpty(uiaOpenNm))
                {
                    Log("  [OPEN-TABS] Klik menu UIA '" + uiaOpenNm + "' (" + uiaOpenX + "," + uiaOpenY + ")!", ConsoleColor.Green);
                    ClickPoint(uiaOpenX, uiaOpenY);
                    clickedOpen = true;
                }
            }

            // Prioritas 3: Universal Popup Diff -> baris paling atas context menu folder VMware selalu "Open"!
            if (!clickedOpen && gotPop)
            {
                int mw = popRect.Right - popRect.Left;
                int mx = popRect.Left + (mw / 2);
                int my = popRect.Top + 14;
                Log(string.Format("  [OPEN-TABS] Popup context menu terdeteksi [class={0}, {1}x{2}] -> klik baris teratas 'Open' ({3},{4})!",
                    popCls, mw, popRect.Bottom - popRect.Top, mx, my), ConsoleColor.Green);
                ClickPoint(mx, my);
                clickedOpen = true;
            }

            // Fallback terakhir jika popup tidak terdeteksi OS
            if (!clickedOpen)
            {
                Log("  [OPEN-TABS] Fallback klik koordinat 'Open' (" + (clickX + 35) + "," + (clickY + 14) + ").", ConsoleColor.Yellow);
                ClickPoint(clickX + 35, clickY + 14);
            }

            // Tunggu semua tab selesai dibuka dengan jeda napas aman (JANGAN klik Open 2x jika tab sudah mulai bertambah!)
            Thread.Sleep(2500);
            int minWaitMs = Math.Max(4500, Math.Min(12000, expectedVmCount * 350));
            int maxWaitMs = Math.Max(22000, Math.Min(50000, expectedVmCount * 1400 + 8000));
            int elapsedMs = 2500;
            int stableMs = 0;
            int lastTabs = tabsBefore;
            string lastTitle = titleBefore;
            int bestTabs = tabsBefore;

            while (elapsedMs < maxWaitMs)
            {
                string pop = DismissAnyVmwarePopupIfPresent();
                if (!string.IsNullOrEmpty(pop)) Log("  [OPEN-TABS POPUP]: " + pop, ConsoleColor.Yellow);

                int curTabs = CountOpenTabs(frameHwnd);
                string curTitle = GetWindowTitle(frameHwnd);
                if (curTabs > bestTabs) bestTabs = curTabs;

                if (curTabs != lastTabs || !curTitle.Equals(lastTitle, StringComparison.Ordinal))
                {
                    stableMs = 0;
                    if (curTabs > lastTabs && curTabs > 0)
                    {
                        int openedDelta = Math.Max(0, curTabs - Math.Max(0, tabsBefore));
                        Log(string.Format("  [OPEN-TABS] Progress '{0}': +{1}/{2} tab (title='{3}', {4}s)...",
                            targetName, openedDelta, expectedVmCount, curTitle, elapsedMs / 1000), ConsoleColor.DarkCyan);
                    }
                    lastTabs = curTabs;
                    lastTitle = curTitle;
                }
                else
                {
                    stableMs += 1200;
                }

                bool reachedExpected = (tabsBefore >= 0 && curTabs >= tabsBefore + expectedVmCount);
                if (elapsedMs >= minWaitMs && stableMs >= 3600 && (reachedExpected || elapsedMs >= Math.Max(9000, expectedVmCount * 500)))
                    break;

                Thread.Sleep(1200);
                elapsedMs += 1200;
            }

            int finalOpened = (tabsBefore >= 0 && bestTabs >= tabsBefore) ? (bestTabs - tabsBefore) : -1;
            if (finalOpened > 0 || !lastTitle.Equals(titleBefore, StringComparison.Ordinal))
            {
                Log(string.Format("  [OPEN-TABS] OK! Folder '{0}' selesai membuka tab (tab bar={1}, delta=+{2}, target={3} VM, title='{4}'). Jeda stabilisasi {5}s...",
                    targetName, bestTabs, finalOpened >= 0 ? finalOpened.ToString() : "?", expectedVmCount, lastTitle, settleSec), ConsoleColor.Green);
                Thread.Sleep(settleSec * 1000);
                return true;
            }

            if (openTry == 1)
            {
                Log("  [OPEN-TABS] WARN: Belum ada tab baru terbuka di percobaan 1 -> paksa Details View & retry 1x...", ConsoleColor.Yellow);
                PressVk(VK_ESCAPE);
                Thread.Sleep(500);
                SwitchFolderViewModeUniversal(frameHwnd, targetName, "Detail", 0.90, true);
                Thread.Sleep(600);
            }
        }

        Log("  [OPEN-TABS] WARN: Tab folder '" + targetName + "' tidak terkonfirmasi bertambah setelah 2 percobaan.", ConsoleColor.Yellow);
        return false;
    }

    // Finishing 1 jendela: balik ke Tab Folder -> Tutup Library -> Small Thumbnails -> Resize Final Edge-to-Edge!
    private static bool FinishWindowToSmallThumbnailsAndResize(
        IntPtr frameHwnd, string folderName,
        int finalX, int finalY, int finalW, int finalH, Rectangle wa, int tabDelayMs)
    {
        string targetName = string.IsNullOrEmpty(folderName) ? "My Computer" : folderName.Trim();
        FocusWindow(frameHwnd);
        if (IsIconic(frameHwnd) || IsZoomed(frameHwnd)) ShowWindow(frameHwnd, 9);

        // Pastikan lebar kerja cukup (>=780px) saat pindah tab & klik tombol Small Thumbnails agar UI tidak tergencet!
        int workW = Math.Min(wa.Width, Math.Max(finalW, 780));
        int workX = Math.Max(wa.Left, Math.Min(finalX, wa.Right - workW));
        MoveWindow(frameHwnd, workX, finalY, workW, finalH, true);
        Thread.Sleep(450);

        // 1) Pindah balik ke Tab Folder (dengan jeda aman perpindahan tab)
        bool folderActive = SelectFolderTabOnly(frameHwnd, targetName, tabDelayMs, true);
        Thread.Sleep(Math.Max(500, tabDelayMs / 2));

        // 2) Tutup Library sidebar agar ruang thumbnail 100% lega
        EnsureLibraryVisible(frameHwnd, false);
        Thread.Sleep(550);

        // 3) Ubah ke Small Thumbnails (rasio Y=0.735 terkalibrasi tepat di tengah baris Small Thumbnails VMware 12!)
        if (folderActive)
        {
            SwitchFolderViewModeUniversal(frameHwnd, targetName, "Small", 0.735, false);
            Thread.Sleep(550);
        }
        else
        {
            Log("  [WARN] Folder '" + targetName + "' belum aktif -> skip Small Thumbnails agar tidak salah klik.", ConsoleColor.Yellow);
        }

        // 4) Snap ke ukuran final proporsional
        MoveWindow(frameHwnd, finalX, finalY, finalW, finalH, true);
        Thread.Sleep(400);
        return folderActive;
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
                var tOut = p.StandardOutput.ReadToEndAsync();
                var tErr = p.StandardError.ReadToEndAsync();
                if (!p.WaitForExit(timeoutMs))
                {
                    try { p.Kill(); } catch { }
                    try { p.WaitForExit(3000); } catch { }
                    combinedOut = "TIMEOUT " + (timeoutMs / 1000) + "s";
                    return -99;
                }
                string so = "";
                string se = "";
                try { if (tOut.Wait(2000)) so = tOut.Result ?? ""; } catch { }
                try { if (tErr.Wait(2000)) se = tErr.Result ?? ""; } catch { }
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
                    Log(string.Format("  --- Selesai {0} VM (Room #{1}) -> jeda napas {2} detik agar VMAuthdService & CPU adem ---",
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

    private static bool HardStopAllRunningVmsAndVerifyZero(string vmrunExe, HashSet<string> runningSet)
    {
        Log("\n[0/7] Mematikan paksa semua VM yang masih menyala sampai benar-benar 0 VM...", ConsoleColor.Yellow);
        List<string> paths = new List<string>();
        if (runningSet != null)
        {
            foreach (string p in runningSet) if (!string.IsNullOrEmpty(p)) paths.Add(p);
        }

        // 1) Jalankan vmrun stop hard secara paralel (maks 6 sekaligus) agar cepat & rapi
        if (!string.IsNullOrEmpty(vmrunExe) && File.Exists(vmrunExe) && paths.Count > 0)
        {
            int idx = 0;
            while (idx < paths.Count)
            {
                List<Thread> batch = new List<Thread>();
                for (int k = 0; k < 6 && idx < paths.Count; k++, idx++)
                {
                    string vmx = paths[idx];
                    Thread th = new Thread(delegate()
                    {
                        string o;
                        RunVmrunCommand(vmrunExe, string.Format("-T ws stop \"{0}\" hard", vmx), 15000, out o);
                    });
                    th.IsBackground = true;
                    th.Start();
                    batch.Add(th);
                }
                foreach (Thread th in batch) th.Join(18000);
            }
        }

        // 2) Tunggu proses vmware-vmx.exe benar-benar habis (maks 8 detik)
        for (int w = 0; w < 16; w++)
        {
            if (Process.GetProcessesByName("vmware-vmx").Length == 0) break;
            Thread.Sleep(500);
        }

        // 3) Jika masih ada proses vmware-vmx.exe bandel/nyangkut -> kill langsung!
        Process[] stubborn = Process.GetProcessesByName("vmware-vmx");
        if (stubborn.Length > 0)
        {
            Log("  [CLEANUP] Masih ada " + stubborn.Length + " proses vmware-vmx.exe nyangkut -> paksa kill...", ConsoleColor.Yellow);
            foreach (Process p in stubborn)
            {
                try { p.Kill(); p.WaitForExit(3000); } catch { }
                finally { try { p.Dispose(); } catch { } }
            }
            Thread.Sleep(1500);
        }

        // 4) Verifikasi ulang 100% harus 0 proses vmware-vmx.exe!
        int remProcs = Process.GetProcessesByName("vmware-vmx").Length;
        int remVmx = GetRunningVmxPaths().Count;
        if (remProcs == 0 && remVmx == 0)
        {
            Log("  [OK] Terverifikasi 100%: 0 VM menyala (0 proses vmware-vmx.exe) -> SIAP alur 9-step bersih!", ConsoleColor.Green);
            Thread.Sleep(1200);
            return true;
        }
        Log(string.Format("  [ERROR] Gagal mengosongkan VM! Masih tersisa {0} proses vmware-vmx.exe ({1} vmx).", remProcs, remVmx), ConsoleColor.Red);
        return false;
    }

    public static void RunTest(
        bool dryRun, bool fixViewOnly, bool skipStartVm, string foldersArg, int maxFoldersArg, int targetVmArg,
        int delaySec, int roomDelaySec, int tabDelayMs, int openTabsSettleSec, string startMode, bool noPrompt,
        string onlyVmxListArg, bool simulateZeroRunning)
    {
        try { SetProcessDPIAware(); } catch { }
        if (delaySec < 2) delaySec = 2;
        if (roomDelaySec < 5) roomDelaySec = 5;
        if (tabDelayMs < 400) tabDelayMs = 400;
        if (openTabsSettleSec < 1) openTabsSettleSec = 1;
        if (string.IsNullOrEmpty(startMode)) startMode = "nogui";

        string hostDir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments), @"VMwareBot\Host");
        Directory.CreateDirectory(hostDir);
        _logPath = Path.Combine(hostDir, "open_vm_v8_test.log");
        try { File.WriteAllText(_logPath, "=== TEST OPEN VM v9.2 STARTED " + DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss") + " ===" + Environment.NewLine, Encoding.UTF8); } catch { }

        string vmwExe = FindVmwareExe();
        string vmrunExe = !string.IsNullOrEmpty(vmwExe) ? Path.Combine(Path.GetDirectoryName(vmwExe), "vmrun.exe") : "";
        string vmwVer; int vmwMaj;
        DetectVmwareVersion(out vmwVer, out vmwMaj);
        bool isAdmin = IsRunningAsAdmin();
        string heapInfo = ReadNonInteractiveDesktopHeapInfo();

        // GOLDEN INVENTORY GUARDIAN v9.2:
        // - Jika inventory.vmls sehat -> refresh Golden Backup (0% sentuh GUI/VM).
        // - Jika inventory.vmls corrupt/BOM/tercecer vs Golden Backup & vmware.exe tidak aktif -> pulihkan OTOMATIS sebelum membaca Library!
        bool needDeferredAutoHeal = false;
        if (!dryRun)
        {
            InventoryHealthStats curInvSt = InspectInventoryFile(GetVmwareInventoryPath());
            InventoryHealthStats goldInvSt = InspectInventoryFile(GetGoldenInventoryPath());
            if (IsInventoryDegradedVsGolden(curInvSt, goldInvSt))
            {
                if (Process.GetProcessesByName("vmware").Length == 0)
                {
                    AutoHealInventoryFromGolden(fixViewOnly ? "FIX_VIEW_PRE_LOAD" : "OPEN_VM_PRE_LOAD");
                }
                else if (!fixViewOnly && Process.GetProcessesByName("vmware-vmx").Length == 0)
                {
                    // 0 VM aktif -> aman tutup GUI kosong dulu lalu pulihkan inventory sebelum LoadStrictInventory!
                    Rectangle waTmp = Screen.PrimaryScreen.WorkingArea;
                    if (waTmp.Width < 800 || waTmp.Height < 500) waTmp = new Rectangle(0, 0, 1920, 1040);
                    CloseEmptyVmwareAndResetSession(waTmp, true, (int)Math.Round(waTmp.Width * 0.70));
                    AutoHealInventoryFromGolden("OPEN_VM_ZERO_VM_PRE_LOAD");
                }
                else if (!fixViewOnly)
                {
                    needDeferredAutoHeal = true;
                    Log(string.Format("[INVENTORY GUARDIAN] Terdeteksi inventory.vmls rusak/tercecer [{0}] vs Golden [{1}] -> akan dipulihkan otomatis setelah 0 VM & GUI tutup!",
                        curInvSt.Summary, goldInvSt.Summary), ConsoleColor.Yellow);
                }
            }
            else
            {
                SaveGoldenInventoryIfHealthy();
            }
        }

        // Baca AutoBootFolders & AutoBootTargetVm dari Host\config.ini jika argumen tidak diisi eksplisit (kunci permanen 2R / 3R!)
        bool foldersFromConfig = false;
        try
        {
            string cfgIniPath = Path.Combine(hostDir, "config.ini");
            if (File.Exists(cfgIniPath))
            {
                foreach (string rawCfg in File.ReadAllLines(cfgIniPath, Encoding.UTF8))
                {
                    string tc = rawCfg.Trim();
                    if (string.IsNullOrEmpty(foldersArg))
                    {
                        Match mF = Regex.Match(tc, @"^AutoBootFolders\s*=\s*(.+)$", RegexOptions.IgnoreCase);
                        if (mF.Success && !string.IsNullOrWhiteSpace(mF.Groups[1].Value))
                        {
                            foldersArg = mF.Groups[1].Value.Trim();
                            foldersFromConfig = true;
                        }
                    }
                    if (targetVmArg <= 0)
                    {
                        Match mT = Regex.Match(tc, @"^AutoBootTargetVm\s*=\s*(\d+)$", RegexOptions.IgnoreCase);
                        if (mT.Success)
                        {
                            int parsedT = 0;
                            if (int.TryParse(mT.Groups[1].Value.Trim(), out parsedT) && parsedT > 0) targetVmArg = parsedT;
                        }
                    }
                }
                if (foldersFromConfig)
                    Log("  [CONFIG LOCK] Memakai AutoBootFolders dari config.ini: '" + foldersArg + "'" + (targetVmArg > 0 ? (" | TargetVm=" + targetVmArg) : ""), ConsoleColor.Cyan);
            }
        }
        catch { }

        List<FolderGroup> folders;
        List<VmItemInfo> rootVms;
        List<string> skipped;
        List<string> warnings;
        LoadStrictInventory(foldersArg, maxFoldersArg, targetVmArg, out folders, out rootVms, out skipped, out warnings);
        if (foldersFromConfig && folders.Count == 0)
        {
            Log("  [CONFIG LOCK FALLBACK] AutoBootFolders='" + foldersArg + "' tidak ditemukan di inventory.vmls -> fallback mode standar (tetap 100% skip CADANGAN)!", ConsoleColor.Yellow);
            foldersArg = "";
            LoadStrictInventory(foldersArg, maxFoldersArg, targetVmArg, out folders, out rootVms, out skipped, out warnings);
        }

        bool isVmw10 = (vmwMaj > 0 && vmwMaj <= 10);
        // SOP Owner: VMware 10 DIPAKSA 1 jendela penuh (100%) walaupun kebaca >=2 folder!
        // VMware 11 / 12+: 2 folder -> otomatis 2 jendela proporsional (70% | 30%) karena batas keras 28 VM/jendela.
        bool need2Win = (!isVmw10 && folders.Count >= 2);

        List<List<VmItemInfo>> windowsVms = new List<List<VmItemInfo>>();
        List<string> windowFolderNames = new List<string>();
        List<FolderGroup> win1ExtraFolders = new List<FolderGroup>();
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
                for (int fi = 1; fi < folders.Count; fi++) win1ExtraFolders.Add(folders[fi]);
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

        HashSet<string> runningNowSet = (dryRun && simulateZeroRunning)
            ? new HashSet<string>(StringComparer.OrdinalIgnoreCase)
            : GetRunningVmxPaths();
        HashSet<string> preStopRunningSnapshot = new HashSet<string>(runningNowSet, StringComparer.OrdinalIgnoreCase);

        bool isScrape2Guard = IsScrape2Host(hostDir) || !string.IsNullOrWhiteSpace(onlyVmxListArg);
        string scrape2GuardSummary = "";
        if (isScrape2Guard)
        {
            // Simpan snapshot VM yang sedang menyala SEBELUM dimatikan (hanya saat bukan DryRun dan 1..10 VM!)
            if (!dryRun && !fixViewOnly && preStopRunningSnapshot.Count >= 1 && preStopRunningSnapshot.Count <= SCRAPE2_MAX_ACTIVE_VMS)
            {
                SaveScrape2ActiveVmxList(hostDir, preStopRunningSnapshot, "OPEN_VM_PRESTOP");
            }
            ApplyScrape2SelectiveFilter(hostDir, onlyVmxListArg, preStopRunningSnapshot, windowsVms, windowFolderNames, allTargetVms, skipped, out scrape2GuardSummary);
        }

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

        Log("[1/7] Versi VMware   : " + vmwVer + " | Admin=" + (isAdmin ? "YA" : "TIDAK") + (string.IsNullOrEmpty(heapInfo) ? "" : (" | Heap=" + heapInfo)), isAdmin ? ConsoleColor.Cyan : ConsoleColor.Yellow);
        if (!isAdmin)
            Log("      [TIP ADMIN]    : PowerShell non-Admin -> disarankan Run as Administrator agar klik UIA & Resize 100% tembus!", ConsoleColor.Yellow);
        Log("      Strategi v8.3  : " + (windowsVms.Count == 2
                ? ("Pre-Open Tabs 2 Jendela (" + (int)Math.Round(leftRatio * 100) + "%|" + (100 - (int)Math.Round(leftRatio * 100)) + "%) -> Small Thumb+Resize -> Start BG (" + startMode + ")")
                : ("Pre-Open Tabs 1 Jendela Full -> Small Thumb+Resize -> Start BG (" + startMode + ")")) +
            " | jeda tab=" + tabDelayMs + "ms, start=" + delaySec + "s/VM, " + roomDelaySec + "s/9 VM", ConsoleColor.Cyan);
        Log(string.Format("      Status Saat Ini: {0} VM menyala | {1}/{2} target ON | {3} target akan dinyalakan",
            runningNowSet.Count, alreadyOnTargetCount, allTargetVms.Count, totalToStart), ConsoleColor.Cyan);
        if (isScrape2Guard && !string.IsNullOrEmpty(scrape2GuardSummary))
        {
            Log("      [PC SCRAPE 2 GUARD] Mode Selektif Anti-Bottleneck CPU AKTIF! " + scrape2GuardSummary, ConsoleColor.Magenta);
        }

        Log("[2/7] Daftar VM TARGET (STRICT LIBRARY-ONLY):", ConsoleColor.Green);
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

        // MODE CEPAT -FixViewOnly v8.8: Penuh mengikuti SOP Owner (2 Jendela 70%|30% jika 2 folder / 1 Jendela Full jika 1 folder, Pre-Open Tabs jika belum terbuka, Tutup Library, Small Thumbnails, Resize Edge-to-Edge — 0% restart VM!)
        if (fixViewOnly)
        {
            Log(string.Format("\n[FIX-VIEW-ONLY v8.8] Menata SOP Workstation ({0} Jendela: {1}% | {2}% -> Attach Tabs -> Tutup Library -> Small Thumbnails -> Resize Edge-to-Edge, 0 VM restart)...",
                windowsVms.Count >= 2 ? 2 : 1, (int)Math.Round(leftRatio * 100), 100 - (int)Math.Round(leftRatio * 100)), ConsoleColor.Cyan);

            List<IntPtr> openWins = FindVmwareWindows();
            openWins.Sort(delegate(IntPtr a, IntPtr b) { RECT ra, rb; GetWindowRect(a, out ra); GetWindowRect(b, out rb); return ra.Left.CompareTo(rb.Left); });

            // Jika GUI vmware.exe belum terbuka sama sekali -> buka Jendela 1 dulu (0 VM restart!)
            if (openWins.Count == 0 && !string.IsNullOrEmpty(vmwExe) && File.Exists(vmwExe))
            {
                Log("  [FIX-VIEW] Tidak ada jendela VMware terbuka -> membuka Jendela 1...", ConsoleColor.Cyan);
                try { Process.Start(new ProcessStartInfo(vmwExe) { UseShellExecute = true }); } catch { }
                for (int w = 0; w < 24; w++)
                {
                    Thread.Sleep(500);
                    openWins = FindVmwareWindows();
                    if (openWins.Count > 0) break;
                }
                Thread.Sleep(2600);
            }

            // Jika PC punya 2 Folder (mis. VM 1 + VM 2) tetapi baru ada 1 jendela terbuka -> buka Jendela 2 (-n) otomatis (0 VM restart!)
            if (windowsVms.Count >= 2 && openWins.Count == 1 && !string.IsNullOrEmpty(vmwExe) && File.Exists(vmwExe))
            {
                Log("  [FIX-VIEW] PC 2 Folder terdeteksi ('" + windowFolderNames[0] + "' & '" + windowFolderNames[1] + "'), tapi baru 1 jendela -> membuka Jendela 2 (-n)...", ConsoleColor.Cyan);
                HashSet<IntPtr> knownFv = new HashSet<IntPtr>(openWins);
                try { Process.Start(new ProcessStartInfo(vmwExe, "-n") { UseShellExecute = true }); } catch { }
                IntPtr h2New = IntPtr.Zero;
                for (int w = 0; w < 28; w++)
                {
                    Thread.Sleep(500);
                    foreach (IntPtr f in FindVmwareWindows())
                    {
                        if (!knownFv.Contains(f)) { h2New = f; break; }
                    }
                    if (h2New != IntPtr.Zero) break;
                }
                if (h2New != IntPtr.Zero)
                {
                    openWins.Add(h2New);
                    Thread.Sleep(2600);
                    Log("  [FIX-VIEW] OK! Jendela 2 VMware siap.", ConsoleColor.Green);
                }
                else
                {
                    Log("  [FIX-VIEW WARN] Jendela 2 VMware tidak muncul dalam 14 detik.", ConsoleColor.Yellow);
                }
            }

            if (openWins.Count >= 2 && windowsVms.Count >= 2)
            {
                IntPtr fvH1 = openWins[0];
                IntPtr fvH2 = openWins[1];

                // Jendela 1 -> Folder terbanyak (pastikan tab VM folder 1 sudah ter-attach agar Small Thumbnails tampil live!)
                if (IsIconic(fvH1) || IsZoomed(fvH1)) ShowWindow(fvH1, 9);
                int fvW1Work = Math.Min(wa.Width, Math.Max(w1Width, 840));
                MoveWindow(fvH1, wa.Left, wa.Top, fvW1Work, wa.Height, true);
                Thread.Sleep(500);
                int tabs1Before = CountOpenTabs(fvH1);
                if (tabs1Before >= 0 && tabs1Before < windowsVms[0].Count)
                {
                    Log("  [FIX-VIEW] Jendela 1 baru memiliki " + tabs1Before + " tab (< " + windowsVms[0].Count + " VM) -> membuka semua tab Folder '" + windowFolderNames[0] + "' (0 VM restart)...", ConsoleColor.Cyan);
                    if (SelectFolderTabOnly(fvH1, windowFolderNames[0], tabDelayMs, false))
                    {
                        Thread.Sleep(tabDelayMs);
                        OpenAllTabsInActiveFolder(fvH1, windowFolderNames[0], windowsVms[0].Count, tabDelayMs, openTabsSettleSec);
                    }
                }
                FinishWindowToSmallThumbnailsAndResize(fvH1, windowFolderNames[0], wa.Left, wa.Top, w1Width, wa.Height, wa, tabDelayMs);

                // Jendela 2 -> Folder kedua (pastikan tab VM folder 2 sudah ter-attach!)
                if (IsIconic(fvH2) || IsZoomed(fvH2)) ShowWindow(fvH2, 9);
                int fvW2Work = Math.Min(wa.Width, Math.Max(w2Width, 800));
                int fvW2WorkX = Math.Max(wa.Left, wa.Right - fvW2Work);
                MoveWindow(fvH2, fvW2WorkX, wa.Top, fvW2Work, wa.Height, true);
                Thread.Sleep(500);
                int tabs2Before = CountOpenTabs(fvH2);
                if (tabs2Before >= 0 && tabs2Before < windowsVms[1].Count)
                {
                    Log("  [FIX-VIEW] Jendela 2 baru memiliki " + tabs2Before + " tab (< " + windowsVms[1].Count + " VM) -> membuka semua tab Folder '" + windowFolderNames[1] + "' (0 VM restart)...", ConsoleColor.Cyan);
                    if (SelectFolderTabOnly(fvH2, windowFolderNames[1], tabDelayMs, false))
                    {
                        Thread.Sleep(tabDelayMs);
                        OpenAllTabsInActiveFolder(fvH2, windowFolderNames[1], windowsVms[1].Count, tabDelayMs, openTabsSettleSec);
                    }
                }
                FinishWindowToSmallThumbnailsAndResize(fvH2, windowFolderNames[1], wa.Left + w1Width, wa.Top, w2Width, wa.Height, wa, tabDelayMs);

                // Final edge-to-edge lock (0px celah wallpaper!)
                Thread.Sleep(1000);
                DismissAnyVmwarePopupIfPresent();
                MoveWindow(fvH1, wa.Left, wa.Top, w1Width, wa.Height, true);
                MoveWindow(fvH2, wa.Left + w1Width, wa.Top, w2Width, wa.Height, true);
                var stFv1 = DetectActiveFolderView(fvH1, windowFolderNames[0]);
                var stFv2 = DetectActiveFolderView(fvH2, windowFolderNames[1]);
                Log(string.Format("  [EVAL FIX-VIEW v8.8] Win1 ['{0}']: active={1}, libOpen={2} | Win2 ['{3}']: active={4}, libOpen={5}",
                    windowFolderNames[0], stFv1.Active ? "YA" : "TIDAK", IsLibrarySidebarVisible(fvH1) ? "YA" : "TIDAK",
                    windowFolderNames[1], stFv2.Active ? "YA" : "TIDAK", IsLibrarySidebarVisible(fvH2) ? "YA" : "TIDAK"),
                    (stFv1.Active && stFv2.Active) ? ConsoleColor.Green : ConsoleColor.Yellow);
            }
            else if (openWins.Count >= 1)
            {
                IntPtr fvH1 = openWins[0];
                string fvLbl1 = (windowFolderNames.Count > 0 && !string.IsNullOrEmpty(windowFolderNames[0])) ? windowFolderNames[0] : "My Computer";
                if (IsIconic(fvH1) || IsZoomed(fvH1)) ShowWindow(fvH1, 9);
                MoveWindow(fvH1, wa.Left, wa.Top, wa.Width, wa.Height, true);
                Thread.Sleep(500);
                int tabs1Before = CountOpenTabs(fvH1);
                if (windowsVms.Count >= 1 && tabs1Before >= 0 && tabs1Before < windowsVms[0].Count)
                {
                    int firstCount = (folders.Count > 0) ? folders[0].Vms.Count : windowsVms[0].Count;
                    Log("  [FIX-VIEW] Jendela 1 baru memiliki " + tabs1Before + " tab (< " + windowsVms[0].Count + " VM) -> membuka semua tab '" + fvLbl1 + "' (0 VM restart)...", ConsoleColor.Cyan);
                    if (SelectFolderTabOnly(fvH1, windowFolderNames.Count > 0 ? windowFolderNames[0] : "", tabDelayMs, false))
                    {
                        Thread.Sleep(tabDelayMs);
                        OpenAllTabsInActiveFolder(fvH1, windowFolderNames.Count > 0 ? windowFolderNames[0] : "", firstCount, tabDelayMs, openTabsSettleSec);
                    }
                    foreach (FolderGroup xfg in win1ExtraFolders)
                    {
                        Log("  [FIX-VIEW VMW10 1-WIN] Membuka tab folder tambahan '" + xfg.Name + "' (" + xfg.Vms.Count + " VM) di Jendela 1 yang sama...", ConsoleColor.Cyan);
                        if (SelectFolderTabOnly(fvH1, xfg.Name, tabDelayMs, false))
                        {
                            Thread.Sleep(tabDelayMs);
                            OpenAllTabsInActiveFolder(fvH1, xfg.Name, xfg.Vms.Count, tabDelayMs, openTabsSettleSec);
                            if (SelectFolderTabOnly(fvH1, xfg.Name, tabDelayMs, true))
                            {
                                SwitchFolderViewModeUniversal(fvH1, xfg.Name, "Small", 0.735, false);
                                Thread.Sleep(450);
                            }
                        }
                    }
                }
                FinishWindowToSmallThumbnailsAndResize(fvH1, fvLbl1, wa.Left, wa.Top, wa.Width, wa.Height, wa, tabDelayMs);
                Thread.Sleep(800);
                DismissAnyVmwarePopupIfPresent();
                MoveWindow(fvH1, wa.Left, wa.Top, wa.Width, wa.Height, true);
                var fvSt = DetectActiveFolderView(fvH1, fvLbl1);
                Log(string.Format("  [EVAL FIX-VIEW v8.9] Jendela 1 ['{0}']{1} : title='{2}' | folderActive={3} ({4}) | libOpen={5}",
                    fvLbl1, isVmw10 && win1ExtraFolders.Count > 0 ? " (VMware 10 Paksa 1 Jendela)" : "",
                    GetWindowTitle(fvH1), fvSt.Active ? "YA" : "TIDAK", fvSt.ActiveReason, IsLibrarySidebarVisible(fvH1) ? "YA" : "TIDAK"),
                    fvSt.Active ? ConsoleColor.Green : ConsoleColor.Yellow);
            }
            else
            {
                Log("  [WARN] Tidak ada jendela VMware yang terbuka.", ConsoleColor.Yellow);
            }
            Log("[SELESAI FIX-VIEW-ONLY v8.8]", ConsoleColor.Green);
            return;
        }

        if (dryRun)
        {
            Log("\n[DRY-RUN SELESAI] 0 VM dinyalakan.", ConsoleColor.Cyan);
            return;
        }
        if (allTargetVms.Count == 0 && !needDeferredAutoHeal) { Log("[ERROR] Tidak ada VM target di inventory.vmls!", ConsoleColor.Red); return; }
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
        int runningProcCount = Process.GetProcessesByName("vmware-vmx").Length;
        int actualRunningCount = Math.Max(runningNowSet.Count, runningProcCount);

        // PILIHAN A (WAJIB 0 VM): Tampilkan persis VM mana yang masih nyala -> tanyakan Hard Stop sampai 0 VM -> JANGAN diam-diam masuk Mode Recovery!
        if (actualRunningCount > 0)
        {
            Log("\n[PERHATIAN - WAJIB 0 VM] Masih ada " + actualRunningCount + " VM yang sedang menyala:", ConsoleColor.Yellow);
            if (runningNowSet.Count > 0)
            {
                foreach (string rp in runningNowSet)
                    Log("  - " + Path.GetFileNameWithoutExtension(rp) + " (" + rp + ")", ConsoleColor.Yellow);
            }
            else
            {
                Log("  - Terdeteksi " + runningProcCount + " proses vmware-vmx.exe aktif di background.", ConsoleColor.Yellow);
            }

            if (!noPrompt)
            {
                Console.WriteLine("");
                Console.ForegroundColor = ConsoleColor.Yellow;
                Console.Write("Matikan paksa semua " + actualRunningCount + " VM tersebut sampai 0 VM lalu jalankan OPEN VM v8.3 (" + allTargetVms.Count + " VM)? Ketik Y lalu Enter (selain Y = batal): ");
                Console.ResetColor();
                string ansKill = (Console.ReadLine() ?? "").Trim();
                if (!ansKill.Equals("Y", StringComparison.OrdinalIgnoreCase))
                {
                    Log("[DIBATALKAN USER] Tidak ada VM yang dimatikan atau dinyalakan.", ConsoleColor.Yellow);
                    return;
                }
            }

            if (!HardStopAllRunningVmsAndVerifyZero(vmrunExe, runningNowSet))
            {
                Log("[STOP AMAN] Belum terverifikasi 0 VM. Silakan cek Task Manager -> vmware-vmx.exe lalu ulangi.", ConsoleColor.Red);
                return;
            }

            // Refresh daftar target penuh karena sekarang 100% terverifikasi 0 VM!
            runningNowSet = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            w1ToStart = (windowsVms.Count >= 1) ? new List<VmItemInfo>(windowsVms[0]) : new List<VmItemInfo>();
            w2ToStart = (windowsVms.Count >= 2) ? new List<VmItemInfo>(windowsVms[1]) : new List<VmItemInfo>();
            totalToStart = w1ToStart.Count + w2ToStart.Count;
        }
        else if (!noPrompt)
        {
            Console.WriteLine("");
            Console.ForegroundColor = ConsoleColor.White;
            Console.Write("Status 0 VM OK! Siap menjalankan OPEN VM v8.3 untuk " + totalToStart + " VM (Pre-Open Tabs -> Small Thumb -> BG " + startMode + ")? Ketik Y lalu Enter: ");
            Console.ResetColor();
            string ans = (Console.ReadLine() ?? "").Trim();
            if (!ans.Equals("Y", StringComparison.OrdinalIgnoreCase))
            {
                Log("[DIBATALKAN USER] 0 VM dinyalakan.", ConsoleColor.Yellow);
                return;
            }
        }

        Log("\n[3/7] Pra-Start: cek VMAuthdService + bersihkan .lck yatim...", ConsoleColor.Cyan);
        CheckAndEnsureVmwareServices();
        List<VmItemInfo> allToStart = new List<VmItemInfo>();
        allToStart.AddRange(w1ToStart);
        allToStart.AddRange(w2ToStart);
        int cleanedLck = CleanupOrphanLocksStrict(allToStart, runningNowSet);
        if (cleanedLck > 0) Log("  [OK] Membersihkan " + cleanedLck + " file/folder .lck yatim.", ConsoleColor.Green);

        IntPtr h1 = IntPtr.Zero;
        IntPtr h2 = IntPtr.Zero;
        List<VmItemInfo> failedVms = new List<VmItemInfo>();

        CloseEmptyVmwareAndResetSession(wa, windowsVms.Count == 2, w1Width);

        // Jika tadi inventory.vmls terdeteksi rusak saat masih ada VM menyala -> sekarang 0 VM & 0 vmware.exe, pulihkan dari Golden & muat ulang struktur folder!
        if (AutoHealInventoryFromGolden("OPEN_VM_POST_CLOSE"))
        {
            LoadStrictInventory(foldersArg, maxFoldersArg, targetVmArg, out folders, out rootVms, out skipped, out warnings);
            need2Win = (!isVmw10 && folders.Count >= 2);
            windowsVms.Clear(); windowFolderNames.Clear(); win1ExtraFolders.Clear(); allTargetVms.Clear();
            if (folders.Count > 0)
            {
                if (need2Win)
                {
                    windowsVms.Add(folders[0].Vms); windowFolderNames.Add(folders[0].Name);
                    windowsVms.Add(folders[1].Vms); windowFolderNames.Add(folders[1].Name);
                    allTargetVms.AddRange(folders[0].Vms); allTargetVms.AddRange(folders[1].Vms);
                }
                else
                {
                    List<VmItemInfo> combined = new List<VmItemInfo>();
                    foreach (FolderGroup fg in folders) combined.AddRange(fg.Vms);
                    windowsVms.Add(combined); windowFolderNames.Add(folders[0].Name);
                    for (int fi = 1; fi < folders.Count; fi++) win1ExtraFolders.Add(folders[fi]);
                    allTargetVms.AddRange(combined);
                }
            }
            else if (rootVms.Count > 0)
            {
                windowsVms.Add(rootVms); windowFolderNames.Add(""); allTargetVms.AddRange(rootVms);
            }
            if (isScrape2Guard)
            {
                string healGuardSummary;
                ApplyScrape2SelectiveFilter(hostDir, onlyVmxListArg, preStopRunningSnapshot, windowsVms, windowFolderNames, allTargetVms, skipped, out healGuardSummary);
                Log("  [PC SCRAPE 2 GUARD POST-HEAL] " + healGuardSummary, ConsoleColor.Magenta);
            }
            if (allTargetVms.Count == 0) { Log("[ERROR] Tidak ada VM target setelah Auto-Heal inventory.vmls!", ConsoleColor.Red); return; }
            w1ToStart = (windowsVms.Count >= 1) ? new List<VmItemInfo>(windowsVms[0]) : new List<VmItemInfo>();
            w2ToStart = (windowsVms.Count >= 2) ? new List<VmItemInfo>(windowsVms[1]) : new List<VmItemInfo>();
            totalToStart = w1ToStart.Count + w2ToStart.Count;
            if (windowsVms.Count == 2)
            {
                double tot2 = Math.Max(1.0, windowsVms[0].Count + windowsVms[1].Count);
                leftRatio = Math.Max(0.50, Math.Min(0.70, windowsVms[0].Count / tot2));
                w1Width = (int)Math.Round(wa.Width * leftRatio);
                w2Width = wa.Width - w1Width;
                if (w2Width < 420 && wa.Width >= 900) { w2Width = 420; w1Width = wa.Width - w2Width; leftRatio = (double)w1Width / wa.Width; }
            }
            else { leftRatio = 1.0; w1Width = wa.Width; w2Width = 0; }
            CloseEmptyVmwareAndResetSession(wa, windowsVms.Count == 2, w1Width);
            Log(string.Format("  [INVENTORY AUTO-HEAL] Target dimuat ulang: {0} Jendela | Total {1} VM!", windowsVms.Count, allTargetVms.Count), ConsoleColor.Green);
        }

        // =========================================================================
        // STEP 1-3: JENDELA 1 -> BUKA FOLDER TERBANYAK -> OPEN ALL TABS (MASIH OFF)
        // =========================================================================
        string f1Label = string.IsNullOrEmpty(windowFolderNames[0]) ? "My Computer" : windowFolderNames[0];
        Log("\n[4/7] JENDELA 1: Buka VMware -> Folder '" + f1Label + "' (" + windowsVms[0].Count + " VM terbanyak) -> Open ALL Tabs (masih OFF)...", ConsoleColor.Cyan);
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
        if (h1 == IntPtr.Zero)
        {
            Log("  [ERROR] Jendela 1 VMware tidak muncul dalam 15 detik!", ConsoleColor.Red);
            return;
        }
        if (IsIconic(h1) || IsZoomed(h1)) ShowWindow(h1, 9);
        int w1WorkW = Math.Min(wa.Width, Math.Max(w1Width, 840));
        MoveWindow(h1, wa.Left, wa.Top, w1WorkW, wa.Height, true);
        Thread.Sleep(3000);

        bool w1Selected = SelectFolderTabOnly(h1, windowFolderNames[0], tabDelayMs, false);
        // EMPTY-TREE AUTO-RETRY v9.2: jika VMware 12 cold-load gagal memunculkan folder di Tree (visibleTree=['Shared VMs']), tutup bersih, heal inventory, dan relaunch 1x!
        if (!w1Selected && Process.GetProcessesByName("vmware-vmx").Length == 0)
        {
            Log("  [RETRY-GUI v9.2] Folder 1 '" + f1Label + "' belum muncul di Tree -> tutup vmware.exe bersih, cek Golden Inventory, lalu relaunch 1x (settle 4s)...", ConsoleColor.Yellow);
            CloseEmptyVmwareAndResetSession(wa, windowsVms.Count == 2, w1Width);
            AutoHealInventoryFromGolden("EMPTY_TREE_RETRY_W1");
            Thread.Sleep(1500);
            h1 = IntPtr.Zero;
            try { Process.Start(new ProcessStartInfo(vmwExe) { UseShellExecute = true }); } catch { }
            for (int w = 0; w < 30; w++)
            {
                Thread.Sleep(500);
                List<IntPtr> fw = FindVmwareWindows();
                if (fw.Count > 0) { h1 = fw[0]; break; }
            }
            if (h1 != IntPtr.Zero)
            {
                if (IsIconic(h1) || IsZoomed(h1)) ShowWindow(h1, 9);
                MoveWindow(h1, wa.Left, wa.Top, w1WorkW, wa.Height, true);
                Thread.Sleep(4000);
                w1Selected = SelectFolderTabOnly(h1, windowFolderNames[0], tabDelayMs, false);
            }
        }

        if (w1Selected)
        {
            Thread.Sleep(tabDelayMs);
            int firstFolderCnt = (folders.Count > 0) ? folders[0].Vms.Count : windowsVms[0].Count;
            OpenAllTabsInActiveFolder(h1, windowFolderNames[0], firstFolderCnt, tabDelayMs, openTabsSettleSec);
        }
        else
        {
            Log("  [WARN] Gagal memilih Folder 1 '" + f1Label + "' -> lanjutkan tahap berikutnya...", ConsoleColor.Yellow);
        }

        // VMware 10 paksa 1 jendela: jika terdeteksi >=2 folder, buka semua tab folder tambahan di JENDELA 1 yang sama!
        foreach (FolderGroup xfg in win1ExtraFolders)
        {
            Log("  [VMW10 1-JENDELA] Membuka tab folder tambahan '" + xfg.Name + "' (" + xfg.Vms.Count + " VM) di Jendela 1 yang sama...", ConsoleColor.Cyan);
            if (SelectFolderTabOnly(h1, xfg.Name, tabDelayMs, false))
            {
                Thread.Sleep(tabDelayMs);
                OpenAllTabsInActiveFolder(h1, xfg.Name, xfg.Vms.Count, tabDelayMs, openTabsSettleSec);
                if (SelectFolderTabOnly(h1, xfg.Name, tabDelayMs, true))
                {
                    SwitchFolderViewModeUniversal(h1, xfg.Name, "Small", 0.735, false);
                    Thread.Sleep(450);
                }
            }
            else
            {
                Log("  [WARN] Gagal memilih folder tambahan '" + xfg.Name + "' di Jendela 1.", ConsoleColor.Yellow);
            }
        }

        // =========================================================================
        // STEP 4-6: JENDELA 2 (-n) -> BUKA FOLDER SEDIKIT -> OPEN ALL TABS (OFF)
        // =========================================================================
        if (windowsVms.Count == 2)
        {
            string f2Label = string.IsNullOrEmpty(windowFolderNames[1]) ? "My Computer" : windowFolderNames[1];
            Log("\n[5/7] JENDELA 2: Buka VMware baru (-n) -> Folder '" + f2Label + "' (" + windowsVms[1].Count + " VM sedikit) -> Open ALL Tabs (masih OFF)...", ConsoleColor.Cyan);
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
                int w2WorkW = Math.Min(wa.Width, Math.Max(w2Width, 800));
                int w2WorkX = Math.Max(wa.Left, wa.Right - w2WorkW);
                MoveWindow(h2, w2WorkX, wa.Top, w2WorkW, wa.Height, true);
                Thread.Sleep(3000);

                if (SelectFolderTabOnly(h2, windowFolderNames[1], tabDelayMs, false))
                {
                    Thread.Sleep(tabDelayMs);
                    OpenAllTabsInActiveFolder(h2, windowFolderNames[1], windowsVms[1].Count, tabDelayMs, openTabsSettleSec);
                }
                else
                {
                    Log("  [WARN] Gagal memilih Folder 2 '" + f2Label + "'.", ConsoleColor.Yellow);
                }
            }
            else
            {
                Log("  [WARN] Jendela 2 VMware tidak muncul dalam 15 detik.", ConsoleColor.Yellow);
            }
        }
        else
        {
            Log("\n[5/7] Mode 1 Jendela" + (isVmw10 && win1ExtraFolders.Count > 0 ? " (VMware 10 dipaksa 1 jendela meski " + folders.Count + " folder)" : "") + " -> skip Jendela 2.", ConsoleColor.DarkGray);
        }

        // =========================================================================
        // STEP 7: FINISHING GUI SEBELUM START (0 VM NYALA -> SUPER CEPAT & 0% BUG!)
        // =========================================================================
        Log("\n[6/7] FINISHING GUI (0 VM nyala!): Balik Tab Folder -> Tutup Library -> Small Thumbnails -> Resize Edge-to-Edge...", ConsoleColor.Cyan);
        DismissAnyVmwarePopupIfPresent();

        if (h1 != IntPtr.Zero)
            FinishWindowToSmallThumbnailsAndResize(h1, windowFolderNames[0], wa.Left, wa.Top, w1Width, wa.Height, wa, tabDelayMs);

        if (h2 != IntPtr.Zero && windowsVms.Count >= 2)
            FinishWindowToSmallThumbnailsAndResize(h2, windowFolderNames[1], wa.Left + w1Width, wa.Top, w2Width, wa.Height, wa, tabDelayMs);

        // Re-snap final agar 0px celah wallpaper & posisi 100% terkunci sebelum VM mulai boot!
        Thread.Sleep(1000);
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
        Thread.Sleep(1000);

        // =========================================================================
        // EVALUASI OTOMATIS GUI SEBELUM START VM (SELF-CHECK + HARD GUARD v8.6!)
        // =========================================================================
        Log("\n[EVALUASI OTOMATIS GUI v8.6]:", ConsoleColor.Cyan);
        bool win1GuiOk = false;
        bool win2GuiOk = (windowsVms.Count < 2);
        if (h1 != IntPtr.Zero)
        {
            string evalLabel1 = string.IsNullOrEmpty(windowFolderNames[0]) ? "My Computer" : windowFolderNames[0];
            RECT r1; GetWindowRect(h1, out r1);
            var st1 = DetectActiveFolderView(h1, evalLabel1);
            var tabs1 = FindVmwareTabs(h1);
            win1GuiOk = st1.Active;
            Log(string.Format("  - Jendela 1 ['{0}'] : rect=({1},{2},{3}x{4}) | title='{5}' | tabBarVisible={6} | folderActive={7} ({8}) | libOpen={9}",
                evalLabel1, r1.Left, r1.Top, r1.Right - r1.Left, r1.Bottom - r1.Top,
                GetWindowTitle(h1), tabs1.Count, st1.Active ? "YA" : "TIDAK", st1.ActiveReason, IsLibrarySidebarVisible(h1) ? "YA" : "TIDAK"),
                st1.Active ? ConsoleColor.Green : ConsoleColor.Yellow);
        }
        if (h2 != IntPtr.Zero && windowsVms.Count >= 2)
        {
            string evalLabel2 = string.IsNullOrEmpty(windowFolderNames[1]) ? "My Computer" : windowFolderNames[1];
            RECT r2; GetWindowRect(h2, out r2);
            var st2 = DetectActiveFolderView(h2, evalLabel2);
            var tabs2 = FindVmwareTabs(h2);
            win2GuiOk = st2.Active;
            Log(string.Format("  - Jendela 2 ['{0}'] : rect=({1},{2},{3}x{4}) | title='{5}' | tabBarVisible={6} | folderActive={7} ({8}) | libOpen={9}",
                evalLabel2, r2.Left, r2.Top, r2.Right - r2.Left, r2.Bottom - r2.Top,
                GetWindowTitle(h2), tabs2.Count, st2.Active ? "YA" : "TIDAK", st2.ActiveReason, IsLibrarySidebarVisible(h2) ? "YA" : "TIDAK"),
                st2.Active ? ConsoleColor.Green : ConsoleColor.Yellow);
        }

        if (skipStartVm)
        {
            Log("\n[SKIP-START-VM SELESAI v8.6] Tahap 1-7 GUI + Pre-Open Tabs selesai diuji (0 VM dinyalakan).", ConsoleColor.Green);
            return;
        }

        // HARD GUARD v8.6: Jangan pernah menyalakan 36 VM headless jika tab folder gagal terbuka!
        if (!win1GuiOk || !win2GuiOk)
        {
            Log("\n[STOP AMAN - GUI BELUM TERKUNCI v8.6] Tab folder belum aktif pada Jendela " +
                (!win1GuiOk ? "1" : "") + (!win1GuiOk && !win2GuiOk ? " & " : "") + (!win2GuiOk ? "2" : "") +
                " -> 0 VM dinyalakan agar tidak jalan headless tanpa Small Thumbnails! Cek log di atas.", ConsoleColor.Red);
            return;
        }

        // =========================================================================
        // STEP 8-9: NYALAKAN SEMUA VM LEWAT BACKGROUND (TANPA SENTUH GUI LAGI!)
        // =========================================================================
        Log("\n[7/7] [GUI LOCKED!] Kedua jendela sudah rapi Small Thumbnails -> mulai menyalakan " + totalToStart + " VM di background (" + startMode + ", 0% sentuh GUI lagi)...", ConsoleColor.Green);
        StartVmListStaggered(vmrunExe, w1ToStart, startMode, delaySec, roomDelaySec, 0, totalToStart, failedVms);
        if (windowsVms.Count == 2 && w2ToStart.Count > 0)
        {
            Log("  --- Pindah menyalakan VM Jendela 2 (Folder '" + windowFolderNames[1] + "') lewat background (" + startMode + ") ---", ConsoleColor.Cyan);
            StartVmListStaggered(vmrunExe, w2ToStart, startMode, delaySec, roomDelaySec, w1ToStart.Count, totalToStart, failedVms);
        }

        string popEnd = DismissAnyVmwarePopupIfPresent();
        if (!string.IsNullOrEmpty(popEnd)) Log("  [POPUP AKHIR AUTO-DISMISSED]: " + popEnd, ConsoleColor.Yellow);

        HashSet<string> finalSet = GetRunningVmxPaths();
        if (isScrape2Guard && finalSet.Count >= 1 && finalSet.Count <= SCRAPE2_MAX_ACTIVE_VMS)
        {
            SaveScrape2ActiveVmxList(hostDir, finalSet, "OPEN_VM_POSTSTART");
        }
        int finalTargetOn = 0;
        foreach (VmItemInfo v in allTargetVms) if (finalSet.Contains(v.VmxPath)) finalTargetOn++;

        Log("\n============================================================================", ConsoleColor.Cyan);
        Log(string.Format("[SELESAI v8.7] VM target menyala: {0}/{1} VM | Gagal: {2} VM",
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

# Anti TYPE_ALREADY_EXISTS (v9.3): gunakan nama class unik berbasis SHA256 isi $csCode
# sehingga aman dijalankan berulang kali maupun setelah update skrip di jendela PowerShell yang sama.
$csSha = [System.Security.Cryptography.SHA256]::Create()
try {
    $csTag = ([BitConverter]::ToString($csSha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($csCode))) -replace '-', '').Substring(0, 10)
} finally {
    $csSha.Dispose()
}
$openerTypeName = "VmHybridOpenerV8_$csTag"
if (-not ($openerTypeName -as [type])) {
    $csCodeVersioned = $csCode.Replace("public static class VmHybridOpenerV8", "public static class $openerTypeName")
    Add-Type -TypeDefinition $csCodeVersioned -ReferencedAssemblies @("System.Drawing", "System.Windows.Forms", "System.Web.Extensions", "System.ServiceProcess", "System.Management", "WindowsBase", $uiaClient, $uiaTypes)
}
([type]$openerTypeName)::RunTest([bool]$DryRun, [bool]$FixViewOnly, [bool]$SkipStartVm, $Folders, $MaxFolders, $TargetVm, $DelaySec, $RoomDelaySec, $TabDelayMs, $OpenTabsSettleSec, $StartMode, [bool]$NoPrompt, $OnlyVmxList, [bool]$SimulateZeroRunning)
