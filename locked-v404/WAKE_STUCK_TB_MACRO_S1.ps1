<#
.SYNOPSIS
    WAKE_STUCK_TB_MACRO_S1.ps1 v1.0 — Surgical Session-1 (Console) Recovery for Stuck/Session-0 VM TB!
    - 0% VM restart, 0% ID change, 0% touch to healthy VMs or JOB VMs!
    - Inspects ONLY TB VMs (nama TB atau kelipatan 9) pada PC ini.
    - Jika VM TB sehat (PointBlank/ZLauncher jalan & Macro di Console Session 1) -> SKIP (tidak disentuh sama sekali!).
    - Jika VM TB macet (Macro nyangkut di Services Session 0, atau Macro hilang, atau Not Responding, atau macStalled PB=0 & ZL=0 & CPU=0:00:00 saat idpb aktif):
      1) Tangkap CommandLine MacroRecorder saat ini (menjaga path custom mis. Z:\Documents-2\...)
      2) Tutup bersih MacroRecorder Session 0 / hung + WerFault + hapus C:\Ssc\SRP
      3) Luncurkan ulang MacroRecorder di Console (Session 1) via -noWait -interactive -> fallback aman schtasks /IT
      4) Verifikasi WAJIB lewat tasklist /v bahwa MacroRecorder benar-benar hidup di Console (Session 1)!
#>
param(
    [switch]$DryRun
)

$ErrorActionPreference = "SilentlyContinue"
$ProgressPreference = "SilentlyContinue"

$vmrun = @(
    "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe",
    "C:\Program Files\VMware\VMware Workstation\vmrun.exe"
) | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1

$tmpDir = Join-Path $env:TEMP ("wake_tb_" + (Get-Date -Format "HHmmssfff"))
New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null

function Invoke-Vmrun([string]$a, [int]$ms = 12000) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $vmrun; $psi.Arguments = $a
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $p = [System.Diagnostics.Process]::Start($psi)
    $ot = $p.StandardOutput.ReadToEndAsync(); $et = $p.StandardError.ReadToEndAsync()
    $ok = $p.WaitForExit($ms)
    if (-not $ok) { try { $p.Kill() } catch {} }
    $ec = if ($ok) { $p.ExitCode } else { -99 }
    $msg = if ($ok) { ($ot.GetAwaiter().GetResult() + "`n" + $et.GetAwaiter().GetResult()).Trim() } else { "TIMEOUT($ms)" }
    try { $p.Dispose() } catch {}
    return [PSCustomObject]@{ ec = $ec; msg = $msg }
}

$out = [ordered]@{
    host = $env:COMPUTERNAME
    ts   = (Get-Date -Format "yyyy-MM-dd HH:mm:ss")
    dryRun = [bool]$DryRun
    tbChecked = 0
    healthy = @()
    wokenOk = @()
    wokenFail = @()
    details = @()
}

if (-not $vmrun) {
    $out.err = "NO_VMRUN"
    Write-Output ("WAKE_JSON:" + ($out | ConvertTo-Json -Compress -Depth 4))
    exit 0
}

$lr = Invoke-Vmrun "list" 10000
$running = @($lr.msg -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ -match '\.vmx$' -and (Test-Path -LiteralPath $_) })

# Filter ONLY TB VMs (nama mengandung TB atau nomor kelipatan 9: 9, 18, 27, 36)
$tbVms = @()
foreach ($vf in $running) {
    $base = [System.IO.Path]::GetFileNameWithoutExtension($vf)
    $disp = $base
    try {
        $txt = [System.IO.File]::ReadAllText($vf)
        if ($txt -match '(?m)^displayName\s*=\s*"([^"]+)"') { $disp = $Matches[1].Trim() }
    } catch {}
    $vmNum = 0
    if ($disp -match '(?i)\b(?:VM|VMP)\s*(\d+)\b') { $vmNum = [int]$Matches[1] }
    elseif ($base -match '(?i)\b(?:VM|VMP)\s*(\d+)\b') { $vmNum = [int]$Matches[1] }
    elseif ($base -match '(\d+)') { $vmNum = [int]$Matches[1] }
    $isTb = ($disp -match '(?i)(^|[\s\-_|])TB\d*($|[\s\-_|])') -or ($base -match '(?i)(^|[\s\-_|])TB\d*($|[\s\-_|])') -or ($vmNum -gt 0 -and ($vmNum % 9 -eq 0))
    if ($isTb) {
        $tbVms += [PSCustomObject]@{ Vmx = $vf; Base = $base; Disp = $disp }
    }
}

