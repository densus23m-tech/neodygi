<#
.SYNOPSIS
    DIAG_BC36_INVENTORY.ps1 — 100% Read-Only diagnostic untuk investigasi VMware Workstation Library kosong di PC BC 36.
    Tidak mengubah file apa pun dan tidak mematikan/merestart VM atau VMware.
#>
$ErrorActionPreference = "Continue"

function Log([string]$m) { [Console]::WriteLine($m) }

$docsDir = [Environment]::GetFolderPath("MyDocuments")
$appData = [Environment]::GetFolderPath("ApplicationData")
$hostDir = Join-Path $docsDir "VMwareBot\Host"

Log "=== DIAG_BC36_INVENTORY @ $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') ==="
Log "HOST=$env:COMPUTERNAME | USER=$(whoami) | APPDATA=$appData | DOCS=$docsDir"

Log "`n--- [1] ALL USER PROFILES & APPDATA\VMware FILES ---"
foreach ($u in @(Get-ChildItem "C:\Users" -Directory -EA SilentlyContinue)) {
    $vmwDir = Join-Path $u.FullName "AppData\Roaming\VMware"
    if (Test-Path -LiteralPath $vmwDir) {
        Log "  DIR: $vmwDir"
        foreach ($f in @(Get-ChildItem -LiteralPath $vmwDir -Force -EA SilentlyContinue | Sort-Object Name)) {
            Log ("    {0,-35} {1,10} B  {2}" -f $f.Name, $f.Length, $f.LastWriteTime.ToString("yyyy-MM-dd HH:mm:ss"))
        }
    }
}

Log "`n--- [2] RAW CONTENT OF APPDATA\VMware\inventory.vmls (+ any bak/tmp) ---"
$vmwAppDir = Join-Path $appData "VMware"
if (Test-Path -LiteralPath $vmwAppDir) {
    foreach ($f in @(Get-ChildItem -LiteralPath $vmwAppDir -Force -EA SilentlyContinue | Where-Object { $_.Name -match '(?i)inventory' })) {
        Log "  === FILE: $($f.FullName) ($($f.Length) B, $($f.LastWriteTime.ToString('yyyy-MM-dd HH:mm:ss'))) ==="
        if ($f.Length -eq 0) {
            Log "    <EMPTY 0 BYTES>"
        } else {
            $lines = @(Get-Content -LiteralPath $f.FullName -EA SilentlyContinue)
            Log "    TotalLines=$($lines.Count)"
            foreach ($ln in ($lines | Select-Object -First 80)) { Log "    $ln" }
            if ($lines.Count -gt 80) { Log "    ... ($($lines.Count - 80) more lines)" }
        }
    }
}

Log "`n--- [3] RUNNING VMWARE PROCESSES (vmware.exe & vmware-vmx.exe) ---"
$guiProcs = @(Get-CimInstance Win32_Process -Filter "Name='vmware.exe'" -EA SilentlyContinue)
Log "  vmware.exe count = $($guiProcs.Count)"
foreach ($gp in $guiProcs) {
    $owner = ""
    try { $o = Invoke-CimMethod -InputObject $gp -MethodName GetOwner -EA SilentlyContinue; $owner = "$($o.Domain)\$($o.User)" } catch {}
    $sess = try { (Get-Process -Id $gp.ProcessId -EA SilentlyContinue).SessionId } catch { -1 }
    Log ("    GUI PID={0} SESS={1} OWNER={2} START={3} CMD={4}" -f $gp.ProcessId, $sess, $owner, $gp.CreationDate, $gp.CommandLine)
}

