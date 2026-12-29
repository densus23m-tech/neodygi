param(
    [string]$OpenVmUrl = "https://raw.githubusercontent.com/densus23m-tech/neodygi/main/locked-v404/TEST_OPEN_VM_V8.ps1"
)
$ErrorActionPreference = "Continue"
function Log($m) { Write-Output ("[{0}] {1}" -f (Get-Date -Format "HH:mm:ss"), $m) }

# 1. Cek jumlah VM yang sedang menyala (0% boleh mati/restart!)
$vmxBefore = @(Get-Process -Name "vmware-vmx" -EA SilentlyContinue).Count
Log "[1/4] VM aktif sebelum re-attach GUI: $vmxBefore proses vmware-vmx.exe"
if ($vmxBefore -eq 0) {
    Log "[WARN] Tidak ada vmware-vmx.exe aktif."
    exit 0
}

# 2. Tutup HANYA vmware.exe GUI (vmware-vmx.exe TETAP MENYALA 100%, JANGAN sentuh .vmx.lck!)
$guiProcs = @(Get-Process -Name "vmware", "vmware-tray" -EA SilentlyContinue)
if ($guiProcs.Count -gt 0) {
    Log "[2/4] Menutup $($guiProcs.Count) proses GUI vmware.exe/tray (0% sentuh vmware-vmx.exe)..."
    foreach ($gp in $guiProcs) {
        try { Stop-Process -Id $gp.Id -Force -EA SilentlyContinue } catch {}
    }
    Start-Sleep -Seconds 2
}
$vmxAfterClose = @(Get-Process -Name "vmware-vmx" -EA SilentlyContinue).Count
Log "      [VERIF] VM tetap hidup pasca tutup GUI: $vmxAfterClose / $vmxBefore"

# 3. Reset HANYA daftar tab lama di preferences.ini agar fresh attach ulang ke semua VM hidup (tidak mengubah inventory/pengaturan lain)
$prefPaths = @()
if ($env:APPDATA) { $prefPaths += (Join-Path $env:APPDATA "VMware\preferences.ini") }
$adminPref = "C:\Users\Administrator\AppData\Roaming\VMware\preferences.ini"
if ($prefPaths -notcontains $adminPref) { $prefPaths += $adminPref }

foreach ($pp in $prefPaths) {
    if (Test-Path -LiteralPath $pp) {
        try {
            $rawLines = Get-Content -LiteralPath $pp -EA SilentlyContinue
            $kept = New-Object System.Collections.Generic.List[string]
            foreach ($ln in $rawLines) {
                $s = [string]$ln
                if ($s -match '^\s*pref\.ws\.session\.window\d+\.' -or
                    $s -match '^\s*pref\.ws\.currentObj' -or
                    $s -match '^\s*pref\.vmplayer\.exit\.vmAction' -or
                    $s -match '^\s*pref\.ws\.exit\.vmAction') {
                    continue
                }
                $kept.Add($s)
            }
            $kept.Add('pref.ws.exit.vmAction = "disconnect"')
            $kept.Add('pref.vmplayer.exit.vmAction = "disconnect"')
            $kept.Add('pref.ws.session.window0.thumbnailBar = "FALSE"')
            [System.IO.File]::WriteAllLines($pp, $kept.ToArray(), [System.Text.Encoding]::Default)
            Log "[3/4] Reset tab session lama & aktifkan disconnect-safe pada $pp"
        } catch {
            Log "[WARN] Gagal update $pp : $($_.Exception.Message)"
        }
    }
}

# 4. Unduh / gunakan TEST_OPEN_VM_V8.ps1 -FixViewOnly -NoPrompt di Interactive Session 1 agar semua tab re-attach LIVE + Small Thumbnails!
$tmpWork = Join-Path $env:TEMP ("reattach_gui_" + (Get-Date -Format "HHmmss"))
New-Item -ItemType Directory -Path $tmpWork -Force | Out-Null
$sopScript = Join-Path $tmpWork "OPEN_VM_SOP.ps1"
try {
    $wc = New-Object System.Net.WebClient
    $wc.Headers.Add("User-Agent", "PB-Command-Center/ReattachGui")
    try { $wc.DownloadFile($OpenVmUrl, $sopScript) } finally { $wc.Dispose() }
} catch {
    foreach ($cand in @("C:\VMwareBot\Host\OPEN_VM_V85.ps1", "C:\PBCommandAgent\OPEN_VM_V85.ps1")) {
        if (Test-Path -LiteralPath $cand) { $sopScript = $cand; break }
    }
}

