$ErrorActionPreference = "Stop"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$WD_URL = "https://raw.githubusercontent.com/densus23m-tech/neodygi/961b9c011cef6439b81bd5ef58987a2afb66a594/locked-v404/VMwareWatchdog_v4110.exe"
$WD_SHA = "9950ec41b8a62112bfa19cadb6b3e958409261c3a3fb8035fb4c3c946bcc5314"

$docs = [Environment]::GetFolderPath("MyDocuments")
$wdPaths = @(
    (Join-Path $docs "VMwareBot\Watchdog\VMwareWatchdog.exe"),
    (Join-Path $docs "VMwareBot\Host\VMwareWatchdog.exe")
) | Where-Object { Test-Path (Split-Path $_ -Parent) }

$tmp = Join-Path $env:TEMP "VMwareWatchdog_v4110.exe"
Invoke-WebRequest -Uri $WD_URL -OutFile $tmp -UseBasicParsing -TimeoutSec 45
$dlSha = (Get-FileHash $tmp -Algorithm SHA256).Hash.ToLowerInvariant()
if ($dlSha -ne $WD_SHA) { throw "SHA256 mismatch: $dlSha" }

# Deteksi lokasi exe Watchdog yang sedang berjalan saat ini
$runningExe = $null
try {
    $wp = Get-CimInstance Win32_Process -Filter "Name='VMwareWatchdog.exe'" -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($wp -and $wp.ExecutablePath) { $runningExe = $wp.ExecutablePath }
} catch {}
Write-Output "RUNNING_WD_EXE=$runningExe"

Stop-Process -Name VMwareWatchdog -Force -ErrorAction SilentlyContinue
Start-Sleep -Seconds 2

$installedExe = $null
if ($runningExe -and (Test-Path (Split-Path $runningExe -Parent))) {
    Copy-Item $tmp $runningExe -Force
    $installedExe = $runningExe
    Write-Output "[OK] Replaced running Watchdog: $runningExe"
}
foreach ($p in $wdPaths) {
    if ((Test-Path $p) -and ($p -ne $runningExe)) {
        Copy-Item $tmp $p -Force
        if (-not $installedExe) { $installedExe = $p }
        Write-Output "[OK] Updated Watchdog: $p"
    }
}
if (-not $installedExe) {
    $fallback = Join-Path $docs "VMwareBot\Watchdog\VMwareWatchdog.exe"
    New-Item -ItemType Directory -Path (Split-Path $fallback -Parent) -Force | Out-Null
    Copy-Item $tmp $fallback -Force
    $installedExe = $fallback
    Write-Output "[OK] Installed Watchdog: $fallback"
}
Remove-Item $tmp -Force -ErrorAction SilentlyContinue

# 1) Jalankan uji langsung --return-folder-now (menggunakan mesin X-Ray CNoFlickerButton v4.1.10!)
Write-Output "[TEST] Menjalankan VMwareWatchdog v4.1.10 --return-folder-now..."
$pTest = Start-Process -FilePath $installedExe -ArgumentList "--return-folder-now" -WorkingDirectory (Split-Path $installedExe -Parent) -PassThru -Wait
Write-Output "[TEST] ExitCode=$($pTest.ExitCode)"

# 2) Nyalakan kembali VMwareWatchdog v4.1.10 daemon secara normal
Start-Process -FilePath $installedExe -WorkingDirectory (Split-Path $installedExe -Parent)
Start-Sleep -Seconds 2
$liveWd = Get-Process VMwareWatchdog -ErrorAction SilentlyContinue
Write-Output "[OK] VMwareWatchdog v4.1.10 aktif: PID=$(if($liveWd){$liveWd[0].Id}else{'NONE'})"

# 3) Tampilkan 10 baris terakhir watchdog.log
$wdLog = Join-Path (Split-Path $installedExe -Parent) "watchdog.log"
if (Test-Path $wdLog) {
    Write-Output "=== watchdog.log (tail 10) ==="
    Get-Content $wdLog -Tail 10 | ForEach-Object { Write-Output $_ }
}
