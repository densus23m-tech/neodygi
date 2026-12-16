param()
$ErrorActionPreference = "Stop"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$REC_URL = "https://raw.githubusercontent.com/densus23m-tech/neodygi/f8d5911ffd0c8b9c97a46c6922fc8ece047f706e/locked-v404/TEST_RECOVERY_VM_V1.ps1"
$recScript = Join-Path $env:TEMP "TEST_RECOVERY_VM_V1_LIVE.ps1"
Invoke-WebRequest -Uri $REC_URL -OutFile $recScript -UseBasicParsing -TimeoutSec 45

$vmrun = @("C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe", "C:\Program Files\VMware\VMware Workstation\vmrun.exe") | Where-Object { Test-Path $_ } | Select-Object -First 1
$stateFile = Join-Path ([Environment]::GetFolderPath("MyDocuments")) "VMwareBot\Host\recovery_state.json"
if (Test-Path $stateFile) { Remove-Item $stateFile -Force -ErrorAction SilentlyContinue }

# Pilih 1 VM JOB terakhir (non-TB) yang sedang menyala untuk simulasi
$running = (& $vmrun -T ws list | Select-Object -Skip 1) | Where-Object { $_.Trim() -match '\.vmx$' } | ForEach-Object { $_.Trim() }
$targetVmx = ($running | Where-Object { $_ -notmatch '(?i)\bTB\b|TUMBAL' } | Sort-Object | Select-Object -Last 1)
if (-not $targetVmx) { Write-Output "[ERROR] Tidak ada VM JOB menyala untuk uji!"; exit 1 }
$targetName = [IO.Path]::GetFileNameWithoutExtension($targetVmx)
Write-Output "=== LIVE TEST POIN 3 TARGET: $targetName ($targetVmx) ==="

function Get-VmxPid([string]$vmx) {
    $fn = [IO.Path]::GetFileName($vmx)
    $p = Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe'" -ErrorAction SilentlyContinue | Where-Object { $_.CommandLine -like "*$fn*" } | Select-Object -First 1
    if ($p) { return [int]$p.ProcessId }
    return 0
}

# --- TEST 3A: CLEAN MANUAL POWER OFF -> HARUS 100% SKIP! ---
Write-Output "`n--- [TEST 3A] Simulasi MANUAL POWER OFF ($targetName) -> Harus SKIP 100%! ---"
& $vmrun -T ws stop "$targetVmx" hard | Out-Null
Start-Sleep -Seconds 3
& $recScript -NoPrompt
$pidAfterA = Get-VmxPid $targetVmx
Write-Output "[RESULT 3A] PID setelah recovery=$pidAfterA (HARAP=0 -> $(if ($pidAfterA -eq 0) { 'PASS 100%!' } else { 'FAIL!' }))"

# Nyalakan kembali untuk persiapan Test 3B
Write-Output "`n--- Mempersiapkan [TEST 3B]: Nyalakan $targetName lalu kill paksa proses (simulasi CRASH #1)... ---"
& $vmrun -T ws start "$targetVmx" nogui | Out-Null
Start-Sleep -Seconds 10
$pidBeforeB = Get-VmxPid $targetVmx
if ($pidBeforeB -le 0) { Write-Output "[ERROR] Gagal start persiapan 3B!"; exit 1 }
Stop-Process -Id $pidBeforeB -Force
Start-Sleep -Seconds 3
Write-Output "[TEST 3B] Proses PID=$pidBeforeB di-kill (simulasi CRASH #1) -> jalankan Recovery..."
& $recScript -NoPrompt
Start-Sleep -Seconds 4
$pidAfterB = Get-VmxPid $targetVmx
Write-Output "[RESULT 3B] PID setelah recovery CRASH #1=$pidAfterB (HARAP>0 -> $(if ($pidAfterB -gt 0) { 'PASS 100%!' } else { 'FAIL!' }))"

# --- TEST 3C: CRASH #2 (masih boleh 2/2) -> lalu CRASH #3 (HARUS STOP CIRCUIT BREAKER!) ---
if ($pidAfterB -gt 0) {
    Start-Sleep -Seconds 6
    Stop-Process -Id $pidAfterB -Force
    Start-Sleep -Seconds 3
    Write-Output "`n--- [TEST 3C-1] Simulasi CRASH #2 (retry 2/2 -> masih HARUS pulih) ---"
    & $recScript -NoPrompt
    Start-Sleep -Seconds 4
    $pidAfterC1 = Get-VmxPid $targetVmx
    Write-Output "[RESULT 3C-1] PID setelah recovery CRASH #2=$pidAfterC1 (HARAP>0 -> $(if ($pidAfterC1 -gt 0) { 'PASS 100%!' } else { 'FAIL!' }))"

    if ($pidAfterC1 -gt 0) {
        Start-Sleep -Seconds 6
        Stop-Process -Id $pidAfterC1 -Force
        Start-Sleep -Seconds 3
        Write-Output "`n--- [TEST 3C-2] Simulasi CRASH #3 dalam 1 jam -> HARUS STOP CIRCUIT BREAKER (0 VM nyala)! ---"
        & $recScript -NoPrompt
        $pidAfterC2 = Get-VmxPid $targetVmx
        Write-Output "[RESULT 3C-2] PID setelah CRASH #3=$pidAfterC2 (HARAP=0 -> $(if ($pidAfterC2 -eq 0) { 'PASS 100%!' } else { 'FAIL!' }))"
    }
}

# Bersihkan state uji & kembalikan VM ke kondisi ON bersih
if (Test-Path $stateFile) { Remove-Item $stateFile -Force -ErrorAction SilentlyContinue }
if ((Get-VmxPid $targetVmx) -eq 0) {
    & $vmrun -T ws start "$targetVmx" nogui | Out-Null
    Write-Output "`n[CLEANUP] $targetName dinyalakan kembali & recovery_state.json direset bersih."
}
Write-Output "=== SEMUA UJI LIVE POIN 3 SELESAI ==="
