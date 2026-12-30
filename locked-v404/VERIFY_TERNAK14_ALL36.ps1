<#
.SYNOPSIS
    VERIFY_TERNAK14_ALL36.ps1 — Parallel verification across ALL running VMs on PC TERNAK 14:
    checks IPv4, ping 1.1.1.1 (pure ASCII), PointBlank.exe, MacroRecorder.exe, ZLauncher.exe,
    VMQueueAgent.exe, plus host PB_TCP_EST & vmnat_TCP_EST & VMnetDHCP/NAT status.
#>
$ErrorActionPreference = "SilentlyContinue"
$vmrun = "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe"
$tmp   = "C:\Windows\Temp\ver_t14_" + (Get-Date -Format "HHmmss")
New-Item -ItemType Directory -Path $tmp -Force | Out-Null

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

$sDhcp = (Get-Service "VMnetDHCP" -EA SilentlyContinue).Status
$sNat  = (Get-Service "VMware NAT Service" -EA SilentlyContinue).Status
$vm8Ip = (Get-NetIPAddress -InterfaceAlias "*VMnet8*" -AddressFamily IPv4 -EA SilentlyContinue | Select-Object -First 1).IPAddress
$vmnatPid = (Get-Process -Name "vmnat" -EA SilentlyContinue | Select-Object -First 1).Id
$vmnatTcp = if ($vmnatPid) { @(Get-NetTCPConnection -OwningProcess $vmnatPid -State Established -EA SilentlyContinue).Count } else { 0 }
$pbTcp = @(Get-NetTCPConnection -State Established -EA SilentlyContinue | Where-Object { $_.RemotePort -in @(39190,39100,39110,40000,40001,40002,40003,40004,40005,40006,40007,40008,40009,40010,39200,39201,49100) }).Count
Write-Output "=== HOST: $env:COMPUTERNAME | VMnetDHCP=$sDhcp | NAT=$sNat | VMnet8=$vm8Ip | PB_TCP_EST=$pbTcp | vmnat_TCP_EST=$vmnatTcp ==="

$lr = RunProc $vmrun "list" 10000
$vmxs = @($lr.msg -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ -match '\.vmx$' -and (Test-Path -LiteralPath $_) })
Write-Output "Running VMs: $($vmxs.Count)"

$batHost = Join-Path $tmp "v36.bat"
$batCode = @'
@echo off
echo START > C:\Windows\Temp\v36.txt
for /f "tokens=2 delims=:" %%A in ('ipconfig ^| findstr /i "IPv4"') do echo IP=%%A >> C:\Windows\Temp\v36.txt
ping -n 1 -w 1200 1.1.1.1 | findstr /i "TTL=" >nul && echo PING=OK >> C:\Windows\Temp\v36.txt || echo PING=FAIL >> C:\Windows\Temp\v36.txt
tasklist /nh /fo csv >> C:\Windows\Temp\v36.txt
'@
[System.IO.File]::WriteAllText($batHost, $batCode, [System.Text.Encoding]::ASCII)

