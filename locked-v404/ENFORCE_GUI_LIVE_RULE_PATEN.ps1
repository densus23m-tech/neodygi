<#
.SYNOPSIS
    ENFORCE_GUI_LIVE_RULE_PATEN.ps1 v1.0 — 1 ATURAN PATEN TUNGGAL "GUI WAJIB MUNCUL LIVE (0 BLACK SCREEN)"
    Dipanggil oleh seluruh skrip VM armada (RESTORE, FAST_APPLY, UPDATE_MCR_CLAN, AUTO_INSTALL_VM, RECOVERY_VM, UPDATE_PB):
      - Phase PreStart  : Saat 0 VM nyala -> tutup GUI kosong -> bersih lock yatim & heal .vmxf -> buka Workstation SOP (Pre-Open Tabs + Small Thumbnails) SEBELUM vmrun start nogui!
      - Phase PostStart : Pasca start VM -> audit live vmware.exe + .vmx.lck PID ownership -> auto self-heal (FixViewOnly / Re-Attach 0 VM restart) jika GUI mati/tersembunyi/black screen!
#>
param(
    [ValidateSet("PreStart", "PostStart")]
    [string]$Phase = "PostStart",
    [int]$ForceFixView = 0,
    [int]$TimeoutSec = 240,
    [string]$OpenVmUrl = "https://raw.githubusercontent.com/densus23m-tech/neodygi/3e42f066ffa451abce9efc73cc2fab89d1385626/locked-v404/TEST_OPEN_VM_V8.ps1"
)

$ErrorActionPreference = "Continue"
try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch {}
function Log($m) { Write-Output ("      [RULE PATEN GUI] {0}" -f $m) }

function Get-OpenVmScriptPath {
    param([string]$TmpWork)
    $docs = [Environment]::GetFolderPath("MyDocuments")
    $hostDir = if ($docs) { Join-Path $docs "VMwareBot\Host" } else { "C:\Users\Administrator\Documents\VMwareBot\Host" }
    $tmpSop = Join-Path $TmpWork "OPEN_VM_RULE_PATEN.ps1"
    try {
        $wc = New-Object System.Net.WebClient
        $wc.Headers.Add("User-Agent", "PB-Command-Center/RulePatenGuiV1")
        try { $wc.DownloadFile($OpenVmUrl, $tmpSop) } finally { $wc.Dispose() }
        if ((Test-Path -LiteralPath $tmpSop) -and (Get-Item -LiteralPath $tmpSop).Length -gt 20000) {
            try {
                if (Test-Path -LiteralPath $hostDir) {
                    Copy-Item -LiteralPath $tmpSop -Destination (Join-Path $hostDir "OPEN_VM_V85.ps1") -Force -EA SilentlyContinue
                }
            } catch {}
            return $tmpSop
        }
    } catch {}
    foreach ($cand in @(
        (Join-Path $hostDir "OPEN_VM_V85.ps1"),
        "C:\Users\Administrator\Documents\VMwareBot\Host\OPEN_VM_V85.ps1",
        "C:\VMwareBot\Host\OPEN_VM_V85.ps1"
    )) {
        if ($cand -and (Test-Path -LiteralPath $cand)) { return $cand }
    }
    return ""
}

function Set-DisconnectSafePreferences {
    param([switch]$ResetSessionTabs)
    $prefPaths = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    if ($env:APPDATA) { $null = $prefPaths.Add((Join-Path $env:APPDATA "VMware\preferences.ini")) }
    $null = $prefPaths.Add("C:\Users\Administrator\AppData\Roaming\VMware\preferences.ini")
    foreach ($pp in $prefPaths) {
        if (-not (Test-Path -LiteralPath $pp)) { continue }
        try {
            $rawLines = Get-Content -LiteralPath $pp -EA SilentlyContinue
            $kept = New-Object 'System.Collections.Generic.List[string]'
            foreach ($ln in $rawLines) {
                $s = [string]$ln
                if ($s -match '^\s*pref\.(?:ws|vmplayer)\.exit\.vmAction') { continue }
                if ($ResetSessionTabs -and ($s -match '^\s*pref\.ws\.session\.window\d+\.' -or $s -match '^\s*pref\.ws\.currentObj')) { continue }
                $kept.Add($s)
            }
            $kept.Add('pref.ws.exit.vmAction = "disconnect"')
            $kept.Add('pref.vmplayer.exit.vmAction = "disconnect"')
            if ($ResetSessionTabs) { $kept.Add('pref.ws.session.window0.thumbnailBar = "FALSE"') }
            [System.IO.File]::WriteAllLines($pp, $kept.ToArray(), [System.Text.Encoding]::Default)
        } catch {}
    }
}

