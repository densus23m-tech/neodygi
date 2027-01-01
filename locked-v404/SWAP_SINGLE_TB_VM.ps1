param(
    [Parameter(Mandatory = $true)]
    [string]$OldId,
    [Parameter(Mandatory = $true)]
    [string]$NewId,
    [Parameter(Mandatory = $true)]
    [string]$NewPw,
    [string]$TargetVmName = ""
)

$ErrorActionPreference = "Continue"
$vmrun = @(
    "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe",
    "C:\Program Files\VMware\VMware Workstation\vmrun.exe",
    "C:\Program Files (x86)\VMware\VMware VIX\vmrun.exe",
    "C:\Program Files\VMware\VMware VIX\vmrun.exe"
) | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1

function Log($m) { Write-Output ("[{0}] {1}" -f (Get-Date -Format "HH:mm:ss"), $m) }

if (-not $vmrun) {
    Log "SWAP_FAIL|REASON=VMRUN_NOT_FOUND"
    exit 1
}

$OldIdClean = $OldId.Trim()
$NewIdClean = $NewId.Trim()
$NewPwClean = $NewPw.Trim()
$HintClean  = $TargetVmName.Trim()

if (-not $OldIdClean -or -not $NewIdClean -or -not $NewPwClean) {
    Log "SWAP_FAIL|REASON=INVALID_PARAMS"
    exit 1
}

Log "=== SWAP SINGLE TB VM v2.0 (0 VM RESTART | ANTI-SESSION-0 | CONSOLE VERIFIED) ==="
Log "OldId=$OldIdClean -> NewId=$NewIdClean | HintVm='$HintClean'"

$listOut = & $vmrun -T ws list 2>&1
$running = @($listOut | Where-Object { $_ -match '(?i)\.vmx$' } | ForEach-Object { ([string]$_).Trim() })
Log "VM menyala terdeteksi: $($running.Count)"
if ($running.Count -eq 0) {
    Log "SWAP_FAIL|REASON=NO_RUNNING_VMS"
    exit 1
}

function Get-VmxMeta([string]$vmxPath) {
    $base = [System.IO.Path]::GetFileNameWithoutExtension($vmxPath)
    $disp = $base
    try {
        $txt = [System.IO.File]::ReadAllText($vmxPath)
        if ($txt -match '(?m)^displayName\s*=\s*"([^"]+)"') { $disp = $Matches[1].Trim() }
    } catch {}
    $vmNum = 0
    if ($base -match '(\d+)') { $vmNum = [int]$Matches[1] }
    elseif ($disp -match '(\d+)') { $vmNum = [int]$Matches[1] }
    $isTbName = ($disp -match '(?i)(^|[\s\-_|])TB\d*($|[\s\-_|])') -or ($base -match '(?i)(^|[\s\-_|])TB\d*($|[\s\-_|])') -or ($vmNum -gt 0 -and ($vmNum % 9 -eq 0))
    return [PSCustomObject]@{
        VmxPath     = $vmxPath
        BaseName    = $base
        DisplayName = $disp
        VmNum       = $vmNum
        IsTbName    = $isTbName
    }
}

function Invoke-VmrunProc([string]$argStr, [int]$timeoutMs = 15000) {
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

$metas = @($running | ForEach-Object { Get-VmxMeta $_ })

$ordered = New-Object 'System.Collections.Generic.List[object]'
$seen = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)

foreach ($m in $metas) {
    $hitHint = ($HintClean -and ($m.DisplayName -ieq $HintClean -or $m.BaseName -ieq $HintClean -or $m.DisplayName.IndexOf($HintClean, [System.StringComparison]::OrdinalIgnoreCase) -ge 0))
    $hitOld  = ($m.DisplayName.IndexOf($OldIdClean, [System.StringComparison]::OrdinalIgnoreCase) -ge 0)
    if (($hitHint -or $hitOld) -and $seen.Add($m.VmxPath)) { $ordered.Add($m) }
}
foreach ($m in $metas) {
    if ($m.IsTbName -and $seen.Add($m.VmxPath)) { $ordered.Add($m) }
}
foreach ($m in $metas) {
    if ($seen.Add($m.VmxPath)) { $ordered.Add($m) }
}

