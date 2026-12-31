<#
.SYNOPSIS
    FIX_VM_ACTIONS_V1.ps1 — Precision live host + inside-VM remediation engine.
    Zero password logging. Staggers PB kills / VM starts to prevent CB_LAUNCHER_ERROR & I/O spikes.
    Params:
      -ActionsB64 : Base64-encoded UTF-8 JSON object:
        {
          "syncConfig": { "stage": "M1", "refill": "D1" },           // optional: sync Host\config.ini
          "stripJoin": ["VM 1", "VM 2"],                             // optional: remove JOIN from C:\BUNDIR* + kill PB
          "replaceId": [ { "vm": "VM 7", "id": "foo", "pw": "bar" } ], // optional: write idpb:\t<id>\t<pw> to C:\ID\idpw.txt + kill PB
          "removeIdLine": [ { "vm": "VM 6", "id": "ryuuga007" } ],   // optional: remove specific colliding id line from C:\ID\idpw.txt + kill PB
          "ensureMacro": ["VM 13"],                                  // optional: start MacroRecorder.exe if missing
          "restartMacro": ["VM 26"],                                 // optional: force-restart paused/hung MacroRecorder.exe in Session 1
          "fixZLauncherLnk": ["VM 27"],                              // optional: copy *Z-Launcher*.lnk -> ZLauncher.lnk + restart MacroRecorder
          "kickStuck": ["VMP 2"],                                    // optional: kill hung ZLauncher/notepad/PB + ensure Macro
          "startVms": ["VM 35", "VM 36"],                            // optional: start missing VMs with GUI (staggered 8s)
          "stopVms": ["VM 19", "VM 20"]                              // optional: cleanly stop colliding/excess VMs (soft -> hard fallback)
        }
#>
param([Parameter(Mandatory=$true)][string]$ActionsB64)
$ErrorActionPreference = "SilentlyContinue"
$ProgressPreference = "SilentlyContinue"

$vmrun = "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe"
$docsDir = [Environment]::GetFolderPath("MyDocuments")
$hostDir = Join-Path $docsDir "VMwareBot\Host"
$vmRoot  = Join-Path $docsDir "Virtual Machines"
$tmpRoot = "C:\Windows\Temp\fix_vm_" + (Get-Date -Format "HHmmss")
New-Item -ItemType Directory -Path $tmpRoot -Force | Out-Null

function Invoke-Vmrun([string]$a, [int]$ms = 12000) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $vmrun; $psi.Arguments = $a
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $p = [System.Diagnostics.Process]::Start($psi)
    $ot = $p.StandardOutput.ReadToEndAsync(); $et = $p.StandardError.ReadToEndAsync()
    $ok = $p.WaitForExit($ms)
    if (-not $ok) { try { $p.Kill() } catch {} }
    $ec = if ($ok) { $p.ExitCode } else { -99 }
    $msg = if ($ok) { ($ot.GetAwaiter().GetResult() + "`n" + $et.GetAwaiter().GetResult()).Trim() } else { "TIMEOUT($ms)" }
    try { $p.Dispose() } catch {}
    return [PSCustomObject]@{ ec = $ec; msg = $msg }
}

$jsonStr = [System.Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($ActionsB64))
$act = $jsonStr | ConvertFrom-Json

$report = [ordered]@{ host = $env:COMPUTERNAME; ts = (Get-Date -Format "yyyy-MM-dd HH:mm:ss"); done = @(); errs = @() }

# Build running VM map
$lr = Invoke-Vmrun "list" 12000
$runMap = @{}
foreach ($rawLn in ($lr.msg -split "`r?`n")) {
    $ln = $rawLn.Trim()
    if ($ln -match '\.vmx$' -and (Test-Path -LiteralPath $ln)) {
        $runMap[[System.IO.Path]::GetFileNameWithoutExtension($ln)] = $ln
    }
}
$report.runningCount = $runMap.Count

