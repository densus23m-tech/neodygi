<#
.SYNOPSIS
    DIAG_CBFIX_INVENTORY_AUDIT.ps1 — 100% Read-Only audit of inventory.vmls folder health + last open_vm_v8_test.log + vmware-ui header
#>
$ErrorActionPreference = "Continue"
function Log([string]$m) { [Console]::WriteLine($m) }

$appData = [Environment]::GetFolderPath("ApplicationData")
$docsDir = [Environment]::GetFolderPath("MyDocuments")
$hostDir = Join-Path $docsDir "VMwareBot\Host"
$invPath = Join-Path $appData "VMware\inventory.vmls"

Log "=== DIAG_CBFIX_INVENTORY_AUDIT ($env:COMPUTERNAME) @ $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') ==="
Log ("RUNNING vmx=" + @(Get-Process -Name "vmware-vmx" -EA SilentlyContinue).Count + " | gui=" + @(Get-Process -Name "vmware" -EA SilentlyContinue).Count)

if (Test-Path -LiteralPath $invPath) {
    $fi = Get-Item -LiteralPath $invPath
    $entries = @{}
    foreach ($raw in [System.IO.File]::ReadAllLines($invPath, [System.Text.Encoding]::Default)) {
        if ($raw -match '^(vmlist\d+)\.([A-Za-z0-9_]+)\s*=\s*"(.*)"\s*$') {
            $id = $Matches[1]; $k = $Matches[2]; $v = $Matches[3]
            if (-not $entries.ContainsKey($id)) { $entries[$id] = @{} }
            $entries[$id][$k] = $v
        }
    }
    $folders = @{}
    $rootCount = 0; $inFolderCount = 0; $invalidCount = 0
    $byFolder = @{}
    foreach ($id in ($entries.Keys | Sort-Object { if ($_ -match '\d+') { [int]$Matches[0] } else { 9999 } })) {
        $p = $entries[$id]
        if ($p["Type"] -eq "2" -or [string]$p["config"] -match '^folder' -or [string]$p["UUID"] -match '^folder:') {
            $folders[[string]$p["ItemID"]] = [string]$p["DisplayName"]
            Log ("  FOLDER: {0} ItemID={1} ParentID={2} Disp='{3}'" -f $id, $p["ItemID"], $p["ParentID"], $p["DisplayName"])
        }
    }
    foreach ($id in ($entries.Keys | Sort-Object { if ($_ -match '\d+') { [int]$Matches[0] } else { 9999 } })) {
        $p = $entries[$id]
        if ($p["Type"] -eq "2" -or [string]$p["config"] -match '^folder' -or [string]$p["UUID"] -match '^folder:') { continue }
        $cfg = [string]$p["config"]; $pid2 = [string]$p["ParentID"]
        if ([string]::IsNullOrWhiteSpace($cfg)) { $invalidCount++; continue }
        if ($pid2 -and $folders.ContainsKey($pid2)) {
            $inFolderCount++
            $fn = $folders[$pid2]
            if (-not $byFolder.ContainsKey($fn)) { $byFolder[$fn] = 0 }
            $byFolder[$fn]++
        } else {
            $rootCount++
        }
    }
    $fSum = (($byFolder.Keys | Sort-Object) | ForEach-Object { "'$_'=$($byFolder[$_])" }) -join ", "
    Log ("  INV_SUMMARY: Size={0}B MTime={1} | Folders={2} ({3}) | InFolderVMs={4} | Root(0)VMs={5} | Invalid={6}" -f $fi.Length, $fi.LastWriteTime.ToString("yyyy-MM-dd HH:mm:ss"), $folders.Count, $fSum, $inFolderCount, $rootCount, $invalidCount)
}

$ovLog = Join-Path $hostDir "open_vm_v8_test.log"
if (Test-Path -LiteralPath $ovLog) {
    Log ("--- open_vm_v8_test.log (MTime=" + (Get-Item -LiteralPath $ovLog).LastWriteTime.ToString("yyyy-MM-dd HH:mm:ss") + ") ---")
    foreach ($ln in (Get-Content -LiteralPath $ovLog -EA SilentlyContinue | Select-Object -First 45)) { Log "  $ln" }
}

# On BC 36 also check current inventory.vmls detail + L1..L47 of vmware-ui-7268 vs vmware-ui-13656
if ($env:COMPUTERNAME -match '832B3TI0FBH') {
    $uDir = Join-Path $env:LOCALAPPDATA "Temp\vmware-Administrator"
    foreach ($fn in @("vmware-ui-13656.log", "vmware-ui-7268.log")) {
        $fp = Join-Path $uDir $fn
        if (Test-Path -LiteralPath $fp) {
            Log "--- $fn L1..L38 ---"
            $fs = New-Object System.IO.FileStream($fp, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
            $sr = New-Object System.IO.StreamReader($fs)
            for ($i = 1; $i -le 38 -and -not $sr.EndOfStream; $i++) { Log ("  L{0}: {1}" -f $i, $sr.ReadLine()) }
            $sr.Close(); $fs.Close()
        }
    }
}

Log "=== END ==="
exit 0
