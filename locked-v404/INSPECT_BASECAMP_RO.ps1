param(
  [string]$FolderPath = "C:\Users\Administrator\Downloads\PB"
)

$ErrorActionPreference = "Continue"
Write-Output "=== INSPECT_BASECAMP_RO (100% READ-ONLY) ==="
Write-Output "Host: $env:COMPUTERNAME | User: $env:USERNAME | Time: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')"

# 1. Folder listing
Write-Output "`n--- 1. FOLDER CONTENTS: $FolderPath ---"
if (Test-Path -LiteralPath $FolderPath) {
  Get-ChildItem -LiteralPath $FolderPath -Recurse -ErrorAction SilentlyContinue | ForEach-Object {
    $rel = $_.FullName.Substring($FolderPath.Length).TrimStart('\')
    if ($_.PSIsContainer) {
      Write-Output "  [DIR]  $rel"
    } else {
      $sha = ""
      if ($_.Extension -in @('.exe','.dll')) {
        try { $sha = " | SHA256=$((Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash.Substring(0,16))" } catch {}
      }
      Write-Output "  [FILE] $rel | $($_.Length) bytes | $($_.LastWriteTime.ToString('yyyy-MM-dd HH:mm:ss'))$sha"
    }
  }
} else {
  Write-Output "  NOT FOUND: $FolderPath"
}

# 2. Read small text/config/log files inside FolderPath (mask any password lines)
Write-Output "`n--- 2. TEXT/CONFIG/LOG FILES IN FOLDER ---"
if (Test-Path -LiteralPath $FolderPath) {
  Get-ChildItem -LiteralPath $FolderPath -Recurse -File -ErrorAction SilentlyContinue | Where-Object {
    $_.Extension -in @('.ini','.cfg','.conf','.txt','.log','.xml','.json','.bat','.cmd','.ps1','.reg') -and $_.Length -lt 65536
  } | ForEach-Object {
    Write-Output "  >> FILE: $($_.FullName) ($($_.Length) bytes)"
    try {
      $lines = Get-Content -LiteralPath $_.FullName -TotalCount 60 -ErrorAction SilentlyContinue
      foreach ($ln in $lines) {
        if ($ln -match '(?i)(pass|pwd|secret|token)\s*[=:]') {
          Write-Output "     [MASKED CREDENTIAL LINE]"
        } else {
          Write-Output "     $ln"
        }
      }
    } catch { Write-Output "     (read error: $_)" }
  }
}

# 3. Running processes matching PCCafe / Basecamp / Warnet / folder path
Write-Output "`n--- 3. RUNNING BASECAMP / PCCAFE PROCESSES ---"
$procs = Get-CimInstance Win32_Process -ErrorAction SilentlyContinue | Where-Object {
  ($_.Name -match '(?i)pccafe|basecamp|warnet|pbbenefit') -or
  ($_.ExecutablePath -and $_.ExecutablePath -like "$FolderPath*")
}
$targetPids = @()
if ($procs) {
  foreach ($p in $procs) {
    $targetPids += [int]$p.ProcessId
    $gp = Get-Process -Id $p.ProcessId -ErrorAction SilentlyContinue
    $title = if ($gp) { $gp.MainWindowTitle } else { "" }
    $hwnd = if ($gp) { $gp.MainWindowHandle } else { 0 }
    $memMb = if ($gp) { [math]::Round($gp.WorkingSet64 / 1MB, 1) } else { 0 }
    Write-Output "  PID=$($p.ProcessId) | Name=$($p.Name) | Session=$($p.SessionId) | Mem=${memMb}MB | Start=$($p.CreationDate)"
    Write-Output "    Exe=$($p.ExecutablePath)"
    Write-Output "    Cmd=$($p.CommandLine)"
    Write-Output "    Title='$title' | HWND=$hwnd"
  }
} else {
  Write-Output "  (No matching processes found)"
}

# 4. Active network connections of PCCafe process(es)
Write-Output "`n--- 4. NETWORK CONNECTIONS OF PCCAFE PID(s) ---"
if ($targetPids.Count -gt 0) {
  try {
    $conns = Get-NetTCPConnection -ErrorAction SilentlyContinue | Where-Object { $targetPids -contains $_.OwningProcess }
    if ($conns) {
      foreach ($c in $conns) {
        Write-Output "  PID=$($c.OwningProcess) | $($c.LocalAddress):$($c.LocalPort) -> $($c.RemoteAddress):$($c.RemotePort) | State=$($c.State)"
      }
    } else {
      Write-Output "  (No active TCP connections at this instant)"
    }
  } catch { Write-Output "  (Get-NetTCPConnection err: $_)" }
}

# 5. Inspect Win32 Child Windows & UIA Elements of PCCafeHost window (READ-ONLY)
Write-Output "`n--- 5. WINDOW & UI CONTROLS INSPECTION (READ-ONLY) ---"
Add-Type -TypeDefinition @"
using System;
using System.Text;
using System.Collections.Generic;
using System.Runtime.InteropServices;

public class WinInspect {
    public delegate bool EnumProc(IntPtr hWnd, IntPtr lParam);
    [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc lpEnumFunc, IntPtr lParam);
    [DllImport("user32.dll")] public static extern bool EnumChildWindows(IntPtr hWndParent, EnumProc lpEnumFunc, IntPtr lParam);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetWindowText(IntPtr hWnd, StringBuilder lpString, int nMaxCount);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetClassName(IntPtr hWnd, StringBuilder lpClassName, int nMaxCount);
    [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint lpdwProcessId);
    [DllImport("user32.dll")] public static extern int GetDlgCtrlID(IntPtr hwndCtl);
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr hWnd);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr SendMessage(IntPtr hWnd, uint Msg, IntPtr wParam, StringBuilder lParam);

    public static List<string> DumpProcessWindows(int targetPid) {
        var res = new List<string>();
        EnumWindows((h, l) => {
            uint pid;
            GetWindowThreadProcessId(h, out pid);
            if ((int)pid == targetPid) {
                var sbT = new StringBuilder(512); GetWindowText(h, sbT, 512);
                var sbC = new StringBuilder(256); GetClassName(h, sbC, 256);
                bool vis = IsWindowVisible(h);
                if (vis || sbT.Length > 0) {
                    res.Add(string.Format("TOP HWND=0x{0:X} Vis={1} Class='{2}' Title='{3}'", h.ToInt64(), vis, sbC.ToString(), sbT.ToString()));
                    EnumChildWindows(h, (ch, cl) => {
                        var csbT = new StringBuilder(512); GetWindowText(ch, csbT, 512);
                        if (csbT.Length == 0) { SendMessage(ch, 0x000D, (IntPtr)512, csbT); } // WM_GETTEXT
                        var csbC = new StringBuilder(256); GetClassName(ch, csbC, 256);
                        int cid = GetDlgCtrlID(ch);
                        bool cvis = IsWindowVisible(ch);
                        res.Add(string.Format("  CHILD HWND=0x{0:X} CtrlId={1} Vis={2} Class='{3}' Text='{4}'", ch.ToInt64(), cid, cvis, csbC.ToString(), csbT.ToString().Replace("\r"," ").Replace("\n"," ")));
                        return true;
                    }, IntPtr.Zero);
                }
            }
            return true;
        }, IntPtr.Zero);
        return res;
    }
}
"@ -ErrorAction SilentlyContinue

