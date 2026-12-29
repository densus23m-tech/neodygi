$ErrorActionPreference = 'SilentlyContinue'
Write-Host '[ABORT] Menghentikan paksa semua proses RESTORE_PC_SNAPSHOT / FAST_APPLY / vmrun yang sedang berjalan...'
$killed = 0
$myPid = $PID
$procs = Get-CimInstance Win32_Process | Where-Object {
    $_.ProcessId -ne $myPid -and (
        ($_.Name -match 'powershell' -and $_.CommandLine -match 'RESTORE_PC_SNAPSHOT|FAST_APPLY_HUB|PB_RESTORE|run_script_') -or
        $_.Name -eq 'vmrun.exe'
    )
}
foreach ($p in $procs) {
    try {
        Stop-Process -Id $p.ProcessId -Force -ErrorAction SilentlyContinue
        $killed++
        Write-Host ("[ABORT] Killed PID {0} ({1})" -f $p.ProcessId, $p.Name)
    } catch {}
}
Write-Host ("[ABORT] SELESAI! Total dihentikan: {0} proses. HostSheetBridge tetap online." -f $killed)
exit 0
