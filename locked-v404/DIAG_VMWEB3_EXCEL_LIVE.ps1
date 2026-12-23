$ErrorActionPreference = 'Continue'
Write-Output "=== DIAG_VMWEB3_EXCEL_LIVE START ($(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')) ==="

$vmrun = "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe"
if (-not (Test-Path $vmrun)) { $vmrun = "C:\Program Files\VMware\VMware Workstation\vmrun.exe" }

function Invoke-Vmrun([string]$argStr, [int]$timeoutMs = 25000) {
    for ($try = 1; $try -le 3; $try++) {
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $vmrun
        $psi.Arguments = $argStr
        $psi.UseShellExecute = $false
        $psi.CreateNoWindow = $true
        $psi.RedirectStandardOutput = $true
        $psi.RedirectStandardError = $true
        $p = [System.Diagnostics.Process]::Start($psi)
        $out = $p.StandardOutput.ReadToEnd()
        $err = $p.StandardError.ReadToEnd()
        if (-not $p.WaitForExit($timeoutMs)) {
            try { $p.Kill() } catch {}
            return "[TIMEOUT] $out $err"
        }
        $combined = ($out + "`n" + $err).Trim()
        if ($combined -notmatch 'Unable to connect to host') {
            return $combined
        }
        Start-Sleep -Milliseconds 1500
    }
    return $combined
}

$running = Invoke-Vmrun "-T ws list"
$vmWeb3 = ($running -split "`r?`n" | Where-Object { $_ -match 'VM WEB 3\.vmx$' } | Select-Object -First 1)
if (-not $vmWeb3) { Write-Output "[ERR] VM WEB 3 tidak menyala."; exit 1 }
$vmWeb3 = $vmWeb3.Trim()
Write-Output "Target: $vmWeb3"

$tmpDir = Join-Path ([System.IO.Path]::GetFullPath($env:TEMP)) ("diag_live_" + [Guid]::NewGuid().ToString("N").Substring(0,8))
New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null