foreach ($pidItem in $targetPids) {
  try {
    $dump = [WinInspect]::DumpProcessWindows($pidItem)
    foreach ($line in $dump) { Write-Output "  $line" }
  } catch { Write-Output "  WinInspect err: $_" }
}

# Also check UIAutomation if WPF/WinForms/Qt controls exist
try {
  Add-Type -AssemblyName UIAutomationClient -ErrorAction SilentlyContinue
  Add-Type -AssemblyName UIAutomationTypes -ErrorAction SilentlyContinue
  foreach ($pidItem in $targetPids) {
    $cond = New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::ProcessIdProperty, [int]$pidItem)
    $els = [System.Windows.Automation.AutomationElement]::RootElement.FindAll([System.Windows.Automation.TreeScope]::Children, $cond)
    Write-Output "  UIA Top Windows for PID=${pidItem}: $($els.Count)"
    foreach ($w in $els) {
      Write-Output "    UIA WIN: Name='$($w.Current.Name)' Class='$($w.Current.ClassName)' Framework='$($w.Current.FrameworkId)'"
      $desc = $w.FindAll([System.Windows.Automation.TreeScope]::Descendants, [System.Windows.Automation.Condition]::TrueCondition)
      Write-Output "    UIA Descendants: $($desc.Count)"
      $lim = 0
      foreach ($d in $desc) {
        if ($lim -ge 60) { break }
        $nm = $d.Current.Name
        $aid = $d.Current.AutomationId
        $ct = $d.Current.ControlType.ProgrammaticName
        $val = ""
        try {
          $vp = $d.GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern)
          if ($vp) { $val = $vp.Current.Value }
        } catch {}
        if ($nm -or $aid -or $val) {
          Write-Output "      [$ct] Aid='$aid' Name='$nm' Val='$val'"
          $lim++
        }
      }
    }
  }
} catch { Write-Output "  UIA err: $_" }

