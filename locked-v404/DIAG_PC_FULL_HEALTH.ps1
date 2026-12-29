<#
.SYNOPSIS
    DIAG_PC_FULL_HEALTH.ps1 — Comprehensive 100% READ-ONLY full-stack diagnostic for any PB farm PC:
    CPU/Thermal/RAM/Mobo/BIOS, GPU/Driver/NVIDIA Overlay/VRAM, SSD SMART/I/O, Network/ISP ping/NAT/DHCP,
    all running VMX/MAC/vmware.log (DX11/Crash/Reset/SlowSCSI), bridge.log/BC.log, and 4 sample guests (LogPB+agent.log+WinEvent).
#>
$ErrorActionPreference = "Continue"
function Log([string]$m) { [Console]::WriteLine($m) }

$docsDir = [Environment]::GetFolderPath("MyDocuments")
$vmRoot  = Join-Path $docsDir "Virtual Machines"
$vmrun   = "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe"
if (-not (Test-Path $vmrun)) { $vmrun = "C:\Program Files\VMware\VMware Workstation\vmrun.exe" }

Log "======================================================================"
Log "  DIAG_PC_FULL_HEALTH v1.0 | HOST=$($env:COMPUTERNAME) | $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')"
Log "======================================================================"

# 1. CPU, MOBO, BIOS, RAM DIMMs, OS, POWER PLAN
Log "`n--- [1] CPU, MOBO, BIOS, RAM HARDWARE & OS ---"
try {
    $os = Get-CimInstance Win32_OperatingSystem
    $cs = Get-CimInstance Win32_ComputerSystem
    Log "OS: $($os.Caption) Build=$($os.BuildNumber) | LastBoot=$($os.LastBootUpTime) | RAM Total=$([math]::Round($cs.TotalPhysicalMemory/1GB,2))GB Free=$([math]::Round($os.FreePhysicalMemory/1MB,2))GB"
    Get-CimInstance Win32_Processor -EA SilentlyContinue | ForEach-Object {
        Log "CPU: $($_.Name) | Cores=$($_.NumberOfCores) Threads=$($_.NumberOfLogicalProcessors) | MaxClock=$($_.MaxClockSpeed)MHz CurClock=$($_.CurrentClockSpeed)MHz Load=$($_.LoadPercentage)%"
    }
    Get-CimInstance Win32_BaseBoard -EA SilentlyContinue | ForEach-Object { Log "Mobo: $($_.Manufacturer) $($_.Product)" }
    Get-CimInstance Win32_BIOS -EA SilentlyContinue | ForEach-Object { Log "BIOS: $($_.SMBIOSBIOSVersion) ($($_.ReleaseDate))" }
    Get-CimInstance Win32_PhysicalMemory -EA SilentlyContinue | ForEach-Object {
        Log "RAM DIMM: $($_.DeviceLocator) | $([math]::Round($_.Capacity/1GB,0))GB | Speed=$($_.Speed)MHz Conf=$($_.ConfiguredClockSpeed)MHz | Mfr=$($_.Manufacturer) Part=$($_.PartNumber)"
    }
    Log "PowerScheme: $((powercfg /getactivescheme 2>&1) -join ' ')"
    $cpuThrottle = (powercfg /query SCHEME_CURRENT SUB_PROCESSOR PROCTHROTTLEMAX 2>&1 | Select-String "Current AC Power Setting Index") -join " "
    Log "CPU MaxState AC: $cpuThrottle"
    # Check CPU freq/perf counters
    $cc = Get-Counter "\Processor Information(_Total)\% Processor Performance","\Processor Information(_Total)\% Processor Utility","\Processor Information(_Total)\Processor Frequency" -SampleInterval 1 -MaxSamples 1 -EA SilentlyContinue
    if ($cc) {
        foreach ($s in $cc.CounterSamples) { Log ("  {0,-54} = {1:N1}" -f ($s.Path -replace '^\\\\[^\\]+\\',''), $s.CookedValue) }
    }
} catch { Log "  [ERR1] $($_.Exception.Message)" }

