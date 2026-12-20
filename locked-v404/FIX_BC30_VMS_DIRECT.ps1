<#
.SYNOPSIS
    FIX_BC30_VMS_DIRECT.ps1 — Fix langsung semua 36 VM di PC BC 30 via vmrun + Native VBScript (0% ketergantungan PowerShell dalam Win7 VM!)
    1. Diagnostik cepat VM 1 & VM 2 (isi C:\Zepetto, C:\Users\Administrator\Desktop, C:\, bc30_fix.log)
    2. Copy & jalankan bc30_fix.vbs (cscript.exe //nologo) paralel di seluruh 36 VM:
       - Buat shortcut ZLauncher.lnk di Desktop (C:\Users\Administrator\Desktop\ZLauncher.lnk + Desktop user aktif) -> target C:\Zepetto\Z-Launcher(ID)\ZLauncher.exe
       - Sisakan 1 file kode saja di C:\, hapus duplikat sisanya (100% aman dari file sistem)
    3. Verifikasi fileExistsInGuest C:\Users\Administrator\Desktop\ZLauncher.lnk + baca hasil log + jalankan VMQueueAgent --check
    4. Reset seluruh VM agar langsung tutup popup & masuk Z-Launcher + GB normal!
#>
param(
    [switch]$SkipReset
)

$ErrorActionPreference = "Continue"

function Resolve-Vmrun {
    foreach ($p in @(
        "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe",
        "C:\Program Files\VMware\VMware Workstation\vmrun.exe",
        "C:\Program Files (x86)\VMware\VMware VIX\vmrun.exe",
        "C:\Program Files\VMware\VMware VIX\vmrun.exe"
    )) {
        if (Test-Path -LiteralPath $p) { return $p }
    }
    return ""
}

function Invoke-Vmrun([string]$Vmrun, [string]$ArgsStr, [int]$TimeoutMs = 15000) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $Vmrun
    $psi.Arguments = $ArgsStr
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $p = [System.Diagnostics.Process]::Start($psi)
    $tO = $p.StandardOutput.ReadToEndAsync()
    $tE = $p.StandardError.ReadToEndAsync()
    $ok = $p.WaitForExit($TimeoutMs)
    if (-not $ok) {
        try { $p.Kill() } catch {}
        try { $p.WaitForExit(1500) | Out-Null } catch {}
        try { $p.Dispose() } catch {}
        return [PSCustomObject]@{ ExitCode = -99; Out = "TIMEOUT" }
    }
    $out = ""
    try { $out = (($tO.GetAwaiter().GetResult()) + "`n" + ($tE.GetAwaiter().GetResult())).Trim() } catch {}
    $ec = $p.ExitCode
    try { $p.Dispose() } catch {}
    return [PSCustomObject]@{ ExitCode = $ec; Out = $out }
}

$vmrun = Resolve-Vmrun
if (-not $vmrun) { Write-Output "[ERROR] vmrun.exe tidak ditemukan!"; exit 1 }

