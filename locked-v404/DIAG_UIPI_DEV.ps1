$ErrorActionPreference = "Continue"
$pref = Join-Path $env:APPDATA "VMware\preferences.ini"
Write-Output "HOST=$env:COMPUTERNAME | vmware=$(@(Get-Process vmware -EA SilentlyContinue).Count) | vmx=$(@(Get-Process vmware-vmx -EA SilentlyContinue).Count)"
if (Test-Path $pref) {
    Write-Output "=== preferences.ini (library/sidebar/expand/tree/view/ws) ==="
    Get-Content $pref | Select-String -Pattern "library|sidebar|expand|tree|view|folder|My Computer|collapse|inventory" | Select-Object -First 40 | ForEach-Object { Write-Output "  $($_.Line)" }
}






