<#
.SYNOPSIS
    DIAG_BC24_BC34_VM_MISSING.ps1 — Read-only forensic check for missing VMs, VMware GUI/inventory, disk IO, and reboot cause.
#>
$ErrorActionPreference = "SilentlyContinue"
$ProgressPreference = "SilentlyContinue"

Write-Output "=== HOST: $env:COMPUTERNAME | USER: $env:USERNAME | NOW: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') ==="
$os = Get-CimInstance Win32_OperatingSystem
Write-Output "LAST_BOOT: $($os.LastBootUpTime)"

Write-Output "`n=== 1. ACTIVE PROCESSES (VMware / PS / Copy / Top IO) ==="
$procs = Get-CimInstance Win32_Process | Where-Object {
    $_.Name -match 'vmware|powershell|pwsh|cmd|robocopy|xcopy|7z|rar|HostSheet|Watchdog|VMP|explorer|dxdiag|TiWorker|TrustedInstaller|MsMpEng|CompatTelRunner|Defrag|chkdsk'
}
foreach ($p in $procs) {
    if ($p.Name -match '^vmware-vmx') { continue }
    $cl = if ($p.CommandLine) { $p.CommandLine.Substring(0, [Math]::Min(220, $p.CommandLine.Length)) } else { "" }
    Write-Output ("  PID={0} SESS={1} NAME={2} RO={3}MB WO={4}MB CMD={5}" -f $p.ProcessId, $p.SessionId, $p.Name, [math]::Round($p.ReadTransferCount/1MB,1), [math]::Round($p.WriteTransferCount/1MB,1), $cl)
}

Write-Output "`n=== 1b. TOP 10 PROCESSES BY TOTAL DISK IO ==="
Get-CimInstance Win32_Process | Sort-Object { [double]$_.ReadTransferCount + [double]$_.WriteTransferCount } -Descending | Select-Object -First 10 | ForEach-Object {
    $cl = if ($_.CommandLine) { $_.CommandLine.Substring(0, [Math]::Min(140, $_.CommandLine.Length)) } else { "" }
    Write-Output ("  PID={0} NAME={1} READ={2}MB WRITE={3}MB CMD={4}" -f $_.ProcessId, $_.Name, [math]::Round($_.ReadTransferCount/1MB,1), [math]::Round($_.WriteTransferCount/1MB,1), $cl)
}

