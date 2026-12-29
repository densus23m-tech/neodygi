$ErrorActionPreference = 'SilentlyContinue'
Write-Host '[ABORT] Menghentikan paksa SEMUA proses PowerShell background (Restore/Apply) & vmrun.exe...'
$killed = 0
$myPid = $PID
$procs = Get-CimInstance Win32_Process | Where-Object {
    $_.ProcessId -ne $myPid -and (
        $_.Name -match '^powershell(\.exe)?$|^pwsh(\.exe)?$' -or
        $_.Name -match '^vmrun(\.exe)?$'
    )
}
foreach ($p in $procs) {
    try {
        Write-Host ("[ABORT] Killing PID {0} ({1}) CMD={2}" -f $p.ProcessId, $p.Name, ($p.CommandLine -replace '\s+', ' ').Substring(0, [Math]::Min(120, ($p.CommandLine + '').Length)))
        Stop-Process -Id $p.ProcessId -Force -ErrorAction SilentlyContinue
        $killed++
    } catch {}
}
Write-Host ("[ABORT] SELESAI! Total dihentikan: {0} proses. HostSheetBridge tetap online." -f $killed)
exit 0
