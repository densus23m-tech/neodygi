$ErrorActionPreference = "Continue"
$vmrun = "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe"
$docs = [Environment]::GetFolderPath("MyDocuments")
$botRoot = Join-Path $docs "VMwareBot"
Write-Output "=== AUDIT KICK VMP-222602 ($(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')) ==="
$running = @(& $vmrun -T ws list 2>&1 | Where-Object { $_ -match '\.vmx$' })
Write-Output ("Running VMs: " + $running.Count)

foreach ($vmx in $running) {
    $bn = [System.IO.Path]::GetFileNameWithoutExtension($vmx)
    $tmpIdpw = Join-Path $env:TEMP ("kick_idpw_" + ($bn -replace '\W','_') + ".txt")
    if (Test-Path -LiteralPath $tmpIdpw) { Remove-Item -LiteralPath $tmpIdpw -Force -EA SilentlyContinue }
    # Try Desktop\idpw.txt and C:\ID\idpw.txt
    & $vmrun -T ws -gu Administrator -gp "" copyFileFromGuestToHost "$vmx" "C:\Users\Administrator\Desktop\idpw.txt" "$tmpIdpw" 2>$null | Out-Null
    if (-not (Test-Path -LiteralPath $tmpIdpw)) {
        & $vmrun -T ws -gu Administrator -gp "" copyFileFromGuestToHost "$vmx" "C:\ID\idpw.txt" "$tmpIdpw" 2>$null | Out-Null
    }
    $idpwContent = if (Test-Path -LiteralPath $tmpIdpw) { ((Get-Content -LiteralPath $tmpIdpw -Raw -EA SilentlyContinue) -replace '\r?\n', ' | ').Trim() } else { "(no idpw)" }
    if (Test-Path -LiteralPath $tmpIdpw) { Remove-Item -LiteralPath $tmpIdpw -Force -EA SilentlyContinue }

    $dirOut = & $vmrun -T ws -gu Administrator -gp "" listDirectoryInGuest "$vmx" "C:\" 2>$null
    $kodes = @($dirOut | Where-Object { $_ -match '(?i)IVOS|KICK|OUT|AQC|OC' }) -join ", "
    $procs = & $vmrun -T ws -gu Administrator -gp "" listProcessesInGuest "$vmx" 2>$null
    $hasPb = (@($procs | Where-Object { $_ -match '(?i)PointBlank\.exe' }).Count -gt 0)
    $hasMcr = (@($procs | Where-Object { $_ -match '(?i)MacroRecorder|JITBIT|AutoHotkey|X-Code' }).Count -gt 0)
    $hasZl = (@($procs | Where-Object { $_ -match '(?i)ZLauncher' }).Count -gt 0)
    Write-Output ("$bn | PB=$hasPb MCR=$hasMcr ZL=$hasZl | Kode=[$kodes] | IDPW=[$idpwContent]")
}

Write-Output "`n--- bridge.log tail (last 25) ---"
$bLog = Join-Path $botRoot "Host\bridge.log"
if (Test-Path -LiteralPath $bLog) {
    Get-Content -LiteralPath $bLog -Tail 25 -EA SilentlyContinue
}
Write-Output "`n--- queue\scrape_results & queue\scrape_cmds ---"
foreach ($sub in @("queue\scrape_cmds", "queue\scrape_results")) {
    $p = Join-Path $botRoot $sub
    if (Test-Path -LiteralPath $p) {
        $items = @(Get-ChildItem -LiteralPath $p -EA SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 10)
        Write-Output ("$sub count=" + $items.Count)
        foreach ($it in $items) { Write-Output ("  " + $it.Name + " (" + $it.LastWriteTime.ToString("HH:mm:ss") + ", " + $it.Length + "b)") }
    }
}
