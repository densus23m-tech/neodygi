<#
.SYNOPSIS
    DIAG_BC33_STOPPED_FORENSICS.ps1 — 100% READ-ONLY forensics on idle PC BC 33:
    1) Exact bridge.log & watchdog logs around 17:15-18:00 (why 36 VMs stopped at 17:42!).
    2) Last 20 lines of vmware.log for 5 sample VMs (crash/OOM vs user poweroff at 17:42!).
    3) Full audit of all .vmx files (MAC duplicates, memsize, vramSize, pshare, MemTrimRate, inventory.vmls).
    4) Pagefile / AutoManagedPagefile / Registry PagingFiles / Event ID 2004 (Resource-Exhaustion-Detector OOM!).
    5) Realtek Ethernet 100Mbps / TxErr=29 driver & Speed/Duplex settings + link-down events (7d).
#>
$ErrorActionPreference = "Continue"
function Log([string]$m) { [Console]::WriteLine($m) }

$docsDir = [Environment]::GetFolderPath("MyDocuments")
$vmRoot  = Join-Path $docsDir "Virtual Machines"
$hostDir = Join-Path $docsDir "VMwareBot\Host"

Log "======================================================================"
Log "  DIAG_BC33_STOPPED_FORENSICS | HOST=$($env:COMPUTERNAME) | $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')"
Log "======================================================================"

# 1. BRIDGE.LOG & WATCHDOG LOGS AROUND 17:15 - 18:00
Log "`n--- [1] BRIDGE.LOG & WATCHDOG LOGS (17:15 - 18:00) ---"
$blog = Join-Path $hostDir "bridge.log"
if (Test-Path $blog) {
    $hits = @(Get-Content $blog -EA SilentlyContinue | Where-Object { $_ -match '2026-12-29 17:(1[5-9]|[2-5][0-9])' })
    Log "bridge.log 17:15-17:59 lines=$($hits.Count) (showing last 40):"
    $hits | Select-Object -Last 40 | ForEach-Object { Log "  $_" }
}
Get-ChildItem $hostDir -Filter "*.log" -EA SilentlyContinue | Where-Object { $_.Name -ne "bridge.log" -and $_.LastWriteTime -gt (Get-Date).AddHours(-24) } | ForEach-Object {
    Log "Other log: $($_.Name) ($($_.Length)B, $($_.LastWriteTime.ToString('HH:mm:ss'))) tail 10:"
    Get-Content $_.FullName -Tail 10 -EA SilentlyContinue | ForEach-Object { Log "  $_" }
}

# 2. PAGEFILE & OOM (EVENT ID 2004 Resource-Exhaustion-Detector) + SYSTEM/APP EVENTS (7 DAYS)
Log "`n--- [2] PAGEFILE CONFIG & LOW-MEMORY (EVENT 2004) / CRASH EVENTS ---"
$cs = Get-CimInstance Win32_ComputerSystem
Log "AutomaticManagedPagefile = $($cs.AutomaticManagedPagefile)"
Get-CimInstance Win32_PageFileSetting -EA SilentlyContinue | ForEach-Object {
    Log "PageFileSetting: Name=$($_.Name) Init=$($_.InitialSize)MB Max=$($_.MaximumSize)MB"
}
$mmReg = Get-ItemProperty "HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management" -EA SilentlyContinue
Log "Reg PagingFiles = $($mmReg.PagingFiles -join '; ') | ExistingPageFiles = $($mmReg.ExistingPageFiles -join '; ')"
$oomEvts = @(Get-WinEvent -FilterHashtable @{LogName='System'; Id=2004; StartTime=(Get-Date).AddDays(-7)} -EA SilentlyContinue)
Log "Resource-Exhaustion-Detector (Event 2004 OOM, 7d): $($oomEvts.Count)"
$oomEvts | Select-Object -First 8 | ForEach-Object {
    Log ("  [{0}] {1}" -f $_.TimeCreated.ToString("MM-dd HH:mm:ss"), (($_.Message -replace '[\r\n]+',' ').Substring(0,[Math]::Min(180,(($_.Message -replace '[\r\n]+',' ').Length)))))
}
$vmxCrash = @(Get-WinEvent -FilterHashtable @{LogName='Application'; Id=1000; StartTime=(Get-Date).AddDays(-3)} -EA SilentlyContinue)
Log "App Crash Event 1000 (3d): $($vmxCrash.Count)"
$vmxCrash | Select-Object -First 8 | ForEach-Object {
    Log ("  [{0}] {1}" -f $_.TimeCreated.ToString("MM-dd HH:mm:ss"), (($_.Message -replace '[\r\n]+',' ').Substring(0,[Math]::Min(160,(($_.Message -replace '[\r\n]+',' ').Length)))))
}