$tmpDir = Join-Path $env:TEMP ("swap_tb_" + (Get-Date -Format "yyyyMMdd_HHmmssfff"))
New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null

function Read-GuestIdpw([string]$vmxPath, [int]$idx) {
    $dst = Join-Path $tmpDir ("peek_" + $idx + ".txt")
    $r = Invoke-VmrunProc "-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$vmxPath`" `"C:\ID\idpw.txt`" `"$dst`"" 12000
    if ($r.ExitCode -eq 0 -and (Test-Path -LiteralPath $dst)) {
        try { return [System.IO.File]::ReadAllText($dst) } catch {}
    }
    return ""
}

$oldEsc = [Regex]::Escape($OldIdClean)
$oldRx  = "(?i)(?:^|[\s:|;,])" + $oldEsc + "(?:$|[\s:|;,])"

$matchedVms = New-Object 'System.Collections.Generic.List[object]'
$peekIdx = 0
foreach ($m in $ordered) {
    $peekIdx++
    $rawIdpw = Read-GuestIdpw $m.VmxPath $peekIdx
    if (-not $rawIdpw) { continue }
    if ($rawIdpw -match $oldRx) {
        Log "[MATCH] Ditemukan OldId '$OldIdClean' di VM '$($m.DisplayName)' ($($m.BaseName))"
        $matchedVms.Add($m)
        if ($m.IsTbName -or ($HintClean -and $m.DisplayName -ieq $HintClean)) {
            break
        }
    }
}

if ($matchedVms.Count -eq 0) {
    Log "SWAP_FAIL|REASON=OLD_ID_NOT_FOUND_IN_RUNNING_VMS|SCANNED=$($ordered.Count)"
    try { Remove-Item -LiteralPath $tmpDir -Recurse -Force -EA SilentlyContinue } catch {}
    exit 2
}

# =========================================================================
# PHASE A (Non-GUI Prep): tangkap CommandLine Macro, bersihkan proses lama,
# tulis C:\ID\idpw.txt baru (aman dijalankan di sesi mana pun)
# =========================================================================
$prepVbsCode = @'
Option Explicit
On Error Resume Next
Dim fso, sh, newId, newPw, wmi, procs, p, mcrCmd, tsOut, content
If WScript.Arguments.Count < 2 Then WScript.Quit 1
newId = Trim(WScript.Arguments(0))
newPw = Trim(WScript.Arguments(1))

Set fso = CreateObject("Scripting.FileSystemObject")
Set sh  = CreateObject("WScript.Shell")

' 1. Tangkap CommandLine MacroRecorder sebelum ditutup (jaga path custom spt Z:\Documents-2\...)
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

Set tsOut = fso.CreateTextFile("C:\Windows\Temp\_swap_mcr_cmd.txt", True)
tsOut.WriteLine mcrCmd
tsOut.Close

' 2. Tutup bersih seluruh proses game, launcher, CB, macro, werfault & wscript/notepad
sh.Run "cmd /c taskkill /F /IM PointBlank.exe /IM PBLauncher.exe /IM ZLauncher.exe /IM CB.exe /IM MacroRecorder.exe /IM MacroRecorder64.exe /IM notepad.exe /IM WerFault.exe >nul 2>&1", 0, True
sh.Run "cmd /c del /f /q C:\Ssc\SRP >nul 2>&1", 0, True
WScript.Sleep 800

' 3. Tulis C:\ID\idpw.txt + backup format baku: idpb: <NewId> <NewPw>
If Not fso.FolderExists("C:\ID") Then fso.CreateFolder("C:\ID")
content = "idpb: " & newId & " " & newPw & vbCrLf
Set tsOut = fso.CreateTextFile("C:\ID\idpw.txt", True)
tsOut.Write content
tsOut.Close
Set tsOut = fso.CreateTextFile("C:\ID\idpw.last_backup.txt", True)
tsOut.Write content
tsOut.Close
'@

# =========================================================================
# PHASE B (Session 1 GUI Launch ONLY): luncurkan MacroRecorder di Console!
# =========================================================================
$launchVbsCode = @'
Option Explicit
On Error Resume Next
Dim fso, sh, mcrCmd, tsIn, launched, exeCand, mcrCand, ePath, mPath, lnk1, lnk2, foundExe, foundMcr
Set fso = CreateObject("Scripting.FileSystemObject")
Set sh  = CreateObject("WScript.Shell")

mcrCmd = ""
If fso.FileExists("C:\Windows\Temp\_swap_mcr_cmd.txt") Then
  Set tsIn = fso.OpenTextFile("C:\Windows\Temp\_swap_mcr_cmd.txt", 1)
  If Not tsIn.AtEndOfStream Then mcrCmd = Trim(tsIn.ReadLine)
  tsIn.Close
End If

launched = "NONE"
' Prioritas 1: Shortcut Desktop / Startup asli milik VM (sudah bawa parameter & path .mcr paling benar)
lnk1 = "C:\Users\Administrator\Desktop\_Single X-Code AIO.lnk"
lnk2 = "C:\Users\Administrator\AppData\Roaming\Microsoft\Windows\Start Menu\Programs\Startup\_Single X-Code AIO.lnk"

' Prioritas 0 jika mcrCmd punya path .mcr spesifik (mis. Z:\Documents-2\...)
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
  exeCand = Array( _
    "C:\Program Files\MacroRecorder\MacroRecorder.exe", _
    "C:\Program Files (x86)\MacroRecorder\MacroRecorder.exe", _
    "C:\Program Files (x86)\Jitbit Macro Recorder\MacroRecorder.exe", _
    "C:\Program Files\Jitbit Macro Recorder\MacroRecorder.exe" _
  )
  For Each ePath In exeCand
    If fso.FileExists(ePath) Then foundExe = ePath : Exit For
  Next

  foundMcr = ""
  mcrCand = Array( _
    "Z:\Documents\_Single X-Code AIO.mcr", _
    "Z:\Documents-2\_Single X-Code AIO.mcr", _
    "Z:\_Single X-Code AIO.mcr", _
    "C:\Ssc\_Single X-Code AIO.mcr", _
    "C:\Users\Administrator\Desktop\_Single X-Code AIO.mcr", _
    "C:\Users\Administrator\Documents\_Single X-Code AIO.mcr" _
  )
  For Each mPath In mcrCand
    If fso.FileExists(mPath) Then foundMcr = mPath : Exit For
  Next

  If Len(foundExe) > 0 And Len(foundMcr) > 0 Then
    Err.Clear
    sh.Run """" & foundExe & """ """ & foundMcr & """", 1, False
    If Err.Number = 0 Then launched = "EXEMCR:" & foundExe & " " & foundMcr
  ElseIf Len(foundMcr) > 0 Then
    Err.Clear
    sh.Run """" & foundMcr & """", 1, False
    If Err.Number = 0 Then launched = "FILE:" & foundMcr
  End If
End If

Dim rpt
Set rpt = fso.CreateTextFile("C:\Windows\Temp\_swap_tb_res.txt", True)
rpt.WriteLine "LAUNCH=" & launched
rpt.Close
'@

# Helper: cek apakah MacroRecorder.exe benar-benar berjalan di Session 1 (Console), BUKAN Services (Session 0)!
$chkBatCode = @'
@echo off
tasklist /v /fo csv | findstr /i "MacroRecorder" > C:\Windows\Temp\_swap_chk.txt 2>nul
if not exist C:\Windows\Temp\_swap_chk.txt echo NONE > C:\Windows\Temp\_swap_chk.txt
exit /b 0
'@

# Helper fallback Session 1 AMAN: Scheduled Task /IT (Interactive Console Session 1, BUKAN Session 0!)
$schBatCode = @'
@echo off
taskkill /F /IM MacroRecorder.exe /IM MacroRecorder64.exe >nul 2>&1
ping -n 2 127.0.0.1 >nul
schtasks /Delete /TN "_SwapTbMacroS1" /F >nul 2>&1
schtasks /Create /TN "_SwapTbMacroS1" /TR "C:\Windows\System32\wscript.exe //nologo C:\Windows\Temp\_swap_tb_launch.vbs" /SC ONCE /ST 23:59 /RU Administrator /IT /F >nul 2>&1
schtasks /Run /TN "_SwapTbMacroS1" >nul 2>&1
ping -n 5 127.0.0.1 >nul
schtasks /Delete /TN "_SwapTbMacroS1" /F >nul 2>&1
exit /b 0
'@

$prepHost   = Join-Path $tmpDir "swap_prep.vbs"
$launchHost = Join-Path $tmpDir "swap_launch.vbs"
$chkHost    = Join-Path $tmpDir "swap_chk.bat"
$schHost    = Join-Path $tmpDir "swap_sch.bat"

[System.IO.File]::WriteAllText($prepHost,   $prepVbsCode,   [System.Text.Encoding]::Default)
[System.IO.File]::WriteAllText($launchHost, $launchVbsCode, [System.Text.Encoding]::Default)
[System.IO.File]::WriteAllText($chkHost,    $chkBatCode,    [System.Text.Encoding]::ASCII)
[System.IO.File]::WriteAllText($schHost,    $schBatCode,    [System.Text.Encoding]::ASCII)

function Check-MacroConsoleSession([string]$vmxPath, [string]$tag) {
    $chkLoc = Join-Path $tmpDir ("chk_" + $tag + ".txt")
    Invoke-VmrunProc "-T ws -gu Administrator -gp `"`" runProgramInGuest `"$vmxPath`" `"C:\Windows\System32\cmd.exe`" /c C:\Windows\Temp\_swap_chk.bat" 10000 | Out-Null
    $rc = Invoke-VmrunProc "-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$vmxPath`" `"C:\Windows\Temp\_swap_chk.txt`" `"$chkLoc`"" 10000
    $raw = if ($rc.ExitCode -eq 0 -and (Test-Path -LiteralPath $chkLoc)) { ([System.IO.File]::ReadAllText($chkLoc)).Trim() } else { "" }
    $inConsole = ($raw -match '(?i)MacroRecorder.*","Console","[1-9]')
    $inSess0   = ($raw -match '(?i)MacroRecorder.*","Services","0"')
    return [PSCustomObject]@{ InConsole = $inConsole; InSess0 = $inSess0; Raw = ($raw -replace '\r?\n', ' | ') }
}

