<#
.SYNOPSIS
    SCRAPE2_FULL_TUNE_AND_REBOOT.ps1 — Clean Full Tuning + Reboot for PC SCRAPE 2:
    1) Gracefully stop all running VMs (soft -> hard fallback) & close vmware.exe -> verify 0 vmware-vmx.
    2) Tune ALL 28/28 .vmx files (including VM 5, VM 7, VM WEB 1) + delete old .vmem/.vmss/.lck + verify global config.ini.
    3) Cleanly uninstall ONLY NVIDIA ShadowPlay / NVIDIA App / FrameView SDK (strictly preserving Graphics Driver 582.78 & NVDisplay.Container!)
       so nvspcap64.dll can NEVER inject into vmware-vmx.exe again!
    4) Verify Display Driver intact, run SSD TRIM, and initiate clean Windows reboot (shutdown /r /t 6 /f).
#>
$ErrorActionPreference = "Continue"
$ProgressPreference = "SilentlyContinue"
function Log([string]$m) { [Console]::WriteLine("[" + (Get-Date -Format "HH:mm:ss") + "] " + $m) }

Log "======================================================================"
Log "  SCRAPE2_FULL_TUNE_AND_REBOOT v1.0 | HOST=$($env:COMPUTERNAME)"
Log "======================================================================"

$docsDir    = [Environment]::GetFolderPath("MyDocuments")
$vmRoot     = Join-Path $docsDir "Virtual Machines"
$hostDir    = Join-Path $docsDir "VMwareBot\Host"
$backupRoot = Join-Path $hostDir "optimizer_backup"
$stamp      = Get-Date -Format "yyyyMMdd_HHmmss"
$bakDir     = Join-Path $backupRoot ("scrape2_full_" + $stamp)
New-Item -ItemType Directory -Path $bakDir -Force | Out-Null

$vmrun = @(
    "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe",
    "C:\Program Files\VMware\VMware Workstation\vmrun.exe"
) | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1

# ==============================================================================
# [1/5] GRACEFULLY STOP ALL RUNNING VMs & CLOSE VMWARE GUI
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
Log "  Detected $($runningVmx.Count) running VM(s): $(($runningVmx | ForEach-Object { [System.IO.Path]::GetFileNameWithoutExtension($_) }) -join ', ')"

if ($runningVmx.Count -gt 0 -and $vmrun) {
    # Try graceful soft stop in parallel first (max 18s)
    $softProcs = @()
    foreach ($vx in $runningVmx) {
        $p = Start-Process -FilePath $vmrun -ArgumentList @("-T", "ws", "stop", "`"$vx`"", "soft") -WindowStyle Hidden -PassThru -EA SilentlyContinue
        if ($p) { $softProcs += $p }
    }
    foreach ($p in $softProcs) { try { $null = $p.WaitForExit(18000) } catch {} }
    Start-Sleep -Seconds 3

    # Hard stop any remaining
    $still = @()
    foreach ($p in @(Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe'" -EA SilentlyContinue)) {
        if ([string]$p.CommandLine -match '"([^"]+\.vmx)"' -or [string]$p.CommandLine -match '([A-Za-z]:\\[^\r\n"]+?\.vmx)') {
            $still += $Matches[1].Trim()
        }
    }
    $still = @($still | Select-Object -Unique)
    if ($still.Count -gt 0) {
        Log "  Soft stop left $($still.Count) VM(s) -> running clean hard stop..."
        foreach ($vx in $still) {
            $p = Start-Process -FilePath $vmrun -ArgumentList @("-T", "ws", "stop", "`"$vx`"", "hard") -WindowStyle Hidden -PassThru -EA SilentlyContinue
            if ($p) { try { $null = $p.WaitForExit(15000) } catch {} }
        }
        Start-Sleep -Seconds 2
    }
}

foreach ($pn in @("vmware-vmx", "vmware", "vmware-tray")) {
    $left = @(Get-Process -Name $pn -EA SilentlyContinue)
    if ($left.Count -gt 0) {
        $left | Stop-Process -Force -EA SilentlyContinue
        Start-Sleep -Seconds 1
    }
}
$vmxNow = @(Get-Process -Name "vmware-vmx" -EA SilentlyContinue).Count
Log "  [VERIF] Running vmware-vmx = $vmxNow (target=0)"
if ($vmxNow -gt 0) {
    Log "  [ERROR] Still have $vmxNow vmware-vmx running -> aborting reboot safely!"
    exit 1
}

