$ErrorActionPreference = "Continue"
[Console]::WriteLine("=== DIAG_JASLOG2_STATE v1.0 START ($(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')) ===")

$docsDir = [Environment]::GetFolderPath("MyDocuments")
$deskDir = [Environment]::GetFolderPath("Desktop")
$botRoot = Join-Path $docsDir "VMwareBot"
[Console]::WriteLine("Host=$(hostname) | User=$([Environment]::UserName) | Docs=$docsDir")

# 1. Host Desktop & Documents check
[Console]::WriteLine("--- [1] Host Docs (.mcr / Ssc / Scripts) & Desktop ---")
Get-ChildItem -LiteralPath $docsDir -EA SilentlyContinue | Where-Object { $_.Name -match '(?i)\.mcr$|^Ssc|X-Code|Stop|VMwareBot|FILE GB' } | ForEach-Object {
    [Console]::WriteLine("  DOC: $($_.Name) (Dir=$($_.PSIsContainer), Size=$($_.Length), Mod=$($_.LastWriteTime.ToString('yyyy-MM-dd HH:mm:ss')))")
}
Get-ChildItem -LiteralPath $deskDir -EA SilentlyContinue | Where-Object { $_.Name -match '(?i)mcr|ssc|stop|pb|vm|key|macro|script|reset|jaslog|absen' } | ForEach-Object {
    [Console]::WriteLine("  DESK: $($_.Name) (Dir=$($_.PSIsContainer))")
}
$pongsDir = Join-Path $botRoot "queue\pongs"
if (Test-Path -LiteralPath $pongsDir) {
    $pongs = @(Get-ChildItem -LiteralPath $pongsDir -Filter "*.pong" -EA SilentlyContinue)
    [Console]::WriteLine("  PONGS COUNT=$($pongs.Count)")
}

# 2. Resolve vmrun & gather all VMs
$vmrun = ""
foreach ($c in @(
    "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe",
    "C:\Program Files\VMware\VMware Workstation\vmrun.exe",
    "C:\Program Files (x86)\VMware\VMware VIX\vmrun.exe",
    "C:\Program Files\VMware\VMware VIX\vmrun.exe"
)) {
    if (Test-Path -LiteralPath $c) { $vmrun = $c; break }
}
[Console]::WriteLine("vmrun=$vmrun")

function Invoke-Vmrun([string]$argStr, [int]$timeoutMs = 15000) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $vmrun
    $psi.Arguments = $argStr
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $p = [System.Diagnostics.Process]::Start($psi)
    $tOut = $p.StandardOutput.ReadToEndAsync()
    $tErr = $p.StandardError.ReadToEndAsync()
    if (-not $p.WaitForExit($timeoutMs)) {
        try { $p.Kill() } catch {}
        return [PSCustomObject]@{ ExitCode = -999; Out = "[TIMEOUT]" }
    }
    $txt = (($tOut.GetAwaiter().GetResult()) + "`n" + ($tErr.GetAwaiter().GetResult())).Trim()
    return [PSCustomObject]@{ ExitCode = $p.ExitCode; Out = $txt }
}

$runningSet = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
$allVmx = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)

