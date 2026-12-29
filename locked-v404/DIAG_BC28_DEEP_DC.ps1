<#
.SYNOPSIS
    DIAG_BC28_DEEP_DC.ps1 — 100% READ-ONLY deep forensics comparing PC BC 28 vs healthy 36-VM twin:
    Running VM MAC/VMX audit, VMware NAT/DHCP leases & host network/loss, detailed RAM/KernelPool/GPU/SSD,
    C:\Zepetto\PointBlank ID & BC.log, and inside-guest logs + exact popup text + ipconfig for 4 VMs.
#>
$ErrorActionPreference = "Continue"
function Log([string]$m) { [Console]::WriteLine($m) }

$docsDir = [Environment]::GetFolderPath("MyDocuments")
$vmRoot  = Join-Path $docsDir "Virtual Machines"
$vmrun   = "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe"
if (-not (Test-Path $vmrun)) { $vmrun = "C:\Program Files\VMware\VMware Workstation\vmrun.exe" }

Log "======================================================================"
Log "  DIAG_BC28_DEEP_DC v1.0 | HOST=$($env:COMPUTERNAME) | $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')"
Log "======================================================================"

# 1. RUNNING VMX AUDIT (ONLY ACTUALLY RUNNING VMs!)
Log "`n--- [1] RUNNING VMs: MAC ADDRESSES & VMX SETTINGS ---"
$runningVmxPaths = @()
try {
    $vmxProcs = @(Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe'" -EA SilentlyContinue)
    Log "Running vmware-vmx.exe count = $($vmxProcs.Count)"
    $macMap = @{}
    $memSizes = @{}; $vramSizes = @{}; $netTypes = @{}; $vdevs = @{}; $pshareOn = 0; $trimSet = 0; $namedFalse = 0; $enable3d = 0
    $totalVmxWS = 0L; $totalVmxPriv = 0L
    foreach ($p in $vmxProcs) {
        $totalVmxWS += [int64]$p.WorkingSetSize
        $totalVmxPriv += [int64]$p.PageFileUsage
        if ($p.CommandLine -match '"([^"]+\.vmx)"') {
            $vf = $matches[1]
            $runningVmxPaths += $vf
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
                $nt = if ($txt -match '(?m)^ethernet0\.connectionType\s*=\s*"([^"]+)"') { $matches[1] } else { "(def)" }
                $netTypes[$nt] = [int]$netTypes[$nt] + 1
                $vd = if ($txt -match '(?m)^ethernet0\.virtualDev\s*=\s*"([^"]+)"') { $matches[1] } else { "(def)" }
                $vdevs[$vd] = [int]$vdevs[$vd] + 1
                if ($txt -match '(?m)^sched\.mem\.pshare\.enable\s*=\s*"TRUE"') { $pshareOn++ }
                if ($txt -match '(?m)^MemTrimRate\s*=') { $trimSet++ }
                if ($txt -match '(?m)^mainMem\.useNamedFile\s*=\s*"FALSE"') { $namedFalse++ }
                if ($txt -match '(?m)^mks\.enable3d\s*=\s*"TRUE"') { $enable3d++ }
            }
        }
    }
    $dupMacs = @($macMap.GetEnumerator() | Where-Object { $_.Value.Count -gt 1 })
    Log "Total vmx WS=$([math]::Round($totalVmxWS/1GB,2))GB | Commit(PageFileUsage)=$([math]::Round($totalVmxPriv/1GB,2))GB"
    Log "memsize=$((($memSizes.GetEnumerator() | ForEach-Object { "$($_.Key)=$($_.Value)" }) -join ', ')) | vramSize=$((($vramSizes.GetEnumerator() | ForEach-Object { "$($_.Key)=$($_.Value)" }) -join ', '))"
    Log "netType=$((($netTypes.GetEnumerator() | ForEach-Object { "$($_.Key)=$($_.Value)" }) -join ', ')) | vdev=$((($vdevs.GetEnumerator() | ForEach-Object { "$($_.Key)=$($_.Value)" }) -join ', '))"
    Log "pshare=TRUE:$pshareOn | MemTrimRate:$trimSet | useNamedFile=FALSE:$namedFalse | enable3d=TRUE:$enable3d"
    Log "RUNNING UNIQUE MACS=$($macMap.Count) / $($runningVmxPaths.Count) | DUPLICATE MAC GROUPS=$($dupMacs.Count)"
    foreach ($d in $dupMacs) {
        Log "  [!!! DUP MAC] $($d.Key) -> ($($d.Value.Count) VMs): $($d.Value -join ', ')"
    }
} catch { Log "  [ERR1] $($_.Exception.Message)" }

