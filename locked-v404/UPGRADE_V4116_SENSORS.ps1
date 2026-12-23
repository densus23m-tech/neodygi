<#
.SYNOPSIS
    UPGRADE_V4116_SENSORS.ps1 — Atomic Zero-VM-Downtime Upgrade to HostSheetBridge v4.1.21 + VMQueueAgent v3.9.12
      1. Ensures official Microsoft-signed PawnIO 2.2.0 driver (real Ryzen/Intel CPU temp)
      2. Ensures SHA256-verified LibreHardwareMonitorLib v0.9.6 DLLs in <HostDir>\sensors\
      3. Updates Shared Folder VM\VMQueueAgent.exe -> v3.9.12 & Live Zero-Restart pushes to all running VMs!
         (Detects PointBlank.exe - Ordinal Not Found, CB Launcher Error & Stuck CHEAT BLOCKER -> triggers Host Stop-All + Start-All!)
      4. Atomically swaps HostSheetBridge.exe -> v4.1.21 & restarts ONLY HostSheetBridge (0 VM restarts!)
#>
param(
    [string]$ExeUrl = "https://raw.githubusercontent.com/densus23m-tech/neodygi/9c179eeb31054a6311808e925a094fbfbe6da630/locked-v404/HostSheetBridge_v4121.exe",
    [string]$ExeSha256 = "4bc84ba5fd760aeb8fb459c8f388a1700b41b785efaf8601ab2b1e5b569d6ab3",
    [string]$VmAgentUrl = "https://raw.githubusercontent.com/densus23m-tech/neodygi/9c179eeb31054a6311808e925a094fbfbe6da630/locked-v404/VMQueueAgent_v3912.exe",
    [string]$VmAgentSha256 = "d502af7ff0a47dd72ad0d4d938075ba5200361b06c3402eab19ac11953cf1aa3",
    [string]$SensorsUrl = "https://raw.githubusercontent.com/densus23m-tech/neodygi/f80435dabb9651950a00c4a300de029b1edc88cc/locked-v404/lhm_sensors_v096.zip",
    [string]$SensorsSha256 = "95f7f97fd3b54c9cf88153fa5c63946d9e0ee1ced8a04629aef6d9794b5fa3ec",
    [string]$PawnIoUrl = "https://github.com/namazso/PawnIO.Setup/releases/download/2.2.0/PawnIO_setup.exe"
)

$ErrorActionPreference = "Stop"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

function Get-Sha256Lower([string]$path) {
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $fs = [System.IO.File]::OpenRead($path)
        try { return ([BitConverter]::ToString($sha.ComputeHash($fs)) -replace "-", "").ToLowerInvariant() }
        finally { $fs.Close() }
    } finally { $sha.Dispose() }
}

function Download-FileSafe([string]$url, [string]$dst, [int]$timeoutMs = 60000) {
    $wc = New-Object System.Net.WebClient
    $wc.Headers.Add("User-Agent", "PB-Command-Center/4.1.16")
    try {
        $wc.DownloadFile($url, $dst)
    } finally { $wc.Dispose() }
}