# 1. SYNC Host\config.ini (zero downtime)
if ($act.syncConfig) {
    $cfgP = Join-Path $hostDir "config.ini"
    if (Test-Path $cfgP) {
        $lines = @(Get-Content $cfgP)
        $hasStage = $false; $hasRef = $false
        $newStage = [string]$act.syncConfig.stage
        $newRef   = [string]$act.syncConfig.refill
        $outLines = @()
        foreach ($l in $lines) {
            if ($l -match '^Stage=') { $outLines += "Stage=$newStage"; $hasStage = $true }
            elseif ($l -match '^RefillFrom=') { $outLines += "RefillFrom=$newRef"; $hasRef = $true }
            else { $outLines += $l }
        }
        if (-not $hasStage -and $newStage) { $outLines += "Stage=$newStage" }
        if (-not $hasRef -and $null -ne $act.syncConfig.refill) { $outLines += "RefillFrom=$newRef" }
        [System.IO.File]::WriteAllLines($cfgP, $outLines, [System.Text.Encoding]::ASCII)
        $report.done += "syncConfig($newStage/$newRef)"
    }
}

# Helper: kill stuck PB/ZLauncher/notepad inside guest (staggered safely)
function Kick-GuestPb([string]$vmx, [string]$vn) {
    Invoke-Vmrun "-T ws -gu Administrator -gp `"`" runProgramInGuest `"$vmx`" `"C:\Windows\System32\cmd.exe`" /c taskkill /f /im PointBlank.exe /im ZLauncher.exe /im notepad.exe 2>nul" 10000 | Out-Null
    Start-Sleep -Seconds 3
}

