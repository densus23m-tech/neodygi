<#
.SYNOPSIS
    BENCH_AGENT_FOOTPRINT.ps1 — Pengukuran Read-Only Beban Riil Bot vs VMware di PC yang Sedang Jalan GB (0 VM Restart!)
#>
$ErrorActionPreference = "Continue"

$pcName = $env:COMPUTERNAME
$cfgPath = Join-Path ([Environment]::GetFolderPath("MyDocuments")) "VMwareBot\Host\config.ini"
if (Test-Path -LiteralPath $cfgPath) {
    foreach ($ln in [System.IO.File]::ReadAllLines($cfgPath)) {
        if ($ln -match '^(PcName|PCName)\s*=\s*(.+)$') { $pcName = $Matches[2].Trim(); break }
    }
}

$cpuCount = [Environment]::ProcessorCount
$os = Get-CimInstance Win32_OperatingSystem -EA SilentlyContinue
$ramTotalMb = if ($os) { [Math]::Round($os.TotalVisibleMemorySize / 1024.0, 0) } else { 0 }
$ramFreeMb  = if ($os) { [Math]::Round($os.FreePhysicalMemory / 1024.0, 0) } else { 0 }
$ramUsedMb  = $ramTotalMb - $ramFreeMb
$pf = Get-CimInstance Win32_PageFileUsage -EA SilentlyContinue | Select-Object -First 1
$pfCurMb = if ($pf) { [int]$pf.CurrentUsage } else { 0 }
$pfAllocMb = if ($pf) { [int]$pf.AllocatedBaseSize } else { 0 }

# Sample exact CPU time over 6 seconds across all key process groups
$targets = @("HostSheetBridge","VMwareWatchdog","WmiPrvSE","vmware-vmx","vmware","MsMpEng","SearchIndexer","RuntimeBroker","chrome","remoting_host")

function Take-CpuSnap {
    $snap = @{}
    foreach ($p in @(Get-Process -EA SilentlyContinue)) {
        $nm = $p.ProcessName
        if (-not $snap.ContainsKey($nm)) {
            $snap[$nm] = @{ Count = 0; CpuMs = 0.0; WsMb = 0.0; PrivMb = 0.0 }
        }
        $snap[$nm].Count++
        try { $snap[$nm].CpuMs += $p.TotalProcessorTime.TotalMilliseconds } catch {}
        try { $snap[$nm].WsMb += ($p.WorkingSet64 / 1MB) } catch {}
        try { $snap[$nm].PrivMb += ($p.PrivateMemorySize64 / 1MB) } catch {}
    }
    return $snap
}

$t0 = [System.Diagnostics.Stopwatch]::StartNew()
$s0 = Take-CpuSnap
Start-Sleep -Seconds 6
$s1 = Take-CpuSnap
$elapsedMs = $t0.ElapsedMilliseconds
$totalCapacityMs = $elapsedMs * $cpuCount

Write-Output "=================================================================="
Write-Output ("  BENCH RIIL HOST: {0} | LogicalCPU={1} | Sample={2:N1}s" -f $pcName, $cpuCount, ($elapsedMs/1000.0))
Write-Output ("  RAM: {0:N0}/{1:N0} MB ({2:N1}%) | Pagefile: {3}/{4} MB" -f $ramUsedMb, $ramTotalMb, $(if($ramTotalMb -gt 0){$ramUsedMb*100.0/$ramTotalMb}else{0}), $pfCurMb, $pfAllocMb)
Write-Output "=================================================================="
Write-Output ("{0,-18} {1,4} {2,9} {3,10} {4,10}" -f "PROSES", "CNT", "CPU_%", "RAM_WS_MB", "PRIV_MB")
Write-Output ("-" * 58)

foreach ($nm in $targets) {
    $a = $s0[$nm]; $b = $s1[$nm]
    if (-not $b) { continue }
    $dCpu = if ($a) { [Math]::Max(0.0, $b.CpuMs - $a.CpuMs) } else { 0.0 }
    $pct = if ($totalCapacityMs -gt 0) { ($dCpu * 100.0) / $totalCapacityMs } else { 0.0 }
    Write-Output ("{0,-18} {1,4} {2,8:N2}% {3,9:N1} {4,9:N1}" -f $nm, $b.Count, $pct, $b.WsMb, $b.PrivMb)
}

# Top 5 other CPU consumers (outside targets)
$others = @()
foreach ($k in $s1.Keys) {
    if ($targets -contains $k -or $k -eq "Idle" -or $k -eq "System") { continue }
    $a = $s0[$k]; $b = $s1[$k]
    $dCpu = if ($a) { [Math]::Max(0.0, $b.CpuMs - $a.CpuMs) } else { 0.0 }
    $pct = if ($totalCapacityMs -gt 0) { ($dCpu * 100.0) / $totalCapacityMs } else { 0.0 }
    if ($pct -ge 0.2 -or $b.WsMb -ge 150) {
        $others += [PSCustomObject]@{ Name = $k; Cnt = $b.Count; Pct = $pct; Ws = $b.WsMb; Priv = $b.PrivMb }
    }
}
$topO = @($others | Sort-Object Pct -Descending | Select-Object -First 5)
if ($topO.Count -gt 0) {
    Write-Output "--- LAINNYA (Top CPU/RAM) ---"
    foreach ($o in $topO) {
        Write-Output ("{0,-18} {1,4} {2,8:N2}% {3,9:N1} {4,9:N1}" -f $o.Name, $o.Cnt, $o.Pct, $o.Ws, $o.Priv)
    }
}

