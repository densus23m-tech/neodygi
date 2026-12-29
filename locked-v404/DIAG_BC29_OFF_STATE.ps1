<#
.SYNOPSIS
    DIAG_BC29_OFF_STATE.ps1 — 100% Read-Only diagnostic untuk PC yang VM-nya sedang MATI (PC BC 29)
    Memeriksa Documents, semua file .mcr (+ header/clan), VMwareBot, active_vms_snapshot.txt,
    open_vm_v8_test.log, inventory.vmls, Virtual Machines folders, dan sharedFolder tiap .vmx.
#>
$ErrorActionPreference = "Continue"
function Log([string]$m) { [Console]::WriteLine($m) }

$docsDir = [Environment]::GetFolderPath("MyDocuments")
$deskDir = [Environment]::GetFolderPath("Desktop")
$appData = [Environment]::GetFolderPath("ApplicationData")
Log "=== DIAG_BC29_OFF_STATE @ $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') ==="
Log "HOST=$env:COMPUTERNAME | USER=$(whoami) | DOCS=$docsDir | DESK=$deskDir"

Log "`n--- [1] DOCUMENTS TOP LEVEL ---"
foreach ($it in @(Get-ChildItem -LiteralPath $docsDir -Force -EA SilentlyContinue | Sort-Object PSIsContainer -Descending | Select-Object -First 35)) {
    $t = if ($it.PSIsContainer) { "<DIR>" } else { "$($it.Length) B" }
    Log ("  {0,-12} {1}  {2}" -f $t, $it.LastWriteTime.ToString("yyyy-MM-dd HH:mm"), $it.Name)
}

Log "`n--- [2] SEMUA FILE .MCR DI DOCUMENTS & DESKTOP ---"
foreach ($root in @($docsDir, $deskDir)) {
    if (-not (Test-Path -LiteralPath $root)) { continue }
    foreach ($f in @(Get-ChildItem -LiteralPath $root -Filter "*.mcr" -Recurse -Depth 5 -EA SilentlyContinue)) {
        if ($f.FullName -match '(?i)\\Virtual Machines\\') { continue }
        $sha = ""
        try { $sha = (Get-FileHash -LiteralPath $f.FullName -Algorithm SHA256).Hash.Substring(0, 16) } catch {}
        $head = @(Get-Content -LiteralPath $f.FullName -TotalCount 10 -EA SilentlyContinue)
        $l1 = if ($head.Count -ge 1) { $head[0] } else { "" }
        if ($l1.Length -gt 70) { $l1 = $l1.Substring(0, 70) }
        $clan = ""
        if ($f.Name -match '(?i)Single\s+X-Code') {
            $cl = ($head | Where-Object { $_ -match '^SET CLIPBOARD\s*:' } | Select-Object -Skip 1 -First 1)
            if ($cl) { $clan = " | CLAN=" + $cl }
        }
        Log ("  FILE: {0} | {1} B | {2} | SHA={3} | L1={4}{5}" -f $f.FullName, $f.Length, $f.LastWriteTime.ToString("yyyy-MM-dd HH:mm"), $sha, $l1, $clan)
    }
}

