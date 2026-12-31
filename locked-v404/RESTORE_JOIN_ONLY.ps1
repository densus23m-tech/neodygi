<#
.SYNOPSIS
    RESTORE_JOIN_ONLY.ps1 v1.0 — Pastikan seluruh VM JOB yang menyala di PC ini memiliki flag 'JOIN' di file kode C:\
    (Mengembalikan flag JOIN yang sempat dilepas sementara saat Clan Penuh 250/250 — 0% ubah ID, 0% ubah server/PW!)
#>
$ErrorActionPreference = "Continue"
function Log([string]$m) { Write-Output ("[" + (Get-Date -Format "HH:mm:ss") + "] " + $m) }

$vmrun = @("C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe","C:\Program Files\VMware\VMware Workstation\vmrun.exe") | Where-Object { Test-Path $_ } | Select-Object -First 1
if (-not $vmrun) { Log "[FATAL] vmrun.exe tidak ditemukan!"; exit 1 }

function Invoke-Vmrun([string]$argStr, [int]$timeoutMs = 12000) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $vmrun; $psi.Arguments = $argStr
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $p = [System.Diagnostics.Process]::Start($psi)
    $tO = $p.StandardOutput.ReadToEndAsync(); $tE = $p.StandardError.ReadToEndAsync()
    if (-not $p.WaitForExit($timeoutMs)) { try { $p.Kill() } catch {}; try { $p.Dispose() } catch {}; return [PSCustomObject]@{ ExitCode = -999; Out = "[TIMEOUT]" } }
    $ec = $p.ExitCode; $txt = (($tO.GetAwaiter().GetResult()) + "`n" + ($tE.GetAwaiter().GetResult())).Trim()
    try { $p.Dispose() } catch {}
    return [PSCustomObject]@{ ExitCode = $ec; Out = $txt }
}

$runningVmx = @()
foreach ($p in @(Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe'" -EA SilentlyContinue)) {
    $cl = [string]$p.CommandLine
    if ($cl -match '"([A-Za-z]:\\[^"]+\.vmx)"') { $runningVmx += [System.IO.Path]::GetFullPath($Matches[1].Trim()) }
}
$runningVmx = @($runningVmx | Select-Object -Unique)
Log "=== RESTORE_JOIN_ONLY v1.0 | PC=$env:COMPUTERNAME | RunningVMs=$($runningVmx.Count) ==="

$fixed = 0; $alreadyOk = 0; $tbSkipped = 0; $errs = 0
foreach ($vmx in $runningVmx) {
    $bn = [System.IO.Path]::GetFileNameWithoutExtension($vmx)
    $rDir = Invoke-Vmrun ("-T ws -gu Administrator -gp `"`" listDirectoryInGuest `"$vmx`" `"C:\\`"") 10000
    if ($rDir.ExitCode -ne 0) { $errs++; continue }
    $kodes = @($rDir.Out -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object {
        $_ -and $_ -notmatch '^Directory list' -and -not $_.StartsWith('$') -and -not $_.StartsWith('.') -and
        $_ -notmatch '\.[A-Za-z0-9]{1,5}$' -and $_ -match '(?i)\b(BUNDIR|MASMED|TUTOR|KILL|ACEMODE)\b'
    })
    foreach ($cf in $kodes) {
        if ($cf -match '(?i)\bTB[12]?\b') { $tbSkipped++; continue }
        if ($cf -notmatch '(?i)\bJOB\b') { continue }
        if ($cf -match '(?i)\bJOIN\b') { $alreadyOk++; continue }
        # Sisipkan JOIN sebelum LOG atau di akhir
        $newCf = if ($cf -match '(?i)\bLOG\b') {
            [regex]::Replace($cf, '(?i)\bLOG\b', 'JOIN LOG', 1)
        } else {
            ($cf.Trim() + " JOIN")
        }
        $rr = Invoke-Vmrun ("-T ws -gu Administrator -gp `"`" renameFileInGuest `"$vmx`" `"C:\$cf`" `"C:\$newCf`"") 12000
        if ($rr.ExitCode -eq 0) {
            $fixed++
            Log "  [JOIN RESTORED] $bn : '$cf' -> '$newCf'"
        } else {
            $errs++
            Log "  [ERR] $bn : gagal rename '$cf' (ec=$($rr.ExitCode))"
        }
    }
}
Log "=== SELESAI RESTORE_JOIN_ONLY | Fixed=$fixed | AlreadyOK=$alreadyOk | TB=$tbSkipped | Err=$errs ==="
exit 0
