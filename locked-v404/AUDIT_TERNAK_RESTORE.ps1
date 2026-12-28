<#
.SYNOPSIS
    AUDIT_TERNAK_RESTORE.ps1 — Audit 100% READ-ONLY untuk investigasi kenapa ID tidak terisi di VM saat restore manual.
    Cek: Host config, inventory.vmls folders, queue/batch_cmds, host.log, dan isi C:\ID\idpw.txt + C:\VMQueueAgent + C:\ kode di semua VM nyala (6 paralel).
#>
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

$docsDir = [Environment]::GetFolderPath("MyDocuments")
$botRoot = Join-Path $docsDir "VMwareBot"
$hostDir = Join-Path $botRoot "Host"
$cfgPath = Join-Path $hostDir "config.ini"

Write-Output "======================================================================"
Write-Output "  AUDIT LIVE RESTORE ID — HOST=$env:COMPUTERNAME | TIME=$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')"
Write-Output "======================================================================"

# 1. Host config.ini
Write-Output "[1] HOST CONFIG ($cfgPath):"
if (Test-Path -LiteralPath $cfgPath) {
    foreach ($ln in [System.IO.File]::ReadAllLines($cfgPath, [System.Text.Encoding]::UTF8)) {
        if ($ln -match '^(PcName|Stage|RefillFrom|QueueDir|ScanFolders|ForceBatchSize|DefaultBatchSize|AutoResolve|RemoteConfig)') {
            Write-Output "    $ln"
        }
    }
} else {
    Write-Output "    (config.ini tidak ditemukan)"
}

# 2. Queue files & snapshots
Write-Output "[2] QUEUE & BATCH_CMDS:"
$qDir = Join-Path $botRoot "queue"
if (Test-Path -LiteralPath $qDir) {
    foreach ($sub in @("batch_cmds", "requests", "responses", "snapshots", "done", "errors")) {
        $sd = Join-Path $qDir $sub
        if (Test-Path -LiteralPath $sd) {
            $fls = @(Get-ChildItem -LiteralPath $sd -File -EA SilentlyContinue | Sort-Object LastWriteTime -Descending)
            $sample = ($fls | Select-Object -First 4 | ForEach-Object { "$($_.Name)($($_.Length)B,$($_.LastWriteTime.ToString('HH:mm')))" }) -join ", "
            Write-Output "    queue\$sub : $($fls.Count) files | $sample"
        }
    }
}

# 3. Host log tail (errors/refill/batch)
Write-Output "[3] HOST LOG TERBARU (tail 15):"
$logCands = @(Get-ChildItem -LiteralPath $hostDir -Filter "*.log" -File -EA SilentlyContinue | Sort-Object LastWriteTime -Descending)
$logDirSub = Join-Path $hostDir "logs"
if (Test-Path -LiteralPath $logDirSub) {
    $logCands += @(Get-ChildItem -LiteralPath $logDirSub -Filter "*.log" -File -EA SilentlyContinue | Sort-Object LastWriteTime -Descending)
}
$latestLog = $logCands | Sort-Object LastWriteTime -Descending | Select-Object -First 1
if ($latestLog) {
    Write-Output "    File: $($latestLog.FullName) ($($latestLog.Length) bytes, mtime=$($latestLog.LastWriteTime.ToString('yyyy-MM-dd HH:mm:ss')))"
    foreach ($l in @(Get-Content -LiteralPath $latestLog.FullName -Tail 15 -EA SilentlyContinue)) {
        Write-Output "    | $l"
    }
}

