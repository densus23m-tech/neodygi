<#
.SYNOPSIS
    AUDIT_FLEET_DEEP_V1.ps1 — Ultra-fast (~25s) 100% READ-ONLY full-stack host + all-VM audit.
    Emits compact JSON on a single line prefixed with "AUDIT_JSON:" (zero password output).
#>
$ErrorActionPreference = "SilentlyContinue"
$ProgressPreference = "SilentlyContinue"

$vmrun = "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe"
$docsDir = [Environment]::GetFolderPath("MyDocuments")
$hostDir = Join-Path $docsDir "VMwareBot\Host"
$vmRoot  = Join-Path $docsDir "Virtual Machines"
$tmpRoot = "C:\Windows\Temp\fl_aud_" + (Get-Date -Format "HHmmss")
New-Item -ItemType Directory -Path $tmpRoot -Force | Out-Null

$res = [ordered]@{
    host       = $env:COMPUTERNAME
    ts         = (Get-Date -Format "yyyy-MM-dd HH:mm:ss")
    osBuild    = ""
    lastBoot   = ""
    cpuName    = ""
    cores      = 0
    threads    = 0
    mobo       = ""
    biosVer    = ""
    biosDate   = ""
    ramGB      = 0
    ramSticks  = 0
    ramSpeed   = 0
    ramConf    = 0
    powerPlan  = ""
    cpuMaxPct  = -1
    memComp    = $null
    pageComb   = $null
    ssdModel   = ""
    ssdFw      = ""
    ssdBus     = ""
    ssdHealth  = ""
    ssdTempC   = -1
    ssdWearPct = -1
    cFreeGB    = 0
    cTotalGB   = 0
    liveReadMBs  = 0
    liveWriteMBs = 0
    liveIops     = 0
    gpuName      = ""
    gpuDriver    = ""
    gpuVramUsed  = -1
    gpuVramTot   = -1
    gpuTempC     = -1
    shadowPlay   = -1
    recEnabled   = -1
    dwmDvr       = -1
    overlayProcs = 0
    chromeProcs  = 0
    chromeBgPol  = -1
    nicName      = ""
    nicDesc      = ""
    nicSpeed     = ""
    nicRxErr     = 0
    nicTxErr     = 0
    nicEEE       = ""
    nicGreen     = ""
    nicPwrSave   = ""
    pingGwLoss   = -1
    pingInetLoss = -1
    pingInetAvgMs = -1
    pbTcpEst     = 0
    pbTcpTw      = 0
    vmnetDhcpRun = $null
    vmnetNatRun  = $null
    vmnet8Ip     = ""
    vmnetConfOk  = $null
    hostStage    = ""
    hostRefill   = ""
    bcDupLogin   = 0
    bcLastMsg    = ""
    vmxRunning   = 0
    vmxInstalled = 0
    vmxMissing   = @()
    vmxTotalWSGB = 0
    vmxVram64    = 0
    vmxPshare    = 0
    vmxTrim      = 0
    vmxDupMac    = 0
    vmxDx11Fb    = 0
    vmxMksCrash  = 0
    vmxSlowScsi  = 0
    guiProcs     = 0
    vmChecked    = 0
    vmFailed     = 0
    vmErrSample  = ""
    vmSecErr     = ""
    vmPbOn       = 0
    vmMacroOn    = 0
    vmZLaunchOn  = 0
    vmAgentOn    = 0
    vmMissingZLnk = @()
    vmBadZLnkName = @()
    vmNoMacro    = @()
    vmMacroStalled = @()
    vmNoKode     = @()
    vmNoAgent    = @()
    vmNoPb       = @()
    vmAuthErr    = @()
    vmIdError    = @()
    vmIdRed      = @()
    vmIdKelar    = @()
    vmIdEmpty    = @()
    vmCrashLoop  = @()
    vmSampleIssues = @()
    vmRooms      = @{}
    vmIds        = @()
}

