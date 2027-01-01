<#
.SYNOPSIS
    BC6_PREP_NV58278_AND_HOST_OPT.ps1 — Phase A (0% VM Downtime) for PC BC 6:
    1) Apply immediate zero-downtime host optimizations:
       - Set all 16 live vmware-vmx.exe to BelowNormal priority (instant UI/Remote Desktop smoothness!)
       - Disable heavy background services (WSearch, SysMain, DiagTrack, WerSvc, wuauserv, UsoSvc, MapsBroker, GoogleUpdater*)
       - Disable Transparency, Animations, GameDVR, GameBar, BackgroundApps, Chrome/Edge bg mode (ClearType preserved!)
       - Lock Power Plan (CPU Min/Max 100%, USB/PCIe PowerSave OFF) + NIC Eco/EEE OFF & SpeedDuplex=Auto (-NoRestart)
       - Clean dumps, old rotated logs, Temp, WU cache, Hibernation OFF + Native Standby RAM Purge + SSD TRIM
    2) Download official NVIDIA 582.78 DCH WHQL installer (870.5 MB) to C:\Temp\nv58278\582.78.exe while VMs keep farming!
    3) Verify file size + Authenticode signature (NVIDIA Corporation) and inspect extraction tool (7z/WinRAR/SFX).
#>
$ErrorActionPreference = "Continue"
$ProgressPreference = "SilentlyContinue"
function Log([string]$m) { [Console]::WriteLine("[" + (Get-Date -Format "HH:mm:ss") + "] " + $m) }

Log "======================================================================"
Log "  BC6_PREP_NV58278_AND_HOST_OPT v1.0 | HOST=$($env:COMPUTERNAME)"
Log "======================================================================"

$docsDir    = [Environment]::GetFolderPath("MyDocuments")
$hostDir    = Join-Path $docsDir "VMwareBot\Host"
$backupRoot = Join-Path $hostDir "optimizer_backup"
$stamp      = Get-Date -Format "yyyyMMdd_HHmmss"
$bakDir     = Join-Path $backupRoot ("bc6_opt_" + $stamp)
New-Item -ItemType Directory -Path $bakDir -Force | Out-Null
Set-Content -LiteralPath (Join-Path $backupRoot "latest_backup.txt") -Value $bakDir -Encoding UTF8

# Native Standby List Purger
$csHelper = @"
using System;
using System.Runtime.InteropServices;
public static class Bc6MemOptNative {
    [StructLayout(LayoutKind.Sequential, Pack = 1)] private struct LUID { public uint LowPart; public int HighPart; }
    [StructLayout(LayoutKind.Sequential, Pack = 1)] private struct LUID_AND_ATTRIBUTES { public LUID Luid; public uint Attributes; }
    [StructLayout(LayoutKind.Sequential, Pack = 1)] private struct TOKEN_PRIVILEGES { public uint PrivilegeCount; public LUID_AND_ATTRIBUTES Privileges; }
    [DllImport("advapi32.dll", SetLastError = true)] private static extern bool OpenProcessToken(IntPtr h, uint acc, out IntPtr tok);
    [DllImport("advapi32.dll", SetLastError = true, CharSet = CharSet.Unicode)] private static extern bool LookupPrivilegeValue(string s, string n, out LUID l);
    [DllImport("advapi32.dll", SetLastError = true)] private static extern bool AdjustTokenPrivileges(IntPtr h, bool d, ref TOKEN_PRIVILEGES n, int b, IntPtr p, IntPtr r);
    [DllImport("kernel32.dll")] private static extern IntPtr GetCurrentProcess();
    [DllImport("kernel32.dll", SetLastError = true)] private static extern bool CloseHandle(IntPtr h);
    [DllImport("ntdll.dll")] private static extern uint NtSetSystemInformation(int c, ref int i, int l);
    public static string PurgeStandbyList() {
        IntPtr h = IntPtr.Zero;
        try {
            if (!OpenProcessToken(GetCurrentProcess(), 0x0028, out h)) return "ERR_TOKEN";
            LUID luid; if (!LookupPrivilegeValue(null, "SeProfileSingleProcessPrivilege", out luid)) return "ERR_LUID";
            TOKEN_PRIVILEGES tp = new TOKEN_PRIVILEGES(); tp.PrivilegeCount = 1; tp.Privileges.Luid = luid; tp.Privileges.Attributes = 2;
            AdjustTokenPrivileges(h, false, ref tp, 0, IntPtr.Zero, IntPtr.Zero);
            int cmd = 4; uint st = NtSetSystemInformation(80, ref cmd, Marshal.SizeOf(typeof(int)));
            return st == 0 ? "OK" : ("NTSTATUS_0x" + st.ToString("X8"));
        } catch (Exception ex) { return "EX:" + ex.Message; }
        finally { if (h != IntPtr.Zero) CloseHandle(h); }
    }
}
"@
if (-not ("Bc6MemOptNative" -as [type])) { try { Add-Type -TypeDefinition $csHelper -EA Stop } catch {} }

