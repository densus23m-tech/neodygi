<#
.SYNOPSIS
    DIAG_BC28_ANOMALY.ps1 — Comprehensive 100% READ-ONLY forensics for PC BC 28 (SSD 100% stuck, DC on login, VM reboot loop, RAM/Pagefile/VMware/SMART/Network/Defender/EventLog).
#>
$ErrorActionPreference = "Continue"
function Log([string]$m) { [Console]::WriteLine($m) }

Log "======================================================================"
Log "  DIAG_BC28_ANOMALY v1.0 | HOST=$($env:COMPUTERNAME) | $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')"
Log "======================================================================"

# 1. MEMORY, COMMIT, PAGEFILE, MMAGENT
Log "`n--- [1] MEMORY, PAGEFILE & MMAGENT ---"
try {
    $cs = Get-CimInstance Win32_ComputerSystem
    $os = Get-CimInstance Win32_OperatingSystem
    $totGB = [math]::Round($cs.TotalPhysicalMemory / 1GB, 2)
    $freeGB = [math]::Round(($os.FreePhysicalMemory * 1KB) / 1GB, 2)
    $usedGB = [math]::Round($totGB - $freeGB, 2)
    $totV = [math]::Round(($os.TotalVirtualMemorySize * 1KB) / 1GB, 2)
    $freeV = [math]::Round(($os.FreeVirtualMemory * 1KB) / 1GB, 2)
    $usedV = [math]::Round($totV - $freeV, 2)
    Log "OS: $($os.Caption) $($os.Version) Build $($os.BuildNumber) | LastBoot: $($os.LastBootUpTime)"
    Log "RAM: Used=$usedGB / $totGB GB ($([math]::Round(100*$usedGB/$totGB,1))%) | Free=$freeGB GB"
    Log "Commit (RAM+Pagefile): Used=$usedV / $totV GB ($([math]::Round(100*$usedV/$totV,1))%)"
    foreach ($pf in @(Get-CimInstance Win32_PageFileUsage -EA SilentlyContinue)) {
        Log "Pagefile: $($pf.Name) | Alloc=$($pf.AllocatedBaseSize)MB | Cur=$($pf.CurrentUsage)MB | Peak=$($pf.PeakUsage)MB | Temp=$($pf.TempPageFile)"
    }
    foreach ($pfs in @(Get-CimInstance Win32_PageFileSetting -EA SilentlyContinue)) {
        Log "PagefileSetting: $($pfs.Name) | Init=$($pfs.InitialSize)MB | Max=$($pfs.MaximumSize)MB"
    }
    Log "AutoManagedPagefile: $($cs.AutomaticManagedPagefile)"
    $mm = Get-MMAgent -EA SilentlyContinue
    if ($mm) { Log "MMAgent: MemComp=$($mm.MemoryCompression) | PageComb=$($mm.PageCombining) | AppLaunch=$($mm.ApplicationLaunchPrefetching) | MaxOpApi=$($mm.MaxOperationAPIFiles)" }
    $memComp = Get-Process -Name "Memory Compression" -EA SilentlyContinue
    if ($memComp) { Log "Memory Compression Proc: WS=$([math]::Round($memComp.WorkingSet64/1MB,1))MB | Priv=$([math]::Round($memComp.PrivateMemorySize64/1MB,1))MB" }
} catch { Log "  [ERR1] $($_.Exception.Message)" }

