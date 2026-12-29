param(
    [int]$FixPipe = 1,
    [int]$ForceSpace = 0
)
$ErrorActionPreference = "Continue"
$vmrun = @(
    "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe",
    "C:\Program Files\VMware\VMware Workstation\vmrun.exe"
) | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1

if (-not $vmrun) { Write-Output "[ERR] vmrun.exe tidak ditemukan."; exit 1 }

function Log($m) { Write-Output ("[{0}] {1}" -f (Get-Date -Format "HH:mm:ss"), $m) }

# 1. Cek & bersihkan queue\batch_cmds\*.batch yang masih pakai delimiter '|'
$batchFixed = 0
foreach ($root in @("C:\VMwareBot", "D:\VMwareBot", "E:\VMwareBot", "C:\PBCommandAgent")) {
    $bd = Join-Path $root "queue\batch_cmds"
    if (Test-Path -LiteralPath $bd) {
        $bfs = @(Get-ChildItem -LiteralPath $bd -Filter "*.batch" -File -EA SilentlyContinue)
        if ($bfs.Count -gt 0) {
            Log "[BATCH_CMDS] Ditemukan $($bfs.Count) file .batch di $bd"
            foreach ($bf in $bfs) {
                $txt = [System.IO.File]::ReadAllText($bf.FullName)
                if ($txt -match '(?ms)\[ManualAccounts\].*\|') {
                    $lines = $txt -split "`r?`n"
                    $inMan = $false; $changed = $false
                    for ($i = 0; $i -lt $lines.Count; $i++) {
                        if ($lines[$i].Trim() -eq "[ManualAccounts]") { $inMan = $true; continue }
                        if ($lines[$i].Trim() -match '^\[.*\]$') { $inMan = $false; continue }
                        if ($inMan -and $lines[$i] -match '^([^|\s]+)\|(.+)$') {
                            $lines[$i] = "$($Matches[1])`t$($Matches[2])"
                            $changed = $true
                        }
                    }
                    if ($changed) {
                        [System.IO.File]::WriteAllText($bf.FullName, ($lines -join "`r`n"), (New-Object System.Text.UTF8Encoding($false)))
                        $batchFixed++
                    }
                }
            }
        }
    }
}
Log "[BATCH_CMDS] Selesai cek (fixed pipe=$batchFixed)."

# 2. Ambil daftar semua VM yang sedang menyala
$listOut = & $vmrun -T ws list 2>&1
$running = @($listOut | Where-Object { $_ -match '(?i)\.vmx$' } | ForEach-Object { ([string]$_).Trim() })
Log "[VM LIST] Total VM menyala: $($running.Count)"
if ($running.Count -eq 0) { exit 0 }

$tmpDir = Join-Path $env:TEMP ("audit_pipe_" + (Get-Date -Format "HHmmss"))
New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null

$vbsCode = @'
Option Explicit
On Error Resume Next
Dim fso, sh, fixPipe, forceSpace, idPath, bakPath, ts, raw, lines, i, ln, outLines(), changed, sepType, pbUp, zlUp, mcrUp, idMask, pColon, rest, pPipe, pTab, pSpc, parts
fixPipe = 1 : forceSpace = 0
If WScript.Arguments.Count >= 1 Then fixPipe = CInt(WScript.Arguments(0))
If WScript.Arguments.Count >= 2 Then forceSpace = CInt(WScript.Arguments(1))

Set fso = CreateObject("Scripting.FileSystemObject")
Set sh = CreateObject("WScript.Shell")

' Cek proses aktif (PB / ZLauncher / MacroRecorder)
Dim wmi, procs, p, nm
pbUp = 0 : zlUp = 0 : mcrUp = 0
Set wmi = GetObject("winmgmts:\\.\root\cimv2")
If Err.Number = 0 Then
  Set procs = wmi.ExecQuery("SELECT Name FROM Win32_Process")
  For Each p In procs
    nm = LCase(CStr(p.Name))
    If nm = "pointblank.exe" Then pbUp = 1
    If InStr(nm, "launcher") > 0 Or nm = "pblauncher.exe" Then zlUp = 1
    If InStr(nm, "macro") > 0 Then mcrUp = 1
  Next
End If
Err.Clear

idPath = "C:\ID\idpw.txt"
bakPath = "C:\ID\idpw.last_backup.txt"
sepType = "MISSING" : idMask = "-" : changed = 0