if (-not (Test-Path -LiteralPath $sopScript)) {
    Log "[ERR] Script OPEN_VM SOP tidak ditemukan!"
    exit 1
}

$curSess = try { (Get-Process -Id $PID).SessionId } catch { 1 }
Log "[4/4] Menjalankan OPEN_VM SOP -FixViewOnly -NoPrompt (Session=$curSess, 0 VM restart)..."

if ($curSess -eq 0) {
    $activeUser = ""
    foreach ($exp in @(Get-CimInstance Win32_Process -Filter "Name='explorer.exe'" -EA SilentlyContinue)) {
        $own = Invoke-CimMethod -InputObject $exp -MethodName GetOwner -EA SilentlyContinue
        if ($own -and $own.User) {
            $activeUser = if ($own.Domain) { "$($own.Domain)\$($own.User)" } else { [string]$own.User }
            break
        }
    }
    if (-not $activeUser) { Log "[ERR] Tidak ada sesi desktop interaktif!"; exit 1 }
    $flag = Join-Path $tmpWork "done.flag"
    $wrap = Join-Path $tmpWork "run_s1.ps1"
    [System.IO.File]::WriteAllText($wrap, "& `"$sopScript`" -FixViewOnly -NoPrompt`r`nSet-Content -LiteralPath `"$flag`" -Value `"EXIT=`$LASTEXITCODE`" -Encoding UTF8 -Force", [System.Text.Encoding]::UTF8)
    $tn = "PB_Reattach_GuiLive_Temp"
    try { Unregister-ScheduledTask -TaskName $tn -Confirm:$false -EA SilentlyContinue } catch {}
    $act = New-ScheduledTaskAction -Execute "powershell.exe" -Argument "-NoProfile -NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$wrap`""
    $princ = New-ScheduledTaskPrincipal -UserId $activeUser -LogonType Interactive -RunLevel Highest
    $sett = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Minutes 4)
    Register-ScheduledTask -TaskName $tn -Action $act -Principal $princ -Settings $sett -Force | Out-Null
    Start-ScheduledTask -TaskName $tn
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    while ($sw.Elapsed.TotalSeconds -lt 180) {
        if (Test-Path -LiteralPath $flag) { break }
        Start-Sleep -Seconds 2
    }
    try { Unregister-ScheduledTask -TaskName $tn -Confirm:$false -EA SilentlyContinue } catch {}
    Log "      Selesai Session-1 dalam $([int]$sw.Elapsed.TotalSeconds)s."
} else {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = "powershell.exe"
    $psi.Arguments = "-NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$sopScript`" -FixViewOnly -NoPrompt"
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $p = [System.Diagnostics.Process]::Start($psi)
    $tO = $p.StandardOutput.ReadToEndAsync(); $tE = $p.StandardError.ReadToEndAsync()
    $ex = $p.WaitForExit(180000)
    $sw.Stop()
    if (-not $ex) { try { $p.Kill() } catch {} }
    $outTxt = if ($ex) { try { $tO.GetAwaiter().GetResult() } catch { "" } } else { "TIMEOUT" }
    try { $p.Dispose() } catch {}
    foreach ($ln in ($outTxt -split "`r?`n")) {
        if ($ln -match 'FIX-VIEW|OPEN-TABS|EVAL|Small|WARN|ERROR|Jendela') { Write-Output ("  " + $ln.Trim()) }
    }
    Log "      Selesai Session-1 langsung dalam $([int]$sw.Elapsed.TotalSeconds)s (Exited=$ex)."
}

Start-Sleep -Seconds 2
$vmxFinal = @(Get-Process -Name "vmware-vmx" -EA SilentlyContinue).Count
$guiFinal = @(Get-Process -Name "vmware" -EA SilentlyContinue).Count
Log "=== RE-ATTACH SELESAI: VM Hidup=$vmxFinal/$vmxBefore | GUI vmware.exe=$guiFinal ==="
try { Remove-Item -LiteralPath $tmpWork -Recurse -Force -EA SilentlyContinue } catch {}
exit 0