try {
    # 1. Inspect Desktop shortcuts ChP-CNP.lnk & id_PB.lnk directly on Host
    $sh = New-Object -ComObject WScript.Shell
    foreach ($lnk in @("ChP-CNP.lnk", "id_PB.lnk")) {
        $dst = Join-Path $tmpDir $lnk
        $r = Invoke-Vmrun ('-T ws -gu Administrator -gp "" copyFileFromGuestToHost "' + $vmWeb3 + '" "C:\Users\Administrator\Desktop\' + $lnk + '" "' + $dst + '"')
        Start-Sleep -Milliseconds 600
        if (Test-Path $dst) {
            $sc = $sh.CreateShortcut($dst)
            Write-Output "[LNK] $lnk => Target='$($sc.TargetPath)' Args='$($sc.Arguments)' WorkDir='$($sc.WorkingDirectory)'"
        } else {
            Write-Output "[LNK MISS] $lnk : $r"
        }
    }

    # 2. Check ChP-CNP.mcr on Host (C:\Users\BC 3\Documents\ChP-CNP.mcr) SHA256 + ExcelWindow BMP
    $hostMcr = "C:\Users\BC 3\Documents\ChP-CNP.mcr"
    if (Test-Path $hostMcr) {
        $mcrSha = (Get-FileHash -LiteralPath $hostMcr -Algorithm SHA256).Hash.ToLower()
        Write-Output "[HOST MCR] $hostMcr SHA256=$mcrSha"
        $ml = Get-Content -LiteralPath $hostMcr
        Write-Output "[HOST MCR] Lines 1..18:"
        $ml[0..17] | ForEach-Object { Write-Output "  $_" }
        for ($i = 0; $i -lt $ml.Count; $i++) {
            if ($ml[$i] -match '^LABEL : ExcelWindow') {
                Write-Output "[HOST MCR] ExcelWindow (lines $($i+1)..$($i+10)):"
                $ml[$i..([Math]::Min($i+9, $ml.Count-1))] | ForEach-Object { Write-Output "  $_" }
            }
        }
    }

    # 3. Run guest probe (registry ClearType + Excel + open id_PB.xlsx maximized + list visible windows)
    $guestVbs = Join-Path $tmpDir "open_and_probe.vbs"
    $vbsCode = @'
On Error Resume Next
Set sh = CreateObject("WScript.Shell")
Set fso = CreateObject("Scripting.FileSystemObject")
Set out = fso.CreateTextFile("C:\Windows\Temp\excel_probe.txt", True)

out.WriteLine "FontSmoothing=" & sh.RegRead("HKCU\Control Panel\Desktop\FontSmoothing")
out.WriteLine "FontSmoothingType=" & sh.RegRead("HKCU\Control Panel\Desktop\FontSmoothingType")
out.WriteLine "FontSmoothingGamma=" & sh.RegRead("HKCU\Control Panel\Desktop\FontSmoothingGamma")
out.WriteLine "LogPixels=" & sh.RegRead("HKCU\Control Panel\Desktop\WindowMetrics\AppliedDPI")

' Also check Jitbit MacroRecorder settings (PlaybackSpeed etc.)
out.WriteLine "MR_Speed=" & sh.RegRead("HKCU\Software\Jitbit\Macro Recorder\PlaybackSpeed")
out.WriteLine "MR_Speed2=" & sh.RegRead("HKCU\Software\Jitbit\Macro Recorder\Speed")

' Open C:\ID\id_PB.xlsx via Excel COM exactly like VMQueueAgent does!
Err.Clear
Set xl = CreateObject("Excel.Application")
If Err.Number <> 0 Then
  out.WriteLine "ExcelCOM_ERR=" & Err.Description
Else
  xl.Visible = True
  xl.DisplayAlerts = False
  xl.WindowState = -4137
  Set wb = xl.Workbooks.Open("C:\ID\id_PB.xlsx")
  out.WriteLine "Excel_Version=" & xl.Version
  out.WriteLine "Excel_Caption=" & xl.Caption
  out.WriteLine "Excel_UserControl=" & xl.UserControl
  out.WriteLine "ActiveWindow_Caption=" & xl.ActiveWindow.Caption
  out.WriteLine "ActiveWindow_Zoom=" & xl.ActiveWindow.Zoom
  out.WriteLine "ActiveCell=" & xl.ActiveCell.Address
  Set ws = wb.Worksheets(1)
  out.WriteLine "Sheet1_Name=" & ws.Name
  out.WriteLine "D1_Val=" & ws.Range("D1").Value & " Font=" & ws.Range("D1").Font.Name & " Size=" & ws.Range("D1").Font.Size & " Color=" & ws.Range("D1").Font.Color & " Interior=" & ws.Range("D1").Interior.Color & " HAlign=" & ws.Range("D1").HorizontalAlignment
  out.WriteLine "D2_Val=" & ws.Range("D2").Value & " Font=" & ws.Range("D2").Font.Name & " Size=" & ws.Range("D2").Font.Size & " Color=" & ws.Range("D2").Font.Color & " Interior=" & ws.Range("D2").Interior.Color & " HAlign=" & ws.Range("D2").HorizontalAlignment
  xl.UserControl = True
  out.WriteLine "Excel_UserControl_After=" & xl.UserControl
  WScript.Sleep 3000
End If
out.Close
'@
    [System.IO.File]::WriteAllText($guestVbs, $vbsCode, [System.Text.Encoding]::ASCII)
    Invoke-Vmrun ('-T ws -gu Administrator -gp "" copyFileFromHostToGuest "' + $vmWeb3 + '" "' + $guestVbs + '" "C:\Windows\Temp\open_and_probe.vbs"') | Out-Null
    Start-Sleep -Milliseconds 600
    Invoke-Vmrun ('-T ws -gu Administrator -gp "" runProgramInGuest "' + $vmWeb3 + '" -interactive "C:\Windows\System32\wscript.exe" "C:\Windows\Temp\open_and_probe.vbs"') 30000 | Out-Null
    Start-Sleep -Seconds 2

    $probeLocal = Join-Path $tmpDir "excel_probe.txt"
    Invoke-Vmrun ('-T ws -gu Administrator -gp "" copyFileFromGuestToHost "' + $vmWeb3 + '" "C:\Windows\Temp\excel_probe.txt" "' + $probeLocal + '"') | Out-Null
    if (Test-Path $probeLocal) {
        Write-Output "=== [1] Guest Excel COM & Registry Probe ==="
        Get-Content -LiteralPath $probeLocal | ForEach-Object { Write-Output "  $_" }
    } else {
        Write-Output "[WARN] excel_probe.txt tidak ditemukan!"
    }

    # Check if EXCEL.EXE stayed open AFTER wscript exited!
    Start-Sleep -Seconds 1
    $procsAfter = Invoke-Vmrun ('-T ws -gu Administrator -gp "" listProcessesInGuest "' + $vmWeb3 + '"')
    $excelAlive = ($procsAfter -split "`r?`n" | Where-Object { $_ -match 'EXCEL\.EXE' })
    Write-Output "=== [2] EXCEL.EXE alive after wscript exit (with UserControl=True): $($excelAlive -join '; ') ==="

    # Capture lossless PNG screenshot of VM WEB 3 with Excel open!
    $capPng = Join-Path $tmpDir "vmweb3_excel.png"
    $capOut = Invoke-Vmrun ('-T ws -gu Administrator -gp "" captureScreen "' + $vmWeb3 + '" "' + $capPng + '"') 20000
    if (Test-Path $capPng) {
        Add-Type -AssemblyName System.Drawing
        $bmp = New-Object System.Drawing.Bitmap($capPng)
        Write-Output "=== [3] Screenshot captured: $($bmp.Width)x$($bmp.Height) ($((Get-Item $capPng).Length) B) ==="

        # Exact pixel scan for ChP-CNP line 1256 35x2 "arta" bitmap!
        $b64 = "Qk1OAQAAAAAAADYAAAAoAAAAIwAAAAIAAAABACAAAAAAAAAAAADEDgAAxA4AAAAAAAAAAAAA////////////////////////////////////////////////gNT//1UAK////6r/qv///wAAVf//qlX/////////////////K4DU/6pVAP////////////////////////////////+A1P//VQAr////qv///////////////////////////////////////////////////////////6r///+AK1X////U//////8rgNT/gCsA////1P+q////AABV/1UAAP///6r///////////8rgNT/qlUA////////////qv///4ArVf///9T//////yuA1P+AKwD////U/////////////////////////////////w=="
        $nb = [Convert]::FromBase64String($b64)
        $nw = [BitConverter]::ToInt32($nb, 18)
        $nh = [BitConverter]::ToInt32($nb, 22)
        $noff = [BitConverter]::ToInt32($nb, 10)
        $needle = New-Object 'int[,]' $nh, $nw
        for ($ny = 0; $ny -lt $nh; $ny++) {
            $srcY = $nh - 1 - $ny
            for ($nx = 0; $nx -lt $nw; $nx++) {
                $idx = $noff + ($srcY * $nw + $nx) * 4
                $needle[$ny, $nx] = ([int]$nb[$idx+2] -shl 16) -bor ([int]$nb[$idx+1] -shl 8) -bor [int]$nb[$idx]
            }
        }

        # Scan screen fast using LockBits!
        $rect = New-Object System.Drawing.Rectangle(0, 0, $bmp.Width, $bmp.Height)
        $bd = $bmp.LockBits($rect, [System.Drawing.Imaging.ImageLockMode]::ReadOnly, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
        $buf = New-Object byte[] ($bd.Stride * $bmp.Height)
        [System.Runtime.InteropServices.Marshal]::Copy($bd.Scan0, $buf, 0, $buf.Length)
        $bmp.UnlockBits($bd)

        $exactHits = @()
        $tol20Hits = @()
        $w = $bmp.Width; $h = $bmp.Height; $st = $bd.Stride
        for ($y = 0; $y -le ($h - $nh); $y++) {
            for ($x = 0; $x -le ($w - $nw); $x++) {
                # Quick check first non-white pixel (x+6, y+0) expected #552B80
                $p6 = $y * $st + ($x + 6) * 4
                $r6 = $buf[$p6+2]; $g6 = $buf[$p6+1]; $b6 = $buf[$p6]
                if ([Math]::Abs($r6 - 0x55) -gt 25 -or [Math]::Abs($g6 - 0x2B) -gt 25 -or [Math]::Abs($b6 - 0x80) -gt 25) { continue }

                $maxDiff = 0
                for ($ny = 0; $ny -lt $nh -and $maxDiff -le 25; $ny++) {
                    for ($nx = 0; $nx -lt $nw; $nx++) {
                        $off = ($y + $ny) * $st + ($x + $nx) * 4
                        $exp = $needle[$ny, $nx]
                        $dr = [Math]::Abs([int]$buf[$off+2] - (($exp -shr 16) -band 0xFF))
                        $dg = [Math]::Abs([int]$buf[$off+1] - (($exp -shr 8) -band 0xFF))
                        $db = [Math]::Abs([int]$buf[$off]   - ($exp -band 0xFF))
                        $d = [Math]::Max($dr, [Math]::Max($dg, $db))
                        if ($d -gt $maxDiff) { $maxDiff = $d }
                    }
                }
                if ($maxDiff -eq 0) { $exactHits += "($x,$y)" }
                elseif ($maxDiff -le 25) { $tol20Hits += "($x,$y,diff=$maxDiff)" }
            }
        }
        Write-Output "=== [4] Pixel Match Result for ChP-CNP 'arta' 35x2 BMP ==="
        Write-Output "  EXACT (tol=0) hits: $($exactHits.Count) -> $($exactHits | Select-Object -First 10)"
        Write-Output "  NEAR  (tol<=25) hits: $($tol20Hits.Count) -> $($tol20Hits | Select-Object -First 10)"

        # Sample pixels in Col D region (x=200..450, y=140..280) to see what colors are actually rendered!
        if ($exactHits.Count -eq 0) {
            Write-Output "=== [5] Sampling non-white pixels in Col D rows (y=150..260, x=220..420) ==="
            for ($sy = 150; $sy -le 260; $sy++) {
                $rowNonWhite = @()
                for ($sx = 220; $sx -le 420; $sx++) {
                    $off = $sy * $st + $sx * 4
                    $r = $buf[$off+2]; $g = $buf[$off+1]; $b = $buf[$off]
                    if ($r -ne 255 -or $g -ne 255 -or $b -ne 255) {
                        if ($r -lt 200 -or $g -lt 200 -or $b -lt 200) {
                            $rowNonWhite += ("{0}:{1:X2}{2:X2}{3:X2}" -f $sx, $r, $g, $b)
                        }
                    }
                }
                if ($rowNonWhite.Count -ge 4 -and $rowNonWhite.Count -le 40) {
                    Write-Output "  y=$sy ($($rowNonWhite.Count)px): $(($rowNonWhite | Select-Object -First 18) -join ' ')"
                }
            }
        }
        $bmp.Dispose()
    } else {
        Write-Output "[WARN] captureScreen gagal: $capOut"
    }

    # Close Excel cleanly inside VM WEB 3 so we leave VM WEB 3 tidy!
    $closeVbs = Join-Path $tmpDir "close_xl.vbs"
    [System.IO.File]::WriteAllText($closeVbs, "On Error Resume Next`r`nSet xl = GetObject(, `"Excel.Application`")`r`nxl.DisplayAlerts = False`r`nxl.Quit`r`n", [System.Text.Encoding]::ASCII)
    Invoke-Vmrun ('-T ws -gu Administrator -gp "" copyFileFromHostToGuest "' + $vmWeb3 + '" "' + $closeVbs + '" "C:\Windows\Temp\close_xl.vbs"') | Out-Null
    Invoke-Vmrun ('-T ws -gu Administrator -gp "" runProgramInGuest "' + $vmWeb3 + '" -interactive "C:\Windows\System32\wscript.exe" "C:\Windows\Temp\close_xl.vbs"') 15000 | Out-Null
} finally {
    Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
}
Write-Output "=== DIAG_VMWEB3_EXCEL_LIVE END ==="
