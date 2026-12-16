[System.Diagnostics.Process]::GetCurrentProcess().PriorityClass = 'Normal'
Write-Output "=== FAST_DIAG START $(Get-Date -Format 'HH:mm:ss') ==="
Get-Process powershell, csc, vmware, vmware-vmx -ErrorAction SilentlyContinue | Group-Object ProcessName | ForEach-Object { Write-Output "PROC $($_.Name)=$($_.Count)" }
Get-Process powershell -ErrorAction SilentlyContinue | ForEach-Object { Write-Output "PS pid=$($_.Id) prio=$($_.PriorityClass) cpu=$([math]::Round($_.CPU,1))s title='$($_.MainWindowTitle)'" }
$log = "$env:USERPROFILE\Documents\VMwareBot\Host\open_vm_v8_test.log"
if (Test-Path $log) {
    Write-Output "=== open_vm_v8_test.log (first 60 lines) ==="
    Get-Content $log | Select-Object -First 60 | ForEach-Object { Write-Output $_ }
}
Write-Output "=== FAST_DIAG END ==="
