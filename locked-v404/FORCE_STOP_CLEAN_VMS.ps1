<#
.SYNOPSIS
    FORCE_STOP_CLEAN_VMS.ps1 v1.0 — Matikan Paksa & Deep Clear VMware (Tanpa Harus Maintenance!)
    Mengatasi SEMUA kasus VM nyangkut/trouble:
      - "Virtual machine ... is busy."
      - "The virtual machine appears to be in use" / "Take Ownership" / "Failed to lock the file"
      - VM terjebak Paused / Suspended (*.vmss + checkpoint.vmState)
      - VMware Workstation Not Responding / vmrun.exe hang / zombie vmware-vmx.exe
    100% AMAN untuk data & disk VM: TIDAK pernah menyentuh *.vmdk, *.nvram, *.vmsd, atau *Snapshot*!

    2 Mode:
      1) Mode Semua VM (default, tanpa -TargetVm): Matikan paksa semua VM + bersihkan seluruh .lck/.vmss/non-snapshot .vmem + cek service VMware.
      2) Mode Bedah 1 VM (-TargetVm "VMP 2" [-RestartAfter]): HANYA matikan paksa & clear 1 VM nyangkut itu tanpa mengganggu VM lain!
#>
param(
    [string]$TargetVm = "",
    [string]$TargetVmB64 = "",
    [switch]$RestartAfter,
    [switch]$SkipSoftStop,
    [switch]$NoShortcut
)

$ErrorActionPreference = "Continue"

if (-not $TargetVm -and $TargetVmB64) {
    try { $TargetVm = ([System.Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($TargetVmB64))).Trim() } catch {}
}
$TargetVm = $TargetVm.Trim()

function Resolve-Vmrun {
    foreach ($p in @(
        "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe",
        "C:\Program Files\VMware\VMware Workstation\vmrun.exe",
        "C:\Program Files (x86)\VMware\VMware VIX\vmrun.exe",
        "C:\Program Files\VMware\VMware VIX\vmrun.exe"
    )) {
        if (Test-Path -LiteralPath $p) { return $p }
    }
    return ""
}

