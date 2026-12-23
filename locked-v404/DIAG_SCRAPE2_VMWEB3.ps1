$ErrorActionPreference = 'Continue'
Write-Output "=== DIAG_SCRAPE2_VMWEB3 v2 START ($(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')) ==="

$vmrun = "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe"
if (-not (Test-Path $vmrun)) { $vmrun = "C:\Program Files\VMware\VMware Workstation\vmrun.exe" }

function Invoke-Vmrun([string]$argStr, [int]$timeoutMs = 20000) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $vmrun
    $psi.Arguments = $argStr
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $p = [System.Diagnostics.Process]::Start($psi)
    $out = $p.StandardOutput.ReadToEnd()
    $err = $p.StandardError.ReadToEnd()
    if (-not $p.WaitForExit($timeoutMs)) {
        try { $p.Kill() } catch {}
        return "[TIMEOUT] $out $err"
    }
    $combined = ($out + "`n" + $err).Trim()
    return $combined
}

$running = Invoke-Vmrun "-T ws list"
$vmWeb3 = ($running -split "`r?`n" | Where-Object { $_ -match 'VM WEB 3\.vmx$' } | Select-Object -First 1)
if (-not $vmWeb3) { $vmWeb3 = ($running -split "`r?`n" | Where-Object { $_ -match 'VM WEB.*\.vmx$' } | Select-Object -First 1) }
if (-not $vmWeb3) { Write-Output "[INFO] Tidak ada VM WEB menyala."; exit 0 }
$vmWeb3 = $vmWeb3.Trim()
Write-Output "Target VM WEB (READ-ONLY): $vmWeb3"

Write-Output "=== [1] Guest processes ==="
Write-Output (Invoke-Vmrun ('-T ws -gu Administrator -gp "" listProcessesInGuest "' + $vmWeb3 + '"'))

foreach ($gDir in @("C:\\", "C:\ID", "C:\Ssc", "C:\Users\Administrator\Desktop")) {
    Write-Output "=== [2] Guest dir: $gDir ==="
    Write-Output (Invoke-Vmrun ('-T ws -gu Administrator -gp "" listDirectoryInGuest "' + $vmWeb3 + '" "' + $gDir + '"'))
}

$tmpDir = Join-Path ([System.IO.Path]::GetFullPath($env:TEMP)) ("diag_vmweb3_" + [Guid]::NewGuid().ToString("N").Substring(0,8))
New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null

try {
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
        $o = Invoke-Vmrun ('-T ws -gu Administrator -gp "" copyFileFromGuestToHost "' + $vmWeb3 + '" "' + $fp.g + '" "' + $dst + '"')
        if (Test-Path $dst) {
            $fi = Get-Item -LiteralPath $dst
            Write-Output "[PULLED] $($fp.g) -> $($fi.Length) bytes"
        } else {
            Write-Output "[MISS] $($fp.g): $o"
        }
    }

    $vmExeLocal = Join-Path $tmpDir "VMQueueAgent.exe"
    if (Test-Path $vmExeLocal) {
        $shVm = (Get-FileHash -LiteralPath $vmExeLocal -Algorithm SHA256).Hash.ToLower()
        Write-Output "=== [3] Guest VMQueueAgent.exe SHA256=$shVm ==="
    }

    $logLocal = Join-Path $tmpDir "agent.log"
    if (Test-Path $logLocal) {
        Write-Output "=== [4] Guest agent.log (last 100 lines) ==="
        Get-Content -LiteralPath $logLocal -Tail 100 | ForEach-Object { Write-Output $_ }
    }

    $cfgLocal = Join-Path $tmpDir "vm_config.ini"
    if (Test-Path $cfgLocal) {
        Write-Output "=== [5] Guest VMQueueAgent\config.ini ==="
        Get-Content -LiteralPath $cfgLocal | ForEach-Object { Write-Output $_ }
    }

    $xlsxLocal = Join-Path $tmpDir "id_PB.xlsx"
    if (Test-Path $xlsxLocal) {
        Write-Output "=== [6] Inspecting id_PB.xlsx raw XML ==="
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

    # Guest read-only probe: Desktop shortcuts, ClearType, Excel Reg/Resiliency, ChP-CNP path & contents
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
reg query "HKCU\Software\Microsoft\Office\12.0\Excel\Resiliency" /s 2^>nul
reg query "HKCU\Software\Microsoft\Office\14.0\Excel\Resiliency" /s 2^>nul
reg query "HKCU\Software\Microsoft\Office\15.0\Excel\Resiliency" /s 2^>nul
reg query "HKCU\Software\Microsoft\Office\16.0\Excel\Resiliency" /s 2^>nul
reg query "HKCU\Software\Microsoft\Office\12.0\Excel\Options" 2^>nul
reg query "HKCU\Software\Microsoft\Office\14.0\Excel\Options" 2^>nul
reg query "HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\excel.exe" 2^>nul
echo === SCREEN RES ===
wmic path Win32_VideoController get CurrentHorizontalResolution,CurrentVerticalResolution 2^>nul
echo === SHORTCUT TARGETS ===
cscript //nologo C:\Windows\Temp\lnk_read.vbs 2^>nul
) > "$probeOutGuest" 2>&1
exit /b 0
"@
    $lnkVbs = Join-Path $tmpDir "lnk_read.vbs"
    $vbsBody = @"
