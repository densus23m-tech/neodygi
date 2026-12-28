<#
.SYNOPSIS
    VERIFY_BC19_ALL27_NET.ps1 — Cek 27/27 VM di PC BC 19, perbarui DHCP khusus VM yang belum 192.168.255.x
    (terutama VM 2 & VM 4), lalu verifikasi langsung di dalam guest (ipconfig + DNS + HTTP/HTTPS).
#>
$ErrorActionPreference = "Continue"
$ascii = New-Object System.Text.ASCIIEncoding

function Log([string]$m) { [Console]::WriteLine("[" + (Get-Date -Format "HH:mm:ss") + "] " + $m) }

function Run-WithTimeout([string]$FilePath, [string]$Arguments, [int]$TimeoutMs = 15000) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $FilePath
    $psi.Arguments = $Arguments
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $p = [System.Diagnostics.Process]::Start($psi)
    $tO = $p.StandardOutput.ReadToEndAsync()
    $tE = $p.StandardError.ReadToEndAsync()
    $ex = $p.WaitForExit($TimeoutMs)
    if (-not $ex) {
        try { $p.Kill() } catch {}
        try { $p.Dispose() } catch {}
        return @{ ExitCode = -99; Output = "TIMEOUT_${TimeoutMs}ms" }
    }
    $ec = $p.ExitCode
    $out = ($tO.GetAwaiter().GetResult() + "`n" + $tE.GetAwaiter().GetResult()).Trim()
    try { $p.Dispose() } catch {}
    return @{ ExitCode = $ec; Output = $out }
}

$vmrun = @(
    "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe",
    "C:\Program Files\VMware\VMware Workstation\vmrun.exe"
) | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1

$vms = @()
$rList = Run-WithTimeout $vmrun "-T ws list" 10000
$seen = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
foreach ($ln in ($rList.Output -split "`r?`n")) {
    $t = $ln.Trim()
    if ($t -match '\.vmx$' -and $seen.Add($t)) { $vms += $t }
}

Log "=== VERIFY_BC19_ALL27_NET | VMnetDHCP=$((Get-Service VMnetDHCP).Status) | NAT=$((Get-Service 'VMware NAT Service').Status) | RunningVMs=$($vms.Count) ==="

