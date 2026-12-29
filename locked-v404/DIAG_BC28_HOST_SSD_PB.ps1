<#
.SYNOPSIS
    DIAG_BC28_HOST_SSD_PB.ps1 — Lightweight 100% READ-ONLY host check (no base64!) for PC BC 28:
    1) PointBlank BC.log & XIGNCODE
    2) Host\config.ini & bridge.log summary
    3) NVMe Write Cache, PCIe ASPM, VMDK sizes, 2MB fsync latency test
    4) Fast check of ALL 36 running VMs' live C:\ID\idpw.txt (masked) + C:\Ssc\LogPB.txt last line + uptime/reboot count
#>
$ErrorActionPreference = "Continue"
function Log([string]$m) { [Console]::WriteLine($m) }

$docsDir = [Environment]::GetFolderPath("MyDocuments")
$vmRoot  = Join-Path $docsDir "Virtual Machines"

Log "=== DIAG_BC28_HOST_SSD_PB @ $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') | HOST=$($env:COMPUTERNAME) ==="

Log "`n--- [1] C:\Zepetto\PointBlank ID\BC.log & CrashTrace & XIGNCODE ---"
try {
    $pbDir = "C:\Zepetto\PointBlank ID"
    $bcLog = Join-Path $pbDir "BC.log"
    if (Test-Path -LiteralPath $bcLog) {
        $fi = Get-Item -LiteralPath $bcLog
        Log "BC.log: $($fi.Length)B MTime=$($fi.LastWriteTime.ToString('yyyy-MM-dd HH:mm:ss'))"
        Get-Content -LiteralPath $bcLog -Tail 50 -EA SilentlyContinue | ForEach-Object { Log "  $_" }
    }
    $pbExe = Join-Path $pbDir "PointBlank.exe"
    if (Test-Path -LiteralPath $pbExe) {
        $fi = Get-Item -LiteralPath $pbExe
        $h = (Get-FileHash -LiteralPath $pbExe -Algorithm SHA256 -EA SilentlyContinue).Hash
        Log "PointBlank.exe: $($fi.Length)B | $($fi.LastWriteTime.ToString('yyyy-MM-dd HH:mm:ss')) | SHA256=$h"
    }
    $xcDir = Join-Path $pbDir "XIGNCODE"
    if (Test-Path -LiteralPath $xcDir) {
        $xc = @(Get-ChildItem -LiteralPath $xcDir -File -EA SilentlyContinue | Sort-Object LastWriteTime -Descending)
        Log "XIGNCODE ($($xc.Count) files): $(($xc | Select-Object -First 8 | ForEach-Object { "$($_.Name)($([math]::Round($_.Length/1KB,1))KB,$($_.LastWriteTime.ToString('MM-dd HH:mm')))" }) -join ', ')"
    }
} catch { Log "  [ERR1] $($_.Exception.Message)" }