If fso.FileExists(idPath) Then
  Set ts = fso.OpenTextFile(idPath, 1)
  raw = ts.ReadAll
  ts.Close
  raw = Replace(raw, vbCrLf, vbLf)
  raw = Replace(raw, vbCr, vbLf)
  lines = Split(raw, vbLf)
  ReDim outLines(UBound(lines))
  sepType = "EMPTY"
  For i = 0 To UBound(lines)
    ln = Trim(lines(i))
    outLines(i) = lines(i)
    If Len(ln) > 0 Then
      pColon = InStr(ln, ":")
      If pColon > 0 Then
        Dim pref, body, idPart, pwPart
        pref = Trim(Left(ln, pColon))
        body = Trim(Mid(ln, pColon + 1))
        ' Strip leading tabs/spaces from body
        Do While Len(body) > 0 And (Left(body, 1) = Chr(9) Or Left(body, 1) = " ")
          body = Mid(body, 2)
        Loop
        If InStr(body, "|") > 0 Then
          pPipe = InStr(body, "|")
          idPart = Trim(Left(body, pPipe - 1))
          pwPart = Trim(Mid(body, pPipe + 1))
          If sepType = "EMPTY" Then sepType = "PIPE" : idMask = pref & " " & idPart
          If fixPipe = 1 Then
            outLines(i) = pref & " " & idPart & " " & pwPart
            changed = 1
          End If
        ElseIf InStr(body, Chr(9)) > 0 Then
          pTab = InStr(body, Chr(9))
          idPart = Trim(Left(body, pTab - 1))
          pwPart = Trim(Mid(body, pTab + 1))
          Do While Len(pwPart) > 0 And (Left(pwPart, 1) = Chr(9) Or Left(pwPart, 1) = " ")
            pwPart = Mid(pwPart, 2)
          Loop
          If sepType = "EMPTY" Then
            If InStr(Left(ln, pColon + 2), Chr(9)) > 0 Then sepType = "TAB_BOTH" Else sepType = "SPACE_TAB"
            idMask = pref & " " & idPart
          End If
          If forceSpace = 1 Then
            outLines(i) = pref & " " & idPart & " " & pwPart
            changed = 1
          End If
        ElseIf InStr(body, " ") > 0 Then
          pSpc = InStr(body, " ")
          idPart = Trim(Left(body, pSpc - 1))
          pwPart = Trim(Mid(body, pSpc + 1))
          If sepType = "EMPTY" Then sepType = "SPACE" : idMask = pref & " " & idPart
        Else
          If sepType = "EMPTY" Then sepType = "SINGLE_TOK" : idMask = pref & " " & body
        End If
      End If
    End If
  Next

  If changed = 1 Then
    sh.Run "cmd /c taskkill /F /IM notepad.exe /IM MacroRecorder.exe >nul 2>&1", 0, True
    WScript.Sleep 300
    Dim newContent, j, built
    built = ""
    For j = 0 To UBound(outLines)
      If Len(Trim(outLines(j))) > 0 Then
        built = built & outLines(j) & vbCrLf
      End If
    Next
    Dim tsOut
    Set tsOut = fso.CreateTextFile(idPath, True)
    tsOut.Write built
    tsOut.Close
    Set tsOut = fso.CreateTextFile(bakPath, True)
    tsOut.Write built
    tsOut.Close
    ' Buka ulang C:\Ssc\RUN atau Macro jika ada agar langsung lanjut jalan
    If fso.FileExists("C:\Ssc\_Single X-Code AIO.mcr") Then
      sh.Run """C:\Ssc\_Single X-Code AIO.mcr""", 1, False
    End If
  End If
End If

Dim rpt
Set rpt = fso.CreateTextFile("C:\Windows\Temp\_audit_pipe_res.txt", True)
rpt.WriteLine "SEP=" & sepType & "|FIXED=" & changed & "|ID=" & idMask & "|PB=" & pbUp & "|ZL=" & zlUp & "|MCR=" & mcrUp
rpt.Close
'@
$vbsHost = Join-Path $tmpDir "audit_pipe.vbs"
[System.IO.File]::WriteAllText($vbsHost, $vbsCode, [System.Text.Encoding]::Default)

