$ErrorActionPreference = 'Continue'
Write-Output "=== DIAG_FULL_DUMMY_RUN START ($(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')) ==="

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

$sharedHostDir = "C:\Users\BC 3\Documents\VMwareBot\queue\_fulltest_tmp"
$sharedGuestDir = "Z:\Documents\VMwareBot\queue\_fulltest_tmp"
New-Item -ItemType Directory -Path $sharedHostDir -Force | Out-Null

try {
    # 1. Also compile a tiny C# test exe on Host (AnyCPU .NET 4.0) that runs the EXACT C# WriteIdPbExcelViaCom from VMQueueAgent v3.9.11
    #    so we see if C# Marshal.ReleaseComObject + GC.Collect kills Excel on Win7 Office 2007!
    $csc = "C:\Windows\Microsoft.NET\Framework\v4.0.30319\csc.exe"
    $csPath = Join-Path $sharedHostDir "ComTest.cs"
    $exePath = Join-Path $sharedHostDir "ComTest.exe"
    $csCode = @'
using System;
using System.Diagnostics;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Threading;

class ComTest {
    static void Main() {
        object excelApp = null, workbooks = null, wb = null, sheets = null, ws = null;
        try {
            Type excelType = Type.GetTypeFromProgID("Excel.Application");
            excelApp = Activator.CreateInstance(excelType);
            excelType.InvokeMember("Visible", BindingFlags.SetProperty, null, excelApp, new object[] { true });
            excelType.InvokeMember("DisplayAlerts", BindingFlags.SetProperty, null, excelApp, new object[] { false });
            try { excelType.InvokeMember("WindowState", BindingFlags.SetProperty, null, excelApp, new object[] { -4137 }); } catch {}
            workbooks = excelType.InvokeMember("Workbooks", BindingFlags.GetProperty, null, excelApp, null);
            wb = workbooks.GetType().InvokeMember("Open", BindingFlags.InvokeMethod, null, workbooks, new object[] { @"C:\ID\id_PB.xlsx" });
            sheets = wb.GetType().InvokeMember("Worksheets", BindingFlags.GetProperty, null, wb, null);
            ws = sheets.GetType().InvokeMember("Item", BindingFlags.GetProperty, null, sheets, new object[] { 1 });
            object cr = ws.GetType().InvokeMember("Range", BindingFlags.GetProperty, null, ws, new object[] { "A1:L500" });
            cr.GetType().InvokeMember("ClearContents", BindingFlags.InvokeMethod, null, cr, null);
            Marshal.ReleaseComObject(cr);
            object cells = ws.GetType().InvokeMember("Cells", BindingFlags.GetProperty, null, ws, null);
            SetTxt(cells, 1, 1, "zz_dummy_test_001");
            SetTxt(cells, 1, 2, "DummyPw12345");
            SetTxt(cells, 1, 3, "DummyNew54321");
            object cd = cells.GetType().InvokeMember("Item", BindingFlags.GetProperty, null, cells, new object[] { 1, 4 });
            cd.GetType().InvokeMember("Value2", BindingFlags.SetProperty, null, cd, new object[] { "arta" });
            Marshal.ReleaseComObject(cd);
            Marshal.ReleaseComObject(cells);
            object f1 = ws.GetType().InvokeMember("Range", BindingFlags.GetProperty, null, ws, new object[] { "F1" });
            f1.GetType().InvokeMember("Select", BindingFlags.InvokeMethod, null, f1, null);
            Marshal.ReleaseComObject(f1);
            wb.GetType().InvokeMember("Save", BindingFlags.InvokeMethod, null, wb, null);
            Console.WriteLine("COM_WRITE_OK ActiveCell=" + excelType.InvokeMember("ActiveCell", BindingFlags.GetProperty, null, excelApp, null));
            Console.WriteLine("COM_USERCONTROL=" + excelType.InvokeMember("UserControl", BindingFlags.GetProperty, null, excelApp, null));
        } catch (Exception ex) {
            Console.WriteLine("COM_ERR=" + ex.ToString());
        } finally {
            try { if (ws != null) Marshal.ReleaseComObject(ws); } catch {}
            try { if (sheets != null) Marshal.ReleaseComObject(sheets); } catch {}
            try { if (wb != null) Marshal.ReleaseComObject(wb); } catch {}
            try { if (workbooks != null) Marshal.ReleaseComObject(workbooks); } catch {}
            try { if (excelApp != null) Marshal.ReleaseComObject(excelApp); } catch {}
            GC.Collect();
            GC.WaitForPendingFinalizers();
        }
        Thread.Sleep(1500);
        Console.WriteLine("EXCEL_PROCS_AFTER_RELEASE=" + Process.GetProcessesByName("EXCEL").Length);
    }
    static void SetTxt(object cells, int r, int c, string v) {
        object cell = cells.GetType().InvokeMember("Item", BindingFlags.GetProperty, null, cells, new object[] { r, c });
        cell.GetType().InvokeMember("NumberFormat", BindingFlags.SetProperty, null, cell, new object[] { "@" });
        cell.GetType().InvokeMember("Value2", BindingFlags.SetProperty, null, cell, new object[] { v });
        Marshal.ReleaseComObject(cell);
    }
}
'@
    [System.IO.File]::WriteAllText($csPath, $csCode, [System.Text.Encoding]::ASCII)
    & $csc /nologo /out:"$exePath" "$csPath" 2>&1 | ForEach-Object { Write-Output "csc: $_" }

    # 2. Guest VBS: backup id_PB.xlsx, kill procs, run ComTest.exe, check EXCEL alive, launch ChP-CNP.lnk, monitor for 45s until D1 changes or S E L E S A I!
    $vbs = @"
On Error Resume Next
Set sh = CreateObject("WScript.Shell")
Set fso = CreateObject("Scripting.FileSystemObject")
Set wmi = GetObject("winmgmts:\\.\root\cimv2")
Set log = fso.CreateTextFile("$sharedGuestDir\full_trace.txt", True)

Sub LogLine(m)
  log.WriteLine "[" & Time & "] " & m
End Sub

Function ListSsc()
  Dim s, f
  s = ""
  For Each f In fso.GetFolder("C:\Ssc").Files
    If s <> "" Then s = s & ","
    s = s & f.Name
  Next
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

LogLine "START FULL DUMMY TEST"
fso.CopyFile "C:\ID\id_PB.xlsx", "C:\ID\id_PB.xlsx.bak_full", True
sh.Run "taskkill /F /IM MacroRecorder.exe /IM MacroRecorder64.exe /IM EXCEL.EXE /IM chrome.exe", 0, True
WScript.Sleep 1000

LogLine "Running C# ComTest.exe (exact VMQueueAgent v3.9.11 WriteIdPbExcelViaCom)..."
sh.Run "cmd /c """"$sharedGuestDir\ComTest.exe"" > ""$sharedGuestDir\comtest_out.txt"" 2>&1""", 0, True
WScript.Sleep 1000
LogLine "After ComTest.exe -> Procs=[" & ListProcs() & "]"

LogLine "Launching ChP-CNP.lnk..."
sh.Run """C:\Users\Administrator\Desktop\ChP-CNP.lnk""", 1, False

Dim stepIdx
For stepIdx = 1 To 22
  WScript.Sleep 2000
  LogLine "T+" & (stepIdx * 2) & "s | Procs=[" & ListProcs() & "] | Ssc=[" & ListSsc() & "] | Clip=[" & GetClip() & "]"
Next

' Read D1 result from C:\ID\id_PB.xlsx after stopping macro
sh.Run "taskkill /F /IM MacroRecorder.exe /IM MacroRecorder64.exe /IM chrome.exe", 0, True
WScript.Sleep 1000
sh.Run "taskkill /F /IM EXCEL.EXE", 0, True
WScript.Sleep 1000

Set xl2 = CreateObject("Excel.Application")
xl2.Visible = False
xl2.DisplayAlerts = False
Set wb2 = xl2.Workbooks.Open("C:\ID\id_PB.xlsx", 0, True)
Set ws2 = wb2.Worksheets(1)
LogLine "FINAL EXCEL ROW 1: A1=[" & ws2.Cells(1,1).Text & "] B1=[" & ws2.Cells(1,2).Text & "] C1=[" & ws2.Cells(1,3).Text & "] D1=[" & ws2.Cells(1,4).Text & "] E1=[" & ws2.Cells(1,5).Text & "] F1=[" & ws2.Cells(1,6).Text & "]"
wb2.Close False
xl2.Quit
Set ws2 = Nothing: Set wb2 = Nothing: Set xl2 = Nothing

If fso.FileExists("C:\ID\id_PB.xlsx.bak_full") Then
  fso.CopyFile "C:\ID\id_PB.xlsx.bak_full", "C:\ID\id_PB.xlsx", True
  fso.DeleteFile "C:\ID\id_PB.xlsx.bak_full", True
End If
LogLine "END FULL DUMMY TEST (restored id_PB.xlsx)"
log.Close
"@
    [System.IO.File]::WriteAllText((Join-Path $sharedHostDir "full_test.vbs"), $vbs, [System.Text.Encoding]::ASCII)
    $bat = "@echo off`r`ncscript.exe //nologo `"$sharedGuestDir\full_test.vbs`" > `"$sharedGuestDir\vbs_err.txt`" 2>&1`r`n"
    [System.IO.File]::WriteAllText((Join-Path $sharedHostDir "run_full.bat"), $bat, [System.Text.Encoding]::ASCII)

    Write-Output "Launching run_full.bat on VM WEB 3..."
    Write-Output (Invoke-Vmrun ('-T ws -gu Administrator -gp "" runProgramInGuest "' + $vmWeb3 + '" -noWait -interactive "' + $sharedGuestDir + '\run_full.bat"'))

    # Wait until END FULL DUMMY TEST (max 70s), taking 1 screenshot at T+28s saved to Host C:\Users\BC 3\Documents\VMwareBot\queue\last_fulltest_t28.png
    Start-Sleep -Seconds 28
    $capPath = Join-Path $sharedHostDir "t28.png"
    Invoke-Vmrun ('-T ws -gu Administrator -gp "" captureScreen "' + $vmWeb3 + '" "' + $capPath + '"') 15000 | Out-Null

    for ($w = 0; $w -lt 25; $w++) {
        $ft = Join-Path $sharedHostDir "full_trace.txt"
        if ((Test-Path $ft) -and ((Get-Content -LiteralPath $ft -Raw) -match 'END FULL DUMMY TEST')) { break }
        Start-Sleep -Seconds 2
    }

    Write-Output "=== [comtest_out.txt] ==="
    if (Test-Path (Join-Path $sharedHostDir "comtest_out.txt")) { Get-Content -LiteralPath (Join-Path $sharedHostDir "comtest_out.txt") | ForEach-Object { Write-Output "  $_" } }
    Write-Output "=== [vbs_err.txt] ==="
    if (Test-Path (Join-Path $sharedHostDir "vbs_err.txt")) { Get-Content -LiteralPath (Join-Path $sharedHostDir "vbs_err.txt") | ForEach-Object { Write-Output "  $_" } }
    Write-Output "=== [full_trace.txt] ==="
    if (Test-Path (Join-Path $sharedHostDir "full_trace.txt")) { Get-Content -LiteralPath (Join-Path $sharedHostDir "full_trace.txt") | ForEach-Object { Write-Output "  $_" } }

    # 1 compact 640x480 q45 JPEG (~12KB, never overflows 64KB log!)
    if (Test-Path $capPath) {
        Add-Type -AssemblyName System.Drawing
        $bmp = New-Object System.Drawing.Bitmap($capPath)
        $thumb = New-Object System.Drawing.Bitmap(640, 480)
        $g = [System.Drawing.Graphics]::FromImage($thumb)
        $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
        $g.DrawImage($bmp, 0, 0, 640, 480)
        $g.Dispose(); $bmp.Dispose()
        $ms = New-Object System.IO.MemoryStream
        $enc = [System.Drawing.Imaging.ImageCodecInfo]::GetImageEncoders() | Where-Object { $_.MimeType -eq 'image/jpeg' } | Select-Object -First 1
        $ep = New-Object System.Drawing.Imaging.EncoderParameters(1)
        $ep.Param[0] = New-Object System.Drawing.Imaging.EncoderParameter([System.Drawing.Imaging.Encoder]::Quality, 45L)
        $thumb.Save($ms, $enc, $ep); $thumb.Dispose()
        $b64 = [Convert]::ToBase64String($ms.ToArray()); $ms.Dispose()
        Write-Output "=== T28_B64_START ($($b64.Length)) ==="
        Write-Output $b64
        Write-Output "=== T28_B64_END ==="
    }
} finally {
    Remove-Item -LiteralPath $sharedHostDir -Recurse -Force -ErrorAction SilentlyContinue
}
Write-Output "=== DIAG_FULL_DUMMY_RUN END ==="