# 2. PHYSICAL DISK, SMART, NVME HEALTH, LATENCY, TRIM
Log "`n--- [2] SSD PHYSICAL HEALTH, SMART & STORAGE COUNTERS ---"
try {
    foreach ($pd in @(Get-PhysicalDisk -EA SilentlyContinue)) {
        Log "Disk#$($pd.DeviceId): Model='$($pd.FriendlyName)' | Media=$($pd.MediaType) | Bus=$($pd.BusType) | Health=$($pd.HealthStatus) | Op=$($pd.OperationalStatus) | FW='$($pd.FirmwareVersion)' | Size=$([math]::Round($pd.Size/1GB,1))GB"
        $rc = $pd | Get-StorageReliabilityCounter -EA SilentlyContinue
        if ($rc) {
            Log "  SMART: Temp=$($rc.Temperature)C (Max=$($rc.TemperatureMax)C) | Wear=$($rc.Wear)% | PowerOnHrs=$($rc.PowerOnHours) | ReadErr=$($rc.ReadErrorsTotal)/Uncorr=$($rc.ReadErrorsUncorrected) | WriteErr=$($rc.WriteErrorsTotal) | ReadLatMax=$($rc.ReadLatencyMax)ms | WriteLatMax=$($rc.WriteLatencyMax)ms | FlushLatMax=$($rc.FlushLatencyMax)ms | StartStop=$($rc.StartStopCycleCount)"
        }
    }
    foreach ($v in @(Get-Volume -EA SilentlyContinue | Where-Object { $_.DriveLetter })) {
        Log "Vol $($v.DriveLetter): FS=$($v.FileSystem) | Health=$($v.HealthStatus) | Free=$([math]::Round($v.SizeRemaining/1GB,1))/$([math]::Round($v.Size/1GB,1))GB ($([math]::Round(100*$v.SizeRemaining/$v.Size,1))%)"
    }
    $trim = (fsutil behavior query DisableDeleteNotify 2>&1) -join " | "
    Log "TRIM: $trim"
    # Check NVMe controller driver & write cache
    Get-CimInstance Win32_PnPSignedDriver -EA SilentlyContinue | Where-Object { $_.DeviceClass -eq 'SCSIAdapter' -or $_.DeviceName -match 'NVMe|NVM Express|Samsung' } | ForEach-Object {
        Log "StorageDriver: $($_.DeviceName) | Ver=$($_.DriverVersion) | Date=$($_.DriverDate) | Inf=$($_.InfName)"
    }
    # Quick 2-sample disk perf counters
    $c = Get-Counter '\PhysicalDisk(_Total)\% Disk Time','\PhysicalDisk(_Total)\% Disk Read Time','\PhysicalDisk(_Total)\% Disk Write Time','\PhysicalDisk(_Total)\Current Disk Queue Length','\PhysicalDisk(_Total)\Avg. Disk sec/Read','\PhysicalDisk(_Total)\Avg. Disk sec/Write','\PhysicalDisk(_Total)\Disk Reads/sec','\PhysicalDisk(_Total)\Disk Writes/sec','\PhysicalDisk(_Total)\Disk Read Bytes/sec','\PhysicalDisk(_Total)\Disk Write Bytes/sec','\Memory\Pages/sec','\Memory\Page Reads/sec','\Memory\Page Writes/sec','\Memory\Available MBytes' -SampleInterval 1 -MaxSamples 2 -EA SilentlyContinue
    if ($c) {
        $last = $c | Select-Object -Last 1
        foreach ($s in $last.CounterSamples) {
            $name = ($s.Path -split '\\')[-2..-1] -join '\'
            Log ("  Perf: {0,-42} = {1:N3}" -f $name, $s.CookedValue)
        }
    }
} catch { Log "  [ERR2] $($_.Exception.Message)" }