# 2. MEMORY BREAKDOWN, PAGEFILE, MMAGENT, DEFENDER
Log "`n--- [2] MEMORY, KERNEL POOL, PAGEFILE, MMAGENT & DEFENDER ---"
try {
    $mc = Get-Counter "\Memory\Available MBytes","\Memory\Committed Bytes","\Memory\Commit Limit","\Memory\Pool Nonpaged Bytes","\Memory\Pool Paged Bytes","\Memory\Cache Bytes","\Memory\Pages/sec","\Memory\Pages Input/sec","\Memory\Pages Output/sec","\PhysicalDisk(_Total)\% Disk Time","\PhysicalDisk(_Total)\Current Disk Queue Length","\PhysicalDisk(_Total)\Disk Read Bytes/sec","\PhysicalDisk(_Total)\Disk Write Bytes/sec","\PhysicalDisk(_Total)\Avg. Disk sec/Read","\PhysicalDisk(_Total)\Avg. Disk sec/Write" -SampleInterval 1 -MaxSamples 1 -EA SilentlyContinue
    foreach ($c in $mc.CounterSamples) {
        $p = ($c.Path -replace '^\\\\[^\\]+\\',''); $v = $c.CookedValue
        if ($p -match 'Bytes$' -and $p -notmatch '/sec') { Log ("  {0,-46} = {1,8:N1} MB" -f $p, ($v/1MB)) }
        elseif ($p -match 'Bytes/sec') { Log ("  {0,-46} = {1,8:N2} MB/s" -f $p, ($v/1MB)) }
        else { Log ("  {0,-46} = {1,8:N3}" -f $p, $v) }
    }
    Get-CimInstance Win32_PageFileUsage -EA SilentlyContinue | ForEach-Object {
        Log "Pagefile: $($_.Name) Alloc=$($_.AllocatedBaseSize)MB Cur=$($_.CurrentUsage)MB Peak=$($_.PeakUsage)MB"
    }
    $mm = Get-MMAgent -EA SilentlyContinue
    Log "MMAgent: MemComp=$($mm.MemoryCompression) PageComb=$($mm.PageCombining)"
    $topNon = Get-Process -EA SilentlyContinue | Where-Object { $_.ProcessName -ne 'vmware-vmx' } | Sort-Object WorkingSet64 -Descending | Select-Object -First 8
    Log "Top 8 non-vmx WS: $(($topNon | ForEach-Object { "$($_.ProcessName)(WS=$([math]::Round($_.WorkingSet64/1MB,0))MB,Priv=$([math]::Round($_.PrivateMemorySize64/1MB,0))MB)" }) -join '; ')"
} catch { Log "  [ERR2] $($_.Exception.Message)" }

