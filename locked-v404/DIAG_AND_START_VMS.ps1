<#
.SYNOPSIS
    DIAG_AND_START_VMS.ps1 — Diagnosa akar masalah VM mati (cek vmware.log, Commit Charge/Pagefile, vmware.exe GUI) lalu nyalakan semua VM yang mati!
#>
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

# Stop old START_MISSING_VMS_SAFE if still looping
foreach ($ps in @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -EA SilentlyContinue)) {
    if ([int]$ps.ProcessId -eq $PID) { continue }
    $cl = [string]$ps.CommandLine
    if ($cl -match 'hub_repo_.*\.ps1') {
        [Console]::WriteLine("[CLEANUP] Stop old hub_repo ps PID=$($ps.ProcessId)")
        try { Stop-Process -Id ([int]$ps.ProcessId) -Force -EA SilentlyContinue } catch {}
    }
}
foreach ($vr in @(Get-Process -Name "vmrun" -EA SilentlyContinue)) { try { Stop-Process -Id $vr.Id -Force -EA SilentlyContinue } catch {} }

# 1. Cek RAM, Commit Charge, Pagefile, Disk, vmware.exe, VMwareWatchdog
$os = Get-CimInstance Win32_OperatingSystem
$pf = @(Get-CimInstance Win32_PageFileUsage -EA SilentlyContinue)
$vmwGui = @(Get-Process -Name "vmware" -EA SilentlyContinue)
$wdProc = @(Get-Process -Name "VMwareWatchdog" -EA SilentlyContinue)
[Console]::WriteLine("=== HOST DIAG ($env:COMPUTERNAME) ===")
[Console]::WriteLine("RAM Free/Total: $([math]::Round($os.FreePhysicalMemory/1024))MB / $([math]::Round($os.TotalVisibleMemorySize/1024))MB")
[Console]::WriteLine("Virtual/Commit Free/Total: $([math]::Round($os.FreeVirtualMemory/1024))MB / $([math]::Round($os.TotalVirtualMemorySize/1024))MB")
foreach ($p in $pf) { [Console]::WriteLine("PageFile $($p.Name): Current=$($p.CurrentUsage)MB / Alloc=$($p.AllocatedBaseSize)MB / Peak=$($p.PeakUsage)MB") }
[Console]::WriteLine("vmware.exe GUI count=$($vmwGui.Count) | VMwareWatchdog count=$($wdProc.Count)")

# 2. List running vs stopped VMs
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
[Console]::WriteLine("Total=$($allVms.Count) | Running=$($runSet.Count) | Stopped=$($stopped.Count)")
[Console]::WriteLine("Stopped list: " + (($stopped | ForEach-Object { [System.IO.Path]::GetFileNameWithoutExtension($_) }) -join ", "))

# 3. Inspect vmware.log of first 2 stopped VMs (exact reason why it exited!)
foreach ($sv in @($stopped | Select-Object -First 2)) {
    $vDir = Split-Path -Parent $sv
    $vLog = Join-Path $vDir "vmware.log"
    [Console]::WriteLine("=== vmware.log TAIL: $([System.IO.Path]::GetFileNameWithoutExtension($sv)) ===")
    if (Test-Path -LiteralPath $vLog) {
        $fi = Get-Item -LiteralPath $vLog
        [Console]::WriteLine("  LastWrite=$($fi.LastWriteTime) Size=$($fi.Length)")
        foreach ($ln in @(Get-Content -LiteralPath $vLog -Tail 22 -EA SilentlyContinue)) {
            if ($ln -match 'error|fail|msg\.|exit|power|memory|lock|denied|abort|panic|shutdown|suspend|cannot|unable|resource|gui|mks') {
                [Console]::WriteLine("  $ln")
            }
        }
        [Console]::WriteLine("  --- last 6 raw lines ---")
        foreach ($ln in @(Get-Content -LiteralPath $vLog -Tail 6 -EA SilentlyContinue)) { [Console]::WriteLine("  $ln") }
    } else {
        [Console]::WriteLine("  (no vmware.log)")
    }
}

# 4. Also check HostSheetBridge / VMwareWatchdog log tail (in case Watchdog stopped VMs!)
$docsDir = [Environment]::GetFolderPath("MyDocuments")
foreach ($lf in @(
    (Join-Path $docsDir "VMwareBot\Watchdog\watchdog.log"),
    (Join-Path $docsDir "VMwareBot\Host\host_bridge.log")
)) {
    if (Test-Path -LiteralPath $lf) {
        [Console]::WriteLine("=== LOG TAIL: $(Split-Path -Leaf $lf) ===")
        foreach ($ln in @(Get-Content -LiteralPath $lf -Tail 12 -EA SilentlyContinue)) { [Console]::WriteLine("  $ln") }
    }
}

