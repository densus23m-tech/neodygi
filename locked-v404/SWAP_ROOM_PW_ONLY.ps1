<#
.SYNOPSIS
    SWAP_ROOM_PW_ONLY.ps1 v1.0 — Anti-Bentrok PW 1 Room (0% Ubah ID, Hanya Kode PW, Restart Hanya VM 1 Room + GUI Paten!)
    - Membaca file kode LIVE C:\ di dalam VM room target (JOB + TB1 + TB2).
    - HANYA mengganti token pw<OLD> -> pw<NEW> pada nama file kode masing-masing VM (100% mempertahankan limit/map/3r/server/channel/clan asli!).
    - 0% menyentuh C:\ID\idpw.txt!
    - Mematikan & menyalakan kembali HANYA VM di room target (room lain tetap berjalan nonstop!) dengan ENFORCE_GUI_LIVE_RULE_PATEN.ps1 (0 black screen!).
#>
param(
    [Parameter(Mandatory = $true)]
    [string]$JobsJsonB64
)

$ErrorActionPreference = "Continue"
try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch {}

function Log($m) { Write-Output ("[{0}] {1}" -f (Get-Date -Format "HH:mm:ss"), $m) }

$vmrun = @(
    "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe",
    "C:\Program Files\VMware\VMware Workstation\vmrun.exe",
    "C:\Program Files (x86)\VMware\VMware VIX\vmrun.exe",
    "C:\Program Files\VMware\VMware VIX\vmrun.exe"
) | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1

if (-not $vmrun) {
    Log "ANTI_BENTROK_FAIL|REASON=VMRUN_NOT_FOUND"
    exit 1
}

try {
    $rawJson = [System.Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($JobsJsonB64))
    $jobs = @($rawJson | ConvertFrom-Json)
} catch {
    Log "ANTI_BENTROK_FAIL|REASON=INVALID_JOBS_JSON"
    exit 1
}

if ($jobs.Count -eq 0) {
    Log "ANTI_BENTROK_FAIL|REASON=EMPTY_JOBS"
    exit 1
}

Log "========================================================================"
Log "  ANTI-BENTROK PW SURGICAL v1.0 (0% Ubah ID | Hanya Kode | 1-Room Restart)"
Log "  Total Room Target: $($jobs.Count)"
Log "========================================================================"

function Invoke-Vmrun([string]$argStr, [int]$timeoutMs = 15000) {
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
    $outS = ""; $errS = ""
    try { $outS = $outT.GetAwaiter().GetResult() } catch {}
    try { $errS = $errT.GetAwaiter().GetResult() } catch {}
    try { $p.Dispose() } catch {}
    return [PSCustomObject]@{ ExitCode = $ec; Out = $outS; Err = $errS }
}

function Is-CandidateCodeName([string]$name) {
    if ([string]::IsNullOrWhiteSpace($name)) { return $false }
    $up = $name.Trim().ToUpperInvariant()
    if ($up.StartsWith("$") -or $up.StartsWith(".") -or $up -in @("WINDOWS","USERS","PROGRAM FILES","PROGRAM FILES (X86)","PROGRAMDATA","ID","SSC","ZEPETTO","PERFLOGS","DOCUMENTS AND SETTINGS","RECOVERY","SYSTEM VOLUME INFORMATION","VMQUEUEAGENT","BOOTMGR","BOOTNXT","PAGEFILE.SYS","HIBERFIL.SYS","SWAPFILE.SYS","NTLDR")) {
        return $false
    }
    $ext = [System.IO.Path]::GetExtension($name).ToLowerInvariant()
    if ($ext -in @(".sys",".dll",".exe",".ini",".log",".bat",".vbs",".msi",".bin",".tmp",".txt")) { return $false }
    return ($up -match 'JOB|TB|LIMIT|BUNDIR|GLASSMODE|TRAINING|PUBLIC|PUBLIK|BEGINNER|EXPERT|CLAN|MASMED|TUTOR|ABSEN|IVOS|PW')
}

