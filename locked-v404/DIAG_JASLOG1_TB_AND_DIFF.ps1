# ============================================================================
# DIAG_JASLOG1_TB_AND_DIFF.ps1 — Fast (<20s) READ-ONLY:
#   1. Diff VM 28 (HEALTHY in Room 4) vs VM 29 (LOOPING in Room 4!)
#   2. Capture 800px screenshots of all 4 TBs (VM 9, 18, 27, 36) + VM 29 (2 snaps)
# ============================================================================
$ErrorActionPreference = 'SilentlyContinue'
$ProgressPreference = 'SilentlyContinue'
Add-Type -AssemblyName System.Drawing

$vmrun = "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe"
$tmpRoot = "C:\Windows\Temp\diag_tbdiff"
if (Test-Path $tmpRoot) { Remove-Item $tmpRoot -Recurse -Force }
New-Item -ItemType Directory -Path $tmpRoot -Force | Out-Null

function Run-VmrunSafe([string]$argsStr, [int]$timeoutMs = 10000) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $vmrun
    $psi.Arguments = $argsStr
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $proc = [System.Diagnostics.Process]::Start($psi)
    $outTask = $proc.StandardOutput.ReadToEndAsync()
    $errTask = $proc.StandardError.ReadToEndAsync()
    $exited = $proc.WaitForExit($timeoutMs)
    if (-not $exited) { try { $proc.Kill() } catch {} }
    $outStr = if ($exited) { ($outTask.GetAwaiter().GetResult() + " " + $errTask.GetAwaiter().GetResult()).Trim() } else { "TIMEOUT" }
    $ec = if ($exited) { $proc.ExitCode } else { -99 }
    try { $proc.Dispose() } catch {}
    return [PSCustomObject]@{ ExitCode = $ec; Out = $outStr }
}

function Snap-Vm([string]$vmx, [string]$label) {
    $png = Join-Path $tmpRoot "s_$label.png"
    $rc = Run-VmrunSafe "-T ws -gu Administrator -gp `"`" captureScreen `"$vmx`" `"$png`"" 8000
    if (Test-Path $png) {
        $img = [System.Drawing.Image]::FromFile($png)
        $w = [Math]::Min(800, $img.Width)
        $h = [int]([double]$img.Height * ($w / $img.Width))
        $bmp = New-Object System.Drawing.Bitmap($w, $h)
        $g = [System.Drawing.Graphics]::FromImage($bmp)
        $g.DrawImage($img, 0, 0, $w, $h)
        $g.Dispose(); $img.Dispose()
        $ms = New-Object System.IO.MemoryStream
        $enc = [System.Drawing.Imaging.ImageCodecInfo]::GetImageEncoders() | Where-Object { $_.MimeType -eq 'image/jpeg' }
        $ep = New-Object System.Drawing.Imaging.EncoderParameters(1)
        $ep.Param[0] = New-Object System.Drawing.Imaging.EncoderParameter([System.Drawing.Imaging.Encoder]::Quality, [long]60)
        $bmp.Save($ms, $enc, $ep)
        $bmp.Dispose()
        $b64 = [Convert]::ToBase64String($ms.ToArray())
        $ms.Dispose()
        Write-Output "SCR_B64|${label}|${b64}"
    } else {
        Write-Output "SCR_ERR|${label}|$($rc.Out)"
    }
}

Write-Output "=== DIAG_JASLOG1_TB_AND_DIFF @ $(Get-Date -Format 'HH:mm:ss') ==="
$listRes = Run-VmrunSafe "list" 10000
$vmxList = @($listRes.Out -split "`r?`n" | Where-Object { $_ -match '\.vmx$' })
$vmMap = @{}
foreach ($v in $vmxList) { $vmMap[[System.IO.Path]::GetFileNameWithoutExtension($v)] = $v }