# 3. TOP DISK I/O PROCESSES (LIVE 3-SECOND DELTA!)
Log "`n--- [3] LIVE TOP DISK I/O PROCESSES (3-SEC DELTA) ---"
try {
    $p1 = @{}
    foreach ($p in @(Get-CimInstance Win32_Process -EA SilentlyContinue)) {
        $p1[$p.ProcessId] = @{ Name=$p.Name; R=[double]$p.ReadTransferCount; W=[double]$p.WriteTransferCount; RO=[double]$p.ReadOperationCount; WO=[double]$p.WriteOperationCount; WS=[double]$p.WorkingSetSize; Cmd=$p.CommandLine }
    }
    Start-Sleep -Seconds 3
    $deltas = @()
    $vmxAgg = @{ Count=0; R=0.0; W=0.0; RO=0.0; WO=0.0; WS=0.0 }
    foreach ($p in @(Get-CimInstance Win32_Process -EA SilentlyContinue)) {
        if ($p1.ContainsKey($p.ProcessId)) {
            $old = $p1[$p.ProcessId]
            $dR = ([double]$p.ReadTransferCount - $old.R) / 3.0
            $dW = ([double]$p.WriteTransferCount - $old.W) / 3.0
            $dRO = ([double]$p.ReadOperationCount - $old.RO) / 3.0
            $dWO = ([double]$p.WriteOperationCount - $old.WO) / 3.0
            if ($p.Name -eq "vmware-vmx.exe") {
                $vmxAgg.Count++; $vmxAgg.R += $dR; $vmxAgg.W += $dW; $vmxAgg.RO += $dRO; $vmxAgg.WO += $dWO; $vmxAgg.WS += [double]$p.WorkingSetSize
            }
            $deltas += [PSCustomObject]@{
                PID=$p.ProcessId; Name=$p.Name;
                ReadMBs=[math]::Round($dR/1MB,2); WriteMBs=[math]::Round($dW/1MB,2); TotMBs=[math]::Round(($dR+$dW)/1MB,2);
                IOPS=[math]::Round($dRO+$dWO,0); WS_MB=[math]::Round([double]$p.WorkingSetSize/1MB,0);
                TotReadGB=[math]::Round([double]$p.ReadTransferCount/1GB,2); TotWriteGB=[math]::Round([double]$p.WriteTransferCount/1GB,2);
                Tag=if($p.Name -eq 'vmware-vmx.exe' -and $p.CommandLine -match '([^\\]+)\.vmx'){$matches[1]}else{''}
            }
        }
    }
    Log ("ALL vmware-vmx.exe ($($vmxAgg.Count) procs): Read={0:N2} MB/s | Write={1:N2} MB/s | IOPS={2:N0}/s | TotalWS={3:N2} GB" -f ($vmxAgg.R/1MB), ($vmxAgg.W/1MB), ($vmxAgg.RO+$vmxAgg.WO), ($vmxAgg.WS/1GB))
    Log "Top 18 by LIVE TotMB/s:"
    $deltas | Sort-Object TotMBs -Descending | Select-Object -First 18 | ForEach-Object {
        Log ("  PID={0,-6} {1,-22} {2,-12} R={3,6:N2} W={4,6:N2} MB/s | IOPS={5,6} | WS={6,5}MB | CumR={7}GB CumW={8}GB" -f $_.PID, $_.Name, $_.Tag, $_.ReadMBs, $_.WriteMBs, $_.IOPS, $_.WS_MB, $_.TotReadGB, $_.TotWriteGB)
    }
    Log "Top 10 NON-VMX by CUMULATIVE WriteGB since boot:"
    $deltas | Where-Object { $_.Name -ne 'vmware-vmx.exe' } | Sort-Object TotWriteGB -Descending | Select-Object -First 10 | ForEach-Object {
        Log ("  PID={0,-6} {1,-24} CumR={2,6:N2}GB CumW={3,6:N2}GB | LiveR={4,5:N2} LiveW={5,5:N2} MB/s | WS={6}MB" -f $_.PID, $_.Name, $_.TotReadGB, $_.TotWriteGB, $_.ReadMBs, $_.WriteMBs, $_.WS_MB)
    }
} catch { Log "  [ERR3] $($_.Exception.Message)" }

# 4. WINDOWS DEFENDER & AV STATUS + EXCLUSIONS
Log "`n--- [4] WINDOWS DEFENDER / AV & EXCLUSIONS ---"
try {
    $mp = Get-MpComputerStatus -EA SilentlyContinue
    if ($mp) {
        Log "Defender: AV=$($mp.AntivirusEnabled) | RTP=$($mp.RealTimeProtectionEnabled) | BM=$($mp.BehaviorMonitorEnabled) | IOAV=$($mp.IoavProtectionEnabled) | FullScanAge=$($mp.FullScanAge) | QuickScanAge=$($mp.QuickScanAge)"
    }
    $pref = Get-MpPreference -EA SilentlyContinue
    if ($pref) {
        Log "ExclPaths: $(($pref.ExclusionPath) -join ' ; ')"
        Log "ExclProcs: $(($pref.ExclusionProcess) -join ' ; ')"
        Log "ExclExts : $(($pref.ExclusionExtension) -join ' ; ')"
    }
} catch { Log "  [ERR4] $($_.Exception.Message)" }

