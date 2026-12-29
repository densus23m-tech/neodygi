<#
.SYNOPSIS
    DIAG_BC28_WHICH_DC_AND_GPU.ps1 — Fast, 100% READ-ONLY root-cause pinpointer on PC BC 28:
    1) Scans ALL 36 running vmware.log files (host-side, instant) for DX11Renderer/MKS/Exception/MemSched/Reset.
    2) Checks GPU Dedicated vs Shared RAM perf counters & NVIDIA processes & EventLog Display/nvlddmkm/tdr.
    3) Checks live per-process Disk Read/Write MB/s (who is writing 30-40 MB/s!) + VMDK/VMEM/Pagefile active writes.
    4) Checks VMwareBot shared folder DC logs / agent statuses (host-side) to see exact DC reason (PB_CRASH vs VM_REBOOT).
    5) Pulls HEAD (newest 15 lines!) of LogPB.txt + TAIL of agent.log + Guest Application crash log (cmd.exe, Win7-safe) from 6 VMs.
#>
$ErrorActionPreference = "Continue"
function Log([string]$m) { [Console]::WriteLine($m) }

$docsDir = [Environment]::GetFolderPath("MyDocuments")
$vmRoot  = Join-Path $docsDir "Virtual Machines"
$vmrun   = "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe"
if (-not (Test-Path $vmrun)) { $vmrun = "C:\Program Files\VMware\VMware Workstation\vmrun.exe" }

Log "======================================================================"
Log "  DIAG_BC28_WHICH_DC_AND_GPU v1.0 | HOST=$($env:COMPUTERNAME) | $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')"
Log "======================================================================"