# 3. VMWARE.LOG OF STOPPED VMs (WHY DID THEY STOP AT 17:42?!)
Log "`n--- [3] STOPPED VMs: vmware.log TAIL AROUND 17:42 ---"
$invPath = Join-Path $env:APPDATA "VMware\inventory.vmls"
$invVmx = @()
if (Test-Path $invPath) {
    Get-Content $invPath -EA SilentlyContinue | ForEach-Object {
        if ($_ -match '\.config\s*=\s*"(.+\.vmx)"') {
            if (Test-Path -LiteralPath $matches[1]) { $invVmx += $matches[1] }
        }
    }
}
$invVmx = @($invVmx | Select-Object -Unique)
Log "inventory.vmls valid VMX count = $($invVmx.Count)"
foreach ($idx in @(0, 8, 17, 26, ($invVmx.Count - 1))) {
    if ($idx -lt 0 -or $idx -ge $invVmx.Count) { continue }
    $vf = $invVmx[$idx]; $vn = [System.IO.Path]::GetFileNameWithoutExtension($vf)
    $lp = Join-Path (Split-Path -Parent $vf) "vmware.log"
    if (Test-Path -LiteralPath $lp) {
        $fi = Get-Item -LiteralPath $lp
        Log "`n=== $vn\vmware.log (MTime=$($fi.LastWriteTime.ToString('yyyy-MM-dd HH:mm:ss')), $([math]::Round($fi.Length/1KB,1))KB) tail 18 ==="
        Get-Content -LiteralPath $lp -Tail 18 -EA SilentlyContinue | ForEach-Object { Log "  $_" }
    }
}

# 4. ALL INVENTORY .VMX AUDIT (MACS, MEMSIZE, VRAM, PSHARE, TRIM, DISPLAYNAME)
Log "`n--- [4] ALL INVENTORY .VMX AUDIT ---"
$macMap = @{}; $memMap = @{}; $vramMap = @{}; $pshare = 0; $trim = 0; $hotaddT = 0; $vbtT = 0
foreach ($vf in $invVmx) {
    $vn = [System.IO.Path]::GetFileNameWithoutExtension($vf)
    $txt = Get-Content -LiteralPath $vf -Raw -EA SilentlyContinue
    $mac = if ($txt -match 'ethernet0\.(?:generatedAddress|address)\s*=\s*"([^"]+)"') { $matches[1].ToUpper() } else { "(NONE)" }
    if (-not $macMap.ContainsKey($mac)) { $macMap[$mac] = @() }
    $macMap[$mac] += $vn
    $ms = if ($txt -match '(?m)^memsize\s*=\s*"([^"]+)"') { $matches[1] } else { "(def)" }
    $memMap[$ms] = [int]$memMap[$ms] + 1
    $vr = if ($txt -match '(?m)^svga\.vramSize\s*=\s*"([^"]+)"') { $matches[1] } else { "(def)" }
    $vramMap[$vr] = [int]$vramMap[$vr] + 1
    if ($txt -match '(?m)^sched\.mem\.pshare\.enable\s*=\s*"TRUE"') { $pshare++ }
    if ($txt -match '(?m)^MemTrimRate\s*=') { $trim++ }
    if ($txt -match '(?m)^mem\.hotadd\s*=\s*"TRUE"') { $hotaddT++ }
    if ($txt -match '(?m)^usb\.vbluetooth\.startConnected\s*=\s*"TRUE"') { $vbtT++ }
}
$dupMacs = @($macMap.GetEnumerator() | Where-Object { $_.Value.Count -gt 1 })
Log "Inventory VMX=$($invVmx.Count) | UniqueMACs=$($macMap.Count) | DupMACs=$($dupMacs.Count)"
foreach ($d in $dupMacs) { Log "  [!!! DUP MAC] $($d.Key) -> $($d.Value -join ', ')" }
Log "memsize=$((($memMap.GetEnumerator()|ForEach-Object{"$($_.Key)=$($_.Value)"}) -join ',')) | vramSize=$((($vramMap.GetEnumerator()|ForEach-Object{"$($_.Key)=$($_.Value)"}) -join ','))"
Log "pshare=TRUE:$pshare | MemTrimRate:$trim | hotadd=TRUE:$hotaddT | vbluetooth=TRUE:$vbtT"

# 5. REALTEK ETHERNET 100MBPS / TXERR=29 AUDIT
Log "`n--- [5] ETHERNET NIC 100MBPS / DRIVER / LINK FLAP EVENTS ---"
Get-NetAdapter -Name "Ethernet" -EA SilentlyContinue | ForEach-Object {
    Log "NIC: $($_.InterfaceDescription) | Link=$($_.LinkSpeed) | FullDuplex=$($_.FullDuplex) | Driver=$($_.DriverVersion) ($($_.DriverDate))"
}
Get-NetAdapterAdvancedProperty -Name "Ethernet" -EA SilentlyContinue | Where-Object { $_.RegistryKeyword -match 'SpeedDuplex|EEE|Green|FlowControl|Power|Interrupt' } | ForEach-Object {
    Log "  AdvProp $($_.RegistryKeyword) ($($_.DisplayName)) = $($_.DisplayValue)"
}
$nicEvts = @(Get-WinEvent -FilterHashtable @{LogName='System'; StartTime=(Get-Date).AddDays(-5)} -EA SilentlyContinue | Where-Object { $_.ProviderName -match 'rt640|rtcx|e1|Tcpip|NDIS|NetAdapter' -and $_.Level -le 3 })
Log "NIC/Net System Warnings/Errors (5d): $($nicEvts.Count)"
$nicEvts | Select-Object -First 10 | ForEach-Object {
    Log ("  [{0}] {1} #{2} | {3}" -f $_.TimeCreated.ToString("MM-dd HH:mm:ss"), $_.ProviderName, $_.Id, (($_.Message -replace '[\r\n]+',' ').Substring(0,[Math]::Min(130,(($_.Message -replace '[\r\n]+',' ').Length)))))
}
Log "=== DONE @ $(Get-Date -Format 'HH:mm:ss') ==="
