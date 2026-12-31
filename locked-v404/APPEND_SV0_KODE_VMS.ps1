<#
.SYNOPSIS
    APPEND_SV0_KODE_VMS.ps1 v1.0
    Menambahkan 'SV0' di belakang file kode C:\ seluruh VM PB berjalan (0% restart VM, 0% ubah idpw.txt):
      - Menghapus nama server (+ nomor channel 1-3 digit opsional): training, beginner, public, expert, clan, normal, premium, war
      - Menghapus token SV0..SV8 lama agar tidak duplikat, lalu meletakkan 'SV0' di paling belakang
      - Mode Scrape2: otomatis SKIP VM WEB (hanya VM PB in-game yg punya file kode IVOS/OC/AQC/KICK/BPR)
      - Mode Jaslog : menargetkan semua VM berjalan yg punya file kode absen*
#>
param(
    [ValidateSet("AUTO", "SCRAPE2", "JASLOG")]
    [string]$Mode = "AUTO",
    [int]$BatchSize = 6
)

$ErrorActionPreference = "Continue"
$hostPc = hostname
[Console]::WriteLine("=== APPEND_SV0_KODE_VMS v1.0 START | Host=$hostPc | Mode=$Mode | Time=$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') ===")

$vmrun = ""
foreach ($c in @(
    "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe",
    "C:\Program Files\VMware\VMware Workstation\vmrun.exe",
    "C:\Program Files (x86)\VMware\VMware VIX\vmrun.exe",
    "C:\Program Files\VMware\VMware VIX\vmrun.exe"
)) {
    if (Test-Path -LiteralPath $c) { $vmrun = $c; break }
}
if (-not $vmrun) {
    [Console]::WriteLine("[FATAL] vmrun.exe tidak ditemukan!")
    exit 1
}

function Invoke-Vmrun([string]$argStr, [int]$timeoutMs = 15000) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $vmrun
    $psi.Arguments = $argStr
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $p = [System.Diagnostics.Process]::Start($psi)
    $tOut = $p.StandardOutput.ReadToEndAsync()
    $tErr = $p.StandardError.ReadToEndAsync()
    if (-not $p.WaitForExit($timeoutMs)) {
        try { $p.Kill() } catch {}
        return [PSCustomObject]@{ ExitCode = -999; Out = "[TIMEOUT]" }
    }
    $txt = (($tOut.GetAwaiter().GetResult()) + "`n" + ($tErr.GetAwaiter().GetResult())).Trim()
    return [PSCustomObject]@{ ExitCode = $p.ExitCode; Out = $txt }
}

$listRes = Invoke-Vmrun "-T ws list" 15000
$vms = @($listRes.Out -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ -match '\.vmx$' } | Sort-Object {
    $bn = [System.IO.Path]::GetFileNameWithoutExtension($_)
    if ($bn -match '(\d+)') { [int]$Matches[1] } else { 9999 }
}, { $_ })

[Console]::WriteLine("[0] Running VMs terdeteksi: $($vms.Count)")
if ($vms.Count -eq 0) {
    [Console]::WriteLine("[SKIP] 0 VM menyala.")
    exit 0
}

$tmpDir = Join-Path $env:TEMP ("sv0_kode_" + [Guid]::NewGuid().ToString("N").Substring(0,8))
New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null

# Helper script untuk dijalankan di dalam guest Windows (0% sentuh idpw.txt / file sistem!)
$guestPs1 = Join-Path $tmpDir "sv0_guest.ps1"
$guestCode = @'
param([string]$Mode)
$ErrorActionPreference = "Continue"
$files = @(Get-ChildItem -LiteralPath "C:\" -File -Force -EA SilentlyContinue | Where-Object {
    $_.Length -le 64 -and
    $_.Extension -eq "" -and
    $_.Name -notmatch '^(pagefile|hiberfil|swapfile|bootmgr|BOOTNXT|NTDETECT|ntldr|IO|MSDOS|AUTOEXEC|CONFIG|Recovery|DumpStack)$'
})

$candidates = @()
foreach ($f in $files) {
    $n = $f.Name.Trim()
    if ($Mode -eq "SCRAPE2") {
        if ($n -match '(?i)\b(IVOS|OC|AQC|KICK|BPR|SSA|SSQC)\b') { $candidates += $f }
    } elseif ($Mode -eq "JASLOG") {
        if ($n -match '(?i)absen|resetan|reset\b') { $candidates += $f }
    } else {
        if ($n -match '(?i)\b(IVOS|OC|AQC|KICK|BPR)\b|absen|resetan') { $candidates += $f }
    }
}

if ($candidates.Count -eq 0) {
    Set-Content -LiteralPath "C:\Windows\Temp\sv0_res.txt" -Value "SKIP|NO_MATCH|FILES=$(($files | ForEach-Object { $_.Name }) -join ';')" -Encoding UTF8 -Force
    exit 0
}

