$ErrorActionPreference = 'Continue'
Write-Output "=== DIAG_VMWEB3_EXCEL_LIVE v2 START ($(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')) ==="

$vmrun = "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe"
if (-not (Test-Path $vmrun)) { $vmrun = "C:\Program Files\VMware\VMware Workstation\vmrun.exe" }

function Invoke-Vmrun([string]$argStr, [int]$timeoutMs = 25000) {
    $combined = ""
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

$tmpDir = Join-Path ([System.IO.Path]::GetFullPath($env:TEMP)) ("diag_live2_" + [Guid]::NewGuid().ToString("N").Substring(0,8))
New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null

try {
    # Guest script: check ClearType, MacroRecorder settings, Excel COM behavior (WITHOUT and WITH UserControl), then leave Excel open!
    $guestVbs = Join-Path $tmpDir "open_and_probe2.vbs"
    $vbsCode = @'
On Error Resume Next
Set sh = CreateObject("WScript.Shell")
Set fso = CreateObject("Scripting.FileSystemObject")
Set out = fso.CreateTextFile("C:\Windows\Temp\excel_probe2.txt", True)

out.WriteLine "FontSmoothing=" & sh.RegRead("HKCU\Control Panel\Desktop\FontSmoothing")
out.WriteLine "FontSmoothingType=" & sh.RegRead("HKCU\Control Panel\Desktop\FontSmoothingType")
out.WriteLine "FontSmoothingGamma=" & sh.RegRead("HKCU\Control Panel\Desktop\FontSmoothingGamma")
out.WriteLine "LogPixels=" & sh.RegRead("HKCU\Control Panel\Desktop\WindowMetrics\AppliedDPI")

' Test A: Exactly how VMQueueAgent v3.9.11 opens Excel COM (Visible=True, NO UserControl, then release)
Err.Clear
Set xl = CreateObject("Excel.Application")
If Err.Number <> 0 Then
  out.WriteLine "ExcelCOM_ERR=" & Err.Number & " " & Err.Description
Else
  xl.Visible = True
  xl.DisplayAlerts = False
  xl.WindowState = -4137
  Set wb = xl.Workbooks.Open("C:\ID\id_PB.xlsx")
  out.WriteLine "Excel_Version=" & xl.Version
  out.WriteLine "Excel_Caption=" & xl.Caption
  out.WriteLine "Excel_UserControl_DefaultAfterVisible=" & xl.UserControl
  out.WriteLine "ActiveWindow_Caption=" & xl.ActiveWindow.Caption
  out.WriteLine "ActiveWindow_Zoom=" & xl.ActiveWindow.Zoom
  out.WriteLine "ActiveCell_BeforeF1=" & xl.ActiveCell.Address
  Set ws = wb.Worksheets(1)
  out.WriteLine "Sheet1_Name=" & ws.Name
  out.WriteLine "D1_Val=" & ws.Range("D1").Value & " Font=" & ws.Range("D1").Font.Name & " Size=" & ws.Range("D1").Font.Size & " HAlign=" & ws.Range("D1").HorizontalAlignment
  out.WriteLine "D2_Val=" & ws.Range("D2").Value & " Font=" & ws.Range("D2").Font.Name & " Size=" & ws.Range("D2").Font.Size & " HAlign=" & ws.Range("D2").HorizontalAlignment
  Err.Clear
  ws.Range("F1").Select
  out.WriteLine "SelectF1_Err=" & Err.Number & " " & Err.Description
  out.WriteLine "ActiveCell_AfterF1=" & xl.ActiveCell.Address
  ' Keep alive via UserControl=True so Host can screenshot it!
  xl.UserControl = True
End If
out.Close
'@
    $runBat = Join-Path $tmpDir "run_probe2.bat"
    $batCode = "@echo off`r`ncscript.exe //nologo `"C:\Windows\Temp\open_and_probe2.vbs`" > `"C:\Windows\Temp\run_probe2_log.txt`" 2>&1`r`nreg query `"HKCU\Software\Microsoft\Office\12.0\Excel\Resiliency`" /s >> `"C:\Windows\Temp\run_probe2_log.txt`" 2>&1`r`nreg query `"HKCU\Software\Microsoft\Office\14.0\Excel\Resiliency`" /s >> `"C:\Windows\Temp\run_probe2_log.txt`" 2>&1`r`nreg query `"HKCU\Software\Jitbit`" /s >> `"C:\Windows\Temp\run_probe2_log.txt`" 2>&1`r`n"
    [System.IO.File]::WriteAllText($guestVbs, $vbsCode, [System.Text.Encoding]::ASCII)
    [System.IO.File]::WriteAllText($runBat, $batCode, [System.Text.Encoding]::ASCII)

    Write-Output "copy vbs: " (Invoke-Vmrun ('-T ws -gu Administrator -gp "" copyFileFromHostToGuest "' + $vmWeb3 + '" "' + $guestVbs + '" "C:\Windows\Temp\open_and_probe2.vbs"'))
    Start-Sleep -Milliseconds 700
    Write-Output "copy bat: " (Invoke-Vmrun ('-T ws -gu Administrator -gp "" copyFileFromHostToGuest "' + $vmWeb3 + '" "' + $runBat + '" "C:\Windows\Temp\run_probe2.bat"'))
    Start-Sleep -Milliseconds 700
    Write-Output "run bat:  " (Invoke-Vmrun ('-T ws -gu Administrator -gp "" runProgramInGuest "' + $vmWeb3 + '" -noWait -interactive "C:\Windows\Temp\run_probe2.bat"'))
    Start-Sleep -Seconds 7

    foreach ($gf in @("excel_probe2.txt", "run_probe2_log.txt")) {
        $lf = Join-Path $tmpDir $gf
        $cr = Invoke-Vmrun ('-T ws -gu Administrator -gp "" copyFileFromGuestToHost "' + $vmWeb3 + '" "C:\Windows\Temp\' + $gf + '" "' + $lf + '"')
        Start-Sleep -Milliseconds 600
        Write-Output "=== [$gf] (copy='$cr') ==="
        if (Test-Path $lf) {
            Get-Content -LiteralPath $lf | Select-Object -First 80 | ForEach-Object { Write-Output "  $_" }
        }
    }

    $procsAfter = Invoke-Vmrun ('-T ws -gu Administrator -gp "" listProcessesInGuest "' + $vmWeb3 + '"')
    $excelAlive = ($procsAfter -split "`r?`n" | Where-Object { $_ -match 'EXCEL\.EXE' })
    Write-Output "=== EXCEL.EXE alive: $($excelAlive -join '; ') ==="

    # Capture lossless PNG screenshot of VM WEB 3 with Excel open!
    $capPng = Join-Path $tmpDir "vmweb3_excel2.png"
    $capOut = Invoke-Vmrun ('-T ws -gu Administrator -gp "" captureScreen "' + $vmWeb3 + '" "' + $capPng + '"') 20000
    if (Test-Path $capPng) {
        Add-Type -AssemblyName System.Drawing
        $bmp = New-Object System.Drawing.Bitmap($capPng)
        Write-Output "=== Screenshot captured: $($bmp.Width)x$($bmp.Height) ($((Get-Item $capPng).Length) B) ==="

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

        $rect = New-Object System.Drawing.Rectangle(0, 0, $bmp.Width, $bmp.Height)
        $bd = $bmp.LockBits($rect, [System.Drawing.Imaging.ImageLockMode]::ReadOnly, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
        $buf = New-Object byte[] ($bd.Stride * $bmp.Height)
        [System.Runtime.InteropServices.Marshal]::Copy($bd.Scan0, $buf, 0, $buf.Length)
        $bmp.UnlockBits($bd)

        $exactHits = @()
        $tol25Hits = @()
        $w = $bmp.Width; $h = $bmp.Height; $st = $bd.Stride
        for ($y = 0; $y -le ($h - $nh); $y++) {
            for ($x = 0; $x -le ($w - $nw); $x++) {
                $p6 = $y * $st + ($x + 6) * 4
                $r6 = $buf[$p6+2]; $g6 = $buf[$p6+1]; $b6 = $buf[$p6]
                if ([Math]::Abs($r6 - 0x55) -gt 35 -or [Math]::Abs($g6 - 0x2B) -gt 35 -or [Math]::Abs($b6 - 0x80) -gt 35) { continue }

                $maxDiff = 0
                for ($ny = 0; $ny -lt $nh -and $maxDiff -le 35; $ny++) {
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
                elseif ($maxDiff -le 35) { $tol25Hits += "($x,$y,diff=$maxDiff)" }
            }
        }
        Write-Output "=== Pixel Match Result for ChP-CNP 'arta' 35x2 BMP ==="
        Write-Output "  EXACT (tol=0) hits: $($exactHits.Count) -> $(($exactHits | Select-Object -First 10) -join ', ')"
        Write-Output "  NEAR  (tol<=35) hits: $($tol25Hits.Count) -> $(($tol25Hits | Select-Object -First 10) -join ', ')"

        # Also save a small resized JPEG (800x600 q55) into base64 so we can visually inspect the Excel window!
        $thumb = New-Object System.Drawing.Bitmap(800, 600)
        $g = [System.Drawing.Graphics]::FromImage($thumb)
        $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
        $g.DrawImage($bmp, 0, 0, 800, 600)
        $g.Dispose()
        $ms = New-Object System.IO.MemoryStream
        $enc = [System.Drawing.Imaging.ImageCodecInfo]::GetImageEncoders() | Where-Object { $_.MimeType -eq 'image/jpeg' } | Select-Object -First 1
        $ep = New-Object System.Drawing.Imaging.EncoderParameters(1)
        $ep.Param[0] = New-Object System.Drawing.Imaging.EncoderParameter([System.Drawing.Imaging.Encoder]::Quality, 55L)
        $thumb.Save($ms, $enc, $ep)
        $thumb.Dispose()
        $jpgB64 = [Convert]::ToBase64String($ms.ToArray())
        $ms.Dispose()
        Write-Output "=== JPEG_B64_START ($($jpgB64.Length) chars) ==="
        Write-Output $jpgB64
        Write-Output "=== JPEG_B64_END ==="
        $bmp.Dispose()
    } else {
        Write-Output "[WARN] captureScreen gagal: $capOut"
    }

    # Close Excel cleanly inside VM WEB 3
    $closeBat = Join-Path $tmpDir "close_xl2.bat"
    [System.IO.File]::WriteAllText($closeBat, "@echo off`r`ntaskkill /IM EXCEL.EXE >nul 2>&1`r`n", [System.Text.Encoding]::ASCII)
    Invoke-Vmrun ('-T ws -gu Administrator -gp "" copyFileFromHostToGuest "' + $vmWeb3 + '" "' + $closeBat + '" "C:\Windows\Temp\close_xl2.bat"') | Out-Null
    Invoke-Vmrun ('-T ws -gu Administrator -gp "" runProgramInGuest "' + $vmWeb3 + '" -noWait -interactive "C:\Windows\Temp\close_xl2.bat"') | Out-Null
} finally {
    Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
}
Write-Output "=== DIAG_VMWEB3_EXCEL_LIVE v2 END ==="
