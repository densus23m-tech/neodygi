<#
.SYNOPSIS
    DIAG_BC28_OVERLAY_AND_OOM.ps1 — 5-second read-only host check:
    1) Exact lines matching OOM/VRAM/slow-SCSI in vmware.log across running VMs.
    2) Check if NVIDIA Overlay/ShadowPlay DLLs are injected into vmware-vmx.exe + ShadowPlay/NVIDIA App settings & temp video dirs.
    3) Compare SSD model, RAM speed/DIMMs, RAM breakdown, and DC rate between PC BC 28 and PC TERNAK 1.
#>
$ErrorActionPreference = "Continue"
function Log([string]$m) { [Console]::WriteLine($m) }

$docsDir = [Environment]::GetFolderPath("MyDocuments")
$vmRoot  = Join-Path $docsDir "Virtual Machines"

Log "======================================================================"
Log "  DIAG_BC28_OVERLAY_AND_OOM | HOST=$($env:COMPUTERNAME) | $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')"
Log "======================================================================"

# 1. EXACT OOM / VRAM / SLOW SCSI LINES IN VMWARE.LOG
Log "`n--- [1] EXACT OOM / VRAM / SLOW-SCSI LINES (SINCE 21:20) ---"
$vmxProcs = @(Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe'" -EA SilentlyContinue)
$slowScsiTotal = 0; $slowScsiVms = 0; $oomLines = New-Object System.Collections.Generic.List[string]
$maxScsiSec = 0.0
foreach ($p in $vmxProcs) {
    if ($p.CommandLine -match '"([^"]+\.vmx)"') {
        $vf = $matches[1]; $vn = [System.IO.Path]::GetFileNameWithoutExtension($vf)
        $lp = Join-Path (Split-Path -Parent $vf) "vmware.log"
        if (Test-Path -LiteralPath $lp) {
            $lines = @(Get-Content -LiteralPath $lp -EA SilentlyContinue | Where-Object { $_ -match '^2026-12-29T21:[2-5]' })
            $oo = @($lines | Where-Object { $_ -match 'out of memory|failed to allocate|Swap.*fail|VRAM' })
            foreach ($x in ($oo | Select-Object -First 2)) {
                if ($oomLines.Count -lt 15) { $oomLines.Add("  [$vn] $x") }
            }
            $sl = @($lines | Where-Object { $_ -match 'scsi0:0: Command .* took ([0-9.]+) seconds' })
            if ($sl.Count -gt 0) {
                $slowScsiVms++
                $slowScsiTotal += $sl.Count
                foreach ($sLine in $sl) {
                    if ($sLine -match 'took ([0-9.]+) seconds') {
                        $sec = [double]$matches[1]
                        if ($sec -gt $maxScsiSec) { $maxScsiSec = $sec }
                    }
                }
            }
        }
    }
}
Log "Slow SCSI I/O (>1s) since 21:20: VMs=$slowScsiVms/$($vmxProcs.Count) | TotalSlowCmds=$slowScsiTotal | MaxLatency=${maxScsiSec}s"
Log "Exact OOM/VRAM lines (first 15):"
$oomLines | ForEach-Object { Log $_ }

# 2. CHECK NVIDIA OVERLAY / SHADOWPLAY INJECTION INTO VMWARE-VMX & OVERLAY SETTINGS
Log "`n--- [2] NVIDIA OVERLAY / SHADOWPLAY DLL INJECTION & SETTINGS ---"
$sampleVmx = Get-Process -Name "vmware-vmx" -EA SilentlyContinue | Select-Object -First 3
foreach ($sp in $sampleVmx) {
    try {
        $nvMods = @($sp.Modules | Where-Object { $_.ModuleName -match 'nv|overlay|shadow|frameview|camera|d3d' } | ForEach-Object { $_.ModuleName })
        Log "  vmware-vmx PID=$($sp.Id) GPU/NV modules ($($nvMods.Count)): $($nvMods -join ', ')"
    } catch { Log "  vmware-vmx PID=$($sp.Id) modules err: $($_.Exception.Message)" }
}
# Check ShadowPlay / NVIDIA App registry & temp folders
foreach ($rk in @(
    "HKCU:\Software\NVIDIA Corporation\Global\ShadowPlay\NVSPCAPS",
    "HKCU:\Software\NVIDIA Corporation\Global\ShadowPlay",
    "HKLM:\SOFTWARE\NVIDIA Corporation\Global\ShadowPlay"
)) {
    if (Test-Path $rk) {
        $props = Get-ItemProperty -LiteralPath $rk -EA SilentlyContinue
        $names = ($props.PSObject.Properties | Where-Object { $_.Name -notlike 'PS*' } | ForEach-Object {
            $v = $_.Value
            if ($v -is [byte[]]) { "$($_.Name)=bytes($($v.Length)):$(($v | Select-Object -First 4) -join ',')" }
            else { "$($_.Name)=$v" }
        })
        Log "  REG $rk : $($names -join ' | ')"
    }
}
# Check NVIDIA App / Overlay installation & uninstall string
foreach ($uk in @("HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*", "HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*")) {
    Get-ItemProperty $uk -EA SilentlyContinue | Where-Object { $_.DisplayName -match 'NVIDIA' } | ForEach-Object {
        Log "  Installed: $($_.DisplayName) | Ver=$($_.DisplayVersion) | Date=$($_.InstallDate)"
    }
}
# Check ShadowPlay temp video files in %LOCALAPPDATA%\Temp or Videos
foreach ($td in @("$env:LOCALAPPDATA\Temp", "$env:USERPROFILE\Videos")) {
    if (Test-Path $td) {
        $big = @(Get-ChildItem $td -Recurse -File -EA SilentlyContinue | Where-Object { $_.Length -gt 20MB -and $_.LastWriteTime -gt (Get-Date).AddHours(-24) } | Select-Object -First 8)
        if ($big.Count -gt 0) {
            Log "  Big recent files (>20MB) in ${td}: $(($big | ForEach-Object { "$($_.Name)($([math]::Round($_.Length/1MB,1))MB,$($_.LastWriteTime.ToString('HH:mm')))" }) -join ', ')"
        }
    }
}

# 3. HARDWARE & MEMORY COMPARISON (SSD, RAM DIMMS/SPEED, TOTAL VMX WS, PAGES/SEC, DISK MB/S)
Log "`n--- [3] SSD, RAM DIMMs/SPEED, MEMORY & DISK SNAPSHOT ---"
Get-PhysicalDisk -EA SilentlyContinue | ForEach-Object {
    $rel = $_ | Get-StorageReliabilityCounter -EA SilentlyContinue
    Log "SSD: $($_.FriendlyName) | FW=$($_.FirmwareVersion) | Bus=$($_.BusType) | Health=$($_.HealthStatus) | Temp=$($rel.Temperature)C | Wear=$($rel.Wear)%"
}
Get-CimInstance Win32_PhysicalMemory -EA SilentlyContinue | ForEach-Object {
    Log "RAM DIMM: $($_.DeviceLocator) | $([math]::Round($_.Capacity/1GB,0))GB | Speed=$($_.Speed)MHz | ConfSpeed=$($_.ConfiguredClockSpeed)MHz | Mfr=$($_.Manufacturer) | Part=$($_.PartNumber)"
}
Get-CimInstance Win32_BaseBoard -EA SilentlyContinue | ForEach-Object { Log "Mobo: $($_.Manufacturer) $($_.Product)" }
Get-CimInstance Win32_BIOS -EA SilentlyContinue | ForEach-Object { Log "BIOS: $($_.SMBIOSBIOSVersion) ($($_.ReleaseDate))" }
$totWS = ((Get-Process -Name "vmware-vmx" -EA SilentlyContinue | Measure-Object WorkingSet64 -Sum).Sum) / 1GB
Log ("VMX count=$($vmxProcs.Count) | Total vmx WS={0:N2} GB" -f $totWS)
$c = Get-Counter "\Memory\Available MBytes","\Memory\Pages/sec","\Memory\Pages Input/sec","\PhysicalDisk(_Total)\% Disk Time","\PhysicalDisk(_Total)\Disk Read Bytes/sec","\PhysicalDisk(_Total)\Disk Write Bytes/sec","\PhysicalDisk(_Total)\Avg. Disk sec/Read","\PhysicalDisk(_Total)\Avg. Disk sec/Write" -SampleInterval 1 -MaxSamples 1 -EA SilentlyContinue
foreach ($cs in $c.CounterSamples) {
    $p = ($cs.Path -replace '^\\\\[^\\]+\\','')
    $v = $cs.CookedValue
    if ($p -match 'Bytes/sec') { Log ("  {0,-44} = {1,8:N2} MB/s" -f $p, ($v/1MB)) }
    else { Log ("  {0,-44} = {1,8:N3}" -f $p, $v) }
}
Log "=== DONE @ $(Get-Date -Format 'HH:mm:ss') ==="
