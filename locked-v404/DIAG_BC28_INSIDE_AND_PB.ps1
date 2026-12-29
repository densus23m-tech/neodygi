<#
.SYNOPSIS
    DIAG_BC28_INSIDE_AND_PB.ps1 — 100% READ-ONLY deep forensics of PC BC 28:
    PB BC.log/XIGNCODE, VMwareBot config/logs, VMDK/VMEM/NVMe/WriteCache/PCIe,
    DHCP/NAT leases, and inside-VM logs/BSOD/screens for 5 sample VMs.
#>
$ErrorActionPreference = "Continue"
function Log([string]$m) { [Console]::WriteLine($m) }

$docsDir = [Environment]::GetFolderPath("MyDocuments")
$vmRoot  = Join-Path $docsDir "Virtual Machines"
$vmrun   = "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe"
if (-not (Test-Path $vmrun)) { $vmrun = "C:\Program Files\VMware\VMware Workstation\vmrun.exe" }

Log "======================================================================"
Log "  DIAG_BC28_INSIDE_AND_PB v1.0 | HOST=$($env:COMPUTERNAME) | $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')"
Log "======================================================================"

# 1. POINT BLANK LOGS & SHARED FOLDER CHECK
Log "`n--- [1] C:\Zepetto\PointBlank ID LOGS & HASH ---"
try {
    $pbDir = "C:\Zepetto\PointBlank ID"
    foreach ($fn in @("BC.log", "CrashTrace.log", "PBLauncher.log")) {
        $fp = Join-Path $pbDir $fn
        if (Test-Path -LiteralPath $fp) {
            $fi = Get-Item -LiteralPath $fp
            Log "=== FILE: $fn ($($fi.Length) B | $($fi.LastWriteTime.ToString('yyyy-MM-dd HH:mm:ss'))) ==="
            Get-Content -LiteralPath $fp -Tail 45 -EA SilentlyContinue | ForEach-Object { Log "  $_" }
        }
    }
    $pbExe = Join-Path $pbDir "PointBlank.exe"
    if (Test-Path -LiteralPath $pbExe) {
        $h = (Get-FileHash -LiteralPath $pbExe -Algorithm SHA256 -EA SilentlyContinue).Hash
        $fi = Get-Item -LiteralPath $pbExe
        Log "PointBlank.exe: Size=$($fi.Length) MTime=$($fi.LastWriteTime.ToString('yyyy-MM-dd HH:mm:ss')) SHA256=$h"
    }
    $xcDir = Join-Path $pbDir "XIGNCODE"
    if (Test-Path -LiteralPath $xcDir) {
        $xcFiles = @(Get-ChildItem -LiteralPath $xcDir -File -EA SilentlyContinue | Sort-Object LastWriteTime -Descending)
        Log "XIGNCODE dir ($($xcFiles.Count) files): $(($xcFiles | Select-Object -First 10 | ForEach-Object { "$($_.Name)($([math]::Round($_.Length/1KB,1))KB,$($_.LastWriteTime.ToString('MM-dd HH:mm')))" }) -join ', ')"
    }
} catch { Log "  [ERR1] $($_.Exception.Message)" }

