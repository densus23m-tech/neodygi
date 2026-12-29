# ============================================================================
# DIAG_JASLOG1_SNAP.ps1 — Ultra-fast (<25s) 100% READ-ONLY forensic capture
# 1. Grabs exact Session-1 window titles (with -interactive) for VMs with Notepad/Dialog
# 2. Captures 2 crisp 640px JPEGs (a looping VM + a Notepad/Popup VM) as base64
# 3. Watches BC.log for 12s to capture exact lines BEFORE GotoNextStage(Exit) / MsgBox
# 4. Reads C:\VBS\StopPB.vbs, Match.vbs, idMCR.vbs, DelKelar.vbs from VM 1
# ============================================================================
$ErrorActionPreference = 'SilentlyContinue'
$ProgressPreference = 'SilentlyContinue'
Add-Type -AssemblyName System.Drawing

$vmrun = "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe"
$tmpRoot = "C:\Windows\Temp\diag_snap"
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

Write-Output "=== DIAG_JASLOG1_SNAP @ $(Get-Date -Format 'HH:mm:ss') ==="

$listRes = Run-VmrunSafe "list" 10000
$vmxList = @($listRes.Out -split "`r?`n" | Where-Object { $_ -match '\.vmx$' })
$vmMap = @{}
foreach ($v in $vmxList) { $vmMap[[System.IO.Path]::GetFileNameWithoutExtension($v)] = $v }