# 3. GPU, DRIVER, VRAM, NVIDIA OVERLAY / SHADOWPLAY, GPU PROCESS MEMORY
Log "`n--- [3] GPU, DRIVER, VRAM, NVIDIA OVERLAY & EVENT ERRORS ---"
try {
    Get-CimInstance Win32_VideoController -EA SilentlyContinue | ForEach-Object {
        Log "GPU: $($_.Name) | Driver=$($_.DriverVersion) Date=$($_.DriverDate) Inf=$($_.InfFilename)"
    }
    $nvSmi = "C:\Windows\System32\nvidia-smi.exe"
    if (-not (Test-Path $nvSmi)) { $nvSmi = "C:\Program Files\NVIDIA Corporation\NVSMI\nvidia-smi.exe" }
    if (Test-Path $nvSmi) {
        (& $nvSmi --query-gpu=name,driver_version,pstate,temperature.gpu,fan.speed,power.draw,memory.used,memory.total,utilization.gpu,pcie.link.gen.current,pcie.link.width.current --format=csv,noheader 2>&1) | ForEach-Object { Log "nvidia-smi: $_" }
    }
    $nvProcs = @(Get-Process -EA SilentlyContinue | Where-Object { $_.ProcessName -match 'nv|nvidia|Overlay|FrameView' })
    Log "NVIDIA procs ($($nvProcs.Count)): $(($nvProcs | ForEach-Object { "$($_.ProcessName)(WS=$([math]::Round($_.WorkingSet64/1MB,0))MB,Priv=$([math]::Round($_.PrivateMemorySize64/1MB,0))MB)" }) -join '; ')"
    $spKey = "HKCU:\Software\NVIDIA Corporation\Global\ShadowPlay\NVSPCAPS"
    if (Test-Path $spKey) {
        $props = Get-ItemProperty -LiteralPath $spKey -EA SilentlyContinue
        $spSummary = @("IsShadowPlayEnabled","RecEnabled","DwmDvrEnabledV1","HLEnabled") | ForEach-Object {
            $v = $props.$_; if ($v -is [byte[]]) { "$_=$($v[0])" } else { "$_=$v" }
        }
        Log "ShadowPlay Reg: $($spSummary -join ' | ')"
    } else { Log "ShadowPlay Reg: (NOT PRESENT)" }
    $gAdap = Get-Counter "\GPU Adapter Memory(*)\Dedicated Usage","\GPU Adapter Memory(*)\Shared Usage","\GPU Adapter Memory(*)\Total Committed" -EA SilentlyContinue
    if ($gAdap) {
        foreach ($c in $gAdap.CounterSamples) {
            if ($c.CookedValue -gt 10MB) { Log ("  {0,-66} = {1,8:N1} MB" -f ($c.Path -replace '^\\\\[^\\]+\\',''), ($c.CookedValue/1MB)) }
        }
    }
    $gp = Get-Counter "\GPU Process Memory(*)\Dedicated Usage","\GPU Process Memory(*)\Shared Usage" -EA SilentlyContinue
    if ($gp) {
        $byPid = @{}
        foreach ($c in $gp.CounterSamples) {
            if ($c.Path -match 'pid_(\d+)_') {
                $pidN = [int]$matches[1]
                if (-not $byPid.ContainsKey($pidN)) { $byPid[$pidN] = @{ Ded=0.0; Sha=0.0 } }
                if ($c.Path -like '*\Dedicated Usage') { $byPid[$pidN].Ded += $c.CookedValue }
                if ($c.Path -like '*\Shared Usage') { $byPid[$pidN].Sha += $c.CookedValue }
            }
        }
        Log "Top 6 GPU Mem Consumers:"
        $byPid.GetEnumerator() | Sort-Object { $_.Value.Ded } -Descending | Select-Object -First 6 | ForEach-Object {
            $pn = try { (Get-Process -Id $_.Key -EA Stop).ProcessName } catch { "?" }
            Log ("  PID={0,-6} {1,-18} Ded={2,7:N1} MB | Shared={3,7:N1} MB" -f $_.Key, $pn, ($_.Value.Ded/1MB), ($_.Value.Sha/1MB))
        }
    }
    $sysErr = @(Get-WinEvent -FilterHashtable @{LogName='System'; Level=1,2,3; StartTime=(Get-Date).AddHours(-24)} -EA SilentlyContinue)
    Log "System Errors/Warnings (24h): $($sysErr.Count)"
    $sysErr | Group-Object ProviderName, Id | Sort-Object Count -Descending | Select-Object -First 8 | ForEach-Object {
        $msg = (($_.Group[0].Message -replace '[\r\n]+',' ') + " ").Substring(0,[Math]::Min(120, (($_.Group[0].Message -replace '[\r\n]+',' ') + " ").Length))
        Log ("  [{0,4}x] {1,-42} | {2}" -f $_.Count, $_.Name, $msg)
    }
    $appErr = @(Get-WinEvent -FilterHashtable @{LogName='Application'; Level=1,2; StartTime=(Get-Date).AddHours(-24)} -EA SilentlyContinue)
    Log "App Errors (24h): $($appErr.Count)"
    $appErr | Group-Object ProviderName, Id | Sort-Object Count -Descending | Select-Object -First 6 | ForEach-Object {
        $msg = (($_.Group[0].Message -replace '[\r\n]+',' ') + " ").Substring(0,[Math]::Min(120, (($_.Group[0].Message -replace '[\r\n]+',' ') + " ").Length))
        Log ("  [{0,4}x] {1,-42} | {2}" -f $_.Count, $_.Name, $msg)
    }
} catch { Log "  [ERR3] $($_.Exception.Message)" }

