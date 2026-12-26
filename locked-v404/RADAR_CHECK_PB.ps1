<#
.SYNOPSIS
    RADAR_CHECK_PB.ps1 v1.1 — Radar Update PB Remote (Default di PC SCRAPE 2, 0% Ganggu VM WEB/VMP & 0% Beban PC GB!)
    v1.1 Anti-UIPI Fix: Auto-elevate senyap saat HostSheetBridge jalan Medium Integrity (Admin=TIDAK), agar
    Kill-ZLauncherClean & hapus ZLauncher.log 100% tembus proses ZLauncher.exe (Admin) dan tidak pernah false MAINTENANCE!
    Mode 1 (default): Jalankan ZLauncher.exe minimized ~5 dtk, hapus log lama dulu agar 100% segar, baca status resmi Zepetto, kill bersih, lapor ke Hub.
    Mode 2 (-SelfUpdate): Jalankan TEST_PB_UPDATE_DAN_OPEN_VM.ps1 -UpdatePbOnly (0% matikan VM di PC Radar!), baca hash baru Server.zFileList, lapor ke Hub.
#>
param(
    [string]$HubHttpUrl = "",
    [string]$HubSecret = "",
    [string]$PcName = "",
    [string]$Source = "MANUAL",
    [int]$TimeoutSec = 40,
    [switch]$SelfUpdate,
    [string]$PbUpdaterUrl = "https://raw.githubusercontent.com/densus23m-tech/neodygi/dd8b3e59852973d5699f7b87efe1e9461d4064d6/locked-v404/TEST_PB_UPDATE_DAN_OPEN_VM.ps1",
    [switch]$ElevatedChild,
    [string]$LogMirrorFile = ""
)

$ErrorActionPreference = "Continue"
try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch {}

