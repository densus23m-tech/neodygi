<#
.SYNOPSIS
    DIAG_CRASH_SAMPLE.ps1 — Ultra-fast (~15s) targeted diagnostic for crash-loop VMs, PC BC 12/17, and PC FLEKSIBEL 2.
    Args: comma-separated VM names (e.g. "VM 19,VM 20") or "ALL_IDS" (for PC BC 12/17) or "CHECK_HOST" (for PC FLEKSIBEL 2).
#>
param([string]$TargetVms = "")
$ErrorActionPreference = "SilentlyContinue"
$vmrun = "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe"
$tmp = "C:\Windows\Temp\diag_cr_" + (Get-Date -Format "HHmmss")
New-Item -ItemType Directory -Path $tmp -Force | Out-Null

function Invoke-Vmrun([string]$a, [int]$ms = 10000) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $vmrun; $psi.Arguments = $a
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $p = [System.Diagnostics.Process]::Start($psi)
    $ot = $p.StandardOutput.ReadToEndAsync(); $et = $p.StandardError.ReadToEndAsync()
    $ok = $p.WaitForExit($ms)
    if (-not $ok) { try { $p.Kill() } catch {} }
    $ec = if ($ok) { $p.ExitCode } else { -99 }
    $msg = if ($ok) { ($ot.GetAwaiter().GetResult() + " " + $et.GetAwaiter().GetResult()).Trim() } else { "TIMEOUT" }
    try { $p.Dispose() } catch {}
    return [PSCustomObject]@{ ec = $ec; msg = $msg }
}

$lr = Invoke-Vmrun "list" 10000
$vmxList = @($lr.msg -split "`r?`n" | Where-Object { $_ -match '\.vmx$' -and (Test-Path -LiteralPath $_) })
Write-Output "HOST=$env:COMPUTERNAME | VMX_RUNNING=$($vmxList.Count) | MODE=$TargetVms"

# Host quick info (GPU, NIC, MMAgent, ShadowPlay, PB TCP)
$nic = Get-NetAdapter | Where-Object { $_.Status -eq 'Up' -and $_.InterfaceDescription -notmatch 'VMware|Virtual|Loopback|TAP|VPN' } | Select-Object -First 1
$mm = Get-MMAgent
$pbEst = @(Get-NetTCPConnection | Where-Object { $_.State -eq 'Established' -and $_.RemotePort -in @(39190,39100,40000..40010,49100) }).Count
$nv = (nvidia-smi --query-gpu=name,memory.used,memory.total,temperature.gpu --format=csv,noheader,nounits 2>$null | Select-Object -First 1)
Write-Output "HOST_INFO: NIC=$($nic.LinkSpeed) PageC=$($mm.PageCombining) PB_TCP=$pbEst GPU=$nv"

if ($TargetVms -eq "CHECK_HOST") {
    # Inspect PC FLEKSIBEL 2 VMs: vmx guestOS, vmware.log tail, host processes, bridge.log tail
    foreach ($vf in ($vmxList | Select-Object -First 5)) {
        $vn = [System.IO.Path]::GetFileNameWithoutExtension($vf)
        $gos = (Select-String -LiteralPath $vf -Pattern 'guestOS' | Select-Object -First 1).Line
        $lp = Join-Path (Split-Path -Parent $vf) "vmware.log"
        $tail = (Get-Content -LiteralPath $lp -Tail 6) -join " | "
        Write-Output "  $vn : $gos"
        Write-Output "    log: $($tail.Substring(0, [Math]::Min(350, $tail.Length)))"
    }
    $docs = [Environment]::GetFolderPath("MyDocuments")
    $blog = Join-Path $docs "VMwareBot\Host\bridge.log"
    if (Test-Path $blog) {
        Write-Output "=== BRIDGE.LOG TAIL 15 ==="
        Get-Content $blog -Tail 15 | ForEach-Object { Write-Output "  $_" }
    }
    # Try common guest credentials on VM 1
    $v1 = $vmxList | Select-Object -First 1
    foreach ($cred in @(@("Administrator",""), @("Administrator","123"), @("Administrator","1234"), @("Administrator","123456"), @("User",""), @("Admin",""))) {
        $r = Invoke-Vmrun "-T ws -gu $($cred[0]) -gp `"$($cred[1])`" listProcessesInGuest `"$v1`"" 5000
        Write-Output "  CRED $($cred[0])/[len=$($cred[1].Length)] => ec=$($r.ec) $($r.msg.Substring(0,[Math]::Min(120,$r.msg.Length)))"
    }
    Remove-Item $tmp -Recurse -Force
    exit 0
}