# 2. STRIP_JOIN (for VMs stuck in 250/250 full clan loop)
if ($act.stripJoin) {
    foreach ($vn in @($act.stripJoin)) {
        $vmx = $runMap[$vn]
        if (-not $vmx) { $report.errs += "stripJoin:$vn=NOT_RUNNING"; continue }
        $ld = Invoke-Vmrun "-T ws -gu Administrator -gp `"`" listDirectoryInGuest `"$vmx`" `"C:\`"" 10000
        $renamed = $false
        if ($ld.ec -eq 0) {
            foreach ($entry in ($ld.msg -split '\s{2,}|`r?`n')) {
                # Better: parse exact lines from un-flattened listDirectoryInGuest via bat!
            }
        }
        # Use reliable bat inside guest to rename C:\BUNDIR* (file OR folder!) removing JOIN token
        $batP = Join-Path $tmpRoot "sj.bat"
        $batC = @'
@echo off
setlocal enabledelayedexpansion
del /f /q C:\Windows\Temp\sj_res.txt >nul 2>&1
for /f "delims=" %%D in ('dir /b C:\BUNDIR* C:\KILL* C:\MASMED* C:\JOB* 2^>nul') do (
  set "OLD=%%D"
  set "NEW=!OLD: JOIN = !"
  set "NEW=!NEW: JOIN=!"
  if /i not "!OLD!"=="!NEW!" (
    ren "C:\!OLD!" "!NEW!"
    if errorlevel 1 (
      echo REN_ERR=!OLD! >> C:\Windows\Temp\sj_res.txt
    ) else (
      echo RENAMED=!OLD!^>!NEW! >> C:\Windows\Temp\sj_res.txt
    )
  ) else (
    echo NOCHANGE=!OLD! >> C:\Windows\Temp\sj_res.txt
  )
)
if not exist C:\Windows\Temp\sj_res.txt echo NONE_FOUND > C:\Windows\Temp\sj_res.txt
taskkill /f /im PointBlank.exe /im ZLauncher.exe /im notepad.exe >nul 2>&1
exit /b 0
'@
        [System.IO.File]::WriteAllText($batP, $batC, [System.Text.Encoding]::ASCII)
        $r1 = Invoke-Vmrun "-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$vmx`" `"$batP`" `"C:\Windows\Temp\sj.bat`"" 10000
        if ($r1.ec -eq 0) {
            $r2 = Invoke-Vmrun "-T ws -gu Administrator -gp `"`" runProgramInGuest `"$vmx`" `"C:\Windows\System32\cmd.exe`" /c C:\Windows\Temp\sj.bat" 12000
            $resLoc = Join-Path $tmpRoot "sj_$($vn -replace '\s+','_').txt"
            Invoke-Vmrun "-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$vmx`" `"C:\Windows\Temp\sj_res.txt`" `"$resLoc`"" 8000 | Out-Null
            $info = if (Test-Path $resLoc) { (Get-Content $resLoc -Raw).Trim() } else { "r2=$($r2.ec)" }
            $report.done += "stripJoin:$vn($info)"
            Start-Sleep -Seconds 3
        } else {
            $report.errs += "stripJoin:$vn=r1($($r1.ec))"
        }
    }
}

# 3. REPLACE_ID (write fresh unique account to C:\ID\idpw.txt, NEVER log password!)
if ($act.replaceId) {
    foreach ($item in @($act.replaceId)) {
        $vn = [string]$item.vm
        $id = [string]$item.id
        $pw = [string]$item.pw
        $vmx = $runMap[$vn]
        if (-not $vmx) { $report.errs += "replaceId:$vn=NOT_RUNNING"; continue }
        $idFile = Join-Path $tmpRoot "idpw_$($vn -replace '\s+','_').txt"
        $line = "idpb:`t$id`t$pw`r`n"
        [System.IO.File]::WriteAllText($idFile, $line, [System.Text.Encoding]::ASCII)
        $r1 = Invoke-Vmrun "-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$vmx`" `"$idFile`" `"C:\ID\idpw.txt`"" 10000
        Remove-Item $idFile -Force -EA SilentlyContinue
        if ($r1.ec -eq 0) {
            Kick-GuestPb $vmx $vn
            $report.done += "replaceId:$vn->$id"
        } else {
            $report.errs += "replaceId:$vn=r1($($r1.ec))"
        }
    }
}

# 4. REMOVE_ID_LINE (remove colliding line from multi-line queue e.g. PC SCRAPE 2)
if ($act.removeIdLine) {
    foreach ($item in @($act.removeIdLine)) {
        $vn = [string]$item.vm
        $rmId = [string]$item.id
        $vmx = $runMap[$vn]
        if (-not $vmx) { $report.errs += "removeIdLine:$vn=NOT_RUNNING"; continue }
        $loc = Join-Path $tmpRoot "rm_$($vn -replace '\s+','_').txt"
        $r0 = Invoke-Vmrun "-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$vmx`" `"C:\ID\idpw.txt`" `"$loc`"" 10000
        if ($r0.ec -eq 0 -and (Test-Path $loc)) {
            $orig = @(Get-Content $loc)
            $kept = @($orig | Where-Object { $_ -notmatch [regex]::Escape($rmId) })
            [System.IO.File]::WriteAllLines($loc, $kept, [System.Text.Encoding]::ASCII)
            $r1 = Invoke-Vmrun "-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$vmx`" `"$loc`" `"C:\ID\idpw.txt`"" 10000
            Remove-Item $loc -Force -EA SilentlyContinue
            if ($r1.ec -eq 0) {
                Kick-GuestPb $vmx $vn
                $report.done += "removeIdLine:$vn(-$rmId,kept=$($kept.Count)/$($orig.Count))"
            } else {
                $report.errs += "removeIdLine:$vn=writeFail"
            }
        } else {
            $report.errs += "removeIdLine:$vn=readFail"
        }
    }
}

