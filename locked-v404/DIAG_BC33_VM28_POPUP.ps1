$ErrorActionPreference = "Continue"
$vmrun = "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe"
$vmx = "C:\Users\Administrator\Documents\Virtual Machines\VM 28\VM 28.vmx"
$tmp = Join-Path $env:TEMP ("vm28_chk_" + (Get-Date -Format "HHmmss"))
New-Item -ItemType Directory -Path $tmp -Force | Out-Null

# 1. Capture VM 28 screen and resize to 640px JPEG
$png = Join-Path $tmp "vm28.png"
$jpg = Join-Path $tmp "vm28.jpg"
& $vmrun -T ws -gu Administrator -gp "" captureScreen "$vmx" "$png" 2>&1 | Out-Null
if (Test-Path $png) {
    Add-Type -AssemblyName System.Drawing
    $img = [System.Drawing.Image]::FromFile($png)
    $w = 640; $h = [int]($img.Height * ($w / $img.Width))
    $bmp = New-Object System.Drawing.Bitmap($w, $h)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.DrawImage($img, 0, 0, $w, $h)
    $enc = [System.Drawing.Imaging.ImageCodecInfo]::GetImageEncoders() | Where-Object { $_.MimeType -eq "image/jpeg" }
    $ep = New-Object System.Drawing.Imaging.EncoderParameters(1)
    $ep.Param[0] = New-Object System.Drawing.Imaging.EncoderParameter([System.Drawing.Imaging.Encoder]::Quality, 65L)
    $bmp.Save($jpg, $enc, $ep)
    $g.Dispose(); $bmp.Dispose(); $img.Dispose()
    $b64 = [Convert]::ToBase64String([IO.File]::ReadAllBytes($jpg))
    Write-Host "VM28_JPG_B64_LEN=$($b64.Length)"
    Write-Host "VM28_JPG_B64:$b64"
} else { Write-Host "captureScreen failed" }

# 2. Check Desktop files, C:\ID\idpw.txt, C:\Ssc\kode.txt, tasklist inside VM 28
$bat = Join-Path $tmp "chk.bat"
$batLines = @(
    '@echo off',
    'set O=C:\Windows\Temp\_v28.txt',
    'echo === DESKTOP === > %O%',
    'dir /b "C:\Users\Administrator\Desktop" >> %O%',
    'echo === STARTUP === >> %O%',
    'dir /b "C:\Users\Administrator\AppData\Roaming\Microsoft\Windows\Start Menu\Programs\Startup" >> %O%',
    'echo === PROCS === >> %O%',
    'tasklist /FO CSV /NH | findstr /I "Macro AutoHot PointBlank ZLauncher VMQueue cmd explorer wscript" >> %O%',
    'echo === IDPW === >> %O%',
    'if exist C:\ID\idpw.txt type C:\ID\idpw.txt >> %O%',
    'echo === KODE === >> %O%',
    'if exist C:\Ssc\kode.txt type C:\Ssc\kode.txt >> %O%',
    'if exist C:\kode.txt type C:\kode.txt >> %O%',
    'echo === END === >> %O%'
)
[IO.File]::WriteAllLines($bat, $batLines, [System.Text.Encoding]::ASCII)
& $vmrun -T ws -gu Administrator -gp "" copyFileFromHostToGuest "$vmx" "$bat" "C:\Windows\Temp\_chk28.bat" 2>&1 | Out-Null
& $vmrun -T ws -gu Administrator -gp "" runProgramInGuest "$vmx" "C:\Windows\System32\cmd.exe" /c "C:\Windows\Temp\_chk28.bat" 2>&1 | Out-Null
$out = Join-Path $tmp "v28.txt"
& $vmrun -T ws -gu Administrator -gp "" copyFileFromGuestToHost "$vmx" "C:\Windows\Temp\_v28.txt" "$out" 2>&1 | Out-Null
if (Test-Path $out) {
    Get-Content $out | ForEach-Object {
        $l = $_
        if ($l -match '^\s*(idpb|id_?tb|id_?job)') { $l = $l -replace '(\S+)\s*$', '***' }
        Write-Host "  $l"
    }
}
Remove-Item -LiteralPath $tmp -Recurse -Force -EA SilentlyContinue
