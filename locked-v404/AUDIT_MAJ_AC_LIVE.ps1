<#
.SYNOPSIS
    AUDIT_MAJ_AC_LIVE.ps1 — Read-only inspector for PC MAJ A / PC MAJ C (0% password output!).
    Reports full inventory.vmls folder tree (including stray/empty folders), running VMs,
    each VM's C:\ code files, C:\ID\idpw.txt username-only + status, PB/Macro/ZLauncher procs,
    and Host\config.ini AutoBoot settings.
#>
$ErrorActionPreference = "Continue"
$vmrun = @("C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe","C:\Program Files\VMware\VMware Workstation\vmrun.exe") | Where-Object { Test-Path $_ } | Select-Object -First 1
$docsDir = [Environment]::GetFolderPath("MyDocuments")
$hostDir = Join-Path $docsDir "VMwareBot\Host"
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
        if ($t -match '(?i)\b(BUNDIR|MASMED|TUTOR|KILL|ACEMODE|IVOS|JOB|TB1|TB2|PUBLIC|BEGINNER|TRAINING|EXPERT|CLAN|PW\d+)\b') { $cands += $t }
    }
    return ($cands -join " || ")
}

function Safe-IdUser([string]$filePath) {
    if (-not (Test-Path -LiteralPath $filePath)) { return "NO_FILE" }
    $out = @()
    foreach ($ln in ([System.IO.File]::ReadAllLines($filePath) | Where-Object { $_.Trim() -ne "" } | Select-Object -First 4)) {
        $t = $ln.Trim()
        if ($t -match '^([A-Za-z0-9_]+:)\s*([^\s]+)') {
            $out += ($Matches[1] + " " + $Matches[2])
        } else {
            $parts = $t -split '\s+'
            $out += $parts[0]
        }
    }
    return ($out -join " ; ")
}

