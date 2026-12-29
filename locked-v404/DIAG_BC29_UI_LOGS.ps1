<#
.SYNOPSIS
    DIAG_BC29_UI_LOGS.ps1 — Read-only check of vmware-ui-1632.log, vmware-ui-13748.log, and vmware-vix logs around 17:39-17:44 on PC BC 29.
#>
$ErrorActionPreference = "Continue"
function Log([string]$m) { [Console]::WriteLine($m) }

$tmpDir = "C:\Users\Administrator\AppData\Local\Temp\vmware-Administrator"
$progData = "C:\ProgramData\VMware"
Log "=== DIAG_BC29_UI_LOGS @ $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') ==="

Log "`n--- [1] ALL vmware-ui*.log in $tmpDir ---"
foreach ($f in @(Get-ChildItem -LiteralPath $tmpDir -Filter "vmware-ui-*.log" -EA SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 6)) {
    Log "  FILE: $($f.Name) | $($f.Length) B | $($f.LastWriteTime.ToString('yyyy-MM-dd HH:mm:ss'))"
    $hits = @(Get-Content -LiteralPath $f.FullName -EA SilentlyContinue | Where-Object {
        $_ -match '17:39:|17:40:|17:41:|17:42:|17:43:|17:44:' -or $_ -match '(?i)(VM 36|TB 4|VM TB 4|vmlist39)'
    } | Select-Object -Last 100)
    Log "  Matched lines: $($hits.Count)"
    foreach ($h in $hits) { Log "    $h" }
}

Log "`n--- [2] ALL files in $tmpDir modified between 17:39 and 17:44 ---"
$tStart = (Get-Date).Date.AddHours(17).AddMinutes(39)
$tEnd   = (Get-Date).Date.AddHours(17).AddMinutes(45)
$midFiles = @(Get-ChildItem -LiteralPath $tmpDir -File -EA SilentlyContinue | Where-Object { $_.LastWriteTime -ge $tStart -and $_.LastWriteTime -le $tEnd } | Sort-Object LastWriteTime)
Log "  Count=$($midFiles.Count)"
foreach ($mf in ($midFiles | Select-Object -First 30)) {
    Log "  FILE: $($mf.Name) | $($mf.Length) B | $($mf.LastWriteTime.ToString('HH:mm:ss'))"
    $hits = @(Get-Content -LiteralPath $mf.FullName -EA SilentlyContinue | Where-Object { $_ -match '(?i)(VM 36|TB 4|error|fail|power|abort|timeout|exit|cannot|memory|vix|connect|vmx)' } | Select-Object -Last 15)
    foreach ($h in $hits) { Log "    $h" }
}

Log "`n--- [3] CHECK VMwareHostd / VMAuthdService / ProgramData logs ---"
foreach ($d in @("C:\ProgramData\VMware\logs", "C:\ProgramData\VMware\VMware Workstation", "C:\Windows\Temp\vmware-SYSTEM")) {
    if (-not (Test-Path -LiteralPath $d)) { continue }
    foreach ($f in @(Get-ChildItem -LiteralPath $d -File -EA SilentlyContinue | Where-Object { $_.LastWriteTime -ge (Get-Date).Date.AddHours(17) } | Sort-Object LastWriteTime -Descending | Select-Object -First 8)) {
        Log "  LOG: $($f.FullName) | $($f.Length) B | $($f.LastWriteTime.ToString('HH:mm:ss'))"
        $hits = @(Get-Content -LiteralPath $f.FullName -EA SilentlyContinue | Where-Object { $_ -match '17:4[0-4]:|(?i)(VM 36|error|fail|oom|memory|kill|exit|vmx)' } | Select-Object -Last 25)
        foreach ($h in $hits) { Log "    $h" }
    }
}

Log "`n--- [4] CHECK ALL 36 VM vmware.log FIRST LINES & VM 36 LAST BOOT ---"
$vmRoot = Join-Path ([Environment]::GetFolderPath("MyDocuments")) "Virtual Machines"
foreach ($i in 28..36) {
    $d = Join-Path $vmRoot "VM $i"
    $lf = Join-Path $d "vmware.log"
    $l0 = Join-Path $d "vmware-0.log"
    $l1 = Join-Path $d "vmware-1.log"
    $info = @()
    foreach ($p in @($lf, $l0, $l1)) {
        if (Test-Path $p) {
            $fi = Get-Item $p
            $first = (Get-Content $p -TotalCount 1)
            $ts1 = if ($first -match '^(\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2})') { $Matches[1] } else { "?" }
            $info += "$($fi.Name)[$ts1 -> $($fi.LastWriteTime.ToString('HH:mm:ss')), $($fi.Length)B]"
        }
    }
    Log "  VM $i : $($info -join ' | ')"
}

Log "`n--- [5] CHECK RESTORE_PC_SNAPSHOT / active_vms_snapshot / VM 36 vmrun process? ---"
$snap = Join-Path ([Environment]::GetFolderPath("MyDocuments")) "VMwareBot\Host\active_vms_snapshot.txt"
if (Test-Path $snap) {
    Log "  active_vms_snapshot.txt lines:"
    Get-Content $snap | ForEach-Object { Log "    $_" }
}

Log "=== DIAG_BC29_UI_LOGS END ==="
exit 0
