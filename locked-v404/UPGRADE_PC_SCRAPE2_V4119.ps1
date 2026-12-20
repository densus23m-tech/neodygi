<#
.SYNOPSIS
    UPGRADE_PC_SCRAPE2_V4119.ps1 — Upgrade Khusus PC SCRAPE 2 ke HostSheetBridge v4.1.19 + Live Hub Permanen
      - 0 VM Restart (seluruh VM yang sedang menyala tidak disentuh sama sekali!)
      - Fix VMware 10.0.0: WMI Running VM Merge (anti 0 running VM di DIAG_DUMP & HEALTH_AUDIT)
      - Fix Scrape Runner: Auto-Retry 2x vmrun start (gui -> nogui) + WMI verify + Auto-Redistribusi akun jika VM gagal start
      - Support checkbox 'Paksa pakai semua VM (reset VM nyala)' dari Dashboard /ops?tab=scrape2
      - Koneksikan PC SCRAPE 2 langsung ke Live Hub (wss://pb.kasirdygi.xyz/ws/agent) untuk Intip Layar Live, Suhu CPU/VGA, & Spec Hardware
#>
param(
    [string]$ExeUrl = "https://raw.githubusercontent.com/densus23m-tech/neodygi/8f818554694befe0d64ddf40395a99fef707ec6a/locked-v404/HostSheetBridge_v4119.exe",
    [string]$ExeSha256 = "7d41181a2758d111efa253d59f5606a669c964dba3784012b3b267519047a1a4",
    [string]$SensorsUrl = "https://raw.githubusercontent.com/densus23m-tech/neodygi/f80435dabb9651950a00c4a300de029b1edc88cc/locked-v404/lhm_sensors_v096.zip",
    [string]$SensorsSha256 = "95f7f97fd3b54c9cf88153fa5c63946d9e0ee1ced8a04629aef6d9794b5fa3ec",
    [string]$PawnIoUrl = "https://github.com/namazso/PawnIO.Setup/releases/download/2.2.0/PawnIO_setup.exe",
    [string]$HubWsUrl = "wss://pb.kasirdygi.xyz/ws/agent",
    [string]$HubSecret = "50f189b187faec6ad5981c2f7f3bcd86"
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

function Download-FileSafe([string]$url, [string]$dst) {
    $wc = New-Object System.Net.WebClient
    $wc.Headers.Add("User-Agent", "PB-Command-Center/4.1.19")
    try {
        $wc.DownloadFile($url, $dst)
    } finally { $wc.Dispose() }
}

function Set-IniKey([string[]]$lines, [string]$key, [string]$val) {
    $out = New-Object System.Collections.Generic.List[string]
    $found = $false
    $rx = "^\s*" + [regex]::Escape($key) + "\s*="
    foreach ($ln in $lines) {
        if ($ln -match $rx) {
            if (-not $found) {
                $out.Add("$key=$val")
                $found = $true
            }
        } else {
            $out.Add($ln)
        }
    }
    if (-not $found) {
        $out.Add("$key=$val")
    }
    return $out.ToArray()
}

try {
    Write-Host "====================================================================" -ForegroundColor Cyan
    Write-Host "  UPGRADE PC SCRAPE 2 -> HostSheetBridge v4.1.19 + LIVE HUB (0 VM RESTART)" -ForegroundColor Cyan
    Write-Host "====================================================================" -ForegroundColor Cyan

    # 0. Locate active HostSheetBridge.exe
    $hostExe = ""
    $proc = Get-Process -Name "HostSheetBridge" -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($proc) {
        try { $hostExe = $proc.MainModule.FileName } catch {}
    }
    if (-not $hostExe) {
        $candidates = @(
            (Join-Path ([Environment]::GetFolderPath("MyDocuments")) "VMwareBot\Host\HostSheetBridge.exe"),
            "C:\Users\BC 3\Documents\VMwareBot\Host\HostSheetBridge.exe",
            "C:\Users\Administrator\Documents\VMwareBot\Host\HostSheetBridge.exe"
        )
        foreach ($c in $candidates) {
            if (Test-Path -LiteralPath $c) { $hostExe = $c; break }
        }
    }
    if (-not $hostExe -or -not (Test-Path -LiteralPath $hostExe)) {
        throw "HostSheetBridge.exe tidak ditemukan! Pastikan folder Documents\VMwareBot\Host\ ada."
    }
    $hostDir = Split-Path -Parent $hostExe
    $sensorsDir = Join-Path $hostDir "sensors"
    $cfgPath = Join-Path $hostDir "config.ini"
    Write-Host "[INFO] HostDir : $hostDir" -ForegroundColor Gray

    # 1. Install Microsoft-signed PawnIO 2.2.0 (silent, untuk suhu CPU Ryzen/Intel)
    $pawnInstalled = $false
    try {
        $scOut = (sc.exe query PawnIO 2>&1) -join " "
        if ($scOut -match "RUNNING|STOPPED|PAUSED") { $pawnInstalled = $true }
    } catch {}
    if (-not $pawnInstalled -and (Test-Path -LiteralPath "C:\Program Files\PawnIO\PawnIO.sys")) {
        $pawnInstalled = $true
    }
    if ($pawnInstalled) {
        Write-Host "[1/5] PawnIO driver sudah terpasang -> memastikan aktif..." -ForegroundColor Green
        try { sc.exe start PawnIO 2>&1 | Out-Null } catch {}
    } else {
        Write-Host "[1/5] Memasang driver resmi Microsoft-signed PawnIO 2.2.0 (silent)..." -ForegroundColor Yellow
        $tmpPawn = Join-Path $env:TEMP ("PawnIO_setup_" + (Get-Date -Format "HHmmss") + ".exe")
        try {
            Download-FileSafe $PawnIoUrl $tmpPawn
            if ((Get-Item -LiteralPath $tmpPawn).Length -ge 500000) {
                $p = Start-Process -FilePath $tmpPawn -ArgumentList "-install -silent" -WindowStyle Hidden -PassThru
                if (-not $p.WaitForExit(45000)) { try { $p.Kill() } catch {} }
                try { sc.exe start PawnIO 2>&1 | Out-Null } catch {}
                Write-Host "      [OK] PawnIO siap." -ForegroundColor Green
            }
        } catch {
            Write-Host "      [WARN] PawnIO dilewati ($($_.Exception.Message)) — tetap lanjut aman." -ForegroundColor DarkYellow
        } finally {
            try { if (Test-Path -LiteralPath $tmpPawn) { [System.IO.File]::Delete($tmpPawn) } } catch {}
        }
    }

    # 2. Sensor DLL LibreHardwareMonitorLib v0.9.6
    $lhmDll = Join-Path $sensorsDir "LibreHardwareMonitorLib.dll"
    if ((Test-Path -LiteralPath $lhmDll) -and ((Get-ChildItem -LiteralPath $sensorsDir -Filter "*.dll" -EA SilentlyContinue).Count -ge 10)) {
        Write-Host "[2/5] Sensor DLL LibreHardwareMonitor v0.9.6 sudah terpasang." -ForegroundColor Green
    } else {
        Write-Host "[2/5] Mengunduh & memasang sensor DLL LibreHardwareMonitor v0.9.6..." -ForegroundColor Yellow
        $tmpZip = Join-Path $env:TEMP ("lhm_sensors_" + (Get-Date -Format "HHmmss") + ".zip")
        try {
            Download-FileSafe $SensorsUrl $tmpZip
            $actZipSha = Get-Sha256Lower $tmpZip
            if ($actZipSha -ne $SensorsSha256.Trim().ToLowerInvariant()) {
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
            Write-Host "      [OK] Sensor DLL siap." -ForegroundColor Green
        } finally {
            try { if (Test-Path -LiteralPath $tmpZip) { [System.IO.File]::Delete($tmpZip) } } catch {}
        }
    }

    # 3. Download & verify HostSheetBridge_v4119.exe
    Write-Host "[3/5] Mengunduh & memverifikasi SHA256 HostSheetBridge v4.1.19..." -ForegroundColor Yellow
    $tmpExe = $hostExe + ".v4119_new"
    Download-FileSafe $ExeUrl $tmpExe
    $actExeSha = Get-Sha256Lower $tmpExe
    if ($actExeSha -ne $ExeSha256.Trim().ToLowerInvariant()) {
        try { [System.IO.File]::Delete($tmpExe) } catch {}
        throw "SHA256 HostSheetBridge_v4119.exe tidak cocok! Actual=$actExeSha"
    }
    Write-Host ("      [OK] SHA256 cocok ({0:N1} KB)" -f ((Get-Item -LiteralPath $tmpExe).Length / 1024)) -ForegroundColor Green

    # 4. Update config.ini safely (HubWsUrl + HubSecret + AutoUpdateLocked + Utility PC Scrape 2 flags)
    Write-Host "[4/5] Memperbarui config.ini untuk Live Hub permanen (pb.kasirdygi.xyz)..." -ForegroundColor Yellow
    if (Test-Path -LiteralPath $cfgPath) {
        Copy-Item -LiteralPath $cfgPath -Destination ($cfgPath + ".bak_v4119") -Force
        $lines = Get-Content -LiteralPath $cfgPath -Encoding UTF8
    } else {
        $lines = @()
    }
    $lines = Set-IniKey $lines "HubWsUrl" $HubWsUrl
    $lines = Set-IniKey $lines "HubSecret" $HubSecret
    $lines = Set-IniKey $lines "HubTelemetrySec" "10"
    $lines = Set-IniKey $lines "AutoUpdateLocked" "true"
    $lines = Set-IniKey $lines "AutoHealStuckEnabled" "false"
    $lines = Set-IniKey $lines "AutoStartOnBoot" "false"
    $lines = Set-IniKey $lines "SmartBootAutoStart" "false"
    [System.IO.File]::WriteAllLines($cfgPath, $lines, [System.Text.Encoding]::UTF8)
    Write-Host "      [OK] config.ini tersambung ke $HubWsUrl (backup: config.ini.bak_v4119)" -ForegroundColor Green

    # 5. Swap HostSheetBridge.exe atomik (0 VM Restart!) & pasang Admin Guard Task
    Write-Host "[5/5] Menukar HostSheetBridge.exe -> v4.1.19 (0 VM tersentuh!)..." -ForegroundColor Yellow
    for ($i = 1; $i -le 8; $i++) {
        Get-Process -Name "HostSheetBridge" -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
        Start-Sleep -Milliseconds 900
        try {
            [System.IO.File]::Copy($tmpExe, $hostExe, $true)
            break
        } catch {
            if ($i -eq 8) { throw "Gagal menimpa HostSheetBridge.exe: $($_.Exception.Message)" }
        }
    }
    try { [System.IO.File]::Delete($tmpExe) } catch {}

    # Update Scheduled Task Admin agar pasca-reboot selalu jalan Elevated (cocok dengan vmrun VMware 10.0.0)
    try {
        $curUser = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name
        $act = New-ScheduledTaskAction -Execute $hostExe -Argument "--noupdate" -WorkingDirectory $hostDir
        $trig = New-ScheduledTaskTrigger -AtLogOn -User $curUser
        $prin = New-ScheduledTaskPrincipal -UserId $curUser -LogonType Interactive -RunLevel Highest
        $set = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit ([TimeSpan]::Zero) -MultipleInstances IgnoreNew
        Register-ScheduledTask -TaskName "PB_HostSheetBridge_Guard" -Action $act -Trigger $trig -Principal $prin -Settings $set -Force | Out-Null
        Write-Host "      [OK] Scheduled Task PB_HostSheetBridge_Guard (Admin) terpasang." -ForegroundColor Green
    } catch {
        Write-Host "      [WARN] Task Scheduler dilewati (jalankan PowerShell as Administrator jika ingin auto-start admin)." -ForegroundColor DarkYellow
    }

    # Jalankan HostSheetBridge v4.1.19 di Session interaktif saat ini (Intip Layar & vmrun langsung aktif!)
    $launched = $false
    try {
        $r = Invoke-CimMethod -ClassName Win32_Process -MethodName Create -Arguments @{ CommandLine = "`"$hostExe`" --noupdate"; CurrentDirectory = $hostDir } -ErrorAction Stop
        if ($r -and $r.ReturnValue -eq 0) { $launched = $true }
    } catch {}
    if (-not $launched) {
        Start-Process -FilePath $hostExe -ArgumentList "--noupdate" -WorkingDirectory $hostDir
    }

    Start-Sleep -Seconds 3
    $newProc = Get-Process -Name "HostSheetBridge" -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($newProc) {
        Write-Host ""
        Write-Host "====================================================================" -ForegroundColor Green
        Write-Host "  [SUKSES!] PC SCRAPE 2 sudah naik ke HostSheetBridge v4.1.19!" -ForegroundColor Green
        Write-Host "  - PID Aktif   : $($newProc.Id) | 0 VM di-restart!" -ForegroundColor Green
        Write-Host "  - Live Hub    : $HubWsUrl" -ForegroundColor Green
        Write-Host "  - Fitur Aktif : WMI Running VM Fix + Start Retry 2x + Auto-Redistrib + ForceReset + Intip Layar + Suhu/Spec" -ForegroundColor Green
        Write-Host "====================================================================" -ForegroundColor Green
    } else {
        throw "HostSheetBridge v4.1.19 gagal start! Cek log di $hostDir\bridge.log"
    }
    exit 0
}
catch {
    Write-Host "[ERROR] $($_.Exception.Message)" -ForegroundColor Red
    exit 1
}
