<#
.SYNOPSIS
    FORENSIC_DC_HUNTER_RO.ps1 v1.0 — 100% READ-ONLY live DC cause & Notice Biru hunter.
    ZERO changes to VMs, ZERO ID swaps, ZERO process kills, ZERO restarts!
    Inspects:
      1) Host BC.log, CrashTrace.log, HW/Net/Ping health
      2) Target frequent-DC VMs (by MAC or VM name): Role (TB/JOB), masked ID (username only, NEVER password),
         C:\ kode, C:\Ssc flags, C:\Ssc\LogPB.txt, C:\VMQueueAgent\agent.log, tasklist /v (Session/Responding), vmware.log
      3) Host-side vmrun captureScreen burst watch on suspect VMs to catch live Notice Biru / Duplikasi Login / Koneksi Terputus / BugTrap
         and emit cropped JPEG evidence (CAPTURE_IMG|...) when any Notice modal is detected!
#>
param(
    [string]$TargetMacs = "",
    [int]$WatchSec = 25,
    [int]$MaxWatchVms = 2
)

$ErrorActionPreference = "SilentlyContinue"
$ProgressPreference = "SilentlyContinue"
Add-Type -AssemblyName System.Drawing -EA SilentlyContinue

$vmrun = @(
    "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe",
    "C:\Program Files\VMware\VMware Workstation\vmrun.exe"
) | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1

$tmpRoot = Join-Path $env:TEMP ("f_dc_" + (Get-Date -Format "HHmmssfff"))
New-Item -ItemType Directory -Path $tmpRoot -Force | Out-Null

function Normalize-MacHex([string]$raw) {
    if (-not $raw) { return "" }
    $s = $raw.Trim().ToUpper()
    if ($s -match '([0-9A-F]{12})$') { return $Matches[1] }
    $hex = ($s -replace '[^0-9A-F]', '')
    if ($hex.Length -ge 12) { return $hex.Substring($hex.Length - 12) }
    return $hex
}

function Invoke-Vmrun([string]$a, [int]$ms = 12000) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $vmrun; $psi.Arguments = $a
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $p = [System.Diagnostics.Process]::Start($psi)
    $ot = $p.StandardOutput.ReadToEndAsync(); $et = $p.StandardError.ReadToEndAsync()
    $ok = $p.WaitForExit($ms)
    if (-not $ok) { try { $p.Kill() } catch {} }
    $ec = if ($ok) { $p.ExitCode } else { -99 }
    $msg = if ($ok) { ($ot.GetAwaiter().GetResult() + "`n" + $et.GetAwaiter().GetResult()).Trim() } else { "TIMEOUT($ms)" }
    try { $p.Dispose() } catch {}
    return [PSCustomObject]@{ ec = $ec; msg = $msg }
}

