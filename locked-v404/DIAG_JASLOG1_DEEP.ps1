# ============================================================================
# DIAG_JASLOG1_DEEP.ps1 (v2) — 100% READ-ONLY deep guest & host audit
# ============================================================================
$ErrorActionPreference = 'SilentlyContinue'
$ProgressPreference = 'SilentlyContinue'

$vmrun = "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe"
$tmpRoot = "C:\Windows\Temp\diag_jaslog1_v2"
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
Write-Output "  DIAG_JASLOG1_DEEP v2 | $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')"
Write-Output "======================================================================"

# 1. Host bridge.log around 10:45-15:30 (EXACT onset of DC explosion!)
Write-Output "`n--- [1] HOST BRIDGE.LOG (10:45 - 15:30, non-heartbeat/DC) ---"
$bLog = "C:\Users\Administrator\Documents\VMwareBot\Host\bridge.log"
if (Test-Path $bLog) {
    $early = Get-Content $bLog | Where-Object {
        $_ -notmatch 'Heartbeat OK|DC Telemetry terkirim|\[PING\]' -and
        $_ -match '2026-12-29 (10:4|10:5|11:|12:|13:|14:|15:0|15:1|15:2)'
    }
    Write-Output "Matching lines: $($early.Count)"
    $early | Select-Object -First 60 | ForEach-Object { Write-Output "  $_" }
}

# 2. Host BC.log full tail 90 lines + CrashTrace.log (why GotoNextStage(Exit)?!)
Write-Output "`n--- [2] HOST BC.LOG TAIL 90 & CRASHTRACE.LOG ---"
$pbDir = "C:\Zepetto\PointBlank ID"
$ct = Join-Path $pbDir "CrashTrace.log"
if (Test-Path $ct) {
    Write-Output "[CrashTrace.log]: $((Get-Content $ct) -join ' | ')"
}
$bc = Join-Path $pbDir "BC.log"
if (Test-Path $bc) {
    $bcLines = @(Get-Content $bc)
    Write-Output "[BC.log total=$($bcLines.Count), tail 80]:"
    $bcLines | Select-Object -Last 80 | ForEach-Object { Write-Output "  $_" }
}

# 3. List running VMs
$listRes = Run-VmrunSafe "list" 12000
$vmxList = @($listRes.Out -split "`r?`n" | Where-Object { $_ -match '\.vmx$' })
Write-Output "`n--- [3] RUNNING VMX COUNT: $($vmxList.Count) ---"

# Create a clean guest probe batch file (zero quoting headaches!)
$batHost = Join-Path $tmpRoot "probe.bat"
$batContent = @'
@echo off
echo ===DIR_C=== > C:\Windows\Temp\g_out.txt
dir C:\ /b >> C:\Windows\Temp\g_out.txt
echo ===DIR_SSC=== >> C:\Windows\Temp\g_out.txt
dir C:\Ssc /b >> C:\Windows\Temp\g_out.txt
echo ===DIR_DESKTOP=== >> C:\Windows\Temp\g_out.txt
dir "C:\Users\Administrator\Desktop" /b >> C:\Windows\Temp\g_out.txt
echo ===DIR_AGENT=== >> C:\Windows\Temp\g_out.txt
dir C:\VMQueueAgent /b >> C:\Windows\Temp\g_out.txt
echo ===TASKLIST_V=== >> C:\Windows\Temp\g_out.txt
tasklist /v /fo csv >> C:\Windows\Temp\g_out.txt
echo ===WMIC_CMD=== >> C:\Windows\Temp\g_out.txt
wmic process where "name='notepad.exe' or name='PointBlank.exe' or name='ZLauncher.exe' or name='cmd.exe'" get Name,ProcessId,CommandLine >> C:\Windows\Temp\g_out.txt
'@
[System.IO.File]::WriteAllText($batHost, $batContent, [System.Text.Encoding]::ASCII)

