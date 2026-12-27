param(
    [int]$WaitMinVms = 0,
    [int]$WaitMaxSec = 120,
    [int]$BatchSize = 6,
    [string]$Trigger = "MANUAL"
)

$ErrorActionPreference = "Continue"
$hostPc = hostname
[Console]::WriteLine("=== RESET_JASLOG_ALL_VMS v2.0 START | Host=$hostPc | Trigger=$Trigger | Time=$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') ===")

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
    [Console]::WriteLine("JASLOG_RESET_RESULT|PC=$hostPc|Status=FAILED|Reason=NO_VMRUN|TotalVM=0|ResetOK=0|KelarSisa=0|MacroAlive=0|RunActive=0")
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

function Invoke-VmrunBatch {
    param(
        [string[]]$Vms,
        [scriptblock]$ArgBuilder,
        [int]$BatchSize = 6,
        [int]$TimeoutMs = 15000,
        [int]$BetweenBatchMs = 250
    )
    $results = @{}
    for ($i = 0; $i -lt $Vms.Count; $i += $BatchSize) {
        $end = [Math]::Min($i + $BatchSize - 1, $Vms.Count - 1)
        $batch = @($Vms[$i..$end])
        $procs = @()
        foreach ($vp in $batch) {
            $argStr = & $ArgBuilder $vp
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = $vmrun
            $psi.Arguments = $argStr
            $psi.UseShellExecute = $false
            $psi.CreateNoWindow = $true
            $psi.RedirectStandardOutput = $true
            $psi.RedirectStandardError = $true
            $p = [System.Diagnostics.Process]::Start($psi)
            $procs += [PSCustomObject]@{ Vm = $vp; Proc = $p; OutTask = $p.StandardOutput.ReadToEndAsync(); ErrTask = $p.StandardError.ReadToEndAsync() }
        }
        foreach ($it in $procs) {
            if (-not $it.Proc.WaitForExit($TimeoutMs)) {
                try { $it.Proc.Kill() } catch {}
                $results[$it.Vm] = [PSCustomObject]@{ ExitCode = -999; Out = "[TIMEOUT]" }
            } else {
                $o = ""; $e = ""
                try { $o = $it.OutTask.GetAwaiter().GetResult() } catch {}
                try { $e = $it.ErrTask.GetAwaiter().GetResult() } catch {}
                $results[$it.Vm] = [PSCustomObject]@{ ExitCode = $it.Proc.ExitCode; Out = ($o + "`n" + $e).Trim() }
            }
        }
        if ($BetweenBatchMs -gt 0 -and $end -lt ($Vms.Count - 1)) {
            Start-Sleep -Milliseconds $BetweenBatchMs
        }
    }
    return $results
}

function Get-RunningVmsSorted {
    $res = Invoke-Vmrun "-T ws list" 15000
    $list = @($res.Out -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ -match '\.vmx$' } | Sort-Object {
        $bn = [System.IO.Path]::GetFileNameWithoutExtension($_)
        if ($bn -match '(\d+)') { [int]$Matches[1] } else { 9999 }
    }, { $_ })
    return $list
}

# 0. Deteksi dinamis seluruh VM yang sedang menyala (berlaku untuk semua PC Jaslog: 24, 26, 27, 30+ VM)
$vms = Get-RunningVmsSorted
[Console]::WriteLine("[0] Running VMs terdeteksi: $($vms.Count)")
if ($WaitMinVms -gt 0) {
    $waitStart = Get-Date
    while ($vms.Count -lt $WaitMinVms -and ((Get-Date) - $waitStart).TotalSeconds -lt $WaitMaxSec) {
        Start-Sleep -Seconds 5
        $vms = Get-RunningVmsSorted
        [Console]::WriteLine("    Menunggu VM menyala... saat ini: $($vms.Count)/$WaitMinVms")
    }
}
if ($vms.Count -eq 0) {
    [Console]::WriteLine("[SKIP] Tidak ada VM yang sedang menyala di $hostPc — reset dilewati dengan aman.")
    [Console]::WriteLine("JASLOG_RESET_RESULT|PC=$hostPc|Status=SKIPPED|Reason=NO_RUNNING_VMS|TotalVM=0|ResetOK=0|KelarSisa=0|MacroAlive=0|RunActive=0")
    exit 0
}

