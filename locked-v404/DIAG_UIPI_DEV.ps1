$ErrorActionPreference = "Continue"
$docs = [Environment]::GetFolderPath("MyDocuments")
Write-Output "HOST=$env:COMPUTERNAME | USER=$env:USERNAME | vmware=$(@(Get-Process vmware -EA SilentlyContinue).Count) | vmx=$(@(Get-Process vmware-vmx -EA SilentlyContinue).Count)"
$inv = Join-Path $env:APPDATA "VMware\inventory.vmls"
if (Test-Path $inv) {
    Write-Output "=== inventory.vmls FOLDERS ==="
    Get-Content $inv | Select-String -Pattern "Type|DisplayName|folder|Parent" | Select-Object -First 40 | ForEach-Object { Write-Output "  $($_.Line)" }
}
$log = Join-Path $docs "VMwareBot\Host\open_vm_v8_test.log"
if (Test-Path $log) {
    Write-Output "=== open_vm_v8_test.log (tail 25) ==="
    Get-Content $log -Tail 25 | ForEach-Object { Write-Output "  $_" }
}





