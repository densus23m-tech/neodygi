<#
.SYNOPSIS
    APPEND_SV0_KODE_VMS.ps1 v3.0 (Pure Host vmrun + WMI Merge + Hapus Server/SV1..SV8 + Jalankan Macro!)
    1) Mengambil semua VM menyala via vmrun + WMI vmware-vmx.exe (anti VM terlewat di VMware 10!)
    2) Menghapus SEMUA file server terpisah & SV1..SV8 nyangkut di C:\ (mis. SV1, SV2, SV3..SV8, BEGINNER, TRAINING, EXPERT, PUBLIC)
    3) Merubah semua file kode PB di C:\ -> hapus semua nama server (+ channel) & SV1..SV8 -> pasang SV0 di belakang (0 duplikat!)
       - Mode SCRAPE2: otomatis SKIP VM WEB; semua VM PB (VM 1..8) -> 'IVOS ... SV0' (bersih tanpa server), + audit idpb.txt
       - Mode JASLOG : semua VM absenan/resetan -> '... SV0' + hapus semua file SV1..SV8 terpisah!
    4) Opsi -RestartMacro:
       - NONE    : hanya ubah file kode (0 sentuh proses)
       - CHANGED : restart MacroRecorder & PB HANYA di VM yang kodenya berubah / dibersihkan (0 sentuh idpb.txt!)
       - ALL     : restart MacroRecorder & PB di SEMUA VM target agar langsung reload kode SV0 & jalan!
#>
param(
    [ValidateSet("AUTO", "SCRAPE2", "JASLOG")]
    [string]$Mode = "AUTO",
    [ValidateSet("NONE", "CHANGED", "ALL")]
    [string]$RestartMacro = "NONE",
    [int]$BatchSize = 6
)

$ErrorActionPreference = "Continue"
$hostPc = hostname
[Console]::WriteLine("=== APPEND_SV0_KODE_VMS v3.0 START | Host=$hostPc | Mode=$Mode | RestartMacro=$RestartMacro | Time=$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') ===")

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

function Is-SystemOrNonCodeEntry([string]$name) {
    if ([string]::IsNullOrWhiteSpace($name)) { return $true }
    $t = $name.Trim()
    $up = $t.ToUpperInvariant()
    if ($up.StartsWith("$") -or $up.StartsWith(".") -or $up -in @(
        "WINDOWS","USERS","PROGRAM FILES","PROGRAM FILES (X86)","PROGRAMDATA","ID","SSC","ZEPETTO",
        "PERFLOGS","DOCUMENTS AND SETTINGS","RECOVERY","SYSTEM VOLUME INFORMATION","VMQUEUEAGENT",
        "BOOTMGR","BOOTNXT","PAGEFILE.SYS","HIBERFIL.SYS","SWAPFILE.SYS","NTLDR","DIRECTORY LISTING",
        "VBS","TEMP","MSOCACHE","INTEL","AMD","NVIDIA","DRIVERS","RECYCLER","CONFIG.MSI","BOOT"
    )) { return $true }
    if ($t -match '^Directory listing\b') { return $true }
    $ext = [System.IO.Path]::GetExtension($t).ToLowerInvariant()
    if ($ext -in @(".sys",".dll",".exe",".ini",".log",".bat",".vbs",".msi",".bin",".tmp",".txt",".lnk",".mcr",".zip",".rar",".7z",".png",".jpg",".bmp",".dat",".cfg")) { return $true }
    return $false
}

function Is-StandaloneServerTrash([string]$name) {
    if (Is-SystemOrNonCodeEntry $name) { return $false }
    $t = $name.Trim()
    # File server terpisah seperti SV1..SV8 (atau SV0 duplikat berdiri sendiri), atau file nama server saja
    if ($t -match '(?i)^SV[1-8]$') { return $true }
    if ($t -match '(?i)^(training|beginner|public|publik|expert|clan|normal|premium|war|server)(?:\s+\d{1,3})?$') { return $true }
    return $false
}

function Is-TargetCodeFile([string]$name, [string]$mode) {
    if (Is-SystemOrNonCodeEntry $name) { return $false }
    $up = $name.Trim().ToUpperInvariant()
    if ($mode -eq "SCRAPE2") {
        return ($up -match '\b(IVOS|OC|AQC|KICK|BPR|SSA|SSQC)\b')
    } elseif ($mode -eq "JASLOG") {
        return ($up -match 'ABSEN|RESETAN|\bRESET\b')
    }
    return ($up -match '\b(IVOS|OC|AQC|KICK|BPR)\b|ABSEN|RESETAN')
}

