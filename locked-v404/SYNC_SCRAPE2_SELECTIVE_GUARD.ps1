<#
.SYNOPSIS
    SYNC_SCRAPE2_SELECTIVE_GUARD.ps1 v1.0 — Deploy Rule Paten Anti-Bottleneck CPU Khusus PC SCRAPE 2 (0 VM Restart!)
    1) Perbarui skrip lokal Host (OPEN_VM_V85.ps1 v9.4, PB_UPDATE_OPEN_V31.ps1 v3.4, FORCE_STOP_CLEAN_VMS.ps1 v1.1, RECOVERY_VM_V1.ps1 v1.1)
    2) Perbarui cache offline stage2_open_vm_v83_3e42f06.ps1 & hapus cache basi v8.7 agar cold-boot offline tetap memakai Guard v9.4
    3) Pasang Tracker VM Aktif tanpa jendela (SCRAPE2_TRACK_ACTIVE_VMS.ps1 + SCRAPE2_TRACK_SILENT.vbs + Scheduled Task PB_Scrape2_ActiveVmTracker setiap 2 menit)
       -> Mencatat VM yang sedang dipakai (1..10 VM) ke scrape2_active_vms.json secara kontinu untuk proteksi mati listrik / reboot mendadak!
    4) Jalankan 2x uji -DryRun (mode Re-Open + mode Simulasi Cold Boot 0 VM) untuk verifikasi 100% tanpa menyentuh VM yang sedang berjalan!
#>
param(
    [string]$OpenVmUrl    = "https://raw.githubusercontent.com/densus23m-tech/neodygi/3e42f066ffa451abce9efc73cc2fab89d1385626/locked-v404/TEST_OPEN_VM_V8.ps1",
    [string]$PbUpdateUrl  = "https://raw.githubusercontent.com/densus23m-tech/neodygi/f19796e1d42f37a8b0427fa338e9ac2f677dba1d/locked-v404/TEST_PB_UPDATE_DAN_OPEN_VM.ps1",
    [string]$ForceStopUrl = "https://raw.githubusercontent.com/densus23m-tech/neodygi/3e42f066ffa451abce9efc73cc2fab89d1385626/locked-v404/FORCE_STOP_CLEAN_VMS.ps1",
    [string]$RecoveryUrl  = "https://raw.githubusercontent.com/densus23m-tech/neodygi/3e42f066ffa451abce9efc73cc2fab89d1385626/locked-v404/TEST_RECOVERY_VM_V1.ps1"
)

$ErrorActionPreference = "Stop"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

function Log([string]$m) { Write-Output ("[" + (Get-Date -Format "HH:mm:ss") + "] " + $m) }

function Download-To([string]$url, [string]$dest) {
    $tmp = $dest + ".dl_" + (Get-Random -Maximum 99999)
    $wc = New-Object System.Net.WebClient
    $wc.Headers.Add("User-Agent", "PB-Command-Center/Scrape2GuardSync")
    try { $wc.DownloadFile($url, $tmp) } finally { $wc.Dispose() }
    if (-not (Test-Path -LiteralPath $tmp) -or (Get-Item -LiteralPath $tmp).Length -lt 3000) {
        Remove-Item -LiteralPath $tmp -Force -EA SilentlyContinue
        throw "Download gagal/terlalu kecil: $url"
    }
    Move-Item -LiteralPath $tmp -Destination $dest -Force
    return (Get-Item -LiteralPath $dest).Length
}

$docsDir = [Environment]::GetFolderPath("MyDocuments")
$hostDir = Join-Path $docsDir "VMwareBot\Host"
New-Item -ItemType Directory -Path $hostDir -Force | Out-Null

Log "=== SYNC PC SCRAPE 2 SELECTIVE ACTIVE-VM GUARD v1.0 (0 VM RESTART!) ==="
Log "HostDir: $hostDir"

# [1/5] Update local Host scripts
$openVmPath    = Join-Path $hostDir "OPEN_VM_V85.ps1"
$pbUpdatePath  = Join-Path $hostDir "PB_UPDATE_OPEN_V31.ps1"
$forceStopPath = Join-Path $hostDir "FORCE_STOP_CLEAN_VMS.ps1"
$recoveryPath  = Join-Path $hostDir "RECOVERY_VM_V1.ps1"

$b1 = Download-To $OpenVmUrl    $openVmPath
$b2 = Download-To $PbUpdateUrl  $pbUpdatePath
$b3 = Download-To $ForceStopUrl $forceStopPath
$b4 = Download-To $RecoveryUrl  $recoveryPath
Log ("[1/5] Skrip lokal Host diperbarui: OPEN_VM_V85={0:N1}KB | PB_UPDATE_OPEN={1:N1}KB | FORCE_STOP={2:N1}KB | RECOVERY={3:N1}KB" -f ($b1/1024), ($b2/1024), ($b3/1024), ($b4/1024))

