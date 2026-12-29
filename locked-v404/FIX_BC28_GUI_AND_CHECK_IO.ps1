<#
.SYNOPSIS
    FIX_BC28_GUI_AND_CHECK_IO.ps1 — Dismiss leftover VMware modal dialog (VM 16 MKS popup) & inspect live RAM/Cache/SSD temp/HMB/IO/DC state on PC BC 28.
#>
$ErrorActionPreference = "Continue"
function Log([string]$m) { [Console]::WriteLine($m) }

Log "=== FIX_BC28_GUI_AND_CHECK_IO @ $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') ==="

# 1. Dismiss any modal VMware error dialog (#32770 owned by vmware.exe) safely via Win32 BM_CLICK on OK button
try {
    Add-Type @"
using System;
using System.Text;
using System.Runtime.InteropServices;
using System.Collections.Generic;
public class VmDlgCloser {
    public delegate bool EnumProc(IntPtr hWnd, IntPtr lParam);
    [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc lpEnumFunc, IntPtr lParam);
    [DllImport("user32.dll")] public static extern bool EnumChildWindows(IntPtr hParent, EnumProc lpEnumFunc, IntPtr lParam);
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr hWnd);
    [DllImport("user32.dll", CharSet=CharSet.Auto)] public static extern int GetClassName(IntPtr hWnd, StringBuilder sb, int max);
    [DllImport("user32.dll", CharSet=CharSet.Auto)] public static extern int GetWindowText(IntPtr hWnd, StringBuilder sb, int max);
    [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint pid);
    [DllImport("user32.dll")] public static extern IntPtr SendMessage(IntPtr hWnd, uint Msg, IntPtr wParam, IntPtr lParam);
    [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr hWnd, uint Msg, IntPtr wParam, IntPtr lParam);
    public static List<string> CloseVmwareDialogs(HashSet<uint> vmwarePids) {
        var closed = new List<string>();
        EnumWindows((h, lp) => {
            if (!IsWindowVisible(h)) return true;
            uint pid; GetWindowThreadProcessId(h, out pid);
            if (!vmwarePids.Contains(pid)) return true;
            var cls = new StringBuilder(128); GetClassName(h, cls, 128);
            if (cls.ToString() != "#32770") return true;
            var ttl = new StringBuilder(256); GetWindowText(h, ttl, 256);
            string title = ttl.ToString();
            IntPtr okBtn = IntPtr.Zero;
            EnumChildWindows(h, (ch, clp) => {
                var cCls = new StringBuilder(64); GetClassName(ch, cCls, 64);
                var cTxt = new StringBuilder(64); GetWindowText(ch, cTxt, 64);
                if (cCls.ToString().Equals("Button", StringComparison.OrdinalIgnoreCase) &&
                    (cTxt.ToString().Replace("&","").Trim().Equals("OK", StringComparison.OrdinalIgnoreCase))) {
                    okBtn = ch; return false;
                }
                return true;
            }, IntPtr.Zero);
            if (okBtn != IntPtr.Zero) {
                PostMessage(okBtn, 0x00F5, IntPtr.Zero, IntPtr.Zero); // BM_CLICK
                closed.Add("CLICKED_OK: " + title);
            }
            return true;
        }, IntPtr.Zero);
        return closed;
    }
}
"@
    $vmPids = New-Object 'System.Collections.Generic.HashSet[uint32]'
    foreach ($p in @(Get-Process -Name "vmware" -EA SilentlyContinue)) { [void]$vmPids.Add([uint32]$p.Id) }
    for ($round = 1; $round -le 3; $round++) {
        $res = [VmDlgCloser]::CloseVmwareDialogs($vmPids)
        if ($res.Count -gt 0) {
            foreach ($r in $res) { Log "  [GUI-DLG R$round] $r" }
            Start-Sleep -Milliseconds 600
        } else { break }
    }
} catch { Log "  [GUI-DLG ERR] $($_.Exception.Message)" }

