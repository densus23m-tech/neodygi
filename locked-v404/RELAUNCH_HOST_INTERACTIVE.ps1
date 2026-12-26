<#
.SYNOPSIS
    RELAUNCH_HOST_INTERACTIVE.ps1 — Pulihkan Sesi Layar Interaktif (Session 1) + Opsional Upgrade HostSheetBridge v4.1.26 (Turbo Realtime Screen)
    0% sentuh VM / VMware! Memindahkan HostSheetBridge yang terjebak di Session 0 kembali ke Desktop Interaktif agar Intip Layar langsung jalan!
#>
param(
    [string]$UpgradeExeUrl = "",
    [string]$UpgradeExeSha256 = ""
)

$ErrorActionPreference = "Stop"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

function Get-Sha256Lower([string]$path) {
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $fs = [System.IO.File]::OpenRead($path)
        try { return ([BitConverter]::ToString($sha.ComputeHash($fs)) -replace "-", "").ToLowerInvariant() }
        finally { $fs.Close() }
    } finally { $sha.Dispose() }
}

try {
    Write-Output "=== PULIHKAN SESI INTERAKTIF HOSTSHEETBRIDGE (INTIP LAYAR FIX + 0% VM RESTART) ==="

    # 1. Locate HostSheetBridge.exe
    $hostExe = ""
    $curSess = -1
    $proc = Get-Process -Name "HostSheetBridge" -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($proc) {
        $curSess = $proc.SessionId
        try { $hostExe = $proc.MainModule.FileName } catch {}
    }
    if (-not $hostExe) {
        try {
            $wmiProc = Get-CimInstance Win32_Process -Filter "Name='HostSheetBridge.exe'" -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($wmiProc -and $wmiProc.ExecutablePath) { $hostExe = [string]$wmiProc.ExecutablePath }
        } catch {}
    }
    if (-not $hostExe) {
        $docs = [Environment]::GetFolderPath("MyDocuments")
        $cand = Join-Path $docs "VMwareBot\Host\HostSheetBridge.exe"
        if (Test-Path -LiteralPath $cand) { $hostExe = $cand }
    }
    if (-not $hostExe) {
        foreach ($uDir in @(Get-ChildItem -LiteralPath "C:\Users" -Directory -ErrorAction SilentlyContinue)) {
            $cand = Join-Path $uDir.FullName "Documents\VMwareBot\Host\HostSheetBridge.exe"
            if (Test-Path -LiteralPath $cand) { $hostExe = $cand; break }
        }
    }
    if (-not $hostExe -or -not (Test-Path -LiteralPath $hostExe)) {
        throw "HostSheetBridge.exe tidak ditemukan!"
    }
    $hostDir = Split-Path -Parent $hostExe
    Write-Output "[1/3] HostDir: $hostDir (Sesi saat ini: Session $curSess)"

    # 2. Optional atomic upgrade to v4.1.26 (Turbo Realtime Screen)
    $tmpExe = ""
    if (-not [string]::IsNullOrWhiteSpace($UpgradeExeUrl)) {
        $needDl = $true
        if (-not [string]::IsNullOrWhiteSpace($UpgradeExeSha256)) {
            try {
                if ((Get-Sha256Lower $hostExe) -eq $UpgradeExeSha256.Trim().ToLowerInvariant()) { $needDl = $false }
            } catch {}
        }
        if ($needDl) {
            Write-Output "[2/3] Mengunduh & verifikasi SHA256 HostSheetBridge Turbo v4.1.27..."
            $tmpExe = $hostExe + ".v4127_new"
            $wc = New-Object System.Net.WebClient
            $wc.Headers.Add("User-Agent", "PB-Command-Center/4.1.27")
            try { $wc.DownloadFile($UpgradeExeUrl.Trim(), $tmpExe) } finally { $wc.Dispose() }
            if (-not [string]::IsNullOrWhiteSpace($UpgradeExeSha256)) {
                $actSha = Get-Sha256Lower $tmpExe
                if ($actSha -ne $UpgradeExeSha256.Trim().ToLowerInvariant()) {
                    try { [System.IO.File]::Delete($tmpExe) } catch {}
                    throw "SHA256 mismatch! Actual=$actSha"
                }
            }
            Write-Output "      [OK] Binary v4.1.27 siap dipasang atomik."
        } else {
            Write-Output "[2/3] HostSheetBridge sudah v4.1.27 -> langsung pulihkan Sesi Interaktif."
        }
    } else {
        Write-Output "[2/3] Mode Pulihkan Sesi Interaktif cepat (tanpa unduh binary)."
    }

    # 3. Detect active logged-on console desktop user via explorer.exe & register Interactive Scheduled Task
    $activeUser = ""
    try {
        $expProc = Get-CimInstance Win32_Process -Filter "Name='explorer.exe'" -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($expProc) {
            $own = Invoke-CimMethod -InputObject $expProc -MethodName GetOwner -ErrorAction SilentlyContinue
            if ($own -and $own.User) {
                $activeUser = if ($own.Domain) { "$($own.Domain)\$($own.User)" } else { "$($own.User)" }
            }
        }
    } catch {}
    if (-not $activeUser) {
        try { $activeUser = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name } catch {}
    }
    if (-not $activeUser -or $activeUser -match 'SYSTEM|LOCAL SERVICE|NETWORK SERVICE') {
        # Fallback: infer from $hostDir path C:\Users\<user>\...
        if ($hostDir -match '^C:\\Users\\([^\\]+)\\') {
            $activeUser = "$env:COMPUTERNAME\$($Matches[1])"
        }
    }

    Write-Output "[3/3] Mendaftarkan & menjalankan PB_HostSheetBridge_Guard di Sesi Interaktif user '$activeUser'..."
    $principal = New-ScheduledTaskPrincipal -UserId $activeUser -LogonType Interactive -RunLevel Highest
    $settings  = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable -ExecutionTimeLimit (New-TimeSpan -Seconds 0) -MultipleInstances IgnoreNew
    $tLogon    = New-ScheduledTaskTrigger -AtLogOn -User $activeUser
    $tRepeat   = New-ScheduledTaskTrigger -Once -At (Get-Date).AddMinutes(1) -RepetitionInterval (New-TimeSpan -Minutes 5) -RepetitionDuration (New-TimeSpan -Days 3650)
    $hAction   = New-ScheduledTaskAction -Execute $hostExe -Argument "--noupdate" -WorkingDirectory $hostDir
    Register-ScheduledTask -TaskName "PB_HostSheetBridge_Guard" -Action $hAction -Trigger @($tLogon, $tRepeat) -Principal $principal -Settings $settings -Force | Out-Null

    $fullTemp = [System.IO.Path]::GetFullPath($env:TEMP)
    $batPath = Join-Path $fullTemp ("pb_relaunch_sess1_" + (Get-Date -Format "yyyyMMdd_HHmmss") + "_" + (Get-Random -Maximum 9999) + ".cmd")
    $batLines = New-Object 'System.Collections.Generic.List[string]'
    $batLines.Add("@echo off")
    $batLines.Add("ping -n 3 127.0.0.1 >nul")
    $batLines.Add("set RETRIES=0")
    $batLines.Add(":killloop")
    $batLines.Add("set /a RETRIES+=1")
    $batLines.Add("taskkill /F /IM HostSheetBridge.exe >nul 2>&1")
    $batLines.Add("ping -n 2 127.0.0.1 >nul")
    if ($tmpExe) {
        $batLines.Add("copy /Y `"$tmpExe`" `"$hostExe`" >nul 2>&1")
        $batLines.Add("if errorlevel 1 (")
        $batLines.Add("  if %RETRIES% LSS 8 goto killloop")
        $batLines.Add(")")
        $batLines.Add("del /F /Q `"$tmpExe`" >nul 2>&1")
    }
    $batLines.Add("schtasks /Run /TN `"PB_HostSheetBridge_Guard`" >nul 2>&1")
    $batLines.Add("if errorlevel 1 (")
    $batLines.Add("  cd /d `"$hostDir`"")
    $batLines.Add("  start `"`" `"$hostExe`" --noupdate")
    $batLines.Add(")")
    $batLines.Add("del /F /Q `"%~f0`" >nul 2>&1")

    [System.IO.File]::WriteAllText($batPath, ($batLines.ToArray() -join "`r`n"), [System.Text.Encoding]::Default)

    $launched = $false
    try {
        $r = Invoke-CimMethod -ClassName Win32_Process -MethodName Create -Arguments @{ CommandLine = "cmd.exe /c `"$batPath`"" } -ErrorAction Stop
        if ($r -and $r.ReturnValue -eq 0) { $launched = $true }
    } catch {}
    if (-not $launched) {
        Start-Process -FilePath "cmd.exe" -ArgumentList "/c `"$batPath`"" -WindowStyle Hidden
    }

    Write-Output "[DONE] Relaunch ke Sesi Interaktif dijadwalkan! Intip Layar akan aktif normal ~4 detik lagi (0 VM tersentuh)."
    exit 0
} catch {
    Write-Output "[ERROR] $($_.Exception.Message)"
    exit 1
}