function Write-RadarLog([string]$msg) {
    Write-Output $msg
    if ($LogMirrorFile) {
        try { [System.IO.File]::AppendAllText($LogMirrorFile, ($msg + "`r`n"), [System.Text.Encoding]::UTF8) } catch {}
    }
}

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin -and -not $ElevatedChild) {
    $canSilentElevate = $false
    try {
        $uacReg = Get-ItemProperty "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System" -EA SilentlyContinue
        if ($uacReg -and ([int]$uacReg.ConsentPromptBehaviorAdmin -eq 0 -or [int]$uacReg.EnableLUA -eq 0)) {
            $canSilentElevate = $true
        }
    } catch {}

    if ($canSilentElevate -and $PSCommandPath -and (Test-Path -LiteralPath $PSCommandPath)) {
        $elevLog = Join-Path ([System.IO.Path]::GetFullPath($env:TEMP)) ("pb_radar_elev_" + [guid]::NewGuid().ToString("N").Substring(0, 8) + ".log")
        try { [System.IO.File]::WriteAllText($elevLog, "", [System.Text.Encoding]::UTF8) } catch {}
        Write-Output "[AUTO-ELEVATE v1.1] Host non-Admin + UAC Never-Notify -> menaikkan Radar PB ke Admin (tembus UIPI kill ZLauncher & bersihkan ZLauncher.log)!"

        $argList = New-Object 'System.Collections.Generic.List[string]'
        $argList.Add("-NoProfile")
        $argList.Add("-NonInteractive")
        $argList.Add("-ExecutionPolicy")
        $argList.Add("Bypass")
        $argList.Add("-File")
        $argList.Add("`"$PSCommandPath`"")
        foreach ($kv in $PSBoundParameters.GetEnumerator()) {
            $k = $kv.Key; $v = $kv.Value
            if ($k -in @("ElevatedChild", "LogMirrorFile")) { continue }
            if ($v -is [switch]) {
                if ($v.IsPresent) { $argList.Add("-$k") }
            } elseif ($v -is [string]) {
                if (-not [string]::IsNullOrEmpty($v)) {
                    $esc = $v.Replace('"', '\"')
                    $argList.Add("-$k")
                    $argList.Add("`"$esc`"")
                }
            } else {
                $argList.Add("-$k")
                $argList.Add([string]$v)
            }
        }
        $argList.Add("-ElevatedChild")
        $argList.Add("-LogMirrorFile")
        $argList.Add("`"$elevLog`"")

        try {
            $ep = Start-Process -FilePath "powershell.exe" -ArgumentList ($argList -join " ") -Verb RunAs -WindowStyle Hidden -PassThru
            $readPos = [int64]0
            while (-not $ep.HasExited) {
                Start-Sleep -Milliseconds 500
                if (Test-Path -LiteralPath $elevLog) {
                    try {
                        $fs = New-Object System.IO.FileStream($elevLog, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
                        try {
                            if ($fs.Length -gt $readPos) {
                                $fs.Seek($readPos, [System.IO.SeekOrigin]::Begin) | Out-Null
                                $sr = New-Object System.IO.StreamReader($fs, [System.Text.Encoding]::UTF8)
                                $chunk = $sr.ReadToEnd()
                                $readPos = $fs.Position
                                $sr.Close()
                                if ($chunk) { [Console]::Write($chunk) }
                            }
                        } finally { $fs.Close() }
                    } catch {}
                }
            }
            Start-Sleep -Milliseconds 250
            if (Test-Path -LiteralPath $elevLog) {
                try {
                    $fs = New-Object System.IO.FileStream($elevLog, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
                    try {
                        if ($fs.Length -gt $readPos) {
                            $fs.Seek($readPos, [System.IO.SeekOrigin]::Begin) | Out-Null
                            $sr = New-Object System.IO.StreamReader($fs, [System.Text.Encoding]::UTF8)
                            $chunk = $sr.ReadToEnd()
                            $sr.Close()
                            if ($chunk) { [Console]::Write($chunk) }
                        }
                    } finally { $fs.Close() }
                } catch {}
                try { Remove-Item -LiteralPath $elevLog -Force -EA SilentlyContinue } catch {}
            }
            exit ([int]$ep.ExitCode)
        } catch {
            Write-Output "[AUTO-ELEVATE WARN] Gagal elevate senyap ($($_.Exception.Message)) — lanjut di proses saat ini..."
        }
    }
}

$docsDir = [Environment]::GetFolderPath("MyDocuments")
$hostDir = Join-Path $docsDir "VMwareBot\Host"
$cfgPath = Join-Path $hostDir "config.ini"

$cfgPc = ""; $cfgHubWs = ""; $cfgSecret = ""; $cfgLauncher = ""
if (Test-Path -LiteralPath $cfgPath) {
    foreach ($ln in [System.IO.File]::ReadAllLines($cfgPath, [System.Text.Encoding]::UTF8)) {
        $t = $ln.Trim()
        if ($t -match '^PcName\s*=\s*(.+)$') { $cfgPc = $Matches[1].Trim() }
        elseif ($t -match '^HubWsUrl\s*=\s*(.+)$') { $cfgHubWs = $Matches[1].Trim() }
        elseif ($t -match '^(HubSecret|SecretToken)\s*=\s*(.+)$') {
            if (-not $cfgSecret -or $Matches[1] -eq "HubSecret") { $cfgSecret = $Matches[2].Trim() }
        }
        elseif ($t -match '^PbLauncherPath\s*=\s*(.+)$') { $cfgLauncher = $Matches[1].Trim() }
    }
}
if (-not $PcName) { $PcName = if ($cfgPc) { $cfgPc } else { $env:COMPUTERNAME } }
if (-not $HubSecret) { $HubSecret = $cfgSecret }
if (-not $HubHttpUrl -and $cfgHubWs) {
    $u = ($cfgHubWs -replace '^wss://', 'https://' -replace '^ws://', 'http://') -replace '/ws/agent.*$', ''
    $HubHttpUrl = $u.TrimEnd('/')
}
if (-not $HubHttpUrl) { $HubHttpUrl = "https://pb.kasirdygi.xyz" }

function Kill-ZLauncherClean {
    for ($pass = 1; $pass -le 3; $pass++) {
        try { & taskkill.exe /F /IM ZLauncher.exe /T 2>&1 | Out-Null } catch {}
        try { & taskkill.exe /F /IM ZSelfUpdater.exe /T 2>&1 | Out-Null } catch {}
        try { Get-Process -Name "ZLauncher", "ZSelfUpdater" -EA SilentlyContinue | Stop-Process -Force -EA SilentlyContinue } catch {}
        $still = @(Get-Process -Name "ZLauncher", "ZSelfUpdater" -EA SilentlyContinue)
        if ($still.Count -eq 0) { break }
        Start-Sleep -Milliseconds 600
    }
}

function Get-FileMetaSafe([string]$fp) {
    if (-not $fp -or -not (Test-Path -LiteralPath $fp)) {
        return @{ sha = ""; size = 0; date = "" }
    }
    try {
        $fi = Get-Item -LiteralPath $fp -EA Stop
        $sha = ""
        try {
            $fs = New-Object System.IO.FileStream($fp, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
            try {
                $shaObj = [System.Security.Cryptography.SHA256]::Create()
                $bytes = $shaObj.ComputeHash($fs)
                $sha = ([System.BitConverter]::ToString($bytes) -replace '-', '').Substring(0, 16)
            } finally { $fs.Close() }
        } catch {}
        return @{
            sha  = $sha
            size = [int64]$fi.Length
            date = $fi.LastWriteTime.ToString("yyyy-MM-dd HH:mm:ss")
        }
    } catch {
        return @{ sha = ""; size = 0; date = "" }
    }
}

function Resolve-PbPaths {
    $launcherPath = ""
    $lCands = New-Object 'System.Collections.Generic.List[string]'
    if ($cfgLauncher) { $lCands.Add($cfgLauncher) }
    foreach ($drv in @("C:", "D:", "E:", "F:")) {
        $lCands.Add("$drv\Zepetto\Z-Launcher(ID)\ZLauncher.exe")
        $lCands.Add("$drv\Program Files (x86)\Zepetto\Z-Launcher(ID)\ZLauncher.exe")
        $lCands.Add("$drv\Program Files\Zepetto\Z-Launcher(ID)\ZLauncher.exe")
        $lCands.Add("$drv\PointBlank\ZLauncher.exe")
        $lCands.Add("$drv\Game\Zepetto\Z-Launcher(ID)\ZLauncher.exe")
    }
    foreach ($c in $lCands) {
        if ($c -and (Test-Path -LiteralPath $c)) { $launcherPath = $c; break }
    }

    $pbDir = ""
    $pCands = New-Object 'System.Collections.Generic.List[string]'
    if ($launcherPath) {
        $lParent = Split-Path -Parent (Split-Path -Parent $launcherPath)
        if ($lParent) {
            $pCands.Add((Join-Path $lParent "PointBlank"))
            $pCands.Add((Join-Path $lParent "PointBlank ID"))
        }
    }
    foreach ($drv in @("C:", "D:", "E:", "F:")) {
        $pCands.Add("$drv\Zepetto\PointBlank")
        $pCands.Add("$drv\PointBlank")
        $pCands.Add("$drv\Game\PointBlank")
        $pCands.Add("$drv\Games\PointBlank")
        $pCands.Add("$drv\Program Files (x86)\Zepetto\PointBlank")
    }
    foreach ($d in $pCands) {
        if ($d -and ((Test-Path -LiteralPath (Join-Path $d "PointBlank.exe")) -or (Test-Path -LiteralPath (Join-Path $d "Server.zFileList")))) {
            $pbDir = $d; break
        }
    }

    return @{
        launcherPath = $launcherPath
        launcherDir  = if ($launcherPath) { Split-Path -Parent $launcherPath } else { "" }
        zLogPath     = if ($launcherPath) { Join-Path (Split-Path -Parent $launcherPath) "ZLauncher.log" } else { "" }
        pbDir        = $pbDir
    }
}

function Read-PbRefMeta([hashtable]$paths) {
    $sZfl = if ($paths.pbDir) { Get-FileMetaSafe (Join-Path $paths.pbDir "Server.zFileList") } else { @{ sha = ""; size = 0; date = "" } }
    $lZfl = if ($paths.pbDir) { Get-FileMetaSafe (Join-Path $paths.pbDir "Local.zFileList") } else { @{ sha = ""; size = 0; date = "" } }
    $pbProdVer = ""; $pbExeDate = ""
    if ($paths.pbDir) {
        $pbExe = Join-Path $paths.pbDir "PointBlank.exe"
        if (Test-Path -LiteralPath $pbExe) {
            try {
                $fi = Get-Item -LiteralPath $pbExe -EA Stop
                $pbExeDate = $fi.LastWriteTime.ToString("yyyy-MM-dd HH:mm:ss")
                $pv = [string]$fi.VersionInfo.ProductVersion
                if ($pv) { $pbProdVer = ($pv -replace '[^\x20-\x7E]', '').Trim() }
            } catch {}
        }
    }
    $filelistName = ""; $lastState = ""
    if ($paths.zLogPath -and (Test-Path -LiteralPath $paths.zLogPath)) {
        try {
            $tail = Get-Content -LiteralPath $paths.zLogPath -Tail 80 -EA SilentlyContinue
            foreach ($line in $tail) {
                if ($line -match 'Downloading filelist\s*:\s*([^\s]+\.zFileList)') { $filelistName = $Matches[1].Trim() }
                if ($line -match 'GameUpdate\.(Node_[A-Za-z0-9_]+)\.OnEnter') { $lastState = $Matches[1] }
            }
        } catch {}
    }
    return @{
        launcherPath       = $paths.launcherPath
        pbDir              = $paths.pbDir
        refServerZflSha    = $sZfl.sha
        refServerZflSize   = $sZfl.size
        refServerZflDate   = $sZfl.date
        refLocalZflSha     = $lZfl.sha
        refLocalZflSize    = $lZfl.size
        refLocalZflDate    = $lZfl.date
        refPbProdVer       = $pbProdVer
        refPbExeDate       = $pbExeDate
        refFilelistName    = $filelistName
        zlauncherLastState = $lastState
    }
}

function Launch-ZLauncherSafe([string]$ExePath, [string]$WorkDir) {
    $mySess = 1
    try { $mySess = [System.Diagnostics.Process]::GetCurrentProcess().SessionId } catch {}
    if ($mySess -gt 0) {
        Start-Process -FilePath $ExePath -WorkingDirectory $WorkDir -WindowStyle Minimized | Out-Null
        return "SESSION_$mySess"
    }
    # Session-0 fallback: launch interactively in logged-in user's desktop session so WPF GUI initializes!
    $tName = "PB_Radar_ZLauncher_Once"
    $activeUser = ""
    try {
        $cs = Get-CimInstance Win32_ComputerSystem -EA SilentlyContinue
        if ($cs -and $cs.UserName) { $activeUser = [string]$cs.UserName }
    } catch {}
    if (-not $activeUser) { $activeUser = "$env:COMPUTERNAME\$env:USERNAME" }
    try {
        $act = New-ScheduledTaskAction -Execute $ExePath -WorkingDirectory $WorkDir
        $princ = New-ScheduledTaskPrincipal -UserId $activeUser -LogonType Interactive -RunLevel Highest
        $sett = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Minutes 5)
        Register-ScheduledTask -TaskName $tName -Action $act -Principal $princ -Settings $sett -Force | Out-Null
        Start-ScheduledTask -TaskName $tName
        Start-Sleep -Milliseconds 1200
        Unregister-ScheduledTask -TaskName $tName -Confirm:$false -EA SilentlyContinue | Out-Null
        return "INTERACTIVE_BRIDGE($activeUser)"
    } catch {
        Start-Process -FilePath $ExePath -WorkingDirectory $WorkDir -WindowStyle Minimized | Out-Null
        return "FALLBACK_DIRECT"
    }
}

function Send-RadarReport([hashtable]$payload) {
    if (-not $HubSecret) { return }
    try {
        $json = $payload | ConvertTo-Json -Compress -Depth 5
        $url = "$HubHttpUrl/api/agent/pb-radar-report?token=$([System.Uri]::EscapeDataString($HubSecret))"
        $headers = @{ "x-hub-secret" = $HubSecret }
        $resp = Invoke-RestMethod -Uri $url -Method Post -Headers $headers -ContentType "application/json; charset=utf-8" -Body ([System.Text.Encoding]::UTF8.GetBytes($json)) -TimeoutSec 25
        Write-RadarLog "[OK] Laporan Radar PB terkirim ke Hub (ok=$($resp.ok))."
    } catch {
        Write-RadarLog "[WARN] Gagal kirim laporan Radar PB ke Hub: $($_.Exception.Message)"
    }
}

$tStart = Get-Date
$paths = Resolve-PbPaths
Write-RadarLog ("=== RADAR UPDATE PB v1.1 ({0} | Mode={1} | Source={2} | Admin={3}) ===" -f $PcName, $(if ($SelfUpdate) { "SELF_UPDATE" } else { "CHECK" }), $Source, $(if ($isAdmin) { "YA" } else { "TIDAK" }))

if (-not $paths.launcherPath) {
    $meta = Read-PbRefMeta $paths
    $msg = "ZLauncher.exe tidak ditemukan di $PcName (cek C:\Zepetto\Z-Launcher(ID)\ZLauncher.exe). Instal PB/Z-Launcher dulu di $PcName atau ganti PC Radar di dashboard."
    Write-RadarLog "[NOT_INSTALLED] $msg"
    Send-RadarReport @{
        pcName           = $PcName
        source           = $Source
        mode             = $(if ($SelfUpdate) { "SELF_UPDATE" } else { "CHECK" })
        ok               = $false
        status           = "NOT_INSTALLED"
        detailMessage    = $msg
        logTail          = ""
        selfUpdateLog    = ""
        durationMs       = [int]([Math]::Round(((Get-Date) - $tStart).TotalMilliseconds))
        meta             = $meta
    }
    exit 0
}

# =========================================================================
# MODE SELF-UPDATE (0% menyentuh VM WEB/VMP di PC SCRAPE 2!)
# =========================================================================
if ($SelfUpdate) {
    Write-RadarLog "[SELF-UPDATE] Menjalankan Update PB lokal di $PcName (0% sentuh VM WEB/VMP)..."
    $tmpDir = Join-Path ([System.IO.Path]::GetFullPath($env:TEMP)) ("pb_radar_selfupd_" + (Get-Date -Format "yyyyMMdd_HHmmss"))
    New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null
    $updScript = Join-Path $tmpDir "PB_UPDATER.ps1"
    $updOk = $false
    $updLog = ""
    try {
        $wc = New-Object System.Net.WebClient
        $wc.DownloadFile($PbUpdaterUrl, $updScript)
        $wc.Dispose()
        $outLines = & powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $updScript -UpdatePbOnly -NoPrompt -NoMtWaitLoop 2>&1
        $rc = $LASTEXITCODE
        $updLog = (($outLines | ForEach-Object { $_.ToString() }) -join "`n")
        if ($updLog.Length -gt 6000) { $updLog = $updLog.Substring($updLog.Length - 6000) }
        $updOk = ($rc -eq 0)
        Write-RadarLog "[SELF-UPDATE] Selesai (Exit=$rc, Ok=$updOk)"
    } catch {
        $updLog = "ERROR: $($_.Exception.Message)"
        Write-RadarLog "[SELF-UPDATE ERROR] $updLog"
    } finally {
        Kill-ZLauncherClean
        try { Remove-Item -LiteralPath $tmpDir -Recurse -Force -EA SilentlyContinue } catch {}
    }

    $meta = Read-PbRefMeta $paths
    $durMs = [int]([Math]::Round(((Get-Date) - $tStart).TotalMilliseconds))
    $msg = if ($updOk) {
        "PC Radar ($PcName) selesai Update PB! Referensi baru: Server.zFileList $($meta.refServerZflSha) ($($meta.refServerZflDate))."
    } else {
        "Update PB di PC Radar ($PcName) selesai dengan peringatan/error — cek Log Self-Update."
    }
    Write-RadarLog $msg
    Send-RadarReport @{
        pcName        = $PcName
        source        = $Source
        mode          = "SELF_UPDATE"
        ok            = $updOk
        status        = $(if ($updOk) { "UP_TO_DATE" } else { "ERROR" })
        detailMessage = $msg
        logTail       = ""
        selfUpdateLog = $updLog
        durationMs    = $durMs
        meta          = $meta
    }
    if ($updOk) { exit 0 } else { exit 1 }
}

