<#
.SYNOPSIS
    CLEAN_IDLE_SCRAPE2.ps1 — Bersihkan kondisi awal PC SCRAPE 2 ke 0/10 VM & Stage=OUT_CLAN
    - Mematikan seluruh VM yang sempat menyala liar (16 VM) agar mulai bersih 0/10 VM sesuai Hard Cap 10 VM
    - Memperbarui Host\config.ini Stage=OUT_CLAN (hentikan spam request V2 dari VM 1..8)
    - Menghapus file .req / .scrape yatim lama agar antrean 100% segar
#>
$ErrorActionPreference = "Continue"
function Log([string]$m) { [Console]::WriteLine("[" + (Get-Date -Format "HH:mm:ss") + "] " + $m) }

Log "=== CLEAN_IDLE_SCRAPE2 v1.0 START ==="
$docsDir = [Environment]::GetFolderPath("MyDocuments")
$botRoot = Join-Path $docsDir "VMwareBot"
$cfgPath = Join-Path $botRoot "Host\config.ini"
$vmrun   = "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe"
if (-not (Test-Path -LiteralPath $vmrun)) { $vmrun = "C:\Program Files\VMware\VMware Workstation\vmrun.exe" }

# 1. Update local Host\config.ini Stage=OUT_CLAN
if (Test-Path -LiteralPath $cfgPath) {
    $lines = Get-Content -LiteralPath $cfgPath -Encoding UTF8
    $out = @()
    $setSt = $false
    foreach ($ln in $lines) {
        if ($ln -match '^\s*Stage\s*=') { $out += "Stage=OUT_CLAN"; $setSt = $true }
        else { $out += $ln }
    }
    if (-not $setSt) { $out += "Stage=OUT_CLAN" }
    [System.IO.File]::WriteAllLines($cfgPath, $out, [System.Text.Encoding]::UTF8)
    Log "[1/3] Host\config.ini diperbarui: Stage=OUT_CLAN"
}

# 2. Bersihkan antrean .req / .resp / .scrape yatim lama di queue
foreach ($sub in @("queue\requests", "queue\responses", "queue\scrape_cmds")) {
    $d = Join-Path $botRoot $sub
    if (Test-Path -LiteralPath $d) {
        $cnt = @(Get-ChildItem -LiteralPath $d -File -EA SilentlyContinue).Count
        Get-ChildItem -LiteralPath $d -File -EA SilentlyContinue | Remove-Item -Force -EA SilentlyContinue
        if ($cnt -gt 0) { Log "[2/3] Bersihkan $cnt file yatim di $sub" }
    }
}

# 3. Matikan semua VM yang sedang menyala agar mulai 100% bersih 0/10 VM
$runningVmx = @()
foreach ($pr in @(Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe' OR Name='vmware-vmx-debug.exe'" -EA SilentlyContinue)) {
    if ([string]$pr.CommandLine -match '([A-Za-z]:\\[^"]*?\.vmx)(?="|\s|$)') {
        $vp = $Matches[1].Trim()
        if (Test-Path -LiteralPath $vp) { $runningVmx += $vp }
    }
}
$runningVmx = @($runningVmx | Select-Object -Unique)
Log "[3/3] Mematikan $($runningVmx.Count) VM menyala di PC SCRAPE 2 agar mulai bersih 0/10 VM..."
foreach ($vp in $runningVmx) {
    $nm = [System.IO.Path]::GetFileNameWithoutExtension($vp)
    try {
        $p = Start-Process -FilePath $vmrun -ArgumentList "-T ws stop `"$vp`" soft" -NoNewWindow -PassThru
        if (-not $p.WaitForExit(14000)) { try { $p.Kill() } catch {} }
    } catch {}
}
Start-Sleep -Seconds 3
# Fallback hard stop untuk yang masih hidup
foreach ($pr in @(Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe' OR Name='vmware-vmx-debug.exe'" -EA SilentlyContinue)) {
    if ([string]$pr.CommandLine -match '([A-Za-z]:\\[^"]*?\.vmx)(?="|\s|$)') {
        $vp = $Matches[1].Trim()
        try {
            $p2 = Start-Process -FilePath $vmrun -ArgumentList "-T ws stop `"$vp`" hard" -NoNewWindow -PassThru
            if (-not $p2.WaitForExit(12000)) { try { $p2.Kill() } catch {} }
        } catch {}
    }
}
Start-Sleep -Seconds 2
$left = @(Get-Process -Name "vmware-vmx" -EA SilentlyContinue).Count
Log "Selesai! Sisa VM menyala: $left/10 VM."
Log "=== CLEAN_IDLE_SCRAPE2 END ==="
exit 0
