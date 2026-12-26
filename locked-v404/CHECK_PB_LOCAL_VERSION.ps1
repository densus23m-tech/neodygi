<#
.SYNOPSIS
    CHECK_PB_LOCAL_VERSION.ps1 v1.0 — Baca versi PB lokal (Server.zFileList + Local.zFileList + PointBlank.exe) di Host (<0.3 detik, 0% beban VM, 0% buka ZLauncher!)
#>
param(
    [string]$HubHttpUrl = "",
    [string]$HubSecret = "",
    [string]$PcName = ""
)

$ErrorActionPreference = "Continue"
try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch {}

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

# Cari folder PointBlank & ZLauncher
$pbDir = ""
$launcherPath = ""
$launcherCandidates = New-Object 'System.Collections.Generic.List[string]'
if ($cfgLauncher) { $launcherCandidates.Add($cfgLauncher) }
foreach ($drv in @("C:", "D:", "E:")) {
    $launcherCandidates.Add("$drv\Zepetto\Z-Launcher(ID)\ZLauncher.exe")
    $launcherCandidates.Add("$drv\Program Files (x86)\Zepetto\Z-Launcher(ID)\ZLauncher.exe")
    $launcherCandidates.Add("$drv\Program Files\Zepetto\Z-Launcher(ID)\ZLauncher.exe")
    $launcherCandidates.Add("$drv\Zepetto\PointBlank\PBLauncher.exe")
}
foreach ($lc in $launcherCandidates) {
    if ($lc -and (Test-Path -LiteralPath $lc)) { $launcherPath = $lc; break }
}

$pbCandidates = New-Object 'System.Collections.Generic.List[string]'
if ($launcherPath) {
    $lParent = Split-Path -Parent (Split-Path -Parent $launcherPath)
    if ($lParent) {
        $pbCandidates.Add((Join-Path $lParent "PointBlank"))
        $pbCandidates.Add((Join-Path $lParent "PointBlank ID"))
    }
}
foreach ($drv in @("C:", "D:", "E:")) {
    $pbCandidates.Add("$drv\Zepetto\PointBlank")
    $pbCandidates.Add("$drv\PointBlank")
    $pbCandidates.Add("$drv\Game\PointBlank")
    $pbCandidates.Add("$drv\Games\PointBlank")
    $pbCandidates.Add("$drv\Program Files (x86)\Zepetto\PointBlank")
}
foreach ($pcC in $pbCandidates) {
    if ($pcC -and (Test-Path -LiteralPath (Join-Path $pcC "PointBlank.exe"))) { $pbDir = $pcC; break }
}
if (-not $pbDir) {
    foreach ($pcC in $pbCandidates) {
        if ($pcC -and ((Test-Path -LiteralPath (Join-Path $pcC "Local.zFileList")) -or (Test-Path -LiteralPath (Join-Path $pcC "Server.zFileList")))) {
            $pbDir = $pcC; break
        }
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

$sZfl = if ($pbDir) { Get-FileMetaSafe (Join-Path $pbDir "Server.zFileList") } else { @{ sha = ""; size = 0; date = "" } }
$lZfl = if ($pbDir) { Get-FileMetaSafe (Join-Path $pbDir "Local.zFileList") } else { @{ sha = ""; size = 0; date = "" } }

$pbProdVer = ""; $pbExeDate = ""
if ($pbDir) {
    $pbExe = Join-Path $pbDir "PointBlank.exe"
    if (Test-Path -LiteralPath $pbExe) {
        try {
            $fiExe = Get-Item -LiteralPath $pbExe -EA Stop
            $pbExeDate = $fiExe.LastWriteTime.ToString("yyyy-MM-dd HH:mm:ss")
            $pv = [string]$fiExe.VersionInfo.ProductVersion
            if ($pv) { $pbProdVer = ($pv -replace '[^\x20-\x7E]', '').Trim() }
        } catch {}
    }
}

$filelistName = ""; $lastState = ""
if ($launcherPath) {
    $zLog = Join-Path (Split-Path -Parent $launcherPath) "ZLauncher.log"
    if (Test-Path -LiteralPath $zLog) {
        try {
            $tail = Get-Content -LiteralPath $zLog -Tail 80 -EA SilentlyContinue
            foreach ($line in $tail) {
                if ($line -match 'Downloading filelist\s*:\s*([^\s]+\.zFileList)') { $filelistName = $Matches[1].Trim() }
                if ($line -match 'GameUpdate\.(Node_[A-Za-z0-9_]+)\.OnEnter') { $lastState = $Matches[1] }
            }
        } catch {}
    }
}

$payload = @{
    pcName              = $PcName
    pbDir               = $pbDir
    launcherPath        = $launcherPath
    serverZflSha        = $sZfl.sha
    serverZflSize       = $sZfl.size
    serverZflDate       = $sZfl.date
    localZflSha         = $lZfl.sha
    localZflSize        = $lZfl.size
    localZflDate        = $lZfl.date
    pbProdVer           = $pbProdVer
    pbExeDate           = $pbExeDate
    filelistName        = $filelistName
    zlauncherLastState  = $lastState
}

Write-Output ("PB_DIR={0} | SERVER_ZFL={1} ({2}, {3}B) | LOCAL_ZFL={4} ({5}) | PB_VER={6} | FL={7}" -f `
    $(if ($pbDir) { $pbDir } else { "NOT_FOUND" }),
    $(if ($sZfl.sha) { $sZfl.sha } else { "-" }),
    $(if ($sZfl.date) { $sZfl.date } else { "-" }),
    $sZfl.size,
    $(if ($lZfl.sha) { $lZfl.sha } else { "-" }),
    $(if ($lZfl.date) { $lZfl.date } else { "-" }),
    $(if ($pbProdVer) { $pbProdVer } else { "-" }),
    $(if ($filelistName) { $filelistName } else { "-" }))

if ($HubSecret) {
    try {
        $json = $payload | ConvertTo-Json -Compress -Depth 4
        $url = "$HubHttpUrl/api/agent/pb-version?token=$([System.Uri]::EscapeDataString($HubSecret))"
        $headers = @{ "x-hub-secret" = $HubSecret }
        $resp = Invoke-RestMethod -Uri $url -Method Post -Headers $headers -ContentType "application/json; charset=utf-8" -Body ([System.Text.Encoding]::UTF8.GetBytes($json)) -TimeoutSec 20
        Write-Output "[OK] Versi PB dilaporkan ke Hub (ok=$($resp.ok))."
    } catch {
        Write-Output "[WARN] Gagal kirim laporan versi PB ke Hub: $($_.Exception.Message)"
    }
}
exit 0
