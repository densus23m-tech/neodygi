<#
.SYNOPSIS
    FIX_TERNAK14_VNET_STEP1.ps1 — Inspects VM 1 boot ethernet0 error, runs vnetlib64 -- restoredefaults
    to rebuild VMnet0/VMnet1/VMnet8 NAT+DHCP cleanly, verifies services & VMnet8 IPv4,
    and tests VM 1 internet (restarting ONLY VM 1 if still Media disconnected).
#>
$ErrorActionPreference = "SilentlyContinue"
$vmrun   = "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe"
$vnetlib = "C:\Program Files (x86)\VMware\VMware Workstation\vnetlib64.exe"
if (-not (Test-Path $vnetlib)) { $vnetlib = "C:\Program Files (x86)\VMware\VMware Workstation\vnetlib.exe" }
$tmp = "C:\Windows\Temp\fix_t14_vnet"
New-Item -ItemType Directory -Path $tmp -Force | Out-Null

function RunProc([string]$exe, [string]$a, [int]$ms = 30000) {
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

Write-Output "=== [1] CHECK C:\ProgramData\VMware & VM 1 BOOT ETHERNET0 LOG ==="
Get-ChildItem "C:\ProgramData\VMware" -EA SilentlyContinue | ForEach-Object { Write-Output "  FILE: $($_.Name) ($($_.Length) B)" }
$lr = RunProc $vmrun "list" 10000
$vmxs = @($lr.msg -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ -match '\.vmx$' -and (Test-Path -LiteralPath $_) })
$vm1 = $vmxs | Where-Object { [System.IO.Path]::GetFileNameWithoutExtension($_) -eq "VM 1" } | Select-Object -First 1
if (-not $vm1 -and $vmxs.Count -gt 0) { $vm1 = $vmxs[0] }
if ($vm1) {
    $lp = Join-Path (Split-Path -Parent $vm1) "vmware.log"
    if (Test-Path $lp) {
        Select-String -LiteralPath $lp -Pattern "ethernet0|VNET|vnet|VMnet|bridge|nat|Cannot connect|disconnect" | Select-Object -First 15 | ForEach-Object { Write-Output "  BOOTLOG: $($_.Line)" }
    }
}

Write-Output "`n=== [2] CHECK WHY VMnetDHCP FAILED & RUN vnetlib64 -- restoredefaults ==="
try { Start-Service -Name "VMnetDHCP" -ErrorAction Stop } catch { Write-Output "  Start-Service VMnetDHCP err: $($_.Exception.Message)" }
Write-Output "  Running: $vnetlib -- restoredefaults ..."
$rDef = RunProc $vnetlib "-- restoredefaults" 60000
Write-Output "  restoredefaults => ec=$($rDef.ec) out=$($rDef.msg)"

# Ensure both NAT & DHCP services are Automatic + Running
foreach ($svc in @("VMnetDHCP", "VMware NAT Service")) {
    Set-Service -Name $svc -StartupType Automatic -EA SilentlyContinue
    try { Start-Service -Name $svc -ErrorAction Stop } catch { Write-Output "  Start $svc err: $($_.Exception.Message)" }
    $s = Get-Service -Name $svc -EA SilentlyContinue
    Write-Output "  Service $svc => Status=$($s.Status) StartType=$($s.StartType)"
}
RunProc $vnetlib "-- start dhcp" 15000 | Out-Null
RunProc $vnetlib "-- start nat" 15000 | Out-Null
Start-Sleep -Seconds 3

Write-Output "`n=== [3] POST-RESTORE HOST VMNET8 & CONFIG FILES ==="
Get-ChildItem "C:\ProgramData\VMware" -Filter "vmnet*" -EA SilentlyContinue | ForEach-Object { Write-Output "  FILE: $($_.Name) ($($_.Length) B, $($_.LastWriteTime))" }
$vm8 = Get-NetIPAddress -InterfaceAlias "*VMnet8*" -AddressFamily IPv4 -EA SilentlyContinue
Write-Output "  Host VMnet8 IPv4: $(($vm8 | ForEach-Object { "$($_.IPAddress)/$($_.PrefixLength)" }) -join ', ')"
Get-NetAdapter | Where-Object { $_.Name -match 'VMnet|Ethernet' } | ForEach-Object { Write-Output "  NIC: $($_.Name) Status=$($_.Status) Speed=$($_.LinkSpeed)" }

Write-Output "`n=== [4] TEST VM 1 INTERNET (AND SOFT-REBOOT ONLY VM 1 IF STILL DISCONNECTED) ==="
$bat = Join-Path $tmp "t1.bat"
$batCode = @'
@echo off
ipconfig /renew >nul 2>&1
echo ===IFACE=== > C:\Windows\Temp\t1.txt
netsh interface show interface >> C:\Windows\Temp\t1.txt 2>&1
echo ===IP=== >> C:\Windows\Temp\t1.txt
ipconfig | findstr /i "adapter Media IPv4 Gateway" >> C:\Windows\Temp\t1.txt 2>&1
echo ===PING=== >> C:\Windows\Temp\t1.txt
ping -n 2 -w 1000 1.1.1.1 | findstr /i "Reply Lost Average Request Destination General" >> C:\Windows\Temp\t1.txt 2>&1
'@
[System.IO.File]::WriteAllText($bat, $batCode, [System.Text.Encoding]::ASCII)

function Probe-Vm([string]$vf, [string]$tag) {
    $loc = Join-Path $tmp "t1_$tag.txt"
    RunProc $vmrun "-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$vf`" `"$bat`" `"C:\Windows\Temp\t1.bat`"" 8000 | Out-Null
    RunProc $vmrun "-T ws -gu Administrator -gp `"`" runProgramInGuest `"$vf`" `"C:\Windows\System32\cmd.exe`" /c C:\Windows\Temp\t1.bat" 15000 | Out-Null
    RunProc $vmrun "-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$vf`" `"C:\Windows\Temp\t1.txt`" `"$loc`"" 8000 | Out-Null
    if (Test-Path $loc) { return (Get-Content $loc -Raw) }
    return "PROBE_FAIL"
}

if ($vm1) {
    $p1 = Probe-Vm $vm1 "before"
    Write-Output "--- VM 1 LIVE PROBE (WITHOUT REBOOT) ---"
    Write-Output $p1
    if ($p1 -notmatch 'Reply from 1\.1\.1\.1') {
        Write-Output "--- VM 1 still disconnected -> Power-cycling ONLY VM 1 to verify fresh NAT attach! ---"
        RunProc $vmrun "-T ws stop `"$vm1`" soft" 20000 | Out-Null
        Start-Sleep -Seconds 3
        RunProc $vmrun "-T ws stop `"$vm1`" hard" 10000 | Out-Null
        Start-Sleep -Seconds 2
        $st1 = RunProc $vmrun "-T ws start `"$vm1`" gui" 25000
        Write-Output "  VM 1 start gui => ec=$($st1.ec) $($st1.msg)"
        Start-Sleep -Seconds 32
        $p2 = Probe-Vm $vm1 "after"
        Write-Output "--- VM 1 PROBE AFTER REBOOT ---"
        Write-Output $p2
    }
}
Remove-Item $tmp -Recurse -Force -EA SilentlyContinue
