<#
.SYNOPSIS
    UPDATE_PB_SAFE_FLEET.ps1 v1.0 — Update PB Anti-Corrupt + Anti-SSD 100% untuk PC GB:
    1) Matikan semua VM dulu (8 paralel + Anti-Busy PID kill & clear .lck -> 0% file PB terkunci/corrupt!)
    2) Jalankan auto-updater ZLauncher (TEST_PB_UPDATE_DAN_OPEN_VM.ps1 -UpdatePbOnly -NoPrompt) sampai Node_ReadyToPlay
    3) Scan & kirim hash Server.zFileList baru ke Dashboard (otomatis jadi HIJAU UP-TO-DATE!)
    4) Jika -RestartVms 1 -> jalankan TEST_OPEN_VM_V8.ps1 v9.0 -NoPrompt (Workstation SOP v9.0 + Anti-SSD bertahap!)
#>
param(
    [int]$RestartVms = 1,
    [string]$HubHttpUrl = "",
    [string]$HubSecret = "",
    [string]$PbUpdaterUrl = "",
    [string]$CheckVerUrl = "",
    [string]$OpenVmUrl = "https://raw.githubusercontent.com/densus23m-tech/neodygi/3e42f066ffa451abce9efc73cc2fab89d1385626/locked-v404/TEST_OPEN_VM_V8.ps1"
)

$ErrorActionPreference = "Continue"
try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch {}

function Resolve-Vmrun {
    foreach ($c in @(
        "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe",
        "C:\Program Files\VMware\VMware Workstation\vmrun.exe",
        "C:\Program Files (x86)\VMware\VMware VIX\vmrun.exe",
        "C:\Program Files\VMware\VMware VIX\vmrun.exe"
    )) { if (Test-Path -LiteralPath $c) { return $c } }
    return ""
}

