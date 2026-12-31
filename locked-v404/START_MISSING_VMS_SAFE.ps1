<#
.SYNOPSIS
    START_MISSING_VMS_SAFE.ps1 v1.0 — Nyalakan semua VM yang belum menyala di PC ini secara aman (Anti-SSD + live log + FixViewOnly SOP v9.0)
    - Menghentikan proses powershell hub_repo_* yang mungkin masih nyangkut di tahap start
    - Mengecek error vmrun asli pada VM pertama yang mati, bersihkan .lck yatim pada VM mati saja
    - Jika vmware.exe memblokir vmrun start (kasus VMware 10 GUI), tutup GUI vmware.exe sementara (0% mematikan vmware-vmx.exe yg sudah jalan!), nyalakan semua VM tersisa, lalu buka kembali GUI via Open VM v9.0 -FixViewOnly!
#>
param(
    [string]$OpenVmV8Url = "https://raw.githubusercontent.com/densus23m-tech/neodygi/173064b3822a30e4936a3bfff426946317700ec8/locked-v404/TEST_OPEN_VM_V8.ps1"
)

$ErrorActionPreference = "Continue"
try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch {}

function Resolve-Vmrun {
    foreach ($c in @(
        "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe",
        "C:\Program Files\VMware\VMware Workstation\vmrun.exe"
    )) { if (Test-Path -LiteralPath $c) { return $c } }
    return ""
}

