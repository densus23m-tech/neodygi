<#
.SYNOPSIS
    DIAG_FL2_DEEP.ps1 — Check why PC FLEKSIBEL 2's VMs keep crashing/closing (27 -> 6 -> 15) & why vmrun rejects empty pass.
#>
$ErrorActionPreference = "SilentlyContinue"
$docs = [Environment]::GetFolderPath("MyDocuments")
Write-Output "=== HOST: $env:COMPUTERNAME | TIME: $(Get-Date -Format 'HH:mm:ss') ==="
Write-Output "=== VMWARE PROCESSES ==="
Get-Process -Name "vmware*","VMQueue*","python*","node*","AutoHotkey*","Macro*" -EA SilentlyContinue | Group-Object Name | ForEach-Object { Write-Output "  $($_.Name): $($_.Count)" }

Write-Output "`n=== HYPER-V / VBS / DEVICE GUARD / HVCI ==="
$dg = Get-CimInstance -ClassName Win32_DeviceGuard -Namespace root\Microsoft\Windows\DeviceGuard
Write-Output "  VirtualizationBasedSecurityStatus=$($dg.VirtualizationBasedSecurityStatus) SecurityServicesRunning=$($dg.SecurityServicesRunning -join ',')"
Write-Output "  bcdedit hypervisorlaunchtype: $((bcdedit /enum | Select-String 'hypervisorlaunchtype') -join ' | ')"

Write-Output "`n=== HOST APPLICATION ERRORS (LAST 10) ==="
Get-WinEvent -FilterHashtable @{LogName='Application'; Level=1,2; StartTime=(Get-Date).AddHours(-3)} -MaxEvents 10 | ForEach-Object {
    Write-Output "  [$($_.TimeCreated.ToString('HH:mm:ss'))] $($_.ProviderName): $(($_.Message -replace '\s+',' ').Substring(0, [Math]::Min(180, ($_.Message -replace '\s+',' ').Length)))"
}

Write-Output "`n=== SAMPLE VM 1 & VM 10 VMWARE.LOG (ERRORS/CRASH/POWEROFF) ==="
$vmRoot = Join-Path $docs "Virtual Machines"
foreach ($vn in @("VM 1","VM 10","VM 27")) {
    $lp = Join-Path $vmRoot "$vn\vmware.log"
    if (Test-Path $lp) {
        Write-Output "--- $vn vmware.log (last 25 filtered) ---"
        $lines = Get-Content $lp -Tail 250 | Where-Object { $_ -match 'unrecoverable|PANIC|Exception|PowerOff|SoftPowerOff|HardPowerOff|Reset|BSOD|DX11|MKS|monitor|Error|Vix|shutdown|exit' }
        $lines | Select-Object -Last 12 | ForEach-Object { Write-Output "  $_" }
    }
}

Write-Output "`n=== HOST BRIDGE.LOG & WATCHDOG LOGS (LAST 20) ==="
$hDir = Join-Path $docs "VMwareBot\Host"
if (Test-Path $hDir) {
    Get-ChildItem $hDir -Filter "*.log" | ForEach-Object { Write-Output "  LOGFILE: $($_.Name) ($([math]::Round($_.Length/1KB,1)) KB, $($_.LastWriteTime))" }
    $bl = Join-Path $hDir "bridge.log"
    if (Test-Path $bl) {
        Get-Content $bl -Tail 60 | Where-Object { $_ -notmatch 'Heartbeat OK|DC Telemetry' } | Select-Object -Last 20 | ForEach-Object { Write-Output "  B: $_" }
    }
}