$bad = @()
$ok = 0
$idx = 0
foreach ($vp in $vms) {
    $idx++
    $name = [System.IO.Path]::GetFileNameWithoutExtension($vp)
    $r = Run-WithTimeout $vmrun "-T ws getGuestIPAddress `"$vp`"" 4000
    $ip = ($r.Output -replace "`r?`n", " ").Trim()
    if ($ip -match '^192\.168\.255\.\d+$') {
        $ok++
        Log ("  [OK]   VM#{0:D2} ({1,-16}): {2}" -f $idx, $name, $ip)
    } else {
        $bad += [pscustomobject]@{ Idx = $idx; Name = $name; Vmx = $vp; Ip = $ip }
        Log ("  [WAIT] VM#{0:D2} ({1,-16}): {2}" -f $idx, $name, $ip)
    }
}

$tmpVbs = Join-Path $env:TEMP "bc19_check_one.vbs"
$vbsCode = @'
On Error Resume Next
Dim fso, f, sh, http
Set fso = CreateObject("Scripting.FileSystemObject")
Set f = fso.CreateTextFile("C:\Windows\Temp\chk_net.txt", True)
Set sh = CreateObject("WScript.Shell")
Function RunCmd(cmd)
    Dim ex
    Set ex = sh.Exec("cmd.exe /c " & cmd)
    RunCmd = ex.StdOut.ReadAll() & ex.StdErr.ReadAll()
End Function
f.WriteLine "=== IPCONFIG BEFORE ==="
f.WriteLine RunCmd("ipconfig /all")
Set http = CreateObject("WinHttp.WinHttpRequest.5.1")
http.SetTimeouts 5000, 5000, 5000, 5000
http.Open "GET", "http://connectivitycheck.gstatic.com/generate_204", False
http.Send
If Err.Number <> 0 Or http.Status <> 204 Then
    f.WriteLine "PRE_HTTP_ERR: " & Err.Number & " " & Err.Description & " status=" & http.Status
    Err.Clear
    f.WriteLine "=== RENEWING DHCP ==="
    f.WriteLine RunCmd("ipconfig /release && ipconfig /renew")
    f.WriteLine "=== IPCONFIG AFTER ==="
    f.WriteLine RunCmd("ipconfig /all")
    Set http = CreateObject("WinHttp.WinHttpRequest.5.1")
    http.SetTimeouts 5000, 5000, 5000, 5000
    http.Open "GET", "http://connectivitycheck.gstatic.com/generate_204", False
    http.Send
    If Err.Number <> 0 Then
        f.WriteLine "POST_HTTP_ERR: " & Err.Number & " " & Err.Description
    Else
        f.WriteLine "POST_HTTP_OK: HTTP " & http.Status & " " & http.StatusText
    End If
Else
    f.WriteLine "PRE_HTTP_OK: HTTP " & http.Status & " " & http.StatusText
End If
f.Close
'@
[System.IO.File]::WriteAllText($tmpVbs, $vbsCode, $ascii)

# Always inspect VM 2, VM 4, and any VM in $bad
$targets = @()
foreach ($b in $bad) { $targets += $b }
foreach ($vp in $vms) {
    $nm = [System.IO.Path]::GetFileNameWithoutExtension($vp)
    if (($nm -eq "VM 2" -or $nm -eq "VM 4") -and -not ($targets | Where-Object { $_.Vmx -eq $vp })) {
        $targets += [pscustomobject]@{ Idx = 0; Name = $nm; Vmx = $vp; Ip = "already_ok" }
    }
}

foreach ($t in $targets) {
    Log "`n--- DEEP CHECK & FIX: $($t.Name) (initial=$($t.Ip)) ---"
    $r1 = Run-WithTimeout $vmrun "-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$($t.Vmx)`" `"$tmpVbs`" `"C:\Windows\Temp\chk_net.vbs`"" 10000
    Log "  CopyVbs EC=$($r1.ExitCode) $($r1.Output)"
    if ($r1.ExitCode -eq 0) {
        $r2 = Run-WithTimeout $vmrun "-T ws -gu Administrator -gp `"`" runProgramInGuest `"$($t.Vmx)`" `"C:\Windows\System32\cscript.exe`" //nologo C:\Windows\Temp\chk_net.vbs" 30000
        $tmpOut = Join-Path $env:TEMP ("bc19_chk_" + ($t.Name -replace '\s+','_') + ".txt")
        if (Test-Path -LiteralPath $tmpOut) { Remove-Item -LiteralPath $tmpOut -Force -EA SilentlyContinue }
        $r3 = Run-WithTimeout $vmrun "-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$($t.Vmx)`" `"C:\Windows\Temp\chk_net.txt`" `"$tmpOut`"" 10000
        if (Test-Path -LiteralPath $tmpOut) {
            foreach ($ln in (Get-Content -LiteralPath $tmpOut -EA SilentlyContinue)) {
                if ($ln -match 'IPv4 Address|Default Gateway|DHCP Server|DNS Servers|PRE_HTTP|POST_HTTP|===') {
                    Log "  $ln"
                }
            }
            Remove-Item -LiteralPath $tmpOut -Force -EA SilentlyContinue
        }
        Run-WithTimeout $vmrun "-T ws -gu Administrator -gp `"`" deleteFileInGuest `"$($t.Vmx)`" `"C:\Windows\Temp\chk_net.vbs`"" 5000 | Out-Null
        Run-WithTimeout $vmrun "-T ws -gu Administrator -gp `"`" deleteFileInGuest `"$($t.Vmx)`" `"C:\Windows\Temp\chk_net.txt`"" 5000 | Out-Null
    } else {
        # Check if VMware Tools is responding / processes
        $rP = Run-WithTimeout $vmrun "-T ws -gu Administrator -gp `"`" listProcessesInGuest `"$($t.Vmx)`"" 8000
        Log "  listProcessesInGuest EC=$($rP.ExitCode) | $(($rP.Output -split "`r?`n" | Select-Object -First 3) -join ' ')"
    }
    $rG2 = Run-WithTimeout $vmrun "-T ws getGuestIPAddress `"$($t.Vmx)`"" 4000
    Log "  Post getGuestIPAddress: $(($rG2.Output -replace "`r?`n",' ').Trim())"
}
Remove-Item -LiteralPath $tmpVbs -Force -EA SilentlyContinue

# Final recount across all VMs
$okFinal = 0
foreach ($vp in $vms) {
    $r = Run-WithTimeout $vmrun "-T ws getGuestIPAddress `"$vp`"" 4000
    $ip = ($r.Output -replace "`r?`n", " ").Trim()
    if ($ip -match '^192\.168\.255\.\d+$') { $okFinal++ }
}
Log "`n=== FINAL RESULT: $okFinal / $($vms.Count) VMs verified on 192.168.255.x ==="
exit 0