$tmpDir = Join-Path $env:TEMP ("reset_jaslog_" + [Guid]::NewGuid().ToString("N").Substring(0,8))
New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null

# Helper stop MacroRecorder + PB + ZLauncher + CB + Notepad di dalam guest
$stopBatLocal = Join-Path $tmpDir "jl_stop.bat"
$stopBatContent = @"
@echo off
taskkill /F /IM MacroRecorder.exe >nul 2>&1
taskkill /F /IM MacroRecorder64.exe >nul 2>&1
taskkill /F /IM notepad.exe >nul 2>&1
taskkill /F /IM PointBlank.exe >nul 2>&1
taskkill /F /IM ZLauncher.exe >nul 2>&1
taskkill /F /IM PBLauncher.exe >nul 2>&1
taskkill /F /IM CB.exe >nul 2>&1
taskkill /F /IM WerFault.exe >nul 2>&1
exit /b 0
"@
[System.IO.File]::WriteAllText($stopBatLocal, $stopBatContent, [System.Text.Encoding]::ASCII)

# Helper launch interaktif dengan auto-fallback path shortcut / MacroRecorder langsung
$launchVbsLocal = Join-Path $tmpDir "jl_launch.vbs"
$launchVbsContent = @'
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
'@
[System.IO.File]::WriteAllText($launchVbsLocal, $launchVbsContent, [System.Text.Encoding]::ASCII)

# Deploy helper ke seluruh VM aktif
[Console]::WriteLine("[1] Deploy helper stop & launch ke $($vms.Count) VM...")
$null = Invoke-VmrunBatch -Vms $vms -BatchSize $BatchSize -ArgBuilder { param($vp) '-T ws -gu Administrator -gp "" copyFileFromHostToGuest "' + $vp + '" "' + $stopBatLocal + '" "C:\Windows\Temp\jl_stop.bat"' }
$null = Invoke-VmrunBatch -Vms $vms -BatchSize $BatchSize -ArgBuilder { param($vp) '-T ws -gu Administrator -gp "" copyFileFromHostToGuest "' + $vp + '" "' + $launchVbsLocal + '" "C:\Windows\Temp\jl_launch.vbs"' }

# PHASE 1: Hapus C:\Ssc\RUN & STOP SCRIPT #1 (re-delete RUN + SRP pasca kill untuk cegah race condition)
[Console]::WriteLine("[2] PHASE 1: Hapus C:\Ssc\RUN & STOP SCRIPT #1 di $($vms.Count) VM ($(Get-Date -Format 'HH:mm:ss'))...")
$null = Invoke-VmrunBatch -Vms $vms -BatchSize $BatchSize -ArgBuilder { param($vp) '-T ws -gu Administrator -gp "" deleteFileInGuest "' + $vp + '" "C:\Ssc\RUN"' }
$null = Invoke-VmrunBatch -Vms $vms -BatchSize $BatchSize -ArgBuilder { param($vp) '-T ws -gu Administrator -gp "" runProgramInGuest "' + $vp + '" "C:\Windows\System32\cmd.exe" /c C:\Windows\Temp\jl_stop.bat' }
Start-Sleep -Milliseconds 800
$null = Invoke-VmrunBatch -Vms $vms -BatchSize $BatchSize -ArgBuilder { param($vp) '-T ws -gu Administrator -gp "" deleteFileInGuest "' + $vp + '" "C:\Ssc\RUN"' }
$null = Invoke-VmrunBatch -Vms $vms -BatchSize $BatchSize -ArgBuilder { param($vp) '-T ws -gu Administrator -gp "" deleteFileInGuest "' + $vp + '" "C:\Ssc\SRP"' }