# 1. Read VBS scripts from VM 1 (pure copyFileFromGuestToHost, instant)
Write-Output "`n--- [1] VM 1 C:\VBS SCRIPTS ---"
$vm1 = $vmMap['VM 1']
foreach ($f in @('StopPB.vbs', 'Match.vbs', 'DelKelar.vbs', 'DelErRed.vbs', 'idMCR.vbs', 'Conv.vbs')) {
    $loc = Join-Path $tmpRoot $f
    Run-VmrunSafe "-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$vm1`" `"C:\VBS\$f`" `"$loc`"" 6000 | Out-Null
    if (Test-Path $loc) {
        Write-Output "  === C:\VBS\$f ==="
        Get-Content $loc | Select-Object -First 40 | ForEach-Object { Write-Output "    $_" }
    }
}

# 2. Session-1 window titles (-interactive) on 8 looping VMs + 1 healthy VM
Write-Output "`n--- [2] SESSION-1 WINDOW TITLES (-interactive) ---"
$tBat = Join-Path $tmpRoot "wt.bat"
[System.IO.File]::WriteAllText($tBat, "@echo off`r`ntasklist /v /fo csv /nh > C:\Windows\Temp\wt.txt`r`n", [System.Text.Encoding]::ASCII)
$notepadVm = $null
foreach ($sn in @('VM 1', 'VM 2', 'VM 5', 'VM 11', 'VM 12', 'VM 15', 'VM 16', 'VM 17', 'VM 26', 'VM 28')) {
    $vmx = $vmMap[$sn]
    if (-not $vmx) { continue }
    $safe = $sn -replace '\s+', '_'
    $outW = Join-Path $tmpRoot "wt_$safe.txt"
    Run-VmrunSafe "-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$vmx`" `"$tBat`" `"C:\Windows\Temp\wt.bat`"" 6000 | Out-Null
    Run-VmrunSafe "-T ws -gu Administrator -gp `"`" runProgramInGuest `"$vmx`" -interactive `"C:\Windows\System32\cmd.exe`" /c C:\Windows\Temp\wt.bat" 8000 | Out-Null
    Run-VmrunSafe "-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$vmx`" `"C:\Windows\Temp\wt.txt`" `"$outW`"" 6000 | Out-Null
    if (Test-Path $outW) {
        $hits = @()
        foreach ($l in (Get-Content $outW)) {
            if ($l -match '^"([^"]+)","(\d+)","Console","1","([^"]+)","[^"]+","[^"]+","([^"]+)","([^"]*)"') {
                $img = $Matches[1]; $mem = $Matches[3]; $cpu = $Matches[4]; $ttl = $Matches[5]
                if ($img -match 'PointBlank|ZLauncher|Macro|notepad|Crash|wscript|cscript' -or ($ttl -ne 'N/A' -and $ttl -ne '' -and $img -notmatch 'cmd\.exe|conhost|tasklist|explorer')) {
                    $hits += "$img($mem,cpu=$cpu)[$ttl]"
                    if ($img -match 'notepad' -and -not $notepadVm) { $notepadVm = $sn }
                }
            }
        }
        Write-Output ("  [{0,-5}] {1}" -f $sn, ($hits -join ' | '))
    }
}

# 3. Watch BC.log for 10 seconds to catch a full MsgBox/Exit sequence (not truncated by next startup!)
Write-Output "`n--- [3] WATCH BC.LOG FOR EXIT/MSGBOX (10s) ---"
$bcPath = "C:\Zepetto\PointBlank ID\BC.log"
$caught = $false
for ($i = 0; $i -lt 20; $i++) {
    if (Test-Path $bcPath) {
        $txt = Get-Content $bcPath -Raw -ErrorAction SilentlyContinue
        if ($txt -and ($txt -match 'MsgBox|GotoNextStage\(\s*Exit|Disconnect|Terminate|Invalid|Error|Hack|Illegal|Notice|Auth|Login')) {
            $lines = @($txt -split "`r?`n")
            $interesting = @($lines | Where-Object { $_ -notmatch 'PrintErrorMessage_RedundantResourceFile|is newer and shall be selected' })
            if ($interesting.Count -gt 5) {
                Write-Output "  [Caught at tick $i, total=$($lines.Count), non-redundant=$($interesting.Count)]:"
                $interesting | Select-Object -Last 40 | ForEach-Object { Write-Output "    $_" }
                $caught = $true
                break
            }
        }
    }
    Start-Sleep -Milliseconds 500
}
if (-not $caught) { Write-Output "  (no Exit/MsgBox caught in 10s)" }

# 4. Capture compact screenshots (640px q55) of VM 1 + Notepad VM (or VM 17) + VM 28
Write-Output "`n--- [4] COMPACT GUEST SCREENSHOTS ---"
$capList = @('VM 1', 'VM 17', 'VM 28')
if ($notepadVm -and ($capList -notcontains $notepadVm)) { $capList = @($notepadVm) + $capList }
foreach ($sn in ($capList | Select-Object -First 3)) {
    $vmx = $vmMap[$sn]
    if (-not $vmx) { continue }
    $safe = $sn -replace '\s+', '_'
    $png = Join-Path $tmpRoot "s_$safe.png"
    $rc = Run-VmrunSafe "-T ws -gu Administrator -gp `"`" captureScreen `"$vmx`" `"$png`"" 8000
    if (Test-Path $png) {
        $img = [System.Drawing.Image]::FromFile($png)
        $w = [Math]::Min(640, $img.Width)
        $h = [int]([double]$img.Height * ($w / $img.Width))
        $bmp = New-Object System.Drawing.Bitmap($w, $h)
        $g = [System.Drawing.Graphics]::FromImage($bmp)
        $g.DrawImage($img, 0, 0, $w, $h)
        $g.Dispose(); $img.Dispose()
        $ms = New-Object System.IO.MemoryStream
        $enc = [System.Drawing.Imaging.ImageCodecInfo]::GetImageEncoders() | Where-Object { $_.MimeType -eq 'image/jpeg' }
        $ep = New-Object System.Drawing.Imaging.EncoderParameters(1)
        $ep.Param[0] = New-Object System.Drawing.Imaging.EncoderParameter([System.Drawing.Imaging.Encoder]::Quality, [long]55)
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
Write-Output "=== DIAG_JASLOG1_SNAP DONE @ $(Get-Date -Format 'HH:mm:ss') ==="
