<#
.SYNOPSIS
    DIAG_VMNET_COMPARE.ps1 — Read-only deep VMware virtual network diagnostic
    (non-DICT vmware.log ethernet0/VNET lines, ProgramData\VMware configs, VMnetLib registry,
     VMnetDHCP/NAT service ImagePath + EventLog errors, vnetlib temp logs, VMnet8 bindings).
#>
$ErrorActionPreference = "SilentlyContinue"
$vmrun = "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe"

function RunProc([string]$exe, [string]$a, [int]$ms = 12000) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $exe; $psi.Arguments = $a
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $p = [System.Diagnostics.Process]::Start($psi)
    $ot = $p.StandardOutput.ReadToEndAsync(); $et = $p.StandardError.ReadToEndAsync()
    $ok = $p.WaitForExit($ms); if (-not $ok) { try { $p.Kill() } catch {} }
    $ec = if ($ok) { $p.ExitCode } else { -99 }
    $msg = if ($ok) { ($ot.GetAwaiter().GetResult() + "`n" + $et.GetAwaiter().GetResult()).Trim() } else { "TIMEOUT($ms)" }
    try { $p.Dispose() } catch {}
    return [PSCustomObject]@{ ec = $ec; msg = $msg }
}

$id = [Security.Principal.WindowsIdentity]::GetCurrent()
$pr = New-Object Security.Principal.WindowsPrincipal($id)
$isAdmin = $pr.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
Write-Output "=== HOST: $env:COMPUTERNAME | User=$($id.Name) | IsAdmin=$isAdmin ==="

Write-Output "`n=== [1] VM 1 VMX ETHERNET0 + NON-DICT VMWARE.LOG ==="
$lr = RunProc $vmrun "list" 10000
$vmxs = @($lr.msg -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ -match '\.vmx$' -and (Test-Path -LiteralPath $_) })
$vm1 = $vmxs | Where-Object { [System.IO.Path]::GetFileNameWithoutExtension($_) -eq "VM 1" } | Select-Object -First 1
if (-not $vm1 -and $vmxs.Count -gt 0) { $vm1 = $vmxs[0] }
Write-Output "  RunningVMs=$($vmxs.Count) | SampleVM=$vm1"
if ($vm1) {
    Select-String -LiteralPath $vm1 -Pattern "ethernet0" | ForEach-Object { Write-Output "  VMX: $($_.Line)" }
    $lp = Join-Path (Split-Path -Parent $vm1) "vmware.log"
    if (Test-Path $lp) {
        Get-Content -LiteralPath $lp | Where-Object {
            $_ -notmatch '\bDICT\b' -and $_ -match 'ethernet0|VNET|vnet|vmnet|E1000|e1000|NAT|DHCP|link|Could not connect|Cannot connect|disconnect'
        } | Select-Object -First 35 | ForEach-Object { Write-Output "  LOG: $_" }
    }
}

Write-Output "`n=== [2] C:\ProgramData\VMware FILES & CONFIG CONTENTS ==="
Get-ChildItem "C:\ProgramData\VMware" -Recurse -Depth 1 -EA SilentlyContinue | ForEach-Object {
    Write-Output "  $($_.FullName) [Dir=$($_.PSIsContainer), Size=$($_.Length)]"
}
foreach ($cf in @("C:\ProgramData\VMware\vmnetdhcp.conf", "C:\ProgramData\VMware\vmnetnat.conf", "C:\ProgramData\VMware\netmap.conf")) {
    if (Test-Path $cf) {
        Write-Output "  --- CONTENT $cf ---"
        Get-Content $cf -TotalCount 35 | ForEach-Object { Write-Output "    $_" }
    } else {
        Write-Output "  MISSING: $cf"
    }
}