# 5. ENSURE_MACRO (start MacroRecorder.exe in Session 1 if missing)
if ($act.ensureMacro) {
    $mBat = Join-Path $tmpRoot "em.bat"
    $mCode = @'
@echo off
tasklist /fi "imagename eq MacroRecorder.exe" | find /i "MacroRecorder.exe" >nul
if %errorlevel%==0 (
  echo ALREADY_ON > C:\Windows\Temp\em.txt
  exit /b 0
)
for %%P in ("C:\Program Files (x86)\Jitbit Macro Recorder\MacroRecorder.exe" "C:\Program Files\Jitbit Macro Recorder\MacroRecorder.exe" "C:\MacroRecorder\MacroRecorder.exe") do (
  if exist %%P (
    for %%M in ("C:\Users\Administrator\Documents\_Single X-Code AIO.mcr" "C:\Users\Administrator\Desktop\_Single X-Code AIO.mcr" "C:\Ssc\_Single X-Code AIO.mcr") do (
      if exist %%M (
        start "" %%P /a %%M
        echo STARTED=%%~P^|%%~M > C:\Windows\Temp\em.txt
        exit /b 0
      )
    )
    start "" %%P
    echo STARTED_NOMCR=%%~P > C:\Windows\Temp\em.txt
    exit /b 0
  )
)
for %%L in ("C:\Users\Administrator\Desktop\*Macro*.lnk" "C:\Users\Administrator\AppData\Roaming\Microsoft\Windows\Start Menu\Programs\Startup\*.lnk" "C:\Users\Administrator\AppData\Roaming\Microsoft\Windows\Start Menu\Programs\Startup\*.bat") do (
  if exist %%L (
    start "" %%L
    echo STARTED_LNK=%%~nxL > C:\Windows\Temp\em.txt
    exit /b 0
  )
)
echo NOT_FOUND > C:\Windows\Temp\em.txt
'@
    [System.IO.File]::WriteAllText($mBat, $mCode, [System.Text.Encoding]::ASCII)
    foreach ($vn in @($act.ensureMacro)) {
        $vmx = $runMap[$vn]
        if (-not $vmx) { $report.errs += "ensureMacro:$vn=NOT_RUNNING"; continue }
        $r1 = Invoke-Vmrun "-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$vmx`" `"$mBat`" `"C:\Windows\Temp\em.bat`"" 10000
        if ($r1.ec -eq 0) {
            $r2 = Invoke-Vmrun "-T ws -gu Administrator -gp `"`" runProgramInGuest `"$vmx`" -activeWindow -interactive -noWait `"C:\Windows\System32\cmd.exe`" /c C:\Windows\Temp\em.bat" 10000
            Start-Sleep -Seconds 4
            $emLoc = Join-Path $tmpRoot "em_$($vn -replace '\s+','_').txt"
            Invoke-Vmrun "-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$vmx`" `"C:\Windows\Temp\em.txt`" `"$emLoc`"" 8000 | Out-Null
            $info = if (Test-Path $emLoc) { (Get-Content $emLoc -Raw).Trim() } else { "r2=$($r2.ec):$($r2.msg)" }
            $report.done += "ensureMacro:$vn($info)"
        } else {
            $report.errs += "ensureMacro:$vn=r1($($r1.ec))"
        }
    }
}

# 6. KICK_STUCK (kill hung ZLauncher/notepad/PB so macro cleanly relaunches)
if ($act.kickStuck) {
    foreach ($vn in @($act.kickStuck)) {
        $vmx = $runMap[$vn]
        if (-not $vmx) { $report.errs += "kickStuck:$vn=NOT_RUNNING"; continue }
        Kick-GuestPb $vmx $vn
        $report.done += "kickStuck:$vn"
    }
}

