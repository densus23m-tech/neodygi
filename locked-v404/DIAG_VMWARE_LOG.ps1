$ErrorActionPreference = "Continue"
Write-Output "HOST=$env:COMPUTERNAME | USER=$env:USERNAME"
$docs = [Environment]::GetFolderPath("MyDocuments")
$openLog = Join-Path $docs "VMwareBot\Host\open_vm_v8_test.log"
if (Test-Path $openLog) {
    Write-Output "=== open_vm_v8_test.log (head 35) ==="
    Get-Content $openLog -TotalCount 35 | ForEach-Object { Write-Output "  $_" }
}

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
foreach ($v in ($vmxs | Select-Object -First 2)) {
    Write-Output "=== VMX: $v ==="
    Get-Content $v -ErrorAction SilentlyContinue | Where-Object { $_ -match 'uuid|msg\.|answer|displayName|cleanShutdown|mks\.|svga' } | ForEach-Object { Write-Output "  $_" }
    $dir = Split-Path $v -Parent
    $lg = Join-Path $dir "vmware.log"
    if (Test-Path $lg) {
        $fi = Get-Item $lg
        Write-Output "  --- vmware.log [$($fi.LastWriteTime.ToString('yyyy-MM-dd HH:mm:ss')) | $($fi.Length) bytes] ---"
        Get-Content $lg -ErrorAction SilentlyContinue | Where-Object { $_ -match 'msg\.|Cancel|Moved|Copied|uuid|Answer|Error|FAIL|vix|Question|Dialog|VMX exit|Cannot|failed|License' } | Select-Object -Last 25 | ForEach-Object { Write-Output "    $_" }
        Write-Output "  --- LAST 12 LINES ---"
        Get-Content $lg -Tail 12 -ErrorAction SilentlyContinue | ForEach-Object { Write-Output "    $_" }
    } else {
        Write-Output "  (no vmware.log yet)"
    }
}
$vmxProcs = @(Get-Process -Name vmware, vmware-vmx -ErrorAction SilentlyContinue)
Write-Output "PROCS: vmware=$(@($vmxProcs | Where-Object Name -eq 'vmware').Count) | vmware-vmx=$(@($vmxProcs | Where-Object Name -eq 'vmware-vmx').Count)"