$listOut = & $vmrun -T ws list 2>&1
$runningVmx = @($listOut | Where-Object { $_ -match '(?i)\.vmx$' } | ForEach-Object { ([string]$_).Trim() })
Log "[1/4] VM menyala terdeteksi: $($runningVmx.Count)"
if ($runningVmx.Count -eq 0) {
    Log "ANTI_BENTROK_FAIL|REASON=NO_RUNNING_VMS"
    exit 1
}

# Parse metadata semua VM menyala + baca kode C:\ secara paralel (6 paralel, ~3-5 dtk)
$catalog = New-Object 'System.Collections.Generic.List[object]'
foreach ($vx in $runningVmx) {
    $base = [System.IO.Path]::GetFileNameWithoutExtension($vx)
    $disp = $base
    try {
        $txt = [System.IO.File]::ReadAllText($vx)
        if ($txt -match '(?m)^displayName\s*=\s*"([^"]+)"') { $disp = $Matches[1].Trim() }
    } catch {}
    $vmNum = 0
    if ($base -match '(\d+)') { $vmNum = [int]$Matches[1] }
    elseif ($disp -match '(\d+)') { $vmNum = [int]$Matches[1] }
    $catalog.Add([PSCustomObject]@{
        VmxPath     = $vx
        BaseName    = $base
        DisplayName = $disp
        VmNum       = $vmNum
        CodeFiles   = @()
        PrimaryCode = ""
        Server      = ""
        Channel     = ""
        Pw          = ""
    })
}

Log "[2/4] Membaca file kode LIVE C:\ di $($catalog.Count) VM menyala (6 paralel, read-only)..."
for ($i = 0; $i -lt $catalog.Count; $i += 6) {
    $endIdx = [Math]::Min($i + 5, $catalog.Count - 1)
    $batch = @()
    for ($k = $i; $k -le $endIdx; $k++) { $batch += $catalog[$k] }
    $procs = @()
    foreach ($v in $batch) {
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $vmrun
        $psi.Arguments = "-T ws -gu Administrator -gp `"`" listDirectoryInGuest `"$($v.VmxPath)`" `"C:\\`""
        $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
        $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
        $p = [System.Diagnostics.Process]::Start($psi)
        $procs += [PSCustomObject]@{ Vm = $v; Proc = $p; OutT = $p.StandardOutput.ReadToEndAsync() }
    }
    foreach ($pr in $procs) {
        $ok = $pr.Proc.WaitForExit(12000)
        if (-not $ok) { try { $pr.Proc.Kill() } catch {} }
        $outStr = ""
        if ($ok -and $pr.Proc.ExitCode -eq 0) {
            try { $outStr = $pr.OutT.GetAwaiter().GetResult() } catch {}
        }
        try { $pr.Proc.Dispose() } catch {}
        if (-not $outStr) { continue }
        $cands = @()
        foreach ($ln in ($outStr -split "`r?`n")) {
            $t = $ln.Trim()
            if (Is-CandidateCodeName $t) { $cands += $t }
        }
        if ($cands.Count -gt 0) {
            $pr.Vm.CodeFiles = $cands
            $pr.Vm.PrimaryCode = $cands[0]
            $low = $cands[0].ToLowerInvariant()
            if ($low -match '\b(public|publik|training|beginner|clan|vip|expert)\b(?:\s+(\d{1,3}))?') {
                $pr.Vm.Server = $Matches[1].Replace('publik', 'public')
                if ($Matches[2]) { $pr.Vm.Channel = $Matches[2].PadLeft(3, '0') }
            }
            if ($low -match '\bpw\s*([a-z0-9]+)\b') {
                $pr.Vm.Pw = $Matches[1].ToUpperInvariant()
            }
        }
    }
}

# Cocokkan VM untuk setiap room target & siapkan penggantian token PW saja (0% ubah ID!)
$planItems = New-Object 'System.Collections.Generic.List[object]'
$usedVmx = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)

