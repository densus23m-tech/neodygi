$ErrorActionPreference = 'Continue'
Write-Output "=== DIAG_VMWEB3_EXCEL_LIVE v3 START ($(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')) ==="

$vmrun = "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe"
if (-not (Test-Path $vmrun)) { $vmrun = "C:\Program Files\VMware\VMware Workstation\vmrun.exe" }

function Invoke-Vmrun([string]$argStr, [int]$timeoutMs = 25000) {
    $combined = ""
    for ($try = 1; $try -le 5; $try++) {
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
        Start-Sleep -Milliseconds 2000
    }
    return $combined
}

$running = Invoke-Vmrun "-T ws list"
$vmWeb3 = ($running -split "`r?`n" | Where-Object { $_ -match 'VM WEB 3\.vmx$' } | Select-Object -First 1)
if (-not $vmWeb3) { Write-Output "[ERR] VM WEB 3 tidak menyala."; exit 1 }
$vmWeb3 = $vmWeb3.Trim()

# Use Shared Folder directly (C:\Users\BC 3\Documents\VMwareBot\queue <-> Z:\Documents\VMwareBot\queue)!
$sharedHostDir = "C:\Users\BC 3\Documents\VMwareBot\queue\_diag_tmp"
$sharedGuestDir = "Z:\Documents\VMwareBot\queue\_diag_tmp"
New-Item -ItemType Directory -Path $sharedHostDir -Force | Out-Null

