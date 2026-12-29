$ErrorActionPreference = "Continue"
$vmrun = "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe"
$docs = [Environment]::GetFolderPath("MyDocuments")
$botRoot = Join-Path $docs "VMwareBot"

Write-Output "=== [1] INSPECT scrape_cmds & scrape_results ==="
foreach ($sub in @("queue\scrape_cmds", "queue\scrape_results", "Host\scrape_logs")) {
    $p = Join-Path $botRoot $sub
    if (Test-Path -LiteralPath $p) {
        Write-Output "--- $sub ---"
        Get-ChildItem -LiteralPath $p -EA SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 10 | ForEach-Object {
            Write-Output ("  " + $_.Name + " (" + $_.LastWriteTime.ToString("yyyy-MM-dd HH:mm:ss") + ", " + $_.Length + "b)")
            if ($_.Length -lt 4000) {
                Write-Output ("    " + ((Get-Content -LiteralPath $_.FullName -Raw -EA SilentlyContinue) -replace '\r?\n', ' | '))
            }
        }
    }
}

Write-Output "`n=== [2] STOP IDLE VM WEB 1..4 (ENFORCE <= 10 VMs MAX ON PC SCRAPE 2) ==="
$running = @(& $vmrun -T ws list 2>&1 | Where-Object { $_ -match '\.vmx$' })
Write-Output ("Running BEFORE: " + $running.Count)
$webVms = @($running | Where-Object { $_ -match '(?i)VM\s*WEB' })
foreach ($vmx in $webVms) {
    Write-Output ("Stopping soft: " + $vmx)
    $out = & $vmrun -T ws stop "$vmx" soft 2>&1
    Write-Output ("  soft result: " + ($out -join ' '))
}
Start-Sleep -Seconds 6
$stillWeb = @(& $vmrun -T ws list 2>&1 | Where-Object { $_ -match '(?i)VM\s*WEB.*\.vmx$' })
foreach ($vmx in $stillWeb) {
    Write-Output ("Fallback hard stop: " + $vmx)
    $out = & $vmrun -T ws stop "$vmx" hard 2>&1
    Write-Output ("  hard result: " + ($out -join ' '))
}
Start-Sleep -Seconds 2
$after = @(& $vmrun -T ws list 2>&1 | Where-Object { $_ -match '\.vmx$' })
Write-Output ("Running AFTER: " + $after.Count)
$after | ForEach-Object { Write-Output ("  " + $_) }
