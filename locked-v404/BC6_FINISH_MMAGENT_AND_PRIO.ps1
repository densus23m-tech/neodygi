<#
.SYNOPSIS
    BC6_FINISH_MMAGENT_AND_PRIO.ps1 — 5-second zero-downtime final polish for PC BC 6:
    1) Restore SysMain + enable MMAgent MemoryCompression & PageCombining (Windows requires SysMain for MemoryCompression).
    2) Ensure all 18 running vmware-vmx.exe have PriorityClass = BelowNormal (keeps desktop & Remote Desktop silky smooth).
    3) Emit final verified snapshot: VMX count, Driver 582.78, nvspcap64=False, GPU Load, VRAM Ded+Sha, RAM, DPC, Disk, .vmem=0.
#>
$ErrorActionPreference = "Continue"
function Log([string]$m) { [Console]::WriteLine("[" + (Get-Date -Format "HH:mm:ss") + "] " + $m) }

# 1. Re-enable SysMain so MMAgent MemoryCompression + PageCombining work!
try {
    Set-Service -Name "SysMain" -StartupType Automatic -EA SilentlyContinue
    Start-Service -Name "SysMain" -EA SilentlyContinue
    Start-Sleep -Seconds 1
    Enable-MMAgent -MemoryCompression -PageCombining -EA SilentlyContinue
    $mm = Get-MMAgent -EA SilentlyContinue
    Log "[OK] SysMain=$( (Get-Service SysMain).Status ) | MMAgent: MemComp=$($mm.MemoryCompression) | PageComb=$($mm.PageCombining)"
} catch { Log "[WARN] MMAgent: $($_.Exception.Message)" }

# 2. Ensure ALL running vmware-vmx.exe are BelowNormal
$bn = 0; $tot = 0
foreach ($vp in @(Get-Process -Name "vmware-vmx" -EA SilentlyContinue)) {
    $tot++
    try {
        if ($vp.PriorityClass -ne [System.Diagnostics.ProcessPriorityClass]::BelowNormal) {
            $vp.PriorityClass = [System.Diagnostics.ProcessPriorityClass]::BelowNormal
        }
        $bn++
    } catch {}
}
Log "[OK] vmware-vmx: $bn / $tot set to BelowNormal"

# 3. Clean final telemetry verification
$vc = Get-CimInstance Win32_VideoController -EA SilentlyContinue | Select-Object -First 1
$nvsp = Test-Path -LiteralPath "C:\Windows\System32\nvspcap64.dll"
$nvBloat = @(Get-Process -EA SilentlyContinue | Where-Object { $_.ProcessName -match 'NVIDIA Overlay|nvsphelper|nvfvsdk|nvrla|NVIDIA Share|NVIDIA App|^nvcontainer$' }).Count
$nvSmi = (nvidia-smi --query-gpu=driver_version,pstate,temperature.gpu,power.draw,memory.used,memory.total,utilization.gpu --format=csv,noheader 2>&1) -join ""
$os = Get-CimInstance Win32_OperatingSystem -EA SilentlyContinue
$ramTot = [math]::Round($os.TotalVisibleMemorySize/1024.0, 0)
$ramFree = [math]::Round($os.FreePhysicalMemory/1024.0, 0)
$ramPct = [math]::Round(100.0 * ($ramTot - $ramFree) / $ramTot, 1)
$dpc = [math]::Round(((Get-Counter "\Processor(_Total)\% DPC Time" -EA SilentlyContinue).CounterSamples[0].CookedValue), 2)
$vmemCnt = @(Get-ChildItem -LiteralPath (Join-Path ([Environment]::GetFolderPath("MyDocuments")) "Virtual Machines") -Recurse -Depth 2 -Filter "*.vmem" -EA SilentlyContinue).Count

$gp = Get-Counter "\GPU Process Memory(*)\Dedicated Usage","\GPU Process Memory(*)\Shared Usage" -EA SilentlyContinue
$sumD = 0.0; $sumS = 0.0; $vn = 0
if ($gp) {
    $byP = @{}
    foreach ($c in $gp.CounterSamples) {
        if ($c.Path -match 'pid_(\d+)_') {
            $id = [int]$Matches[1]
            if (-not $byP.ContainsKey($id)) { $byP[$id] = @{ D=0.0; S=0.0 } }
            if ($c.Path -like '*\Dedicated Usage') { $byP[$id].D += $c.CookedValue }
            if ($c.Path -like '*\Shared Usage') { $byP[$id].S += $c.CookedValue }
        }
    }
    foreach ($kv in $byP.GetEnumerator()) {
        $pn = try { (Get-Process -Id $kv.Key -EA Stop).ProcessName } catch { "?" }
        if ($pn -eq "vmware-vmx") { $vn++; $sumD += $kv.Value.D; $sumS += $kv.Value.S }
    }
}

Log "[FINAL] Driver=$($vc.DriverVersion) | nvspcap64=$nvsp | NvBloat=$nvBloat | .vmem=$vmemCnt"
Log "[FINAL] nvidia-smi: $nvSmi"
Log ("[FINAL] VMX GPU ($vn procs): SumDed={0:N0}MB (avg={1:N0}MB/VM) | SumSha={2:N0}MB (avg={3:N0}MB/VM)" -f ($sumD/1MB), $(if($vn){($sumD/1MB)/$vn}else{0}), ($sumS/1MB), $(if($vn){($sumS/1MB)/$vn}else{0}))
Log "[FINAL] RAM=${ramPct}% (Free=${ramFree}MB/${ramTot}MB) | DPC=${dpc}%"
exit 0