# 5. VMWARE GLOBAL CONFIG, PREFERENCES, VMX AUDIT, VMEM/SNAPSHOT FILES
Log "`n--- [5] VMWARE CONFIG, VMX SETTINGS, .VMEM & SNAPSHOT AUDIT ---"
try {
    foreach ($cfg in @("C:\ProgramData\VMware\VMware Workstation\config.ini", "C:\Users\Administrator\AppData\Roaming\VMware\config.ini", "C:\Users\Administrator\AppData\Roaming\VMware\preferences.ini")) {
        if (Test-Path -LiteralPath $cfg) {
            Log "FILE: $cfg"
            Get-Content -LiteralPath $cfg -EA SilentlyContinue | Where-Object { $_ -match 'mem|pshare|swap|trim|vmx|prefvmx|mainMem|hardDisk|priority|logging|mks|background|snapshot|hint' } | Select-Object -First 35 | ForEach-Object { Log "  $_" }
        } else {
            Log "FILE MISSING: $cfg"
        }
    }
    $vmRoot = "C:\Users\Administrator\Documents\Virtual Machines"
    $vmxFiles = @(Get-ChildItem -LiteralPath $vmRoot -Recurse -Depth 2 -Filter "*.vmx" -EA SilentlyContinue | Where-Object { $_.Extension -eq ".vmx" })
    Log "Total .vmx in Virtual Machines: $($vmxFiles.Count)"
    $memMap=@{}; $vramMap=@{}; $netMap=@{}; $macMap=@{}; $pshare=0; $trimSet=0; $namedFalse=0; $namedTrue=0; $vcpuMap=@{}; $dupMacs=@()
    $vmemCount=0; $vmemTotGB=0.0; $vmdkDeltaCount=0; $snapVms=0; $lckCount=0; $bigLogVms=@()
    foreach ($vf in $vmxFiles) {
        $dir = $vf.DirectoryName
        $lines = @(Get-Content -LiteralPath $vf.FullName -EA SilentlyContinue)
        $ms="(def)"; $vr="(def)"; $nt="(def)"; $vc="(def)"; $mac=""
        foreach ($l in $lines) {
            if ($l -match '^\s*memsize\s*=\s*"([^"]+)"') { $ms=$matches[1] }
            if ($l -match '^\s*svga\.vramSize\s*=\s*"([^"]+)"') { $vr=$matches[1] }
            if ($l -match '^\s*ethernet0\.connectionType\s*=\s*"([^"]+)"') { $nt=$matches[1] }
            if ($l -match '^\s*numvcpus\s*=\s*"([^"]+)"') { $vc=$matches[1] }
            if ($l -match '^\s*ethernet0\.(generatedAddress|address)\s*=\s*"([^"]+)"') { $mac=$matches[2].ToUpper() }
            if ($l -match '^\s*sched\.mem\.pshare\.enable\s*=\s*"TRUE"') { $pshare++ }
            if ($l -match '^\s*MemTrimRate\s*=\s*"([^"]+)"') { $trimSet++ }
            if ($l -match '^\s*mainMem\.useNamedFile\s*=\s*"FALSE"') { $namedFalse++ }
            if ($l -match '^\s*mainMem\.useNamedFile\s*=\s*"TRUE"') { $namedTrue++ }
        }
        $memMap[$ms] = [int]$memMap[$ms] + 1
        $vramMap[$vr] = [int]$vramMap[$vr] + 1
        $netMap[$nt] = [int]$netMap[$nt] + 1
        $vcpuMap[$vc] = [int]$vcpuMap[$vc] + 1
        if ($mac) {
            if ($macMap.ContainsKey($mac)) { $dupMacs += "$mac ($($macMap[$mac]) & $($vf.BaseName))" }
            else { $macMap[$mac] = $vf.BaseName }
        }
        $vmems = @(Get-ChildItem -LiteralPath $dir -Filter "*.vmem" -EA SilentlyContinue)
        foreach ($vm in $vmems) { $vmemCount++; $vmemTotGB += ($vm.Length / 1GB) }
        $deltasVmdk = @(Get-ChildItem -LiteralPath $dir -Filter "*-000*.vmdk" -EA SilentlyContinue | Where-Object { $_.Name -notmatch '-s\d+\.vmdk' })
        if ($deltasVmdk.Count -gt 0) { $snapVms++; $vmdkDeltaCount += $deltasVmdk.Count }
        $logF = Join-Path $dir "vmware.log"
        if (Test-Path -LiteralPath $logF) {
            $fi = Get-Item -LiteralPath $logF -EA SilentlyContinue
            if ($fi.Length -gt 5MB) { $bigLogVms += "$($vf.BaseName)=$([math]::Round($fi.Length/1MB,1))MB" }
        }
    }
    Log ("  memsize   : " + (($memMap.GetEnumerator() | ForEach-Object {"$($_.Key)MB=$($_.Value)"}) -join ", "))
    Log ("  vramSize  : " + (($vramMap.GetEnumerator() | ForEach-Object {"$($_.Key)=$($_.Value)"}) -join ", "))
    Log ("  numvcpus  : " + (($vcpuMap.GetEnumerator() | ForEach-Object {"$($_.Key)=$($_.Value)"}) -join ", "))
    Log ("  netType   : " + (($netMap.GetEnumerator() | ForEach-Object {"$($_.Key)=$($_.Value)"}) -join ", "))
    Log ("  pshare=T  : $pshare/$($vmxFiles.Count) | MemTrimRateSet=$trimSet | useNamedFile: FALSE=$namedFalse TRUE=$namedTrue")
    Log ("  .vmem files: count=$vmemCount total=$([math]::Round($vmemTotGB,2)) GB | Snapshots: $snapVms VMs ($vmdkDeltaCount delta vmdks)")
    if ($dupMacs.Count -gt 0) { Log "  [!!!] DUPLICATE MACS: $($dupMacs -join ' ; ')" } else { Log "  Duplicate MACs: 0 (checked $($macMap.Count))" }
    if ($bigLogVms.Count -gt 0) { Log "  Big vmware.log (>5MB): $($bigLogVms -join ', ')" }
    # Sample 1 .vmx (VMP 1 and VM 30)
    foreach ($sampleName in @("VMP 1\VMP 1.vmx", "VM 30\VM 30.vmx")) {
        $sp = Join-Path $vmRoot $sampleName
        if (Test-Path -LiteralPath $sp) {
            Log "  SAMPLE VMX ($sampleName):"
            Get-Content -LiteralPath $sp -EA SilentlyContinue | Where-Object { $_ -match 'mem|svga|vcpu|ethernet|scsi|ide|vmdk|pshare|trim|sharedFolder|hgfs|logging|snapshot|mks|3d|guestOS' } | ForEach-Object { Log "    $_" }
        }
    }
} catch { Log "  [ERR5] $($_.Exception.Message)" }