# 6B. FIX_ZLAUNCHER_LNK (copy Z-Launcher(ID).lnk -> ZLauncher.lnk, or create shortcut from ZLauncher.exe if none exists)
if ($act.fixZLauncherLnk) {
    $zlBat = Join-Path $tmpRoot "fzl.bat"
    $zlCode = @'
@echo off
del /f /q C:\Windows\Temp\fzl.txt >nul 2>&1
set "DESK=C:\Users\Administrator\Desktop"
if exist "%DESK%\ZLauncher.lnk" (
  echo ALREADY_EXISTS > C:\Windows\Temp\fzl.txt
  exit /b 0
)
for %%F in ("%DESK%\*Z-Launcher*.lnk" "%DESK%\*ZLauncher*.lnk" "C:\Users\Public\Desktop\*Z-Launcher*.lnk" "C:\Users\Public\Desktop\*ZLauncher*.lnk") do (
  if exist "%%~F" (
    copy /y "%%~F" "%DESK%\ZLauncher.lnk" >nul 2>&1
    if not errorlevel 1 (
      echo COPIED=%%~nxF^>ZLauncher.lnk > C:\Windows\Temp\fzl.txt
      exit /b 0
    )
  )
)
for %%E in ("C:\Zepetto\Z-Launcher(ID)\ZLauncher.exe" "C:\Zepetto\ZLauncher\ZLauncher.exe" "C:\Program Files (x86)\Zepetto\Z-Launcher(ID)\ZLauncher.exe" "C:\Program Files\Zepetto\Z-Launcher(ID)\ZLauncher.exe") do (
  if exist %%E (
    echo Set oWS = WScript.CreateObject("WScript.Shell") > C:\Windows\Temp\mkzl.vbs
    echo Set oLink = oWS.CreateShortcut("%DESK%\ZLauncher.lnk") >> C:\Windows\Temp\mkzl.vbs
    echo oLink.TargetPath = "%%~E" >> C:\Windows\Temp\mkzl.vbs
    echo oLink.WorkingDirectory = "%%~dpE" >> C:\Windows\Temp\mkzl.vbs
    echo oLink.Save >> C:\Windows\Temp\mkzl.vbs
    cscript //nologo C:\Windows\Temp\mkzl.vbs >nul 2>&1
    if exist "%DESK%\ZLauncher.lnk" (
      echo CREATED=%%~E > C:\Windows\Temp\fzl.txt
      exit /b 0
    )
  )
)
echo SOURCE_NOT_FOUND > C:\Windows\Temp\fzl.txt
exit /b 0
'@
    [System.IO.File]::WriteAllText($zlBat, $zlCode, [System.Text.Encoding]::ASCII)
    foreach ($vn in @($act.fixZLauncherLnk)) {
        $vmx = $runMap[$vn]
        if (-not $vmx) { $report.errs += "fixZLauncherLnk:$vn=NOT_RUNNING"; continue }
        $r1 = Invoke-Vmrun "-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$vmx`" `"$zlBat`" `"C:\Windows\Temp\fzl.bat`"" 10000
        if ($r1.ec -eq 0) {
            Invoke-Vmrun "-T ws -gu Administrator -gp `"`" runProgramInGuest `"$vmx`" `"C:\Windows\System32\cmd.exe`" /c C:\Windows\Temp\fzl.bat" 12000 | Out-Null
            $zlLoc = Join-Path $tmpRoot "fzl_$($vn -replace '\s+','_').txt"
            Invoke-Vmrun "-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$vmx`" `"C:\Windows\Temp\fzl.txt`" `"$zlLoc`"" 8000 | Out-Null
            $info = if (Test-Path $zlLoc) { (Get-Content $zlLoc -Raw).Trim() } else { "done" }
            $report.done += "fixZLauncherLnk:$vn($info)"
        } else {
            $report.errs += "fixZLauncherLnk:$vn=r1($($r1.ec))"
        }
    }
}

# 6C. RESTART_MACRO (force-kill paused/hung MacroRecorder.exe / message popup and relaunch in Session 1)
if ($act.restartMacro) {
    $rmBat = Join-Path $tmpRoot "rmc.bat"
    $rmCode = @'
@echo off
del /f /q C:\Windows\Temp\rmc.txt >nul 2>&1
taskkill /f /im MacroRecorder.exe /im _Single* /im wscript.exe /im cscript.exe >nul 2>&1
ping -n 3 127.0.0.1 >nul
if exist "C:\Users\Administrator\Desktop\_Single X-Code AIO.lnk" (
  start "" "C:\Users\Administrator\Desktop\_Single X-Code AIO.lnk"
  echo RESTARTED_LNK=_Single X-Code AIO.lnk > C:\Windows\Temp\rmc.txt
  exit /b 0
)
for %%P in ("C:\Program Files (x86)\Jitbit Macro Recorder\MacroRecorder.exe" "C:\Program Files\Jitbit Macro Recorder\MacroRecorder.exe" "C:\MacroRecorder\MacroRecorder.exe") do (
  if exist %%P (
    for %%M in ("C:\Users\Administrator\Documents\_Single X-Code AIO.mcr" "C:\Users\Administrator\Desktop\_Single X-Code AIO.mcr" "C:\Ssc\_Single X-Code AIO.mcr") do (
      if exist %%M (
        start "" %%P /a %%M
        echo RESTARTED=%%~P^|%%~M > C:\Windows\Temp\rmc.txt
        exit /b 0
      )
    )
    for %%M in ("C:\Users\Administrator\Desktop\*.mcr" "C:\Users\Administrator\Documents\*.mcr") do (
      if exist %%M (
        start "" %%P /a %%M
        echo RESTARTED_FALLBACK=%%~M > C:\Windows\Temp\rmc.txt
        exit /b 0
      )
    )
    start "" %%P
    echo RESTARTED_NOMCR > C:\Windows\Temp\rmc.txt
    exit /b 0
  )
)
echo NOT_FOUND > C:\Windows\Temp\rmc.txt
'@
    [System.IO.File]::WriteAllText($rmBat, $rmCode, [System.Text.Encoding]::ASCII)
    foreach ($vn in @($act.restartMacro)) {
        $vmx = $runMap[$vn]
        if (-not $vmx) { $report.errs += "restartMacro:$vn=NOT_RUNNING"; continue }
        $r1 = Invoke-Vmrun "-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$vmx`" `"$rmBat`" `"C:\Windows\Temp\rmc.bat`"" 10000
        if ($r1.ec -eq 0) {
            # NOTE: vmrun flags (-activeWindow -interactive -noWait) MUST come AFTER "$vmx"!
            $r2 = Invoke-Vmrun "-T ws -gu Administrator -gp `"`" runProgramInGuest `"$vmx`" -activeWindow -interactive -noWait `"C:\Windows\System32\cmd.exe`" /c C:\Windows\Temp\rmc.bat" 10000
            Start-Sleep -Seconds 5
            $rmLoc = Join-Path $tmpRoot "rmc_$($vn -replace '\s+','_').txt"
            Invoke-Vmrun "-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$vmx`" `"C:\Windows\Temp\rmc.txt`" `"$rmLoc`"" 8000 | Out-Null
            $info = if (Test-Path $rmLoc) { (Get-Content $rmLoc -Raw).Trim() } else { "r2=$($r2.ec):$($r2.msg)" }
            $report.done += "restartMacro:$vn($info)"
        } else {
            $report.errs += "restartMacro:$vn=r1($($r1.ec))"
        }
    }
}

