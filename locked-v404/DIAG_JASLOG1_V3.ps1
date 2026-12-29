# ============================================================================
# DIAG_JASLOG1_V3.ps1 — Clean 100% READ-ONLY audit (no WMIC UTF-16 null bytes!)
# ============================================================================
$ErrorActionPreference = 'SilentlyContinue'
$ProgressPreference = 'SilentlyContinue'

$vmrun = "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe"
$tmpRoot = "C:\Windows\Temp\diag_jaslog1_v3"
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
Write-Output "  DIAG_JASLOG1_V3 | $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')"
Write-Output "======================================================================"

$listRes = Run-VmrunSafe "list" 12000
$vmxList = @($listRes.Out -split "`r?`n" | Where-Object { $_ -match '\.vmx$' })
$sortedVmx = $vmxList | Sort-Object {
    $n = [System.IO.Path]::GetFileNameWithoutExtension($_)
    if ($n -match '(\d+)') { [int]$Matches[1] } else { 999 }
}
Write-Output "Running VMX: $($sortedVmx.Count)"

# Clean ASCII batch file (NO WMIC!)
$batHost = Join-Path $tmpRoot "chk3.bat"
$batContent = @'
@echo off
echo ===KODE=== > C:\Windows\Temp\c3.txt
for /f "delims=" %%A in ('dir /b C:\BUNDIR* 2^>nul') do echo KODE=%%A >> C:\Windows\Temp\c3.txt
for /f "delims=" %%A in ('dir /b C:\ID 2^>nul') do echo IDFILE=%%A >> C:\Windows\Temp\c3.txt
echo ===PROCS=== >> C:\Windows\Temp\c3.txt
tasklist /v /fo csv /nh >> C:\Windows\Temp\c3.txt
'@
[System.IO.File]::WriteAllText($batHost, $batContent, [System.Text.Encoding]::ASCII)