# Win32 helper untuk menutup popup VMware yang nyangkut ("is busy", "Take Ownership", "Failed to lock", dll.)
if (-not ("PbVmPopupKiller" -as [type])) {
    try {
        Add-Type -TypeDefinition @"
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text;

public static class PbVmPopupKiller
{
    private delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lParam);
    [DllImport("user32.dll")] private static extern bool EnumWindows(EnumWindowsProc lpEnumFunc, IntPtr lParam);
    [DllImport("user32.dll")] private static extern bool EnumChildWindows(IntPtr hWndParent, EnumWindowsProc lpEnumFunc, IntPtr lParam);
    [DllImport("user32.dll")] private static extern bool IsWindowVisible(IntPtr hWnd);
    [DllImport("user32.dll")] private static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint lpdwProcessId);
    [DllImport("user32.dll", CharSet = CharSet.Auto)] private static extern int GetWindowText(IntPtr hWnd, StringBuilder lpString, int nMaxCount);
    [DllImport("user32.dll", CharSet = CharSet.Auto)] private static extern int GetClassName(IntPtr hWnd, StringBuilder lpClassName, int nMaxCount);
    [DllImport("user32.dll")] private static extern bool PostMessage(IntPtr hWnd, uint Msg, IntPtr wParam, IntPtr lParam);
    private const uint WM_CLOSE = 0x0010;
    private const uint BM_CLICK = 0x00F5;

    private static string GetText(IntPtr h)
    {
        StringBuilder sb = new StringBuilder(512);
        GetWindowText(h, sb, sb.Capacity);
        return sb.ToString();
    }
    private static string GetCls(IntPtr h)
    {
        StringBuilder sb = new StringBuilder(128);
        GetClassName(h, sb, sb.Capacity);
        return sb.ToString();
    }

    public static int DismissVmwarePopups(string filterKeyword)
    {
        int closed = 0;
        HashSet<uint> vmPids = new HashSet<uint>();
        foreach (string pn in new[] { "vmware", "vmware-vmx", "vmware-tray" })
        {
            try { foreach (Process p in Process.GetProcessesByName(pn)) vmPids.Add((uint)p.Id); } catch { }
        }
        if (vmPids.Count == 0) return 0;

        string fk = (filterKeyword ?? "").Trim().ToLowerInvariant();
        EnumWindows((hWnd, lParam) =>
        {
            if (!IsWindowVisible(hWnd)) return true;
            uint pid;
            GetWindowThreadProcessId(hWnd, out pid);
            if (!vmPids.Contains(pid)) return true;
            if (GetCls(hWnd) != "#32770") return true;

            string title = GetText(hWnd);
            StringBuilder body = new StringBuilder(title);
            IntPtr okBtn = IntPtr.Zero;
            EnumChildWindows(hWnd, (ch, lp2) =>
            {
                string ct = GetText(ch);
                string cc = GetCls(ch);
                if (!string.IsNullOrEmpty(ct)) body.Append(" ").Append(ct);
                if (cc.Equals("Button", StringComparison.OrdinalIgnoreCase))
                {
                    string cleanBtn = ct.Replace("&", "").Trim().ToLowerInvariant();
                    if (cleanBtn == "ok" || cleanBtn == "close" || cleanBtn == "cancel")
                        if (okBtn == IntPtr.Zero || cleanBtn == "ok") okBtn = ch;
                }
                return true;
            }, IntPtr.Zero);

            string full = body.ToString().ToLowerInvariant();
            bool isTarget = string.IsNullOrEmpty(fk) || full.Contains(fk) || full.Contains("busy") || full.Contains("ownership") || full.Contains("lock");
            if (isTarget)
            {
                if (okBtn != IntPtr.Zero) PostMessage(okBtn, BM_CLICK, IntPtr.Zero, IntPtr.Zero);
                PostMessage(hWnd, WM_CLOSE, IntPtr.Zero, IntPtr.Zero);
                closed++;
            }
            return true;
        }, IntPtr.Zero);
        return closed;
    }
}
"@ -ErrorAction SilentlyContinue
    } catch {}
}

function Clean-VmFolderSafe {
    param([string]$VmDir, [string]$VmxFile = "")
    $stats = [PSCustomObject]@{ Locks = 0; Suspend = 0; Vmem = 0; VmxFixed = 0 }
    if (-not $VmDir -or -not (Test-Path -LiteralPath $VmDir)) { return $stats }

    # 1) Hapus semua folder & file lock (*.vmx.lck, *.vmdk.lck, *.vmem.lck, *.vmss.lck, *.vmx~)
    foreach ($lck in @(Get-ChildItem -LiteralPath $VmDir -Force -EA SilentlyContinue | Where-Object { $_.Name -match '(?i)\.(lck|vmx~)$' })) {
        try {
            Remove-Item -LiteralPath $lck.FullName -Recurse -Force -EA Stop
            $stats.Locks++
        } catch {}
    }

    # 2) Hapus state suspend/pause (*.vmss) agar VM tidak pernah nyangkut PAUSED saat boot ulang!
    $removedVmss = $false
    foreach ($ss in @(Get-ChildItem -LiteralPath $VmDir -File -Force -EA SilentlyContinue | Where-Object { $_.Name -match '(?i)\.vmss$' })) {
        try {
            Remove-Item -LiteralPath $ss.FullName -Force -EA Stop
            $stats.Suspend++
            $removedVmss = $true
        } catch {}
    }

    # 3) Hapus volatile RAM paging (*.vmem) — KECUALI yang mengandung "Snapshot" (100% lindungi snapshot!)
    foreach ($vmf in @(Get-ChildItem -LiteralPath $VmDir -File -Force -EA SilentlyContinue | Where-Object { $_.Name -match '(?i)\.vmem$' -and $_.Name -notmatch '(?i)snapshot' })) {
        try {
            Remove-Item -LiteralPath $vmf.FullName -Force -EA Stop
            $stats.Vmem++
        } catch {}
    }

    # 4) Bersihkan checkpoint.vmState di .vmx jika ada state suspend/pause tertinggal
    $vmxTargets = @()
    if ($VmxFile -and (Test-Path -LiteralPath $VmxFile)) { $vmxTargets = @($VmxFile) }
    else { $vmxTargets = @(Get-ChildItem -LiteralPath $VmDir -File -Filter "*.vmx" -EA SilentlyContinue | Where-Object { $_.Extension -ieq ".vmx" } | ForEach-Object { $_.FullName }) }

    foreach ($vx in $vmxTargets) {
        try {
            $lines = [System.IO.File]::ReadAllLines($vx, [System.Text.Encoding]::Default)
            $changed = $false
            $outLines = New-Object 'System.Collections.Generic.List[string]'
            foreach ($ln in $lines) {
                if ($ln -match '^\s*checkpoint\.vmState\s*=\s*"([^"]+)"' -and (-not [string]::IsNullOrWhiteSpace($Matches[1]))) {
                    $outLines.Add('checkpoint.vmState = ""')
                    $changed = $true
                } elseif ($ln -match '^\s*checkpoint\.vmState\.readOnly\s*=') {
                    $changed = $true
                } else {
                    $outLines.Add($ln)
                }
            }
            if ($changed) {
                [System.IO.File]::WriteAllLines($vx, $outLines.ToArray(), [System.Text.Encoding]::Default)
                $stats.VmxFixed++
            }
        } catch {}
    }
    return $stats
}

