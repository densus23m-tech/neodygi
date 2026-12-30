<#
.SYNOPSIS
    DIAG_VMNET_DEEP_REG.ps1 — Recursively dumps VMware virtual network service/driver registry
    keys + VMnet8 device instance/driver + vnetlib help/syntax + vminst.log errors
    to compare healthy PC TERNAK 12 vs broken PC TERNAK 14.
#>
$ErrorActionPreference = "SilentlyContinue"
Write-Output "=== HOST: $env:COMPUTERNAME ==="

function Dump-RegTree([string]$rootPath) {
    if (-not (Test-Path $rootPath)) { Write-Output "  [MISSING] $rootPath"; return }
    $keys = @($rootPath) + @(Get-ChildItem -LiteralPath $rootPath -Recurse -EA SilentlyContinue | ForEach-Object { $_.PSPath -replace '^Microsoft\.PowerShell\.Core\\Registry::', '' })
    foreach ($k in $keys) {
        $p = Get-ItemProperty -LiteralPath $k -EA SilentlyContinue
        $kv = @($p.PSObject.Properties | Where-Object { $_.Name -notmatch '^PS' } | ForEach-Object {
            $v = if ($_.Value -is [byte[]]) { "HEX(" + $_.Value.Length + "):" + (($_.Value | Select-Object -First 16 | ForEach-Object { $_.ToString("X2") }) -join '') } else { "$($_.Value)" }
            "$($_.Name)=$v"
        })
        Write-Output "  $k => $($kv -join ' | ')"
    }
}

Write-Output "`n=== [1] VMnetDHCP SERVICE TREE ==="
Dump-RegTree "HKLM:\SYSTEM\CurrentControlSet\Services\VMnetDHCP\Parameters"

Write-Output "`n=== [2] VMware NAT Service TREE ==="
Dump-RegTree "HKLM:\SYSTEM\CurrentControlSet\Services\VMware NAT Service\Parameters"

Write-Output "`n=== [3] VMnetBridge / VMnetuserif / VMnetAdapter PARAMETERS ==="
Dump-RegTree "HKLM:\SYSTEM\CurrentControlSet\Services\VMnetBridge\Parameters"
Dump-RegTree "HKLM:\SYSTEM\CurrentControlSet\Services\VMnetuserif\Parameters"
Dump-RegTree "HKLM:\SYSTEM\CurrentControlSet\Services\VMnetAdapter\Parameters"

Write-Output "`n=== [4] VMnetLib FULL TREE ==="
Dump-RegTree "HKLM:\SOFTWARE\WOW6432Node\VMware, Inc.\VMnetLib"

Write-Output "`n=== [5] DRIVER STATUS & OPEN HANDLES / PORTS ==="
foreach ($d in @("vmnetuserif","vmnetbridge","VMnetAdapter","vmx86","VMnetDHCP","VMware NAT Service")) {
    $q = (sc.exe query $d 2>&1) -join ' '
    if ($q -match 'STATE\s*:\s*\d+\s+(\w+)') { Write-Output "  SC $d => $($Matches[1])" } else { Write-Output "  SC $d => $q" }
}
Get-Process -Name "vmnetdhcp","vmnat" -EA SilentlyContinue | ForEach-Object {
    Write-Output "  PROC: $($_.Name) PID=$($_.Id) WS=$([math]::Round($_.WorkingSet64/1MB,1))MB"
}
# Check UDP sockets owned by vmnetdhcp / vmnat
$pids = @(Get-Process -Name "vmnetdhcp","vmnat" -EA SilentlyContinue | Select-Object -ExpandProperty Id)
if ($pids.Count -gt 0) {
    Get-NetUDPEndpoint -EA SilentlyContinue | Where-Object { $_.OwningProcess -in $pids } | ForEach-Object {
        Write-Output "  UDP: $($_.LocalAddress):$($_.LocalPort) PID=$($_.OwningProcess)"
    }
}

Write-Output "`n=== [6] VNETLIB BINARIES & PNP VMNET DEVICES ==="
Get-ChildItem "C:\Program Files (x86)\VMware\VMware Workstation" -Filter "*vnet*" -EA SilentlyContinue | ForEach-Object {
    Write-Output "  BIN: $($_.Name) ($($_.Length) B)"
}
Get-PnpDevice | Where-Object { $_.FriendlyName -match 'VMware|VMnet' } | ForEach-Object {
    Write-Output "  PNP: $($_.FriendlyName) | Status=$($_.Status) | Problem=$($_.Problem) | ID=$($_.InstanceId)"
}

Write-Output "`n=== [7] LAST VMINST.LOG ERRORS (IF ANY) ==="
$vl = Get-ChildItem "C:\ProgramData\VMware\logs" -Filter "vminst.log*" -EA SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
if ($vl) {
    Write-Output "  VMINST: $($vl.Name)"
    Select-String -LiteralPath $vl.FullName -Pattern "vnet|VMnet|dhcp|nat|fail|error" | Select-Object -Last 20 | ForEach-Object {
        Write-Output "    $($_.Line)"
    }
}
