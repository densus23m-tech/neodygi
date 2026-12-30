<#
.SYNOPSIS
    SNAP_VM_SCREEN.ps1 — Capture a single VM screen via vmrun captureScreen, resize to small JPEG (<35KB), emit base64 on one line.
#>
param([string]$VmName = "VM 1")
$ErrorActionPreference = "SilentlyContinue"
Add-Type -AssemblyName System.Drawing
$vmrun = "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe"
$tmp = "C:\Windows\Temp\sn_" + (Get-Date -Format "HHmmss")
New-Item -ItemType Directory -Path $tmp -Force | Out-Null

$psi = New-Object System.Diagnostics.ProcessStartInfo
$psi.FileName = $vmrun; $psi.Arguments = "list"
$psi.UseShellExecute = $false; $psi.CreateNoWindow = $true; $psi.RedirectStandardOutput = $true
$p = [System.Diagnostics.Process]::Start($psi); $outL = $p.StandardOutput.ReadToEnd(); $p.WaitForExit(8000) | Out-Null; $p.Dispose()
$vmx = @($outL -split "`r?`n" | Where-Object { $_ -match '\.vmx$' -and [System.IO.Path]::GetFileNameWithoutExtension($_) -eq $VmName }) | Select-Object -First 1
if (-not $vmx) { $vmx = @($outL -split "`r?`n" | Where-Object { $_ -match '\.vmx$' }) | Select-Object -First 1 }
if (-not $vmx) { Write-Output "SNAP_ERR:NO_VMX"; exit 0 }

$png = Join-Path $tmp "cap.png"
$jpg = Join-Path $tmp "cap.jpg"
$psi2 = New-Object System.Diagnostics.ProcessStartInfo
$psi2.FileName = $vmrun; $psi2.Arguments = "-T ws -gu Administrator -gp `"`" captureScreen `"$vmx`" `"$png`""
$psi2.UseShellExecute = $false; $psi2.CreateNoWindow = $true; $psi2.RedirectStandardOutput = $true; $psi2.RedirectStandardError = $true
$p2 = [System.Diagnostics.Process]::Start($psi2); $o2 = $p2.StandardOutput.ReadToEnd(); $e2 = $p2.StandardError.ReadToEnd(); $p2.WaitForExit(10000) | Out-Null; $ec2 = $p2.ExitCode; $p2.Dispose()

# Fallback: captureScreen WITHOUT -gu/-gp (works even at Windows login screen / BSOD!)
if (-not (Test-Path $png)) {
    $psi3 = New-Object System.Diagnostics.ProcessStartInfo
    $psi3.FileName = $vmrun; $psi3.Arguments = "-T ws captureScreen `"$vmx`" `"$png`""
    $psi3.UseShellExecute = $false; $psi3.CreateNoWindow = $true; $psi3.RedirectStandardOutput = $true; $psi3.RedirectStandardError = $true
    $p3 = [System.Diagnostics.Process]::Start($psi3); $o3 = $p3.StandardOutput.ReadToEnd(); $e3 = $p3.StandardError.ReadToEnd(); $p3.WaitForExit(10000) | Out-Null; $p3.Dispose()
}

if (-not (Test-Path $png)) {
    Write-Output "SNAP_ERR:ec=$ec2 $o2 $e2 | fallback=$o3 $e3"
    Remove-Item $tmp -Recurse -Force
    exit 0
}

$img = [System.Drawing.Image]::FromFile($png)
$w = [Math]::Min(640, $img.Width)
$h = [int]([double]$img.Height * $w / $img.Width)
$bmp = New-Object System.Drawing.Bitmap($w, $h)
$g = [System.Drawing.Graphics]::FromImage($bmp)
$g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
$g.DrawImage($img, 0, 0, $w, $h)
$g.Dispose(); $img.Dispose()
$enc = [System.Drawing.Imaging.ImageCodecInfo]::GetImageEncoders() | Where-Object { $_.MimeType -eq 'image/jpeg' } | Select-Object -First 1
$ep = New-Object System.Drawing.Imaging.EncoderParameters(1)
$ep.Param[0] = New-Object System.Drawing.Imaging.EncoderParameter([System.Drawing.Imaging.Encoder]::Quality, [long]65)
$bmp.Save($jpg, $enc, $ep); $bmp.Dispose()
$b64 = [Convert]::ToBase64String([System.IO.File]::ReadAllBytes($jpg))
Write-Output "SNAP_VM:$([System.IO.Path]::GetFileNameWithoutExtension($vmx))|BYTES:$((Get-Item $jpg).Length)"
Write-Output "SNAP_B64:$b64"
Remove-Item $tmp -Recurse -Force
