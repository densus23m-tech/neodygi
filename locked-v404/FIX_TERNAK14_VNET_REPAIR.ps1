<#
.SYNOPSIS
    FIX_TERNAK14_VNET_REPAIR.ps1 — Rebuilds missing/corrupted VMware Workstation VMnet1/VMnet8
    configuration (vmnetdhcp.conf, vmnetnat.conf, VMnetLib\VMnetConfig registry, Automatic services),
    verifies VMnetDHCP + VMware NAT Service stay Running + Host VMnet8 gets valid 192.168.x.1/24,
    and tests live internet recovery across running VMs without unnecessary reboots.
#>
$ErrorActionPreference = "SilentlyContinue"
$vmrun   = "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe"
$tmp     = "C:\Windows\Temp\fix_t14_rep"
New-Item -ItemType Directory -Path $tmp -Force | Out-Null

function RunProc([string]$exe, [string]$a, [int]$ms = 15000) {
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

Write-Output "=== [1] DETECT HOST LAN SUBNET & PICK CONFLICT-FREE VMNET1/VMNET8 SUBNETS ==="
$physIps = @(Get-NetIPAddress -AddressFamily IPv4 -EA SilentlyContinue |
    Where-Object { $_.InterfaceAlias -notmatch 'VMnet|Loopback' -and $_.IPAddress -notmatch '^(127\.|169\.254\.)' } |
    ForEach-Object { $_.IPAddress })
Write-Output "  Host Physical IPv4: $($physIps -join ', ')"

$usedOctets = New-Object 'System.Collections.Generic.HashSet[int]'
foreach ($ip in $physIps) {
    if ($ip -match '^192\.168\.(\d+)\.') { $null = $usedOctets.Add([int]$Matches[1]) }
}
$oct8 = 188
while ($usedOctets.Contains($oct8)) { $oct8++ }
$null = $usedOctets.Add($oct8)
$oct1 = 184
while ($usedOctets.Contains($oct1)) { $oct1++ }
Write-Output "  Selected VMnet8 (NAT)  : 192.168.$oct8.0/24 (Host=.1, NAT GW/DNS=.2, DHCP=.128-.254)"
Write-Output "  Selected VMnet1 (Host) : 192.168.$oct1.0/24 (Host=.1, DHCP=.128-.254)"

# Get actual MACs of Host VMnet8 and VMnet1 adapters
$mac8 = ((Get-NetAdapter -Name "*VMnet8*" -EA SilentlyContinue | Select-Object -First 1).MacAddress -replace '-', ':')
if (-not $mac8) { $mac8 = "00:50:56:C0:00:08" }
$mac1 = ((Get-NetAdapter -Name "*VMnet1*" -EA SilentlyContinue | Select-Object -First 1).MacAddress -replace '-', ':')
if (-not $mac1) { $mac1 = "00:50:56:C0:00:01" }
Write-Output "  Adapter MACs: VMnet8=$mac8 | VMnet1=$mac1"

Write-Output "`n=== [2] STOP SERVICES, WRITE CONFIG FILES & REGISTRY, RESTART SERVICES ==="
Stop-Service -Name "VMnetDHCP" -Force -EA SilentlyContinue
Stop-Service -Name "VMware NAT Service" -Force -EA SilentlyContinue
Start-Sleep -Seconds 1

$progVmware = "C:\ProgramData\VMware"
if (-not (Test-Path $progVmware)) { New-Item -ItemType Directory -Path $progVmware -Force | Out-Null }

$nowStamp = (Get-Date).ToString("MM/dd/yy HH:mm:ss")
$dhcpConf = @"
#
# Configuration file for VMware port of ISC 2.0 release running on
# Windows.
#
allow unknown-clients;
default-lease-time 1800;                # default is 30 minutes
max-lease-time 7200;                    # default is 2 hours

# Virtual ethernet segment 1
# Added at $nowStamp
subnet 192.168.$oct1.0 netmask 255.255.255.0 {
range 192.168.$oct1.128 192.168.$oct1.254;            # default allows up to 125 VM's
option broadcast-address 192.168.$oct1.255;
option domain-name-servers 192.168.$oct1.1;
option domain-name "localdomain";
default-lease-time 1800;
max-lease-time 7200;
}
host VMnet1 {
    hardware ethernet $mac1;
    fixed-address 192.168.$oct1.1;
    option domain-name-servers 0.0.0.0;
    option domain-name "";
}
# End

# Virtual ethernet segment 8
# Added at $nowStamp
subnet 192.168.$oct8.0 netmask 255.255.255.0 {
range 192.168.$oct8.128 192.168.$oct8.254;            # default allows up to 125 VM's
option broadcast-address 192.168.$oct8.255;
option domain-name-servers 192.168.$oct8.2;
option domain-name "localdomain";
option netbios-name-servers 192.168.$oct8.2;
option routers 192.168.$oct8.2;
default-lease-time 1800;
max-lease-time 7200;
}
host VMnet8 {
    hardware ethernet $mac8;
    fixed-address 192.168.$oct8.1;
    option domain-name-servers 0.0.0.0;
    option domain-name "";
    option routers 0.0.0.0;
}
# End
"@

$natConf = @"
# Windows NAT configuration file

[host]

# NAT gateway address
ip = 192.168.$oct8.2/24
hostMAC = $mac8

# VMnet device if not specified on command line
device = vmnet8

# Allow PORT/EPRT FTP commands
activeFTP = 1

# Allows the source to have any OUI
allowAnyOUI = 1

# Controls if (TCP) connections should be reset when the adapter goes down
resetConnectionOnLinkDown = 1

# Controls if (TCP) connections should be reset when guest TCP packet's destination is NAT itself
resetConnectionOnDestLocalHost = 1

# Controls if enable ipv6 for NAT mode
natIp6Enable = 0

# Controls if set ipv6 prefix for NAT mode
natIp6Prefix = fd15:4ba5:5a2b:1008::/64

[udp]
timeout = 60

[netbios]
nbnsTimeout = 2
nbnsRetries = 3
nbdsTimeout = 3

[dns]
policy = order,rotate
timeout = 2
retries = 3
autodetect = 1

[incomingtcp]

[incomingudp]
"@

[System.IO.File]::WriteAllText((Join-Path $progVmware "vmnetdhcp.conf"), $dhcpConf, [System.Text.Encoding]::ASCII)
[System.IO.File]::WriteAllText((Join-Path $progVmware "vmnetnat.conf"),  $natConf,  [System.Text.Encoding]::ASCII)
if (-not (Test-Path (Join-Path $progVmware "vmnetdhcp.leases"))) {
    [System.IO.File]::WriteAllText((Join-Path $progVmware "vmnetdhcp.leases"), "", [System.Text.Encoding]::ASCII)
}

# Populate VMnetLib\VMnetConfig registry keys (same structure as healthy PC TERNAK 12)
$regBase = "HKLM:\SOFTWARE\WOW6432Node\VMware, Inc.\VMnetLib\VMnetConfig"
foreach ($p in @("$regBase\vmnet1", "$regBase\vmnet1\DHCP", "$regBase\vmnet8", "$regBase\vmnet8\DHCP", "$regBase\vmnet8\NAT")) {
    if (-not (Test-Path $p)) { New-Item -Path $p -Force | Out-Null }
}
Set-ItemProperty -LiteralPath "$regBase\vmnet1"      -Name "IPSubnetAddress" -Value "192.168.$oct1.0" -Type String
Set-ItemProperty -LiteralPath "$regBase\vmnet1\DHCP" -Name "UseDHCP"         -Value 1                 -Type DWord
Set-ItemProperty -LiteralPath "$regBase\vmnet8"      -Name "IPSubnetAddress" -Value "192.168.$oct8.0" -Type String
Set-ItemProperty -LiteralPath "$regBase\vmnet8\DHCP" -Name "UseDHCP"         -Value 1                 -Type DWord
Set-ItemProperty -LiteralPath "$regBase\vmnet8\NAT"  -Name "UseNAT"          -Value 1                 -Type DWord

# Ensure VMnetDHCP + VMware NAT Service are Automatic and start cleanly
foreach ($svc in @("VMnetDHCP", "VMware NAT Service")) {
    Set-Service -Name $svc -StartupType Automatic -EA SilentlyContinue
    try { Start-Service -Name $svc -ErrorAction Stop } catch { Write-Output "  Start $svc ERR: $($_.Exception.Message)" }
}
Start-Sleep -Seconds 4

foreach ($svc in @("VMnetDHCP", "VMware NAT Service")) {
    $s = Get-Service -Name $svc -EA SilentlyContinue
    Write-Output "  Service $svc => Status=$($s.Status) StartType=$($s.StartType)"
}

# Renew host VMnet8 & VMnet1 IPv4 via DHCP (from VMnetDHCP)
Write-Output "`n=== [3] RENEW HOST VMNET8 & VMNET1 IPv4 ==="
RunProc "ipconfig.exe" '/renew "VMware Network Adapter VMnet8"' 15000 | Out-Null
RunProc "ipconfig.exe" '/renew "VMware Network Adapter VMnet1"' 15000 | Out-Null
Start-Sleep -Seconds 2
Get-NetIPAddress -InterfaceAlias "*VMnet*" -AddressFamily IPv4 -EA SilentlyContinue | ForEach-Object {
    Write-Output "  Host IPv4: $($_.InterfaceAlias) = $($_.IPAddress)/$($_.PrefixLength) (Origin=$($_.PrefixOrigin))"
}
# Check if either service crashed after 3s
foreach ($svc in @("VMnetDHCP", "VMware NAT Service")) {
    $s = Get-Service -Name $svc -EA SilentlyContinue
    Write-Output "  Post-Renew $svc => Status=$($s.Status)"
}

Write-Output "`n=== [4] PROBE SAMPLE RUNNING VMs LIVE (NO REBOOT!) ==="
$lr = RunProc $vmrun "list" 10000
$vmxs = @($lr.msg -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ -match '\.vmx$' -and (Test-Path -LiteralPath $_) })
Write-Output "  Total Running VMs: $($vmxs.Count)"

