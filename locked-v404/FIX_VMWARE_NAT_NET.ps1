<#
.SYNOPSIS
    FIX_VMWARE_NAT_NET.ps1 — Re-enables & starts VMware NAT Service + VMnetDHCP + VMnet kernel drivers,
    checks vmware.log for ethernet0 disconnect reason, and tests guest IP + internet on running VMs.
#>
$ErrorActionPreference = "SilentlyContinue"
$vmrun = "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe"
$vnetlib = "C:\Program Files (x86)\VMware\VMware Workstation\vnetlib64.exe"
if (-not (Test-Path $vnetlib)) { $vnetlib = "C:\Program Files (x86)\VMware\VMware Workstation\vnetlib.exe" }
$tmp = "C:\Windows\Temp\fix_t14_net"
New-Item -ItemType Directory -Path $tmp -Force | Out-Null

function RunV([string]$a, [int]$ms = 10000) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $vmrun; $psi.Arguments = $a
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $p = [System.Diagnostics.Process]::Start($psi)
    $ot = $p.StandardOutput.ReadToEndAsync(); $et = $p.StandardError.ReadToEndAsync()
    $ok = $p.WaitForExit($ms); if (-not $ok) { try { $p.Kill() } catch {} }
    $ec = if ($ok) { $p.ExitCode } else { -99 }
    $msg = if ($ok) { ($ot.GetAwaiter().GetResult() + "`n" + $et.GetAwaiter().GetResult()).Trim() } else { "TIMEOUT" }
    try { $p.Dispose() } catch {}
    return [PSCustomObject]@{ ec = $ec; msg = $msg }
}

Write-Output "=== [1] ENABLE & START VMWARE NAT / DHCP / KERNEL DRIVERS ==="
foreach ($drv in @("vmnetuserif","vmnetbridge","VMnetAdapter","vmx86")) {
    $q = (sc.exe query $drv 2>&1) -join ' '
    if ($q -match 'STOPPED') {
        sc.exe config $drv start= auto 2>&1 | Out-Null
        sc.exe start $drv 2>&1 | Out-Null
        Write-Output "  Started kernel driver: $drv"
    } elseif ($q -match 'RUNNING') {
        Write-Output "  Driver OK (RUNNING): $drv"
    } else {
        Write-Output "  Driver $drv : $($q.Substring(0, [Math]::Min(120, $q.Length)))"
    }
}

foreach ($svc in @("VMnetDHCP", "VMware NAT Service")) {
    Set-Service -Name $svc -StartupType Automatic -EA SilentlyContinue
    Start-Service -Name $svc -EA SilentlyContinue
    $s = Get-Service -Name $svc -EA SilentlyContinue
    Write-Output "  Service $svc => Status=$($s.Status) StartType=$($s.StartType)"
}

if (Test-Path $vnetlib) {
    Write-Output "  Using vnetlib: $vnetlib"
    & $vnetlib -- start dhcp 2>&1 | Out-Null
    & $vnetlib -- start nat 2>&1 | Out-Null
}

# Verify VMnet8 IP on host
$vm8 = Get-NetIPAddress -InterfaceAlias "*VMnet8*" -AddressFamily IPv4 -EA SilentlyContinue
Write-Output "  Host VMnet8 IPv4: $(($vm8 | ForEach-Object { "$($_.IPAddress)/$($_.PrefixLength)" }) -join ', ')"

Write-Output "`n=== [2] CHECK VM 1 VMWARE.LOG ETHERNET0 LINES ==="
$lr = RunV "list" 10000
$vmxs = @($lr.msg -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ -match '\.vmx$' -and (Test-Path -LiteralPath $_) })
if ($vmxs.Count -gt 0) {
    $lp = Join-Path (Split-Path -Parent $vmxs[0]) "vmware.log"
    if (Test-Path $lp) {
        Select-String -LiteralPath $lp -Pattern "ethernet0|vnet|vmnet|NAT|DHCP|link|connect" | Select-Object -Last 20 | ForEach-Object { Write-Output "  LOG: $($_.Line)" }
    }
}

Start-Sleep -Seconds 3

Write-Output "`n=== [3] TEST GUEST IP & PING AFTER STARTING NAT/DHCP (VM 1, VM 2) ==="
$bat = Join-Path $tmp "chk.bat"
$code = @'
@echo off
ipconfig /renew >nul 2>&1
echo ===IFACE=== > C:\Windows\Temp\chk.txt
netsh interface show interface >> C:\Windows\Temp\chk.txt 2>&1
echo ===IP=== >> C:\Windows\Temp\chk.txt
ipconfig | findstr /i "adapter Media IPv4 Gateway" >> C:\Windows\Temp\chk.txt 2>&1
echo ===PING=== >> C:\Windows\Temp\chk.txt
ping -n 2 -w 1000 1.1.1.1 | findstr /i "Reply Lost Average Request Destination General" >> C:\Windows\Temp\chk.txt 2>&1
'@
[System.IO.File]::WriteAllText($bat, $code, [System.Text.Encoding]::ASCII)

foreach ($vf in ($vmxs | Select-Object -First 2)) {
    $vn = [System.IO.Path]::GetFileNameWithoutExtension($vf)
    $loc = Join-Path $tmp "chk_$($vn -replace '\s+','_').txt"
    RunV "-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$vf`" `"$bat`" `"C:\Windows\Temp\chk.bat`"" 8000 | Out-Null
    RunV "-T ws -gu Administrator -gp `"`" runProgramInGuest `"$vf`" `"C:\Windows\System32\cmd.exe`" /c C:\Windows\Temp\chk.bat" 15000 | Out-Null
    RunV "-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$vf`" `"C:\Windows\Temp\chk.txt`" `"$loc`"" 8000 | Out-Null
    Write-Output "--- $vn ---"
    if (Test-Path $loc) { Get-Content $loc | ForEach-Object { Write-Output "  $_" } }
}
Remove-Item $tmp -Recurse -Force -EA SilentlyContinue