# 6. Check Registry & AppData for PCCafeHost persistence / saved settings / logs
Write-Output "`n--- 6. REGISTRY / APPDATA / STARTUP / SERVICES / TASKS ---"
foreach ($rk in @(
  'HKCU:\Software\Zepetto',
  'HKLM:\Software\Zepetto',
  'HKLM:\Software\WOW6432Node\Zepetto',
  'HKCU:\Software\PCCafe',
  'HKCU:\Software\PCCafeHost',
  'HKLM:\Software\PCCafe',
  'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run',
  'HKLM:\Software\Microsoft\Windows\CurrentVersion\Run'
)) {
  if (Test-Path $rk) {
    Write-Output "  REG EXISTS: $rk"
    try {
      $props = Get-ItemProperty -Path $rk -ErrorAction SilentlyContinue
      $props.PSObject.Properties | Where-Object { $_.Name -notlike 'PS*' } | ForEach-Object {
        if ($rk -like '*\Run' -and ($_.Name -notmatch '(?i)pccafe|basecamp|warnet|zepetto|pb' -and $_.Value -notmatch '(?i)pccafe|basecamp|warnet|zepetto')) { return }
        if ($_.Name -match '(?i)pass|pwd') { Write-Output "    $($_.Name) = [MASKED]" }
        else { Write-Output "    $($_.Name) = $($_.Value)" }
      }
      Get-ChildItem -Path $rk -ErrorAction SilentlyContinue | Select-Object -First 15 | ForEach-Object {
        Write-Output "    [SUBKEY] $($_.PSChildName)"
      }
    } catch {}
  }
}

# Check AppData / LocalAppData / ProgramData for PCCafe folders or logs
foreach ($baseDir in @($env:APPDATA, $env:LOCALAPPDATA, $env:ProgramData, "C:\Users\Administrator\AppData\Roaming", "C:\Users\Administrator\AppData\Local")) {
  if ($baseDir -and (Test-Path $baseDir)) {
    Get-ChildItem -LiteralPath $baseDir -ErrorAction SilentlyContinue | Where-Object { $_.Name -match '(?i)pccafe|basecamp|warnet|zepetto' } | ForEach-Object {
      Write-Output "  DATA DIR: $($_.FullName)"
      Get-ChildItem -LiteralPath $_.FullName -Recurse -ErrorAction SilentlyContinue | Select-Object -First 20 | ForEach-Object {
        Write-Output "    - $($_.FullName) ($($_.Length) bytes)"
      }
    }
  }
}

