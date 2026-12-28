<#
.SYNOPSIS
    START_VMS_NATIVE_VMW10.ps1 — Nyalakan sisa VM yang mati di VMware 10 secara native via vmware.exe -x (bebas deadlock VIX vmrun nogui!) lalu tata GUI via -FixViewOnly!
#>
param(
    [string]$OpenVmV8Url = "https://raw.githubusercontent.com/densus23m-tech/neodygi/63f0bbc7e8daaaa8c41e797ed0c369fee7a2e1d6/locked-v404/TEST_OPEN_VM_V8.ps1"
)
$ErrorActionPreference = "Continue"
try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch {}

$vmwareExe = @(
    "C:\Program Files (x86)\VMware\VMware Workstation\vmware.exe",
    "C:\Program Files\VMware\VMware Workstation\vmware.exe"
) | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
if (-not $vmwareExe) { [Console]::WriteLine("[ERROR] vmware.exe tidak ditemukan!"); exit 1 }

function Get-RunningVmxSet {
    $set = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    try {
        foreach ($p in @(Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe' OR Name='vmware-vmx-debug.exe'" -EA SilentlyContinue)) {
            $cl = [string]$p.CommandLine
            if ($cl -match '"([^"]+\.vmx)"' -or $cl -match '([^\s"]+\.vmx)') { $null = $set.Add($Matches[1].Trim()) }
        }
    } catch {}
    return $set
}

function Get-VmxOrder([string]$vp) {
    $bn = [System.IO.Path]::GetFileNameWithoutExtension($vp)
    if ($bn -match '(\d+)') { return [int]$Matches[1] }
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

$runSet = Get-RunningVmxSet
$allSet = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
foreach ($r in $runSet) { $null = $allSet.Add($r) }
$invPath = Join-Path ([Environment]::GetFolderPath("ApplicationData")) "VMware\inventory.vmls"
if (Test-Path -LiteralPath $invPath) {
    foreach ($ln in [System.IO.File]::ReadAllLines($invPath, [System.Text.Encoding]::Default)) {
        if ($ln -match '^\s*vmlist\d+\.config\s*=\s*"([^"]+\.vmx)"') {
            $vp = $Matches[1].Trim() -replace '\\\\', '\'
            if ($vp -notmatch '(?i)cadangan|master|backup|template|00' -and (Test-Path -LiteralPath $vp)) { $null = $allSet.Add($vp) }
        }
    }
}
$allVms = @($allSet | Sort-Object { Get-VmxOrder $_ }, { $_ })
$stopped = @($allVms | Where-Object { -not $runSet.Contains($_) })

[Console]::WriteLine("=== START_VMS_NATIVE_VMW10 | Total=$($allVms.Count) | Running=$($runSet.Count) | Stopped=$($stopped.Count) ===")
if ($stopped.Count -eq 0) {
    [Console]::WriteLine("[OK] Semua $($allVms.Count)/$($allVms.Count) VM sudah menyala!")
    exit 0
}

# Pastikan tidak ada proses vmrun.exe yang tersisa
foreach ($vr in @(Get-Process -Name "vmrun" -EA SilentlyContinue)) { try { Stop-Process -Id $vr.Id -Force -EA SilentlyContinue } catch {} }

# Uji 1 VM dulu dengan vmware.exe -x (native VMware 10 power-on!)
$probeVmx = $stopped[0]
$probeLog = Join-Path (Split-Path -Parent $probeVmx) "vmware.log"
$beforeLw = if (Test-Path -LiteralPath $probeLog) { (Get-Item -LiteralPath $probeLog).LastWriteTime } else { [DateTime]::MinValue }
Clean-OrphanLocks $probeVmx
[Console]::WriteLine("[PROBE NATIVE] Launching: $vmwareExe -x `"$probeVmx`"")
Start-Process -FilePath $vmwareExe -ArgumentList "-x `"$probeVmx`""
Start-Sleep -Seconds 14
$afterSet = Get-RunningVmxSet
$afterLw = if (Test-Path -LiteralPath $probeLog) { (Get-Item -LiteralPath $probeLog).LastWriteTime } else { [DateTime]::MinValue }
[Console]::WriteLine("[PROBE RESULT] Alive=$($afterSet.Contains($probeVmx)) | TotalRunning=$($afterSet.Count)/$($allVms.Count) | LogUpdated=$($afterLw -gt $beforeLw) ($afterLw)")

if (-not $afterSet.Contains($probeVmx)) {
    [Console]::WriteLine("[DIAG] Probe failed to stay alive! Checking last 15 lines of $probeLog...")
    if (Test-Path -LiteralPath $probeLog) {
        foreach ($ln in @(Get-Content -LiteralPath $probeLog -Tail 15 -EA SilentlyContinue)) { [Console]::WriteLine("  $ln") }
    }
    # Cek popup dialog di vmware.exe jika ada!
    try {
        Add-Type -AssemblyName UIAutomationClient -EA SilentlyContinue
        $root = [System.Windows.Automation.AutomationElement]::RootElement
        foreach ($w in @($root.FindAll([System.Windows.Automation.TreeScope]::Children, [System.Windows.Automation.Condition]::TrueCondition))) {
            $nm = $w.Current.Name
            if ($nm -match 'VMware|Error|Warning|Message|Question|Ownership|Moved|Copied|Memory') {
                [Console]::WriteLine("  [DESKTOP WINDOW] $nm (Class=$($w.Current.ClassName))")
            }
        }
    } catch {}
    exit 1
}

# Sukses! Nyalakan sisa VM secara bertahap (gelombang 8 VM, stagger 3s, jeda antar gelombang 25s, Anti-SSD!)
$todo = @($allVms | Where-Object { -not $afterSet.Contains($_) })
$waveSize = 8
$totalWaves = [int][Math]::Ceiling($todo.Count / [double]$waveSize)
for ($w = 0; $w -lt $totalWaves; $w++) {
    $sI = $w * $waveSize; $eI = [Math]::Min($sI + $waveSize - 1, $todo.Count - 1)
    $wave = @($todo[$sI..$eI]); $wNum = $w + 1
    [Console]::WriteLine("[GELOMBANG $wNum/$totalWaves] Menyalakan $($wave.Count) VM via vmware.exe -x...")
    foreach ($vx in $wave) {
        Clean-OrphanLocks $vx
        Start-Process -FilePath $vmwareExe -ArgumentList "-x `"$vx`""
        Start-Sleep -Seconds 3
    }
    Start-Sleep -Seconds 10
    $nowRun = (Get-RunningVmxSet).Count
    [Console]::WriteLine("[GELOMBANG $wNum/$totalWaves SELESAI] Total menyala sekarang: $nowRun/$($allVms.Count) VM")
    if ($wNum -lt $totalWaves) { Start-Sleep -Seconds 20 }
}

Start-Sleep -Seconds 12
$preSopRun = (Get-RunningVmxSet).Count
[Console]::WriteLine("[PRE-SOP CHECK] Total menyala: $preSopRun/$($allVms.Count) VM")

# Tata rapi tampilan GUI VMware 10 (1 jendela, Tutup Library, Small Thumbnails, Resize) — 0% restart VM!
$tmpSop = Join-Path ([System.IO.Path]::GetFullPath($env:TEMP)) "OPEN_VM_V90_NATIVE.ps1"
try {
    $wc = New-Object System.Net.WebClient
    $wc.DownloadFile($OpenVmV8Url, $tmpSop)
    $wc.Dispose()
    $psiSop = New-Object System.Diagnostics.ProcessStartInfo
    $psiSop.FileName = "powershell.exe"
    $psiSop.Arguments = "-NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$tmpSop`" -FixViewOnly -NoPrompt"
    $psiSop.UseShellExecute = $false; $psiSop.CreateNoWindow = $true
    $pSop = [System.Diagnostics.Process]::Start($psiSop)
    $exSop = $pSop.WaitForExit(110000)
    if (-not $exSop) { try { $pSop.Kill() } catch {} }
    [Console]::WriteLine("[WORKSTATION SOP v9.0 -FixViewOnly] Exited=$exSop")
    try { $pSop.Dispose() } catch {}
} catch {}
try { if (Test-Path -LiteralPath $tmpSop) { Remove-Item -LiteralPath $tmpSop -Force -EA SilentlyContinue } } catch {}

$finalRun = (Get-RunningVmxSet).Count
[Console]::WriteLine("========================================================================")
[Console]::WriteLine("  [SELESAI!] VM Menyala: $finalRun/$($allVms.Count) VM")
[Console]::WriteLine("========================================================================")
exit 0
