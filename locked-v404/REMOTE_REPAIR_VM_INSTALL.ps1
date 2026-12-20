<#
.SYNOPSIS
    REMOTE_REPAIR_VM_INSTALL.ps1 — Safe remote inspection + auto-repair for stuck auto_install_vms.ps1
#>
param(
    [string]$AutoInstallUrl = "https://raw.githubusercontent.com/densus23m-tech/neodygi/main/locked-v404/auto_install_vms.ps1",
    [switch]$ForceInstall
)

$ErrorActionPreference = "Continue"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$docsDir    = [Environment]::GetFolderPath("MyDocuments")
$rootDir    = Join-Path $docsDir "VMwareBot"
$hostDir    = Join-Path $rootDir "Host"
$pongsDir   = Join-Path $rootDir "queue\pongs"
$realMacro  = Join-Path $docsDir "_Single X-Code AIO.mcr"
$bakMacro   = Join-Path $docsDir "_Single X-Code AIO.mcr.BACKUP_INSTALL"
$vaultMacro = Join-Path $hostDir "_Single X-Code AIO.mcr.ORIGINAL_SAFE"
$autoInst   = Join-Path $hostDir "auto_install_vms.ps1"

function Test-RealMacro([string]$p) {
    if (-not (Test-Path -LiteralPath $p)) { return $false }
    $fi = Get-Item -LiteralPath $p -EA SilentlyContinue
    if (-not $fi -or $fi.Length -lt 20000) { return $false }
    $h = (Get-Content -LiteralPath $p -TotalCount 5 -EA SilentlyContinue) -join "`n"
    return ($h -notmatch 'Auto-Install VMQueueAgent|1_KLIK_INSTALL_VM\.bat')
}

Write-Output "=== REMOTE AUDIT & REPAIR VM INSTALL ($env:COMPUTERNAME) ==="
$vmCount = @(Get-Process -Name vmware-vmx -EA SilentlyContinue).Count
$realSize = if (Test-Path -LiteralPath $realMacro) { (Get-Item -LiteralPath $realMacro).Length } else { 0 }
$realOk = Test-RealMacro $realMacro
$vaultOk = Test-RealMacro $vaultMacro
$bakOk = Test-RealMacro $bakMacro

$cutoff = (Get-Date).AddMinutes(-20)
$allPongs = @(Get-ChildItem -LiteralPath $pongsDir -Filter "*.pong" -EA SilentlyContinue)
$freshPongs = @($allPongs | Where-Object { $_.LastWriteTime -ge $cutoff -and $_.Length -gt 10 })

Write-Output ("[STATE] VMs running=$vmCount | RealMacroOK=$realOk ($realSize B) | VaultOK=$vaultOk | BakOK=$bakOk")
Write-Output ("[STATE] Pongs total=$($allPongs.Count) | Fresh (<20m, >10B)=$($freshPongs.Count)")

# 1. Check & kill any OTHER hung PowerShell running auto_install_vms.ps1 or INSTALL_PC_BARU + hung vmrun.exe
$killedOld = 0
try {
    $psProcs = Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -EA SilentlyContinue
    foreach ($pr in $psProcs) {
        if ($pr.ProcessId -eq $PID) { continue }
        $cmd = [string]$pr.CommandLine
        if ($cmd -match 'auto_install_vms\.ps1|INSTALL_PC_BARU') {
            Write-Output ("[CLEANUP] Menghentikan proses lama nyangkut PID=$($pr.ProcessId): $($cmd.Substring(0, [Math]::Min(120, $cmd.Length)))")
            try { Stop-Process -Id $pr.ProcessId -Force -EA SilentlyContinue; $killedOld++ } catch {}
        }
    }
    $vmruns = @(Get-Process -Name vmrun -EA SilentlyContinue)
    if ($vmruns.Count -gt 0) {
        Write-Output ("[CLEANUP] Menghentikan $($vmruns.Count) proses vmrun.exe nyangkut...")
        $vmruns | Stop-Process -Force -EA SilentlyContinue
    }
} catch {}

# 2. Download & save latest deadlock-fixed auto_install_vms.ps1 v2.1 to Host folder
try {
    $wc = New-Object System.Net.WebClient
    $wc.Headers.Add("User-Agent", "PB-Repair/2.1")
    $wc.DownloadFile($AutoInstallUrl, $autoInst)
    $wc.Dispose()
    Write-Output ("[OK] Updated local auto_install_vms.ps1 -> v2.1 ($( (Get-Item -LiteralPath $autoInst).Length ) bytes)")
} catch {
    Write-Output ("[WARN] Gagal update auto_install_vms.ps1: $($_.Exception.Message)")
}

# 3. Ensure original macro is restored if currently corrupted/585B
if (-not $realOk) {
    $src = if ($bakOk) { $bakMacro } elseif ($vaultOk) { $vaultMacro } else { "" }
    if ($src) {
        Copy-Item -LiteralPath $src -Destination $realMacro -Force
        $realOk = Test-RealMacro $realMacro
        Write-Output ("[RECOVER] _Single X-Code AIO.mcr dipulihkan dari $src -> OK=$realOk ($( (Get-Item -LiteralPath $realMacro).Length ) B)")
    } else {
        Write-Output "[ERROR] Tidak ditemukan backup macro asli!"
        exit 1
    }
}

# 4. Decide whether we need to run auto_install_vms.ps1 v2.1
$needInstall = $ForceInstall.IsPresent -or ($vmCount -gt 0 -and $freshPongs.Count -lt [Math]::Max(1, $vmCount - 2))
if (-not $needInstall) {
    Write-Output ("[SELESAI AMAN] $($freshPongs.Count)/$vmCount VM sudah terpasang VMQueueAgent & melapor aktif, macro asli utuh -> 0 VM direstart!")
    exit 0
}

Write-Output ("[ACTION] Baru $($freshPongs.Count)/$vmCount VM melapor aktif -> menjalankan auto_install_vms.ps1 v2.1 (anti-hang)...")
& $autoInst -WaitInstallSec 90
$rc = $LASTEXITCODE
$afterSize = if (Test-Path -LiteralPath $realMacro) { (Get-Item -LiteralPath $realMacro).Length } else { 0 }
$afterOk = Test-RealMacro $realMacro
$afterPongs = @(Get-ChildItem -LiteralPath $pongsDir -Filter "*.pong" -EA SilentlyContinue | Where-Object { $_.LastWriteTime -ge (Get-Date).AddMinutes(-10) -and $_.Length -gt 10 }).Count
Write-Output ("=== REPAIR SELESAI: Exit=$rc | MacroAsliOK=$afterOk ($afterSize B) | FreshPongs=$afterPongs/$vmCount ===")
exit 0