$chkRun1 = Invoke-VmrunBatch -Vms $vms -BatchSize $BatchSize -ArgBuilder { param($vp) '-T ws -gu Administrator -gp "" fileExistsInGuest "' + $vp + '" "C:\Ssc\RUN"' }
$runGoneCount = 0
foreach ($vp in $vms) {
    if ($chkRun1[$vp].Out -match 'does not exist' -or $chkRun1[$vp].ExitCode -ne 0) { $runGoneCount++ }
    else { [Console]::WriteLine("    [WARN] RUN masih ada di $([System.IO.Path]::GetFileNameWithoutExtension($vp)): $($chkRun1[$vp].Out)") }
}
[Console]::WriteLine("    Verifikasi hapus C:\Ssc\RUN: $runGoneCount/$($vms.Count) VM bersih tanpa RUN.")

# PHASE 2: Jalankan script #1 (tanpa RUN -> otomatis masuk 0_KelarID -> 0_ResetNP -> reset id_Kelar->idpb & buat RUN), lalu TUNGGU 20 DETIK
[Console]::WriteLine("[3] PHASE 2: Jalankan script #1 (trigger 0_ResetNP otomatis) di $($vms.Count) VM ($(Get-Date -Format 'HH:mm:ss'))...")
$null = Invoke-VmrunBatch -Vms $vms -BatchSize $BatchSize -BetweenBatchMs 600 -ArgBuilder { param($vp) '-T ws -gu Administrator -gp "" runProgramInGuest "' + $vp + '" -noWait -interactive "C:\Windows\System32\wscript.exe" //nologo C:\Windows\Temp\jl_launch.vbs' }
[Console]::WriteLine("    Menunggu 20 detik agar 0_ResetNP selesai di semua VM...")
Start-Sleep -Seconds 20

# PHASE 3: STOP SCRIPT #2, lalu TUNGGU 10 DETIK (+ Audit idpw.txt & Safety-Net otomatis jika ada VM miss Ctrl+H!)
[Console]::WriteLine("[4] PHASE 3: STOP SCRIPT #2 di $($vms.Count) VM ($(Get-Date -Format 'HH:mm:ss'))...")
$stop2Start = Get-Date
$null = Invoke-VmrunBatch -Vms $vms -BatchSize $BatchSize -ArgBuilder { param($vp) '-T ws -gu Administrator -gp "" runProgramInGuest "' + $vp + '" "C:\Windows\System32\cmd.exe" /c C:\Windows\Temp\jl_stop.bat' }
Start-Sleep -Seconds 2

[Console]::WriteLine("    Audit hasil 0_ResetNP & C:\Ssc\RUN di semua $($vms.Count) VM...")
$macroResetOk = 0
$fallbackFixed = 0
$runCreatedByMacro = 0
$runFixed = 0
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)

$midPaths = @{}
for ($i = 0; $i -lt $vms.Count; $i++) { $midPaths[$vms[$i]] = Join-Path $tmpDir ("mid_idpw_" + $i + ".txt") }
$cpMidAll  = Invoke-VmrunBatch -Vms $vms -BatchSize $BatchSize -ArgBuilder { param($vp) '-T ws -gu Administrator -gp "" copyFileFromGuestToHost "' + $vp + '" "C:\ID\idpw.txt" "' + $midPaths[$vp] + '"' }
$runMidAll = Invoke-VmrunBatch -Vms $vms -BatchSize $BatchSize -ArgBuilder { param($vp) '-T ws -gu Administrator -gp "" fileExistsInGuest "' + $vp + '" "C:\Ssc\RUN"' }
$null      = Invoke-VmrunBatch -Vms $vms -BatchSize $BatchSize -ArgBuilder { param($vp) '-T ws -gu Administrator -gp "" deleteFileInGuest "' + $vp + '" "C:\Ssc\SRP"' }

