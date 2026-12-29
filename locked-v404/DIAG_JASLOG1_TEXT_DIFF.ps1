# ============================================================================
# DIAG_JASLOG1_TEXT_DIFF.ps1 — PURE TEXT (<20KB, NO base64) 100% READ-ONLY
# 1. Diffs healthy (VM 28, VM 31, VM 34) vs looping (VM 29, VM 30, VM 1)
# 2. Lists ALL 36 VMs' PointBlank uptime + newest 2 LogPB lines
# 3. Inspects VM 28 vs VM 29 full LogPB transition (10:50-23:20)
# 4. Checks _Single X-Code AIO.mcr on host around GAGALSWITCHWINDOWPB / StopPB / LOG 3R / LIMIT
# ============================================================================
$ErrorActionPreference = 'SilentlyContinue'
$ProgressPreference = 'SilentlyContinue'

$vmrun = "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe"
$tmpRoot = "C:\Windows\Temp\diag_txtdiff"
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

Write-Output "=== DIAG_JASLOG1_TEXT_DIFF @ $(Get-Date -Format 'HH:mm:ss') ==="
$listRes = Run-VmrunSafe "list" 10000
$vmxList = @($listRes.Out -split "`r?`n" | Where-Object { $_ -match '\.vmx$' })
$vmMap = @{}
foreach ($v in $vmxList) { $vmMap[[System.IO.Path]::GetFileNameWithoutExtension($v)] = $v }

# 1. Check Host _Single X-Code AIO.mcr size/date & search for StopPB / GAGALSWITCHWINDOWPB / LOG / 3R
Write-Output "`n--- [1] HOST MACRO FILE & PB CONFIG ---"
$mcr = "C:\Users\Administrator\Documents\_Single X-Code AIO.mcr"
if (Test-Path $mcr) {
    $fi = Get-Item $mcr
    Write-Output "MCR: $($fi.FullName) | Size=$($fi.Length)B | Mod=$($fi.LastWriteTime.ToString('yyyy-MM-dd HH:mm:ss'))"
    $mLines = @(Get-Content $mcr)
    Write-Output "MCR lines=$($mLines.Count)"
    $hits = Select-String -Path $mcr -Pattern 'GAGALSWITCHWINDOWPB|StopPB|LIMIT|BUBAR|3R|id_Kelar|DelKelar|PW|Masukan' -Context 2,2
    Write-Output "MCR pattern matches: $($hits.Count) (showing first 12):"
    foreach ($h in ($hits | Select-Object -First 12)) {
        Write-Output "  [L$($h.LineNumber)] $($h.Line.Trim())"
        foreach ($post in $h.Context.PostContext) { Write-Output "      + $($post.Trim())" }
    }
}
$pbCfg = "C:\Zepetto\PointBlank ID\Config.zpt"
if (Test-Path $pbCfg) {
    Write-Output "`n[Host Config.zpt]:"
    Get-Content $pbCfg | Where-Object { $_ -match 'Screen|Window|Full|Width|Height|Hz|Refresh|VSync|Gamma|Color' } | ForEach-Object { Write-Output "  $_" }
}

# 2. Diff HEALTHY (VM 28, VM 31, VM 34) vs LOOPING (VM 29, VM 30, VM 1)
$diffBat = Join-Path $tmpRoot "d.bat"
$diffCode = @'
@echo off
echo HOST=%COMPUTERNAME% > C:\Windows\Temp\d.txt
for /f "tokens=2 delims=:" %%A in ('ipconfig ^| findstr /i "IPv4"') do echo IP=%%A >> C:\Windows\Temp\d.txt
for /f "delims=" %%A in ('dir /b C:\BUNDIR* 2^>nul') do echo KODE=%%A >> C:\Windows\Temp\d.txt
for /f "delims=" %%A in ('dir /b C:\Ssc 2^>nul') do echo SSC=%%A >> C:\Windows\Temp\d.txt
for /f "delims=" %%A in ('dir /b "C:\Users\Administrator\Documents\PointBlank" 2^>nul') do echo DOCPB=%%A >> C:\Windows\Temp\d.txt
tasklist /v /fo csv /nh /fi "imagename eq PointBlank.exe" >> C:\Windows\Temp\d.txt
tasklist /v /fo csv /nh /fi "imagename eq MacroRecorder.exe" >> C:\Windows\Temp\d.txt
'@
[System.IO.File]::WriteAllText($diffBat, $diffCode, [System.Text.Encoding]::ASCII)

