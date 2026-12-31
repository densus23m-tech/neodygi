<#
.SYNOPSIS
    KICK_CLANS_SCRAPE2_DIRECT.ps1 v1.0 — Jalankan KICK MEMBER CLAN paralel pada VM PB idle di PC SCRAPE 2
    Tanpa mengganggu VM OUT_CLAN yang sedang aktif & tanpa menyalakan VM WEB idle!
    - Mode -Action START  : pilih N VM PB idle (tidak sedang PB/MCR), tulis C:\IVOS NOSET NOUSE KICK SV0 + idpb:<cmId> <cmPw>, jalankan MacroRecorder!
    - Mode -Action STATUS : baca status LIVE (PB/MCR/Kode/C:\ID\idpw.txt) pada VM kick yg dipilih!
    - Mode -Action CLEANUP: setelah selesai (id_kelar), kembalikan kode VM ke IVOS OC SV0 & bersihkan idpw.txt!
#>
param(
    [ValidateSet("START", "STATUS", "CLEANUP")]
    [string]$Action = "START",
    [string]$ClansJsonB64 = "",
    [string]$VmSlots = "4,2,6,1,5,8",
    [switch]$ForceBorrow
)

$ErrorActionPreference = "Continue"
function Log([string]$m) { Write-Output ("[" + (Get-Date -Format "HH:mm:ss") + "] " + $m) }

$vmrun = @("C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe","C:\Program Files\VMware\VMware Workstation\vmrun.exe") | Where-Object { Test-Path $_ } | Select-Object -First 1
if (-not $vmrun) { Log "[FATAL] vmrun.exe tidak ditemukan!"; exit 1 }

$hostDir = Join-Path ([Environment]::GetFolderPath("MyDocuments")) "VMwareBot\Host"
$stateFile = Join-Path $hostDir "active_kick_clans_state.json"

function Invoke-Vmrun([string]$argStr, [int]$timeoutMs = 15000) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $vmrun; $psi.Arguments = $argStr
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $p = [System.Diagnostics.Process]::Start($psi)
    $tO = $p.StandardOutput.ReadToEndAsync(); $tE = $p.StandardError.ReadToEndAsync()
    if (-not $p.WaitForExit($timeoutMs)) { try { $p.Kill() } catch {}; try { $p.Dispose() } catch {}; return [PSCustomObject]@{ ExitCode = -999; Out = "[TIMEOUT]" } }
    $ec = $p.ExitCode; $txt = (($tO.GetAwaiter().GetResult()) + "`n" + ($tE.GetAwaiter().GetResult())).Trim()
    try { $p.Dispose() } catch {}
    return [PSCustomObject]@{ ExitCode = $ec; Out = $txt }
}

