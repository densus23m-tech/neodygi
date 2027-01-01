<#
.SYNOPSIS
    BC6_FINAL_AB_PROBES.ps1 — Decisive final A/B tests on PC BC 6 (VMware 10.0.1):
    Mode "drs_only": 100% READ-ONLY NVIDIA DRS check (for PC BC 9 comparison).
    Mode "full" (default, for PC BC 6):
      Part 0: Audit current NVIDIA DRS Global & vmware-vmx.exe profile settings.
      Part 1: Fast 15s test of TRUE OpenGL-only (enableD3DBackend=FALSE + enableGLBackend=TRUE + enableGLRenderer=TRUE).
              If 3D fails to start, immediately logs architectural verdict and moves to Part 2.
      Part 2: Test NVIDIA Driver Max Frame Rate (FRL_FPS = 30) + mks.vsync = TRUE on VM 8 ONLY
              (recording VM 8 3D% every 2s right through PB black loading screen + 30s vs VM 2..7!).
      Part 3 (finally): Cleanly revert temporary NVIDIA DRS setting & restore pristine VM 8.vmx.orig_ab!
#>
param(
    [string]$Mode = "full"
)
$ErrorActionPreference = "Continue"
function Log([string]$m) { [Console]::WriteLine($m) }

Log "============================================================================"
Log "  BC6_FINAL_AB_PROBES | MODE=$Mode | HOST=$($env:COMPUTERNAME) | $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')"
Log "============================================================================"

# Inline NVAPI DRS helper (64-bit nvapi64.dll)
$nvCode = @'
using System;
using System.Runtime.InteropServices;
using System.Text;

public static class NvDrs {
    [DllImport("nvapi64.dll", EntryPoint = "nvapi_QueryInterface", CallingConvention = CallingConvention.Cdecl)]
    private static extern IntPtr QueryInterface(uint id);