$batHost = Join-Path $tmp "cr.bat"
$batCode = @'
@echo off
echo ===IDPW=== > C:\Windows\Temp\cr.txt
if exist "C:\ID\idpw.txt" (
  for /f "usebackq tokens=1,2 delims=|:	 " %%A in ("C:\ID\idpw.txt") do echo ID=%%A %%B >> C:\Windows\Temp\cr.txt
)
echo ===LOGPB=== >> C:\Windows\Temp\cr.txt
if exist "C:\Ssc\LogPB.txt" (
  setlocal enabledelayedexpansion
  set N=0
  for /f "usebackq delims=" %%L in ("C:\Ssc\LogPB.txt") do (
    if !N! LSS 8 (
      echo LP=%%L >> C:\Windows\Temp\cr.txt
      set /a N+=1
    )
  )
)
echo ===BCLOG=== >> C:\Windows\Temp\cr.txt
for %%P in ("C:\Zepetto\PointBlank ID\BC.log" "C:\Zepetto\PointBlank\BC.log" "Z:\PointBlank ID\BC.log" "Z:\PointBlank\BC.log") do (
  if exist %%P (
    echo BCFILE=%%~P >> C:\Windows\Temp\cr.txt
    findstr /i "MsgBox duplikasi Exit Crash Error Koneksi Gagal Disconnect XIGNCODE" %%P >> C:\Windows\Temp\cr.txt 2>nul
  )
)
echo ===AGENT=== >> C:\Windows\Temp\cr.txt
if exist "C:\VMQueueAgent\agent.log" (
  findstr /i "PB_CRASH ERROR REFILL RESTART" "C:\VMQueueAgent\agent.log" >> C:\Windows\Temp\cr.txt 2>nul
)
echo ===TASKS=== >> C:\Windows\Temp\cr.txt
tasklist /nh /fo csv | findstr /i "PointBlank ZLauncher MacroRecorder VMQueueAgent notepad" >> C:\Windows\Temp\cr.txt 2>nul
'@
[System.IO.File]::WriteAllText($batHost, $batCode, [System.Text.Encoding]::ASCII)

if ($TargetVms -eq "ALL_IDS") {
    # Fast scan of all VMs: only ID + PB/Macro status
    $idBat = Join-Path $tmp "id.bat"
    $idCode = @'
@echo off
echo START > C:\Windows\Temp\id.txt
for /f "delims=" %%A in ('dir /b C:\BUNDIR* C:\KILL* C:\MASMED* C:\TUTOR* 2^>nul') do echo KODE=%%A >> C:\Windows\Temp\id.txt
if exist "C:\ID\idpw.txt" (
  for /f "usebackq tokens=1,2 delims=|:	 " %%A in ("C:\ID\idpw.txt") do echo ID=%%A %%B >> C:\Windows\Temp\id.txt
)
tasklist /nh /fo csv | findstr /i "PointBlank MacroRecorder VMQueueAgent" >> C:\Windows\Temp\id.txt 2>nul
'@
    [System.IO.File]::WriteAllText($idBat, $idCode, [System.Text.Encoding]::ASCII)
    foreach ($vf in $vmxList) {
        $vn = [System.IO.Path]::GetFileNameWithoutExtension($vf)
        $loc = Join-Path $tmp "$($vn -replace '\s+','_').txt"
        $r1 = Invoke-Vmrun "-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$vf`" `"$idBat`" `"C:\Windows\Temp\id.bat`"" 6000
        if ($r1.ec -eq 0) {
            Invoke-Vmrun "-T ws -gu Administrator -gp `"`" runProgramInGuest `"$vf`" `"C:\Windows\System32\cmd.exe`" /c C:\Windows\Temp\id.bat" 8000 | Out-Null
            Invoke-Vmrun "-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$vf`" `"C:\Windows\Temp\id.txt`" `"$loc`"" 6000 | Out-Null
            if (Test-Path $loc) {
                $lines = Get-Content $loc
                $id = ($lines | Where-Object { $_ -match '^ID=idpb ' } | Select-Object -First 1)
                $kd = ($lines | Where-Object { $_ -match '^KODE=' } | Select-Object -First 1)
                $pb = if ($lines -match '"PointBlank\.exe"') { 1 } else { 0 }
                $mc = if ($lines -match '"MacroRecorder\.exe"') { 1 } else { 0 }
                Write-Output "  $vn | PB=$pb MAC=$mc | $id | $kd"
            }
        } else {
            Write-Output "  $vn | ERR=$($r1.ec):$($r1.msg)"
        }
    }
    Remove-Item $tmp -Recurse -Force
    exit 0
}

$want = @($TargetVms -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
foreach ($vf in $vmxList) {
    $vn = [System.IO.Path]::GetFileNameWithoutExtension($vf)
    if ($want.Count -gt 0 -and ($want -notcontains $vn)) { continue }
    $loc = Join-Path $tmp "$($vn -replace '\s+','_').txt"
    $r1 = Invoke-Vmrun "-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$vf`" `"$batHost`" `"C:\Windows\Temp\cr.bat`"" 8000
    $r2 = Invoke-Vmrun "-T ws -gu Administrator -gp `"`" runProgramInGuest `"$vf`" `"C:\Windows\System32\cmd.exe`" /c C:\Windows\Temp\cr.bat" 12000
    $r3 = Invoke-Vmrun "-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$vf`" `"C:\Windows\Temp\cr.txt`" `"$loc`"" 8000
    Write-Output "`n--- $vn (r1=$($r1.ec) r2=$($r2.ec) r3=$($r3.ec)) ---"
    if (Test-Path $loc) {
        $all = @(Get-Content $loc)
        # Print IDPW, LOGPB, TASKS, and LAST 8 lines of BCLOG + LAST 6 lines of AGENT
        $sec = ""
        $bcLines = @(); $agLines = @()
        foreach ($l in $all) {
            if ($l -match '^===(.+)===') { $sec = $Matches[1]; if ($sec -notin @("BCLOG","AGENT")) { Write-Output "  $l" }; continue }
            if ($sec -eq "BCLOG") { $bcLines += $l }
            elseif ($sec -eq "AGENT") { $agLines += $l }
            else { Write-Output "  $l" }
        }
        Write-Output "  ===BCLOG (total=$($bcLines.Count), tail 10)==="
        $bcLines | Select-Object -Last 10 | ForEach-Object { Write-Output "    $_" }
        Write-Output "  ===AGENT (total=$($agLines.Count), tail 6)==="
        $agLines | Select-Object -Last 6 | ForEach-Object { Write-Output "    $_" }
    }
}
Remove-Item $tmp -Recurse -Force