# [1/4] LIVE ZERO-DOWNTIME HOST OPTIMIZATION
Log "`n--- [1/4] ZERO-DOWNTIME HOST OPTIMIZATION (0 VM RESTART) ---"

# 1A. Set all running vmware-vmx to BelowNormal immediately
$bnCnt = 0
foreach ($vp in @(Get-Process -Name "vmware-vmx" -EA SilentlyContinue)) {
    try { $vp.PriorityClass = [System.Diagnostics.ProcessPriorityClass]::BelowNormal; $bnCnt++ } catch {}
}
Log "  [OK] Set $bnCnt live vmware-vmx.exe -> PriorityClass=BelowNormal"

# 1B. Disable heavy background services + GoogleUpdater services (backup JSON first)
$svcNames = @("WSearch", "SysMain", "DiagTrack", "WerSvc", "wuauserv", "UsoSvc", "MapsBroker")
foreach ($gs in @(Get-Service -EA SilentlyContinue | Where-Object { $_.Name -match '^GoogleUpdater' })) {
    $svcNames += $gs.Name
}
$svcBak = @(); $svcDis = 0
foreach ($sn in ($svcNames | Select-Object -Unique)) {
    $svc = Get-Service -Name $sn -EA SilentlyContinue
    if ($svc) {
        $cim = Get-CimInstance Win32_Service -Filter "Name='$sn'" -EA SilentlyContinue
        $svcBak += [PSCustomObject]@{ Name=$sn; StartType=([string]$cim.StartMode); Status=([string]$svc.Status) }
        try {
            if ($svc.Status -eq "Running") { Stop-Service -Name $sn -Force -EA SilentlyContinue }
            Set-Service -Name $sn -StartupType Disabled -EA Stop
            $svcDis++
        } catch {}
    }
}
$svcBak | ConvertTo-Json -Depth 3 | Set-Content -LiteralPath (Join-Path $bakDir "services_before.json") -Encoding UTF8
foreach ($up in @(Get-Process -Name "updater" -EA SilentlyContinue)) { try { Stop-Process -Id $up.Id -Force -EA SilentlyContinue } catch {} }

# Lock Windows Update Anti-Reboot GPO
try {
    $auKey = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU"
    if (-not (Test-Path $auKey)) { New-Item -Path $auKey -Force | Out-Null }
    Set-ItemProperty -Path $auKey -Name "NoAutoUpdate" -Type DWord -Value 1 -Force
    Set-ItemProperty -Path $auKey -Name "AUOptions" -Type DWord -Value 2 -Force
    Set-ItemProperty -Path $auKey -Name "NoAutoRebootWithLoggedOnUsers" -Type DWord -Value 1 -Force
} catch {}
Log "  [OK] Services disabled: $svcDis/$($svcNames.Count) + Windows Update Auto-Reboot GPO locked."