# 1. Hardware, OS, BIOS, RAM, PowerPlan, MMAgent
try {
    $os = Get-CimInstance Win32_OperatingSystem
    $res.osBuild = [string]$os.BuildNumber
    $res.lastBoot = $os.LastBootUpTime.ToString("yyyy-MM-dd HH:mm")
    $res.ramGB = [math]::Round($os.TotalVisibleMemorySize / 1MB, 1)
    $cpu = Get-CimInstance Win32_Processor | Select-Object -First 1
    $res.cpuName = ($cpu.Name -replace '\s+', ' ').Trim()
    $res.cores = [int]$cpu.NumberOfCores
    $res.threads = [int]$cpu.NumberOfLogicalProcessors
    $bb = Get-CimInstance Win32_BaseBoard | Select-Object -First 1
    $res.mobo = ("$($bb.Manufacturer) $($bb.Product)" -replace '\s+', ' ').Trim()
    $bios = Get-CimInstance Win32_BIOS | Select-Object -First 1
    $res.biosVer = [string]$bios.SMBIOSBIOSVersion
    if ($bios.ReleaseDate) { $res.biosDate = $bios.ReleaseDate.ToString("yyyy-MM-dd") }
    $dimms = @(Get-CimInstance Win32_PhysicalMemory)
    $res.ramSticks = $dimms.Count
    if ($dimms.Count -gt 0) {
        $res.ramSpeed = [int]($dimms | Measure-Object -Property Speed -Minimum).Minimum
        $res.ramConf  = [int]($dimms | Measure-Object -Property ConfiguredClockSpeed -Minimum).Minimum
    }
    $pp = (powercfg /getactivescheme 2>&1) -join ' '
    if ($pp -match '\(([^)]+)\)') { $res.powerPlan = $Matches[1] }
    $pm = (powercfg /query SCHEME_CURRENT SUB_PROCESSOR PROCTHROTTLEMAX 2>&1 | Select-String 'Current AC Power Setting Index') -join ''
    if ($pm -match '0x([0-9a-fA-F]+)') { $res.cpuMaxPct = [Convert]::ToInt32($Matches[1], 16) }
    $mm = Get-MMAgent
    if ($mm) { $res.memComp = [bool]$mm.MemoryCompression; $res.pageComb = [bool]$mm.PageCombining }
} catch {}

# 2. SSD SMART + C: Free + 2s Disk I/O
try {
    $pd = Get-PhysicalDisk | Where-Object { $_.DeviceId -eq "0" -or $_.BusType -in @("NVMe","SATA","RAID") } | Select-Object -First 1
    if ($pd) {
        $res.ssdModel = [string]$pd.FriendlyName
        $res.ssdFw = [string]$pd.FirmwareVersion
        $res.ssdBus = [string]$pd.BusType
        $res.ssdHealth = [string]$pd.HealthStatus
        $rel = $pd | Get-StorageReliabilityCounter
        if ($rel) {
            if ($null -ne $rel.Temperature) { $res.ssdTempC = [int]$rel.Temperature }
            if ($null -ne $rel.Wear) { $res.ssdWearPct = [int]$rel.Wear }
        }
    }
    $vol = Get-Volume -DriveLetter C
    if ($vol) {
        $res.cFreeGB = [math]::Round($vol.SizeRemaining / 1GB, 1)
        $res.cTotalGB = [math]::Round($vol.Size / 1GB, 1)
    }
    $c1 = (Get-Counter '\PhysicalDisk(_Total)\Disk Read Bytes/sec','\PhysicalDisk(_Total)\Disk Write Bytes/sec','\PhysicalDisk(_Total)\Disk Transfers/sec' -SampleInterval 1 -MaxSamples 2).CounterSamples
    $rVals = @($c1 | Where-Object { $_.Path -match 'disk read bytes' } | Select-Object -ExpandProperty CookedValue)
    $wVals = @($c1 | Where-Object { $_.Path -match 'disk write bytes' } | Select-Object -ExpandProperty CookedValue)
    $iVals = @($c1 | Where-Object { $_.Path -match 'disk transfers' } | Select-Object -ExpandProperty CookedValue)
    if ($rVals.Count) { $res.liveReadMBs  = [math]::Round((($rVals | Measure-Object -Average).Average) / 1MB, 1) }
    if ($wVals.Count) { $res.liveWriteMBs = [math]::Round((($wVals | Measure-Object -Average).Average) / 1MB, 1) }
    if ($iVals.Count) { $res.liveIops     = [int](($iVals | Measure-Object -Average).Average) }
} catch {}