# 4. SSD SMART & LIVE 3-SEC I/O
Log "`n--- [4] SSD SMART & LIVE 3-SEC I/O ---"
try {
    Get-PhysicalDisk -EA SilentlyContinue | ForEach-Object {
        $rel = $_ | Get-StorageReliabilityCounter -EA SilentlyContinue
        Log "SSD: $($_.FriendlyName) | FW=$($_.FirmwareVersion) | Bus=$($_.BusType) | Health=$($_.HealthStatus) | Temp=$($rel.Temperature)C | Wear=$($rel.Wear)% | ReadLatMax=$($rel.ReadLatencyMax)ms WriteLatMax=$($rel.WriteLatencyMax)ms"
    }
    Get-Volume -DriveLetter C -EA SilentlyContinue | ForEach-Object {
        Log "Vol C: Free=$([math]::Round($_.SizeRemaining/1GB,1))/$([math]::Round($_.Size/1GB,1))GB ($([math]::Round(100*$_.SizeRemaining/$_.Size,1))%)"
    }
    $p1 = @{}
    Get-CimInstance Win32_Process -EA SilentlyContinue | ForEach-Object {
        $p1[[int]$_.ProcessId] = @{ R=[int64]$_.ReadTransferCount; W=[int64]$_.WriteTransferCount; Ops=[int64]($_.ReadOperationCount+$_.WriteOperationCount) }
    }
    Start-Sleep -Seconds 3
    $vmxR=0L; $vmxW=0L; $vmxO=0L; $nonR=0L; $nonW=0L
    Get-CimInstance Win32_Process -EA SilentlyContinue | ForEach-Object {
        $id = [int]$_.ProcessId
        if ($p1.ContainsKey($id)) {
            $dR = [int64]$_.ReadTransferCount - $p1[$id].R; $dW = [int64]$_.WriteTransferCount - $p1[$id].W
            $dO = ([int64]($_.ReadOperationCount+$_.WriteOperationCount)) - $p1[$id].Ops
            if ($_.Name -eq 'vmware-vmx.exe') { $vmxR += $dR; $vmxW += $dW; $vmxO += $dO }
            else { $nonR += $dR; $nonW += $dW }
        }
    }
    Log ("Live 3s I/O: vmware-vmx R={0:N2}MB/s W={1:N2}MB/s IOPS={2:N0}/s | non-vmx R={3:N2}MB/s W={4:N2}MB/s" -f ($vmxR/3/1MB), ($vmxW/3/1MB), ($vmxO/3), ($nonR/3/1MB), ($nonW/3/1MB))
} catch { Log "  [ERR4] $($_.Exception.Message)" }

