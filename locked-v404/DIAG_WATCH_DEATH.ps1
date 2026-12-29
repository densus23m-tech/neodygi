# ============================================================================
# DIAG_WATCH_DEATH.ps1 — 100% READ-ONLY forensic capture of the EXACT moment
# a looping VM's PointBlank.exe dies at minute 4!
# Picks ONE looping VM whose PB has been running 2-4 min, snaps every 4s until
# PB dies (max 75s), then emits ONLY the last 2 screenshots before death +
# C:\Ssc\ files + BC.log tail!
# ============================================================================
$ErrorActionPreference = 'SilentlyContinue'
$ProgressPreference = 'SilentlyContinue'
Add-Type -AssemblyName System.Drawing

$vmrun = "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe"
$tmpRoot = "C:\Windows\Temp\diag_watch_death"
if (Test-Path $tmpRoot) { Remove-Item $tmpRoot -Recurse -Force }
New-Item -ItemType Directory -Path $tmpRoot -Force | Out-Null

function Run-VmrunSafe([string]$argsStr, [int]$timeoutMs = 8000) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $vmrun
    $psi.Arguments = $argsStr
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $proc = [System.Diagnostics.Process]::Start($psi)
    $outTask = $proc.StandardOutput.ReadToEndAsync()
    $errTask = $proc.StandardError.ReadToEndAsync()
    $exited = $proc.WaitForExit($timeoutMs)
    if (-not $exited) { try { $proc.Kill() } catch {} }
    $outStr = if ($exited) { ($outTask.GetAwaiter().GetResult() + " " + $errTask.GetAwaiter().GetResult()).Trim() } else { "TIMEOUT" }
    $ec = if ($exited) { $proc.ExitCode } else { -99 }
    try { $proc.Dispose() } catch {}
    return [PSCustomObject]@{ ExitCode = $ec; Out = $outStr }
}

function Emit-Jpg([string]$pngPath, [string]$label) {
    if (-not (Test-Path $pngPath)) { return }
    $img = [System.Drawing.Image]::FromFile($pngPath)
    $w = [Math]::Min(720, $img.Width)
    $h = [int]([double]$img.Height * ($w / $img.Width))
    $bmp = New-Object System.Drawing.Bitmap($w, $h)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.DrawImage($img, 0, 0, $w, $h)
    $g.Dispose(); $img.Dispose()
    $ms = New-Object System.IO.MemoryStream
    $enc = [System.Drawing.Imaging.ImageCodecInfo]::GetImageEncoders() | Where-Object { $_.MimeType -eq 'image/jpeg' }
    $ep = New-Object System.Drawing.Imaging.EncoderParameters(1)
    $ep.Param[0] = New-Object System.Drawing.Imaging.EncoderParameter([System.Drawing.Imaging.Encoder]::Quality, [long]55)
    $bmp.Save($ms, $enc, $ep)
    $bmp.Dispose()
    $b64 = [Convert]::ToBase64String($ms.ToArray())
    $ms.Dispose()
    Write-Output "SCR_B64|${label}|${b64}"
}

Write-Output "=== DIAG_WATCH_DEATH @ $(Get-Date -Format 'HH:mm:ss') ==="
$listRes = Run-VmrunSafe "list" 10000
$vmxList = @($listRes.Out -split "`r?`n" | Where-Object { $_ -match '\.vmx$' })
$vmMap = @{}
foreach ($v in $vmxList) { $vmMap[[System.IO.Path]::GetFileNameWithoutExtension($v)] = $v }