# Check Windows Services & Scheduled Tasks
Get-Service -ErrorAction SilentlyContinue | Where-Object { $_.Name -match '(?i)pccafe|basecamp|warnet|zepetto' -or $_.DisplayName -match '(?i)pccafe|basecamp|warnet|zepetto' } | ForEach-Object {
  Write-Output "  SERVICE: $($_.Name) | $($_.DisplayName) | Status=$($_.Status) | StartType=$($_.StartType)"
}
Get-ScheduledTask -ErrorAction SilentlyContinue | Where-Object { $_.TaskName -match '(?i)pccafe|basecamp|warnet|zepetto' } | ForEach-Object {
  Write-Output "  TASK: $($_.TaskName) | State=$($_.State)"
}

# 7. Binary metadata & interesting strings (URLs/endpoints/ini/log) from PCCafe exe(s)
Write-Output "`n--- 7. EXE VERSION & URL/ENDPOINT STRINGS ---"
if (Test-Path -LiteralPath $FolderPath) {
  Get-ChildItem -LiteralPath $FolderPath -Recurse -Filter "*.exe" -ErrorAction SilentlyContinue | Select-Object -First 3 | ForEach-Object {
    $vi = $_.VersionInfo
    Write-Output "  EXE: $($_.Name) | Product='$($vi.ProductName)' | Ver='$($vi.FileVersion)' | Desc='$($vi.FileDescription)' | Company='$($vi.CompanyName)'"
    try {
      $bytes = [System.IO.File]::ReadAllBytes($_.FullName)
      $ascii = [System.Text.Encoding]::ASCII.GetString($bytes)
      $uni = [System.Text.Encoding]::Unicode.GetString($bytes)
      $hits = New-Object System.Collections.Generic.HashSet[string]
      foreach ($txt in @($ascii, $uni)) {
        foreach ($m in [regex]::Matches($txt, 'https?://[A-Za-z0-9._:/?&=%#-]{6,120}')) {
          [void]$hits.Add($m.Value)
        }
        foreach ($m in [regex]::Matches($txt, '(?i)[A-Za-z0-9_\\/-]{2,60}\.(?:ini|cfg|log|xml|json|php|asp|aspx|jsp|do)')) {
          if ($m.Value -notmatch '(?i)microsoft|windows|schema|w3\.org|digicert|verisign|sectigo|globalsign') {
            [void]$hits.Add($m.Value)
          }
        }
      }
      $sorted = $hits | Sort-Object | Select-Object -First 40
      foreach ($h in $sorted) { Write-Output "    STR: $h" }
    } catch { Write-Output "    (strings err: $_)" }
  }
}

# 8. Host LAN / Gateway / MAC / Public IP snapshot
Write-Output "`n--- 8. HOST NETWORK INFO ---"
try {
  $cfg = Get-NetIPConfiguration -ErrorAction SilentlyContinue | Where-Object { $_.IPv4DefaultGateway -ne $null }
  foreach ($c in $cfg) {
    $ip4 = ($c.IPv4Address | Select-Object -First 1).IPAddress
    $gw = ($c.IPv4DefaultGateway | Select-Object -First 1).NextHop
    $gwMac = ""
    try {
      $nb = Get-NetNeighbor -IPAddress $gw -ErrorAction SilentlyContinue | Select-Object -First 1
      if ($nb) { $gwMac = $nb.LinkLayerAddress }
    } catch {}
    Write-Output "  IF='$($c.InterfaceAlias)' | IPv4=$ip4 | GW=$gw | GW_MAC=$gwMac | DNS=$(($c.DNSServer.ServerAddresses) -join ',')"
  }
} catch {}
try {
  $pub = (Invoke-RestMethod -Uri "https://api.ipify.org?format=text" -TimeoutSec 5).Trim()
  Write-Output "  PublicIP(ipify): $pub"
} catch {}

Write-Output "`n=== DONE ==="
