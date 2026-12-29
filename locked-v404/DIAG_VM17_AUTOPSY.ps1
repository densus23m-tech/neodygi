# ============================================================================
# DIAG_VM17_AUTOPSY.ps1 — 10-second PURE TEXT autopsy of VM 17's 23:31:18 death
# ============================================================================
$ErrorActionPreference = 'SilentlyContinue'
$vmrun = "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe"
$tmpRoot = "C:\Windows\Temp\diag_autopsy"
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

Write-Output "=== DIAG_VM17_AUTOPSY @ $(Get-Date -Format 'HH:mm:ss') ==="
$listRes = Run-VmrunSafe "list" 10000
$vmxList = @($listRes.Out -split "`r?`n" | Where-Object { $_ -match '\.vmx$' })
$vmMap = @{}
foreach ($v in $vmxList) { $vmMap[[System.IO.Path]::GetFileNameWithoutExtension($v)] = $v }

$vm17 = $vmMap['VM 17']
$vm28 = $vmMap['VM 28']

# 1. VM 17 LogPB top 8 + agent.log tail 8
Write-Output "`n--- [1] VM 17 LogPB TOP 8 & agent.log TAIL 8 ---"
$lp = Join-Path $tmpRoot "lp17.txt"
$ag = Join-Path $tmpRoot "ag17.txt"
Run-VmrunSafe "-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$vm17`" `"C:\Ssc\LogPB.txt`" `"$lp`"" 6000 | Out-Null
Run-VmrunSafe "-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$vm17`" `"C:\VMQueueAgent\agent.log`" `"$ag`"" 6000 | Out-Null
if (Test-Path $lp) { Get-Content $lp -TotalCount 10 | Where-Object { $_.Trim() -ne '' } | ForEach-Object { Write-Output "  LP: $_" } }
if (Test-Path $ag) { Get-Content $ag -Tail 8 | ForEach-Object { Write-Output "  AG: $_" } }

# 2. VM 17 vmware.log tail 25
Write-Output "`n--- [2] VM 17 vmware.log TAIL 25 ---"
$vmlog = Join-Path (Split-Path $vm17 -Parent) "vmware.log"
if (Test-Path $vmlog) {
    Get-Content $vmlog -Tail 25 | ForEach-Object { Write-Output "  $_" }
}

# 3. Inside VM 17 AND VM 28: Windows Application Event Log (PointBlank crashes?) + C:\Ssc\ + C:\Zepetto + guest free RAM
$batHost = Join-Path $tmpRoot "aut.bat"
$batCode = @'
@echo off
echo ===WEVT_APP=== > C:\Windows\Temp\aut.txt
wevtutil qe Application /c:8 /rd:true /f:text /q:"*[System[(Level=1 or Level=2 or Level=3)]]" >> C:\Windows\Temp\aut.txt 2>&1
echo ===WEVT_SYS=== >> C:\Windows\Temp\aut.txt
wevtutil qe System /c:5 /rd:true /f:text /q:"*[System[(Level=1 or Level=2)]]" >> C:\Windows\Temp\aut.txt 2>&1
echo ===ZEPETTO_FILES=== >> C:\Windows\Temp\aut.txt
dir C:\Zepetto /s /b 2>nul | findstr /i "Config log dmp exe" >> C:\Windows\Temp\aut.txt
echo ===PB_DOCS=== >> C:\Windows\Temp\aut.txt
dir "C:\Users\Administrator\Documents" /b 2>nul >> C:\Windows\Temp\aut.txt
echo ===ENV_Z=== >> C:\Windows\Temp\aut.txt
net use >> C:\Windows\Temp\aut.txt 2>&1
'@
[System.IO.File]::WriteAllText($batHost, $batCode, [System.Text.Encoding]::ASCII)

foreach ($sn in @('VM 17', 'VM 28')) {
    $vx = $vmMap[$sn]
    $safe = $sn -replace '\s+','_'
    $outA = Join-Path $tmpRoot "aut_$safe.txt"
    Run-VmrunSafe "-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$vx`" `"$batHost`" `"C:\Windows\Temp\aut.bat`"" 6000 | Out-Null
    Run-VmrunSafe "-T ws -gu Administrator -gp `"`" runProgramInGuest `"$vx`" `"C:\Windows\System32\cmd.exe`" /c C:\Windows\Temp\aut.bat" 10000 | Out-Null
    Run-VmrunSafe "-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$vx`" `"C:\Windows\Temp\aut.txt`" `"$outA`"" 6000 | Out-Null
    Write-Output "`n--- [3] GUEST AUTOPSY: $sn ---"
    if (Test-Path $outA) {
        Get-Content $outA | Select-Object -First 80 | ForEach-Object { Write-Output "  $_" }
    }
}

# 4. Macro lines 5736..5940 (3___ROOM, 3_FindRoom, 3_Mentok) and 12655..12745 (3_Del-RX)
Write-Output "`n--- [4] MACRO 3___ROOM / 3_FindRoom / 3_Del-RX ---"
$mcr = "C:\Users\Administrator\Documents\_Single X-Code AIO.mcr"
$lines = @(Get-Content $mcr)
function Show-Range($title, [int]$s, [int]$e) {
    Write-Output "=== $title (L$s..L$e) ==="
    for ($i = $s - 1; $i -lt [Math]::Min($e, $lines.Count); $i++) {
        $ln = $lines[$i]
        if ($ln.Length -gt 125) { $ln = $ln.Substring(0, 125) + "..." }
        Write-Output ("L{0,5}: {1}" -f ($i+1), $ln)
    }
}
Show-Range "3___ROOM..3_Reset" 5736 5940
Show-Range "3_Del-RX" 12655 12745

Remove-Item $tmpRoot -Recurse -Force -ErrorAction SilentlyContinue
Write-Output "=== DIAG_VM17_AUTOPSY DONE @ $(Get-Date -Format 'HH:mm:ss') ==="