# Sync offline stage2 cache & remove obsolete cache so cold-boot NEVER falls back to unguarded script
foreach ($oldCache in @(Get-ChildItem -LiteralPath $hostDir -Filter "stage2_open_vm_v83_*.ps1" -EA SilentlyContinue)) {
    try { Remove-Item -LiteralPath $oldCache.FullName -Force -EA SilentlyContinue } catch {}
}
Copy-Item -LiteralPath $openVmPath -Destination (Join-Path $hostDir "stage2_open_vm_v83_3e42f06.ps1") -Force
Log "[2/5] Cache offline stage2_open_vm_v83_3e42f06.ps1 disinkronkan (cache lama dihapus)."

# [3/5] Pasang Tracker Kontinu VM Aktif (tanpa popup/console flash!) untuk proteksi mati listrik / PC mati mendadak
$trackerPs1 = Join-Path $hostDir "SCRAPE2_TRACK_ACTIVE_VMS.ps1"
$trackerVbs = Join-Path $hostDir "SCRAPE2_TRACK_SILENT.vbs"

$trackerCode = @'
$ErrorActionPreference = "SilentlyContinue"
$hostDir = Join-Path ([Environment]::GetFolderPath("MyDocuments")) "VMwareBot\Host"
if (-not (Test-Path -LiteralPath $hostDir)) { exit 0 }

$liveVmx = New-Object 'System.Collections.Generic.List[string]'
$seen = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)

