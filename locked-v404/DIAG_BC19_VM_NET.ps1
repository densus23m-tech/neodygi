<#
.SYNOPSIS
    DIAG_BC19_VM_NET.ps1 — 100% Read-Only diagnostic untuk jaringan Host & VM di PC BC 19.
    Tidak mengubah setting apapun dan tidak merestart VM/service apapun.
#>
$ErrorActionPreference = "Continue"

function Log([string]$m) { [Console]::WriteLine($m) }

function Run-WithTimeout([string]$FilePath, [string]$Arguments, [int]$TimeoutMs = 12000) {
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

Log "=== DIAG_BC19_VM_NET @ $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') ==="
Log "HOST=$env:COMPUTERNAME | USER=$(whoami)"

# 1. Host Adapters & Bindings
Log "`n--- [1] HOST NET ADAPTERS ---"
try {
    Get-NetAdapter -IncludeHidden:$false -EA SilentlyContinue |
        Select-Object Name, InterfaceDescription, Status, MacAddress, LinkSpeed, InterfaceIndex |
        Format-Table -AutoSize | Out-String | ForEach-Object { Log $_.TrimEnd() }
} catch { Log "Get-NetAdapter err: $_" }

Log "`n--- [2] VMWARE BRIDGE BINDINGS ---"
try {
    Get-NetAdapterBinding -ComponentID "*vmware*", "*vmnet*" -EA SilentlyContinue |
        Select-Object Name, DisplayName, ComponentID, Enabled |
        Format-Table -AutoSize | Out-String | ForEach-Object { Log $_.TrimEnd() }
} catch { Log "Get-NetAdapterBinding err: $_" }

# 2. Host ipconfig /all & route
Log "`n--- [3] HOST IPCONFIG /ALL ---"
$rIp = Run-WithTimeout "ipconfig.exe" "/all" 8000
Log $rIp.Output

Log "`n--- [4] HOST ROUTE PRINT -4 ---"
$rRt = Run-WithTimeout "route.exe" "print -4" 8000
foreach ($ln in ($rRt.Output -split "`r?`n")) {
    if ($ln -match 'Active Routes|Network Destination|0\.0\.0\.0|192\.168\.|10\.|172\.|Persistent|===') {
        Log "  $ln"
    }
}

Log "`n--- [5] HOST PING & PUBLIC TEST ---"
$rP1 = Run-WithTimeout "ping.exe" "-n 2 -w 2000 8.8.8.8" 6000
Log ($rP1.Output -split "`r?`n" | Where-Object { $_ -match 'Reply|Request|Lost|Average|Ping' } | Out-String).TrimEnd()
$rP2 = Run-WithTimeout "ping.exe" "-n 2 -w 2000 google.com" 6000
Log ($rP2.Output -split "`r?`n" | Where-Object { $_ -match 'Reply|Request|Lost|Average|Ping|could not find' } | Out-String).TrimEnd()

# 3. VMware Services & Kernel Drivers
Log "`n--- [6] VMWARE & NETWORK SERVICES ---"
foreach ($svc in @("VMware NAT Service", "VMnetDHCP", "VMAuthdService", "VMwareHostd", "SharedAccess", "Dhcp", "Dnscache", "mpssvc")) {
    $s = Get-Service -Name $svc -EA SilentlyContinue
    if ($s) {
        Log ("  SVC {0,-22} Status={1,-10} StartType={2}" -f $s.Name, $s.Status, $s.StartType)
    } else {
        Log ("  SVC {0,-22} NOT_FOUND" -f $svc)
    }
}
Log "`n--- [7] VMWARE KERNEL DRIVERS (sc query) ---"
foreach ($drv in @("vmnetbridge", "vmnetadapter", "vmnetuserif", "vmx86", "vnetbridge")) {
    $rD = Run-WithTimeout "sc.exe" "query $drv" 5000
    $st = ($rD.Output -split "`r?`n" | Where-Object { $_ -match 'STATE|FAILED|does not exist' } | Select-Object -First 2) -join " | "
    Log ("  DRV {0,-15} {1}" -f $drv, $st.Trim())
}
Log "  Running vmnat/vmnetdhcp processes:"
foreach ($pn in @("vmnat", "vmnetdhcp", "vmware-authd", "vmware-hostd")) {
    $ps = @(Get-Process -Name $pn -EA SilentlyContinue)
    Log ("    {0,-15} count={1}" -f $pn, $ps.Count)
}

# 4. VMware Virtual Network Config files & Registry
Log "`n--- [8] VMWARE VMNET CONFIG FILES ---"
$progDataVm = Join-Path $env:ProgramData "VMware"
foreach ($fn in @("vmnetnat.conf", "vmnetdhcp.conf")) {
    $fp = Join-Path $progDataVm $fn
    if (Test-Path -LiteralPath $fp) {
        Log "  FILE $fp ($( (Get-Item -LiteralPath $fp).Length ) B):"
        foreach ($ln in (Get-Content -LiteralPath $fp -EA SilentlyContinue)) {
            if ($ln -match '^\s*#' -or $ln.Trim() -eq '') { continue }
            Log "    $ln"
        }
    } else {
        Log "  FILE $fp NOT_FOUND"
    }
}
$leasesPath = Join-Path $progDataVm "vmnetdhcp.leases"
if (Test-Path -LiteralPath $leasesPath) {
    $fi = Get-Item -LiteralPath $leasesPath
    Log "  FILE $leasesPath ($($fi.Length) B, LastWrite=$($fi.LastWriteTime.ToString('yyyy-MM-dd HH:mm:ss')))"
    $tail = @(Get-Content -LiteralPath $leasesPath -Tail 25 -EA SilentlyContinue)
    foreach ($ln in $tail) { Log "    $ln" }
}

Log "`n--- [9] VMNET REGISTRY (VMnetLib & VMnetBridge) ---"
foreach ($rp in @(
    "HKLM:\SOFTWARE\WOW6432Node\VMware, Inc.\VMnetLib\VMnetConfig",
    "HKLM:\SOFTWARE\VMware, Inc.\VMnetLib\VMnetConfig",
    "HKLM:\SYSTEM\CurrentControlSet\Services\VMnetBridge\Parameters",
    "HKLM:\SYSTEM\CurrentControlSet\Services\VMnetBridge\Parameters\Adapters"
)) {
    if (Test-Path -LiteralPath $rp) {
        Log "  REG $rp"
        try {
            $props = Get-ItemProperty -LiteralPath $rp -EA SilentlyContinue
            if ($props) {
                $props.PSObject.Properties | Where-Object { $_.Name -notmatch '^PS' } | ForEach-Object {
                    Log "    $($_.Name) = $($_.Value)"
                }
            }
            Get-ChildItem -LiteralPath $rp -EA SilentlyContinue | ForEach-Object {
                Log "    SUBKEY: $($_.PSChildName)"
                $sp = Get-ItemProperty -LiteralPath $_.PSPath -EA SilentlyContinue
                if ($sp) {
                    $sp.PSObject.Properties | Where-Object { $_.Name -notmatch '^PS' } | ForEach-Object {
                        Log "      $($_.Name) = $($_.Value)"
                    }
                }
            }
        } catch { Log "    ERR: $_" }
    }
}

# 5. Running VMs & .vmx ethernet config
Log "`n--- [10] RUNNING VMS & VMX ETHERNET CONFIG ---"
$vmrun = @(
    "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe",
    "C:\Program Files\VMware\VMware Workstation\vmrun.exe"
) | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
Log "  vmrun=$vmrun"

$vmxSet = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
$vms = @()
if ($vmrun) {
    $rList = Run-WithTimeout $vmrun "-T ws list" 10000
    foreach ($ln in ($rList.Output -split "`r?`n")) {
        $t = $ln.Trim()
        if ($t -match '\.vmx$' -and $vmxSet.Add($t)) { $vms += $t }
    }
}
Log "  TOTAL RUNNING VMS: $($vms.Count)"

$ethSummary = @{}
foreach ($vp in $vms) {
    $ethLines = @()
    if (Test-Path -LiteralPath $vp) {
        foreach ($ln in [System.IO.File]::ReadAllLines($vp)) {
            if ($ln -match '^\s*ethernet\d+\.(present|connectionType|vnet|virtualDev|startConnected|addressType|linkStatePropagation\.enable|pciSlotNumber)\s*=') {
                $ethLines += $ln.Trim()
            }
        }
    }
    $k = ($ethLines | Sort-Object) -join " ; "
    if (-not $ethSummary.ContainsKey($k)) { $ethSummary[$k] = 0 }
    $ethSummary[$k]++
}
foreach ($k in $ethSummary.Keys) {
    Log "  [$($ethSummary[$k]) VMs] $k"
}

# 6. Check guest IP across first 10 VMs via vmrun getGuestIPAddress (non-blocking)
if ($vmrun -and $vms.Count -gt 0) {
    Log "`n--- [11] GUEST IP CHECK (getGuestIPAddress across all VMs, 4s timeout each) ---"
    $idx = 0
    foreach ($vp in $vms) {
        $idx++
        $name = [System.IO.Path]::GetFileNameWithoutExtension($vp)
        $rGip = Run-WithTimeout $vmrun "-T ws getGuestIPAddress `"$vp`"" 4000
        $val = ($rGip.Output -replace "`r?`n", " ").Trim()
        Log ("  VM#{0:D2} ({1}): EC={2} IP={3}" -f $idx, $name, $rGip.ExitCode, $val)
    }

    # 7. Deep read-only inside-guest network probe on 2 sample VMs (first and middle)
    $sampleIdxs = @(0)
    if ($vms.Count -ge 10) { $sampleIdxs += 9 }
    $tmpBatHost = Join-Path $env:TEMP "bc19_guest_netdiag.bat"
    $batContent = @"
@echo off
(
echo === GUEST NETDIAG ===
echo COMPUTERNAME=%COMPUTERNAME%
echo --- NETSH INTERFACES ---
netsh interface show interface
echo --- IPCONFIG /ALL ---
ipconfig /all
echo --- ROUTE PRINT -4 ---
route print -4
echo --- ARP -A ---
arp -a
echo --- SERVICES ---
sc query Dhcp | findstr STATE
sc query Dnscache | findstr STATE
sc query nlasvc | findstr STATE
echo --- PROXY ---
reg query "HKCU\Software\Microsoft\Windows\CurrentVersion\Internet Settings" /v ProxyEnable 2>&1
reg query "HKCU\Software\Microsoft\Windows\CurrentVersion\Internet Settings" /v ProxyServer 2>&1
echo --- PING 8.8.8.8 ---
ping -n 2 -w 2000 8.8.8.8
echo --- PING GOOGLE.COM ---
ping -n 2 -w 2000 google.com
echo --- NSLOOKUP GOOGLE.COM ---
nslookup google.com
) > C:\Windows\Temp\netdiag_out.txt 2>&1
"@
    [System.IO.File]::WriteAllText($tmpBatHost, $batContent, (New-Object System.Text.ASCIIEncoding))

    foreach ($si in $sampleIdxs) {
        $vp = $vms[$si]
        $name = [System.IO.Path]::GetFileNameWithoutExtension($vp)
        Log "`n--- [12] INSIDE GUEST PROBE: VM#$($si+1) ($name) ---"
        $rCp1 = Run-WithTimeout $vmrun "-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$vp`" `"$tmpBatHost`" `"C:\Windows\Temp\netdiag.bat`"" 10000
        Log "  CopyBat EC=$($rCp1.ExitCode) $($rCp1.Output)"
        if ($rCp1.ExitCode -eq 0) {
            $rRun = Run-WithTimeout $vmrun "-T ws -gu Administrator -gp `"`" runProgramInGuest `"$vp`" `"C:\Windows\System32\cmd.exe`" /c C:\Windows\Temp\netdiag.bat" 25000
            Log "  RunBat  EC=$($rRun.ExitCode) $($rRun.Output)"
            $tmpOutHost = Join-Path $env:TEMP "bc19_guest_out_$si.txt"
            if (Test-Path -LiteralPath $tmpOutHost) { Remove-Item -LiteralPath $tmpOutHost -Force -EA SilentlyContinue }
            $rCp2 = Run-WithTimeout $vmrun "-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$vp`" `"C:\Windows\Temp\netdiag_out.txt`" `"$tmpOutHost`"" 10000
            Log "  CopyOut EC=$($rCp2.ExitCode) $($rCp2.Output)"
            if (Test-Path -LiteralPath $tmpOutHost) {
                $txt = Get-Content -LiteralPath $tmpOutHost -Raw -EA SilentlyContinue
                Log $txt
                Remove-Item -LiteralPath $tmpOutHost -Force -EA SilentlyContinue
            }
            # Clean guest temp files
            Run-WithTimeout $vmrun "-T ws -gu Administrator -gp `"`" deleteFileInGuest `"$vp`" `"C:\Windows\Temp\netdiag.bat`"" 5000 | Out-Null
            Run-WithTimeout $vmrun "-T ws -gu Administrator -gp `"`" deleteFileInGuest `"$vp`" `"C:\Windows\Temp\netdiag_out.txt`"" 5000 | Out-Null
        }
    }
    Remove-Item -LiteralPath $tmpBatHost -Force -EA SilentlyContinue
}

Log "`n=== DIAG_BC19_VM_NET END ==="
exit 0
