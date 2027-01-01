<#
.SYNOPSIS
    BASECAMP_RELOG_VMS.ps1 v1.0 — Safe Staggered PB Relog (0 VM Reboot) for Basecamp Activation.
    1) Verifies host's LIVE Public IP matches -ExpectedIp (1 network with Basecamp Representative PC).
       If mismatch -> HARD ABORT (0 VMs touched).
    2) Inspects each running VM's PointBlank.exe start time & MacroRecorder.exe status (read-only).
    3) Skips any VM whose PointBlank.exe ALREADY started AFTER -ActivatedSince (already has Basecamp!).
    4) In -Mode RelogPb: relogs ONLY stale VMs in gentle waves (-BatchSize 2..3, -BatchDelaySec 35)
       by closing PointBlank.exe / CB.exe (0 Windows VM reboot!) so MacroRecorder auto-relogs into PB
       and picks up the BASE CAMP badge. If MacroRecorder is not running in a relogged VM, relaunches
       it cleanly in Console Session 1.
    5) Emits structured marker: BASECAMP_RELOG_JSON:{...}
#>
param(
    [Parameter(Mandatory = $true)]
    [string]$ExpectedIp,
    [string]$ActivatedSince = "",
    [ValidateSet("AuditOnly", "RelogPb")]
    [string]$Mode = "RelogPb",
    [int]$BatchSize = 3,
    [int]$BatchDelaySec = 30,
    [int]$MaxVmsToRelog = 0,
    [switch]$ForceAll,
    [switch]$VerifyFirstBatch
)

$ErrorActionPreference = "Continue"

function Log($m) { Write-Output ("[{0}] {1}" -f (Get-Date -Format "HH:mm:ss"), $m) }

$ExpectedIpClean = $ExpectedIp.Trim()
$BatchSize = [math]::Max(1, [math]::Min(6, $BatchSize))
$BatchDelaySec = [math]::Max(10, [math]::Min(120, $BatchDelaySec))

# Parse ActivatedSince (WIB "yyyy-MM-dd HH:mm:ss"), default = 30 min ago if omitted
$cutoffDt = (Get-Date).AddMinutes(-30)
if ($ActivatedSince) {
    try { $cutoffDt = [DateTime]::ParseExact($ActivatedSince.Trim(), "yyyy-MM-dd HH:mm:ss", $null) } catch {
        try { $cutoffDt = [DateTime]::Parse($ActivatedSince.Trim()) } catch {}
    }
}

$summary = [ordered]@{
    ok = $true
    host = $env:COMPUTERNAME
    mode = $Mode
    expectedIp = $ExpectedIpClean
    publicIp = ""
    ipMatched = $false
    activatedSince = $cutoffDt.ToString("yyyy-MM-dd HH:mm:ss")
    totalRunningVms = 0
    alreadyBcCount = 0
    needRelogCount = 0
    reloggedCount = 0
    relogFailedCount = 0
    noPbRunningCount = 0
    guestUnreachableCount = 0
    macroRelaunchedCount = 0
    verifiedNewPbCount = 0
    skippedReason = ""
    finishedAt = ""
}

function Emit-Summary {
    $summary.finishedAt = (Get-Date).ToString("yyyy-MM-dd HH:mm:ss")
    Write-Output ("BASECAMP_RELOG_JSON:" + ($summary | ConvertTo-Json -Compress -Depth 4))
}

# 1. MANDATORY LIVE PUBLIC IP GUARD
$pubIp = ""
foreach ($u in @("https://api.ipify.org?format=text", "https://ifconfig.me/ip", "https://icanhazip.com")) {
    try {
        $p = (Invoke-RestMethod -Uri $u -TimeoutSec 6 -ErrorAction Stop).ToString().Trim()
        if ($p -match '^\d{1,3}(\.\d{1,3}){3}$') { $pubIp = $p; break }
    } catch {}
}
$summary.publicIp = $pubIp

if (-not $pubIp) {
    $summary.ok = $false
    $summary.skippedReason = "PUBLIC_IP_CHECK_FAILED"
    Log "ABORT|PUBLIC_IP_CHECK_FAILED (tidak dapat cek IP Publik — 0 VM disentuh)"
    Emit-Summary
    exit 0
}