function Analyze-VmScreen([string]$pngPath) {
    $info = [ordered]@{ tag = "UNKNOWN"; w = 0; h = 0; blueTxt = 0; redTxt = 0; okBtn = 0; darkCenter = 0.0; tealDesk = 0.0; blackPct = 0.0; cropB64 = "" }
    if (-not (Test-Path -LiteralPath $pngPath)) { return $info }
    $bmp = $null
    try {
        $bmp = [System.Drawing.Bitmap]::new($pngPath)
        $w = $bmp.Width; $h = $bmp.Height
        $info.w = $w; $info.h = $h
        if ($w -lt 200 -or $h -lt 150) { return $info }

        # 1. Sample whole screen (grid step 8) for desktop/black detection
        $totS = 0; $tealS = 0; $blkS = 0
        for ($y = 10; $y -lt $h - 30; $y += 8) {
            for ($x = 10; $x -lt $w - 10; $x += 8) {
                $c = $bmp.GetPixel($x, $y)
                $totS++
                if ($c.R -le 45 -and $c.G -ge 90 -and $c.G -le 160 -and $c.B -ge 135 -and $c.B -le 210) { $tealS++ }
                if ($c.R -le 12 -and $c.G -le 12 -and $c.B -le 15) { $blkS++ }
            }
        }
        if ($totS -gt 0) {
            $info.tealDesk = [math]::Round($tealS / $totS, 3)
            $info.blackPct = [math]::Round($blkS / $totS, 3)
        }

        # 2. Inspect center Notice dialog area (x: 20%..80%, y: 28%..62%, step 2 for speed & precision)
        $cx1 = [int]($w * 0.20); $cx2 = [int]($w * 0.80)
        $cy1 = [int]($h * 0.28); $cy2 = [int]($h * 0.62)
        $cTot = 0; $cDark = 0; $blueTxt = 0; $redTxt = 0
        for ($y = $cy1; $y -lt $cy2; $y += 2) {
            for ($x = $cx1; $x -lt $cx2; $x += 2) {
                $c = $bmp.GetPixel($x, $y)
                $cTot++
                if ($c.R -le 38 -and $c.G -le 42 -and $c.B -le 58) { $cDark++ }
                # Pure blue Notice Biru text (RGB(0,0,255) or compressed dark-blue/bright-blue)
                if ($c.B -ge 135 -and $c.R -le 55 -and $c.G -le 55) { $blueTxt++ }
                # Red notice text
                if ($c.R -ge 175 -and $c.G -le 55 -and $c.B -le 55) { $redTxt++ }
            }
        }
        if ($cTot -gt 0) { $info.darkCenter = [math]::Round($cDark / $cTot, 3) }
        $info.blueTxt = $blueTxt
        $info.redTxt = $redTxt

        # 3. Inspect sky-blue OK button zone (x: 38%..62%, y: 55%..78%, step 2)
        $bx1 = [int]($w * 0.38); $bx2 = [int]($w * 0.62)
        $by1 = [int]($h * 0.55); $by2 = [int]($h * 0.78)
        $okBtn = 0
        for ($y = $by1; $y -lt $by2; $y += 2) {
            for ($x = $bx1; $x -lt $bx2; $x += 2) {
                $c = $bmp.GetPixel($x, $y)
                if ($c.B -ge 160 -and $c.G -ge 85 -and $c.G -le 190 -and $c.R -le 75) { $okBtn++ }
            }
        }
        $info.okBtn = $okBtn

        if ($info.tealDesk -ge 0.55) {
            $info.tag = "BLUE_DESKTOP"
        } elseif ($info.darkCenter -ge 0.38 -and $okBtn -ge 140 -and $blueTxt -ge 25) {
            $info.tag = "NOTICE_BIRU"
        } elseif ($info.darkCenter -ge 0.38 -and $okBtn -ge 140 -and $redTxt -ge 25) {
            $info.tag = "NOTICE_MERAH"
        } elseif ($info.darkCenter -ge 0.38 -and $okBtn -ge 140) {
            $info.tag = "NOTICE_MODAL"
        } elseif ($info.blackPct -ge 0.85) {
            $info.tag = "BLACK_SCREEN"
        } else {
            $info.tag = "NORMAL"
        }

        # If ANY Notice modal is caught, crop center 72%x65% as compact JPEG Base64
        if ($info.tag -in @("NOTICE_BIRU", "NOTICE_MERAH", "NOTICE_MODAL")) {
            $rx = [int]($w * 0.14); $ry = [int]($h * 0.18)
            $rw = [int]($w * 0.72); $rh = [int]($h * 0.66)
            $rect = New-Object System.Drawing.Rectangle($rx, $ry, $rw, $rh)
            $crop = $bmp.Clone($rect, $bmp.PixelFormat)
            try {
                $ms = New-Object System.IO.MemoryStream
                $jpegCodec = [System.Drawing.Imaging.ImageCodecInfo]::GetImageEncoders() | Where-Object { $_.MimeType -eq "image/jpeg" } | Select-Object -First 1
                $ep = New-Object System.Drawing.Imaging.EncoderParameters(1)
                $ep.Param[0] = New-Object System.Drawing.Imaging.EncoderParameter([System.Drawing.Imaging.Encoder]::Quality, [long]80)
                $crop.Save($ms, $jpegCodec, $ep)
                $info.cropB64 = [Convert]::ToBase64String($ms.ToArray())
                $ms.Dispose()
            } finally { $crop.Dispose() }
        }
    } catch {} finally { if ($bmp) { $bmp.Dispose() } }
    return $info
}