# 6. SAMPLE VMWARE.LOG FROM REBOOTING/CRASHING VMs (VMP 6, VMP 13, VMP 16, VMP 4, VMP 26)
Log "`n--- [6] SAMPLE vmware.log ERRORS / REBOOTS / POWER EVENTS ---"
try {
    foreach ($vn in @("VMP 6", "VMP 13", "VMP 16", "VMP 4", "VMP 26", "VM 32")) {
        $lf = "C:\Users\Administrator\Documents\Virtual Machines\$vn\vmware.log"
        if (Test-Path -LiteralPath $lf) {
            $fi = Get-Item -LiteralPath $lf
            $hits = @(Get-Content -LiteralPath $lf -Tail 250 -EA SilentlyContinue | Where-Object { $_ -match '(?i)(reset|reboot|panic|abort|error|fail|oom|memory|swap|disk|timeout|disconnect|hang|corrupt|cannot|hard reset|soft reset|guestOS|blue|bugcheck)' } | Select-Object -Last 8)
            Log "  [$vn] log=$([math]::Round($fi.Length/1KB,1))KB mtime=$($fi.LastWriteTime.ToString('HH:mm:ss')) hits=$($hits.Count)"
            foreach ($h in $hits) { Log "    $($h.Substring(0, [Math]::Min(180, $h.Length)))" }
        }
    }
} catch { Log "  [ERR6] $($_.Exception.Message)" }

