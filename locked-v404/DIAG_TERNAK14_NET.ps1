<#
.SYNOPSIS
    DIAG_TERNAK14_NET.ps1 — Full host VMware network + inside-VM NIC/IP diagnosis.
#>
$ErrorActionPreference = "SilentlyContinue"
$vmrun = "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe"
$tmp = "C:\Windows\Temp\diag_t14_net"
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

Write-Output "=== [1] HOST VMWARE SERVICES ==="
Get-Service | Where-Object { $_.Name -match 'VMware|VMnet|vm' -or $_.DisplayName -match 'VMware' } | ForEach-Object {
    Write-Output ("  {0,-28} Status={1,-10} StartType={2} ({3})" -f $_.Name, $_.Status, $_.StartType, $_.DisplayName)
}

Write-Output "`n=== [2] HOST NET ADAPTERS & VMWARE BRIDGE BINDING ==="
Get-NetAdapter | ForEach-Object {
    Write-Output ("  {0,-32} Status={1,-12} Speed={2,-10} Desc={3}" -f $_.Name, $_.Status, $_.LinkSpeed, $_.InterfaceDescription)
}
Write-Output "--- VMware Bridge Protocol Binding ---"
Get-NetAdapterBinding | Where-Object { $_.ComponentID -match 'vmnet|vmware' -or $_.DisplayName -match 'VMware' } | ForEach-Object {
    Write-Output ("  Adapter={0,-25} Comp={1,-20} Enabled={2} ({3})" -f $_.Name, $_.ComponentID, $_.Enabled, $_.DisplayName)
}
Write-Output "--- Host PB TCP Established ---"
$pbEst = @(Get-NetTCPConnection | Where-Object { $_.State -eq 'Established' -and $_.RemotePort -in @(39190,39100,40000..40010,49100) }).Count
Write-Output "  PB_TCP_EST=$pbEst"

Write-Output "`n=== [3] RUNNING VMX ETHERNET0 SETTINGS (ALL RUNNING VMs) ==="
$lr = RunV "list" 10000
$vmxs = @($lr.msg -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ -match '\.vmx$' -and (Test-Path -LiteralPath $_) })
Write-Output "  Total running VMs: $($vmxs.Count)"
$connTypes = @{}
$startConnFalse = @()
$sampleShown = 0
foreach ($vf in $vmxs) {
    $vn = [System.IO.Path]::GetFileNameWithoutExtension($vf)
    $eth = @(Select-String -LiteralPath $vf -Pattern '^ethernet0\.' | ForEach-Object { $_.Line.Trim() })
    $ct = (($eth | Where-Object { $_ -match '^ethernet0\.connectionType' }) -join '')
    if (-not $ct) { $ct = "DEFAULT(bridged)" }
    if (-not $connTypes.ContainsKey($ct)) { $connTypes[$ct] = 0 }
    $connTypes[$ct]++
    if ($eth -match 'startConnected\s*=\s*"FALSE"') { $startConnFalse += $vn }
    if ($sampleShown -lt 2) {
        Write-Output "  Sample $vn : $($eth -join ' | ')"
        $sampleShown++
    }
}
Write-Output "  ConnectionType distribution: $($connTypes | ConvertTo-Json -Compress)"
Write-Output "  startConnected=FALSE count: $($startConnFalse.Count) ($($startConnFalse -join ', '))"

Write-Output "`n=== [4] VMWARE VNETLIB / NETWORK REGISTRY ==="
Get-ItemProperty "HKLM:\SYSTEM\CurrentControlSet\Services\VMnetBridge\Parameters" -EA SilentlyContinue | Select-Object * -ExcludeProperty PS* | Out-String | ForEach-Object { Write-Output $_ }
$vnetCfg = "C:\ProgramData\VMware\vmnetnat.conf"
if (Test-Path $vnetCfg) { Write-Output "  vmnetnat.conf exists (size=$((Get-Item $vnetCfg).Length))" }
$vnet0 = Get-ItemProperty "HKLM:\SOFTWARE\VMware, Inc.\VMnetLib\VMnetConfig\vmnet0" -EA SilentlyContinue
if ($vnet0) { Write-Output "  vmnet0 reg: $($vnet0 | Select-Object * -ExcludeProperty PS* | ConvertTo-Json -Compress)" }
$vnet8 = Get-ItemProperty "HKLM:\SOFTWARE\VMware, Inc.\VMnetLib\VMnetConfig\vmnet8" -EA SilentlyContinue
if ($vnet8) { Write-Output "  vmnet8 reg: $($vnet8 | Select-Object * -ExcludeProperty PS* | ConvertTo-Json -Compress)" }

Write-Output "`n=== [5] INSIDE-VM NIC & PING PROBE (Sample 4 VMs) ==="
$bat = Join-Path $tmp "gnet.bat"
$code = @'
@echo off
echo ===IFACE=== > C:\Windows\Temp\gn.txt
netsh interface show interface >> C:\Windows\Temp\gn.txt 2>&1
echo ===IPCONFIG=== >> C:\Windows\Temp\gn.txt
ipconfig /all | findstr /i "adapter Description Physical Media DHCP IPv4 Subnet Gateway DNS" >> C:\Windows\Temp\gn.txt 2>&1
echo ===PING=== >> C:\Windows\Temp\gn.txt
ping -n 2 -w 1000 1.1.1.1 | findstr /i "Reply Lost Average Request Destination General" >> C:\Windows\Temp\gn.txt 2>&1
echo ===TASKS=== >> C:\Windows\Temp\gn.txt
tasklist /nh /fo csv | findstr /i "PointBlank MacroRecorder VMQueueAgent" >> C:\Windows\Temp\gn.txt 2>&1
'@
[System.IO.File]::WriteAllText($bat, $code, [System.Text.Encoding]::ASCII)

$samples = @($vmxs | Select-Object -First 4)
foreach ($vf in $samples) {
    $vn = [System.IO.Path]::GetFileNameWithoutExtension($vf)
    $loc = Join-Path $tmp "$($vn -replace '\s+','_').txt"
    $r1 = RunV "-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$vf`" `"$bat`" `"C:\Windows\Temp\gnet.bat`"" 8000
    $r2 = RunV "-T ws -gu Administrator -gp `"`" runProgramInGuest `"$vf`" `"C:\Windows\System32\cmd.exe`" /c C:\Windows\Temp\gnet.bat" 12000
    $r3 = RunV "-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$vf`" `"C:\Windows\Temp\gn.txt`" `"$loc`"" 8000
    Write-Output "`n--- $vn (r1=$($r1.ec) r2=$($r2.ec) r3=$($r3.ec)) ---"
    if (Test-Path $loc) { Get-Content $loc | ForEach-Object { Write-Output "  $_" } }
}
Remove-Item $tmp -Recurse -Force -EA SilentlyContinue
