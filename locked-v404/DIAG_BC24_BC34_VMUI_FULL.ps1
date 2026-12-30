<#
.SYNOPSIS
    DIAG_BC24_BC34_VMUI_FULL.ps1 — 100% Read-Only: dump full latest vmware-ui log (skipping FileCreateDirectoryRetry noise),
    full preferences.ini, invalid entries in inventory.vmls, VMware services, and UI Automation tree of vmware.exe.
#>
$ErrorActionPreference = "Continue"
function Log([string]$m) { [Console]::WriteLine($m) }

$appData = [Environment]::GetFolderPath("ApplicationData")
$vmwAppDir = Join-Path $appData "VMware"
$invPath = Join-Path $vmwAppDir "inventory.vmls"
$prefPath = Join-Path $vmwAppDir "preferences.ini"
$ansiEnc = [System.Text.Encoding]::GetEncoding(1252)

Log "=== VMUI FULL DIAG ($env:COMPUTERNAME) @ $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') ==="

Log "`n--- [1] VMWARE SERVICES ---"
Get-Service -Name "*VMware*","*VMAuthd*","*VMUSB*","*VMnet*" -EA SilentlyContinue | ForEach-Object {
    Log ("  SVC: {0,-25} Status={1,-10} StartType={2}" -f $_.Name, $_.Status, $_.StartType)
}