# 1. Diff VM 28 (HEALTHY) vs VM 29 (LOOPING) vs VM 30 (LOOPING) vs VM 31 (HEALTHY)
$diffBat = Join-Path $tmpRoot "diff.bat"
$diffCode = @'
@echo off
echo ===ENV=== > C:\Windows\Temp\df.txt
hostname >> C:\Windows\Temp\df.txt
ipconfig | findstr /i "IPv4 Subnet Gateway" >> C:\Windows\Temp\df.txt
echo ===DIR_C=== >> C:\Windows\Temp\df.txt
dir C:\ /a >> C:\Windows\Temp\df.txt
echo ===DIR_SSC=== >> C:\Windows\Temp\df.txt
dir C:\Ssc /a >> C:\Windows\Temp\df.txt
echo ===DIR_DOCS_PB=== >> C:\Windows\Temp\df.txt
dir "C:\Users\Administrator\Documents\PointBlank" /a 2>nul >> C:\Windows\Temp\df.txt
echo ===DIR_ZEPETTO=== >> C:\Windows\Temp\df.txt
dir "C:\Zepetto" /a 2>nul >> C:\Windows\Temp\df.txt
echo ===REG_RES=== >> C:\Windows\Temp\df.txt
reg query "HKCU\Control Panel\Desktop" /v LogPixels 2>nul >> C:\Windows\Temp\df.txt
'@
[System.IO.File]::WriteAllText($diffBat, $diffCode, [System.Text.Encoding]::ASCII)

Write-Output "`n--- [1] DIFF HEALTHY (VM 28, VM 31) vs LOOPING (VM 29, VM 30, VM 1) ---"
foreach ($sn in @('VM 28', 'VM 31', 'VM 29', 'VM 30', 'VM 1')) {
    $vmx = $vmMap[$sn]
    if (-not $vmx) { continue }
    $safe = $sn -replace '\s+', '_'
    $outD = Join-Path $tmpRoot "df_$safe.txt"
    $lpL = Join-Path $tmpRoot "lp_$safe.txt"
    Run-VmrunSafe "-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$vmx`" `"$diffBat`" `"C:\Windows\Temp\diff.bat`"" 6000 | Out-Null
    Run-VmrunSafe "-T ws -gu Administrator -gp `"`" runProgramInGuest `"$vmx`" `"C:\Windows\System32\cmd.exe`" /c C:\Windows\Temp\diff.bat" 8000 | Out-Null
    Run-VmrunSafe "-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$vmx`" `"C:\Windows\Temp\df.txt`" `"$outD`"" 6000 | Out-Null
    Run-VmrunSafe "-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$vmx`" `"C:\Ssc\LogPB.txt`" `"$lpL`"" 6000 | Out-Null
    Write-Output "`n=== $sn ==="
    if (Test-Path $outD) { Get-Content $outD | Where-Object { $_.Trim() -ne '' } | ForEach-Object { Write-Output "  $_" } }
    if (Test-Path $lpL) {
        Write-Output "  [LogPB TOP 10]:"
        Get-Content $lpL -TotalCount 10 | Where-Object { $_.Trim() -ne '' } | ForEach-Object { Write-Output "    $_" }
    }
}

# 2. Check ALL 32 JOB VMs' newest LogPB.txt timestamp (so we know EXACTLY which of the 32 are healthy vs looping!)
Write-Output "`n--- [2] ALL 32 JOB VMs: LATEST LOGPB AGE & UPTIME CLASSIFICATION ---"
foreach ($num in (1..36)) {
    if ($num -in @(9,18,27,36)) { continue }
    $sn = "VM $num"
    $vmx = $vmMap[$sn]
    if (-not $vmx) { continue }
    $lpL = Join-Path $tmpRoot "lp_all_$num.txt"
    Run-VmrunSafe "-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$vmx`" `"C:\Ssc\LogPB.txt`" `"$lpL`"" 5000 | Out-Null
    if (Test-Path $lpL) {
        $top3 = @(Get-Content $lpL -TotalCount 6 | Where-Object { $_.Trim() -ne '' } | Select-Object -First 3)
        Write-Output ("  [{0,-5}] {1}" -f $sn, ($top3 -join ' || '))
    } else {
        Write-Output "  [$sn] NO LOGPB"
    }
}

# 3. Capture all 4 TB screens (VM 9, 18, 27, 36) + VM 29 (looping in Room 4!)
Write-Output "`n--- [3] SCREENSHOTS OF ALL 4 TBs + VM 29 ---"
foreach ($sn in @('VM 9', 'VM 18', 'VM 27', 'VM 36', 'VM 29')) {
    if ($vmMap[$sn]) { Snap-Vm $vmMap[$sn] ($sn -replace '\s+','_') }
}

Remove-Item $tmpRoot -Recurse -Force -ErrorAction SilentlyContinue
Write-Output "=== DIAG_JASLOG1_TB_AND_DIFF DONE @ $(Get-Date -Format 'HH:mm:ss') ==="