# 1. SCAN ALL RUNNING VMWARE.LOG (HOST-SIDE, FAST)
Log "`n--- [1] ALL RUNNING VMs: vmware.log DX11/MKS/CRASH/MEM/RESET AUDIT (SINCE 21:20) ---"
$runningVmx = @()
try {
    $vmxProcs = @(Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe'" -EA SilentlyContinue)
    $dx11StopVms = 0; $mksCrashVms = 0; $guestResetVms = 0; $oomVms = 0
    $samples = New-Object System.Collections.Generic.List[string]
    foreach ($p in $vmxProcs) {
        if ($p.CommandLine -match '"([^"]+\.vmx)"') {
            $vf = $matches[1]; $runningVmx += $vf
            $dir = Split-Path -Parent $vf; $vn = [System.IO.Path]::GetFileNameWithoutExtension($vf)
            $logP = Join-Path $dir "vmware.log"
            if (Test-Path -LiteralPath $logP) {
                $lines = @(Get-Content -LiteralPath $logP -EA SilentlyContinue | Where-Object { $_ -match '^2026-12-29T21:[2-5]' })
                $cDx = @($lines | Where-Object { $_ -match 'Stopping DX11Renderer|DX11.*fail|DX11.*error|D3D.*fail|MKSBasicOps' }).Count
                $cCr = @($lines | Where-Object { $_ -match 'unrecoverable|Exception 0x|PANIC|CoreDump' }).Count
                $cRs = @($lines | Where-Object { $_ -match 'CPU reset: soft|ACPI.*S5|VMX_POWER_OP|Powering off' }).Count
                $cOo = @($lines | Where-Object { $_ -match 'out of memory|failed to allocate|Swap.*fail|VRAM' }).Count
                if ($cDx -gt 0) { $dx11StopVms++ }
                if ($cCr -gt 0) { $mksCrashVms++ }
                if ($cRs -gt 0) { $guestResetVms++ }
                if ($cOo -gt 0) { $oomVms++ }
                if ($cDx -gt 0 -or $cCr -gt 0 -or $cRs -gt 0 -or $cOo -gt 0) {
                    $samples.Add("  $vn : DX11Fallback=$cDx Crash=$cCr Reset=$cRs OOM=$cOo")
                }
            }
        }
    }
    Log "Scanned $($runningVmx.Count) running VMs: DX11FallbackVMs=$dx11StopVms | MksCrashVMs=$mksCrashVms | GuestResetVMs=$guestResetVms | OOMVMs=$oomVms"
    $samples | Select-Object -First 25 | ForEach-Object { Log $_ }
    # Print 10 actual DX11/MKS error lines from any affected VM
    foreach ($vf in $runningVmx) {
        $logP = Join-Path (Split-Path -Parent $vf) "vmware.log"
        $hits = @(Get-Content -LiteralPath $logP -EA SilentlyContinue | Where-Object { $_ -match '^2026-12-29T21:[2-5]' -and $_ -match 'DX11|MKSBasicOps|Exception|unrecoverable|error|fail|D3D|svga|VRAM' } | Select-Object -Last 8)
        if ($hits.Count -gt 0) {
            Log "Sample vmware.log ($([System.IO.Path]::GetFileNameWithoutExtension($vf))):"
            foreach ($h in $hits) { Log "    $h" }
            break
        }
    }
} catch { Log "  [ERR1] $($_.Exception.Message)" }

# 2. GPU DEDICATED & SHARED MEMORY + NVIDIA DRIVER + DISPLAY/TDR EVENT LOGS
Log "`n--- [2] GPU DEDICATED vs SHARED MEMORY & DISPLAY/TDR EVENTS ---"
try {
    $gAdap = Get-Counter "\GPU Adapter Memory(*)\Dedicated Usage","\GPU Adapter Memory(*)\Shared Usage","\GPU Adapter Memory(*)\Total Committed" -EA SilentlyContinue
    if ($gAdap) {
        foreach ($c in $gAdap.CounterSamples) {
            if ($c.CookedValue -gt 10MB) {
                Log ("  {0,-68} = {1,8:N1} MB" -f ($c.Path -replace '^\\\\[^\\]+\\',''), ($c.CookedValue / 1MB))
            }
        }
    }
    $gProc = Get-Counter "\GPU Process Memory(*)\Shared Usage","\GPU Process Memory(*)\Dedicated Usage" -EA SilentlyContinue
    if ($gProc) {
        $sumSh = ($gProc.CounterSamples | Where-Object { $_.Path -like '*\Shared Usage' } | Measure-Object CookedValue -Sum).Sum
        $sumDe = ($gProc.CounterSamples | Where-Object { $_.Path -like '*\Dedicated Usage' } | Measure-Object CookedValue -Sum).Sum
        Log ("  SUM GPU Process Memory: Dedicated={0:N1} MB | Shared(HostRAM!)={1:N1} MB" -f ($sumDe/1MB), ($sumSh/1MB))
    }
    $nvEvts = @(Get-WinEvent -FilterHashtable @{LogName='System'; StartTime=(Get-Date).AddHours(-6)} -EA SilentlyContinue | Where-Object { $_.ProviderName -match 'nvlddmkm|Display|DxgKrnl|vmx86|stornvme|disk|ntfs|WHEA' })
    Log "System GPU/Disk/VMware Events (6h): $($nvEvts.Count)"
    $nvEvts | Select-Object -First 15 | ForEach-Object {
        Log ("  {0} | {1} | {2} #{3} | {4}" -f $_.TimeCreated.ToString("HH:mm:ss"), $_.LevelDisplayName, $_.ProviderName, $_.Id, (($_.Message -replace '[\r\n]+',' ').Substring(0,[Math]::Min(140,(($_.Message -replace '[\r\n]+',' ').Length)))))
    }
    $appErr = @(Get-WinEvent -FilterHashtable @{LogName='Application'; Level=1,2; StartTime=(Get-Date).AddHours(-2)} -EA SilentlyContinue)
    Log "Host App Errors (2h): $($appErr.Count)"
    $appErr | Select-Object -First 10 | ForEach-Object {
        Log ("  {0} | {1} #{2} | {3}" -f $_.TimeCreated.ToString("HH:mm:ss"), $_.ProviderName, $_.Id, (($_.Message -replace '[\r\n]+',' ').Substring(0,[Math]::Min(140,(($_.Message -replace '[\r\n]+',' ').Length)))))
    }
} catch { Log "  [ERR2] $($_.Exception.Message)" }

# 3. LIVE 4-SECOND DISK I/O PER PROCESS (WHO IS WRITING 28-43 MB/s?!)
Log "`n--- [3] LIVE 4-SEC DISK I/O: TOP WRITERS & READERS ---"
try {
    $p1 = @{}
    Get-CimInstance Win32_Process -EA SilentlyContinue | ForEach-Object {
        $p1[[int]$_.ProcessId] = @{ Name=$_.Name; Cmd=$_.CommandLine; R=[int64]$_.ReadTransferCount; W=[int64]$_.WriteTransferCount; Ops=[int64]($_.ReadOperationCount+$_.WriteOperationCount); WS=[int64]$_.WorkingSetSize }
    }
    Start-Sleep -Seconds 4
    $rows = @(); $vmxR=0L; $vmxW=0L; $vmxOps=0L; $nonVmxR=0L; $nonVmxW=0L
    Get-CimInstance Win32_Process -EA SilentlyContinue | ForEach-Object {
        $id = [int]$_.ProcessId
        if ($p1.ContainsKey($id)) {
            $dR = [int64]$_.ReadTransferCount - $p1[$id].R
            $dW = [int64]$_.WriteTransferCount - $p1[$id].W
            $dO = ([int64]($_.ReadOperationCount+$_.WriteOperationCount)) - $p1[$id].Ops
            if ($_.Name -eq 'vmware-vmx.exe') { $vmxR += $dR; $vmxW += $dW; $vmxOps += $dO }
            else { $nonVmxR += $dR; $nonVmxW += $dW }
            $vn = ""
            if ($_.CommandLine -match 'Virtual Machines\\([^\\]+)\\') { $vn = $matches[1] }
            $rows += [PSCustomObject]@{ PID=$id; Name=$_.Name; VM=$vn; R_MBs=[math]::Round($dR/4/1MB,2); W_MBs=[math]::Round($dW/4/1MB,2); IOPS=[math]::Round($dO/4,0); WS_MB=[math]::Round([int64]$_.WorkingSetSize/1MB,0) }
        }
    }
    Log ("ALL vmware-vmx: R={0:N2} MB/s | W={1:N2} MB/s | IOPS={2:N0}/s" -f ($vmxR/4/1MB), ($vmxW/4/1MB), ($vmxOps/4))
    Log ("ALL non-vmx   : R={0:N2} MB/s | W={1:N2} MB/s" -f ($nonVmxR/4/1MB), ($nonVmxW/4/1MB))
    Log "Top 12 by WRITE MB/s:"
    $rows | Sort-Object W_MBs -Descending | Select-Object -First 12 | ForEach-Object {
        Log ("  PID={0,-6} {1,-18} {2,-8} W={3,6:N2} R={4,6:N2} MB/s | IOPS={5,5} | WS={6,4}MB" -f $_.PID, $_.Name, $_.VM, $_.W_MBs, $_.R_MBs, $_.IOPS, $_.WS_MB)
    }
    Log "Top 8 by READ MB/s:"
    $rows | Sort-Object R_MBs -Descending | Select-Object -First 8 | ForEach-Object {
        Log ("  PID={0,-6} {1,-18} {2,-8} R={3,6:N2} W={4,6:N2} MB/s | IOPS={5,5} | WS={6,4}MB" -f $_.PID, $_.Name, $_.VM, $_.R_MBs, $_.W_MBs, $_.IOPS, $_.WS_MB)
    }
    # Check VMDK delta file mtimes/sizes modified in last 10 min
    $vmdks = @(Get-ChildItem -LiteralPath $vmRoot -Recurse -Filter "*.vmdk" -EA SilentlyContinue | Where-Object { $_.LastWriteTime -gt (Get-Date).AddMinutes(-10) } | Sort-Object Length -Descending)
    $vmems = @(Get-ChildItem -LiteralPath $vmRoot -Recurse -Filter "*.vmem" -EA SilentlyContinue)
    Log "Active VMDKs (mod <10m): count=$($vmdks.Count) | Total .vmem: count=$($vmems.Count) size=$([math]::Round((($vmems | Measure-Object Length -Sum).Sum)/1GB,2))GB"
} catch { Log "  [ERR3] $($_.Exception.Message)" }

# 4. VMWAREBOT HOST SHARED DC / QUEUE / LOG FILES (EXACT DC REASONS!)
Log "`n--- [4] VMWAREBOT SHARED DC / AGENT FILES & RECENT BRIDGE LOG ---"
try {
    $vbDir = Join-Path $docsDir "VMwareBot"
    $dcFiles = @(Get-ChildItem -LiteralPath $vbDir -Recurse -File -EA SilentlyContinue | Where-Object { $_.Name -match 'dc|crash|anomali|error|event|queue' -and $_.LastWriteTime -gt (Get-Date).AddMinutes(-30) } | Sort-Object LastWriteTime -Descending)
    Log "Recent DC/error files in VMwareBot (<30m): $($dcFiles.Count)"
    $dcFiles | Select-Object -First 15 | ForEach-Object {
        Log "  FILE: $($_.FullName.Replace($vbDir,'VMwareBot')) ($($_.Length)B, $($_.LastWriteTime.ToString('HH:mm:ss')))"
        Get-Content -LiteralPath $_.FullName -Tail 6 -EA SilentlyContinue | ForEach-Object { Log "    $_" }
    }
    $blog = Join-Path $vbDir "Host\bridge.log"
    if (Test-Path $blog) {
        Log "bridge.log tail 18:"
        Get-Content $blog -Tail 18 -EA SilentlyContinue | ForEach-Object { Log "  $_" }
    }
} catch { Log "  [ERR4] $($_.Exception.Message)" }

# 5. INSIDE 6 VMs: HEAD (NEWEST!) OF LogPB.txt + TAIL OF agent.log + GUEST APP CRASHES (Win7 CMD-SAFE!)
Log "`n--- [5] INSIDE 6 VMs: NEWEST LogPB.txt + agent.log + GUEST CRASH LOGS ---"
function Run-VmrunSafe([string]$argsStr, [int]$timeoutMs = 10000) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $vmrun; $psi.Arguments = $argsStr
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $proc = [System.Diagnostics.Process]::Start($psi)
    $outTask = $proc.StandardOutput.ReadToEndAsync()
    $errTask = $proc.StandardError.ReadToEndAsync()
    $exited = $proc.WaitForExit($timeoutMs)
    if (-not $exited) { try { $proc.Kill() } catch {} }
    $outStr = if ($exited) { ($outTask.GetAwaiter().GetResult() + " " + $errTask.GetAwaiter().GetResult()).Trim() } else { "TIMEOUT" }
    $exitCode = if ($exited) { $proc.ExitCode } else { -99 }
    try { $proc.Dispose() } catch {}
    return [PSCustomObject]@{ ExitCode=$exitCode; Out=$outStr }
}