# 5. Tutup vmware.exe GUI dulu (0% mematikan vmware-vmx.exe!) -> nyalakan semua VM yang mati dengan vmrun nogui -> cek hidup 15 detik!
$vmrun = Resolve-Vmrun
if ($stopped.Count -gt 0 -and $vmrun) {
    $guiNow = @(Get-Process -Name "vmware" -EA SilentlyContinue)
    if ($guiNow.Count -gt 0) {
        [Console]::WriteLine("[FIX] Menutup GUI vmware.exe ($($guiNow.Count) proc) agar bebas lock VMware 10 saat start sisa $($stopped.Count) VM...")
        foreach ($g in $guiNow) { try { Stop-Process -Id $g.Id -Force -EA SilentlyContinue } catch {} }
        Start-Sleep -Seconds 3
        $afterGui = (Get-RunningVmxSet).Count
        [Console]::WriteLine("[CHECK] VM tetap menyala setelah tutup GUI: $afterGui/$($allVms.Count)")
    }
    $runSet = Get-RunningVmxSet
    $todo = @($allVms | Where-Object { -not $runSet.Contains($_) })
    $waveSize = 9
    $totalWaves = [int][Math]::Ceiling($todo.Count / [double]$waveSize)
    for ($w = 0; $w -lt $totalWaves; $w++) {
        $sI = $w * $waveSize; $eI = [Math]::Min($sI + $waveSize - 1, $todo.Count - 1)
        $wave = @($todo[$sI..$eI]); $wNum = $w + 1
        [Console]::WriteLine("[START WAVE $wNum/$totalWaves] $($wave.Count) VM...")
        foreach ($vx in $wave) {
            $vDir = Split-Path -Parent $vx
            foreach ($lf in @(Get-ChildItem -LiteralPath $vDir -Force -EA SilentlyContinue | Where-Object { $_.Name -match '(?i)\.(lck|vmss|vmx~)$' })) {
                try { Remove-Item -LiteralPath $lf.FullName -Recurse -Force -EA SilentlyContinue } catch {}
            }
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = $vmrun; $psi.Arguments = "-T ws start `"$vx`" nogui"
            $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
            $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
            $p = [System.Diagnostics.Process]::Start($psi)
            $tO = $p.StandardOutput.ReadToEndAsync(); $tE = $p.StandardError.ReadToEndAsync()
            $ex = $p.WaitForExit(35000)
            if (-not $ex) { try { $p.Kill() } catch {} }
            $out = if ($ex) { (($tO.GetAwaiter().GetResult()) + " " + ($tE.GetAwaiter().GetResult())).Trim() } else { "TIMEOUT_35s" }
            $ec = if ($ex) { $p.ExitCode } else { -99 }
            try { $p.Dispose() } catch {}
            $alive = (Get-RunningVmxSet).Contains($vx)
            if (-not $alive -or $ec -ne 0) {
                [Console]::WriteLine("  [ITEM] $([System.IO.Path]::GetFileNameWithoutExtension($vx)) EC=$ec Alive=$alive Out=$out")
            }
            Start-Sleep -Milliseconds 1800
        }
        $nowAlive = (Get-RunningVmxSet).Count
        [Console]::WriteLine("[WAVE $wNum/$totalWaves DONE] Menyala: $nowAlive/$($allVms.Count)")
        if ($wNum -lt $totalWaves) { Start-Sleep -Seconds 25 }
    }
    Start-Sleep -Seconds 10
    $finalAlive = (Get-RunningVmxSet).Count
    [Console]::WriteLine("=== FINAL ALIVE BEFORE GUI: $finalAlive/$($allVms.Count) ===")
    if ($finalAlive -gt 0) {
        $tmpSop = Join-Path ([System.IO.Path]::GetFullPath($env:TEMP)) "OPEN_VM_V90_DIAG.ps1"
        try {
            $wc = New-Object System.Net.WebClient
            $wc.DownloadFile("https://raw.githubusercontent.com/densus23m-tech/neodygi/63f0bbc7e8daaaa8c41e797ed0c369fee7a2e1d6/locked-v404/TEST_OPEN_VM_V8.ps1", $tmpSop)
            $wc.Dispose()
            $psiSop = New-Object System.Diagnostics.ProcessStartInfo
            $psiSop.FileName = "powershell.exe"
            $psiSop.Arguments = "-NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$tmpSop`" -FixViewOnly -NoPrompt"
            $psiSop.UseShellExecute = $false; $psiSop.CreateNoWindow = $true
            $pSop = [System.Diagnostics.Process]::Start($psiSop)
            $exSop = $pSop.WaitForExit(110000)
            if (-not $exSop) { try { $pSop.Kill() } catch {} }
            [Console]::WriteLine("[WORKSTATION SOP v9.0 -FixViewOnly] Exited=$exSop | FinalAlive=$((Get-RunningVmxSet).Count)/$($allVms.Count)")
            try { $pSop.Dispose() } catch {}
        } catch {}
        try { if (Test-Path -LiteralPath $tmpSop) { Remove-Item -LiteralPath $tmpSop -Force -EA SilentlyContinue } } catch {}
    }
}
exit 0
