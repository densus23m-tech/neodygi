<#
.SYNOPSIS
    DIAG_BC24_BC34_INVENTORY_DEEP.ps1 — 100% Read-Only deep inspection of inventory.vmls (BOM, folders, entries, index),
    Golden Backup, vmware-ui logs, open_vm_v8_test.log, and VMX metadata on PC BC 24 & PC BC 34.
#>
$ErrorActionPreference = "Continue"
function Log([string]$m) { [Console]::WriteLine($m) }

$docsDir   = [Environment]::GetFolderPath("MyDocuments")
$appData   = [Environment]::GetFolderPath("ApplicationData")
$hostDir   = Join-Path $docsDir "VMwareBot\Host"
$vmwAppDir = Join-Path $appData "VMware"
$invPath   = Join-Path $vmwAppDir "inventory.vmls"
$ansiEnc   = [System.Text.Encoding]::GetEncoding(1252)

Log "=== DEEP INVENTORY DIAG ($env:COMPUTERNAME) @ $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') ==="

function Inspect-Inv([string]$path, [string]$label) {
    Log "`n--- [$label] $path ---"
    if (-not (Test-Path -LiteralPath $path)) { Log "  NOT FOUND"; return }
    $fi = Get-Item -LiteralPath $path
    $bytes = [System.IO.File]::ReadAllBytes($path)
    $hex = (($bytes | Select-Object -First 16 | ForEach-Object { "{0:X2}" -f $_ }) -join " ")
    $hasBom = ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF)
    Log ("  Size={0}B | Mod={1} | HasUTF8BOM={2} | First16Hex={3}" -f $fi.Length, $fi.LastWriteTime.ToString("yyyy-MM-dd HH:mm:ss"), $hasBom, $hex)
    $lines = [System.IO.File]::ReadAllLines($path, $ansiEnc)
    $entries = @{}
    $idxCount = 0; $idxDeclared = ""
    foreach ($raw in $lines) {
        if ($raw -match '^(vmlist\d+)\.([A-Za-z0-9_]+)\s*=\s*"(.*)"\s*$') {
            $id = $Matches[1]; $k = $Matches[2]; $v = $Matches[3]
            if (-not $entries.ContainsKey($id)) { $entries[$id] = @{} }
            $entries[$id][$k] = $v
        }
        elseif ($raw -match '^index\d+\.id\s*=') { $idxCount++ }
        elseif ($raw -match '^index\.count\s*=\s*"(.*)"') { $idxDeclared = $Matches[1] }
    }
    $folders = @{}
    foreach ($id in ($entries.Keys | Sort-Object { if ($_ -match '\d+') { [int]$Matches[0] } else { 9999 } })) {
        $p = $entries[$id]
        if ($p["Type"] -eq "2" -or [string]$p["config"] -match '^folder' -or [string]$p["UUID"] -match '^folder:') {
            $folders[[string]$p["ItemID"]] = [string]$p["DisplayName"]
            Log ("  FOLDER: {0} ItemID={1} ParentID={2} Disp='{3}' UUID='{4}'" -f $id, $p["ItemID"], $p["ParentID"], $p["DisplayName"], $p["UUID"])
        }
    }
    $byFolder = @{}; $rootList = @(); $inFld = 0; $invalid = 0
    foreach ($id in ($entries.Keys | Sort-Object { if ($_ -match '\d+') { [int]$Matches[0] } else { 9999 } })) {
        $p = $entries[$id]
        if ($p["Type"] -eq "2" -or [string]$p["config"] -match '^folder' -or [string]$p["UUID"] -match '^folder:') { continue }
        $cfg = [string]$p["config"]; $pid2 = [string]$p["ParentID"]; $dn = [string]$p["DisplayName"]
        if ([string]::IsNullOrWhiteSpace($cfg)) { $invalid++; continue }
        $exists = Test-Path -LiteralPath $cfg
        if ($pid2 -and $folders.ContainsKey($pid2)) {
            $inFld++
            $fn = $folders[$pid2]
            if (-not $byFolder.ContainsKey($fn)) { $byFolder[$fn] = @() }
            $byFolder[$fn] += "$dn(ex=$exists)"
        } else {
            $rootList += "$dn(pid=$pid2,ex=$exists)"
        }
    }
    Log ("  SUMMARY: Lines={0} | Folders={1} | InFolderVMs={2} | RootVMs={3} | Invalid={4} | IndexIds={5} | IndexCount='{6}'" -f $lines.Count, $folders.Count, $inFld, $rootList.Count, $invalid, $idxCount, $idxDeclared)
    foreach ($fk in ($byFolder.Keys | Sort-Object)) {
        Log ("  FOLDER '{0}' ({1}): {2}" -f $fk, $byFolder[$fk].Count, ($byFolder[$fk] -join ", "))
    }
    if ($rootList.Count -gt 0) {
        Log ("  ROOT VMs ({0}): {1}" -f $rootList.Count, ($rootList -join ", "))
    }
    Log "  FIRST 12 LINES:"
    for ($i = 0; $i -lt [Math]::Min(12, $lines.Count); $i++) { Log ("    L{0}: {1}" -f ($i+1), $lines[$i]) }
    Log "  LAST 12 LINES:"
    for ($i = [Math]::Max(0, $lines.Count - 12); $i -lt $lines.Count; $i++) { Log ("    L{0}: {1}" -f ($i+1), $lines[$i]) }
}