$runningVmxSet = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
$vmxProcs = @(Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe'" -EA SilentlyContinue)
Log "  vmware-vmx.exe count = $($vmxProcs.Count)"
foreach ($vp in $vmxProcs) {
    $cl = [string]$vp.CommandLine
    $m = [regex]::Match($cl, '"([^"]+\.vmx)"', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
    if (-not $m.Success) { $m = [regex]::Match($cl, '([A-Za-z]:\\[^\s"]+\.vmx)', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase) }
    if ($m.Success) {
        $null = $runningVmxSet.Add($m.Groups[1].Value)
    }
}
Log "  Unique running .vmx paths = $($runningVmxSet.Count)"

Log "`n--- [4] ALL .VMX FILES ON DISK (Documents, C:\, D:\, E:\) ---"
$roots = New-Object 'System.Collections.Generic.List[string]'
foreach ($cand in @(
    (Join-Path $docsDir "Virtual Machines"),
    (Join-Path $docsDir "Virtual Machine"),
    "C:\Virtual Machines",
    "C:\Virtual Machine",
    "D:\Virtual Machines",
    "D:\Virtual Machine",
    "D:\",
    "E:\Virtual Machines",
    "E:\Virtual Machine"
)) {
    if (Test-Path -LiteralPath $cand) { $roots.Add($cand) }
}
foreach ($rv in $runningVmxSet) {
    $p1 = Split-Path -Parent (Split-Path -Parent $rv)
    if ($p1 -and (Test-Path -LiteralPath $p1) -and -not ($roots -contains $p1)) { $roots.Add($p1) }
}

$seenVmx = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
$allVmx = New-Object 'System.Collections.Generic.List[object]'
foreach ($r in $roots) {
    Log "  SCAN ROOT: $r"
    $found = @(Get-ChildItem -LiteralPath $r -Filter "*.vmx" -File -Recurse -Depth 3 -EA SilentlyContinue)
    foreach ($f in $found) {
        if (-not $seenVmx.Add($f.FullName)) { continue }
        $disp = ""; $uuid = ""; $guest = ""
        try {
            foreach ($ln in [System.IO.File]::ReadAllLines($f.FullName, [System.Text.Encoding]::Default)) {
                if ($ln -match '^\s*displayName\s*=\s*"([^"]*)"') { $disp = $Matches[1] }
                elseif ($ln -match '^\s*uuid\.bios\s*=\s*"([^"]*)"') { $uuid = $Matches[1] }
                elseif ($ln -match '^\s*guestOS\s*=\s*"([^"]*)"') { $guest = $Matches[1] }
            }
        } catch {}
        $isRun = $runningVmxSet.Contains($f.FullName)
        $allVmx.Add([PSCustomObject]@{
            Path = $f.FullName
            Disp = $disp
            Uuid = $uuid
            Guest = $guest
            Run = $isRun
            LastWrite = $f.LastWriteTime.ToString("yyyy-MM-dd HH:mm")
        })
    }
}
Log "  TOTAL .VMX FOUND ON DISK: $($allVmx.Count)"
foreach ($v in ($allVmx | Sort-Object Path)) {
    Log ("  VMX | RUN={0,-5} | DISP='{1}' | GUEST='{2}' | UUID='{3}' | PATH={4}" -f $v.Run, $v.Disp, $v.Guest, $v.Uuid, $v.Path)
}

Log "`n--- [5] CHECK OTHER BACKUPS / CONFIG / FOLDER_LAYOUT ---"
foreach ($fp in @(
    (Join-Path $hostDir "folder_layout.json"),
    (Join-Path $hostDir "config.ini")
)) {
    if (Test-Path -LiteralPath $fp) {
        Log "  === $fp ==="
        foreach ($ln in (Get-Content -LiteralPath $fp -EA SilentlyContinue)) {
            if ($ln -match '(?i)secret|token|password') { Log "    $($ln.Split('=')[0])=***" } else { Log "    $ln" }
        }
    } else { Log "  NOT FOUND: $fp" }
}

Log "`n--- [6] open_vm_v8_test.log (LAST 90 LINES) ---"
$ovLog = Join-Path $hostDir "open_vm_v8_test.log"
if (Test-Path -LiteralPath $ovLog) {
    Log "  LastWrite=$((Get-Item -LiteralPath $ovLog).LastWriteTime.ToString('yyyy-MM-dd HH:mm:ss'))"
    foreach ($ln in (Get-Content -LiteralPath $ovLog -Tail 90 -EA SilentlyContinue)) { Log "  $ln" }
} else { Log "  NOT FOUND" }

Log "`n--- [7] bridge.log (LAST 90 LINES) ---"
$brLog = Join-Path $hostDir "bridge.log"
if (Test-Path -LiteralPath $brLog) {
    Log "  LastWrite=$((Get-Item -LiteralPath $brLog).LastWriteTime.ToString('yyyy-MM-dd HH:mm:ss'))"
    foreach ($ln in (Get-Content -LiteralPath $brLog -Tail 90 -EA SilentlyContinue)) { Log "  $ln" }
} else { Log "  NOT FOUND" }

Log "`n--- [8] VMWARE PREFERENCES.INI (ws.session / openedObj) ---"
$prefPath = Join-Path $appData "VMware\preferences.ini"
if (Test-Path -LiteralPath $prefPath) {
    foreach ($ln in (Get-Content -LiteralPath $prefPath -EA SilentlyContinue | Where-Object { $_ -match '(?i)pref\.(ws\.session|openedObj|autoFit|vmplayer|tray)|defaultVMPath' } | Select-Object -First 60)) {
        Log "  $ln"
    }
}

Log "`n=== DIAG_BC36_INVENTORY END ==="
exit 0