# Sample 2 live VMs inside guest via native VBS + vmrun (0 VM restart!)
$vmrun = ""
foreach ($p in @("C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe","C:\Program Files\VMware\VMware Workstation\vmrun.exe")) {
    if (Test-Path -LiteralPath $p) { $vmrun = $p; break }
}
if ($vmrun) {
    $vmxList = @()
    foreach ($p in @(Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe'" -EA SilentlyContinue | Select-Object -First 2)) {
        $m = [regex]::Match([string]$p.CommandLine, '"([^"]+\.vmx)"', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
        if ($m.Success -and (Test-Path -LiteralPath $m.Groups[1].Value)) { $vmxList += $m.Groups[1].Value }
    }
    if ($vmxList.Count -gt 0) {
        $tmpDir = Join-Path $env:TEMP ("pb_bench_" + (Get-Date -Format "HHmmss"))
        New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null
        $vbsHost = Join-Path $tmpDir "vm_bench.vbs"
        $vbsBody = @'
On Error Resume Next
Dim wmi, fso, ts, p, os, memTot, memFree
Set fso = CreateObject("Scripting.FileSystemObject")
Set wmi = GetObject("winmgmts:\\.\root\cimv2")
Set ts = fso.CreateTextFile("C:\Windows\Temp\_vm_bench.txt", True)
For Each os In wmi.ExecQuery("SELECT TotalVisibleMemorySize,FreePhysicalMemory FROM Win32_OperatingSystem")
  memTot = Round(CDbl(os.TotalVisibleMemorySize)/1024, 0)
  memFree = Round(CDbl(os.FreePhysicalMemory)/1024, 0)
  ts.WriteLine "VM_RAM=" & (memTot - memFree) & "/" & memTot & "MB"
Next
For Each p In wmi.ExecQuery("SELECT Name,WorkingSetSize,KernelModeTime,UserModeTime,Priority FROM Win32_Process WHERE Name='VMQueueAgent.exe' OR Name='PointBlank.exe' OR Name='MacroRecorder.exe' OR Name='MacroRecorder64.exe' OR Name='vmtoolsd.exe' OR Name='ZLauncher.exe'")
  ts.WriteLine "PROC=" & p.Name & "|WS=" & Round(CDbl(p.WorkingSetSize)/1048576, 1) & "MB|PRIO=" & p.Priority & "|CPU_S=" & Round((CDbl(p.KernelModeTime)+CDbl(p.UserModeTime))/10000000, 1)
Next
ts.Close
'@
        [System.IO.File]::WriteAllText($vbsHost, $vbsBody, [System.Text.Encoding]::Default)
        function Run-VmrunRaw([string]$exe, [string]$argStr) {
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = $exe
            $psi.Arguments = $argStr
            $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
            $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
            $pr = [System.Diagnostics.Process]::Start($psi)
            $null = $pr.WaitForExit(14000)
            if (-not $pr.HasExited) { try { $pr.Kill() } catch {} }
            try { $pr.Dispose() } catch {}
        }
        Write-Output "--- SAMPLE DALAM VM (LIVE GB, 0 RESTART) ---"
        foreach ($vx in $vmxList) {
            $bn = [System.IO.Path]::GetFileNameWithoutExtension($vx)
            $dstOut = Join-Path $tmpDir ("out_" + ($bn -replace '[^a-zA-Z0-9]','_') + ".txt")
            Run-VmrunRaw $vmrun ("-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$vx`" `"$vbsHost`" `"C:\Windows\Temp\_vm_bench.vbs`"")
            Run-VmrunRaw $vmrun ("-T ws -gu Administrator -gp `"`" runProgramInGuest `"$vx`" `"C:\Windows\System32\cscript.exe`" //nologo `"C:\Windows\Temp\_vm_bench.vbs`"")
            Run-VmrunRaw $vmrun ("-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$vx`" `"C:\Windows\Temp\_vm_bench.txt`" `"$dstOut`"")
            if (Test-Path -LiteralPath $dstOut) {
                Write-Output "  [VM: $bn]"
                foreach ($ln in [System.IO.File]::ReadAllLines($dstOut)) {
                    Write-Output "    $ln"
                }
            }
        }
        Remove-Item -LiteralPath $tmpDir -Recurse -Force -EA SilentlyContinue
    }
}
Write-Output "=== BENCH SELESAI ==="
exit 0
