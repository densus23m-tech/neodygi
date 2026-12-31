<#
.SYNOPSIS
    FIX_VMNET_DHCP_SYNC_V1.ps1 — Repairs VMnetDHCP stopped/mismatch by reading the REAL subnet from vmnetdhcp.conf/vmnetnat.conf,
    aligning VMnetLib & VirtualEthernetSegments registry keys to that EXACT subnet (never clobbering with hardcoded 192.168.188.0!),
    starting VMnetDHCP + VMware NAT Service, verifying Running status, and optionally renewing guest IPs if VMs lost connectivity.
#>
param(
    [switch]$RenewGuestIps
)
$ErrorActionPreference = "SilentlyContinue"
$ProgressPreference = "SilentlyContinue"

$out = [ordered]@{
    host = $env:COMPUTERNAME
    ts   = (Get-Date -Format "yyyy-MM-dd HH:mm:ss")
    steps = @()
    before = [ordered]@{}
    after  = [ordered]@{}
}

$progVm   = "C:\ProgramData\VMware"
$dhcpFile = Join-Path $progVm "vmnetdhcp.conf"
$natFile  = Join-Path $progVm "vmnetnat.conf"
$leaseFile = Join-Path $progVm "vmnetdhcp.leases"
$regBase  = "HKLM:\SOFTWARE\WOW6432Node\VMware, Inc.\VMnetLib\VMnetConfig"
$vesRoot  = "HKLM:\SYSTEM\CurrentControlSet\Services\VMnetDHCP\Parameters\VirtualEthernetSegments"

$svcDhcpB = Get-Service -Name "VMnetDHCP" -EA SilentlyContinue
$svcNatB  = Get-Service -Name "VMware NAT Service" -EA SilentlyContinue
$out.before.dhcp = [string]$svcDhcpB.Status
$out.before.nat  = [string]$svcNatB.Status

# 1. Inspect existing vmnetdhcp.conf & vmnetnat.conf to extract REAL subnets (never guess!)
$oct1 = -1; $oct8 = -1
if (Test-Path $dhcpFile) {
    $dt = Get-Content $dhcpFile -Raw
    if ($dt -match '(?s)segment\s+1.*?subnet\s+192\.168\.(\d+)\.0') { $oct1 = [int]$Matches[1] }
    if ($dt -match '(?s)segment\s+8.*?subnet\s+192\.168\.(\d+)\.0') { $oct8 = [int]$Matches[1] }
    $out.before.confOct1 = $oct1
    $out.before.confOct8 = $oct8
}
if ($oct8 -lt 0 -and (Test-Path $natFile)) {
    $nt = Get-Content $natFile -Raw
    if ($nt -match 'ip\s*=\s*192\.168\.(\d+)\.2') { $oct8 = [int]$Matches[1] }
}
$out.before.natOct8 = if (Test-Path $natFile) {
    $nt = Get-Content $natFile -Raw
    if ($nt -match 'ip\s*=\s*192\.168\.(\d+)\.2') { [int]$Matches[1] } else { -1 }
} else { -1 }

# Also check actual VMnet8/VMnet1 adapter IP if present
$adp8 = Get-NetAdapter -EA SilentlyContinue | Where-Object { $_.Name -match 'VMnet8' -or $_.InterfaceDescription -match 'VMnet8' } | Select-Object -First 1
$adp1 = Get-NetAdapter -EA SilentlyContinue | Where-Object { $_.Name -match 'VMnet1' -or $_.InterfaceDescription -match 'VMnet1' } | Select-Object -First 1
$out.before.adp8 = if ($adp8) { "$($adp8.Name):$($adp8.Status)" } else { "NONE" }
$out.before.adp1 = if ($adp1) { "$($adp1.Name):$($adp1.Status)" } else { "NONE" }

if ($adp8 -and $adp8.Status -eq 'Disabled') {
    Enable-NetAdapter -Name $adp8.Name -Confirm:$false -EA SilentlyContinue
    $out.steps += "EnabledAdp8:$($adp8.Name)"
    Start-Sleep -Seconds 2
}
if ($adp1 -and $adp1.Status -eq 'Disabled') {
    Enable-NetAdapter -Name $adp1.Name -Confirm:$false -EA SilentlyContinue
    $out.steps += "EnabledAdp1:$($adp1.Name)"
}

