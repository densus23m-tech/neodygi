<#
.SYNOPSIS
    DIAG_SCRAPE2_VMWEB_STUCK.ps1 — Read-only diagnostic untuk PC SCRAPE 2 & VM WEB yang stuck pada akun kenonaktif
#>
$ErrorActionPreference = "Continue"
Add-Type -AssemblyName System.Drawing

function Log([string]$m) { [Console]::WriteLine("[" + (Get-Date -Format "HH:mm:ss") + "] " + $m) }

function Resolve-Vmrun {
    foreach ($c in @(
        "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe",
        "C:\Program Files\VMware\VMware Workstation\vmrun.exe"
    )) { if (Test-Path -LiteralPath $c) { return $c } }
    return ""
}

function Invoke-Vmrun([string]$vmrun, [string]$argStr, [int]$timeoutMs = 15000) {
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
        return [PSCustomObject]@{ Ok = $false; Out = "[TIMEOUT]" }
    }
    $txt = (($tO.GetAwaiter().GetResult()) + "`n" + ($tE.GetAwaiter().GetResult())).Trim()
    $ok = ($p.ExitCode -eq 0 -and $txt -notmatch 'Error:')
    try { $p.Dispose() } catch {}
    return [PSCustomObject]@{ Ok = $ok; Out = $txt }
}

function Emit-B64([string]$tag, [byte[]]$bytes) {
    $b64 = [Convert]::ToBase64String($bytes)
    Log "B64_BEGIN:${tag}:$($bytes.Length):$($b64.Length)"
    $chunk = 1600
    for ($i = 0; $i -lt $b64.Length; $i += $chunk) {
        $len = [Math]::Min($chunk, $b64.Length - $i)
        [Console]::WriteLine("B64_DATA:${tag}:" + $b64.Substring($i, $len))
    }
    Log "B64_END:${tag}"
}

Log "=== DIAG_SCRAPE2_VMWEB_STUCK v1.0 START ==="
$docsDir = [Environment]::GetFolderPath("MyDocuments")
$botRoot = Join-Path $docsDir "VMwareBot"
$hostDir = Join-Path $botRoot "Host"
$diagDir = Join-Path $hostDir "diag_vmweb"
New-Item -ItemType Directory -Path $diagDir -Force | Out-Null

$chpPath = Join-Path $docsDir "ChP-CNP.mcr"
if (Test-Path -LiteralPath $chpPath) {
    $fi = Get-Item -LiteralPath $chpPath
    $sha = (Get-FileHash -LiteralPath $chpPath -Algorithm SHA256).Hash.ToLowerInvariant()
    Log "HOST ChP-CNP.mcr: size=$($fi.Length) B | mtime=$($fi.LastWriteTime.ToString('yyyy-MM-dd HH:mm:ss')) | sha256=$sha"
} else {
    Log "HOST ChP-CNP.mcr: MISSING"
}

$chpVault = Join-Path $hostDir "ChP-CNP.mcr.ORIGINAL_SAFE"
if (Test-Path -LiteralPath $chpVault) {
    $fi2 = Get-Item -LiteralPath $chpVault
    $sha2 = (Get-FileHash -LiteralPath $chpVault -Algorithm SHA256).Hash.ToLowerInvariant()
    Log "VAULT ChP-CNP.mcr.ORIGINAL_SAFE: size=$($fi2.Length) B | sha256=$sha2"
}