Set sh = CreateObject("WScript.Shell")
Set fso = CreateObject("Scripting.FileSystemObject")
For Each f In fso.GetFolder("C:\Users\Administrator\Desktop").Files
  If LCase(fso.GetExtensionName(f.Name)) = "lnk" Then
    Set l = sh.CreateShortcut(f.Path)
    WScript.Echo f.Name & " => " & l.TargetPath & " | " & l.Arguments
  Else
    WScript.Echo f.Name & " (size=" & f.Size & ")"
  End If
Next
"@
    [System.IO.File]::WriteAllText($probeBat, $batBody, [System.Text.Encoding]::ASCII)
    [System.IO.File]::WriteAllText($lnkVbs, $vbsBody, [System.Text.Encoding]::ASCII)
    Invoke-Vmrun ('-T ws -gu Administrator -gp "" copyFileFromHostToGuest "' + $vmWeb3 + '" "' + $lnkVbs + '" "C:\Windows\Temp\lnk_read.vbs"') | Out-Null
    Invoke-Vmrun ('-T ws -gu Administrator -gp "" copyFileFromHostToGuest "' + $vmWeb3 + '" "' + $probeBat + '" "C:\Windows\Temp\probe_ro.bat"') | Out-Null
    Invoke-Vmrun ('-T ws -gu Administrator -gp "" runProgramInGuest "' + $vmWeb3 + '" "C:\Windows\Temp\probe_ro.bat"') 30000 | Out-Null
    $probeOutLocal = Join-Path $tmpDir "probe_ro_out.txt"
    Invoke-Vmrun ('-T ws -gu Administrator -gp "" copyFileFromGuestToHost "' + $vmWeb3 + '" "' + $probeOutGuest + '" "' + $probeOutLocal + '"') | Out-Null
    if (Test-Path $probeOutLocal) {
        Write-Output "=== [7] Guest Read-Only Probe Output ==="
        Get-Content -LiteralPath $probeOutLocal | ForEach-Object { Write-Output $_ }
    }

    # Check if ChP-CNP.mcr is on Desktop or in Shared Documents on Host!
    $mcrHostCands = @(
        "C:\Users\BC 3\Documents\ChP-CNP.mcr",
        "C:\Users\BC 3\Documents\ChP-CNP (3).mcr"
    )
    $mcrPulled = $false
    foreach ($mcrGuest in @("C:\Users\Administrator\Desktop\ChP-CNP.mcr", "C:\Users\Administrator\Desktop\ChP-CNP (3).mcr")) {
        $mcrLocal = Join-Path $tmpDir "ChP_guest.mcr"
        Invoke-Vmrun ('-T ws -gu Administrator -gp "" copyFileFromGuestToHost "' + $vmWeb3 + '" "' + $mcrGuest + '" "' + $mcrLocal + '"') | Out-Null
        if (Test-Path $mcrLocal) {
            Write-Output "=== [8] Pulled Guest Macro: $mcrGuest ==="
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
            $mcrPulled = $true
            break
        }
    }
    if (-not $mcrPulled) {
        Write-Output "=== [8] Checking Host Documents for ChP-CNP* ==="
        Get-ChildItem "C:\Users\BC 3\Documents" -Filter "*ChP*" -ErrorAction SilentlyContinue | ForEach-Object { Write-Output "  $($_.FullName) ($($_.Length) B)" }
    }
} finally {
    Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
}
Write-Output "=== DIAG_SCRAPE2_VMWEB3 v2 END ==="