# 7. NETWORK, VMWARE NAT/DHCP, TCP/UDP PORT COUNTS, PING & PACKET LOSS
Log "`n--- [7] NETWORK, VMWARE NAT/DHCP & PING ---"
try {
    Get-NetAdapter -EA SilentlyContinue | ForEach-Object {
        $st = Get-NetAdapterStatistics -Name $_.Name -EA SilentlyContinue
        Log "  NIC '$($_.Name)' ($($_.InterfaceDescription)): Status=$($_.Status) Speed=$($_.LinkSpeed) | RxErr=$($st.ReceivedPacketErrors) RxDrop=$($st.ReceivedDiscardedPackets) TxErr=$($st.OutboundPacketErrors) TxDrop=$($st.OutboundDiscardedPackets)"
    }
    Get-Service -Name "VMware*","VMnet*","VMAuthd*","VMUSB*" -EA SilentlyContinue | ForEach-Object {
        Log "  Svc $($_.Name) ($($_.DisplayName)): $($_.Status)"
    }
    foreach ($nf in @("C:\ProgramData\VMware\vmnetdhcp.leases", "C:\ProgramData\VMware\vmnetnat.conf")) {
        if (Test-Path -LiteralPath $nf) {
            $fi = Get-Item -LiteralPath $nf
            Log "  NetFile: $($fi.Name) Size=$($fi.Length)B MTime=$($fi.LastWriteTime.ToString('yyyy-MM-dd HH:mm:ss'))"
        }
    }
    $tcp = @(Get-NetTCPConnection -EA SilentlyContinue)
    $tcpStates = ($tcp | Group-Object State | ForEach-Object { "$($_.Name)=$($_.Count)" }) -join ", "
    Log "  TCP Total=$($tcp.Count): $tcpStates"
    $udp = @(Get-NetUDPEndpoint -EA SilentlyContinue)
    Log "  UDP Endpoints=$($udp.Count)"
    $ipCfg = Get-NetIPConfiguration -EA SilentlyContinue | Where-Object { $_.IPv4DefaultGateway }
    foreach ($ic in $ipCfg) {
        $gw = $ic.IPv4DefaultGateway.NextHop
        $dns = ($ic.DNSServer | Where-Object { $_.AddressFamily -eq 2 } | ForEach-Object { $_.ServerAddresses }) -join ","
        Log "  IP=$($ic.IPv4Address.IPAddress) GW=$gw DNS=$dns"
        foreach ($tgt in @($gw, "1.1.1.1", "8.8.8.8")) {
            if ($tgt) {
                $pings = @(Test-Connection -ComputerName $tgt -Count 4 -EA SilentlyContinue)
                $avg = if ($pings.Count -gt 0) { [math]::Round(($pings | Measure-Object ResponseTime -Average).Average, 1) } else { -1 }
                $max = if ($pings.Count -gt 0) { ($pings | Measure-Object ResponseTime -Maximum).Maximum } else { -1 }
                Log "  Ping $tgt : $($pings.Count)/4 ok | avg=${avg}ms max=${max}ms"
            }
        }
    }
} catch { Log "  [ERR7] $($_.Exception.Message)" }

# 8. WINDOWS EVENT LOGS (SYSTEM & APPLICATION — LAST 24H ERRORS/WARNINGS)
Log "`n--- [8] WINDOWS EVENT LOGS (SYSTEM & APP LAST 24H SUMMARY + CRITICAL DISK/NET/APP) ---"
try {
    $since = (Get-Date).AddHours(-24)
    $sysEv = @(Get-WinEvent -FilterHashtable @{LogName='System'; Level=1,2,3; StartTime=$since} -MaxEvents 400 -EA SilentlyContinue)
    Log "System Errors/Warnings (24h): $($sysEv.Count)"
    $sysEv | Group-Object ProviderName, Id | Sort-Object Count -Descending | Select-Object -First 20 | ForEach-Object {
        $sample = ($_.Group[0].Message -replace '\r?\n',' ') -replace '\s+',' '
        Log ("  [{0,4}x] {1,-45} | {2}" -f $_.Count, $_.Name, $sample.Substring(0, [Math]::Min(130, $sample.Length)))
    }
    $diskEv = @($sysEv | Where-Object { $_.ProviderName -match 'disk|stornvme|storahci|nvme|ntfs|volmgr|partmgr|storport|Tcpip|e1|rt64|ndis|vmnat|vmnet' } | Select-Object -First 15)
    if ($diskEv.Count -gt 0) {
        Log "  Key Storage/Net Events (latest 15):"
        foreach ($e in $diskEv) {
            $m = ($e.Message -replace '\r?\n',' ') -replace '\s+',' '
            Log "    $($e.TimeCreated.ToString('MM-dd HH:mm:ss')) | $($e.LevelDisplayName) | $($e.ProviderName) #$($e.Id) | $($m.Substring(0,[Math]::Min(150,$m.Length)))"
        }
    }
    $appEv = @(Get-WinEvent -FilterHashtable @{LogName='Application'; Level=1,2; StartTime=$since} -MaxEvents 200 -EA SilentlyContinue)
    Log "Application Errors (24h): $($appEv.Count)"
    $appEv | Group-Object ProviderName, Id | Sort-Object Count -Descending | Select-Object -First 12 | ForEach-Object {
        $sample = ($_.Group[0].Message -replace '\r?\n',' ') -replace '\s+',' '
        Log ("  [{0,4}x] {1,-40} | {2}" -f $_.Count, $_.Name, $sample.Substring(0, [Math]::Min(140, $sample.Length)))
    }
} catch { Log "  [ERR8] $($_.Exception.Message)" }

