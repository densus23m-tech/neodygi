$ErrorActionPreference = "Continue"
$docs = [Environment]::GetFolderPath("MyDocuments")
$vmwVer = "?"
foreach ($vp in @("C:\Program Files (x86)\VMware\VMware Workstation\vmware.exe", "C:\Program Files\VMware\VMware Workstation\vmware.exe")) {
    if (Test-Path $vp) { $vmwVer = (Get-Item $vp).VersionInfo.ProductVersion; break }
}
$vmwProcs = @(Get-Process -Name vmware -ErrorAction SilentlyContinue)
$vmxProcs = @(Get-Process -Name vmware-vmx -ErrorAction SilentlyContinue)
Write-Output "HOST=$env:COMPUTERNAME | VMware=$vmwVer | vmware.exe=$($vmwProcs.Count) | vmware-vmx=$($vmxProcs.Count)"
$log = Join-Path $docs "VMwareBot\Host\open_vm_v8_test.log"
if (Test-Path $log) {
    Write-Output "=== open_vm_v8_test.log (head 45) ==="
    Get-Content $log -TotalCount 45 | ForEach-Object { Write-Output "  $_" }
} else {
    Write-Output "NO open_vm_v8_test.log"
}