for ($i = 0; $i -lt $vms.Count; $i++) {
    $vp = $vms[$i]
    $bn = [System.IO.Path]::GetFileNameWithoutExtension($vp)
    $localId = $midPaths[$vp]
    $cpRes = $cpMidAll[$vp]
    if ($cpRes.ExitCode -eq 0 -and (Test-Path -LiteralPath $localId)) {
        $raw = [System.IO.File]::ReadAllText($localId, $utf8NoBom)
        $kelarMatches = [regex]::Matches($raw, '(?im)^\s*id_kelar\b').Count
        if ($kelarMatches -eq 0) {
            $macroResetOk++
        } else {
            # Safety-net identik 0_ResetNP: backup original dulu lalu replace id_kelar -> idpb
            $null = Invoke-Vmrun ('-T ws -gu Administrator -gp "" runProgramInGuest "' + $vp + '" "C:\Windows\System32\cmd.exe" /c copy /y C:\ID\idpw.txt C:\ID\idpw.bak_pre_reset.txt') 8000
            $fixedRaw = [regex]::Replace($raw, '(?im)^(\s*)id_kelar\b', '${1}idpb')
            $fixedLocal = Join-Path $tmpDir ("fixed_idpw_" + $i + ".txt")
            [System.IO.File]::WriteAllText($fixedLocal, $fixedRaw, $utf8NoBom)
            $upRes = Invoke-Vmrun ('-T ws -gu Administrator -gp "" copyFileFromHostToGuest "' + $vp + '" "' + $fixedLocal + '" "C:\ID\idpw.txt"') 10000
            if ($upRes.ExitCode -eq 0) {
                $fallbackFixed++
                [Console]::WriteLine("    [SAFETY-NET] $bn masih ada $kelarMatches id_Kelar pasca 0_ResetNP -> otomatis direset bersih ke idpb!")
            } else {
                [Console]::WriteLine("    [WARN] $bn gagal upload idpw fix: $($upRes.Out)")
            }
        }
    } else {
        [Console]::WriteLine("    [WARN] $bn gagal baca C:\ID\idpw.txt: $($cpRes.Out)")
    }

    # Pastikan C:\Ssc\RUN ada (agar Run #2 langsung masuk 0_Pre -> login ID #1 dan tidak tertahan di 0_AbsenTime!)
    $rChk = $runMidAll[$vp]
    if ($rChk.ExitCode -eq 0 -and $rChk.Out -notmatch 'does not exist') {
        $runCreatedByMacro++
    } else {
        $null = Invoke-Vmrun ('-T ws -gu Administrator -gp "" runProgramInGuest "' + $vp + '" "C:\Windows\System32\cmd.exe" /c if exist C:\Ssc\X (copy /y C:\Ssc\X C:\Ssc\RUN) else (echo RUN>C:\Ssc\RUN)') 8000
        $runFixed++
        [Console]::WriteLine("    [SAFETY-NET] $bn belum punya C:\Ssc\RUN -> dibuatkan agar Run #2 langsung login!")
    }
}
[Console]::WriteLine("    Ringkasan pasca Stop #2: ResetNativeMacro=$macroResetOk | SafetyNetFix=$fallbackFixed | RunByMacro=$runCreatedByMacro | RunFixed=$runFixed")

# Pastikan minimal 10 detik penuh berlalu setelah Stop #2
$elapsedStop2 = ((Get-Date) - $stop2Start).TotalSeconds
if ($elapsedStop2 -lt 10) {
    $rem = [Math]::Ceiling(10 - $elapsedStop2)
    [Console]::WriteLine("    Melengkapi jeda 10 detik pasca Stop #2 (+${rem}s)...")
    Start-Sleep -Seconds $rem
}

# PHASE 4: JALANKAN LAGI SCRIPTNYA (#2) di semua VM!
[Console]::WriteLine("[5] PHASE 4: Jalankan lagi script (_Single X-Code AIO.lnk) di semua $($vms.Count) VM ($(Get-Date -Format 'HH:mm:ss'))...")
$null = Invoke-VmrunBatch -Vms $vms -BatchSize $BatchSize -BetweenBatchMs 1200 -ArgBuilder { param($vp) '-T ws -gu Administrator -gp "" runProgramInGuest "' + $vp + '" -noWait -interactive "C:\Windows\System32\wscript.exe" //nologo C:\Windows\Temp\jl_launch.vbs' }

