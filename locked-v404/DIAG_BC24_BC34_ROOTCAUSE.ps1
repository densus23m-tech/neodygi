<#
.SYNOPSIS
    DIAG_BC24_BC34_ROOTCAUSE.ps1 — Forensic check of full inventory.vmls (BC 34), VMware Registry/hostd,
    recent user actions / PS history (BC 24), and restore minimized vmware.exe window on BC 24 so screenshot can inspect it.
#>
$ErrorActionPreference = "Continue"
function Log([string]$m) { [Console]::WriteLine($m) }

$appData = [Environment]::GetFolderPath("ApplicationData")
$docsDir = [Environment]::GetFolderPath("MyDocuments")
$invPath = Join-Path $appData "VMware\inventory.vmls"
$ansiEnc = [System.Text.Encoding]::GetEncoding(1252)

Log "=== ROOTCAUSE DIAG ($env:COMPUTERNAME) @ $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') ==="

Log "`n--- [1] VMWARE REGISTRY (HKCU) ---"
foreach ($rk in @(
    "HKCU:\Software\VMware, Inc.\VMware Workstation",
    "HKCU:\Software\VMware, Inc.\VMware Workstation\Preferences",
    "HKCU:\Software\VMware, Inc.\VMware Workstation\WindowState"
)) {
    if (Test-Path $rk) {
        Log "  KEY: $rk"
        Get-ItemProperty -Path $rk -EA SilentlyContinue | Format-List | Out-String | ForEach-Object {
            foreach ($l in ($_ -split "`r?`n")) { if ($l.Trim()) { Log "    $l" } }
        }
    }
}

Log "`n--- [2] C:\ProgramData\VMware\hostd\vmInventory.xml ---"
$hostdInv = "C:\ProgramData\VMware\hostd\vmInventory.xml"
if (Test-Path -LiteralPath $hostdInv) {
    Get-Content -LiteralPath $hostdInv -TotalCount 40 | ForEach-Object { Log "  $_" }
} else { Log "  NOT FOUND" }

Log "`n--- [3] RECENTLY MODIFIED FILES IN APPDATA\VMWARE & DOCUMENTS\VMWAREBOT (LAST 3H) ---"
$cut = (Get-Date).AddHours(-3)
foreach ($d in @((Join-Path $appData "VMware"), (Join-Path $docsDir "VMwareBot"))) {
    if (Test-Path $d) {
        Get-ChildItem -LiteralPath $d -Recurse -File -EA SilentlyContinue | Where-Object { $_.LastWriteTime -ge $cut } | Sort-Object LastWriteTime -Descending | Select-Object -First 25 | ForEach-Object {
            Log ("  MOD {0} | {1,9}B | {2}" -f $_.LastWriteTime.ToString("HH:mm:ss"), $_.Length, $_.FullName)
        }
    }
}

Log "`n--- [4] INTERACTIVE PS & DXDIAG PROCESS CREATION TIME + PS HISTORY ---"
Get-CimInstance Win32_Process | Where-Object { $_.Name -match 'powershell|dxdiag|cmd|AnyDesk|RustDesk|TeamViewer|mstsc' } | ForEach-Object {
    Log ("  PROC PID={0} PPID={1} NAME={2} START={3} CMD={4}" -f $_.ProcessId, $_.ParentProcessId, $_.Name, $_.CreationDate, $_.CommandLine)
}
$psHist = Join-Path $appData "Microsoft\Windows\PowerShell\PSReadLine\ConsoleHost_history.txt"
if (Test-Path -LiteralPath $psHist) {
    Log "  PS_HISTORY (tail 15, Mod=$((Get-Item -LiteralPath $psHist).LastWriteTime)):"
    Get-Content -LiteralPath $psHist -Tail 15 -EA SilentlyContinue | ForEach-Object { Log "    HIST: $_" }
}

Log "`n--- [5] CHECK RDP / ANYDESK / RUSTDESK / USER SESSIONS ---"
try { quser 2>&1 | ForEach-Object { Log "  QUSER: $_" } } catch {}

if ($env:COMPUTERNAME -eq "WIN-L3EMUR31GFA") {
    Log "`n--- [6-BC34] FULL INVENTORY.VMLS (ALL LINES) ---"
    if (Test-Path -LiteralPath $invPath) {
        $lines = [System.IO.File]::ReadAllLines($invPath, $ansiEnc)
        Log "  TOTAL_LINES=$($lines.Count)"
        # Check for any unusual chars, non-ASCII, duplicate keys, or invalid syntax
        $lineNo = 0
        foreach ($ln in $lines) {
            $lineNo++
            if ($ln -match '^\s*vmlist(\d+)\.(config|DisplayName|ParentID|ItemID|SeqID|Type|Expanded|UUID)\s*=') {
                Log ("  L{0:D3}: {1}" -f $lineNo, $ln)
            } elseif ($ln -notmatch '^\s*vmlist\d+\.(IsFavorite|IsClone|CfgVersion|State|IsCfgPathNormalized)\s*=') {
                Log ("  L{0:D3} [OTHER]: {1}" -f $lineNo, $ln)
            }
        }
    }
    Log "`n--- [6b-BC34] CHECK BRIDGE.LOG AROUND 11:30 - 11:42 ---"
    $br = Join-Path $docsDir "VMwareBot\Host\bridge.log"
    if (Test-Path $br) {
        Select-String -LiteralPath $br -Pattern '2026-12-30 11:(3[0-9]|4[0-2])' | Select-Object -Last 60 | ForEach-Object { Log "  $($_.Line)" }
    }
} else {
    Log "`n--- [6-BC24] UN-MINIMIZE VMWARE.EXE WINDOW (0 VM RESTART) & CHECK BRIDGE.LOG ---"
    Add-Type @"
using System;
using System.Runtime.InteropServices;
public class WinShow {
    [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int nCmdShow);
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
    [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr h);
}
"@
    $gp = Get-Process -Name "vmware" -EA SilentlyContinue | Select-Object -First 1
    if ($gp -and $gp.MainWindowHandle -ne [IntPtr]::Zero) {
        $wasIconic = [WinShow]::IsIconic($gp.MainWindowHandle)
        Log "  VMware PID=$($gp.Id) HWND=$($gp.MainWindowHandle) WasIconic=$wasIconic"
        if ($wasIconic) {
            $null = [WinShow]::ShowWindow($gp.MainWindowHandle, 9) # SW_RESTORE
            Start-Sleep -Milliseconds 600
            $null = [WinShow]::SetForegroundWindow($gp.MainWindowHandle)
            Log "  Restored vmware.exe window to foreground (0 VM touched)."
        }
    }
    $br = Join-Path $docsDir "VMwareBot\Host\bridge.log"
    if (Test-Path $br) {
        Select-String -LiteralPath $br -Pattern '2026-12-30 11:(2[0-9]|3[0-9]|4[0-5])' | Select-Object -Last 40 | ForEach-Object { Log "  $($_.Line)" }
    }
}

Log "=== ROOTCAUSE DIAG DONE ==="
exit 0