# 3. GPU, VRAM, ShadowPlay, Overlay
try {
    $vc = Get-CimInstance Win32_VideoController | Where-Object { $_.Name -notmatch 'Microsoft Basic|VMware' } | Select-Object -First 1
    if ($vc) { $res.gpuName = [string]$vc.Name; $res.gpuDriver = [string]$vc.DriverVersion }
    $nvSmi = (nvidia-smi --query-gpu=memory.used,memory.total,temperature.gpu --format=csv,noheader,nounits 2>$null | Select-Object -First 1)
    if ($nvSmi -match '(\d+)\s*,\s*(\d+)\s*,\s*(\d+)') {
        $res.gpuVramUsed = [int]$Matches[1]; $res.gpuVramTot = [int]$Matches[2]; $res.gpuTempC = [int]$Matches[3]
    }
    $spKey = "HKCU:\Software\NVIDIA Corporation\Global\ShadowPlay\NVSPCAPS"
    if (Test-Path $spKey) {
        $p = Get-ItemProperty -LiteralPath $spKey
        foreach ($pair in @(@('IsShadowPlayEnabled','shadowPlay'),@('RecEnabled','recEnabled'),@('DwmDvrEnabledV1','dwmDvr'))) {
            $v = $p.($pair[0])
            if ($v -is [byte[]] -and $v.Length -ge 1) { $res[$pair[1]] = [int]$v[0] }
            elseif ($null -ne $v) { $res[$pair[1]] = [int]$v }
        }
    }
    $res.overlayProcs = @(Get-Process -Name "NVIDIA Overlay","nvsphelper64" -EA SilentlyContinue).Count
    $res.chromeProcs  = @(Get-Process -Name "chrome" -EA SilentlyContinue).Count
    $cPol = (Get-ItemProperty -LiteralPath "HKLM:\SOFTWARE\Policies\Google\Chrome" -Name "BackgroundModeEnabled" -EA SilentlyContinue).BackgroundModeEnabled
    if ($null -eq $cPol) { $cPol = (Get-ItemProperty -LiteralPath "HKCU:\SOFTWARE\Policies\Google\Chrome" -Name "BackgroundModeEnabled" -EA SilentlyContinue).BackgroundModeEnabled }
    if ($null -ne $cPol) { $res.chromeBgPol = [int]$cPol }
} catch {}

