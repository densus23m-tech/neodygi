$ErrorActionPreference = 'Continue'
Write-Output "=== DIAG_TRACE_CHPCNP_VMWEB3 START ($(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')) ==="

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
    # Guest tracer (C# compiled? No, VBS + PowerShell inside Win7? Let's use pure VBS + batch so it works 100% on Win7!)
    # Step 1: Backup C:\ID\id_PB.xlsx, write 1 HARMLESS dummy row via Excel COM (EXACT replica of VMQueueAgent v3.9.11!),
    # wait 2.5s, launch ChP-CNP.lnk, then log state every 1.5s for 18s!
    $tracePsGuest = @'
$ErrorActionPreference = 'Continue'
$logPath = "Z:\Documents\VMwareBot\queue\_trace_tmp\guest_trace.txt"
function Log([string]$m) {
    $line = "[{0}] {1}" -f (Get-Date -Format 'HH:mm:ss.fff'), $m
    Add-Content -Path $logPath -Value $line -Encoding UTF8
}

Add-Type @"
using System;
using System.Text;
using System.Collections.Generic;
using System.Runtime.InteropServices;
public static class WinProbe {
    public delegate bool EnumProc(IntPtr hWnd, IntPtr lParam);
    [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc lpEnumFunc, IntPtr lParam);
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr hWnd);
    [DllImport("user32.dll", CharSet=CharSet.Auto)] public static extern int GetWindowText(IntPtr hWnd, StringBuilder sb, int max);
    [DllImport("user32.dll", CharSet=CharSet.Auto)] public static extern int GetClassName(IntPtr hWnd, StringBuilder sb, int max);
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] public static extern bool EnumChildWindows(IntPtr hWnd, EnumProc lpEnumFunc, IntPtr lParam);
    public static string DumpVisible() {
        var fg = GetForegroundWindow();
        var sb = new StringBuilder();
        EnumWindows((h, l) => {
            if (!IsWindowVisible(h)) return true;
            var t = new StringBuilder(256); GetWindowText(h, t, 256);
            var c = new StringBuilder(128); GetClassName(h, c, 128);
            string ts = t.ToString().Trim(), cs = c.ToString().Trim();
            if (ts.Length == 0 && cs != "#32770") return true;
            string mark = (h == fg) ? "*FG*" : "    ";
            sb.AppendFormat("{0} [{1}] {2}", mark, cs, ts);
            if (cs == "#32770") {
                var childTxt = new StringBuilder();
                EnumChildWindows(h, (ch, cl) => {
                    var ct = new StringBuilder(256); GetWindowText(ch, ct, 256);
                    string s = ct.ToString().Trim();
                    if (s.Length > 0) childTxt.Append(" | ").Append(s.Replace("\r"," ").Replace("\n"," "));
                    return true;
                }, IntPtr.Zero);
                sb.Append(" => BODY:").Append(childTxt.ToString());
            }
            sb.AppendLine();
            return true;
        }, IntPtr.Zero);
        return sb.ToString();
    }
}
"@

Log "START GUEST TRACE"
Copy-Item "C:\ID\id_PB.xlsx" "C:\ID\id_PB.xlsx.bak_trace" -Force

# Kill existing processes exactly like VMQueueAgent
foreach ($pn in @("MacroRecorder","MacroRecorder64","EXCEL","chrome")) {
    Get-Process -Name $pn -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
}
Start-Sleep -Milliseconds 1000

# Replicate WriteIdPbExcelViaCom EXACTLY (WITHOUT UserControl=True, WITH ReleaseComObject + GC.Collect!)
Log "Calling Excel COM write (exact VMQueueAgent v3.9.11 replica)..."
$xl = New-Object -ComObject Excel.Application
$xl.Visible = $true
$xl.DisplayAlerts = $false
try { $xl.WindowState = -4137 } catch {}
$wb = $xl.Workbooks.Open("C:\ID\id_PB.xlsx")
$ws = $wb.Worksheets.Item(1)
$ws.Range("A1:L500").ClearContents() | Out-Null
$ws.Cells.Item(1,1).NumberFormat = "@"; $ws.Cells.Item(1,1).Value2 = "zz_dummy_test_001"
$ws.Cells.Item(1,2).NumberFormat = "@"; $ws.Cells.Item(1,2).Value2 = "DummyPw12345"
$ws.Cells.Item(1,3).NumberFormat = "@"; $ws.Cells.Item(1,3).Value2 = "DummyNew54321"
$ws.Cells.Item(1,4).Value2 = "arta"
$ws.Range("F1").Select() | Out-Null
$wb.Save()
[System.Runtime.InteropServices.Marshal]::ReleaseComObject($ws) | Out-Null
[System.Runtime.InteropServices.Marshal]::ReleaseComObject($wb) | Out-Null
[System.Runtime.InteropServices.Marshal]::ReleaseComObject($xl) | Out-Null
$ws = $null; $wb = $null; $xl = $null
[GC]::Collect(); [GC]::WaitForPendingFinalizers()