# 4. Probe sample VMs: VM 1 (JOB R1), VM 2 (dialog!), VM 11 (white notepad!), VM 15 (white notepad!), VM 9 (TB 1)
Write-Output "`n--- [4] DEEP PROBE SAMPLE VMs (VM 1, VM 2, VM 11, VM 15, VM 9) ---"
foreach ($sn in @('VM 1', 'VM 2', 'VM 11', 'VM 15', 'VM 9')) {
    $vmx = $vmxList | Where-Object { [System.IO.Path]::GetFileNameWithoutExtension($_) -eq $sn } | Select-Object -First 1
    if (-not $vmx) { continue }
    $safe = $sn -replace '\s+', '_'
    $outLocal = Join-Path $tmpRoot "g_$safe.txt"
    $r1 = Run-VmrunSafe "-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$vmx`" `"$batHost`" `"C:\Windows\Temp\probe.bat`"" 10000
    $r2 = Run-VmrunSafe "-T ws -gu Administrator -gp `"`" runProgramInGuest `"$vmx`" `"C:\Windows\System32\cmd.exe`" /c C:\Windows\Temp\probe.bat" 15000
    $r3 = Run-VmrunSafe "-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$vmx`" `"C:\Windows\Temp\g_out.txt`" `"$outLocal`"" 10000
    Write-Output "`n=== $sn (copyIn=$($r1.ExitCode) run=$($r2.ExitCode) copyOut=$($r3.ExitCode)) ==="
    if (Test-Path $outLocal) {
        $lines = Get-Content $outLocal
        $inTasks = $false
        foreach ($l in $lines) {
            if ($l -match '^===TASKLIST_V===') { $inTasks = $true; Write-Output "  $l"; continue }
            if ($l -match '^===WMIC_CMD===') { $inTasks = $false; Write-Output "  $l"; continue }
            if ($inTasks) {
                if ($l -match 'notepad|PointBlank|ZLauncher|Macro|AutoHotkey|GB|VMQueue|Ssc|Crash|Error|pb|BUNDIR|ID|Desktop' -or ($l -match '"Console"' -and $l -notmatch '"N/A"$' -and $l -notmatch 'tasklist|cmd\.exe|conhost|dwm|csrss|winlogon')) {
                    Write-Output "  $l"
                }
            } else {
                if ($l.Trim() -ne '') { Write-Output "  $l" }
            }
        }
    } else {
        Write-Output "  ERR: $($r1.Out) | $($r2.Out) | $($r3.Out)"
    }
}

# 5. Inspect VM 1 & VM 17 C:\Ssc\LogPB.txt & C:\VMQueueAgent\agent.log around 10:45-15:30 + unique event stats!
Write-Output "`n--- [5] VM 1 & VM 17 LogPB.txt + agent.log (10:45-15:30 & EVENT SUMMARY) ---"
foreach ($sn in @('VM 1', 'VM 17', 'VM 11', 'VM 9')) {
    $vmx = $vmxList | Where-Object { [System.IO.Path]::GetFileNameWithoutExtension($_) -eq $sn } | Select-Object -First 1
    if (-not $vmx) { continue }
    $safe = $sn -replace '\s+', '_'
    $lpLocal = Join-Path $tmpRoot "LogPB_$safe.txt"
    $agLocal = Join-Path $tmpRoot "agent_$safe.txt"
    Run-VmrunSafe "-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$vmx`" `"C:\Ssc\LogPB.txt`" `"$lpLocal`"" 10000 | Out-Null
    Run-VmrunSafe "-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$vmx`" `"C:\VMQueueAgent\agent.log`" `"$agLocal`"" 10000 | Out-Null
    Write-Output "`n=== $sn ==="
    if (Test-Path $lpLocal) {
        $lpLines = @(Get-Content $lpLocal)
        Write-Output "  [LogPB.txt lines=$($lpLines.Count)] Event breakdown:"
        $lpLines | ForEach-Object {
            if ($_ -match '\|\s*\d\d:\d\d:\d\d\s*\|\s*(.+)$') {
                $ev = $Matches[1].Trim()
                if ($ev -match '^id_Login:') { 'id_Login' } else { $ev }
            }
        } | Group-Object | Sort-Object Count -Descending | Select-Object -First 15 | ForEach-Object {
            Write-Output ("    {0,5}x  {1}" -f $_.Count, $_.Name)
        }
        Write-Output "  [LogPB.txt around 10:50-15:15 (oldest-to-newest sample)]:"
        $lpLines | Where-Object { $_ -match '29 Desember 2026 \| (10:5|11:|12:|13:|14:|15:0)' } | Select-Object -Last 35 | ForEach-Object { Write-Output "    $_" }
    } else { Write-Output "  [LogPB.txt] not found" }
    if (Test-Path $agLocal) {
        Write-Output "  [agent.log 10:50-15:15]:"
        Get-Content $agLocal | Where-Object { $_ -match '2026-12-29 (10:5|11:|12:|13:|14:|15:0)' } | Select-Object -First 35 | ForEach-Object { Write-Output "    $_" }
    }
}