# 2. VMWARE NAT/DHCP & HOST NETWORK + PACKET LOSS
Log "`n--- [2] VMWARE NAT/DHCP LEASES & HOST NETWORK ---"
try {
    foreach ($nf in @("C:\ProgramData\VMware\vmnetdhcp.leases", "C:\ProgramData\VMware\vmnetdhcp.conf", "C:\ProgramData\VMware\vmnetnat.conf")) {
        if (Test-Path $nf) {
            $fi = Get-Item $nf
            Log "NetFile $(Split-Path -Leaf $nf): Size=$($fi.Length)B MTime=$($fi.LastWriteTime.ToString('yyyy-MM-dd HH:mm:ss'))"
        } else { Log "NetFile MISSING: $nf" }
    }
    $leasesPath = "C:\ProgramData\VMware\vmnetdhcp.leases"
    if (Test-Path $leasesPath) {
        $rawL = Get-Content -LiteralPath $leasesPath -Raw -EA SilentlyContinue
        $blocks = [regex]::Matches($rawL, 'lease\s+([0-9.]+)\s*\{([^}]+)\}')
        $ipSet = @{}; $lMacSet = @{}
        foreach ($b in $blocks) {
            $ip = $b.Groups[1].Value; $body = $b.Groups[2].Value
            $hm = if ($body -match 'hardware ethernet\s+([0-9a-fA-F:]+)') { $matches[1].ToUpper() } else { "?" }
            $ipSet[$ip] = $hm; $lMacSet[$hm] = $ip
        }
        Log "vmnetdhcp.leases: totalBlocks=$($blocks.Count) uniqueIPs=$($ipSet.Count) uniqueMACs=$($lMacSet.Count)"
    }
    Get-Process -Name "vmnat","vmnetdhcp","vmware","vmware-authd" -EA SilentlyContinue | ForEach-Object {
        Log "  Proc $($_.ProcessName) PID=$($_.Id): WS=$([math]::Round($_.WorkingSet64/1MB,1))MB Priv=$([math]::Round($_.PrivateMemorySize64/1MB,1))MB Handles=$($_.HandleCount) CPU=$([math]::Round($_.CPU,1))s"
    }
    Get-NetAdapter -EA SilentlyContinue | ForEach-Object {
        $st = Get-NetAdapterStatistics -Name $_.Name -EA SilentlyContinue
        Log "  NIC '$($_.Name)' ($($_.InterfaceDescription)): Status=$($_.Status) Speed=$($_.LinkSpeed) RxErr=$($st.ReceivedPacketErrors) RxDrop=$($st.ReceivedDiscardedPackets) TxErr=$($st.OutboundPacketErrors) TxDrop=$($st.OutboundDiscardedPackets)"
    }
    $ipCfg = Get-NetIPConfiguration -EA SilentlyContinue | Where-Object { $_.IPv4DefaultGateway } | Select-Object -First 1
    if ($ipCfg) {
        $gw = $ipCfg.IPv4DefaultGateway.NextHop
        Log "  HostIP=$($ipCfg.IPv4Address.IPAddress) GW=$gw DNS=$($ipCfg.DNSServer.ServerAddresses -join ',')"
        foreach ($tgt in @($gw, "1.1.1.1", "8.8.8.8")) {
            $pOut = (ping -n 8 -w 1000 $tgt 2>&1) -join " | "
            $loss = if ($pOut -match 'Lost = (\d+) \((\d+% loss)\)') { $matches[2] } else { "?" }
            $rtt  = if ($pOut -match 'Minimum = (\d+ms), Maximum = (\d+ms), Average = (\d+ms)') { "min=$($matches[1]) max=$($matches[2]) avg=$($matches[3])" } else { "no-rtt" }
            Log "  Ping $tgt (8x): $loss | $rtt"
        }
    }
    try {
        $pubIp = (Invoke-RestMethod -Uri "https://api.ipify.org" -TimeoutSec 4 -EA Stop)
        Log "  PublicIP=$pubIp"
    } catch { Log "  PublicIP=ERR($($_.Exception.Message))" }
    $fw = @(Get-NetFirewallProfile -EA SilentlyContinue | ForEach-Object { "$($_.Name)=$($_.Enabled)" })
    Log "  Firewall: $($fw -join ', ')"
    $tcps = @(Get-NetTCPConnection -EA SilentlyContinue)
    $byState = $tcps | Group-Object State | ForEach-Object { "$($_.Name)=$($_.Count)" }
    $pbPorts = @($tcps | Where-Object { $_.RemotePort -in @(39190,39100,40000,40001,40002,40003,40004,40005,40006,40007,40008,40009,40010,49100) })
    $pbByState = $pbPorts | Group-Object State | ForEach-Object { "$($_.Name)=$($_.Count)" }
    Log "  TCP All=$($tcps.Count) ($($byState -join ', ')) | PB-Ports=$($pbPorts.Count) ($($pbByState -join ', '))"
} catch { Log "  [ERR2] $($_.Exception.Message)" }

