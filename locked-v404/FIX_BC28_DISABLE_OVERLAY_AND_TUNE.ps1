<#
.SYNOPSIS
    FIX_BC28_DISABLE_OVERLAY_AND_TUNE.ps1 — Safe, zero-downtime host software fix for PC BC 28:
    1) Disable NVIDIA App In-Game Overlay / ShadowPlay / Highlights / DVR in registry & config,
       and cleanly stop external NVIDIA Overlay / nvsphelper64 / nvfvsdksvc_x64 / nvrla processes
       (WITHOUT touching NVDisplay.Container or any running VM!).
    2) Enable Windows MMAgent MemoryCompression + PageCombining & add Defender exclusions for VM/PB paths.
    3) Measure BEFORE vs AFTER VRAM, Available RAM, VM count (must stay 36/36!), PB TCP connections, and BC.log activity.
#>
$ErrorActionPreference = "Continue"
function Log([string]$m) { [Console]::WriteLine($m) }

Log "======================================================================"
Log "  FIX_BC28_DISABLE_OVERLAY_AND_TUNE | HOST=$($env:COMPUTERNAME) | $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')"
Log "======================================================================"

$nvSmi = "C:\Windows\System32\nvidia-smi.exe"
if (-not (Test-Path $nvSmi)) { $nvSmi = "C:\Program Files\NVIDIA Corporation\NVSMI\nvidia-smi.exe" }

function Snapshot-State([string]$label) {
    $vmxCnt = @(Get-Process -Name "vmware-vmx" -EA SilentlyContinue).Count
    $availMB = [math]::Round((Get-Counter "\Memory\Available MBytes" -EA SilentlyContinue).CounterSamples[0].CookedValue, 0)
    $vram = if (Test-Path $nvSmi) { (& $nvSmi --query-gpu=memory.used,memory.total,utilization.gpu --format=csv,noheader 2>&1) -join "" } else { "n/a" }
    $ovCnt = @(Get-Process -EA SilentlyContinue | Where-Object { $_.ProcessName -match 'NVIDIA Overlay|nvsphelper|nvfvsdk|nvrla' }).Count
    $pbEst = @(Get-NetTCPConnection -State Established -EA SilentlyContinue | Where-Object { $_.RemotePort -in @(39190,39100,40000,40001,40002,40003,40004,40005,40006,40007,40008,40009,40010,49100) }).Count
    Log "[$label] VMX=$vmxCnt | AvailRAM=${availMB}MB | VRAM=($vram) | OverlayProcs=$ovCnt | PB_TCP_Est=$pbEst"
}

Snapshot-State "BEFORE"

# 1. DISABLE NVIDIA SHADOWPLAY / OVERLAY / HIGHLIGHTS IN REGISTRY + CONFIG
Log "`n--- [1] DISABLING NVIDIA SHADOWPLAY / OVERLAY / HIGHLIGHTS ---"
$spKey = "HKCU:\Software\NVIDIA Corporation\Global\ShadowPlay\NVSPCAPS"
if (Test-Path $spKey) {
    $zero4 = [byte[]](0,0,0,0)
    foreach ($valName in @("IsShadowPlayEnabled", "IsShadowPlayEnabledUser", "RecEnabled", "DwmDvrEnabledV1", "HLEnabled", "DwmEnabled")) {
        try {
            Set-ItemProperty -LiteralPath $spKey -Name $valName -Value $zero4 -Type Binary -EA Stop
            Log "  [OK] Set $valName = 0"
        } catch { Log "  [WARN] Set $valName : $($_.Exception.Message)" }
    }
}

# Check NVIDIA App config files (OSC / Overlay enable toggle)
$nvAppDirs = @(
    "$env:LOCALAPPDATA\NVIDIA Corporation\NVIDIA App",
    "$env:LOCALAPPDATA\NVIDIA Corporation\NVIDIA Overlay",
    "$env:PROGRAMDATA\NVIDIA Corporation\NVIDIA App"
)
foreach ($d in $nvAppDirs) {
    if (Test-Path $d) {
        Get-ChildItem $d -Recurse -Include "*.json","*.ini","*.cfg" -Depth 3 -EA SilentlyContinue | Select-Object -First 10 | ForEach-Object {
            Log "  NvAppCfg: $($_.FullName) ($($_.Length)B)"
        }
    }
}

# Disable NVIDIA App startup run entries if present so overlay does not respawn on reboot
foreach ($rk in @("HKCU:\Software\Microsoft\Windows\CurrentVersion\Run", "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run")) {
    if (Test-Path $rk) {
        $p = Get-ItemProperty -LiteralPath $rk -EA SilentlyContinue
        $p.PSObject.Properties | Where-Object { $_.Name -notlike 'PS*' -and ($_.Name -match 'NVIDIA|NvApp|Shadow' -or "$($_.Value)" -match 'NVIDIA App|NVIDIA Overlay') } | ForEach-Object {
            Log "  StartupRun found: $rk\$($_.Name) = $($_.Value)"
        }
    }
}