$runSet = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
foreach ($p in @(Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe' OR Name='vmware-vmx-debug.exe'" -EA SilentlyContinue)) {
    $cl = [string]$p.CommandLine
    if ($cl -match '"([A-Za-z]:\\[^"]+\.vmx)"') { $null = $runSet.Add([System.IO.Path]::GetFullPath($Matches[1].Trim())) }
    elseif ($cl -match '([A-Za-z]:\\[^\r\n"]+?\.vmx)') { $null = $runSet.Add([System.IO.Path]::GetFullPath($Matches[1].Trim())) }
}

Write-Output "HOST=$env:COMPUTERNAME | RUNNING_VMX=$($runSet.Count) | GUI_PROCS=$(@(Get-Process -Name 'vmware' -EA SilentlyContinue).Count)"

$cfgP = Join-Path $hostDir "config.ini"
if (Test-Path -LiteralPath $cfgP) {
    $cfgLines = @([System.IO.File]::ReadAllLines($cfgP, [System.Text.Encoding]::UTF8) | Where-Object { $_ -match '^(?i)(PcName|Stage|Refill|AutoBoot|TargetVm|Folder)' })
    Write-Output ("CONFIG=" + ($cfgLines -join " ; "))
}

$entries = @{}
if (Test-Path -LiteralPath $invPath) {
    foreach ($ln in [System.IO.File]::ReadAllLines($invPath, $ansiEnc)) {
        if ($ln -match '^(vmlist\d+)\.([A-Za-z0-9_]+)\s*=\s*"(.*)"\s*$') {
            if (-not $entries.ContainsKey($Matches[1])) { $entries[$Matches[1]] = @{} }
            $entries[$Matches[1]][$Matches[2]] = $Matches[3]
        }
    }
}

$fMap = @{}
foreach ($kv in $entries.GetEnumerator()) {
    $e = $kv.Value
    $isF = ($e["Type"] -eq "2") -or ([string]$e["config"] -match '^folder') -or ([string]$e["UUID"] -match '^folder:')
    if ($isF -and $e["ItemID"]) {
        $fMap[$e["ItemID"]] = [PSCustomObject]@{ Id = $e["ItemID"]; Parent = [string]$e["ParentID"]; Seq = [string]$e["SeqID"]; Name = [string]$e["DisplayName"]; Exp = [string]$e["Expanded"] }
        Write-Output ("FOLDER|ID=$($e['ItemID'])|Parent=$($e['ParentID'])|Seq=$($e['SeqID'])|Exp=$($e['Expanded'])|Name=$($e['DisplayName'])")
    }
}

$vms = @()
$seenPath = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
foreach ($e in $entries.Values) {
    $cfg = ([string]$e["config"]).Trim() -replace '\\\\', '\'
    if (-not $cfg.EndsWith(".vmx", [System.StringComparison]::OrdinalIgnoreCase)) { continue }
    $exists = Test-Path -LiteralPath $cfg
    $fp = if ($exists) { [System.IO.Path]::GetFullPath($cfg) } else { $cfg }
    $null = $seenPath.Add($fp)
    $pid0 = [string]$e["ParentID"]
    $fn = if ($pid0 -and $fMap.ContainsKey($pid0)) { $fMap[$pid0].Name } else { "(ROOT)" }
    $vmxDn = ""
    if ($exists) {
        try {
            foreach ($vl in [System.IO.File]::ReadAllLines($fp, $ansiEnc)) {
                if ($vl -match '^\s*displayName\s*=\s*"([^"]*)"') { $vmxDn = $Matches[1].Trim(); break }
            }
        } catch {}
    }
    $base = [System.IO.Path]::GetFileNameWithoutExtension($fp)
    $seq = 9999
    if ($e["SeqID"] -match '^\d+$') { $seq = [int]$e["SeqID"] }
    $vms += [PSCustomObject]@{
        Folder = $fn; ParentId = $pid0; Seq = $seq
        InvName = [string]$e["DisplayName"]; VmxName = $vmxDn; Base = $base
        Path = $fp; Exists = $exists; On = $runSet.Contains($fp)
    }
}

# Also catch any running VMX not in inventory!
foreach ($rp in $runSet) {
    if (-not $seenPath.Contains($rp)) {
        $vms += [PSCustomObject]@{
            Folder = "(NOT_IN_INV)"; ParentId = "-"; Seq = 9999
            InvName = [System.IO.Path]::GetFileNameWithoutExtension($rp); VmxName = ""; Base = [System.IO.Path]::GetFileNameWithoutExtension($rp)
            Path = $rp; Exists = $true; On = $true
        }
    }
}

# Also scan disk Virtual Machines for any unregistered .vmx
$vmRoot = Join-Path $docsDir "Virtual Machines"
if (Test-Path -LiteralPath $vmRoot) {
    foreach ($f in @(Get-ChildItem -LiteralPath $vmRoot -Filter "*.vmx" -Recurse -Depth 3 -EA SilentlyContinue)) {
        $fp = [System.IO.Path]::GetFullPath($f.FullName)
        if (-not $seenPath.Contains($fp)) {
            Write-Output ("DISK_ONLY_VMX|$($f.BaseName)|$fp")
        }
    }
}

$tmpDir = Join-Path $env:TEMP ("audit_majac_" + (Get-Date -Format "HHmmss"))
New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null

$sorted = @($vms | Sort-Object Folder, Seq, InvName)
$idx = 0
foreach ($v in $sorted) {
    $idx++
    $kode = ""; $ids = ""; $procs = ""
    if ($v.On) {
        $rDir = Invoke-Vmrun ("-T ws -gu Administrator -gp `"`" listDirectoryInGuest `"$($v.Path)`" `"C:\\`"") 10000
        if ($rDir.ExitCode -eq 0) { $kode = Pick-Kode $rDir.Out } else { $kode = "[ERR:$($rDir.ExitCode)]" }
        $tmpId = Join-Path $tmpDir ("id_" + $idx + ".txt")
        $rId = Invoke-Vmrun ("-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$($v.Path)`" `"C:\ID\idpw.txt`" `"$tmpId`"") 10000
        if ($rId.ExitCode -eq 0) { $ids = Safe-IdUser $tmpId } else { $ids = "[ID_ERR:$($rId.ExitCode)]" }
        $rPr = Invoke-Vmrun ("-T ws -gu Administrator -gp `"`" listProcessesInGuest `"$($v.Path)`"") 10000
        if ($rPr.ExitCode -eq 0) {
            $pb = if ($rPr.Out -match '(?i)PointBlank\.exe') { "PB1" } else { "PB0" }
            $mc = if ($rPr.Out -match '(?i)MacroRecorder') { "MC1" } else { "MC0" }
            $zl = if ($rPr.Out -match '(?i)ZLauncher\.exe') { "ZL1" } else { "ZL0" }
            $ag = if ($rPr.Out -match '(?i)VMQueueAgent\.exe') { "AG1" } else { "AG0" }
            $procs = "$pb/$mc/$zl/$ag"
        } else {
            $procs = "PR_ERR:$($rPr.ExitCode)"
        }
    }
    Write-Output ("VM|F=$($v.Folder)|S=$($v.Seq)|$(if($v.On){'ON '}else{'OFF'})|Inv=$($v.InvName)|Vmx=$($v.VmxName)|Base=$($v.Base)|$procs|KODE=[$kode]|ID=[$ids]|PATH=$($v.Path)")
}
Remove-Item -LiteralPath $tmpDir -Recurse -Force -EA SilentlyContinue
exit 0
