$ErrorActionPreference = 'Continue'
$hostDir = Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'VMwareBot\Host'
$logPath = Join-Path $hostDir 'bridge.log'
Write-Output ("=== DIAG LHM ON " + $env:COMPUTERNAME + " (64bit=" + [Environment]::Is64BitProcess + ") ===")
$rel = (Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\NET Framework Setup\NDP\v4\Full' -EA SilentlyContinue).Release
Write-Output ("NET4_RELEASE=" + $rel)
Write-Output ("PAWNIO_SC=" + ((sc.exe query PawnIO 2>&1) -join ' | '))
if (Test-Path 'C:\Program Files\PawnIO') {
    Write-Output ("PAWNIO_FILES=" + ((Get-ChildItem 'C:\Program Files\PawnIO' -EA SilentlyContinue | Select-Object -ExpandProperty Name) -join ','))
}
if (Test-Path $logPath) {
    Write-Output "--- bridge.log (HardwareMonitorProbe / v4.1.17) ---"
    Get-Content $logPath -Tail 80 | Where-Object { $_ -match 'HardwareMonitorProbe|v4\.1\.17|LHM|Pawn' } | Select-Object -Last 15 | ForEach-Object { Write-Output $_ }
}
$sensDir = Join-Path $hostDir 'sensors'
Write-Output ("SENSORS_DLLS=" + ((Get-ChildItem $sensDir -Filter *.dll -EA SilentlyContinue | Measure-Object).Count))
$dll = Join-Path $sensDir 'LibreHardwareMonitorLib.dll'
if (Test-Path $dll) {
    [AppDomain]::CurrentDomain.add_AssemblyResolve({
        param($s, $e)
        $n = (New-Object System.Reflection.AssemblyName($e.Name)).Name + '.dll'
        $p = Join-Path $sensDir $n
        if (Test-Path $p) { return [System.Reflection.Assembly]::LoadFrom($p) }
        return $null
    })
    try {
        $asm = [System.Reflection.Assembly]::LoadFrom($dll)
        $comp = New-Object LibreHardwareMonitor.Hardware.Computer
        $comp.IsCpuEnabled = $true
        $comp.IsGpuEnabled = $true
        $comp.IsMotherboardEnabled = $false
        $comp.Open()
        foreach ($hw in $comp.Hardware) {
            $hw.Update()
            Write-Output ("HW: [" + $hw.HardwareType + "] " + $hw.Name + " sensors=" + $hw.Sensors.Count)
            foreach ($s in $hw.Sensors) {
                if ($s.SensorType -eq 'Temperature' -or $s.SensorType -eq 'Power') {
                    Write-Output ("  S: " + $s.SensorType + " | " + $s.Name + " = " + $s.Value)
                }
            }
        }
        $comp.Close()
    } catch {
        Write-Output ("LHM_EXC=" + $_.Exception.ToString())
        if ($_.Exception.InnerException) { Write-Output ("LHM_INNER=" + $_.Exception.InnerException.ToString()) }
    }
}
