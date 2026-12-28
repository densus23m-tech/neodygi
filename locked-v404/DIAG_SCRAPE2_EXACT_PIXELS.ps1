<#
.SYNOPSIS
    DIAG_SCRAPE2_EXACT_PIXELS.ps1 — Compact read-only check of running VMs, StopPB.bat, ChP-CNP SHA256, and lossless address-bar/banner crops from saved diag_vmweb PNGs.
#>
$ErrorActionPreference = "Continue"
Add-Type -AssemblyName System.Drawing
function Log([string]$m) { [Console]::WriteLine("[" + (Get-Date -Format "HH:mm:ss") + "] " + $m) }

$docsDir = [Environment]::GetFolderPath("MyDocuments")
$botRoot = Join-Path $docsDir "VMwareBot"
$hostDir = Join-Path $botRoot "Host"
$diagDir = Join-Path $hostDir "diag_vmweb"

Log "=== DIAG_SCRAPE2_EXACT_PIXELS START ==="

# 1. Host ChP-CNP.mcr SHA256
$chp = Join-Path $docsDir "ChP-CNP.mcr"
if (Test-Path -LiteralPath $chp) {
    $fi = Get-Item -LiteralPath $chp
    $sha = (Get-FileHash -LiteralPath $chp -Algorithm SHA256).Hash.ToLowerInvariant()
    Log "HOST ChP-CNP.mcr: size=$($fi.Length) mtime=$($fi.LastWriteTime.ToString('yyyy-MM-dd HH:mm:ss')) sha256=$sha"
}