# 7. START_VMS (start genuinely stopped VMs with GUI, staggered 8s)
if ($act.startVms) {
    $allVmx = @{}
    if (Test-Path $vmRoot) {
        foreach ($f in (Get-ChildItem -Path $vmRoot -Filter "*.vmx" -Recurse -Depth 2 -EA SilentlyContinue)) {
            $allVmx[$f.BaseName] = $f.FullName
        }
    }
    foreach ($vn in @($act.startVms)) {
        if ($runMap.ContainsKey($vn)) { $report.done += "startVm:$vn(already_on)"; continue }
        $vf = $allVmx[$vn]
        if (-not $vf) { $report.errs += "startVm:$vn=VMX_NOT_FOUND"; continue }
        # Clean orphan .lck/.vmss ONLY on genuinely stopped VMs (common after power outage!)
        $vDir = Split-Path -Parent $vf
        if ($vDir -and (Test-Path -LiteralPath $vDir)) {
            foreach ($lf in @(Get-ChildItem -LiteralPath $vDir -Force -EA SilentlyContinue | Where-Object { $_.Name -match '(?i)\.(lck|vmss)$' })) {
                Remove-Item -LiteralPath $lf.FullName -Recurse -Force -EA SilentlyContinue
            }
        }
        $r = Invoke-Vmrun "-T ws start `"$vf`" gui" 25000
        if ($r.ec -eq 0) {
            $report.done += "startVm:$vn(started_gui)"
            Start-Sleep -Seconds 8
        } else {
            $report.errs += "startVm:$vn=ec($($r.ec)):$($r.msg)"
        }
    }
}

# 8. STOP_VMS (stop excess/colliding VMs cleanly without deleting any account data!)
if ($act.stopVms) {
    foreach ($vn in @($act.stopVms)) {
        $vmx = $runMap[$vn]
        if (-not $vmx) { $report.done += "stopVm:$vn(already_off)"; continue }
        $r = Invoke-Vmrun "-T ws stop `"$vmx`" soft" 15000
        if ($r.ec -ne 0) {
            $r = Invoke-Vmrun "-T ws stop `"$vmx`" hard" 15000
        }
        if ($r.ec -eq 0) {
            $report.done += "stopVm:$vn(stopped)"
            Start-Sleep -Seconds 2
        } else {
            $report.errs += "stopVm:$vn=ec($($r.ec)):$($r.msg)"
        }
    }
}

Remove-Item $tmpRoot -Recurse -Force -EA SilentlyContinue
Write-Output ("FIX_JSON:" + ($report | ConvertTo-Json -Compress -Depth 4))
