$ErrorActionPreference = "Continue"
[Console]::WriteLine("=== DIAG_SCRAPE2_VMWEB_PROBE v1.0 START ($(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')) ===")

$docsDir = [Environment]::GetFolderPath("MyDocuments")
$botRoot = Join-Path $docsDir "VMwareBot"
[Console]::WriteLine("User=$([Environment]::UserName) | Docs=$docsDir | BotRoot=$botRoot")

# 1. Cek file .mcr di Documents & subfolders
[Console]::WriteLine("--- [1] File .mcr di Documents ---")
Get-ChildItem -LiteralPath $docsDir -Filter "*.mcr" -EA SilentlyContinue | ForEach-Object {
    [Console]::WriteLine("  DOC: $($_.Name) ($($_.Length) B, $($_.LastWriteTime.ToString('yyyy-MM-dd HH:mm:ss')))")
}
Get-ChildItem -LiteralPath $docsDir -Recurse -Depth 2 -Filter "*ChP*" -EA SilentlyContinue | ForEach-Object {
    [Console]::WriteLine("  CHP: $($_.FullName) ($($_.Length) B)")
}

# 2. Cek VMwareBot\VM & pongs & Host config (redacted)
[Console]::WriteLine("--- [2] VMwareBot\VM & Pongs ---")
$vmDir = Join-Path $botRoot "VM"
if (Test-Path -LiteralPath $vmDir) {
    Get-ChildItem -LiteralPath $vmDir -EA SilentlyContinue | ForEach-Object {
        $extra = ""
        if ($_.Name -eq "VMQueueAgent.exe") {
            try { $extra = " SHA256=" + (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash.ToLower().Substring(0,16) + "..." } catch {}
        }
        [Console]::WriteLine("  VMDIR: $($_.Name) ($($_.Length) B)$extra")
    }
    $vmCfg = Join-Path $vmDir "config.ini"
    if (Test-Path -LiteralPath $vmCfg) {
        [Console]::WriteLine("  [VM/config.ini]:")
        Get-Content -LiteralPath $vmCfg -EA SilentlyContinue | ForEach-Object { [Console]::WriteLine("    $_") }
    }
}
$pongsDir = Join-Path $botRoot "queue\pongs"
if (Test-Path -LiteralPath $pongsDir) {
    $pongs = @(Get-ChildItem -LiteralPath $pongsDir -Filter "*.pong" -EA SilentlyContinue | Sort-Object LastWriteTime -Descending)
    [Console]::WriteLine("  PONGS COUNT=$($pongs.Count):")
    foreach ($pf in $pongs) {
        $txt = ""
        try { $txt = ([System.IO.File]::ReadAllText($pf.FullName) -replace "`r?`n", " | ").Trim() } catch {}
        if ($txt.Length -gt 140) { $txt = $txt.Substring(0, 140) + "..." }
        [Console]::WriteLine("    $($pf.Name) [$($pf.LastWriteTime.ToString('HH:mm:ss'))] => $txt")
    }
}
$hostCfg = Join-Path $botRoot "Host\config.ini"
if (Test-Path -LiteralPath $hostCfg) {
    [Console]::WriteLine("  [Host/config.ini] (safe keys):")
    Get-Content -LiteralPath $hostCfg -EA SilentlyContinue | Where-Object { $_ -notmatch '(?i)(Secret|Token|Password|Webhook|Url=https://script)' } | ForEach-Object {
        [Console]::WriteLine("    $_")
    }
}

# 3. Kumpulkan semua VM (Running via vmrun + WMI, + inventory.vmls + common VM folders)
$vmrun = "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe"
if (-not (Test-Path -LiteralPath $vmrun)) { $vmrun = "C:\Program Files\VMware\VMware Workstation\vmrun.exe" }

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
        return "[TIMEOUT]"
    }
    return (($tOut.GetAwaiter().GetResult()) + "`n" + ($tErr.GetAwaiter().GetResult())).Trim()
}

$runningSet = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
$allVmx = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)