if ($pubIp -ne $ExpectedIpClean) {
    $summary.ok = $false
    $summary.ipMatched = $false
    $summary.skippedReason = "IP_MISMATCH"
    Log "ABORT|IP_MISMATCH|PublicIP=$pubIp != ExpectedBC=$ExpectedIpClean (PC ini TIDAK 1 jaringan dengan PC Perwakilan — 0 VM disentuh!)"
    Emit-Summary
    exit 0
}
$summary.ipMatched = $true
Log "IP_GUARD_OK|PublicIP=$pubIp == ExpectedBC=$ExpectedIpClean | Mode=$Mode | Cutoff=$($summary.activatedSince) | Batch=$BatchSize/${BatchDelaySec}s"

# 2. Locate vmrun
$vmrun = @(
    "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe",
    "C:\Program Files\VMware\VMware Workstation\vmrun.exe",
    "C:\Program Files (x86)\VMware\VMware VIX\vmrun.exe",
    "C:\Program Files\VMware\VMware VIX\vmrun.exe"
) | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1

if (-not $vmrun) {
    $summary.ok = $false
    $summary.skippedReason = "NO_VMRUN"
    Log "ABORT|NO_VMRUN"
    Emit-Summary
    exit 0
}

function Invoke-VmrunProc([string]$argStr, [int]$timeoutMs = 12000) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $vmrun
    $psi.Arguments = $argStr
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $p = [System.Diagnostics.Process]::Start($psi)
    $outT = $p.StandardOutput.ReadToEndAsync()
    $errT = $p.StandardError.ReadToEndAsync()
    $ok = $p.WaitForExit($timeoutMs)
    if (-not $ok) { try { $p.Kill() } catch {} }
    $ec = if ($ok) { $p.ExitCode } else { -99 }
    $outStr = ""; $errStr = ""
    try { $outStr = $outT.GetAwaiter().GetResult() } catch {}
    try { $errStr = $errT.GetAwaiter().GetResult() } catch {}
    try { $p.Dispose() } catch {}
    return [PSCustomObject]@{ ExitCode = $ec; Out = $outStr; Err = $errStr }
}

$listOut = & $vmrun -T ws list 2>&1
$running = @($listOut | Where-Object { $_ -match '(?i)\.vmx$' } | ForEach-Object { ([string]$_).Trim() })
$summary.totalRunningVms = $running.Count
Log "Running VMs: $($running.Count)"
if ($running.Count -eq 0) {
    $summary.skippedReason = "NO_RUNNING_VMS"
    Emit-Summary
    exit 0
}

# Build VM list: JOB VMs first, TB VMs last (so room stays anchored during JOB relog!)
$vmInfos = New-Object 'System.Collections.Generic.List[object]'
foreach ($vmx in $running) {
    $base = [System.IO.Path]::GetFileNameWithoutExtension($vmx)
    $disp = $base
    try {
        $txt = [System.IO.File]::ReadAllText($vmx)
        if ($txt -match '(?m)^displayName\s*=\s*"([^"]+)"') { $disp = $Matches[1].Trim() }
    } catch {}
    $num = 0
    if ($disp -match '(?i)\b(?:VM|VMP)\s*(\d+)\b') { $num = [int]$Matches[1] }
    elseif ($base -match '(\d+)') { $num = [int]$Matches[1] }
    $isTb = ($disp -match '(?i)(^|[\s\-_|])TB\d*($|[\s\-_|])') -or ($base -match '(?i)(^|[\s\-_|])TB\d*($|[\s\-_|])') -or ($num -gt 0 -and ($num % 9 -eq 0))
    $vmInfos.Add([PSCustomObject]@{ Vmx = $vmx; Base = $base; Disp = $disp; Num = $num; IsTb = $isTb })
}
$orderedVms = @($vmInfos | Sort-Object @{Expression={$_.IsTb}}, @{Expression={$_.Num}}, @{Expression={$_.Disp}})

# Guest helper VBScript: reads PointBlank.exe CreationDate & MacroRecorder.exe count cleanly (instant, works on Win7/Win10 guest!)
$tmpDir = Join-Path $env:TEMP ("bc_relog_" + (Get-Date -Format "yyyyMMdd_HHmmssfff"))
New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null