function Get-RunningPbVms {
    $list = @()
    foreach ($p in @(Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe'" -EA SilentlyContinue)) {
        $cl = [string]$p.CommandLine; $vp = ""
        if ($cl -match '"([A-Za-z]:\\[^"]+\.vmx)"') { $vp = [System.IO.Path]::GetFullPath($Matches[1].Trim()) }
        elseif ($cl -match '([A-Za-z]:\\[^\r\n"]+?\.vmx)') { $vp = [System.IO.Path]::GetFullPath($Matches[1].Trim()) }
        if (-not $vp -or $vp -match '(?i)VM[\s_-]*WEB') { continue }
        $bn = [System.IO.Path]::GetFileNameWithoutExtension($vp)
        $slot = if ($bn -match '(\d+)') { [int]$Matches[1] } else { 999 }
        $list += [PSCustomObject]@{ Slot = $slot; Name = $bn; Path = $vp }
    }
    return @($list | Sort-Object Slot)
}

function Read-GuestIdpw([string]$vmx, [int]$slot) {
    $tmp = Join-Path $env:TEMP ("s2_kick_id_" + $slot + "_" + (Get-Random -Max 99999) + ".txt")
    $r = Invoke-Vmrun ("-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$vmx`" `"C:\ID\idpw.txt`" `"$tmp`"") 10000
    $txt = ""
    if ($r.ExitCode -eq 0 -and (Test-Path -LiteralPath $tmp)) {
        $txt = [System.IO.File]::ReadAllText($tmp, [System.Text.Encoding]::UTF8)
        Remove-Item -LiteralPath $tmp -Force -EA SilentlyContinue
    }
    return $txt
}

function Is-KodeFile([string]$n) {
    if ([string]::IsNullOrWhiteSpace($n)) { return $false }
    $t = $n.Trim()
    if ($t -match '^Directory list' -or $t.StartsWith('$') -or $t.StartsWith('.')) { return $false }
    if ($t -match '^(?i)(Windows|Users|Program Files|Program Files \(x86\)|ProgramData|ID|Ssc|Zepetto|PerfLogs|Recovery|System Volume Information|VMQueueAgent|VMwareBot|Documents and Settings|VBS|Temp|bootmgr|BOOTNXT|pagefile|hiberfil|swapfile|autoexec|config)$') { return $false }
    if ($t -match '\.[A-Za-z0-9]{1,5}$') { return $false }
    return ($t -match '(?i)\b(IVOS|KICK|OC|OUT|AQC|BUNDIR|JOB|TB|SV[0-8]|BEGINNER|TRAINING|EXPERT|PUBLIC|CLAN)\b')
}

if ($Action -eq "STATUS") {
    $jobs = @()
    if (Test-Path -LiteralPath $stateFile) {
        try {
            $rawSt = Get-Content -LiteralPath $stateFile -Raw -Encoding UTF8
            $parsed = ConvertFrom-Json -InputObject $rawSt
            if ($parsed -is [System.Collections.IEnumerable] -and -not ($parsed -is [string])) {
                foreach ($x in $parsed) { $jobs += $x }
            } elseif ($parsed) { $jobs += $parsed }
        } catch {}
    }
    Log "=== KICK STATUS (Tracked=$($jobs.Count)) ==="
    foreach ($j in $jobs) {
        $pr = Invoke-Vmrun ("-T ws -gu Administrator -gp `"`" listProcessesInGuest `"$($j.vmx)`"") 10000
        $pbOn = ($pr.Out -match '(?i)PointBlank\.exe')
        $mcrOn = ($pr.Out -match '(?i)MacroRecorder')
        $zlOn = ($pr.Out -match '(?i)ZLauncher')
        $dir = Invoke-Vmrun ("-T ws -gu Administrator -gp `"`" listDirectoryInGuest `"$($j.vmx)`" `"C:\\`"") 10000
        $kodes = (@($dir.Out -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { Is-KodeFile $_ }) -join ", ")
        $idTxt = ((Read-GuestIdpw $j.vmx $j.slot) -replace '\r?\n', ' | ').Trim()
        $done = ($idTxt -match '(?i)id_kelar') -or ([string]::IsNullOrWhiteSpace($idTxt) -and -not $pbOn -and -not $mcrOn)
        $err  = ($idTxt -match '(?i)id_error|id_red|salah')
        $st = if ($err) { "ERROR" } elseif ($done) { "DONE_KELAR" } elseif ($pbOn -or $mcrOn -or $zlOn) { "RUNNING" } else { "STOPPED_PENDING" }
        Write-Output "KICK_STAT|CLAN=$($j.clan)|CM=$($j.cmId)|VM=$($j.vmName)|STATE=$st|PB=$pbOn|MCR=$mcrOn|ZL=$zlOn|KODE=[$kodes]|IDPW=[$idTxt]"
    }
    exit 0
}