# 1C. Visual Effects / GameDVR / BackgroundApps / Chrome-Edge Bg OFF (ClearType preserved!)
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
    $bgApps = "HKCU:\Software\Microsoft\Windows\CurrentVersion\BackgroundAccessApplications"
    if (-not (Test-Path $bgApps)) { New-Item -Path $bgApps -Force | Out-Null }
    Set-ItemProperty -LiteralPath $bgApps -Name "GlobalUserDisabled" -Value 1 -Type DWord -Force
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
    foreach ($pp in @("HKLM:\SOFTWARE\Policies\Google\Chrome","HKCU:\SOFTWARE\Policies\Google\Chrome")) {
        if (-not (Test-Path $pp)) { New-Item -Path $pp -Force | Out-Null }
        Set-ItemProperty -LiteralPath $pp -Name "BackgroundModeEnabled" -Value 0 -Type DWord -Force -EA SilentlyContinue
    }
    foreach ($pp in @("HKLM:\SOFTWARE\Policies\Microsoft\Edge","HKCU:\SOFTWARE\Policies\Microsoft\Edge")) {
        if (-not (Test-Path $pp)) { New-Item -Path $pp -Force | Out-Null }
        Set-ItemProperty -LiteralPath $pp -Name "BackgroundModeEnabled" -Value 0 -Type DWord -Force -EA SilentlyContinue
        Set-ItemProperty -LiteralPath $pp -Name "StartupBoostEnabled" -Value 0 -Type DWord -Force -EA SilentlyContinue
    }
    Log "  [OK] Visual effects, GameDVR, BackgroundApps, Chrome/Edge bg OFF (ClearType preserved)."
} catch {}

# 1D. Power Plan + NIC Eco/SpeedDuplex (-NoRestart!)
try {
    powercfg /setacvalueindex SCHEME_CURRENT SUB_PROCESSOR PROCTHROTTLEMIN 100 2>$null | Out-Null
    powercfg /setacvalueindex SCHEME_CURRENT SUB_PROCESSOR PROCTHROTTLEMAX 100 2>$null | Out-Null
    powercfg /change standby-timeout-ac 0 2>$null | Out-Null
    powercfg /change hibernate-timeout-ac 0 2>$null | Out-Null
    powercfg /change disk-timeout-ac 0 2>$null | Out-Null
    powercfg /change monitor-timeout-ac 0 2>$null | Out-Null
    powercfg /setacvalueindex SCHEME_CURRENT 2a737441-1930-4402-8d77-b2bebba308a3 48e6b7a6-50f5-4782-a5d4-53bb8f07e226 0 2>$null | Out-Null
    powercfg /setacvalueindex SCHEME_CURRENT 501a4d13-42af-4429-9fd1-a8218c268e20 ee12f906-d277-404b-b6da-e5fa1a576df5 0 2>$null | Out-Null
    powercfg /setactive SCHEME_CURRENT 2>$null | Out-Null
    Log "  [OK] Power Plan locked (CPU 100%, Sleep/Disk/USB/PCIe PowerSave OFF)."
} catch {}

try {
    $nic = Get-NetAdapter -EA SilentlyContinue | Where-Object { $_.Status -eq 'Up' -and $_.InterfaceDescription -notmatch 'VMware|Virtual|Loopback|TAP|VPN' } | Select-Object -First 1
    if ($nic) {
        $advNic = Get-NetAdapterAdvancedProperty -Name $nic.Name -EA SilentlyContinue
        $ch = @()
        foreach ($kw in @('*EEE','EnableGreenEthernet','PowerSavingMode','AdvancedEEE','GigaLite','EEELinkAdvertisement','ULPMode')) {
            $prop = $advNic | Where-Object { $_.RegistryKeyword -eq $kw } | Select-Object -First 1
            if ($prop -and $prop.DisplayValue -match 'Enabled|On|1') {
                Set-NetAdapterAdvancedProperty -Name $nic.Name -RegistryKeyword $kw -RegistryValue "0" -NoRestart -EA SilentlyContinue
                $ch += "$kw=0"
            }
        }
        $spd = $advNic | Where-Object { $_.RegistryKeyword -eq '*SpeedDuplex' } | Select-Object -First 1
        if ($spd) {
            Log "  NIC '$($nic.Name)' Speed=$($nic.LinkSpeed) | *SpeedDuplex=$($spd.DisplayValue) ($($spd.RegistryValue))"
            if ($spd.RegistryValue -ne "0") {
                Set-NetAdapterAdvancedProperty -Name $nic.Name -RegistryKeyword '*SpeedDuplex' -RegistryValue "0" -NoRestart -EA SilentlyContinue
                $ch += "SpeedDuplex=Auto"
            }
        }
        Log "  [OK] NIC tuned (-NoRestart): $(if($ch.Count -gt 0){$ch -join ', '}else{'no changes needed'})"
    }
} catch {}

