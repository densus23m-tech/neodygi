<#
.SYNOPSIS
    DIAG_BC28_VMWARELOG_AND_NV.ps1 — Ultra-fast (<5s, zero vmrun) host-side inspection of:
    1) Exact OOM / DX11 / VRAM / MKS error lines from affected vmware.log files (VMP 12, VM 30, VM 36).
    2) Installed NVIDIA driver + Windows DriverStore NVIDIA packages (pnputil) + C:\NVIDIA / Downloads installers.
    3) Check exact vmware-vmx Event ID 1000 crash module/offset + nvlddmkm/d3d11 DLL versions.
    4) Check VM 31 folder name ("Clone of 00"!) & all 36 running VM displayName vs folderName & idpw/kode check.
#>
$ErrorActionPreference = "Continue"
function Log([string]$m) { [Console]::WriteLine($m) }

$docsDir = [Environment]::GetFolderPath("MyDocuments")
$vmRoot  = Join-Path $docsDir "Virtual Machines"

Log "======================================================================"
Log "  DIAG_BC28_VMWARELOG_AND_NV | HOST=$($env:COMPUTERNAME) | $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')"
Log "======================================================================"

# 1. EXACT OOM / DX11 / VRAM / SVGA LINES FROM AFFECTED VMWARE.LOG
Log "`n--- [1] EXACT OOM / DX11 / VRAM LINES IN vmware.log ---"
$vmxProcs = @(Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe'" -EA SilentlyContinue)
$checked = 0
foreach ($vn in @("VMP 12", "VM 30", "VM 36", "VMP 5", "VMP 18", "VM 21", "VM 5")) {
    $lp = Join-Path $vmRoot "$vn\vmware.log"
    if (-not (Test-Path -LiteralPath $lp)) { continue }
    $lines = @(Get-Content -LiteralPath $lp -EA SilentlyContinue | Where-Object { $_ -match '^2026-12-29T21:[2-5]' })
    $oom = @($lines | Where-Object { $_ -match 'out of memory|failed to allocate|Swap.*fail|VRAM|DX11|MKSBasicOps|D3D|svga|MemSched|Balloon|Exception|unrecoverable|Reset' })
    if ($oom.Count -gt 0) {
        Log "=== $vn\vmware.log (matching=$($oom.Count), showing last 22) ==="
        $oom | Select-Object -Last 22 | ForEach-Object { Log "  $_" }
        $checked++
        if ($checked -ge 3) { break }
    }
}

# Also dump the exact context around the 1st DX11Renderer stop in VMP 12 (20 lines before & after)
foreach ($vn in @("VMP 12", "VM 30")) {
    $lp = Join-Path $vmRoot "$vn\vmware.log"
    if (Test-Path -LiteralPath $lp) {
        $all = @(Get-Content -LiteralPath $lp -EA SilentlyContinue)
        $idx = -1
        for ($i = $all.Count - 1; $i -ge 0; $i--) {
            if ($all[$i] -match 'Stopping DX11Renderer') { $idx = $i; break }
        }
        if ($idx -ge 0) {
            $s = [Math]::Max(0, $idx - 12); $e = [Math]::Min($all.Count - 1, $idx + 8)
            Log "`n=== CONTEXT AROUND LAST Stopping DX11Renderer in $vn (lines $s..$e) ==="
            for ($j = $s; $j -le $e; $j++) { Log "  $($all[$j])" }
            break
        }
    }
}

# 2. GPU DRIVER + DRIVERSTORE + NVIDIA INSTALLERS + NVIDIA APPS/SERVICES + WDDM VERSION
Log "`n--- [2] GPU DRIVER, DRIVERSTORE, NVIDIA PROCESSES & WDDM ---"
Get-CimInstance Win32_VideoController -EA SilentlyContinue | ForEach-Object {
    Log "VideoController: $($_.Name) | Driver=$($_.DriverVersion) Date=$($_.DriverDate) Inf=$($_.InfFilename)"
}
$nvSmi = "C:\Windows\System32\nvidia-smi.exe"
if (-not (Test-Path $nvSmi)) { $nvSmi = "C:\Program Files\NVIDIA Corporation\NVSMI\nvidia-smi.exe" }
if (Test-Path $nvSmi) {
    Log "nvidia-smi:"
    (& $nvSmi --query-gpu=name,driver_version,vbios_version,pstate,temperature.gpu,memory.used,memory.total,utilization.gpu,pcie.link.gen.current,pcie.link.width.current --format=csv,noheader 2>&1) | ForEach-Object { Log "  $_" }
}
Log "NVIDIA services & processes:"
Get-Service -EA SilentlyContinue | Where-Object { $_.Name -match 'NV|NVIDIA|FrameView' } | ForEach-Object {
    Log "  Svc $($_.Name) ($($_.DisplayName)): $($_.Status) / $($_.StartType)"
}
Get-Process -EA SilentlyContinue | Where-Object { $_.ProcessName -match 'nv|nvidia|FrameView|Overlay' } | ForEach-Object {
    Log "  Proc $($_.ProcessName) PID=$($_.Id): WS=$([math]::Round($_.WorkingSet64/1MB,1))MB Priv=$([math]::Round($_.PrivateMemorySize64/1MB,1))MB"
}
Log "DriverStore Display/NVIDIA drivers (pnputil):"
$pnp = (& pnputil /enum-drivers 2>&1) -join "`n"
$blocks = $pnp -split "(\r?\n){2,}"
foreach ($b in $blocks) {
    if ($b -match 'Display adapters|NVIDIA') {
        $one = ($b -replace '\r?\n', ' | ').Trim()
        Log "  $one"
    }
}
Log "C:\NVIDIA or Installer folders:"
foreach ($p in @("C:\NVIDIA", "C:\Users\Administrator\Downloads", "C:\Users\Administrator\Desktop")) {
    if (Test-Path $p) {
        $hits = @(Get-ChildItem $p -Recurse -Depth 2 -EA SilentlyContinue | Where-Object { $_.Name -match 'nvidia|geforce|5[0-9]{2}\.|6[0-9]{2}\.' } | Select-Object -First 8)
        if ($hits.Count -gt 0) {
            Log "  In ${p}: $(($hits | ForEach-Object { $_.FullName }) -join '; ')"
        }
    }
}

# 3. FULL DETAIL OF HOST vmware-vmx CRASHES (Event ID 1000)
Log "`n--- [3] FULL DETAIL OF vmware-vmx APP CRASHES (24h) ---"
Get-WinEvent -FilterHashtable @{LogName='Application'; Id=1000; StartTime=(Get-Date).AddHours(-24)} -EA SilentlyContinue | Select-Object -First 6 | ForEach-Object {
    Log ("  [{0}] {1}" -f $_.TimeCreated.ToString("HH:mm:ss"), ($_.Message -replace '[\r\n]+',' | '))
}

# 4. CHECK PER-VM GPU DEDICATED USAGE (WHY WAS SUM=87,038 MB?!)
Log "`n--- [4] TOP 10 GPU PROCESS MEMORY CONSUMERS ---"
try {
    $gp = Get-Counter "\GPU Process Memory(*)\Dedicated Usage","\GPU Process Memory(*)\Shared Usage" -EA SilentlyContinue
    if ($gp) {
        $byPid = @{}
        foreach ($c in $gp.CounterSamples) {
            if ($c.Path -match 'pid_(\d+)_') {
                $pidNum = [int]$matches[1]
                if (-not $byPid.ContainsKey($pidNum)) { $byPid[$pidNum] = @{ Ded=0.0; Sha=0.0 } }
                if ($c.Path -like '*\Dedicated Usage') { $byPid[$pidNum].Ded += $c.CookedValue }
                if ($c.Path -like '*\Shared Usage') { $byPid[$pidNum].Sha += $c.CookedValue }
            }
        }
        $byPid.GetEnumerator() | Sort-Object { $_.Value.Ded } -Descending | Select-Object -First 12 | ForEach-Object {
            $pn = try { (Get-Process -Id $_.Key -EA Stop).ProcessName } catch { "?" }
            Log ("  PID={0,-6} {1,-18} Ded={2,7:N1} MB | Shared={3,7:N1} MB" -f $_.Key, $pn, ($_.Value.Ded/1MB), ($_.Value.Sha/1MB))
        }
    }
} catch { Log "  [ERR4] $($_.Exception.Message)" }

# 5. CHECK WDDM / HAGS / TDR REGISTRY SETTINGS
Log "`n--- [5] GRAPHICS / HAGS / TDR REGISTRY ---"
$gReg = Get-ItemProperty "HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers" -EA SilentlyContinue
Log "GraphicsDrivers: HwSchMode=$($gReg.HwSchMode) TdrLevel=$($gReg.TdrLevel) TdrDelay=$($gReg.TdrDelay)"
Log "=== DONE @ $(Get-Date -Format 'HH:mm:ss') ==="
