<#
.SYNOPSIS
    AUDIT_MAJB_18VMS.ps1 — Baca live C:\ kode + C:\ID\idpw.txt pada seluruh VM AKTIF 2R di PC ini (read-only!)
#>
$ErrorActionPreference = "Continue"
$vmrun = @("C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe","C:\Program Files\VMware\VMware Workstation\vmrun.exe") | Where-Object { Test-Path $_ } | Select-Object -First 1
$invPath = Join-Path ([Environment]::GetFolderPath("ApplicationData")) "VMware\inventory.vmls"
$ansiEnc = [System.Text.Encoding]::GetEncoding(1252)

function Invoke-Vmrun([string]$argStr, [int]$timeoutMs = 12000) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $vmrun; $psi.Arguments = $argStr
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $p = [System.Diagnostics.Process]::Start($psi)
    $tO = $p.StandardOutput.ReadToEndAsync(); $tE = $p.StandardError.ReadToEndAsync()
    if (-not $p.WaitForExit($timeoutMs)) { try { $p.Kill() } catch {}; try { $p.Dispose() } catch {}; return [PSCustomObject]@{ ExitCode = -999; Out = "[TIMEOUT]" } }
    $ec = $p.ExitCode; $txt = (($tO.GetAwaiter().GetResult()) + "`n" + ($tE.GetAwaiter().GetResult())).Trim()
    try { $p.Dispose() } catch {}
    return [PSCustomObject]@{ ExitCode = $ec; Out = $txt }
}

function Pick-Kode([string]$listOut) {
    $cands = @()
    foreach ($ln in ($listOut -split "`r?`n")) {
        $t = $ln.Trim()
        if (-not $t -or $t -match '^Directory list' -or $t.StartsWith('$') -or $t.StartsWith('.')) { continue }
        if ($t -match '^(?i)(Windows|Users|Program Files|Program Files \(x86\)|ProgramData|ID|Ssc|Zepetto|PerfLogs|Recovery|System Volume Information|VMQueueAgent|VMwareBot|Documents and Settings|VBS|Temp|bootmgr|BOOTNXT|pagefile|hiberfil|swapfile|autoexec|config|SV[0-8])$') { continue }
        if ($t -match '\.[A-Za-z0-9]{1,5}$') { continue }
        if ($t -match '(?i)\b(BUNDIR|MASMED|TUTOR|KILL|ACEMODE|IVOS|JOB|TB1|TB2|PUBLIC|BEGINNER|TRAINING|EXPERT|CLAN)\b') { $cands += $t }
    }
    return ($cands -join " || ")
}

$runSet = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
foreach ($p in @(Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe'" -EA SilentlyContinue)) {
    $cl = [string]$p.CommandLine
    if ($cl -match '"([A-Za-z]:\\[^"]+\.vmx)"') { $null = $runSet.Add([System.IO.Path]::GetFullPath($Matches[1].Trim())) }
}

$entries = @{}
foreach ($ln in [System.IO.File]::ReadAllLines($invPath, $ansiEnc)) {
    if ($ln -match '^(vmlist\d+)\.([A-Za-z0-9_]+)\s*=\s*"(.*)"\s*$') {
        if (-not $entries.ContainsKey($Matches[1])) { $entries[$Matches[1]] = @{} }
        $entries[$Matches[1]][$Matches[2]] = $Matches[3]
    }
}
$fMap = @{}
foreach ($e in $entries.Values) {
    if (($e["Type"] -eq "2" -or [string]$e["config"] -match '^folder') -and $e["ItemID"]) { $fMap[$e["ItemID"]] = $e["DisplayName"] }
}

$vms = @()
foreach ($e in $entries.Values) {
    $cfg = ([string]$e["config"]).Trim() -replace '\\\\', '\'
    if (-not $cfg.EndsWith(".vmx", [System.StringComparison]::OrdinalIgnoreCase)) { continue }
    $fn = if ($e["ParentID"] -and $fMap.ContainsKey($e["ParentID"])) { $fMap[$e["ParentID"]] } else { "(ROOT)" }
    if ($fn -match '(?i)cadangan') { continue }
    $fp = [System.IO.Path]::GetFullPath($cfg)
    $slot = if ([System.IO.Path]::GetFileNameWithoutExtension($fp) -match '(\d+)') { [int]$Matches[1] } else { 999 }
    $vms += [PSCustomObject]@{ Slot = $slot; Name = [string]$e["DisplayName"]; Path = $fp; On = $runSet.Contains($fp); Folder = $fn }
}

foreach ($v in ($vms | Sort-Object Slot)) {
    $kode = ""; $ids = ""
    if ($v.On) {
        $rDir = Invoke-Vmrun ("-T ws -gu Administrator -gp `"`" listDirectoryInGuest `"$($v.Path)`" `"C:\\`"") 10000
        if ($rDir.ExitCode -eq 0) { $kode = Pick-Kode $rDir.Out } else { $kode = "[ERR:$($rDir.ExitCode)]" }
        $tmp = Join-Path $env:TEMP ("majb_id_" + $v.Slot + ".txt")
        $rId = Invoke-Vmrun ("-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$($v.Path)`" `"C:\ID\idpw.txt`" `"$tmp`"") 10000
        if ($rId.ExitCode -eq 0 -and (Test-Path $tmp)) {
            $ids = (@([System.IO.File]::ReadAllLines($tmp) | Where-Object { $_.Trim() -ne "" } | Select-Object -First 3) -join " ; ")
            Remove-Item $tmp -Force -EA SilentlyContinue
        }
    }
    Write-Output ("VM|#$($v.Slot)|$(if($v.On){'ON '}else{'OFF'})|$($v.Name)|KODE=[$kode]|ID=[$ids]")
}
exit 0