# 3. HOST RAM / KERNEL POOL / GPU / VMWARE / SSD / DEFENDER
Log "`n--- [3] HOST RAM BREAKDOWN, KERNEL POOL, GPU, VMWARE, SSD ---"
try {
    $os = Get-CimInstance Win32_OperatingSystem
    $cs = Get-CimInstance Win32_ComputerSystem
    $totGB = [math]::Round($cs.TotalPhysicalMemory/1GB, 2)
    $freeGB = [math]::Round($os.FreePhysicalMemory/1MB, 2)
    Log "OS Build=$($os.BuildNumber) LastBoot=$($os.LastBootUpTime) | RAM Total=${totGB}GB Free=${freeGB}GB"
    $counters = @(
        "\Memory\Available MBytes",
        "\Memory\Committed Bytes",
        "\Memory\Commit Limit",
        "\Memory\Pool Nonpaged Bytes",
        "\Memory\Pool Paged Bytes",
        "\Memory\System Driver Resident Bytes",
        "\Memory\Cache Bytes",
        "\Memory\Modified Page List Bytes",
        "\Memory\Standby Cache Normal Priority Bytes",
        "\Memory\Standby Cache Core Bytes",
        "\Memory\Standby Cache Reserve Bytes",
        "\Memory\Pages/sec",
        "\Memory\Pages Input/sec",
        "\Memory\Pages Output/sec",
        "\PhysicalDisk(_Total)\% Disk Time",
        "\PhysicalDisk(_Total)\Current Disk Queue Length",
        "\PhysicalDisk(_Total)\Avg. Disk sec/Read",
        "\PhysicalDisk(_Total)\Avg. Disk sec/Write",
        "\PhysicalDisk(_Total)\Disk Read Bytes/sec",
        "\PhysicalDisk(_Total)\Disk Write Bytes/sec"
    )
    $s = Get-Counter -Counter $counters -SampleInterval 1 -MaxSamples 1 -EA SilentlyContinue
    foreach ($c in $s.CounterSamples) {
        $p = ($c.Path -replace '^\\\\[^\\]+\\','')
        $v = $c.CookedValue
        if ($p -match 'Bytes$' -and $p -notmatch '/sec') {
            Log ("  {0,-48} = {1,8:N1} MB" -f $p, ($v / 1MB))
        } elseif ($p -match 'Bytes/sec') {
            Log ("  {0,-48} = {1,8:N2} MB/s" -f $p, ($v / 1MB))
        } else {
            Log ("  {0,-48} = {1,8:N3}" -f $p, $v)
        }
    }
    $mm = Get-MMAgent -EA SilentlyContinue
    Log "MMAgent: MemComp=$($mm.MemoryCompression) PageComb=$($mm.PageCombining)"
    $topNonVmx = Get-Process -EA SilentlyContinue | Where-Object { $_.ProcessName -ne 'vmware-vmx' } | Sort-Object WorkingSet64 -Descending | Select-Object -First 8
    Log "Top 8 non-vmx by WS: $(($topNonVmx | ForEach-Object { "$($_.ProcessName)(WS=$([math]::Round($_.WorkingSet64/1MB,0))MB,Priv=$([math]::Round($_.PrivateMemorySize64/1MB,0))MB)" }) -join '; ')"
    Get-CimInstance Win32_VideoController -EA SilentlyContinue | ForEach-Object {
        Log "GPU: $($_.Name) | Driver=$($_.DriverVersion) Date=$($_.DriverDate) | AdapterRAM=$([math]::Round($_.AdapterRAM/1MB,0))MB"
    }
    $vmExe = "C:\Program Files (x86)\VMware\VMware Workstation\vmware.exe"
    if (Test-Path $vmExe) { Log "VMware.exe Ver=$((Get-Item $vmExe).VersionInfo.FileVersion)" }
    foreach ($cf in @("C:\ProgramData\VMware\VMware Workstation\config.ini", (Join-Path $env:APPDATA "VMware\preferences.ini"))) {
        if (Test-Path $cf) {
            Log "CFG $(Split-Path -Leaf $cf): $((Get-Content $cf -EA SilentlyContinue | Where-Object { $_ -match 'prefvmx|mem|mks|mainMem|snapshot|priority|allow' }) -join ' | ')"
        }
    }
    $mp = Get-MpPreference -EA SilentlyContinue
    $ms = Get-MpComputerStatus -EA SilentlyContinue
    Log "Defender: RTP=$($ms.RealTimeProtectionEnabled) | ExclPaths=$($mp.ExclusionPath -join ', ')"
    Get-PhysicalDisk -EA SilentlyContinue | ForEach-Object {
        $rel = $_ | Get-StorageReliabilityCounter -EA SilentlyContinue
        Log "SSD: $($_.FriendlyName) FW=$($_.FirmwareVersion) Bus=$($_.BusType) Health=$($_.HealthStatus) Temp=$($rel.Temperature)C Wear=$($rel.Wear)% ReadLatMax=$($rel.ReadLatencyMax)ms WriteLatMax=$($rel.WriteLatencyMax)ms"
    }
    Get-ChildItem "HKLM:\SYSTEM\CurrentControlSet\Enum\SCSI" -Recurse -Depth 3 -EA SilentlyContinue | Where-Object { $_.PSChildName -eq "Disk" } | ForEach-Object {
        $p = Get-ItemProperty -LiteralPath $_.PSPath -EA SilentlyContinue
        Log "DiskWriteCacheReg: UserWriteCacheSetting=$($p.UserWriteCacheSetting) CacheIsPowerProtected=$($p.CacheIsPowerProtected)"
    }
    $hmb = Get-ItemProperty "HKLM:\SYSTEM\CurrentControlSet\Control\StorPort" -Name HmbAllocationPolicy -EA SilentlyContinue
    Log "StorPort HmbAllocationPolicy=$($hmb.HmbAllocationPolicy) | PowerScheme=$((powercfg /getactivescheme 2>&1) -join ' ')"
} catch { Log "  [ERR3] $($_.Exception.Message)" }