Log "`n--- [2] LATEST VMWARE-UI LOG (ALL NON-NOISE LINES) ---"
$tmpVmw = Join-Path $env:LOCALAPPDATA "Temp\vmware-$env:USERNAME"
if (Test-Path -LiteralPath $tmpVmw) {
    $ul = Get-ChildItem -LiteralPath $tmpVmw -Filter "vmware-ui-*.log" -EA SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if ($ul) {
        Log ("  FILE: {0} ({1}B, Mod={2})" -f $ul.Name, $ul.Length, $ul.LastWriteTime.ToString("yyyy-MM-dd HH:mm:ss"))
        $fs = New-Object System.IO.FileStream($ul.FullName, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
        $sr = New-Object System.IO.StreamReader($fs)
        $all = ($sr.ReadToEnd()) -split "`r?`n"
        $sr.Close(); $fs.Close()
        $clean = @($all | Where-Object { $_ -and ($_ -notmatch 'FileCreateDirectoryRetry: Non-retriable error encountered') })
        Log ("  TotalLines=$($all.Count) | NonNoiseLines=$($clean.Count)")
        if ($clean.Count -le 120) {
            foreach ($l in $clean) { Log "  $l" }
        } else {
            Log "  --- FIRST 50 ---"
            foreach ($l in ($clean | Select-Object -First 50)) { Log "  $l" }
            Log "  --- LAST 70 ---"
            foreach ($l in ($clean | Select-Object -Last 70)) { Log "  $l" }
        }
    }
}

Log "`n--- [3] INVENTORY.VMLS ANOMALIES / INVALID / NON-STANDARD LINES ---"
if (Test-Path -LiteralPath $invPath) {
    $lines = [System.IO.File]::ReadAllLines($invPath, $ansiEnc)
    $entries = @{}
    $order = New-Object 'System.Collections.Generic.List[string]'
    foreach ($ln in $lines) {
        if ($ln -match '^(vmlist\d+)\.([A-Za-z0-9_]+)\s*=\s*"(.*)"\s*$') {
            $id = $Matches[1]; $k = $Matches[2]; $v = $Matches[3]
            if (-not $entries.ContainsKey($id)) { $entries[$id] = @{}; $order.Add($id) }
            $entries[$id][$k] = $v
        }
    }
    foreach ($id in $order) {
        $p = $entries[$id]
        $cfg = [string]$p["config"]
        $typ = [string]$p["Type"]
        $pid2 = [string]$p["ParentID"]
        $dn = [string]$p["DisplayName"]
        if ([string]::IsNullOrWhiteSpace($cfg) -or $typ -eq "2" -or $cfg -match '^folder') {
            $kv = (($p.Keys | Sort-Object) | ForEach-Object { "$_='$($p[$_])'" }) -join "; "
            Log ("  SPEC {0}: {1}" -f $id, $kv)
        }
    }
    # Check duplicate ItemIDs or duplicate SeqIDs or duplicate paths or broken ParentIDs
    $itemIds = @{}; $folderIds = @{}
    foreach ($id in $order) {
        $p = $entries[$id]
        if ($p["Type"] -eq "2" -or [string]$p["config"] -match '^folder') { $folderIds[[string]$p["ItemID"]] = $id }
        $iid = [string]$p["ItemID"]
        if ($iid) {
            if ($itemIds.ContainsKey($iid)) { Log "  DUP_ITEMID: $iid in $($itemIds[$iid]) and $id" }
            else { $itemIds[$iid] = $id }
        }
    }
    foreach ($id in $order) {
        $p = $entries[$id]
        $pid2 = [string]$p["ParentID"]
        if ($pid2 -and $pid2 -ne "0" -and (-not $folderIds.ContainsKey($pid2))) {
            Log "  ORPHAN_PARENT: $id DisplayName='$($p['DisplayName'])' ParentID=$pid2"
        }
    }
}

Log "`n--- [4] PREFERENCES.INI (ALL LINES) ---"
if (Test-Path -LiteralPath $prefPath) {
    $pl = [System.IO.File]::ReadAllLines($prefPath, $ansiEnc)
    Log "  TotalLines=$($pl.Count)"
    foreach ($l in $pl) { Log "  PREF: $l" }
}

Log "`n--- [5] UI AUTOMATION TREE OF VMWARE.EXE WINDOWS (READ-ONLY) ---"
try {
    Add-Type -AssemblyName UIAutomationClient
    Add-Type -AssemblyName UIAutomationTypes
    $guiProcs = @(Get-Process -Name "vmware" -EA SilentlyContinue)
    foreach ($gp in $guiProcs) {
        Log ("  VMWARE PID={0} HWND={1} Title='{2}'" -f $gp.Id, $gp.MainWindowHandle, $gp.MainWindowTitle)
        if ($gp.MainWindowHandle -eq [IntPtr]::Zero) { continue }
        $rootEl = [System.Windows.Automation.AutomationElement]::FromHandle($gp.MainWindowHandle)
        if (-not $rootEl) { continue }
        $tabCond = New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::ControlTypeProperty, [System.Windows.Automation.ControlType]::TabItem)
        $tabs = $rootEl.FindAll([System.Windows.Automation.TreeScope]::Descendants, $tabCond)
        $tabNames = @(); foreach ($t in $tabs) { $tabNames += $t.Current.Name }
        Log ("    TABS ($($tabNames.Count)): " + ($tabNames -join " | "))

        $treeCond = New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::ControlTypeProperty, [System.Windows.Automation.ControlType]::TreeItem)
        $trees = $rootEl.FindAll([System.Windows.Automation.TreeScope]::Descendants, $treeCond)
        $treeNames = @(); foreach ($ti in $trees) { $treeNames += $ti.Current.Name }
        Log ("    TREE_ITEMS ($($treeNames.Count)): " + (($treeNames | Select-Object -First 45) -join " | "))

        $listCond = New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::ControlTypeProperty, [System.Windows.Automation.ControlType]::ListItem)
        $lists = $rootEl.FindAll([System.Windows.Automation.TreeScope]::Descendants, $listCond)
        $listNames = @(); foreach ($li in $lists) { $listNames += $li.Current.Name }
        Log ("    LIST_ITEMS ($($listNames.Count)): " + (($listNames | Select-Object -First 45) -join " | "))
    }
} catch { Log "  UIA_ERR: $_" }

Log "`n--- [6] RECENT FILES IN C:\Users\Administrator\Desktop & AppData\Roaming\VMware ACL ---"
Get-ChildItem "C:\Users\Administrator\Desktop" -EA SilentlyContinue | Select-Object Name, Length, LastWriteTime | ForEach-Object {
    Log ("  DESK: {0} ({1}B, {2})" -f $_.Name, $_.Length, $_.LastWriteTime)
}
try {
    $acl = Get-Acl -LiteralPath $invPath
    Log ("  INV_ACL Owner=$($acl.Owner) ReadOnly=$((Get-Item -LiteralPath $invPath).IsReadOnly)")
} catch {}

Log "=== VMUI FULL DIAG DONE ==="
exit 0