# 1E. Cleanup safe junk + Standby Purge + TRIM
Log "`n--- [2/4] CLEANUP DUMPS/TEMP/LOGS/HIBERFIL + STANDBY PURGE + TRIM ---"
$freed = [long]0; $dmp=0; $olg=0; $tmp=0
function Rm-Safe([string]$fp) {
    try { $fi = Get-Item -LiteralPath $fp -Force -EA Stop; if (-not $fi.PSIsContainer) { $s=$fi.Length; Remove-Item -LiteralPath $fp -Force -EA Stop; return $s } } catch {}
    return [long]0
}
$vmRoot = Join-Path $docsDir "Virtual Machines"
if (Test-Path $vmRoot) {
    foreach ($sd in @(Get-ChildItem -LiteralPath $vmRoot -Directory -EA SilentlyContinue)) {
        foreach ($f in @(Get-ChildItem -LiteralPath $sd.FullName -File -EA SilentlyContinue)) {
            if ($f.Name -match '\.(dmp|core)$') { $b = Rm-Safe $f.FullName; if($b -gt 0){$freed+=$b;$dmp++} }
            elseif ($f.Name -match '^vmware-[1-9]\d*\.log$') { $b = Rm-Safe $f.FullName; if($b -gt 0){$freed+=$b;$olg++} }
        }
    }
}
$cut1d = (Get-Date).AddDays(-1)
foreach ($td in @($env:TEMP, "C:\Windows\Temp", "C:\Windows\Minidump", (Join-Path $env:LOCALAPPDATA "CrashDumps"))) {
    if ($td -and (Test-Path $td)) {
        foreach ($f in @(Get-ChildItem -LiteralPath $td -File -EA SilentlyContinue)) {
            if ($td -match 'dump' -or $f.LastWriteTime -lt $cut1d) { $b = Rm-Safe $f.FullName; if($b -gt 0){$freed+=$b;$tmp++} }
        }
    }
}
if (Test-Path "C:\Windows\SoftwareDistribution\Download") {
    foreach ($f in @(Get-ChildItem "C:\Windows\SoftwareDistribution\Download" -Recurse -File -EA SilentlyContinue)) { $b = Rm-Safe $f.FullName; if($b -gt 0){$freed+=$b;$tmp++} }
}
if (Test-Path "C:\hiberfil.sys") {
    $hs = (Get-Item "C:\hiberfil.sys" -Force -EA SilentlyContinue).Length
    powercfg /h off | Out-Null
    if (-not (Test-Path "C:\hiberfil.sys")) { $freed += $hs; Log ("  [OK] Hibernation OFF (freed {0:N2} GB)" -f ($hs/1GB)) }
}
try { Clear-RecycleBin -Force -EA SilentlyContinue } catch {}
$purgeRes = if ("Bc6MemOptNative" -as [type]) { [Bc6MemOptNative]::PurgeStandbyList() } else { "SKIP" }
try { Optimize-Volume -DriveLetter C -ReTrim -EA Stop | Out-Null; $trimRes="OK" } catch { $trimRes=$_.Exception.Message }
Log ("  [OK] Freed={0:N1}MB (Dmp={1}, OldLog={2}, Temp={3}) | Standby={4} | TRIM={5}" -f ($freed/1MB), $dmp, $olg, $tmp, $purgeRes, $trimRes)

# [3/4] PRE-DOWNLOAD NVIDIA 582.78 DCH WHQL INSTALLER WHILE VMs KEEP FARMING!
Log "`n--- [3/4] DOWNLOAD NVIDIA 582.78 DCH WHQL (870.5 MB) ---"
$nvDir = "C:\Temp\nv58278"
$nvExe = Join-Path $nvDir "582.78-desktop-win10-win11-64bit-international-dch-whql.exe"
$nvUrl = "https://us.download.nvidia.com/Windows/582.78/582.78-desktop-win10-win11-64bit-international-dch-whql.exe"
New-Item -ItemType Directory -Path $nvDir -Force | Out-Null