# Jalankan 6 paralel
$results = New-Object System.Collections.Generic.List[object]
$chunkSize = 6
for ($i = 0; $i -lt $running.Count; $i += $chunkSize) {
    $end = [Math]::Min($i + $chunkSize - 1, $running.Count - 1)
    $chunk = @()
    for ($k = $i; $k -le $end; $k++) { $chunk += $running[$k] }

    # Step A: copy VBS
    $cJobs = @()
    foreach ($vx in $chunk) {
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $vmrun
        $psi.Arguments = "-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$vx`" `"$vbsHost`" `"C:\Windows\Temp\_audit_pipe.vbs`""
        $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
        $p = [System.Diagnostics.Process]::Start($psi)
        $cJobs += [PSCustomObject]@{ Vmx = $vx; Proc = $p; Out = $p.StandardOutput.ReadToEndAsync(); Err = $p.StandardError.ReadToEndAsync() }
    }
    $okCopy = @()
    foreach ($cj in $cJobs) {
        $ex = $cj.Proc.WaitForExit(12000)
        if (-not $ex) { try { $cj.Proc.Kill() } catch {} }
        $ec = if ($ex) { $cj.Proc.ExitCode } else { -99 }
        try { $cj.Proc.Dispose() } catch {}
        if ($ec -eq 0) { $okCopy += $cj.Vmx } else {
            $results.Add([PSCustomObject]@{ Vm = [System.IO.Path]::GetFileNameWithoutExtension($cj.Vmx); Info = "COPY_FAIL($ec)" })
        }
    }

    # Step B: run VBS
    $rJobs = @()
    foreach ($vx in $okCopy) {
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $vmrun
        $psi.Arguments = "-T ws -gu Administrator -gp `"`" runProgramInGuest `"$vx`" `"C:\Windows\System32\cscript.exe`" //nologo `"C:\Windows\Temp\_audit_pipe.vbs`" $FixPipe $ForceSpace"
        $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
        $p = [System.Diagnostics.Process]::Start($psi)
        $rJobs += [PSCustomObject]@{ Vmx = $vx; Proc = $p; Out = $p.StandardOutput.ReadToEndAsync(); Err = $p.StandardError.ReadToEndAsync() }
    }
    $okRun = @()
    foreach ($rj in $rJobs) {
        $ex = $rj.Proc.WaitForExit(15000)
        if (-not $ex) { try { $rj.Proc.Kill() } catch {} }
        $ec = if ($ex) { $rj.Proc.ExitCode } else { -99 }
        try { $rj.Proc.Dispose() } catch {}
        if ($ec -eq 0) { $okRun += $rj.Vmx } else {
            $results.Add([PSCustomObject]@{ Vm = [System.IO.Path]::GetFileNameWithoutExtension($rj.Vmx); Info = "RUN_FAIL($ec)" })
        }
    }

    # Step C: fetch result
    $fJobs = @()
    $idx = 0
    foreach ($vx in $okRun) {
        $idx++
        $dst = Join-Path $tmpDir ("res_" + $i + "_" + $idx + ".txt")
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $vmrun
        $psi.Arguments = "-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$vx`" `"C:\Windows\Temp\_audit_pipe_res.txt`" `"$dst`""
        $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
        $p = [System.Diagnostics.Process]::Start($psi)
        $fJobs += [PSCustomObject]@{ Vmx = $vx; Dst = $dst; Proc = $p; Out = $p.StandardOutput.ReadToEndAsync(); Err = $p.StandardError.ReadToEndAsync() }
    }
    foreach ($fj in $fJobs) {
        $ex = $fj.Proc.WaitForExit(12000)
        if (-not $ex) { try { $fj.Proc.Kill() } catch {} }
        $ec = if ($ex) { $fj.Proc.ExitCode } else { -99 }
        try { $fj.Proc.Dispose() } catch {}
        $vmNm = [System.IO.Path]::GetFileNameWithoutExtension($fj.Vmx)
        # Baca displayName dari .vmx
        try {
            $vmxTxt = [System.IO.File]::ReadAllText($fj.Vmx)
            if ($vmxTxt -match '(?m)^displayName\s*=\s*"([^"]+)"') { $vmNm = $Matches[1] }
        } catch {}
        if ($ec -eq 0 -and (Test-Path -LiteralPath $fj.Dst)) {
            $line = ([System.IO.File]::ReadAllText($fj.Dst)).Trim()
            $results.Add([PSCustomObject]@{ Vm = $vmNm; Info = $line })
        } else {
            $results.Add([PSCustomObject]@{ Vm = $vmNm; Info = "FETCH_FAIL($ec)" })
        }
    }
}

$pipeFound = 0; $fixedCount = 0; $pbCount = 0; $tabCount = 0; $spaceCount = 0
foreach ($r in $results) {
    Write-Output ("  {0,-28} => {1}" -f $r.Vm, $r.Info)
    if ($r.Info -match 'SEP=PIPE') { $pipeFound++ }
    if ($r.Info -match 'SEP=TAB|SEP=SPACE_TAB') { $tabCount++ }
    if ($r.Info -match 'SEP=SPACE\|') { $spaceCount++ }
    if ($r.Info -match 'FIXED=1') { $fixedCount++ }
    if ($r.Info -match 'PB=1') { $pbCount++ }
}
Log "SUMMARY: Total=$($results.Count) | PIPE=$pipeFound | TAB=$tabCount | SPACE=$spaceCount | FIXED=$fixedCount | PB_RUNNING=$pbCount"
try { Remove-Item -LiteralPath $tmpDir -Recurse -Force -EA SilentlyContinue } catch {}