$swappedNames = New-Object 'System.Collections.Generic.List[string]'
foreach ($vm in $matchedVms) {
    Log "[SWAP] Menyalin helper swap v2.0 ke VM '$($vm.DisplayName)'..."
    $rC1 = Invoke-VmrunProc "-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$($vm.VmxPath)`" `"$prepHost`" `"C:\Windows\Temp\_swap_tb_prep.vbs`"" 12000
    $rC2 = Invoke-VmrunProc "-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$($vm.VmxPath)`" `"$launchHost`" `"C:\Windows\Temp\_swap_tb_launch.vbs`"" 12000
    $rC3 = Invoke-VmrunProc "-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$($vm.VmxPath)`" `"$chkHost`" `"C:\Windows\Temp\_swap_chk.bat`"" 12000
    $rC4 = Invoke-VmrunProc "-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$($vm.VmxPath)`" `"$schHost`" `"C:\Windows\Temp\_swap_sch.bat`"" 12000
    if ($rC1.ExitCode -ne 0 -or $rC2.ExitCode -ne 0) {
        Log "SWAP_FAIL|REASON=COPY_HELPER_FAILED|VM=$($vm.DisplayName)|EC=$($rC1.ExitCode)/$($rC2.ExitCode)"
        try { Remove-Item -LiteralPath $tmpDir -Recurse -Force -EA SilentlyContinue } catch {}
        exit 3
    }

    # Phase A: kill PB/Macro & tulis idpw.txt baru (aman di sesi mana pun)
    Log "[SWAP] Phase A: Menulis idpw.txt baru & membersihkan proses lama di '$($vm.DisplayName)'..."
    $rPrep = Invoke-VmrunProc "-T ws -gu Administrator -gp `"`" runProgramInGuest `"$($vm.VmxPath)`" `"C:\Windows\System32\cscript.exe`" //nologo `"C:\Windows\Temp\_swap_tb_prep.vbs`" `"$NewIdClean`" `"$NewPwClean`"" 20000
    if ($rPrep.ExitCode -ne 0) {
        Log "SWAP_FAIL|REASON=PREP_VBS_FAILED|VM=$($vm.DisplayName)|EC=$($rPrep.ExitCode)"
        try { Remove-Item -LiteralPath $tmpDir -Recurse -Force -EA SilentlyContinue } catch {}
        exit 4
    }

    # Phase B Attempt 1: Launch di Session 1 (Console) dengan -noWait -interactive (TANPA -activeWindow!)
    Log "[SWAP] Phase B: Meluncurkan MacroRecorder di Console (Session 1)..."
    $rL1 = Invoke-VmrunProc "-T ws -gu Administrator -gp `"`" runProgramInGuest `"$($vm.VmxPath)`" -noWait -interactive `"C:\Windows\System32\wscript.exe`" //nologo `"C:\Windows\Temp\_swap_tb_launch.vbs`"" 15000
    Start-Sleep -Seconds 5
    $chk = Check-MacroConsoleSession $vm.VmxPath "a1"

    # Phase B Attempt 2: Fallback AMAN via Interactive Scheduled Task (/IT -> dijamin Session 1 Console, BUKAN Session 0!)
    if (-not $chk.InConsole) {
        Log "[RETRY-1] Macro belum di Console (inSess0=$($chk.InSess0)) -> fallback schtasks /IT (Session 1)..."
        Invoke-VmrunProc "-T ws -gu Administrator -gp `"`" runProgramInGuest `"$($vm.VmxPath)`" `"C:\Windows\System32\cmd.exe`" /c C:\Windows\Temp\_swap_sch.bat" 20000 | Out-Null
        Start-Sleep -Seconds 3
        $chk = Check-MacroConsoleSession $vm.VmxPath "a2"
    }

    # Phase B Attempt 3: Retry terakhir -noWait -interactive setelah jeda 4s (antisipasi vmusr baru siap pasca-boot)
    if (-not $chk.InConsole) {
        Log "[RETRY-2] Retry akhir -noWait -interactive setelah jeda 4 detik..."
        Invoke-VmrunProc "-T ws -gu Administrator -gp `"`" runProgramInGuest `"$($vm.VmxPath)`" `"C:\Windows\System32\cmd.exe`" /c taskkill /F /IM MacroRecorder.exe /IM MacroRecorder64.exe >nul 2>&1" 8000 | Out-Null
        Start-Sleep -Seconds 4
        Invoke-VmrunProc "-T ws -gu Administrator -gp `"`" runProgramInGuest `"$($vm.VmxPath)`" -noWait -interactive `"C:\Windows\System32\wscript.exe`" //nologo `"C:\Windows\Temp\_swap_tb_launch.vbs`"" 15000 | Out-Null
        Start-Sleep -Seconds 5
        $chk = Check-MacroConsoleSession $vm.VmxPath "a3"
    }

    $resDst = Join-Path $tmpDir "swap_res.txt"
    $rFetch = Invoke-VmrunProc "-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$($vm.VmxPath)`" `"C:\Windows\Temp\_swap_tb_res.txt`" `"$resDst`"" 10000
    $resLine = if ($rFetch.ExitCode -eq 0 -and (Test-Path -LiteralPath $resDst)) { ([System.IO.File]::ReadAllText($resDst)).Trim() } else { "NO_RPT" }

    if (-not $chk.InConsole) {
        Log "[ERROR] Verifikasi GAGAL: MacroRecorder TIDAK aktif di Console Session 1! ($($chk.Raw))"
        Log "SWAP_FAIL|REASON=MACRO_NOT_IN_CONSOLE_SESSION1|VM=$($vm.DisplayName)|$resLine"
        try { Remove-Item -LiteralPath $tmpDir -Recurse -Force -EA SilentlyContinue } catch {}
        exit 5
    }

    Log "[DONE] VM '$($vm.DisplayName)': OK|NEW=$NewIdClean|SESSION=CONSOLE_1|$resLine"
    $swappedNames.Add($vm.DisplayName)
}

try { Remove-Item -LiteralPath $tmpDir -Recurse -Force -EA SilentlyContinue } catch {}
Log ("SWAP_OK|VM={0}|OLD={1}|NEW={2}|COUNT={3}" -f ($swappedNames -join ","), $OldIdClean, $NewIdClean, $swappedNames.Count)
exit 0