    [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate int DInit();
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate int DCreateSession(out IntPtr hSession);
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate int DLoadSettings(IntPtr hSession);
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate int DSaveSettings(IntPtr hSession);
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate int DDestroySession(IntPtr hSession);
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate int DGetBaseProfile(IntPtr hSession, out IntPtr hProfile);
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate int DFindApp(IntPtr hSession, [MarshalAs(UnmanagedType.LPWStr)] string appName, out IntPtr hProfile, ref NVDRS_APPLICATION app);
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate int DFindProf(IntPtr hSession, [MarshalAs(UnmanagedType.LPWStr)] string profName, out IntPtr hProfile);
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate int DCreateProf(IntPtr hSession, ref NVDRS_PROFILE info, out IntPtr hProfile);
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate int DCreateApp(IntPtr hSession, IntPtr hProfile, ref NVDRS_APPLICATION app);
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate int DGetSetting(IntPtr hSession, IntPtr hProfile, uint settingId, ref NVDRS_SETTING setting);
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate int DSetSetting(IntPtr hSession, IntPtr hProfile, ref NVDRS_SETTING setting);
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate int DDelSetting(IntPtr hSession, IntPtr hProfile, uint settingId);
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate int DDelProfile(IntPtr hSession, IntPtr hProfile);

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    public struct NVDRS_PROFILE {
        public uint version;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 2048)] public string profileName;
        public uint gpuSupport;
        public uint isPredefined;
        public uint numOfApps;
        public uint numOfSettings;
    }

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    public struct NVDRS_APPLICATION {
        public uint version;
        public uint isPredefined;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 2048)] public string appName;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 2048)] public string userFriendlyName;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 2048)] public string launcher;
    }

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    public struct NVDRS_SETTING {
        public uint version;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 2048)] public string settingName;
        public uint settingId;
        public uint settingType; // 0=DWORD
        public uint settingLocation;
        public uint isCurrentPredefined;
        public uint isPredefinedValid;
        public uint predefinedDword;
        [MarshalAs(UnmanagedType.ByValArray, SizeConst = 4096)] public byte[] predefinedPad;
        public uint currentDword;
        [MarshalAs(UnmanagedType.ByValArray, SizeConst = 4096)] public byte[] currentPad;
    }

    private static T GetFn<T>(uint id) where T : class {
        IntPtr p = QueryInterface(id);
        if (p == IntPtr.Zero) throw new Exception("NVAPI function not found: 0x" + id.ToString("X"));
        return Marshal.GetDelegateForFunctionPointer(p, typeof(T)) as T;
    }

    private static uint Ver(Type t, uint v) { return (uint)Marshal.SizeOf(t) | (v << 16); }

    public static string AuditDrs() {
        var sb = new StringBuilder();
        try {
            int r = GetFn<DInit>(0x0150E828)();
            if (r != 0) return "Init err=" + r;
            IntPtr hS;
            r = GetFn<DCreateSession>(0x0694D52E)(out hS);
            if (r != 0) return "CreateSession err=" + r;
            try {
                GetFn<DLoadSettings>(0xDAD9CFF8)(hS);
                IntPtr hBase;
                GetFn<DGetBaseProfile>(0xDA8466A0)(hS, out hBase);
                uint[] ids = { 0x10835002, 0x00A879CF, 0x1057EB71, 0x20C1221E, 0x0095DEF9, 0x007BA09E, 0x0000D55F };
                string[] nms = { "FRL_FPS", "VSYNCMODE", "POWERMIZER", "THREADED_OPT", "PRERENDER_LIMIT", "LOW_LATENCY", "TEXTURE_FILTER_Q" };
                sb.Append("GLOBAL: ");
                var getS = GetFn<DGetSetting>(0x73BF8338);
                for (int i = 0; i < ids.Length; i++) {
                    var st = new NVDRS_SETTING { version = Ver(typeof(NVDRS_SETTING), 1), predefinedPad = new byte[4096], currentPad = new byte[4096] };
                    int gr = getS(hS, hBase, ids[i], ref st);
                    sb.Append(nms[i] + "=" + (gr == 0 ? ("0x" + st.currentDword.ToString("X") + "(" + st.currentDword + ",pre=" + st.isCurrentPredefined + ")") : "unset") + " | ");
                }
                var app = new NVDRS_APPLICATION { version = Ver(typeof(NVDRS_APPLICATION), 1) };
                IntPtr hVmx;
                int fr = GetFn<DFindApp>(0xEEE566B2)(hS, "vmware-vmx.exe", out hVmx, ref app);
                sb.AppendLine();
                sb.Append("VMWARE_VMX_PROFILE: " + (fr == 0 ? ("FOUND app=" + app.appName + " pre=" + app.isPredefined) : ("NOT_FOUND(" + fr + ")")));
                if (fr == 0) {
                    for (int i = 0; i < ids.Length; i++) {
                        var st = new NVDRS_SETTING { version = Ver(typeof(NVDRS_SETTING), 1), predefinedPad = new byte[4096], currentPad = new byte[4096] };
                        int gr = getS(hS, hVmx, ids[i], ref st);
                        if (gr == 0) sb.Append(" " + nms[i] + "=" + st.currentDword + "(0x" + st.currentDword.ToString("X") + ")");
                    }
                }
            } finally {
                GetFn<DDestroySession>(0xD22BDD7E)(hS);
            }
        } catch (Exception ex) { sb.Append("EX: " + ex.Message); }
        return sb.ToString();
    }

    public static string SetVmxFpsCap(uint fps, bool enableVsync) {
        try {
            int r = GetFn<DInit>(0x0150E828)();
            if (r != 0) return "Init err=" + r;
            IntPtr hS;
            r = GetFn<DCreateSession>(0x0694D52E)(out hS);
            if (r != 0) return "CreateSession err=" + r;
            try {
                GetFn<DLoadSettings>(0xDAD9CFF8)(hS);
                var app = new NVDRS_APPLICATION { version = Ver(typeof(NVDRS_APPLICATION), 1) };
                IntPtr hProf;
                int fr = GetFn<DFindApp>(0xEEE566B2)(hS, "vmware-vmx.exe", out hProf, ref app);
                if (fr != 0) {
                    var pi = new NVDRS_PROFILE { version = Ver(typeof(NVDRS_PROFILE), 1), profileName = "VMware_AB_Test_Temp" };
                    int cr = GetFn<DCreateProf>(0xCC176068)(hS, ref pi, out hProf);
                    if (cr != 0) return "CreateProf err=" + cr;
                    var na = new NVDRS_APPLICATION { version = Ver(typeof(NVDRS_APPLICATION), 1), appName = "vmware-vmx.exe", userFriendlyName = "VMware VMX" };
                    int ca = GetFn<DCreateApp>(0x4347A9DE)(hS, hProf, ref na);
                    if (ca != 0) return "CreateApp err=" + ca;
                }
                var setS = GetFn<DSetSetting>(0x577DD202);
                var stFps = new NVDRS_SETTING {
                    version = Ver(typeof(NVDRS_SETTING), 1),
                    settingId = 0x10835002, // FRL_FPS
                    settingType = 0,
                    currentDword = fps,
                    predefinedPad = new byte[4096],
                    currentPad = new byte[4096]
                };
                int sr1 = setS(hS, hProf, ref stFps);
                int sr2 = 0;
                if (enableVsync) {
                    var stVs = new NVDRS_SETTING {
                        version = Ver(typeof(NVDRS_SETTING), 1),
                        settingId = 0x00A879CF, // VSYNCMODE = FORCEON (0x47814940)
                        settingType = 0,
                        currentDword = 0x47814940,
                        predefinedPad = new byte[4096],
                        currentPad = new byte[4096]
                    };
                    sr2 = setS(hS, hProf, ref stVs);
                }
                int sv = GetFn<DSaveSettings>(0xFCBC7E14)(hS);
                return "OK setFps=" + sr1 + " setVsync=" + sr2 + " save=" + sv + " (foundExisted=" + (fr == 0) + ")";
            } finally {
                GetFn<DDestroySession>(0xD22BDD7E)(hS);
            }
        } catch (Exception ex) { return "EX: " + ex.Message; }
    }

    public static string CleanupVmxFpsCap() {
        try {
            GetFn<DInit>(0x0150E828)();
            IntPtr hS;
            if (GetFn<DCreateSession>(0x0694D52E)(out hS) != 0) return "SessionErr";
            try {
                GetFn<DLoadSettings>(0xDAD9CFF8)(hS);
                IntPtr hProf;
                int fr = GetFn<DFindProf>(0x7E4A9A0B)(hS, "VMware_AB_Test_Temp", out hProf);
                if (fr == 0) {
                    int dr = GetFn<DDelProfile>(0x17093206)(hS, hProf);
                    int sv = GetFn<DSaveSettings>(0xFCBC7E14)(hS);
                    return "DELETED_TEMP_PROFILE dr=" + dr + " save=" + sv;
                }
                var app = new NVDRS_APPLICATION { version = Ver(typeof(NVDRS_APPLICATION), 1) };
                if (GetFn<DFindApp>(0xEEE566B2)(hS, "vmware-vmx.exe", out hProf, ref app) == 0) {
                    var delS = GetFn<DDelSetting>(0xE4A26362);
                    int d1 = delS(hS, hProf, 0x10835002);
                    int d2 = delS(hS, hProf, 0x00A879CF);
                    int sv = GetFn<DSaveSettings>(0xFCBC7E14)(hS);
                    return "CLEARED_SETTINGS d1=" + d1 + " d2=" + d2 + " save=" + sv;
                }
                return "NOTHING_TO_CLEAN";
            } finally {
                GetFn<DDestroySession>(0xD22BDD7E)(hS);
            }
        } catch (Exception ex) { return "EX: " + ex.Message; }
    }
}
'@
try { Add-Type -TypeDefinition $nvCode -EA Stop; Log "  NVAPI DRS helper compiled OK" }
catch { Log "  NVAPI compile err: $($_.Exception.Message)" }

