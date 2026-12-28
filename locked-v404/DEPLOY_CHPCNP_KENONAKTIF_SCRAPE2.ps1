<#
.SYNOPSIS
    DEPLOY_CHPCNP_KENONAKTIF_SCRAPE2.ps1 v1.0
    - Unduh & verifikasi SHA256 ChP-CNP.mcr terbaru (deteksi ab === dormancy -> tulis KENONAKTIF di kolom D Excel)
    - Backup ChP-CNP.mcr lama ke Host\ChP-CNP.mcr.BAK_PRE_KENONAKTIF
    - Matikan HANYA VM WEB yang sedang menyala (0% sentuh VM in-game VM 1..8!)
    - Ganti C:\Users\Administrator\Documents\ChP-CNP.mcr secara atomik (SHA256 verified)
    - Restart HANYA VM WEB yang tadi menyala (tetap patuh Hard Cap 10 VM)
    - Verifikasi MacroRecorder, Excel, VMQueueAgent berjalan & audit kolom D id_PB.xlsx secara read-only!
#>
param(
    [string]$McrUrl = "https://raw.githubusercontent.com/densus23m-tech/neodygi/cb72a85ad3615106bc2a2b0f363bc30da2a5cc97/locked-v404/ChP-CNP.mcr",
    [string]$ExpectedSha256 = "035739ea406bf48eea931b6f2ef270dbe5cf155179340c21dec231c80154893f",
    [int]$ExpectedSize = 91778,
    [int]$PostBootObserveSec = 55
)

$ErrorActionPreference = "Continue"
try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch {}
Add-Type -AssemblyName System.IO.Compression.FileSystem

$utf8NoBom = New-Object System.Text.UTF8Encoding($false)

function Log([string]$m) { [Console]::WriteLine("[" + (Get-Date -Format "HH:mm:ss") + "] " + $m) }

function Get-Sha256Lower([string]$path) {
    return (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLowerInvariant()
}

function Resolve-Vmrun {
    foreach ($c in @(
        "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe",
        "C:\Program Files\VMware\VMware Workstation\vmrun.exe"
    )) { if (Test-Path -LiteralPath $c) { return $c } }
    return ""
}

function Resolve-VmwareExe {
    foreach ($c in @(
        "C:\Program Files (x86)\VMware\VMware Workstation\vmware.exe",
        "C:\Program Files\VMware\VMware Workstation\vmware.exe"
    )) { if (Test-Path -LiteralPath $c) { return $c } }
    return ""
}

function Invoke-Vmrun([string]$vmrun, [string]$argStr, [int]$timeoutMs = 20000) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $vmrun
    $psi.Arguments = $argStr
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $p = [System.Diagnostics.Process]::Start($psi)
    $tO = $p.StandardOutput.ReadToEndAsync()
    $tE = $p.StandardError.ReadToEndAsync()
    if (-not $p.WaitForExit($timeoutMs)) {
        try { $p.Kill() } catch {}
        try { $p.Dispose() } catch {}
        return [PSCustomObject]@{ Ok = $false; Code = -99; Out = "[TIMEOUT]" }
    }
    $txt = (($tO.GetAwaiter().GetResult()) + "`n" + ($tE.GetAwaiter().GetResult())).Trim()
    $ec = $p.ExitCode
    try { $p.Dispose() } catch {}
    return [PSCustomObject]@{ Ok = ($ec -eq 0 -and $txt -notmatch 'Error:'); Code = $ec; Out = $txt }
}