$pool = [runspacefactory]::CreateRunspacePool(1, 6)
$pool.Open()
$worker = {
    param($vmx, $vmrun, $batHost, $tmp)
    $vn = [System.IO.Path]::GetFileNameWithoutExtension($vmx)
    $safe = $vn -replace '[^A-Za-z0-9_-]', '_'
    function RunV([string]$a, [int]$ms = 12000) {
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $vmrun; $psi.Arguments = $a
        $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
        $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
        $p = [System.Diagnostics.Process]::Start($psi)
        $ot = $p.StandardOutput.ReadToEndAsync(); $et = $p.StandardError.ReadToEndAsync()
        $ok = $p.WaitForExit($ms); if (-not $ok) { try { $p.Kill() } catch {} }
        $ec = if ($ok) { $p.ExitCode } else { -99 }
        try { $p.Dispose() } catch {}
        return $ec
    }
    $loc = Join-Path $tmp "v_$safe.txt"
    $o = [ordered]@{ vn=$vn; ok=$false; ip=""; ping="FAIL"; pb=0; macro=0; zl=0; agent=0 }
    if ((RunV "-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$vmx`" `"$batHost`" `"C:\Windows\Temp\v36.bat`"" 10000) -eq 0) {
        RunV "-T ws -gu Administrator -gp `"`" runProgramInGuest `"$vmx`" `"C:\Windows\System32\cmd.exe`" /c C:\Windows\Temp\v36.bat" 15000 | Out-Null
        RunV "-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$vmx`" `"C:\Windows\Temp\v36.txt`" `"$loc`"" 10000 | Out-Null
        if (Test-Path $loc) {
            $o.ok = $true
            foreach ($ln in (Get-Content $loc)) {
                if ($ln -match '^IP=(.+)$' -and -not $o.ip) { $o.ip = ($Matches[1] -replace '\(.*\)','').Trim() }
                elseif ($ln -match '^PING=(\w+)') { $o.ping = $Matches[1] }
                elseif ($ln -match '^"PointBlank\.exe"') { $o.pb = 1 }
                elseif ($ln -match '^"MacroRecorder\.exe"') { $o.macro = 1 }
                elseif ($ln -match '^"ZLauncher\.exe"') { $o.zl = 1 }
                elseif ($ln -match '^"VMQueueAgent\.exe"') { $o.agent = 1 }
            }
        }
    }
    return [PSCustomObject]$o
}
$wStr = $worker.ToString()
$handles = @()
foreach ($vf in $vmxs) {
    $ps = [powershell]::Create(); $ps.RunspacePool = $pool
    [void]$ps.AddScript($wStr).AddArgument($vf).AddArgument($vmrun).AddArgument($batHost).AddArgument($tmp)
    $handles += @{ Ps = $ps; H = $ps.BeginInvoke() }
}
$rows = @()
foreach ($x in $handles) {
    try { $r = $x.Ps.EndInvoke($x.H); if ($r) { $rows += $r } } catch {}
    try { $x.Ps.Dispose() } catch {}
}
$pool.Close(); $pool.Dispose()

$rows = @($rows | Sort-Object { if ($_.vn -match '(\d+)') { [int]$Matches[1] } else { 999 } })
$okCnt = @($rows | Where-Object { $_.ok }).Count
$ipOk  = @($rows | Where-Object { $_.ip -match '^192\.168\.188\.' }).Count
$pOk   = @($rows | Where-Object { $_.ping -eq 'OK' }).Count
$pbOk  = @($rows | Where-Object { $_.pb -eq 1 }).Count
$mcOk  = @($rows | Where-Object { $_.macro -eq 1 }).Count
$zlOk  = @($rows | Where-Object { $_.zl -eq 1 }).Count
$agOk  = @($rows | Where-Object { $_.agent -eq 1 }).Count
Write-Output "SUMMARY: Checked=$okCnt/$($vmxs.Count) | IP_188=$ipOk | PING_1.1.1.1_OK=$pOk | PB=$pbOk | Macro=$mcOk | ZLaunch=$zlOk | Agent=$agOk"
foreach ($r in $rows) {
    if (-not $r.ok -or $r.ping -ne 'OK' -or $r.macro -eq 0 -or $r.pb -eq 0) {
        Write-Output "  DETAIL $($r.vn): ok=$($r.ok) ip=$($r.ip) ping=$($r.ping) pb=$($r.pb) macro=$($r.macro) zl=$($r.zl) agent=$($r.agent)"
    }
}
$pbTcp2 = @(Get-NetTCPConnection -State Established -EA SilentlyContinue | Where-Object { $_.RemotePort -in @(39190,39100,39110,40000,40001,40002,40003,40004,40005,40006,40007,40008,40009,40010,39200,39201,49100) }).Count
$vmnatTcp2 = if ($vmnatPid) { @(Get-NetTCPConnection -OwningProcess $vmnatPid -State Established -EA SilentlyContinue).Count } else { 0 }
Write-Output "AFTER_CHECK: PB_TCP_EST=$pbTcp2 | vmnat_TCP_EST=$vmnatTcp2"
Remove-Item $tmp -Recurse -Force -EA SilentlyContinue
