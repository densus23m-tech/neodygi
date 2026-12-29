<#
.SYNOPSIS
    DIAG_BC33_VERIFY_LIVE.ps1 — Fast post-boot verification on PC BC 33:
    Checks NIC LinkSpeed/TxErr after EEE fix, VRAM/RAM/Overlay, PB TCP connections,
    BC.log live GB activity, and inside-guest LogPB.txt (TOP 6) + agent.log (TAIL 5) for 4 TBs + 2 JOBs.
#>
$ErrorActionPreference = "Continue"
function Log([string]$m) { [Console]::WriteLine($m) }

$docsDir = [Environment]::GetFolderPath("MyDocuments")
$vmRoot  = Join-Path $docsDir "Virtual Machines"
$vmrun   = "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe"
if (-not (Test-Path $vmrun)) { $vmrun = "C:\Program Files\VMware\VMware Workstation\vmrun.exe" }

Log "=== DIAG_BC33_VERIFY_LIVE @ $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') ==="
$nic = Get-NetAdapter -Name "Ethernet" -EA SilentlyContinue
$nst = Get-NetAdapterStatistics -Name "Ethernet" -EA SilentlyContinue
Log "NIC Ethernet: Link=$($nic.LinkSpeed) FullDuplex=$($nic.FullDuplex) RxErr=$($nst.ReceivedPacketErrors) TxErr=$($nst.OutboundPacketErrors)"
Get-NetAdapterAdvancedProperty -Name "Ethernet" -EA SilentlyContinue | Where-Object { $_.RegistryKeyword -match 'SpeedDuplex|EEE|Green|PowerSaving' } | ForEach-Object {
    Log "  NIC Prop $($_.RegistryKeyword) = $($_.DisplayValue)"
}
$vmxCnt = @(Get-Process -Name "vmware-vmx" -EA SilentlyContinue).Count
$totWS = [math]::Round(((Get-Process -Name "vmware-vmx" -EA SilentlyContinue | Measure-Object WorkingSet64 -Sum).Sum)/1GB, 2)
$ovCnt = @(Get-Process -EA SilentlyContinue | Where-Object { $_.ProcessName -match 'NVIDIA Overlay|nvsphelper' }).Count
$nvSmi = "C:\Windows\System32\nvidia-smi.exe"
$vram = if (Test-Path $nvSmi) { (& $nvSmi --query-gpu=memory.used,memory.total,utilization.gpu --format=csv,noheader 2>&1) -join "" } else { "n/a" }
$tcps = @(Get-NetTCPConnection -EA SilentlyContinue)
$pbPorts = @($tcps | Where-Object { $_.RemotePort -in @(39190,39100,40000,40001,40002,40003,40004,40005,40006,40007,40008,40009,40010,49100) })
$pbSt = $pbPorts | Group-Object State | ForEach-Object { "$($_.Name)=$($_.Count)" }
Log "VMX=$vmxCnt (WS=${totWS}GB) | VRAM=($vram) | OverlayProcs=$ovCnt | PB_TCP=$($pbPorts.Count) ($($pbSt -join ', '))"

$c = Get-Counter "\Memory\Available MBytes","\Memory\Pages/sec","\PhysicalDisk(_Total)\% Disk Time","\PhysicalDisk(_Total)\Avg. Disk sec/Read","\PhysicalDisk(_Total)\Avg. Disk sec/Write" -SampleInterval 1 -MaxSamples 1 -EA SilentlyContinue
foreach ($cs in $c.CounterSamples) { Log ("  {0,-42} = {1:N3}" -f ($cs.Path -replace '^\\\\[^\\]+\\',''), $cs.CookedValue) }

$bcLog = "C:\Zepetto\PointBlank ID\BC.log"
if (Test-Path $bcLog) {
    $fi = Get-Item $bcLog
    Log "BC.log ($($fi.Length)B, $($fi.LastWriteTime.ToString('HH:mm:ss'))) tail 10:"
    Get-Content $bcLog -Tail 10 -EA SilentlyContinue | ForEach-Object { Log "  $_" }
}

function Run-VmrunSafe([string]$argsStr, [int]$timeoutMs = 8000) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $vmrun; $psi.Arguments = $argsStr
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $proc = [System.Diagnostics.Process]::Start($psi)
    $outTask = $proc.StandardOutput.ReadToEndAsync(); $errTask = $proc.StandardError.ReadToEndAsync()
    $exited = $proc.WaitForExit($timeoutMs)
    if (-not $exited) { try { $proc.Kill() } catch {} }
    $outStr = if ($exited) { ($outTask.GetAwaiter().GetResult() + " " + $errTask.GetAwaiter().GetResult()).Trim() } else { "TIMEOUT" }
    try { $proc.Dispose() } catch {}
    return $outStr
}

$tmp = Join-Path $env:TEMP ("vbc33_" + (Get-Date -Format "HHmmss"))
New-Item -ItemType Directory -Path $tmp -Force | Out-Null
$vmxProcs = @(Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe'" -EA SilentlyContinue)
$byName = @{}
foreach ($p in $vmxProcs) {
    if ($p.CommandLine -match '"([^"]+\.vmx)"') {
        $vf = $matches[1]; $byName[[System.IO.Path]::GetFileNameWithoutExtension($vf)] = $vf
    }
}
foreach ($vn in @("VM 1", "VM 9", "VM 18", "VM 27", "VM 28", "VM 36")) {
    if (-not $byName.ContainsKey($vn)) { Log "  [$vn] not in running map"; continue }
    $vmx = $byName[$vn]
    Log "`n  === $vn ==="
    $lp = Join-Path $tmp "$($vn -replace ' ','_')_logpb.txt"
    $null = Run-VmrunSafe "-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$vmx`" `"C:\Ssc\LogPB.txt`" `"$lp`"" 7000
    if (Test-Path $lp) {
        Log "  [LogPB TOP 6]:"
        Get-Content $lp -TotalCount 6 -EA SilentlyContinue | ForEach-Object { Log "    $_" }
    }
    $ap = Join-Path $tmp "$($vn -replace ' ','_')_agent.log"
    $null = Run-VmrunSafe "-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$vmx`" `"C:\VMQueueAgent\agent.log`" `"$ap`"" 7000
    if (Test-Path $ap) {
        Log "  [agent.log TAIL 5]:"
        Get-Content $ap -Tail 5 -EA SilentlyContinue | ForEach-Object { Log "    $_" }
    }
}
try { Remove-Item -LiteralPath $tmp -Recurse -Force -EA SilentlyContinue } catch {}
Log "`n=== DONE @ $(Get-Date -Format 'HH:mm:ss') ==="
