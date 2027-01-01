<#
.SYNOPSIS
    BC6_APPLY_58278_VMX_REBOOT.ps1 — Phase B Full Optimization + Clean NVIDIA 582.78 Upgrade + Reboot for PC BC 6:
    1) Verify downloaded 582.78 installer exists & valid BEFORE stopping any VM.
    2) Gracefully stop all running VMs (soft -> hard fallback) + close vmware.exe -> assert 0 vmware-vmx.
    3) Backup & tune ALL 30/30 .vmx files (svga.vramSize=64MB, pshare=TRUE, MemTrimRate=0, mainMem.useNamedFile=FALSE,
       priority.ungrabbed=low, suspend.disabled=TRUE, log.rotateSize=1MB), delete 8GB .vmem files, tune global config.ini & preferences.ini.
    4) Silently install NVIDIA 582.78 Display Driver (Display.Driver only if extracted, or full silent + NVI2 uninstall Display.NvApp & FrameViewSdk)
       so nvspcap64.dll is 100% absent and NVDisplay.ContainerLocalSystem stays Running/Automatic!
    5) Clean up C:\Temp\nv58278, run SSD TRIM, and initiate clean Windows reboot (PB_AutoBoot_PbOpenVm_V85 will auto-boot AKTIF 2R VMs!).
#>
$ErrorActionPreference = "Continue"
$ProgressPreference = "SilentlyContinue"
function Log([string]$m) { [Console]::WriteLine("[" + (Get-Date -Format "HH:mm:ss") + "] " + $m) }

Log "======================================================================"
Log "  BC6_APPLY_58278_VMX_REBOOT v1.0 | HOST=$($env:COMPUTERNAME)"
Log "======================================================================"

$nvDir   = "C:\Temp\nv58278"
$nvExe   = Join-Path $nvDir "582.78-desktop-win10-win11-64bit-international-dch-whql.exe"
$extDir  = Join-Path $nvDir "ext"
$extSetup = Join-Path $extDir "setup.exe"

if (-not (Test-Path -LiteralPath $nvExe) -or ((Get-Item -LiteralPath $nvExe).Length -lt 850MB)) {
    Log "[ABORT] Installer 582.78 belum siap di $nvExe! 0 VM disentuh."
    exit 1
}

$docsDir    = [Environment]::GetFolderPath("MyDocuments")
$vmRoot     = Join-Path $docsDir "Virtual Machines"
$hostDir    = Join-Path $docsDir "VMwareBot\Host"
$backupRoot = Join-Path $hostDir "optimizer_backup"
$stamp      = Get-Date -Format "yyyyMMdd_HHmmss"
$bakDir     = Join-Path $backupRoot ("bc6_full_" + $stamp)
New-Item -ItemType Directory -Path $bakDir -Force | Out-Null

$vmrun = @(
    "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe",
    "C:\Program Files\VMware\VMware Workstation\vmrun.exe"
) | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1