function Invoke-OpenVmInInteractiveSession {
    param(
        [string]$ScriptPath,
        [string]$ArgsString,
        [int]$MaxSec,
        [string]$TmpWork
    )
    $curSess = try { (Get-Process -Id $PID).SessionId } catch { 1 }
    if ($curSess -eq 0) {
        $activeUser = ""
        try {
            foreach ($exp in @(Get-CimInstance Win32_Process -Filter "Name='explorer.exe'" -EA SilentlyContinue)) {
                $own = Invoke-CimMethod -InputObject $exp -MethodName GetOwner -EA SilentlyContinue
                if ($own -and $own.User) {
                    $activeUser = if ($own.Domain) { "$($own.Domain)\$($own.User)" } else { [string]$own.User }
                    break
                }
            }
        } catch {}
        if (-not $activeUser) {
            Log "WARN: Session 0 tanpa sesi desktop explorer.exe -> tidak bisa buka GUI."
            return $false
        }
        $flag = Join-Path $TmpWork "rp_gui_done.flag"
        $wrap = Join-Path $TmpWork "rp_gui_s1.ps1"
        [System.IO.File]::WriteAllText($wrap, "& `"$ScriptPath`" $ArgsString`r`nSet-Content -LiteralPath `"$flag`" -Value `"EXIT=`$LASTEXITCODE`" -Encoding UTF8 -Force", [System.Text.Encoding]::UTF8)
        $tn = "PB_RulePaten_GuiLive_Temp"
        try { Unregister-ScheduledTask -TaskName $tn -Confirm:$false -EA SilentlyContinue } catch {}
        $act = New-ScheduledTaskAction -Execute "powershell.exe" -Argument "-NoProfile -NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$wrap`""
        $princ = New-ScheduledTaskPrincipal -UserId $activeUser -LogonType Interactive -RunLevel Highest
        $sett = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Minutes ([Math]::Max(3, [int][Math]::Ceiling($MaxSec / 60.0) + 1)))
        Register-ScheduledTask -TaskName $tn -Action $act -Principal $princ -Settings $sett -Force | Out-Null
        Start-ScheduledTask -TaskName $tn
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        $done = $false
        while ($sw.Elapsed.TotalSeconds -lt $MaxSec) {
            if (Test-Path -LiteralPath $flag) { $done = $true; break }
            Start-Sleep -Seconds 2
        }
        $sw.Stop()
        if (-not $done) { try { Stop-ScheduledTask -TaskName $tn -EA SilentlyContinue } catch {} }
        try { Unregister-ScheduledTask -TaskName $tn -Confirm:$false -EA SilentlyContinue } catch {}
        Log "Session-1 Bridge ($ArgsString) selesai dalam $([int]$sw.Elapsed.TotalSeconds)s (Done=$done)."
        return $done
    } else {
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = "powershell.exe"
        $psi.Arguments = "-NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$ScriptPath`" $ArgsString"
        $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
        $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        $p = [System.Diagnostics.Process]::Start($psi)
        $tO = $p.StandardOutput.ReadToEndAsync(); $tE = $p.StandardError.ReadToEndAsync()
        $ex = $p.WaitForExit($MaxSec * 1000)
        $sw.Stop()
        if (-not $ex) { try { $p.Kill() } catch {} }
        $outTxt = if ($ex) { try { $tO.GetAwaiter().GetResult() } catch { "" } } else { "" }
        try { $p.Dispose() } catch {}
        foreach ($ln in ($outTxt -split "`r?`n")) {
            if ($ln -match 'EVAL|FIX-VIEW|SKIP-START-VM|SELESAI|WARN') { Write-Output ("        " + $ln.Trim()) }
        }
        Log "Session-1 langsung ($ArgsString) selesai dalam $([int]$sw.Elapsed.TotalSeconds)s (Exited=$ex)."
        return $ex
    }
}