$probeVbs = @'
On Error Resume Next
Dim wmi, fso, ts, procs, p, pbStart, pbPid, mcrCnt, zCnt
Set fso = CreateObject("Scripting.FileSystemObject")
Set wmi = GetObject("winmgmts:\\.\root\cimv2")
pbStart = "" : pbPid = 0 : mcrCnt = 0 : zCnt = 0
If Err.Number = 0 Then
  Set procs = wmi.ExecQuery("SELECT Name, ProcessId, CreationDate FROM Win32_Process WHERE Name='PointBlank.exe' OR Name='MacroRecorder.exe' OR Name='MacroRecorder64.exe' OR Name='PBLauncher.exe' OR Name='ZLauncher.exe'")
  For Each p In procs
    Dim nm : nm = LCase(CStr(p.Name))
    If nm = "pointblank.exe" Then
      pbPid = CLng(p.ProcessId)
      pbStart = Left(CStr(p.CreationDate), 14)
    ElseIf nm = "macrorecorder.exe" Or nm = "macrorecorder64.exe" Then
      mcrCnt = mcrCnt + 1
    ElseIf nm = "pblauncher.exe" Or nm = "zlauncher.exe" Then
      zCnt = zCnt + 1
    End If
  Next
End If
Set ts = fso.CreateTextFile("C:\Windows\Temp\_bc_probe.txt", True)
ts.WriteLine "PB_PID=" & pbPid & "|PB_START=" & pbStart & "|MCR=" & mcrCnt & "|LNCH=" & zCnt
ts.Close
'@

$relogVbs = @'
On Error Resume Next
Dim sh
Set sh = CreateObject("WScript.Shell")
sh.Run "cmd /c taskkill /F /IM PointBlank.exe /IM CB.exe /IM PBLauncher.exe /IM ZLauncher.exe >nul 2>&1", 0, True
'@

$launchMcrVbs = @'
On Error Resume Next
Dim fso, sh, lnk1, lnk2
Set fso = CreateObject("Scripting.FileSystemObject")
Set sh = CreateObject("WScript.Shell")
lnk1 = "C:\Users\Administrator\Desktop\_Single X-Code AIO.lnk"
lnk2 = "C:\Users\Administrator\AppData\Roaming\Microsoft\Windows\Start Menu\Programs\Startup\_Single X-Code AIO.lnk"
If fso.FileExists(lnk1) Then
  sh.Run """" & lnk1 & """", 1, False
ElseIf fso.FileExists(lnk2) Then
  sh.Run """" & lnk2 & """", 1, False
End If
'@

$schMcrBat = @'
@echo off
schtasks /Delete /TN "_BcRelogMcrS1" /F >nul 2>&1
schtasks /Create /TN "_BcRelogMcrS1" /TR "C:\Windows\System32\wscript.exe //nologo C:\Windows\Temp\_bc_launch_mcr.vbs" /SC ONCE /ST 23:59 /RU Administrator /IT /F >nul 2>&1
schtasks /Run /TN "_BcRelogMcrS1" >nul 2>&1
ping -n 3 127.0.0.1 >nul
schtasks /Delete /TN "_BcRelogMcrS1" /F >nul 2>&1
exit /b 0
'@

$probeHost = Join-Path $tmpDir "_bc_probe.vbs"
$relogHost = Join-Path $tmpDir "_bc_relog.vbs"
$launchHost = Join-Path $tmpDir "_bc_launch_mcr.vbs"
$schHost = Join-Path $tmpDir "_bc_sch_mcr.bat"
[System.IO.File]::WriteAllText($probeHost, $probeVbs, [System.Text.Encoding]::ASCII)
[System.IO.File]::WriteAllText($relogHost, $relogVbs, [System.Text.Encoding]::ASCII)
[System.IO.File]::WriteAllText($launchHost, $launchMcrVbs, [System.Text.Encoding]::ASCII)
[System.IO.File]::WriteAllText($schHost, $schMcrBat, [System.Text.Encoding]::ASCII)

