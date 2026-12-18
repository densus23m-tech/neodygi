$ErrorActionPreference = 'Continue'
$hostDir = Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'VMwareBot\Host'
$sensDir = Join-Path $hostDir 'sensors'
$logPath = Join-Path $hostDir 'bridge.log'
Write-Output ("=== DIAG v2 ON " + $env:COMPUTERNAME + " ===")
$proc = Get-Process -Name HostSheetBridge -EA SilentlyContinue | Select-Object -First 1
if ($proc) { Write-Output ("HOST_PID=" + $proc.Id + " SessionId=" + $proc.SessionId + " Priority=" + $proc.PriorityClass) }
if (Test-Path $logPath) {
    Write-Output "--- bridge.log (last 20 matching) ---"
    Get-Content $logPath -Tail 120 | Where-Object { $_ -match 'HardwareMonitorProbe|v4\.1\.18|HubWsClient' } | Select-Object -Last 10 | ForEach-Object { Write-Output $_ }
}
$dll = Join-Path $sensDir 'LibreHardwareMonitorLib.dll'
[AppDomain]::CurrentDomain.add_AssemblyResolve({
    param($s, $e)
    $n = (New-Object System.Reflection.AssemblyName($e.Name)).Name + '.dll'
    $p = Join-Path $sensDir $n
    if (Test-Path $p) { return [System.Reflection.Assembly]::LoadFrom($p) }
    return $null
})
$asm = [System.Reflection.Assembly]::LoadFrom($dll)
$comp = New-Object LibreHardwareMonitor.Hardware.Computer
$comp.IsCpuEnabled = $true
$comp.IsGpuEnabled = $false
$comp.IsMotherboardEnabled = $false
$comp.Open()
foreach ($hw in $comp.Hardware) {
    $hw.Update()
    Write-Output ("HW: type=" + $hw.HardwareType + " name=" + $hw.Name + " count=" + $hw.Sensors.Count)
    $idx = 0
    foreach ($s in $hw.Sensors) {
        $idx++
        try {
            $st = $s.GetType()
            $rawVal = $st.GetProperty('Value').GetValue($s, $null)
            $sType = [string]$st.GetProperty('SensorType').GetValue($s, $null)
            $sName = [string]$st.GetProperty('Name').GetValue($s, $null)
            if ($sType -eq 'Temperature' -or ($sType -eq 'Power' -and $idx -le 5)) {
                Write-Output ("  #$idx [$($st.Name)] $sType | $sName = $rawVal")
            }
        } catch {
            Write-Output ("  BOOM #$idx [$($s.GetType().Name)] $($s.Name): $($_.Exception.Message)")
        }
    }
}
$comp.Close()