# 4. POINT BLANK HOST SHARED FOLDER & BC.LOG
Log "`n--- [4] C:\Zepetto\PointBlank ID & BC.log ---"
try {
    $pbDir = "C:\Zepetto\PointBlank ID"
    $pbExe = Join-Path $pbDir "PointBlank.exe"
    if (Test-Path $pbExe) {
        $fi = Get-Item $pbExe
        $h = (Get-FileHash $pbExe -Algorithm SHA256 -EA SilentlyContinue).Hash
        Log "PointBlank.exe: Size=$($fi.Length) MTime=$($fi.LastWriteTime.ToString('yyyy-MM-dd HH:mm:ss')) SHA256=$($h.Substring(0,16))..."
    }
    $zlExe = Join-Path $pbDir "ZLauncher.exe"
    if (Test-Path $zlExe) {
        $fi = Get-Item $zlExe
        Log "ZLauncher.exe: Size=$($fi.Length) MTime=$($fi.LastWriteTime.ToString('yyyy-MM-dd HH:mm:ss'))"
    }
    $bcLog = Join-Path $pbDir "BC.log"
    if (Test-Path $bcLog) {
        $fi = Get-Item $bcLog
        Log "BC.log ($($fi.Length)B, $($fi.LastWriteTime.ToString('yyyy-MM-dd HH:mm:ss'))) tail 25:"
        Get-Content $bcLog -Tail 25 -EA SilentlyContinue | ForEach-Object { Log "  $_" }
    }
    $xcDir = Join-Path $pbDir "XIGNCODE"
    if (Test-Path $xcDir) {
        $xcs = @(Get-ChildItem $xcDir -File -EA SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 8)
        Log "XIGNCODE: $(($xcs | ForEach-Object { "$($_.Name)($([math]::Round($_.Length/1KB,1))KB,$($_.LastWriteTime.ToString('MM-dd HH:mm')))" }) -join ', ')"
    }
} catch { Log "  [ERR4] $($_.Exception.Message)" }

