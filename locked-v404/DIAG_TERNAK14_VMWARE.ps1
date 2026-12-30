$ErrorActionPreference = "Continue"
Write-Output "=== DIAG TERNAK 14 VMWARE ($env:COMPUTERNAME) ==="
$id = [Security.Principal.WindowsIdentity]::GetCurrent()
$pr = New-Object Security.Principal.WindowsPrincipal($id)
Write-Output ("USER=$($id.Name) | ADMIN=$($pr.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator))")
Write-Output ("OS=$((Get-CimInstance Win32_OperatingSystem).Caption) Build=$((Get-CimInstance Win32_OperatingSystem).BuildNumber)")

Write-Output "`n--- 1. PENDING REBOOT FLAGS ---"
$pfro = (Get-ItemProperty "HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager" -Name PendingFileRenameOperations -EA SilentlyContinue).PendingFileRenameOperations
Write-Output ("PendingFileRenameOperations count: " + ($(if ($pfro) { $pfro.Count } else { 0 })))
if ($pfro) { $pfro | Where-Object { $_ -match 'vm|VMware' } | Select-Object -First 15 | ForEach-Object { Write-Output "  PFRO: $_" } }
Write-Output ("CBS RebootPending: " + (Test-Path "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending"))
Write-Output ("WU RebootRequired: " + (Test-Path "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired"))
Write-Output ("Installer InProgress: " + (Test-Path "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Installer\InProgress"))

Write-Output "`n--- 2. UNINSTALL REGISTRY (VMWARE) ---"
$uninstPaths = @(
    "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*",
    "HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*"
)
Get-ItemProperty $uninstPaths -EA SilentlyContinue | Where-Object { $_.DisplayName -match 'VMware' -or $_.Publisher -match 'VMware' } | ForEach-Object {
    Write-Output "Key: $($_.PSChildName)"
    Write-Output "  DisplayName: $($_.DisplayName) | Ver: $($_.DisplayVersion) | InstallDate: $($_.InstallDate)"
    Write-Output "  InstallLocation: $($_.InstallLocation)"
    Write-Output "  InstallSource: $($_.InstallSource)"
    Write-Output "  UninstallString: $($_.UninstallString)"
    Write-Output "  ModifyPath: $($_.ModifyPath)"
}

Write-Output "`n--- 3. MSI INSTALLER PRODUCTS (VMWARE) ---"
Get-ItemProperty "HKLM:\SOFTWARE\Classes\Installer\Products\*" -EA SilentlyContinue | Where-Object { $_.ProductName -match 'VMware' } | ForEach-Object {
    $pk = $_.PSChildName
    $lp = (Get-ItemProperty "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Installer\UserData\S-1-5-18\Products\$pk\InstallProperties" -EA SilentlyContinue)
    Write-Output "MSI ProductKey: $pk | Name: $($_.ProductName) | LocalPackage: $($lp.LocalPackage) (Exists=$(if($lp.LocalPackage){Test-Path $lp.LocalPackage}else{'N/A'})) | Uninstall: $($lp.UninstallString)"
}
Get-ChildItem "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Installer\UserData\S-1-5-18\Products" -EA SilentlyContinue | ForEach-Object {
    $ip = Get-ItemProperty "$($_.PSPath)\InstallProperties" -EA SilentlyContinue
    if ($ip.DisplayName -match 'VMware' -or $ip.Publisher -match 'VMware') {
        Write-Output "UserData Product: $($_.PSChildName) | $($ip.DisplayName) | Ver=$($ip.DisplayVersion) | LocalPackage=$($ip.LocalPackage) | Exists=$(if($ip.LocalPackage){Test-Path $ip.LocalPackage}else{'N/A'})"
    }
}

Write-Output "`n--- 4. RUNNING PROCESSES (VMWARE / MSIEXEC / SETUP) ---"
Get-Process -EA SilentlyContinue | Where-Object { $_.ProcessName -match 'vmware|vmnet|vmnat|vmusb|vmci|vmauth|msiexec|setup|bootstrap' } | ForEach-Object {
    Write-Output "  PID=$($_.Id) Name=$($_.ProcessName) Path=$($_.Path)"
}

Write-Output "`n--- 5. SERVICES & DRIVERS (VMWARE) ---"
Get-CimInstance Win32_Service -EA SilentlyContinue | Where-Object { $_.Name -match '^vm|vmware' -or $_.DisplayName -match 'VMware' } | ForEach-Object {
    Write-Output "  SVC: $($_.Name) [$($_.State)/$($_.StartMode)] $($_.DisplayName) -> $($_.PathName)"
}
Get-CimInstance Win32_SystemDriver -EA SilentlyContinue | Where-Object { $_.Name -match 'vmx86|vmci|vmnet|hcmon|vmkbd|vmmemctl|vsock|vmusb|vmware' -or $_.DisplayName -match 'VMware' } | ForEach-Object {
    Write-Output "  DRV: $($_.Name) [$($_.State)/$($_.StartMode)] $($_.DisplayName) -> $($_.PathName)"
}