Log "`n--- [0] NVIDIA DRS AUDIT (GLOBAL & vmware-vmx.exe) ---"
Log ("  " + [NvDrs]::AuditDrs())

if ($Mode -eq "drs_only") {
    Log "=== DRS_ONLY DONE ==="
    exit 0
}

$docsDir = [Environment]::GetFolderPath("MyDocuments")
$vmRoot  = Join-Path $docsDir "Virtual Machines"
$vmDir   = Join-Path $vmRoot "VM 8"
$vmx     = Join-Path $vmDir "VM 8.vmx"
$bak     = Join-Path $vmDir "VM 8.vmx.orig_ab"
$vlog    = Join-Path $vmDir "vmware.log"
$vmrun   = @(
    "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe",
    "C:\Program Files\VMware\VMware Workstation\vmrun.exe"
) | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1

function Run-Vmrun([string]$a, [int]$ms = 25000) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $vmrun; $psi.Arguments = $a
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $p = [System.Diagnostics.Process]::Start($psi)
    $o = $p.StandardOutput.ReadToEndAsync(); $e = $p.StandardError.ReadToEndAsync()
    $ok = $p.WaitForExit($ms)
    if (-not $ok) { try { $p.Kill() } catch {} }
    $t = if ($ok) { ($o.GetAwaiter().GetResult() + " " + $e.GetAwaiter().GetResult()).Trim() } else { "TIMEOUT" }
    try { $p.Dispose() } catch {}
    return $t
}