# 4. Network, NIC Speed/EEE, PB TCP, Fast 4x Ping
try {
    $nic = Get-NetAdapter | Where-Object { $_.Status -eq 'Up' -and $_.InterfaceDescription -notmatch 'VMware|Virtual|Loopback|TAP|VPN' } | Select-Object -First 1
    if ($nic) {
        $res.nicName = $nic.Name
        $res.nicDesc = $nic.InterfaceDescription
        $res.nicSpeed = $nic.LinkSpeed
        $st = Get-NetAdapterStatistics -Name $nic.Name
        if ($st) { $res.nicRxErr = [int]($st.ReceivedPacketErrors + $st.ReceivedDiscardedPackets); $res.nicTxErr = [int]($st.OutboundPacketErrors + $st.OutboundDiscardedPackets) }
        $adv = Get-NetAdapterAdvancedProperty -Name $nic.Name
        $res.nicEEE     = [string](($adv | Where-Object { $_.RegistryKeyword -eq '*EEE' } | Select-Object -First 1).DisplayValue)
        $res.nicGreen   = [string](($adv | Where-Object { $_.RegistryKeyword -eq 'EnableGreenEthernet' } | Select-Object -First 1).DisplayValue)
        $res.nicPwrSave = [string](($adv | Where-Object { $_.RegistryKeyword -eq 'PowerSavingMode' } | Select-Object -First 1).DisplayValue)
    }
    $tcps = @(Get-NetTCPConnection)
    $pbPorts = @($tcps | Where-Object { $_.RemotePort -in @(39190,39100,40000,40001,40002,40003,40004,40005,40006,40007,40008,40009,40010,49100) })
    $res.pbTcpEst = @($pbPorts | Where-Object { $_.State -eq 'Established' }).Count
    $res.pbTcpTw  = @($pbPorts | Where-Object { $_.State -eq 'TimeWait' }).Count
    $ipCfg = Get-NetIPConfiguration | Where-Object { $_.IPv4DefaultGateway } | Select-Object -First 1
    if ($ipCfg) {
        $gw = $ipCfg.IPv4DefaultGateway.NextHop
        $pGw = (ping -n 3 -w 800 $gw 2>&1) -join ' '
        if ($pGw -match '\((\d+)% loss\)') { $res.pingGwLoss = [int]$Matches[1] }
        $pIn = (ping -n 3 -w 800 1.1.1.1 2>&1) -join ' '
        if ($pIn -match '\((\d+)% loss\)') { $res.pingInetLoss = [int]$Matches[1] }
        if ($pIn -match 'Average = (\d+)ms') { $res.pingInetAvgMs = [int]$Matches[1] }
    }
    $svDhcp = Get-Service -Name "VMnetDHCP" -EA SilentlyContinue
    $svNat  = Get-Service -Name "VMware NAT Service" -EA SilentlyContinue
    if ($svDhcp -and $svNat) {
        $res.vmnetDhcpRun = ($svDhcp.Status -eq 'Running')
        $res.vmnetNatRun  = ($svNat.Status -eq 'Running')
        $v8Adp = Get-NetAdapter -EA SilentlyContinue | Where-Object { $_.Name -match 'VMnet8' -or $_.InterfaceDescription -match 'VMnet8' } | Select-Object -First 1
        $v8Obj = if ($v8Adp) { Get-NetIPAddress -InterfaceIndex $v8Adp.ifIndex -AddressFamily IPv4 -EA SilentlyContinue | Select-Object -First 1 } else { $null }
        if ($v8Obj) { $res.vmnet8Ip = [string]$v8Obj.IPAddress }
        $ves8P = "HKLM:\SYSTEM\CurrentControlSet\Services\VMnetDHCP\Parameters\VirtualEthernetSegments\8"
        $res.vmnetConfOk = ((Test-Path "C:\ProgramData\VMware\vmnetdhcp.conf") -and (Test-Path "C:\ProgramData\VMware\vmnetnat.conf") -and (Test-Path $ves8P))
    }
} catch {}