$needDl = $true
if (Test-Path -LiteralPath $nvExe) {
    $fi = Get-Item -LiteralPath $nvExe
    if ($fi.Length -gt 850MB) {
        $sig0 = Get-AuthenticodeSignature -LiteralPath $nvExe -EA SilentlyContinue
        if ($sig0 -and $sig0.Status -eq 'Valid') {
            Log "  [CACHE OK] Already downloaded & valid signature: $([math]::Round($fi.Length/1MB,1)) MB"
            $needDl = $false
        }
    }
}
if ($needDl) {
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $curl = "C:\Windows\System32\curl.exe"
    if (Test-Path $curl) {
        Log "  Downloading via curl.exe from us.download.nvidia.com..."
        $p = Start-Process -FilePath $curl -ArgumentList @("-L", "-f", "--retry", "3", "-sS", "-o", "`"$nvExe`"", "`"$nvUrl`"") -WindowStyle Hidden -PassThru -Wait
        Log "  curl exit=$($p.ExitCode) in $([math]::Round($sw.Elapsed.TotalSeconds,1))s"
    } else {
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        $wc = New-Object System.Net.WebClient
        try { $wc.DownloadFile($nvUrl, $nvExe) } finally { $wc.Dispose() }
        Log "  WebClient done in $([math]::Round($sw.Elapsed.TotalSeconds,1))s"
    }
}

if (-not (Test-Path -LiteralPath $nvExe)) {
    Log "  [ERROR] Download failed: file missing!"
    exit 1
}
$fi = Get-Item -LiteralPath $nvExe
$sig = Get-AuthenticodeSignature -LiteralPath $nvExe -EA SilentlyContinue
Log ("  File: {0:N1} MB ({1} bytes) | Signature={2} | Signer={3}" -f ($fi.Length/1MB), $fi.Length, $sig.Status, $sig.SignerCertificate.Subject)
if ($fi.Length -lt 850MB -or $sig.Status -ne 'Valid') {
    Log "  [ERROR] File incomplete or invalid signature!"
    exit 1
}

# [4/4] CHECK EXTRACTION TOOLS & EXTRACT CLEANLY TO C:\Temp\nv58278\ext (0 INSTALL YET!)
Log "`n--- [4/4] EXTRACT 582.78 PACKAGE FOR DISPLAY-DRIVER-ONLY INSTALL ---"
$extDir = Join-Path $nvDir "ext"
if (Test-Path $extDir) { Remove-Item -LiteralPath $extDir -Recurse -Force -EA SilentlyContinue }
New-Item -ItemType Directory -Path $extDir -Force | Out-Null

$extracted = $false
$sevenZ = @("C:\Program Files\7-Zip\7z.exe", "C:\Program Files (x86)\7-Zip\7z.exe") | Where-Object { Test-Path $_ } | Select-Object -First 1
$winRar = @("C:\Program Files\WinRAR\WinRAR.exe", "C:\Program Files (x86)\WinRAR\WinRAR.exe") | Where-Object { Test-Path $_ } | Select-Object -First 1
if ($sevenZ) {
    Log "  Extracting with 7z.exe..."
    $p = Start-Process -FilePath $sevenZ -ArgumentList @("x", "-y", "-o`"$extDir`"", "`"$nvExe`"") -WindowStyle Hidden -PassThru -Wait
    $extracted = (Test-Path (Join-Path $extDir "setup.exe"))
    Log "  7z exit=$($p.ExitCode) | setup.exe=$extracted"
} elseif ($winRar) {
    Log "  Extracting with WinRAR.exe..."
    $p = Start-Process -FilePath $winRar -ArgumentList @("x", "-ibck", "-y", "`"$nvExe`"", "`"$extDir\`"") -WindowStyle Hidden -PassThru -Wait
    $extracted = (Test-Path (Join-Path $extDir "setup.exe"))
    Log "  WinRAR exit=$($p.ExitCode) | setup.exe=$extracted"
} else {
    Log "  No 7z/WinRAR found -> skipping SFX run while VMs are live (100% safe; Phase B will run installer after VMs stop!)."
}

if ($extracted) {
    $dirs = @(Get-ChildItem -LiteralPath $extDir -Directory -EA SilentlyContinue | Select-Object -ExpandProperty Name)
    Log "  [READY] Extracted folders: $($dirs -join ', ')"
} else {
    Log "  [INFO] Not pre-extracted (will use official silent installer + strip NvApp/FrameView via NVI2 in Phase B)."
}
Log "  Running VMs still intact: $(@(Get-Process -Name 'vmware-vmx' -EA SilentlyContinue).Count)"
Log "=== BC6_PREP_NV58278_AND_HOST_OPT DONE ==="
exit 0