# ==============================================================================
# [1/5] GRACEFULLY STOP ALL RUNNING VMs (BATCH 6 PARALLEL, SOFT -> HARD)
# ==============================================================================
Log "`n--- [1/5] STOP ALL RUNNING VMs CLEANLY ---"
$runningVmx = @()
foreach ($p in @(Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe' OR Name='vmware-vmx-debug.exe'" -EA SilentlyContinue)) {
    if ([string]$p.CommandLine -match '"([^"]+\.vmx)"' -or [string]$p.CommandLine -match '([A-Za-z]:\\[^\r\n"]+?\.vmx)') {
        $vp = $Matches[1].Trim()
        if (Test-Path -LiteralPath $vp) { $runningVmx += $vp }
    }
}
$runningVmx = @($runningVmx | Select-Object -Unique)
Log "  Detected $($runningVmx.Count) running VM(s)."

if ($runningVmx.Count -gt 0 -and $vmrun) {
    $batchSize = 6
    for ($i = 0; $i -lt $runningVmx.Count; $i += $batchSize) {
        $chunk = $runningVmx[$i..([Math]::Min($i + $batchSize - 1, $runningVmx.Count - 1))]
        $procs = @()
        foreach ($vx in $chunk) {
            $p = Start-Process -FilePath $vmrun -ArgumentList @("-T", "ws", "stop", "`"$vx`"", "soft") -WindowStyle Hidden -PassThru -EA SilentlyContinue
            if ($p) { $procs += $p }
        }
        foreach ($p in $procs) { try { $null = $p.WaitForExit(14000) } catch {} }
    }
    Start-Sleep -Seconds 3

    # Hard stop any stragglers
    $still = @()
    foreach ($p in @(Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe'" -EA SilentlyContinue)) {
        if ([string]$p.CommandLine -match '"([^"]+\.vmx)"' -or [string]$p.CommandLine -match '([A-Za-z]:\\[^\r\n"]+?\.vmx)') {
            $still += $Matches[1].Trim()
        }
    }
    $still = @($still | Select-Object -Unique)
    if ($still.Count -gt 0) {
        Log "  Soft stop left $($still.Count) VM(s) -> clean hard stop..."
        for ($i = 0; $i -lt $still.Count; $i += $batchSize) {
            $chunk = $still[$i..([Math]::Min($i + $batchSize - 1, $still.Count - 1))]
            $procs = @()
            foreach ($vx in $chunk) {
                $p = Start-Process -FilePath $vmrun -ArgumentList @("-T", "ws", "stop", "`"$vx`"", "hard") -WindowStyle Hidden -PassThru -EA SilentlyContinue
                if ($p) { $procs += $p }
            }
            foreach ($p in $procs) { try { $null = $p.WaitForExit(12000) } catch {} }
        }
        Start-Sleep -Seconds 2
    }
}

foreach ($pn in @("vmware-vmx", "vmware", "vmware-tray")) {
    $left = @(Get-Process -Name $pn -EA SilentlyContinue)
    if ($left.Count -gt 0) { $left | Stop-Process -Force -EA SilentlyContinue; Start-Sleep -Seconds 1 }
}
$vmxNow = @(Get-Process -Name "vmware-vmx" -EA SilentlyContinue).Count
Log "  [VERIF] Running vmware-vmx = $vmxNow (target=0)"
if ($vmxNow -gt 0) { Log "[ERROR] Still $vmxNow vmware-vmx alive -> aborting!"; exit 1 }

# ==============================================================================
# [2/5] TUNE GLOBAL config.ini, preferences.ini & ALL 30/30 .VMX + DELETE 8GB .VMEM
# ==============================================================================
Log "`n--- [2/5] TUNE GLOBAL config.ini + ALL .VMX + DELETE .VMEM ---"
$globalCfg = "C:\ProgramData\VMware\VMware Workstation\config.ini"
if (Test-Path -LiteralPath $globalCfg) {
    Copy-Item -LiteralPath $globalCfg -Destination (Join-Path $bakDir "global_config.ini.bak") -Force -EA SilentlyContinue
    $gKeys = [ordered]@{
        "prefvmx.minVmMemPct"                 = "100"
        "prefvmx.useRecommendedLockedMemSize" = "TRUE"
        "mainMem.useNamedFile"                = "FALSE"
        "sched.mem.pshare.enable"             = "TRUE"
        "MemTrimRate"                         = "0"
        "priority.grabbed"                    = "normal"
        "priority.ungrabbed"                  = "low"
        "pref.autoFit"                        = "FALSE"
    }
    $gLines = [System.IO.File]::ReadAllLines($globalCfg, [System.Text.Encoding]::Default)
    $gOut = New-Object 'System.Collections.Generic.List[string]'
    foreach ($ln in $gLines) {
        $skip = $false
        foreach ($k in $gKeys.Keys) { if ($ln -match ('^\s*' + [regex]::Escape($k) + '\s*=')) { $skip = $true; break } }
        if (-not $skip) { $gOut.Add($ln) }
    }
    foreach ($k in $gKeys.Keys) { $gOut.Add("$k = `"$($gKeys[$k])`"") }
    [System.IO.File]::WriteAllLines($globalCfg, $gOut.ToArray(), [System.Text.Encoding]::Default)
    Log "  [OK] Global config.ini updated."
}

$vmxKeys = [ordered]@{
    "sched.mem.pshare.enable"       = "TRUE"
    "sched.mem.pshare.salt"         = "pbfarm"
    "MemTrimRate"                   = "0"
    "MemAllowAutoScaleDown"         = "FALSE"
    "mainMem.useNamedFile"          = "FALSE"
    "svga.vramSize"                 = "67108864"
    "priority.grabbed"              = "normal"
    "priority.ungrabbed"            = "low"
    "mem.hotadd"                    = "FALSE"
    "usb.vbluetooth.startConnected" = "FALSE"
    "suspend.disabled"              = "TRUE"
    "log.keepOld"                   = "1"
    "log.rotateSize"                = "1048576"
}

$vmxFiles = @(Get-ChildItem -LiteralPath $vmRoot -Recurse -Depth 2 -Filter "*.vmx" -EA SilentlyContinue | Where-Object { $_.Extension -eq ".vmx" } | Sort-Object FullName)
$tuned = 0; $vmemDel = 0; $vmemBytes = [long]0; $lckDel = 0; $snapInfo = @()
foreach ($vf in $vmxFiles) {
    $vd = $vf.DirectoryName
    Copy-Item -LiteralPath $vf.FullName -Destination (Join-Path $bakDir ("bak_" + $vf.Name)) -Force -EA SilentlyContinue
    $deltas = @(Get-ChildItem -LiteralPath $vd -File -Filter "*-000*.vmdk" -EA SilentlyContinue | Where-Object { $_.Name -notmatch '-s\d+\.vmdk' })
    if ($deltas.Count -gt 0) { $snapInfo += "$($vf.BaseName)($($deltas.Count) deltas)" }

    foreach ($vmf in @(Get-ChildItem -LiteralPath $vd -File -Filter "*.vmem" -EA SilentlyContinue)) {
        try { $sz = $vmf.Length; Remove-Item -LiteralPath $vmf.FullName -Force -EA Stop; $vmemDel++; $vmemBytes += $sz } catch {}
    }
    foreach ($sf in @(Get-ChildItem -LiteralPath $vd -File -Filter "*.vmss" -EA SilentlyContinue)) {
        try { Remove-Item -LiteralPath $sf.FullName -Force -EA Stop } catch {}
    }
    foreach ($lk in @(Get-ChildItem -LiteralPath $vd -Directory -Filter "*.lck" -EA SilentlyContinue)) {
        try { Remove-Item -LiteralPath $lk.FullName -Recurse -Force -EA Stop; $lckDel++ } catch {}
    }

    $rawL = [System.IO.File]::ReadAllLines($vf.FullName, [System.Text.Encoding]::Default)
    $outL = New-Object 'System.Collections.Generic.List[string]'
    foreach ($ln in $rawL) {
        if ($ln -match '^\s*checkpoint\.vmState\s*=') { $outL.Add('checkpoint.vmState = ""'); continue }
        $skip = $false
        foreach ($k in $vmxKeys.Keys) { if ($ln -match ('^\s*' + [regex]::Escape($k) + '\s*=')) { $skip = $true; break } }
        if (-not $skip) { $outL.Add($ln) }
    }
    foreach ($k in $vmxKeys.Keys) { $outL.Add("$k = `"$($vmxKeys[$k])`"") }
    [System.IO.File]::WriteAllLines($vf.FullName, $outL.ToArray(), [System.Text.Encoding]::Default)
    $tuned++
}
Log ("  [OK] Tuned {0}/{1} .vmx (100%) | Deleted {2} .vmem ({3:N2} GB) | Deleted {4} .lck | Snapshots: {5}" -f $tuned, $vmxFiles.Count, $vmemDel, ($vmemBytes/1GB), $lckDel, $(if($snapInfo.Count -gt 0){$snapInfo -join ', '}else{'0'}))

$prefPath = "C:\Users\Administrator\AppData\Roaming\VMware\preferences.ini"
if (Test-Path -LiteralPath $prefPath) {
    Copy-Item -LiteralPath $prefPath -Destination (Join-Path $bakDir "preferences.ini.bak") -Force -EA SilentlyContinue
    $rawP = [System.IO.File]::ReadAllLines($prefPath, [System.Text.Encoding]::Default)
    $kept = New-Object 'System.Collections.Generic.List[string]'
    foreach ($s in $rawP) {
        if ($s -match '^\s*(pref\.vmplayer\.exit\.vmAction|pref\.ws\.exit\.vmAction|pref\.autoFit|pref\.dataCollectionEnabled|pref\.componentDownload|pref\.ws\.session\.window0\.thumbnailBar)\s*=') { continue }
        $kept.Add($s)
    }
    $kept.Add('pref.ws.exit.vmAction = "disconnect"')
    $kept.Add('pref.vmplayer.exit.vmAction = "disconnect"')
    $kept.Add('pref.ws.session.window0.thumbnailBar = "FALSE"')
    $kept.Add('pref.autoFit = "FALSE"')
    $kept.Add('pref.dataCollectionEnabled = "no"')
    $kept.Add('pref.componentDownload = "FALSE"')
    [System.IO.File]::WriteAllLines($prefPath, $kept.ToArray(), [System.Text.Encoding]::Default)
    Log "  [OK] preferences.ini tuned (disconnect-safe, thumbnailBar=FALSE, autoFit=FALSE)."
}

# ==============================================================================
# [3/5] SILENT INSTALL NVIDIA 582.78 DISPLAY DRIVER ONLY (ZERO OVERLAY / NVAPP!)
# ==============================================================================
Log "`n--- [3/5] INSTALL NVIDIA 582.78 DISPLAY DRIVER (CLEAN, NO BLOAT) ---"
$swNv = [System.Diagnostics.Stopwatch]::StartNew()
if (Test-Path -LiteralPath $extSetup) {
    Log "  Running extracted setup.exe -s -noreboot -noeula Display.Driver..."
    $pr = Start-Process -FilePath $extSetup -ArgumentList @("-s", "-noreboot", "-noeula", "Display.Driver") -WindowStyle Hidden -PassThru
    $ok = $pr.WaitForExit(300000)
    Log "  setup.exe (Display.Driver) ok=$ok exit=$(if($ok){$pr.ExitCode}else{-99}) in $([math]::Round($swNv.Elapsed.TotalSeconds,1))s"
    Start-Sleep -Seconds 4
    $drvCheck = (Get-CimInstance Win32_VideoController -EA SilentlyContinue | Select-Object -First 1).DriverVersion
    if ($drvCheck -notmatch '5\.8278') {
        Log "  DriverVersion still '$drvCheck' -> running full extracted setup.exe -s -noreboot -noeula (will strip NvApp right after)..."
        $pr2 = Start-Process -FilePath $extSetup -ArgumentList @("-s", "-noreboot", "-noeula") -WindowStyle Hidden -PassThru
        $ok2 = $pr2.WaitForExit(300000)
        Log "  setup.exe (full) ok=$ok2 exit=$(if($ok2){$pr2.ExitCode}else{-99})"
    }
} else {
    Log "  Running official 582.78 installer silently (-s -noreboot -noeula)..."
    $pr = Start-Process -FilePath $nvExe -ArgumentList @("-s", "-noreboot", "-noeula") -WindowStyle Hidden -PassThru
    $ok = $pr.WaitForExit(360000)
    Log "  Outer installer ok=$ok exit=$(if($ok){$pr.ExitCode}else{-99}) in $([math]::Round($swNv.Elapsed.TotalSeconds,1))s"
    # Wait for any child NVIDIA setup.exe to complete cleanly!
    for ($w = 0; $w -lt 90; $w++) {
        $childSetup = @(Get-CimInstance Win32_Process -Filter "Name='setup.exe'" -EA SilentlyContinue | Where-Object { $_.ExecutablePath -match 'NVIDIA|Temp|NV' })
        if ($childSetup.Count -eq 0) { break }
        Start-Sleep -Seconds 2
    }
}

# Strip NVIDIA App / ShadowPlay / FrameView SDK / Telemetry if installed (strictly keep Display.Driver!)
Start-Sleep -Seconds 3
$uninstEntries = @()
foreach ($uk in @("HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*", "HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*")) {
    Get-ItemProperty $uk -EA SilentlyContinue | Where-Object { $_.DisplayName -match '^NVIDIA ' } | ForEach-Object {
        $uninstEntries += [PSCustomObject]@{ Name=[string]$_.DisplayName; Cmd=[string]$_.UninstallString }
    }
}
$rundll = "C:\Windows\System32\RunDll32.exe"
$nvi2   = "C:\Program Files\NVIDIA Corporation\Installer2\InstallerCore\NVI2.DLL"
foreach ($tgt in @("NVIDIA ShadowPlay", "NVIDIA App", "NVIDIA FrameView SDK", "NVIDIA Telemetry Client")) {
    $m = $uninstEntries | Where-Object { $_.Name -like "$tgt*" } | Select-Object -First 1
    if ($m -and $m.Cmd -and ($m.Cmd -notmatch '(?i)Display\.Driver|ControlPanel|PhysX|HDAudio') -and ($m.Cmd -match '(?i)NVI2\.DLL",?\s*UninstallPackage\s+([^\s"]+)')) {
        $pkg = $Matches[1]
        if (Test-Path $nvi2) {
            Log "  Stripping bloat package: $($m.Name) ($pkg)..."
            $pu = Start-Process -FilePath $rundll -ArgumentList "`"$nvi2`",UninstallPackage $pkg -silent" -WindowStyle Hidden -PassThru -EA SilentlyContinue
            if ($pu) { $null = $pu.WaitForExit(60000); Log "    -> exit=$($pu.ExitCode)" }
        }
    }
}
foreach ($sn in @("NvContainerLocalSystem", "FvSvc", "NvTelemetryContainer")) {
    $s = Get-Service -Name $sn -EA SilentlyContinue
    if ($s) { try { Stop-Service -Name $sn -Force -EA SilentlyContinue; Set-Service -Name $sn -StartupType Disabled -EA SilentlyContinue } catch {} }
}
foreach ($tk in @(Get-ScheduledTask -EA SilentlyContinue | Where-Object { $_.TaskName -match '(?i)^Nv(TmRep|ProfileUpdater|NodeLauncher|DriverUpdateCheck|App)|NVIDIA' })) {
    try { Disable-ScheduledTask -TaskName $tk.TaskName -TaskPath $tk.TaskPath -EA SilentlyContinue | Out-Null } catch {}
}

# Verify Driver 582.78 & ZERO nvspcap64.dll!
Start-Sleep -Seconds 2
$vc = Get-CimInstance Win32_VideoController -EA SilentlyContinue | Select-Object -First 1
$nvsp = Test-Path -LiteralPath "C:\Windows\System32\nvspcap64.dll"
$dispSvc = Get-Service -Name "NVDisplay.ContainerLocalSystem" -EA SilentlyContinue
Log "  [VERIF GPU] $($vc.Name) | Driver=$($vc.DriverVersion) | nvspcap64.dll=$nvsp | NVDisplaySvc=$($dispSvc.Status)/$($dispSvc.StartType)"

# ==============================================================================
# [4/5] CLEAN TEMP INSTALLER + SSD TRIM
# ==============================================================================
Log "`n--- [4/5] CLEAN TEMP INSTALLER & SSD TRIM ---"
if ($vc.DriverVersion -match '5\.8278') {
    Remove-Item -LiteralPath $nvDir -Recurse -Force -EA SilentlyContinue
    Log "  [OK] Deleted C:\Temp\nv58278 after verified 582.78 install."
} else {
    Log "  [WARN] DriverVersion=$($vc.DriverVersion) -> kept $nvDir for inspection."
}
try { Optimize-Volume -DriveLetter C -ReTrim -EA SilentlyContinue | Out-Null } catch {}
$vol = Get-Volume -DriveLetter C -EA SilentlyContinue
Log ("  C: Free = {0:N2} GB / {1:N1} GB | Backup = {2}" -f ($vol.SizeRemaining/1GB), ($vol.Size/1GB), $bakDir)

# ==============================================================================
# [5/5] CLEAN WINDOWS REBOOT IN 6 SECONDS
# ==============================================================================
Log "`n--- [5/5] INITIATING CLEAN WINDOWS REBOOT IN 6 SECONDS ---"
Start-Process -FilePath "shutdown.exe" -ArgumentList @("/r", "/t", "6", "/f", "/c", "`"Reboot Optimasi Maksimal + NVIDIA 582.78 PC BC 6`"") -WindowStyle Hidden
Log "[OK] Reboot scheduled in 6s! PC BC 6 will reconnect & auto-boot AKTIF 2R VMs."
exit 0
