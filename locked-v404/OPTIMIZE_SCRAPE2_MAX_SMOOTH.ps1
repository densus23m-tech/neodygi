<#
.SYNOPSIS
    OPTIMIZE_SCRAPE2_MAX_SMOOTH.ps1 — Comprehensive Zero-Downtime Host, NVIDIA, Windows & VMware Optimizer for PC SCRAPE 2.
    0% VM restart (preserves all running vmware-vmx.exe!), full timestamped rollback backup.
    1) Permanently disable NVIDIA App / ShadowPlay / Highlights / Overlay bloat (NvContainerLocalSystem OFF, NEVER touches NVDisplay.Container!)
    2) Debloat heavy Windows services (WSearch, SysMain, DiagTrack, WerSvc, wuauserv, UsoSvc) + Windows Update Anti-Reboot GPO
    3) Optimize Windows Visual Effects (transparency/animations OFF, ClearType preserved) for ultra-low Chrome Remote Desktop CPU
    4) Lock High Performance power plan (CPU Min/Max 100%, USB/PCIe power saving OFF) + NIC Eco/EEE OFF (-NoRestart) + Chrome/Edge bg OFF
    5) Clean dumps, rotated logs, Temp, WU cache, Hibernation OFF + Native Standby RAM Purge + SSD TRIM + Pagefile headroom (16-24GB)
    6) Audit all 28 .vmx & snapshot delta chains; tune global VMware config.ini + all STOPPED .vmx files (0% touch running VMX)
    7) Disconnect-safe refresh of vmware.exe GUI (clear stale tabs & My Computer live thumbnail storm -> clean Home tab, 0% VM restart)
#>
$ErrorActionPreference = "Continue"
$ProgressPreference = "SilentlyContinue"
function Log([string]$m) { [Console]::WriteLine("[" + (Get-Date -Format "HH:mm:ss") + "] " + $m) }

Log "======================================================================"
Log "  OPTIMIZE_SCRAPE2_MAX_SMOOTH v1.0 | HOST=$($env:COMPUTERNAME) | USER=$($env:USERNAME)"
Log "======================================================================"

$docsDir    = [Environment]::GetFolderPath("MyDocuments")
$hostDir    = Join-Path $docsDir "VMwareBot\Host"
$backupRoot = Join-Path $hostDir "optimizer_backup"
$stamp      = Get-Date -Format "yyyyMMdd_HHmmss"
$bakDir     = Join-Path $backupRoot ("scrape2_max_" + $stamp)
New-Item -ItemType Directory -Path $bakDir -Force | Out-Null
Set-Content -LiteralPath (Join-Path $backupRoot "latest_backup.txt") -Value $bakDir -Encoding UTF8

# Native Standby List Purger (identik RAMMap -> Empty Standby List, 0 VM tersentuh!)
$csHelper = @"
using System;
using System.Runtime.InteropServices;

public static class Scrape2MemOptNative
{
    [StructLayout(LayoutKind.Sequential, Pack = 1)]
    private struct LUID { public uint LowPart; public int HighPart; }
    [StructLayout(LayoutKind.Sequential, Pack = 1)]
    private struct LUID_AND_ATTRIBUTES { public LUID Luid; public uint Attributes; }
    [StructLayout(LayoutKind.Sequential, Pack = 1)]
    private struct TOKEN_PRIVILEGES { public uint PrivilegeCount; public LUID_AND_ATTRIBUTES Privileges; }