# 6. Check ALL 36 VMs' C:\Ssc\kode.txt / C:\kode.txt / C:\*.txt + idpb line count + first ID (masked!)
Write-Output "`n--- [6] ALL 36 VMs KODE + IDPB COUNT + LAST LOGPB ---"
$kBatHost = Join-Path $tmpRoot "kchk.bat"
$kBatContent = @'
@echo off
echo START > C:\Windows\Temp\k_out.txt
for %%F in (C:\kode.txt C:\Ssc\kode.txt C:\Ssc\Kode.txt C:\Ssc\setting.txt C:\Ssc\config.txt) do (
  if exist "%%F" (
    echo FILE=%%F >> C:\Windows\Temp\k_out.txt
    type "%%F" >> C:\Windows\Temp\k_out.txt
    echo. >> C:\Windows\Temp\k_out.txt
  )
)
for %%F in (C:\*.txt) do (
  echo ROOTTXT=%%F >> C:\Windows\Temp\k_out.txt
)
tasklist /nh /fi "imagename eq PointBlank.exe" | find /i "PointBlank" >nul && echo PB=ON >> C:\Windows\Temp\k_out.txt || echo PB=OFF >> C:\Windows\Temp\k_out.txt
tasklist /nh /fi "imagename eq notepad.exe" | find /i "notepad" >nul && echo NP=ON >> C:\Windows\Temp\k_out.txt || echo NP=OFF >> C:\Windows\Temp\k_out.txt
'@
[System.IO.File]::WriteAllText($kBatHost, $kBatContent, [System.Text.Encoding]::ASCII)

$sortedVmx = $vmxList | Sort-Object {
    $n = [System.IO.Path]::GetFileNameWithoutExtension($_)
    if ($n -match '(\d+)') { [int]$Matches[1] } else { 999 }
}
foreach ($vmx in $sortedVmx) {
    $vn = [System.IO.Path]::GetFileNameWithoutExtension($vmx)
    $safe = $vn -replace '\s+', '_'
    $outK = Join-Path $tmpRoot "k_$safe.txt"
    Run-VmrunSafe "-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$vmx`" `"$kBatHost`" `"C:\Windows\Temp\kchk.bat`"" 8000 | Out-Null
    Run-VmrunSafe "-T ws -gu Administrator -gp `"`" runProgramInGuest `"$vmx`" `"C:\Windows\System32\cmd.exe`" /c C:\Windows\Temp\kchk.bat" 10000 | Out-Null
    Run-VmrunSafe "-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$vmx`" `"C:\Windows\Temp\k_out.txt`" `"$outK`"" 8000 | Out-Null
    if (Test-Path $outK) {
        $kl = @(Get-Content $outK | Where-Object { $_.Trim() -ne '' -and $_ -ne 'START ' -and $_ -ne 'START' })
        Write-Output "  [$vn] $($kl -join ' | ')"
    } else {
        Write-Output "  [$vn] ERR"
    }
}

Remove-Item $tmpRoot -Recurse -Force -ErrorAction SilentlyContinue
Write-Output "`n=== DIAG_JASLOG1_DEEP v2 DONE @ $(Get-Date -Format 'HH:mm:ss') ==="