foreach ($jb in $jobs) {
    $jRoom = [int]$jb.roomIndex
    $jSrv  = ([string]$jb.server).Trim().ToLowerInvariant().Replace('publik', 'public')
    $jCh   = if ($jb.channel) { (([string]$jb.channel) -replace '\D', '').PadLeft(3, '0') } else { "" }
    $jOld  = (([string]$jb.oldPw).Trim().ToUpperInvariant() -replace '^PW', '')
    $jNew  = (([string]$jb.newPw).Trim().ToUpperInvariant() -replace '^PW', '')
    if (-not $jOld -or -not $jNew -or $jOld -eq $jNew) { continue }

    # Prioritas 1: Match persis Server + Channel + OldPw di kode LIVE C:\ VM!
    $matched = @($catalog | Where-Object {
        (-not $usedVmx.Contains($_.VmxPath)) -and
        $_.PrimaryCode -and
        $_.Pw -eq $jOld -and
        (-not $jSrv -or $_.Server -eq $jSrv) -and
        (-not $jCh -or $_.Channel -eq $jCh)
    })

    # Prioritas 2 (jika channel kosong/berbeda): Match berdasarkan Room Index + OldPw!
    if ($matched.Count -eq 0 -and $jRoom -ge 1) {
        $matched = @($catalog | Where-Object {
            (-not $usedVmx.Contains($_.VmxPath)) -and
            $_.PrimaryCode -and
            $_.Pw -eq $jOld -and
            ($_.VmNum -ge 1 -and ([int][Math]::Ceiling($_.VmNum / 9.0) -eq $jRoom))
        })
    }

    # Prioritas 3 (fallback jika semua room di PC pakai OldPw yang sama & channel berbeda di DB):
    # Ambil seluruh VM di slot Room Index tsb yang punya kode file!
    if ($matched.Count -eq 0 -and $jRoom -ge 1) {
        $matched = @($catalog | Where-Object {
            (-not $usedVmx.Contains($_.VmxPath)) -and
            $_.PrimaryCode -and
            ($_.VmNum -ge 1 -and ([int][Math]::Ceiling($_.VmNum / 9.0) -eq $jRoom))
        })
    }

    Log "      [ROOM $jRoom] $($jSrv.ToUpper()) CH $jCh : PW$jOld -> PW$jNew | Cocok $($matched.Count) VM"
    foreach ($mv in $matched) {
        $oldCode = $mv.PrimaryCode
        $newCode = [Regex]::Replace($oldCode, '(?i)\bpw\s*[a-z0-9]+\b', ("pw" + $jNew.ToLowerInvariant()))
        if ($newCode -eq $oldCode) {
            $newCode = ($oldCode.Trim() + " pw" + $jNew.ToLowerInvariant())
        }
        if ($usedVmx.Add($mv.VmxPath)) {
            $planItems.Add([PSCustomObject]@{
                Vm       = $mv
                RoomIdx  = $jRoom
                OldCode  = $oldCode
                NewCode  = $newCode
                AllOld   = $mv.CodeFiles
                NewPw    = $jNew
            })
        }
    }
}

if ($planItems.Count -eq 0) {
    Log "ANTI_BENTROK_FAIL|REASON=NO_MATCHING_ROOM_VMS_FOUND"
    exit 2
}

# Step 3: Tulis file kode baru & hapus kode lama langsung di C:\ setiap VM target (6 paralel, 0% sentuh C:\ID\idpw.txt!)
$tmpDir = Join-Path $env:TEMP ("swap_pw_" + (Get-Date -Format "yyyyMMdd_HHmmss"))
New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null

$vbsCode = @'
Option Explicit
On Error Resume Next
Dim fso, newCode, rootDir, f, nm, up, ext, isCode, ts
If WScript.Arguments.Count < 1 Then WScript.Quit 1
newCode = Trim(WScript.Arguments(0))
If Len(newCode) < 3 Then WScript.Quit 1