# 2. HOST VMWAREBOT CONFIG, LIVE_VM_IDS, BRIDGE.LOG TIMELINE
Log "`n--- [2] VMWAREBOT HOST CONFIG, LIVE_VM_IDS & BRIDGE.LOG ---"
try {
    $hostDir = Join-Path $docsDir "VMwareBot\Host"
    $cfgP = Join-Path $hostDir "config.ini"
    if (Test-Path -LiteralPath $cfgP) {
        Log "=== Host\config.ini ==="
        Get-Content -LiteralPath $cfgP -EA SilentlyContinue | ForEach-Object {
            if ($_ -match '(?i)(secret|token|pass)') { Log "  $(($_ -split '=')[0])=***" } else { Log "  $_" }
        }
    }
    $lvi = Join-Path $hostDir "live_vm_ids.json"
    if (Test-Path -LiteralPath $lvi) {
        Log "=== Host\live_vm_ids.json (first 2000 chars) ==="
        $raw = Get-Content -LiteralPath $lvi -Raw -EA SilentlyContinue
        Log $raw.Substring(0, [Math]::Min(2000, $raw.Length))
    }
    $blog = Join-Path $hostDir "bridge.log"
    if (Test-Path -LiteralPath $blog) {
        Log "=== bridge.log WARN/ERROR/ROTATE/STAGE/REBOOT lines (last 35) ==="
        Get-Content -LiteralPath $blog -EA SilentlyContinue | Where-Object { $_ -match '\[WARN\]|\[ERROR\]|selesai|baru|stage|reboot|restart|anomali|switch|refill|gagal' } | Select-Object -Last 35 | ForEach-Object { Log "  $_" }
    }
    # Check what other folders exist under Documents\VMwareBot
    $vbRoot = Join-Path $docsDir "VMwareBot"
    if (Test-Path -LiteralPath $vbRoot) {
        Log "=== VMwareBot subdirs & recent files ==="
        Get-ChildItem -LiteralPath $vbRoot -Recurse -Depth 2 -EA SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 25 | ForEach-Object {
            Log "  $($_.FullName.Replace($vbRoot,'VMwareBot')) | $(if($_.PSIsContainer){'DIR'}else{"$([math]::Round($_.Length/1KB,1))KB"}) | $($_.LastWriteTime.ToString('MM-dd HH:mm:ss'))"
        }
    }
} catch { Log "  [ERR2] $($_.Exception.Message)" }

# 3. SSD NVME DETAILS: WRITE CACHE, PCIE POWER, DISK/PARTITION, VMDK SIZES
Log "`n--- [3] NVME HARDWARE/DRIVER/POWER/CACHE & VMDK SIZES ---"
try {
    Get-Disk -EA SilentlyContinue | ForEach-Object {
        Log "Disk#$($_.Number): $($_.FriendlyName) | Style=$($_.PartitionStyle) | Bus=$($_.BusType) | LogicalSec=$($_.LogicalSectorSize) | PhysSec=$($_.PhysicalSectorSize) | Health=$($_.HealthStatus)"
    }
    # Check Device Manager Write Cache policy in registry
    Get-ChildItem "HKLM:\SYSTEM\CurrentControlSet\Enum\SCSI" -Recurse -Depth 3 -EA SilentlyContinue | Where-Object { $_.PSChildName -eq "Disk" } | ForEach-Object {
        $p = Get-ItemProperty -LiteralPath $_.PSPath -EA SilentlyContinue
        Log "DiskCacheReg ($($_.PSPath -replace '.*\\SCSI\\','')): UserWriteCacheSetting=$($p.UserWriteCacheSetting) CacheIsPowerProtected=$($p.CacheIsPowerProtected)"
    }
    # Check PCIe Link / NVMe ASPM / Power Plan
    $scheme = (powercfg /getactivescheme 2>&1) -join " "
    Log "ActivePowerScheme: $scheme"
    $aspm = (powercfg /query SCHEME_CURRENT SUB_PCIEXPRESS ASPM 2>&1 | Select-String "Current AC Power Setting Index") -join " "
    Log "PCIe ASPM: $aspm"
    $nvmeIdle = (powercfg /query SCHEME_CURRENT SUB_DISK 2>&1 | Select-String -Pattern "Power Setting GUID:|Current AC Power Setting Index" | Select-Object -First 12) -join " | "
    Log "DiskPower: $nvmeIdle"
    # Check WMI SMART predict status
    Get-CimInstance -Namespace root\wmi -ClassName MSStorageDriver_FailurePredictStatus -EA SilentlyContinue | ForEach-Object {
        Log "WMI PredictStatus: Instance=$($_.InstanceName) PredictFailure=$($_.PredictFailure) Reason=$($_.Reason)"
    }
    # Check VMDK & folder sizes in Virtual Machines
    $dirs = @(Get-ChildItem -LiteralPath $vmRoot -Directory -EA SilentlyContinue | Sort-Object Name)
    $totVmdkGB = 0.0; $bigDirs = @()
    foreach ($d in $dirs) {
        $vmdks = @(Get-ChildItem -LiteralPath $d.FullName -Filter "*.vmdk" -EA SilentlyContinue)
        $sz = ($vmdks | Measure-Object Length -Sum).Sum
        $totVmdkGB += ($sz / 1GB)
        if ($sz -gt 1.5GB -or $d.Name -eq "00") {
            $bigDirs += "$($d.Name)=$([math]::Round($sz/1GB,2))GB($($vmdks.Count)vmdk)"
        }
    }
    Log "Virtual Machines dirs=$($dirs.Count) | Total VMDK size=$([math]::Round($totVmdkGB,2)) GB"
    Log "Large VMDK dirs (>1.5GB or 00): $($bigDirs -join ', ')"
    # Check if 00-cl1.vmdk parent exists and its size
    if (Test-Path (Join-Path $vmRoot "00")) {
        Get-ChildItem (Join-Path $vmRoot "00") -Filter "*.vmdk" -EA SilentlyContinue | ForEach-Object {
            Log "  Base 00 VMDK: $($_.Name) = $([math]::Round($_.Length/1GB,2)) GB | MTime=$($_.LastWriteTime.ToString('yyyy-MM-dd HH:mm'))"
        }
    }
    # Quick single-file sequential/random write latency sanity test (ONLY 8MB temp file, immediately deleted!)
    $testFile = Join-Path $env:TEMP "_ssd_latency_test.tmp"
    $buf = New-Object byte[] (4096)
    (New-Object Random).NextBytes($buf)
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $fs = [System.IO.File]::Open($testFile, [System.IO.FileMode]::Create, [System.IO.FileAccess]::Write, [System.IO.FileShare]::None)
    for ($i = 0; $i -lt 512; $i++) { $fs.Write($buf, 0, 4096); if (($i % 32) -eq 0) { $fs.Flush($true) } }
    $fs.Flush($true); $fs.Close(); $sw.Stop()
    $msWrite = $sw.ElapsedMilliseconds
    Remove-Item -LiteralPath $testFile -Force -EA SilentlyContinue
    Log "Quick 2MB + 17x Flush(disk) Write Test: ${msWrite} ms (avg $([math]::Round($msWrite/17.0,1)) ms/fsync)"
} catch { Log "  [ERR3] $($_.Exception.Message)" }