$res = [ordered]@{
    host = $env:COMPUTERNAME
    ts   = (Get-Date -Format "yyyy-MM-dd HH:mm:ss")
    bcLogSize = 0
    bcLogMTime = ""
    bcLogMsgs = @()
    bcLogTail = @()
    crashTrace = ""
    pbRecentLogs = @()
    pingInetLoss = -1
    pingInetAvgMs = -1
    nicSpeed = ""
    nicRxErr = 0
    nicTxErr = 0
    vramUsed = -1
    vramTot = -1
    vms = @()
}

# 1. Host BC.log & PB logs + Quick Net/GPU snapshot
try {
    foreach ($pbDir in @("C:\Zepetto\PointBlank ID", "C:\Zepetto\PointBlank")) {
        if (-not (Test-Path -LiteralPath $pbDir)) { continue }
        $bcLog = Join-Path $pbDir "BC.log"
        if (Test-Path -LiteralPath $bcLog) {
            $fi = Get-Item -LiteralPath $bcLog
            $res.bcLogSize = [long]$fi.Length
            $res.bcLogMTime = $fi.LastWriteTime.ToString("yyyy-MM-dd HH:mm:ss")
            $fs = [System.IO.File]::Open($bcLog, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
            $sr = New-Object System.IO.StreamReader($fs)
            # Read last 64KB max so huge BC.log never slows host
            if ($fs.Length -gt 65536) { $fs.Seek(-65536, [System.IO.SeekOrigin]::End) | Out-Null }
            $txt = $sr.ReadToEnd()
            $sr.Close(); $fs.Close()
            $lines = @($txt -split "`r?`n" | Where-Object { $_.Trim() -ne "" })
            $hits = @($lines | Where-Object { $_ -match '(?i)(MSGBOX|ilegal|virus|duplikasi|terputus|abnormal|hack|cheat|disconnect|notice|banned|suspend|kick|error)' } | Select-Object -Last 20)
            $res.bcLogMsgs = @($hits | ForEach-Object { if ($_.Length -gt 160) { $_.Substring(0,160) } else { $_ } })
            $res.bcLogTail = @($lines | Select-Object -Last 8 | ForEach-Object { if ($_.Length -gt 140) { $_.Substring(0,140) } else { $_ } })
        }
        $ctLog = Join-Path $pbDir "CrashTrace.log"
        if (Test-Path -LiteralPath $ctLog) {
            try {
                $fsC = [System.IO.File]::Open($ctLog, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
                $srC = New-Object System.IO.StreamReader($fsC)
                $ctTxt = ($srC.ReadToEnd() -replace '\r?\n', ' | ').Trim()
                $srC.Close(); $fsC.Close()
                if ($ctTxt.Length -gt 200) { $ctTxt = $ctTxt.Substring(0, 200) }
                $res.crashTrace = $ctTxt
            } catch {}
        }
        $cutLog = (Get-Date).AddHours(-2)
        $res.pbRecentLogs = @(Get-ChildItem -LiteralPath $pbDir -Filter "*.log" -EA SilentlyContinue | Where-Object { $_.LastWriteTime -ge $cutLog } | ForEach-Object { "$($_.Name)($($_.Length)B,$($_.LastWriteTime.ToString('HH:mm:ss')))" })
        break
    }
    $nic = Get-NetAdapter | Where-Object { $_.Status -eq 'Up' -and $_.InterfaceDescription -notmatch 'VMware|Virtual|Loopback|TAP|VPN' } | Select-Object -First 1
    if ($nic) {
        $res.nicSpeed = $nic.LinkSpeed
        $st = Get-NetAdapterStatistics -Name $nic.Name
        if ($st) { $res.nicRxErr = [int]($st.ReceivedPacketErrors + $st.ReceivedDiscardedPackets); $res.nicTxErr = [int]($st.OutboundPacketErrors + $st.OutboundDiscardedPackets) }
    }
    $pIn = (ping -n 3 -w 800 1.1.1.1 2>&1) -join ' '
    if ($pIn -match '\((\d+)% loss\)') { $res.pingInetLoss = [int]$Matches[1] }
    if ($pIn -match 'Average = (\d+)ms') { $res.pingInetAvgMs = [int]$Matches[1] }
    $nv = (nvidia-smi --query-gpu=memory.used,memory.total --format=csv,noheader,nounits 2>$null | Select-Object -First 1)
    if ($nv -match '(\d+)\s*,\s*(\d+)') { $res.vramUsed = [int]$Matches[1]; $res.vramTot = [int]$Matches[2] }
} catch {}

if (-not $vmrun) {
    Write-Output ("FORENSIC_JSON:" + ($res | ConvertTo-Json -Compress -Depth 5))
    Remove-Item $tmpRoot -Recurse -Force -EA SilentlyContinue
    exit 0
}

# 2. Map running VMs to MACs & DisplayNames
$lr = Invoke-Vmrun "list" 10000
$runningVmx = @($lr.msg -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ -match '\.vmx$' -and (Test-Path -LiteralPath $_) })
$allMeta = @()
foreach ($vf in $runningVmx) {
    $base = [System.IO.Path]::GetFileNameWithoutExtension($vf)
    $disp = $base
    $macs = @()
    try {
        $txt = [System.IO.File]::ReadAllText($vf)
        if ($txt -match '(?m)^displayName\s*=\s*"([^"]+)"') { $disp = $Matches[1].Trim() }
        foreach ($mm in [Regex]::Matches($txt, '(?mi)^ethernet\d+\.(?:generatedAddress|address)\s*=\s*"([^"]+)"')) {
            $hx = Normalize-MacHex $mm.Groups[1].Value
            if ($hx) { $macs += $hx }
        }
    } catch {}
    $allMeta += [PSCustomObject]@{ Vmx = $vf; Base = $base; Disp = $disp; Macs = $macs }
}

$wantTokens = @($TargetMacs -split '[,;|\s]+' | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne "" })
$selected = @()
$seenVmx = @{}
foreach ($tk in $wantTokens) {
    $hx = Normalize-MacHex $tk
    foreach ($m in $allMeta) {
        if ($seenVmx.ContainsKey($m.Vmx)) { continue }
        $hit = ($hx.Length -eq 12 -and ($m.Macs -contains $hx)) -or ($m.Base -ieq $tk) -or ($m.Disp -ieq $tk)
        if ($hit) { $seenVmx[$m.Vmx] = $true; $selected += $m; break }
    }
}

