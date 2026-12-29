$ErrorActionPreference = 'Continue'
Write-Host "======================================================================"
Write-Host "  FIX_BC1_VMXF_AND_START27 — Repair .vmxf XML + Boot Missing VMs"
Write-Host "======================================================================"

$vmRoot = "C:\Users\Administrator\Documents\Virtual Machines"
$vmrun = "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe"
if (-not (Test-Path -LiteralPath $vmrun)) { $vmrun = "C:\Program Files\VMware\VMware Workstation\vmrun.exe" }

# 1. Heal ALL corrupted .vmxf files (strip any trailing garbage after </Foundry>)
$fixedVmxf = 0
$checkedVmxf = 0
foreach ($f in @(Get-ChildItem -LiteralPath $vmRoot -Recurse -File -Force -EA SilentlyContinue | Where-Object { $_.Extension -ieq '.vmxf' })) {
    $checkedVmxf++
    try {
        $raw = [System.IO.File]::ReadAllText($f.FullName, [System.Text.Encoding]::UTF8)
        $idx = $raw.IndexOf("</Foundry>", [System.StringComparison]::OrdinalIgnoreCase)
        if ($idx -gt 0) {
            $clean = $raw.Substring(0, $idx + "</Foundry>".Length) + "`r`n"
            if ($raw.Trim() -ne $clean.Trim()) {
                [System.IO.File]::WriteAllText($f.FullName, $clean, (New-Object System.Text.UTF8Encoding($false)))
                $fixedVmxf++
                Write-Host "  [HEALED .vmxf] $($f.FullName)"
            }
        }
    } catch {
        Write-Host "  [WARN .vmxf] $($f.FullName): $($_.Exception.Message)"
    }
}
Write-Host "[1/3] .vmxf diperiksa=$checkedVmxf | diperbaiki=$fixedVmxf"

# 2. Read all 27 target VMX paths from inventory.vmls
$invPath = "C:\Users\Administrator\AppData\Roaming\VMware\inventory.vmls"
$targets = New-Object 'System.Collections.Generic.List[string]'
$seen = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
if (Test-Path -LiteralPath $invPath) {
    foreach ($ln in @(Get-Content -LiteralPath $invPath -EA SilentlyContinue)) {
        if ($ln -match '^\s*vmlist\d+\.config\s*=\s*"([^"]+)"') {
            $p = ($Matches[1].Trim() -replace '\\\\', '\')
            if ($p -and (Test-Path -LiteralPath $p) -and ([System.IO.Path]::GetExtension($p) -ieq '.vmx') -and $seen.Add($p)) {
                $targets.Add($p)
            }
        }
    }
}
Write-Host "[2/3] Total VM di inventory.vmls: $($targets.Count)"

$testAlive = {
    param([string]$VmxPath)
    foreach ($pr in @(Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe' OR Name='vmware-vmx-debug.exe'" -EA SilentlyContinue)) {
        if ([string]$pr.CommandLine -and ([string]$pr.CommandLine).IndexOf($VmxPath, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) { return $true }
    }
    return $false
}

$needStart = New-Object 'System.Collections.Generic.List[string]'
$alreadyOn = 0
foreach ($vx in $targets) {
    if (& $testAlive $vx) { $alreadyOn++ } else { $needStart.Add($vx) }
}
Write-Host "      Sudah menyala: $alreadyOn/$($targets.Count) | Perlu dinyalakan: $($needStart.Count)"

# 3. Start all stopped VMs in gentle Anti-SSD waves of 5 (20s gap between waves)
$waveSize = 5
$startedNow = 0
$failedNow = 0
$arrNeed = @($needStart.ToArray())
for ($i = 0; $i -lt $arrNeed.Count; $i += $waveSize) {
    $end = [Math]::Min($i + $waveSize - 1, $arrNeed.Count - 1)
    $wave = @($arrNeed[$i..$end])
    Write-Host "      [WAVE] Menyalakan slot $($i+1)-$($end+1)/$($arrNeed.Count)..."
    foreach ($vx in $wave) {
        $nm = [System.IO.Path]::GetFileNameWithoutExtension($vx)
        # Clean stale lock in this stopped VM folder
        $vd = Split-Path -Parent $vx
        foreach ($lf in @(Get-ChildItem -LiteralPath $vd -Force -EA SilentlyContinue | Where-Object { $_.Name -match '(?i)\.(lck|vmss|vmx~)$' })) {
            Remove-Item -LiteralPath $lf.FullName -Recurse -Force -EA SilentlyContinue
        }
        $out = (& $vmrun -T ws start $vx nogui 2>&1 | Out-String).Trim()
        if ($LASTEXITCODE -eq 0 -or (& $testAlive $vx)) {
            $startedNow++
            Write-Host "        [OK] $nm menyala!"
        } else {
            Start-Sleep -Seconds 3
            $out2 = (& $vmrun -T ws start $vx nogui 2>&1 | Out-String).Trim()
            if ($LASTEXITCODE -eq 0 -or (& $testAlive $vx)) {
                $startedNow++
                Write-Host "        [OK RETRY] $nm menyala!"
            } else {
                $failedNow++
                Write-Host "        [FAIL] $nm -> $out2"
            }
        }
        Start-Sleep -Milliseconds 2500
    }
    if ($end -lt $arrNeed.Count - 1) {
        Write-Host "      [JEDA 20s Anti-SSD]..."
        Start-Sleep -Seconds 20
    }
}

Start-Sleep -Seconds 10
$finalAlive = 0
foreach ($vx in $targets) { if (& $testAlive $vx) { $finalAlive++ } }
Write-Host "======================================================================"
Write-Host "  [SELESAI] Total menyala sekarang: $finalAlive / $($targets.Count) VM (baru nyala=$startedNow, gagal=$failedNow)"
Write-Host "======================================================================"
exit 0
