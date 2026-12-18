<#
.SYNOPSIS
    CHECK_CPU_HEALTH.ps1 — Lightweight Read-Only Real Task Manager CPU & Clock Throttle Probe
    Measures EXACT Windows Task Manager CPU % (\Processor Information(_Total)\% Processor Utility),
    Clock Speed Ratio (% Processor Performance), Base/Limit MHz (CallNtPowerInformation),
    Raw Busy % (GetSystemTimes), Power Plan, and active vmware-vmx count in ~3.5 seconds.
    Zero VM impact, zero restarts, read-only.
#>
$ErrorActionPreference = "SilentlyContinue"

Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
using System.Threading;

public static class PbCpuHealthProbe {
    [StructLayout(LayoutKind.Sequential)]
    struct FILETIME { public uint Low; public uint High; }

    [StructLayout(LayoutKind.Sequential)]
    struct PDH_FMT_COUNTERVALUE { public uint CStatus; public double doubleValue; }

    [StructLayout(LayoutKind.Sequential)]
    struct PROCESSOR_POWER_INFORMATION {
        public uint Number;
        public uint MaxMhz;
        public uint CurrentMhz;
        public uint MhzLimit;
        public uint MaxIdleState;
        public uint CurrentIdleState;
    }

    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool GetSystemTimes(out FILETIME idle, out FILETIME kernel, out FILETIME user);

    [DllImport("pdh.dll")]
    static extern uint PdhOpenQuery(string src, IntPtr userData, out IntPtr query);

    [DllImport("pdh.dll", CharSet = CharSet.Unicode)]
    static extern uint PdhAddEnglishCounterW(IntPtr query, string fullPath, IntPtr userData, out IntPtr counter);

    [DllImport("pdh.dll")]
    static extern uint PdhCollectQueryData(IntPtr query);

    [DllImport("pdh.dll")]
    static extern uint PdhGetFormattedCounterValue(IntPtr counter, uint format, out uint type, out PDH_FMT_COUNTERVALUE value);

    [DllImport("pdh.dll")]
    static extern uint PdhCloseQuery(IntPtr query);

    [DllImport("powrprof.dll", SetLastError = true)]
    static extern uint CallNtPowerInformation(int InformationLevel, IntPtr lpIn, uint inSize, IntPtr lpOut, uint outSize);

    static ulong ToU64(FILETIME ft) { return ((ulong)ft.High << 32) | ft.Low; }

    public class ProbeResult {
        public double TaskMgrPct;
        public double[] Samples;
        public double ClockPerfPct;
        public double BusyPct;
        public int BaseMhz;
        public int CurrentMhz;
        public int LimitMhz;
        public double SpreadPct;
        public bool PdhOk;
    }