# =========================================================================
# MODE CHECK RADAR CEPAT (~5 detik, hapus log lama dulu -> 100% SEGAR!)
# =========================================================================
Kill-ZLauncherClean

$logCleared = $false
$prevMtimeTicks = [int64]0
if ($paths.zLogPath -and (Test-Path -LiteralPath $paths.zLogPath)) {
    try { $prevMtimeTicks = (Get-Item -LiteralPath $paths.zLogPath).LastWriteTimeUtc.Ticks } catch {}
    try { Copy-Item -LiteralPath $paths.zLogPath -Destination ($paths.zLogPath + ".prev") -Force -EA SilentlyContinue } catch {}
    try { Remove-Item -LiteralPath $paths.zLogPath -Force -EA Stop; $logCleared = $true } catch {}
} else {
    $logCleared = $true
}

$launchMode = Launch-ZLauncherSafe -ExePath $paths.launcherPath -WorkDir $paths.launcherDir
Write-RadarLog "[LAUNCH] ZLauncher.exe dimulai ($launchMode | LogCleared=$logCleared)..."

$status = "MAINTENANCE"
$detailMessage = "ZLauncher di $PcName tidak merespons dalam ${TimeoutSec}s (kemungkinan Server PB Maintenance / koneksi terputus)."
$logTail = ""
$filelistSeen = ""
$gameIndexSeen = ""