# 4. Running VMs vs inventory.vmls folders
$runMap = @{}
foreach ($p in @(Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe' OR Name='vmware-vmx-debug.exe'" -EA SilentlyContinue)) {
    $cl = [string]$p.CommandLine
    $m = [regex]::Match($cl, '"([^"]+\.vmx)"', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
    if (-not $m.Success) { $m = [regex]::Match($cl, '([A-Za-z]:\\[^\s"]+\.vmx)', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase) }
    if ($m.Success) {
        $vp = try { [System.IO.Path]::GetFullPath($m.Groups[1].Value) } catch { $m.Groups[1].Value }
        $runMap[$vp.ToLowerInvariant()] = $vp
    }
}

Write-Output "[4] VM INVENTORY & RUNNING (Running=$($runMap.Count)):"
$invPaths = @()
if ($env:APPDATA) { $invPaths += (Join-Path $env:APPDATA "VMware\inventory.vmls") }
foreach ($ud in @(Get-ChildItem -LiteralPath "C:\Users" -Directory -EA SilentlyContinue)) {
    $cand = Join-Path $ud.FullName "AppData\Roaming\VMware\inventory.vmls"
    if (Test-Path -LiteralPath $cand) { $invPaths += $cand }
}
$invPaths = @($invPaths | Sort-Object -Unique)
foreach ($invP in $invPaths) {
    if (-not (Test-Path -LiteralPath $invP)) { continue }
    $entries = @{}
    foreach ($ln in [System.IO.File]::ReadAllLines($invP, [System.Text.Encoding]::Default)) {
        if ($ln -match '^(vmlist\d+)\.([A-Za-z0-9_]+)\s*=\s*"(.*)"\s*$') {
            if (-not $entries.ContainsKey($Matches[1])) { $entries[$Matches[1]] = @{} }
            $entries[$Matches[1]][$Matches[2]] = $Matches[3]
        }
    }
    $fMap = @{}
    foreach ($pr in $entries.Values) {
        $cp = if ($pr.ContainsKey("config")) { ([string]$pr["config"]).Trim() } else { "" }
        $tp = if ($pr.ContainsKey("Type")) { ([string]$pr["Type"]).Trim() } else { "" }
        $iid = if ($pr.ContainsKey("ItemID")) { ([string]$pr["ItemID"]).Trim() } else { "" }
        $dn = if ($pr.ContainsKey("DisplayName")) { ([string]$pr["DisplayName"]).Trim() } else { "" }
        $uu = if ($pr.ContainsKey("UUID")) { ([string]$pr["UUID"]).Trim() } else { "" }
        if (($tp -eq "2" -or $cp -match '(?i)^folder' -or $uu -match '(?i)^folder:' -or [string]::IsNullOrEmpty($cp)) -and $iid) {
            $fMap[$iid] = $dn
        }
    }
    $folderCounts = @{}
    $totInv = 0; $existInv = 0
    foreach ($pr in $entries.Values) {
        $cp = if ($pr.ContainsKey("config")) { ([string]$pr["config"]).Trim() } else { "" }
        if (-not $cp -or -not $cp.EndsWith(".vmx", [System.StringComparison]::OrdinalIgnoreCase)) { continue }
        $totInv++
        $fp = try { [System.IO.Path]::GetFullPath($cp) } catch { $cp }
        $ex = Test-Path -LiteralPath $fp
        if ($ex) { $existInv++ }
        $pid0 = if ($pr.ContainsKey("ParentID")) { ([string]$pr["ParentID"]).Trim() } else { "" }
        $fn = if ($pid0 -and $fMap.ContainsKey($pid0)) { $fMap[$pid0] } else { "(ROOT)" }
        if (-not $folderCounts.ContainsKey($fn)) { $folderCounts[$fn] = @{ Total = 0; Exist = 0; Run = 0 } }
        $folderCounts[$fn].Total++
        if ($ex) { $folderCounts[$fn].Exist++ }
        if ($runMap.ContainsKey($fp.ToLowerInvariant())) { $folderCounts[$fn].Run++ }
    }
    Write-Output "    inventory: $invP (total=$totInv, exist=$existInv)"
    foreach ($fk in ($folderCounts.Keys | Sort-Object)) {
        $fc = $folderCounts[$fk]
        Write-Output "      - Folder '$fk': total=$($fc.Total), exist=$($fc.Exist), running=$($fc.Run)"
    }
}

# 5. Inspect LIVE inside every running VM (6 parallel, read-only!)
$vmrun = Resolve-Vmrun
if (-not $vmrun -or $runMap.Count -eq 0) {
    Write-Output "[5] Skip guest inspect (vmrun=$vmrun, running=$($runMap.Count))."
    exit 0
}

$tmpDir = Join-Path ([System.IO.Path]::GetFullPath($env:TEMP)) ("pb_audit_id_" + (Get-Date -Format "HHmmssfff"))
New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null
$vbsHost = Join-Path $tmpDir "audit_vm.vbs"
$vbsSrc = @'
On Error Resume Next
Dim fso, ts, f, fld, outTxt, ln, cnt
Set fso = CreateObject("Scripting.FileSystemObject")
outTxt = ""

' 1. C:\ID files & contents
If fso.FolderExists("C:\ID") Then
  Set fld = fso.GetFolder("C:\ID")
  Dim idFiles
  idFiles = ""
  For Each f In fld.Files
    idFiles = idFiles & f.Name & "(" & f.Size & "B,attr=" & f.Attributes & ",m=" & f.DateLastModified & "); "
  Next
  outTxt = outTxt & "CID_FILES=" & idFiles & vbCrLf
Else
  outTxt = outTxt & "CID_FILES=NO_FOLDER" & vbCrLf
End If

If fso.FileExists("C:\ID\idpw.txt") Then
  Set ts = fso.OpenTextFile("C:\ID\idpw.txt", 1)
  Dim rawId, linesArr, i, showLns
  rawId = ""
  If Not ts.AtEndOfStream Then rawId = ts.ReadAll
  ts.Close
  rawId = Replace(rawId, vbCr, "")
  linesArr = Split(rawId, vbLf)
  showLns = ""
  cnt = 0
  For i = 0 To UBound(linesArr)
    ln = Trim(linesArr(i))
    If ln <> "" Then
      cnt = cnt + 1
      If cnt <= 4 Then
        ' Mask password part for safety, keep prefix + id + col count
        Dim p2, segs
        p2 = Replace(ln, vbTab, " ")
        Do While InStr(p2, "  ") > 0 : p2 = Replace(p2, "  ", " ") : Loop
        segs = Split(p2, " ")
        If UBound(segs) >= 2 Then
          showLns = showLns & segs(0) & " " & segs(1) & " [pwLen=" & Len(segs(2)) & "] | "
        ElseIf UBound(segs) = 1 Then
          showLns = showLns & segs(0) & " [col2Len=" & Len(segs(1)) & "] | "
        Else
          showLns = showLns & segs(0) & " | "
        End If
      End If
    End If
  Next
  outTxt = outTxt & "IDPW_LINES=" & cnt & " => " & showLns & vbCrLf
Else
  outTxt = outTxt & "IDPW_LINES=MISSING" & vbCrLf
End If

' 2. Check alternate idpw locations
Dim altPaths, ap, altHit
altPaths = Array("C:\idpw.txt", "C:\ID\idpb.txt", "C:\ID\id_kelar.txt", "C:\Users\Administrator\Desktop\idpw.txt", "C:\Users\Administrator\Documents\idpw.txt", "C:\Windows\Temp\_restore_idpw.txt")
altHit = ""
For Each ap In altPaths
  If fso.FileExists(ap) Then
    Set f = fso.GetFile(ap)
    altHit = altHit & ap & "(" & f.Size & "B); "
  End If
Next
If altHit <> "" Then outTxt = outTxt & "ALT_IDPW=" & altHit & vbCrLf

' 3. Restore log & VMQueueAgent
If fso.FileExists("C:\VMQueueAgent\restore_ok.log") Then
  Set ts = fso.OpenTextFile("C:\VMQueueAgent\restore_ok.log", 1)
  Dim rlog : rlog = ""
  If Not ts.AtEndOfStream Then rlog = Replace(Replace(ts.ReadAll, vbCr, ""), vbLf, " ; ")
  ts.Close
  outTxt = outTxt & "RESTORE_LOG=" & rlog & vbCrLf
Else
  outTxt = outTxt & "RESTORE_LOG=MISSING" & vbCrLf
End If

If fso.FileExists("C:\VMQueueAgent\config.ini") Then
  Set ts = fso.OpenTextFile("C:\VMQueueAgent\config.ini", 1)
  Dim cfgRaw, clns, ci, cSum
  cfgRaw = ""
  If Not ts.AtEndOfStream Then cfgRaw = Replace(ts.ReadAll, vbCr, "")
  ts.Close
  clns = Split(cfgRaw, vbLf)
  cSum = ""
  For ci = 0 To UBound(clns)
    ln = Trim(clns(ci))
    If Left(LCase(ln), 8) = "idpwpath" Or Left(LCase(ln), 8) = "queuedir" Or Left(LCase(ln), 6) = "vmname" Or Left(LCase(ln), 9) = "batchmode" Then
      cSum = cSum & ln & "; "
    End If
  Next
  outTxt = outTxt & "AGENT_CFG=" & cSum & vbCrLf
End If

If fso.FileExists("C:\VMQueueAgent\agent.log") Then
  Set ts = fso.OpenTextFile("C:\VMQueueAgent\agent.log", 1)
  Dim aRaw, alns, ai, aTail
  aRaw = ""
  If Not ts.AtEndOfStream Then aRaw = Replace(ts.ReadAll, vbCr, "")
  ts.Close
  alns = Split(aRaw, vbLf)
  aTail = ""
  Dim startI : startI = UBound(alns) - 4
  If startI < 0 Then startI = 0
  For ai = startI To UBound(alns)
    If Trim(alns(ai)) <> "" Then aTail = aTail & Trim(alns(ai)) & " || "
  Next
  outTxt = outTxt & "AGENT_LOG_TAIL=" & aTail & vbCrLf
End If

' 4. Active C:\ code files
Dim kodes : kodes = ""
Set fld = fso.GetFolder("C:\")
For Each f In fld.Files
  If (f.Attributes And 6) = 0 And f.Size <= 65536 Then
    Dim ex : ex = LCase(fso.GetExtensionName(f.Name))
    Dim ln2 : ln2 = LCase(f.Name)
    If ex = "" Or InStr(ln2, "bundir") > 0 Or InStr(ln2, "masmed") > 0 Or InStr(ln2, "tutor") > 0 Or InStr(ln2, "absen") > 0 Then
      If ln2 <> "bootmgr" And ln2 <> "bootnxt" And ln2 <> "ntldr" Then
        kodes = kodes & f.Name & "; "
      End If
    End If
  End If
Next
outTxt = outTxt & "C_KODES=" & kodes & vbCrLf

Set ts = fso.CreateTextFile("C:\Windows\Temp\_pb_audit_out.txt", True)
ts.Write outTxt
ts.Close
'@
[System.IO.File]::WriteAllText($vbsHost, $vbsSrc, [System.Text.Encoding]::Default)

$vms = @()
foreach ($vp in $runMap.Values) {
    $base = [System.IO.Path]::GetFileNameWithoutExtension($vp)
    $disp = $base
    try {
        foreach ($ln in [System.IO.File]::ReadAllLines($vp, [System.Text.Encoding]::Default)) {
            if ($ln -match '^\s*displayName\s*=\s*"([^"]+)"') { $disp = $Matches[1]; break }
        }
    } catch {}
    $num = 9999
    if ($disp -match '(?i)\bVM\s*(\d+)') { $num = [int]$Matches[1] }
    elseif ($base -match '(\d+)') { $num = [int]$Matches[1] }
    $vms += [PSCustomObject]@{ Num = $num; Disp = $disp; Base = $base; Vmx = $vp }
}
$vms = @($vms | Sort-Object Num, Disp, Base)

Write-Output "[5] INSPEKSI ISI DALAM VM ($($vms.Count) VM NYALA, 6 paralel):"
$summaryEmpty = 0; $summaryFilled = 0; $summaryFail = 0
try {
    for ($i = 0; $i -lt $vms.Count; $i += 6) {
        $end = [Math]::Min($i + 5, $vms.Count - 1)
        $chunk = @($vms[$i..$end])
        $cJobs = @()
        foreach ($v in $chunk) {
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = $vmrun
            $psi.Arguments = "-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$($v.Vmx)`" `"$vbsHost`" `"C:\Windows\Temp\_pb_audit.vbs`""
            $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
            $cJobs += [PSCustomObject]@{ Vm = $v; Proc = [System.Diagnostics.Process]::Start($psi) }
        }
        $copied = @()
        foreach ($cj in $cJobs) {
            $ex = $cj.Proc.WaitForExit(12000); if (-not $ex) { try { $cj.Proc.Kill() } catch {} }
            $ec = if ($ex) { $cj.Proc.ExitCode } else { -99 }; try { $cj.Proc.Dispose() } catch {}
            if ($ec -eq 0) { $copied += $cj.Vm } else { $summaryFail++; Write-Output "  [FAIL-COPY] $($cj.Vm.Disp) (ec=$ec)" }
        }
        $rJobs = @()
        foreach ($v in $copied) {
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = $vmrun
            $psi.Arguments = "-T ws -gu Administrator -gp `"`" runProgramInGuest `"$($v.Vmx)`" `"C:\Windows\System32\cscript.exe`" //nologo `"C:\Windows\Temp\_pb_audit.vbs`""
            $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
            $rJobs += [PSCustomObject]@{ Vm = $v; Proc = [System.Diagnostics.Process]::Start($psi) }
        }
        $ran = @()
        foreach ($rj in $rJobs) {
            $ex = $rj.Proc.WaitForExit(12000); if (-not $ex) { try { $rj.Proc.Kill() } catch {} }
            $ec = if ($ex) { $rj.Proc.ExitCode } else { -99 }; try { $rj.Proc.Dispose() } catch {}
            if ($ec -eq 0) { $ran += $rj.Vm } else { $summaryFail++; Write-Output "  [FAIL-RUN] $($rj.Vm.Disp) (ec=$ec)" }
        }
        $gJobs = @()
        $idxG = 0
        foreach ($v in $ran) {
            $idxG++
            $outF = Join-Path $tmpDir ("out_" + $i + "_" + $idxG + ".txt")
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = $vmrun
            $psi.Arguments = "-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$($v.Vmx)`" `"C:\Windows\Temp\_pb_audit_out.txt`" `"$outF`""
            $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
            $gJobs += [PSCustomObject]@{ Vm = $v; OutF = $outF; Proc = [System.Diagnostics.Process]::Start($psi) }
        }
        foreach ($gj in $gJobs) {
            $ex = $gj.Proc.WaitForExit(12000); if (-not $ex) { try { $gj.Proc.Kill() } catch {} }
            $ec = if ($ex) { $gj.Proc.ExitCode } else { -99 }; try { $gj.Proc.Dispose() } catch {}
            if ($ec -eq 0 -and (Test-Path -LiteralPath $gj.OutF)) {
                $txt = [System.IO.File]::ReadAllText($gj.OutF, [System.Text.Encoding]::Default)
                $idLine = ""; $rLog = ""; $kodes = ""; $aLog = ""; $cidF = ""; $alt = ""; $aCfg = ""
                foreach ($l in ($txt -split "\r?\n")) {
                    if ($l.StartsWith("IDPW_LINES=")) { $idLine = $l.Substring(11) }
                    elseif ($l.StartsWith("RESTORE_LOG=")) { $rLog = $l.Substring(12) }
                    elseif ($l.StartsWith("C_KODES=")) { $kodes = $l.Substring(8) }
                    elseif ($l.StartsWith("AGENT_LOG_TAIL=")) { $aLog = $l.Substring(15) }
                    elseif ($l.StartsWith("CID_FILES=")) { $cidF = $l.Substring(10) }
                    elseif ($l.StartsWith("ALT_IDPW=")) { $alt = $l.Substring(9) }
                    elseif ($l.StartsWith("AGENT_CFG=")) { $aCfg = $l.Substring(10) }
                }
                if ($idLine -match '^0\b|^MISSING') { $summaryEmpty++ } else { $summaryFilled++ }
                Write-Output "  [$($gj.Vm.Disp) | $($gj.Vm.Base)] IDPW=$idLine | KODE=$kodes"
                if ($i -eq 0 -or $idLine -match '^0\b|^MISSING' -or $rLog -eq 'MISSING') {
                    Write-Output "      CID_FILES=$cidF | RESTORE_LOG=$rLog"
                    if ($alt) { Write-Output "      ALT_IDPW=$alt" }
                    if ($aCfg) { Write-Output "      AGENT_CFG=$aCfg" }
                    if ($aLog) { Write-Output "      AGENT_LOG=$aLog" }
                }
            } else {
                $summaryFail++
                Write-Output "  [FAIL-GET] $($gj.Vm.Disp) (ec=$ec)"
            }
        }
    }
} finally {
    try { if (Test-Path -LiteralPath $tmpDir) { Remove-Item -LiteralPath $tmpDir -Recurse -Force -EA SilentlyContinue } } catch {}
}

Write-Output "======================================================================"
Write-Output "  RINGKASAN AUDIT: Terisi=$summaryFilled | Kosong/Missing=$summaryEmpty | FailInspect=$summaryFail / $($vms.Count) VM Nyala"
Write-Output "======================================================================"
