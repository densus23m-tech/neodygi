<#
.SYNOPSIS
    DIAG_BC29_VM22_INSIDE.ps1 — 100% Read-Only inside-guest inspection of VM 22 on PC BC 29 (idpw.txt, agent log, LogPB, & resized screen capture).
#>
$ErrorActionPreference = "Continue"
function Log([string]$m) { [Console]::WriteLine($m) }

$docsDir = [Environment]::GetFolderPath("MyDocuments")
$vm22Vmx = Join-Path $docsDir "Virtual Machines\VM 22\VM 22.vmx"
$vmrun = "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe"
if (-not (Test-Path $vmrun)) { $vmrun = "C:\Program Files\VMware\VMware Workstation\vmrun.exe" }

$tmp = Join-Path $env:TEMP ("diag_vm22_" + (Get-Date -Format "HHmmss"))
New-Item -ItemType Directory -Path $tmp -Force | Out-Null

function Run-Vmrun([string]$argsStr, [int]$to = 12000) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $vmrun; $psi.Arguments = $argsStr
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $p = [System.Diagnostics.Process]::Start($psi)
    $tO = $p.StandardOutput.ReadToEndAsync(); $tE = $p.StandardError.ReadToEndAsync()
    $ex = $p.WaitForExit($to)
    if (-not $ex) { try { $p.Kill() } catch {} }
    $out = if ($ex) { ($tO.GetAwaiter().GetResult() + " " + $tE.GetAwaiter().GetResult()).Trim() } else { "TIMEOUT" }
    $ec = if ($ex) { $p.ExitCode } else { -99 }
    try { $p.Dispose() } catch {}
    return [PSCustomObject]@{ ExitCode=$ec; Out=$out }
}

Log "=== DIAG_BC29_VM22_INSIDE @ $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') ==="

# 1. Copy C:\ID\idpw.txt (mask password!)
$idFile = Join-Path $tmp "idpw.txt"
$r1 = Run-Vmrun "-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$vm22Vmx`" `"C:\ID\idpw.txt`" `"$idFile`""
Log "`n--- [1] C:\ID\idpw.txt (ec=$($r1.ExitCode)) ---"
if (Test-Path $idFile) {
    foreach ($l in (Get-Content $idFile -EA SilentlyContinue)) {
        # mask password (last token)
        $masked = $l -replace '(\S+)\s*$', '***'
        Log "  $masked"
    }
} else { Log "  ERR: $($r1.Out)" }

# 2. Copy C:\VMQueueAgent\agent.log (tail 40)
$agLog = Join-Path $tmp "agent.log"
$r2 = Run-Vmrun "-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$vm22Vmx`" `"C:\VMQueueAgent\agent.log`" `"$agLog`""
Log "`n--- [2] C:\VMQueueAgent\agent.log (ec=$($r2.ExitCode)) ---"
if (Test-Path $agLog) {
    foreach ($l in (Get-Content $agLog -Tail 40 -EA SilentlyContinue)) { Log "  $l" }
} else { Log "  ERR: $($r2.Out)" }

# 3. Copy C:\Ssc\LogPB.txt (tail 25)
$pbLog = Join-Path $tmp "LogPB.txt"
$r3 = Run-Vmrun "-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$vm22Vmx`" `"C:\Ssc\LogPB.txt`" `"$pbLog`""
Log "`n--- [3] C:\Ssc\LogPB.txt (ec=$($r3.ExitCode)) ---"
if (Test-Path $pbLog) {
    foreach ($l in (Get-Content $pbLog -Tail 25 -EA SilentlyContinue)) { Log "  $l" }
} else { Log "  ERR: $($r3.Out)" }

# 4. CaptureScreen of VM 22 -> compress to small JPEG -> Base64
$png = Join-Path $tmp "vm22.png"
$r4 = Run-Vmrun "-T ws -gu Administrator -gp `"`" captureScreen `"$vm22Vmx`" `"$png`"" 15000
Log "`n--- [4] captureScreen (ec=$($r4.ExitCode)) ---"
if (Test-Path $png) {
    Add-Type -AssemblyName System.Drawing
    $img = [System.Drawing.Image]::FromFile($png)
    $w = [Math]::Min(640, $img.Width)
    $h = [int][Math]::Round($img.Height * ($w / [double]$img.Width))
    $bmp = New-Object System.Drawing.Bitmap($w, $h)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.DrawImage($img, 0, 0, $w, $h)
    $g.Dispose(); $img.Dispose()
    $ms = New-Object System.IO.MemoryStream
    $enc = [System.Drawing.Imaging.ImageCodecInfo]::GetImageEncoders() | Where-Object { $_.MimeType -eq 'image/jpeg' } | Select-Object -First 1
    $ep = New-Object System.Drawing.Imaging.EncoderParameters(1)
    $ep.Param[0] = New-Object System.Drawing.Imaging.EncoderParameter([System.Drawing.Imaging.Encoder]::Quality, 70L)
    $bmp.Save($ms, $enc, $ep)
    $bmp.Dispose()
    $b64 = [Convert]::ToBase64String($ms.ToArray())
    $ms.Dispose()
    Log "VM22_JPG_B64:$b64"
} else { Log "  ERR: $($r4.Out)" }

Remove-Item -LiteralPath $tmp -Recurse -Force -EA SilentlyContinue
Log "=== DIAG_BC29_VM22_INSIDE END ==="
exit 0
