<#
.SYNOPSIS
    UPGRADE_FLEET_V4130.ps1 — Upgrade Atomik Armada PC -> HostSheetBridge v4.1.30 + Open VM v9.1 + VMwareWatchdog v4.1.11 (0 VM Restart!)
    Perbaikan kritis armada (insiden PC BC 26):
    - [FIX CRITICAL] Hilangkan crash fatal ObjectDisposedException ("Safe handle has been closed", terminating=True)
      di 9 operasi paralel ThreadPool (ExecuteVmrunResetBatch, StaggeredBoot, RunParallelVmrunStop, ValidateBatch,
      ExecuteHealthAudit, ExecuteFixMtVms, ExecuteFixClipboardAllVms, PushUpdatedVmAgentZeroRestart, ExecuteMtShutdownAll)
      menggunakan reference-counted RunThreadPoolBatchSafe<T> -> HostSheetBridge tidak akan pernah crash saat CPU 100%!
    - [FIX CRITICAL] Perbaiki folder-vs-VM name collision (Folder 'VM 2' vs leaf VM 'VM 2' di dalam Folder 'VM 1')
      baik di HostSheetBridge (SelectVmwareLibraryFolderExact) maupun skrip lokal OPEN_VM_V85.ps1 (v9.1 Win32
      SysTreeView32 Direct-Child walk + collapse sibling folder) -> 0% error 'Take Ownership failed'!
    - Tetap mewarisi semua stabilitas v4.1.29 (Normal Priority, Anti-Zombie WS Watchdog, UTF-8 Sanitizer,
      HTTP Heartbeat Fallback, Mutual Watchdog v4.1.11, Task Scheduler KeepAlive 2 menit)
    - 0% menyentuh VM yang sedang menyala!
#>
param(
    [string]$ExeUrl = "https://raw.githubusercontent.com/densus23m-tech/neodygi/main/locked-v404/HostSheetBridge_v4130.exe",
    [string]$ExeSha256 = "11ebd8175c1d938c269d45c8a89afa10599b9379a63406cf25a7bdb08070c02e",
    [string]$WdUrl = "https://raw.githubusercontent.com/densus23m-tech/neodygi/b375ec8a78a08bf310e8275c0d263cadb6e84a7c/locked-v404/VMwareWatchdog_v4111.exe",
    [string]$WdSha256 = "e63fc05e91e239418be5c8a0314323e3ddff2109d44f42c7f16d5f10c8d68d01",
    [string]$OpenVmUrl = "https://raw.githubusercontent.com/densus23m-tech/neodygi/63f0bbc7e8daaaa8c41e797ed0c369fee7a2e1d6/locked-v404/TEST_OPEN_VM_V8.ps1",
    [string]$OpenVmSha256 = "a0972e4af662f85515d7a256245161b0b81acc42f2959f7d23410a14d1fc1be4",
    [string]$HubWsUrl = "wss://pb.kasirdygi.xyz/ws/agent"
)

$ErrorActionPreference = "Stop"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

function Log([string]$m) { [Console]::WriteLine("[" + (Get-Date -Format "HH:mm:ss") + "] " + $m) }