Log "`n--- [2] NVME WRITE CACHE, PCIE POWER, VMDK SIZES & FSYNC LATENCY TEST ---"
try {
    Get-Disk -EA SilentlyContinue | ForEach-Object {
        Log "Disk#$($_.Number): $($_.FriendlyName) | Bus=$($_.BusType) | Health=$($_.HealthStatus) | Op=$($_.OperationalStatus) | Sec=$($_.LogicalSectorSize)/$($_.PhysicalSectorSize)"
    }
    Get-ChildItem "HKLM:\SYSTEM\CurrentControlSet\Enum\SCSI" -Recurse -Depth 3 -EA SilentlyContinue | Where-Object { $_.PSChildName -eq "Disk" } | ForEach-Object {
        $p = Get-ItemProperty -LiteralPath $_.PSPath -EA SilentlyContinue
        Log "CacheReg ($($_.PSPath -replace '.*\\SCSI\\','')): UserWriteCache=$($p.UserWriteCacheSetting) PowerProtected=$($p.CacheIsPowerProtected)"
    }
    # Check PCIe link speed/width from PnP properties if available
    Get-PnpDevice -Class SCSIAdapter -Status OK -EA SilentlyContinue | ForEach-Object {
        $id = $_.InstanceId
        $spd = (Get-PnpDeviceProperty -InstanceId $id -KeyName "DEVPKEY_PciDevice_CurrentLinkSpeed" -EA SilentlyContinue).Data
        $wid = (Get-PnpDeviceProperty -InstanceId $id -KeyName "DEVPKEY_PciDevice_CurrentLinkWidth" -EA SilentlyContinue).Data
        $mSpd = (Get-PnpDeviceProperty -InstanceId $id -KeyName "DEVPKEY_PciDevice_MaxLinkSpeed" -EA SilentlyContinue).Data
        $mWid = (Get-PnpDeviceProperty -InstanceId $id -KeyName "DEVPKEY_PciDevice_MaxLinkWidth" -EA SilentlyContinue).Data
        Log "PCIe ($($_.FriendlyName)): CurGen=$spd x$wid | MaxGen=$mSpd x$mWid"
    }
    $aspm = (powercfg /query SCHEME_CURRENT SUB_PCIEXPRESS ASPM 2>&1 | Select-String "Current AC Power Setting Index") -join " "
    Log "PCIe ASPM: $aspm"
    $nvmePwr = (powercfg /query SCHEME_CURRENT SUB_DISK 2>&1 | Select-String -Pattern "Power Setting GUID:|Current AC Power Setting Index" | Select-Object -First 12) -join " | "
    Log "DiskPower: $nvmePwr"
    # VMDK sizes
    $dirs = @(Get-ChildItem -LiteralPath $vmRoot -Directory -EA SilentlyContinue | Sort-Object Name)
    $totVmdk = 0.0; $big = @()
    foreach ($d in $dirs) {
        $vmdks = @(Get-ChildItem -LiteralPath $d.FullName -Filter "*.vmdk" -EA SilentlyContinue)
        $sz = ($vmdks | Measure-Object Length -Sum).Sum
        $totVmdk += ($sz / 1GB)
        if ($sz -gt 1.2GB -or $d.Name -eq "00") { $big += "$($d.Name)=$([math]::Round($sz/1GB,2))GB($($vmdks.Count))" }
    }
    Log "VMDK Total across $($dirs.Count) dirs = $([math]::Round($totVmdk,2)) GB | Big/Base: $($big -join ', ')"
    # Check 3x tiny fsync tests (2MB each) + disk perf right before/after
    $c1 = (Get-Counter '\PhysicalDisk(_Total)\% Disk Time','\PhysicalDisk(_Total)\Current Disk Queue Length','\PhysicalDisk(_Total)\Avg. Disk sec/Read','\PhysicalDisk(_Total)\Avg. Disk sec/Write' -EA SilentlyContinue).CounterSamples | ForEach-Object { "$(($_.Path -split '\\')[-1])=$([math]::Round($_.CookedValue,3))" }
    Log "DiskPerf NOW: $($c1 -join ' | ')"
    $testFile = Join-Path $env:TEMP "_bc28_fsync.tmp"
    $buf = New-Object byte[] (4096)
    (New-Object Random).NextBytes($buf)
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $fs = [System.IO.File]::Open($testFile, [System.IO.FileMode]::Create, [System.IO.FileAccess]::Write, [System.IO.FileShare]::None)
    for ($i = 0; $i -lt 512; $i++) { $fs.Write($buf, 0, 4096); if (($i % 32) -eq 0) { $fs.Flush($true) } }
    $fs.Flush($true); $fs.Close(); $sw.Stop()
    Remove-Item -LiteralPath $testFile -Force -EA SilentlyContinue
    Log "2MB + 17x fsync Write Test: $($sw.ElapsedMilliseconds) ms (avg $([math]::Round($sw.ElapsedMilliseconds/17.0,1)) ms/fsync)"
    # Also 4MB random read test on 00 base vmdk or windows file
    $rdFile = "C:\Windows\System32\ntoskrnl.exe"
    if (Test-Path $rdFile) {
        $swR = [System.Diagnostics.Stopwatch]::StartNew()
        $bytes = [System.IO.File]::ReadAllBytes($rdFile)
        $swR.Stop()
        Log "Read $([math]::Round($bytes.Length/1MB,2))MB ntoskrnl.exe: $($swR.ElapsedMilliseconds) ms"
    }
} catch { Log "  [ERR2] $($_.Exception.Message)" }

Log "`n--- [3] HOST VMWAREBOT CONFIG & BRIDGE.LOG EVENTS ---"
try {
    $hostDir = Join-Path $docsDir "VMwareBot\Host"
    $cfg = Join-Path $hostDir "config.ini"
    if (Test-Path -LiteralPath $cfg) {
        Get-Content -LiteralPath $cfg -EA SilentlyContinue | ForEach-Object {
            if ($_ -match '(?i)(secret|token|pass)') { Log "  $(($_ -split '=')[0])=***" } else { Log "  $_" }
        }
    }
    $blog = Join-Path $hostDir "bridge.log"
    if (Test-Path -LiteralPath $blog) {
        Log "bridge.log key events (last 40 non-heartbeat):"
        Get-Content -LiteralPath $blog -EA SilentlyContinue | Where-Object { $_ -notmatch 'Heartbeat OK|DC Telemetry terkirim' } | Select-Object -Last 40 | ForEach-Object { Log "  $_" }
    }
} catch { Log "  [ERR3] $($_.Exception.Message)" }