# 2. LIVE MEMORY & CACHE & PAGEFAULT COUNTERS + SSD TEMP & HMB
Log "`n--- [2] LIVE RAM / CACHE / STANDBY / SSD TEMP / HMB ---"
try {
    $c = Get-Counter @(
        '\Memory\Available MBytes',
        '\Memory\Standby Cache Normal Priority Bytes',
        '\Memory\Standby Cache Core Bytes',
        '\Memory\Standby Cache Reserve Bytes',
        '\Memory\Modified Page List Bytes',
        '\Memory\Cache Bytes',
        '\Memory\Pages/sec',
        '\Memory\Page Reads/sec',
        '\Memory\Page Writes/sec',
        '\Memory\Pages Input/sec',
        '\Memory\Pages Output/sec',
        '\PhysicalDisk(_Total)\% Disk Time',
        '\PhysicalDisk(_Total)\% Disk Read Time',
        '\PhysicalDisk(_Total)\% Disk Write Time',
        '\PhysicalDisk(_Total)\Current Disk Queue Length',
        '\PhysicalDisk(_Total)\Avg. Disk sec/Read',
        '\PhysicalDisk(_Total)\Avg. Disk sec/Write',
        '\PhysicalDisk(_Total)\Disk Reads/sec',
        '\PhysicalDisk(_Total)\Disk Writes/sec',
        '\PhysicalDisk(_Total)\Disk Read Bytes/sec',
        '\PhysicalDisk(_Total)\Disk Write Bytes/sec'
    ) -SampleInterval 1 -MaxSamples 2 -EA SilentlyContinue
    if ($c) {
        $last = $c | Select-Object -Last 1
        foreach ($s in $last.CounterSamples) {
            $k = ($s.Path -split '\\')[-2..-1] -join '\'
            $v = $s.CookedValue
            if ($k -match 'Bytes$' -and $k -notmatch '/sec') {
                Log ("  {0,-48} = {1:N1} MB" -f $k, ($v / 1MB))
            } elseif ($k -match 'Bytes/sec') {
                Log ("  {0,-48} = {1:N2} MB/s" -f $k, ($v / 1MB))
            } else {
                Log ("  {0,-48} = {1:N3}" -f $k, $v)
            }
        }
    }
    $rc = Get-PhysicalDisk -EA SilentlyContinue | Get-StorageReliabilityCounter -EA SilentlyContinue | Select-Object -First 1
    if ($rc) {
        Log "  SSD SMART NOW: Temp=$($rc.Temperature)C (Max=$($rc.TemperatureMax)C) | Wear=$($rc.Wear)% | ReadLatMax=$($rc.ReadLatencyMax)ms | WriteLatMax=$($rc.WriteLatencyMax)ms | FlushLatMax=$($rc.FlushLatencyMax)ms"
    }
    $hmb = Get-ItemProperty "HKLM:\SYSTEM\CurrentControlSet\Control\StorPort" -EA SilentlyContinue
    Log "  StorPort HmbAllocationPolicy=$($hmb.HmbAllocationPolicy)"
    $pf = Get-CimInstance Win32_PageFileUsage -EA SilentlyContinue | Select-Object -First 1
    if ($pf) { Log "  Pagefile: Alloc=$($pf.AllocatedBaseSize)MB | Cur=$($pf.CurrentUsage)MB | Peak=$($pf.PeakUsage)MB" }
} catch { Log "  [ERR2] $($_.Exception.Message)" }