$tmpWork = Join-Path ([System.IO.Path]::GetFullPath($env:TEMP)) ("rp_gui_" + (Get-Date -Format "HHmmss") + "_" + (Get-Random -Maximum 9999))
New-Item -ItemType Directory -Path $tmpWork -Force | Out-Null

try {
    $vmxProcs = @(Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe' OR Name='vmware-vmx-debug.exe'" -EA SilentlyContinue)
    $guiProcs = @(Get-Process -Name "vmware" -EA SilentlyContinue)

    if ($Phase -eq "PreStart") {
        if ($vmxProcs.Count -gt 0) {
            Log "PreStart: $($vmxProcs.Count) VM lain masih berjalan -> skip reset GUI (PostStart akan verifikasi & attach tab yang kurang)."
            exit 0
        }
        # 0 VM menyala -> aman tutup GUI kosong & bersihkan orphan lock sebelum buka Workstation SOP!
        if ($guiProcs.Count -gt 0) {
            foreach ($gp in $guiProcs) { try { $null = $gp.CloseMainWindow() } catch {} }
            Start-Sleep -Seconds 2
            foreach ($gp in @(Get-Process -Name "vmware", "vmware-tray" -EA SilentlyContinue)) {
                try { Stop-Process -Id $gp.Id -Force -EA SilentlyContinue } catch {}
            }
            Start-Sleep -Milliseconds 800
        }
        Set-DisconnectSafePreferences
        $sop = Get-OpenVmScriptPath -TmpWork $tmpWork
        if ($sop) {
            Log "PreStart: Membuka Workstation SOP (-SkipStartVm -NoPrompt) saat 0 VM nyala agar seluruh tab ter-attach LIVE sebelum start..."
            $null = Invoke-OpenVmInInteractiveSession -ScriptPath $sop -ArgsString "-SkipStartVm -NoPrompt" -MaxSec 120 -TmpWork $tmpWork
        } else {
            Log "WARN: Script OPEN_VM tidak ditemukan pada PreStart."
        }
        exit 0
    }

    # === Phase PostStart ===
    if ($vmxProcs.Count -eq 0) {
        Log "PostStart: 0 VM berjalan -> skip."
        exit 0
    }

    # Audit koneksi live .vmx.lck -> PID vmware.exe aktif (deteksi black screen / Home-tab kosong!)
    function Get-GuiAttachStats {
        param([object[]]$VmxList)
        $gProcs = @(Get-Process -Name "vmware" -EA SilentlyContinue)
        $gPids = New-Object 'System.Collections.Generic.HashSet[int]'
        $gVis = 0
        foreach ($g in $gProcs) {
            $null = $gPids.Add([int]$g.Id)
            if ($g.MainWindowHandle -ne [IntPtr]::Zero) { $gVis++ }
        }
        $withGui = 0; $noGui = 0; $lckEx = 0
        $runningVmxPaths = New-Object 'System.Collections.Generic.List[string]'
        foreach ($vp in $VmxList) {
            $cl = [string]$vp.CommandLine
            $vmxPath = ""
            if ($cl -match '"([A-Za-z]:\\[^"]+\.vmx)"') { $vmxPath = $Matches[1].Trim() }
            elseif ($cl -match '([A-Za-z]:\\[^\r\n"]+?\.vmx)') { $vmxPath = $Matches[1].Trim() }
            if (-not $vmxPath -or -not (Test-Path -LiteralPath $vmxPath)) { continue }
            $runningVmxPaths.Add($vmxPath)
            $lckDir = "$vmxPath.lck"
            if (-not (Test-Path -LiteralPath $lckDir)) { $noGui++; continue }
            $lckEx++
            $hasLiveGui = $false
            foreach ($lf in @(Get-ChildItem -LiteralPath $lckDir -File -Filter "*.lck" -EA SilentlyContinue)) {
                try {
                    $txt = [System.IO.File]::ReadAllText($lf.FullName)
                    foreach ($m in [regex]::Matches($txt, '(?i)(\d+)-\d+\(vmware\.exe\)')) {
                        if ($gPids.Contains([int]$m.Groups[1].Value)) { $hasLiveGui = $true; break }
                    }
                    if ($hasLiveGui) { break }
                } catch {}
            }
            if ($hasLiveGui) { $withGui++ } else { $noGui++ }
        }
        return [pscustomobject]@{
            GuiCount = $gProcs.Count
            GuiVis = $gVis
            LckExists = $lckEx
            LckWithGui = $withGui
            LckNoGui = $noGui
            VmxPaths = $runningVmxPaths.ToArray()
        }
    }

    function Invoke-DirectAttachRunningVmx {
        param([string[]]$VmxPaths, [string]$TmpWork)
        if (-not $VmxPaths -or $VmxPaths.Count -eq 0) { return $false }
        $vmwareExe = @(
            "C:\Program Files (x86)\VMware\VMware Workstation\vmware.exe",
            "C:\Program Files\VMware\VMware Workstation\vmware.exe"
        ) | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
        if (-not $vmwareExe) { Log "WARN: vmware.exe tidak ditemukan untuk DirectAttach."; return $false }
        $listFile = Join-Path $TmpWork "attach_vmx_list.txt"
        [System.IO.File]::WriteAllLines($listFile, $VmxPaths, [System.Text.Encoding]::UTF8)
        $attachScript = Join-Path $TmpWork "direct_attach_gui.ps1"
        $code = @'
param([string]$VmwareExe, [string]$ListFile)
$ErrorActionPreference = "Continue"
$paths = @(Get-Content -LiteralPath $ListFile -Encoding UTF8 | Where-Object { $_ -and (Test-Path -LiteralPath $_) })
if ($paths.Count -eq 0) { exit 0 }
# Buka VM pertama agar jendela Workstation terbuka di tab VM (bukan Home tab)
Start-Process -FilePath $VmwareExe -ArgumentList ('"' + $paths[0] + '"') -WindowStyle Normal
Start-Sleep -Seconds 4
for ($i = 1; $i -lt $paths.Count; $i += 8) {
    $end = [Math]::Min($i + 7, $paths.Count - 1)
    $batch = @()
    for ($j = $i; $j -le $end; $j++) { $batch += ('"' + $paths[$j] + '"') }
    Start-Process -FilePath $VmwareExe -ArgumentList ($batch -join ' ')
    Start-Sleep -Milliseconds 1800
}
Start-Sleep -Seconds 3
'@
        [System.IO.File]::WriteAllText($attachScript, $code, [System.Text.Encoding]::UTF8)
        $argsStr = "-VmwareExe `"$vmwareExe`" -ListFile `"$listFile`""
        Log "Direct-Attach Fallback: Mengaitkan $($VmxPaths.Count) VM menyala langsung ke tab Workstation GUI (0 VM restart)..."
        return (Invoke-OpenVmInInteractiveSession -ScriptPath $attachScript -ArgsString $argsStr -MaxSec 90 -TmpWork $TmpWork)
    }

    $st = Get-GuiAttachStats -VmxList $vmxProcs
    $guiVis = $st.GuiVis
    $lckWithGui = $st.LckWithGui
    $lckNoGui = $st.LckNoGui
    $lckExists = $st.LckExists

    # Keputusan deterministik Anti-Blackscreen & Anti-HomeTabKosong (0 VM restart!)
    if ($st.GuiCount -eq 0 -or $guiVis -eq 0) {
        Log "DETEKSI: $($vmxProcs.Count) VM menyala tanpa GUI terlihat (gui=$($st.GuiCount), vis=$guiVis) -> buka GUI & attach semua tab LIVE (0 VM restart)..."
        Set-DisconnectSafePreferences -ResetSessionTabs
        $sop = Get-OpenVmScriptPath -TmpWork $tmpWork
        if ($sop) { $null = Invoke-OpenVmInInteractiveSession -ScriptPath $sop -ArgsString "-FixViewOnly -NoPrompt" -MaxSec $TimeoutSec -TmpWork $tmpWork }
        $st2 = Get-GuiAttachStats -VmxList $vmxProcs
        if ($st2.LckWithGui -eq 0 -and $st2.VmxPaths.Count -gt 0) {
            $null = Invoke-DirectAttachRunningVmx -VmxPaths $st2.VmxPaths -TmpWork $tmpWork
            $st2 = Get-GuiAttachStats -VmxList $vmxProcs
        }
        Log "HASIL POST-HEAL: gui=$($st2.GuiVis) jendela | lckWithGui=$($st2.LckWithGui)/$($vmxProcs.Count)"
    } elseif ($lckWithGui -eq 0) {
        Log "DETEKSI BLACK SCREEN / HOME-TAB KOSONG: $($vmxProcs.Count) VM menyala tapi 0 terhubung ke GUI (lckEx=$lckExists, lckNoGui=$lckNoGui) -> reset GUI bersih (0 VM restart)..."
        Set-DisconnectSafePreferences -ResetSessionTabs
        foreach ($gp in @(Get-Process -Name "vmware", "vmware-tray" -EA SilentlyContinue)) {
            try { Stop-Process -Id $gp.Id -Force -EA SilentlyContinue } catch {}
        }
        Start-Sleep -Seconds 2
        $sop = Get-OpenVmScriptPath -TmpWork $tmpWork
        if ($sop) { $null = Invoke-OpenVmInInteractiveSession -ScriptPath $sop -ArgsString "-FixViewOnly -NoPrompt" -MaxSec $TimeoutSec -TmpWork $tmpWork }
        $st2 = Get-GuiAttachStats -VmxList $vmxProcs
        if ($st2.LckWithGui -eq 0 -and $st2.VmxPaths.Count -gt 0) {
            $null = Invoke-DirectAttachRunningVmx -VmxPaths $st2.VmxPaths -TmpWork $tmpWork
            $st2 = Get-GuiAttachStats -VmxList $vmxProcs
        }
        Log "HASIL POST-HEAL: gui=$($st2.GuiVis) jendela | lckWithGui=$($st2.LckWithGui)/$($vmxProcs.Count)"
    } elseif ($lckNoGui -gt 0 -or $ForceFixView -eq 1) {
        Log "DETEKSI PARTIAL/RAPID FIX: lckWithGui=$lckWithGui | lckNoGui=$lckNoGui | Force=$ForceFixView -> jalankan FixViewOnly (0 VM restart)..."
        Set-DisconnectSafePreferences
        $sop = Get-OpenVmScriptPath -TmpWork $tmpWork
        if ($sop) { $null = Invoke-OpenVmInInteractiveSession -ScriptPath $sop -ArgsString "-FixViewOnly -NoPrompt" -MaxSec $TimeoutSec -TmpWork $tmpWork }
        $st2 = Get-GuiAttachStats -VmxList $vmxProcs
        Log "HASIL POST-FIX: gui=$($st2.GuiVis) jendela | lckWithGui=$($st2.LckWithGui)/$($vmxProcs.Count)"
    } else {
        Log "OK! $($vmxProcs.Count) VM terverifikasi tampil LIVE di GUI ($guiVis jendela, lckWithGui=$lckWithGui, 0 black screen)."
    }
} finally {
    try { if (Test-Path -LiteralPath $tmpWork) { Remove-Item -LiteralPath $tmpWork -Recurse -Force -EA SilentlyContinue } } catch {}
}
exit 0