# 5. INSIDE 4 SAMPLE RUNNING VMs (VM 31, VM 33, VM 28, VM 30 or first 4 running)
Log "`n--- [5] INSIDE-VM LOGS, IP/MAC, POPUP DIALOG TEXT (4 SAMPLE VMs) ---"
function Run-VmrunSafe([string]$argsStr, [int]$timeoutMs = 12000) {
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

$tmp = Join-Path $env:TEMP ("diag_dc_" + (Get-Date -Format "HHmmss"))
New-Item -ItemType Directory -Path $tmp -Force | Out-Null

# Small Win7-compatible VBS/PS inside guest to inspect network, PB procs, and exact visible dialog text!
$guestPs = Join-Path $tmp "in_chk.ps1"
@'
$out = "C:\Windows\Temp\_gchk.txt"
$lines = New-Object System.Collections.Generic.List[string]
$lines.Add("=== GUEST $env:COMPUTERNAME @ $(Get-Date -Format 'HH:mm:ss') ===")
$ip = (ipconfig /all 2>&1) | Select-String -Pattern "Physical Address|IPv4 Address|Default Gateway|DNS Servers"
foreach ($l in $ip) { $lines.Add("NET: $($l.Line.Trim())") }
$p = (ping -n 3 -w 1000 1.1.1.1 2>&1) -join " | "
$lines.Add("PING_1.1.1.1: " + ($p -replace '.*(Lost = [^\r\n]+).*','$1'))
$procs = @(Get-Process -EA SilentlyContinue | Where-Object { $_.ProcessName -match 'PointBlank|ZLauncher|Macro|AutoHot|VMQueue|xcoronahost|PBLauncher|WerFault' } | ForEach-Object { "$($_.ProcessName)(WS=$([math]::Round($_.WorkingSet64/1MB,0))MB,Title='$($_.MainWindowTitle)')" })
$lines.Add("PROCS: " + ($procs -join '; '))
Add-Type @"
using System;
using System.Text;
using System.Collections.Generic;
using System.Runtime.InteropServices;
public class WScan {
  public delegate bool EnumProc(IntPtr h, IntPtr l);
  [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc p, IntPtr l);
  [DllImport("user32.dll")] public static extern bool EnumChildWindows(IntPtr parent, EnumProc p, IntPtr l);
  [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern int GetWindowText(IntPtr h, StringBuilder sb, int max);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern int GetClassName(IntPtr h, StringBuilder sb, int max);
  public static List<string> Dump() {
    var res = new List<string>();
    EnumWindows((h, l) => {
      if (!IsWindowVisible(h)) return true;
      var t = new StringBuilder(256); GetWindowText(h, t, 256);
      var c = new StringBuilder(128); GetClassName(h, c, 128);
      string ts = t.ToString().Trim(); string cs = c.ToString().Trim();
      if (ts.Length > 0 || cs == "#32770") {
        var kids = new List<string>();
        if (cs == "#32770" || ts.IndexOf("Point", StringComparison.OrdinalIgnoreCase) >= 0 || ts.IndexOf("Error", StringComparison.OrdinalIgnoreCase) >= 0 || ts.IndexOf("Launcher", StringComparison.OrdinalIgnoreCase) >= 0 || ts.IndexOf("Notice", StringComparison.OrdinalIgnoreCase) >= 0 || ts.IndexOf("XIGN", StringComparison.OrdinalIgnoreCase) >= 0) {
          EnumChildWindows(h, (ch, cl) => {
            var ct = new StringBuilder(256); GetWindowText(ch, ct, 256);
            string cts = ct.ToString().Trim();
            if (cts.Length > 0) kids.Add(cts);
            return true;
          }, IntPtr.Zero);
        }
        res.Add(string.Format("[{0}] '{1}' kids=[{2}]", cs, ts, string.Join(" | ", kids)));
      }
      return true;
    }, IntPtr.Zero);
    return res;
  }
}
"@
foreach ($w in [WScan]::Dump()) { $lines.Add("WIN: $w") }
foreach ($f in @("C:\ID\idpw.txt", "C:\kode.txt", "C:\Ssc\kode.txt")) {
  if (Test-Path $f) {
    $raw = (Get-Content $f -EA SilentlyContinue | Select-Object -First 4) -join " || "
    if ($f -match 'idpw') { $raw = $raw -replace '(\S+)\s*$', '***' }
    $lines.Add("FILE $f : $raw")
  }
}
$ev = (wevtutil qe System /c:6 /rd:true /f:text /q:"*[System[(Level=1 or Level=2 or Level=3 or EventID=1074)]]" 2>&1) | Select-String -Pattern "Date:|Event ID:|Source:|Description:" | Select-Object -First 16
foreach ($e in $ev) { $lines.Add("EVT: $($e.Line.Trim())") }
$lines | Set-Content -Path $out -Encoding UTF8
'@ | Set-Content -LiteralPath $guestPs -Encoding UTF8

# Pick target VMs: prefer VM 31, VM 33, VM 28, VMP 1 if running; else first 4 running
$preferred = @("VM 31", "VM 33", "VM 28", "VMP 1", "VM 30", "VM 29", "VM 16", "VM 1")
$picked = @()
foreach ($pn in $preferred) {
    $m = $runningVmxPaths | Where-Object { [System.IO.Path]::GetFileNameWithoutExtension($_) -eq $pn } | Select-Object -First 1
    if ($m -and ($picked.Count -lt 4)) { $picked += $m }
}
if ($picked.Count -lt 4) {
    foreach ($rp in $runningVmxPaths) {
        if ($picked -notcontains $rp -and $picked.Count -lt 4) { $picked += $rp }
    }
}

foreach ($vmx in $picked) {
    $vn = [System.IO.Path]::GetFileNameWithoutExtension($vmx)
    Log "`n  ================ GUEST: $vn ================"
    foreach ($pair in @(@("C:\Ssc\LogPB.txt","logpb.txt"), @("C:\VMQueueAgent\agent.log","agent.log"))) {
        $dst = Join-Path $tmp ("$($vn -replace ' ','_')_" + $pair[1])
        $r = Run-VmrunSafe "-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$vmx`" `"$($pair[0])`" `"$dst`"" 10000
        if (Test-Path -LiteralPath $dst) {
            Log "  [$($pair[0]) tail 12]:"
            Get-Content -LiteralPath $dst -Tail 12 -EA SilentlyContinue | ForEach-Object { Log "    $_" }
        } else {
            Log "  [$($pair[0])] err(ec=$($r.ExitCode)): $($r.Out)"
        }
    }
    $r1 = Run-VmrunSafe "-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$vmx`" `"$guestPs`" `"C:\Windows\Temp\_in_chk.ps1`"" 10000
    if ($r1.ExitCode -eq 0) {
        $r2 = Run-VmrunSafe "-T ws -gu Administrator -gp `"`" runProgramInGuest `"$vmx`" `"C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe`" -NoProfile -ExecutionPolicy Bypass -File `"C:\Windows\Temp\_in_chk.ps1`"" 15000
        $gOut = Join-Path $tmp ("$($vn -replace ' ','_')_gchk.txt")
        $r3 = Run-VmrunSafe "-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$vmx`" `"C:\Windows\Temp\_gchk.txt`" `"$gOut`"" 10000
        if (Test-Path -LiteralPath $gOut) {
            Get-Content -LiteralPath $gOut -EA SilentlyContinue | ForEach-Object { Log "    $_" }
        } else { Log "  [gchk] pull err(ec=$($r3.ExitCode)): $($r3.Out) | run(ec=$($r2.ExitCode)): $($r2.Out)" }
    } else {
        Log "  [gchk] push err(ec=$($r1.ExitCode)): $($r1.Out)"
    }
}

try { Remove-Item -LiteralPath $tmp -Recurse -Force -EA SilentlyContinue } catch {}
Log "`n=== DIAG_BC28_DEEP_DC DONE @ $(Get-Date -Format 'HH:mm:ss') ==="
