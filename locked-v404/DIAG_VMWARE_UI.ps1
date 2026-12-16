param(
    [switch]$ProbeMenu
)

$ErrorActionPreference = "Stop"
$wpfDir = "C:\Windows\Microsoft.NET\Framework64\v4.0.30319\WPF"
if (-not (Test-Path "$wpfDir\UIAutomationClient.dll")) {
    $wpfDir = "C:\Windows\Microsoft.NET\Framework\v4.0.30319\WPF"
}
$uiaClient = Join-Path $wpfDir "UIAutomationClient.dll"
$uiaTypes  = Join-Path $wpfDir "UIAutomationTypes.dll"

$cs = @'
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Forms;

public static class VmwUiXray
{
    [DllImport("user32.dll")] private static extern bool SetProcessDPIAware();
    [DllImport("user32.dll")] private static extern bool GetWindowRect(IntPtr hWnd, out RECT lpRect);
    [DllImport("user32.dll")] private static extern bool IsWindowVisible(IntPtr hWnd);
    [DllImport("user32.dll")] private static extern bool SetForegroundWindow(IntPtr hWnd);
    [DllImport("user32.dll")] private static extern bool BringWindowToTop(IntPtr hWnd);
    private delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lParam);
    [DllImport("user32.dll")] private static extern bool EnumWindows(EnumWindowsProc lpEnumFunc, IntPtr lParam);
    [DllImport("user32.dll")] private static extern bool EnumChildWindows(IntPtr hWndParent, EnumWindowsProc lpEnumFunc, IntPtr lParam);
    [DllImport("user32.dll")] private static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint lpdwProcessId);
    [DllImport("user32.dll", CharSet = CharSet.Auto)] private static extern int GetWindowText(IntPtr hWnd, StringBuilder lpString, int nMaxCount);
    [DllImport("user32.dll", CharSet = CharSet.Auto)] private static extern int GetClassName(IntPtr hWnd, StringBuilder lpClassName, int nMaxCount);
    [DllImport("user32.dll")] private static extern bool SetCursorPos(int X, int Y);
    [DllImport("user32.dll")] private static extern void mouse_event(uint dwFlags, uint dx, uint dy, uint dwData, UIntPtr dwExtraInfo);
    [DllImport("user32.dll", CharSet = CharSet.Auto)] private static extern IntPtr SendMessage(IntPtr hWnd, uint Msg, IntPtr wParam, IntPtr lParam);
    [DllImport("user32.dll")] private static extern int GetMenuItemCount(IntPtr hMenu);
    [DllImport("user32.dll", CharSet = CharSet.Auto)] private static extern int GetMenuString(IntPtr hMenu, uint uIDItem, StringBuilder lpString, int nMaxCount, uint uFlag);
    [DllImport("user32.dll")] private static extern bool GetMenuItemRect(IntPtr hWnd, IntPtr hMenu, uint uItem, out RECT lprcItem);
    [DllImport("user32.dll")] private static extern uint GetMenuState(IntPtr hMenu, uint uId, uint uFlags);

    [StructLayout(LayoutKind.Sequential)] private struct RECT { public int Left; public int Top; public int Right; public int Bottom; }

    private static string Cls(IntPtr h) { StringBuilder sb = new StringBuilder(128); GetClassName(h, sb, 128); return sb.ToString(); }
    private static string Txt(IntPtr h) { StringBuilder sb = new StringBuilder(256); GetWindowText(h, sb, 256); return sb.ToString().Trim(); }

    private static void Click(int x, int y)
    {
        SetCursorPos(x, y); Thread.Sleep(90);
        mouse_event(0x0002, 0, 0, 0, UIntPtr.Zero); Thread.Sleep(70);
        mouse_event(0x0004, 0, 0, 0, UIntPtr.Zero);
    }

    private static void RClick(int x, int y)
    {
        SetCursorPos(x, y); Thread.Sleep(90);
        mouse_event(0x0008, 0, 0, 0, UIntPtr.Zero); Thread.Sleep(70);
        mouse_event(0x0010, 0, 0, 0, UIntPtr.Zero);
    }

    private static HashSet<IntPtr> SnapVis()
    {
        HashSet<IntPtr> s = new HashSet<IntPtr>();
        EnumWindows(delegate(IntPtr h, IntPtr l) { if (IsWindowVisible(h)) s.Add(h); return true; }, IntPtr.Zero);
        return s;
    }

    private static void DumpMenuPopup(HashSet<IntPtr> before, string label)
    {
        Console.WriteLine("  --- MENU PROBE: " + label + " ---");
        EnumWindows(delegate(IntPtr h, IntPtr l)
        {
            if (!IsWindowVisible(h)) return true;
            string c = Cls(h);
            bool isNew = !before.Contains(h);
            if (!isNew && c != "#32768") return true;
            RECT r; GetWindowRect(h, out r);
            int w = r.Right - r.Left, hh = r.Bottom - r.Top;
            if (w < 40 || hh < 20 || w > 600 || hh > 700) return true;
            Console.WriteLine(string.Format("  POPUP hwnd=0x{0:X} cls='{1}' rect=({2},{3},{4},{5}) {6}x{7}",
                h.ToInt64(), c, r.Left, r.Top, r.Right, r.Bottom, w, hh));
            IntPtr hMenu = SendMessage(h, 0x01E1, IntPtr.Zero, IntPtr.Zero); // MN_GETHMENU
            if (hMenu != IntPtr.Zero)
            {
                int cnt = GetMenuItemCount(hMenu);
                Console.WriteLine("    HMENU items=" + cnt);
                for (uint i = 0; i < cnt; i++)
                {
                    StringBuilder sb = new StringBuilder(256);
                    GetMenuString(hMenu, i, sb, 256, 0x0400); // MF_BYPOSITION
                    uint st = GetMenuState(hMenu, i, 0x0400);
                    RECT mr; GetMenuItemRect(IntPtr.Zero, hMenu, i, out mr);
                    bool disabled = (st & 0x0003) != 0;
                    bool sep = (st & 0x0800) != 0;
                    bool sub = (st & 0x0010) != 0;
                    Console.WriteLine(string.Format("    [{0}] text='{1}' rect=({2},{3},{4},{5}) flags={6}{7}{8}",
                        i, sb.ToString(), mr.Left, mr.Top, mr.Right, mr.Bottom,
                        sep ? "SEP " : "", disabled ? "DISABLED " : "EN ", sub ? "SUBMENU" : ""));
                }
            }
            else
            {
                Console.WriteLine("    HMENU=0 -> checking UIA inside popup...");
                try
                {
                    AutomationElement pe = AutomationElement.FromHandle(h);
                    if (pe != null)
                    {
                        AutomationElementCollection all = pe.FindAll(TreeScope.Descendants, Condition.TrueCondition);
                        Console.WriteLine("    UIA descendants=" + all.Count);
                        int shown = 0;
                        foreach (AutomationElement e in all)
                        {
                            if (shown++ >= 20) break;
                            Rect er = e.Current.BoundingRectangle;
                            Console.WriteLine(string.Format("      [{0}] type={1} cls='{2}' name='{3}' rect=({4},{5},{6},{7})",
                                shown, e.Current.ControlType.ProgrammaticName, e.Current.ClassName, e.Current.Name,
                                (int)er.Left, (int)er.Top, (int)er.Right, (int)er.Bottom));
                        }
                    }
                }
                catch (Exception ex) { Console.WriteLine("    UIA err: " + ex.Message); }
            }
            return true;
        }, IntPtr.Zero);
    }

    public static void Run(bool probeMenu)
    {
        try { SetProcessDPIAware(); } catch { }
        var wa = Screen.PrimaryScreen.WorkingArea;
        Console.WriteLine(string.Format("SCREEN WorkingArea=({0},{1},{2}x{3}) Bounds={4}x{5}",
            wa.Left, wa.Top, wa.Width, wa.Height, Screen.PrimaryScreen.Bounds.Width, Screen.PrimaryScreen.Bounds.Height));

        HashSet<uint> pids = new HashSet<uint>();
        foreach (Process p in Process.GetProcessesByName("vmware"))
        {
            Console.WriteLine("VMWARE_PROC PID=" + p.Id + " MainTitle='" + p.MainWindowTitle + "'");
            pids.Add((uint)p.Id);
            p.Dispose();
        }

        List<IntPtr> wins = new List<IntPtr>();
        EnumWindows(delegate(IntPtr h, IntPtr l)
        {
            if (!IsWindowVisible(h)) return true;
            uint pid; GetWindowThreadProcessId(h, out pid);
            if (!pids.Contains(pid)) return true;
            RECT r; GetWindowRect(h, out r);
            if ((r.Right - r.Left) >= 250 && (r.Bottom - r.Top) >= 200)
            {
                wins.Add(h);
            }
            return true;
        }, IntPtr.Zero);

        wins.Sort(delegate(IntPtr a, IntPtr b) { RECT ra, rb; GetWindowRect(a, out ra); GetWindowRect(b, out rb); return ra.Left.CompareTo(rb.Left); });
        Console.WriteLine("VMWARE_WINDOWS_COUNT=" + wins.Count);

        for (int wi = 0; wi < wins.Count; wi++)
        {
            IntPtr h = wins[wi];
            RECT fr; GetWindowRect(h, out fr);
            uint pid; GetWindowThreadProcessId(h, out pid);
            Console.WriteLine(string.Format("\n=== WINDOW #{0} hwnd=0x{1:X} PID={2} cls='{3}' title='{4}' rect=({5},{6},{7},{8}) {9}x{10} ===",
                wi + 1, h.ToInt64(), pid, Cls(h), Txt(h), fr.Left, fr.Top, fr.Right, fr.Bottom, fr.Right - fr.Left, fr.Bottom - fr.Top));

            Console.WriteLine("  [Win32 Visible Children > 30x12]:");
            int cShown = 0;
            EnumChildWindows(h, delegate(IntPtr ch, IntPtr lp)
            {
                if (!IsWindowVisible(ch)) return true;
                RECT cr; GetWindowRect(ch, out cr);
                int w = cr.Right - cr.Left, hh = cr.Bottom - cr.Top;
                if (w < 30 || hh < 12) return true;
                if (cShown < 35)
                {
                    Console.WriteLine(string.Format("    ch=0x{0:X} cls='{1}' txt='{2}' rect=({3},{4},{5},{6}) {7}x{8}",
                        ch.ToInt64(), Cls(ch), Txt(ch), cr.Left, cr.Top, cr.Right, cr.Bottom, w, hh));
                }
                cShown++;
                return true;
            }, IntPtr.Zero);
            Console.WriteLine("  (total visible children >30x12: " + cShown + ")");

            try
            {
                AutomationElement win = AutomationElement.FromHandle(h);
                if (win == null) { Console.WriteLine("  [UIA] win=NULL"); continue; }

                // TabItems
                var tabs = win.FindAll(TreeScope.Descendants, new PropertyCondition(AutomationElement.ControlTypeProperty, ControlType.TabItem));
                Console.WriteLine("  [UIA TabItems]=" + tabs.Count);
                for (int i = 0; i < Math.Min(10, tabs.Count); i++)
                {
                    var t = tabs[i]; Rect tr = t.Current.BoundingRectangle;
                    string sel = "?"; object so;
                    if (t.TryGetCurrentPattern(SelectionItemPattern.Pattern, out so))
                        try { sel = ((SelectionItemPattern)so).Current.IsSelected.ToString(); } catch { }
                    Console.WriteLine(string.Format("    Tab[{0}] name='{1}' sel={2} rect=({3},{4},{5},{6})",
                        i, t.Current.Name, sel, (int)tr.Left, (int)tr.Top, (int)tr.Right, (int)tr.Bottom));
                }

                // Lists / DataGrids / Tables / Trees
                var lc = new OrCondition(
                    new PropertyCondition(AutomationElement.ControlTypeProperty, ControlType.List),
                    new PropertyCondition(AutomationElement.ControlTypeProperty, ControlType.DataGrid),
                    new PropertyCondition(AutomationElement.ControlTypeProperty, ControlType.Table),
                    new PropertyCondition(AutomationElement.ControlTypeProperty, ControlType.Tree));
                var lls = win.FindAll(TreeScope.Descendants, lc);
                Console.WriteLine("  [UIA List/Grid/Table/Tree]=" + lls.Count);
                for (int i = 0; i < Math.Min(12, lls.Count); i++)
                {
                    var e = lls[i]; Rect er = e.Current.BoundingRectangle;
                    Console.WriteLine(string.Format("    [{0}] type={1} cls='{2}' name='{3}' rect=({4},{5},{6},{7})",
                        i, e.Current.ControlType.ProgrammaticName, e.Current.ClassName, e.Current.Name,
                        (int)er.Left, (int)er.Top, (int)er.Right, (int)er.Bottom));
                }

                // ListItems / DataItems
                var ic = new OrCondition(
                    new PropertyCondition(AutomationElement.ControlTypeProperty, ControlType.ListItem),
                    new PropertyCondition(AutomationElement.ControlTypeProperty, ControlType.DataItem));
                var its = win.FindAll(TreeScope.Descendants, ic);
                Console.WriteLine("  [UIA ListItem/DataItem]=" + its.Count);
                for (int i = 0; i < Math.Min(6, its.Count); i++)
                {
                    var e = its[i]; Rect er = e.Current.BoundingRectangle;
                    Console.WriteLine(string.Format("    Item[{0}] type={1} name='{2}' rect=({3},{4},{5},{6})",
                        i, e.Current.ControlType.ProgrammaticName, e.Current.Name,
                        (int)er.Left, (int)er.Top, (int)er.Right, (int)er.Bottom));
                }

                // Headers
                var hc = new OrCondition(
                    new PropertyCondition(AutomationElement.ControlTypeProperty, ControlType.Header),
                    new PropertyCondition(AutomationElement.ControlTypeProperty, ControlType.HeaderItem));
                var hds = win.FindAll(TreeScope.Descendants, hc);
                Console.WriteLine("  [UIA Header/HeaderItem]=" + hds.Count);
                for (int i = 0; i < Math.Min(6, hds.Count); i++)
                {
                    var e = hds[i]; Rect er = e.Current.BoundingRectangle;
                    Console.WriteLine(string.Format("    Hdr[{0}] name='{1}' rect=({2},{3},{4},{5})",
                        i, e.Current.Name, (int)er.Left, (int)er.Top, (int)er.Right, (int)er.Bottom));
                }

                // Buttons in top 180px
                var btns = win.FindAll(TreeScope.Descendants, new OrCondition(
                    new PropertyCondition(AutomationElement.ControlTypeProperty, ControlType.Button),
                    new PropertyCondition(AutomationElement.ControlTypeProperty, ControlType.SplitButton)));
                Console.WriteLine("  [UIA Buttons top 180px] (total=" + btns.Count + "):");
                foreach (AutomationElement b in btns)
                {
                    Rect br = b.Current.BoundingRectangle;
                    if (!br.IsEmpty && br.Top >= fr.Top && br.Top <= fr.Top + 180)
                    {
                        Console.WriteLine(string.Format("    Btn name='{0}' cls='{1}' rect=({2},{3},{4},{5})",
                            b.Current.Name, b.Current.ClassName, (int)br.Left, (int)br.Top, (int)br.Right, (int)br.Bottom));
                    }
                }
            }
            catch (Exception ex) { Console.WriteLine("  [UIA ERR]: " + ex.Message); }
        }

        // Optional read-only right-click probe on Window #2 (Details view) -> inspect #32768 menu -> immediately press ESC!
        if (probeMenu && wins.Count >= 2)
        {
            IntPtr h2 = wins[1];
            RECT r2; GetWindowRect(h2, out r2);
            BringWindowToTop(h2); SetForegroundWindow(h2); Thread.Sleep(350);

            int px = r2.Left + 85;
            int py = r2.Top + 176;
            Console.WriteLine(string.Format("\n=== READ-ONLY CONTEXT MENU PROBE on Window #2 at ({0},{1}) ===", px, py));

            // 1) Single-item Right-Click
            Click(px, py); Thread.Sleep(350);
            var b1 = SnapVis();
            RClick(px, py); Thread.Sleep(700);
            DumpMenuPopup(b1, "SINGLE-SELECT RIGHT-CLICK");
            SendKeys.SendWait("{ESC}"); Thread.Sleep(400);

            // 2) Ctrl+A then Right-Click
            Click(px, py); Thread.Sleep(350);
            SendKeys.SendWait("^a"); Thread.Sleep(800);
            var b2 = SnapVis();
            RClick(px, py); Thread.Sleep(700);
            DumpMenuPopup(b2, "CTRL+A MULTI-SELECT RIGHT-CLICK");
            SendKeys.SendWait("{ESC}"); Thread.Sleep(300);
        }
    }
}
'@

Add-Type -TypeDefinition $cs -ReferencedAssemblies @("System.Drawing", "System.Windows.Forms", "WindowsBase", $uiaClient, $uiaTypes)
[VmwUiXray]::Run([bool]$ProbeMenu)