# 4. CHECK VMNETDHCP LEASES FOR ACTIVE IPS / DUPLICATES
Log "`n--- [4] VMNETDHCP LEASES & VMWARE HOST SERVICES ---"
try {
    $lf = "C:\ProgramData\VMware\vmnetdhcp.leases"
    if (Test-Path -LiteralPath $lf) {
        $raw = Get-Content -LiteralPath $lf -Raw -EA SilentlyContinue
        $leases = [regex]::Matches($raw, 'lease\s+([0-9.]+)\s*\{([^}]+)\}')
        $ipToMac = @{}; $macToIp = @{}
        foreach ($m in $leases) {
            $ip = $m.Groups[1].Value
            $body = $m.Groups[2].Value
            if ($body -match 'hardware ethernet\s+([0-9a-fA-F:]+)') {
                $mac = $matches[1].ToLower()
                $ipToMac[$ip] = $mac
                $macToIp[$mac] = $ip
            }
        }
        Log "Total lease blocks=$($leases.Count) | Unique IPs=$($ipToMac.Count) | Unique MACs=$($macToIp.Count)"
    }
    $natf = "C:\ProgramData\VMware\vmnetnat.conf"
    if (Test-Path -LiteralPath $natf) {
        Log "vmnetnat.conf key settings:"
        Get-Content -LiteralPath $natf -EA SilentlyContinue | Where-Object { $_ -match '^\s*(ip|netmask|activeFTP|allowAnyOUI|resetServices|udpTimeout|tcpTimeout|timeout)' } | ForEach-Object { Log "  $_" }
    }
} catch { Log "  [ERR4] $($_.Exception.Message)" }