# 3. LIVE TOP 15 DISK I/O PROCESSES (3s delta) + VMX WS/PRIVATE TOTAL
Log "`n--- [3] LIVE TOP 15 DISK I/O PROCESSES (3-SEC DELTA) ---"
try {
    $p1 = @{}
    foreach ($p in @(Get-CimInstance Win32_Process -EA SilentlyContinue)) {
        $p1[$p.ProcessId] = @{ Name=$p.Name; R=[double]$p.ReadTransferCount; W=[double]$p.WriteTransferCount; RO=[double]$p.ReadOperationCount; WO=[double]$p.WriteOperationCount; Cmd=$p.CommandLine }
    }
    Start-Sleep -Seconds 3
    $deltas = @(); $vmxTotR=0.0; $vmxTotW=0.0; $vmxTotIops=0.0; $vmxTotWs=0.0; $vmxCnt=0
    foreach ($p in @(Get-CimInstance Win32_Process -EA SilentlyContinue)) {
        if ($p1.ContainsKey($p.ProcessId)) {
            $o = $p1[$p.ProcessId]
            $dR = ([double]$p.ReadTransferCount - $o.R)/3.0; $dW = ([double]$p.WriteTransferCount - $o.W)/3.0
            $dI = (([double]$p.ReadOperationCount - $o.RO) + ([double]$p.WriteOperationCount - $o.WO))/3.0
            if ($p.Name -eq "vmware-vmx.exe") { $vmxCnt++; $vmxTotR+=$dR; $vmxTotW+=$dW; $vmxTotIops+=$dI; $vmxTotWs+=[double]$p.WorkingSetSize }
            $tag = if ($p.Name -eq 'vmware-vmx.exe' -and $p.CommandLine -match '([^\\]+)\.vmx') { $matches[1] } else { '' }
            $deltas += [PSCustomObject]@{ PID=$p.ProcessId; Name=$p.Name; Tag=$tag; R=[math]::Round($dR/1MB,2); W=[math]::Round($dW/1MB,2); Tot=[math]::Round(($dR+$dW)/1MB,2); IOPS=[math]::Round($dI,0); WS=[math]::Round([double]$p.WorkingSetSize/1MB,0) }
        }
    }
    Log ("  ALL vmware-vmx ($vmxCnt): R={0:N2} MB/s | W={1:N2} MB/s | IOPS={2:N0}/s | TotalWS={3:N2} GB" -f ($vmxTotR/1MB), ($vmxTotW/1MB), $vmxTotIops, ($vmxTotWs/1GB))
    $deltas | Sort-Object Tot -Descending | Select-Object -First 15 | ForEach-Object {
        Log ("  PID={0,-6} {1,-18} {2,-12} R={3,6:N2} W={4,6:N2} MB/s | IOPS={5,6} | WS={6,4}MB" -f $_.PID, $_.Name, $_.Tag, $_.R, $_.W, $_.IOPS, $_.WS)
    }
} catch { Log "  [ERR3] $($_.Exception.Message)" }

# 4. CHECK VM 16 vmware.log (WHY MKS CRASHED) & BRIDGE.LOG TAIL
Log "`n--- [4] VM 16 (VMP 16) vmware.log & bridge.log TAIL ---"
try {
    foreach ($cand in @("VMP 16\vmware.log", "VMP 16\vmware-0.log")) {
        $fp = Join-Path "C:\Users\Administrator\Documents\Virtual Machines" $cand
        if (Test-Path -LiteralPath $fp) {
            $fi = Get-Item -LiteralPath $fp
            $hits = @(Get-Content -LiteralPath $fp -Tail 200 -EA SilentlyContinue | Where-Object { $_ -match '(?i)(unrecoverable|panic|mks|memory|vram|out of|fail|error|exiting)' } | Select-Object -Last 12)
            Log "  [$cand] ($([math]::Round($fi.Length/1KB,1))KB, $($fi.LastWriteTime.ToString('HH:mm:ss'))) hits=$($hits.Count):"
            foreach ($h in $hits) { Log "    $($h.Substring(0, [Math]::Min(180, $h.Length)))" }
        }
    }
    $blog = "C:\Users\Administrator\Documents\VMwareBot\Host\bridge.log"
    if (Test-Path -LiteralPath $blog) {
        Log "  === bridge.log tail 25 ==="
        Get-Content -LiteralPath $blog -Tail 25 -EA SilentlyContinue | ForEach-Object { Log "    $_" }
    }
} catch { Log "  [ERR4] $($_.Exception.Message)" }

Log "=== DONE @ $(Get-Date -Format 'HH:mm:ss') ==="
exit 0