# Cek running VMs
$vmrun = Resolve-Vmrun
Log "vmrun=$vmrun"
$running = @()
foreach ($pr in @(Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe' OR Name='vmware-vmx-debug.exe'" -EA SilentlyContinue)) {
    if ([string]$pr.CommandLine -match '([A-Za-z]:\\[^"]*?\.vmx)(?="|\s|$)') {
        $vp = $Matches[1].Trim()
        if (Test-Path -LiteralPath $vp) { $running += $vp }
    }
}
$running = @($running | Select-Object -Unique | Sort-Object)
Log "Running VMs ($($running.Count)):"
foreach ($vp in $running) {
    Log "  RUN: $([System.IO.Path]::GetFileNameWithoutExtension($vp)) | $vp"
}

# Cek queue scrape_cmds & bridge.log tail
foreach ($sub in @("queue\scrape_cmds", "queue\scrape_results")) {
    $d = Join-Path $botRoot $sub
    if (Test-Path -LiteralPath $d) {
        $files = @(Get-ChildItem -LiteralPath $d -File -EA SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 10)
        Log "DIR ${sub} ($($files.Count) shown): $(($files | ForEach-Object { "$($_.Name)($($_.Length)B@$($_.LastWriteTime.ToString('HH:mm:ss')))" }) -join ', ')"
    }
}

$bridgeLog = Join-Path $hostDir "bridge.log"
if (Test-Path -LiteralPath $bridgeLog) {
    Log "--- bridge.log tail 25 ---"
    Get-Content -LiteralPath $bridgeLog -Tail 25 -EA SilentlyContinue | ForEach-Object { [Console]::WriteLine("  BL: $_") }
}

# Probe setiap VM WEB yang sedang menyala
$vmWebs = @($running | Where-Object { ([System.IO.Path]::GetFileNameWithoutExtension($_)) -match '(?i)WEB' })
Log "Running VM_WEB count = $($vmWebs.Count)"

$gotStopBat = $false
$capturedDormancy = $false

foreach ($vp in $vmWebs) {
    $nm = [System.IO.Path]::GetFileNameWithoutExtension($vp)
    $safeNm = ($nm -replace '[^A-Za-z0-9_-]', '_')
    Log "=== PROBE $nm ==="

    $pRes = Invoke-Vmrun $vmrun ('-T ws -gu Administrator -gp "" listProcessesInGuest "' + $vp + '"') 12000
    if ($pRes.Ok) {
        $keyProcs = @($pRes.Out -split "`r?`n" | Where-Object { $_ -match '(?i)MacroRecorder|chrome|excel|VMQueueAgent|cmd\.exe' })
        Log "  Procs ($($keyProcs.Count)): $($keyProcs -join ' | ')"
    } else {
        Log "  listProcessesInGuest FAIL: $($pRes.Out)"
    }

    $sscRes = Invoke-Vmrun $vmrun ('-T ws -gu Administrator -gp "" listDirectoryInGuest "' + $vp + '" "C:\Ssc"') 10000
    if ($sscRes.Ok) {
        Log "  C:\Ssc: $(($sscRes.Out -split '`r?`n' | Where-Object { $_ -and $_ -notmatch '^Directory list:' }) -join ', ')"
    }

    $deskRes = Invoke-Vmrun $vmrun ('-T ws -gu Administrator -gp "" listDirectoryInGuest "' + $vp + '" "C:\Users\Administrator\Desktop"') 10000
    if ($deskRes.Ok) {
        Log "  Desktop: $(($deskRes.Out -split '`r?`n' | Where-Object { $_ -and $_ -notmatch '^Directory list:' }) -join ', ')"
    }

    # Copy StopPB.bat + active_scrape_job.ini + desktop .lnk info via copyFileFromGuest
    if (-not $gotStopBat) {
        $dstStop = Join-Path $diagDir "StopPB.bat"
        $rCopy = Invoke-Vmrun $vmrun ('-T ws -gu Administrator -gp "" copyFileFromGuestToHost "' + $vp + '" "C:\Ssc\StopPB.bat" "' + $dstStop + '"') 10000
        if ($rCopy.Ok -and (Test-Path -LiteralPath $dstStop)) {
            $gotStopBat = $true
            Log "  [C:\Ssc\StopPB.bat]:"
            Get-Content -LiteralPath $dstStop -EA SilentlyContinue | ForEach-Object { [Console]::WriteLine("    STOPBAT: $_") }
        }
    }

    $dstJob = Join-Path $diagDir "${safeNm}_active_job.ini"
    Remove-Item -LiteralPath $dstJob -Force -EA SilentlyContinue
    $rJob = Invoke-Vmrun $vmrun ('-T ws -gu Administrator -gp "" copyFileFromGuestToHost "' + $vp + '" "C:\VMQueueAgent\active_scrape_job.ini" "' + $dstJob + '"') 8000
    if ($rJob.Ok -and (Test-Path -LiteralPath $dstJob)) {
        Log "  [active_scrape_job.ini]: $([System.IO.File]::ReadAllText($dstJob) -replace '`r?`n',' | ')"
    }

    # Cek file kode di root C:\
    $cRootRes = Invoke-Vmrun $vmrun ('-T ws -gu Administrator -gp "" listDirectoryInGuest "' + $vp + '" "C:\"') 10000
    if ($cRootRes.Ok) {
        $cItems = @($cRootRes.Out -split "`r?`n" | Where-Object { $_ -and $_ -notmatch '^Directory list:' -and $_ -notmatch '^(Windows|Program|Users|PerfLogs|Recovery|\$Recycle|System Volume|hiberfil|pagefile|swapfile|boot|MSOCache|Config\.Msi|Documents and Settings|Intel|AMD|NVIDIA|Ssc|ID|VMQueueAgent|Zepetto)' })
        Log "  C:\ code candidates: $($cItems -join ', ')"
    }

    # Cek target shortcut ChP-CNP di Desktop + window title Chrome via guest PowerShell (read-only)
    $guestOut = "C:\VMQueueAgent\_diag_ro.txt"
    $psGuest = "Get-Process chrome,EXCEL,MacroRecorder,MacroRecorder64 -EA SilentlyContinue | Where-Object { `$_.MainWindowTitle } | ForEach-Object { `"WIN:`$(`$_.ProcessName)|`$(`$_.Id)|`$(`$_.MainWindowTitle)`" } | Out-File -Encoding utf8 '$guestOut'; `$ws = New-Object -ComObject WScript.Shell; Get-ChildItem 'C:\Users\Administrator\Desktop' -Filter '*.lnk' -EA SilentlyContinue | ForEach-Object { `$s = `$ws.CreateShortcut(`$_.FullName); `"LNK:`$(`$_.Name) => `$(`$s.TargetPath) `$(`$s.Arguments)`" } | Out-File -Append -Encoding utf8 '$guestOut'"
    $encCmd = [Convert]::ToBase64String([System.Text.Encoding]::Unicode.GetBytes($psGuest))
    $rRun = Invoke-Vmrun $vmrun ('-T ws -gu Administrator -gp "" runProgramInGuest "' + $vp + '" -noWait "C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -WindowStyle Hidden -EncodedCommand ' + $encCmd) 10000
    Start-Sleep -Milliseconds 1800
    $dstInfo = Join-Path $diagDir "${safeNm}_info.txt"
    Remove-Item -LiteralPath $dstInfo -Force -EA SilentlyContinue
    $rInfo = Invoke-Vmrun $vmrun ('-T ws -gu Administrator -gp "" copyFileFromGuestToHost "' + $vp + '" "' + $guestOut + '" "' + $dstInfo + '"') 10000
    if ($rInfo.Ok -and (Test-Path -LiteralPath $dstInfo)) {
        Get-Content -LiteralPath $dstInfo -EA SilentlyContinue | ForEach-Object { Log "  GUEST: $_" }
    }

    # Capture native lossless PNG screen!
    $pngPath = Join-Path $diagDir "${safeNm}_screen.png"
    Remove-Item -LiteralPath $pngPath -Force -EA SilentlyContinue
    $rCap = Invoke-Vmrun $vmrun ('-T ws -gu Administrator -gp "" captureScreen "' + $vp + '" "' + $pngPath + '"') 15000
    if ($rCap.Ok -and (Test-Path -LiteralPath $pngPath)) {
        $bmp = [System.Drawing.Bitmap]::new($pngPath)
        try {
            $w = $bmp.Width; $h = $bmp.Height
            # Sample a few pixels to detect dark-blue dormancy screen
            $blueHits = 0
            foreach ($pt in @(@(100,250), @(100,500), @(400,150), @(700,450), @(1000,300))) {
                if ($pt[0] -lt $w -and $pt[1] -lt $h) {
                    $px = $bmp.GetPixel($pt[0], $pt[1])
                    if ($px.B -gt ($px.R + 20) -and $px.B -gt 40) { $blueHits++ }
                }
            }
            Log "  SCREEN: ${w}x${h} (size=$((Get-Item -LiteralPath $pngPath).Length) B) | blueScore=$blueHits/5 | saved=$pngPath"

            # Emit small JPEG thumbnail only for blueScore >= 2 or first 2 VMs to keep log compact
            if ($blueHits -ge 2 -or $nm -match '1$|2$') {
                $thumbW = 420
                $thumbH = [int][Math]::Round($h * ($thumbW / [double]$w))
                $tb = [System.Drawing.Bitmap]::new($thumbW, $thumbH)
                $g = [System.Drawing.Graphics]::FromImage($tb)
                $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
                $g.DrawImage($bmp, 0, 0, $thumbW, $thumbH)
                $g.Dispose()
                $ms = New-Object System.IO.MemoryStream
                $enc = [System.Drawing.Imaging.ImageCodecInfo]::GetImageEncoders() | Where-Object { $_.MimeType -eq "image/jpeg" }
                $ep = New-Object System.Drawing.Imaging.EncoderParameters(1)
                $ep.Param[0] = New-Object System.Drawing.Imaging.EncoderParameter([System.Drawing.Imaging.Encoder]::Quality, 45L)
                $tb.Save($ms, $enc, $ep)
                $tb.Dispose()
                Emit-B64 "THUMB_${safeNm}" $ms.ToArray()
                $ms.Dispose()
            }

            # If this VM looks like dormancy page (blueScore >= 3) and we haven't dumped lossless crops yet, dump lossless PNG of address bar & subheader!
            if ($blueHits -ge 3 -and -not $capturedDormancy) {
                $capturedDormancy = $true
                # Crop 1: Chrome address bar (x=40..540, y=30..85)
                $r1W = [Math]::Min(500, $w - 40); $r1H = [Math]::Min(55, $h - 30)
                if ($r1W -gt 50 -and $r1H -gt 10) {
                    $c1 = $bmp.Clone((New-Object System.Drawing.Rectangle(40, 30, $r1W, $r1H)), [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
                    $m1 = New-Object System.IO.MemoryStream
                    $c1.Save($m1, [System.Drawing.Imaging.ImageFormat]::Png)
                    Emit-B64 "ADDR_${safeNm}_40_30" $m1.ToArray()
                    $m1.Dispose(); $c1.Dispose()
                }
                # Crop 2: "SEGERA AKTIFKAN KEMBALI AKUNMU!" gray bar (x=35%..65%, y=23%..32%)
                $cx = [int]($w * 0.35); $cw = [int]($w * 0.30)
                $cy = [int]($h * 0.23); $ch = [int]($h * 0.09)
                if ($cw -gt 50 -and $ch -gt 10 -and ($cx + $cw) -le $w -and ($cy + $ch) -le $h) {
                    $c2 = $bmp.Clone((New-Object System.Drawing.Rectangle($cx, $cy, $cw, $ch)), [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
                    $m2 = New-Object System.IO.MemoryStream
                    $c2.Save($m2, [System.Drawing.Imaging.ImageFormat]::Png)
                    Emit-B64 "SUB_${safeNm}_${cx}_${cy}" $m2.ToArray()
                    $m2.Dispose(); $c2.Dispose()
                }
            }
        } finally { $bmp.Dispose() }
    } else {
        Log "  captureScreen FAIL: $($rCap.Out)"
    }
}

Log "=== DIAG_SCRAPE2_VMWEB_STUCK END ==="
exit 0