    public static ProbeResult Measure() {
        var res = new ProbeResult();
        res.Samples = new double[3];

        // 1. Read kernel processor power info (BaseMhz, CurrentMhz, MhzLimit)
        try {
            int count = Math.Max(1, Environment.ProcessorCount);
            int sz = Marshal.SizeOf(typeof(PROCESSOR_POWER_INFORMATION));
            IntPtr buf = Marshal.AllocHGlobal(sz * count);
            try {
                uint rc = CallNtPowerInformation(11, IntPtr.Zero, 0, buf, (uint)(sz * count));
                if (rc == 0) {
                    long sumMax = 0, sumCur = 0, sumLim = 0;
                    for (int i = 0; i < count; i++) {
                        var info = (PROCESSOR_POWER_INFORMATION)Marshal.PtrToStructure(IntPtr.Add(buf, i * sz), typeof(PROCESSOR_POWER_INFORMATION));
                        sumMax += info.MaxMhz;
                        sumCur += info.CurrentMhz;
                        sumLim += info.MhzLimit;
                    }
                    res.BaseMhz = (int)(sumMax / count);
                    res.CurrentMhz = (int)(sumCur / count);
                    res.LimitMhz = (int)(sumLim / count);
                }
            } finally { Marshal.FreeHGlobal(buf); }
        } catch {}

        // 2. Sample 3x (1 sec each) using PDH Task Manager counters + GetSystemTimes busy %
        IntPtr q = IntPtr.Zero, cUtil = IntPtr.Zero, cPerf = IntPtr.Zero;
        bool hasUtil = false, hasPerf = false;
        if (PdhOpenQuery(null, IntPtr.Zero, out q) == 0) {
            hasUtil = (PdhAddEnglishCounterW(q, "\\Processor Information(_Total)\\% Processor Utility", IntPtr.Zero, out cUtil) == 0);
            hasPerf = (PdhAddEnglishCounterW(q, "\\Processor Information(_Total)\\% Processor Performance", IntPtr.Zero, out cPerf) == 0);
            if (hasUtil || hasPerf) PdhCollectQueryData(q);
        }

        FILETIME i0, k0, u0;
        GetSystemTimes(out i0, out k0, out u0);
        ulong prevI = ToU64(i0), prevK = ToU64(k0), prevU = ToU64(u0);

        double sumUtil = 0, sumPerf = 0, sumBusy = 0;
        int nUtil = 0, nPerf = 0, nBusy = 0;
        double minS = 1000, maxS = -1;

        try {
            for (int s = 0; s < 3; s++) {
                Thread.Sleep(1000);
                if (q != IntPtr.Zero && (hasUtil || hasPerf)) {
                    PdhCollectQueryData(q);
                }

                FILETIME i1, k1, u1;
                double busySample = 0;
                if (GetSystemTimes(out i1, out k1, out u1)) {
                    ulong di = ToU64(i1) - prevI;
                    ulong dk = ToU64(k1) - prevK;
                    ulong du = ToU64(u1) - prevU;
                    prevI = ToU64(i1); prevK = ToU64(k1); prevU = ToU64(u1);
                    ulong tot = dk + du;
                    if (tot > 0) {
                        busySample = Math.Max(0.0, Math.Min(100.0, (double)(tot - di) * 100.0 / (double)tot));
                        sumBusy += busySample;
                        nBusy++;
                    }
                }

                double utilSample = busySample;
                if (hasUtil) {
                    uint t; PDH_FMT_COUNTERVALUE v = new PDH_FMT_COUNTERVALUE();
                    if (PdhGetFormattedCounterValue(cUtil, 0x00000200, out t, out v) == 0 && v.CStatus == 0) {
                        // Task Manager caps display at 100%
                        utilSample = Math.Max(0.0, Math.Min(100.0, v.doubleValue));
                        sumUtil += utilSample;
                        nUtil++;
                    }
                }

                if (hasPerf) {
                    uint t; PDH_FMT_COUNTERVALUE v = new PDH_FMT_COUNTERVALUE();
                    if (PdhGetFormattedCounterValue(cPerf, 0x00000200, out t, out v) == 0 && v.CStatus == 0 && v.doubleValue > 0) {
                        sumPerf += v.doubleValue;
                        nPerf++;
                    }
                }

                double rounded = Math.Round(utilSample, 1);
                res.Samples[s] = rounded;
                if (rounded < minS) minS = rounded;
                if (rounded > maxS) maxS = rounded;
            }
        } finally {
            if (q != IntPtr.Zero) PdhCloseQuery(q);
        }

        res.BusyPct = nBusy > 0 ? Math.Round(sumBusy / nBusy, 1) : 0;
        res.PdhOk = (nUtil > 0);
        res.TaskMgrPct = nUtil > 0 ? Math.Round(sumUtil / nUtil, 1) : res.BusyPct;
        res.ClockPerfPct = nPerf > 0
            ? Math.Round(sumPerf / nPerf, 1)
            : (res.BaseMhz > 0 && res.CurrentMhz > 0 ? Math.Round((double)res.CurrentMhz * 100.0 / (double)res.BaseMhz, 1) : 100.0);
        res.SpreadPct = (maxS >= minS) ? Math.Round(maxS - minS, 1) : 0;
        return res;
    }
}
"@

$m = [PbCpuHealthProbe]::Measure()

$cpuName = ""
$cores = 0
$logical = [Environment]::ProcessorCount
try {
    $regCpu = Get-ItemProperty -Path "HKLM:\HARDWARE\DESCRIPTION\System\CentralProcessor\0" -ErrorAction SilentlyContinue
    if ($regCpu -and $regCpu.ProcessorNameString) { $cpuName = ([string]$regCpu.ProcessorNameString).Trim() }
    if (-not $m.BaseMhz -and $regCpu -and $regCpu.'~MHz') { $m.BaseMhz = [int]$regCpu.'~MHz' }
} catch {}

if (-not $cpuName) {
    try {
        $w = Get-CimInstance Win32_Processor -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($w) {
            $cpuName = ([string]$w.Name).Trim()
            $cores = [int]$w.NumberOfCores
            if (-not $m.BaseMhz -and $w.MaxClockSpeed) { $m.BaseMhz = [int]$w.MaxClockSpeed }
        }
    } catch {}
}

$powerPlan = ""
try {
    $pOut = (powercfg /getactivescheme 2>$null) -join " "
    if ($pOut -match '\(([^)]+)\)') { $powerPlan = $Matches[1].Trim() }
} catch {}

$vmxCount = @(Get-Process -Name "vmware-vmx" -ErrorAction SilentlyContinue).Count

$baseGhz = if ($m.BaseMhz -gt 0) { [Math]::Round($m.BaseMhz / 1000.0, 2) } else { 0 }
$effGhz  = if ($m.BaseMhz -gt 0 -and $m.ClockPerfPct -gt 0) { [Math]::Round(($m.BaseMhz * $m.ClockPerfPct / 100.0) / 1000.0, 2) } elseif ($m.CurrentMhz -gt 0) { [Math]::Round($m.CurrentMhz / 1000.0, 2) } else { 0 }

$payload = [ordered]@{
    taskMgrPct   = $m.TaskMgrPct
    samples      = @($m.Samples)
    spreadPct    = $m.SpreadPct
    busyPct      = $m.BusyPct
    clockPerfPct = $m.ClockPerfPct
    curGhz       = $effGhz
    baseGhz      = $baseGhz
    limitMhz     = $m.LimitMhz
    pdhOk        = $m.PdhOk
    cpuName      = $cpuName
    logicalCpus  = $logical
    powerPlan    = $powerPlan
    vmxCount     = $vmxCount
}

$json = $payload | ConvertTo-Json -Compress
Write-Output ("CPU_AUDIT_JSON:" + $json)
exit 0