$bat = Join-Path $tmp "chk.bat"
$batCode = @'
@echo off
ipconfig /renew >nul 2>&1
echo ===IFACE=== > C:\Windows\Temp\chk.txt
netsh interface show interface | findstr /i "Local Area" >> C:\Windows\Temp\chk.txt 2>&1
echo ===IP=== >> C:\Windows\Temp\chk.txt
ipconfig | findstr /i "Media IPv4 Gateway" >> C:\Windows\Temp\chk.txt 2>&1
echo ===PING=== >> C:\Windows\Temp\chk.txt
ping -n 2 -w 1000 1.1.1.1 | findstr /i "Reply Lost Average Request Destination General" >> C:\Windows\Temp\chk.txt 2>&1
'@
[System.IO.File]::WriteAllText($bat, $batCode, [System.Text.Encoding]::ASCII)

$picks = @("VM 1", "VM 2", "VM 9", "VM 18", "VM 27", "VM 36")
foreach ($pName in $picks) {
    $vf = $vmxs | Where-Object { [System.IO.Path]::GetFileNameWithoutExtension($_) -eq $pName } | Select-Object -First 1
    if (-not $vf) { continue }
    $loc = Join-Path $tmp "$($pName -replace '\s','_').txt"
    RunProc $vmrun "-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$vf`" `"$bat`" `"C:\Windows\Temp\chk.bat`"" 8000 | Out-Null
    RunProc $vmrun "-T ws -gu Administrator -gp `"`" runProgramInGuest `"$vf`" `"C:\Windows\System32\cmd.exe`" /c C:\Windows\Temp\chk.bat" 15000 | Out-Null
    RunProc $vmrun "-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$vf`" `"C:\Windows\Temp\chk.txt`" `"$loc`"" 8000 | Out-Null
    Write-Output "--- $pName ---"
    if (Test-Path $loc) { Get-Content $loc | ForEach-Object { Write-Output "  $_" } } else { Write-Output "  PROBE_FAIL" }
}

# Check VM 1 latest vmware.log VNET lines
$vm1 = $vmxs | Where-Object { [System.IO.Path]::GetFileNameWithoutExtension($_) -eq "VM 1" } | Select-Object -First 1
if ($vm1) {
    $lp = Join-Path (Split-Path -Parent $vm1) "vmware.log"
    if (Test-Path $lp) {
        Write-Output "`n=== [5] VM 1 LATEST VNET LOGS ==="
        Get-Content -LiteralPath $lp | Where-Object { $_ -match 'VNET:' } | Select-Object -Last 8 | ForEach-Object { Write-Output "  $_" }
    }
}

# Check Host PB TCP connections (vmnat.exe proxies guest PB TCP to 103.226.x / 103.255.x / 43.x / 13.x on ports 39190/39100/40000!)
$pbTcp = @(Get-NetTCPConnection -State Established -EA SilentlyContinue | Where-Object { $_.RemotePort -in @(39190,39100,39110,40000,40001,40002,40003,40004,40005,40006,40007,40008,40009,40010,39200,39201) }).Count
Write-Output "`nPB_TCP_EST_NOW=$pbTcp"
Remove-Item $tmp -Recurse -Force -EA SilentlyContinue