# 1. ALL 36 VMs: KODE + PROCS + WINDOW TITLES (Notepad / PB / ZLauncher / Macro) + LogPB top 2
Write-Output "`n--- [1] ALL 36 VMs LIVE KODE + WINDOWS + LATEST LOGPB ---"
foreach ($vmx in $sortedVmx) {
    $vn = [System.IO.Path]::GetFileNameWithoutExtension($vmx)
    $safe = $vn -replace '\s+', '_'
    $outC = Join-Path $tmpRoot "c3_$safe.txt"
    $lpLocal = Join-Path $tmpRoot "lp_$safe.txt"
    Run-VmrunSafe "-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$vmx`" `"$batHost`" `"C:\Windows\Temp\chk3.bat`"" 8000 | Out-Null
    Run-VmrunSafe "-T ws -gu Administrator -gp `"`" runProgramInGuest `"$vmx`" `"C:\Windows\System32\cmd.exe`" /c C:\Windows\Temp\chk3.bat" 10000 | Out-Null
    Run-VmrunSafe "-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$vmx`" `"C:\Windows\Temp\c3.txt`" `"$outC`"" 8000 | Out-Null
    Run-VmrunSafe "-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$vmx`" `"C:\Ssc\LogPB.txt`" `"$lpLocal`"" 6000 | Out-Null

    $kodes = @()
    $idFiles = @()
    $procs = @()
    if (Test-Path $outC) {
        foreach ($l in (Get-Content $outC)) {
            if ($l -match '^KODE=(.+)$') { $kodes += $Matches[1].Trim() }
            elseif ($l -match '^IDFILE=(.+)$') { $idFiles += $Matches[1].Trim() }
            elseif ($l -match '^"([^"]+)","[^"]+","Console","[^"]+","([^"]+)","[^"]+","[^"]+","[^"]+","([^"]*)"') {
                $img = $Matches[1]; $mem = $Matches[2]; $ttl = $Matches[3]
                if ($img -match 'PointBlank|ZLauncher|MacroRecorder|notepad|VMQueueAgent|PBLauncher|Crash' -or ($ttl -ne 'N/A' -and $ttl -ne '' -and $img -notmatch 'cmd\.exe|conhost|tasklist|dwm|explorer')) {
                    $procs += "$img($mem)[$ttl]"
                }
            }
        }
    }
    $lpTop = ""
    if (Test-Path $lpLocal) {
        $lpTop = ((Get-Content $lpLocal -TotalCount 4 | Where-Object { $_.Trim() -ne '' }) | Select-Object -First 2) -join ' ;; '
    }
    Write-Output ("  [{0,-5}] KODE=({1}) | ID=({2}) | PROCS=[{3}] | LP=[{4}]" -f $vn, ($kodes -join ';'), ($idFiles -join ','), ($procs -join ', '), $lpTop)
}

# 2. Deep LogPB & agent.log history around 10:50-15:30 on VM 1, VM 11, VM 17, VM 25, VM 9, VM 18
Write-Output "`n--- [2] ONSET TIMELINE (10:50-15:30) + EVENT STATS ON SAMPLE VMs ---"
foreach ($sn in @('VM 1', 'VM 11', 'VM 17', 'VM 25', 'VM 9', 'VM 18')) {
    $vmx = $sortedVmx | Where-Object { [System.IO.Path]::GetFileNameWithoutExtension($_) -eq $sn } | Select-Object -First 1
    if (-not $vmx) { continue }
    $safe = $sn -replace '\s+', '_'
    $lpLocal = Join-Path $tmpRoot "lp_$safe.txt"
    $agLocal = Join-Path $tmpRoot "ag_$safe.txt"
    Run-VmrunSafe "-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$vmx`" `"C:\VMQueueAgent\agent.log`" `"$agLocal`"" 8000 | Out-Null

    Write-Output "`n=== $sn ==="
    if (Test-Path $lpLocal) {
        $lpLines = @(Get-Content $lpLocal)
        Write-Output "  LogPB lines=$($lpLines.Count) | Event counts:"
        $lpLines | ForEach-Object {
            if ($_ -match '\|\s*\d\d:\d\d:\d\d\s*\|\s*(.+)$') {
                $ev = $Matches[1].Trim()
                if ($ev -match '^id_Login:') { 'id_Login' } else { $ev }
            }
        } | Group-Object | Sort-Object Count -Descending | Select-Object -First 12 | ForEach-Object {
            Write-Output ("    {0,5}x  {1}" -f $_.Count, $_.Name)
        }
        Write-Output "  LogPB 10:50-15:10 (chronological tail 30):"
        $sub = @($lpLines | Where-Object { $_ -match '29 Desember 2026 \| (10:5|11:|12:|13:|14:|15:0)' })
        $sub | Select-Object -First 30 | ForEach-Object { Write-Output "    $_" }
    } else {
        Write-Output "  LogPB.txt NOT FOUND"
    }
    if (Test-Path $agLocal) {
        Write-Output "  agent.log 10:50-15:10 (first 25):"
        Get-Content $agLocal | Where-Object { $_ -match '2026-12-29 (10:5|11:|12:|13:|14:|15:0)' } | Select-Object -First 25 | ForEach-Object { Write-Output "    $_" }
    }
}

# 3. Also inspect C:\ID\* content (username ONLY, password masked!) and C:\VMQueueAgent\config.ini on VM 1 & VM 11
Write-Output "`n--- [3] VM 1 & VM 11: C:\ID\ FILES (MASKED) & AGENT CONFIG ---"
foreach ($sn in @('VM 1', 'VM 11', 'VM 9')) {
    $vmx = $sortedVmx | Where-Object { [System.IO.Path]::GetFileNameWithoutExtension($_) -eq $sn } | Select-Object -First 1
    if (-not $vmx) { continue }
    $safe = $sn -replace '\s+', '_'
    $cfgLocal = Join-Path $tmpRoot "cfg_$safe.ini"
    Run-VmrunSafe "-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$vmx`" `"C:\VMQueueAgent\config.ini`" `"$cfgLocal`"" 8000 | Out-Null
    Write-Output "=== $sn VMQueueAgent\config.ini ==="
    if (Test-Path $cfgLocal) {
        Get-Content $cfgLocal | ForEach-Object {
            if ($_ -match '(?i)(pass|secret|token)') { Write-Output "  $(($_ -split '=')[0])=***" } else { Write-Output "  $_" }
        }
    }
    # Check idpb file inside C:\ID\
    $idLocal = Join-Path $tmpRoot "idpb_$safe.txt"
    foreach ($cand in @('C:\ID\idpb.txt', 'C:\ID\idpw.txt', 'C:\ID\id.txt')) {
        $r = Run-VmrunSafe "-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$vmx`" `"$cand`" `"$idLocal`"" 6000
        if (Test-Path $idLocal) {
            $idL = @(Get-Content $idLocal)
            Write-Output "=== $sn $cand ($($idL.Count) lines) ==="
            $idL | Select-Object -First 10 | ForEach-Object {
                $u = ($_ -split '[\s:|,;]')[0]
                Write-Output "  user=$u (len=$($_.Length))"
            }
            Remove-Item $idLocal -Force
        }
    }
}

# 4. Also check if any Notepad window was open -> capture screen of VM 2 and VM 11? Skip binary; check C:\Ssc\X folder!
$xBat = Join-Path $tmpRoot "xchk.bat"
[System.IO.File]::WriteAllText($xBat, "@echo off`r`ndir C:\Ssc\X /b > C:\Windows\Temp\xout.txt`r`n", [System.Text.Encoding]::ASCII)
$vm11 = $sortedVmx | Where-Object { [System.IO.Path]::GetFileNameWithoutExtension($_) -eq 'VM 11' } | Select-Object -First 1
if ($vm11) {
    $xLoc = Join-Path $tmpRoot "xout.txt"
    Run-VmrunSafe "-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$vm11`" `"$xBat`" `"C:\Windows\Temp\xchk.bat`"" 6000 | Out-Null
    Run-VmrunSafe "-T ws -gu Administrator -gp `"`" runProgramInGuest `"$vm11`" `"C:\Windows\System32\cmd.exe`" /c C:\Windows\Temp\xchk.bat" 8000 | Out-Null
    Run-VmrunSafe "-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$vm11`" `"C:\Windows\Temp\xout.txt`" `"$xLoc`"" 6000 | Out-Null
    if (Test-Path $xLoc) { Write-Output "`n--- [4] VM 11 C:\Ssc\X ---`n$((Get-Content $xLoc) -join ', ')" }
}

Remove-Item $tmpRoot -Recurse -Force -ErrorAction SilentlyContinue
Write-Output "`n=== DIAG_JASLOG1_V3 DONE @ $(Get-Date -Format 'HH:mm:ss') ==="
