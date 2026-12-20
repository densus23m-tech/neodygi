param(
    [Parameter(Mandatory = $true)]
    [string]$McrUrl,

    [Parameter(Mandatory = $true)]
    [string]$ExpectedSha256,

    [Parameter(Mandatory = $true)]
    [string]$ClanB64,

    [switch]$RestartVms
)

$ErrorActionPreference = "Stop"

try {
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
} catch {}

function Get-FileSha256Lower([string]$path) {
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $fs = [System.IO.File]::OpenRead($path)
        try {
            $hash = $sha.ComputeHash($fs)
            return ([BitConverter]::ToString($hash) -replace "-", "").ToLowerInvariant()
        } finally {
            $fs.Close()
        }
    } finally {
        $sha.Dispose()
    }
}

function Copy-WithRetry([string]$src, [string]$dst, [int]$maxTries = 6) {
    $parent = Split-Path -Parent $dst
    if ($parent -and -not (Test-Path -LiteralPath $parent)) {
        New-Item -ItemType Directory -Path $parent -Force | Out-Null
    }
    for ($t = 1; $t -le $maxTries; $t++) {
        try {
            [System.IO.File]::Copy($src, $dst, $true)
            return
        } catch {
            if ($t -ge $maxTries) { throw }
            Start-Sleep -Milliseconds 900
        }
    }
}

function Resolve-Vmrun {
    $candidates = @(
        "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe",
        "C:\Program Files\VMware\VMware Workstation\vmrun.exe",
        "C:\Program Files (x86)\VMware\VMware VIX\vmrun.exe",
        "C:\Program Files\VMware\VMware VIX\vmrun.exe"
    )
    foreach ($c in $candidates) {
        if (Test-Path -LiteralPath $c) { return $c }
    }
    return ""
}

function Reset-VmsParallel {
    param([string]$VmrunExe, [string[]]$VmxList)
    $ok = 0; $fail = 0
    for ($i = 0; $i -lt $VmxList.Count; $i += 4) {
        $endIdx = [Math]::Min($i + 3, $VmxList.Count - 1)
        $batch = @($VmxList[$i..$endIdx])
        $procs = @()
        foreach ($vmx in $batch) {
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = $VmrunExe
            $psi.Arguments = "-T ws reset `"$vmx`" soft"
            $psi.UseShellExecute = $false
            $psi.CreateNoWindow = $true
            $psi.RedirectStandardOutput = $true
            $psi.RedirectStandardError = $true
            $p = [System.Diagnostics.Process]::Start($psi)
            $tOut = $p.StandardOutput.ReadToEndAsync()
            $tErr = $p.StandardError.ReadToEndAsync()
            $procs += [PSCustomObject]@{ Proc = $p; OutTask = $tOut; ErrTask = $tErr; Vmx = $vmx; Name = [System.IO.Path]::GetFileNameWithoutExtension($vmx) }
        }
        foreach ($item in $procs) {
            $softOk = $false
            $exited = $item.Proc.WaitForExit(18000)
            if (-not $exited) {
                try { $item.Proc.Kill() } catch {}
                try { $item.Proc.WaitForExit(2000) | Out-Null } catch {}
            } else {
                $out = ""
                try { $out = (($item.OutTask.GetAwaiter().GetResult()) + " " + ($item.ErrTask.GetAwaiter().GetResult())).Trim() } catch {}
                if ($item.Proc.ExitCode -eq 0 -and $out -notmatch 'Error:') { $softOk = $true }
            }
            try { $item.Proc.Dispose() } catch {}
            if ($softOk) {
                $ok++
                Write-Output "  [RESTART OK] $($item.Name) (soft)"
            } else {
                Start-Sleep -Milliseconds 400
                $psi2 = New-Object System.Diagnostics.ProcessStartInfo
                $psi2.FileName = $VmrunExe
                $psi2.Arguments = "-T ws reset `"$($item.Vmx)`" hard"
                $psi2.UseShellExecute = $false
                $psi2.CreateNoWindow = $true
                $psi2.RedirectStandardOutput = $true
                $psi2.RedirectStandardError = $true
                $p2 = [System.Diagnostics.Process]::Start($psi2)
                $tOut2 = $p2.StandardOutput.ReadToEndAsync()
                $tErr2 = $p2.StandardError.ReadToEndAsync()
                $ex2 = $p2.WaitForExit(15000)
                $hardOk = $false
                if (-not $ex2) {
                    try { $p2.Kill() } catch {}
                    try { $p2.WaitForExit(2000) | Out-Null } catch {}
                } else {
                    $o2 = ""
                    try { $o2 = (($tOut2.GetAwaiter().GetResult()) + " " + ($tErr2.GetAwaiter().GetResult())).Trim() } catch {}
                    if ($p2.ExitCode -eq 0 -and $o2 -notmatch 'Error:') { $hardOk = $true }
                }
                try { $p2.Dispose() } catch {}
                if ($hardOk) {
                    $ok++
                    Write-Output "  [RESTART OK] $($item.Name) (hard fallback)"
                } else {
                    $fail++
                    Write-Output "  [WARN] Restart gagal: $($item.Name)"
                }
            }
        }
        if ($endIdx -lt ($VmxList.Count - 1)) {
            Start-Sleep -Milliseconds 1200
        }
    }
    return [PSCustomObject]@{ Ok = $ok; Fail = $fail }
}