function Probe-GuestPb([string]$vmxPath, [int]$idx) {
    $c1 = Invoke-VmrunProc "-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$vmxPath`" `"$probeHost`" `"C:\Windows\Temp\_bc_probe.vbs`"" 10000
    if ($c1.ExitCode -ne 0) { return [PSCustomObject]@{ Reachable = $false; PbPid = 0; PbStartDt = $null; Mcr = 0; Lnch = 0 } }
    $r1 = Invoke-VmrunProc "-T ws -gu Administrator -gp `"`" runProgramInGuest `"$vmxPath`" `"C:\Windows\System32\wscript.exe`" //nologo C:\Windows\Temp\_bc_probe.vbs" 10000
    $dst = Join-Path $tmpDir ("prb_" + $idx + ".txt")
    $c2 = Invoke-VmrunProc "-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$vmxPath`" `"C:\Windows\Temp\_bc_probe.txt`" `"$dst`"" 10000
    if ($c2.ExitCode -ne 0 -or -not (Test-Path -LiteralPath $dst)) {
        return [PSCustomObject]@{ Reachable = $false; PbPid = 0; PbStartDt = $null; Mcr = 0; Lnch = 0 }
    }
    $line = ([System.IO.File]::ReadAllText($dst)).Trim()
    $pbPid = 0; $pbStartDt = $null; $mcr = 0; $lnch = 0
    if ($line -match 'PB_PID=(\d+)\|PB_START=([^|]*)\|MCR=(\d+)\|LNCH=(\d+)') {
        $pbPid = [int]$Matches[1]
        $rawDt = $Matches[2].Trim()
        $mcr = [int]$Matches[3]
        $lnch = [int]$Matches[4]
        if ($rawDt.Length -eq 14) {
            try { $pbStartDt = [DateTime]::ParseExact($rawDt, "yyyyMMddHHmmss", $null) } catch {}
        }
    }
    return [PSCustomObject]@{ Reachable = $true; PbPid = $pbPid; PbStartDt = $pbStartDt; Mcr = $mcr; Lnch = $lnch }
}

# 3. Probe all running VMs to identify ONLY those needing PB relog
$targets = New-Object 'System.Collections.Generic.List[object]'
$idx = 0
foreach ($vm in $orderedVms) {
    $idx++
    $pr = Probe-GuestPb $vm.Vmx $idx
    if (-not $pr.Reachable) {
        $summary.guestUnreachableCount++
        Log "  [UNREACH] $($vm.Disp)"
        continue
    }
    if ($pr.PbPid -eq 0) {
        $summary.noPbRunningCount++
        if ($pr.Lnch -gt 0) {
            Log "  [LAUNCHING] $($vm.Disp) (sedang buka PB — otomatis kena BC)"
            $summary.alreadyBcCount++
        } else {
            Log "  [NO_PB] $($vm.Disp) (MCR=$($pr.Mcr))"
        }
        continue
    }
    $isStale = $ForceAll -or ($null -eq $pr.PbStartDt) -or ($pr.PbStartDt -lt $cutoffDt)
    if ($isStale) {
        $summary.needRelogCount++
        $targets.Add([PSCustomObject]@{ Vm = $vm; Probe = $pr })
        $stStr = if ($pr.PbStartDt) { $pr.PbStartDt.ToString("HH:mm:ss") } else { "?" }
        Log "  [NEED_RELOG] $($vm.Disp) | PB_Start=$stStr (< $($cutoffDt.ToString('HH:mm:ss'))) | MCR=$($pr.Mcr)"
    } else {
        $summary.alreadyBcCount++
        Log "  [ALREADY_BC] $($vm.Disp) | PB_Start=$($pr.PbStartDt.ToString('HH:mm:ss')) (>= $($cutoffDt.ToString('HH:mm:ss')))"
    }
}

Log "SCAN_SUMMARY: Running=$($summary.totalRunningVms) AlreadyBC=$($summary.alreadyBcCount) NeedRelog=$($summary.needRelogCount) NoPB=$($summary.noPbRunningCount) Unreach=$($summary.guestUnreachableCount)"

if ($Mode -eq "AuditOnly" -or $targets.Count -eq 0) {
    try { Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue } catch {}
    Emit-Summary
    exit 0
}

# 4. Execute Gentle Staggered PB Relog ONLY on stale VMs
$effectiveTargets = if ($MaxVmsToRelog -gt 0 -and $targets.Count -gt $MaxVmsToRelog) {
    @($targets | Select-Object -First $MaxVmsToRelog)
} else {
    @($targets)
}

