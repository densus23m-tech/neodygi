param(
    [switch]$SkipStopVm,
    [int]$DelaySec = 5
)

$ErrorActionPreference = "SilentlyContinue"
function Log([string]$msg) {
    Write-Output ("[" + (Get-Date -Format "HH:mm:ss") + "] " + $msg)
}

Log "=== SHUTDOWN PC AMAN (PB Command Center Live Hub) ==="

if (-not $SkipStopVm) {
    $vmrunCandidates = @(
        "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe",
        "C:\Program Files\VMware\VMware Workstation\vmrun.exe"
    )
    $vmrun = $vmrunCandidates | Where-Object { Test-Path $_ } | Select-Object -First 1

    $runningVmx = @()
    if ($vmrun) {
        $rawList = & $vmrun list 2>$null
        foreach ($ln in $rawList) {
            $t = ($ln | Out-String).Trim()
            if ($t -match "\.vmx$") { $runningVmx += $t }
        }
    }

    if ($runningVmx.Count -gt 0) {
        Log ("[1/2] Mematikan " + $runningVmx.Count + " VM aktif terlebih dahulu agar disk VMware aman (6 paralel)...")
        $batchSize = 6
        for ($i = 0; $i -lt $runningVmx.Count; $i += $batchSize) {
            $chunk = $runningVmx[$i..([Math]::Min($i + $batchSize - 1, $runningVmx.Count - 1))]
            $procs = @()
            foreach ($vmx in $chunk) {
                $p = Start-Process -FilePath $vmrun -ArgumentList @("stop", "`"$vmx`"", "hard") -WindowStyle Hidden -PassThru
                if ($p) { $procs += $p }
            }
            foreach ($p in $procs) {
                try { $p.WaitForExit(15000) | Out-Null } catch {}
            }
        }
        Start-Sleep -Seconds 2
        $leftover = @(Get-Process -Name "vmware-vmx" -ErrorAction SilentlyContinue)
        if ($leftover.Count -gt 0) {
            Log ("  Membersihkan " + $leftover.Count + " sisa proses vmware-vmx...")
            Stop-Process -Name "vmware-vmx" -Force -ErrorAction SilentlyContinue
            Start-Sleep -Seconds 1
        }
        Stop-Process -Name "vmware" -Force -ErrorAction SilentlyContinue
        Log "[OK] Seluruh VM telah dimatikan bersih (0 VM menyala)."
    } else {
        $leftover = @(Get-Process -Name "vmware-vmx" -ErrorAction SilentlyContinue)
        if ($leftover.Count -gt 0) {
            Log ("[1/2] Mematikan " + $leftover.Count + " proses vmware-vmx...")
            Stop-Process -Name "vmware-vmx" -Force -ErrorAction SilentlyContinue
            Stop-Process -Name "vmware" -Force -ErrorAction SilentlyContinue
            Start-Sleep -Seconds 1
        } else {
            Log "[1/2] Tidak ada VM aktif (0 VM)."
        }
    }
}

$sec = [Math]::Max(3, [Math]::Min(60, $DelaySec))
Log ("[2/2] Menjalankan shutdown Windows dalam " + $sec + " detik (shutdown.exe /s /t " + $sec + " /f)...")
Start-Process -FilePath "shutdown.exe" -ArgumentList @("/s", "/t", "$sec", "/f", "/c", "`"Shutdown PC via PB Command Center Live Hub`"") -WindowStyle Hidden
Log "[OK] Perintah Shutdown PC berhasil dikirim ke Windows!"
exit 0
