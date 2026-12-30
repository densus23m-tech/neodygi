<#
.SYNOPSIS
    FIX_MACRO_EXACT.ps1 — Detects exact MacroRecorder.exe path + .mcr from a healthy sibling VM on the same host and launches it in target VM.
#>
param([string]$TargetVm = "VM 13")
$ErrorActionPreference = "SilentlyContinue"
$vmrun = "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe"
$tmp = "C:\Windows\Temp\fmac_" + (Get-Date -Format "HHmmss")
New-Item -ItemType Directory -Path $tmp -Force | Out-Null

function RunV([string]$a, [int]$ms = 10000) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $vmrun; $psi.Arguments = $a
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $p = [System.Diagnostics.Process]::Start($psi)
    $ot = $p.StandardOutput.ReadToEndAsync(); $et = $p.StandardError.ReadToEndAsync()
    $ok = $p.WaitForExit($ms)
    if (-not $ok) { try { $p.Kill() } catch {} }
    $ec = if ($ok) { $p.ExitCode } else { -99 }
    $msg = if ($ok) { ($ot.GetAwaiter().GetResult() + "`n" + $et.GetAwaiter().GetResult()).Trim() } else { "TIMEOUT" }
    try { $p.Dispose() } catch {}
    return [PSCustomObject]@{ ec = $ec; msg = $msg }
}

$lr = RunV "list" 10000
$map = @{}
foreach ($l in ($lr.msg -split "`r?`n")) {
    $t = $l.Trim()
    if ($t -match '\.vmx$' -and (Test-Path -LiteralPath $t)) { $map[[System.IO.Path]::GetFileNameWithoutExtension($t)] = $t }
}
$sib = $map["VM 1"]; if (-not $sib) { $sib = ($map.Values | Select-Object -First 1) }
$tgt = $map[$TargetVm]
if (-not $tgt) { Write-Output "ERR:Target $TargetVm not running"; exit 0 }

# Discover exact command line on sibling VM 1
$qBat = Join-Path $tmp "q.bat"
[System.IO.File]::WriteAllText($qBat, "@echo off`r`nfor /f `"tokens=*`" %%A in ('wmic process where `"name='MacroRecorder.exe'`" get CommandLine /value ^| findstr /i `"CommandLine=`"') do echo %%A > C:\Windows\Temp\mcmd.txt`r`n", [System.Text.Encoding]::ASCII)
RunV "-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$sib`" `"$qBat`" `"C:\Windows\Temp\q.bat`"" 8000 | Out-Null
RunV "-T ws -gu Administrator -gp `"`" runProgramInGuest `"$sib`" `"C:\Windows\System32\cmd.exe`" /c C:\Windows\Temp\q.bat" 10000 | Out-Null
$mLoc = Join-Path $tmp "mcmd.txt"
RunV "-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$sib`" `"C:\Windows\Temp\mcmd.txt`" `"$mLoc`"" 8000 | Out-Null
$cmdLine = ""
if (Test-Path $mLoc) {
    $raw = (Get-Content $mLoc -Raw) -replace "`0", ""
    if ($raw -match 'CommandLine=(.+)') { $cmdLine = $Matches[1].Trim() }
}
Write-Output "SIBLING_CMD=$cmdLine"
if ($cmdLine) {
    $rBat = Join-Path $tmp "runm.bat"
    $code = "@echo off`r`nstart `"`" $cmdLine`r`n"
    [System.IO.File]::WriteAllText($rBat, $code, [System.Text.Encoding]::ASCII)
    RunV "-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$tgt`" `"$rBat`" `"C:\Windows\Temp\runm.bat`"" 8000 | Out-Null
    RunV "-T ws -gu Administrator -gp `"`" runProgramInGuest -interactive -nowait `"$tgt`" `"C:\Windows\System32\cmd.exe`" /c C:\Windows\Temp\runm.bat" 10000 | Out-Null
    Start-Sleep -Seconds 4
    # Verify running
    $vBat = Join-Path $tmp "v.bat"
    [System.IO.File]::WriteAllText($vBat, "@echo off`r`ntasklist /nh /fo csv | findstr /i `"MacroRecorder PointBlank`" > C:\Windows\Temp\vmac.txt`r`n", [System.Text.Encoding]::ASCII)
    RunV "-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$tgt`" `"$vBat`" `"C:\Windows\Temp\v.bat`"" 8000 | Out-Null
    RunV "-T ws -gu Administrator -gp `"`" runProgramInGuest `"$tgt`" `"C:\Windows\System32\cmd.exe`" /c C:\Windows\Temp\v.bat" 8000 | Out-Null
    $vLoc = Join-Path $tmp "vmac.txt"
    RunV "-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$tgt`" `"C:\Windows\Temp\vmac.txt`" `"$vLoc`"" 8000 | Out-Null
    Write-Output "VERIFY_$TargetVm=$((Get-Content $vLoc -Raw) -replace '\r?\n',' | ')"
}
Remove-Item $tmp -Recurse -Force -EA SilentlyContinue