# 9. HOSTSHEETBRIDGE / WATCHDOG / VMWAREBOT LOGS & SHARED PB FOLDER CHECK
Log "`n--- [9] VMWAREBOT / HOSTSHEETBRIDGE / WATCHDOG LOGS & ZEPETTO CHECK ---"
try {
    foreach ($logDir in @("C:\Users\Administrator\Documents\VMwareBot\Host", "C:\Users\Administrator\Documents\VMwareBot", "C:\Users\Administrator\Documents\VMwareBot\Logs")) {
        if (Test-Path -LiteralPath $logDir) {
            $files = @(Get-ChildItem -LiteralPath $logDir -File -EA SilentlyContinue | Where-Object { $_.Extension -match '\.(log|txt|json|ini|cfg)$' } | Sort-Object LastWriteTime -Descending | Select-Object -First 10)
            Log "DIR $logDir ($($files.Count) recent log/cfg files):"
            foreach ($f in $files) {
                Log "  $($f.Name) | $([math]::Round($f.Length/1KB,1))KB | $($f.LastWriteTime.ToString('yyyy-MM-dd HH:mm:ss'))"
            }
        }
    }
    # Tail recent lines of HostSheetBridge / Watchdog / DC logs
    $candLogs = @(Get-ChildItem -LiteralPath "C:\Users\Administrator\Documents\VMwareBot" -Recurse -Depth 2 -File -EA SilentlyContinue | Where-Object { $_.Extension -in @('.log','.txt') -and $_.LastWriteTime -ge (Get-Date).AddHours(-2) -and $_.Name -notmatch 'backup|BAK_' } | Sort-Object LastWriteTime -Descending | Select-Object -First 6)
    foreach ($cl in $candLogs) {
        Log "  === TAIL $($cl.FullName) ($([math]::Round($cl.Length/1KB,1))KB) ==="
        Get-Content -LiteralPath $cl.FullName -Tail 20 -EA SilentlyContinue | ForEach-Object { Log "    $_" }
    }
    # Check Windows Update / Background Services / Scheduled Tasks running
    $susProcs = @(Get-Process -EA SilentlyContinue | Where-Object { $_.ProcessName -match 'TiWorker|TrustedInstaller|MsMpEng|SearchIndexer|CompatTelRunner|UsoClient|WaaSMedic|msiexec|wuauclt|vmrun|powershell|AnyDesk|RustDesk' })
    Log "Notable background procs: $(($susProcs | ForEach-Object { "$($_.ProcessName)(PID=$($_.Id),CPU=$([math]::Round($_.CPU,0))s,WS=$([math]::Round($_.WorkingSet64/1MB,0))MB)" }) -join ' ; ')"
    # Check C:\Zepetto\PointBlank ID size & recent modified files & SMB/Share status
    if (Test-Path "C:\Zepetto\PointBlank ID") {
        $pbRecent = @(Get-ChildItem "C:\Zepetto\PointBlank ID" -File -EA SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 8)
        Log "C:\Zepetto\PointBlank ID recent files: $(($pbRecent | ForEach-Object { "$($_.Name)($([math]::Round($_.Length/1KB,0))KB,$($_.LastWriteTime.ToString('MM-dd HH:mm')))" }) -join ', ')"
    }
    # Check SMB shares if PB is shared over network/HGFS
    $shares = @(Get-SmbShare -EA SilentlyContinue | Where-Object { $_.Name -notmatch '\$$' })
    Log "SMB Shares: $(($shares | ForEach-Object { "$($_.Name)=$($_.Path)" }) -join ' ; ')"
    $smbSess = @(Get-SmbSession -EA SilentlyContinue)
    $smbOpen = @(Get-SmbOpenFile -EA SilentlyContinue)
    Log "SMB Sessions=$($smbSess.Count) | OpenFiles=$($smbOpen.Count)"
} catch { Log "  [ERR9] $($_.Exception.Message)" }

Log "`n=== DIAG_BC28_ANOMALY DONE @ $(Get-Date -Format 'HH:mm:ss') ==="
