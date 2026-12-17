$ErrorActionPreference = "Stop"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$docs      = [Environment]::GetFolderPath("MyDocuments")
$desk      = [Environment]::GetFolderPath("Desktop")
$hostDir   = Join-Path $docs "VMwareBot\Host"
$realMacro = Join-Path $docs "_Single X-Code AIO.mcr"
$vault     = Join-Path $hostDir "_Single X-Code AIO.mcr.ORIGINAL_SAFE"

# 1. Pilih salinan asli terbaru di Desktop (_Single X-Code AIO (55).mcr, Revisi 04 Sep 2026)
$srcMacro = Join-Path $desk "_Single X-Code AIO (55).mcr"
if (-not (Test-Path -LiteralPath $srcMacro)) {
    $cand = Get-ChildItem -Path $desk -Filter "_Single X-Code AIO*.mcr" -ErrorAction SilentlyContinue |
        Where-Object { $_.Length -ge 100000 } |
        Sort-Object LastWriteTime -Descending |
        Select-Object -First 1
    if (-not $cand) { throw "Tidak ditemukan _Single X-Code AIO*.mcr asli di Desktop!" }
    $srcMacro = $cand.FullName
}

Copy-Item -LiteralPath $srcMacro -Destination $realMacro -Force
Copy-Item -LiteralPath $srcMacro -Destination $vault -Force
$sz = (Get-Item -LiteralPath $realMacro).Length
$l1 = (Get-Content -LiteralPath $realMacro -TotalCount 1)
Write-Output "[1/3] RESTORED _Single X-Code AIO.mcr ($sz bytes | $l1) dari: $(Split-Path $srcMacro -Leaf)"
Write-Output "      Permanent Vault tersimpan: $vault"

# 2. Update auto_install_vms.ps1 lokal di PC BC 16 ke v2.0 (anti-bug backup & timer!)
$autoUrl = "https://raw.githubusercontent.com/densus23m-tech/neodygi/main/locked-v404/auto_install_vms.ps1?t=" + [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
Invoke-WebRequest -Uri $autoUrl -OutFile (Join-Path $hostDir "auto_install_vms.ps1") -UseBasicParsing -TimeoutSec 30
Write-Output "[2/3] Updated auto_install_vms.ps1 lokal -> v2.0"

# 3. Soft-restart semua VM menyala (4 paralel) agar langsung masuk script GB normal!
$vmrun = @(
    "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe",
    "C:\Program Files\VMware\VMware Workstation\vmrun.exe"
) | Where-Object { Test-Path $_ } | Select-Object -First 1
if (-not $vmrun) { throw "vmrun.exe tidak ditemukan!" }

$vms = @(& $vmrun -T ws list 2>&1 | ForEach-Object { $_.ToString().Trim() } | Where-Object { $_ -match '\.vmx$' })
Write-Output "[3/3] Soft-restarting $($vms.Count) VM (4 paralel) agar langsung jalankan script GB normal..."
$ok = 0; $fail = 0
for ($i = 0; $i -lt $vms.Count; $i += 4) {
    $batch = $vms[$i..([Math]::Min($i + 3, $vms.Count - 1))]
    $procs = @()
    foreach ($v in $batch) {
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $vmrun; $psi.Arguments = "-T ws reset `"$v`" soft"
        $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
        $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
        $procs += [PSCustomObject]@{ P = [System.Diagnostics.Process]::Start($psi); V = $v }
    }
    foreach ($it in $procs) {
        $it.P.WaitForExit(20000) | Out-Null
        $o = ($it.P.StandardOutput.ReadToEnd() + $it.P.StandardError.ReadToEnd()).Trim()
        if ($it.P.ExitCode -eq 0 -and $o -notmatch 'Error:') { $ok++ }
        else {
            $psi2 = New-Object System.Diagnostics.ProcessStartInfo
            $psi2.FileName = $vmrun; $psi2.Arguments = "-T ws reset `"$($it.V)`" hard"
            $psi2.UseShellExecute = $false; $psi2.CreateNoWindow = $true
            $p2 = [System.Diagnostics.Process]::Start($psi2); $p2.WaitForExit(15000) | Out-Null
            if ($p2.ExitCode -eq 0) { $ok++ } else { $fail++ }
        }
    }
}
Write-Output "RECOVERY_BC16_DONE: Reset=$ok/$($vms.Count) (fail=$fail) | Macro=$sz B"
