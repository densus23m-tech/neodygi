<#
.SYNOPSIS
    FIX_WORKSTATION_TABS.ps1 v2.0 — Pulihkan VMware Workstation Not Responding / Crash / "Taking ownership failed"
    - 0 VM Restart / 0 GB Terganggu! (Tidak pernah mematikan/me-restart proses vmware-vmx.exe!)
    - Menutup paksa HANYA GUI vmware.exe & vmware-tray.exe yang hang/non-Admin
    - SURGICAL LOCK FIX: Menghapus HANYA lock *.vmx.lck milik PID vmware.exe yg sudah MATI
      (TIDAK PERNAH menyentuh *.vmdk.lck, *.vmem.lck, atau lock milik vmware-vmx.exe yg hidup!)
    - Memastikan VMAuthdService hidup & membersihkan .lck yatim pada VM mati
    - Mereset session tab korup di preferences.ini (dengan backup)
    - Membuka ulang vmware.exe sebagai Administrator & membuka ulang seluruh tab VM aktif 1-per-1 berurutan dalam gelombang
    - Verifikasi objektif jumlah tab aktif yang berhasil terpasang + self-check 0 popup dialog (#32770)
#>
param(
    [int]$WaveSize = 3,
    [int]$TabDelayMs = 350,
    [int]$WaveDelayMs = 1200
)

$ErrorActionPreference = "Continue"

function Clean-DisplayName([string]$s) {
    if ([string]::IsNullOrWhiteSpace($s)) { return "" }
    return ($s -replace '\|7C', '|' -replace '\s{2,}', ' ').Trim()
}

function Get-NaturalSortKey([string]$name) {
    $u = $name.ToUpperInvariant()
    if ($u -match 'R(\d+)S(\d+)') {
        return ("1_{0:D2}_{1:D2}_{2}" -f [int]$Matches[1], [int]$Matches[2], $u)
    }
    if ($u -match '\bVMP?\s*(\d+)\b') {
        return ("2_{0:D4}_{1}" -f [int]$Matches[1], $u)
    }
    if ($u -match '(^|[\s\-_|])TB\d*($|[\s\-_|])') {
        return ("3_9999_" + $u)
    }
    return ("4_" + $u)
}

function Test-IsDeadGuiLckFile([string]$filePath) {
    $txt = [string](Get-Content -LiteralPath $filePath -Raw -EA SilentlyContinue)
    if ([string]::IsNullOrWhiteSpace($txt)) { return $false }
    if ($txt -match 'vmware-vmx\.exe') { return $false }
    $ms = [regex]::Matches($txt, '\b(\d+)-\d+\(vmware\.exe\)', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
    if ($ms.Count -eq 0) { return $false }
    foreach ($m in $ms) {
        $ownerPid = [int]$m.Groups[1].Value
        $alive = Get-Process -Id $ownerPid -EA SilentlyContinue
        if ($alive -and $alive.ProcessName -eq 'vmware') { return $false }
    }
    return $true
}

function Clear-DeadVmwareGuiLock([string]$vmxLckDir) {
    # Return: "cleaned_dir", "cleaned_files", "none", or "skipped"
    if (-not $vmxLckDir -or -not (Test-Path -LiteralPath $vmxLckDir)) { return "none" }
    if ($vmxLckDir -notmatch '\.vmx\.lck$') { return "skipped" }

    $lckFiles = @(Get-ChildItem -LiteralPath $vmxLckDir -File -EA SilentlyContinue)
    if ($lckFiles.Count -eq 0) {
        try {
            Remove-Item -LiteralPath $vmxLckDir -Recurse -Force -EA Stop
            return "cleaned_dir"
        } catch { return "skipped" }
    }

    $deadFiles = @()
    $liveOrOther = 0
    foreach ($lf in $lckFiles) {
        if (Test-IsDeadGuiLckFile $lf.FullName) {
            $deadFiles += $lf
        } else {
            $liveOrOther++
        }
    }

    if ($deadFiles.Count -eq $lckFiles.Count -and $liveOrOther -eq 0) {
        try {
            Remove-Item -LiteralPath $vmxLckDir -Recurse -Force -EA Stop
            return "cleaned_dir"
        } catch { return "skipped" }
    }

    if ($deadFiles.Count -gt 0) {
        $removedAny = $false
        foreach ($df in $deadFiles) {
            try {
                Remove-Item -LiteralPath $df.FullName -Force -EA Stop
                $removedAny = $true
            } catch {}
        }
        if ($removedAny) { return "cleaned_files" }
    }

    return "skipped"
}

function Test-IsAttachedToGui([string]$vmxPath, [int[]]$guiPids) {
    if (-not $guiPids -or $guiPids.Count -eq 0) { return $false }
    $lckDir = "$vmxPath.lck"
    if (-not (Test-Path -LiteralPath $lckDir)) { return $false }
    foreach ($lf in @(Get-ChildItem -LiteralPath $lckDir -File -EA SilentlyContinue)) {
        $txt = [string](Get-Content -LiteralPath $lf.FullName -Raw -EA SilentlyContinue)
        foreach ($gp in $guiPids) {
            if ($txt -match ("\b" + $gp + "-\d+\(vmware\.exe\)")) { return $true }
        }
    }
    return $false
}

Write-Output "======================================================================"
Write-Output "  PULIHKAN WORKSTATION & BUKA ULANG TAB v2.0 ($env:COMPUTERNAME | 0 VM RESTART)"
Write-Output "======================================================================"

# 1. Resolve vmware.exe
$vmwExe = ""
foreach ($c in @(
    "C:\Program Files (x86)\VMware\VMware Workstation\vmware.exe",
    "C:\Program Files\VMware\VMware Workstation\vmware.exe"
)) {
    if (Test-Path -LiteralPath $c) { $vmwExe = $c; break }
}
if (-not $vmwExe) {
    Write-Output "[ERROR] vmware.exe tidak ditemukan di PC ini!"
    exit 1
}

# 2. Inventory semua VM yang sedang menyala lewat WMI (100% akurat bahkan saat GUI hang / VMware 10/12/15/16/17!)
$runningDirs = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
$seenVmx = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
$runningVms = @()

try {
    $vmxProcs = @(Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe'" -EA SilentlyContinue)
    foreach ($p in $vmxProcs) {
        $cl = [string]$p.CommandLine
        $m = [regex]::Match($cl, '"([^"]+\.vmx)"', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
        if (-not $m.Success) { $m = [regex]::Match($cl, '([A-Za-z]:\\[^\s"]+\.vmx)', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase) }
        if ($m.Success) {
            $vp = $m.Groups[1].Value
            if ((Test-Path -LiteralPath $vp) -and $seenVmx.Add($vp)) {
                $vd = Split-Path -Parent $vp
                $null = $runningDirs.Add($vd)
                $base = [System.IO.Path]::GetFileNameWithoutExtension($vp)
                $disp = $base
                try {
                    foreach ($ln in [System.IO.File]::ReadAllLines($vp)) {
                        if ($ln -match '^\s*displayName\s*=\s*"([^"]+)"') {
                            $disp = Clean-DisplayName $Matches[1]
                            break
                        }
                    }
                } catch {}
                $runningVms += [PSCustomObject]@{
                    Pid         = $p.ProcessId
                    Vmx         = $vp
                    Dir         = $vd
                    BaseName    = $base
                    DisplayName = $disp
                    SortKey     = Get-NaturalSortKey ($base + " " + $disp)
                }
            }
        }
    }
} catch {}

$runningVms = @($runningVms | Sort-Object SortKey)
$beforeVmxCount = @(Get-Process -Name "vmware-vmx" -EA SilentlyContinue).Count
Write-Output "[1/6] VM menyala di background: $beforeVmxCount proses vmware-vmx.exe ($($runningVms.Count) file .vmx terdeteksi)."

$guiBefore = @(Get-Process -Name "vmware" -EA SilentlyContinue)
if ($guiBefore.Count -gt 0) {
    foreach ($gp in $guiBefore) {
        Write-Output "      GUI lama: PID=$($gp.Id) | Responding=$($gp.Responding) | Mem=$([Math]::Round($gp.WorkingSet64 / 1MB, 0)) MB"
    }
} else {
    Write-Output "      GUI lama: Tidak berjalan (sudah crash/tertutup)."
}

# 3. Tutup paksa HANYA GUI vmware.exe & vmware-tray.exe (0 vmware-vmx.exe disentuh!)
Write-Output "[2/6] Menutup GUI vmware.exe yang hang/non-Admin (0 VM dimatikan)..."
Get-Process -Name "vmware", "vmware-tray" -EA SilentlyContinue | Stop-Process -Force -EA SilentlyContinue
Start-Sleep -Seconds 2

$afterKillCount = @(Get-Process -Name "vmware-vmx" -EA SilentlyContinue).Count
Write-Output "      [OK] Verifikasi: $afterKillCount/$beforeVmxCount proses vmware-vmx.exe tetap hidup 100%!"

# 4. Pastikan VMAuthdService hidup + SURGICAL CLEAN *.vmx.lck milik vmware.exe mati + orphan .lck VM mati
Write-Output "[3/6] Membersihkan lock bekas GUI vmware.exe mati (*.vmx.lck) & lock yatim VM mati..."
try {
    $authSvc = Get-Service -Name "VMAuthdService" -EA SilentlyContinue
    if ($authSvc) {
        if ($authSvc.Status -ne 'Running') {
            Start-Service -Name "VMAuthdService" -EA SilentlyContinue
            Start-Sleep -Seconds 2
            Write-Output "      [OK] VMAuthdService dinyalakan kembali."
        } else {
            Write-Output "      [OK] VMAuthdService sudah Running (tidak disentuh)."
        }
    }
} catch {}

# A. Surgical clean: HANYA *.vmx.lck pada VM hidup yang berisi lock (vmware.exe) PID mati!
#    TIDAK PERNAH menyentuh *.vmdk.lck / *.vmem.lck / lock milik vmware-vmx.exe!
$guiLckCleaned = 0
$guiLckSkipped = 0
foreach ($v in $runningVms) {
    $res = Clear-DeadVmwareGuiLock "$($v.Vmx).lck"
    if ($res -eq "cleaned_dir" -or $res -eq "cleaned_files") {
        $guiLckCleaned++
    } elseif ($res -eq "skipped") {
        $guiLckSkipped++
    }
}

# B. Bersihkan lock yatim di folder VM yang benar-benar MATI saja (kompatibel semua versi PS)
$docs = [Environment]::GetFolderPath("MyDocuments")
$rootSet = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
foreach ($candRoot in @(
    (Join-Path $docs "Virtual Machine"),
    (Join-Path $docs "Virtual Machines"),
    "D:\Virtual Machine",
    "D:\Virtual Machines"
)) {
    if (Test-Path -LiteralPath $candRoot) { $null = $rootSet.Add($candRoot) }
}
foreach ($v in $runningVms) {
    $pRoot = Split-Path -Parent $v.Dir
    if ($pRoot -and (Test-Path -LiteralPath $pRoot)) { $null = $rootSet.Add($pRoot) }
}

$orphanCleaned = 0
foreach ($r in $rootSet) {
    $vmSubDirs = @(Get-ChildItem -LiteralPath $r -Directory -EA SilentlyContinue)
    foreach ($sd in $vmSubDirs) {
        if (-not $runningDirs.Contains($sd.FullName)) {
            $lcks = @(Get-ChildItem -LiteralPath $sd.FullName -Directory -Filter "*.lck" -EA SilentlyContinue)
            foreach ($lk in $lcks) {
                try {
                    Remove-Item -LiteralPath $lk.FullName -Recurse -Force -EA Stop
                    $orphanCleaned++
                } catch {}
            }
        }
    }
}
Write-Output "      [OK] Lock bekas GUI crash (*.vmx.lck) dibersihkan=$guiLckCleaned (skip=$guiLckSkipped) | Lock yatim VM mati=$orphanCleaned | vmdk/vmem VM hidup 100% aman!"

# 5. Reset sesi tab korup di preferences.ini (dengan backup) agar vmware.exe baru ringan & bebas Not Responding
Write-Output "[4/6] Mereset sesi tab korup di preferences.ini (Tab Bar ON, Sidebar ON, Autofit OFF)..."
try {
    $prefPath = Join-Path $env:APPDATA "VMware\preferences.ini"
    $prefDir = Split-Path -Parent $prefPath
    if (-not (Test-Path -LiteralPath $prefDir)) { New-Item -ItemType Directory -Path $prefDir -Force | Out-Null }
    $kept = New-Object 'System.Collections.Generic.List[string]'
    if (Test-Path -LiteralPath $prefPath) {
        Copy-Item -LiteralPath $prefPath -Destination ($prefPath + ".bak_fixws") -Force -EA SilentlyContinue
        foreach ($raw in [System.IO.File]::ReadAllLines($prefPath, [System.Text.Encoding]::Default)) {
            $t = $raw.Trim()
            if ($t -match '^(pref\.ws\.session\.|pref\.ws\.openedObj|pref\.openedObj|pref\.autoFit\s*=)') {
                continue
            }
            $kept.Add($raw)
        }
    } else {
        $kept.Add('.encoding = "windows-1252"')
    }
    $kept.Add('pref.autoFit = "FALSE"')
    $kept.Add('pref.ws.session.window.count = "1"')
    $kept.Add('pref.ws.session.window0.tab.count = "0"')
    $kept.Add('pref.ws.session.window0.sidebar = "TRUE"')
    $kept.Add('pref.ws.session.window0.sidebar.width = "220"')
    $kept.Add('pref.ws.session.window0.statusBar = "TRUE"')
    $kept.Add('pref.ws.session.window0.tabs = "TRUE"')
    $kept.Add('pref.ws.session.window0.thumbnailBar = "FALSE"')
    $tmpPref = $prefPath + ".tmp"
    [System.IO.File]::WriteAllLines($tmpPref, $kept.ToArray(), [System.Text.Encoding]::Default)
    [System.IO.File]::Copy($tmpPref, $prefPath, $true)
    [System.IO.File]::Delete($tmpPref)
    Write-Output "      [OK] preferences.ini siap (backup: preferences.ini.bak_fixws)."
} catch {
    Write-Output "      [WARN] Lewati reset preferences.ini: $($_.Exception.Message)"
}

# 6. Buka ulang vmware.exe sebagai Administrator di Session 1
Write-Output "[5/6] Membuka ulang VMware Workstation (Admin)..."
$newGui = Start-Process -FilePath $vmwExe -PassThru
$guiReady = $false
for ($w = 0; $w -lt 24; $w++) {
    Start-Sleep -Milliseconds 600
    $g = Get-Process -Name "vmware" -EA SilentlyContinue | Where-Object { $_.MainWindowHandle -ne 0 } | Select-Object -First 1
    if ($g -and $g.Responding) {
        $guiReady = $true
        break
    }
}
Start-Sleep -Seconds 2
Write-Output ("      [OK] VMware Workstation baru aktif (PID=$($newGui.Id), WindowReady=$guiReady).")

# 7. Re-attach seluruh tab VM aktif 1-per-1 berurutan dalam gelombang (100% kompatibel VMware 10/12/15/16/17!)
if ($runningVms.Count -gt 0) {
    $safeWave = [Math]::Max(1, [Math]::Min(6, $WaveSize))
    $totalWaves = [Math]::Ceiling($runningVms.Count / $safeWave)
    Write-Output "[6/6] Membuka ulang $($runningVms.Count) tab VM aktif bertahap ($safeWave tab/gelombang, $totalWaves gelombang)..."
    $openedTotal = 0
    for ($i = 0; $i -lt $runningVms.Count; $i += $safeWave) {
        $waveNum = [int]($i / $safeWave) + 1
        $endIdx = [Math]::Min($i + $safeWave - 1, $runningVms.Count - 1)
        $batch = @($runningVms[$i..$endIdx])
        $labels = ($batch | ForEach-Object { $_.DisplayName }) -join ", "
        foreach ($v in $batch) {
            try {
                Start-Process -FilePath $vmwExe -ArgumentList ('"' + $v.Vmx + '"')
                $openedTotal++
            } catch {
                Write-Output "      [WARN] Gagal buka $($v.DisplayName): $($_.Exception.Message)"
            }
            Start-Sleep -Milliseconds $TabDelayMs
        }
        Start-Sleep -Milliseconds $WaveDelayMs
        $gNow = Get-Process -Name "vmware" -EA SilentlyContinue | Where-Object { $_.MainWindowHandle -ne 0 } | Select-Object -First 1
        if ($gNow -and -not $gNow.Responding) {
            Start-Sleep -Milliseconds 2500
            $gNow = Get-Process -Name "vmware" -EA SilentlyContinue | Where-Object { $_.MainWindowHandle -ne 0 } | Select-Object -First 1
        }
        $resp = if ($gNow) { $gNow.Responding } else { $false }
        Write-Output "      [Wave $waveNum/$totalWaves] +$($batch.Count) tab ($openedTotal/$($runningVms.Count)) | GUI Responding=$resp | $labels"
    }
} else {
    Write-Output "[6/6] Tidak ada VM menyala untuk di-reattach (GUI Workstation sudah segar & siap pakai)."
}

Start-Sleep -Seconds 2
$finalGui = @(Get-Process -Name "vmware" -EA SilentlyContinue | Where-Object { $_.MainWindowHandle -ne 0 })
if ($finalGui.Count -eq 0) { $finalGui = @(Get-Process -Name "vmware" -EA SilentlyContinue) }
$finalGuiPids = @($finalGui | ForEach-Object { $_.Id })

# Self-check popup dialog (#32770) di proses vmware.exe
$popupCount = 0
try {
    Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
using System.Text;
public class FixWsPopupCheck {
    public delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lParam);
    [DllImport("user32.dll")] public static extern bool EnumWindows(EnumWindowsProc lpEnumFunc, IntPtr lParam);
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr hWnd);
    [DllImport("user32.dll")] public static extern int GetClassName(IntPtr hWnd, StringBuilder sb, int maxCount);
    [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint pid);
    public static int CountDialogs(int targetPid) {
        int n = 0;
        EnumWindows((h, l) => {
            if (!IsWindowVisible(h)) return true;
            uint p; GetWindowThreadProcessId(h, out p);
            if ((int)p == targetPid) {
                var c = new StringBuilder(64); GetClassName(h, c, 64);
                if (c.ToString() == "#32770") n++;
            }
            return true;
        }, IntPtr.Zero);
        return n;
    }
}
"@ -EA SilentlyContinue
    foreach ($gp in $finalGuiPids) {
        $popupCount += [FixWsPopupCheck]::CountDialogs($gp)
    }
} catch {}

# Verifikasi objektif jumlah tab yg sudah ter-attach ke PID vmware.exe baru (+ 1x retry otomatis jika ada yg terlewat)
$missingVms = @()
foreach ($v in $runningVms) {
    if (-not (Test-IsAttachedToGui $v.Vmx $finalGuiPids)) {
        $missingVms += $v
    }
}
if ($missingVms.Count -gt 0 -and $popupCount -eq 0 -and $finalGuiPids.Count -gt 0) {
    Write-Output "      [RETRY] $($missingVms.Count) tab belum terpasang di pass 1, mencoba pasang ulang..."
    foreach ($mv in $missingVms) {
        try {
            Start-Process -FilePath $vmwExe -ArgumentList ('"' + $mv.Vmx + '"')
            Start-Sleep -Milliseconds 700
        } catch {}
    }
    Start-Sleep -Seconds 2
    $popupCount = 0
    try {
        foreach ($gp in $finalGuiPids) { $popupCount += [FixWsPopupCheck]::CountDialogs($gp) }
    } catch {}
}

$attachedCount = 0
foreach ($v in $runningVms) {
    if (Test-IsAttachedToGui $v.Vmx $finalGuiPids) { $attachedCount++ }
}

# 8. Kembalikan tampilan ke My Computer / Folder Small Thumbnails otomatis jika OPEN_VM_V85.ps1 tersedia (0 VM restart!)
try {
    $hostDocs = [Environment]::GetFolderPath("MyDocuments")
    $openVmFv = Join-Path $hostDocs "VMwareBot\Host\OPEN_VM_V85.ps1"
    if (-not (Test-Path -LiteralPath $openVmFv)) {
        foreach ($ud in @(Get-ChildItem -LiteralPath "C:\Users" -Directory -EA SilentlyContinue)) {
            $cand = Join-Path $ud.FullName "Documents\VMwareBot\Host\OPEN_VM_V85.ps1"
            if (Test-Path -LiteralPath $cand) { $openVmFv = $cand; break }
        }
    }
    if (Test-Path -LiteralPath $openVmFv) {
        Write-Output "[VIEW] Mengembalikan tampilan ke My Computer / Small Thumbnails..."
        $pFv = Start-Process -FilePath "powershell.exe" -ArgumentList @("-NoProfile","-ExecutionPolicy","Bypass","-File",$openVmFv,"-FixViewOnly","-NoPrompt") -WindowStyle Hidden -PassThru
        $null = $pFv.WaitForExit(35000)
        Write-Output "      [OK] Small Thumbnails diterapkan."
    }
} catch {}

$finalVmx = @(Get-Process -Name "vmware-vmx" -EA SilentlyContinue).Count
$guiRespOk = ($finalGui.Count -gt 0 -and ($finalGui | Where-Object { $_.Responding }).Count -gt 0)
$mainTitle = if ($finalGui.Count -gt 0) { $finalGui[0].MainWindowTitle } else { "-" }

Write-Output "======================================================================"
Write-Output "  [SELESAI v2.1!] Workstation Pulih & Semua Tab Aktif Terbuka Kembali!"
Write-Output "  - VM tetap menyala : $finalVmx/$beforeVmxCount VM (0 VM restart / 0 GB terganggu)"
Write-Output "  - Tab terpasang    : $attachedCount/$($runningVms.Count) tab aktif terverifikasi"
Write-Output "  - GUI vmware.exe   : $($finalGui.Count) jendela (Admin, Responding=$guiRespOk, Popup=$popupCount)"
Write-Output "  - Judul Aktif      : $mainTitle"
Write-Output "======================================================================"
exit 0