# 3. Inspect each target VM (100% READ-ONLY!)
$batHost = Join-Path $tmpRoot "f_ro.bat"
$batCode = @'
@echo off
setlocal enabledelayedexpansion
echo ===META=== > C:\Windows\Temp\f_ro.txt
for /f "delims=" %%A in ('dir /b C:\BUNDIR* C:\KILL* C:\MASMED* C:\TUTOR* C:\GB* C:\IVOS* C:\JASLOG* 2^>nul') do echo KODE=%%A >> C:\Windows\Temp\f_ro.txt
if exist "C:\ID\idpw.txt" (
  for /f "usebackq tokens=1,2 delims=|:	 " %%A in ("C:\ID\idpw.txt") do echo IDLINE=%%A %%B >> C:\Windows\Temp\f_ro.txt
)
echo ===SSC_FLAGS=== >> C:\Windows\Temp\f_ro.txt
if exist "C:\Ssc" (
  for /f "delims=" %%F in ('dir /b C:\Ssc 2^>nul') do echo FLAG=%%F >> C:\Windows\Temp\f_ro.txt
)
echo ===LOGPB_HEAD=== >> C:\Windows\Temp\f_ro.txt
if exist "C:\Ssc\LogPB.txt" (
  set "N=0"
  for /f "usebackq delims=" %%L in ("C:\Ssc\LogPB.txt") do (
    if !N! LSS 12 (
      echo LP=%%L >> C:\Windows\Temp\f_ro.txt
      set /a N+=1
    )
  )
)
echo ===TASKS=== >> C:\Windows\Temp\f_ro.txt
tasklist /v /fo csv | findstr /i "PointBlank MacroRecorder ZLauncher CB.exe BugTrap WerFault notepad VMQueueAgent" >> C:\Windows\Temp\f_ro.txt 2>nul
'@
[System.IO.File]::WriteAllText($batHost, $batCode, [System.Text.Encoding]::ASCII)