Write-Output "`n--- 6. NETWORK ADAPTERS (VMWARE) ---"
Get-NetAdapter -IncludeHidden -EA SilentlyContinue | Where-Object { $_.InterfaceDescription -match 'VMware' -or $_.Name -match 'VMware|VMnet' } | ForEach-Object {
    Write-Output "  NET: $($_.Name) | $($_.InterfaceDescription) | Status=$($_.Status)"
}

Write-Output "`n--- 7. VMWARE FOLDERS & INSTALLERS FOUND ---"
@(
    "C:\Program Files (x86)\VMware",
    "C:\Program Files\VMware",
    "C:\Program Files (x86)\Common Files\VMware",
    "C:\Program Files\Common Files\VMware",
    "C:\ProgramData\VMware",
    "$env:APPDATA\VMware",
    "$env:LOCALAPPDATA\VMware"
) | ForEach-Object {
    if (Test-Path $_) {
        $cnt = @(Get-ChildItem $_ -EA SilentlyContinue).Count
        Write-Output "  DIR EXISTS: $_ (items=$cnt)"
    }
}

Write-Output "`n--- 8. INSTALLER FILES ON DISK ---"
$searchRoots = @("$env:USERPROFILE\Desktop", "$env:USERPROFILE\Downloads", "$env:USERPROFILE\Documents", "C:\", "D:\")
foreach ($sr in $searchRoots) {
    if (Test-Path $sr) {
        Get-ChildItem $sr -Depth 2 -Filter "*vmware*" -EA SilentlyContinue | Where-Object { $_.Extension -match '\.(exe|msi|rar|zip|7z|iso)$' } | Select-Object -First 20 | ForEach-Object {
            Write-Output ("  FILE: $($_.FullName) ($([math]::Round($_.Length/1MB,1)) MB, $($_.LastWriteTime.ToString('yyyy-MM-dd HH:mm')))")
        }
    }
}

Write-Output "`n--- 9. RECENT VMWARE / MSI LOGS IN TEMP ---"
$tempDirs = @($env:TEMP, "C:\Windows\Temp") + @(Get-ChildItem "C:\Users\*\AppData\Local\Temp" -Directory -EA SilentlyContinue | ForEach-Object { $_.FullName }) | Select-Object -Unique
$logs = @()
foreach ($td in $tempDirs) {
    if (Test-Path $td) {
        $logs += Get-ChildItem $td -File -EA SilentlyContinue | Where-Object { $_.Name -match '^(vminst|vmmsi|vmware|MSI|vm_).*\.(log|txt)$' }
    }
}
$logs = $logs | Sort-Object LastWriteTime -Descending | Select-Object -First 20
foreach ($lg in $logs) {
    Write-Output ("  LOG: $($lg.FullName) ($([math]::Round($lg.Length/1KB,1)) KB, $($lg.LastWriteTime.ToString('yyyy-MM-dd HH:mm:ss')))")
}

Write-Output "`n--- 10. ERRORS INSIDE TOP 5 RECENT VMINST/VMMSI LOGS ---"
$topLogs = $logs | Where-Object { $_.Name -match '^(vminst|vmmsi|vmware)' } | Select-Object -First 6
foreach ($lg in $topLogs) {
    Write-Output ">>> LOG: $($lg.Name) ($($lg.LastWriteTime.ToString('yyyy-MM-dd HH:mm:ss')))"
    $lines = Get-Content -LiteralPath $lg.FullName -EA SilentlyContinue
    $hits = $lines | Select-String -Pattern 'error|failed|fatal|return value 3|rollback|1603|1612|1618|1605|cannot|denied|corrupt|uninstall|msiexec|already installed|newer version|older version|product code|bootstrap' | Select-Object -Last 25
    foreach ($h in $hits) { Write-Output "  L$($h.LineNumber): $($h.Line)" }
    Write-Output "  --- LAST 12 LINES ---"
    $lines | Select-Object -Last 12 | ForEach-Object { Write-Output "  $_" }
}

Write-Output "`n--- 11. APPLICATION EVENT LOG (MsiInstaller / VMware, last 48h) ---"
Get-WinEvent -FilterHashtable @{ LogName='Application'; StartTime=(Get-Date).AddHours(-48) } -MaxEvents 200 -EA SilentlyContinue |
    Where-Object { $_.ProviderName -match 'MsiInstaller|VMware' -or $_.Message -match 'VMware' } |
    Select-Object -First 25 | ForEach-Object {
        $msg = ($_.Message -replace '\r?\n', ' | ')
        if ($msg.Length -gt 350) { $msg = $msg.Substring(0, 350) + "..." }
        Write-Output "  [$($_.TimeCreated.ToString('MM-dd HH:mm:ss'))] [$($_.ProviderName)/$($_.Id)] $msg"
    }