[Console]::WriteLine("    Menunggu 20 detik untuk verifikasi final semua VM aktif berjalan & idpw.txt ter-reset...")
Start-Sleep -Seconds 20

# PHASE 5: VERIFIKASI FINAL SEMUA VM (+ auto-retry launch jika ada 1-2 VM Macro belum nyala)
[Console]::WriteLine("[6] PHASE 5: VERIFIKASI FINAL $($vms.Count)/$($vms.Count) VM ($(Get-Date -Format 'HH:mm:ss'))")
$procFinAll = Invoke-VmrunBatch -Vms $vms -BatchSize $BatchSize -ArgBuilder { param($vp) '-T ws -gu Administrator -gp "" listProcessesInGuest "' + $vp + '"' }

# Auto-retry sekali pada VM yang MacroRecorder-nya belum hidup pasca Phase 4
$retryVms = @()
foreach ($vp in $vms) {
    if ($procFinAll[$vp].Out -notmatch 'MacroRecorder') { $retryVms += $vp }
}
if ($retryVms.Count -gt 0 -and $retryVms.Count -lt $vms.Count) {
    [Console]::WriteLine("    [AUTO-RETRY] $($retryVms.Count) VM belum terdeteksi MacroRecorder -> launch ulang & tunggu 8 detik...")
    $null = Invoke-VmrunBatch -Vms $retryVms -BatchSize $BatchSize -BetweenBatchMs 600 -ArgBuilder { param($vp) '-T ws -gu Administrator -gp "" runProgramInGuest "' + $vp + '" -noWait -interactive "C:\Windows\System32\wscript.exe" //nologo C:\Windows\Temp\jl_launch.vbs' }
    Start-Sleep -Seconds 8
    $procRetry = Invoke-VmrunBatch -Vms $retryVms -BatchSize $BatchSize -ArgBuilder { param($vp) '-T ws -gu Administrator -gp "" listProcessesInGuest "' + $vp + '"' }
    foreach ($vp in $retryVms) { $procFinAll[$vp] = $procRetry[$vp] }
}

$finalOkTopIdpb = 0
$finalMacroAlive = 0
$finalRunExists = 0
$finalPbOrZl = 0
$finalAnyKelar = 0

$finPaths = @{}
for ($i = 0; $i -lt $vms.Count; $i++) { $finPaths[$vms[$i]] = Join-Path $tmpDir ("fin_idpw_" + $i + ".txt") }
$runFinAll = Invoke-VmrunBatch -Vms $vms -BatchSize $BatchSize -ArgBuilder { param($vp) '-T ws -gu Administrator -gp "" fileExistsInGuest "' + $vp + '" "C:\Ssc\RUN"' }
$cpFinAll  = Invoke-VmrunBatch -Vms $vms -BatchSize $BatchSize -ArgBuilder { param($vp) '-T ws -gu Administrator -gp "" copyFileFromGuestToHost "' + $vp + '" "C:\ID\idpw.txt" "' + $finPaths[$vp] + '"' }