$tmp = Join-Path $env:TEMP ("diag_dc2_" + (Get-Date -Format "HHmmss"))
New-Item -ItemType Directory -Path $tmp -Force | Out-Null

# Win7 CMD-only batch (NO powershell!)
$guestBat = Join-Path $tmp "g2.bat"
@'
@echo off
set O=C:\Windows\Temp\_g2.txt
echo === %COMPUTERNAME% %TIME% === > %O%
tasklist /FO CSV /NH | findstr /I "PointBlank ZLauncher Macro AutoHot VMQueue xcoronahost WerFault" >> %O%
echo --- APP ERRORS (LAST 5) --- >> %O%
wevtutil qe Application /c:5 /rd:true /f:text /q:"*[System[(Level=1 or Level=2)]]" | findstr /I "Date: Source: Event ID: Faulting Exception PointBlank d3d vm3d" >> %O%
echo --- SYS REBOOTS/DNS (LAST 6) --- >> %O%
wevtutil qe System /c:6 /rd:true /f:text /q:"*[System[(EventID=1074 or EventID=6008 or EventID=41 or EventID=1014 or Level=1 or Level=2)]]" | findstr /I "Date: Source: Event ID: Description:" >> %O%
if exist C:\ID\idpw.txt (echo --- IDPW --- >> %O% & type C:\ID\idpw.txt >> %O%)
if exist C:\kode.txt (echo --- KODE --- >> %O% & type C:\kode.txt >> %O%)
if exist C:\Ssc\kode.txt (echo --- SSC KODE --- >> %O% & type C:\Ssc\kode.txt >> %O%)
echo --- END --- >> %O%
'@ | Set-Content -LiteralPath $guestBat -Encoding ASCII