# 2. All running VMs right now
$running = @()
foreach ($pr in @(Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe' OR Name='vmware-vmx-debug.exe'" -EA SilentlyContinue)) {
    if ([string]$pr.CommandLine -match '([A-Za-z]:\\[^"]*?\.vmx)(?="|\s|$)') {
        $vp = $Matches[1].Trim()
        if (Test-Path -LiteralPath $vp) { $running += $vp }
    }
}
$running = @($running | Select-Object -Unique | Sort-Object)
Log "ALL RUNNING VMs ($($running.Count)): $(($running | ForEach-Object { [System.IO.Path]::GetFileNameWithoutExtension($_) }) -join ', ')"

# 3. StopPB.bat + guest window titles from diag_vmweb
$stopBat = Join-Path $diagDir "StopPB.bat"
if (Test-Path -LiteralPath $stopBat) {
    Log "STOPBAT: $([System.IO.File]::ReadAllText($stopBat) -replace '`r?`n',' || ')"
}
Get-ChildItem -LiteralPath $diagDir -Filter "*_info.txt" -EA SilentlyContinue | Sort-Object Name | ForEach-Object {
    Log "INFO $($_.Name): $([System.IO.File]::ReadAllText($_.FullName) -replace '`r?`n',' | ')"
}

# 4. List all saved PNGs in diag_vmweb + check bridge.log tail 12
Get-ChildItem -LiteralPath $diagDir -Filter "*_screen.png" -EA SilentlyContinue | Sort-Object Name | ForEach-Object {
    $b = [System.Drawing.Bitmap]::new($_.FullName)
    Log "PNG $($_.Name): $($b.Width)x$($b.Height) ($($_.Length) B)"
    $b.Dispose()
}

$bl = Join-Path $hostDir "bridge.log"
if (Test-Path -LiteralPath $bl) {
    Log "--- bridge.log tail 12 ---"
    Get-Content -LiteralPath $bl -Tail 12 -EA SilentlyContinue | ForEach-Object { [Console]::WriteLine("  BL: $_") }
}

# 5. Extract tiny lossless crops from VM_WEB_2_screen.png and VM_WEB_4_screen.png (address bar x=95..460, y=38..68)
function Emit-PngCrop([string]$tag, [string]$srcPath, [int]$x, [int]$y, [int]$w, [int]$h) {
    if (-not (Test-Path -LiteralPath $srcPath)) { Log "MISSING $srcPath"; return }
    $src = [System.Drawing.Bitmap]::new($srcPath)
    try {
        $rw = [Math]::Min($w, $src.Width - $x)
        $rh = [Math]::Min($h, $src.Height - $y)
        $crop = $src.Clone((New-Object System.Drawing.Rectangle($x, $y, $rw, $rh)), [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
        $ms = New-Object System.IO.MemoryStream
        $crop.Save($ms, [System.Drawing.Imaging.ImageFormat]::Png)
        $bytes = $ms.ToArray()
        $b64 = [Convert]::ToBase64String($bytes)
        Log "CROP_BEGIN:${tag}:${x}_${y}_${rw}x${rh}:$($bytes.Length)"
        for ($i = 0; $i -lt $b64.Length; $i += 1500) {
            [Console]::WriteLine("CROP_DATA:${tag}:" + $b64.Substring($i, [Math]::Min(1500, $b64.Length - $i)))
        }
        Log "CROP_END:${tag}"
        $ms.Dispose(); $crop.Dispose()
    } finally { $src.Dispose() }
}

$p1 = Join-Path $diagDir "VM_WEB_1_screen.png"
$p2 = Join-Path $diagDir "VM_WEB_2_screen.png"
$p4 = Join-Path $diagDir "VM_WEB_4_screen.png"
$p5 = Join-Path $diagDir "VM_WEB_5_screen.png"

Emit-PngCrop "ADDR_W1" $p1 95 36 370 36
Emit-PngCrop "ADDR_W2" $p2 95 36 370 36
Emit-PngCrop "ADDR_W4" $p4 95 36 370 36
Emit-PngCrop "ADDR_W5" $p5 95 36 370 36

# Also emit "SEGERA AKTIFKAN KEMBALI AKUNMU!" tight text band from VM_WEB_2 (find exact Y where gray banner sits)
if (Test-Path -LiteralPath $p2) {
    $b2 = [System.Drawing.Bitmap]::new($p2)
    try {
        # Scan center X=700 from y=100..400 for bright gray banner (R>210, G>210, B>210)
        $yStart = -1; $yEnd = -1
        for ($yy = 100; $yy -lt 420; $yy++) {
            $px = $b2.GetPixel(700, $yy)
            if ($px.R -gt 205 -and $px.G -gt 205 -and $px.B -gt 205) {
                if ($yStart -lt 0) { $yStart = $yy }
                $yEnd = $yy
            } elseif ($yStart -gt 0 -and ($yy - $yEnd) -gt 20) {
                break
            }
        }
        Log "VM_WEB_2 gray subbanner scan at x=700: y=$yStart..$yEnd"
        if ($yStart -gt 0 -and ($yEnd - $yStart) -gt 10) {
            Emit-PngCrop "SUB_W2" $p2 500 $yStart 400 ([Math]::Min(65, $yEnd - $yStart + 1))
        }
    } finally { $b2.Dispose() }
}

if (Test-Path -LiteralPath $p4) {
    $b4 = [System.Drawing.Bitmap]::new($p4)
    try {
        $yStart = -1; $yEnd = -1
        for ($yy = 100; $yy -lt 480; $yy++) {
            $px = $b4.GetPixel(700, $yy)
            if ($px.R -gt 205 -and $px.G -gt 205 -and $px.B -gt 205) {
                if ($yStart -lt 0) { $yStart = $yy }
                $yEnd = $yy
            } elseif ($yStart -gt 0 -and ($yy - $yEnd) -gt 20) {
                break
            }
        }
        Log "VM_WEB_4 gray subbanner scan at x=700: y=$yStart..$yEnd"
        if ($yStart -gt 0 -and ($yEnd - $yStart) -gt 10) {
            Emit-PngCrop "SUB_W4" $p4 500 $yStart 400 ([Math]::Min(65, $yEnd - $yStart + 1))
        }
    } finally { $b4.Dispose() }
}

Log "=== DIAG_SCRAPE2_EXACT_PIXELS END ==="
exit 0