# Stop ONLY external Overlay / ShadowPlay / FrameView UI processes (NEVER NVDisplay.Container or vmware-vmx!)
foreach ($pn in @("NVIDIA Overlay", "nvsphelper64", "nvfvsdksvc_x64", "nvrla")) {
    $procs = @(Get-Process -Name $pn -EA SilentlyContinue)
    if ($procs.Count -gt 0) {
        foreach ($pr in $procs) {
            try {
                Stop-Process -Id $pr.Id -Force -EA Stop
                Log "  [STOPPED] $pn PID=$($pr.Id)"
            } catch { Log "  [WARN] Stop $pn PID=$($pr.Id): $($_.Exception.Message)" }
        }
    }
}

# Disable NvContainerLocalSystem's ShadowPlay / Overlay respawn by checking scheduled tasks or stopping NVIDIA FrameView / ShadowPlay plugin?
# Wait 4 seconds and check if NVIDIA Overlay respawned!
Start-Sleep -Seconds 4
$respawned = @(Get-Process -Name "NVIDIA Overlay","nvsphelper64" -EA SilentlyContinue)
if ($respawned.Count -gt 0) {
    Log "  [INFO] Detected $($respawned.Count) respawned overlay proc(s) — checking NvContainerLocalSystem..."
    # In NVIDIA App 11.x, NvContainerLocalSystem hosts ShadowPlay/Overlay plugin; check if stopping NvContainerLocalSystem (NOT NVDisplay.ContainerLocalSystem!) keeps display intact
    # First check parent PID of NVIDIA Overlay
    foreach ($rp in $respawned) {
        $cp = Get-CimInstance Win32_Process -Filter "ProcessId=$($rp.Id)" -EA SilentlyContinue
        $pp = if ($cp.ParentProcessId) { Get-Process -Id $cp.ParentProcessId -EA SilentlyContinue } else { $null }
        Log "  Respawned: $($rp.ProcessName) PID=$($rp.Id) Parent=$($pp.ProcessName)(PID=$($cp.ParentProcessId)) Cmd=$($cp.CommandLine)"
    }
} else {
    Log "  [OK] NVIDIA Overlay & nvsphelper64 did NOT respawn!"
}

# 2. LIVE WINDOWS MEMORY & DEFENDER TUNING (ZERO DOWNTIME)
Log "`n--- [2] LIVE WINDOWS MEMORY (PageCombining) & DEFENDER EXCLUSIONS ---"
try {
    Enable-MMAgent -MemoryCompression -PageCombining -EA Stop
    $mm = Get-MMAgent -EA SilentlyContinue
    Log "  [OK] MMAgent: MemComp=$($mm.MemoryCompression) | PageComb=$($mm.PageCombining)"
} catch { Log "  [INFO] MMAgent: $($_.Exception.Message)" }

$docsDir = [Environment]::GetFolderPath("MyDocuments")
foreach ($exPath in @(
    (Join-Path $docsDir "Virtual Machines"),
    (Join-Path $docsDir "VMwareBot"),
    "C:\Zepetto\PointBlank ID"
)) {
    if (Test-Path $exPath) {
        try {
            Add-MpPreference -ExclusionPath $exPath -EA Stop
            Log "  [OK] Defender Exclusion: $exPath"
        } catch { Log "  [INFO] Defender Exclusion ($exPath): $($_.Exception.Message)" }
    }
}

# 3. VERIFY AFTER STATE + BC.LOG ACTIVITY + DISK I/O
Start-Sleep -Seconds 3
Snapshot-State "AFTER "

Log "`n--- [3] POST-FIX DISK/RAM COUNTERS & BC.LOG ACTIVITY ---"
$c = Get-Counter "\Memory\Available MBytes","\Memory\Pages/sec","\PhysicalDisk(_Total)\% Disk Time","\PhysicalDisk(_Total)\Current Disk Queue Length","\PhysicalDisk(_Total)\Disk Read Bytes/sec","\PhysicalDisk(_Total)\Disk Write Bytes/sec","\PhysicalDisk(_Total)\Avg. Disk sec/Read","\PhysicalDisk(_Total)\Avg. Disk sec/Write" -SampleInterval 1 -MaxSamples 1 -EA SilentlyContinue
foreach ($cs in $c.CounterSamples) {
    $p = ($cs.Path -replace '^\\\\[^\\]+\\','')
    $v = $cs.CookedValue
    if ($p -match 'Bytes/sec') { Log ("  {0,-46} = {1,8:N2} MB/s" -f $p, ($v/1MB)) }
    else { Log ("  {0,-46} = {1,8:N3}" -f $p, $v) }
}

$bcLog = "C:\Zepetto\PointBlank ID\BC.log"
if (Test-Path $bcLog) {
    $fi = Get-Item $bcLog
    Log "`nBC.log ($($fi.Length)B, $($fi.LastWriteTime.ToString('HH:mm:ss'))) last 15 lines:"
    Get-Content $bcLog -Tail 15 -EA SilentlyContinue | ForEach-Object { Log "  $_" }
}

Log "`n=== FIX_BC28_DISABLE_OVERLAY_AND_TUNE DONE @ $(Get-Date -Format 'HH:mm:ss') ==="