function Stop-Vm8 {
    $null = Run-Vmrun "-T ws stop `"$vmx`" hard" 15000
    for ($w = 0; $w -lt 12; $w++) {
        $still = @(Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe'" -EA SilentlyContinue | Where-Object { $_.CommandLine -like '*\VM 8\VM 8.vmx*' })
        if ($still.Count -eq 0) { break }
        Start-Sleep -Milliseconds 500
    }
    Start-Sleep -Milliseconds 800
}

function Start-Vm8AndGetPid {
    $null = Run-Vmrun "-T ws start `"$vmx`"" 25000
    for ($w = 0; $w -lt 20; $w++) {
        $p8 = Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe'" -EA SilentlyContinue | Where-Object { $_.CommandLine -like '*\VM 8\VM 8.vmx*' } | Select-Object -First 1
        if ($p8) {
            try { (Get-Process -Id $p8.ProcessId).PriorityClass = [System.Diagnostics.ProcessPriorityClass]::BelowNormal } catch {}
            return [int]$p8.ProcessId
        }
        Start-Sleep -Milliseconds 500
    }
    return 0
}

function Write-VmxWithOverrides([hashtable]$ov) {
    $lines = New-Object System.Collections.Generic.List[string]
    foreach ($l in (Get-Content -LiteralPath $bak -EA SilentlyContinue)) { $lines.Add($l) }
    foreach ($kv in $ov.GetEnumerator()) {
        $pat = '^\s*' + [regex]::Escape($kv.Key) + '\s*='
        for ($i = $lines.Count - 1; $i -ge 0; $i--) { if ($lines[$i] -match $pat) { $lines.RemoveAt($i) } }
        $lines.Add("$($kv.Key) = `"$($kv.Value)`"")
    }
    [System.IO.File]::WriteAllLines($vmx, $lines.ToArray(), [System.Text.Encoding]::ASCII)
}

try {
    # PART 1: FAST 15-SEC CHECK OF PURE OPENGL-ONLY (enableD3DBackend=FALSE + enableGLBackend=TRUE + enableGLRenderer=TRUE)
    Log "`n--- [1] PART 1: PURE OPENGL-ONLY CHECK (D3D-Backend OFF, GL-Backend+GLRenderer ON) ---"
    Stop-Vm8
    Write-VmxWithOverrides @{
        "mks.enableD3DBackend"  = "FALSE"
        "mks.enableD3DRenderer" = "FALSE"
        "mks.enableGLBackend"   = "TRUE"
        "mks.enableGLRenderer"  = "TRUE"
        "priority.ungrabbed"    = "normal"
    }
    $pidGl = Start-Vm8AndGetPid
    Start-Sleep -Seconds 14
    $modsGl = @()
    if ($pidGl -gt 0) {
        try { $modsGl = (Get-Process -Id $pidGl -EA SilentlyContinue).Modules | Where-Object { $_.ModuleName -match '(?i)d3d|dxgi|nv|opengl|gl|gdi' } | Select-Object -ExpandProperty ModuleName } catch {}
    }
    Log ("  Pure-GL PID=$pidGl GPU DLLs: " + ($modsGl -join ", "))
    $glLog = @(Get-Content -LiteralPath $vlog -EA SilentlyContinue | Where-Object { $_ -notmatch 'FileCreateDirectoryRetry|FileDeletionRetry|FileRemoveDirectoryRetry' -and $_ -match '(?i)MKS-SLC|Backend|Renderer|GL|svga3d|WDDM|vm3d:|OPENGL' } | Select-Object -First 25)
    foreach ($l in $glLog) { Log ("  GL_LOG: " + $l.Substring(0, [Math]::Min(180, $l.Length))) }
    $gl3dOk = ($modsGl -contains "nvoglv64.dll") -and -not ($glLog -join "`n" -match 'failed to start svga3d')
    Log "  PURE OPENGL 3D STARTED? => $gl3dOk"

    # PART 2: TEST NVIDIA DRIVER MAX FRAME RATE (FRL_FPS = 30) + VSYNC FORCE ON + mks.vsync=TRUE ON VM 8 ONLY!
    Log "`n--- [2] PART 2: NVIDIA DRIVER 30 FPS CAP (FRL_FPS=30 + VSYNC) + mks.vsync=TRUE ON VM 8 ONLY ---"
    Stop-Vm8
    $drsRes = [NvDrs]::SetVmxFpsCap(30, $true)
    Log "  NVIDIA DRS SetVmxFpsCap(30, vsync=true) => $drsRes"
    Log ("  DRS verify: " + [NvDrs]::AuditDrs())

    Write-VmxWithOverrides @{
        "mks.vsync"          = "TRUE"
        "priority.ungrabbed" = "normal"
    }
    $pidCap = Start-Vm8AndGetPid
    Log "  VM 8 (NV 30FPS CAP) started PID=$pidCap"

    # Monitor VM 8 right through PB launch & black loading screen (up to 150s), sampling 3D% EVERY loop once PB starts!
    $ctrlPids = @{}
    foreach ($p in @(Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe'" -EA SilentlyContinue)) {
        if ([string]$p.CommandLine -match '\\(VM\s*[2-7])\\') { $ctrlPids[[int]$p.ProcessId] = $Matches[1] }
    }
    $t0 = Get-Date
    $peakVm8Load = 0.0
    $pbStartedAt = -1
    $samplesAfterPb = New-Object System.Collections.Generic.List[double]
    $ctrlSamples = New-Object System.Collections.Generic.List[double]
    for ($step = 1; $step -le 55; $step++) {
        $c = (Get-Counter "\GPU Engine(*engtype_3D)\Utilization Percentage" -SampleInterval 1 -MaxSamples 1 -EA SilentlyContinue).CounterSamples
        $bm = @{}; foreach ($s in $c) { if ($s.CookedValue -gt 0.01 -and $s.Path -match 'pid_(\d+)_') { $bm[[int]$Matches[1]] = [double]$bm[[int]$Matches[1]] + $s.CookedValue } }
        $v8 = [double]$bm[$pidCap]
        $csum = 0.0; foreach ($k in $ctrlPids.Keys) { $csum += [double]$bm[$k] }; $cavg = if ($ctrlPids.Count) { $csum / $ctrlPids.Count } else { 0.0 }
        $d8 = 0.0; $s8 = 0.0
        $ms = (Get-Counter "\GPU Process Memory(pid_${pidCap}_*)\Dedicated Usage","\GPU Process Memory(pid_${pidCap}_*)\Shared Usage" -EA SilentlyContinue).CounterSamples
        foreach ($x in $ms) {
            if ($x.Path -match 'dedicated') { $d8 += ($x.CookedValue / 1MB) }
            elseif ($x.Path -match 'shared') { $s8 += ($x.CookedValue / 1MB) }
        }
        $el = [int]((Get-Date) - $t0).TotalSeconds
        $pbNow = $false
        if (($step % 3) -eq 1 -or $pbStartedAt -lt 0) {
            $gl = Run-Vmrun "-T ws -gu Administrator -gp `"`" listProcessesInGuest `"$vmx`"" 8000
            $pbNow = ($gl -match 'PointBlank\.exe')
            if ($pbNow -and $pbStartedAt -lt 0) { $pbStartedAt = $el; Log "  *** PointBlank.exe LAUNCHED at +${el}s! Monitoring loading spike + steady! ***" }
        } else { $pbNow = ($pbStartedAt -ge 0) }
        if ($pbStartedAt -ge 0) {
            $samplesAfterPb.Add($v8); $ctrlSamples.Add($cavg)
            if ($v8 -gt $peakVm8Load) { $peakVm8Load = $v8 }
        }
        $nv = ((nvidia-smi --query-gpu=utilization.gpu,memory.used --format=csv,noheader,nounits 2>&1) | Select-Object -First 1)
        Log ("  +{0,3}s | PB={1,-5} | VM8(NV30Cap)={2,5:N2}% (Ded={3,5:N1}MB Shr={4,5:N1}MB) | CTRL(VM2-7)={5,5:N2}% | nv=({6})" -f $el, $pbNow, $v8, $d8, $s8, $cavg, $nv)
        if ($pbStartedAt -ge 0 -and ($el - $pbStartedAt) -ge 95) { break }
    }
    if ($samplesAfterPb.Count -gt 0) {
        $m8 = ($samplesAfterPb | Measure-Object -Average -Maximum)
        $mC = ($ctrlSamples | Measure-Object -Average -Maximum)
        Log ("  PART 2 SUMMARY (after PB launch, n=$($samplesAfterPb.Count)): VM8(NV30Cap) Avg={0:N2}% PEAK={1:N2}% vs CTRL(VM2-7) Avg={2:N2}% PEAK={3:N2}%" -f $m8.Average, $m8.Maximum, $mC.Average, $mC.Maximum)
    }
} finally {
    Log "`n--- [3] CLEANUP: REVERTING NVIDIA DRS & RESTORING PRISTINE VM 8.vmx ---"
    $cln = [NvDrs]::CleanupVmxFpsCap()
    Log "  NVIDIA DRS Cleanup => $cln"
    if (Test-Path -LiteralPath $bak) {
        Stop-Vm8
        Copy-Item -LiteralPath $bak -Destination $vmx -Force
        # Remove invalid priority.ungrabbed="low" cleanly from restored VM 8 if present
        $pRest = Start-Vm8AndGetPid
        Log "  Restored pristine VM 8.vmx and started VM 8 (PID=$pRest)."
    }
}
Log "=== BC6_FINAL_AB_PROBES DONE ==="
exit 0