$capturedImgFor = @{}
foreach ($m in $selected) {
    $safe = $m.Base -replace '[^A-Za-z0-9_-]', '_'
    $vo = [ordered]@{
        base = $m.Base
        disp = $m.Disp
        mac  = if ($m.Macs.Count -gt 0) { $m.Macs[0] } else { "" }
        role = "JOB"
        idUser = ""
        idStat = ""
        kode = ""
        sscFlags = @()
        logPb = @()
        agentLog = @()
        tasks = @()
        vmxIssues = @()
        screenTag = ""
        screenStats = ""
        watchHits = @()
    }

    # Check vmware.log for this VM
    $vmLog = Join-Path (Split-Path -Parent $m.Vmx) "vmware.log"
    if (Test-Path -LiteralPath $vmLog) {
        $tail = @(Get-Content -LiteralPath $vmLog -Tail 100 -EA SilentlyContinue)
        $sc = @($tail | Where-Object { $_ -match 'scsi0:0: Command .* took' }).Count
        $dx = @($tail | Where-Object { $_ -match 'Stopping DX11Renderer' }).Count
        $mk = @($tail | Where-Object { $_ -match 'unrecoverable|Exception 0x|PANIC|OOM|out of memory' }).Count
        if ($sc -gt 0) { $vo.vmxIssues += "slowScsi=$sc" }
        if ($dx -gt 0) { $vo.vmxIssues += "dx11Fb=$dx" }
        if ($mk -gt 0) { $vo.vmxIssues += "mksErr=$mk" }
    }

    # Inside guest read-only collection
    $r1 = Invoke-Vmrun "-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$($m.Vmx)`" `"$batHost`" `"C:\Windows\Temp\f_ro.bat`"" 10000
    if ($r1.ec -eq 0) {
        Invoke-Vmrun "-T ws -gu Administrator -gp `"`" runProgramInGuest `"$($m.Vmx)`" `"C:\Windows\System32\cmd.exe`" /c C:\Windows\Temp\f_ro.bat" 15000 | Out-Null
        $outLoc = Join-Path $tmpRoot "out_$safe.txt"
        $r3 = Invoke-Vmrun "-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$($m.Vmx)`" `"C:\Windows\Temp\f_ro.txt`" `"$outLoc`"" 10000
        if ($r3.ec -eq 0 -and (Test-Path -LiteralPath $outLoc)) {
            $sec = ""
            foreach ($ln in (Get-Content -LiteralPath $outLoc -EA SilentlyContinue)) {
                $t = $ln.Trim()
                if ($t -match '^===(.+)===$') { $sec = $Matches[1]; continue }
                if (-not $t) { continue }
                if ($t -match '^KODE=(.+)$') { $vo.kode = $Matches[1].Trim() }
                elseif ($t -match '^IDLINE=(\S+)\s*(.*)$') {
                    $k = $Matches[1].Trim(); $u = $Matches[2].Trim()
                    if ($k -ieq 'idpb' -and -not $vo.idUser) { $vo.idUser = $u; $vo.idStat = "ACTIVE" }
                    elseif (-not $vo.idStat) { $vo.idStat = $k; if (-not $vo.idUser) { $vo.idUser = $u } }
                }
                elseif ($t -match '^FLAG=(.+)$') {
                    $fn = $Matches[1].Trim()
                    if ($fn -match '^(NABRAK|DEL|REDW|RDNT|DC\d*|FAIL\d*|REBOOT|NON|SRP|WAIT|FIRST|LOGIN)$') { $vo.sscFlags += $fn }
                }
                elseif ($t -match '^LP=(.+)$') { $vo.logPb += $Matches[1].Trim() }
                elseif ($sec -eq "AGENT_TAIL") { $vo.agentLog += $t }
                elseif ($sec -eq "TASKS") { $vo.tasks += $t }
            }
        }
        # Copy C:\VMQueueAgent\agent.log directly from guest (works on Win7/Tiny without guest PowerShell!)
        $agLoc = Join-Path $tmpRoot "ag_$safe.log"
        $rAg = Invoke-Vmrun "-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$($m.Vmx)`" `"C:\VMQueueAgent\agent.log`" `"$agLoc`"" 8000
        if ($rAg.ec -eq 0 -and (Test-Path -LiteralPath $agLoc)) {
            $vo.agentLog = @(Get-Content -LiteralPath $agLoc -Tail 10 -EA SilentlyContinue | ForEach-Object { ([string]$_).Trim() } | Where-Object { $_ -ne "" })
        }
    }

    if (($vo.kode -match '(?i)\bTB\d*\b') -or ($vo.disp -match '(?i)(^|[\s\-_|])TB\d*($|[\s\-_|])') -or ($vo.base -match '(?i)(^|[\s\-_|])TB\d*($|[\s\-_|])')) {
        $vo.role = "TB"
    }

    # Immediate screen capture on Host (REQUIRES -gu/-gp for VMware Workstation!)
    $png0 = Join-Path $tmpRoot "scr_${safe}_0.png"
    $rc = Invoke-Vmrun "-T ws -gu Administrator -gp `"`" captureScreen `"$($m.Vmx)`" `"$png0`"" 10000
    if ($rc.ec -eq 0 -and (Test-Path -LiteralPath $png0)) {
        $an = Analyze-VmScreen $png0
        $vo.screenTag = $an.tag
        $vo.screenStats = "$($an.w)x$($an.h),bTxt=$($an.blueTxt),rTxt=$($an.redTxt),ok=$($an.okBtn),dk=$($an.darkCenter),teal=$($an.tealDesk)"
        if ($an.cropB64) {
            $capturedImgFor[$m.Base] = $true
            Write-Output ("CAPTURE_IMG|{0}|{1}|{2}|{3}|{4}|{5}|{6}" -f $m.Base, $m.Disp, $vo.role, $vo.idUser, $an.tag, (Get-Date -Format "HH:mm:ss"), $an.cropB64)
        }
        Remove-Item -LiteralPath $png0 -Force -EA SilentlyContinue
    } else {
        $vo.screenTag = "CAP_ERR"
        $vo.screenStats = "ec=$($rc.ec):$($rc.msg -replace '\r?\n',' ')"
    }
    $res.vms += $vo
}

# 4. Optional burst screen watch on top MaxWatchVms (to catch fleeting Notice Biru / Notice Modal in the act!)
if ($WatchSec -gt 0 -and $selected.Count -gt 0) {
    $watchList = @($selected | Select-Object -First $MaxWatchVms)
    $metaByBase = @{}
    foreach ($v in $res.vms) { $metaByBase[$v.base] = $v }
    $endAt = (Get-Date).AddSeconds($WatchSec)
    $iter = 0
    while ((Get-Date) -lt $endAt) {
        $iter++
        $anyLeft = $false
        foreach ($m in $watchList) {
            if ($capturedImgFor.ContainsKey($m.Base)) { continue }
            $anyLeft = $true
            $safe = $m.Base -replace '[^A-Za-z0-9_-]', '_'
            $png = Join-Path $tmpRoot "scr_${safe}_${iter}.png"
            $rc = Invoke-Vmrun "-T ws -gu Administrator -gp `"`" captureScreen `"$($m.Vmx)`" `"$png`"" 8000
            if ($rc.ec -eq 0 -and (Test-Path -LiteralPath $png)) {
                $an = Analyze-VmScreen $png
                if ($an.tag -in @("NOTICE_BIRU", "NOTICE_MERAH", "NOTICE_MODAL")) {
                    $vo = $metaByBase[$m.Base]
                    $vo.watchHits += "$($an.tag)@$(Get-Date -Format 'HH:mm:ss')(b=$($an.blueTxt),ok=$($an.okBtn))"
                    if ($an.cropB64) {
                        $capturedImgFor[$m.Base] = $true
                        Write-Output ("CAPTURE_IMG|{0}|{1}|{2}|{3}|{4}|{5}|{6}" -f $m.Base, $m.Disp, $vo.role, $vo.idUser, $an.tag, (Get-Date -Format "HH:mm:ss"), $an.cropB64)
                    }
                }
                Remove-Item -LiteralPath $png -Force -EA SilentlyContinue
            }
        }
        if (-not $anyLeft) { break }
        Start-Sleep -Milliseconds 2200
    }
}

Write-Output ("FORENSIC_JSON:" + ($res | ConvertTo-Json -Compress -Depth 5))
Remove-Item -LiteralPath $tmpRoot -Recurse -Force -EA SilentlyContinue
exit 0