function Force-KillAndCleanSingleVmx([string]$VmxPath) {
    $killed = $false
    try {
        foreach ($p in @(Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe' OR Name='vmware-vmx-debug.exe'" -EA SilentlyContinue)) {
            if ([string]$p.CommandLine -and ([string]$p.CommandLine).IndexOf($VmxPath, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) {
                try { Stop-Process -Id ([int]$p.ProcessId) -Force -EA SilentlyContinue } catch {}
                try { & taskkill.exe /F /PID ([int]$p.ProcessId) 2>&1 | Out-Null } catch {}
                $killed = $true
            }
        }
        Start-Sleep -Milliseconds 1000
        $vDir = Split-Path -Parent $VmxPath
        $guiAlivePb = (@(Get-Process -Name "vmware" -EA SilentlyContinue).Count -gt 0)
        if ($vDir -and (Test-Path -LiteralPath $vDir)) {
            foreach ($f in @(Get-ChildItem -LiteralPath $vDir -Force -EA SilentlyContinue | Where-Object { $_.Name -match '(?i)\.(lck|vmss|vmx~)$' -or ($_.Name -match '(?i)\.vmem$' -and $_.Name -notmatch '(?i)snapshot') })) {
                if ($guiAlivePb -and $f.Name -match '(?i)\.vmx\.lck$') { continue }
                try { Remove-Item -LiteralPath $f.FullName -Recurse -Force -EA SilentlyContinue } catch {}
            }
        }
    } catch {}
    return $killed
}

Write-Output "========================================================================"
Write-Output "  UPDATE PB SAFE FLEET v1.0 ($env:COMPUTERNAME | RestartVms=$RestartVms)"
Write-Output "========================================================================"

$tmpDir = Join-Path ([System.IO.Path]::GetFullPath($env:TEMP)) ("pb_upd_safe_" + (Get-Date -Format "yyyyMMdd_HHmmss"))
New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null

# 1. Matikan SEMUA VM yang sedang menyala agar file PB shared 100% bebas lock & anti-corrupt!
#    (KECUALI PC Utility seperti PC SCRAPE / JASA LOGIN karena VM-nya adalah VM WEB/VMP, bukan VM PB GB!)
$cfgPcName = ""
try {
    $cfgP = Join-Path ([Environment]::GetFolderPath("MyDocuments")) "VMwareBot\Host\config.ini"
    if (Test-Path -LiteralPath $cfgP) {
        foreach ($ln in [System.IO.File]::ReadAllLines($cfgP, [System.Text.Encoding]::UTF8)) {
            if ($ln.Trim() -match '^PcName\s*=\s*(.+)$') { $cfgPcName = $Matches[1].Trim(); break }
        }
    }
} catch {}
$isUtilityPc = ($cfgPcName -match '(?i)SCRAPE|JASA\s*LOGIN') -or ($env:COMPUTERNAME -match '(?i)SCRAPE|JASA\s*LOGIN')
$isScrape2Host = ($cfgPcName -match '(?i)\bSCRAPE\s*2\b') -or ($env:COMPUTERNAME -match '(?i)\bSCRAPE\s*2\b')

$vmrun = Resolve-Vmrun
$runningVmx = @()
$utilityRunningNowCount = @(Get-Process -Name "vmware-vmx*" -EA SilentlyContinue).Count
if ($isScrape2Host -and $utilityRunningNowCount -ge 1 -and $utilityRunningNowCount -le 10) {
    try {
        $s2HostDir = Join-Path ([Environment]::GetFolderPath("MyDocuments")) "VMwareBot\Host"
        $s2Live = @(Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe' OR Name='vmware-vmx-debug.exe'" -EA SilentlyContinue | ForEach-Object {
            $cl = [string]$_.CommandLine
            if ($cl -match '"([A-Za-z]:\\[^"]+\.vmx)"') { $Matches[1].Trim() }
            elseif ($cl -match '([A-Za-z]:\\[^\r\n"]+?\.vmx)') { $Matches[1].Trim() }
        } | Where-Object { $_ -and (Test-Path -LiteralPath $_) } | ForEach-Object { [System.IO.Path]::GetFullPath($_) } | Select-Object -Unique)
        if ($s2Live.Count -ge 1 -and $s2Live.Count -le 10) {
            $s2Json = [ordered]@{ pcName = "PC SCRAPE 2"; maxVms = 10; updatedAt = (Get-Date -Format "yyyy-MM-dd HH:mm:ss"); source = "UPDATE_PB_SAFE_FLEET"; vmxPaths = $s2Live } | ConvertTo-Json -Depth 4
            [System.IO.File]::WriteAllText((Join-Path $s2HostDir "scrape2_active_vms.json"), $s2Json, (New-Object System.Text.UTF8Encoding($false)))
        }
    } catch {}
}
if ($isUtilityPc) {
    Write-Output "[1/4] Terdeteksi PC Utility ($cfgPcName) -> SKIP matikan VM ($utilityRunningNowCount VM tetap jalan 100%)!"
} elseif ($vmrun) {
    $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($ln in (& $vmrun -T ws list 2>&1)) {
        $t = ($ln.ToString()).Trim()
        if ($t -match '\.vmx$' -and (Test-Path -LiteralPath $t) -and $seen.Add($t)) { $runningVmx += $t }
    }
    try {
        foreach ($wp in @(Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe'" -EA SilentlyContinue)) {
            $cl = [string]$wp.CommandLine
            if ($cl -match '"([^"]+\.vmx)"' -or $cl -match '([^\s"]+\.vmx)') {
                if ((Test-Path -LiteralPath $Matches[1]) -and $seen.Add($Matches[1])) { $runningVmx += $Matches[1] }
            }
        }
    } catch {}
}

if ($runningVmx.Count -gt 0) {
    Write-Output "[1/4] Mematikan semua $($runningVmx.Count) VM aktif dulu agar folder PB 0% terkunci..."
    $ok = 0; $fail = 0
    for ($i = 0; $i -lt $runningVmx.Count; $i += 8) {
        $eIdx = [Math]::Min($i + 7, $runningVmx.Count - 1)
        $batch = @($runningVmx[$i..$eIdx])
        $procs = @()
        foreach ($vx in $batch) {
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = $vmrun; $psi.Arguments = "-T ws stop `"$vx`" soft"
            $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
            $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
            $p = [System.Diagnostics.Process]::Start($psi)
            $procs += [PSCustomObject]@{ Proc = $p; OutT = $p.StandardOutput.ReadToEndAsync(); ErrT = $p.StandardError.ReadToEndAsync(); Vmx = $vx }
        }
        foreach ($it in $procs) {
            $ex = $it.Proc.WaitForExit(16000)
            if (-not $ex) { try { $it.Proc.Kill() } catch {} }
            $out = if ($ex) { try { (($it.OutT.GetAwaiter().GetResult()) + " " + ($it.ErrT.GetAwaiter().GetResult())).Trim() } catch { "" } } else { "" }
            $ec = if ($ex) { $it.Proc.ExitCode } else { -99 }
            try { $it.Proc.Dispose() } catch {}
            if (($ec -eq 0 -and $out -notmatch 'Error:') -or $out -match 'not running|is not powered on') { $ok++ }
            else {
                $p2 = Start-Process -FilePath $vmrun -ArgumentList "-T ws stop `"$($it.Vmx)`" hard" -WindowStyle Hidden -PassThru
                if ($p2.WaitForExit(15000) -and $p2.ExitCode -eq 0) { $ok++ }
                elseif (Force-KillAndCleanSingleVmx $it.Vmx) { $ok++ }
                else { $fail++ }
            }
        }
        Write-Output "      [SHUTDOWN] $ok/$($runningVmx.Count) VM mati (gagal=$fail)"
    }
    Start-Sleep -Seconds 4
    # Bersihkan sisa proses vmware-vmx jika masih ada
    foreach ($rem in @(Get-Process -Name "vmware-vmx" -EA SilentlyContinue)) {
        try { Stop-Process -Id $rem.Id -Force -EA SilentlyContinue } catch {}
    }
    Start-Sleep -Seconds 2
} else {
    Write-Output "[1/4] 0 VM menyala -> folder PB sudah 100% bebas lock!"
}

# 2. Jalankan Auto-Updater ZLauncher (TEST_PB_UPDATE_DAN_OPEN_VM.ps1 -UpdatePbOnly -NoPrompt)
Write-Output "[2/4] Menjalankan Auto-Update PB via Z-Launcher..."
$updScript = Join-Path $tmpDir "PB_UPDATER.ps1"
if (-not $PbUpdaterUrl) {
    $PbUpdaterUrl = "https://raw.githubusercontent.com/densus23m-tech/neodygi/main/locked-v404/TEST_PB_UPDATE_DAN_OPEN_VM.ps1"
}
$updOk = $false
try {
    $wc = New-Object System.Net.WebClient
    $wc.DownloadFile($PbUpdaterUrl, $updScript)
    $wc.Dispose()
    & powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $updScript -UpdatePbOnly -NoPrompt -NoMtWaitLoop
    $updRc = $LASTEXITCODE
    Write-Output "      [PB-UPDATE] Selesai (Exit=$updRc)"
    if ($updRc -eq 0) { $updOk = $true }
} catch {
    Write-Output "      [ERROR] Gagal menjalankan PB Updater: $($_.Exception.Message)"
}

# 3. Kirim hash Server.zFileList & Local.zFileList terbaru ke Dashboard!
Write-Output "[3/4] Memverifikasi & melaporkan versi PB terbaru ke Dashboard..."
if ($CheckVerUrl) {
    try {
        $chkScript = Join-Path $tmpDir "CHECK_PB_LOCAL_VERSION.ps1"
        $wc2 = New-Object System.Net.WebClient
        $wc2.DownloadFile($CheckVerUrl, $chkScript)
        $wc2.Dispose()
        $chkArgs = @("-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-File", $chkScript)
        if ($HubHttpUrl) { $chkArgs += @("-HubHttpUrl", $HubHttpUrl) }
        if ($HubSecret)  { $chkArgs += @("-HubSecret", $HubSecret) }
        & powershell.exe @chkArgs
    } catch {
        Write-Output "      [WARN] Gagal kirim laporan versi PB: $($_.Exception.Message)"
    }
}

# 4. Nyalakan kembali seluruh VM bertahap Anti-SSD (pakai TEST_OPEN_VM_V8.ps1 v9.4!)
#    Khusus PC Utility (PC SCRAPE 2 / JASLOG) yang VM-nya tidak dimatikan di Tahap 1 & masih menyala -> SKIP re-open agar tidak ganggu & tidak buka semua VM!
if ($RestartVms -eq 1 -and $updOk -and $isUtilityPc -and (@(Get-Process -Name "vmware-vmx*" -EA SilentlyContinue).Count -gt 0)) {
    Write-Output "[4/4] PC Utility ($cfgPcName) masih memiliki VM aktif yang tidak dimatikan di Tahap 1 -> SKIP Open VM (0% gangguan & anti-bottleneck)!"
} elseif ($RestartVms -eq 1 -and $updOk) {
    Write-Output "[4/4] Update PB sukses -> Menyalakan VM target dengan Open VM v9.4 (Anti-SSD + Guard Khusus PC SCRAPE 2 + SOP Workstation)..."
    try {
        $ovmScript = Join-Path $tmpDir "OPEN_VM_V90.ps1"
        $wc3 = New-Object System.Net.WebClient
        $wc3.DownloadFile($OpenVmUrl, $ovmScript)
        $wc3.Dispose()
        & powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $ovmScript -NoPrompt -TriggerReason "MT_PB"
        Write-Output "      [OPEN-VM v9.3] Selesai (Exit=$LASTEXITCODE)"
        # RULE PATEN GUI WAJIB MUNCUL: verifikasi live GUI pasca Update PB!
        $rpPb = Join-Path $tmpDir "ENFORCE_GUI_LIVE_RULE_PATEN.ps1"
        try {
            $wcRpP = New-Object System.Net.WebClient
            $wcRpP.Headers.Add("User-Agent", "PB-Command-Center/UpdatePbRulePaten")
            try { $wcRpP.DownloadFile("https://raw.githubusercontent.com/densus23m-tech/neodygi/c86c782e24591cf86c3d4dfef42a2339da73d81e/locked-v404/ENFORCE_GUI_LIVE_RULE_PATEN.ps1", $rpPb) } finally { $wcRpP.Dispose() }
            if (Test-Path -LiteralPath $rpPb) {
                & powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $rpPb -Phase PostStart -TimeoutSec 240
            }
        } catch {}
    } catch {
        Write-Output "      [ERROR] Gagal menjalankan Open VM v9.0: $($_.Exception.Message)"
    }
} elseif ($RestartVms -eq 1 -and -not $updOk) {
    Write-Output "[4/4] [STOP AMAN] Update PB belum terkonfirmasi sukses (kemungkinan masih MT) -> VM dibiarkan mati!"
} else {
    Write-Output "[4/4] Mode Update PB Saja -> VM tetap mati sesuai pilihan."
}

try { Remove-Item -LiteralPath $tmpDir -Recurse -Force -EA SilentlyContinue } catch {}
Write-Output "========================================================================"
Write-Output "  [SELESAI UPDATE PB SAFE FLEET v1.0 | UpdateOk=$updOk]"
Write-Output "========================================================================"
if ($updOk) { exit 0 } else { exit 1 }