Log "After COM Release+GC: EXCEL procs = $((Get-Process EXCEL -ErrorAction SilentlyContinue).Count)"
Log "Visible windows after COM Release:`n$([WinProbe]::DumpVisible())"
Start-Sleep -Milliseconds 2500

Log "Launching ChP-CNP.lnk..."
Start-Process "C:\Users\Administrator\Desktop\ChP-CNP.lnk"

for ($step = 1; $step -le 12; $step++) {
    Start-Sleep -Milliseconds 1500
    $ssc = (Get-ChildItem "C:\Ssc" -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Name) -join ","
    $procs = (Get-Process | Where-Object { $_.ProcessName -match 'EXCEL|Macro|chrome' } | ForEach-Object { "$($_.ProcessName)($($_.Id))" }) -join ","
    $clip = ""
    try {
        Add-Type -AssemblyName System.Windows.Forms
        $clip = [System.Windows.Forms.Clipboard]::GetText()
    } catch {}
    $wins = [WinProbe]::DumpVisible()
    Log "--- T+$($step*1.5)s | Procs=[$procs] | Ssc=[$ssc] | Clip=[$clip] ---`n$wins"
    if ($wins -match 'S E L E S A I|tidak ditemukan|Breakpoint|Error') {
        Log "STOP SIGNAL / POPUP DETECTED AT T+$($step*1.5)s -> pausing 2s for host capture then cleanup!"
        Start-Sleep -Seconds 3
        break
    }
}

# Cleanup & restore original id_PB.xlsx
foreach ($pn in @("MacroRecorder","MacroRecorder64","EXCEL","chrome")) {
    Get-Process -Name $pn -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
}
Start-Sleep -Milliseconds 800
if (Test-Path "C:\ID\id_PB.xlsx.bak_trace") {
    Move-Item "C:\ID\id_PB.xlsx.bak_trace" "C:\ID\id_PB.xlsx" -Force
}
Log "END GUEST TRACE (restored id_PB.xlsx)"
'@
    [System.IO.File]::WriteAllText((Join-Path $sharedHostDir "guest_trace.ps1"), $tracePsGuest, [System.Text.Encoding]::UTF8)
    $batRun = "@echo off`r`npowershell.exe -NoProfile -ExecutionPolicy Bypass -STA -File `"$sharedGuestDir\guest_trace.ps1`" > `"$sharedGuestDir\guest_ps_err.txt`" 2>&1`r`n"
    [System.IO.File]::WriteAllText((Join-Path $sharedHostDir "run_trace.bat"), $batRun, [System.Text.Encoding]::ASCII)

    Write-Output "Launching guest trace on VM WEB 3..."
    Write-Output (Invoke-Vmrun ('-T ws -gu Administrator -gp "" runProgramInGuest "' + $vmWeb3 + '" -noWait -interactive "' + $sharedGuestDir + '\run_trace.bat"'))

    # Capture 2 live screenshots from Host at T+6s and T+11s while ChP-CNP is executing!
    Start-Sleep -Seconds 6
    $cap1 = Join-Path $sharedHostDir "cap_t6.png"
    Invoke-Vmrun ('-T ws -gu Administrator -gp "" captureScreen "' + $vmWeb3 + '" "' + $cap1 + '"') 15000 | Out-Null
    Start-Sleep -Seconds 6
    $cap2 = Join-Path $sharedHostDir "cap_t12.png"
    Invoke-Vmrun ('-T ws -gu Administrator -gp "" captureScreen "' + $vmWeb3 + '" "' + $cap2 + '"') 15000 | Out-Null

    # Wait until END GUEST TRACE (max 25s)
    for ($w = 0; $w -lt 15; $w++) {
        $gt = Join-Path $sharedHostDir "guest_trace.txt"
        if ((Test-Path $gt) -and ((Get-Content -LiteralPath $gt -Raw) -match 'END GUEST TRACE')) { break }
        Start-Sleep -Seconds 2
    }

    Write-Output "=== [guest_ps_err.txt] ==="
    if (Test-Path (Join-Path $sharedHostDir "guest_ps_err.txt")) {
        Get-Content -LiteralPath (Join-Path $sharedHostDir "guest_ps_err.txt") | ForEach-Object { Write-Output "  $_" }
    }
    Write-Output "=== [guest_trace.txt] ==="
    if (Test-Path (Join-Path $sharedHostDir "guest_trace.txt")) {
        Get-Content -LiteralPath (Join-Path $sharedHostDir "guest_trace.txt") | ForEach-Object { Write-Output $_ }
    }

    # Encode cap_t6 or cap_t12 to JPEG base64 so we can see exact screen at T+12s!
    Add-Type -AssemblyName System.Drawing
    foreach ($tag in @("cap_t6", "cap_t12")) {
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
            $ep.Param[0] = New-Object System.Drawing.Imaging.EncoderParameter([System.Drawing.Imaging.Encoder]::Quality, 50L)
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
Write-Output "=== DIAG_TRACE_CHPCNP_VMWEB3 END ==="
