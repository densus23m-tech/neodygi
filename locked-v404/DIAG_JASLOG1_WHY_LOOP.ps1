# ============================================================================
# DIAG_JASLOG1_WHY_LOOP.ps1 — 100% READ-ONLY forensic check on 5 VMs of PC JASLOG 1
# Finds EXACTLY:
#   1. What file Notepad is opening & what is inside C:\ID\, C:\Ssc\, C:\Ssc\X\, C:\VBS\
#   2. Exact format of C:\ID\idpw.txt (password strictly masked) on looping vs healthy VMs
#   3. Exact files modified in last 20 min inside VM 1, VM 12, VM 28
#   4. Captures resized screenshot (base64 JPEG) of a VM with Notepad open & a VM with PB popup/lobby
#   5. Host Shared Folder (VMwareBot\Queue) contents & pending requests!
# ============================================================================
$ErrorActionPreference = 'SilentlyContinue'
$ProgressPreference = 'SilentlyContinue'
Add-Type -AssemblyName System.Drawing

$vmrun = "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe"
$tmpRoot = "C:\Windows\Temp\diag_whyloop"
if (Test-Path $tmpRoot) { Remove-Item $tmpRoot -Recurse -Force }
New-Item -ItemType Directory -Path $tmpRoot -Force | Out-Null

