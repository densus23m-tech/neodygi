<#
.SYNOPSIS
    DIAG_BC23_DIFF_VMLS.ps1 — 100% Read-Only: inspect inventory_corrupt_20261230_112237.vmls vs current inventory.vmls on PC BC 23.
#>
$ErrorActionPreference = "Continue"
$ansi = [System.Text.Encoding]::GetEncoding(1252)
$corrupt = "C:\Users\Administrator\Documents\VMwareBot\Host\inventory_corrupt_20261230_112237.vmls"
$current = "C:\Users\Administrator\AppData\Roaming\VMware\inventory.vmls"

Write-Output "=== CORRUPT (23911B) HEAD 35 + SPECIAL + TAIL 25 ==="
if (Test-Path -LiteralPath $corrupt) {
    $cl = [System.IO.File]::ReadAllLines($corrupt, $ansi)
    Write-Output "TOTAL_LINES=$($cl.Count)"
    Write-Output "--- HEAD 35 ---"
    $cl | Select-Object -First 35 | ForEach-Object { Write-Output "  $_" }
    Write-Output "--- VMLIST KEYS SUMMARY ---"
    $keys = New-Object 'System.Collections.Generic.List[string]'
    $seen = @{}
    foreach ($l in $cl) {
        if ($l -match '^(vmlist\d+)\.config\s*=\s*"(.*)"') {
            $keys.Add("$($Matches[1])='$($Matches[2])'")
        }
    }
    Write-Output ("  CONFIGS ($($keys.Count)): " + ($keys -join " | "))
    Write-Output "--- TAIL 25 ---"
    $cl | Select-Object -Last 25 | ForEach-Object { Write-Output "  $_" }
}
Write-Output "`n=== CURRENT (15253B) VMLIST KEYS SUMMARY ==="
if (Test-Path -LiteralPath $current) {
    $cl2 = [System.IO.File]::ReadAllLines($current, $ansi)
    Write-Output "TOTAL_LINES=$($cl2.Count)"
    $keys2 = New-Object 'System.Collections.Generic.List[string]'
    foreach ($l in $cl2) {
        if ($l -match '^(vmlist\d+)\.config\s*=\s*"(.*)"') {
            $keys2.Add("$($Matches[1])='$($Matches[2])'")
        }
    }
    Write-Output ("  CONFIGS ($($keys2.Count)): " + ($keys2 -join " | "))
}