function Normalize-Sv0Code([string]$oldName) {
    $clean = $oldName.Trim()
    # 1. Tarik/hapus SEMUA nama server (+ nomor channel 1-3 digit opsional)
    $clean = [regex]::Replace($clean, '(?i)\b(training|beginner|public|publik|expert|clan|normal|premium|war|server)(?:\s+\d{1,3})?\b', ' ')
    # 2. Hapus SV0..SV8 lama agar tidak duplikat lalu tambahkan SV0 di belakang
    $clean = [regex]::Replace($clean, '(?i)\bSV[0-8]\b', ' ')
    $clean = [regex]::Replace($clean, '\s+', ' ').Trim()
    if (-not $clean) { return ($oldName.Trim() + " SV0") }
    return ($clean + " SV0")
}

# Gabungkan daftar VM berjalan dari vmrun + WMI vmware-vmx.exe (anti VM terlewat di VMware 10!)
$vmSet = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
$listRes = Invoke-Vmrun "-T ws list" 15000
foreach ($ln in ($listRes.Out -split "`r?`n")) {
    $t = $ln.Trim()
    if ($t -match '\.vmx$' -and (Test-Path -LiteralPath $t)) { $null = $vmSet.Add([System.IO.Path]::GetFullPath($t)) }
}
try {
    foreach ($wp in @(Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe' OR Name='vmware-vmx-debug.exe'" -EA SilentlyContinue)) {
        $cl = [string]$wp.CommandLine
        $vp = ""
        if ($cl -match '"([A-Za-z]:\\[^"]+\.vmx)"') { $vp = $Matches[1].Trim() }
        elseif ($cl -match '([A-Za-z]:\\[^\r\n"]+?\.vmx)') { $vp = $Matches[1].Trim() }
        if ($vp -and (Test-Path -LiteralPath $vp)) { $null = $vmSet.Add([System.IO.Path]::GetFullPath($vp)) }
    }
} catch {}

$vms = @($vmSet | Sort-Object {
    $bn = [System.IO.Path]::GetFileNameWithoutExtension($_)
    if ($bn -match '(\d+)') { [int]$Matches[1] } else { 9999 }
}, { $_ })

[Console]::WriteLine("[0] Running VMs terdeteksi (vmrun+WMI): $($vms.Count)")
if ($vms.Count -eq 0) {
    [Console]::WriteLine("SV0_SUMMARY|PC=$hostPc|Mode=$Mode|Total=0|Renamed=0|DeletedTrash=0|AlreadyOK=0|Skipped=0|Restarted=0|Err=0")
    exit 0
}

# Khusus PC SCRAPE 2: bersihkan kode server basi di queue\scrape_cmds lokal jika ada
if ($Mode -eq "SCRAPE2") {
    try {
        $qDir = Join-Path ([Environment]::GetFolderPath("MyDocuments")) "VMwareBot\queue\scrape_cmds"
        if (Test-Path -LiteralPath $qDir) {
            foreach ($qf in @(Get-ChildItem -LiteralPath $qDir -File -Filter "*.json" -EA SilentlyContinue)) {
                $rawQ = [System.IO.File]::ReadAllText($qf.FullName, [System.Text.Encoding]::UTF8)
                $fixedQ = [regex]::Replace($rawQ, '(?i)"(codeText|code|kode)"\s*:\s*"(IVOS[^"]*)"', {
                    param($m)
                    $k = $m.Groups[1].Value
                    $v = Normalize-Sv0Code $m.Groups[2].Value
                    return ('"' + $k + '":"' + $v + '"')
                })
                if ($fixedQ -ne $rawQ) {
                    [System.IO.File]::WriteAllText($qf.FullName, $fixedQ, (New-Object System.Text.UTF8Encoding($false)))
                    [Console]::WriteLine("  [QUEUE-CLEAN] Dibersihkan server -> SV0 pada $($qf.Name)")
                }
            }
        }
    } catch {}
}

$renamedCnt = 0; $delTrashCnt = 0; $alreadyOkCnt = 0; $skippedCnt = 0; $errCnt = 0
$targetVms = New-Object 'System.Collections.Generic.List[string]'
$changedVms = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)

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
        $targetVms.Add($vmx)
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $vmrun
        $psi.Arguments = "-T ws -gu Administrator -gp `"`" listDirectoryInGuest `"$vmx`" `"C:\\`""
        $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
        $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
        $p = [System.Diagnostics.Process]::Start($psi)
        $procs += [PSCustomObject]@{ Vmx = $vmx; Name = $bn; Proc = $p; OutT = $p.StandardOutput.ReadToEndAsync() }
    }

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

        $entries = @($outStr -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ })
        $trashFiles = @($entries | Where-Object { Is-StandaloneServerTrash $_ })
        $codeFiles  = @($entries | Where-Object { Is-TargetCodeFile $_ $Mode })
        $vmMutated = $false

        # A. Hapus SEMUA file server terpisah (SV1..SV8, BEGINNER, TRAINING, EXPERT, PUBLIC, dll.)
        foreach ($tf in $trashFiles) {
            $dr = Invoke-Vmrun ("-T ws -gu Administrator -gp `"`" deleteFileInGuest `"$($pr.Vmx)`" `"C:\$tf`"") 10000
            if ($dr.ExitCode -eq 0) {
                $delTrashCnt++
                $vmMutated = $true
                [Console]::WriteLine("  [DEL-SRV] $($pr.Name): hapus file server terpisah 'C:\$tf'")
            } else {
                # Fallback jika berupa folder kosong
                $dr2 = Invoke-Vmrun ("-T ws -gu Administrator -gp `"`" deleteDirectoryInGuest `"$($pr.Vmx)`" `"C:\$tf`"") 10000
                if ($dr2.ExitCode -eq 0) {
                    $delTrashCnt++
                    $vmMutated = $true
                    [Console]::WriteLine("  [DEL-SRV-DIR] $($pr.Name): hapus folder server 'C:\$tf'")
                } else {
                    $errCnt++
                    [Console]::WriteLine("  [DEL-ERR] $($pr.Name): gagal hapus 'C:\$tf' (ec=$($dr.ExitCode))")
                }
            }
        }

        if ($codeFiles.Count -eq 0) {
            if ($vmMutated) { $null = $changedVms.Add($pr.Vmx) }
            $skippedCnt++
            [Console]::WriteLine("  [SKIP] $($pr.Name): tidak ada file kode $Mode di C:\")
            continue
        }

        # B. Rename file kode target -> hapus server & pasang SV0 (anti duplikat jika ada >1 file kode)
        $seenNew = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
        foreach ($cf in $codeFiles) {
            $newName = Normalize-Sv0Code $cf
            if (-not $seenNew.Add($newName)) {
                # Duplikat kode yg menormalisasi ke nama SV0 sama -> hapus yg lama!
                $dd = Invoke-Vmrun ("-T ws -gu Administrator -gp `"`" deleteFileInGuest `"$($pr.Vmx)`" `"C:\$cf`"") 10000
                if ($dd.ExitCode -eq 0) {
                    $delTrashCnt++
                    $vmMutated = $true
                    [Console]::WriteLine("  [DEDUP] $($pr.Name): hapus kode duplikat 'C:\$cf' (sudah ada '$newName')")
                }
                continue
            }
            if ($newName -ceq $cf) {
                $alreadyOkCnt++
                if (-not $vmMutated) {
                    [Console]::WriteLine("  [OK] $($pr.Name): sudah bersih '$cf'")
                }
            } elseif ($cf -ieq $newName) {
                $tmpNm = "_sv0_tmp_" + (Get-Random -Maximum 99999)
                $r1 = Invoke-Vmrun ("-T ws -gu Administrator -gp `"`" renameFileInGuest `"$($pr.Vmx)`" `"C:\$cf`" `"C:\$tmpNm`"") 12000
                $r2 = Invoke-Vmrun ("-T ws -gu Administrator -gp `"`" renameFileInGuest `"$($pr.Vmx)`" `"C:\$tmpNm`" `"C:\$newName`"") 12000
                if ($r1.ExitCode -eq 0 -and $r2.ExitCode -eq 0) {
                    $renamedCnt++
                    $vmMutated = $true
                    [Console]::WriteLine("  [SV0 OK] $($pr.Name): '$cf' -> '$newName'")
                } else {
                    $errCnt++
                    [Console]::WriteLine("  [SV0 ERR] $($pr.Name): '$cf' -> '$newName' (e1=$($r1.ExitCode),e2=$($r2.ExitCode))")
                }
            } else {
                # Cek jika target $newName sudah ada di $codeFiles (mis. ada 'IVOS OC SV0' sekaligus 'IVOS OC BEGINNER 013')
                $alreadyExistsTarget = ($codeFiles | Where-Object { $_ -ceq $newName }).Count -gt 0
                if ($alreadyExistsTarget) {
                    $dd = Invoke-Vmrun ("-T ws -gu Administrator -gp `"`" deleteFileInGuest `"$($pr.Vmx)`" `"C:\$cf`"") 10000
                    if ($dd.ExitCode -eq 0) {
                        $delTrashCnt++
                        $vmMutated = $true
                        [Console]::WriteLine("  [DEDUP] $($pr.Name): hapus kode lama 'C:\$cf' (mempertahankan '$newName')")
                    } else {
                        $errCnt++
                        [Console]::WriteLine("  [DEDUP ERR] $($pr.Name): gagal hapus 'C:\$cf'")
                    }
                } else {
                    $rr = Invoke-Vmrun ("-T ws -gu Administrator -gp `"`" renameFileInGuest `"$($pr.Vmx)`" `"C:\$cf`" `"C:\$newName`"") 12000
                    if ($rr.ExitCode -eq 0) {
                        $renamedCnt++
                        $vmMutated = $true
                        [Console]::WriteLine("  [SV0 OK] $($pr.Name): '$cf' -> '$newName'")
                    } else {
                        $errCnt++
                        [Console]::WriteLine("  [SV0 ERR] $($pr.Name): '$cf' -> '$newName' (exit=$($rr.ExitCode))")
                    }
                }
            }
        }
        if ($vmMutated) { $null = $changedVms.Add($pr.Vmx) }
    }
}

# Khusus PC SCRAPE 2: audit isi C:\ID\idpw.txt di semua VM PB agar ketahuan mana yg punya akun pending
if ($Mode -eq "SCRAPE2" -and $targetVms.Count -gt 0) {
    [Console]::WriteLine("[AUDIT IDPW PC SCRAPE 2]")
    $tmpAudit = Join-Path $env:TEMP ("s2_idpw_" + (Get-Random -Maximum 99999))
    New-Item -ItemType Directory -Path $tmpAudit -Force | Out-Null
    foreach ($vmx in $targetVms) {
        $bn = [System.IO.Path]::GetFileNameWithoutExtension($vmx)
        $dst = Join-Path $tmpAudit ($bn + "_idpw.txt")
        $cp = Invoke-Vmrun ("-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$vmx`" `"C:\ID\idpw.txt`" `"$dst`"") 10000
        if ($cp.ExitCode -eq 0 -and (Test-Path -LiteralPath $dst)) {
            $lns = @(Get-Content -LiteralPath $dst -EA SilentlyContinue | Where-Object { $_.Trim() -ne "" })
            $pend = @($lns | Where-Object { $_ -match '(?i)^\s*idpb\s*:' }).Count
            $kelar = @($lns | Where-Object { $_ -match '(?i)^\s*id_kelar\s*:' }).Count
            [Console]::WriteLine("  [IDPW] $bn : pending(idpb)=$pend | kelar=$kelar | total=$($lns.Count)")
        } else {
            [Console]::WriteLine("  [IDPW] $bn : tidak ada / gagal baca C:\ID\idpw.txt")
        }
    }
    try { Remove-Item -LiteralPath $tmpAudit -Recurse -Force -EA SilentlyContinue } catch {}
}

# Restart MacroRecorder + PB agar langsung memuat kode SV0 bersih & jalan! (0% sentuh idpw.txt!)
$toRestart = @()
if ($RestartMacro -eq "ALL") {
    $toRestart = @($targetVms)
} elseif ($RestartMacro -eq "CHANGED") {
    $toRestart = @($targetVms | Where-Object { $changedVms.Contains($_) })
}

$restartedCnt = 0
if ($toRestart.Count -gt 0) {
    [Console]::WriteLine("[RESTART-MACRO] Menjalankan ulang MacroRecorder & PB pada $($toRestart.Count) VM agar kode SV0 langsung aktif (0% ubah idpw.txt)...")
    $tmpDir = Join-Path $env:TEMP ("sv0_run_" + (Get-Random -Maximum 99999))
    New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null
    $stopBat = Join-Path $tmpDir "sv0_stop.bat"
    [System.IO.File]::WriteAllText($stopBat, @"
@echo off
taskkill /F /IM MacroRecorder.exe >nul 2>&1
taskkill /F /IM MacroRecorder64.exe >nul 2>&1
taskkill /F /IM notepad.exe >nul 2>&1
taskkill /F /IM PointBlank.exe >nul 2>&1
taskkill /F /IM ZLauncher.exe >nul 2>&1
taskkill /F /IM PBLauncher.exe >nul 2>&1
taskkill /F /IM CB.exe >nul 2>&1
taskkill /F /IM WerFault.exe >nul 2>&1
del /f /q C:\Ssc\SRP >nul 2>&1
exit /b 0
"@, [System.Text.Encoding]::ASCII)

    $launchVbs = Join-Path $tmpDir "sv0_launch.vbs"
    [System.IO.File]::WriteAllText($launchVbs, @'
Set sh = CreateObject("WScript.Shell")
Set fso = CreateObject("Scripting.FileSystemObject")
Dim p1, p2, m1, m2
p1 = "C:\Users\Administrator\Desktop\_Single X-Code AIO.lnk"
p2 = "C:\Users\Administrator\AppData\Roaming\Microsoft\Windows\Start Menu\Programs\Startup\_Single X-Code AIO.lnk"
m1 = "C:\Program Files\MacroRecorder\MacroRecorder.exe"
m2 = "C:\Program Files (x86)\MacroRecorder\MacroRecorder.exe"
If fso.FileExists(p1) Then
  sh.Run """" & p1 & """", 1, False
ElseIf fso.FileExists(p2) Then
  sh.Run """" & p2 & """", 1, False
ElseIf fso.FileExists(m1) Then
  sh.Run """" & m1 & """ ""Z:\Documents\_Single X-Code AIO.mcr""", 1, False
ElseIf fso.FileExists(m2) Then
  sh.Run """" & m2 & """ ""Z:\Documents\_Single X-Code AIO.mcr""", 1, False
End If
'@, [System.Text.Encoding]::ASCII)

    for ($i = 0; $i -lt $toRestart.Count; $i += $BatchSize) {
        $endIdx = [Math]::Min($i + $BatchSize - 1, $toRestart.Count - 1)
        $batch = @($toRestart[$i..$endIdx])
        foreach ($vmx in $batch) {
            $null = Invoke-Vmrun ("-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$vmx`" `"$stopBat`" `"C:\Windows\Temp\sv0_stop.bat`"") 10000
            $null = Invoke-Vmrun ("-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$vmx`" `"$launchVbs`" `"C:\Windows\Temp\sv0_launch.vbs`"") 10000
            $null = Invoke-Vmrun ("-T ws -gu Administrator -gp `"`" runProgramInGuest `"$vmx`" `"C:\Windows\System32\cmd.exe`" /c `"C:\Windows\Temp\sv0_stop.bat`"") 12000
        }
        Start-Sleep -Seconds 2
        foreach ($vmx in $batch) {
            $bn = [System.IO.Path]::GetFileNameWithoutExtension($vmx)
            $lr = Invoke-Vmrun ("-T ws -gu Administrator -gp `"`" runProgramInGuest `"$vmx`" -noWait -interactive `"C:\Windows\System32\wscript.exe`" //nologo `"C:\Windows\Temp\sv0_launch.vbs`"") 12000
            if ($lr.ExitCode -eq 0) {
                $restartedCnt++
                [Console]::WriteLine("  [RUN OK] $bn -> MacroRecorder + PB dijalankan ulang dengan kode SV0!")
            } else {
                $errCnt++
                [Console]::WriteLine("  [RUN ERR] $bn -> gagal launch (ec=$($lr.ExitCode) $($lr.Out))")
            }
        }
        if ($endIdx -lt ($toRestart.Count - 1)) { Start-Sleep -Seconds 2 }
    }
    Start-Sleep -Seconds 6
    $aliveMacro = 0
    foreach ($vmx in $toRestart) {
        $bn = [System.IO.Path]::GetFileNameWithoutExtension($vmx)
        $pr = Invoke-Vmrun ("-T ws -gu Administrator -gp `"`" listProcessesInGuest `"$vmx`"") 10000
        if ($pr.Out -match '(?i)MacroRecorder') {
            $aliveMacro++
        } else {
            [Console]::WriteLine("  [RETRY-RUN] $bn MacroRecorder belum aktif -> retry launch 1x...")
            $null = Invoke-Vmrun ("-T ws -gu Administrator -gp `"`" runProgramInGuest `"$vmx`" -noWait -interactive `"C:\Windows\System32\wscript.exe`" //nologo `"C:\Windows\Temp\sv0_launch.vbs`"") 12000
        }
    }
    [Console]::WriteLine("[VERIFIKASI MACRO] MacroRecorder aktif langsung: $aliveMacro/$($toRestart.Count) VM")
    try { Remove-Item -LiteralPath $tmpDir -Recurse -Force -EA SilentlyContinue } catch {}
}

[Console]::WriteLine("======================================================================")
[Console]::WriteLine("SV0_SUMMARY|PC=$hostPc|Mode=$Mode|Total=$($targetVms.Count)|Renamed=$renamedCnt|DeletedTrash=$delTrashCnt|AlreadyOK=$alreadyOkCnt|Skipped=$skippedCnt|Restarted=$restartedCnt|Err=$errCnt")
[Console]::WriteLine("=== APPEND_SV0_KODE_VMS v3.0 END ===")
exit 0