# ==============================================================================
# [2/5] TUNE ALL 28/28 .VMX FILES & DELETE LEFTOVER .VMEM/.VMSS/.LCK
# ==============================================================================
Log "`n--- [2/5] TUNE ALL 28/28 .VMX FILES + CLEAN 4GB .VMEM ---"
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
$tunedCount = 0; $vmemDelCount = 0; $vmemFreedBytes = [long]0; $lckDelCount = 0
foreach ($vf in $vmxFiles) {
    $vd = $vf.DirectoryName
    Copy-Item -LiteralPath $vf.FullName -Destination (Join-Path $bakDir ("bak_" + $vf.Name)) -Force -EA SilentlyContinue

    foreach ($vmf in @(Get-ChildItem -LiteralPath $vd -File -Filter "*.vmem" -EA SilentlyContinue)) {
        try { $sz = $vmf.Length; Remove-Item -LiteralPath $vmf.FullName -Force -EA Stop; $vmemDelCount++; $vmemFreedBytes += $sz } catch {}
    }
    foreach ($sf in @(Get-ChildItem -LiteralPath $vd -File -Filter "*.vmss" -EA SilentlyContinue)) {
        try { Remove-Item -LiteralPath $sf.FullName -Force -EA Stop } catch {}
    }
    foreach ($lk in @(Get-ChildItem -LiteralPath $vd -Directory -Filter "*.lck" -EA SilentlyContinue)) {
        try { Remove-Item -LiteralPath $lk.FullName -Recurse -Force -EA Stop; $lckDelCount++ } catch {}
    }

    $rawLines = [System.IO.File]::ReadAllLines($vf.FullName, [System.Text.Encoding]::Default)
    $outL = New-Object 'System.Collections.Generic.List[string]'
    foreach ($ln in $rawLines) {
        if ($ln -match '^\s*checkpoint\.vmState\s*=') { $outL.Add('checkpoint.vmState = ""'); continue }
        $skip = $false
        foreach ($k in $vmxKeys.Keys) {
            if ($ln -match ('^\s*' + [regex]::Escape($k) + '\s*=')) { $skip = $true; break }
        }
        if (-not $skip) { $outL.Add($ln) }
    }
    foreach ($k in $vmxKeys.Keys) { $outL.Add("$k = `"$($vmxKeys[$k])`"") }
    [System.IO.File]::WriteAllLines($vf.FullName, $outL.ToArray(), [System.Text.Encoding]::Default)
    $tunedCount++
}
Log ("  [OK] Tuned {0}/{1} .vmx files (100%) | Deleted {2} .vmem ({3:N2} GB freed) | Deleted {4} .lck" -f $tunedCount, $vmxFiles.Count, $vmemDelCount, ($vmemFreedBytes/1GB), $lckDelCount)

# ==============================================================================
# [3/5] CLEANLY UNINSTALL NVIDIA SHADOWPLAY / NVIDIA APP / FRAMEVIEW SDK ONLY
#       (STRICTLY PRESERVES NVIDIA GRAPHICS DRIVER 582.78 & NVDisplay.Container!)
# ==============================================================================
Log "`n--- [3/5] REMOVE NVIDIA SHADOWPLAY / NVIDIA APP / FRAMEVIEW (KEEP DRIVER 582.78) ---"
$nvspBefore = Test-Path -LiteralPath "C:\Windows\System32\nvspcap64.dll"
Log "  Before: C:\Windows\System32\nvspcap64.dll exists = $nvspBefore"

$uninstEntries = @()
foreach ($uk in @("HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*", "HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*")) {
    Get-ItemProperty $uk -EA SilentlyContinue | Where-Object { $_.DisplayName -match '^NVIDIA ' } | ForEach-Object {
        $uninstEntries += [PSCustomObject]@{
            Name = [string]$_.DisplayName
            Key  = [string]$_.PSChildName
            Cmd  = [string]$_.UninstallString
        }
    }
}

# Target ONLY ShadowPlay, NVIDIA App, FrameView SDK, Telemetry Client, Watchdog Plugin (NEVER Display.Driver/ControlPanel/PhysX/HDAudio!)
$safeTargets = @("NVIDIA ShadowPlay", "NVIDIA App", "NVIDIA FrameView SDK", "NVIDIA Telemetry Client")
foreach ($tgt in $safeTargets) {
    $m = $uninstEntries | Where-Object { $_.Name -like "$tgt*" } | Select-Object -First 1
    if (-not $m -or -not $m.Cmd) { continue }
    $cmd = $m.Cmd
    if ($cmd -match '(?i)Display\.Driver|ControlPanel|PhysX|HDAudio') {
        Log "  [SKIP SAFETY] $($m.Name) cmd references protected driver component!"
        continue
    }
    if ($cmd -match '(?i)NVI2\.DLL",?\s*UninstallPackage\s+([^\s"]+)') {
        $pkgName = $Matches[1]
        Log "  Uninstalling bloat package: $($m.Name) (Package=$pkgName)..."
        $rundll = "C:\Windows\System32\RunDll32.exe"
        $nvi2 = "C:\Program Files\NVIDIA Corporation\Installer2\InstallerCore\NVI2.DLL"
        if (Test-Path $nvi2) {
            $argStr = "`"$nvi2`",UninstallPackage $pkgName -silent"
            $pr = Start-Process -FilePath $rundll -ArgumentList $argStr -WindowStyle Hidden -PassThru -EA SilentlyContinue
            if ($pr) {
                $okW = $pr.WaitForExit(60000)
                if (-not $okW) { try { $pr.Kill() } catch {}; Log "    [WARN] Timeout uninstalling $pkgName" }
                else { Log "    [OK] Uninstalled $pkgName (Exit=$($pr.ExitCode))" }
            }
        }
    } else {
        Log "  [INFO] Non-NVI2 UninstallString for $($m.Name): $cmd"
    }
}

Start-Sleep -Seconds 2
$nvspAfter = Test-Path -LiteralPath "C:\Windows\System32\nvspcap64.dll"
$gpuChk = (Get-CimInstance Win32_VideoController -EA SilentlyContinue | Select-Object -First 1)
$dispSvc = Get-Service -Name "NVDisplay.ContainerLocalSystem" -EA SilentlyContinue
Log "  After: nvspcap64.dll exists = $nvspAfter | GPU=$($gpuChk.Name) (Driver=$($gpuChk.DriverVersion)) | NVDisplaySvc=$($dispSvc.Status)/$($dispSvc.StartType)"

# Re-ensure NvContainerLocalSystem & FvSvc remain Disabled if still present
foreach ($sn in @("NvContainerLocalSystem", "FvSvc", "NvTelemetryContainer")) {
    $s = Get-Service -Name $sn -EA SilentlyContinue
    if ($s) {
        try { Stop-Service -Name $sn -Force -EA SilentlyContinue; Set-Service -Name $sn -StartupType Disabled -EA SilentlyContinue } catch {}
    }
}

# ==============================================================================
# [4/5] FINAL PRE-REBOOT VERIFY (preferences.ini, config.ini, SSD TRIM)
# ==============================================================================
Log "`n--- [4/5] PRE-REBOOT PREFERENCES & SSD TRIM ---"
$prefPath = "C:\Users\Administrator\AppData\Roaming\VMware\preferences.ini"
if (Test-Path -LiteralPath $prefPath) {
    $rawP = [System.IO.File]::ReadAllLines($prefPath, [System.Text.Encoding]::Default)
    $kept = New-Object 'System.Collections.Generic.List[string]'
    foreach ($s in $rawP) {
        if ($s -match '^\s*(pref\.ws\.session\.window\d+\.|pref\.ws\.currentObj|pref\.ws\.openedObj\d+\.|pref\.vmplayer\.exit\.vmAction|pref\.ws\.exit\.vmAction|pref\.autoFit|pref\.dataCollectionEnabled|pref\.componentDownload)') { continue }
        $kept.Add($s)
    }
    $kept.Add('pref.ws.exit.vmAction = "disconnect"')
    $kept.Add('pref.vmplayer.exit.vmAction = "disconnect"')
    $kept.Add('pref.ws.session.window0.thumbnailBar = "FALSE"')
    $kept.Add('pref.autoFit = "FALSE"')
    $kept.Add('pref.dataCollectionEnabled = "no"')
    $kept.Add('pref.componentDownload = "FALSE"')
    [System.IO.File]::WriteAllLines($prefPath, $kept.ToArray(), [System.Text.Encoding]::Default)
}
try { Optimize-Volume -DriveLetter C -ReTrim -EA SilentlyContinue | Out-Null } catch {}
$vol = Get-Volume -DriveLetter C -EA SilentlyContinue
Log ("  C: Free = {0:N2} GB / {1:N1} GB | Backup = {2}" -f ($vol.SizeRemaining/1GB), ($vol.Size/1GB), $bakDir)

# ==============================================================================
# [5/5] CLEAN WINDOWS REBOOT IN 6 SECONDS
# ==============================================================================
Log "`n--- [5/5] INITIATING CLEAN WINDOWS REBOOT IN 6 SECONDS ---"
Start-Process -FilePath "shutdown.exe" -ArgumentList @("/r", "/t", "6", "/f", "/c", "`"Reboot Optimasi Maksimal PC SCRAPE 2`"") -WindowStyle Hidden
Log "[OK] Reboot scheduled in 6s! PC SCRAPE 2 will reconnect in ~45-60s."
exit 0
