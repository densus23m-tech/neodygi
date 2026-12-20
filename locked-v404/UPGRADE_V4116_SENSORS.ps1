<#
.SYNOPSIS
    UPGRADE_V4116_SENSORS.ps1 — Atomic Zero-VM-Downtime Upgrade to HostSheetBridge v4.1.16
      1. Installs official Microsoft-signed PawnIO 2.2.0 driver silently (real Ryzen/Intel CPU temp!)
      2. Extracts SHA256-verified LibreHardwareMonitorLib v0.9.6 minimal DLLs to <HostDir>\sensors\
      3. Downloads & SHA256-verifies HostSheetBridge_v4116.exe (x64)
      4. Atomically swaps HostSheetBridge.exe & restarts ONLY HostSheetBridge (0 VM restarts!)
#>
param(
    [string]$ExeUrl = "https://raw.githubusercontent.com/densus23m-tech/neodygi/abbdf27d0a4d48d1d53598d3f64daf6fec0dc7d8/locked-v404/HostSheetBridge_v4120.exe",
    [string]$ExeSha256 = "7a3c45e1896a5506086826aed13340ac694e37a6f7978ea865156f8291cb6ee7",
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
    Write-Output "=== UPGRADE HOSTSHEETBRIDGE v4.1.20 + SSD 100% SENSOR + THERMAL + SPECS ==="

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

    # STEP 3: Download & verify HostSheetBridge_v4120.exe
    Write-Output "[3/4] Mengunduh & memverifikasi SHA256 HostSheetBridge_v4120.exe..."
    $tmpExe = $hostExe + ".v4120_new"
    Download-FileSafe $ExeUrl $tmpExe
    $actExeSha = Get-Sha256Lower $tmpExe
    if ($ExeSha256 -and $actExeSha -ne $ExeSha256.Trim().ToLowerInvariant()) {
        try { [System.IO.File]::Delete($tmpExe) } catch {}
        throw "SHA256 HostSheetBridge_v4120.exe tidak cocok! Actual=$actExeSha"
    }
    Write-Output "      [OK] SHA256 cocok ($([Math]::Round((Get-Item -LiteralPath $tmpExe).Length / 1024, 1)) KB)"

    # STEP 4: Atomic swap & detached Win32_Process relaunch of HostSheetBridge v4.1.20 (0 VM restarts!)
    Write-Output "[4/4] Menjadwalkan swap atomik & restart HostSheetBridge v4.1.20 dalam 3 detik (0 VM tersentuh)..."
    $batPath = Join-Path $env:TEMP ("pb_swap_v4120_" + (Get-Date -Format "HHmmss") + ".cmd")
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

    Write-Output "=== UPGRADE v4.1.20 SIAP — HOST RECONNECT DALAM ~6 DETIK ==="
    exit 0
}
catch {
    Write-Output "[ERROR] $($_.Exception.Message)"
    exit 1
}