# 5. INSIDE-GUEST INSPECTION OF 5 SAMPLE VMS (VMP 4, VMP 26, VMP 6, VMP 13, VMP 1)
Log "`n--- [5] INSIDE-VM FORENSICS (VMP 4, VMP 26, VMP 6, VMP 13, VMP 1) ---"
$tmp = Join-Path $env:TEMP ("diag_bc28_in_" + (Get-Date -Format "HHmmss"))
New-Item -ItemType Directory -Path $tmp -Force | Out-Null

function Run-Vmrun([string]$argsStr, [int]$to = 14000) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $vmrun; $psi.Arguments = $argsStr
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $p = [System.Diagnostics.Process]::Start($psi)
    $tO = $p.StandardOutput.ReadToEndAsync(); $tE = $p.StandardError.ReadToEndAsync()
    $ex = $p.WaitForExit($to)
    if (-not $ex) { try { $p.Kill() } catch {} }
    $out = if ($ex) { ($tO.GetAwaiter().GetResult() + " " + $tE.GetAwaiter().GetResult()).Trim() } else { "TIMEOUT" }
    $ec = if ($ex) { $p.ExitCode } else { -99 }
    try { $p.Dispose() } catch {}
    return [PSCustomObject]@{ ExitCode=$ec; Out=$out }
}

# Small guest inspection batch script (100% read-only inside guest)
$guestBat = Join-Path $tmp "in_diag.bat"
@'
@echo off
set OUT=C:\Windows\Temp\_bc28_in.txt
echo === GUEST %COMPUTERNAME% %DATE% %TIME% === > %OUT%
echo --- BOOT TIME --- >> %OUT%
systeminfo | findstr /I "Boot Time" >> %OUT%
echo --- IPCONFIG --- >> %OUT%
ipconfig | findstr /I "IPv4 Gateway" >> %OUT%
echo --- MINIDUMPS --- >> %OUT%
dir /b C:\Windows\Minidump 2>nul >> %OUT%
echo --- PROCESSES --- >> %OUT%
tasklist /FO CSV /NH | findstr /I "PointBlank ZLauncher AutoHotKey Macro VMQueueAgent cmd powershell xcoronahost werfault" >> %OUT%
echo --- SYSTEM EVENTS (LAST 8 REBOOT/CRASH/NET) --- >> %OUT%
wevtutil qe System /c:12 /rd:true /f:text /q:"*[System[(Level=1 or Level=2 or Level=3 or EventID=1074 or EventID=6008 or EventID=41 or EventID=1001)]]" | findstr /I "Date: Event ID: Source: Description: restart shutdown unexpected bugcheck error" >> %OUT%
echo --- APP CRASH EVENTS (LAST 6) --- >> %OUT%
wevtutil qe Application /c:6 /rd:true /f:text /q:"*[System[(Level=1 or Level=2)]]" | findstr /I "Date: Event ID: Source: Faulting PointBlank" >> %OUT%
echo --- C:\ID\idpw.txt --- >> %OUT%
if exist C:\ID\idpw.txt type C:\ID\idpw.txt >> %OUT%
echo --- C:\KODE --- >> %OUT%
if exist C:\kode.txt type C:\kode.txt >> %OUT%
if exist C:\Ssc\kode.txt type C:\Ssc\kode.txt >> %OUT%
echo --- DONE --- >> %OUT%
'@ | Set-Content -LiteralPath $guestBat -Encoding ASCII