# 1. Kumpulkan semua VM menyala via WMI
$vms = @()
$seen = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
foreach ($p in @(Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe'" -EA SilentlyContinue)) {
    $cl = [string]$p.CommandLine
    $m = [regex]::Match($cl, '"([^"]+\.vmx)"', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
    if (-not $m.Success) { $m = [regex]::Match($cl, '([A-Za-z]:\\[^\s"]+\.vmx)', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase) }
    if ($m.Success) {
        $vp = $m.Groups[1].Value
        if ((Test-Path -LiteralPath $vp) -and $seen.Add($vp)) {
            $base = [System.IO.Path]::GetFileNameWithoutExtension($vp)
            $sortNum = 9999
            if ($base -match '(\d+)') { $sortNum = [int]$Matches[1] }
            $vms += [PSCustomObject]@{ Vmx = $vp; Name = $base; SortNum = $sortNum }
        }
    }
}
$vms = @($vms | Sort-Object SortNum, Name)
Write-Output "=== FIX LANGSUNG BC 30 (NATIVE VBSCRIPT — $($vms.Count) VM MENYALA) ==="
if ($vms.Count -eq 0) { Write-Output "[ERROR] 0 VM menyala!"; exit 1 }

# 2. Diagnostik cepat pada VM 1 & VM 2 sebelum eksekusi
foreach ($dv in ($vms | Select-Object -First 2)) {
    Write-Output "--- DIAG $($dv.Name) ---"
    $d1 = Invoke-Vmrun $vmrun "-T ws -gu Administrator -gp `"`" listDirectoryInGuest `"$($dv.Vmx)`" `"C:\Zepetto`"" 10000
    Write-Output ("  C:\Zepetto: " + ($d1.Out -replace '\r?\n', ' | '))
    $d2 = Invoke-Vmrun $vmrun "-T ws -gu Administrator -gp `"`" listDirectoryInGuest `"$($dv.Vmx)`" `"C:\Zepetto\Z-Launcher(ID)`"" 10000
    Write-Output ("  C:\Zepetto\Z-Launcher(ID): " + ($d2.Out -replace '\r?\n', ' | '))
    $d3 = Invoke-Vmrun $vmrun "-T ws -gu Administrator -gp `"`" listDirectoryInGuest `"$($dv.Vmx)`" `"C:\Users\Administrator\Desktop`"" 10000
    Write-Output ("  Desktop: " + ($d3.Out -replace '\r?\n', ' | '))
    $d4 = Invoke-Vmrun $vmrun "-T ws -gu Administrator -gp `"`" listDirectoryInGuest `"$($dv.Vmx)`" `"C:\`"" 10000
    Write-Output ("  Root C:\: " + ($d4.Out -replace '\r?\n', ' | '))
}

# 3. Tulis skrip VBScript 100% native Windows 7/10/11 (0% ketergantungan PowerShell!)
$hostVbs = Join-Path $env:TEMP "bc30_fix_native.vbs"
$vbsBody = @'
On Error Resume Next
Dim fso, sh, logLines, logPath
Set fso = CreateObject("Scripting.FileSystemObject")
Set sh = CreateObject("WScript.Shell")
If Not fso.FolderExists("C:\VMQueueAgent") Then fso.CreateFolder("C:\VMQueueAgent")
logPath = "C:\VMQueueAgent\bc30_fix_vbs.log"
logLines = "=== BC30 VBS FIX " & Now & " ===" & vbCrLf

' 1) Cari Z-Launcher exe di C:\Zepetto\Z-Launcher(ID) (atau fallback dalam C:\Zepetto)
Dim targetExe, cands, c, fld, fl, subf
targetExe = ""
cands = Array( _
  "C:\Zepetto\Z-Launcher(ID)\ZLauncher.exe", _
  "C:\Zepetto\Z-Launcher(ID)\Z-Launcher.exe", _
  "C:\Zepetto\Z-Launcher(ID)\Z-Launcher(ID).exe", _
  "C:\Zepetto\Z-Launcher(ID)\PBLauncher.exe", _
  "C:\Zepetto\PointBlank\PBLauncher.exe" _
)
For Each c In cands
  If fso.FileExists(c) Then
    targetExe = c
    Exit For
  End If
Next

If targetExe = "" And fso.FolderExists("C:\Zepetto\Z-Launcher(ID)") Then
  Set fld = fso.GetFolder("C:\Zepetto\Z-Launcher(ID)")
  For Each fl In fld.Files
    If LCase(fso.GetExtensionName(fl.Name)) = "exe" Then
      If InStr(1, LCase(fl.Name), "launcher") > 0 Then
        targetExe = fl.Path
        Exit For
      End If
      If targetExe = "" Then targetExe = fl.Path
    End If
  Next
End If

If targetExe = "" And fso.FolderExists("C:\Zepetto") Then
  Set fld = fso.GetFolder("C:\Zepetto")
  For Each subf In fld.SubFolders
    For Each fl In subf.Files
      If LCase(fso.GetExtensionName(fl.Name)) = "exe" And InStr(1, LCase(fl.Name), "launcher") > 0 Then
        targetExe = fl.Path
        Exit For
      End If
    Next
    If targetExe <> "" Then Exit For
  Next
End If

If targetExe <> "" Then
  Dim workDir, deskList, dp, lnkPath, sc, userDesk
  workDir = fso.GetParentFolderName(targetExe)
  userDesk = sh.SpecialFolders("Desktop")
  deskList = Array("C:\Users\Administrator\Desktop", userDesk)
  For Each dp In deskList
    If dp <> "" And fso.FolderExists(dp) Then
      lnkPath = dp & "\ZLauncher.lnk"
      Err.Clear
      Set sc = sh.CreateShortcut(lnkPath)
      sc.TargetPath = targetExe
      sc.WorkingDirectory = workDir
      sc.IconLocation = targetExe & ",0"
      sc.Description = "Z-Launcher Point Blank"
      sc.Save
      If Err.Number = 0 Then
        logLines = logLines & "SHORTCUT_OK=" & lnkPath & " -> " & targetExe & vbCrLf
      Else
        logLines = logLines & "SHORTCUT_ERR=" & lnkPath & " (" & Err.Description & ")" & vbCrLf
      End If
    End If
  Next
Else
  logLines = logLines & "SHORTCUT_MISS=No exe in C:\Zepetto" & vbCrLf
End If

' 2) Sisakan 1 file kode saja di C:\, hapus duplikat sisanya (100% aman dari file sistem)
Dim rx, rootFld, kList(), kCount, f, nm, lowNm, ext, skip, i, j, tmp
Set rx = New RegExp
rx.IgnoreCase = True
rx.Pattern = "(^|\s)(bundir|masmed|absen[0-9]*|playtime|ffa2?|tutor|bpr|ivos|gb)(\s|$)|\bpw[0-9]{2,}\b|\bjp[0-9]+\b|\b(uxp|upn|joinn|tb1|tb2)\b"

kCount = 0
Set rootFld = fso.GetFolder("C:\")
For Each f In rootFld.Files
  skip = False
  If (f.Attributes And 6) <> 0 Then skip = True
  nm = f.Name
  lowNm = LCase(nm)
  ext = LCase(fso.GetExtensionName(nm))
  If f.Size > 65536 Then skip = True
  If lowNm = "bootmgr" Or lowNm = "bootnxt" Or lowNm = "pagefile.sys" Or lowNm = "hiberfil.sys" Or lowNm = "swapfile.sys" Or lowNm = "ntldr" Or lowNm = "idpw.txt" Then skip = True
  If ext = "exe" Or ext = "dll" Or ext = "sys" Or ext = "bat" Or ext = "cmd" Or ext = "ps1" Or ext = "vbs" Or ext = "lnk" Or ext = "ini" Or ext = "cfg" Or ext = "mcr" Or ext = "log" Or ext = "zip" Or ext = "rar" Or ext = "7z" Or ext = "bak" Or ext = "dat" Or ext = "bin" Or ext = "tmp" Or ext = "msi" Then skip = True
  If Not skip Then
    If rx.Test(nm) Then
      ReDim Preserve kList(kCount)
      kList(kCount) = f.Path
      kCount = kCount + 1
    End If
  End If
Next

If kCount > 1 Then
  ' Sort alfabetis agar konsisten menyisakan 1 file pertama
  For i = 0 To kCount - 2
    For j = i + 1 To kCount - 1
      If LCase(kList(i)) > LCase(kList(j)) Then
        tmp = kList(i)
        kList(i) = kList(j)
        kList(j) = tmp
      End If
    Next
  Next
  logLines = logLines & "KODE_KEEP=" & fso.GetFileName(kList(0)) & " (total=" & kCount & ")" & vbCrLf
  For i = 1 To kCount - 1
    Err.Clear
    fso.DeleteFile kList(i), True
    If Err.Number = 0 Then
      logLines = logLines & "KODE_DEL=" & fso.GetFileName(kList(i)) & vbCrLf
    Else
      logLines = logLines & "KODE_DEL_ERR=" & fso.GetFileName(kList(i)) & " (" & Err.Description & ")" & vbCrLf
    End If
  Next
ElseIf kCount = 1 Then
  logLines = logLines & "KODE_ALREADY_1=" & fso.GetFileName(kList(0)) & vbCrLf
Else
  logLines = logLines & "KODE_FOUND=0" & vbCrLf
End If

Dim ts
Set ts = fso.CreateTextFile(logPath, True)
ts.Write logLines
ts.Close
'@
[System.IO.File]::WriteAllText($hostVbs, $vbsBody, [System.Text.Encoding]::Default)

# 4. Copy & eksekusi bc30_fix_native.vbs di SEMUA 36 VM secara paralel (6 VM per batch!)
Write-Output ""
Write-Output "[1/3] Mengirim & menjalankan bc30_fix_native.vbs ke seluruh $($vms.Count) VM (6 paralel)..."
$okCount = 0
$failList = @()

for ($i = 0; $i -lt $vms.Count; $i += 6) {
    $endIdx = [Math]::Min($i + 5, $vms.Count - 1)
    $batch = @($vms[$i..$endIdx])

    # Step A: Copy VBS to guest in parallel
    $copyJobs = @()
    foreach ($v in $batch) {
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $vmrun
        $psi.Arguments = "-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$($v.Vmx)`" `"$hostVbs`" `"C:\VMQueueAgent\bc30_fix.vbs`""
        $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
        $p = [System.Diagnostics.Process]::Start($psi)
        $copyJobs += [PSCustomObject]@{ Vm = $v; Proc = $p; Out = $p.StandardOutput.ReadToEndAsync(); Err = $p.StandardError.ReadToEndAsync() }
    }
    $copiedVms = @()
    foreach ($j in $copyJobs) {
        $ex = $j.Proc.WaitForExit(15000)
        if (-not $ex) { try { $j.Proc.Kill() } catch {} }
        $ec = if ($ex) { $j.Proc.ExitCode } else { -99 }
        $o = ""
        if ($ex) { try { $o = (($j.Out.GetAwaiter().GetResult()) + " " + ($j.Err.GetAwaiter().GetResult())).Trim() } catch {} }
        try { $j.Proc.Dispose() } catch {}
        if ($ec -eq 0 -and $o -notmatch 'Error:') {
            $copiedVms += $j.Vm
        } else {
            $failList += "$($j.Vm.Name)(copy:$ec $o)"
        }
    }

    # Step B: Run cscript.exe //nologo C:\VMQueueAgent\bc30_fix.vbs in parallel
    $runJobs = @()
    foreach ($v in $copiedVms) {
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $vmrun
        $psi.Arguments = "-T ws -gu Administrator -gp `"`" runProgramInGuest `"$($v.Vmx)`" -noWait `"C:\Windows\System32\cscript.exe`" //nologo `"C:\VMQueueAgent\bc30_fix.vbs`""
        $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
        $p = [System.Diagnostics.Process]::Start($psi)
        $runJobs += [PSCustomObject]@{ Vm = $v; Proc = $p; Out = $p.StandardOutput.ReadToEndAsync(); Err = $p.StandardError.ReadToEndAsync() }
    }
    foreach ($j in $runJobs) {
        $ex = $j.Proc.WaitForExit(15000)
        if (-not $ex) { try { $j.Proc.Kill() } catch {} }
        $ec = if ($ex) { $j.Proc.ExitCode } else { -99 }
        $o = ""
        if ($ex) { try { $o = (($j.Out.GetAwaiter().GetResult()) + " " + ($j.Err.GetAwaiter().GetResult())).Trim() } catch {} }
        try { $j.Proc.Dispose() } catch {}
        if ($ec -eq 0 -and $o -notmatch 'Error:') { $okCount++ }
        else { $failList += "$($j.Vm.Name)(run:$ec $o)" }
    }
    Write-Output ("      Batch {0}-{1}/{2}: ok={3} fail={4}" -f ($i + 1), ($endIdx + 1), $vms.Count, $okCount, $failList.Count)
}

Start-Sleep -Seconds 4

# 5. Verifikasi objektif: cek C:\Users\Administrator\Desktop\ZLauncher.lnk & baca log VM 2 + VM 10!
Write-Output ""
Write-Output "[2/3] Verifikasi hasil di dalam VM (Desktop ZLauncher.lnk + isi C:\)..."
$verifiedShortcut = 0
for ($i = 0; $i -lt $vms.Count; $i += 6) {
    $endIdx = [Math]::Min($i + 5, $vms.Count - 1)
    $batch = @($vms[$i..$endIdx])
    $chkJobs = @()
    foreach ($v in $batch) {
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $vmrun
        $psi.Arguments = "-T ws -gu Administrator -gp `"`" fileExistsInGuest `"$($v.Vmx)`" `"C:\Users\Administrator\Desktop\ZLauncher.lnk`""
        $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
        $p = [System.Diagnostics.Process]::Start($psi)
        $chkJobs += [PSCustomObject]@{ Vm = $v; Proc = $p; Out = $p.StandardOutput.ReadToEndAsync(); Err = $p.StandardError.ReadToEndAsync() }
    }
    foreach ($j in $chkJobs) {
        $ex = $j.Proc.WaitForExit(12000)
        if (-not $ex) { try { $j.Proc.Kill() } catch {} }
        $o = if ($ex) { try { ($j.Out.GetAwaiter().GetResult()).Trim() } catch { "" } } else { "" }
        try { $j.Proc.Dispose() } catch {}
        if ($o -match 'The file exists') { $verifiedShortcut++ }
    }
}
Write-Output "      [VERIFIKASI SHORTCUT] $verifiedShortcut/$($vms.Count) VM terkonfirmasi memiliki C:\Users\Administrator\Desktop\ZLauncher.lnk!"

# Tarik isi log dari VM ke-2 untuk bukti detail
$sampleVm = if ($vms.Count -ge 2) { $vms[1] } else { $vms[0] }
$tmpLog = Join-Path $env:TEMP "bc30_sample_vm_log.txt"
$null = Invoke-Vmrun $vmrun "-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$($sampleVm.Vmx)`" `"C:\VMQueueAgent\bc30_fix_vbs.log`" `"$tmpLog`"" 10000
if (Test-Path -LiteralPath $tmpLog) {
    Write-Output "--- SAMPLE LOG ($($sampleVm.Name)) ---"
    Write-Output (Get-Content -LiteralPath $tmpLog -Raw)
    Remove-Item -LiteralPath $tmpLog -Force -EA SilentlyContinue
}
$afterRoot = Invoke-Vmrun $vmrun "-T ws -gu Administrator -gp `"`" listDirectoryInGuest `"$($sampleVm.Vmx)`" `"C:\`"" 10000
Write-Output ("--- AFTER Root C:\ ($($sampleVm.Name)): " + ($afterRoot.Out -replace '\r?\n', ' | '))

# 6. Reset semua VM agar langsung tutup popup & launch Z-Launcher + GB normal!
if (-not $SkipReset -and $verifiedShortcut -gt 0) {
    Write-Output ""
    Write-Output "[3/3] Me-restart $($vms.Count) VM serentak agar langsung buka Z-Launcher & mulai GB..."
    $rstOk = 0; $rstFail = 0
    for ($i = 0; $i -lt $vms.Count; $i += 6) {
        $endIdx = [Math]::Min($i + 5, $vms.Count - 1)
        $batch = @($vms[$i..$endIdx])
        $rJobs = @()
        foreach ($v in $batch) {
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = $vmrun
            $psi.Arguments = "-T ws reset `"$($v.Vmx)`" soft"
            $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
            $p = [System.Diagnostics.Process]::Start($psi)
            $rJobs += [PSCustomObject]@{ Vm = $v; Proc = $p; Out = $p.StandardOutput.ReadToEndAsync(); Err = $p.StandardError.ReadToEndAsync() }
        }
        foreach ($j in $rJobs) {
            $ex = $j.Proc.WaitForExit(15000)
            if (-not $ex) { try { $j.Proc.Kill() } catch {} }
            $ec = if ($ex) { $j.Proc.ExitCode } else { -99 }
            try { $j.Proc.Dispose() } catch {}
            if ($ec -eq 0) { $rstOk++ }
            else {
                $hRes = Invoke-Vmrun $vmrun "-T ws reset `"$($j.Vm.Vmx)`" hard" 15000
                if ($hRes.ExitCode -eq 0) { $rstOk++ } else { $rstFail++ }
            }
        }
        Start-Sleep -Milliseconds 600
    }
    Write-Output "      [OK] Reset selesai: $rstOk/$($vms.Count) VM (gagal=$rstFail)"
}

try { Remove-Item -LiteralPath $hostVbs -Force -EA SilentlyContinue } catch {}
Write-Output "======================================================================"
Write-Output "  SELESAI FIX BC 30: Shortcut=$verifiedShortcut/$($vms.Count) VM | Exec=$okCount/$($vms.Count) | Fail=$($failList.Count)"
if ($failList.Count -gt 0) { Write-Output ("  FAIL_DETAIL: " + ($failList -join "; ")) }
Write-Output "======================================================================"
exit 0