$botDir = Join-Path $docsDir "VMwareBot"
Log "`n--- [3] VMWAREBOT STATUS ---"
if (Test-Path -LiteralPath $botDir) {
    $pongs = @(Get-ChildItem -LiteralPath (Join-Path $botDir "queue\pongs") -Filter "*.pong" -EA SilentlyContinue)
    $batches = @(Get-ChildItem -LiteralPath (Join-Path $botDir "queue\batch_cmds") -Filter "*.batch" -EA SilentlyContinue)
    $vmExe = Join-Path $botDir "VM\VMQueueAgent.exe"
    $vmExeInfo = if (Test-Path -LiteralPath $vmExe) { "$((Get-Item $vmExe).Length) B SHA=$((Get-FileHash $vmExe -Algorithm SHA256).Hash.Substring(0,16))" } else { "MISSING" }
    Log "  PONGS=$($pongs.Count) | BATCH_CMDS=$($batches.Count) | VMQueueAgent=$vmExeInfo"
    $snap = Join-Path $botDir "Host\active_vms_snapshot.txt"
    if (Test-Path -LiteralPath $snap) {
        $sLines = @(Get-Content -LiteralPath $snap -EA SilentlyContinue | Where-Object { $_.Trim() -ne "" })
        Log "  --- active_vms_snapshot.txt ($($sLines.Count) lines, $((Get-Item $snap).LastWriteTime.ToString('yyyy-MM-dd HH:mm:ss'))) ---"
        foreach ($sl in $sLines) { Log "    $sl" }
    } else {
        Log "  active_vms_snapshot.txt TIDAK ADA"
    }
    $ovLog = Join-Path $botDir "Host\open_vm_v8_test.log"
    if (Test-Path -LiteralPath $ovLog) {
        Log "  --- open_vm_v8_test.log (head 25 lines) ---"
        foreach ($ol in (Get-Content -LiteralPath $ovLog -TotalCount 25 -EA SilentlyContinue)) { Log "    $ol" }
    }
}

Log "`n--- [4] RUNNING PROCS & INVENTORY.VMLS ---"
foreach ($pn in @("vmware", "vmware-vmx", "HostSheetBridge", "VMwareWatchdog")) {
    Log "  PROC $pn : count=$((@(Get-Process -Name $pn -EA SilentlyContinue)).Count)"
}

$invPath = Join-Path $appData "VMware\inventory.vmls"
$invVms = @()
if (Test-Path -LiteralPath $invPath) {
    $invLines = [System.IO.File]::ReadAllLines($invPath, [System.Text.Encoding]::Default)
    $byId = @{}
    foreach ($ln in $invLines) {
        if ($ln -match '^\s*(vmlist\d+|folder\d+)\.(\w+)\s*=\s*"([^"]*)"') {
            $k = $Matches[1]; $p = $Matches[2]; $v = $Matches[3]
            if (-not $byId.ContainsKey($k)) { $byId[$k] = @{} }
            $byId[$k][$p] = $v
        }
    }
    $folders = @($byId.Keys | Where-Object { $_ -like 'folder*' } | Sort-Object)
    Log "  INVENTORY FOLDERS ($($folders.Count)):"
    foreach ($fk in $folders) {
        $f = $byId[$fk]
        Log "    $fk | id=$($f['id']) | name=$($f['displayName']) | parent=$($f['parentID'])"
    }
    $vKeys = @($byId.Keys | Where-Object { $_ -like 'vmlist*' } | Sort-Object { if ($_ -match '(\d+)') { [int]$Matches[1] } else { 999 } })
    Log "  INVENTORY VMS ($($vKeys.Count)):"
    foreach ($vk in $vKeys) {
        $v = $byId[$vk]
        $cfg = ([string]$v['config']) -replace '\\\\', '\'
        if ($cfg) { $invVms += $cfg }
        Log "    $vk | parent=$($v['parentID']) | disp=$($v['DisplayName']) | exists=$(Test-Path -LiteralPath $cfg) | cfg=$cfg"
    }
}

Log "`n--- [5] SHARED FOLDER CONFIG SUMMARY ---"
$sfSummary = @{}
foreach ($vp in $invVms) {
    if (-not (Test-Path -LiteralPath $vp)) { continue }
    $sfs = @()
    foreach ($ln in [System.IO.File]::ReadAllLines($vp)) {
        if ($ln -match '^\s*sharedFolder\d+\.(hostPath|guestName|enabled)\s*=\s*"([^"]*)"') { $sfs += $ln.Trim() }
    }
    $sfKey = ($sfs -join " ; ")
    if (-not $sfSummary.ContainsKey($sfKey)) { $sfSummary[$sfKey] = 0 }
    $sfSummary[$sfKey]++
}
foreach ($k in $sfSummary.Keys) {
    Log "  [$($sfSummary[$k]) VMs] $k"
}

Log "`n=== DIAG_BC29_OFF_STATE END ==="
exit 0