function Get-RunningVmxSet {
    $set = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    try {
        foreach ($p in @(Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe' OR Name='vmware-vmx-debug.exe'" -EA SilentlyContinue)) {
            $cl = [string]$p.CommandLine
            if ($cl -match '"([^"]+\.vmx)"' -or $cl -match '([^\s"]+\.vmx)') {
                $null = $set.Add($Matches[1].Trim())
            }
        }
    } catch {}
    return $set
}

function Get-VmxOrder([string]$vp) {
    $bn = [System.IO.Path]::GetFileNameWithoutExtension($vp)
    $parent = Split-Path -Leaf (Split-Path -Parent $vp)
    if ($bn -match '(\d+)') { return [int]$Matches[1] }
    if ($parent -match '(\d+)') { return [int]$Matches[1] }
    return 9999
}

function Clean-OrphanLocks([string]$vmx) {
    $vDir = Split-Path -Parent $vmx
    if ($vDir -and (Test-Path -LiteralPath $vDir)) {
        foreach ($f in @(Get-ChildItem -LiteralPath $vDir -Force -EA SilentlyContinue | Where-Object { $_.Name -match '(?i)\.(lck|vmss|vmx~)$' })) {
            try { Remove-Item -LiteralPath $f.FullName -Recurse -Force -EA SilentlyContinue } catch {}
        }
    }
}

function Invoke-VmrunStart([string]$vmrun, [string]$vmx, [int]$timeoutMs = 30000) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $vmrun
    $psi.Arguments = "-T ws start `"$vmx`" nogui"
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $p = [System.Diagnostics.Process]::Start($psi)
    $tO = $p.StandardOutput.ReadToEndAsync(); $tE = $p.StandardError.ReadToEndAsync()
    $ex = $p.WaitForExit($timeoutMs)
    if (-not $ex) { try { $p.Kill() } catch {} }
    $out = if ($ex) { try { (($tO.GetAwaiter().GetResult()) + " " + ($tE.GetAwaiter().GetResult())).Trim() } catch { "" } } else { "TIMEOUT_${timeoutMs}ms" }
    $ec = if ($ex) { $p.ExitCode } else { -99 }
    try { $p.Dispose() } catch {}
    return [PSCustomObject]@{ ExitCode = $ec; Output = $out }
}

# 1. Hentikan powershell script FIX_VM_MCR_PATH lama yg masih nyangkut di tahap [5/5] (kecuali PID sendiri!)
$myPid = $PID
foreach ($ps in @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -EA SilentlyContinue)) {
    if ([int]$ps.ProcessId -eq $myPid) { continue }
    $cl = [string]$ps.CommandLine
    if ($cl -match 'hub_repo_.*\.ps1' -and $cl -match 'WaitInstallSec') {
        [Console]::WriteLine("[CLEANUP] Menghentikan proses PowerShell lama yang nyangkut (PID=$($ps.ProcessId))...")
        try { Stop-Process -Id ([int]$ps.ProcessId) -Force -EA SilentlyContinue } catch {}
        Start-Sleep -Seconds 1
    }
}
# Bersihkan juga vmrun.exe yang masih tergantung
foreach ($vr in @(Get-Process -Name "vmrun" -EA SilentlyContinue)) {
    try { Stop-Process -Id $vr.Id -Force -EA SilentlyContinue } catch {}
}

$vmrun = Resolve-Vmrun
if (-not $vmrun) { [Console]::WriteLine("[ERROR] vmrun.exe tidak ditemukan!"); exit 1 }

# 2. Kumpulkan seluruh VM target dari inventory.vmls (100% hormati folder CADANGAN + AutoBootFolders!) + yang sedang berjalan
$s2HostDir = Join-Path ([Environment]::GetFolderPath("MyDocuments")) "VMwareBot\Host"
$s2PcName = ""
$cfgAutoBootFolders = @()
try {
    $s2Cfg = Join-Path $s2HostDir "config.ini"
    if (Test-Path -LiteralPath $s2Cfg) {
        foreach ($cl in [System.IO.File]::ReadAllLines($s2Cfg, [System.Text.Encoding]::UTF8)) {
            $tcl = $cl.Trim()
            if ($tcl -match '^PcName\s*=\s*(.+)$') { $s2PcName = $Matches[1].Trim() }
            elseif ($tcl -match '^AutoBootFolders\s*=\s*(.+)$') {
                $cfgAutoBootFolders = @($Matches[1].Trim() -split '[,;|]' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
            }
        }
    }
} catch {}

$allSet = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
$runSet = Get-RunningVmxSet
foreach ($r in $runSet) { $null = $allSet.Add([System.IO.Path]::GetFullPath($r)) }
$invPath = Join-Path ([Environment]::GetFolderPath("ApplicationData")) "VMware\inventory.vmls"
if (Test-Path -LiteralPath $invPath) {
    $invEntries = @{}
    foreach ($ln in [System.IO.File]::ReadAllLines($invPath, [System.Text.Encoding]::Default)) {
        if ($ln -match '^(vmlist\d+)\.([A-Za-z0-9_]+)\s*=\s*"(.*)"\s*$') {
            $iid = $Matches[1]; $ik = $Matches[2]; $iv = $Matches[3]
            if (-not $invEntries.ContainsKey($iid)) { $invEntries[$iid] = @{} }
            $invEntries[$iid][$ik] = $iv
        }
    }
    $folderMap = @{}
    foreach ($e in $invEntries.Values) {
        $ec = [string]$e["config"]; $et = [string]$e["Type"]; $ei = [string]$e["ItemID"]; $ed = [string]$e["DisplayName"]; $eu = [string]$e["UUID"]
        if (($et -eq "2" -or $ec -match '^folder' -or $eu -match '^folder:' -or -not $ec) -and $ei -and $ed) {
            $folderMap[$ei] = $ed
        }
    }
    $hasValidExplicit = $false
    if ($cfgAutoBootFolders.Count -gt 0 -and $folderMap.Count -gt 0) {
        foreach ($fnVal in $folderMap.Values) {
            if ($cfgAutoBootFolders -contains $fnVal.Trim()) { $hasValidExplicit = $true; break }
        }
    }
    $skippedCadangan = 0
    foreach ($e in $invEntries.Values) {
        $vp = ([string]$e["config"]).Trim() -replace '\\\\', '\'
        if (-not $vp -or -not $vp.EndsWith(".vmx", [System.StringComparison]::OrdinalIgnoreCase)) { continue }
        if (-not (Test-Path -LiteralPath $vp)) { continue }
        $pidVal = [string]$e["ParentID"]
        $fName = if ($pidVal -and $folderMap.ContainsKey($pidVal)) { $folderMap[$pidVal].Trim() } else { "" }
        if ($fName) {
            if ($hasValidExplicit) {
                if ($cfgAutoBootFolders -notcontains $fName) { $skippedCadangan++; continue }
            } elseif ($fName -match '(?i)cadangan|backup|bak|off|mati|hapus|unused|arsip|nonaktif|old|rusak|master|template|sisa|sampah|out\s*clan') {
                $skippedCadangan++; continue
            }
        } elseif ($folderMap.Count -gt 0) {
            # Jika sudah ada folder aktif, VM tercecer di root diabaikan
            $skippedCadangan++; continue
        }
        if ($vp -match '(?i)cadangan|master|backup|template') { $skippedCadangan++; continue }
        $null = $allSet.Add([System.IO.Path]::GetFullPath($vp))
    }
    if ($skippedCadangan -gt 0) {
        [Console]::WriteLine("[CADANGAN LOCK] $skippedCadangan VM di folder CADANGAN/non-aktif 100% DILEWATI (tidak akan dinyalakan)!")
    }
}
$allVms = @($allSet | Sort-Object { Get-VmxOrder $_ }, { $_ })

# GUARD KHUSUS PC SCRAPE 2: jangan pernah menyalakan VM WEB idle (maks 10 VM dari scrape2_active_vms.json, default PB VM 1..8)!
if (($s2PcName -match '(?i)\bSCRAPE\s*2\b') -or ($env:COMPUTERNAME -match '(?i)\bSCRAPE\s*2\b')) {
    $s2Allowed = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    $s2Json = Join-Path $s2HostDir "scrape2_active_vms.json"
    if (Test-Path -LiteralPath $s2Json) {
        try {
            $obj = (Get-Content -LiteralPath $s2Json -Raw -Encoding UTF8) | ConvertFrom-Json
            $arr = @($obj.vmxPaths | Where-Object { $_ -and (Test-Path -LiteralPath $_) })
            if ($arr.Count -ge 1 -and $arr.Count -le 10) {
                foreach ($p in $arr) { $null = $s2Allowed.Add([System.IO.Path]::GetFullPath($p)) }
            }
        } catch {}
    }
    if ($s2Allowed.Count -eq 0) {
        $pbOnly = @($allVms | Where-Object { $_ -notmatch '(?i)(?:^|[\s\\/_-])VM[\s_-]*WEB\b' } | Select-Object -First 8)
        foreach ($p in $pbOnly) { $null = $s2Allowed.Add([System.IO.Path]::GetFullPath($p)) }
    }
    $beforeCnt = $allVms.Count
    $allVms = @($allVms | Where-Object { $s2Allowed.Contains([System.IO.Path]::GetFullPath($_)) })
    [Console]::WriteLine("[PC SCRAPE 2 GUARD] Filter selektif aktif: $($allVms.Count)/$beforeCnt VM target (VM WEB idle 100% di-skip anti CPU bottleneck!)")
}

$missing = @($allVms | Where-Object { -not $runSet.Contains($_) })

[Console]::WriteLine("========================================================================")
[Console]::WriteLine("  START_MISSING_VMS_SAFE v1.0 | Total=$($allVms.Count) | Menyala=$($runSet.Count) | Mati=$($missing.Count)")
[Console]::WriteLine("========================================================================")

if ($missing.Count -eq 0) {
    [Console]::WriteLine("[OK] Semua $($allVms.Count)/$($allVms.Count) VM sudah menyala!")
    exit 0
}

# 3. Uji coba 1 VM mati dulu untuk melihat diagnosa asli jika ada lock / konflik GUI VMware 10
$firstVmx = $missing[0]
Clean-OrphanLocks $firstVmx
$probe = Invoke-VmrunStart -vmrun $vmrun -vmx $firstVmx -timeoutMs 25000
$runSet = Get-RunningVmxSet
[Console]::WriteLine("[PROBE] $([System.IO.Path]::GetFileNameWithoutExtension($firstVmx)) -> EC=$($probe.ExitCode) Alive=$($runSet.Contains($firstVmx)) Out=$($probe.Output)")

if (-not $runSet.Contains($firstVmx)) {
    $guiProcs = @(Get-Process -Name "vmware" -EA SilentlyContinue)
    if ($guiProcs.Count -gt 0) {
        [Console]::WriteLine("[VMWARE-10 GUI FIX] Menutup jendela GUI vmware.exe sementara (tanpa mematikan $($runSet.Count) VM yang berjalan) agar vmrun bebas lock...")
        foreach ($gp in $guiProcs) { try { Stop-Process -Id $gp.Id -Force -EA SilentlyContinue } catch {} }
        Start-Sleep -Seconds 3
    }
}

# 4. Nyalakan semua VM yang masih mati secara bertahap (gelombang 9 VM, jeda 25 detik, Anti-SSD!)
$runSet = Get-RunningVmxSet
$todo = @($allVms | Where-Object { -not $runSet.Contains($_) })
$waveSize = 9
$totalWaves = [int][Math]::Ceiling($todo.Count / [double]$waveSize)
for ($w = 0; $w -lt $totalWaves; $w++) {
    $sI = $w * $waveSize; $eI = [Math]::Min($sI + $waveSize - 1, $todo.Count - 1)
    $wave = @($todo[$sI..$eI]); $wNum = $w + 1
    [Console]::WriteLine("[GELOMBANG $wNum/$totalWaves] Menyalakan $($wave.Count) VM...")
    foreach ($vx in $wave) {
        $runSet = Get-RunningVmxSet
        if ($runSet.Contains($vx)) { continue }
        Clean-OrphanLocks $vx
        $res = Invoke-VmrunStart -vmrun $vmrun -vmx $vx -timeoutMs 35000
        $runSet = Get-RunningVmxSet
        if (-not $runSet.Contains($vx)) {
            [Console]::WriteLine("  [WARN] $([System.IO.Path]::GetFileNameWithoutExtension($vx)) EC=$($res.ExitCode) Out=$($res.Output) -> retry 1x")
            Start-Sleep -Seconds 2
            Clean-OrphanLocks $vx
            $res2 = Invoke-VmrunStart -vmrun $vmrun -vmx $vx -timeoutMs 35000
            $runSet = Get-RunningVmxSet
            if (-not $runSet.Contains($vx)) {
                [Console]::WriteLine("  [FAIL] $([System.IO.Path]::GetFileNameWithoutExtension($vx)) EC=$($res2.ExitCode) Out=$($res2.Output)")
            }
        }
        Start-Sleep -Milliseconds 1800
    }
    $runSet = Get-RunningVmxSet
    [Console]::WriteLine("[GELOMBANG $wNum/$totalWaves SELESAI] Total menyala sekarang: $($runSet.Count)/$($allVms.Count) VM")
    if ($wNum -lt $totalWaves) { Start-Sleep -Seconds 25 }
}

# 5. Tata ulang tampilan GUI Workstation SOP v9.0 dengan mode -FixViewOnly (0% restart VM!)
$tmpSop = Join-Path ([System.IO.Path]::GetFullPath($env:TEMP)) "OPEN_VM_V90_FIXVIEW.ps1"
try {
    $wc = New-Object System.Net.WebClient
    $wc.DownloadFile($OpenVmV8Url, $tmpSop)
    $wc.Dispose()
    $psiSop = New-Object System.Diagnostics.ProcessStartInfo
    $psiSop.FileName = "powershell.exe"
    $psiSop.Arguments = "-NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$tmpSop`" -FixViewOnly -NoPrompt"
    $psiSop.UseShellExecute = $false; $psiSop.CreateNoWindow = $true
    $psiSop.RedirectStandardOutput = $true; $psiSop.RedirectStandardError = $true
    $pSop = [System.Diagnostics.Process]::Start($psiSop)
    $null = $pSop.StandardOutput.ReadToEndAsync(); $null = $pSop.StandardError.ReadToEndAsync()
    $exSop = $pSop.WaitForExit(110000)
    if (-not $exSop) { try { $pSop.Kill() } catch {} }
    [Console]::WriteLine("[WORKSTATION SOP v9.0 -FixViewOnly] Selesai (Exited=$exSop)")
    try { $pSop.Dispose() } catch {}
} catch {}
try { if (Test-Path -LiteralPath $tmpSop) { Remove-Item -LiteralPath $tmpSop -Force -EA SilentlyContinue } } catch {}

$finalRun = (Get-RunningVmxSet).Count
[Console]::WriteLine("========================================================================")
[Console]::WriteLine("  [SELESAI!] VM Menyala: $finalRun/$($allVms.Count) VM")
[Console]::WriteLine("========================================================================")
exit 0
