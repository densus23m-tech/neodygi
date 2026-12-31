<#
.SYNOPSIS
    APPEND_SV0_KODE_VMS.ps1 v2.0 (Pure Host vmrun listDirectoryInGuest + renameFileInGuest!)
    Menambahkan 'SV0' di belakang file kode C:\ seluruh VM PB berjalan (0% restart VM, 0% ubah idpw.txt, 100% kompatibel Win7 Lite!):
      - Menghapus nama server (+ nomor channel 1-3 digit opsional): training, beginner, public, expert, clan, normal, premium, war, server
      - Menghapus token SV0..SV8 lama agar tidak duplikat, lalu meletakkan 'SV0' di paling belakang
      - Mode SCRAPE2: otomatis SKIP VM WEB (hanya VM PB in-game yg punya file kode IVOS/OC/AQC/KICK/BPR/SSA/SSQC)
      - Mode JASLOG : menargetkan semua VM berjalan yg punya file kode absen/resetan/reset
#>
param(
    [ValidateSet("AUTO", "SCRAPE2", "JASLOG")]
    [string]$Mode = "AUTO",
    [int]$BatchSize = 6
)

$ErrorActionPreference = "Continue"
$hostPc = hostname
[Console]::WriteLine("=== APPEND_SV0_KODE_VMS v2.0 START | Host=$hostPc | Mode=$Mode | Time=$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') ===")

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
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $p = [System.Diagnostics.Process]::Start($psi)
    $tOut = $p.StandardOutput.ReadToEndAsync()
    $tErr = $p.StandardError.ReadToEndAsync()
    if (-not $p.WaitForExit($timeoutMs)) {
        try { $p.Kill() } catch {}
        try { $p.Dispose() } catch {}
        return [PSCustomObject]@{ ExitCode = -999; Out = "[TIMEOUT]" }
    }
    $ec = $p.ExitCode
    $txt = (($tOut.GetAwaiter().GetResult()) + "`n" + ($tErr.GetAwaiter().GetResult())).Trim()
    try { $p.Dispose() } catch {}
    return [PSCustomObject]@{ ExitCode = $ec; Out = $txt }
}

function Is-TargetCodeFile([string]$name, [string]$mode) {
    if ([string]::IsNullOrWhiteSpace($name)) { return $false }
    $t = $name.Trim()
    $up = $t.ToUpperInvariant()
    if ($up.StartsWith("$") -or $up.StartsWith(".") -or $up -in @(
        "WINDOWS","USERS","PROGRAM FILES","PROGRAM FILES (X86)","PROGRAMDATA","ID","SSC","ZEPETTO",
        "PERFLOGS","DOCUMENTS AND SETTINGS","RECOVERY","SYSTEM VOLUME INFORMATION","VMQUEUEAGENT",
        "BOOTMGR","BOOTNXT","PAGEFILE.SYS","HIBERFIL.SYS","SWAPFILE.SYS","NTLDR","DIRECTORY LISTING"
    )) { return $false }
    if ($t -match '^Directory listing\b') { return $false }
    $ext = [System.IO.Path]::GetExtension($t).ToLowerInvariant()
    if ($ext -in @(".sys",".dll",".exe",".ini",".log",".bat",".vbs",".msi",".bin",".tmp",".txt",".lnk",".mcr")) { return $false }
    if ($mode -eq "SCRAPE2") {
        return ($up -match '\b(IVOS|OC|AQC|KICK|BPR|SSA|SSQC)\b')
    } elseif ($mode -eq "JASLOG") {
        return ($up -match 'ABSEN|RESETAN|\bRESET\b')
    }
    return ($up -match '\b(IVOS|OC|AQC|KICK|BPR)\b|ABSEN|RESETAN')
}

function Normalize-Sv0Code([string]$oldName) {
    $clean = $oldName.Trim()
    # 1. Hapus nama server (+ nomor channel 1-3 digit opsional)
    $clean = [regex]::Replace($clean, '(?i)\b(training|beginner|public|publik|expert|clan|normal|premium|war|server)(?:\s+\d{1,3})?\b', ' ')
    # 2. Hapus SV0..SV8 lama agar tidak duplikat lalu tambahkan SV0 di belakang
    $clean = [regex]::Replace($clean, '(?i)\bSV[0-8]\b', ' ')
    $clean = [regex]::Replace($clean, '\s+', ' ').Trim()
    if (-not $clean) { return ($oldName.Trim() + " SV0") }
    return ($clean + " SV0")
}

$listRes = Invoke-Vmrun "-T ws list" 15000
$vms = @($listRes.Out -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ -match '\.vmx$' } | Sort-Object {
    $bn = [System.IO.Path]::GetFileNameWithoutExtension($_)
    if ($bn -match '(\d+)') { [int]$Matches[1] } else { 9999 }
}, { $_ })

[Console]::WriteLine("[0] Running VMs terdeteksi: $($vms.Count)")
if ($vms.Count -eq 0) {
    [Console]::WriteLine("SV0_SUMMARY|PC=$hostPc|Mode=$Mode|Total=0|Renamed=0|AlreadyOK=0|Skipped=0|Err=0")
    exit 0
}

$renamedCnt = 0; $alreadyOkCnt = 0; $skippedCnt = 0; $errCnt = 0