# 5. RUNNING VMX, MACS, VMWARE.LOG AUDIT (LAST 6H)
Log "`n--- [5] RUNNING VMs: VMX SETTINGS, MACS & vmware.log AUDIT ---"
$runningVmx = @()
try {
    $vmxProcs = @(Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe'" -EA SilentlyContinue)
    $macMap = @{}; $memSizes = @{}; $vramSizes = @{}; $pshareOn = 0; $trimSet = 0; $totWS = 0L
    $dxVms = 0; $crVms = 0; $rsVms = 0; $slVms = 0; $slTot = 0; $maxSl = 0.0
    $resetList = @()
    $sinceRe = '^2026-12-29T(1[6-9]|2[0-3]):'
    foreach ($p in $vmxProcs) {
        $totWS += [int64]$p.WorkingSetSize
        if ($p.CommandLine -match '"([^"]+\.vmx)"') {
            $vf = $matches[1]; $runningVmx += $vf
            $vn = [System.IO.Path]::GetFileNameWithoutExtension($vf)
            if (Test-Path -LiteralPath $vf) {
                $txt = Get-Content -LiteralPath $vf -Raw -EA SilentlyContinue
                $mac = if ($txt -match 'ethernet0\.(?:generatedAddress|address)\s*=\s*"([^"]+)"') { $matches[1].ToUpper() } else { "(NONE)" }
                if (-not $macMap.ContainsKey($mac)) { $macMap[$mac] = @() }
                $macMap[$mac] += $vn
                $ms = if ($txt -match '(?m)^memsize\s*=\s*"([^"]+)"') { $matches[1] } else { "(def)" }
                $memSizes[$ms] = [int]$memSizes[$ms] + 1
                $vr = if ($txt -match '(?m)^svga\.vramSize\s*=\s*"([^"]+)"') { $matches[1] } else { "(def)" }
                $vramSizes[$vr] = [int]$vramSizes[$vr] + 1
                if ($txt -match '(?m)^sched\.mem\.pshare\.enable\s*=\s*"TRUE"') { $pshareOn++ }
                if ($txt -match '(?m)^MemTrimRate\s*=') { $trimSet++ }
            }
            $lp = Join-Path (Split-Path -Parent $vf) "vmware.log"
            if (Test-Path -LiteralPath $lp) {
                $lines = @(Get-Content -LiteralPath $lp -EA SilentlyContinue | Where-Object { $_ -match $sinceRe })
                $cDx = @($lines | Where-Object { $_ -match 'Stopping DX11Renderer' }).Count
                $cCr = @($lines | Where-Object { $_ -match 'unrecoverable|Exception 0x|PANIC' }).Count
                $cRs = @($lines | Where-Object { $_ -match 'CPU reset: soft|ACPI.*S5|Powering off' }).Count
                $sl  = @($lines | Where-Object { $_ -match 'scsi0:0: Command .* took ([0-9.]+) seconds' })
                if ($cDx -gt 0) { $dxVms++ }
                if ($cCr -gt 0) { $crVms++ }
                if ($cRs -gt 0) { $rsVms++; $resetList += "$vn($cRs)" }
                if ($sl.Count -gt 0) {
                    $slVms++; $slTot += $sl.Count
                    foreach ($sLine in $sl) { if ($sLine -match 'took ([0-9.]+) seconds' -and [double]$matches[1] -gt $maxSl) { $maxSl = [double]$matches[1] } }
                }
            }
        }
    }
    $dupMacs = @($macMap.GetEnumerator() | Where-Object { $_.Value.Count -gt 1 })
    Log "Running VMX=$($vmxProcs.Count) | TotalWS=$([math]::Round($totWS/1GB,2))GB | memsize=$((($memSizes.GetEnumerator()|ForEach-Object{"$($_.Key)=$($_.Value)"}) -join ',')) | vramSize=$((($vramSizes.GetEnumerator()|ForEach-Object{"$($_.Key)=$($_.Value)"}) -join ',')) | pshare=$pshareOn | trim=$trimSet"
    Log "UniqueMACs=$($macMap.Count)/$($runningVmx.Count) | DupMACs=$($dupMacs.Count)"
    Log "vmware.log (16:00-now): DX11FallbackVMs=$dxVms | MksCrashVMs=$crVms | GuestResetVMs=$rsVms [$($resetList -join ', ')] | SlowSCSI_VMs=$slVms (cmds=$slTot max=${maxSl}s)"
    # Also check how many VM folders exist total vs running!
    $allVmDirs = @(Get-ChildItem -LiteralPath $vmRoot -Directory -EA SilentlyContinue | Sort-Object Name)
    Log "Total VM folders in Virtual Machines: $($allVmDirs.Count) | Running names: $(($runningVmx | ForEach-Object { [System.IO.Path]::GetFileNameWithoutExtension($_) } | Sort-Object) -join ', ')"
} catch { Log "  [ERR5] $($_.Exception.Message)" }

# 6. NETWORK, ISP PACKET LOSS / JITTER, PB TCP CONNECTIONS, NAT/DHCP
Log "`n--- [6] NETWORK, ISP PACKET LOSS/JITTER & PB TCP ---"
try {
    Get-NetAdapter -EA SilentlyContinue | ForEach-Object {
        $st = Get-NetAdapterStatistics -Name $_.Name -EA SilentlyContinue
        Log "  NIC '$($_.Name)' ($($_.InterfaceDescription)): $($_.Status) $($_.LinkSpeed) | RxErr=$($st.ReceivedPacketErrors) RxDrop=$($st.ReceivedDiscardedPackets) TxErr=$($st.OutboundPacketErrors) TxDrop=$($st.OutboundDiscardedPackets)"
    }
    $ipCfg = Get-NetIPConfiguration -EA SilentlyContinue | Where-Object { $_.IPv4DefaultGateway } | Select-Object -First 1
    if ($ipCfg) {
        $gw = $ipCfg.IPv4DefaultGateway.NextHop
        Log "  HostIP=$($ipCfg.IPv4Address.IPAddress) GW=$gw DNS=$($ipCfg.DNSServer.ServerAddresses -join ',')"
        $tcps = @(Get-NetTCPConnection -EA SilentlyContinue)
        $pbPorts = @($tcps | Where-Object { $_.RemotePort -in @(39190,39100,40000,40001,40002,40003,40004,40005,40006,40007,40008,40009,40010,49100) })
        $pbBySt = $pbPorts | Group-Object State | ForEach-Object { "$($_.Name)=$($_.Count)" }
        $pbIp = ($pbPorts | Where-Object { $_.State -eq 'Established' } | Select-Object -First 1).RemoteAddress
        Log "  TCP All=$($tcps.Count) | PB-Ports=$($pbPorts.Count) ($($pbBySt -join ', ')) | SamplePB_IP=$pbIp"
        $pingTargets = @($gw, "1.1.1.1", "8.8.8.8")
        if ($pbIp) { $pingTargets += $pbIp }
        foreach ($tgt in $pingTargets) {
            $pOut = (ping -n 10 -w 1000 $tgt 2>&1) -join " | "
            $loss = if ($pOut -match 'Lost = (\d+) \((\d+% loss)\)') { $matches[2] } else { "?" }
            $rtt  = if ($pOut -match 'Minimum = (\d+ms), Maximum = (\d+ms), Average = (\d+ms)') { "min=$($matches[1]) max=$($matches[2]) avg=$($matches[3])" } else { "no-rtt" }
            Log "  Ping $tgt (10x): $loss | $rtt"
        }
    }
    $leasesPath = "C:\ProgramData\VMware\vmnetdhcp.leases"
    if (Test-Path $leasesPath) {
        $rawL = Get-Content -LiteralPath $leasesPath -Raw -EA SilentlyContinue
        $blocks = [regex]::Matches($rawL, 'lease\s+([0-9.]+)\s*\{([^}]+)\}')
        Log "  vmnetdhcp.leases: Size=$((Get-Item $leasesPath).Length)B blocks=$($blocks.Count)"
    }
} catch { Log "  [ERR6] $($_.Exception.Message)" }

# 7. BRIDGE.LOG, LIVE_VM_IDS, BC.LOG
Log "`n--- [7] VMWAREBOT BRIDGE.LOG, CONFIG & BC.LOG ---"
try {
    $hostDir = Join-Path $docsDir "VMwareBot\Host"
    $cfgP = Join-Path $hostDir "config.ini"
    if (Test-Path $cfgP) {
        Log "Host\config.ini:"
        Get-Content $cfgP -EA SilentlyContinue | ForEach-Object {
            if ($_ -match '(?i)(secret|token|pass)') { Log "  $(($_ -split '=')[0])=***" } else { Log "  $_" }
        }
    }
    $blog = Join-Path $hostDir "bridge.log"
    if (Test-Path $blog) {
        Log "bridge.log tail 18:"
        Get-Content $blog -Tail 18 -EA SilentlyContinue | ForEach-Object { Log "  $_" }
    }
    $bcLog = "C:\Zepetto\PointBlank ID\BC.log"
    if (Test-Path $bcLog) {
        $fi = Get-Item $bcLog
        Log "BC.log ($($fi.Length)B, $($fi.LastWriteTime.ToString('HH:mm:ss'))) tail 12:"
        Get-Content $bcLog -Tail 12 -EA SilentlyContinue | ForEach-Object { Log "  $_" }
    }
} catch { Log "  [ERR7] $($_.Exception.Message)" }

# 8. INSIDE 4 SAMPLE RUNNING VMs (LogPB TOP 12 + agent.log TAIL 10)
Log "`n--- [8] INSIDE 4 SAMPLE RUNNING VMs (LogPB NEWEST + agent.log) ---"
function Run-VmrunSafe([string]$argsStr, [int]$timeoutMs = 9000) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $vmrun; $psi.Arguments = $argsStr
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $proc = [System.Diagnostics.Process]::Start($psi)
    $outTask = $proc.StandardOutput.ReadToEndAsync(); $errTask = $proc.StandardError.ReadToEndAsync()
    $exited = $proc.WaitForExit($timeoutMs)
    if (-not $exited) { try { $proc.Kill() } catch {} }
    $outStr = if ($exited) { ($outTask.GetAwaiter().GetResult() + " " + $errTask.GetAwaiter().GetResult()).Trim() } else { "TIMEOUT" }
    $ec = if ($exited) { $proc.ExitCode } else { -99 }
    try { $proc.Dispose() } catch {}
    return [PSCustomObject]@{ ExitCode=$ec; Out=$outStr }
}
$tmp = Join-Path $env:TEMP ("diag_fh_" + (Get-Date -Format "HHmmss"))
New-Item -ItemType Directory -Path $tmp -Force | Out-Null
# Pick 4 spread-out running VMs (e.g., 1st, 9th, 18th, last)
$sortedVmx = @($runningVmx | Sort-Object)
$indices = @(0, [Math]::Min(8, $sortedVmx.Count-1), [Math]::Min(17, $sortedVmx.Count-1), ($sortedVmx.Count-1)) | Select-Object -Unique
foreach ($idx in $indices) {
    if ($idx -lt 0 -or $idx -ge $sortedVmx.Count) { continue }
    $vmx = $sortedVmx[$idx]; $vn = [System.IO.Path]::GetFileNameWithoutExtension($vmx)
    Log "`n  === GUEST: $vn ==="
    $lp = Join-Path $tmp "$($vn -replace ' ','_')_logpb.txt"
    $rL = Run-VmrunSafe "-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$vmx`" `"C:\Ssc\LogPB.txt`" `"$lp`"" 8000
    if (Test-Path $lp) {
        Log "  [LogPB.txt TOP 10 (NEWEST)]:"
        Get-Content $lp -TotalCount 10 -EA SilentlyContinue | ForEach-Object { Log "    $_" }
    } else { Log "  [LogPB.txt] err: $($rL.Out)" }
    $ap = Join-Path $tmp "$($vn -replace ' ','_')_agent.log"
    $rA = Run-VmrunSafe "-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$vmx`" `"C:\VMQueueAgent\agent.log`" `"$ap`"" 8000
    if (Test-Path $ap) {
        Log "  [agent.log TAIL 10]:"
        Get-Content $ap -Tail 10 -EA SilentlyContinue | ForEach-Object { Log "    $_" }
    } else { Log "  [agent.log] err: $($rA.Out)" }
}
try { Remove-Item -LiteralPath $tmp -Recurse -Force -EA SilentlyContinue } catch {}
Log "`n=== DIAG_PC_FULL_HEALTH DONE @ $(Get-Date -Format 'HH:mm:ss') ==="
