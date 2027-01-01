<#
.SYNOPSIS
    BASECAMP_RELOG_VMS.ps1 v1.1 — Fast Single-Pass Staggered PB Relog (0 VM Reboot) for Basecamp Activation.
    1) Verifies host's LIVE Public IP matches -ExpectedIp (1 network with Basecamp Representative PC).
       If mismatch -> HARD ABORT (0 VMs touched).
    2) Single-pass guest script per VM (JOB VMs first, TB VMs last):
       - Reads PointBlank.exe CreationDate & MacroRecorder.exe status.
       - If PointBlank.exe ALREADY started >= -ActivatedSince -> SKIP (ALREADY_BC).
       - If PointBlank.exe started < -ActivatedSince -> closes PointBlank.exe/CB.exe (0 Windows VM reboot!)
         so MacroRecorder auto-relogs PB & picks up BASE CAMP badge.
       - If MacroRecorder was not running, relaunches it cleanly in Console Session 1 (/IT).
    3) Staggers every -BatchSize relogged VMs with -BatchDelaySec pause so CPU/RAM/rooms stay rock-solid.
    4) Emits structured marker: BASECAMP_RELOG_JSON:{...}
#>
param(
    [Parameter(Mandatory = $true)]
    [string]$ExpectedIp,
    [string]$ActivatedSince = "",
    [ValidateSet("AuditOnly", "RelogPb")]
    [string]$Mode = "RelogPb",
    [int]$BatchSize = 3,
    [int]$BatchDelaySec = 20,
    [int]$MaxVmsToRelog = 0,
    [switch]$ForceAll
)

$ErrorActionPreference = "Continue"

function Log($m) { Write-Output ("[{0}] {1}" -f (Get-Date -Format "HH:mm:ss"), $m) }

$ExpectedIpClean = $ExpectedIp.Trim()
$BatchSize = [math]::Max(1, [math]::Min(6, $BatchSize))
$BatchDelaySec = [math]::Max(8, [math]::Min(120, $BatchDelaySec))

$cutoffDt = (Get-Date).AddMinutes(-30)
if ($ActivatedSince) {
    try { $cutoffDt = [DateTime]::ParseExact($ActivatedSince.Trim(), "yyyy-MM-dd HH:mm:ss", $null) } catch {
        try { $cutoffDt = [DateTime]::Parse($ActivatedSince.Trim()) } catch {}
    }
}
$cutoffStamp = $cutoffDt.ToString("yyyyMMddHHmmss")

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
    Log "ABORT|PUBLIC_IP_CHECK_FAILED (0 VM disentuh)"
    Emit-Summary
    exit 0
}

