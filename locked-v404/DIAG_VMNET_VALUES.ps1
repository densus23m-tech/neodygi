<#
.SYNOPSIS
    DIAG_VMNET_VALUES.ps1 — Properly dumps ALL values under VMnetDHCP, NAT, VMnetBridge, VMnetLib
    using Registry:: provider, plus checks live VM 1 VNET log & PB TCP connections.
#>
$ErrorActionPreference = "SilentlyContinue"
Write-Output "=== HOST: $env:COMPUTERNAME ==="

function Dump-Reg([string]$psPath) {
    if (-not (Test-Path -LiteralPath $psPath)) { Write-Output "  [MISSING] $psPath"; return }
    $items = @(Get-Item -LiteralPath $psPath -EA SilentlyContinue) + @(Get-ChildItem -LiteralPath $psPath -Recurse -EA SilentlyContinue)
    foreach ($it in $items) {
        $p = Get-ItemProperty -LiteralPath $it.PSPath -EA SilentlyContinue
        $kv = @($p.PSObject.Properties | Where-Object { $_.Name -notmatch '^PS' } | ForEach-Object {
            $v = if ($_.Value -is [byte[]]) { "HEX:" + (($_.Value | Select-Object -First 16 | ForEach-Object { $_.ToString("X2") }) -join '') } else { "$($_.Value)" }
            "$($_.Name)=$v"
        })
        $short = $it.Name -replace '^HKEY_LOCAL_MACHINE\\', 'HKLM\'
        Write-Output "  $short => $($kv -join ' | ')"
    }
}

Write-Output "`n--- [1] VMnetDHCP ---"
Dump-Reg "HKLM:\SYSTEM\CurrentControlSet\Services\VMnetDHCP\Parameters"
Write-Output "`n--- [2] VMware NAT Service ---"
Dump-Reg "HKLM:\SYSTEM\CurrentControlSet\Services\VMware NAT Service\Parameters"
Write-Output "`n--- [3] VMnetBridge ---"
Dump-Reg "HKLM:\SYSTEM\CurrentControlSet\Services\VMnetBridge\Parameters"
Write-Output "`n--- [4] VMnetLib ---"
Dump-Reg "HKLM:\SOFTWARE\WOW6432Node\VMware, Inc.\VMnetLib"

Write-Output "`n--- [5] LIVE NET & VM1 VNET LOG ---"
$pbTcp = @(Get-NetTCPConnection -State Established -EA SilentlyContinue | Where-Object { $_.RemotePort -in @(39190,39100,39110,40000,40001,40002,40003,40004,40005,40006,40007,40008,40009,40010,39200,39201) }).Count
$vmnatPid = (Get-Process -Name "vmnat" -EA SilentlyContinue | Select-Object -First 1).Id
$vmnatTcp = if ($vmnatPid) { @(Get-NetTCPConnection -OwningProcess $vmnatPid -State Established -EA SilentlyContinue).Count } else { 0 }
Write-Output "  PB_TCP_EST=$pbTcp | vmnat_PID=$vmnatPid | vmnat_TCP_EST=$vmnatTcp"
$vm1Log = "C:\Users\Administrator\Documents\Virtual Machines\VM 1\vmware.log"
if (Test-Path $vm1Log) {
    Get-Content $vm1Log | Where-Object { $_ -match 'VNET:|ethernet0' -and $_ -notmatch '\bDICT\b' } | Select-Object -Last 10 | ForEach-Object { Write-Output "  VM1LOG: $_" }
}