$outLines = @()
foreach ($f in $candidates) {
    $old = $f.Name.Trim()
    # 1. Hapus nama server (+ optional channel 1-3 digit)
    $clean = [regex]::Replace($old, '(?i)\b(training|beginner|public|expert|clan|normal|premium|war)(?:\s+\d{1,3})?\b', ' ')
    # 2. Hapus SV0..SV8 lama agar tidak duplikat lalu tambahkan SV0 di belakang
    $clean = [regex]::Replace($clean, '(?i)\bSV[0-8]\b', ' ')
    $clean = [regex]::Replace($clean, '\s+', ' ').Trim()
    $newName = if ($clean) { "$clean SV0" } else { "$old SV0" }
    if ($newName -ceq $old) {
        $outLines += "ALREADY_OK|$old"
    } else {
        try {
            $dst = Join-Path "C:\" $newName
            if ((Test-Path -LiteralPath $dst) -and ($old -ine $newName)) {
                Remove-Item -LiteralPath $f.FullName -Force -EA Stop
            } else {
                # Case-only rename on Windows needs temp hop
                if ($old -ieq $newName) {
                    $tmpName = "_sv0_tmp_" + (Get-Random)
                    Rename-Item -LiteralPath $f.FullName -NewName $tmpName -Force -EA Stop
                    Rename-Item -LiteralPath (Join-Path "C:\" $tmpName) -NewName $newName -Force -EA Stop
                } else {
                    Rename-Item -LiteralPath $f.FullName -NewName $newName -Force -EA Stop
                }
            }
            $outLines += "RENAMED|$old -> $newName"
        } catch {
            $outLines += "ERR|$old|$($_.Exception.Message)"
        }
    }
}
Set-Content -LiteralPath "C:\Windows\Temp\sv0_res.txt" -Value ($outLines -join " || ") -Encoding UTF8 -Force
exit 0
'@
[System.IO.File]::WriteAllText($guestPs1, $guestCode, (New-Object System.Text.UTF8Encoding($false)))

$renamedCnt = 0
$alreadyOkCnt = 0
$skippedCnt = 0
$errCnt = 0

for ($i = 0; $i -lt $vms.Count; $i++) {
    $vp = $vms[$i]
    $bn = [System.IO.Path]::GetFileNameWithoutExtension($vp)
    if ($Mode -eq "SCRAPE2" -and $bn -match '(?i)WEB|CHANGE_PW|SCRAPE_WEB') {
        $skippedCnt++
        [Console]::WriteLine("  [$($i+1)/$($vms.Count)] $bn | SKIP (VM WEB bukan VM PB)")
        continue
    }

    $cp = Invoke-Vmrun ('-T ws -gu Administrator -gp "" copyFileFromHostToGuest "' + $vp + '" "' + $guestPs1 + '" "C:\Windows\Temp\sv0_guest.ps1"') 15000
    if ($cp.ExitCode -ne 0) {
        $errCnt++
        [Console]::WriteLine("  [$($i+1)/$($vms.Count)] $bn | COPY_ERR: $($cp.Out)")
        continue
    }
    $run = Invoke-Vmrun ('-T ws -gu Administrator -gp "" runProgramInGuest "' + $vp + '" "C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -NonInteractive -ExecutionPolicy Bypass -File C:\Windows\Temp\sv0_guest.ps1 -Mode ' + $Mode) 20000
    $localRes = Join-Path $tmpDir ("res_" + $i + ".txt")
    $get = Invoke-Vmrun ('-T ws -gu Administrator -gp "" copyFileFromGuestToHost "' + $vp + '" "C:\Windows\Temp\sv0_res.txt" "' + $localRes + '"') 12000
    $null = Invoke-Vmrun ('-T ws -gu Administrator -gp "" deleteFileInGuest "' + $vp + '" "C:\Windows\Temp\sv0_guest.ps1"') 8000
    $null = Invoke-Vmrun ('-T ws -gu Administrator -gp "" deleteFileInGuest "' + $vp + '" "C:\Windows\Temp\sv0_res.txt"') 8000

    $resTxt = if ($get.ExitCode -eq 0 -and (Test-Path -LiteralPath $localRes)) { (Get-Content -LiteralPath $localRes -Raw).Trim() } else { "NO_RESULT (runExit=$($run.ExitCode))" }
    if ($resTxt -match 'RENAMED\|') { $renamedCnt++ }
    elseif ($resTxt -match 'ALREADY_OK\|') { $alreadyOkCnt++ }
    elseif ($resTxt -match 'SKIP\|') { $skippedCnt++ }
    else { $errCnt++ }
    [Console]::WriteLine("  [$($i+1)/$($vms.Count)] $bn | $resTxt")
}

try { Remove-Item -LiteralPath $tmpDir -Recurse -Force -EA SilentlyContinue } catch {}
[Console]::WriteLine("======================================================================")
[Console]::WriteLine("SV0_SUMMARY|PC=$hostPc|Mode=$Mode|Total=$($vms.Count)|Renamed=$renamedCnt|AlreadyOK=$alreadyOkCnt|Skipped=$skippedCnt|Err=$errCnt")
[Console]::WriteLine("=== APPEND_SV0_KODE_VMS v1.0 END ===")
exit 0
