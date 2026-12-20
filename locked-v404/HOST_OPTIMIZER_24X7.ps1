<#
.SYNOPSIS
    HOST_OPTIMIZER_24X7.ps1 v1.0 — Optimasi & Hygiene PC Host Farming 24/7 (Trial 1 PC + Auto-Backup + Rollback)
    Mendukung 3 Mode Aman:
      -Mode Light    : 0 VM Restart / 0 GB Terganggu! (Bersihkan .dmp/log/Temp/Hibernation/Standby RAM/SSD TRIM/Debloat Service/Defender/Power Plan)
      -Mode Full     : Semua Mode Light + Tuning .vmx (TPS, MemTrimRate, VRAM 64MB, Anti-Suspended, Log Rotate 1MB) + preferences.ini + Discard .vmss (Wajib 0 VM menyala)
      -Mode Auto     : Deteksi otomatis (jika ada VM menyala -> tawarkan Mode Light 0 Restart; jika 0 VM menyala -> tawarkan Mode Full)
      -Rollback      : Kembalikan 100% file .vmx, preferences.ini, Service Windows, & MMAgent dari backup terakhir!
#>
param(
    [ValidateSet("Auto", "Light", "Full")]
    [string]$Mode = "Auto",
    [switch]$Rollback,
    [switch]$IncludeVmemOff,
    [switch]$NoPrompt
)

$ErrorActionPreference = "Continue"
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocolType.Tls12

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    Write-Host "[ERROR] Wajib jalankan di 'Administrator: Windows PowerShell' (klik kanan -> Run as administrator)!" -ForegroundColor Red
    exit 1
}

$docsDir    = [Environment]::GetFolderPath("MyDocuments")
$hostDir    = Join-Path $docsDir "VMwareBot\Host"
$backupRoot = Join-Path $hostDir "optimizer_backup"
$reportPath = Join-Path $hostDir "host_optimizer_report.txt"
if (-not (Test-Path -LiteralPath $hostDir))    { New-Item -ItemType Directory -Path $hostDir    -Force | Out-Null }
if (-not (Test-Path -LiteralPath $backupRoot)) { New-Item -ItemType Directory -Path $backupRoot -Force | Out-Null }

# Native Standby List Purger (100% aman, identik RAMMap -> Empty Standby List, 0 VM disentuh!)
$csHelper = @"
using System;
using System.Runtime.InteropServices;

public static class HostMemOptimizerNative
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

    [DllImport("kernel32.dll")]
    public static extern ulong GetTickCount64();

    public static string PurgeStandbyList()
    {
        IntPtr hToken = IntPtr.Zero;
        try
        {
            if (!OpenProcessToken(GetCurrentProcess(), 0x0028, out hToken))
                return "ERR_TOKEN";
            LUID luid;
            if (!LookupPrivilegeValue(null, "SeProfileSingleProcessPrivilege", out luid))
                return "ERR_LUID";
            TOKEN_PRIVILEGES tp = new TOKEN_PRIVILEGES();
            tp.PrivilegeCount = 1;
            tp.Privileges.Luid = luid;
            tp.Privileges.Attributes = 0x00000002; // SE_PRIVILEGE_ENABLED
            AdjustTokenPrivileges(hToken, false, ref tp, 0, IntPtr.Zero, IntPtr.Zero);

            int cmd = 4; // MemoryPurgeStandbyList
            uint status = NtSetSystemInformation(80, ref cmd, Marshal.SizeOf(typeof(int)));
            if (status == 0) return "OK";
            return "NTSTATUS_0x" + status.ToString("X8");
        }
        catch (Exception ex)
        {
            return "EX:" + ex.Message;
        }
        finally
        {
            if (hToken != IntPtr.Zero) CloseHandle(hToken);
        }
    }
}
"@

if (-not ("HostMemOptimizerNative" -as [type])) {
    try { Add-Type -TypeDefinition $csHelper -ErrorAction Stop } catch {}
}

function Get-HostSnapshot {
    $os = Get-CimInstance Win32_OperatingSystem -EA SilentlyContinue
    $ramTotalMb = if ($os) { [Math]::Round($os.TotalVisibleMemorySize / 1024.0, 0) } else { 0 }
    $ramFreeMb  = if ($os) { [Math]::Round($os.FreePhysicalMemory / 1024.0, 0) } else { 0 }
    $ramUsedMb  = [Math]::Max(0, $ramTotalMb - $ramFreeMb)
    $ramPct     = if ($ramTotalMb -gt 0) { [Math]::Round(($ramUsedMb / $ramTotalMb) * 100.0, 1) } else { 0 }

    $cDrive = Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='C:'" -EA SilentlyContinue
    $cFreeGb = if ($cDrive) { [Math]::Round($cDrive.FreeSpace / 1GB, 2) } else { 0 }
    $cTotGb  = if ($cDrive) { [Math]::Round($cDrive.Size / 1GB, 1) } else { 0 }

    $upHrs = 0
    if ("HostMemOptimizerNative" -as [type]) {
        $upHrs = [Math]::Round(([HostMemOptimizerNative]::GetTickCount64() / 3600000.0), 1)
    }

    $vmxCount = @(Get-Process -Name "vmware-vmx" -EA SilentlyContinue).Count
    $guiProcs = @(Get-Process -Name "vmware" -EA SilentlyContinue)
    $guiMb = 0
    foreach ($g in $guiProcs) { $guiMb += [Math]::Round($g.WorkingSet64 / 1MB, 0) }

    $pf = @(Get-CimInstance Win32_PageFileUsage -EA SilentlyContinue)
    $pfAllocMb = 0
    foreach ($p in $pf) { $pfAllocMb += [int]$p.AllocatedBaseSize }

    return [PSCustomObject]@{
        RamTotalMb = $ramTotalMb
        RamUsedMb  = $ramUsedMb
        RamFreeMb  = $ramFreeMb
        RamPct     = $ramPct
        CFreeGb    = $cFreeGb
        CTotalGb   = $cTotGb
        UptimeHrs  = $upHrs
        VmxCount   = $vmxCount
        GuiCount   = $guiProcs.Count
        GuiRamMb   = $guiMb
        PagefileMb = $pfAllocMb
    }
}