function Download-Verified([string]$url, [string]$dest, [string]$expectedSha) {
    $wc = New-Object System.Net.WebClient
    $wc.Headers.Add("User-Agent", "PB-Command-Center/4.1.30")
    try { $wc.DownloadFile($url, $dest) } finally { $wc.Dispose() }
    $actSha = (Get-FileHash -LiteralPath $dest -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($actSha -ne $expectedSha.Trim().ToLowerInvariant()) {
        Remove-Item -LiteralPath $dest -Force -EA SilentlyContinue
        throw "SHA256 tidak cocok untuk $url! Expected=$expectedSha Actual=$actSha"
    }
    return (Get-Item -LiteralPath $dest).Length
}

try {
    Log "=== UPGRADE_FLEET_V4130 START (0 VM RESTART) ==="
    $docsDir = [Environment]::GetFolderPath("MyDocuments")
    $hostExe = Join-Path $docsDir "VMwareBot\Host\HostSheetBridge.exe"
    $proc = Get-Process -Name "HostSheetBridge" -EA SilentlyContinue | Select-Object -First 1
    if ($proc) { try { $hostExe = $proc.MainModule.FileName } catch {} }
    if (-not (Test-Path -LiteralPath $hostExe)) { throw "HostSheetBridge.exe tidak ditemukan di $hostExe" }
    $hostDir = Split-Path -Parent $hostExe
    $botRoot = Split-Path -Parent $hostDir
    $wdDir   = Join-Path $botRoot "Watchdog"
    $wdExe   = Join-Path $wdDir "VMwareWatchdog.exe"
    Log "[1/6] HostExe: $hostExe"

    # 1. Download & verifikasi HostSheetBridge v4.1.30
    $tmpExe = $hostExe + ".v4130_new"
    $hostBytes = Download-Verified -url $ExeUrl -dest $tmpExe -expectedSha $ExeSha256
    Log ("[2/6] HostSheetBridge v4.1.30 OK ({0:N1} KB, SHA256 valid)" -f ($hostBytes / 1024))

    # 2. Update skrip lokal OPEN_VM_V85.ps1 (dan stage2_open_vm_v83_*.ps1 jika ada) ke v9.1 Win32 Direct-Child Folder
    try {
        $tmpOpen = Join-Path $hostDir "OPEN_VM_V85.ps1.v91_new"
        $openBytes = Download-Verified -url $OpenVmUrl -dest $tmpOpen -expectedSha $OpenVmSha256
        $localOpen = Join-Path $hostDir "OPEN_VM_V85.ps1"
        Copy-Item -LiteralPath $tmpOpen -Destination $localOpen -Force
        $stage2Updated = 0
        $stage2List = @(Get-ChildItem -LiteralPath $hostDir -Filter "stage2_open_vm_*.ps1" -File -EA SilentlyContinue)
        foreach ($stFile in $stage2List) {
            try { Copy-Item -LiteralPath $tmpOpen -Destination $stFile.FullName -Force; $stage2Updated++ } catch {}
        }
        Remove-Item -LiteralPath $tmpOpen -Force -EA SilentlyContinue
        Log ("[3/6] Local OPEN_VM_V85.ps1 -> v9.1 OK ({0:N1} KB, stage2 synced={1})" -f ($openBytes / 1024), $stage2Updated)
    } catch {
        Log ("[3/6] WARN: Lewati update OPEN_VM_V85.ps1 lokal (non-fatal): " + $_.Exception.Message)
    }

    # 3. Pastikan VMwareWatchdog v4.1.11 terpasang (skip restart jika SHA256 sudah sama!)
    if (Test-Path -LiteralPath $wdDir) {
        try {
            $curWdSha = ""
            if (Test-Path -LiteralPath $wdExe) {
                $curWdSha = (Get-FileHash -LiteralPath $wdExe -Algorithm SHA256).Hash.ToLowerInvariant()
            }
            if ($curWdSha -eq $WdSha256.Trim().ToLowerInvariant()) {
                $wdRunning = @(Get-Process -Name "VMwareWatchdog" -EA SilentlyContinue)
                if ($wdRunning.Count -eq 0) {
                    Start-Process -FilePath $wdExe -WorkingDirectory $wdDir
                    Log "[4/6] VMwareWatchdog v4.1.11 sudah terbaru & baru dinyalakan kembali."
                } else {
                    Log "[4/6] VMwareWatchdog v4.1.11 sudah terbaru & aktif (tidak perlu restart)."
                }
            } else {
                $tmpWd = $wdExe + ".v4111_new"
                $wdBytes = Download-Verified -url $WdUrl -dest $tmpWd -expectedSha $WdSha256
                Get-Process -Name "VMwareWatchdog" -EA SilentlyContinue | Stop-Process -Force -EA SilentlyContinue
                Start-Sleep -Milliseconds 700
                Copy-Item -LiteralPath $tmpWd -Destination $wdExe -Force
                Remove-Item -LiteralPath $tmpWd -Force -EA SilentlyContinue
                Start-Process -FilePath $wdExe -WorkingDirectory $wdDir
                Log ("[4/6] VMwareWatchdog v4.1.11 (Mutual Watchdog) terpasang & aktif ({0:N1} KB)" -f ($wdBytes / 1024))
            }
        } catch {
            Log ("[4/6] WARN: Lewati update Watchdog (non-fatal): " + $_.Exception.Message)
        }
    } else {
        Log "[4/6] Folder Watchdog tidak ditemukan (dilewati)."
    }

    # 4. Pastikan Task Scheduler KeepAlive 2-menit aktif (Interactive Session 1!)
    try {
        $trCmd = "`"$hostExe`" --noupdate"
        & schtasks.exe /Create /TN "HostSheetBridge_KeepAlive" /TR $trCmd /SC MINUTE /MO 2 /IT /RL HIGHEST /F >$null 2>&1
        if ($LASTEXITCODE -ne 0) {
            & schtasks.exe /Create /TN "HostSheetBridge_KeepAlive" /TR $trCmd /SC MINUTE /MO 2 /IT /F >$null 2>&1
        }
        Log "[5/6] Task Scheduler 'HostSheetBridge_KeepAlive' (tiap 2 menit, interactive) OK (exit=$LASTEXITCODE)"
    } catch {
        Log ("[5/6] WARN: Gagal daftar KeepAlive task (non-fatal): " + $_.Exception.Message)
    }

    # 5. Pastikan HubWsUrl berada di section [General] config.ini (tidak mengubah PcName/Stage/SecretToken!)
    $cfgPath = Join-Path $hostDir "config.ini"
    if (Test-Path -LiteralPath $cfgPath) {
        try {
            $rawLines = [System.IO.File]::ReadAllLines($cfgPath)
            $inGeneral = $true
            $hasGeneralHub = $false
            $hasMisplacedHub = $false
            foreach ($ln in $rawLines) {
                $t = $ln.Trim()
                if ($t.StartsWith("[") -and $t.EndsWith("]")) {
                    $inGeneral = $t.Equals("[General]", [System.StringComparison]::OrdinalIgnoreCase)
                } elseif ($t.StartsWith("HubWsUrl=", [System.StringComparison]::OrdinalIgnoreCase)) {
                    $val = $t.Substring(9).Trim()
                    if ($inGeneral -and $val.Length -gt 0) { $hasGeneralHub = $true } else { $hasMisplacedHub = $true }
                }
            }
            if (-not $hasGeneralHub -or $hasMisplacedHub) {
                $newLines = New-Object System.Collections.Generic.List[string]
                $inserted = $false
                foreach ($ln in $rawLines) {
                    $t = $ln.Trim()
                    if ($t.StartsWith("HubWsUrl=", [System.StringComparison]::OrdinalIgnoreCase)) { continue }
                    $newLines.Add($ln)
                    if (-not $inserted -and $t.Equals("[General]", [System.StringComparison]::OrdinalIgnoreCase)) {
                        $newLines.Add("HubWsUrl=" + $HubWsUrl)
                        $inserted = $true
                    }
                }
                if (-not $inserted) {
                    $newLines.Insert(0, "HubWsUrl=" + $HubWsUrl)
                    $newLines.Insert(0, "[General]")
                }
                [System.IO.File]::WriteAllLines($cfgPath, $newLines.ToArray(), [System.Text.Encoding]::UTF8)
                Log "      [FIX] HubWsUrl dirapikan ke [General] config.ini -> $HubWsUrl"
            }
        } catch {
            Log ("      [WARN] Cek config.ini dilewati: " + $_.Exception.Message)
        }
    }

    # 6. Swap atomik via helper terpisah agar skrip ini langsung lapor DONE ke Hub sebelum restart 3 detik kemudian!
    $swapBat = Join-Path $env:TEMP ("swap_hsb_v4130_" + (Get-Date -Format "HHmmss") + ".bat")
    $batTxt = @"
@echo off
ping -n 3 127.0.0.1 >nul
taskkill /im HostSheetBridge.exe /f >nul 2>&1
ping -n 2 127.0.0.1 >nul
for /l %%i in (1,1,15) do (
    copy /y "$tmpExe" "$hostExe" >nul 2>&1
    if not errorlevel 1 goto :copied
    ping -n 2 127.0.0.1 >nul
)
:copied
del /f /q "$tmpExe" >nul 2>&1
cd /d "$hostDir"
start "" "$hostExe" --noupdate
ping -n 6 127.0.0.1 >nul
tasklist /FI "IMAGENAME eq HostSheetBridge.exe" 2>nul | find /I "HostSheetBridge.exe" >nul
if errorlevel 1 start "" "$hostExe" --noupdate
del /f /q "%~f0" >nul 2>&1
"@
    [System.IO.File]::WriteAllText($swapBat, $batTxt, [System.Text.Encoding]::ASCII)
    Start-Process -FilePath "cmd.exe" -ArgumentList "/c `"$swapBat`"" -WindowStyle Hidden
    Log "[6/6] Helper swap v4.1.30 diluncurkan! HostSheetBridge akan reconnect sebagai v4.1.30 dalam ~5 detik (0 VM restart)."
    Log "=== UPGRADE_FLEET_V4130 END ==="
    exit 0
} catch {
    Log ("[ERROR] " + $_.Exception.Message)
    exit 1
}
