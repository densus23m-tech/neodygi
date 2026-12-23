$ErrorActionPreference = 'Continue'
Write-Output "=== DIAG_SCRAPE2_VMWEB3 START ($(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')) ==="

$vmrun = "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe"
if (-not (Test-Path $vmrun)) { $vmrun = "C:\Program Files\VMware\VMware Workstation\vmrun.exe" }

# Locate VMwareBot root on PC SCRAPE 2
$botRoots = @(
    "C:\Users\BC 3\Documents\VMwareBot",
    (Join-Path ([Environment]::GetFolderPath('MyDocuments')) "VMwareBot")
)
$botRoot = $botRoots | Where-Object { Test-Path $_ } | Select-Object -First 1
Write-Output "BotRoot: $botRoot"

if ($botRoot) {
    $hostLog = Join-Path $botRoot "Host\bridge.log"
    if (Test-Path $hostLog) {
        Write-Output "=== [1] Host\bridge.log (Scrape / WEB-191204 / 19:11-19:16) ==="
        $lines = Get-Content -LiteralPath $hostLog -ErrorAction SilentlyContinue
        $matched = $lines | Where-Object { $_ -match '19:1[12345]|WEB-191204|Scrape|Auto-Shutdown|VM WEB' } | Select-Object -Last 80
        $matched | ForEach-Object { Write-Output $_ }
    }
    $hostVmExe = Join-Path $botRoot "VM\VMQueueAgent.exe"
    if (Test-Path $hostVmExe) {
        $fi = Get-Item -LiteralPath $hostVmExe
        $sh = (Get-FileHash -LiteralPath $hostVmExe -Algorithm SHA256).Hash.ToLower()
        Write-Output "=== [2] Host VM\VMQueueAgent.exe: Size=$($fi.Length) LastWrite=$($fi.LastWriteTime) SHA256=$sh ==="
    }
    $qDir = Join-Path $botRoot "queue"
    foreach ($sub in @("scrape_cmds", "scrape_results")) {
        $sd = Join-Path $qDir $sub
        if (Test-Path $sd) {
            $items = Get-ChildItem -LiteralPath $sd -ErrorAction SilentlyContinue | Select-Object Name, Length, LastWriteTime
            Write-Output "Queue\$sub ($($items.Count) items):"
            $items | ForEach-Object { Write-Output "  $($_.Name) ($($_.Length) B, $($_.LastWriteTime))" }
        }
    }
}

# Find VM WEB 3 vmx from running list
$running = & $vmrun -T ws list 2>&1
Write-Output "=== [3] vmrun list ==="
$running | ForEach-Object { Write-Output "  $_" }

$vmWeb3 = $running | Where-Object { $_ -match 'VM WEB 3\.vmx$' } | Select-Object -First 1
if (-not $vmWeb3) {
    Write-Output "[WARN] VM WEB 3 tidak sedang menyala! Mencari VM WEB apapun yang menyala..."
    $vmWeb3 = $running | Where-Object { $_ -match 'VM WEB.*\.vmx$' } | Select-Object -First 1
}
if (-not $vmWeb3) {
    Write-Output "[INFO] Tidak ada VM WEB yang menyala saat ini."
    exit 0
}
$vmWeb3 = $vmWeb3.Trim()
Write-Output "Target VM WEB (READ-ONLY): $vmWeb3"

# Check VMX MAC
$vmxContent = Get-Content -LiteralPath $vmWeb3 -ErrorAction SilentlyContinue
$macLines = $vmxContent | Where-Object { $_ -match 'displayName|ethernet0\.(generated)?[Aa]ddress|sharedFolder' }
Write-Output "=== [4] VM WEB 3 .vmx keys ==="
$macLines | ForEach-Object { Write-Output "  $_" }

# Guest processes & directories
Write-Output "=== [5] Guest processes ==="
(& $vmrun -T ws -gu Administrator -gp "" listProcessesInGuest "$vmWeb3" 2>&1) | ForEach-Object { Write-Output "  $_" }

foreach ($gDir in @("C:\\", "C:\ID", "C:\Ssc", "C:\Users\Administrator\Desktop")) {
    Write-Output "=== [6] Guest dir: $gDir ==="
    (& $vmrun -T ws -gu Administrator -gp "" listDirectoryInGuest "$vmWeb3" "$gDir" 2>&1) | ForEach-Object { Write-Output "  $_" }
}