Write-Output "`n=== 2. RUNNING VMWARE-VMX & GUI WINDOWS ==="
$vmxProcs = @(Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe' OR Name='vmware-vmx-debug.exe'")
Write-Output "VMX_RUNNING_COUNT: $($vmxProcs.Count)"
foreach ($vp in $vmxProcs) {
    $cl = [string]$vp.CommandLine
    $path = if ($cl -match '"([A-Za-z]:\\[^"]+\.vmx)"') { $Matches[1] } elseif ($cl -match '([A-Za-z]:\\[^\r\n"]+?\.vmx)') { $Matches[1] } else { $cl }
    Write-Output ("  VMX PID={0} SESS={1} PATH={2}" -f $vp.ProcessId, $vp.SessionId, $path)
}
$guiProcs = @(Get-Process -Name "vmware" -EA SilentlyContinue)
Write-Output "VMWARE_GUI_COUNT: $($guiProcs.Count)"
foreach ($gp in $guiProcs) {
    Write-Output ("  GUI PID={0} SESS={1} HWND={2} TITLE='{3}' START={4}" -f $gp.Id, $gp.SessionId, $gp.MainWindowHandle, $gp.MainWindowTitle, $gp.StartTime)
}

Write-Output "`n=== 3. DRIVES & VM DIRECTORIES / .VMX FILES ON DISK ==="
Get-PSDrive -PSProvider FileSystem | ForEach-Object {
    Write-Output ("  DRIVE {0}: Free={1}GB Used={2}GB" -f $_.Name, [math]::Round($_.Free/1GB,2), [math]::Round($_.Used/1GB,2))
}
$searchRoots = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
foreach ($d in (Get-PSDrive -PSProvider FileSystem)) {
    $root = $d.Root
    if (-not (Test-Path $root)) { continue }
    Get-ChildItem -LiteralPath $root -Directory -EA SilentlyContinue | Where-Object { $_.Name -match 'VM|Virtual|Clone|Backup|Master|PB|Users' } | ForEach-Object {
        if ($_.Name -eq 'Users') {
            Get-ChildItem -LiteralPath $_.FullName -Directory -EA SilentlyContinue | ForEach-Object {
                $docVm = Join-Path $_.FullName "Documents\Virtual Machines"
                if (Test-Path $docVm) { $null = $searchRoots.Add($docVm) }
                $desk = Join-Path $_.FullName "Desktop"
                if (Test-Path $desk) {
                    Get-ChildItem -LiteralPath $desk -Directory -EA SilentlyContinue | Where-Object { $_.Name -match 'VM|Virtual' } | ForEach-Object { $null = $searchRoots.Add($_.FullName) }
                }
            }
        } else {
            $null = $searchRoots.Add($_.FullName)
        }
    }
}
$allVmx = @()
foreach ($sr in $searchRoots) {
    $dirs = @(Get-ChildItem -LiteralPath $sr -Directory -EA SilentlyContinue)
    $vmxs = @(Get-ChildItem -LiteralPath $sr -Recurse -Depth 3 -Filter "*.vmx" -File -EA SilentlyContinue)
    $vmdks = @(Get-ChildItem -LiteralPath $sr -Recurse -Depth 3 -Filter "*.vmdk" -File -EA SilentlyContinue)
    Write-Output ("  ROOT: {0} | SubDirs={1} | VMX={2} | VMDK={3} | LastWrite={4}" -f $sr, $dirs.Count, $vmxs.Count, $vmdks.Count, (Get-Item -LiteralPath $sr).LastWriteTime)
    if ($dirs.Count -gt 0 -and $dirs.Count -le 60) {
        $dirSummary = ($dirs | Sort-Object Name | ForEach-Object {
            $vc = @(Get-ChildItem -LiteralPath $_.FullName -Filter "*.vmx" -File -EA SilentlyContinue).Count
            $lc = @(Get-ChildItem -LiteralPath $_.FullName -Filter "*.lck" -Directory -EA SilentlyContinue).Count
            "$($_.Name)(vmx=$vc,lck=$lc)"
        }) -join ", "
        Write-Output "    DIRS: $dirSummary"
    }
    $allVmx += $vmxs
}
Write-Output "TOTAL_VMX_FOUND: $($allVmx.Count)"
if ($allVmx.Count -gt 0) {
    $allVmx | Sort-Object FullName | Select-Object -First 60 | ForEach-Object {
        $dn = (Select-String -LiteralPath $_.FullName -Pattern '^\s*displayName\s*=\s*"([^"]*)"' -EA SilentlyContinue | Select-Object -First 1)
        $dnVal = if ($dn) { $dn.Matches[0].Groups[1].Value } else { "" }
        Write-Output ("    VMX: {0} | displayName='{1}' | Mod={2}" -f $_.FullName, $dnVal, $_.LastWriteTime.ToString("MM-dd HH:mm"))
    }
}

Write-Output "`n=== 4. APPDATA\VMWARE (inventory.vmls & preferences.ini) ==="
$userDirs = Get-ChildItem "C:\Users" -Directory -EA SilentlyContinue
foreach ($u in $userDirs) {
    $vmApp = Join-Path $u.FullName "AppData\Roaming\VMware"
    if (Test-Path $vmApp) {
        Write-Output "  FOLDER: $vmApp"
        Get-ChildItem -LiteralPath $vmApp -EA SilentlyContinue | Sort-Object LastWriteTime -Descending | ForEach-Object {
            Write-Output ("    FILE: {0} | Size={1} | Mod={2}" -f $_.Name, $_.Length, $_.LastWriteTime.ToString("yyyy-MM-dd HH:mm:ss"))
        }
        $inv = Join-Path $vmApp "inventory.vmls"
        if (Test-Path $inv) {
            $invLines = @(Get-Content -LiteralPath $inv -EA SilentlyContinue)
            $invIds = @($invLines | Where-Object { $_ -match '\.id\s*=' })
            Write-Output "    INVENTORY_LINES=$($invLines.Count) | VM_ENTRIES=$($invIds.Count)"
            $invLines | Select-Object -First 25 | ForEach-Object { Write-Output "      INV: $_" }
        }
        $pref = Join-Path $vmApp "preferences.ini"
        if (Test-Path $pref) {
            $prefLines = @(Get-Content -LiteralPath $pref -EA SilentlyContinue)
            Write-Output "    PREFS_LINES=$($prefLines.Count)"
            $prefLines | Where-Object { $_ -match 'openedObj|session\.window|library|currentObj|mruVM|exit\.vmAction' } | Select-Object -First 40 | ForEach-Object { Write-Output "      PREF: $_" }
        }
    }
}

Write-Output "`n=== 5. RECYCLE BIN CHECK (recent deleted files) ==="
try {
    $shell = New-Object -ComObject Shell.Application
    $rb = $shell.NameSpace(0xA)
    $items = @($rb.Items())
    Write-Output "RECYCLE_BIN_COUNT: $($items.Count)"
    $items | Select-Object -First 25 | ForEach-Object {
        Write-Output ("  RB: Name={0} | OrigLoc={1} | DelDate={2}" -f $_.Name, $rb.GetDetailsOf($_, 1), $rb.GetDetailsOf($_, 2))
    }
} catch { Write-Output "RB_ERR: $_" }

Write-Output "`n=== 6. WINDOWS EVENT LOGS (Last 3 Hours: System + App errors/shutdown/reboot) ==="
$since = (Get-Date).AddHours(-3)
Get-WinEvent -FilterHashtable @{ LogName='System'; StartTime=$since } -EA SilentlyContinue | Where-Object {
    $_.Id -in @(41,1074,1076,6005,6006,6008,1001,7031,7034) -or $_.Level -le 2
} | Select-Object -First 25 | ForEach-Object {
    $msg = ($_.Message -replace "`r?`n", " ")
    if ($msg.Length -gt 200) { $msg = $msg.Substring(0,200) }
    Write-Output ("  SYS [{0}] ID={1} SRC={2} LVL={3}: {4}" -f $_.TimeCreated.ToString("HH:mm:ss"), $_.Id, $_.ProviderName, $_.LevelDisplayName, $msg)
}
Get-WinEvent -FilterHashtable @{ LogName='Application'; StartTime=$since; Level=1,2 } -EA SilentlyContinue | Select-Object -First 20 | ForEach-Object {
    $msg = ($_.Message -replace "`r?`n", " ")
    if ($msg.Length -gt 200) { $msg = $msg.Substring(0,200) }
    Write-Output ("  APP [{0}] ID={1} SRC={2}: {3}" -f $_.TimeCreated.ToString("HH:mm:ss"), $_.Id, $_.ProviderName, $msg)
}

Write-Output "`n=== 7. VMWAREBOT HOST CONFIG & RECENT LOGS ==="
foreach ($hd in @("C:\Users\Administrator\Documents\VMwareBot\Host", "$env:USERPROFILE\Documents\VMwareBot\Host", "C:\VMwareBot\Host")) {
    if (Test-Path $hd) {
        Write-Output "  HOSTDIR: $hd"
        $cfg = Join-Path $hd "config.ini"
        if (Test-Path $cfg) {
            Write-Output "  --- config.ini ---"
            Get-Content -LiteralPath $cfg | ForEach-Object { if ($_ -notmatch 'SecretToken|Password') { Write-Output "    $_" } }
        }
        Get-ChildItem -LiteralPath $hd -Filter "*.log" -EA SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 4 | ForEach-Object {
            Write-Output "  --- LOG $($_.Name) (Mod=$($_.LastWriteTime)) ---"
            Get-Content -LiteralPath $_.FullName -Tail 25 -EA SilentlyContinue | ForEach-Object { Write-Output "    $_" }
        }
        break
    }
}

Write-Output "`n=== 8. LCK OWNERSHIP CHECK (Running VMX vs vmware.exe GUI) ==="
$gPids = @($guiProcs | ForEach-Object { $_.Id })
$withGui = 0; $noGui = 0
foreach ($vp in $vmxProcs) {
    $cl = [string]$vp.CommandLine
    $vmxPath = if ($cl -match '"([A-Za-z]:\\[^"]+\.vmx)"') { $Matches[1] } elseif ($cl -match '([A-Za-z]:\\[^\r\n"]+?\.vmx)') { $Matches[1] } else { "" }
    if (-not $vmxPath) { continue }
    $lckDir = "$vmxPath.lck"
    $ok = $false
    if (Test-Path $lckDir) {
        foreach ($lf in @(Get-ChildItem -LiteralPath $lckDir -Filter "*.lck" -File -EA SilentlyContinue)) {
            $t = [System.IO.File]::ReadAllText($lf.FullName)
            foreach ($m in [regex]::Matches($t, '(?i)(\d+)-\d+\(vmware\.exe\)')) {
                if ($gPids -contains [int]$m.Groups[1].Value) { $ok = $true; break }
            }
        }
    }
    if ($ok) { $withGui++ } else { $noGui++ }
}
Write-Output "LCK_ATTACH: WithLiveGui=$withGui | DetachedNoGui=$noGui"
Write-Output "=== DIAG DONE ==="