Set fso = CreateObject("Scripting.FileSystemObject")
Set rootDir = fso.GetFolder("C:\")

For Each f In rootDir.Files
  nm = f.Name
  up = UCase(nm)
  ext = LCase(fso.GetExtensionName(nm))
  isCode = False
  If Left(nm, 1) <> "." And Left(nm, 1) <> "$" And ext <> "sys" And ext <> "dll" And ext <> "exe" And ext <> "ini" And ext <> "log" And ext <> "bat" And ext <> "vbs" And ext <> "msi" And ext <> "bin" And ext <> "tmp" And ext <> "txt" Then
    If InStr(up, "JOB") > 0 Or InStr(up, "TB") > 0 Or InStr(up, "LIMIT") > 0 Or InStr(up, "BUNDIR") > 0 Or InStr(up, "GLASSMODE") > 0 Or InStr(up, "TRAINING") > 0 Or InStr(up, "PUBLIC") > 0 Or InStr(up, "PUBLIK") > 0 Or InStr(up, "BEGINNER") > 0 Or InStr(up, "EXPERT") > 0 Or InStr(up, "CLAN") > 0 Or InStr(up, "MASMED") > 0 Or InStr(up, "TUTOR") > 0 Or InStr(up, "PW") > 0 Then
      isCode = True
    End If
  End If
  If isCode And LCase(nm) <> LCase(newCode) Then
    fso.DeleteFile f.Path, True
    Err.Clear
  End If
Next

If Not fso.FileExists("C:\" & newCode) Then
  Set ts = fso.CreateTextFile("C:\" & newCode, True)
  ts.Write ""
  ts.Close
End If
'@
$vbsHost = Join-Path $tmpDir "swap_kode.vbs"
[System.IO.File]::WriteAllText($vbsHost, $vbsCode, [System.Text.Encoding]::Default)

Log "[3/4] Menulis kode PW baru ke C:\ pada $($planItems.Count) VM target (0% menyentuh idpw.txt)..."
$codeOk = 0
$targetVmxList = New-Object 'System.Collections.Generic.List[string]'
for ($i = 0; $i -lt $planItems.Count; $i += 6) {
    $endIdx = [Math]::Min($i + 5, $planItems.Count - 1)
    $batch = @()
    for ($k = $i; $k -le $endIdx; $k++) { $batch += $planItems[$k] }

    # Copy VBS
    $cJobs = @()
    foreach ($it in $batch) {
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $vmrun
        $psi.Arguments = "-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$($it.Vm.VmxPath)`" `"$vbsHost`" `"C:\Windows\Temp\_swap_kode.vbs`""
        $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
        $p = [System.Diagnostics.Process]::Start($psi)
        $cJobs += [PSCustomObject]@{ Item = $it; Proc = $p }
    }
    $copied = @()
    foreach ($cj in $cJobs) {
        $ok = $cj.Proc.WaitForExit(12000)
        if (-not $ok) { try { $cj.Proc.Kill() } catch {} }
        if ($ok -and $cj.Proc.ExitCode -eq 0) { $copied += $cj.Item }
        try { $cj.Proc.Dispose() } catch {}
    }

    # Run VBS
    $rJobs = @()
    foreach ($it in $copied) {
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $vmrun
        $psi.Arguments = "-T ws -gu Administrator -gp `"`" runProgramInGuest `"$($it.Vm.VmxPath)`" `"C:\Windows\System32\cscript.exe`" //nologo `"C:\Windows\Temp\_swap_kode.vbs`" `"$($it.NewCode)`""
        $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
        $p = [System.Diagnostics.Process]::Start($psi)
        $rJobs += [PSCustomObject]@{ Item = $it; Proc = $p }
    }
    foreach ($rj in $rJobs) {
        $ok = $rj.Proc.WaitForExit(15000)
        if (-not $ok) { try { $rj.Proc.Kill() } catch {} }
        if ($ok -and $rj.Proc.ExitCode -eq 0) {
            $codeOk++
            $targetVmxList.Add($rj.Item.Vm.VmxPath)
            Log "      [OK] $($rj.Item.Vm.DisplayName): '$($rj.Item.OldCode)' -> '$($rj.Item.NewCode)'"
        } else {
            Log "      [WARN] $($rj.Item.Vm.DisplayName) gagal ganti kode"
        }
        try { $rj.Proc.Dispose() } catch {}
    }
}

if ($targetVmxList.Count -eq 0) {
    Log "ANTI_BENTROK_FAIL|REASON=CODE_WRITE_ALL_FAILED"
    try { Remove-Item -LiteralPath $tmpDir -Recurse -Force -EA SilentlyContinue } catch {}
    exit 3
}

# Step 4: Restart HANYA VM di room target (room lain 0% disentuh!) + Rule Paten GUI Live!
Log "[4/4] Me-restart HANYA $($targetVmxList.Count) VM di room target (room lain tetap jalan nonstop)..."

# 4A. Shutdown bersih VM target (batch 9 paralel, soft -> hard)
$stopOk = 0
for ($i = 0; $i -lt $targetVmxList.Count; $i += 9) {
    $endIdx = [Math]::Min($i + 8, $targetVmxList.Count - 1)
    $batch = @()
    for ($k = $i; $k -le $endIdx; $k++) { $batch += $targetVmxList[$k] }
    $procs = @()
    foreach ($vx in $batch) {
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $vmrun; $psi.Arguments = "-T ws stop `"$vx`" soft"
        $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
        $p = [System.Diagnostics.Process]::Start($psi)
        $procs += [PSCustomObject]@{ Vmx = $vx; Proc = $p }
    }
    foreach ($sp in $procs) {
        $ok = $sp.Proc.WaitForExit(16000)
        if (-not $ok) { try { $sp.Proc.Kill() } catch {} }
        $ec = if ($ok) { $sp.Proc.ExitCode } else { -99 }
        try { $sp.Proc.Dispose() } catch {}
        if ($ec -eq 0) { $stopOk++ }
        else {
            $rHard = Invoke-Vmrun "-T ws stop `"$($sp.Vmx)`" hard" 15000
            if ($rHard.ExitCode -eq 0) { $stopOk++ }
        }
    }
}
Log "      [STOP] $stopOk/$($targetVmxList.Count) VM target dimatikan -> jeda 4 detik..."
Start-Sleep -Seconds 4

# 4B. PreStart GUI Live Rule Paten
$rpScript = Join-Path $tmpDir "ENFORCE_GUI_LIVE_RULE_PATEN.ps1"
try {
    $wc = New-Object System.Net.WebClient
    $wc.Headers.Add("User-Agent", "PB-Command-Center/SwapRoomPw")
    try { $wc.DownloadFile("https://raw.githubusercontent.com/densus23m-tech/neodygi/c86c782e24591cf86c3d4dfef42a2339da73d81e/locked-v404/ENFORCE_GUI_LIVE_RULE_PATEN.ps1", $rpScript) } finally { $wc.Dispose() }
} catch {}
if (Test-Path -LiteralPath $rpScript) {
    try { & powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $rpScript -Phase PreStart } catch {}
}

# 4C. Start ulang HANYA VM target bertahap (stagger 1.8s per VM, jeda 12s antar room 9 VM)
$startOk = 0
for ($i = 0; $i -lt $targetVmxList.Count; $i++) {
    $vx = $targetVmxList[$i]
    $rSt = Invoke-Vmrun "-T ws start `"$vx`" nogui" 25000
    if ($rSt.ExitCode -eq 0) { $startOk++ }
    else {
        Start-Sleep -Seconds 2
        $rSt2 = Invoke-Vmrun "-T ws start `"$vx`" nogui" 25000
        if ($rSt2.ExitCode -eq 0) { $startOk++ }
    }
    if ((($i + 1) % 9 -eq 0) -and (($i + 1) -lt $targetVmxList.Count)) {
        Log "      [START] $($i + 1)/$($targetVmxList.Count) VM menyala -> jeda napas 12 detik..."
        Start-Sleep -Seconds 12
    } else {
        Start-Sleep -Milliseconds 1800
    }
}
Log "      [START] $startOk/$($targetVmxList.Count) VM target kembali menyala!"

# 4D. PostStart GUI Live Rule Paten (pastikan 0 black screen!)
if (Test-Path -LiteralPath $rpScript) {
    try { & powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $rpScript -Phase PostStart -TimeoutSec 180 } catch {}
}

try { Remove-Item -LiteralPath $tmpDir -Recurse -Force -EA SilentlyContinue } catch {}
Log ("ANTI_BENTROK_OK|ROOMS={0}|VMS_UPDATED={1}/{2}|RESTARTED={3}/{4}" -f $jobs.Count, $codeOk, $planItems.Count, $startOk, $targetVmxList.Count)
exit 0