try {
    Write-Output "=== UPGRADE HOSTSHEETBRIDGE v4.1.21 + VMQUEUEAGENT v3.9.12 (CB AUTO-FIX + ZERO VM RESTART) ==="

    # Locate active HostSheetBridge.exe directory
    $hostExe = ""
    $proc = Get-Process -Name "HostSheetBridge" -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($proc) {
        try { $hostExe = $proc.MainModule.FileName } catch {}
    }
    if (-not $hostExe) {
        $docs = [Environment]::GetFolderPath("MyDocuments")
        $cand = Join-Path $docs "VMwareBot\Host\HostSheetBridge.exe"
        if (Test-Path -LiteralPath $cand) { $hostExe = $cand }
    }
    if (-not $hostExe -or -not (Test-Path -LiteralPath $hostExe)) {
        throw "HostSheetBridge.exe tidak ditemukan!"
    }
    $hostDir = Split-Path -Parent $hostExe
    $sensorsDir = Join-Path $hostDir "sensors"
    Write-Output "[INFO] HostDir: $hostDir"

    # STEP 1: Install Microsoft-signed PawnIO 2.2.0 silently (for real AMD Ryzen Tctl/Tdie & Intel DTS CPU temp)
    $pawnInstalled = $false
    try {
        $scOut = (sc.exe query PawnIO 2>&1) -join " "
        if ($scOut -match "RUNNING|STOPPED|PAUSED") { $pawnInstalled = $true }
    } catch {}
    if (-not $pawnInstalled -and (Test-Path -LiteralPath "C:\Program Files\PawnIO\PawnIO.sys")) {
        $pawnInstalled = $true
    }

    if ($pawnInstalled) {
        Write-Output "[1/4] PawnIO driver sudah terpasang -> memastikan service aktif..."
        try { sc.exe start PawnIO 2>&1 | Out-Null } catch {}
    } else {
        Write-Output "[1/4] Mengunduh & memasang driver resmi Microsoft-signed PawnIO 2.2.0 (silent)..."
        $tmpPawn = Join-Path $env:TEMP ("PawnIO_setup_" + (Get-Date -Format "HHmmss") + ".exe")
        try {
            Download-FileSafe $PawnIoUrl $tmpPawn
            if ((Get-Item -LiteralPath $tmpPawn).Length -lt 500000) { throw "PawnIO_setup.exe terlalu kecil" }
            $p = Start-Process -FilePath $tmpPawn -ArgumentList "-install -silent" -WindowStyle Hidden -PassThru
            $okWait = $p.WaitForExit(45000)
            if (-not $okWait) { try { $p.Kill() } catch {}; Write-Output "      [WARN] PawnIO setup timeout (lanjut tetap aman)" }
            else {
                Write-Output "      [OK] PawnIO terpasang (Exit=$($p.ExitCode))"
                try { sc.exe start PawnIO 2>&1 | Out-Null } catch {}
            }
        } catch {
            Write-Output "      [WARN] PawnIO gagal dipasang ($($_.Exception.Message)) — VGA & Clock tetap jalan penuh!"
        } finally {
            try { if (Test-Path -LiteralPath $tmpPawn) { [System.IO.File]::Delete($tmpPawn) } } catch {}
        }
    }

    # STEP 2: Download & extract SHA256-verified LibreHardwareMonitorLib v0.9.6 minimal DLLs
    $lhmDll = Join-Path $sensorsDir "LibreHardwareMonitorLib.dll"
    if ((Test-Path -LiteralPath $lhmDll) -and ((Get-ChildItem -LiteralPath $sensorsDir -Filter "*.dll" -EA SilentlyContinue).Count -ge 10)) {
        Write-Output "[2/4] Sensor DLL LibreHardwareMonitor v0.9.6 sudah terpasang -> lanjut."
    } else {
        Write-Output "[2/4] Memasang sensor DLL LibreHardwareMonitor v0.9.6 ke sensors\..."
        $tmpZip = Join-Path $env:TEMP ("lhm_sensors_" + (Get-Date -Format "HHmmss") + ".zip")
        try {
            Download-FileSafe $SensorsUrl $tmpZip
            $actZipSha = Get-Sha256Lower $tmpZip
            if ($SensorsSha256 -and $actZipSha -ne $SensorsSha256.Trim().ToLowerInvariant()) {
                throw "SHA256 lhm_sensors_v096.zip tidak cocok! Actual=$actZipSha"
            }
            $staging = Join-Path $hostDir "sensors_new"
            if (Test-Path -LiteralPath $staging) { Remove-Item -LiteralPath $staging -Recurse -Force }
            New-Item -ItemType Directory -Path $staging -Force | Out-Null
            Add-Type -AssemblyName System.IO.Compression.FileSystem
            [System.IO.Compression.ZipFile]::ExtractToDirectory($tmpZip, $staging)

            if (-not (Test-Path -LiteralPath $sensorsDir)) { New-Item -ItemType Directory -Path $sensorsDir -Force | Out-Null }
            foreach ($f in (Get-ChildItem -LiteralPath $staging -File)) {
                try { [System.IO.File]::Copy($f.FullName, (Join-Path $sensorsDir $f.Name), $true) } catch {}
            }
            try { Remove-Item -LiteralPath $staging -Recurse -Force -EA SilentlyContinue } catch {}
            Write-Output "      [OK] Sensor DLL siap ($((Get-ChildItem -LiteralPath $sensorsDir -Filter '*.dll').Count) DLL)"
        } finally {
            try { if (Test-Path -LiteralPath $tmpZip) { [System.IO.File]::Delete($tmpZip) } } catch {}
        }
    }

    # STEP 3: Download & SHA256-verify VMQueueAgent_v3912.exe -> update Shared Folder + Live Zero-Restart Push ke semua VM aktif!
    $botRoot = Split-Path -Parent $hostDir
    $vmDir   = Join-Path $botRoot "VM"
    if (-not (Test-Path -LiteralPath $vmDir)) { New-Item -ItemType Directory -Path $vmDir -Force | Out-Null }
    $vmSharedExe = Join-Path $vmDir "VMQueueAgent.exe"
    $fullTemp = [System.IO.Path]::GetFullPath($env:TEMP)

    Write-Output "[3/5] Mengunduh & memverifikasi SHA256 VMQueueAgent_v3912.exe (Deteksi Ordinal + CB Error + Stuck CB)..."
    $needDlVm = $true
    if (Test-Path -LiteralPath $vmSharedExe) {
        try { if ((Get-Sha256Lower $vmSharedExe) -eq $VmAgentSha256.Trim().ToLowerInvariant()) { $needDlVm = $false } } catch {}
    }
    if ($needDlVm) {
        $tmpVm = Join-Path $fullTemp ("VMQueueAgent_v3912_" + (Get-Date -Format "HHmmss") + ".exe")
        Download-FileSafe $VmAgentUrl $tmpVm
        $actVmSha = Get-Sha256Lower $tmpVm
        if ($VmAgentSha256 -and $actVmSha -ne $VmAgentSha256.Trim().ToLowerInvariant()) {
            try { [System.IO.File]::Delete($tmpVm) } catch {}
            throw "SHA256 VMQueueAgent_v3912.exe tidak cocok! Actual=$actVmSha"
        }
        Copy-Item -LiteralPath $tmpVm -Destination $vmSharedExe -Force
        try { [System.IO.File]::Delete($tmpVm) } catch {}
        Write-Output "      [OK] Shared Folder VM\VMQueueAgent.exe diperbarui ke v3.9.12 (SHA256 valid)."
    } else {
        Write-Output "      [OK] Shared Folder VM\VMQueueAgent.exe sudah v3.9.12."
    }

    # Live Zero-Restart Push VMQueueAgent v3.9.12 ke seluruh VM aktif via vmrun (6 paralel, 0 VM restart!)
    $vmrun = ""
    foreach ($vp in @(
        "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe",
        "C:\Program Files\VMware\VMware Workstation\vmrun.exe",
        "C:\Program Files (x86)\VMware\VMware VIX\vmrun.exe",
        "C:\Program Files\VMware\VMware VIX\vmrun.exe"
    )) { if (Test-Path -LiteralPath $vp) { $vmrun = $vp; break } }

    $runningVmx = New-Object 'System.Collections.Generic.List[string]'
    $seenVmx = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($pr in @(Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe' OR Name='vmware-vmx-debug.exe'" -EA SilentlyContinue)) {
        $cl = [string]$pr.CommandLine
        $m = [regex]::Match($cl, '"([^"]+\.vmx)"', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
        if (-not $m.Success) { $m = [regex]::Match($cl, '([A-Za-z]:\\[^\s"]+\.vmx)', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase) }
        if ($m.Success) {
            $pVmx = $m.Groups[1].Value
            if ((Test-Path -LiteralPath $pVmx) -and $seenVmx.Add($pVmx)) { $runningVmx.Add($pVmx) }
        }
    }

    if ($vmrun -and $runningVmx.Count -gt 0 -and (Test-Path -LiteralPath $vmSharedExe)) {
        Write-Output "      [LIVE PUSH] Memperbarui VMQueueAgent v3.9.12 ke $($runningVmx.Count) VM aktif (6 paralel, 0 VM restart)..."
        $tmpSwapVmBat = Join-Path $fullTemp ("pb_push_vm3912_" + (Get-Date -Format "HHmmss") + ".bat")
        $swapVmBody = @(
            "@echo off",
            "if not exist `"C:\VMQueueAgent`" mkdir `"C:\VMQueueAgent`"",
            "taskkill /F /IM VMQueueAgent.exe >nul 2>&1",
            "ping -n 2 127.0.0.1 >nul",
            "if exist `"C:\VMQueueAgent\VMQueueAgent.exe.new`" move /y `"C:\VMQueueAgent\VMQueueAgent.exe.new`" `"C:\VMQueueAgent\VMQueueAgent.exe`" >nul 2>&1",
            "start `"`" `"C:\VMQueueAgent\VMQueueAgent.exe`" --noupdate",
            "del /F /Q `"%~f0`" >nul 2>&1",
            "exit /b 0"
        ) -join "`r`n"
        [System.IO.File]::WriteAllText($tmpSwapVmBat, $swapVmBody, [System.Text.Encoding]::ASCII)

        $vmPushOk = 0; $vmPushFail = 0
        try {
            $arrVmx = $runningVmx.ToArray()
            for ($i = 0; $i -lt $arrVmx.Length; $i += 6) {
                $endI = [Math]::Min($i + 5, $arrVmx.Length - 1)
                $batch = @($arrVmx[$i..$endI])

                # Copy exe.new
                $j1 = @()
                foreach ($vx in $batch) {
                    $psi = New-Object System.Diagnostics.ProcessStartInfo
                    $psi.FileName = $vmrun
                    $psi.Arguments = "-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$vx`" `"$vmSharedExe`" `"C:\VMQueueAgent\VMQueueAgent.exe.new`""
                    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
                    $p0 = [System.Diagnostics.Process]::Start($psi)
                    $j1 += [PSCustomObject]@{ Vmx = $vx; Proc = $p0; Out = $p0.StandardOutput.ReadToEndAsync(); Err = $p0.StandardError.ReadToEndAsync() }
                }
                $copied = @()
                foreach ($j in $j1) {
                    $ex = $j.Proc.WaitForExit(18000)
                    if (-not $ex) { try { $j.Proc.Kill() } catch {} }
                    $ec = if ($ex) { $j.Proc.ExitCode } else { -99 }
                    try { $j.Proc.Dispose() } catch {}
                    if ($ec -eq 0) { $copied += $j.Vmx } else { $vmPushFail++ }
                }

                # Copy swap bat
                $j2 = @()
                foreach ($vx in $copied) {
                    $psi = New-Object System.Diagnostics.ProcessStartInfo
                    $psi.FileName = $vmrun
                    $psi.Arguments = "-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$vx`" `"$tmpSwapVmBat`" `"C:\Windows\Temp\_upd_vm3912.bat`""
                    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
                    $p0 = [System.Diagnostics.Process]::Start($psi)
                    $j2 += [PSCustomObject]@{ Vmx = $vx; Proc = $p0; Out = $p0.StandardOutput.ReadToEndAsync(); Err = $p0.StandardError.ReadToEndAsync() }
                }
                $batReady = @()
                foreach ($j in $j2) {
                    $ex = $j.Proc.WaitForExit(14000)
                    if (-not $ex) { try { $j.Proc.Kill() } catch {} }
                    $ec = if ($ex) { $j.Proc.ExitCode } else { -99 }
                    try { $j.Proc.Dispose() } catch {}
                    if ($ec -eq 0) { $batReady += $j.Vmx } else { $vmPushFail++ }
                }

                # Run swap bat (noWait interactive)
                $j3 = @()
                foreach ($vx in $batReady) {
                    $psi = New-Object System.Diagnostics.ProcessStartInfo
                    $psi.FileName = $vmrun
                    $psi.Arguments = "-T ws -gu Administrator -gp `"`" runProgramInGuest `"$vx`" -noWait -interactive `"C:\Windows\Temp\_upd_vm3912.bat`""
                    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
                    $p0 = [System.Diagnostics.Process]::Start($psi)
                    $j3 += [PSCustomObject]@{ Vmx = $vx; Proc = $p0; Out = $p0.StandardOutput.ReadToEndAsync(); Err = $p0.StandardError.ReadToEndAsync() }
                }
                foreach ($j in $j3) {
                    $ex = $j.Proc.WaitForExit(12000)
                    if (-not $ex) { try { $j.Proc.Kill() } catch {} }
                    $ec = if ($ex) { $j.Proc.ExitCode } else { -99 }
                    try { $j.Proc.Dispose() } catch {}
                    if ($ec -eq 0) { $vmPushOk++ } else { $vmPushFail++ }
                }
            }
        } finally {
            try { if ([System.IO.File]::Exists($tmpSwapVmBat)) { [System.IO.File]::Delete($tmpSwapVmBat) } } catch {}
        }
        Write-Output "      [OK] Live Push VMQueueAgent v3.9.12 selesai: $vmPushOk/$($runningVmx.Count) VM aktif terupdate (0 VM restart; sisa VM auto-update saat boot/tiap 15 mnt via Shared Folder)."
    } else {
        Write-Output "      [INFO] 0 VM menyala saat ini — VM\VMQueueAgent.exe di Shared Folder sudah v3.9.12 (otomatis auto-update saat VM menyala)."
    }

    # STEP 4: Download & verify HostSheetBridge_v4121.exe
    Write-Output "[4/5] Mengunduh & memverifikasi SHA256 HostSheetBridge_v4121.exe..."
    $tmpExe = $hostExe + ".v4121_new"
    Download-FileSafe $ExeUrl $tmpExe
    $actExeSha = Get-Sha256Lower $tmpExe
    if ($ExeSha256 -and $actExeSha -ne $ExeSha256.Trim().ToLowerInvariant()) {
        try { [System.IO.File]::Delete($tmpExe) } catch {}
        throw "SHA256 HostSheetBridge_v4121.exe tidak cocok! Actual=$actExeSha"
    }
    Write-Output "      [OK] SHA256 cocok ($([Math]::Round((Get-Item -LiteralPath $tmpExe).Length / 1024, 1)) KB)"

    # STEP 5: Atomic swap & detached Win32_Process relaunch of HostSheetBridge v4.1.21 (0 VM restarts!)
    Write-Output "[5/5] Menjadwalkan swap atomik & restart HostSheetBridge v4.1.21 dalam 3 detik (0 VM tersentuh)..."
    $batPath = Join-Path $fullTemp ("pb_swap_v4121_" + (Get-Date -Format "HHmmss") + ".cmd")
    $batBody = @(
        "@echo off",
        "ping -n 4 127.0.0.1 >nul",
        "set RETRIES=0",
        ":swaploop",
        "set /a RETRIES+=1",
        "taskkill /F /IM HostSheetBridge.exe >nul 2>&1",
        "ping -n 2 127.0.0.1 >nul",
        "copy /Y `"$tmpExe`" `"$hostExe`" >nul 2>&1",
        "if errorlevel 1 (",
        "  if %RETRIES% LSS 8 goto swaploop",
        ")",
        "del /F /Q `"$tmpExe`" >nul 2>&1",
        "cd /d `"$hostDir`"",
        "start `"`" `"$hostExe`" --noupdate",
        "del /F /Q `"%~f0`" >nul 2>&1"
    ) -join "`r`n"
    [System.IO.File]::WriteAllText($batPath, $batBody, [System.Text.Encoding]::Default)

    # Break cleanly out of any Scheduled Task Job Object via WMI Win32_Process.Create (fallback: Start-Process)
    $launched = $false
    try {
        $r = Invoke-CimMethod -ClassName Win32_Process -MethodName Create -Arguments @{ CommandLine = "cmd.exe /c `"$batPath`"" } -ErrorAction Stop
        if ($r -and $r.ReturnValue -eq 0) { $launched = $true }
    } catch {}
    if (-not $launched) {
        Start-Process -FilePath "cmd.exe" -ArgumentList "/c `"$batPath`"" -WindowStyle Hidden
    }

    Write-Output "=== UPGRADE v4.1.21 + VMQueueAgent v3.9.12 SIAP — HOST RECONNECT DALAM ~6 DETIK ==="
    exit 0
}
catch {
    Write-Output "[ERROR] $($_.Exception.Message)"
    exit 1
}