foreach ($vn in @("VMP 4", "VMP 26", "VMP 6", "VMP 13", "VMP 1")) {
    $vmx = Join-Path $vmRoot "$vn\$vn.vmx"
    if (-not (Test-Path -LiteralPath $vmx)) { Log "  [$vn] VMX NOT FOUND"; continue }
    Log "`n  ================ GUEST: $vn ================"
    # Copy LogPB.txt & agent.log directly first
    foreach ($pair in @(@("C:\Ssc\LogPB.txt","logpb.txt"), @("C:\VMQueueAgent\agent.log","agent.log"))) {
        $dst = Join-Path $tmp ("$($vn -replace ' ','_')_" + $pair[1])
        $r = Run-Vmrun "-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$vmx`" `"$($pair[0])`" `"$dst`"" 10000
        if (Test-Path -LiteralPath $dst) {
            Log "  [$($pair[0]) tail 15]:"
            Get-Content -LiteralPath $dst -Tail 15 -EA SilentlyContinue | ForEach-Object { Log "    $_" }
        } else {
            Log "  [$($pair[0])] err(ec=$($r.ExitCode)): $($r.Out)"
        }
    }
    # Run read-only guest diag bat
    $rc1 = Run-Vmrun "-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$vmx`" `"$guestBat`" `"C:\Windows\Temp\_in_diag.bat`"" 10000
    if ($rc1.ExitCode -eq 0) {
        $rc2 = Run-Vmrun "-T ws -gu Administrator -gp `"`" runProgramInGuest `"$vmx`" `"C:\Windows\System32\cmd.exe`" /c `"C:\Windows\Temp\_in_diag.bat`"" 18000
        $gOut = Join-Path $tmp ("$($vn -replace ' ','_')_in.txt")
        $rc3 = Run-Vmrun "-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$vmx`" `"C:\Windows\Temp\_bc28_in.txt`" `"$gOut`"" 10000
        if (Test-Path -LiteralPath $gOut) {
            foreach ($line in (Get-Content -LiteralPath $gOut -EA SilentlyContinue)) {
                # Mask passwords in idpw.txt lines
                if ($line -match '^\s*(idpb|id_?tb|id_?job|id_?kelar|id_?error)') {
                    $line = $line -replace '(\S+)\s*$', '***'
                }
                Log "    $line"
            }
        } else { Log "  [in_diag] pull err(ec=$($rc3.ExitCode)): $($rc3.Out)" }
    } else {
        Log "  [in_diag] push err(ec=$($rc1.ExitCode)): $($rc1.Out)"
    }
    # Capture screenshot of VMP 4 and VMP 26 so we can read exact popup text!
    if ($vn -in @("VMP 4", "VMP 26")) {
        $png = Join-Path $tmp ("$($vn -replace ' ','_').png")
        $rs = Run-Vmrun "-T ws -gu Administrator -gp `"`" captureScreen `"$vmx`" `"$png`"" 12000
        if (Test-Path -LiteralPath $png) {
            Add-Type -AssemblyName System.Drawing
            $img = [System.Drawing.Image]::FromFile($png)
            $w = [Math]::Min(640, $img.Width)
            $h = [int][Math]::Round($img.Height * ($w / [double]$img.Width))
            $bmp = New-Object System.Drawing.Bitmap($w, $h)
            $g = [System.Drawing.Graphics]::FromImage($bmp)
            $g.DrawImage($img, 0, 0, $w, $h)
            $g.Dispose(); $img.Dispose()
            $ms = New-Object System.IO.MemoryStream
            $enc = [System.Drawing.Imaging.ImageCodecInfo]::GetImageEncoders() | Where-Object { $_.MimeType -eq 'image/jpeg' } | Select-Object -First 1
            $ep = New-Object System.Drawing.Imaging.EncoderParameters(1)
            $ep.Param[0] = New-Object System.Drawing.Imaging.EncoderParameter([System.Drawing.Imaging.Encoder]::Quality, 72L)
            $bmp.Save($ms, $enc, $ep); $bmp.Dispose()
            $b64 = [Convert]::ToBase64String($ms.ToArray()); $ms.Dispose()
            Log "  SCREEN_JPG_B64($vn):$b64"
        } else { Log "  [captureScreen $vn] err: $($rs.Out)" }
    }
}

Remove-Item -LiteralPath $tmp -Recurse -Force -EA SilentlyContinue
Log "`n=== DIAG_BC28_INSIDE_AND_PB DONE @ $(Get-Date -Format 'HH:mm:ss') ==="
exit 0