# 5. Host\config.ini & BC.log quick check
try {
    $cfgP = Join-Path $hostDir "config.ini"
    if (Test-Path $cfgP) {
        foreach ($l in (Get-Content $cfgP)) {
            if ($l -match '^Stage=(.*)$') { $res.hostStage = $Matches[1].Trim() }
            if ($l -match '^RefillFrom=(.*)$') { $res.hostRefill = $Matches[1].Trim() }
        }
    }
    foreach ($pbCand in @("C:\Zepetto\PointBlank ID\BC.log", "C:\Zepetto\PointBlank\BC.log")) {
        if (Test-Path $pbCand) {
            $fs = [System.IO.File]::Open($pbCand, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
            $sr = New-Object System.IO.StreamReader($fs)
            $txt = $sr.ReadToEnd()
            $sr.Close(); $fs.Close()
            if ($txt -match 'duplikasi login') { $res.bcDupLogin = 1 }
            $ms = [regex]::Matches($txt, '\[MSGBOX::MsgBox\]\s*(.+)')
            if ($ms.Count -gt 0) { $res.bcLastMsg = $ms[$ms.Count-1].Groups[1].Value.Trim().Substring(0, [Math]::Min(100, $ms[$ms.Count-1].Groups[1].Value.Trim().Length)) }
            break
        }
    }
} catch {}

# 6. VMX Settings, MACs, vmware.log audit
$runningVmx = @()
try {
    $vmxProcs = @(Get-Process -Name "vmware-vmx" -EA SilentlyContinue)
    $res.vmxRunning = $vmxProcs.Count
    $res.guiProcs = @(Get-Process -Name "vmware" -EA SilentlyContinue).Count
    $totWS = ($vmxProcs | Measure-Object -Property WorkingSet64 -Sum).Sum
    $res.vmxTotalWSGB = [math]::Round($totWS / 1GB, 2)

    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $vmrun; $psi.Arguments = "list"
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true; $psi.RedirectStandardOutput = $true
    $pr = [System.Diagnostics.Process]::Start($psi)
    $outL = $pr.StandardOutput.ReadToEnd(); $pr.WaitForExit(10000) | Out-Null; $pr.Dispose()
    $runningVmx = @($outL -split "`r?`n" | Where-Object { $_ -match '\.vmx$' -and (Test-Path -LiteralPath $_) })
    $runSet = @{}
    foreach ($rv in $runningVmx) { $runSet[[System.IO.Path]::GetFileNameWithoutExtension($rv)] = $true }
    if (Test-Path $vmRoot) {
        $allInst = @(Get-ChildItem -Path $vmRoot -Filter "VM *.vmx" -Recurse -Depth 2 -EA SilentlyContinue | Where-Object { $_.BaseName -match '^VM \d+$' })
        $res.vmxInstalled = $allInst.Count
        foreach ($av in $allInst) {
            if (-not $runSet.ContainsKey($av.BaseName)) { $res.vmxMissing += $av.BaseName }
        }
    }

    $macMap = @{}
    $cutoffRe = (Get-Date).AddHours(-3).ToString('yyyy-MM-dd')
    foreach ($vf in $runningVmx) {
        $txt = Get-Content -LiteralPath $vf -Raw -EA SilentlyContinue
        if ($txt) {
            if ($txt -match '(?m)^svga\.vramSize\s*=\s*"67108864"') { $res.vmxVram64++ }
            if ($txt -match '(?m)^sched\.mem\.pshare\.enable\s*=\s*"TRUE"') { $res.vmxPshare++ }
            if ($txt -match '(?m)^MemTrimRate\s*=') { $res.vmxTrim++ }
            $mac = ""
            if ($txt -match '(?m)^ethernet0\.generatedAddress\s*=\s*"([^"]+)"') { $mac = $Matches[1].ToLower() }
            elseif ($txt -match '(?m)^ethernet0\.address\s*=\s*"([^"]+)"') { $mac = $Matches[1].ToLower() }
            if ($mac) {
                if (-not $macMap.ContainsKey($mac)) { $macMap[$mac] = 0 }
                $macMap[$mac]++
            }
        }
        $lp = Join-Path (Split-Path -Parent $vf) "vmware.log"
        if (Test-Path -LiteralPath $lp) {
            $tail = @(Get-Content -LiteralPath $lp -Tail 120 -EA SilentlyContinue)
            if (($tail | Where-Object { $_ -match 'Stopping DX11Renderer' }).Count -gt 0) { $res.vmxDx11Fb++ }
            if (($tail | Where-Object { $_ -match 'unrecoverable|Exception 0x|PANIC' }).Count -gt 0) { $res.vmxMksCrash++ }
            if (($tail | Where-Object { $_ -match 'scsi0:0: Command .* took ([0-9.]+) seconds' }).Count -gt 0) { $res.vmxSlowScsi++ }
        }
    }
    $res.vmxDupMac = @($macMap.GetEnumerator() | Where-Object { $_.Value -gt 1 }).Count
} catch {}

# 7. PARALLEL INSIDE-VM AUDIT (5 threads, 3 vmrun calls/VM -> ~20-25s total!)
try {
    $batHost = Join-Path $tmpRoot "vaud.bat"
    $batCode = @'
@echo off
setlocal enabledelayedexpansion
echo START > C:\Windows\Temp\va.txt
set "ZOK=0"
for %%F in ("C:\Users\Administrator\Desktop\*Launch*.*" "C:\Users\Public\Desktop\*Launch*.*" "C:\Users\Administrator\Desktop\*PB*.*" "C:\Users\Administrator\Desktop\*Point*.*") do if exist "%%~F" set "ZOK=1"
set "ZEXACT=0"
if exist "C:\Users\Administrator\Desktop\ZLauncher.lnk" set "ZEXACT=1"
if exist "C:\Users\Public\Desktop\ZLauncher.lnk" set "ZEXACT=1"
echo ZLNK=!ZOK! >> C:\Windows\Temp\va.txt
echo ZEXACT=!ZEXACT! >> C:\Windows\Temp\va.txt
for /f "delims=" %%A in ('dir /b C:\BUNDIR* C:\KILL* C:\MASMED* C:\TUTOR* 2^>nul') do echo KODE=%%A >> C:\Windows\Temp\va.txt
if exist "C:\ID\idpw.txt" (
  echo IDFILE=1 >> C:\Windows\Temp\va.txt
  for /f "usebackq tokens=1,2 delims=|:	 " %%A in ("C:\ID\idpw.txt") do echo IDL=%%A %%B >> C:\Windows\Temp\va.txt
) else (
  echo IDFILE=0 >> C:\Windows\Temp\va.txt
)
if exist "C:\VMQueueAgent\agent.log" (
  for /f "delims=" %%C in ('findstr /i "PB_CRASH" "C:\VMQueueAgent\agent.log" 2^>nul') do echo CRASH=%%C >> C:\Windows\Temp\va.txt
)
if exist "C:\Ssc\LogPB.txt" (
  set "LPN=0"
  for /f "usebackq delims=" %%L in ("C:\Ssc\LogPB.txt") do (
    if !LPN! LSS 2 (
      echo LP=%%L >> C:\Windows\Temp\va.txt
      set /a LPN+=1
    )
  )
)
echo ===TASKS=== >> C:\Windows\Temp\va.txt
tasklist /nh /fo csv >> C:\Windows\Temp\va.txt
'@
    [System.IO.File]::WriteAllText($batHost, $batCode, [System.Text.Encoding]::ASCII)

    $pool = [runspacefactory]::CreateRunspacePool(1, 5)
    $pool.Open()
    $handles = @()

    $workerSb = {
        param($vmx, $vmrun, $batHost, $tmpRoot)
        $vn = [System.IO.Path]::GetFileNameWithoutExtension($vmx)
        $safe = $vn -replace '[^A-Za-z0-9_-]', '_'
        function Invoke-Vmrun([string]$a, [int]$ms = 12000) {
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = $vmrun; $psi.Arguments = $a
            $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
            $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
            $p = [System.Diagnostics.Process]::Start($psi)
            $ot = $p.StandardOutput.ReadToEndAsync(); $et = $p.StandardError.ReadToEndAsync()
            $ok = $p.WaitForExit($ms)
            if (-not $ok) { try { $p.Kill() } catch {} }
            $ec = if ($ok) { $p.ExitCode } else { -99 }
            $msg = if ($ok) { (($ot.GetAwaiter().GetResult() + " " + $et.GetAwaiter().GetResult()) -replace '\s+', ' ').Trim() } else { "TIMEOUT($ms)" }
            try { $p.Dispose() } catch {}
            return [PSCustomObject]@{ ec = $ec; msg = $msg }
        }
        $o = [ordered]@{
            vn=$vn; ok=$false; err=""; zlnk=1; zexact=1; pb=0; macro=0; zl=0; agent=0; np=0;
            kode=""; idStat="NONE"; idUser=""; crash30=0; lastLp=""
        }
        $vaLoc = Join-Path $tmpRoot "va_$safe.txt"

        $r1 = Invoke-Vmrun "-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$vmx`" `"$batHost`" `"C:\Windows\Temp\vaud.bat`"" 12000
        if ($r1.ec -ne 0) {
            $o.err = "r1=$($r1.ec):$($r1.msg)"
        } else {
            $r2 = Invoke-Vmrun "-T ws -gu Administrator -gp `"`" runProgramInGuest `"$vmx`" `"C:\Windows\System32\cmd.exe`" /c C:\Windows\Temp\vaud.bat" 15000
            $r3 = Invoke-Vmrun "-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$vmx`" `"C:\Windows\Temp\va.txt`" `"$vaLoc`"" 12000
            if (Test-Path $vaLoc) {
                $o.ok = $true
                $cut = (Get-Date).AddMinutes(-30)
                $idFile = 0; $idLines = 0
                $hasPb = $false; $hasErr = $false; $hasRed = $false; $hasKelar = $false
                foreach ($ln in (Get-Content $vaLoc)) {
                    if ($ln -match '^ZLNK=(\d)') { $o.zlnk = [int]$Matches[1] }
                    elseif ($ln -match '^ZEXACT=(\d)') { $o.zexact = [int]$Matches[1] }
                    elseif ($ln -match '^KODE=(.+)$') { $o.kode = $Matches[1].Trim() }
                    elseif ($ln -match '^IDFILE=(\d)') { $idFile = [int]$Matches[1] }
                    elseif ($ln -match '^IDL=(\S+)\s*(.*)$') {
                        $idLines++
                        $k = $Matches[1].Trim(); $u = $Matches[2].Trim()
                        if ($k -ieq 'idpb') { $hasPb = $true; if (-not $o.idUser -and $u) { $o.idUser = $u } }
                        elseif ($k -ieq 'id_ERROR') { $hasErr = $true }
                        elseif ($k -ieq 'id_RED') { $hasRed = $true }
                        elseif ($k -ieq 'id_Kelar') { $hasKelar = $true }
                    }
                    elseif ($ln -match '^CRASH=\[(\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2})\]') {
                        try {
                            $dt = [datetime]::ParseExact($Matches[1], 'yyyy-MM-dd HH:mm:ss', $null)
                            if ($dt -ge $cut) { $o.crash30++ }
                        } catch {}
                    }
                    elseif ($ln -match '^LP=(.+)$' -and -not $o.lastLp) {
                        $lpv = $Matches[1].Trim()
                        if ($lpv -match '\|\s*(\d\d:\d\d:\d\d)\s*\|\s*(.+)$') { $o.lastLp = "$($Matches[1]) $($Matches[2].Trim())" }
                        elseif ($lpv.Length -gt 0) { $o.lastLp = $lpv.Substring(0, [Math]::Min(60, $lpv.Length)) }
                    }
                    elseif ($ln -match '^"PointBlank\.exe"') { $o.pb = 1 }
                    elseif ($ln -match '^"MacroRecorder\.exe"') { $o.macro = 1 }
                    elseif ($ln -match '^"ZLauncher\.exe"') { $o.zl = 1 }
                    elseif ($ln -match '^"VMQueueAgent\.exe"') { $o.agent = 1 }
                    elseif ($ln -match '^"notepad\.exe"') { $o.np = 1 }
                }
                if ($idFile -eq 1) {
                    if ($idLines -eq 0) { $o.idStat = "EMPTY" }
                    elseif ($hasPb) { $o.idStat = "ACTIVE" }
                    elseif ($hasErr) { $o.idStat = "ID_ERROR" }
                    elseif ($hasRed) { $o.idStat = "ID_RED" }
                    elseif ($hasKelar) { $o.idStat = "ALL_KELAR" }
                    else { $o.idStat = "OTHER" }
                }
            } else {
                $o.err = "r2=$($r2.ec):$($r2.msg) | r3=$($r3.ec):$($r3.msg)"
            }
        }
        return [PSCustomObject]$o
    }

    $workerStr = $workerSb.ToString()
    foreach ($vf in $runningVmx) {
        $ps = [powershell]::Create()
        $ps.RunspacePool = $pool
        [void]$ps.AddScript($workerStr).AddArgument($vf).AddArgument($vmrun).AddArgument($batHost).AddArgument($tmpRoot)
        $handles += @{ Ps = $ps; Handle = $ps.BeginInvoke() }
    }

    $vmResults = @()
    foreach ($h in $handles) {
        try {
            $r = $h.Ps.EndInvoke($h.Handle)
            if ($r) { $vmResults += $r }
            elseif ($h.Ps.Streams.Error.Count -gt 0 -and -not $res.vmErrSample) {
                $res.vmErrSample = "PS_ERR: " + ($h.Ps.Streams.Error[0].ToString())
            }
        } catch {
            if (-not $res.vmErrSample) { $res.vmErrSample = "INVOKE_ERR: $($_.Exception.Message)" }
        }
        try { $h.Ps.Dispose() } catch {}
    }
    $pool.Close(); $pool.Dispose()

    foreach ($vr in $vmResults) {
        if (-not $vr.ok) {
            $res.vmFailed++
            if ($vr.err -match 'empty passwords|Logon failure|credentials|Anonymous guest|Authentication') {
                $res.vmAuthErr += $vr.vn
            }
            if (-not $res.vmErrSample -and $vr.err) { $res.vmErrSample = "$($vr.vn): $($vr.err)" }
            continue
        }
        $res.vmChecked++
        if ($vr.pb -eq 1) { $res.vmPbOn++ } else { $res.vmNoPb += $vr.vn }
        if ($vr.macro -eq 1) { $res.vmMacroOn++ } else { $res.vmNoMacro += $vr.vn }
        if ($vr.macro -eq 1 -and $vr.pb -eq 0 -and $vr.zl -eq 0 -and $vr.idStat -eq "ACTIVE") {
            $res.vmMacroStalled += $vr.vn
        }
        if (-not $vr.kode -and $vr.macro -eq 1 -and ($vr.idStat -in @("ACTIVE", "ALL_KELAR"))) {
            $res.vmNoKode += $vr.vn
        }
        if ($vr.zl -eq 1) { $res.vmZLaunchOn++ }
        if ($vr.agent -eq 1) { $res.vmAgentOn++ } else { $res.vmNoAgent += $vr.vn }
        if ($vr.zlnk -eq 0) { $res.vmMissingZLnk += $vr.vn }
        elseif ($vr.zexact -eq 0 -and $vr.pb -eq 0 -and $vr.zl -eq 0 -and $vr.idStat -eq "ACTIVE" -and $vr.lastLp -match 'GAGALOPENLAUNCHER|GAGALWAITLAUNCHER') { $res.vmBadZLnkName += $vr.vn }
        if ($vr.idStat -eq "ID_ERROR") { $res.vmIdError += $vr.vn }
        elseif ($vr.idStat -eq "ID_RED") { $res.vmIdRed += $vr.vn }
        elseif ($vr.idStat -eq "ALL_KELAR") { $res.vmIdKelar += $vr.vn }
        elseif ($vr.idStat -eq "EMPTY") { $res.vmIdEmpty += $vr.vn }
        if ($vr.crash30 -ge 3) { $res.vmCrashLoop += "$($vr.vn)($($vr.crash30)x)" }
        if ($vr.idUser) { $res.vmIds += "$($vr.vn):$($vr.idUser)" }
        if ($vr.kode -match '(?i)(public|beginner|training|clan|expert)\s+(\d{3})\s+(pw\d+)') {
            $rk = "$($Matches[1].ToLower())-$($Matches[2])-$($Matches[3].ToUpper())"
            if (-not $res.vmRooms.ContainsKey($rk)) { $res.vmRooms[$rk] = 0 }
            $res.vmRooms[$rk]++
        }
        if ($vr.pb -eq 0 -and $res.vmSampleIssues.Count -lt 6) {
            $res.vmSampleIssues += "$($vr.vn):macro=$($vr.macro),zl=$($vr.zl),np=$($vr.np),id=$($vr.idStat),zlnk=$($vr.zlnk),lp=$($vr.lastLp)"
        }
    }
} catch {
    $res.vmSecErr = $_.Exception.Message
}

Remove-Item $tmpRoot -Recurse -Force -ErrorAction SilentlyContinue
$json = $res | ConvertTo-Json -Compress -Depth 4
Write-Output "AUDIT_JSON:$json"