$tmpRaw = ""
$tmpPatched = ""

try {
    # 1. Decode Nama Clan dari Base64 (100% aman dari spasi / karakter khusus / case-preserving)
    $clanBytes = [Convert]::FromBase64String($ClanB64)
    $clanName = ([System.Text.Encoding]::UTF8.GetString($clanBytes)).Trim()
    if ([string]::IsNullOrWhiteSpace($clanName)) {
        Write-Output "[ERROR] Nama Clan kosong! Membatalkan agar tidak menimpa jadi placeholder."
        exit 1
    }
    if ($clanName -match '[\r\n]') {
        Write-Output "[ERROR] Nama Clan tidak boleh mengandung newline."
        exit 1
    }

    $docsDir   = [Environment]::GetFolderPath("MyDocuments")
    $botRoot   = Join-Path $docsDir "VMwareBot"
    $hostDir   = Join-Path $botRoot "Host"
    $bakDir    = Join-Path $botRoot "Backup_MCR_Asli"
    $realMacro = Join-Path $docsDir "_Single X-Code AIO.mcr"
    $bakMacro  = Join-Path $bakDir "_Single X-Code AIO.mcr"
    $vaultMcr  = Join-Path $hostDir "_Single X-Code AIO.mcr.ORIGINAL_SAFE"
    $instBak   = Join-Path $docsDir "_Single X-Code AIO.mcr.BACKUP_INSTALL"

    Write-Output "================================================================"
    Write-Output " UPDATE SCRIPT _Single X-Code AIO.mcr + CLAN PER PC"
    Write-Output "================================================================"
    Write-Output "Target Documents : $realMacro"
    Write-Output "Clan PC Ini      : $clanName"
    Write-Output "Restart Semua VM : $(if ($RestartVms) { 'YA' } else { 'TIDAK' })"

    # 2. Download Master .mcr terbaru dari Hub
    $ts = Get-Date -Format "yyyyMMdd_HHmmss"
    $tmpRaw = Join-Path $env:TEMP "pb_mcr_raw_$ts.mcr"
    $tmpPatched = Join-Path $env:TEMP "pb_mcr_patched_$ts.mcr"

    Write-Output "[1/5] Mengunduh master script terbaru..."
    $wc = New-Object System.Net.WebClient
    try {
        $wc.DownloadFile($McrUrl, $tmpRaw)
    } finally {
        $wc.Dispose()
    }

    $fiRaw = Get-Item -LiteralPath $tmpRaw
    if ($fiRaw.Length -lt 50000) {
        throw "Ukuran file master terlalu kecil ($($fiRaw.Length) bytes) - batal menimpa!"
    }
    $actualSha = Get-FileSha256Lower $tmpRaw
    if ($actualSha -ne $ExpectedSha256.Trim().ToLowerInvariant()) {
        throw "SHA256 tidak cocok! Expected=$ExpectedSha256 Actual=$actualSha"
    }
    Write-Output "      [OK] Master terunduh ($($fiRaw.Length) bytes, SHA256 cocok)"

    # 3. Edit HANYA baris SET CLIPBOARD di bawah LABEL : 7_ofcLn -> Nama Clan PC ini
    Write-Output "[2/5] Menyisipkan Clan '$clanName' ke LABEL 7_ofcLn..."
    $rawText = [System.IO.File]::ReadAllText($tmpRaw, [System.Text.Encoding]::UTF8)
    $useCrlf = $rawText.Contains("`r`n")
    $nl = if ($useCrlf) { "`r`n" } else { "`n" }
    $lines = $rawText -split "\r?\n"

    $revisiLine = if ($lines.Count -gt 0) { $lines[0].Trim() } else { "-" }
    $replaced = $false
    $oldClanVal = ""
    for ($idx = 0; $idx -lt ($lines.Count - 1); $idx++) {
        if ($lines[$idx] -match '^\s*LABEL\s*:\s*7_ofcLn\s*$') {
            # Cari baris SET CLIPBOARD tepat setelah LABEL : 7_ofcLn
            for ($j = $idx + 1; $j -le [Math]::Min($idx + 3, $lines.Count - 1); $j++) {
                if ($lines[$j] -match '^(\s*SET CLIPBOARD\s*:\s*)(.*?)(\s*:\s*0\s*:\s*)$') {
                    $oldClanVal = $Matches[2]
                    $lines[$j] = $Matches[1] + $clanName + $Matches[3]
                    $replaced = $true
                    break
                }
            }
            break
        }
    }
    if (-not $replaced) {
        throw "Tidak ditemukan blok 'LABEL : 7_ofcLn' + 'SET CLIPBOARD : ... : 0 :' pada master script!"
    }

    $patchedText = ($lines -join $nl)
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($tmpPatched, $patchedText, $utf8NoBom)

    $fiPatched = Get-Item -LiteralPath $tmpPatched
    if ($fiPatched.Length -lt 50000) {
        throw "Hasil patch tidak valid ($($fiPatched.Length) bytes)!"
    }
    Write-Output "      [OK] $revisiLine | Clan: '$oldClanVal' -> '$clanName' ($($fiPatched.Length) bytes)"

    # 4. Backup script lama & timpa file utama + seluruh backup sistem Host/Installer
    Write-Output "[3/5] Backup script lama & menimpa Documents\_Single X-Code AIO.mcr..."
    if (-not (Test-Path -LiteralPath $bakDir)) {
        New-Item -ItemType Directory -Path $bakDir -Force | Out-Null
    }
    if (Test-Path -LiteralPath $realMacro) {
        $oldFi = Get-Item -LiteralPath $realMacro
        if ($oldFi.Length -ge 20000) {
            $datedBak = Join-Path $bakDir "_Single X-Code AIO.mcr.prev_$ts"
            Copy-WithRetry $realMacro $datedBak
            # Pertahankan 3 backup bertanggal terakhir agar disk tetap bersih
            Get-ChildItem -LiteralPath $bakDir -Filter "_Single X-Code AIO.mcr.prev_*" -ErrorAction SilentlyContinue |
                Sort-Object LastWriteTime -Descending |
                Select-Object -Skip 3 |
                ForEach-Object { try { Remove-Item -LiteralPath $_.FullName -Force -EA SilentlyContinue } catch {} }
        }
    }

    Copy-WithRetry $tmpPatched $realMacro
    Copy-WithRetry $tmpPatched $bakMacro
    if (Test-Path -LiteralPath $hostDir) {
        Copy-WithRetry $tmpPatched $vaultMcr
    }
    if (Test-Path -LiteralPath $instBak) {
        Copy-WithRetry $tmpPatched $instBak
    }

    # 5. Verifikasi baca-ulang isi file yang sudah ditimpa di Documents!
    Write-Output "[4/5] Verifikasi ulang file di Documents..."
    $verifyHead = Get-Content -LiteralPath $realMacro -TotalCount 12 -ErrorAction Stop
    $verifyOk = $false
    foreach ($vl in $verifyHead) {
        if ($vl -match ('^\s*SET CLIPBOARD\s*:\s*' + [Regex]::Escape($clanName) + '\s*:\s*0\s*:\s*$')) {
            $verifyOk = $true
            break
        }
    }
    $verifyLen = (Get-Item -LiteralPath $realMacro).Length
    if (-not $verifyOk -or $verifyLen -lt 50000) {
        throw "Verifikasi pasca-timpa gagal! Size=$verifyLen ClanFound=$verifyOk"
    }
    Write-Output "      [OK] Terverifikasi di Documents ($verifyLen bytes, Clan='$clanName', Backup_MCR_Asli ikut diperbarui)"

    # 6. Restart semua VM aktif jika diminta
    if ($RestartVms) {
        Write-Output "[5/5] Me-restart semua VM aktif agar langsung pakai script & Clan baru..."
        $vmrun = Resolve-Vmrun
        if (-not $vmrun) {
            Write-Output "      [WARN] vmrun.exe tidak ditemukan - file sudah terpasang tapi VM tidak direstart."
        } else {
            $listOut = & $vmrun -T ws list 2>&1
            $vms = @()
            foreach ($l in $listOut) {
                $t = ($l.ToString()).Trim()
                if ($t -match '\.vmx$') { $vms += $t }
            }
            if ($vms.Count -eq 0) {
                Write-Output "      [INFO] 0 VM sedang menyala (script baru sudah siap saat VM dibuka)."
            } else {
                Write-Output "      Menemukan $($vms.Count) VM aktif -> mulai soft reset (4 paralel)..."
                $res = Reset-VmsParallel -VmrunExe $vmrun -VmxList $vms
                Write-Output "      [OK] Restart selesai: $($res.Ok)/$($vms.Count) VM sukses (gagal=$($res.Fail))"
                if ($res.Fail -gt 0 -and $res.Ok -eq 0) {
                    throw "Semua restart VM gagal ($($res.Fail) gagal)."
                }
            }
        }
    } else {
        Write-Output "[5/5] Selesai (mode timpa saja, tanpa restart VM)."
    }

    Write-Output "=== SUKSES: $revisiLine | Clan=$clanName ==="
    exit 0
}
catch {
    Write-Output "[ERROR] $($_.Exception.Message)"
    exit 1
}
finally {
    try { if ($tmpRaw -and (Test-Path -LiteralPath $tmpRaw)) { Remove-Item -LiteralPath $tmpRaw -Force -EA SilentlyContinue } } catch {}
    try { if ($tmpPatched -and (Test-Path -LiteralPath $tmpPatched)) { Remove-Item -LiteralPath $tmpPatched -Force -EA SilentlyContinue } } catch {}
}