$listRes = Invoke-Vmrun "-T ws list" 15000
foreach ($ln in ($listRes.Out -split "`r?`n")) {
    $t = $ln.Trim()
    if ($t -match '\.vmx$') { [void]$runningSet.Add($t); [void]$allVmx.Add($t) }
}
try {
    foreach ($pr in @(Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe' OR Name='vmware-vmx-debug.exe'" -EA SilentlyContinue)) {
        if ([string]$pr.CommandLine -match '([A-Za-z]:\\[^"]*?\.vmx)') {
            $vp = $Matches[1].Trim()
            if (Test-Path -LiteralPath $vp) { [void]$runningSet.Add($vp); [void]$allVmx.Add($vp) }
        }
    }
} catch {}

$invPath = Join-Path $env:APPDATA "VMware\inventory.vmls"
if (Test-Path -LiteralPath $invPath) {
    foreach ($ln in [System.IO.File]::ReadAllLines($invPath)) {
        if ($ln -match '^\s*vmlist\d+\.config\s*=\s*"([^"]+\.vmx)"') {
            $vp = $Matches[1].Trim()
            if (Test-Path -LiteralPath $vp) { [void]$allVmx.Add($vp) }
        }
    }
}
foreach ($rootCand in @((Join-Path $docsDir "Virtual Machines"), "D:\Virtual Machines", "E:\Virtual Machines", "D:\VM", "E:\VM", "C:\VM")) {
    if (Test-Path -LiteralPath $rootCand) {
        Get-ChildItem -LiteralPath $rootCand -Recurse -Depth 3 -Filter "*.vmx" -EA SilentlyContinue | ForEach-Object {
            [void]$allVmx.Add($_.FullName)
        }
    }
}

$sortedVms = @($allVmx | Sort-Object {
    $bn = [System.IO.Path]::GetFileNameWithoutExtension($_)
    if ($bn -match '(\d+)') { [int]$Matches[1] } else { 9999 }
}, { $_ })

[Console]::WriteLine("--- [2] Inventory VM: Total=$($sortedVms.Count) | Running=$($runningSet.Count) ---")
$tmpDir = Join-Path $env:TEMP ("diag_jaslog2_" + [Guid]::NewGuid().ToString("N").Substring(0,8))
New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null

# Inspect first VM's shared folders & desktop shortcut targets
$firstRunning = $sortedVms | Where-Object { $runningSet.Contains($_) } | Select-Object -First 1
if ($firstRunning) {
    [Console]::WriteLine("--- [2b] Sample VMX shares ($firstRunning) ---")
    try {
        [System.IO.File]::ReadAllLines($firstRunning) | Where-Object { $_ -match '(?i)displayName|sharedFolder\d+\.(hostPath|guestName|enabled)' } | ForEach-Object {
            [Console]::WriteLine("  $_")
        }
    } catch {}
    $dDesk = Invoke-Vmrun ('-T ws -gu Administrator -gp "" listDirectoryInGuest "' + $firstRunning + '" "C:\Users\Administrator\Desktop"') 12000
    [Console]::WriteLine("  Sample Desktop: $($dDesk.Out -replace '`r?`n',' | ')")
    $dStart = Invoke-Vmrun ('-T ws -gu Administrator -gp "" listDirectoryInGuest "' + $firstRunning + '" "C:\Users\Administrator\AppData\Roaming\Microsoft\Windows\Start Menu\Programs\Startup"') 12000
    [Console]::WriteLine("  Sample Startup: $($dStart.Out -replace '`r?`n',' | ')")
    # Inspect .lnk targets & MacroRecorder.exe location inside sample VM (read-only)
    $probeVbs = Join-Path $tmpDir "probe_sample.vbs"
    $probeOut = Join-Path $tmpDir "probe_sample_out.txt"
    $vbsCode = @'
Set sh = CreateObject("WScript.Shell")
Set fso = CreateObject("Scripting.FileSystemObject")
Set f = fso.CreateTextFile("C:\Windows\Temp\jl2_sample.txt", True)
Sub ShowLnk(p)
  On Error Resume Next
  If fso.FileExists(p) Then
    Set sc = sh.CreateShortcut(p)
    f.WriteLine "LNK: " & p & " => Target=" & sc.TargetPath & " | Args=" & sc.Arguments & " | WorkDir=" & sc.WorkingDirectory
  End If
End Sub
desk = "C:\Users\Administrator\Desktop\"
For Each fl In fso.GetFolder(desk).Files
  If LCase(Right(fl.Name, 4)) = ".lnk" Then ShowLnk fl.Path
Next
st = "C:\Users\Administrator\AppData\Roaming\Microsoft\Windows\Start Menu\Programs\Startup\"
If fso.FolderExists(st) Then
  For Each fl In fso.GetFolder(st).Files
    If LCase(Right(fl.Name, 4)) = ".lnk" Then ShowLnk fl.Path
  Next
End If
Set wmi = GetObject("winmgmts:\\.\root\cimv2")
For Each pr In wmi.ExecQuery("Select Name, ProcessId, CommandLine from Win32_Process Where Name LIKE '%Macro%' OR Name LIKE '%PointBlank%' OR Name LIKE '%ZLauncher%' OR Name LIKE '%VMQueue%' OR Name LIKE '%notepad%' OR Name LIKE '%CB%'")
  f.WriteLine "PROC: " & pr.Name & " PID=" & pr.ProcessId & " CMD=" & pr.CommandLine
Next
' Check Jitbit registry hotkeys / last file
On Error Resume Next
f.WriteLine "REG_LAST: " & sh.RegRead("HKCU\Software\Jitbit\Macro Recorder\LastFile")
f.WriteLine "REG_STOPKEY: " & sh.RegRead("HKCU\Software\Jitbit\Macro Recorder\StopHotKey")
f.WriteLine "REG_PLAYKEY: " & sh.RegRead("HKCU\Software\Jitbit\Macro Recorder\PlayHotKey")
f.Close
'@
    [System.IO.File]::WriteAllText($probeVbs, $vbsCode, [System.Text.Encoding]::ASCII)
    $null = Invoke-Vmrun ('-T ws -gu Administrator -gp "" copyFileFromHostToGuest "' + $firstRunning + '" "' + $probeVbs + '" "C:\Windows\Temp\jl2_probe.vbs"') 12000
    $null = Invoke-Vmrun ('-T ws -gu Administrator -gp "" runProgramInGuest "' + $firstRunning + '" "C:\Windows\System32\cscript.exe" //nologo C:\Windows\Temp\jl2_probe.vbs') 15000
    $null = Invoke-Vmrun ('-T ws -gu Administrator -gp "" copyFileFromGuestToHost "' + $firstRunning + '" "C:\Windows\Temp\jl2_sample.txt" "' + $probeOut + '"') 12000
    $null = Invoke-Vmrun ('-T ws -gu Administrator -gp "" deleteFileInGuest "' + $firstRunning + '" "C:\Windows\Temp\jl2_probe.vbs"') 8000
    $null = Invoke-Vmrun ('-T ws -gu Administrator -gp "" deleteFileInGuest "' + $firstRunning + '" "C:\Windows\Temp\jl2_sample.txt"') 8000
    if (Test-Path -LiteralPath $probeOut) {
        [Console]::WriteLine("--- [2c] Sample VM Shortcuts & Processes ---")
        Get-Content -LiteralPath $probeOut | ForEach-Object { [Console]::WriteLine("  $_") }
    }
}

# 3. Audit EVERY VM (C:\ code, C:\Ssc\RUN, procs, C:\ID\idpw.txt summary)
[Console]::WriteLine("--- [3] Audit Semua VM ($($sortedVms.Count) VM) ---")
$okVmrun = 0; $failVmrun = 0; $hasRunCount = 0; $hasKelarCount = 0; $topNotIdpbCount = 0
$idx = 0
foreach ($vp in $sortedVms) {
    $idx++
    $bn = [System.IO.Path]::GetFileNameWithoutExtension($vp)
    $disp = $bn
    try {
        foreach ($ln in [System.IO.File]::ReadAllLines($vp)) {
            if ($ln -match '^\s*displayName\s*=\s*"([^"]+)"') { $disp = $Matches[1].Trim(); break }
        }
    } catch {}
    $isRun = $runningSet.Contains($vp)
    if (-not $isRun) {
        [Console]::WriteLine("  [$idx/$($sortedVms.Count)] $disp ($bn) | STOPPED")
        continue
    }

    # Check processes
    $pRes = Invoke-Vmrun ('-T ws -gu Administrator -gp "" listProcessesInGuest "' + $vp + '"') 12000
    if ($pRes.ExitCode -ne 0 -or $pRes.Out -match 'Error:|TIMEOUT') {
        $failVmrun++
        [Console]::WriteLine("  [$idx/$($sortedVms.Count)] $disp | VMRUN_ERR: $($pRes.Out -replace '`r?`n',' ')")
        continue
    }
    $okVmrun++
    $hasMacro = ($pRes.Out -match 'MacroRecorder')
    $hasPB    = ($pRes.Out -match 'PointBlank\.exe')
    $hasZL    = ($pRes.Out -match 'ZLauncher')
    $hasCB    = ($pRes.Out -match 'CB\.exe')
    $hasNP    = ($pRes.Out -match 'notepad\.exe')
    $hasAgent = ($pRes.Out -match 'VMQueueAgent')

    # Check C:\ code files
    $cRes = Invoke-Vmrun ('-T ws -gu Administrator -gp "" listDirectoryInGuest "' + $vp + '" "C:\"') 10000
    $codes = @()
    foreach ($ln in ($cRes.Out -split "`r?`n")) {
        $t = $ln.Trim()
        if ($t -and $t -notmatch '^Directory list:' -and $t -match '(?i)ABSEN|JOB|TB|LIMIT|RESET|AN0|AN1|AN2|YES|BUNDIR|GLASS|LOG|SCB|TUTOR|IVOS') {
            $codes += $t
        }
    }

    # Check C:\Ssc
    $sscRes = Invoke-Vmrun ('-T ws -gu Administrator -gp "" listDirectoryInGuest "' + $vp + '" "C:\Ssc"') 10000
    $sscFiles = @()
    foreach ($ln in ($sscRes.Out -split "`r?`n")) {
        $t = $ln.Trim()
        if ($t -and $t -notmatch '^Directory list:' -and $t -notmatch '^Error:') { $sscFiles += $t }
    }
    $hasRun = ($sscFiles -contains "RUN")
    if ($hasRun) { $hasRunCount++ }

    # Copy C:\ID\idpw.txt & analyze prefixes (NEVER print passwords)
    $tmpId = Join-Path $tmpDir ("idpw_" + $idx + ".txt")
    $cpRes = Invoke-Vmrun ('-T ws -gu Administrator -gp "" copyFileFromGuestToHost "' + $vp + '" "C:\ID\idpw.txt" "' + $tmpId + '"') 10000
    $idSummary = "NO_IDPW"
    if ($cpRes.ExitCode -eq 0 -and (Test-Path -LiteralPath $tmpId)) {
        $lines = @([System.IO.File]::ReadAllLines($tmpId) | Where-Object { $_.Trim() -ne "" })
        $cIdpb = 0; $cKelar = 0; $cErr = 0; $cOther = 0
        $top3 = @()
        foreach ($l in $lines) {
            $tr = $l.Trim()
            $toks = $tr -split '\s+'
            $pfx = $toks[0]
            $usr = if ($toks.Length -ge 2) { $toks[1] } else { "" }
            if ($top3.Count -lt 3) { $top3 += ($pfx + " " + $usr) }
            if ($tr -match '(?i)^idpb\b') { $cIdpb++ }
            elseif ($tr -match '(?i)^id_kelar\b') { $cKelar++ }
            elseif ($tr -match '(?i)^id_(error|red|minpoin|nonick)\b') { $cErr++ }
            else { $cOther++ }
        }
        if ($cKelar -gt 0) { $hasKelarCount++ }
        if ($lines.Count -gt 0 -and $lines[0].Trim() -notmatch '(?i)^idpb\b') { $topNotIdpbCount++ }
        $idSummary = "Tot=$($lines.Count) idpb=$cIdpb kelar=$cKelar err=$cErr oth=$cOther Top=[$($top3 -join '; ')]"
    }

    $pFlags = "M=$([int]$hasMacro) PB=$([int]$hasPB) ZL=$([int]$hasZL) CB=$([int]$hasCB) NP=$([int]$hasNP) AG=$([int]$hasAgent)"
    [Console]::WriteLine("  [$idx/$($sortedVms.Count)] $disp | $pFlags | RUN=$([int]$hasRun) Ssc=[$($sscFiles -join ',')] | Code=[$($codes -join ';')] | $idSummary")
}

try { Remove-Item -LiteralPath $tmpDir -Recurse -Force -EA SilentlyContinue } catch {}
[Console]::WriteLine("--- SUMMARY: Total=$($sortedVms.Count) Running=$($runningSet.Count) VmrunOK=$okVmrun VmrunFail=$failVmrun HasRUN=$hasRunCount HasKelar=$hasKelarCount TopNotIdpb=$topNotIdpbCount ---")
[Console]::WriteLine("=== DIAG_JASLOG2_STATE END ===")
exit 0
