$ErrorActionPreference = "Continue"
$cpu = (Get-CimInstance Win32_Processor | Select-Object -First 1).Name
$os  = (Get-CimInstance Win32_OperatingSystem | Select-Object -First 1)
$cs  = (Get-CimInstance Win32_ComputerSystem | Select-Object -First 1)
Write-Output "CPU=$cpu"
Write-Output "OS=$($os.Caption) ($($os.Version) Build $($os.BuildNumber)) | HypervisorPresent=$($cs.HypervisorPresent)"
try {
    $dg = Get-CimInstance -ClassName Win32_DeviceGuard -Namespace root\Microsoft\Windows\DeviceGuard -ErrorAction SilentlyContinue
    if ($dg) { Write-Output "VBS_STATUS=$($dg.VirtualizationBasedSecurityStatus) | Running=$($dg.SecurityServicesRunning -join ',')" }
} catch {}
$bcd = & bcdedit.exe /enum '{current}' 2>&1 | Where-Object { $_ -match 'hypervisorlaunchtype' }
Write-Output "BCD=$bcd"

$vmx = "C:\Users\TES\Documents\Virtual Machines\VM 1\VM 1.vmx"
if (Test-Path $vmx) {
    Write-Output "=== FULL VM 1.vmx ==="
    Get-Content $vmx | ForEach-Object { Write-Output "  $_" }
}
$lg = "C:\Users\TES\Documents\Virtual Machines\VM 1\vmware.log"
if (Test-Path $lg) {
    Write-Output "=== vmware.log CPUID / host / error lines ==="
    Get-Content $lg | Where-Object { $_ -match 'hostCPUID|guestCPUID|cpuid|VERIFY|PANIC|VMM|Monitor|hypervisor|hv\.|Nested|AMD|Intel|cores|virtualHW' } | Select-Object -First 45 | ForEach-Object { Write-Output "  $_" }
}