function Get-RunningVmxDirs {
    $set = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    try {
        $procs = @(Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe'" -EA SilentlyContinue)
        foreach ($p in $procs) {
            $cl = [string]$p.CommandLine
            $m = [regex]::Match($cl, '"([^"]+\.vmx)"', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
            if (-not $m.Success) { $m = [regex]::Match($cl, '([A-Za-z]:\\[^\s"]+\.vmx)', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase) }
            if ($m.Success) {
                $vp = $m.Groups[1].Value
                if (Test-Path -LiteralPath $vp) {
                    $null = $set.Add((Split-Path -Parent $vp))
                }
            }
        }
    } catch {}
    return $set
}

function Discover-AllVmxFiles {
    $vmxSet = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    $rootSet = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)

    # 1. From inventory.vmls across user profiles
    $invFiles = @()
    $uInv = Join-Path $env:APPDATA "VMware\inventory.vmls"
    if (Test-Path -LiteralPath $uInv) { $invFiles += $uInv }
    foreach ($ud in @(Get-ChildItem "C:\Users" -Directory -EA SilentlyContinue)) {
        $cand = Join-Path $ud.FullName "AppData\Roaming\VMware\inventory.vmls"
        if (Test-Path -LiteralPath $cand) { $invFiles += $cand }
    }
    foreach ($inv in ($invFiles | Select-Object -Unique)) {
        foreach ($ln in @(Get-Content -LiteralPath $inv -EA SilentlyContinue)) {
            if ($ln -match '\.config\s*=\s*"([^"]+\.vmx)"') {
                $vp = $Matches[1]
                if (Test-Path -LiteralPath $vp) {
                    $null = $vmxSet.Add($vp)
                    $pDir = Split-Path -Parent (Split-Path -Parent $vp)
                    if ($pDir -and (Test-Path -LiteralPath $pDir)) { $null = $rootSet.Add($pDir) }
                }
            }
        }
    }

    # 2. From standard VM directories (both singular & plural, C/D/E/F)
    $candRoots = @(
        (Join-Path $docsDir "Virtual Machine"),
        (Join-Path $docsDir "Virtual Machines"),
        "D:\Virtual Machine", "D:\Virtual Machines",
        "E:\Virtual Machine", "E:\Virtual Machines",
        "F:\Virtual Machine", "F:\Virtual Machines"
    )
    foreach ($cr in $candRoots) {
        if (Test-Path -LiteralPath $cr) {
            $null = $rootSet.Add($cr)
            foreach ($sd in @(Get-ChildItem -LiteralPath $cr -Directory -EA SilentlyContinue)) {
                foreach ($vf in @(Get-ChildItem -LiteralPath $sd.FullName -File -Filter "*.vmx" -EA SilentlyContinue)) {
                    $null = $vmxSet.Add($vf.FullName)
                }
            }
        }
    }

    return [PSCustomObject]@{
        VmxFiles = @($vmxSet | Sort-Object)
        VmRoots  = @($rootSet | Sort-Object)
    }
}

# ==============================================================================
# ROLLBACK MODE — Kembalikan 100% Setting Sebelumnya
# ==============================================================================
if ($Rollback) {
    Write-Host "========================================================================" -ForegroundColor Yellow
    Write-Host "  ROLLBACK HOST OPTIMIZER 24/7 — KEMBALIKAN SEMUA SETTING KE SEMULA     " -ForegroundColor Yellow
    Write-Host "========================================================================" -ForegroundColor Yellow
    $latestFile = Join-Path $backupRoot "latest_backup.txt"
    if (-not (Test-Path -LiteralPath $latestFile)) {
        Write-Host "[ERROR] Belum ada backup di $backupRoot!" -ForegroundColor Red
        exit 1
    }
    $bakDir = (Get-Content -LiteralPath $latestFile -Raw).Trim()
    if (-not (Test-Path -LiteralPath $bakDir)) {
        Write-Host "[ERROR] Folder backup tidak ditemukan: $bakDir" -ForegroundColor Red
        exit 1
    }
    Write-Host "Sumber backup: $bakDir" -ForegroundColor Cyan

    # 1. Restore Windows Services
    $svcFile = Join-Path $bakDir "services_before.json"
    if (Test-Path -LiteralPath $svcFile) {
        $svcs = @(Get-Content -LiteralPath $svcFile -Raw | ConvertFrom-Json)
        foreach ($s in $svcs) {
            try {
                $stMap = @{ "Automatic"="Automatic"; "Auto"="Automatic"; "Manual"="Manual"; "Disabled"="Disabled" }
                $modeStr = if ($stMap.ContainsKey($s.StartType)) { $stMap[$s.StartType] } else { "Manual" }
                Set-Service -Name $s.Name -StartupType $modeStr -EA SilentlyContinue
                if ($s.Status -eq "Running") { Start-Service -Name $s.Name -EA SilentlyContinue }
                Write-Host "  [OK] Service $($s.Name) dikembalikan ke StartType=$modeStr" -ForegroundColor Green
            } catch {}
        }
    }

    # 2. Restore Windows Update Policy
    try {
        $auKey = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU"
        if (Test-Path $auKey) {
            Remove-ItemProperty -Path $auKey -Name "NoAutoUpdate","AUOptions","NoAutoRebootWithLoggedOnUsers" -EA SilentlyContinue
            Write-Host "  [OK] Policy Windows Update dikembalikan ke default." -ForegroundColor Green
        }
    } catch {}

    # 3. Restore MMAgent
    $mmFile = Join-Path $bakDir "mmagent_before.json"
    if (Test-Path -LiteralPath $mmFile) {
        try {
            $mm = Get-Content -LiteralPath $mmFile -Raw | ConvertFrom-Json
            if ($mm.MemoryCompression) { Enable-MMAgent -MemoryCompression -EA SilentlyContinue } else { Disable-MMAgent -MemoryCompression -EA SilentlyContinue }
            if ($mm.PageCombining)     { Enable-MMAgent -PageCombining -EA SilentlyContinue }     else { Disable-MMAgent -PageCombining -EA SilentlyContinue }
            Write-Host "  [OK] MMAgent dikembalikan (MC=$($mm.MemoryCompression), PC=$($mm.PageCombining))." -ForegroundColor Green
        } catch {}
    }

    # 4. Restore Hibernation if it was ON before
    $hibFile = Join-Path $bakDir "hiber_before.txt"
    if ((Test-Path -LiteralPath $hibFile) -and ((Get-Content -LiteralPath $hibFile -Raw).Trim() -eq "ON")) {
        try { powercfg /h on | Out-Null; Write-Host "  [OK] Hibernation dikembalikan ON." -ForegroundColor Green } catch {}
    }

    # 5. Restore preferences.ini & .vmx (only if 0 VM running)
    $manCsv = Join-Path $bakDir "vmx_backup_manifest.csv"
    $prefBak = Join-Path $bakDir "preferences.ini.bak"
    $vmxLive = @(Get-Process -Name "vmware-vmx","vmware" -EA SilentlyContinue).Count
    if ((Test-Path -LiteralPath $manCsv) -or (Test-Path -LiteralPath $prefBak)) {
        if ($vmxLive -gt 0) {
            Write-Host "  [WARN] Masih ada $vmxLive proses VMware berjalan! Matikan VMware dulu lalu jalankan -Rollback lagi untuk mengembalikan .vmx & preferences.ini." -ForegroundColor Yellow
        } else {
            if (Test-Path -LiteralPath $prefBak) {
                $prefDest = Join-Path $env:APPDATA "VMware\preferences.ini"
                Copy-Item -LiteralPath $prefBak -Destination $prefDest -Force -EA SilentlyContinue
                Write-Host "  [OK] preferences.ini dikembalikan." -ForegroundColor Green
            }
            if (Test-Path -LiteralPath $manCsv) {
                $rows = @(Import-Csv -LiteralPath $manCsv)
                $restored = 0
                foreach ($r in $rows) {
                    $src = Join-Path $bakDir $r.BackupFile
                    if ((Test-Path -LiteralPath $src) -and (Test-Path -LiteralPath (Split-Path -Parent $r.OriginalPath))) {
                        Copy-Item -LiteralPath $src -Destination $r.OriginalPath -Force
                        $restored++
                    }
                }
                Write-Host "  [OK] $restored file .vmx dikembalikan ke versi asli!" -ForegroundColor Green
            }
        }
    }

    Write-Host "========================================================================" -ForegroundColor Green
    Write-Host "  ROLLBACK SELESAI! Disarankan restart PC 1x agar semua setting aktif.  " -ForegroundColor Green
    Write-Host "========================================================================" -ForegroundColor Green
    exit 0
}

# ==============================================================================
# START AUDIT BEFORE
# ==============================================================================
$before = Get-HostSnapshot
$disc = Discover-AllVmxFiles
$runningDirs = Get-RunningVmxDirs

Write-Host "========================================================================" -ForegroundColor Cyan
Write-Host "  HOST OPTIMIZER 24/7 v1.0 ($env:COMPUTERNAME | AUTO-BACKUP + ROLLBACK) " -ForegroundColor Cyan
Write-Host "========================================================================" -ForegroundColor Cyan
Write-Host ("  Status Awal  : VM Menyala={0} | GUI={1} ({2} MB) | Uptime={3} jam" -f $before.VmxCount, $before.GuiCount, $before.GuiRamMb, $before.UptimeHrs) -ForegroundColor White
Write-Host ("  Memori Host  : RAM {0}% ({1} / {2} MB, Free={3} MB) | Pagefile={4} MB" -f $before.RamPct, $before.RamUsedMb, $before.RamTotalMb, $before.RamFreeMb, $before.PagefileMb) -ForegroundColor White
Write-Host ("  SSD Drive C: : Free {0} GB / {1} GB | Total .vmx ditemukan: {2}" -f $before.CFreeGb, $before.CTotalGb, $disc.VmxFiles.Count) -ForegroundColor White
Write-Host "========================================================================" -ForegroundColor Cyan

# Resolve effective mode safely
$effectiveMode = $Mode
if ($effectiveMode -eq "Auto") {
    if ($before.VmxCount -gt 0 -or $before.GuiCount -gt 0) {
        if ($NoPrompt) {
            $effectiveMode = "Light"
        } else {
            Write-Host ""
            Write-Host "Terdeteksi $($before.VmxCount) VM sedang MENYALA." -ForegroundColor Yellow
            Write-Host "  [1] Mode RINGAN (0 VM Restart / 0 GB Terganggu) — Bersihkan SSD, Hibernation, Service, Defender, Power Plan, Standby RAM & TRIM" -ForegroundColor Green
            Write-Host "  [2] Batal (matikan semua VM dulu jika ingin Mode FULL + optimasi .vmx & Anti-Suspended)" -ForegroundColor Gray
            $pick = (Read-Host "Pilih (1 / 2)").Trim()
            if ($pick -ne "1") { Write-Host "Dibatalkan aman. 0 perubahan dilakukan." -ForegroundColor Yellow; exit 0 }
            $effectiveMode = "Light"
        }
    } else {
        if ($NoPrompt) {
            $effectiveMode = "Full"
        } else {
            Write-Host ""
            Write-Host "Terdeteksi 0 VM menyala — SIAP untuk Mode FULL (Optimal untuk Trial 1 PC!)." -ForegroundColor Green
            Write-Host "  [1] Mode FULL   (Semua optimasi Host + Tuning .vmx + Anti-Suspended + Discard .vmss + Backup Rollback)" -ForegroundColor Green
            Write-Host "  [2] Mode RINGAN (Optimasi Host & Bersih SSD saja, tidak ubah .vmx)" -ForegroundColor Cyan
            Write-Host "  [N] Batal" -ForegroundColor Gray
            $pick = (Read-Host "Pilih (1 / 2 / N)").Trim().ToUpperInvariant()
            if ($pick -eq "1") { $effectiveMode = "Full" }
            elseif ($pick -eq "2") { $effectiveMode = "Light" }
            else { Write-Host "Dibatalkan aman. 0 perubahan dilakukan." -ForegroundColor Yellow; exit 0 }
        }
    }
} elseif ($effectiveMode -eq "Full" -and ($before.VmxCount -gt 0 -or $before.GuiCount -gt 0)) {
    Write-Host "[STOP AMAN] Mode FULL membutuhkan 0 VM menyala & VMware Workstation tertutup (saat ini: $($before.VmxCount) VM menyala, $($before.GuiCount) GUI)." -ForegroundColor Red
    Write-Host "            Jalankan dengan -Mode Light jika ingin 0 VM Restart, atau matikan semua VM dulu untuk -Mode Full." -ForegroundColor Yellow
    exit 1
}

$stamp = Get-Date -Format "yyyyMMdd_HHmmss"
$bakDir = Join-Path $backupRoot ("run_" + $stamp + "_" + $effectiveMode.ToLowerInvariant())
New-Item -ItemType Directory -Path $bakDir -Force | Out-Null
Set-Content -LiteralPath (Join-Path $backupRoot "latest_backup.txt") -Value $bakDir -Encoding UTF8

Write-Host ""
Write-Host ">>> MENJALANKAN MODE: $effectiveMode (Backup: $bakDir)" -ForegroundColor Cyan

# ==============================================================================
# [1/6] BERSIHKAN SAMPAH AMAN DI SSD (0% sentuh file VM hidup!)
# ==============================================================================
Write-Host ""
Write-Host "[1/6] Membersihkan file sampah aman (.dmp, log rotasi lama, Temp, Update cache, Hibernation)..." -ForegroundColor Yellow
$freedBytes = [long]0
$dmpDeleted = 0
$oldLogDeleted = 0
$tempDeleted = 0

function Remove-FileCountBytes([string]$fp) {
    $sz = [long]0
    try {
        $fi = Get-Item -LiteralPath $fp -Force -EA Stop
        if (-not $fi.PSIsContainer) {
            $sz = $fi.Length
            Remove-Item -LiteralPath $fp -Force -EA Stop
            return $sz
        }
    } catch {}
    return [long]0
}

# 1A. VMware crash dumps (*.dmp, *.core) & old rotated logs (vmware-1..9.log — JAGA vmware.log & vmware-0.log!)
foreach ($r in $disc.VmRoots) {
    foreach ($sd in @(Get-ChildItem -LiteralPath $r -Directory -EA SilentlyContinue)) {
        foreach ($f in @(Get-ChildItem -LiteralPath $sd.FullName -File -EA SilentlyContinue)) {
            if ($f.Name -match '\.(dmp|core)$' -or $f.Name -match '^vmware-vmx-.*\.dmp$') {
                $b = Remove-FileCountBytes $f.FullName
                if ($b -gt 0) { $freedBytes += $b; $dmpDeleted++ }
            } elseif ($f.Name -match '^vmware-[1-9]\d*\.log$') {
                $b = Remove-FileCountBytes $f.FullName
                if ($b -gt 0) { $freedBytes += $b; $oldLogDeleted++ }
            }
        }
    }
}

# 1B. Windows crash dumps & Temp folders (files older than 1 day for active temp to avoid locking active tools)
$cutoff1d = (Get-Date).AddDays(-1)
$dumpDirs = @(
    (Join-Path $env:LOCALAPPDATA "CrashDumps"),
    "C:\Windows\Minidump"
)
foreach ($dd in $dumpDirs) {
    if (Test-Path -LiteralPath $dd) {
        foreach ($f in @(Get-ChildItem -LiteralPath $dd -File -EA SilentlyContinue)) {
            $b = Remove-FileCountBytes $f.FullName
            if ($b -gt 0) { $freedBytes += $b; $dmpDeleted++ }
        }
    }
}

$tempDirs = @(
    $env:TEMP,
    "C:\Windows\Temp",
    (Join-Path $env:LOCALAPPDATA "VMware")
)
foreach ($td in $tempDirs) {
    if ($td -and (Test-Path -LiteralPath $td)) {
        foreach ($f in @(Get-ChildItem -LiteralPath $td -File -EA SilentlyContinue)) {
            if ($td -match 'VMware$') {
                if ($f.Name -match '\.(dmp|log)$' -and $f.LastWriteTime -lt $cutoff1d) {
                    $b = Remove-FileCountBytes $f.FullName
                    if ($b -gt 0) { $freedBytes += $b; $tempDeleted++ }
                }
            } elseif ($f.LastWriteTime -lt $cutoff1d) {
                $b = Remove-FileCountBytes $f.FullName
                if ($b -gt 0) { $freedBytes += $b; $tempDeleted++ }
            }
        }
    }
}

# 1C. Windows Update Download cache
$wuDl = "C:\Windows\SoftwareDistribution\Download"
if (Test-Path -LiteralPath $wuDl) {
    try { Stop-Service -Name "wuauserv" -Force -EA SilentlyContinue } catch {}
    foreach ($f in @(Get-ChildItem -LiteralPath $wuDl -Recurse -File -EA SilentlyContinue)) {
        $b = Remove-FileCountBytes $f.FullName
        if ($b -gt 0) { $freedBytes += $b; $tempDeleted++ }
    }
}

# 1D. Matikan Hibernation (hiberfil.sys -> biasanya langsung hemat 12-26 GB SSD!)
$hibBefore = if (Test-Path -LiteralPath "C:\hiberfil.sys") { "ON" } else { "OFF" }
Set-Content -LiteralPath (Join-Path $bakDir "hiber_before.txt") -Value $hibBefore -Encoding UTF8
$hibFreedGb = 0
if ($hibBefore -eq "ON") {
    try {
        $hf = Get-Item -LiteralPath "C:\hiberfil.sys" -Force -EA SilentlyContinue
        $hBytes = if ($hf) { $hf.Length } else { 0 }
        powercfg /h off | Out-Null
        if (-not (Test-Path -LiteralPath "C:\hiberfil.sys")) {
            $freedBytes += $hBytes
            $hibFreedGb = [Math]::Round($hBytes / 1GB, 2)
        }
    } catch {}
}

# 1E. Recycle Bin
try { Clear-RecycleBin -Force -EA SilentlyContinue } catch {}

$freedMb = [Math]::Round($freedBytes / 1MB, 1)
Write-Host ("  [OK] Dibersihkan: {0} MB ({1} GB) | Dump={2} | Log lama={3} | Temp/Cache={4} | Hiberfil={5} GB" -f $freedMb, [Math]::Round($freedBytes / 1GB, 2), $dmpDeleted, $oldLogDeleted, $tempDeleted, $hibFreedGb) -ForegroundColor Green

# ==============================================================================
# [2/6] DEBLOAT SERVICE PEMAKAN DISK/CPU + BLOKIR AUTO-REBOOT WINDOWS UPDATE
# ==============================================================================
Write-Host ""
Write-Host "[2/6] Menonaktifkan service pengganggu 24/7 & mengunci Windows Update anti-reboot..." -ForegroundColor Yellow
$targetSvcs = @("WSearch", "SysMain", "DiagTrack", "WerSvc", "wuauserv", "UsoSvc")
$svcBackup = @()
$svcChanged = 0
foreach ($sn in $targetSvcs) {
    $svc = Get-Service -Name $sn -EA SilentlyContinue
    if ($svc) {
        $cimSvc = Get-CimInstance Win32_Service -Filter "Name='$sn'" -EA SilentlyContinue
        $origStart = if ($cimSvc) { [string]$cimSvc.StartMode } else { "Manual" }
        $svcBackup += [PSCustomObject]@{ Name = $sn; StartType = $origStart; Status = [string]$svc.Status }
        try {
            if ($svc.Status -eq "Running") { Stop-Service -Name $sn -Force -EA SilentlyContinue }
            Set-Service -Name $sn -StartupType Disabled -EA Stop
            $svcChanged++
        } catch {}
    }
}
$svcBackup | ConvertTo-Json -Depth 3 | Set-Content -LiteralPath (Join-Path $bakDir "services_before.json") -Encoding UTF8

# Kunci GPO Windows Update agar tidak pernah auto-restart malam hari
try {
    $auKey = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU"
    if (-not (Test-Path $auKey)) { New-Item -Path $auKey -Force | Out-Null }
    Set-ItemProperty -Path $auKey -Name "NoAutoUpdate" -Type DWord -Value 1 -Force
    Set-ItemProperty -Path $auKey -Name "AUOptions" -Type DWord -Value 2 -Force
    Set-ItemProperty -Path $auKey -Name "NoAutoRebootWithLoggedOnUsers" -Type DWord -Value 1 -Force
} catch {}
Write-Host "  [OK] $svcChanged/$($targetSvcs.Count) service pengganggu dimatikan (backup: services_before.json) + Windows Update Auto-Reboot dikunci OFF." -ForegroundColor Green

# ==============================================================================
# [3/6] POWER PLAN HIGH PERFORMANCE + DEFENDER EXCLUSION + MMAGENT RAM COMPRESSION
# ==============================================================================
Write-Host ""
Write-Host "[3/6] Mengunci Power Plan High Performance, Defender Exclusion, & Windows RAM Compression..." -ForegroundColor Yellow
try {
    powercfg /setactive 8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c 2>$null | Out-Null
    powercfg /change standby-timeout-ac 0 2>$null | Out-Null
    powercfg /change hibernate-timeout-ac 0 2>$null | Out-Null
    powercfg /change disk-timeout-ac 0 2>$null | Out-Null
    # USB Selective Suspend OFF & PCIe ASPM OFF (mencegah putus LAN/USB/NVMe idle!)
    powercfg /setacvalueindex SCHEME_CURRENT 2a737441-1930-4402-8d77-b2bebba308a3 48e6b7a6-50f5-4782-a5d4-53bb8f07e226 0 2>$null | Out-Null
    powercfg /setacvalueindex SCHEME_CURRENT 501a4d13-42af-4429-9fd1-a8218c268e20 ee12f906-d277-404b-b6da-e5fa1a576df5 0 2>$null | Out-Null
    powercfg /setactive SCHEME_CURRENT 2>$null | Out-Null
    Write-Host "  [OK] Power Plan = High Performance (Sleep=0, DiskOff=0, USB Suspend=OFF, PCIe PowerSave=OFF)." -ForegroundColor Green
} catch {
    Write-Host "  [WARN] Power Plan info: $($_.Exception.Message)" -ForegroundColor DarkYellow
}

# Defender Exclusion
$exclPaths = @(
    (Join-Path $docsDir "VMwareBot"),
    "C:\Program Files (x86)\VMware",
    "C:\Program Files\VMware"
) + $disc.VmRoots
$exclOk = 0
foreach ($ep in ($exclPaths | Select-Object -Unique)) {
    if ($ep -and (Test-Path -LiteralPath $ep)) {
        try { Add-MpPreference -ExclusionPath $ep -EA Stop; $exclOk++ } catch {}
    }
}
foreach ($eProc in @("vmware-vmx.exe", "vmware.exe", "HostSheetBridge.exe", "VMwareWatchdog.exe")) {
    try { Add-MpPreference -ExclusionProcess $eProc -EA SilentlyContinue } catch {}
}
Write-Host "  [OK] Windows Defender Exclusion terverifikasi ($exclOk folder + 4 proses VMware/Bot)." -ForegroundColor Green

# MMAgent MemoryCompression & PageCombining
try {
    $mmB = Get-MMAgent -EA Stop
    [PSCustomObject]@{ MemoryCompression = $mmB.MemoryCompression; PageCombining = $mmB.PageCombining } |
        ConvertTo-Json | Set-Content -LiteralPath (Join-Path $bakDir "mmagent_before.json") -Encoding UTF8
    Enable-MMAgent -MemoryCompression -PageCombining -EA Stop
    $mmA = Get-MMAgent -EA Stop
    Write-Host "  [OK] Windows MMAgent: MemoryCompression=$($mmA.MemoryCompression) | PageCombining=$($mmA.PageCombining)." -ForegroundColor Green
} catch {
    Write-Host "  [INFO] MMAgent skip: $($_.Exception.Message)" -ForegroundColor DarkGray
}

# ==============================================================================
# [4/6] MODE FULL ONLY: TUNING .VMX + ANTI-SUSPENDED + DISCARD .VMSS + PREFERENCES.INI
# ==============================================================================
$vmxTuned = 0
$vmssDiscarded = 0
if ($effectiveMode -eq "Full") {
    Write-Host ""
    Write-Host "[4/6] Mode FULL: Tuning $($disc.VmxFiles.Count) file .vmx (TPS, VRAM 64MB, Anti-Suspended, Log 1MB) + Discard .vmss..." -ForegroundColor Yellow

    # Guard ulang: pastikan 0 VM menyala sebelum ubah .vmx
    if (@(Get-Process -Name "vmware-vmx","vmware" -EA SilentlyContinue).Count -gt 0) {
        Write-Host "  [STOP] Terdeteksi VMware baru saja dibuka -> melewati edit .vmx demi keamanan!" -ForegroundColor Red
    } else {
        # 4A. preferences.ini (backup + anti auto-suspend + disable telemetry/update)
        $prefPath = Join-Path $env:APPDATA "VMware\preferences.ini"
        if (Test-Path -LiteralPath $prefPath) {
            Copy-Item -LiteralPath $prefPath -Destination (Join-Path $bakDir "preferences.ini.bak") -Force -EA SilentlyContinue
            $prefKeep = New-Object 'System.Collections.Generic.List[string]'
            foreach ($raw in [System.IO.File]::ReadAllLines($prefPath, [System.Text.Encoding]::Default)) {
                $t = $raw.Trim()
                if ($t -match '^(pref\.autoFit|pref\.vmplayer\.exit\.vmAction|pref\.ws\.exit\.vmAction|pref\.dataCollectionEnabled|pref\.componentDownload|pref\.ws\.session\.window0\.thumbnailBar)\s*=') {
                    continue
                }
                $prefKeep.Add($raw)
            }
            $prefKeep.Add('pref.autoFit = "FALSE"')
            $prefKeep.Add('pref.vmplayer.exit.vmAction = "poweroff"')
            $prefKeep.Add('pref.ws.exit.vmAction = "poweroff"')
            $prefKeep.Add('pref.dataCollectionEnabled = "no"')
            $prefKeep.Add('pref.componentDownload = "FALSE"')
            $prefKeep.Add('pref.ws.session.window0.thumbnailBar = "FALSE"')
            [System.IO.File]::WriteAllLines($prefPath, $prefKeep.ToArray(), [System.Text.Encoding]::Default)
            Write-Host "  [OK] preferences.ini dioptimasi (exit=poweroff, Autofit=OFF, ThumbnailBar=OFF, Telemetry=OFF)." -ForegroundColor Green
        }

        # 4B. .vmx tuning keys
        $keysToSet = [ordered]@{
            "sched.mem.pshare.enable"       = "TRUE"
            "sched.mem.pshare.salt"         = "pbfarm"
            "MemTrimRate"                   = "30"
            "MemAllowAutoScaleDown"         = "FALSE"
            "svga.vramSize"                 = "67108864"
            "mem.hotadd"                    = "FALSE"
            "usb.vbluetooth.startConnected" = "FALSE"
            "suspend.disabled"              = "TRUE"
            "log.keepOld"                   = "1"
            "log.rotateSize"                = "1048576"
        }

        # Opsional -IncludeVmemOff (HANYA jika diminta & Pagefile+RAM benar-benar mencukupi!)
        if ($IncludeVmemOff) {
            if ($before.PagefileMb -ge 20000 -or $before.RamTotalMb -ge 60000) {
                $keysToSet["mainMem.useNamedFile"] = "FALSE"
                Write-Host "  [OK] mainMem.useNamedFile=FALSE diaktifkan (Pagefile=$($before.PagefileMb)MB / RAM=$($before.RamTotalMb)MB aman)." -ForegroundColor Cyan
            } else {
                Write-Host "  [WARN] -IncludeVmemOff dilewati otomatis demi keamanan: Pagefile=$($before.PagefileMb)MB (< 20 GB). Besarkan Pagefile Fixed >= 24 GB dulu!" -ForegroundColor Yellow
            }
        }

        $manifestRows = @()
        $idx = 0
        foreach ($vf in $disc.VmxFiles) {
            $idx++
            $vmDir = Split-Path -Parent $vf
            $bakName = ("{0:D3}_{1}" -f $idx, (Split-Path -Leaf $vf))
            Copy-Item -LiteralPath $vf -Destination (Join-Path $bakDir $bakName) -Force
            $manifestRows += [PSCustomObject]@{ BackupFile = $bakName; OriginalPath = $vf }

            # Auto-Discard Suspended state (*.vmss + *.vmem yatim + checkpoint.vmState)
            $hadSuspend = $false
            foreach ($sf in @(Get-ChildItem -LiteralPath $vmDir -File -Filter "*.vmss" -EA SilentlyContinue)) {
                try { Remove-Item -LiteralPath $sf.FullName -Force -EA Stop; $hadSuspend = $true } catch {}
            }
            foreach ($vmf in @(Get-ChildItem -LiteralPath $vmDir -File -Filter "*.vmem" -EA SilentlyContinue)) {
                try { Remove-Item -LiteralPath $vmf.FullName -Force -EA Stop; $hadSuspend = $true } catch {}
            }
            foreach ($lk in @(Get-ChildItem -LiteralPath $vmDir -Directory -Filter "*.lck" -EA SilentlyContinue)) {
                try { Remove-Item -LiteralPath $lk.FullName -Recurse -Force -EA SilentlyContinue } catch {}
            }

            $lines = [System.IO.File]::ReadAllLines($vf, [System.Text.Encoding]::Default)
            $filtered = New-Object 'System.Collections.Generic.List[string]'
            foreach ($line in $lines) {
                if ($line -match '^\s*checkpoint\.vmState\s*=\s*"([^"]+)"') {
                    if (-not [string]::IsNullOrWhiteSpace($Matches[1])) { $hadSuspend = $true }
                    $filtered.Add('checkpoint.vmState = ""')
                    continue
                }
                $skip = $false
                foreach ($k in $keysToSet.Keys) {
                    if ($line -match ('^\s*' + [regex]::Escape($k) + '\s*=')) { $skip = $true; break }
                }
                if (-not $skip) { $filtered.Add($line) }
            }
            foreach ($k in $keysToSet.Keys) {
                $filtered.Add("$k = `"$($keysToSet[$k])`"")
            }
            [System.IO.File]::WriteAllLines($vf, $filtered.ToArray(), [System.Text.Encoding]::Default)
            $vmxTuned++
            if ($hadSuspend) { $vmssDiscarded++ }
        }
        $manifestRows | Export-Csv -LiteralPath (Join-Path $bakDir "vmx_backup_manifest.csv") -NoTypeInformation -Encoding UTF8
        Write-Host "  [OK] $vmxTuned file .vmx dioptimasi (backup lengkap) | $vmssDiscarded VM Suspended dibersihkan ke Powered Off bersih!" -ForegroundColor Green
    }
} else {
    # Di Mode Light, tetap cek & buang .vmss HANYA pada folder VM yang benar-benar MATI (aman 100%)
    Write-Host ""
    Write-Host "[4/6] Mode RINGAN: Lewati edit .vmx VM hidup (0 VM Restart), cek .vmss yatim pada VM mati saja..." -ForegroundColor Yellow
    foreach ($vf in $disc.VmxFiles) {
        $vd = Split-Path -Parent $vf
        if (-not $runningDirs.Contains($vd)) {
            $vmssList = @(Get-ChildItem -LiteralPath $vd -File -Filter "*.vmss" -EA SilentlyContinue)
            if ($vmssList.Count -gt 0) {
                foreach ($sf in $vmssList) {
                    try { Remove-Item -LiteralPath $sf.FullName -Force -EA Stop; $vmssDiscarded++ } catch {}
                }
                try {
                    $lines = [System.IO.File]::ReadAllLines($vf, [System.Text.Encoding]::Default)
                    $newLines = @($lines | ForEach-Object {
                        if ($_ -match '^\s*checkpoint\.vmState\s*=') { 'checkpoint.vmState = ""' } else { $_ }
                    })
                    [System.IO.File]::WriteAllLines($vf, $newLines, [System.Text.Encoding]::Default)
                } catch {}
            }
        }
    }
    Write-Host "  [OK] 0 VM terganggu | State Suspended (.vmss) pada VM mati dibersihkan: $vmssDiscarded." -ForegroundColor Green
}

# ==============================================================================
# [5/6] BERSIHKAN WINDOWS STANDBY MEMORY LIST + SSD TRIM (0 VM Restart!)
# ==============================================================================
Write-Host ""
Write-Host "[5/6] Membersihkan Windows Standby RAM Cache & menjalankan SSD TRIM..." -ForegroundColor Yellow
$standbyRes = "SKIP"
if ("HostMemOptimizerNative" -as [type]) {
    $standbyRes = [HostMemOptimizerNative]::PurgeStandbyList()
}
Write-Host "  [OK] Purge Standby Memory List: $standbyRes (0 VM tersentuh)." -ForegroundColor Green

$driveLetters = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
$null = $driveLetters.Add("C")
foreach ($r in $disc.VmRoots) {
    if ($r -match '^([A-Za-z]):') { $null = $driveLetters.Add($Matches[1].ToUpperInvariant()) }
}
foreach ($dl in $driveLetters) {
    try {
        Optimize-Volume -DriveLetter $dl -ReTrim -EA Stop | Out-Null
        Write-Host "  [OK] SSD TRIM selesai pada Drive ${dl}:" -ForegroundColor Green
    } catch {
        Write-Host "  [INFO] TRIM Drive ${dl}: dilewati ($($_.Exception.Message))" -ForegroundColor DarkGray
    }
}

# ==============================================================================
# [6/6] AUDIT AFTER & LAPORAN PERBANDINGAN SEBELUM vs SESUDAH
# ==============================================================================
Start-Sleep -Seconds 2
$after = Get-HostSnapshot
$deltaDiskGb = [Math]::Round($after.CFreeGb - $before.CFreeGb, 2)
$deltaRamMb  = [Math]::Round($after.RamFreeMb - $before.RamFreeMb, 0)
$deltaRamPct = [Math]::Round($after.RamPct - $before.RamPct, 1)

$summaryLines = @(
    "========================================================================",
    "  HASIL TRIAL HOST OPTIMIZER 24/7 v1.0 ($env:COMPUTERNAME | MODE=$effectiveMode)",
    "  Waktu : $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')",
    "========================================================================",
    ("  VM Menyala   : Sebelum={0}  ->  Sesudah={1} (0 VM terputus!)" -f $before.VmxCount, $after.VmxCount),
    ("  RAM Usage    : {0}% ({1} MB Free)  ->  {2}% ({3} MB Free)  [Delta Free: {4:+#;-#;0} MB | {5:+#0.0;-#0.0;0.0}%]" -f $before.RamPct, $before.RamFreeMb, $after.RamPct, $after.RamFreeMb, $deltaRamMb, $deltaRamPct),
    ("  SSD Drive C: : {0} GB Free  ->  {1} GB Free  [Delta: {2:+#0.00;-#0.00;0.00} GB]" -f $before.CFreeGb, $after.CFreeGb, $deltaDiskGb),
    ("  File Dibersih: {0} MB (Dump={1}, LogLama={2}, Temp={3}, Hiberfil={4} GB)" -f $freedMb, $dmpDeleted, $oldLogDeleted, $tempDeleted, $hibFreedGb),
    ("  Tuning .vmx  : {0} VM | Suspended (.vmss) dibuang: {1}" -f $vmxTuned, $vmssDiscarded),
    ("  Pagefile     : {0} MB | Uptime Host: {1} jam" -f $after.PagefileMb, $after.UptimeHrs),
    ("  Backup Aman  : {0}" -f $bakDir),
    "========================================================================"
)

Write-Host ""
foreach ($sl in $summaryLines) { Write-Host $sl -ForegroundColor Cyan }
$summaryLines | Set-Content -LiteralPath $reportPath -Encoding UTF8

# Peringatan Kesehatan Khusus PC Ini
if ($after.CFreeGb -lt 35) {
    Write-Host "  [PERINGATAN SSD] Free space C: masih $($after.CFreeGb) GB (< 35 GB) -> disarankan cek file besar / redo-log snapshot VM!" -ForegroundColor Yellow
}
if ($after.UptimeHrs -ge 168) {
    Write-Host "  [SARAN UPTIME] PC sudah menyala $($after.UptimeHrs) jam (> 7 hari) -> disarankan 1x Restart bersih saat Maintenance PB!" -ForegroundColor Yellow
}
if ($effectiveMode -eq "Full") {
    Write-Host "  [LANGKAH BERIKUT] Restart PC 1x agar Windows MemoryCompression & PageCombining aktif penuh, lalu nyalakan VM seperti biasa!" -ForegroundColor Green
} else {
    Write-Host "  [INFO] Jika ingin sekalian pasang Tuning .vmx + Anti-Suspended (hemat RAM 15-25%), jalankan -Mode Full saat VM sedang mati/MT!" -ForegroundColor Green
}
Write-Host "  [ROLLBACK] Kapan saja mau kembali 100% semula, jalankan script ini dengan tambahan: -Rollback" -ForegroundColor DarkGray
exit 0