for ($i = 0; $i -lt $vms.Count; $i += $BatchSize) {
    $endIdx = [Math]::Min($i + $BatchSize - 1, $vms.Count - 1)
    $batch = @($vms[$i..$endIdx])
    $procs = @()
    foreach ($vmx in $batch) {
        $bn = [System.IO.Path]::GetFileNameWithoutExtension($vmx)
        if ($Mode -eq "SCRAPE2" -and $bn -match '(?i)WEB|CHANGE_PW|SCRAPE_WEB') {
            $skippedCnt++
            [Console]::WriteLine("  [SKIP] $bn (VM WEB bukan VM PB)")
            continue
        }
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $vmrun
        $psi.Arguments = "-T ws -gu Administrator -gp `"`" listDirectoryInGuest `"$vmx`" `"C:\\`""
        $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
        $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
        $p = [System.Diagnostics.Process]::Start($psi)
        $procs += [PSCustomObject]@{ Vmx = $vmx; Name = $bn; Proc = $p; OutT = $p.StandardOutput.ReadToEndAsync() }
    }

    $toRename = @()
    foreach ($pr in $procs) {
        $ok = $pr.Proc.WaitForExit(14000)
        if (-not $ok) { try { $pr.Proc.Kill() } catch {} }
        $outStr = ""
        if ($ok -and $pr.Proc.ExitCode -eq 0) {
            try { $outStr = $pr.OutT.GetAwaiter().GetResult() } catch {}
        }
        try { $pr.Proc.Dispose() } catch {}
        if (-not $outStr) {
            $errCnt++
            [Console]::WriteLine("  [ERR] $($pr.Name): gagal listDirectoryInGuest")
            continue
        }
        $cands = @()
        foreach ($ln in ($outStr -split "`r?`n")) {
            $t = $ln.Trim()
            if (Is-TargetCodeFile $t $Mode) { $cands += $t }
        }
        if ($cands.Count -eq 0) {
            $skippedCnt++
            [Console]::WriteLine("  [SKIP] $($pr.Name): tidak ada file kode $Mode di C:\")
            continue
        }
        foreach ($cf in $cands) {
            $newName = Normalize-Sv0Code $cf
            if ($newName -ceq $cf) {
                $alreadyOkCnt++
                [Console]::WriteLine("  [OK] $($pr.Name): sudah '$cf'")
            } else {
                $toRename += [PSCustomObject]@{ Vmx = $pr.Vmx; Name = $pr.Name; Old = $cf; New = $newName }
            }
        }
    }

    # Eksekusi rename secara paralel per batch (aman utk case-only rename via 2-step temp hop!)
    $rProcs = @()
    foreach ($rn in $toRename) {
        if ($rn.Old -ieq $rn.New) {
            $tmpNm = "_sv0_tmp_" + (Get-Random -Maximum 99999)
            $r1 = Invoke-Vmrun ("-T ws -gu Administrator -gp `"`" renameFileInGuest `"$($rn.Vmx)`" `"C:\$($rn.Old)`" `"C:\$tmpNm`"") 12000
            $r2 = Invoke-Vmrun ("-T ws -gu Administrator -gp `"`" renameFileInGuest `"$($rn.Vmx)`" `"C:\$tmpNm`" `"C:\$($rn.New)`"") 12000
            if ($r1.ExitCode -eq 0 -and $r2.ExitCode -eq 0) {
                $renamedCnt++
                [Console]::WriteLine("  [SV0 OK] $($rn.Name): '$($rn.Old)' -> '$($rn.New)'")
            } else {
                $errCnt++
                [Console]::WriteLine("  [SV0 ERR] $($rn.Name): '$($rn.Old)' -> '$($rn.New)' (e1=$($r1.ExitCode),e2=$($r2.ExitCode))")
            }
        } else {
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = $vmrun
            $psi.Arguments = "-T ws -gu Administrator -gp `"`" renameFileInGuest `"$($rn.Vmx)`" `"C:\$($rn.Old)`" `"C:\$($rn.New)`""
            $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
            $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
            $p = [System.Diagnostics.Process]::Start($psi)
            $rProcs += [PSCustomObject]@{ Rn = $rn; Proc = $p }
        }
    }
    foreach ($rp in $rProcs) {
        $ok = $rp.Proc.WaitForExit(14000)
        if (-not $ok) { try { $rp.Proc.Kill() } catch {} }
        $ec = if ($ok) { $rp.Proc.ExitCode } else { -99 }
        try { $rp.Proc.Dispose() } catch {}
        if ($ec -eq 0) {
            $renamedCnt++
            [Console]::WriteLine("  [SV0 OK] $($rp.Rn.Name): '$($rp.Rn.Old)' -> '$($rp.Rn.New)'")
        } else {
            $errCnt++
            [Console]::WriteLine("  [SV0 ERR] $($rp.Rn.Name): '$($rp.Rn.Old)' -> '$($rp.Rn.New)' (exit=$ec)")
        }
    }
}

[Console]::WriteLine("======================================================================")
[Console]::WriteLine("SV0_SUMMARY|PC=$hostPc|Mode=$Mode|Total=$($vms.Count)|Renamed=$renamedCnt|AlreadyOK=$alreadyOkCnt|Skipped=$skippedCnt|Err=$errCnt")
[Console]::WriteLine("=== APPEND_SV0_KODE_VMS v2.0 END ===")
exit 0