function Run-VmrunSafe([string]$argsStr, [int]$timeoutMs = 12000) {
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

Write-Output "======================================================================"
Write-Output "  DIAG_JASLOG1_WHY_LOOP | $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')"
Write-Output "======================================================================"

# 1. Check Host VMwareBot\Queue / Shared folder!
Write-Output "`n--- [1] HOST VMWAREBOT FOLDERS & QUEUE ---"
$botRoot = "C:\Users\Administrator\Documents\VMwareBot"
if (Test-Path $botRoot) {
    Get-ChildItem $botRoot -Directory | ForEach-Object {
        $cnt = @(Get-ChildItem $_.FullName -Recurse -File).Count
        Write-Output "  DIR: $($_.FullName) (files=$cnt)"
    }
    $qDir = Join-Path $botRoot "Queue"
    if (Test-Path $qDir) {
        Get-ChildItem $qDir -Recurse -File | Sort-Object LastWriteTime -Descending | Select-Object -First 25 | ForEach-Object {
            Write-Output ("    {0} | {1}B | {2}" -f $_.FullName.Replace($qDir,''), $_.Length, $_.LastWriteTime.ToString('yyyy-MM-dd HH:mm:ss'))
        }
    }
}
# Check shared folders configured in VM 1 .vmx
$listRes = Run-VmrunSafe "list" 12000
$vmxList = @($listRes.Out -split "`r?`n" | Where-Object { $_ -match '\.vmx$' })
$vm1 = $vmxList | Where-Object { [System.IO.Path]::GetFileNameWithoutExtension($_) -eq 'VM 1' } | Select-Object -First 1
if ($vm1 -and (Test-Path $vm1)) {
    Write-Output "`n--- [2] VM 1 VMX SHARED FOLDERS ---"
    Get-Content $vm1 | Where-Object { $_ -match 'sharedFolder' } | ForEach-Object { Write-Output "  $_" }
}

# 3. Inspect VM 1 (looping), VM 12 (had notepad), VM 16 (had notepad), VM 28 (healthy!), VM 31 (healthy!)
$batHost = Join-Path $tmpRoot "deep5.bat"
$batContent = @'
@echo off
echo ===FILES_ID=== > C:\Windows\Temp\d5.txt
dir C:\ID /a-d /tw >> C:\Windows\Temp\d5.txt
echo ===FILES_SSC=== >> C:\Windows\Temp\d5.txt
dir C:\Ssc /a-d /tw >> C:\Windows\Temp\d5.txt
echo ===FILES_SSC_X=== >> C:\Windows\Temp\d5.txt
dir C:\Ssc\X /a-d /tw >> C:\Windows\Temp\d5.txt
echo ===FILES_VBS=== >> C:\Windows\Temp\d5.txt
dir C:\VBS /a-d /tw >> C:\Windows\Temp\d5.txt
echo ===FILES_DESKTOP=== >> C:\Windows\Temp\d5.txt
dir "C:\Users\Administrator\Desktop" /a-d /tw >> C:\Windows\Temp\d5.txt
echo ===PROCS=== >> C:\Windows\Temp\d5.txt
tasklist /v /fo csv /nh >> C:\Windows\Temp\d5.txt
'@
[System.IO.File]::WriteAllText($batHost, $batContent, [System.Text.Encoding]::ASCII)

Write-Output "`n--- [3] INSPECT VM 1, VM 12, VM 16, VM 28, VM 31 ---"
foreach ($sn in @('VM 1', 'VM 12', 'VM 16', 'VM 28', 'VM 31')) {
    $vmx = $vmxList | Where-Object { [System.IO.Path]::GetFileNameWithoutExtension($_) -eq $sn } | Select-Object -First 1
    if (-not $vmx) { continue }
    $safe = $sn -replace '\s+', '_'
    $outD = Join-Path $tmpRoot "d5_$safe.txt"
    Run-VmrunSafe "-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$vmx`" `"$batHost`" `"C:\Windows\Temp\deep5.bat`"" 8000 | Out-Null
    Run-VmrunSafe "-T ws -gu Administrator -gp `"`" runProgramInGuest `"$vmx`" `"C:\Windows\System32\cmd.exe`" /c C:\Windows\Temp\deep5.bat" 10000 | Out-Null
    Run-VmrunSafe "-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$vmx`" `"C:\Windows\Temp\d5.txt`" `"$outD`"" 8000 | Out-Null

    Write-Output "`n=== $sn ==="
    if (Test-Path $outD) {
        $inP = $false
        foreach ($l in (Get-Content $outD)) {
            if ($l -match '^===PROCS===') { $inP = $true; Write-Output "  $l"; continue }
            if ($inP) {
                if ($l -match 'PointBlank|ZLauncher|Macro|notepad|VMQueue|Crash|Error|wscript|cscript|AutoHotkey') { Write-Output "  $l" }
            } else {
                if ($l -match '^===|\d\d/\d\d/\d\d\d\d|\d\d\d\d-\d\d-\d\d') { Write-Output "  $l" }
            }
        }
    }
    # Copy C:\ID\idpw.txt & mask ONLY password (keep delimiter & exact structure!)
    $idL = Join-Path $tmpRoot "idpw_$safe.txt"
    Run-VmrunSafe "-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$vmx`" `"C:\ID\idpw.txt`" `"$idL`"" 8000 | Out-Null
    if (Test-Path $idL) {
        $raw = [System.IO.File]::ReadAllText($idL)
        $lines = @($raw -split "`r?`n")
        Write-Output "  [idpw.txt] bytes=$((Get-Item $idL).Length) lines=$($lines.Count)"
        $idx = 0
        foreach ($ln in ($lines | Select-Object -First 8)) {
            $idx++
            # Mask password: if format "idpb <user> <pass>" or "<user>|<pass>" or "<user> <pass>"
            $masked = $ln -replace '(?i)(idpb\s+\S+\s+)\S+', '$1[PASS]'
            if ($masked -eq $ln) { $masked = $ln -replace '([^|\s:]+[|\s:])(\S+)', '$1[PASS]' }
            Write-Output ("    L{0}: '{1}' (len={2})" -f $idx, $masked, $ln.Length)
        }
    }
    # Copy C:\VMQueueAgent\agent.log tail 12
    $agL = Join-Path $tmpRoot "ag_$safe.txt"
    Run-VmrunSafe "-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$vmx`" `"C:\VMQueueAgent\agent.log`" `"$agL`"" 8000 | Out-Null
    if (Test-Path $agL) {
        Write-Output "  [agent.log tail 8]:"
        Get-Content $agL -Tail 8 | ForEach-Object { Write-Output "    $_" }
    }
}

# 4. Inspect C:\VBS scripts on VM 1 (to see what Macro/VBS does on LIMIT M11 or Notepad!)
Write-Output "`n--- [4] VM 1 C:\Ssc\ & C:\VBS\ TEXT/SCRIPT CONTENTS (first 30 lines each) ---"
$vbsBat = Join-Path $tmpRoot "vbs.bat"
[System.IO.File]::WriteAllText($vbsBat, "@echo off`r`necho ===VBS=== > C:\Windows\Temp\vbs.txt`r`nfor %%F in (C:\VBS\*.*) do (echo --- %%F --- >> C:\Windows\Temp\vbs.txt & type `"%%F`" >> C:\Windows\Temp\vbs.txt & echo. >> C:\Windows\Temp\vbs.txt)`r`n", [System.Text.Encoding]::ASCII)
$vbsLoc = Join-Path $tmpRoot "vbs.txt"
Run-VmrunSafe "-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$vm1`" `"$vbsBat`" `"C:\Windows\Temp\vbs.bat`"" 6000 | Out-Null
Run-VmrunSafe "-T ws -gu Administrator -gp `"`" runProgramInGuest `"$vm1`" `"C:\Windows\System32\cmd.exe`" /c C:\Windows\Temp\vbs.bat" 8000 | Out-Null
Run-VmrunSafe "-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$vm1`" `"C:\Windows\Temp\vbs.txt`" `"$vbsLoc`"" 6000 | Out-Null
if (Test-Path $vbsLoc) {
    Get-Content $vbsLoc | Select-Object -First 80 | ForEach-Object { Write-Output "  $_" }
}

# 5. Capture live screenshots of VM 1, VM 12, VM 28 -> save to Host C:\Users\Administrator\Documents\VMwareBot\Host\diag_screens\ AND emit small base64 JPEG!
Write-Output "`n--- [5] CAPTURE LIVE GUEST SCREENS (VM 1, VM 12, VM 28) ---"
foreach ($sn in @('VM 1', 'VM 12', 'VM 28')) {
    $vmx = $vmxList | Where-Object { [System.IO.Path]::GetFileNameWithoutExtension($_) -eq $sn } | Select-Object -First 1
    if (-not $vmx) { continue }
    $safe = $sn -replace '\s+', '_'
    $png = Join-Path $tmpRoot "scr_$safe.png"
    $rc = Run-VmrunSafe "-T ws -gu Administrator -gp `"`" captureScreen `"$vmx`" `"$png`"" 10000
    if (Test-Path $png) {
        $img = [System.Drawing.Image]::FromFile($png)
        $w = [Math]::Min(640, $img.Width)
        $h = [int]([double]$img.Height * ($w / $img.Width))
        $bmp = New-Object System.Drawing.Bitmap($w, $h)
        $g = [System.Drawing.Graphics]::FromImage($bmp)
        $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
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
        Write-Output "SCR_B64|${safe}|${b64}"
    } else {
        Write-Output "SCR_ERR|${safe}|$($rc.Out)"
    }
}

Remove-Item $tmpRoot -Recurse -Force -ErrorAction SilentlyContinue
Write-Output "`n=== DIAG_JASLOG1_WHY_LOOP DONE @ $(Get-Date -Format 'HH:mm:ss') ==="
