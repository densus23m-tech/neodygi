<#
.SYNOPSIS
    FIX_TERNAK14_VNET_FINAL.ps1 — Adds missing VMnetDHCP\Parameters\VirtualEthernetSegments\1 & \8
    (exact HostIpAddress little-endian DWORD + ListenTo=1), restarts VMnetDHCP + VMware NAT Service,
    verifies Host VMnet8 gets 192.168.188.1/24 via DHCP, and verifies/recovers guest NICs live!
#>
$ErrorActionPreference = "SilentlyContinue"
$vmrun = "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe"
$tmp   = "C:\Windows\Temp\fix_t14_fin"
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

function IpToLittleEndianDword([string]$ipStr) {
    $b = [System.Net.IPAddress]::Parse($ipStr).GetAddressBytes()
    return [BitConverter]::ToInt32($b, 0)
}

Write-Output "=== [1] ADD VirtualEthernetSegments\1 & \8 TO VMnetDHCP & RESTART SERVICES ==="
# Read configured subnets from VMnetLib (set in previous step: 192.168.184.0 & 192.168.188.0)
$sub1 = (Get-ItemProperty -LiteralPath "HKLM:\SOFTWARE\WOW6432Node\VMware, Inc.\VMnetLib\VMnetConfig\vmnet1" -Name "IPSubnetAddress" -EA SilentlyContinue).IPSubnetAddress
$sub8 = (Get-ItemProperty -LiteralPath "HKLM:\SOFTWARE\WOW6432Node\VMware, Inc.\VMnetLib\VMnetConfig\vmnet8" -Name "IPSubnetAddress" -EA SilentlyContinue).IPSubnetAddress
if (-not $sub1) { $sub1 = "192.168.184.0" }
if (-not $sub8) { $sub8 = "192.168.188.0" }
$ip1 = ($sub1 -replace '\.0$', '.1')
$ip8 = ($sub8 -replace '\.0$', '.1')
$dw1 = IpToLittleEndianDword $ip1
$dw8 = IpToLittleEndianDword $ip8
Write-Output "  vmnet1 HostIp=$ip1 (DWORD=$dw1) | vmnet8 HostIp=$ip8 (DWORD=$dw8)"

Stop-Service -Name "VMnetDHCP" -Force -EA SilentlyContinue
Stop-Service -Name "VMware NAT Service" -Force -EA SilentlyContinue
Start-Sleep -Seconds 1

$vesRoot = "HKLM:\SYSTEM\CurrentControlSet\Services\VMnetDHCP\Parameters\VirtualEthernetSegments"
foreach ($seg in @(
    @{ idx = "1"; dw = $dw1 },
    @{ idx = "8"; dw = $dw8 }
)) {
    $kp = "$vesRoot\$($seg.idx)"
    if (-not (Test-Path $kp)) { New-Item -Path $kp -Force | Out-Null }
    Set-ItemProperty -LiteralPath $kp -Name "HostIpAddress" -Value $seg.dw -Type DWord
    Set-ItemProperty -LiteralPath $kp -Name "ListenTo"      -Value 1       -Type DWord
}

Start-Service -Name "VMnetDHCP" -EA SilentlyContinue
Start-Service -Name "VMware NAT Service" -EA SilentlyContinue
Start-Sleep -Seconds 3

foreach ($svc in @("VMnetDHCP", "VMware NAT Service")) {
    $s = Get-Service -Name $svc -EA SilentlyContinue
    Write-Output "  Service $svc => Status=$($s.Status) StartType=$($s.StartType)"
}

Write-Output "`n=== [2] RENEW HOST VMNET8 & VMNET1 IPv4 ==="
RunProc "ipconfig.exe" '/renew "VMware Network Adapter VMnet8"' 15000 | Out-Null
RunProc "ipconfig.exe" '/renew "VMware Network Adapter VMnet1"' 15000 | Out-Null
Start-Sleep -Seconds 2
Get-NetIPAddress -InterfaceAlias "*VMnet*" -AddressFamily IPv4 -EA SilentlyContinue | ForEach-Object {
    Write-Output "  Host IPv4: $($_.InterfaceAlias) = $($_.IPAddress)/$($_.PrefixLength) (Origin=$($_.PrefixOrigin))"
}

Write-Output "`n=== [3] DEEP PROBE VM 1 & VM 2 (NIC STATUS, IP, PING, VMWARE.LOG) ==="
$lr = RunProc $vmrun "list" 10000
$vmxs = @($lr.msg -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ -match '\.vmx$' -and (Test-Path -LiteralPath $_) })
$bat = Join-Path $tmp "p.bat"
$batCode = @'
@echo off
echo ===WMIC_NIC=== > C:\Windows\Temp\p.txt
wmic nic where "NetConnectionID is not null" get Name,NetConnectionID,NetEnabled,NetConnectionStatus /format:list >> C:\Windows\Temp\p.txt 2>&1
echo ===IP_BEFORE=== >> C:\Windows\Temp\p.txt
ipconfig /all >> C:\Windows\Temp\p.txt 2>&1
ipconfig /renew >nul 2>&1
echo ===PING_1=== >> C:\Windows\Temp\p.txt
ping -n 2 -w 1000 1.1.1.1 | findstr /i "Reply Lost Average Request Destination General" >> C:\Windows\Temp\p.txt 2>&1
'@
[System.IO.File]::WriteAllText($bat, $batCode, [System.Text.Encoding]::ASCII)

foreach ($pName in @("VM 1", "VM 2")) {
    $vf = $vmxs | Where-Object { [System.IO.Path]::GetFileNameWithoutExtension($_) -eq $pName } | Select-Object -First 1
    if (-not $vf) { continue }
    $loc = Join-Path $tmp "$($pName -replace '\s','_').txt"
    RunProc $vmrun "-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$vf`" `"$bat`" `"C:\Windows\Temp\p.bat`"" 8000 | Out-Null
    RunProc $vmrun "-T ws -gu Administrator -gp `"`" runProgramInGuest `"$vf`" `"C:\Windows\System32\cmd.exe`" /c C:\Windows\Temp\p.bat" 15000 | Out-Null
    RunProc $vmrun "-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$vf`" `"C:\Windows\Temp\p.txt`" `"$loc`"" 8000 | Out-Null
    Write-Output "--- $pName ---"
    if (Test-Path $loc) { Get-Content $loc | ForEach-Object { Write-Output "  $_" } } else { Write-Output "  PROBE_FAIL" }
}

$pbTcp = @(Get-NetTCPConnection -State Established -EA SilentlyContinue | Where-Object { $_.RemotePort -in @(39190,39100,39110,40000,40001,40002,40003,40004,40005,40006,40007,40008,40009,40010,39200,39201) }).Count
$vmnatPid = (Get-Process -Name "vmnat" -EA SilentlyContinue | Select-Object -First 1).Id
$vmnatTcp = if ($vmnatPid) { @(Get-NetTCPConnection -OwningProcess $vmnatPid -State Established -EA SilentlyContinue).Count } else { 0 }
Write-Output "`nPB_TCP_EST=$pbTcp | vmnat_TCP_EST=$vmnatTcp"
Remove-Item $tmp -Recurse -Force -EA SilentlyContinue