$totalWaves = [math]::Ceiling($effectiveTargets.Count / $BatchSize)
$firstWaveVms = @()

for ($w = 0; $w -lt $totalWaves; $w++) {
    $start = $w * $BatchSize
    $end = [math]::Min($start + $BatchSize - 1, $effectiveTargets.Count - 1)
    $wave = $effectiveTargets[$start..$end]
    Log ("--- WAVE {0}/{1} ({2} VM) ---" -f ($w + 1), $totalWaves, $wave.Count)
    foreach ($item in $wave) {
        $vm = $item.Vm
        $pr = $item.Probe
        $cp = Invoke-VmrunProc "-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$($vm.Vmx)`" `"$relogHost`" `"C:\Windows\Temp\_bc_relog.vbs`"" 10000
        if ($cp.ExitCode -ne 0) {
            $summary.relogFailedCount++
            Log "  [FAIL_COPY] $($vm.Disp)"
            continue
        }
        $rk = Invoke-VmrunProc "-T ws -gu Administrator -gp `"`" runProgramInGuest `"$($vm.Vmx)`" `"C:\Windows\System32\wscript.exe`" //nologo C:\Windows\Temp\_bc_relog.vbs" 12000
        if ($rk.ExitCode -eq 0) {
            $summary.reloggedCount++
            Log "  [RELOG_SENT] $($vm.Disp) (PointBlank.exe ditutup -> auto-relog via Macro)"
            if ($w -eq 0) { $firstWaveVms += $vm }
            # If MacroRecorder was NOT running, relaunch it safely in Session 1!
            if ($pr.Mcr -eq 0) {
                Invoke-VmrunProc "-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$($vm.Vmx)`" `"$launchHost`" `"C:\Windows\Temp\_bc_launch_mcr.vbs`"" 10000 | Out-Null
                Invoke-VmrunProc "-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$($vm.Vmx)`" `"$schHost`" `"C:\Windows\Temp\_bc_sch_mcr.bat`"" 10000 | Out-Null
                Invoke-VmrunProc "-T ws -gu Administrator -gp `"`" runProgramInGuest `"$($vm.Vmx)`" `"C:\Windows\System32\cmd.exe`" /c C:\Windows\Temp\_bc_sch_mcr.bat" 15000 | Out-Null
                $summary.macroRelaunchedCount++
                Log "  [MCR_LAUNCH] $($vm.Disp) (MacroRecorder sempat mati -> dinyalakan di Session 1)"
            }
        } else {
            $summary.relogFailedCount++
            Log "  [FAIL_EXEC] $($vm.Disp) (Exit=$($rk.ExitCode))"
        }
    }
    if ($w -lt ($totalWaves - 1)) {
        Start-Sleep -Seconds $BatchDelaySec
    }
}

# Optional quick verification of Wave 1 (used for canary test to confirm PB relaunched with fresh StartTime!)
if ($VerifyFirstBatch -and $firstWaveVms.Count -gt 0) {
    Log "Menunggu 40 detik untuk verifikasi Wave 1 sudah auto-login PB baru..."
    Start-Sleep -Seconds 40
    $vIdx = 900
    foreach ($vm in $firstWaveVms) {
        $vIdx++
        $vPr = Probe-GuestPb $vm.Vmx $vIdx
        $stStr = if ($vPr.PbStartDt) { $vPr.PbStartDt.ToString("HH:mm:ss") } else { "NONE" }
        $isFresh = ($vPr.PbPid -gt 0 -and $null -ne $vPr.PbStartDt -and $vPr.PbStartDt -ge $cutoffDt)
        if ($isFresh) { $summary.verifiedNewPbCount++ }
        Log "  [VERIFY] $($vm.Disp) | PB_PID=$($vPr.PbPid) | PB_Start=$stStr | LNCH=$($vPr.Lnch) | MCR=$($vPr.Mcr) | FreshBC=$isFresh"
    }
}

try { Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue } catch {}
Log "DONE: Relogged=$($summary.reloggedCount)/$($summary.needRelogCount) AlreadyBC=$($summary.alreadyBcCount) Failed=$($summary.relogFailedCount)"
Emit-Summary