Inspect-Inv $invPath "CURRENT inventory.vmls"
Inspect-Inv (Join-Path $hostDir "inventory_golden.vmls") "GOLDEN inventory_golden.vmls"

Log "`n--- [BACKUP / RELATED FILES IN APPDATA\VMWARE & HOSTDIR] ---"
Get-ChildItem -LiteralPath $vmwAppDir -Force -EA SilentlyContinue | Sort-Object LastWriteTime -Descending | ForEach-Object {
    Log ("  APPDATA: {0,-38} {1,9}B  {2}" -f $_.Name, $_.Length, $_.LastWriteTime.ToString("yyyy-MM-dd HH:mm:ss"))
}
Get-ChildItem -LiteralPath $hostDir -Force -EA SilentlyContinue | Where-Object { $_.Name -match 'inv|open_vm|folder|golden|vmls|backup|repair' } | Sort-Object LastWriteTime -Descending | ForEach-Object {
    Log ("  HOSTDIR: {0,-38} {1,9}B  {2}" -f $_.Name, $_.Length, $_.LastWriteTime.ToString("yyyy-MM-dd HH:mm:ss"))
}
# Check OPEN_VM_V85.ps1 version in HostDir
$ovPs1 = Join-Path $hostDir "OPEN_VM_V85.ps1"
if (Test-Path -LiteralPath $ovPs1) {
    $ovHead = (Get-Content -LiteralPath $ovPs1 -TotalCount 15 -EA SilentlyContinue) -join " | "
    $ovFi = Get-Item -LiteralPath $ovPs1
    Log ("  OPEN_VM_V85.ps1: Size={0}B Mod={1} Head={2}" -f $ovFi.Length, $ovFi.LastWriteTime.ToString("yyyy-MM-dd HH:mm:ss"), $ovHead.Substring(0, [Math]::Min(200, $ovHead.Length)))
}

Log "`n--- [FULL open_vm_v8_test.log (HEAD 80 + TAIL 40)] ---"
$ovLog = Join-Path $hostDir "open_vm_v8_test.log"
if (Test-Path -LiteralPath $ovLog) {
    $allL = @(Get-Content -LiteralPath $ovLog -EA SilentlyContinue)
    Log "  TotalLines=$($allL.Count) Mod=$((Get-Item -LiteralPath $ovLog).LastWriteTime.ToString('yyyy-MM-dd HH:mm:ss'))"
    foreach ($ln in ($allL | Select-Object -First 80)) { Log "  $ln" }
    if ($allL.Count -gt 80) {
        Log "  ... [TAIL] ..."
        foreach ($ln in ($allL | Select-Object -Last 40)) { Log "  $ln" }
    }
}

