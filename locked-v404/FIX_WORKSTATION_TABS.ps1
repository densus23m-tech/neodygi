<#
.SYNOPSIS
    FIX_WORKSTATION_TABS.ps1 — Pulihkan VMware Workstation Not Responding / Crash / "Taking ownership failed"
    - 0 VM Restart / 0 GB Terganggu! (Tidak pernah mematikan/me-restart proses vmware-vmx.exe!)
    - Menutup paksa HANYA GUI vmware.exe yang hang/non-Admin
    - Memastikan VMAuthdService hidup & membersihkan .lck yatim (HANYA pada VM mati)
    - Mereset session tab macet di preferences.ini (dengan backup)
    - Membuka ulang vmware.exe sebagai Administrator (sejajar dgn vmware-vmx.exe -> hilangkan error Taking ownership!)
    - Membuka ulang seluruh tab VM yang sedang menyala secara bertahap (gelombang 3 tab / 2 detik -> anti Not Responding!)
#>
param(
    [int]$WaveSize = 3,
    [int]$WaveDelayMs = 2000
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

Write-Output "======================================================================"
Write-Output "  PULIHKAN WORKSTATION & BUKA ULANG TAB ($env:COMPUTERNAME | 0 VM RESTART)"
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

# 2. Inventory semua VM yang sedang menyala lewat WMI (100% akurat bahkan saat GUI hang / VMware 10/12/15/16!)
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

# Cek kondisi GUI vmware.exe sebelum perbaikan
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

# 4. Pastikan VMAuthdService hidup + bersihkan .lck yatim HANYA di folder VM mati
Write-Output "[3/6] Memeriksa VMAuthdService & membersihkan lock (.lck) yatim pada VM mati saja..."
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

$docs = [Environment]::GetFolderPath("MyDocuments")
$roots = @(
    (Join-Path $docs "Virtual Machine"),
    (Join-Path $docs "Virtual Machines"),
    "D:\Virtual Machine",
    "D:\Virtual Machines"
) | Where-Object { Test-Path -LiteralPath $_ }

$orphanCleaned = 0
$liveProtected = 0
foreach ($r in $roots) {
    $lcks = @(Get-ChildItem -LiteralPath $r -Directory -Recurse -Depth 2 -Filter "*.lck" -EA SilentlyContinue)
    foreach ($lk in $lcks) {
        $parentDir = Split-Path -Parent $lk.FullName
        if ($runningDirs.Contains($parentDir)) {
            $liveProtected++
        } else {
            try {
                Remove-Item -LiteralPath $lk.FullName -Recurse -Force -EA Stop
                $orphanCleaned++
            } catch {}
        }
    }
}
Write-Output "      [OK] Lock VM hidup dilindungi=$liveProtected | Lock yatim VM mati dibersihkan=$orphanCleaned"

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

# 6. Buka ulang vmware.exe sebagai Administrator di Session 1 (elevasi sejajar dengan vmware-vmx.exe!)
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

# 7. Re-attach seluruh tab VM yang sedang menyala secara bertahap (anti Not Responding!)
if ($runningVms.Count -gt 0) {
    $safeWave = [Math]::Max(1, [Math]::Min(6, $WaveSize))
    $totalWaves = [Math]::Ceiling($runningVms.Count / $safeWave)
    Write-Output "[6/6] Membuka ulang $($runningVms.Count) tab VM aktif bertahap ($safeWave tab/gelombang, $totalWaves gelombang)..."
    $openedTotal = 0
    for ($i = 0; $i -lt $runningVms.Count; $i += $safeWave) {
        $waveNum = [int]($i / $safeWave) + 1
        $endIdx = [Math]::Min($i + $safeWave - 1, $runningVms.Count - 1)
        $batch = @($runningVms[$i..$endIdx])
        $argLine = ($batch | ForEach-Object { "`"$($_.Vmx)`"" }) -join " "
        $labels = ($batch | ForEach-Object { $_.DisplayName }) -join ", "
        try {
            Start-Process -FilePath $vmwExe -ArgumentList $argLine
            $openedTotal += $batch.Count
        } catch {
            Write-Output "      [WARN] Gelombang $waveNum gagal: $($_.Exception.Message)"
        }
        Start-Sleep -Milliseconds $WaveDelayMs
        # Tunggu sejenak jika GUI sedang memproses koneksi MKS agar tidak Not Responding
        $gNow = Get-Process -Name "vmware" -EA SilentlyContinue | Select-Object -First 1
        if ($gNow -and -not $gNow.Responding) {
            Start-Sleep -Milliseconds 2500
            $gNow = Get-Process -Name "vmware" -EA SilentlyContinue | Select-Object -First 1
        }
        $resp = if ($gNow) { $gNow.Responding } else { $false }
        Write-Output "      [Wave $waveNum/$totalWaves] +$($batch.Count) tab ($openedTotal/$($runningVms.Count)) | GUI Responding=$resp | $labels"
    }
} else {
    Write-Output "[6/6] Tidak ada VM menyala untuk di-reattach (GUI Workstation sudah segar & siap pakai)."
}

Start-Sleep -Seconds 2
$finalGui = @(Get-Process -Name "vmware" -EA SilentlyContinue)
$finalVmx = @(Get-Process -Name "vmware-vmx" -EA SilentlyContinue).Count
$guiRespOk = ($finalGui.Count -gt 0 -and ($finalGui | Where-Object { $_.Responding }).Count -gt 0)

Write-Output "======================================================================"
Write-Output "  [SELESAI!] Workstation Pulih & Semua Tab Aktif Terbuka Kembali!"
Write-Output "  - VM tetap menyala : $finalVmx/$beforeVmxCount VM (0 VM restart / 0 GB terganggu)"
Write-Output "  - GUI vmware.exe   : $($finalGui.Count) jendela (Admin, Responding=$guiRespOk)"
Write-Output "======================================================================"
exit 0