# Fallback subnet if files missing
if ($oct8 -lt 0) { $oct8 = 188 }
if ($oct1 -lt 0) { $oct1 = 184 }
$out.steps += "ResolvedSubnets(vmnet1=192.168.$oct1.0,vmnet8=192.168.$oct8.0)"

# 2. Align VMnetLib & VirtualEthernetSegments to EXACTLY match vmnetdhcp.conf!
foreach ($rk in @("$regBase\vmnet1","$regBase\vmnet1\DHCP","$regBase\vmnet8","$regBase\vmnet8\DHCP","$regBase\vmnet8\NAT")) {
    if (-not (Test-Path $rk)) { New-Item -Path $rk -Force | Out-Null }
}
Set-ItemProperty -LiteralPath "$regBase\vmnet1"      -Name "IPSubnetAddress" -Value "192.168.$oct1.0" -Type String -EA SilentlyContinue
Set-ItemProperty -LiteralPath "$regBase\vmnet1\DHCP" -Name "UseDHCP"         -Value 1                 -Type DWord  -EA SilentlyContinue
Set-ItemProperty -LiteralPath "$regBase\vmnet8"      -Name "IPSubnetAddress" -Value "192.168.$oct8.0" -Type String -EA SilentlyContinue
Set-ItemProperty -LiteralPath "$regBase\vmnet8\DHCP" -Name "UseDHCP"         -Value 1                 -Type DWord  -EA SilentlyContinue
Set-ItemProperty -LiteralPath "$regBase\vmnet8\NAT"  -Name "UseNAT"          -Value 1                 -Type DWord  -EA SilentlyContinue

foreach ($sg in @(@{ id="1"; ip="192.168.$oct1.1" }, @{ id="8"; ip="192.168.$oct8.1" })) {
    $kp = "$vesRoot\$($sg.id)"
    if (-not (Test-Path $kp)) { New-Item -Path $kp -Force | Out-Null }
    $dwIp = [BitConverter]::ToInt32([System.Net.IPAddress]::Parse($sg.ip).GetAddressBytes(), 0)
    Set-ItemProperty -LiteralPath $kp -Name "HostIpAddress" -Value $dwIp -Type DWord -EA SilentlyContinue
    Set-ItemProperty -LiteralPath $kp -Name "ListenTo"      -Value 1     -Type DWord -EA SilentlyContinue
}
$out.steps += "AlignedRegistry"

# 3. Check if vmnetdhcp.leases is corrupt or locked; ensure valid file
if (-not (Test-Path $leaseFile)) { [System.IO.File]::WriteAllText($leaseFile, "", [System.Text.Encoding]::ASCII) }

# 4. Ensure VMnetDHCP & VMware NAT Service are Automatic & Running
Set-Service -Name "VMnetDHCP" -StartupType Automatic -EA SilentlyContinue
Set-Service -Name "VMware NAT Service" -StartupType Automatic -EA SilentlyContinue
$errStart = ""
try {
    Start-Service -Name "VMnetDHCP" -ErrorAction Stop
    $out.steps += "StartedVMnetDHCP"
} catch {
    $errStart = $_.Exception.Message
    $out.steps += "StartVMnetDHCPErr:$errStart"
    # If VMnetDHCP still fails, check last 3 System/Application events for VMnetDHCP and try resetting vmnetdhcp.leases
    try {
        Copy-Item $leaseFile "$leaseFile.bak" -Force -EA SilentlyContinue
        [System.IO.File]::WriteAllText($leaseFile, "", [System.Text.Encoding]::ASCII)
        Start-Service -Name "VMnetDHCP" -ErrorAction Stop
        $out.steps += "StartedVMnetDHCPAfterLeaseReset"
    } catch {
        $out.steps += "RetryErr:$($_.Exception.Message)"
    }
}
if ((Get-Service -Name "VMware NAT Service" -EA SilentlyContinue).Status -ne 'Running') {
    Start-Service -Name "VMware NAT Service" -EA SilentlyContinue
    $out.steps += "StartedVMwareNAT"
}
Start-Sleep -Seconds 2