Write-Output "`n=== [3] REGISTRY VMnetLib & SERVICES ==="
foreach ($rk in @(
    "HKLM:\SOFTWARE\WOW6432Node\VMware, Inc.\VMnetLib\VMnetConfig",
    "HKLM:\SOFTWARE\WOW6432Node\VMware, Inc.\VMnetLib\VMnetConfig\vmnet0",
    "HKLM:\SOFTWARE\WOW6432Node\VMware, Inc.\VMnetLib\VMnetConfig\vmnet1",
    "HKLM:\SOFTWARE\WOW6432Node\VMware, Inc.\VMnetLib\VMnetConfig\vmnet8",
    "HKLM:\SOFTWARE\WOW6432Node\VMware, Inc.\VMnetLib\VMnetConfig\vmnet8\DHCP",
    "HKLM:\SOFTWARE\WOW6432Node\VMware, Inc.\VMnetLib\VMnetConfig\vmnet8\NAT",
    "HKLM:\SOFTWARE\VMware, Inc.\VMnetLib\VMnetConfig\vmnet8"
)) {
    if (Test-Path $rk) {
        $props = Get-ItemProperty -LiteralPath $rk
        $kv = @($props.PSObject.Properties | Where-Object { $_.Name -notmatch '^PS' } | ForEach-Object { "$($_.Name)=$($_.Value)" })
        Write-Output "  REG $rk => $($kv -join ' | ')"
    } else {
        Write-Output "  REG MISSING: $rk"
    }
}
foreach ($sk in @(
    "HKLM:\SYSTEM\CurrentControlSet\Services\VMnetDHCP",
    "HKLM:\SYSTEM\CurrentControlSet\Services\VMnetDHCP\Parameters",
    "HKLM:\SYSTEM\CurrentControlSet\Services\VMware NAT Service",
    "HKLM:\SYSTEM\CurrentControlSet\Services\VMware NAT Service\Parameters",
    "HKLM:\SYSTEM\CurrentControlSet\Services\VMnetuserif",
    "HKLM:\SYSTEM\CurrentControlSet\Services\VMnetBridge",
    "HKLM:\SYSTEM\CurrentControlSet\Services\VMnetAdapter"
)) {
    if (Test-Path $sk) {
        $p = Get-ItemProperty -LiteralPath $sk
        $kv = @($p.PSObject.Properties | Where-Object { $_.Name -in @('ImagePath','Start','DisplayName','ConfFile','ErrorControl','Type') } | ForEach-Object { "$($_.Name)=$($_.Value)" })
        Write-Output "  SVC $sk => $($kv -join ' | ')"
    }
}
foreach ($bin in @("C:\Windows\System32\vmnetdhcp.exe", "C:\Windows\System32\vmnat.exe", "C:\Windows\SysWOW64\vmnetdhcp.exe", "C:\Windows\SysWOW64\vmnat.exe")) {
    if (Test-Path $bin) {
        $fi = Get-Item $bin
        Write-Output "  BIN OK: $bin ($($fi.Length) B)"
    }
}

Write-Output "`n=== [4] VMNET8 ADAPTER & BINDINGS ==="
Get-NetAdapter | Where-Object { $_.Name -match 'VMnet|Ethernet' } | ForEach-Object {
    Write-Output "  ADAPTER: $($_.Name) | Status=$($_.Status) | Mac=$($_.MacAddress) | Desc=$($_.InterfaceDescription)"
}
Get-NetIPAddress -InterfaceAlias "*VMnet*" -AddressFamily IPv4 -EA SilentlyContinue | ForEach-Object {
    Write-Output "  IPv4: $($_.InterfaceAlias) = $($_.IPAddress)/$($_.PrefixLength) (Origin=$($_.PrefixOrigin))"
}
Get-NetAdapterBinding -Name "*VMnet8*" -EA SilentlyContinue | ForEach-Object {
    Write-Output "  BIND VMnet8: $($_.ComponentID) ($($_.DisplayName)) Enabled=$($_.Enabled)"
}

Write-Output "`n=== [5] EVENT LOG ERRORS (VMnet / VMware / DHCP / NAT) ==="
$since = (Get-Date).AddHours(-3)
foreach ($ln in @("System", "Application")) {
    Get-WinEvent -FilterHashtable @{ LogName = $ln; StartTime = $since } -MaxEvents 200 -EA SilentlyContinue |
        Where-Object { $_.ProviderName -match 'VMnet|VMware|Service Control|vmnat|vmnet' -or $_.Message -match 'VMnet|vmnet|vmnat|VMware' } |
        Select-Object -First 12 | ForEach-Object {
            $m1 = ($_.Message -replace '\r?\n', ' ').Trim()
            if ($m1.Length -gt 220) { $m1 = $m1.Substring(0, 220) + "..." }
            Write-Output "  [$ln][$($_.TimeCreated.ToString('HH:mm:ss'))][$($_.ProviderName)] $m1"
        }
}

Write-Output "`n=== [6] VNETLIB TEMP LOGS ==="
foreach ($td in @($env:TEMP, "C:\Windows\Temp")) {
    Get-ChildItem $td -Filter "*vnet*" -EA SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 2 | ForEach-Object {
        Write-Output "  TMPLOG: $($_.FullName) ($($_.Length) B, $($_.LastWriteTime))"
        Get-Content $_.FullName -Tail 20 | ForEach-Object { Write-Output "    $_" }
    }
}