# Find a looping JOB VM (from VM 1..8, 10..17, 29, 30) whose PointBlank.exe is currently running with longest CPU (closest to 4m!)
$pBat = Join-Path $tmpRoot "p.bat"
[System.IO.File]::WriteAllText($pBat, "@echo off`r`ntasklist /v /fo csv /nh /fi `"imagename eq PointBlank.exe`" > C:\Windows\Temp\p.txt`r`ndir /b C:\Ssc >> C:\Windows\Temp\p.txt`r`n", [System.Text.Encoding]::ASCII)

$bestVm = $null
$bestSec = -1
foreach ($sn in @('VM 1','VM 2','VM 3','VM 4','VM 5','VM 10','VM 11','VM 12','VM 13','VM 17','VM 29','VM 30')) {
    $vmx = $vmMap[$sn]
    if (-not $vmx) { continue }
    $outP = Join-Path $tmpRoot "p.txt"
    if (Test-Path $outP) { Remove-Item $outP -Force }
    Run-VmrunSafe "-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$vmx`" `"$pBat`" `"C:\Windows\Temp\p.bat`"" 5000 | Out-Null
    Run-VmrunSafe "-T ws -gu Administrator -gp `"`" runProgramInGuest `"$vmx`" `"C:\Windows\System32\cmd.exe`" /c C:\Windows\Temp\p.bat" 6000 | Out-Null
    Run-VmrunSafe "-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$vmx`" `"C:\Windows\Temp\p.txt`" `"$outP`"" 5000 | Out-Null
    if (Test-Path $outP) {
        $l = (Get-Content $outP | Where-Object { $_ -match '^"PointBlank\.exe"' } | Select-Object -First 1)
        if ($l -match '"(\d+):(\d\d):(\d\d)"') {
            $sec = [int]$Matches[1]*3600 + [int]$Matches[2]*60 + [int]$Matches[3]
            Write-Output "  Candidate $sn : PB CPU=${sec}s"
            if ($sec -gt $bestSec -and $sec -lt 360) { $bestSec = $sec; $bestVm = $sn }
            if ($sec -ge 150) { break }
        }
    }
}

if (-not $bestVm) {
    Write-Output "NO CANDIDATE FOUND"
    exit 0
}
Write-Output "WATCHING TARGET: $bestVm (PB CPU=${bestSec}s)"
$targetVmx = $vmMap[$bestVm]

# Watch target VM every 4s for up to 18 ticks (~72s) until PointBlank.exe disappears!
$snaps = New-Object System.Collections.ArrayList
$died = $false
$lastSsc = ""
for ($t = 1; $t -le 18; $t++) {
    $ts = Get-Date -Format 'HHmmss'
    $png = Join-Path $tmpRoot ("f_{0:D2}_{1}.png" -f $t, $ts)
    Run-VmrunSafe "-T ws -gu Administrator -gp `"`" captureScreen `"$targetVmx`" `"$png`"" 6000 | Out-Null
    $outP = Join-Path $tmpRoot "p_tick.txt"
    if (Test-Path $outP) { Remove-Item $outP -Force }
    Run-VmrunSafe "-T ws -gu Administrator -gp `"`" runProgramInGuest `"$targetVmx`" `"C:\Windows\System32\cmd.exe`" /c C:\Windows\Temp\p.bat" 6000 | Out-Null
    Run-VmrunSafe "-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$targetVmx`" `"C:\Windows\Temp\p.txt`" `"$outP`"" 5000 | Out-Null
    $pbUp = $false
    $ssc = @()
    if (Test-Path $outP) {
        foreach ($line in (Get-Content $outP)) {
            if ($line -match '^"PointBlank\.exe"') { $pbUp = $true }
            elseif ($line.Trim() -ne '' -and $line -notmatch '^INFO:') { $ssc += $line.Trim() }
        }
    }
    $sscStr = $ssc -join ','
    Write-Output ("  [tick {0,2} @ {1}] PB={2} | SSC=[{3}]" -f $t, (Get-Date -Format 'HH:mm:ss'), $pbUp, $sscStr)
    if (Test-Path $png) { [void]$snaps.Add(@{ Tick=$t; Time=$ts; Path=$png; PbUp=$pbUp; Ssc=$sscStr }) }
    if (-not $pbUp) {
        $died = $true
        # Read LogPB top 3 right after death!
        $lpLoc = Join-Path $tmpRoot "lp_after.txt"
        Run-VmrunSafe "-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$targetVmx`" `"C:\Ssc\LogPB.txt`" `"$lpLoc`"" 5000 | Out-Null
        if (Test-Path $lpLoc) {
            Write-Output "  [LogPB TOP 4 AFTER DEATH]:"
            Get-Content $lpLoc -TotalCount 5 | Where-Object { $_.Trim() -ne '' } | ForEach-Object { Write-Output "    $_" }
        }
        break
    }
    Start-Sleep -Seconds 3
}

Write-Output "DIED=$died | TotalSnaps=$($snaps.Count)"
# Emit the last 2 frames (last PB-alive frame + death frame, or last 2 frames)
$n = $snaps.Count
if ($n -ge 2) {
    Emit-Jpg $snaps[$n-2].Path ("BEFORE_T$($snaps[$n-2].Tick)_$($snaps[$n-2].Time)")
    Emit-Jpg $snaps[$n-1].Path ("ATDEATH_T$($snaps[$n-1].Tick)_$($snaps[$n-1].Time)")
} elseif ($n -eq 1) {
    Emit-Jpg $snaps[0].Path ("SNAP_T$($snaps[0].Tick)")
}

Remove-Item $tmpRoot -Recurse -Force -ErrorAction SilentlyContinue
Write-Output "=== DIAG_WATCH_DEATH DONE @ $(Get-Date -Format 'HH:mm:ss') ==="