for ($i = 0; $i -lt $vms.Count; $i++) {
    $vp = $vms[$i]
    $bn = [System.IO.Path]::GetFileNameWithoutExtension($vp)

    $pRes = $procFinAll[$vp]
    $hasM  = ($pRes.Out -match 'MacroRecorder')
    $hasPB = ($pRes.Out -match 'PointBlank\.exe')
    $hasZL = ($pRes.Out -match 'ZLauncher')
    $hasCB = ($pRes.Out -match 'CB\.exe')
    $hasNP = ($pRes.Out -match 'notepad\.exe')
    if ($hasM) { $finalMacroAlive++ }
    if ($hasPB -or $hasZL -or $hasCB) { $finalPbOrZl++ }

    $rChk = $runFinAll[$vp]
    $hasRun = ($rChk.ExitCode -eq 0 -and $rChk.Out -notmatch 'does not exist')
    if ($hasRun) { $finalRunExists++ }

    $finId = $finPaths[$vp]
    $cpRes = $cpFinAll[$vp]
    $idInfo = "READ_ERR"
    if ($cpRes.ExitCode -eq 0 -and (Test-Path -LiteralPath $finId)) {
        $lines = @([System.IO.File]::ReadAllLines($finId) | Where-Object { $_.Trim() -ne "" })
        $cIdpb = 0; $cKelar = 0; $cErr = 0; $cOth = 0
        $top3 = @()
        $firstAccountIsIdpb = $false
        $checkedFirstAcc = $false
        foreach ($l in $lines) {
            $tr = $l.Trim()
            $toks = $tr -split '\s+'
            $pfx = $toks[0]
            $usr = if ($toks.Length -ge 2) { $toks[1] } else { "" }
            if ($top3.Count -lt 3) { $top3 += ($pfx + $(if ($usr) { " " + $usr } else { "" })) }
            if ($tr -match '(?i)^idpb\b') {
                $cIdpb++
                if (-not $checkedFirstAcc) { $checkedFirstAcc = $true; $firstAccountIsIdpb = $true }
            } elseif ($tr -match '(?i)^id_kelar\b') {
                $cKelar++
                if (-not $checkedFirstAcc) { $checkedFirstAcc = $true; $firstAccountIsIdpb = $false }
            } elseif ($tr -match '(?i)^id_(error|red|minpoin|nonick)\b') {
                $cErr++
                if (-not $checkedFirstAcc) { $checkedFirstAcc = $true; $firstAccountIsIdpb = $false }
            } else {
                $cOth++
            }
        }
        if ($firstAccountIsIdpb) { $finalOkTopIdpb++ }
        if ($cKelar -gt 0) { $finalAnyKelar++ }
        $idInfo = "Tot=$($lines.Count) idpb=$cIdpb kelar=$cKelar err=$cErr Top=[$($top3 -join '; ')]"
    }

    [Console]::WriteLine("  [$($i+1)/$($vms.Count)] $bn | M=$([int]$hasM) ZL=$([int]$hasZL) CB=$([int]$hasCB) PB=$([int]$hasPB) NP=$([int]$hasNP) RUN=$([int]$hasRun) | $idInfo")
}

# Cleanup helper files di dalam guest
$null = Invoke-VmrunBatch -Vms $vms -BatchSize $BatchSize -ArgBuilder { param($vp) '-T ws -gu Administrator -gp "" deleteFileInGuest "' + $vp + '" "C:\Windows\Temp\jl_stop.bat"' }
$null = Invoke-VmrunBatch -Vms $vms -BatchSize $BatchSize -ArgBuilder { param($vp) '-T ws -gu Administrator -gp "" deleteFileInGuest "' + $vp + '" "C:\Windows\Temp\jl_launch.vbs"' }

try { Remove-Item -LiteralPath $tmpDir -Recurse -Force -EA SilentlyContinue } catch {}

$finalStatus = if ($finalAnyKelar -eq 0 -and $finalOkTopIdpb -eq $vms.Count -and $finalMacroAlive -eq $vms.Count) {
    "OK"
} elseif ($finalAnyKelar -eq 0 -and $finalOkTopIdpb -gt 0) {
    "PARTIAL_OK"
} else {
    "WARN"
}

[Console]::WriteLine("======================================================================")
[Console]::WriteLine("FINAL SUMMARY ${hostPc}: TotalVM=$($vms.Count) | TopID=idpb: $finalOkTopIdpb/$($vms.Count) | RemainingKelarVMs=$finalAnyKelar | MacroAlive=$finalMacroAlive/$($vms.Count) | PB/ZL/CB_Active=$finalPbOrZl/$($vms.Count) | RUN_Active=$finalRunExists/$($vms.Count)")
[Console]::WriteLine("JASLOG_RESET_RESULT|PC=$hostPc|Status=$finalStatus|TotalVM=$($vms.Count)|ResetOK=$finalOkTopIdpb|KelarSisa=$finalAnyKelar|MacroAlive=$finalMacroAlive|RunActive=$finalRunExists|PbActive=$finalPbOrZl")
[Console]::WriteLine("=== RESET_JASLOG_ALL_VMS v2.0 END ===")
exit 0