try {
    # TEST A: Exact VMQueueAgent v3.9.11 Excel COM (Visible=True, NO UserControl, exit script -> check if EXCEL.EXE dies!)
    $vbsA = @"
On Error Resume Next
Set sh = CreateObject("WScript.Shell")
Set fso = CreateObject("Scripting.FileSystemObject")
Set out = fso.CreateTextFile("$sharedGuestDir\probe_a.txt", True)
out.WriteLine "FontSmoothing=" & sh.RegRead("HKCU\Control Panel\Desktop\FontSmoothing")
out.WriteLine "FontSmoothingType=" & sh.RegRead("HKCU\Control Panel\Desktop\FontSmoothingType")
out.WriteLine "FontSmoothingGamma=" & sh.RegRead("HKCU\Control Panel\Desktop\FontSmoothingGamma")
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
  out.WriteLine "Excel_UserControl_Default=" & xl.UserControl
  out.WriteLine "ActiveWindow_Caption=" & xl.ActiveWindow.Caption
  out.WriteLine "ActiveWindow_Zoom=" & xl.ActiveWindow.Zoom
  out.WriteLine "ActiveCell=" & xl.ActiveCell.Address
  Set ws = wb.Worksheets(1)
  out.WriteLine "D1=" & ws.Range("D1").Value & " Font=" & ws.Range("D1").Font.Name & " Size=" & ws.Range("D1").Font.Size & " HAlign=" & ws.Range("D1").HorizontalAlignment
  out.WriteLine "D2=" & ws.Range("D2").Value & " Font=" & ws.Range("D2").Font.Name & " Size=" & ws.Range("D2").Font.Size & " HAlign=" & ws.Range("D2").HorizontalAlignment
  ws.Range("F1").Select
  out.WriteLine "ActiveCell_AfterF1=" & xl.ActiveCell.Address
  Set ws = Nothing
  Set wb = Nothing
  Set xl = Nothing
End If
out.Close
"@
    $batA = "@echo off`r`ncscript.exe //nologo `"$sharedGuestDir\probe_a.vbs`" > `"$sharedGuestDir\bat_a.log`" 2>&1`r`n"
    [System.IO.File]::WriteAllText((Join-Path $sharedHostDir "probe_a.vbs"), $vbsA, [System.Text.Encoding]::ASCII)
    [System.IO.File]::WriteAllText((Join-Path $sharedHostDir "run_a.bat"), $batA, [System.Text.Encoding]::ASCII)

    Write-Output "Run Test A (COM without UserControl=True):"
    Write-Output (Invoke-Vmrun ('-T ws -gu Administrator -gp "" runProgramInGuest "' + $vmWeb3 + '" -noWait -interactive "' + $sharedGuestDir + '\run_a.bat"'))
    Start-Sleep -Seconds 6

    if (Test-Path (Join-Path $sharedHostDir "probe_a.txt")) {
        Write-Output "=== [TEST A: probe_a.txt] ==="
        Get-Content -LiteralPath (Join-Path $sharedHostDir "probe_a.txt") | ForEach-Object { Write-Output "  $_" }
    } else {
        Write-Output "[WARN] probe_a.txt missing! bat_a.log:"
        if (Test-Path (Join-Path $sharedHostDir "bat_a.log")) { Get-Content -LiteralPath (Join-Path $sharedHostDir "bat_a.log") }
    }

    $procsA = Invoke-Vmrun ('-T ws -gu Administrator -gp "" listProcessesInGuest "' + $vmWeb3 + '"')
    $xlA = ($procsA -split "`r?`n" | Where-Object { $_ -match 'EXCEL\.EXE' })
    Write-Output "=== [TEST A] EXCEL.EXE alive after COM release (NO UserControl): $($xlA -join '; ') ==="

    # If Excel died after Test A, launch id_PB.xlsx cleanly via Shell open!
    if (-not $xlA) {
        Write-Output "=== [TEST B] Excel DIED on COM release! Opening id_PB.xlsx via Shell start /MAX... ==="
        $batB = "@echo off`r`nstart `"`" /MAX `"C:\ID\id_PB.xlsx`"`r`n"
        [System.IO.File]::WriteAllText((Join-Path $sharedHostDir "run_b.bat"), $batB, [System.Text.Encoding]::ASCII)
        Write-Output (Invoke-Vmrun ('-T ws -gu Administrator -gp "" runProgramInGuest "' + $vmWeb3 + '" -noWait -interactive "' + $sharedGuestDir + '\run_b.bat"'))
        Start-Sleep -Seconds 6
    } else {
        Write-Output "=== [TEST A] Excel STAYED ALIVE! Capturing its exact screen... ==="
    }

    # Capture lossless PNG screenshot!
    $capPng = Join-Path $sharedHostDir "vmweb3_excel3.png"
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
        $nearHits = @()
        $w = $bmp.Width; $h = $bmp.Height; $st = $bd.Stride
        for ($y = 0; $y -le ($h - $nh); $y++) {
            for ($x = 0; $x -le ($w - $nw); $x++) {
                $p6 = $y * $st + ($x + 6) * 4
                $r6 = $buf[$p6+2]; $g6 = $buf[$p6+1]; $b6 = $buf[$p6]
                if ([Math]::Abs($r6 - 0x55) -gt 45 -or [Math]::Abs($g6 - 0x2B) -gt 45 -or [Math]::Abs($b6 - 0x80) -gt 45) { continue }
                $maxDiff = 0
                for ($ny = 0; $ny -lt $nh -and $maxDiff -le 45; $ny++) {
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
                elseif ($maxDiff -le 45) { $nearHits += "($x,$y,diff=$maxDiff)" }
            }
        }
        Write-Output "=== Pixel Match Result for ChP-CNP 'arta' 35x2 BMP ==="
        Write-Output "  EXACT (tol=0) hits: $($exactHits.Count) -> $(($exactHits | Select-Object -First 10) -join ', ')"
        Write-Output "  NEAR  (tol<=45) hits: $($nearHits.Count) -> $(($nearHits | Select-Object -First 10) -join ', ')"

        # Encode resized JPEG (900x675 q65) so we can visually inspect!
        $thumb = New-Object System.Drawing.Bitmap(900, 675)
        $g = [System.Drawing.Graphics]::FromImage($thumb)
        $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
        $g.DrawImage($bmp, 0, 0, 900, 675)
        $g.Dispose()
        $ms = New-Object System.IO.MemoryStream
        $enc = [System.Drawing.Imaging.ImageCodecInfo]::GetImageEncoders() | Where-Object { $_.MimeType -eq 'image/jpeg' } | Select-Object -First 1
        $ep = New-Object System.Drawing.Imaging.EncoderParameters(1)
        $ep.Param[0] = New-Object System.Drawing.Imaging.EncoderParameter([System.Drawing.Imaging.Encoder]::Quality, 65L)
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
    $batClose = "@echo off`r`ntaskkill /IM EXCEL.EXE >nul 2>&1`r`n"
    [System.IO.File]::WriteAllText((Join-Path $sharedHostDir "close_xl.bat"), $batClose, [System.Text.Encoding]::ASCII)
    Invoke-Vmrun ('-T ws -gu Administrator -gp "" runProgramInGuest "' + $vmWeb3 + '" -noWait -interactive "' + $sharedGuestDir + '\close_xl.bat"') | Out-Null
    Start-Sleep -Seconds 2
} finally {
    Remove-Item -LiteralPath $sharedHostDir -Recurse -Force -ErrorAction SilentlyContinue
}
Write-Output "=== DIAG_VMWEB3_EXCEL_LIVE v3 END ==="