if ($pubIp -ne $ExpectedIpClean) {
    $summary.ok = $false
    $summary.ipMatched = $false
    $summary.skippedReason = "IP_MISMATCH"
    Log "ABORT|IP_MISMATCH|PublicIP=$pubIp != ExpectedBC=$ExpectedIpClean (0 VM disentuh!)"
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

# Order: JOB VMs first, TB VMs last (rooms stay anchored during JOB relog!)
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

$tmpDir = Join-Path $env:TEMP ("bc_relog_" + (Get-Date -Format "yyyyMMdd_HHmmssfff"))
New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null

# Single-pass guest VBScript: args = cutoffStamp mode(AuditOnly|RelogPb) force(0|1)
$onePassVbs = @'
On Error Resume Next
Dim wmi, fso, sh, ts, procs, p, pbStart, pbPid, mcrCnt, zCnt, cutoff, mode, forceAll, actionTaken, mcrLaunched
Set fso = CreateObject("Scripting.FileSystemObject")
Set sh  = CreateObject("WScript.Shell")
cutoff = "" : mode = "AuditOnly" : forceAll = "0"
If WScript.Arguments.Count >= 1 Then cutoff = Trim(WScript.Arguments(0))
If WScript.Arguments.Count >= 2 Then mode = Trim(WScript.Arguments(1))
If WScript.Arguments.Count >= 3 Then forceAll = Trim(WScript.Arguments(2))

pbStart = "" : pbPid = 0 : mcrCnt = 0 : zCnt = 0 : actionTaken = "NONE" : mcrLaunched = 0
Set wmi = GetObject("winmgmts:\\.\root\cimv2")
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

If pbPid = 0 Then
  If zCnt > 0 Then
    actionTaken = "LAUNCHING"
  Else
    actionTaken = "NO_PB"
  End If
Else
  Dim isStale : isStale = False
  If forceAll = "1" Or Len(pbStart) <> 14 Or Len(cutoff) <> 14 Then
    isStale = True
  ElseIf StrComp(pbStart, cutoff, 1) < 0 Then
    isStale = True
  End If

  If Not isStale Then
    actionTaken = "ALREADY_BC"
  ElseIf mode = "RelogPb" Then
    sh.Run "cmd /c taskkill /F /IM PointBlank.exe /IM CB.exe /IM PBLauncher.exe /IM ZLauncher.exe >nul 2>&1", 0, True
    actionTaken = "RELOGGED"
    If mcrCnt = 0 Then
      Dim lnk1, lnk2, trCmd
      lnk1 = "C:\Users\Administrator\Desktop\_Single X-Code AIO.lnk"
      lnk2 = "C:\Users\Administrator\AppData\Roaming\Microsoft\Windows\Start Menu\Programs\Startup\_Single X-Code AIO.lnk"
      trCmd = ""
      If fso.FileExists(lnk1) Then
        trCmd = "cmd /c start """" """ & lnk1 & """"
      ElseIf fso.FileExists(lnk2) Then
        trCmd = "cmd /c start """" """ & lnk2 & """"
      End If
      If Len(trCmd) > 0 Then
        sh.Run "schtasks /Delete /TN _BcRelogMcrS1 /F >nul 2>&1", 0, True
        sh.Run "schtasks /Create /TN _BcRelogMcrS1 /TR """ & Replace(trCmd, """", "\""") & """ /SC ONCE /ST 23:59 /RU Administrator /IT /F >nul 2>&1", 0, True
        sh.Run "schtasks /Run /TN _BcRelogMcrS1 >nul 2>&1", 0, True
        WScript.Sleep 1500
        sh.Run "schtasks /Delete /TN _BcRelogMcrS1 /F >nul 2>&1", 0, True
        mcrLaunched = 1
      End If
    End If
  Else
    actionTaken = "NEED_RELOG"
  End If
End If

Set ts = fso.CreateTextFile("C:\Windows\Temp\_bc_onepass.txt", True)
ts.WriteLine "ACT=" & actionTaken & "|PB_PID=" & pbPid & "|PB_START=" & pbStart & "|MCR=" & mcrCnt & "|MCR_L=" & mcrLaunched
ts.Close
'@

$onePassHost = Join-Path $tmpDir "_bc_onepass.vbs"
[System.IO.File]::WriteAllText($onePassHost, $onePassVbs, [System.Text.Encoding]::ASCII)

$forceFlag = if ($ForceAll) { "1" } else { "0" }
$reloggedInWave = 0
$waveNo = 1
$idx = 0

foreach ($vm in $orderedVms) {
    $idx++
    $effectiveMode = $Mode
    if ($Mode -eq "RelogPb" -and $MaxVmsToRelog -gt 0 -and $summary.reloggedCount -ge $MaxVmsToRelog) {
        $effectiveMode = "AuditOnly"
    }

    $c1 = Invoke-VmrunProc "-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$($vm.Vmx)`" `"$onePassHost`" `"C:\Windows\Temp\_bc_onepass.vbs`"" 10000
    if ($c1.ExitCode -ne 0) {
        $summary.guestUnreachableCount++
        Log "  [UNREACH] $($vm.Disp)"
        continue
    }
    $r1 = Invoke-VmrunProc "-T ws -gu Administrator -gp `"`" runProgramInGuest `"$($vm.Vmx)`" `"C:\Windows\System32\wscript.exe`" //nologo C:\Windows\Temp\_bc_onepass.vbs $cutoffStamp $effectiveMode $forceFlag" 12000
    $dst = Join-Path $tmpDir ("res_" + $idx + ".txt")
    $c2 = Invoke-VmrunProc "-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$($vm.Vmx)`" `"C:\Windows\Temp\_bc_onepass.txt`" `"$dst`"" 10000
    if ($c2.ExitCode -ne 0 -or -not (Test-Path -LiteralPath $dst)) {
        $summary.relogFailedCount++
        Log "  [READ_ERR] $($vm.Disp)"
        continue
    }
    $line = ([System.IO.File]::ReadAllText($dst)).Trim()
    $act = "UNKNOWN"; $pbStart = ""; $mcr = 0; $mcrL = 0
    if ($line -match 'ACT=([^|]+)\|PB_PID=(\d+)\|PB_START=([^|]*)\|MCR=(\d+)\|MCR_L=(\d+)') {
        $act = $Matches[1].Trim()
        $pbStart = $Matches[3].Trim()
        $mcr = [int]$Matches[4]
        $mcrL = [int]$Matches[5]
    }
    $stFmt = if ($pbStart.Length -eq 14) { "$($pbStart.Substring(8,2)):$($pbStart.Substring(10,2)):$($pbStart.Substring(12,2))" } else { "-" }

    switch ($act) {
        "ALREADY_BC" {
            $summary.alreadyBcCount++
            Log "  [ALREADY_BC] $($vm.Disp) | PB_Start=$stFmt"
        }
        "LAUNCHING" {
            $summary.alreadyBcCount++
            $summary.noPbRunningCount++
            Log "  [LAUNCHING]  $($vm.Disp)"
        }
        "NO_PB" {
            $summary.noPbRunningCount++
            Log "  [NO_PB]      $($vm.Disp) | MCR=$mcr"
        }
        "NEED_RELOG" {
            $summary.needRelogCount++
            Log "  [NEED_RELOG] $($vm.Disp) | PB_Start=$stFmt"
        }
        "RELOGGED" {
            $summary.needRelogCount++
            $summary.reloggedCount++
            if ($mcrL -gt 0) { $summary.macroRelaunchedCount++ }
            $reloggedInWave++
            Log "  [RELOGGED W$waveNo] $($vm.Disp) | oldPB=$stFmt | MCR=$mcr$(if($mcrL -gt 0){' (MCR relaunched)'})"
            if ($reloggedInWave -ge $BatchSize -and $idx -lt $orderedVms.Count) {
                Log "  --- Jeda gelombang W$waveNo ($BatchDelaySec dtk) agar PB login ulang mulus ---"
                Start-Sleep -Seconds $BatchDelaySec
                $reloggedInWave = 0
                $waveNo++
            }
        }
        default {
            $summary.relogFailedCount++
            Log "  [ERR] $($vm.Disp) | raw=$line"
        }
    }
}

try { Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue } catch {}
Log "DONE: Relogged=$($summary.reloggedCount)/$($summary.needRelogCount) AlreadyBC=$($summary.alreadyBcCount) NoPB=$($summary.noPbRunningCount) Unreach=$($summary.guestUnreachableCount) Failed=$($summary.relogFailedCount)"
Emit-Summary
