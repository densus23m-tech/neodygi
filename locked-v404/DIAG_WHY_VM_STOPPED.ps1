<#
.SYNOPSIS
    DIAG_WHY_VM_STOPPED.ps1 — Read-only check on PC TERNAK 14: uptime, running processes,
    VM 1 vmware.log last 20 lines, EventLog 12:34-12:36, and current vmrun list.
#>
$ErrorActionPreference = "SilentlyContinue"
$os = Get-CimInstance Win32_OperatingSystem
Write-Output "HOST=$env:COMPUTERNAME | LastBoot=$($os.LastBootUpTime.ToString('yyyy-MM-dd HH:mm:ss')) | Now=$((Get-Date).ToString('yyyy-MM-dd HH:mm:ss'))"
Write-Output "vmware.exe=$((@(Get-Process -Name vmware -EA SilentlyContinue)).Count) | vmware-vmx=$((@(Get-Process -Name vmware-vmx -EA SilentlyContinue)).Count)"
Get-Service "VMnetDHCP","VMware NAT Service" -EA SilentlyContinue | ForEach-Object { Write-Output "SVC $($_.Name)=$($_.Status) ($($_.StartType))" }
Get-NetIPAddress -InterfaceAlias "*VMnet8*" -AddressFamily IPv4 -EA SilentlyContinue | ForEach-Object { Write-Output "VMnet8=$($_.IPAddress)/$($_.PrefixLength)" }
$vm1Log = "C:\Users\Administrator\Documents\Virtual Machines\VM 1\vmware.log"
if (Test-Path $vm1Log) {
    Write-Output "=== VM 1 vmware.log TAIL 20 ==="
    Get-Content $vm1Log -Tail 20 | ForEach-Object { Write-Output "  $_" }
}
Write-Output "=== POWERSHELL / SCRIPT PROCS ==="
Get-CimInstance Win32_Process -Filter "Name='powershell.exe' OR Name='cmd.exe' OR Name='vmrun.exe'" -EA SilentlyContinue | ForEach-Object {
    Write-Output "  PID=$($_.ProcessId) $($_.Name): $($_.CommandLine)"
}
Write-Output "=== EVENT LOG LAST 5 MIN (ERRORS/WARN) ==="
$since = (Get-Date).AddMinutes(-5)
foreach ($ln in @("System","Application")) {
    Get-WinEvent -FilterHashtable @{ LogName=$ln; StartTime=$since } -MaxEvents 40 -EA SilentlyContinue |
        Where-Object { $_.Level -le 3 -or $_.Message -match 'vmware|vmx|vmnet|shut|stop' } |
        Select-Object -First 12 | ForEach-Object {
            $m = ($_.Message -replace '\r?\n',' ').Trim()
            if ($m.Length -gt 180) { $m = $m.Substring(0,180) + "..." }
            Write-Output "  [$ln][$($_.TimeCreated.ToString('HH:mm:ss'))][$($_.ProviderName)] $m"
        }
}
