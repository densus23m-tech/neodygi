$ErrorActionPreference = "Continue"
[Console]::WriteLine("=== DIAG_JASLOG2_DETAIL v1.0 START ($(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')) ===")

$docsDir = [Environment]::GetFolderPath("MyDocuments")

# 1. Read Stop_PB.bat
$stopBat = Join-Path $docsDir "Stop_PB.bat"
if (Test-Path -LiteralPath $stopBat) {
    [Console]::WriteLine("--- [1] Documents\Stop_PB.bat ---")
    Get-Content -LiteralPath $stopBat | ForEach-Object { [Console]::WriteLine("  $_") }
}

# 2. Inspect _Single X-Code AIO.mcr on PC JASLOG 2 around C:\Ssc\RUN and 0_KelarID / 0_ResetNP
$mcrPath = Join-Path $docsDir "_Single X-Code AIO.mcr"
if (Test-Path -LiteralPath $mcrPath) {
    [Console]::WriteLine("--- [2] _Single X-Code AIO.mcr lines around C:\Ssc\RUN & 0_KelarID ---")
    $allLines = [System.IO.File]::ReadAllLines($mcrPath)
    [Console]::WriteLine("  Total lines: $($allLines.Length)")
    for ($i = 0; $i -lt [Math]::Min(25, $allLines.Length); $i++) {
        [Console]::WriteLine("  L$($i+1): $($allLines[$i])")
    }
    for ($i = 0; $i -lt $allLines.Length; $i++) {
        if ($allLines[$i] -match '(?i)IF FILE EXISTS : C:\\Ssc\\RUN') {
            [Console]::WriteLine("  --- Match at L$($i+1) ---")
            $from = [Math]::Max(0, $i - 2)
            $to   = [Math]::Min($allLines.Length - 1, $i + 85)
            for ($j = $from; $j -le $to; $j++) {
                [Console]::WriteLine("  L$($j+1): $($allLines[$j])")
            }
            break
        }
    }
}

# 3. Resolve vmrun & get 24 running VMs
$vmrun = "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe"
if (-not (Test-Path -LiteralPath $vmrun)) { $vmrun = "C:\Program Files\VMware\VMware Workstation\vmrun.exe" }

function Invoke-Vmrun([string]$argStr, [int]$timeoutMs = 12000) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $vmrun
    $psi.Arguments = $argStr
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $p = [System.Diagnostics.Process]::Start($psi)
    $tOut = $p.StandardOutput.ReadToEndAsync()
    $tErr = $p.StandardError.ReadToEndAsync()
    if (-not $p.WaitForExit($timeoutMs)) {
        try { $p.Kill() } catch {}
        return [PSCustomObject]@{ ExitCode = -999; Out = "[TIMEOUT]" }
    }
    return [PSCustomObject]@{ ExitCode = $p.ExitCode; Out = (($tOut.GetAwaiter().GetResult()) + "`n" + ($tErr.GetAwaiter().GetResult())).Trim() }
}

$listRes = Invoke-Vmrun "-T ws list" 12000
$running = @($listRes.Out -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ -match '\.vmx$' } | Sort-Object {
    $bn = [System.IO.Path]::GetFileNameWithoutExtension($_)
    if ($bn -match '(\d+)') { [int]$Matches[1] } else { 9999 }
})
[Console]::WriteLine("--- [3] C:\\ Root Files on all $($running.Count) running VMs ---")

$skipNames = @("Windows","Users","Program Files","Program Files (x86)","ProgramData","PerfLogs","Recovery","System Volume Information","$Recycle.Bin","ID","Ssc","VBS","VMQueueAgent","Zepetto","Documents and Settings","MSOCache","Config.Msi","pagefile.sys","hiberfil.sys","bootmgr","BOOTSECT.BAK","autoexec.bat","config.sys","IO.SYS","MSDOS.SYS")
foreach ($vp in $running) {
    $bn = [System.IO.Path]::GetFileNameWithoutExtension($vp)
    $cRes = Invoke-Vmrun ('-T ws -gu Administrator -gp "" listDirectoryInGuest "' + $vp + '" "C:\\"') 10000
    $interesting = @()
    foreach ($ln in ($cRes.Out -split "`r?`n")) {
        $t = $ln.Trim()
        if ($t -and $t -notmatch '^Directory list:' -and $t -notmatch '^Error:' -and ($skipNames -notcontains $t)) {
            $interesting += $t
        }
    }
    [Console]::WriteLine("  $bn => C:\ [$($interesting -join ' | ')]")
}

# 4. Inspect Jitbit registry & file association on VM 1
if ($running.Count -gt 0) {
    $vm1 = $running[0]
    $tmpDir = Join-Path $env:TEMP ("diag_jl2_reg_" + [Guid]::NewGuid().ToString("N").Substring(0,6))
    New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null
    $batHost = Join-Path $tmpDir "regcheck.bat"
    $outHost = Join-Path $tmpDir "regout.txt"
    $batTxt = @"
@echo off
(
echo === ASSOC .mcr ===
assoc .mcr
ftype MacroRecorderFile
echo === REG HKCR .mcr ===
reg query "HKCR\.mcr" /s
echo === REG HKCU Jitbit ===
reg query "HKCU\Software\Jitbit" /s
echo === REG HKCU MacroRecorder ===
reg query "HKCU\Software\MacroRecorder" /s
echo === C:\VBS\StopPB.vbs ===
type "C:\VBS\StopPB.vbs"
echo.
echo === Desktop Stop_PB.bat ===
type "C:\Users\Administrator\Desktop\Stop_PB.bat"
echo.
) > C:\Windows\Temp\jl2_reg.txt 2>&1
"@
    [System.IO.File]::WriteAllText($batHost, $batTxt, [System.Text.Encoding]::ASCII)
    $null = Invoke-Vmrun ('-T ws -gu Administrator -gp "" copyFileFromHostToGuest "' + $vm1 + '" "' + $batHost + '" "C:\Windows\Temp\jl2_reg.bat"') 10000
    $null = Invoke-Vmrun ('-T ws -gu Administrator -gp "" runProgramInGuest "' + $vm1 + '" "C:\Windows\System32\cmd.exe" /c C:\Windows\Temp\jl2_reg.bat') 15000
    $null = Invoke-Vmrun ('-T ws -gu Administrator -gp "" copyFileFromGuestToHost "' + $vm1 + '" "C:\Windows\Temp\jl2_reg.txt" "' + $outHost + '"') 10000
    $null = Invoke-Vmrun ('-T ws -gu Administrator -gp "" deleteFileInGuest "' + $vm1 + '" "C:\Windows\Temp\jl2_reg.bat"') 8000
    $null = Invoke-Vmrun ('-T ws -gu Administrator -gp "" deleteFileInGuest "' + $vm1 + '" "C:\Windows\Temp\jl2_reg.txt"') 8000
    if (Test-Path -LiteralPath $outHost) {
        [Console]::WriteLine("--- [4] VM 1 Registry, Assoc & Stop_PB ---")
        Get-Content -LiteralPath $outHost | Select-Object -First 120 | ForEach-Object { [Console]::WriteLine("  $_") }
    }
    try { Remove-Item -LiteralPath $tmpDir -Recurse -Force -EA SilentlyContinue } catch {}
}

[Console]::WriteLine("=== DIAG_JASLOG2_DETAIL END ===")
exit 0