function Test-VmxIsAlive([string]$VmxPath) {
    try {
        foreach ($p in @(Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe' OR Name='vmware-vmx-debug.exe'" -EA SilentlyContinue)) {
            if ([string]$p.CommandLine -and ([string]$p.CommandLine).IndexOf($VmxPath, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) {
                return $true
            }
        }
    } catch {}
    return $false
}

function Force-KillSingleVmx([string]$VmxPath) {
    try {
        foreach ($p in @(Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe' OR Name='vmware-vmx-debug.exe'" -EA SilentlyContinue)) {
            if ([string]$p.CommandLine -and ([string]$p.CommandLine).IndexOf($VmxPath, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) {
                try { Stop-Process -Id ([int]$p.ProcessId) -Force -EA SilentlyContinue } catch {}
                try { & taskkill.exe /F /PID ([int]$p.ProcessId) 2>&1 | Out-Null } catch {}
            }
        }
        Start-Sleep -Milliseconds 1200
        $vDir = Split-Path -Parent $VmxPath
        if ($vDir -and (Test-Path -LiteralPath $vDir)) {
            foreach ($f in @(Get-ChildItem -LiteralPath $vDir -Force -EA SilentlyContinue | Where-Object { $_.Name -match '(?i)\.(lck|vmss|vmx~)$' })) {
                try { Remove-Item -LiteralPath $f.FullName -Recurse -Force -EA SilentlyContinue } catch {}
            }
        }
    } catch {}
}

function Replace-FileSafe([string]$SourcePath, [string]$TargetPath, [int]$MaxRetries = 15) {
    $bytes = [System.IO.File]::ReadAllBytes($SourcePath)
    for ($try = 1; $try -le $MaxRetries; $try++) {
        try {
            $fs = New-Object System.IO.FileStream($TargetPath, [System.IO.FileMode]::OpenOrCreate, [System.IO.FileAccess]::Write, [System.IO.FileShare]::ReadWrite)
            try { $fs.SetLength(0); $fs.Write($bytes, 0, $bytes.Length); $fs.Flush($true) } finally { $fs.Close() }
            return $true
        } catch {}
        $aside = $TargetPath + ".old_" + (Get-Date -Format "HHmmssfff")
        try {
            if (Test-Path -LiteralPath $TargetPath) { [System.IO.File]::Move($TargetPath, $aside) }
            [System.IO.File]::WriteAllBytes($TargetPath, $bytes)
            try { if (Test-Path -LiteralPath $aside) { [System.IO.File]::Delete($aside) } } catch {}
            return $true
        } catch {
            try { if ((Test-Path -LiteralPath $aside) -and (-not (Test-Path -LiteralPath $TargetPath))) { [System.IO.File]::Move($aside, $TargetPath) } } catch {}
        }
        Start-Sleep -Milliseconds 700
    }
    return $false
}

function Get-VmxNum([string]$vp) {
    $bn = [System.IO.Path]::GetFileNameWithoutExtension($vp)
    if ($bn -match '(\d+)') { return [int]$Matches[1] }
    return 999
}

function Read-IdPbColDSummary([string]$xlsxPath) {
    if (-not (Test-Path -LiteralPath $xlsxPath)) { return "MISSING" }
    try {
        $zip = [System.IO.Compression.ZipFile]::OpenRead($xlsxPath)
        try {
            $ss = @()
            $ssEntry = $zip.GetEntry("xl/sharedStrings.xml")
            if ($ssEntry) {
                $sr = New-Object System.IO.StreamReader($ssEntry.Open(), [System.Text.Encoding]::UTF8)
                [xml]$ssXml = $sr.ReadToEnd()
                $sr.Dispose()
                foreach ($si in $ssXml.sst.si) {
                    if ($si.t) {
                        if ($si.t -is [string]) { $ss += $si.t }
                        else { $ss += $si.t.'#text' }
                    } elseif ($si.r) {
                        $ss += (($si.r | ForEach-Object { if ($_.t -is [string]) { $_.t } else { $_.t.'#text' } }) -join '')
                    } else { $ss += "" }
                }
            }
            $shEntry = $zip.GetEntry("xl/worksheets/sheet1.xml")
            if (-not $shEntry) { return "NO_SHEET1" }
            $sr2 = New-Object System.IO.StreamReader($shEntry.Open(), [System.Text.Encoding]::UTF8)
            [xml]$shXml = $sr2.ReadToEnd()
            $sr2.Dispose()

            $total = 0; $arta = 0; $kenon = 0; $other = 0
            $samples = New-Object 'System.Collections.Generic.List[string]'
            foreach ($row in $shXml.worksheet.sheetData.row) {
                $idVal = ""; $dVal = ""
                foreach ($c in $row.c) {
                    $ref = [string]$c.r
                    $val = ""
                    if ($c.t -eq "s" -and $c.v -ne $null) {
                        $idx = [int]$c.v
                        if ($idx -ge 0 -and $idx -lt $ss.Count) { $val = [string]$ss[$idx] }
                    } elseif ($c.t -eq "inlineStr" -and $c.is -and $c.is.t) {
                        $val = [string]$c.is.t
                    } elseif ($c.v -ne $null) {
                        $val = [string]$c.v
                    }
                    if ($ref -match '^A\d+$') { $idVal = $val.Trim() }
                    elseif ($ref -match '^D\d+$') { $dVal = $val.Trim() }
                }
                if (-not $idVal) { continue }
                $total++
                if ($dVal -ieq "arta") { $arta++ }
                elseif ($dVal -ieq "KENONAKTIF") {
                    $kenon++
                    if ($samples.Count -lt 4) { $samples.Add("${idVal}=KENONAKTIF") }
                } else {
                    $other++
                    if ($samples.Count -lt 4) { $samples.Add("${idVal}=${dVal}") }
                }
            }
            return "total=$total | KENONAKTIF=$kenon | otherDone=$other | artaLeft=$arta | samples=[$($samples -join ', ')]"
        } finally { $zip.Dispose() }
    } catch {
        return "READ_ERR: $($_.Exception.Message)"
    }
}

Log "=== DEPLOY_CHPCNP_KENONAKTIF_SCRAPE2 v1.0 START ==="

$docsDir  = [Environment]::GetFolderPath("MyDocuments")
$botRoot  = Join-Path $docsDir "VMwareBot"
$hostDir  = Join-Path $botRoot "Host"
$chpMacro = Join-Path $docsDir "ChP-CNP.mcr"
$chpBak   = Join-Path $hostDir "ChP-CNP.mcr.BAK_PRE_KENONAKTIF"
$tmpMcr   = Join-Path $hostDir "ChP-CNP.mcr.new_tmp"
$diagDir  = Join-Path $hostDir "diag_vmweb"
New-Item -ItemType Directory -Path $diagDir -Force | Out-Null

$vmrun = Resolve-Vmrun
$vmwareExe = Resolve-VmwareExe
if (-not $vmrun) { Log "[FATAL] vmrun.exe tidak ditemukan!"; exit 1 }

# [1/6] Download & verifikasi ketat ChP-CNP.mcr baru sebelum menyentuh VM apa pun!
Log "[1/6] Mengunduh & memverifikasi ChP-CNP.mcr terbaru..."
try {
    $wc = New-Object System.Net.WebClient
    $wc.Headers.Add("User-Agent", "PB-Command-Center/4.1.28")
    try { $rawText = $wc.DownloadString($McrUrl) } finally { $wc.Dispose() }
    # Normalisasi CRLF agar 100% cocok dengan Jitbit Macro Recorder & SHA256 terverifikasi
    $normText = ($rawText -replace "`r`n", "`n") -replace "`n", "`r`n"
    [System.IO.File]::WriteAllText($tmpMcr, $normText, $utf8NoBom)
    $actSize = (Get-Item -LiteralPath $tmpMcr).Length
    $actSha  = Get-Sha256Lower $tmpMcr
    if ($actSha -ne $ExpectedSha256.Trim().ToLowerInvariant() -or $actSize -ne $ExpectedSize) {
        Remove-Item -LiteralPath $tmpMcr -Force -EA SilentlyContinue
        Log "[FATAL] Verifikasi SHA256/size ChP-CNP.mcr GAGAL! Expected=($ExpectedSize B, $ExpectedSha256) Actual=($actSize B, $actSha)"
        exit 1
    }
    Log "      [OK] ChP-CNP.mcr baru valid! Size=$actSize B | SHA256=$($actSha.Substring(0,16))..."
} catch {
    Log "[FATAL] Gagal unduh ChP-CNP.mcr: $($_.Exception.Message)"
    exit 1
}

# Backup ChP-CNP.mcr lama
if (Test-Path -LiteralPath $chpMacro) {
    $curSha = Get-Sha256Lower $chpMacro
    if (-not (Test-Path -LiteralPath $chpBak) -or $curSha -eq "50d84da2f4bad7f8e901476081203ced3edfc9d3be88dd013f7f7afb12851143") {
        Copy-Item -LiteralPath $chpMacro -Destination $chpBak -Force
        Log "      [BACKUP] ChP-CNP.mcr lama diamankan ke $chpBak (SHA=$($curSha.Substring(0,16))...)"
    }
}

# [2/6] Identifikasi HANYA VM WEB yang sedang menyala (0% sentuh VM in-game!)
Log "[2/6] Memindai VM aktif di PC SCRAPE 2..."
$vmWebRunning = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
$vmIngameBefore = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
foreach ($pr in @(Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe' OR Name='vmware-vmx-debug.exe'" -EA SilentlyContinue)) {
    if ([string]$pr.CommandLine -match '([A-Za-z]:\\[^"]*?\.vmx)(?="|\s|$)') {
        $vp = $Matches[1].Trim()
        if ((Test-Path -LiteralPath $vp) -and ([System.IO.Path]::GetExtension($vp) -ieq ".vmx")) {
            $bn = [System.IO.Path]::GetFileNameWithoutExtension($vp)
            if ($bn -match '(?i)^VM[\s_-]*WEB[\s_-]*\d+$') { [void]$vmWebRunning.Add($vp) }
            else { [void]$vmIngameBefore.Add($vp) }
        }
    }
}
$targetWebVms = @($vmWebRunning | Sort-Object { Get-VmxNum $_ }, { $_ })
Log ("      VM WEB aktif (akan direstart): {0} VM ({1})" -f $targetWebVms.Count, (($targetWebVms | ForEach-Object { [System.IO.Path]::GetFileNameWithoutExtension($_) }) -join ", "))
Log ("      VM Ingame aktif (TIDAK disentuh): {0} VM ({1})" -f $vmIngameBefore.Count, (($vmIngameBefore | ForEach-Object { [System.IO.Path]::GetFileNameWithoutExtension($_) }) -join ", "))

# [3/6] Bersihkan MacroRecorder/Chrome/Excel/Ssc flags di dalam tiap VM WEB lalu matikan VM WEB dengan rapi
Log "[3/6] Menyiapkan & mematikan $($targetWebVms.Count) VM WEB dengan bersih..."
$guestPrep = @'
$ErrorActionPreference = 'SilentlyContinue'
taskkill /im MacroRecorder.exe /f 2>&1 | Out-Null
taskkill /im MacroRecorder64.exe /f 2>&1 | Out-Null
taskkill /im chrome.exe /f 2>&1 | Out-Null
try {
    $xl = [Runtime.InteropServices.Marshal]::GetActiveObject('Excel.Application')
    if ($xl) {
        $xl.DisplayAlerts = $false
        foreach ($wb in @($xl.Workbooks)) { try { $wb.Save() } catch {}; try { $wb.Close($false) } catch {} }
        try { $xl.Quit() } catch {}
    }
} catch {}
Start-Sleep -Milliseconds 600
taskkill /im EXCEL.EXE /f 2>&1 | Out-Null
foreach ($ver in @('12.0','14.0','15.0','16.0')) {
    Remove-Item -Path "HKCU:\Software\Microsoft\Office\$ver\Excel\Resiliency" -Recurse -Force -EA SilentlyContinue
}
if (Test-Path 'C:\Ssc') {
    Get-ChildItem 'C:\Ssc' -File | Where-Object { $_.Name -notin @('X','StopPB.bat') } | Remove-Item -Force -EA SilentlyContinue
}
'@
$guestPrepEnc = [Convert]::ToBase64String([System.Text.Encoding]::Unicode.GetBytes($guestPrep))

foreach ($vp in $targetWebVms) {
    $nm = [System.IO.Path]::GetFileNameWithoutExtension($vp)
    $safeNm = ($nm -replace '[^A-Za-z0-9_-]', '_')
    Log "      Prep guest $nm (tutup Macro/Chrome/Excel rapi + bersihkan Ssc & Resiliency)..."
    [void](Invoke-Vmrun $vmrun ('-T ws -gu Administrator -gp "" runProgramInGuest "' + $vp + '" -noWait "C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -WindowStyle Hidden -EncodedCommand ' + $guestPrepEnc) 10000)
}
Start-Sleep -Seconds 4

foreach ($vp in $targetWebVms) {
    $nm = [System.IO.Path]::GetFileNameWithoutExtension($vp)
    $safeNm = ($nm -replace '[^A-Za-z0-9_-]', '_')
    $dstBefore = Join-Path $diagDir "${safeNm}_id_PB_before.xlsx"
    Remove-Item -LiteralPath $dstBefore -Force -EA SilentlyContinue
    $rB = Invoke-Vmrun $vmrun ('-T ws -gu Administrator -gp "" copyFileFromGuestToHost "' + $vp + '" "C:\ID\id_PB.xlsx" "' + $dstBefore + '"') 10000
    if ($rB.Ok -and (Test-Path -LiteralPath $dstBefore)) {
        Log ("      BEFORE {0,-10} | {1}" -f $nm, (Read-IdPbColDSummary $dstBefore))
    }
}

foreach ($vp in $targetWebVms) {
    $nm = [System.IO.Path]::GetFileNameWithoutExtension($vp)
    if (-not (Test-VmxIsAlive $vp)) { Log "      $nm sudah mati."; continue }
    $rSoft = Invoke-Vmrun $vmrun "-T ws stop `"$vp`" soft" 16000
    if (-not $rSoft.Ok -and (Test-VmxIsAlive $vp)) {
        Log "      $nm soft stop timeout/gagal -> hard stop"
        $rHard = Invoke-Vmrun $vmrun "-T ws stop `"$vp`" hard" 14000
        if (-not $rHard.Ok -and (Test-VmxIsAlive $vp)) {
            Force-KillSingleVmx $vp
            Log "      [FORCE-KILL] $nm dimatikan paksa & bersihkan .lck"
        }
    } else {
        Log "      $nm dimatikan bersih (soft)."
    }
}
Start-Sleep -Seconds 3
foreach ($vp in $targetWebVms) {
    if (Test-VmxIsAlive $vp) {
        Force-KillSingleVmx $vp
        Log "      [CLEANUP] Force-kill sisa $([System.IO.Path]::GetFileNameWithoutExtension($vp))"
    }
}
$aliveWebNow = @($targetWebVms | Where-Object { Test-VmxIsAlive $_ }).Count
Log "      VM WEB masih hidup setelah stop: $aliveWebNow/$($targetWebVms.Count)"

# [4/6] Ganti C:\Users\Administrator\Documents\ChP-CNP.mcr secara atomik & verifikasi SHA256!
Log "[4/6] Mengganti C:\Users\Administrator\Documents\ChP-CNP.mcr..."
if (-not (Replace-FileSafe $tmpMcr $chpMacro 15)) {
    Log "[FATAL] Gagal mengganti $chpMacro!"
    exit 2
}
Remove-Item -LiteralPath $tmpMcr -Force -EA SilentlyContinue
$deployedSha  = Get-Sha256Lower $chpMacro
$deployedSize = (Get-Item -LiteralPath $chpMacro).Length
$revLine = (Get-Content -LiteralPath $chpMacro -TotalCount 1 -EA SilentlyContinue)
Log "      [DEPLOY OK!] $chpMacro | Size=$deployedSize B | SHA256=$($deployedSha.Substring(0,16))... | L1='$revLine'"
if ($deployedSha -ne $ExpectedSha256.Trim().ToLowerInvariant()) {
    Log "[FATAL] SHA256 sesudah deploy tidak cocok!"
    exit 2
}

# [5/6] Nyalakan ulang HANYA VM WEB yang tadi menyala (staggered 3.5 detik, 0% sentuh VM ingame!)
Log "[5/6] Menyalakan kembali $($targetWebVms.Count) VM WEB secara bertahap..."
for ($i = 0; $i -lt $targetWebVms.Count; $i++) {
    $vp = $targetWebVms[$i]
    $nm = [System.IO.Path]::GetFileNameWithoutExtension($vp)
    $rStart = Invoke-Vmrun $vmrun "-T ws start `"$vp`" gui" 28000
    if (-not $rStart.Ok -and -not (Test-VmxIsAlive $vp)) {
        Log "      [FALLBACK] $nm vmrun start gagal ($($rStart.Out -replace '`r?`n',' ')) -> vmware.exe -x"
        if ($vmwareExe) {
            Start-Process -FilePath $vmwareExe -ArgumentList "-x `"$vp`"" -WindowStyle Normal
            Start-Sleep -Seconds 3
        }
    }
    Log ("      Start [{0}/{1}] {2} => alive={3}" -f ($i + 1), $targetWebVms.Count, $nm, (Test-VmxIsAlive $vp))
    Start-Sleep -Milliseconds 3500
}

# [6/6] Tunggu boot & amati eksekusi script baru + audit id_PB.xlsx kolom D!
Log "[6/6] Menunggu boot & eksekusi ChP-CNP.mcr baru (${PostBootObserveSec}s)..."
Start-Sleep -Seconds $PostBootObserveSec

$okBoot = 0
foreach ($vp in $targetWebVms) {
    $nm = [System.IO.Path]::GetFileNameWithoutExtension($vp)
    $safeNm = ($nm -replace '[^A-Za-z0-9_-]', '_')
    $alive = Test-VmxIsAlive $vp
    $pr = Invoke-Vmrun $vmrun ('-T ws -gu Administrator -gp "" listProcessesInGuest "' + $vp + '"') 12000
    $hasAgent = ($pr.Ok -and ($pr.Out -match 'VMQueueAgent'))
    $hasMacro = ($pr.Ok -and ($pr.Out -match 'MacroRecorder'))
    $hasExcel = ($pr.Ok -and ($pr.Out -match '(?i)EXCEL\.EXE'))
    $hasChrome = ($pr.Ok -and ($pr.Out -match '(?i)chrome\.exe'))

    # Fallback: jika Windows sudah boot (Agent hidup) tapi MacroRecorder belum jalan, luncurkan Z:\Documents\ChP-CNP.mcr!
    if ($pr.Ok -and $hasAgent -and -not $hasMacro) {
        Log "      [AUTO-LAUNCH] $nm Agent hidup tapi MacroRecorder belum jalan -> meluncurkan Z:\Documents\ChP-CNP.mcr"
        [void](Invoke-Vmrun $vmrun ('-T ws -gu Administrator -gp "" runProgramInGuest "' + $vp + '" -noWait -interactive "C:\Windows\System32\cmd.exe" /c start "" "Z:\Documents\ChP-CNP.mcr"') 10000)
        Start-Sleep -Seconds 3
        $pr2 = Invoke-Vmrun $vmrun ('-T ws -gu Administrator -gp "" listProcessesInGuest "' + $vp + '"') 10000
        $hasMacro = ($pr2.Ok -and ($pr2.Out -match 'MacroRecorder'))
    }

    $xlSummary = "N/A"
    if ($pr.Ok) {
        $dstXl = Join-Path $diagDir "${safeNm}_id_PB_after.xlsx"
        Remove-Item -LiteralPath $dstXl -Force -EA SilentlyContinue
        $rXl = Invoke-Vmrun $vmrun ('-T ws -gu Administrator -gp "" copyFileFromGuestToHost "' + $vp + '" "C:\ID\id_PB.xlsx" "' + $dstXl + '"') 10000
        if ($rXl.Ok -and (Test-Path -LiteralPath $dstXl)) {
            $xlSummary = Read-IdPbColDSummary $dstXl
        }
    }

    if ($alive -and $hasAgent -and $hasMacro) { $okBoot++ }
    Log ("  AUDIT {0,-10} | alive={1,-5} | Agent={2,-5} | Macro={3,-5} | Excel={4,-5} | Chrome={5,-5} | {6}" -f $nm, $alive, $hasAgent, $hasMacro, $hasExcel, $hasChrome, $xlSummary)
}

$ingameAliveAfter = @($vmIngameBefore | Where-Object { Test-VmxIsAlive $_ }).Count
$totalVmNow = @(Get-Process -Name "vmware-vmx" -EA SilentlyContinue).Count
Log "--------------------------------------------------------------------"
Log ("RINGKASAN: VM_WEB_RESTARTED={0}/{1} | VM_INGAME_UTUH={2}/{3} | TOTAL_VM_AKTIF={4}/10 | CHP_SHA_OK={5}" -f $okBoot, $targetWebVms.Count, $ingameAliveAfter, $vmIngameBefore.Count, $totalVmNow, ($deployedSha -eq $ExpectedSha256.Trim().ToLowerInvariant()))
Log "=== DEPLOY_CHPCNP_KENONAKTIF_SCRAPE2 END ==="
exit 0
