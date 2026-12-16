$inv = Join-Path $env:APPDATA "VMware\inventory.vmls"
$vmxs = @()
if (Test-Path $inv) {
    foreach ($l in Get-Content $inv) {
        if ($l -match '\.config\s*=\s*"([^"]+\.vmx)"') {
            $p = $Matches[1]
            if (Test-Path $p) { $vmxs += $p }
        }
    }
}
Write-Output "FOUND_VMX=$($vmxs.Count)"
$shown = 0
foreach ($v in ($vmxs | Select-Object -First 8)) {
    $dir = Split-Path $v -Parent
    $logs = Get-ChildItem -Path $dir -Filter "vmware*.log" -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending
    Write-Output "=== VM: $(Split-Path $v -Leaf) (logs=$($logs.Count)) ==="
    foreach ($lg in ($logs | Where-Object { $_.Name -ne 'vmware.log' } | Select-Object -First 2)) {
        Write-Output "  --- $($lg.Name) [$($lg.LastWriteTime.ToString('yyyy-MM-dd HH:mm:ss'))] ---"
        $tail = Get-Content $lg.FullName -Tail 25 -ErrorAction SilentlyContinue
        foreach ($tl in $tail) {
            if ($tl -match 'PowerOff|SoftPowerOff|HardPowerOff|VMX exit|exit|Panic|Exception|signal|MKS|SVGA|coredump|clean|Clean|halt|Shutdown|Reset|Terminat|Abort|Stopping|Destroyed|VmxExit|msg\.|Error') {
                Write-Output "    $tl"
            }
        }
        $last3 = $tail | Select-Object -Last 4
        Write-Output "    [LAST 4]:"
        foreach ($l3 in $last3) { Write-Output "      $l3" }
    }
    $shown++
    if ($shown -ge 4) { break }
}