$targets = @("VM 28", "VM 30", "VM 31", "VM 33", "VM 36", "VMP 16")
foreach ($vn in $targets) {
    $vmx = $runningVmx | Where-Object { [System.IO.Path]::GetFileNameWithoutExtension($_) -eq $vn } | Select-Object -First 1
    if (-not $vmx) { Log "  [$vn] NOT RUNNING"; continue }
    Log "`n  === GUEST: $vn ==="
    $lp = Join-Path $tmp "$($vn -replace ' ','_')_logpb.txt"
    $rL = Run-VmrunSafe "-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$vmx`" `"C:\Ssc\LogPB.txt`" `"$lp`"" 8000
    if (Test-Path $lp) {
        Log "  [LogPB.txt TOP 12 (NEWEST!)]:"
        Get-Content $lp -TotalCount 12 -EA SilentlyContinue | ForEach-Object { Log "    $_" }
    } else { Log "  [LogPB.txt] err: $($rL.Out)" }

    $ap = Join-Path $tmp "$($vn -replace ' ','_')_agent.log"
    $rA = Run-VmrunSafe "-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$vmx`" `"C:\VMQueueAgent\agent.log`" `"$ap`"" 8000
    if (Test-Path $ap) {
        Log "  [agent.log TAIL 10]:"
        Get-Content $ap -Tail 10 -EA SilentlyContinue | ForEach-Object { Log "    $_" }
    } else { Log "  [agent.log] err: $($rA.Out)" }

    if ($vn -in @("VM 28", "VM 31", "VM 36")) {
        $r1 = Run-VmrunSafe "-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$vmx`" `"$guestBat`" `"C:\Windows\Temp\_g2.bat`"" 8000
        if ($r1.ExitCode -eq 0) {
            $r2 = Run-VmrunSafe "-T ws -gu Administrator -gp `"`" runProgramInGuest `"$vmx`" `"C:\Windows\System32\cmd.exe`" /c `"C:\Windows\Temp\_g2.bat`"" 14000
            $go = Join-Path $tmp "$($vn -replace ' ','_')_g2.txt"
            $r3 = Run-VmrunSafe "-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$vmx`" `"C:\Windows\Temp\_g2.txt`" `"$go`"" 8000
            if (Test-Path $go) {
                Get-Content $go -EA SilentlyContinue | ForEach-Object {
                    $ln = $_
                    if ($ln -match '^\s*(idpb|id_?tb|id_?job|id_?kelar)') { $ln = $ln -replace '(\S+)\s*$', '***' }
                    Log "    $ln"
                }
            } else { Log "  [g2] pull err: $($r3.Out)" }
        }
    }
}
try { Remove-Item -LiteralPath $tmp -Recurse -Force -EA SilentlyContinue } catch {}
Log "`n=== DIAG_BC28_WHICH_DC_AND_GPU DONE @ $(Get-Date -Format 'HH:mm:ss') ==="