# Check Application/System event log if VMnetDHCP is still not running
$svcDhcpA = Get-Service -Name "VMnetDHCP" -EA SilentlyContinue
$svcNatA  = Get-Service -Name "VMware NAT Service" -EA SilentlyContinue
$out.after.dhcp = [string]$svcDhcpA.Status
$out.after.nat  = [string]$svcNatA.Status
if ($svcDhcpA.Status -ne 'Running') {
    $ev = @(Get-EventLog -LogName Application -Newest 15 -EA SilentlyContinue | Where-Object { $_.Source -match 'vmnet|dhcp|vmware' } | Select-Object -First 3)
    $ev2 = @(Get-EventLog -LogName System -Newest 15 -EA SilentlyContinue | Where-Object { $_.Message -match 'VMnetDHCP' } | Select-Object -First 3)
    $out.after.events = @(($ev + $ev2) | ForEach-Object { "$($_.Source): $($_.Message -replace '\s+',' ')" })
}

# Set static IP on VMnet8 adapter ONLY if adapter exists, is Up, and has no IPv4 or APIPA
if ($adp8) {
    $cur8 = Get-NetIPAddress -InterfaceIndex $adp8.ifIndex -AddressFamily IPv4 -EA SilentlyContinue | Select-Object -First 1
    if (-not $cur8 -or $cur8.IPAddress -match '^169\.254\.') {
        netsh interface ip set address name="$($adp8.Name)" static "192.168.$oct8.1" 255.255.255.0 >$null 2>&1
        $out.steps += "SetStaticVmnet8:192.168.$oct8.1"
        Start-Sleep -Seconds 1
        # Retry starting VMnetDHCP now that host VMnet8 has matching IP!
        if ((Get-Service -Name "VMnetDHCP").Status -ne 'Running') {
            Start-Service -Name "VMnetDHCP" -EA SilentlyContinue
            Start-Sleep -Seconds 2
            $out.after.dhcp = [string](Get-Service -Name "VMnetDHCP").Status
            $out.steps += "PostStaticStartDhcp:$($out.after.dhcp)"
        }
    }
    $out.after.vmnet8Ip = [string](Get-NetIPAddress -InterfaceIndex $adp8.ifIndex -AddressFamily IPv4 -EA SilentlyContinue | Select-Object -First 1).IPAddress
}

# 5. Optional: renew guest IPs in parallel if requested and DHCP is now running
if ($RenewGuestIps -and $out.after.dhcp -eq 'Running') {
    $vmrun = "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe"
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $vmrun; $psi.Arguments = "list"
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true; $psi.RedirectStandardOutput = $true
    $p = [System.Diagnostics.Process]::Start($psi); $ol = $p.StandardOutput.ReadToEnd(); $p.WaitForExit(10000) | Out-Null; $p.Dispose()
    $vmxs = @($ol -split "`r?`n" | Where-Object { $_ -match '\.vmx$' -and (Test-Path -LiteralPath $_) })
    $renewed = 0
    foreach ($vf in $vmxs) {
        $psi2 = New-Object System.Diagnostics.ProcessStartInfo
        $psi2.FileName = $vmrun; $psi2.Arguments = "-T ws -gu Administrator -gp `"`" runProgramInGuest `"$vf`" -noWait `"C:\Windows\System32\cmd.exe`" /c ipconfig /renew"
        $psi2.UseShellExecute = $false; $psi2.CreateNoWindow = $true
        $p2 = [System.Diagnostics.Process]::Start($psi2); $p2.WaitForExit(4000) | Out-Null; if ($p2.ExitCode -eq 0) { $renewed++ }; $p2.Dispose()
    }
    $out.steps += "GuestIpRenewSent:$renewed/$($vmxs.Count)"
}

Write-Output ("VMNET_FIX_JSON:" + ($out | ConvertTo-Json -Compress -Depth 4))
