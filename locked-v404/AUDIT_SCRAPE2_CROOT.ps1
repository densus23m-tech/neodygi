$ErrorActionPreference = "Continue"
$vmrun = "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe"
$docs = [Environment]::GetFolderPath("MyDocuments")
$hostDir = Join-Path $docs "VMwareBot\Host"

Write-Output "=== FULL C:\ LISTING ON PC SCRAPE 2 RUNNING VMs ==="
$vms = @(& $vmrun -T ws list 2>&1 | Where-Object { $_ -match '\.vmx$' } | Sort-Object)
foreach ($vmx in $vms) {
    $bn = [System.IO.Path]::GetFileNameWithoutExtension($vmx)
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $vmrun
    $psi.Arguments = "-T ws -gu Administrator -gp `"`" listDirectoryInGuest `"$vmx`" `"C:\\`""
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $p = [System.Diagnostics.Process]::Start($psi)
    $out = if ($p.WaitForExit(10000)) { $p.StandardOutput.ReadToEnd() } else { try { $p.Kill() } catch {}; "[TIMEOUT]" }
    try { $p.Dispose() } catch {}
    $items = @($out -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ -and $_ -notmatch '^Directory listing' -and $_ -notmatch '^(Windows|Users|Program Files|ProgramData|PerfLogs|Recovery|System Volume Information|\$|bootmgr|pagefile|hiberfil|ID|Ssc|Zepetto|VBS|VMwareBot|Documents and Settings)' })
    Write-Output ("[$bn] C:\ codes => " + ($items -join " | "))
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
