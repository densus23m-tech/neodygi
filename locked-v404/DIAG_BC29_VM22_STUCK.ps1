<#
.SYNOPSIS
    DIAG_BC29_VM22_STUCK.ps1 — 100% Read-Only check of VM 22 (stuck Shutting down / blue screen) & HostSheetBridge v4.1.35 bridge.log on PC BC 29.
#>
$ErrorActionPreference = "Continue"
function Log([string]$m) { [Console]::WriteLine($m) }

$docsDir = [Environment]::GetFolderPath("MyDocuments")
$hostDir = Join-Path $docsDir "VMwareBot\Host"
$vm22Vmx = Join-Path $docsDir "Virtual Machines\VM 22\VM 22.vmx"
$vmrun = "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe"
if (-not (Test-Path $vmrun)) { $vmrun = "C:\Program Files\VMware\VMware Workstation\vmrun.exe" }

Log "=== DIAG_BC29_VM22_STUCK @ $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') ==="

Log "`n--- [1] bridge.log SINCE 19:32 ---"
$bLog = Join-Path $hostDir "bridge.log"
if (Test-Path $bLog) {
    $lines = @(Get-Content -LiteralPath $bLog -EA SilentlyContinue | Where-Object { $_ -match '^\[2026-12-29 19:(3[2-9]|4\d|5\d)' })
    Log "  Matched lines: $($lines.Count)"
    foreach ($l in ($lines | Select-Object -Last 80)) { Log "  $l" }
}

Log "`n--- [2] auto_recover_state.json ---"
$stFile = Join-Path $hostDir "auto_recover_state.json"
if (Test-Path $stFile) { Log "  $(Get-Content $stFile -Raw)" } else { Log "  (tidak ada)" }

Log "`n--- [3] TEST vmrun listProcessesInGuest ON VM 22 (10s timeout) ---"
if (Test-Path $vm22Vmx) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $vmrun
    $psi.Arguments = "-T ws -gu Administrator -gp `"`" listProcessesInGuest `"$vm22Vmx`""
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $p = [System.Diagnostics.Process]::Start($psi)
    $tO = $p.StandardOutput.ReadToEndAsync(); $tE = $p.StandardError.ReadToEndAsync()
    $ex = $p.WaitForExit(10000)
    $sw.Stop()
    if (-not $ex) { try { $p.Kill() } catch {} }
    $out = if ($ex) { ($tO.GetAwaiter().GetResult() + " " + $tE.GetAwaiter().GetResult()).Trim() } else { "TIMEOUT_10S" }
    $ec = if ($ex) { $p.ExitCode } else { -99 }
    Log "  ExitCode=$ec | Elapsed=$($sw.ElapsedMilliseconds)ms"
    foreach ($ol in ($out -split "`r?`n" | Select-Object -First 35)) { Log "    $ol" }
}

Log "`n--- [4] VM 22 vmware.log TAIL (last 35 lines) ---"
$v22Log = Join-Path $docsDir "Virtual Machines\VM 22\vmware.log"
if (Test-Path $v22Log) {
    $fi = Get-Item $v22Log
    Log "  LastWrite=$($fi.LastWriteTime.ToString('yyyy-MM-dd HH:mm:ss')) | Size=$($fi.Length) B"
    foreach ($l in (Get-Content -LiteralPath $v22Log -Tail 35 -EA SilentlyContinue)) { Log "    $l" }
}

Log "`n--- [5] CHECK VM 22 PONG ---"
$mac22 = ""
if (Test-Path $vm22Vmx) {
    $ml = Get-Content $vm22Vmx | Where-Object { $_ -match 'ethernet0\.(generatedAddress|address)\s*=' } | Select-Object -First 1
    if ($ml -match '"([^"]+)"') { $mac22 = ($Matches[1] -replace '[:\-]', '').ToUpper() }
}
Log "  MAC22=$mac22"
$pongDir = Join-Path $docsDir "VMwareBot\queue\pongs"
if ($mac22 -and (Test-Path $pongDir)) {
    foreach ($pg in @(Get-ChildItem -LiteralPath $pongDir -Filter "*$mac22*" -EA SilentlyContinue)) {
        Log "  PONG: $($pg.Name) | LastWrite=$($pg.LastWriteTime.ToString('HH:mm:ss'))"
        Get-Content $pg.FullName | ForEach-Object { Log "    $_" }
    }
}

Log "=== DIAG_BC29_VM22_STUCK END ==="
exit 0