$listOut = Invoke-Vmrun "-T ws list" 15000
foreach ($ln in ($listOut -split "`r?`n")) {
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

# Juga scan folder Virtual Machines di Documents & D:\ / E:\ (depth 3)
foreach ($rootCand in @((Join-Path $docsDir "Virtual Machines"), "D:\Virtual Machines", "E:\Virtual Machines", "D:\VM", "E:\VM", "C:\VM")) {
    if (Test-Path -LiteralPath $rootCand) {
        Get-ChildItem -LiteralPath $rootCand -Recurse -Depth 3 -Filter "*.vmx" -EA SilentlyContinue | ForEach-Object {
            [void]$allVmx.Add($_.FullName)
        }
    }
}

[Console]::WriteLine("--- [3] Daftar Semua VM ($($allVmx.Count) total, $($runningSet.Count) running) ---")
$vmWebList = New-Object 'System.Collections.Generic.List[string]'
foreach ($vp in ($allVmx | Sort-Object)) {
    $isRun = $runningSet.Contains($vp)
    $disp = ""
    $shares = @()
    try {
        foreach ($ln in [System.IO.File]::ReadAllLines($vp)) {
            if ($ln -match '^\s*displayName\s*=\s*"([^"]+)"') { $disp = $Matches[1] }
            if ($ln -match '^\s*sharedFolder\d+\.(hostPath|guestName)\s*=\s*"([^"]+)"') { $shares += ($Matches[1] + "=" + $Matches[2]) }
        }
    } catch {}
    $tag = if ($vp -match '(?i)WEB' -or $disp -match '(?i)WEB') { "VM_WEB" } else { "VMP/OTHER" }
    if ($tag -eq "VM_WEB") { $vmWebList.Add($vp) }
    $runStr = if ($isRun) { "RUNNING" } else { "STOPPED" }
    [Console]::WriteLine("  [$runStr][$tag] disp='$disp' | vmx='$vp' | shares=$($shares -join ', ')")
}

# 4. Probe guest READ-ONLY untuk VM WEB yang sedang RUNNING
[Console]::WriteLine("--- [4] Probe VM WEB ($($vmWebList.Count) ditemukan) ---")
foreach ($vp in $vmWebList) {
    $isRun = $runningSet.Contains($vp)
    [Console]::WriteLine("  >> VM_WEB: $vp (running=$isRun)")
    if (-not $isRun) { continue }
    $pOut = Invoke-Vmrun ('-T ws -gu Administrator -gp "" listProcessesInGuest "' + $vp + '"') 15000
    if ($pOut -match 'Error:|TIMEOUT') {
        [Console]::WriteLine("     vmrun(Administrator/blank) GAGAL: $($pOut -replace '`r?`n',' ')")
    } else {
        $hasAgent = ($pOut -match 'VMQueueAgent')
        $hasMacro = ($pOut -match 'MacroRecorder')
        $hasChrome = ($pOut -match 'chrome')
        [Console]::WriteLine("     vmrun(Administrator/blank) OK! VMQueueAgent=$hasAgent MacroRecorder=$hasMacro Chrome=$hasChrome")
        $dirStart = Invoke-Vmrun ('-T ws -gu Administrator -gp "" listDirectoryInGuest "' + $vp + '" "C:\Users\Administrator\AppData\Roaming\Microsoft\Windows\Start Menu\Programs\Startup"') 10000
        [Console]::WriteLine("     Startup: $($dirStart -replace '`r?`n',' | ')")
        $dirDesk = Invoke-Vmrun ('-T ws -gu Administrator -gp "" listDirectoryInGuest "' + $vp + '" "C:\Users\Administrator\Desktop"') 10000
        [Console]::WriteLine("     Desktop: $($dirDesk -replace '`r?`n',' | ')")
        $dirAgent = Invoke-Vmrun ('-T ws -gu Administrator -gp "" listDirectoryInGuest "' + $vp + '" "C:\VMQueueAgent"') 10000
        [Console]::WriteLine("     C:\VMQueueAgent: $($dirAgent -replace '`r?`n',' | ')")
        $dirId = Invoke-Vmrun ('-T ws -gu Administrator -gp "" listDirectoryInGuest "' + $vp + '" "C:\ID"') 10000
        [Console]::WriteLine("     C:\ID: $($dirId -replace '`r?`n',' | ')")
    }
}

[Console]::WriteLine("=== DIAG_SCRAPE2_VMWEB_PROBE END ===")
exit 0