Write-Output "`n--- [2] DIFF HEALTHY (VM 28, 31, 34) vs LOOPING (VM 29, 30, 1) ---"
foreach ($sn in @('VM 28', 'VM 31', 'VM 34', 'VM 29', 'VM 30', 'VM 1')) {
    $vmx = $vmMap[$sn]
    if (-not $vmx) { continue }
    $safe = $sn -replace '\s+', '_'
    $outD = Join-Path $tmpRoot "d_$safe.txt"
    $lpL = Join-Path $tmpRoot "lp_$safe.txt"
    $agL = Join-Path $tmpRoot "ag_$safe.txt"
    Run-VmrunSafe "-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$vmx`" `"$diffBat`" `"C:\Windows\Temp\d.bat`"" 6000 | Out-Null
    Run-VmrunSafe "-T ws -gu Administrator -gp `"`" runProgramInGuest `"$vmx`" `"C:\Windows\System32\cmd.exe`" /c C:\Windows\Temp\d.bat" 8000 | Out-Null
    Run-VmrunSafe "-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$vmx`" `"C:\Windows\Temp\d.txt`" `"$outD`"" 6000 | Out-Null
    Run-VmrunSafe "-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$vmx`" `"C:\Ssc\LogPB.txt`" `"$lpL`"" 6000 | Out-Null
    Run-VmrunSafe "-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$vmx`" `"C:\VMQueueAgent\agent.log`" `"$agL`"" 6000 | Out-Null
    Write-Output "`n=== $sn ==="
    if (Test-Path $outD) { Get-Content $outD | Where-Object { $_.Trim() -ne '' } | ForEach-Object { Write-Output "  $_" } }
    if (Test-Path $lpL) {
        $lps = @(Get-Content $lpL | Where-Object { $_.Trim() -ne '' })
        Write-Output "  [LogPB total=$($lps.Count), TOP 8]:"
        $lps | Select-Object -First 8 | ForEach-Object { Write-Output "    $_" }
    }
    if (Test-Path $agL) {
        Write-Output "  [agent.log 14:00-16:00 & tail 4]:"
        Get-Content $agL | Where-Object { $_ -match '2026-12-29 (14:|15:)' } | Select-Object -First 8 | ForEach-Object { Write-Output "    $_" }
        Write-Output "    --- tail 4 ---"
        Get-Content $agL -Tail 4 | ForEach-Object { Write-Output "    $_" }
    }
}

# 3. Classify ALL 32 JOB VMs: newest LogPB timestamp + 2nd newest timestamp -> LOOP vs HEALTHY!
Write-Output "`n--- [3] ALL 32 JOB VMs STATUS (ROOM 1..4) ---"
foreach ($num in (1..36)) {
    if ($num -in @(9,18,27,36)) { continue }
    $sn = "VM $num"
    $vmx = $vmMap[$sn]
    if (-not $vmx) { continue }
    $lpL = Join-Path $tmpRoot "lpa_$num.txt"
    Run-VmrunSafe "-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$vmx`" `"C:\Ssc\LogPB.txt`" `"$lpL`"" 5000 | Out-Null
    if (Test-Path $lpL) {
        $top2 = @(Get-Content $lpL -TotalCount 6 | Where-Object { $_.Trim() -ne '' } | Select-Object -First 2)
        $rm = [Math]::Floor(($num - 1) / 9) + 1
        Write-Output ("  R{0} [{1,-5}] {2}" -f $rm, $sn, ($top2 -join ' || '))
    } else {
        Write-Output "  [$sn] NO LOGPB"
    }
}

Remove-Item $tmpRoot -Recurse -Force -ErrorAction SilentlyContinue
Write-Output "=== DIAG_JASLOG1_TEXT_DIFF DONE @ $(Get-Date -Format 'HH:mm:ss') ==="