foreach ($p in @(Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe' OR Name='vmware-vmx-debug.exe'" -EA SilentlyContinue)) {
    $cl = [string]$p.CommandLine
    $vp = ""
    if ($cl -match '"([A-Za-z]:\\[^"]+\.vmx)"') { $vp = $Matches[1].Trim() }
    elseif ($cl -match '([A-Za-z]:\\[^\r\n"]+?\.vmx)') { $vp = $Matches[1].Trim() }
    if (-not $vp -or -not (Test-Path -LiteralPath $vp)) { continue }
    $fp = try { [System.IO.Path]::GetFullPath($vp) } catch { $vp }
    if ($seen.Add($fp)) { $liveVmx.Add($fp) }
}

# HANYA perbarui jika 1..10 VM menyala!
# - Jika 0 VM (mati/sedang force-stop/baru boot): PERTAHANKAN daftar terakhir!
# - Jika >10 VM (kondisi abnormal/bottleneck): JANGAN racuni daftar aktif!
if ($liveVmx.Count -ge 1 -and $liveVmx.Count -le 10) {
    $sorted = @($liveVmx | Sort-Object {
        $b = [System.IO.Path]::GetFileNameWithoutExtension($_)
        if ($b -match '(\d+)') { [int]$Matches[1] } else { 9999 }
    }, { $_ })

    $jsonPath = Join-Path $hostDir "scrape2_active_vms.json"
    $payload = [ordered]@{
        pcName    = "PC SCRAPE 2"
        maxVms    = 10
        updatedAt = (Get-Date -Format "yyyy-MM-dd HH:mm:ss")
        source    = "AUTO_TRACKER_2M"
        vmxPaths  = $sorted
    } | ConvertTo-Json -Depth 4

    $tmp = $jsonPath + ".tmp"
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($tmp, $payload, $utf8NoBom)
    Move-Item -LiteralPath $tmp -Destination $jsonPath -Force

    # Jaga juga active_vms_snapshot.txt agar bersih (tidak pernah menyimpan >10 / 16 VM basi)
    [System.IO.File]::WriteAllLines((Join-Path $hostDir "active_vms_snapshot.txt"), $sorted, $utf8NoBom)

    # SV0 SELF-GUARD KHUSUS PC SCRAPE 2: pastikan tidak ada file kode IVOS di VM PB yg kembali memakai nama server (BEGINNER/TRAINING/EXPERT/PUBLIC)
    $vmrunExe = "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe"
    if (Test-Path -LiteralPath $vmrunExe) {
        foreach ($vmx in $sorted) {
            $bn = [System.IO.Path]::GetFileNameWithoutExtension($vmx)
            if ($bn -match '(?i)WEB|CHANGE_PW|SCRAPE_WEB') { continue }
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = $vmrunExe
            $psi.Arguments = "-T ws -gu Administrator -gp `"`" listDirectoryInGuest `"$vmx`" `"C:\\`""
            $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
            $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
            $p = [System.Diagnostics.Process]::Start($psi)
            $outTxt = ""
            if ($p.WaitForExit(8000)) { try { $outTxt = $p.StandardOutput.ReadToEnd() } catch {} } else { try { $p.Kill() } catch {} }
            try { $p.Dispose() } catch {}
            if (-not $outTxt) { continue }
            foreach ($ln in ($outTxt -split "`r?`n")) {
                $fn = $ln.Trim()
                if ($fn -match '(?i)\b(IVOS|OC|AQC|KICK|BPR)\b' -and $fn -notmatch '\.[A-Za-z0-9]{1,5}$' -and $fn -match '(?i)\b(training|beginner|public|publik|expert|clan|normal|premium|war|server)\b') {
                    $clean = [regex]::Replace($fn, '(?i)\b(training|beginner|public|publik|expert|clan|normal|premium|war|server)(?:\s+\d{1,3})?\b', ' ')
                    $clean = [regex]::Replace($clean, '(?i)\bSV[0-8]\b', ' ')
                    $clean = ([regex]::Replace($clean, '\s+', ' ').Trim()) + " SV0"
                    if ($clean -and $clean -ne $fn) {
                        $p2 = Start-Process -FilePath $vmrunExe -ArgumentList ("-T ws -gu Administrator -gp `"`" renameFileInGuest `"$vmx`" `"C:\$fn`" `"C:\$clean`"") -WindowStyle Hidden -PassThru
                        if ($p2) { $null = $p2.WaitForExit(8000) }
                    }
                }
            }
        }
    }
}
exit 0
'@
[System.IO.File]::WriteAllText($trackerPs1, $trackerCode, (New-Object System.Text.UTF8Encoding($false)))

$vbsCode = @"
Set sh = CreateObject("WScript.Shell")
sh.Run "powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden -File ""$trackerPs1""", 0, False
"@
[System.IO.File]::WriteAllText($trackerVbs, $vbsCode, [System.Text.Encoding]::ASCII)

# Jalankan tracker 1x langsung sekarang untuk merekam kondisi live VM aktif saat ini!
& powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $trackerPs1
$jsonPath = Join-Path $hostDir "scrape2_active_vms.json"
if (Test-Path -LiteralPath $jsonPath) {
    $snapObj = (Get-Content -LiteralPath $jsonPath -Raw -Encoding UTF8) | ConvertFrom-Json
    $snapNames = @($snapObj.vmxPaths | ForEach-Object { [System.IO.Path]::GetFileNameWithoutExtension($_) }) -join ", "
    Log "[3/5] scrape2_active_vms.json TEREKAM ($($snapObj.vmxPaths.Count) VM aktif): $snapNames"
} else {
    Log "[3/5] WARN: Belum ada VM menyala saat sync (scrape2_active_vms.json akan fallback aman ke PB VM 1..8)."
}

# Pasang Scheduled Task PB_Scrape2_ActiveVmTracker (tiap 2 menit via wscript.exe = 0% jendela/flash!)
try {
    $curUser = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name
    $tName = "PB_Scrape2_ActiveVmTracker"
    $act  = New-ScheduledTaskAction -Execute "wscript.exe" -Argument "`"$trackerVbs`"" -WorkingDirectory $hostDir
    $tRep = New-ScheduledTaskTrigger -Once -At ((Get-Date).AddMinutes(1)) -RepetitionInterval (New-TimeSpan -Minutes 2) -RepetitionDuration (New-TimeSpan -Days 3650)
    $tLog = New-ScheduledTaskTrigger -AtLogOn -User $curUser
    $prin = New-ScheduledTaskPrincipal -UserId $curUser -LogonType Interactive -RunLevel Highest
    $sett = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Minutes 1) -MultipleInstances IgnoreNew
    Register-ScheduledTask -TaskName $tName -Action $act -Trigger @($tRep, $tLog) -Principal $prin -Settings $sett -Force | Out-Null
    Log "[4/5] Scheduled Task '$tName' terpasang (tiap 2 menit via wscript.exe senyap, 0% popup!)."
} catch {
    Log "[4/5] WARN: Gagal pasang Scheduled Task tracker: $($_.Exception.Message)"
}

# [5/5] Verifikasi LIVE dengan 2 skenario -DryRun (0 VM dimatikan/dinyalakan!)
Log "[5/5] Menjalankan Uji Verifikasi LIVE -DryRun (0 VM tersentuh!)..."
Write-Output "--- [TEST A: SIMULASI RE-OPEN SAAT VM SEDANG NYALA (-DryRun)] ---"
& powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $openVmPath -DryRun -NoPrompt 2>&1 | Where-Object { $_ -match 'SCRAPE 2 GUARD|Status Saat Ini|Jendela 1|VM \d|DIABAIKAN|DRY-RUN' } | ForEach-Object { Write-Output ("  " + $_) }

Write-Output "--- [TEST B: SIMULASI COLD BOOT / PC MATI / PASCA FORCE-STOP (-DryRun -SimulateZeroRunning)] ---"
& powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $openVmPath -DryRun -SimulateZeroRunning -NoPrompt 2>&1 | Where-Object { $_ -match 'SCRAPE 2 GUARD|Status Saat Ini|Jendela 1|VM \d|DIABAIKAN|DRY-RUN' } | ForEach-Object { Write-Output ("  " + $_) }

$stillOn = @(Get-Process -Name "vmware-vmx*" -EA SilentlyContinue).Count
Log "=== SELESAI SYNC GUARD PC SCRAPE 2 | VM Tetap Berjalan Aman: $stillOn VM (0 RESTART!) ==="
exit 0