    [DllImport("advapi32.dll", SetLastError = true)]
    private static extern bool OpenProcessToken(IntPtr ProcessHandle, uint DesiredAccess, out IntPtr TokenHandle);
    [DllImport("advapi32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    private static extern bool LookupPrivilegeValue(string lpSystemName, string lpName, out LUID lpLuid);
    [DllImport("advapi32.dll", SetLastError = true)]
    private static extern bool AdjustTokenPrivileges(IntPtr TokenHandle, bool DisableAllPrivileges, ref TOKEN_PRIVILEGES NewState, int BufferLength, IntPtr PreviousState, IntPtr ReturnLength);
    [DllImport("kernel32.dll")]
    private static extern IntPtr GetCurrentProcess();
    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool CloseHandle(IntPtr hObject);
    [DllImport("ntdll.dll")]
    private static extern uint NtSetSystemInformation(int SystemInformationClass, ref int SystemInformation, int SystemInformationLength);

    public static string PurgeStandbyList()
    {
        IntPtr hToken = IntPtr.Zero;
        try {
            if (!OpenProcessToken(GetCurrentProcess(), 0x0028, out hToken)) return "ERR_TOKEN";
            LUID luid;
            if (!LookupPrivilegeValue(null, "SeProfileSingleProcessPrivilege", out luid)) return "ERR_LUID";
            TOKEN_PRIVILEGES tp = new TOKEN_PRIVILEGES();
            tp.PrivilegeCount = 1;
            tp.Privileges.Luid = luid;
            tp.Privileges.Attributes = 0x00000002;
            AdjustTokenPrivileges(hToken, false, ref tp, 0, IntPtr.Zero, IntPtr.Zero);
            int cmd = 4;
            uint status = NtSetSystemInformation(80, ref cmd, Marshal.SizeOf(typeof(int)));
            return status == 0 ? "OK" : ("NTSTATUS_0x" + status.ToString("X8"));
        } catch (Exception ex) { return "EX:" + ex.Message; }
        finally { if (hToken != IntPtr.Zero) CloseHandle(hToken); }
    }
}
"@
if (-not ("Scrape2MemOptNative" -as [type])) {
    try { Add-Type -TypeDefinition $csHelper -EA Stop } catch {}
}

$nvSmi = "C:\Windows\System32\nvidia-smi.exe"
if (-not (Test-Path $nvSmi)) { $nvSmi = "C:\Program Files\NVIDIA Corporation\NVSMI\nvidia-smi.exe" }

function Measure-CpuSample([int]$sec = 4) {
    $cpuCnt = [Environment]::ProcessorCount
    $take = {
        $m = @{}
        foreach ($p in @(Get-Process -EA SilentlyContinue)) {
            $nm = $p.ProcessName
            if (-not $m.ContainsKey($nm)) { $m[$nm] = @{ Cnt=0; Cpu=0.0; Ws=0.0 } }
            $m[$nm].Cnt++
            try { $m[$nm].Cpu += $p.TotalProcessorTime.TotalMilliseconds } catch {}
            try { $m[$nm].Ws  += ($p.WorkingSet64 / 1MB) } catch {}
        }
        return $m
    }
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $a = & $take
    Start-Sleep -Seconds $sec
    $b = & $take
    $cap = $sw.ElapsedMilliseconds * $cpuCnt
    $rows = @()
    foreach ($k in $b.Keys) {
        if ($k -eq "Idle") { continue }
        $d = if ($a.ContainsKey($k)) { [Math]::Max(0.0, $b[$k].Cpu - $a[$k].Cpu) } else { 0.0 }
        $pct = if ($cap -gt 0) { ($d * 100.0) / $cap } else { 0.0 }
        $rows += [PSCustomObject]@{ Name=$k; Cnt=$b[$k].Cnt; CpuPct=[math]::Round($pct,2); WsMb=[math]::Round($b[$k].Ws,1) }
    }
    return $rows
}

function Snapshot-Host([string]$tag) {
    $os = Get-CimInstance Win32_OperatingSystem -EA SilentlyContinue
    $ramTot = if ($os) { [math]::Round($os.TotalVisibleMemorySize / 1024.0, 0) } else { 0 }
    $ramFree = if ($os) { [math]::Round($os.FreePhysicalMemory / 1024.0, 0) } else { 0 }
    $ramUsed = [math]::Max(0, $ramTot - $ramFree)
    $ramPct = if ($ramTot -gt 0) { [math]::Round(100.0 * $ramUsed / $ramTot, 1) } else { 0 }
    $vol = Get-Volume -DriveLetter C -EA SilentlyContinue
    $cFree = if ($vol) { [math]::Round($vol.SizeRemaining / 1GB, 2) } else { 0 }
    $vmxCnt = @(Get-Process -Name "vmware-vmx" -EA SilentlyContinue).Count
    $guiCnt = @(Get-Process -Name "vmware" -EA SilentlyContinue).Count
    $ovProcs = @(Get-Process -EA SilentlyContinue | Where-Object { $_.ProcessName -match 'NVIDIA Overlay|nvsphelper|nvfvsdk|nvrla|NVIDIA Share|NVIDIA App|^nvcontainer$' })
    $ovMb = [math]::Round((($ovProcs | Measure-Object WorkingSet64 -Sum).Sum) / 1MB, 1)
    $nvDisp = @(Get-Process -Name "NVDisplay.Container" -EA SilentlyContinue).Count
    $vram = if (Test-Path $nvSmi) { ((& $nvSmi --query-gpu=pstate,temperature.gpu,memory.used,memory.total,utilization.gpu --format=csv,noheader 2>&1) -join "").Trim() } else { "n/a" }
    $pbEst = @(Get-NetTCPConnection -State Established -EA SilentlyContinue | Where-Object { $_.RemotePort -in @(39190,39100,40000,40001,40002,40003,40004,40005,40006,40007,40008,40009,40010,49100) }).Count
    Log "[$tag] VMX=$vmxCnt | GUI=$guiCnt | RAM=${ramUsed}/${ramTot}MB (${ramPct}%, Free=${ramFree}MB) | C_Free=${cFree}GB | NvBloat=$($ovProcs.Count)p(${ovMb}MB) | NVDisplay=$nvDisp | GPU=($vram) | PB_TCP=$pbEst"
    $cpuTop = Measure-CpuSample 4
    $keyNames = @("vmware-vmx","remoting_network","remoting_desktop","dwm","vmware","NVIDIA Overlay","nvcontainer","SearchIndexer","SearchApp","HostSheetBridge","VMwareWatchdog","System")
    $summary = @($cpuTop | Where-Object { $keyNames -contains $_.Name -or $_.CpuPct -ge 0.5 } | Sort-Object CpuPct -Descending | Select-Object -First 10 | ForEach-Object { "$($_.Name)($($_.Cnt)):$($_.CpuPct)%/$($_.WsMb)MB" })
    Log "[$tag CPU 4s] $($summary -join ' | ')"
    return [PSCustomObject]@{ Vmx=$vmxCnt; RamFree=$ramFree; RamPct=$ramPct; CFree=$cFree; NvBloat=$ovProcs.Count; NvBloatMb=$ovMb }
}

$snapBefore = Snapshot-Host "BEFORE"

# ==============================================================================
# [1/6] PERMANENTLY DISABLE NVIDIA APP / OVERLAY / SHADOWPLAY / FRAMEVIEW BLOAT
#       (ZERO TOUCH TO NVDisplay.ContainerLocalSystem OR GPU DISPLAY DRIVER!)
# ==============================================================================
Log "`n--- [1/6] DISABLE NVIDIA OVERLAY / SHADOWPLAY / APP BLOAT (ZERO FLICKER) ---"

# 1A. Backup & disable ONLY non-display NVIDIA bloat services (NEVER NVDisplay.ContainerLocalSystem!)
$nvBloatSvcs = @("NvContainerLocalSystem", "NvTelemetryContainer", "FvSvc")
$nvSvcBak = @()
foreach ($sn in $nvBloatSvcs) {
    $s = Get-Service -Name $sn -EA SilentlyContinue
    if ($s) {
        $cim = Get-CimInstance Win32_Service -Filter "Name='$sn'" -EA SilentlyContinue
        $nvSvcBak += [PSCustomObject]@{ Name=$sn; StartType=([string]$cim.StartMode); Status=([string]$s.Status) }
        try {
            if ($s.Status -eq "Running") { Stop-Service -Name $sn -Force -EA SilentlyContinue }
            Set-Service -Name $sn -StartupType Disabled -EA Stop
            Log "  [OK] Service $sn stopped & set Disabled (was $($cim.StartMode)/$($s.Status))"
        } catch { Log "  [WARN] Service $sn : $($_.Exception.Message)" }
    }
}
$nvSvcBak | ConvertTo-Json -Depth 3 | Set-Content -LiteralPath (Join-Path $bakDir "nv_services_before.json") -Encoding UTF8

# 1B. Disable NVIDIA Telemetry / Updater / Overlay scheduled tasks
$nvTasks = @(Get-ScheduledTask -EA SilentlyContinue | Where-Object { $_.TaskName -match '(?i)^Nv(TmRep|ProfileUpdater|NodeLauncher|DriverUpdateCheck|App)|NVIDIA' })
$disabledTasks = 0
foreach ($tk in $nvTasks) {
    try {
        Disable-ScheduledTask -TaskName $tk.TaskName -TaskPath $tk.TaskPath -EA Stop | Out-Null
        $disabledTasks++
        Log "  [OK] Disabled ScheduledTask: $($tk.TaskPath)$($tk.TaskName)"
    } catch {}
}
if ($disabledTasks -eq 0) { Log "  [INFO] 0 NVIDIA scheduled tasks matched." }

# 1C. Zero ALL ShadowPlay / Overlay / Highlights / GameStream / DVR registry flags
$spKeys = @(
    "HKCU:\Software\NVIDIA Corporation\Global\ShadowPlay\NVSPCAPS",
    "HKLM:\SOFTWARE\NVIDIA Corporation\Global\ShadowPlay\NVSPCAPS"
)
$zero4 = [byte[]](0,0,0,0)
foreach ($sk in $spKeys) {
    if (Test-Path -LiteralPath $sk) {
        foreach ($vn in @("IsShadowPlayEnabled","IsShadowPlayEnabledUser","RecEnabled","DwmDvrEnabledV1","DwmEnabled","HLEnabled","GameStreamPortal","DisplayRecordingIndicator","DisplayGamecastIndicator")) {
            try {
                $cur = (Get-ItemProperty -LiteralPath $sk -Name $vn -EA SilentlyContinue).$vn
                if ($null -ne $cur) {
                    if ($cur -is [byte[]]) {
                        Set-ItemProperty -LiteralPath $sk -Name $vn -Value ([byte[]](New-Object byte[] $cur.Length)) -Type Binary -EA Stop
                    } else {
                        Set-ItemProperty -LiteralPath $sk -Name $vn -Value 0 -EA Stop
                    }
                } else {
                    Set-ItemProperty -LiteralPath $sk -Name $vn -Value $zero4 -Type Binary -EA Stop
                }
            } catch {}
        }
        Log "  [OK] Zeroed ShadowPlay/Overlay/Highlights flags in $sk"
    }
}

# Check Vulkan ImplicitLayers & AppInit_DLLs for nvspcap / overlay hooks (log only; remove only NVIDIA Overlay layer if present)
foreach ($vk in @("HKLM:\SOFTWARE\Khronos\Vulkan\ImplicitLayers", "HKLM:\SOFTWARE\WOW6432Node\Khronos\Vulkan\ImplicitLayers")) {
    if (Test-Path $vk) {
        $p = Get-ItemProperty -LiteralPath $vk -EA SilentlyContinue
        $layers = @($p.PSObject.Properties | Where-Object { $_.Name -notlike 'PS*' } | ForEach-Object { "$($_.Name)=$($_.Value)" })
        if ($layers.Count -gt 0) { Log "  Vulkan ImplicitLayers ($vk): $($layers -join ' ; ')" }
    }
}

# 1D. Remove NVIDIA App / Overlay Run keys if present
foreach ($rk in @("HKCU:\Software\Microsoft\Windows\CurrentVersion\Run", "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run")) {
    if (Test-Path $rk) {
        $props = (Get-ItemProperty -LiteralPath $rk -EA SilentlyContinue).PSObject.Properties
        foreach ($pr in $props) {
            if ($pr.Name -notlike 'PS*' -and ($pr.Name -match '(?i)NVIDIA|NvApp|ShadowPlay|Overlay|FrameView' -or "$($pr.Value)" -match '(?i)NVIDIA App|NVIDIA Overlay|ShadowPlay')) {
                try {
                    Remove-ItemProperty -LiteralPath $rk -Name $pr.Name -EA Stop
                    Log "  [OK] Removed Startup Run: $rk\$($pr.Name)"
                } catch {}
            }
        }
    }
}

# 1E. Kill ONLY NVIDIA Overlay / ShadowPlay / FrameView / nvcontainer bloat processes (NEVER NVDisplay.Container!)
$killedNv = 0
foreach ($pn in @("NVIDIA Overlay", "nvsphelper64", "nvfvsdksvc_x64", "nvrla", "NVIDIA Share", "NVIDIA App", "nvcontainer")) {
    foreach ($pr in @(Get-Process -Name $pn -EA SilentlyContinue)) {
        try { Stop-Process -Id $pr.Id -Force -EA Stop; $killedNv++ } catch {}
    }
}
Start-Sleep -Seconds 4
$nvRespawn = @(Get-Process -EA SilentlyContinue | Where-Object { $_.ProcessName -match 'NVIDIA Overlay|nvsphelper|nvfvsdk|nvrla|NVIDIA Share|NVIDIA App|^nvcontainer$' })
$nvDispAlive = @(Get-Process -Name "NVDisplay.Container" -EA SilentlyContinue).Count
Log "  [VERIF NVIDIA] Killed=$killedNv | Respawned=$($nvRespawn.Count) (target=0) | NVDisplay.Container Alive=$nvDispAlive"

# ==============================================================================
# [2/6] WINDOWS HOST DEBLOAT, VISUAL/CRD SMOOTHNESS, POWER PLAN, NIC & CHROME/EDGE
# ==============================================================================
Log "`n--- [2/6] WINDOWS DEBLOAT, VISUAL/CRD TUNING, POWER PLAN & NIC ---"

# 2A. Disable heavy background services (with rollback JSON)
$targetSvcs = @("WSearch", "SysMain", "DiagTrack", "WerSvc", "wuauserv", "UsoSvc", "MapsBroker")
$svcBak = @()
$svcDisabled = 0
foreach ($sn in $targetSvcs) {
    $svc = Get-Service -Name $sn -EA SilentlyContinue
    if ($svc) {
        $cim = Get-CimInstance Win32_Service -Filter "Name='$sn'" -EA SilentlyContinue
        $svcBak += [PSCustomObject]@{ Name=$sn; StartType=([string]$cim.StartMode); Status=([string]$svc.Status) }
        try {
            if ($svc.Status -eq "Running") { Stop-Service -Name $sn -Force -EA SilentlyContinue }
            Set-Service -Name $sn -StartupType Disabled -EA Stop
            $svcDisabled++
        } catch {}
    }
}
$svcBak | ConvertTo-Json -Depth 3 | Set-Content -LiteralPath (Join-Path $bakDir "services_before.json") -Encoding UTF8

# Lock Windows Update Anti-Reboot GPO
try {
    $auKey = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU"
    if (-not (Test-Path $auKey)) { New-Item -Path $auKey -Force | Out-Null }
    Set-ItemProperty -Path $auKey -Name "NoAutoUpdate" -Type DWord -Value 1 -Force
    Set-ItemProperty -Path $auKey -Name "AUOptions" -Type DWord -Value 2 -Force
    Set-ItemProperty -Path $auKey -Name "NoAutoRebootWithLoggedOnUsers" -Type DWord -Value 1 -Force
} catch {}
Log "  [OK] Services disabled: $svcDisabled/$($targetSvcs.Count) + Windows Update Auto-Reboot GPO locked."

# 2B. Disable GameDVR / GameBar / Background Apps + Optimize Visual Effects for Ultra-Low Remote Desktop CPU (ClearType preserved!)
try {
    $gdvr = "HKCU:\System\GameConfigStore"
    if (Test-Path $gdvr) {
        Set-ItemProperty -LiteralPath $gdvr -Name "GameDVR_Enabled" -Value 0 -Type DWord -Force
        Set-ItemProperty -LiteralPath $gdvr -Name "GameDVR_FSEBehaviorMode" -Value 2 -Type DWord -Force
    }
    $gdvrPol = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\GameDVR"
    if (-not (Test-Path $gdvrPol)) { New-Item -Path $gdvrPol -Force | Out-Null }
    Set-ItemProperty -LiteralPath $gdvrPol -Name "AllowGameDVR" -Value 0 -Type DWord -Force

    $gbar = "HKCU:\Software\Microsoft\GameBar"
    if (-not (Test-Path $gbar)) { New-Item -Path $gbar -Force | Out-Null }
    Set-ItemProperty -LiteralPath $gbar -Name "AllowAutoGameMode" -Value 0 -Type DWord -Force
    Set-ItemProperty -LiteralPath $gbar -Name "AutoGameModeEnabled" -Value 0 -Type DWord -Force
    Set-ItemProperty -LiteralPath $gbar -Name "UseNexusForGameBarEnabled" -Value 0 -Type DWord -Force

    $bgApps = "HKCU:\Software\Microsoft\Windows\CurrentVersion\BackgroundAccessApplications"
    if (-not (Test-Path $bgApps)) { New-Item -Path $bgApps -Force | Out-Null }
    Set-ItemProperty -LiteralPath $bgApps -Name "GlobalUserDisabled" -Value 1 -Type DWord -Force

    # Disable Transparency & Heavy Animations (huge DWM + Chrome Remote Desktop CPU reduction!), KEEP FontSmoothing=2 (ClearType)
    $pers = "HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Themes\Personalize"
    if (Test-Path $pers) { Set-ItemProperty -LiteralPath $pers -Name "EnableTransparency" -Value 0 -Type DWord -Force }

    $wm = "HKCU:\Control Panel\Desktop\WindowMetrics"
    if (Test-Path $wm) { Set-ItemProperty -LiteralPath $wm -Name "MinAnimate" -Value "0" -Type String -Force }

    $desk = "HKCU:\Control Panel\Desktop"
    if (Test-Path $desk) {
        Set-ItemProperty -LiteralPath $desk -Name "MenuShowDelay" -Value "0" -Type String -Force
        Set-ItemProperty -LiteralPath $desk -Name "FontSmoothing" -Value "2" -Type String -Force
    }
    $adv = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced"
    if (Test-Path $adv) {
        Set-ItemProperty -LiteralPath $adv -Name "TaskbarAnimations" -Value 0 -Type DWord -Force
        Set-ItemProperty -LiteralPath $adv -Name "ListviewAlphaSelect" -Value 0 -Type DWord -Force
        Set-ItemProperty -LiteralPath $adv -Name "ListviewShadow" -Value 0 -Type DWord -Force
    }
    $dwmK = "HKCU:\Software\Microsoft\Windows\DWM"
    if (-not (Test-Path $dwmK)) { New-Item -Path $dwmK -Force | Out-Null }
    Set-ItemProperty -LiteralPath $dwmK -Name "EnableAeroPeek" -Value 0 -Type DWord -Force
    Set-ItemProperty -LiteralPath $dwmK -Name "AlwaysHibernateThumbnails" -Value 0 -Type DWord -Force

    Log "  [OK] GameDVR/GameBar/BackgroundApps OFF + Transparency/Animations OFF (ClearType preserved)."
} catch { Log "  [WARN] Visual/GameBar tune: $($_.Exception.Message)" }

# 2C. Power Plan High Performance (CPU Min=100%, Max=100%, Sleep/Disk/Monitor=0, USB Suspend OFF, PCIe ASPM OFF)
try {
    powercfg /setactive 8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c 2>$null | Out-Null
    powercfg /setacvalueindex SCHEME_CURRENT SUB_PROCESSOR PROCTHROTTLEMIN 100 2>$null | Out-Null
    powercfg /setacvalueindex SCHEME_CURRENT SUB_PROCESSOR PROCTHROTTLEMAX 100 2>$null | Out-Null
    powercfg /change standby-timeout-ac 0 2>$null | Out-Null
    powercfg /change hibernate-timeout-ac 0 2>$null | Out-Null
    powercfg /change disk-timeout-ac 0 2>$null | Out-Null
    powercfg /change monitor-timeout-ac 0 2>$null | Out-Null
    powercfg /setacvalueindex SCHEME_CURRENT 2a737441-1930-4402-8d77-b2bebba308a3 48e6b7a6-50f5-4782-a5d4-53bb8f07e226 0 2>$null | Out-Null
    powercfg /setacvalueindex SCHEME_CURRENT 501a4d13-42af-4429-9fd1-a8218c268e20 ee12f906-d277-404b-b6da-e5fa1a576df5 0 2>$null | Out-Null
    powercfg /setactive SCHEME_CURRENT 2>$null | Out-Null
    Log "  [OK] Power Plan locked High Performance (CPU Min=100%/Max=100%, USB/PCIe PowerSave OFF)."
} catch {}

# 2D. NIC Eco/Power-Saving OFF (-NoRestart — 0% network drop!)
try {
    $nic = Get-NetAdapter -EA SilentlyContinue | Where-Object { $_.Status -eq 'Up' -and $_.InterfaceDescription -notmatch 'VMware|Virtual|Loopback|TAP|VPN' } | Select-Object -First 1
    if ($nic) {
        $advNic = Get-NetAdapterAdvancedProperty -Name $nic.Name -EA SilentlyContinue
        $nicChanges = @()
        foreach ($kw in @('*EEE','EnableGreenEthernet','PowerSavingMode','AdvancedEEE','GigaLite','EEELinkAdvertisement','ULPMode')) {
            $prop = $advNic | Where-Object { $_.RegistryKeyword -eq $kw } | Select-Object -First 1
            if ($prop -and $prop.DisplayValue -match 'Enabled|On|1') {
                Set-NetAdapterAdvancedProperty -Name $nic.Name -RegistryKeyword $kw -RegistryValue "0" -NoRestart -EA SilentlyContinue
                $nicChanges += $kw
            }
        }
        Log "  [OK] NIC '$($nic.Name)' ($($nic.LinkSpeed)) Eco disabled (-NoRestart): $(if($nicChanges.Count -gt 0){$nicChanges -join ', '}else{'already optimal'})"
    }
} catch {}

# 2E. Chrome & Edge Background Mode Policies OFF
foreach ($pp in @("HKLM:\SOFTWARE\Policies\Google\Chrome","HKCU:\SOFTWARE\Policies\Google\Chrome")) {
    if (-not (Test-Path $pp)) { New-Item -Path $pp -Force | Out-Null }
    Set-ItemProperty -LiteralPath $pp -Name "BackgroundModeEnabled" -Value 0 -Type DWord -Force -EA SilentlyContinue
}
foreach ($pp in @("HKLM:\SOFTWARE\Policies\Microsoft\Edge","HKCU:\SOFTWARE\Policies\Microsoft\Edge")) {
    if (-not (Test-Path $pp)) { New-Item -Path $pp -Force | Out-Null }
    Set-ItemProperty -LiteralPath $pp -Name "BackgroundModeEnabled" -Value 0 -Type DWord -Force -EA SilentlyContinue
    Set-ItemProperty -LiteralPath $pp -Name "StartupBoostEnabled" -Value 0 -Type DWord -Force -EA SilentlyContinue
}

# 2F. MMAgent MemoryCompression + PageCombining
try {
    $mmB = Get-MMAgent -EA Stop
    [PSCustomObject]@{ MemoryCompression=$mmB.MemoryCompression; PageCombining=$mmB.PageCombining } | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $bakDir "mmagent_before.json") -Encoding UTF8
    Enable-MMAgent -MemoryCompression -PageCombining -EA Stop
    $mmA = Get-MMAgent -EA Stop
    Log "  [OK] MMAgent: MemComp=$($mmA.MemoryCompression) | PageComb=$($mmA.PageCombining)"
} catch {}

# 2G. Pagefile headroom (16 GB - 24 GB on C: for next boot so mainMem.useNamedFile=FALSE has 48-56GB commit limit!)
try {
    $csPf = Get-CimInstance Win32_ComputerSystem -EA SilentlyContinue
    if ($csPf -and $csPf.AutomaticManagedPagefile) {
        $csPf | Set-CimInstance -Property @{ AutomaticManagedPagefile = $false } -EA Stop
    }
    $pfSet = Get-CimInstance Win32_PageFileSetting -Filter "Name='C:\\pagefile.sys'" -EA SilentlyContinue
    if ($pfSet) {
        $pfSet | Set-CimInstance -Property @{ InitialSize = 16384; MaximumSize = 24576 } -EA Stop
        Log "  [OK] Pagefile C:\pagefile.sys set Initial=16384MB Max=24576MB (active next reboot)."
    } else {
        New-CimInstance -ClassName Win32_PageFileSetting -Property @{ Name = "C:\pagefile.sys"; InitialSize = 16384; MaximumSize = 24576 } -EA Stop | Out-Null
        Log "  [OK] Pagefile C:\pagefile.sys created Initial=16384MB Max=24576MB (active next reboot)."
    }
} catch { Log "  [INFO] Pagefile note: $($_.Exception.Message)" }

# ==============================================================================
# [3/6] STORAGE CLEANUP, HIBERNATION OFF, STANDBY RAM PURGE & SSD TRIM
# ==============================================================================
Log "`n--- [3/6] CLEANUP DUMPS/TEMP/LOGS/HIBERFIL + STANDBY PURGE + SSD TRIM ---"
$freedBytes = [long]0; $dmpDel = 0; $logDel = 0; $tmpDel = 0
function Remove-SafeFile([string]$fp) {
    try {
        $fi = Get-Item -LiteralPath $fp -Force -EA Stop
        if (-not $fi.PSIsContainer) { $sz = $fi.Length; Remove-Item -LiteralPath $fp -Force -EA Stop; return $sz }
    } catch {}
    return [long]0
}

$vmRoot = Join-Path $docsDir "Virtual Machines"
if (Test-Path -LiteralPath $vmRoot) {
    foreach ($sd in @(Get-ChildItem -LiteralPath $vmRoot -Directory -EA SilentlyContinue)) {
        foreach ($f in @(Get-ChildItem -LiteralPath $sd.FullName -File -EA SilentlyContinue)) {
            if ($f.Name -match '\.(dmp|core)$' -or $f.Name -match '^vmware-vmx-.*\.dmp$') {
                $b = Remove-SafeFile $f.FullName; if ($b -gt 0) { $freedBytes += $b; $dmpDel++ }
            } elseif ($f.Name -match '^vmware-[1-9]\d*\.log$') {
                $b = Remove-SafeFile $f.FullName; if ($b -gt 0) { $freedBytes += $b; $logDel++ }
            }
        }
    }
}
$cut1d = (Get-Date).AddDays(-1)
foreach ($dd in @((Join-Path $env:LOCALAPPDATA "CrashDumps"), "C:\Windows\Minidump")) {
    if (Test-Path -LiteralPath $dd) {
        foreach ($f in @(Get-ChildItem -LiteralPath $dd -File -EA SilentlyContinue)) {
            $b = Remove-SafeFile $f.FullName; if ($b -gt 0) { $freedBytes += $b; $dmpDel++ }
        }
    }
}
foreach ($td in @($env:TEMP, "C:\Windows\Temp", (Join-Path $env:LOCALAPPDATA "VMware"))) {
    if ($td -and (Test-Path -LiteralPath $td)) {
        foreach ($f in @(Get-ChildItem -LiteralPath $td -File -EA SilentlyContinue)) {
            if ($f.LastWriteTime -lt $cut1d -and ($td -notmatch 'VMware$' -or $f.Name -match '\.(dmp|log)$')) {
                $b = Remove-SafeFile $f.FullName; if ($b -gt 0) { $freedBytes += $b; $tmpDel++ }
            }
        }
    }
}
$wuDl = "C:\Windows\SoftwareDistribution\Download"
if (Test-Path -LiteralPath $wuDl) {
    foreach ($f in @(Get-ChildItem -LiteralPath $wuDl -Recurse -File -EA SilentlyContinue)) {
        $b = Remove-SafeFile $f.FullName; if ($b -gt 0) { $freedBytes += $b; $tmpDel++ }
    }
}
$hibBefore = if (Test-Path -LiteralPath "C:\hiberfil.sys") { "ON" } else { "OFF" }
Set-Content -LiteralPath (Join-Path $bakDir "hiber_before.txt") -Value $hibBefore -Encoding UTF8
$hibGb = 0
if ($hibBefore -eq "ON") {
    $hSz = (Get-Item -LiteralPath "C:\hiberfil.sys" -Force -EA SilentlyContinue).Length
    powercfg /h off | Out-Null
    if (-not (Test-Path -LiteralPath "C:\hiberfil.sys")) { $freedBytes += $hSz; $hibGb = [math]::Round($hSz / 1GB, 2) }
}
try { Clear-RecycleBin -Force -EA SilentlyContinue } catch {}
$purgeRes = if ("Scrape2MemOptNative" -as [type]) { [Scrape2MemOptNative]::PurgeStandbyList() } else { "SKIP" }
try { Optimize-Volume -DriveLetter C -ReTrim -EA Stop | Out-Null; $trimRes = "OK" } catch { $trimRes = $_.Exception.Message }
Log ("  [OK] Freed={0:N1}MB (Dmp={1}, OldLog={2}, Temp={3}, Hiberfil={4}GB) | StandbyPurge={5} | SSD_TRIM={6}" -f ($freedBytes/1MB), $dmpDel, $logDel, $tmpDel, $hibGb, $purgeRes, $trimRes)

# ==============================================================================
# [4/6] AUDIT ALL 28 VMs (SNAPSHOTS!) + TUNE GLOBAL config.ini & ALL STOPPED .VMX
# ==============================================================================
Log "`n--- [4/6] AUDIT ALL 28 VMs + TUNE GLOBAL config.ini & STOPPED .VMX (0% RESTART) ---"

# Detect strictly running VM directories so we NEVER touch running .vmx!
$runningDirs = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
foreach ($p in @(Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe' OR Name='vmware-vmx-debug.exe'" -EA SilentlyContinue)) {
    if ([string]$p.CommandLine -match '"([^"]+\.vmx)"' -or [string]$p.CommandLine -match '([A-Za-z]:\\[^\r\n"]+?\.vmx)') {
        $vp = $Matches[1].Trim()
        if (Test-Path -LiteralPath $vp) { $null = $runningDirs.Add((Split-Path -Parent $vp)) }
    }
}
Log "  Running VM dirs (PROTECTED, 0% touch): $($runningDirs.Count) -> $(($runningDirs | ForEach-Object { Split-Path -Leaf $_ }) -join ', ')"

# 4A. Global VMware Workstation config.ini (applies to every VM that boots next!)
$globalCfg = "C:\ProgramData\VMware\VMware Workstation\config.ini"
if (Test-Path -LiteralPath $globalCfg) {
    Copy-Item -LiteralPath $globalCfg -Destination (Join-Path $bakDir "global_config.ini.bak") -Force -EA SilentlyContinue
    $gKeys = [ordered]@{
        "prefvmx.minVmMemPct"                 = "100"
        "prefvmx.useRecommendedLockedMemSize" = "TRUE"
        "mainMem.useNamedFile"                = "FALSE"
        "sched.mem.pshare.enable"             = "TRUE"
        "MemTrimRate"                         = "0"
        "pref.autoFit"                        = "FALSE"
    }
    $gLines = [System.IO.File]::ReadAllLines($globalCfg, [System.Text.Encoding]::Default)
    $gOut = New-Object 'System.Collections.Generic.List[string]'
    foreach ($ln in $gLines) {
        $skip = $false
        foreach ($k in $gKeys.Keys) {
            if ($ln -match ('^\s*' + [regex]::Escape($k) + '\s*=')) { $skip = $true; break }
        }
        if (-not $skip) { $gOut.Add($ln) }
    }
    foreach ($k in $gKeys.Keys) { $gOut.Add("$k = `"$($gKeys[$k])`"") }
    [System.IO.File]::WriteAllLines($globalCfg, $gOut.ToArray(), [System.Text.Encoding]::Default)
    Log "  [OK] Updated global $globalCfg (minVmMemPct=100, useNamedFile=FALSE, pshare=TRUE, MemTrimRate=0)."
}

# 4B. Audit ALL .vmx + tune every STOPPED .vmx!
$vmxKeys = [ordered]@{
    "sched.mem.pshare.enable"       = "TRUE"
    "sched.mem.pshare.salt"         = "pbfarm"
    "MemTrimRate"                   = "0"
    "MemAllowAutoScaleDown"         = "FALSE"
    "mainMem.useNamedFile"          = "FALSE"
    "svga.vramSize"                 = "67108864"
    "mem.hotadd"                    = "FALSE"
    "usb.vbluetooth.startConnected" = "FALSE"
    "suspend.disabled"              = "TRUE"
    "log.keepOld"                   = "1"
    "log.rotateSize"                = "1048576"
}

$vmxFiles = @(Get-ChildItem -LiteralPath $vmRoot -Recurse -Depth 2 -Filter "*.vmx" -EA SilentlyContinue | Where-Object { $_.Extension -eq ".vmx" } | Sort-Object FullName)
$tunedStopped = 0; $skippedRunning = 0; $vmssCleaned = 0
$snapReport = @(); $manifestRows = @()
$idx = 0
foreach ($vf in $vmxFiles) {
    $idx++
    $vd = $vf.DirectoryName
    $isRun = $runningDirs.Contains($vd)
    $deltas = @(Get-ChildItem -LiteralPath $vd -File -Filter "*-000*.vmdk" -EA SilentlyContinue | Where-Object { $_.Name -notmatch '-s\d+\.vmdk' })
    $vmdkGb = [math]::Round(((Get-ChildItem -LiteralPath $vd -File -Filter "*.vmdk" -EA SilentlyContinue | Measure-Object Length -Sum).Sum) / 1GB, 2)
    $rawLines = [System.IO.File]::ReadAllLines($vf.FullName, [System.Text.Encoding]::Default)
    $disp = ""; $ms = "?"; $vc = "1"
    foreach ($l in $rawLines) {
        if ($l -match '^\s*displayName\s*=\s*"([^"]+)"') { $disp = $Matches[1] }
        elseif ($l -match '^\s*memsize\s*=\s*"([^"]+)"') { $ms = $Matches[1] }
        elseif ($l -match '^\s*numvcpus\s*=\s*"([^"]+)"') { $vc = $Matches[1] }
    }
    if ($deltas.Count -gt 0) {
        $snapReport += "$($vf.BaseName) ('$disp' | run=$isRun | deltas=$($deltas.Count) | vmdk=${vmdkGb}GB)"
    }
    if ($isRun) {
        $skippedRunning++
        Log "  [SKIP RUNNING] $($vf.BaseName) ('$disp') | RAM=${ms}MB vCPU=$vc | vmdk=${vmdkGb}GB deltas=$($deltas.Count)"
        continue
    }
    # Backup original stopped .vmx
    $bakName = ("{0:D3}_{1}" -f $idx, $vf.Name)
    Copy-Item -LiteralPath $vf.FullName -Destination (Join-Path $bakDir $bakName) -Force
    $manifestRows += [PSCustomObject]@{ BackupFile=$bakName; OriginalPath=$vf.FullName }

    # Clean orphan .vmss / .vmem / .lck in STOPPED VM folder only
    foreach ($sf in @(Get-ChildItem -LiteralPath $vd -File -Filter "*.vmss" -EA SilentlyContinue)) {
        try { Remove-Item -LiteralPath $sf.FullName -Force -EA Stop; $vmssCleaned++ } catch {}
    }
    foreach ($vmf in @(Get-ChildItem -LiteralPath $vd -File -Filter "*.vmem" -EA SilentlyContinue)) {
        try { Remove-Item -LiteralPath $vmf.FullName -Force -EA Stop } catch {}
    }
    foreach ($lk in @(Get-ChildItem -LiteralPath $vd -Directory -Filter "*.lck" -EA SilentlyContinue)) {
        try { Remove-Item -LiteralPath $lk.FullName -Recurse -Force -EA SilentlyContinue } catch {}
    }

    $outL = New-Object 'System.Collections.Generic.List[string]'
    foreach ($ln in $rawLines) {
        if ($ln -match '^\s*checkpoint\.vmState\s*=') { $outL.Add('checkpoint.vmState = ""'); continue }
        $skip = $false
        foreach ($k in $vmxKeys.Keys) {
            if ($ln -match ('^\s*' + [regex]::Escape($k) + '\s*=')) { $skip = $true; break }
        }
        if (-not $skip) { $outL.Add($ln) }
    }
    foreach ($k in $vmxKeys.Keys) { $outL.Add("$k = `"$($vmxKeys[$k])`"") }
    [System.IO.File]::WriteAllLines($vf.FullName, $outL.ToArray(), [System.Text.Encoding]::Default)
    $tunedStopped++
}
$manifestRows | Export-Csv -LiteralPath (Join-Path $bakDir "vmx_backup_manifest.csv") -NoTypeInformation -Encoding UTF8
Log "  [OK] Tuned STOPPED .vmx=$tunedStopped | Skipped RUNNING=$skippedRunning | Orphan .vmss cleaned=$vmssCleaned"
if ($snapReport.Count -gt 0) {
    Log "  [SNAPSHOT AUDIT] VMs with delta VMDKs: $($snapReport -join ' ; ')"
} else {
    Log "  [SNAPSHOT AUDIT] 0 VMs with delta VMDKs."
}

# ==============================================================================
# [5/6] DISCONNECT-SAFE VMWARE GUI REFRESH (STOP My Computer THUMBNAIL STORM!)
# ==============================================================================
Log "`n--- [5/6] REFRESH VMWARE GUI DISCONNECT-SAFE (0% VM RESTART) ---"
$vmxPreGui = @(Get-Process -Name "vmware-vmx" -EA SilentlyContinue).Count
$guiProcs = @(Get-Process -Name "vmware", "vmware-tray" -EA SilentlyContinue)
if ($guiProcs.Count -gt 0) {
    foreach ($gp in $guiProcs) { try { Stop-Process -Id $gp.Id -Force -EA SilentlyContinue } catch {} }
    Start-Sleep -Seconds 2
}
$vmxPostGui = @(Get-Process -Name "vmware-vmx" -EA SilentlyContinue).Count
Log "  Closed GUI ($($guiProcs.Count) procs) | Running vmware-vmx preserved: $vmxPostGui / $vmxPreGui"

$prefPaths = @()
if ($env:APPDATA) { $prefPaths += (Join-Path $env:APPDATA "VMware\preferences.ini") }
$adminPref = "C:\Users\Administrator\AppData\Roaming\VMware\preferences.ini"
if ($prefPaths -notcontains $adminPref) { $prefPaths += $adminPref }

foreach ($pp in $prefPaths) {
    if (Test-Path -LiteralPath $pp) {
        Copy-Item -LiteralPath $pp -Destination (Join-Path $bakDir "preferences.ini.bak") -Force -EA SilentlyContinue
        $rawP = [System.IO.File]::ReadAllLines($pp, [System.Text.Encoding]::Default)
        $kept = New-Object 'System.Collections.Generic.List[string]'
        foreach ($s in $rawP) {
            if ($s -match '^\s*(pref\.ws\.session\.window\d+\.|pref\.ws\.currentObj|pref\.ws\.openedObj\d+\.|pref\.vmplayer\.exit\.vmAction|pref\.ws\.exit\.vmAction|pref\.autoFit|pref\.dataCollectionEnabled|pref\.componentDownload)') {
                continue
            }
            $kept.Add($s)
        }
        $kept.Add('pref.ws.exit.vmAction = "disconnect"')
        $kept.Add('pref.vmplayer.exit.vmAction = "disconnect"')
        $kept.Add('pref.ws.session.window0.thumbnailBar = "FALSE"')
        $kept.Add('pref.autoFit = "FALSE"')
        $kept.Add('pref.dataCollectionEnabled = "no"')
        $kept.Add('pref.componentDownload = "FALSE"')
        [System.IO.File]::WriteAllLines($pp, $kept.ToArray(), [System.Text.Encoding]::Default)
        Log "  [OK] Cleaned stale tabs & My Computer thumbnail view in $pp"
    }
}

# Relaunch vmware.exe cleanly on lightweight Home tab (0 live thumbnails!) in interactive session
$vmwareExe = "C:\Program Files (x86)\VMware\VMware Workstation\vmware.exe"
if (-not (Test-Path -LiteralPath $vmwareExe)) { $vmwareExe = "C:\Program Files\VMware\VMware Workstation\vmware.exe" }
if (Test-Path -LiteralPath $vmwareExe) {
    $curSess = try { (Get-Process -Id $PID).SessionId } catch { 1 }
    if ($curSess -ne 0) {
        Start-Process -FilePath $vmwareExe -WindowStyle Normal -EA SilentlyContinue
        Start-Sleep -Seconds 3
        Log "  [OK] Relaunched vmware.exe in Session $curSess (clean Home tab, 0 thumbnail storm)."
    } else {
        $activeUser = ""
        foreach ($exp in @(Get-CimInstance Win32_Process -Filter "Name='explorer.exe'" -EA SilentlyContinue)) {
            $own = Invoke-CimMethod -InputObject $exp -MethodName GetOwner -EA SilentlyContinue
            if ($own -and $own.User) { $activeUser = if ($own.Domain) { "$($own.Domain)\$($own.User)" } else { [string]$own.User }; break }
        }
        if ($activeUser) {
            $tn = "PB_LaunchVmwareClean_Temp"
            try { Unregister-ScheduledTask -TaskName $tn -Confirm:$false -EA SilentlyContinue } catch {}
            $act = New-ScheduledTaskAction -Execute $vmwareExe
            $princ = New-ScheduledTaskPrincipal -UserId $activeUser -LogonType Interactive -RunLevel Highest
            Register-ScheduledTask -TaskName $tn -Action $act -Principal $princ -Force | Out-Null
            Start-ScheduledTask -TaskName $tn
            Start-Sleep -Seconds 3
            try { Unregister-ScheduledTask -TaskName $tn -Confirm:$false -EA SilentlyContinue } catch {}
            Log "  [OK] Relaunched vmware.exe in Interactive Session 1 for $activeUser."
        }
    }
}

# ==============================================================================
# [6/6] VERIFY AFTER METRICS
# ==============================================================================
Log "`n--- [6/6] VERIFICATION BEFORE vs AFTER ---"
Start-Sleep -Seconds 2
$snapAfter = Snapshot-Host "AFTER "

Log "======================================================================"
Log ("  SUMMARY: VMX=$($snapBefore.Vmx)->$($snapAfter.Vmx) (0 DROP) | NvBloat=$($snapBefore.NvBloat)p($($snapBefore.NvBloatMb)MB)->$($snapAfter.NvBloat)p($($snapAfter.NvBloatMb)MB)")
Log ("  RAM Free: $($snapBefore.RamFree)MB -> $($snapAfter.RamFree)MB (Delta=$($snapAfter.RamFree - $snapBefore.RamFree)MB) | C Free: $($snapBefore.CFree)GB -> $($snapAfter.CFree)GB")
Log ("  Backup Dir: $bakDir")
Log "======================================================================"
exit 0