Log "`n--- [VMWARE-UI LOGS (LATEST 4)] ---"
$tmpVmw = Join-Path $env:LOCALAPPDATA "Temp\vmware-$env:USERNAME"
if (Test-Path -LiteralPath $tmpVmw) {
    $uiLogs = @(Get-ChildItem -LiteralPath $tmpVmw -Filter "vmware-ui-*.log" -EA SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 4)
    foreach ($ul in $uiLogs) {
        Log ("  === {0} ({1}B, Mod={2}) ===" -f $ul.Name, $ul.Length, $ul.LastWriteTime.ToString("yyyy-MM-dd HH:mm:ss"))
        try {
            $fs = New-Object System.IO.FileStream($ul.FullName, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
            $sr = New-Object System.IO.StreamReader($fs)
            $content = $sr.ReadToEnd()
            $sr.Close(); $fs.Close()
            $ls = $content -split "`r?`n"
            Log ("    TotalLines={0}" -f $ls.Count)
            foreach ($x in ($ls | Select-Object -First 20)) { Log "    H: $x" }
            $hits = @($ls | Where-Object { $_ -match '(?i)inventory|vmls|corrupt|parse|syntax|error|warn|fail|folder|encoding|bom' } | Select-Object -First 35)
            foreach ($h in $hits) { Log "    M: $h" }
        } catch { Log "    READ_ERR: $_" }
    }
} else { Log "  Temp dir not found: $tmpVmw" }

Log "`n--- [ALL .VMX ON DISK: SLOT + UUID + MODTIME] ---"
$vmRoot = Join-Path $docsDir "Virtual Machines"
if (Test-Path -LiteralPath $vmRoot) {
    $vmxs = @(Get-ChildItem -LiteralPath $vmRoot -Filter "*.vmx" -File -Recurse -Depth 2 -EA SilentlyContinue | Where-Object { $_.Extension -ieq ".vmx" } | Sort-Object FullName)
    foreach ($f in $vmxs) {
        $disp = ""; $uuid = ""; $mem = ""; $vram = ""
        foreach ($ln in [System.IO.File]::ReadAllLines($f.FullName, $ansiEnc)) {
            if ($ln -match '^\s*displayName\s*=\s*"([^"]*)"') { $disp = $Matches[1] }
            elseif ($ln -match '^\s*uuid\.bios\s*=\s*"([^"]*)"') { $uuid = $Matches[1] }
            elseif ($ln -match '^\s*memsize\s*=\s*"([^"]*)"') { $mem = $Matches[1] }
            elseif ($ln -match '^\s*svga\.vramSize\s*=\s*"([^"]*)"') { $vram = $Matches[1] }
        }
        $dirNm = Split-Path -Leaf (Split-Path -Parent $f.FullName)
        Log ("  {0,-8} | Disp='{1,-22}' | UUID='{2}' | Mem={3} | Mod={4}" -f $dirNm, $disp, $uuid, $mem, $f.LastWriteTime.ToString("MM-dd HH:mm"))
    }
}

Log "`n--- [CHECK VMWARE.EXE WINDOW RECT / VISIBILITY & INTERACTIVE PS] ---"
Add-Type @"
using System;
using System.Runtime.InteropServices;
using System.Text;
public class WinProbe {
    [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr h);
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
    [StructLayout(LayoutKind.Sequential)] public struct RECT { public int L, T, R, B; }
}
"@
foreach ($gp in @(Get-Process -Name "vmware","powershell" -EA SilentlyContinue)) {
    if ($gp.MainWindowHandle -ne [IntPtr]::Zero) {
        $r = New-Object WinProbe+RECT
        $null = [WinProbe]::GetWindowRect($gp.MainWindowHandle, [ref]$r)
        Log ("  WIN {0} PID={1} Title='{2}' Vis={3} Iconic={4} Rect=({5},{6},{7},{8})" -f $gp.ProcessName, $gp.Id, $gp.MainWindowTitle, [WinProbe]::IsWindowVisible($gp.MainWindowHandle), [WinProbe]::IsIconic($gp.MainWindowHandle), $r.L, $r.T, $r.R, $r.B)
    }
}

Log "=== DEEP DIAG DONE ==="
exit 0