function Get-RunningVmProcesses {
    $list = @()
    foreach ($p in @(Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe' OR Name='vmware-vmx-debug.exe' OR Name='vmware-vmx-stats.exe'" -EA SilentlyContinue)) {
        $cl = [string]$p.CommandLine
        $vp = ""
        $m = [regex]::Match($cl, '"([^"]+\.vmx)"', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
        if (-not $m.Success) { $m = [regex]::Match($cl, '([A-Za-z]:\\[^\s"]+\.vmx)', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase) }
        if ($m.Success) { $vp = $m.Groups[1].Value }
        $disp = ""; $bn = ""
        if ($vp) {
            $bn = [System.IO.Path]::GetFileNameWithoutExtension($vp)
            $disp = $bn
            if (Test-Path -LiteralPath $vp) {
                try {
                    foreach ($ln in [System.IO.File]::ReadAllLines($vp, [System.Text.Encoding]::Default)) {
                        if ($ln -match '^\s*displayName\s*=\s*"([^"]+)"') { $disp = ($Matches[1] -replace '\|7C', '|').Trim(); break }
                    }
                } catch {}
            }
        }
        $list += [PSCustomObject]@{
            Pid         = [int]$p.ProcessId
            ProcName    = [string]$p.Name
            VmxPath     = $vp
            BaseName    = $bn
            DisplayName = $disp
            VmDir       = if ($vp) { Split-Path -Parent $vp } else { "" }
        }
    }
    return $list
}

function Collect-AllKnownVmxPaths([string[]]$ExtraVmx = @()) {
    $set = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($x in $ExtraVmx) { if ($x -and (Test-Path -LiteralPath $x)) { $null = $set.Add($x) } }

    # 1) VMware Workstation inventory.vmls
    $invFile = Join-Path $env:APPDATA "VMware\inventory.vmls"
    if (Test-Path -LiteralPath $invFile) {
        try {
            foreach ($ln in [System.IO.File]::ReadAllLines($invFile)) {
                if ($ln -match '\.config\s*=\s*"([^"]+\.vmx)"') {
                    $vp = $Matches[1].Trim()
                    if (Test-Path -LiteralPath $vp) { $null = $set.Add($vp) }
                }
            }
        } catch {}
    }

    # 2) ScanFolders dari Host config.ini + lokasi standar
    $docsDir = [Environment]::GetFolderPath("MyDocuments")
    $roots = New-Object 'System.Collections.Generic.List[string]'
    $cfgPath = Join-Path $docsDir "VMwareBot\Host\config.ini"
    if (Test-Path -LiteralPath $cfgPath) {
        try {
            foreach ($ln in [System.IO.File]::ReadAllLines($cfgPath)) {
                if ($ln -match '^\s*ScanFolders\s*=\s*(.+)$') {
                    foreach ($sf in ($Matches[1] -split '[;|]')) {
                        $t = $sf.Trim()
                        if ($t -and (Test-Path -LiteralPath $t)) { $roots.Add($t) }
                    }
                }
            }
        } catch {}
    }
    foreach ($cand in @(
        (Join-Path $docsDir "Virtual Machines"),
        (Join-Path $docsDir "Virtual Machine"),
        "D:\Virtual Machines", "D:\Virtual Machine", "D:\VM",
        "E:\Virtual Machines", "E:\Virtual Machine", "E:\VM",
        "C:\Virtual Machines"
    )) {
        if (Test-Path -LiteralPath $cand) { $roots.Add($cand) }
    }
    $seenRoot = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($rt in $roots) {
        if (-not $seenRoot.Add($rt)) { continue }
        try {
            foreach ($vf in @(Get-ChildItem -LiteralPath $rt -Recurse -Depth 3 -File -Filter "*.vmx" -EA SilentlyContinue)) {
                if ($vf.Extension -ine ".vmx") { continue }
                $null = $set.Add($vf.FullName)
            }
        } catch {}
    }
    return @($set)
}

function Ensure-LocalHostShortcut {
    param([string]$CurrentScriptPath)
    try {
        $docsDir = [Environment]::GetFolderPath("MyDocuments")
        $botRoot = Join-Path $docsDir "VMwareBot"
        $hostDir = Join-Path $botRoot "Host"
        if (-not (Test-Path -LiteralPath $hostDir)) { New-Item -ItemType Directory -Path $hostDir -Force | Out-Null }
        $dstPs1 = Join-Path $hostDir "FORCE_STOP_CLEAN_VMS.ps1"
        if ($CurrentScriptPath -and (Test-Path -LiteralPath $CurrentScriptPath) -and ($CurrentScriptPath -ne $dstPs1)) {
            Copy-Item -LiteralPath $CurrentScriptPath -Destination $dstPs1 -Force -EA SilentlyContinue
        }
        $batBody = @"
@echo off
title MATIKAN SEMUA VM PAKSA + CLEAR LOCK/BUSY (ANTI ERROR)
net session >nul 2>&1
if %errorLevel% neq 0 (
    powershell -NoProfile -Command "Start-Process '%~f0' -Verb RunAs"
    exit /b
)
echo ====================================================================
echo   MATIKAN PAKSA SEMUA VM + CLEAR LOCK / BUSY / PAUSE (TANPA MT)
echo ====================================================================
powershell -NoProfile -ExecutionPolicy Bypass -File "$dstPs1" -NoShortcut
echo.
pause
"@
        $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
        $batBot = Join-Path $botRoot "MATIKAN_SEMUA_VM_BERSIH.bat"
        [System.IO.File]::WriteAllText($batBot, $batBody, $utf8NoBom)
        $desktopDir = [Environment]::GetFolderPath("Desktop")
        if ($desktopDir -and (Test-Path -LiteralPath $desktopDir)) {
            [System.IO.File]::WriteAllText((Join-Path $desktopDir "MATIKAN_SEMUA_VM_BERSIH.bat"), $batBody, $utf8NoBom)
        }
    } catch {}
}

$vmrun = Resolve-Vmrun

# ==============================================================================
# MODE 2: BEDAH 1 VM NYANGKUT (HANYA 1 VM — 0% GANGGU VM LAIN!)
# ==============================================================================
if ($TargetVm) {
    Write-Output "======================================================================"
    Write-Output "  BEDAH 1 VM NYANGKUT v1.0 (TARGET='$TargetVm' | Restart=$($RestartAfter.IsPresent))"
    Write-Output "  0% menyentuh VM lain yang sedang jalan GB!"
    Write-Output "======================================================================"

    try {
        $popClosed = [PbVmPopupKiller]::DismissVmwarePopups($TargetVm)
        if ($popClosed -gt 0) { Write-Output "[1/4] Menutup $popClosed popup VMware nyangkut (is busy / lock)..." }
    } catch {}

    $running = @(Get-RunningVmProcesses)
    $allKnown = @(Collect-AllKnownVmxPaths -ExtraVmx @($running | ForEach-Object { $_.VmxPath }))

    # Cocokkan target VM (exact atau substring case-insensitive pada DisplayName / BaseName / Folder)
    $esc = [regex]::Escape($TargetVm)
    $matchedRunning = @($running | Where-Object {
        $_.DisplayName -match "(?i)$esc" -or $_.BaseName -match "(?i)$esc" -or $_.VmxPath -match "(?i)$esc"
    })
    $matchedVmx = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($mr in $matchedRunning) { if ($mr.VmxPath) { $null = $matchedVmx.Add($mr.VmxPath) } }
    if ($matchedVmx.Count -eq 0) {
        foreach ($vp in $allKnown) {
            $bn = [System.IO.Path]::GetFileNameWithoutExtension($vp)
            $disp = $bn
            try {
                foreach ($ln in [System.IO.File]::ReadAllLines($vp, [System.Text.Encoding]::Default)) {
                    if ($ln -match '^\s*displayName\s*=\s*"([^"]+)"') { $disp = ($Matches[1] -replace '\|7C', '|').Trim(); break }
                }
            } catch {}
            if ($disp -match "(?i)$esc" -or $bn -match "(?i)$esc" -or $vp -match "(?i)$esc") {
                $null = $matchedVmx.Add($vp)
            }
        }
    }

    if ($matchedRunning.Count -eq 0 -and $matchedVmx.Count -eq 0) {
        Write-Output "[ERROR] Tidak ditemukan VM yang cocok dengan '$TargetVm'!"
        exit 1
    }

    Write-Output "[2/4] Mematikan paksa $($matchedRunning.Count) proses vmware-vmx khusus target '$TargetVm'..."
    foreach ($mr in $matchedRunning) {
        Write-Output "      -> Kill PID=$($mr.Pid) ($($mr.DisplayName) | $($mr.BaseName))"
        try { Stop-Process -Id $mr.Pid -Force -EA SilentlyContinue } catch {}
        try { & taskkill.exe /F /PID $mr.Pid 2>&1 | Out-Null } catch {}
    }
    Start-Sleep -Seconds 2

    # Verifikasi PID target benar-benar mati sebelum hapus .lck/.vmss/.vmem!
    foreach ($mr in $matchedRunning) {
        if (Get-Process -Id $mr.Pid -EA SilentlyContinue) {
            try { & taskkill.exe /F /T /PID $mr.Pid 2>&1 | Out-Null } catch {}
            Start-Sleep -Seconds 1
        }
    }

    Write-Output "[3/4] Membersihkan lock (*.lck), suspend (*.vmss), non-snapshot (*.vmem) & checkpoint.vmState..."
    $totLck = 0; $totSs = 0; $totVmem = 0; $totFix = 0
    foreach ($vp in $matchedVmx) {
        $vDir = Split-Path -Parent $vp
        $st = Clean-VmFolderSafe -VmDir $vDir -VmxFile $vp
        $totLck += $st.Locks; $totSs += $st.Suspend; $totVmem += $st.Vmem; $totFix += $st.VmxFixed
        Write-Output "      [CLEAN] $([System.IO.Path]::GetFileNameWithoutExtension($vp)): Lock=$($st.Locks) Suspend=$($st.Suspend) Vmem=$($st.Vmem) VmxFix=$($st.VmxFixed)"
    }

    try { $null = [PbVmPopupKiller]::DismissVmwarePopups($TargetVm) } catch {}

    if ($RestartAfter -and $vmrun -and $matchedVmx.Count -gt 0) {
        Write-Output "[4/4] Menyalakan kembali $($matchedVmx.Count) VM bersih (nogui)..."
        foreach ($vp in $matchedVmx) {
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = $vmrun
            $psi.Arguments = "-T ws start `"$vp`" nogui"
            $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
            $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
            $p = [System.Diagnostics.Process]::Start($psi)
            $tO = $p.StandardOutput.ReadToEndAsync(); $tE = $p.StandardError.ReadToEndAsync()
            $ex = $p.WaitForExit(20000)
            if (-not $ex) { try { $p.Kill() } catch {} }
            $out = if ($ex) { try { (($tO.GetAwaiter().GetResult()) + " " + ($tE.GetAwaiter().GetResult())).Trim() } catch { "" } } else { "" }
            $ec = if ($ex) { $p.ExitCode } else { -99 }
            try { $p.Dispose() } catch {}
            Write-Output ("      [START] {0}: exit={1} {2}" -f [System.IO.Path]::GetFileNameWithoutExtension($vp), $ec, $(if ($out) { "($out)" } else { "OK" }))
        }
    } else {
        Write-Output "[4/4] Selesai (VM dalam kondisi mati & bersih siap dinyalakan)."
    }
    Write-Output "======================================================================"
    Write-Output "  [SELESAI BEDAH 1 VM!] Target='$TargetVm' | Lock=$totLck Suspend=$totSs Vmem=$totVmem VmxFix=$totFix"
    Write-Output "======================================================================"
    exit 0
}

# ==============================================================================
# MODE 1: MATIKAN PAKSA & DEEP CLEAR SEMUA VM DI HOST (TANPA HARUS MAINTENANCE!)
# ==============================================================================
Write-Output "======================================================================"
Write-Output "  FORCE STOP & DEEP CLEAN SEMUA VM v1.1 ($env:COMPUTERNAME)"
Write-Output "  Atasi: 'is busy', 'appears to be in use', Paused/Suspended, Not Responding"
Write-Output "  100% aman untuk disk VM (.vmdk/.nvram/Snapshot TIDAK disentuh!)"
Write-Output "======================================================================"

# [1/6] Tutup semua popup VMware yang nyangkut + kill vmrun yang hang
$popCount = 0
try { $popCount = [PbVmPopupKiller]::DismissVmwarePopups("") } catch {}
Stop-Process -Name vmrun -Force -EA SilentlyContinue
Write-Output "[1/6] Tutup popup VMware nyangkut ($popCount popup) & bersihkan proses vmrun hang."

$runningBefore = @(Get-RunningVmProcesses)
$runningVmx = @($runningBefore | Where-Object { $_.VmxPath } | ForEach-Object { $_.VmxPath } | Select-Object -Unique)
Write-Output "      Terdeteksi $($runningBefore.Count) proses vmware-vmx aktif."

# GUARD KHUSUS PC SCRAPE 2: Simpan daftar VM aktif (1..10 VM) SEBELUM dimatikan!
# Agar ketika di-reopen kembali (Open VM / pasca-reboot), HANYA VM yang dipakai saja yang dinyalakan (anti CPU bottleneck)!
try {
    $s2HostDir = Join-Path ([Environment]::GetFolderPath("MyDocuments")) "VMwareBot\Host"
    $s2PcName = ""
    $s2CfgP = Join-Path $s2HostDir "config.ini"
    if (Test-Path -LiteralPath $s2CfgP) {
        foreach ($cln in [System.IO.File]::ReadAllLines($s2CfgP, [System.Text.Encoding]::UTF8)) {
            if ($cln.Trim() -match '^PcName\s*=\s*(.+)$') { $s2PcName = $Matches[1].Trim(); break }
        }
    }
    if (-not $s2PcName) {
        $s2LastP = Join-Path $s2HostDir "last_pc_name.txt"
        if (Test-Path -LiteralPath $s2LastP) { $s2PcName = ([System.IO.File]::ReadAllText($s2LastP, [System.Text.Encoding]::UTF8)).Trim() }
    }
    $isScrape2Host = ($s2PcName -match '(?i)\bSCRAPE\s*2\b') -or ($env:COMPUTERNAME -match '(?i)\bSCRAPE\s*2\b')
    if ($isScrape2Host) {
        if ($runningVmx.Count -ge 1 -and $runningVmx.Count -le 10) {
            New-Item -ItemType Directory -Path $s2HostDir -Force | Out-Null
            $cleanVmx = @($runningVmx | Where-Object { $_ -and (Test-Path -LiteralPath $_) } | ForEach-Object { [System.IO.Path]::GetFullPath($_) } | Select-Object -Unique)
            if ($cleanVmx.Count -ge 1 -and $cleanVmx.Count -le 10) {
                $s2Payload = [ordered]@{
                    pcName    = "PC SCRAPE 2"
                    maxVms    = 10
                    updatedAt = (Get-Date -Format "yyyy-MM-dd HH:mm:ss")
                    source    = "FORCE_STOP_CLEAN_VMS"
                    vmxPaths  = $cleanVmx
                } | ConvertTo-Json -Depth 4
                $s2JsonPath = Join-Path $s2HostDir "scrape2_active_vms.json"
                [System.IO.File]::WriteAllText($s2JsonPath, $s2Payload, (New-Object System.Text.UTF8Encoding($false)))
                [System.IO.File]::WriteAllLines((Join-Path $s2HostDir "active_vms_snapshot.txt"), $cleanVmx, (New-Object System.Text.UTF8Encoding($false)))
                $shortNames = ($cleanVmx | ForEach-Object { [System.IO.Path]::GetFileNameWithoutExtension($_) }) -join ", "
                Write-Output "      [PC SCRAPE 2 GUARD] Tersimpan $($cleanVmx.Count) VM aktif ke scrape2_active_vms.json ($shortNames) -> saat Re-Open HANYA VM ini yang dinyalakan!"
            }
        } elseif ($runningVmx.Count -gt 10) {
            Write-Output "      [PC SCRAPE 2 GUARD] Terdeteksi $($runningVmx.Count) VM (>10) -> TIDAK menimpa scrape2_active_vms.json agar tidak mengulang bottleneck!"
        } else {
            Write-Output "      [PC SCRAPE 2 GUARD] 0 VM menyala -> mempertahankan daftar terakhir di scrape2_active_vms.json."
        }
    }
} catch {}

# [2/6] Coba soft stop cepat (maks 8 dtk) untuk VM yang sehat, lalu paksa kill semua yang bandel/busy!
if (-not $SkipSoftStop -and $vmrun -and $runningVmx.Count -gt 0) {
    Write-Output "[2/6] Mengirim soft-stop singkat ke $($runningVmx.Count) VM sehat (8 paralel, maks 8 dtk/batch)..."
    for ($i = 0; $i -lt $runningVmx.Count; $i += 8) {
        $endIdx = [Math]::Min($i + 7, $runningVmx.Count - 1)
        $batch = @($runningVmx[$i..$endIdx])
        $jobs = @()
        foreach ($vx in $batch) {
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = $vmrun
            $psi.Arguments = "-T ws stop `"$vx`" soft"
            $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
            $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
            $p = [System.Diagnostics.Process]::Start($psi)
            $jobs += [PSCustomObject]@{ Proc = $p }
        }
        foreach ($j in $jobs) {
            if (-not $j.Proc.WaitForExit(8000)) { try { $j.Proc.Kill() } catch {} }
            try { $j.Proc.Dispose() } catch {}
        }
    }
    Start-Sleep -Seconds 2
} else {
    Write-Output "[2/6] Langsung ke tahap Force-Kill paksa."
}

# [3/6] Force-Kill paksa seluruh vmware-vmx*, vmware-remotemks, vmware.exe (GUI hang/busy), vmrun.exe!
Write-Output "[3/6] Force-Kill paksa semua proses VMware nyangkut (is busy / hang / Not Responding)..."
try { $null = [PbVmPopupKiller]::DismissVmwarePopups("") } catch {}
$killNames = @("vmware-vmx", "vmware-vmx-debug", "vmware-vmx-stats", "vmware-remotemks", "vmware", "vmware-tray", "vmrun")
for ($round = 1; $round -le 3; $round++) {
    foreach ($kn in $killNames) {
        try { & taskkill.exe /F /T /IM "$kn.exe" 2>&1 | Out-Null } catch {}
        try { Stop-Process -Name $kn -Force -EA SilentlyContinue } catch {}
    }
    Start-Sleep -Milliseconds 1200
    $remVmx = @(Get-Process -Name "vmware-vmx*" -EA SilentlyContinue).Count
    $remGui = @(Get-Process -Name "vmware" -EA SilentlyContinue).Count
    if ($remVmx -eq 0 -and $remGui -eq 0) { break }
}
$leftVmx = @(Get-Process -Name "vmware-vmx*" -EA SilentlyContinue).Count
$leftGui = @(Get-Process -Name "vmware" -EA SilentlyContinue).Count
Write-Output "      [OK] Proses tersisa: vmware-vmx=$leftVmx | vmware.exe=$leftGui"
Start-Sleep -Seconds 2

# [4/6] Deep Clear semua *.lck, *.vmss, non-snapshot *.vmem, & checkpoint.vmState (HANYA jika vmware-vmx == 0!)
$allVmx = @(Collect-AllKnownVmxPaths -ExtraVmx $runningVmx)
$totLocks = 0; $totSuspend = 0; $totVmem = 0; $totVmxFix = 0; $scannedDirs = 0
if ($leftVmx -eq 0) {
    Write-Output "[4/6] Deep Clear lock (*.lck), suspend (*.vmss), non-snapshot (*.vmem) & checkpoint.vmState di $($allVmx.Count) VM..."
    $seenDirs = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($vp in $allVmx) {
        $vDir = Split-Path -Parent $vp
        if (-not $vDir -or -not $seenDirs.Add($vDir)) { continue }
        $scannedDirs++
        $st = Clean-VmFolderSafe -VmDir $vDir -VmxFile $vp
        $totLocks += $st.Locks; $totSuspend += $st.Suspend; $totVmem += $st.Vmem; $totVmxFix += $st.VmxFixed
    }
    Write-Output "      [OK] $scannedDirs folder VM dibersihkan: Lock=$totLocks | Suspend(.vmss)=$totSuspend | Vmem=$totVmem | VmxStateFix=$totVmxFix"
} else {
    Write-Output "[4/6] [WARN] Masih ada $leftVmx proses vmware-vmx membandel -> lewati hapus .vmem demi keamanan disk!"
}

# [5/6] Pastikan service VMware sehat & pasang shortcut lokal MATIKAN_SEMUA_VM_BERSIH.bat di Host
Write-Output "[5/6] Memeriksa kesehatan service VMware & menyinkronkan shortcut lokal Host..."
foreach ($svcName in @("VMAuthdService", "VMwareHostd", "VMnetDHCP", "VMware NAT Service")) {
    try {
        $svc = Get-Service -Name $svcName -EA SilentlyContinue
        if ($svc -and $svc.Status -ne "Running" -and $svc.StartType -ne "Disabled") {
            Start-Service -Name $svcName -EA SilentlyContinue
            Write-Output "      [SVC] Menyalakan ulang service $svcName"
        }
    } catch {}
}
if (-not $NoShortcut) {
    Ensure-LocalHostShortcut -CurrentScriptPath $MyInvocation.MyCommand.Path
}

# [6/6] Ringkasan kondisi Host pasca-pembersihan
$os = Get-CimInstance Win32_OperatingSystem -EA SilentlyContinue
$ramFreeGb = if ($os) { [Math]::Round($os.FreePhysicalMemory / 1048576.0, 1) } else { 0 }
$ramTotGb  = if ($os) { [Math]::Round($os.TotalVisibleMemorySize / 1048576.0, 1) } else { 0 }

Write-Output "======================================================================"
Write-Output "  [SELESAI & BERSIH TOTAL!] $env:COMPUTERNAME"
Write-Output "  - VM Aktif : $leftVmx | GUI VMware : $leftGui | RAM Bebas: $ramFreeGb / $ramTotGb GB"
Write-Output "  - Dibersihkan: $totLocks Lock (.lck) | $totSuspend Pause (.vmss) | $totVmem RAM sisa (.vmem) | $totVmxFix .vmx fix"
Write-Output "  - Shortcut Host: Documents\VMwareBot\MATIKAN_SEMUA_VM_BERSIH.bat (+ Desktop)"
Write-Output "  - 100% SIAP dinyalakan ulang via Open VM tanpa error 'busy' / 'in use' / 'paused'!"
Write-Output "======================================================================"
exit 0