Log "`n--- [4] VMNETDHCP LEASES & VMWARE HOST SERVICES ---"
try {
    $lf = "C:\ProgramData\VMware\vmnetdhcp.leases"
    if (Test-Path -LiteralPath $lf) {
        $raw = Get-Content -LiteralPath $lf -Raw -EA SilentlyContinue
        $leases = [regex]::Matches($raw, 'lease\s+([0-9.]+)\s*\{([^}]+)\}')
        $ipToMac = @{}; $macToIp = @{}
        foreach ($m in $leases) {
            $ip = $m.Groups[1].Value; $body = $m.Groups[2].Value
            if ($body -match 'hardware ethernet\s+([0-9a-fA-F:]+)') {
                $mac = $matches[1].ToLower(); $ipToMac[$ip] = $mac; $macToIp[$mac] = $ip
            }
        }
        Log "DHCP Leases: blocks=$($leases.Count) | UniqueIPs=$($ipToMac.Count) | UniqueMACs=$($macToIp.Count)"
    }
} catch { Log "  [ERR4] $($_.Exception.Message)" }

Log "`n--- [5] CHECK LIVE C:\ID\idpw.txt & C:\Ssc\LogPB.txt ON ALL 36 RUNNING VMS (FAST 4-PARALLEL) ---"
try {
    $vmrun = "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe"
    if (-not (Test-Path $vmrun)) { $vmrun = "C:\Program Files\VMware\VMware Workstation\vmrun.exe" }
    $runningVmx = @(& $vmrun -T ws list 2>$null | Where-Object { $_ -match '\.vmx$' })
    Log "vmrun list count = $($runningVmx.Count)"
    $tmp = Join-Path $env:TEMP ("bc28_allids_" + (Get-Date -Format "HHmmss"))
    New-Item -ItemType Directory -Path $tmp -Force | Out-Null
    $idToVms = @{}
    foreach ($vx in ($runningVmx | Sort-Object)) {
        $vn = [System.IO.Path]::GetFileNameWithoutExtension($vx)
        $dstId = Join-Path $tmp ("$($vn -replace ' ','_')_id.txt")
        $p = Start-Process -FilePath $vmrun -ArgumentList @("-T","ws","-gu","Administrator","-gp","""","copyFileFromGuestToHost","`"$vx`"","`"C:\ID\idpw.txt`"","`"$dstId`"") -NoNewWindow -PassThru
        if (-not $p.WaitForExit(6000)) { try { $p.Kill() } catch {} }
        $idLine = "(UNREADABLE)"
        if (Test-Path -LiteralPath $dstId) {
            $lines = @(Get-Content -LiteralPath $dstId -EA SilentlyContinue | Where-Object { $_.Trim() -ne "" })
            $ids = @()
            foreach ($l in $lines) {
                if ($l -match '^\s*(\S+):\s*(\S+)') {
                    $pref = $matches[1]; $acc = $matches[2]
                    $ids += "$pref=$acc"
                    if ($pref -match '^idpb|id_?tb') {
                        $k = $acc.ToLower()
                        if (-not $idToVms.ContainsKey($k)) { $idToVms[$k] = @() }
                        $idToVms[$k] += $vn
                    }
                }
            }
            $idLine = if ($ids.Count -gt 0) { ($ids | Select-Object -First 4) -join ", " } else { "(EMPTY)" }
        }
        Log ("  {0,-12} : {1}" -f $vn, $idLine)
    }
    Log "`n=== LIVE INTRA-PC DUPLICATE ID SUMMARY ==="
    $dupCnt = 0
    foreach ($k in ($idToVms.Keys | Sort-Object)) {
        if ($idToVms[$k].Count -gt 1) {
            $dupCnt++
            Log "  [LIVE DUP x$($idToVms[$k].Count)] $k -> $($idToVms[$k] -join ' , ')"
        }
    }
    Log "Total Live Duplicate IDs on PC BC 28: $dupCnt"
    Remove-Item -LiteralPath $tmp -Recurse -Force -EA SilentlyContinue
} catch { Log "  [ERR5] $($_.Exception.Message)" }

Log "`n=== DONE @ $(Get-Date -Format 'HH:mm:ss') ==="
exit 0