if ($Action -eq "CLEANUP") {
    $jobs = @()
    if (Test-Path -LiteralPath $stateFile) {
        try {
            $rawSt = Get-Content -LiteralPath $stateFile -Raw -Encoding UTF8
            $parsedSt = ConvertFrom-Json -InputObject $rawSt
            if ($parsedSt -is [System.Collections.IEnumerable] -and -not ($parsedSt -is [string])) {
                foreach ($x in $parsedSt) { $jobs += $x }
            } elseif ($parsedSt) { $jobs += $parsedSt }
        } catch {}
    }
    $tmpEmpty = Join-Path $env:TEMP "s2_empty.tmp"
    [System.IO.File]::WriteAllText($tmpEmpty, "", [System.Text.Encoding]::ASCII)
    $launchVbs2 = Join-Path $env:TEMP "s2_cleanup_launch.vbs"
    [System.IO.File]::WriteAllText($launchVbs2, @'
Set sh = CreateObject("WScript.Shell")
Set fso = CreateObject("Scripting.FileSystemObject")
Dim p1, p2
p1 = "C:\Users\Administrator\Desktop\_Single X-Code AIO.lnk"
p2 = "C:\Users\Administrator\AppData\Roaming\Microsoft\Windows\Start Menu\Programs\Startup\_Single X-Code AIO.lnk"
If fso.FileExists(p1) Then
  sh.Run """" & p1 & """", 1, False
ElseIf fso.FileExists(p2) Then
  sh.Run """" & p2 & """", 1, False
End If
'@, [System.Text.Encoding]::ASCII)
    foreach ($j in $jobs) {
        $dir = Invoke-Vmrun ("-T ws -gu Administrator -gp `"`" listDirectoryInGuest `"$($j.vmx)`" `"C:\\`"") 10000
        $liveKodes = @($dir.Out -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { Is-KodeFile $_ })
        if (($liveKodes | Where-Object { $_ -match '(?i)KICK' }).Count -eq 0) {
            Log "[CLEANUP SKIP] $($j.vmName) ($($j.clan)) sudah kembali aktif ke [$($liveKodes -join ', ')] -> 0% disentuh!"
            continue
        }
        foreach ($kf in $liveKodes) {
            $null = Invoke-Vmrun ("-T ws -gu Administrator -gp `"`" deleteFileInGuest `"$($j.vmx)`" `"C:\$kf`"") 10000
        }
        $null = Invoke-Vmrun ("-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$($j.vmx)`" `"$tmpEmpty`" `"C:\IVOS OC SV0`"") 10000
        $savedText = [string]$j.savedIdpw
        if (-not [string]::IsNullOrWhiteSpace($savedText)) {
            $tmpRest = Join-Path $env:TEMP ("s2_rest_idpw_" + $j.slot + ".txt")
            [System.IO.File]::WriteAllText($tmpRest, $savedText, [System.Text.Encoding]::ASCII)
            $null = Invoke-Vmrun ("-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$($j.vmx)`" `"$tmpRest`" `"C:\ID\idpw.txt`"") 10000
            Remove-Item -LiteralPath $tmpRest -Force -EA SilentlyContinue
            $null = Invoke-Vmrun ("-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$($j.vmx)`" `"$launchVbs2`" `"C:\Windows\Temp\s2_cleanup_launch.vbs`"") 10000
            $null = Invoke-Vmrun ("-T ws -gu Administrator -gp `"`" runProgramInGuest `"$($j.vmx)`" -noWait -interactive `"C:\Windows\System32\wscript.exe`" //nologo `"C:\Windows\Temp\s2_cleanup_launch.vbs`"") 12000
            Log "[CLEANUP OK] $($j.vmName) ($($j.clan)) -> restored C:\IVOS OC SV0 + restored pending OUT_CLAN idpw.txt & relaunched MCR!"
        } else {
            $null = Invoke-Vmrun ("-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$($j.vmx)`" `"$tmpEmpty`" `"C:\ID\idpw.txt`"") 10000
            Log "[CLEANUP OK] $($j.vmName) ($($j.clan)) -> restored C:\IVOS OC SV0 & cleared idpw.txt"
        }
    }
    Remove-Item -LiteralPath $tmpEmpty, $launchVbs2 -Force -EA SilentlyContinue
    exit 0
}

# ACTION = START
if ([string]::IsNullOrWhiteSpace($ClansJsonB64)) { Log "[ERROR] ClansJsonB64 wajib diisi!"; exit 1 }
$jsonStr = [System.Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($ClansJsonB64))
$parsedClans = ConvertFrom-Json -InputObject $jsonStr
$clans = @($parsedClans)
Log "Target Clans ($($clans.Count)): $((($clans | ForEach-Object { "$($_.clan)($($_.cmId))" }) -join ', '))"
$prefSlots = @($VmSlots -split '[,\s]+' | Where-Object { $_ -match '^\d+$' } | ForEach-Object { [int]$_ })

$runningVms = Get-RunningPbVms
Log "Running PB VMs on PC SCRAPE 2: $($runningVms.Count) ($((($runningVms | ForEach-Object { $_.Name }) -join ', ')))"

# Scan seluruh PB VM untuk memilih prioritas: 1) Idle total, 2) HasPendingIdpb=False, 3) PB=False (jika -ForceBorrow)
$scanned = @()
$orderedCands = @($runningVms | Sort-Object { $idx = [Array]::IndexOf($prefSlots, $_.Slot); if ($idx -ge 0) { $idx } else { 999 + $_.Slot } })
foreach ($v in $orderedCands) {
    $pr = Invoke-Vmrun ("-T ws -gu Administrator -gp `"`" listProcessesInGuest `"$($v.Path)`"") 10000
    if ($pr.ExitCode -ne 0) { Log "  [SKIP] $($v.Name): Tools tidak merespon"; continue }
    $pbOn = ($pr.Out -match '(?i)PointBlank\.exe|ZLauncher\.exe')
    $mcrOn = ($pr.Out -match '(?i)MacroRecorder')
    $idRaw = Read-GuestIdpw $v.Path $v.Slot
    $hasPending = ($idRaw -match '(?i)idpb\s*:')
    $prio = if (-not $pbOn -and -not $mcrOn -and -not $hasPending) { 1 }
            elseif (-not $pbOn -and -not $hasPending) { 2 }
            elseif (-not $pbOn) { 3 }
            else { 4 }
    Log "  [SCAN] $($v.Name): Prio=$prio PB=$pbOn MCR=$mcrOn HasPendingIdpb=$hasPending"
    $scanned += [PSCustomObject]@{ Vm = $v; Prio = $prio; PbOn = $pbOn; McrOn = $mcrOn; HasPending = $hasPending; SavedIdpw = $idRaw }
}

$eligible = if ($ForceBorrow) {
    @($scanned | Sort-Object Prio, { $idx = [Array]::IndexOf($prefSlots, $_.Vm.Slot); if ($idx -ge 0) { $idx } else { 999 } })
} else {
    @($scanned | Where-Object { $_.Prio -le 2 } | Sort-Object Prio)
}

if ($eligible.Count -lt $clans.Count) {
    Log "[ERROR] Hanya tersedia $($eligible.Count) VM eligible, butuh $($clans.Count) VM!"
    exit 1
}
$picked = @($eligible | Select-Object -First $clans.Count)

$tmpEmpty = Join-Path $env:TEMP "s2_kick_code.tmp"
[System.IO.File]::WriteAllText($tmpEmpty, "", [System.Text.Encoding]::ASCII)

$stopBat = Join-Path $env:TEMP "s2_kick_stop.bat"
[System.IO.File]::WriteAllText($stopBat, @"
@echo off
taskkill /F /IM MacroRecorder.exe >nul 2>&1
taskkill /F /IM MacroRecorder64.exe >nul 2>&1
taskkill /F /IM notepad.exe >nul 2>&1
taskkill /F /IM PointBlank.exe >nul 2>&1
taskkill /F /IM ZLauncher.exe >nul 2>&1
taskkill /F /IM PBLauncher.exe >nul 2>&1
taskkill /F /IM CB.exe >nul 2>&1
del /f /q C:\Ssc\SRP >nul 2>&1
exit /b 0
"@, [System.Text.Encoding]::ASCII)

$launchVbs = Join-Path $env:TEMP "s2_kick_launch.vbs"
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

$tracked = @()
for ($i = 0; $i -lt $clans.Count; $i++) {
    $c = $clans[$i]
    $pick = $picked[$i]
    $v = $pick.Vm
    Log "[LAUNCH $($i+1)/$($clans.Count)] Clan=$($c.clan) | CM=$($c.cmId) -> $($v.Name) (Prio=$($pick.Prio), SavedIdpwLen=$($pick.SavedIdpw.Length))"

    # 1. Stop sisa proses + bersihkan kode lama di C:\
    $null = Invoke-Vmrun ("-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$($v.Path)`" `"$stopBat`" `"C:\Windows\Temp\s2_kick_stop.bat`"") 10000
    $null = Invoke-Vmrun ("-T ws -gu Administrator -gp `"`" runProgramInGuest `"$($v.Path)`" `"C:\Windows\System32\cmd.exe`" /c `"C:\Windows\Temp\s2_kick_stop.bat`"") 12000

    $dir = Invoke-Vmrun ("-T ws -gu Administrator -gp `"`" listDirectoryInGuest `"$($v.Path)`" `"C:\\`"") 10000
    foreach ($kf in @($dir.Out -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { Is-KodeFile $_ })) {
        $dr = Invoke-Vmrun ("-T ws -gu Administrator -gp `"`" deleteFileInGuest `"$($v.Path)`" `"C:\$kf`"") 10000
        if ($dr.ExitCode -ne 0) { $null = Invoke-Vmrun ("-T ws -gu Administrator -gp `"`" deleteDirectoryInGuest `"$($v.Path)`" `"C:\$kf`"") 10000 }
    }

    # 2. Tulis kode KICK + SV0: "IVOS NOSET NOUSE KICK SV0"
    $cpK = Invoke-Vmrun ("-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$($v.Path)`" `"$tmpEmpty`" `"C:\IVOS NOSET NOUSE KICK SV0`"") 12000
    # 3. Tulis C:\ID\idpw.txt format paten: "idpb: <cmId> <cmPw>" (0 BOM ASCII)
    $tmpId = Join-Path $env:TEMP ("s2_kick_idpw_" + $v.Slot + ".txt")
    [System.IO.File]::WriteAllText($tmpId, ("idpb: " + $c.cmId + " " + $c.cmPw + "`r`n"), [System.Text.Encoding]::ASCII)
    $cpI = Invoke-Vmrun ("-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$($v.Path)`" `"$tmpId`" `"C:\ID\idpw.txt`"") 12000
    Remove-Item -LiteralPath $tmpId -Force -EA SilentlyContinue

    # 4. Jalankan MacroRecorder interaktif!
    $null = Invoke-Vmrun ("-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$($v.Path)`" `"$launchVbs`" `"C:\Windows\Temp\s2_kick_launch.vbs`"") 10000
    $lr = Invoke-Vmrun ("-T ws -gu Administrator -gp `"`" runProgramInGuest `"$($v.Path)`" -noWait -interactive `"C:\Windows\System32\wscript.exe`" //nologo `"C:\Windows\Temp\s2_kick_launch.vbs`"") 12000
    Log "  -> KodeEC=$($cpK.ExitCode) IdpwEC=$($cpI.ExitCode) LaunchEC=$($lr.ExitCode)"

    $tracked += [ordered]@{
        clan      = $c.clan
        cmId      = $c.cmId
        vmSlot    = $v.Slot
        slot      = $v.Slot
        vmName    = $v.Name
        vmx       = $v.Path
        savedIdpw = $(if ($pick.HasPending) { $pick.SavedIdpw } else { "" })
        startedAt = (Get-Date -Format "yyyy-MM-dd HH:mm:ss")
    }
    Start-Sleep -Seconds 2
}

[System.IO.File]::WriteAllText($stateFile, ($tracked | ConvertTo-Json -Depth 4), (New-Object System.Text.UTF8Encoding($false)))
Remove-Item -LiteralPath $tmpEmpty, $stopBat, $launchVbs -Force -EA SilentlyContinue
Start-Sleep -Seconds 6

# Verifikasi langsung apakah MacroRecorder & ZLauncher/PB sudah hidup di ke-3 VM!
foreach ($t in $tracked) {
    $pr = Invoke-Vmrun ("-T ws -gu Administrator -gp `"`" listProcessesInGuest `"$($t.vmx)`"") 10000
    $mcrOn = ($pr.Out -match '(?i)MacroRecorder')
    $pbOrZl = ($pr.Out -match '(?i)PointBlank\.exe|ZLauncher\.exe')
    Log "[VERIFY] $($t.clan) ($($t.cmId)) @ $($t.vmName) => MCR=$mcrOn | PB/ZL=$pbOrZl"
}
Log "=== KICK LAUNCHED FOR $($tracked.Count) CLANS ==="
exit 0