$inspectBat = Join-Path $tmpDir "insp.bat"
[System.IO.File]::WriteAllText($inspectBat, @'
@echo off
echo ===ID=== > C:\Windows\Temp\_wtb_i.txt
if exist "C:\ID\idpw.txt" (
  findstr /i /b "idpb" "C:\ID\idpw.txt" >nul 2>&1
  if not errorlevel 1 (echo IDACTIVE=1 >> C:\Windows\Temp\_wtb_i.txt) else (echo IDACTIVE=0 >> C:\Windows\Temp\_wtb_i.txt)
) else (
  echo IDACTIVE=0 >> C:\Windows\Temp\_wtb_i.txt
)
echo ===TASKS=== >> C:\Windows\Temp\_wtb_i.txt
tasklist /v /fo csv | findstr /i "PointBlank MacroRecorder ZLauncher" >> C:\Windows\Temp\_wtb_i.txt 2>nul
exit /b 0
'@, [System.Text.Encoding]::ASCII)

$captureKillVbs = Join-Path $tmpDir "cap_kill.vbs"
[System.IO.File]::WriteAllText($captureKillVbs, @'
Option Explicit
On Error Resume Next
Dim fso, sh, wmi, procs, p, mcrCmd, tsOut
Set fso = CreateObject("Scripting.FileSystemObject")
Set sh  = CreateObject("WScript.Shell")
mcrCmd = ""
Set wmi = GetObject("winmgmts:\\.\root\cimv2")
If Err.Number = 0 Then
  Set procs = wmi.ExecQuery("SELECT Name, CommandLine FROM Win32_Process WHERE Name='MacroRecorder.exe' OR Name='MacroRecorder64.exe'")
  For Each p In procs
    If Not IsNull(p.CommandLine) Then
      If Len(Trim(CStr(p.CommandLine))) > 0 Then
        mcrCmd = Trim(CStr(p.CommandLine))
        Exit For
      End If
    End If
  Next
End If
Err.Clear
Set tsOut = fso.CreateTextFile("C:\Windows\Temp\_wtb_cmd.txt", True)
tsOut.WriteLine mcrCmd
tsOut.Close
sh.Run "cmd /c taskkill /F /IM MacroRecorder.exe /IM MacroRecorder64.exe /IM WerFault.exe /IM notepad.exe >nul 2>&1", 0, True
sh.Run "cmd /c del /f /q C:\Ssc\SRP >nul 2>&1", 0, True
WScript.Sleep 600
'@, [System.Text.Encoding]::Default)

$launchVbs = Join-Path $tmpDir "launch_s1.vbs"
[System.IO.File]::WriteAllText($launchVbs, @'
Option Explicit
On Error Resume Next
Dim fso, sh, mcrCmd, tsIn, launched, lnk1, lnk2, exeCand, mcrCand, ePath, mPath, foundExe, foundMcr
Set fso = CreateObject("Scripting.FileSystemObject")
Set sh  = CreateObject("WScript.Shell")
mcrCmd = ""
If fso.FileExists("C:\Windows\Temp\_wtb_cmd.txt") Then
  Set tsIn = fso.OpenTextFile("C:\Windows\Temp\_wtb_cmd.txt", 1)
  If Not tsIn.AtEndOfStream Then mcrCmd = Trim(tsIn.ReadLine)
  tsIn.Close
End If
launched = "NONE"
lnk1 = "C:\Users\Administrator\Desktop\_Single X-Code AIO.lnk"
lnk2 = "C:\Users\Administrator\AppData\Roaming\Microsoft\Windows\Start Menu\Programs\Startup\_Single X-Code AIO.lnk"
If Len(mcrCmd) > 0 And InStr(LCase(mcrCmd), "macrorecorder") > 0 And InStr(LCase(mcrCmd), ".mcr") > 0 Then
  Err.Clear
  sh.Run mcrCmd, 1, False
  If Err.Number = 0 Then launched = "CAPTURED:" & mcrCmd
End If
If launched = "NONE" And fso.FileExists(lnk1) Then
  Err.Clear
  sh.Run """" & lnk1 & """", 1, False
  If Err.Number = 0 Then launched = "LNK:" & lnk1
End If
If launched = "NONE" And fso.FileExists(lnk2) Then
  Err.Clear
  sh.Run """" & lnk2 & """", 1, False
  If Err.Number = 0 Then launched = "LNK:" & lnk2
End If
If launched = "NONE" Then
  foundExe = ""
  exeCand = Array("C:\Program Files\MacroRecorder\MacroRecorder.exe","C:\Program Files (x86)\MacroRecorder\MacroRecorder.exe","C:\Program Files (x86)\Jitbit Macro Recorder\MacroRecorder.exe")
  For Each ePath In exeCand
    If fso.FileExists(ePath) Then foundExe = ePath : Exit For
  Next
  foundMcr = ""
  mcrCand = Array("Z:\Documents\_Single X-Code AIO.mcr","Z:\Documents-2\_Single X-Code AIO.mcr","Z:\_Single X-Code AIO.mcr","C:\Ssc\_Single X-Code AIO.mcr","C:\Users\Administrator\Desktop\_Single X-Code AIO.mcr","C:\Users\Administrator\Documents\_Single X-Code AIO.mcr")
  For Each mPath In mcrCand
    If fso.FileExists(mPath) Then foundMcr = mPath : Exit For
  Next
  If Len(foundExe) > 0 And Len(foundMcr) > 0 Then
    sh.Run """" & foundExe & """ """ & foundMcr & """", 1, False
    launched = "EXEMCR:" & foundMcr
  End If
End If
Dim rpt
Set rpt = fso.CreateTextFile("C:\Windows\Temp\_wtb_res.txt", True)
rpt.WriteLine launched
rpt.Close
'@, [System.Text.Encoding]::Default)

$schBat = Join-Path $tmpDir "sch_s1.bat"
[System.IO.File]::WriteAllText($schBat, @'
@echo off
taskkill /F /IM MacroRecorder.exe /IM MacroRecorder64.exe >nul 2>&1
ping -n 2 127.0.0.1 >nul
schtasks /Delete /TN "_WakeTbMacroS1" /F >nul 2>&1
schtasks /Create /TN "_WakeTbMacroS1" /TR "C:\Windows\System32\wscript.exe //nologo C:\Windows\Temp\_wtb_launch.vbs" /SC ONCE /ST 23:59 /RU Administrator /IT /F >nul 2>&1
schtasks /Run /TN "_WakeTbMacroS1" >nul 2>&1
ping -n 5 127.0.0.1 >nul
schtasks /Delete /TN "_WakeTbMacroS1" /F >nul 2>&1
exit /b 0
'@, [System.Text.Encoding]::ASCII)

function Inspect-Vm([string]$vmx, [string]$safe) {
    $loc = Join-Path $tmpDir "i_$safe.txt"
    $r1 = Invoke-Vmrun "-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$vmx`" `"$inspectBat`" `"C:\Windows\Temp\_wtb_insp.bat`"" 10000
    if ($r1.ec -ne 0) { return $null }
    Invoke-Vmrun "-T ws -gu Administrator -gp `"`" runProgramInGuest `"$vmx`" `"C:\Windows\System32\cmd.exe`" /c C:\Windows\Temp\_wtb_insp.bat" 12000 | Out-Null
    $r3 = Invoke-Vmrun "-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$vmx`" `"C:\Windows\Temp\_wtb_i.txt`" `"$loc`"" 10000
    if ($r3.ec -ne 0 -or -not (Test-Path -LiteralPath $loc)) { return $null }
    $txt = [System.IO.File]::ReadAllText($loc)
    $idAct = ($txt -match 'IDACTIVE=1')
    $hasPb = ($txt -match '(?i)"PointBlank\.exe"')
    $hasZl = ($txt -match '(?i)"ZLauncher\.exe"')
    $macConsole = ($txt -match '(?i)"MacroRecorder[^"]*","[^"]*","Console","[1-9]')
    $macSess0   = ($txt -match '(?i)"MacroRecorder[^"]*","[^"]*","Services","0"')
    $macNotResp = ($txt -match '(?i)"MacroRecorder[^"]*".*Not Responding')
    $macAny     = ($txt -match '(?i)"MacroRecorder')
    return [PSCustomObject]@{
        IdActive = $idAct; HasPb = $hasPb; HasZl = $hasZl;
        MacConsole = $macConsole; MacSess0 = $macSess0; MacNotResp = $macNotResp; MacAny = $macAny
    }
}

foreach ($vm in $tbVms) {
    $out.tbChecked++
    $safe = $vm.Base -replace '[^A-Za-z0-9_-]', '_'
    $st = Inspect-Vm $vm.Vmx $safe
    if (-not $st) {
        $out.details += "$($vm.Base)($($vm.Disp)):INSPECT_FAIL"
        continue
    }

    $reason = ""
    if ($st.MacSess0) { $reason = "SESSION_0" }
    elseif ($st.MacNotResp) { $reason = "NOT_RESPONDING" }
    elseif ($st.IdActive -and (-not $st.MacAny)) { $reason = "MISSING_MACRO" }
    elseif ($st.IdActive -and (-not $st.HasPb) -and (-not $st.HasZl) -and $st.MacConsole) { $reason = "STALLED_DESKTOP" }

    if (-not $reason) {
        $out.healthy += "$($vm.Base)($($vm.Disp))"
        continue
    }

    if ($DryRun) {
        $out.details += "$($vm.Base)($($vm.Disp)):WOULD_WAKE($reason)"
        continue
    }

    # Copy helpers & execute surgical Session-1 wake
    Invoke-Vmrun "-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$($vm.Vmx)`" `"$captureKillVbs`" `"C:\Windows\Temp\_wtb_ck.vbs`"" 10000 | Out-Null
    Invoke-Vmrun "-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$($vm.Vmx)`" `"$launchVbs`" `"C:\Windows\Temp\_wtb_launch.vbs`"" 10000 | Out-Null
    Invoke-Vmrun "-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$($vm.Vmx)`" `"$schBat`" `"C:\Windows\Temp\_wtb_sch.bat`"" 10000 | Out-Null

    # 1. Capture cmd & kill stuck Session-0 / hung MacroRecorder
    Invoke-Vmrun "-T ws -gu Administrator -gp `"`" runProgramInGuest `"$($vm.Vmx)`" `"C:\Windows\System32\cscript.exe`" //nologo `"C:\Windows\Temp\_wtb_ck.vbs`"" 15000 | Out-Null

    # 2. Launch in Session 1 (Console): primary -noWait -interactive (NO -activeWindow!)
    Invoke-Vmrun "-T ws -gu Administrator -gp `"`" runProgramInGuest `"$($vm.Vmx)`" -noWait -interactive `"C:\Windows\System32\wscript.exe`" //nologo `"C:\Windows\Temp\_wtb_launch.vbs`"" 12000 | Out-Null
    Start-Sleep -Seconds 5
    $st2 = Inspect-Vm $vm.Vmx ($safe + "_v1")

    # 3. Fallback Session 1 via schtasks /IT if still not in Console
    $method = "interactive"
    if (-not $st2 -or -not $st2.MacConsole) {
        $method = "schtasks_IT"
        Invoke-Vmrun "-T ws -gu Administrator -gp `"`" runProgramInGuest `"$($vm.Vmx)`" `"C:\Windows\System32\cmd.exe`" /c C:\Windows\Temp\_wtb_sch.bat" 20000 | Out-Null
        Start-Sleep -Seconds 3
        $st2 = Inspect-Vm $vm.Vmx ($safe + "_v2")
    }

    if ($st2 -and $st2.MacConsole) {
        $out.wokenOk += "$($vm.Base)($($vm.Disp)):$reason->$method(pb=$($st2.HasPb),zl=$($st2.HasZl))"
    } else {
        $out.wokenFail += "$($vm.Base)($($vm.Disp)):$reason->FAIL(sess0=$($st2.MacSess0),any=$($st2.MacAny))"
    }
}

Remove-Item -LiteralPath $tmpDir -Recurse -Force -EA SilentlyContinue
Write-Output ("WAKE_JSON:" + ($out | ConvertTo-Json -Compress -Depth 4))
exit 0
