$ErrorActionPreference = "Continue"
$vmrun = "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe"
$docs = [Environment]::GetFolderPath("MyDocuments")
$hostDir = Join-Path $docs "VMwareBot\Host"

Write-Output "=== FULL C:\ LISTING ON PC SCRAPE 2 RUNNING VMs ==="
$vms = @(& $vmrun -T ws list 2>&1 | Where-Object { $_ -match '\.vmx$' } | Sort-Object)
foreach ($vmx in $vms) {
    $bn = [System.IO.Path]::GetFileNameWithoutExtension($vmx)
    $out = (& $vmrun -T ws -gu Administrator -gp "" listDirectoryInGuest "$vmx" "C:\" 2>&1) -join " | "
    Write-Output "[$bn] C:\ => $out"
}

Write-Output "`n=== LAST 35 LINES OF bridge.log ==="
$bl = Join-Path $hostDir "bridge.log"
if (Test-Path -LiteralPath $bl) {
    Get-Content -LiteralPath $bl -Tail 35 -EA SilentlyContinue | ForEach-Object { Write-Output "  $_" }
}

Write-Output "`n=== queue\scrape_cmds & queue\requests ==="
foreach ($sub in @("queue\scrape_cmds", "queue\requests", "queue\heartbeats")) {
    $p = Join-Path $docs ("VMwareBot\" + $sub)
    if (Test-Path -LiteralPath $p) {
        Write-Output "--- $sub ---"
        Get-ChildItem -LiteralPath $p -EA SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 12 | ForEach-Object {
            $txt = if ($_.Length -lt 1500) { ((Get-Content -LiteralPath $_.FullName -Raw -EA SilentlyContinue) -replace '\r?\n',' ') } else { "($($_.Length)B)" }
            Write-Output ("  " + $_.Name + " [" + $_.LastWriteTime.ToString("HH:mm:ss") + "] " + $txt)
        }
    }
}
