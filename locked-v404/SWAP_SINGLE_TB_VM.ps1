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

Log "=== SWAP SINGLE TB VM (0 VM RESTART | 100% GUI SAFE) ==="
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

# Prioritaskan urutan pencarian:
# 1) Exact match DisplayName / BaseName dengan TargetVmName atau mengandung OldId
# 2) VM TB lainnya (TB di nama atau kelipatan 9)
# 3) VM lainnya (fallback terakhir, tetap wajib cocok isi C:\ID\idpw.txt = OldId!)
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

$tmpDir = Join-Path $env:TEMP ("swap_tb_" + (Get-Date -Format "yyyyMMdd_HHmmss"))
New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null

# Helper baca C:\ID\idpw.txt dari guest secara read-only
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
        # Jika sudah ketemu di VM yang memang cocok hint/TB, langsung berhenti scan agar super cepat (~2 dtk)!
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

# Siapkan VBS surgical swap di dalam guest:
# 1) Catat command line MacroRecorder aktif sebelum dihentikan
# 2) Tutup PointBlank / Launcher / MacroRecorder / Notepad (ONLY di 1 VM ini!)
# 3) Tulis C:\ID\idpw.txt + backup dalam format baku: idpb: <NewId> <NewPw>
# 4) Jalankan kembali MacroRecorder agar langsung auto-login dengan TB baru!
$vbsCode = @'
Option Explicit
On Error Resume Next
Dim fso, sh, newId, newPw, idPath, bakPath, wmi, procs, p, nm, mcrCmd, tsOut, content, launched, cands, c
If WScript.Arguments.Count < 2 Then WScript.Quit 1
newId = Trim(WScript.Arguments(0))
newPw = Trim(WScript.Arguments(1))

Set fso = CreateObject("Scripting.FileSystemObject")
Set sh  = CreateObject("WScript.Shell")

' 1. Tangkap command line MacroRecorder yang sedang aktif sebelum ditutup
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

' 2. Tutup PB, Launcher, MacroRecorder & Notepad di VM ini saja agar ID bentrok langsung logout bersih
sh.Run "cmd /c taskkill /F /IM PointBlank.exe /IM PBLauncher.exe /IM ZLauncher.exe /IM MacroRecorder.exe /IM MacroRecorder64.exe /IM notepad.exe >nul 2>&1", 0, True
WScript.Sleep 600

' 3. Tulis C:\ID\idpw.txt format baku: idpb: <NewId> <NewPw>
If Not fso.FolderExists("C:\ID") Then fso.CreateFolder("C:\ID")
idPath  = "C:\ID\idpw.txt"
bakPath = "C:\ID\idpw.last_backup.txt"
content = "idpb: " & newId & " " & newPw & vbCrLf

Set tsOut = fso.CreateTextFile(idPath, True)
tsOut.Write content
tsOut.Close
Set tsOut = fso.CreateTextFile(bakPath, True)
tsOut.Write content
tsOut.Close

' 4. Jalankan ulang MacroRecorder agar langsung auto-login PB dengan TB pengganti
launched = "NONE"
If Len(mcrCmd) > 0 Then
  sh.Run mcrCmd, 1, False
  launched = "CAPTURED:" & mcrCmd
Else
  cands = Array( _
    "Z:\_Single X-Code AIO.mcr", _
    "Z:\Documents\_Single X-Code AIO.mcr", _
    "C:\Ssc\_Single X-Code AIO.mcr", _
    "C:\Users\Administrator\Documents\_Single X-Code AIO.mcr" _
  )
  For Each c In cands
    If fso.FileExists(c) Then
      sh.Run """" & c & """", 1, False
      launched = "FILE:" & c
      Exit For
    End If
  Next
End If

Dim rpt
Set rpt = fso.CreateTextFile("C:\Windows\Temp\_swap_tb_res.txt", True)
rpt.WriteLine "OK|NEW=" & newId & "|MCR=" & launched
rpt.Close
'@

$vbsHost = Join-Path $tmpDir "swap_tb.vbs"
[System.IO.File]::WriteAllText($vbsHost, $vbsCode, [System.Text.Encoding]::Default)

$swappedNames = New-Object 'System.Collections.Generic.List[string]'
foreach ($vm in $matchedVms) {
    Log "[SWAP] Menyalin script swap ke VM '$($vm.DisplayName)'..."
    $rCopy = Invoke-VmrunProc "-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$($vm.VmxPath)`" `"$vbsHost`" `"C:\Windows\Temp\_swap_tb.vbs`"" 15000
    if ($rCopy.ExitCode -ne 0) {
        Log "SWAP_FAIL|REASON=COPY_VBS_FAILED|VM=$($vm.DisplayName)|EC=$($rCopy.ExitCode)"
        try { Remove-Item -LiteralPath $tmpDir -Recurse -Force -EA SilentlyContinue } catch {}
        exit 3
    }

    Log "[SWAP] Menjalankan swap C:\ID\idpw.txt + relogin PB di VM '$($vm.DisplayName)' (0 VM restart)..."
    $rRun = Invoke-VmrunProc "-T ws -gu Administrator -gp `"`" runProgramInGuest `"$($vm.VmxPath)`" -activeWindow -interactive `"C:\Windows\System32\wscript.exe`" //nologo `"C:\Windows\Temp\_swap_tb.vbs`" `"$NewIdClean`" `"$NewPwClean`"" 25000
    if ($rRun.ExitCode -ne 0) {
        # Fallback tanpa -activeWindow jika guest tidak punya window aktif
        $rRun = Invoke-VmrunProc "-T ws -gu Administrator -gp `"`" runProgramInGuest `"$($vm.VmxPath)`" `"C:\Windows\System32\cscript.exe`" //nologo `"C:\Windows\Temp\_swap_tb.vbs`" `"$NewIdClean`" `"$NewPwClean`"" 25000
    }
    if ($rRun.ExitCode -ne 0) {
        Log "SWAP_FAIL|REASON=RUN_VBS_FAILED|VM=$($vm.DisplayName)|EC=$($rRun.ExitCode)"
        try { Remove-Item -LiteralPath $tmpDir -Recurse -Force -EA SilentlyContinue } catch {}
        exit 4
    }

    $resDst = Join-Path $tmpDir "swap_res.txt"
    $rFetch = Invoke-VmrunProc "-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$($vm.VmxPath)`" `"C:\Windows\Temp\_swap_tb_res.txt`" `"$resDst`"" 12000
    $resLine = if ($rFetch.ExitCode -eq 0 -and (Test-Path -LiteralPath $resDst)) { ([System.IO.File]::ReadAllText($resDst)).Trim() } else { "OK|NO_RPT" }
    Log "[DONE] VM '$($vm.DisplayName)': $resLine"
    $swappedNames.Add($vm.DisplayName)
}

try { Remove-Item -LiteralPath $tmpDir -Recurse -Force -EA SilentlyContinue } catch {}
Log ("SWAP_OK|VM={0}|OLD={1}|NEW={2}|COUNT={3}" -f ($swappedNames -join ","), $OldIdClean, $NewIdClean, $swappedNames.Count)
exit 0
