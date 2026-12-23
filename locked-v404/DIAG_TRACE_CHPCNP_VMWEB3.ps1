$ErrorActionPreference = 'Continue'
Write-Output "=== DIAG_TRACE_CHPCNP_VMWEB3 v2 (VBS) START ($(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')) ==="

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
        if ($combined -notmatch 'Unable to connect to host') { return $combined }
        Start-Sleep -Milliseconds 1500
    }
    return $combined
}

$running = Invoke-Vmrun "-T ws list"
$vmWeb3 = ($running -split "`r?`n" | Where-Object { $_ -match 'VM WEB 3\.vmx$' } | Select-Object -First 1)
if (-not $vmWeb3) { Write-Output "[ERR] VM WEB 3 tidak menyala."; exit 1 }
$vmWeb3 = $vmWeb3.Trim()

$sharedHostDir = "C:\Users\BC 3\Documents\VMwareBot\queue\_trace_tmp"
$sharedGuestDir = "Z:\Documents\VMwareBot\queue\_trace_tmp"
New-Item -ItemType Directory -Path $sharedHostDir -Force | Out-Null

try {
    $vbsTrace = @"
On Error Resume Next
Set sh = CreateObject("WScript.Shell")
Set fso = CreateObject("Scripting.FileSystemObject")
Set wmi = GetObject("winmgmts:\\.\root\cimv2")
Set log = fso.CreateTextFile("$sharedGuestDir\guest_trace.txt", True)

Sub LogLine(m)
  log.WriteLine "[" & Time & "] " & m
End Sub

Function ListSsc()
  Dim s, f
  s = ""
  If fso.FolderExists("C:\Ssc") Then
    For Each f In fso.GetFolder("C:\Ssc").Files
      If s <> "" Then s = s & ","
      s = s & f.Name
    Next
  End If
  ListSsc = s
End Function

Function ListProcs()
  Dim s, p, n
  s = ""
  For Each p In wmi.ExecQuery("Select Name, ProcessId from Win32_Process")
    n = LCase(p.Name)
    If InStr(n, "excel") > 0 Or InStr(n, "macro") > 0 Or InStr(n, "chrome") > 0 Then
      If s <> "" Then s = s & ","
      s = s & p.Name & "(" & p.ProcessId & ")"
    End If
  Next
  ListProcs = s
End Function

Function GetClip()
  On Error Resume Next
  Dim hf, t
  Set hf = CreateObject("htmlfile")
  t = hf.ParentWindow.ClipboardData.GetData("text")
  If IsNull(t) Then t = ""
  GetClip = Replace(Replace(CStr(t), vbCr, ""), vbLf, "")
End Function

LogLine "START VBS TRACE"
fso.CopyFile "C:\ID\id_PB.xlsx", "C:\ID\id_PB.xlsx.bak_trace", True

sh.Run "taskkill /F /IM MacroRecorder.exe /IM MacroRecorder64.exe /IM EXCEL.EXE /IM chrome.exe", 0, True
WScript.Sleep 1000

LogLine "Opening Excel COM (exact VMQueueAgent replica)..."
Set xl = CreateObject("Excel.Application")
xl.Visible = True
xl.DisplayAlerts = False
xl.WindowState = -4137
Set wb = xl.Workbooks.Open("C:\ID\id_PB.xlsx")
Set ws = wb.Worksheets(1)
ws.Range("A1:L500").ClearContents
ws.Cells(1, 1).NumberFormat = "@"
ws.Cells(1, 1).Value2 = "zz_dummy_test_001"
ws.Cells(1, 2).NumberFormat = "@"
ws.Cells(1, 2).Value2 = "DummyPw12345"
ws.Cells(1, 3).NumberFormat = "@"
ws.Cells(1, 3).Value2 = "DummyNew54321"
ws.Cells(1, 4).Value2 = "arta"
ws.Range("F1").Select
wb.Save
LogLine "Excel saved! ActiveCell=" & xl.ActiveCell.Address & " Caption=" & xl.Caption & " UserControl=" & xl.UserControl
Set ws = Nothing
Set wb = Nothing
Set xl = Nothing

WScript.Sleep 2500
LogLine "After 2.5s sleep -> Procs=[" & ListProcs() & "] Ssc=[" & ListSsc() & "]"

LogLine "Launching ChP-CNP.lnk..."
sh.Run """C:\Users\Administrator\Desktop\ChP-CNP.lnk""", 1, False

Dim stepIdx
For stepIdx = 1 To 12
  WScript.Sleep 1500
  LogLine "T+" & (stepIdx * 1.5) & "s | Procs=[" & ListProcs() & "] | Ssc=[" & ListSsc() & "] | Clip=[" & GetClip() & "]"
Next

LogLine "Cleaning up & restoring id_PB.xlsx..."
sh.Run "taskkill /F /IM MacroRecorder.exe /IM MacroRecorder64.exe /IM EXCEL.EXE /IM chrome.exe", 0, True
WScript.Sleep 1000
If fso.FileExists("C:\ID\id_PB.xlsx.bak_trace") Then
  fso.CopyFile "C:\ID\id_PB.xlsx.bak_trace", "C:\ID\id_PB.xlsx", True
  fso.DeleteFile "C:\ID\id_PB.xlsx.bak_trace", True
End If
LogLine "END VBS TRACE"
log.Close
"@
    [System.IO.File]::WriteAllText((Join-Path $sharedHostDir "guest_trace.vbs"), $vbsTrace, [System.Text.Encoding]::ASCII)
    $batRun = "@echo off`r`ncscript.exe //nologo `"$sharedGuestDir\guest_trace.vbs`" > `"$sharedGuestDir\guest_vbs_err.txt`" 2>&1`r`n"
    [System.IO.File]::WriteAllText((Join-Path $sharedHostDir "run_trace.bat"), $batRun, [System.Text.Encoding]::ASCII)

    Write-Output "Launching VBS guest trace on VM WEB 3..."
    Write-Output (Invoke-Vmrun ('-T ws -gu Administrator -gp "" runProgramInGuest "' + $vmWeb3 + '" -noWait -interactive "' + $sharedGuestDir + '\run_trace.bat"'))

    # Capture 3 screenshots at T+6s, T+10s, T+15s!
    Start-Sleep -Seconds 6
    Invoke-Vmrun ('-T ws -gu Administrator -gp "" captureScreen "' + $vmWeb3 + '" "' + (Join-Path $sharedHostDir "cap_t6.png") + '"') 15000 | Out-Null
    Start-Sleep -Seconds 4
    Invoke-Vmrun ('-T ws -gu Administrator -gp "" captureScreen "' + $vmWeb3 + '" "' + (Join-Path $sharedHostDir "cap_t10.png") + '"') 15000 | Out-Null
    Start-Sleep -Seconds 5
    Invoke-Vmrun ('-T ws -gu Administrator -gp "" captureScreen "' + $vmWeb3 + '" "' + (Join-Path $sharedHostDir "cap_t15.png") + '"') 15000 | Out-Null

    for ($w = 0; $w -lt 15; $w++) {
        $gt = Join-Path $sharedHostDir "guest_trace.txt"
        if ((Test-Path $gt) -and ((Get-Content -LiteralPath $gt -Raw) -match 'END VBS TRACE')) { break }
        Start-Sleep -Seconds 2
    }

    Write-Output "=== [guest_vbs_err.txt] ==="
    if (Test-Path (Join-Path $sharedHostDir "guest_vbs_err.txt")) {
        Get-Content -LiteralPath (Join-Path $sharedHostDir "guest_vbs_err.txt") | ForEach-Object { Write-Output "  $_" }
    }
    Write-Output "=== [guest_trace.txt] ==="
    if (Test-Path (Join-Path $sharedHostDir "guest_trace.txt")) {
        Get-Content -LiteralPath (Join-Path $sharedHostDir "guest_trace.txt") | ForEach-Object { Write-Output $_ }
    }

    Add-Type -AssemblyName System.Drawing
    foreach ($tag in @("cap_t6", "cap_t10", "cap_t15")) {
        $cp = Join-Path $sharedHostDir ($tag + ".png")
        if (Test-Path $cp) {
            $bmp = New-Object System.Drawing.Bitmap($cp)
            $thumb = New-Object System.Drawing.Bitmap(800, 600)
            $g = [System.Drawing.Graphics]::FromImage($thumb)
            $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
            $g.DrawImage($bmp, 0, 0, 800, 600)
            $g.Dispose(); $bmp.Dispose()
            $ms = New-Object System.IO.MemoryStream
            $enc = [System.Drawing.Imaging.ImageCodecInfo]::GetImageEncoders() | Where-Object { $_.MimeType -eq 'image/jpeg' } | Select-Object -First 1
            $ep = New-Object System.Drawing.Imaging.EncoderParameters(1)
            $ep.Param[0] = New-Object System.Drawing.Imaging.EncoderParameter([System.Drawing.Imaging.Encoder]::Quality, 55L)
            $thumb.Save($ms, $enc, $ep); $thumb.Dispose()
            $b64 = [Convert]::ToBase64String($ms.ToArray()); $ms.Dispose()
            Write-Output "=== ${tag}_B64_START ($($b64.Length)) ==="
            Write-Output $b64
            Write-Output "=== ${tag}_B64_END ==="
        }
    }
} finally {
    Remove-Item -LiteralPath $sharedHostDir -Recurse -Force -ErrorAction SilentlyContinue
}
Write-Output "=== DIAG_TRACE_CHPCNP_VMWEB3 v2 END ==="