$tmpDir = Join-Path ([System.IO.Path]::GetFullPath($env:TEMP)) ("diag_vmweb3_" + [Guid]::NewGuid().ToString("N").Substring(0,8))
New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null

try {
    # Copy VMQueueAgent.exe, agent.log, config.ini, id_PB.xlsx
    $filesToPull = @(
        @{ g = "C:\VMQueueAgent\VMQueueAgent.exe"; l = "VMQueueAgent.exe" },
        @{ g = "C:\VMQueueAgent\agent.log"; l = "agent.log" },
        @{ g = "C:\VMQueueAgent\config.ini"; l = "vm_config.ini" },
        @{ g = "C:\VMQueueAgent\last_scrape_cmd.txt"; l = "last_scrape_cmd.txt" },
        @{ g = "C:\VMQueueAgent\active_scrape_job.ini"; l = "active_scrape_job.ini" },
        @{ g = "C:\ID\id_PB.xlsx"; l = "id_PB.xlsx" }
    )
    foreach ($fp in $filesToPull) {
        $dst = Join-Path $tmpDir $fp.l
        $o = & $vmrun -T ws -gu Administrator -gp "" copyFileFromGuestToHost "$vmWeb3" "$($fp.g)" "$dst" 2>&1
        if (Test-Path $dst) {
            $fi = Get-Item -LiteralPath $dst
            Write-Output "[PULLED] $($fp.g) -> $($fi.Length) bytes"
        } else {
            Write-Output "[MISS] $($fp.g): $($o -join ' ')"
        }
    }

    $vmExeLocal = Join-Path $tmpDir "VMQueueAgent.exe"
    if (Test-Path $vmExeLocal) {
        $shVm = (Get-FileHash -LiteralPath $vmExeLocal -Algorithm SHA256).Hash.ToLower()
        Write-Output "=== [7] Guest VMQueueAgent.exe SHA256=$shVm ==="
    }

    $logLocal = Join-Path $tmpDir "agent.log"
    if (Test-Path $logLocal) {
        Write-Output "=== [8] Guest agent.log (last 120 lines) ==="
        Get-Content -LiteralPath $logLocal -Tail 120 | ForEach-Object { Write-Output $_ }
    }

    $cfgLocal = Join-Path $tmpDir "vm_config.ini"
    if (Test-Path $cfgLocal) {
        Write-Output "=== [9] Guest VMQueueAgent\config.ini ==="
        Get-Content -LiteralPath $cfgLocal | ForEach-Object { Write-Output $_ }
    }

    $xlsxLocal = Join-Path $tmpDir "id_PB.xlsx"
    if (Test-Path $xlsxLocal) {
        Write-Output "=== [10] Inspecting id_PB.xlsx raw XML ==="
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        $zip = [System.IO.Compression.ZipFile]::OpenRead($xlsxLocal)
        try {
            foreach ($entryName in @("xl/workbook.xml", "xl/sharedStrings.xml", "xl/styles.xml", "xl/worksheets/sheet1.xml")) {
                $e = $zip.GetEntry($entryName)
                if ($e) {
                    $sr = New-Object System.IO.StreamReader($e.Open())
                    $txt = $sr.ReadToEnd()
                    $sr.Dispose()
                    Write-Output "--- $entryName (len=$($txt.Length)) ---"
                    if ($txt.Length -gt 3500) {
                        Write-Output ($txt.Substring(0, 3500) + " ...[TRUNCATED]")
                    } else {
                        Write-Output $txt
                    }
                }
            }
        } finally {
            $zip.Dispose()
        }
    }

    # Run read-only guest probe for Desktop shortcuts, Excel registry, ClearType, resolution, and actual ChP-CNP.mcr path!
    $probeBat = Join-Path $tmpDir "probe_ro.bat"
    $probeOutGuest = "C:\Windows\Temp\probe_ro_out.txt"
    $batBody = @"
@echo off
(
echo === DESKTOP DIR ===
dir "C:\Users\Administrator\Desktop"
echo === SHARED DOCS ===
dir "Z:\Documents" 2^>nul
echo === CLEARTYPE REG ===
reg query "HKCU\Control Panel\Desktop" /v FontSmoothing
reg query "HKCU\Control Panel\Desktop" /v FontSmoothingType
reg query "HKCU\Control Panel\Desktop" /v FontSmoothingGamma
echo === EXCEL REG ===
reg query "HKCU\Software\Microsoft\Office" /s /v Resiliency 2^>nul
reg query "HKCU\Software\Microsoft\Office\12.0\Excel\Resiliency" /s 2^>nul
reg query "HKCU\Software\Microsoft\Office\14.0\Excel\Resiliency" /s 2^>nul
reg query "HKCU\Software\Microsoft\Office\15.0\Excel\Resiliency" /s 2^>nul
reg query "HKCU\Software\Microsoft\Office\16.0\Excel\Resiliency" /s 2^>nul
reg query "HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\excel.exe" 2^>nul
reg query "HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\EXCEL.EXE" 2^>nul
echo === SCREEN RES ===
wmic path Win32_VideoController get CurrentHorizontalResolution,CurrentVerticalResolution 2^>nul
echo === CHP-CNP SHORTCUT TARGET ===
powershell -NoProfile -Command "`$sh=New-Object -ComObject WScript.Shell; Get-ChildItem 'C:\Users\Administrator\Desktop\*.lnk' | ForEach-Object { `$l=`$sh.CreateShortcut(`$_.FullName); Write-Output (`$_.Name + ' => ' + `$l.TargetPath + ' | ' + `$l.Arguments) }" 2^>nul
echo === FIND CHP-CNP MCR ===
for %%F in ("C:\Users\Administrator\Desktop\*ChP*" "Z:\Documents\*ChP*" "C:\*ChP*") do if exist "%%~F" echo FOUND: %%~F (%%~zF bytes)
) > "$probeOutGuest" 2>&1
exit /b 0
"@
    [System.IO.File]::WriteAllText($probeBat, $batBody, [System.Text.Encoding]::ASCII)
    & $vmrun -T ws -gu Administrator -gp "" copyFileFromHostToGuest "$vmWeb3" "$probeBat" "C:\Windows\Temp\probe_ro.bat" 2>&1 | Out-Null
    & $vmrun -T ws -gu Administrator -gp "" runProgramInGuest "$vmWeb3" "C:\Windows\Temp\probe_ro.bat" 2>&1 | Out-Null
    $probeOutLocal = Join-Path $tmpDir "probe_ro_out.txt"
    & $vmrun -T ws -gu Administrator -gp "" copyFileFromGuestToHost "$vmWeb3" "$probeOutGuest" "$probeOutLocal" 2>&1 | Out-Null
    if (Test-Path $probeOutLocal) {
        Write-Output "=== [11] Guest Read-Only Probe Output ==="
        Get-Content -LiteralPath $probeOutLocal | ForEach-Object { Write-Output $_ }
    }

    # Try pulling ChP-CNP.mcr from Desktop or Z:\Documents
    foreach ($mcrCand in @("C:\Users\Administrator\Desktop\ChP-CNP.mcr", "C:\Users\Administrator\Desktop\ChP-CNP (3).mcr")) {
        $mcrLocal = Join-Path $tmpDir "ChP_guest.mcr"
        & $vmrun -T ws -gu Administrator -gp "" copyFileFromGuestToHost "$vmWeb3" "$mcrCand" "$mcrLocal" 2>&1 | Out-Null
        if (Test-Path $mcrLocal) {
            Write-Output "=== [12] Pulled Guest Macro: $mcrCand ==="
            $mlines = Get-Content -LiteralPath $mcrLocal
            Write-Output "Total lines: $($mlines.Count)"
            Write-Output "--- Lines 1..25 ---"
            $mlines | Select-Object -First 25 | ForEach-Object { Write-Output $_ }
            Write-Output "--- ExcelWindow context ---"
            for ($i = 0; $i -lt $mlines.Count; $i++) {
                if ($mlines[$i] -match 'LABEL : ExcelWindow') {
                    $mlines[$i..([Math]::Min($i+15, $mlines.Count-1))] | ForEach-Object { Write-Output $_ }
                }
            }
            break
        }
    }
} finally {
    Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
}
Write-Output "=== DIAG_SCRAPE2_VMWEB3 END ==="