$deadline = (Get-Date).AddSeconds([Math]::Max(15, $TimeoutSec))
while ((Get-Date) -lt $deadline) {
    Start-Sleep -Milliseconds 650
    if (-not ($paths.zLogPath -and (Test-Path -LiteralPath $paths.zLogPath))) { continue }
    $txt = ""
    try {
        $fi = Get-Item -LiteralPath $paths.zLogPath -EA Stop
        if (($logCleared -and $fi.Length -gt 0) -or (-not $logCleared -and $fi.LastWriteTimeUtc.Ticks -gt ($prevMtimeTicks + 500000))) {
            $fs = New-Object System.IO.FileStream($paths.zLogPath, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
            try {
                $sr = New-Object System.IO.StreamReader($fs, [System.Text.Encoding]::UTF8)
                $txt = $sr.ReadToEnd()
                $sr.Close()
            } finally { $fs.Close() }
        }
    } catch {}

    if (-not $txt) { continue }
    $lines = @($txt -split "`r?`n" | Where-Object { $_.Trim().Length -gt 0 })
    $take = [Math]::Min(28, $lines.Count)
    $logTail = ($lines[($lines.Count - $take)..($lines.Count - 1)] -join "`n")

    foreach ($ln in $lines) {
        if ($ln -match 'Downloading filelist\s*:\s*([^\s]+\.zFileList)') { $filelistSeen = $Matches[1].Trim() }
        if ($ln -match 'game index\s*=\s*(\d+)') { $gameIndexSeen = $Matches[1].Trim() }
    }

    if ($txt -match 'GameUpdate\.Node_ReadyToPlay\.OnEnter') {
        $status = "UP_TO_DATE"
        $idxInfo = if ($gameIndexSeen) { ", game index $gameIndexSeen" } else { "" }
        $detailMessage = "Server PB Online & UP-TO-DATE (Node_ReadyToPlay$idxInfo — tidak ada update game baru)."
        break
    }
    if ($txt -match 'GameUpdate\.Node_ReadyToUpdate\.OnEnter|Invalid server filelist version') {
        $status = "UPDATE_AVAILABLE"
        $flInfo = if ($filelistSeen) { ", $filelistSeen" } else { "" }
        $detailMessage = "ADA UPDATE GAME PB BARU! ZLauncher di $PcName meminta [1] UPDATE GAME (Node_ReadyToUpdate$flInfo)."
        break
    }
    if ($txt -match 'LauncherUpdate\.Node_(BeginUpdate|Download|SelfUpdate)|ZSelfUpdater') {
        $status = "LAUNCHER_UPDATE"
        $detailMessage = "ADA UPDATE Z-LAUNCHER BARU! Disarankan jalankan Update PC Radar ($PcName) dulu."
        break
    }
    if ($txt -match 'Maintenance|Server is under|Failed to connect|Cannot connect|GetUpdateVersion.*Fail|WebException|HttpRequestException') {
        $status = "MAINTENANCE"
        $detailMessage = "Server PB sedang Maintenance / gagal mengambil data versi dari server Zepetto."
        break
    }
}

# Selalu tutup paksa bersih setelah baca status (0 MB RAM tersisa!)
Kill-ZLauncherClean

$meta = Read-PbRefMeta $paths
if ($filelistSeen -and -not $meta.refFilelistName) { $meta.refFilelistName = $filelistSeen }
$durMs = [int]([Math]::Round(((Get-Date) - $tStart).TotalMilliseconds))

Write-RadarLog ("RADAR_STATUS={0} | DUR_MS={1} | REF_SHA={2} ({3}) | PB_VER={4}" -f $status, $durMs, $meta.refServerZflSha, $meta.refServerZflDate, $meta.refPbProdVer)
Write-RadarLog $detailMessage

Send-RadarReport @{
    pcName        = $PcName
    source        = $Source
    mode          = "CHECK"
    ok            = $true
    status        = $status
    detailMessage = $detailMessage
    logTail       = $logTail
    selfUpdateLog = ""
    durationMs    = $durMs
    meta          = $meta
}
exit 0
