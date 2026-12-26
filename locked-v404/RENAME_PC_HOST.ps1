<#
.SYNOPSIS
    RENAME_PC_HOST.ps1 — Ganti Nama PC di HostSheetBridge config.ini + Restart Agen Host Saja (0% Sentuh VM)
    Dipanggil otomatis oleh PB Command Center (/api/hub/pc/rename) via RUN_REPO_SCRIPT.
#>
param(
    [string]$NewPcNameB64 = "",
    [string]$NewPcName = "",
    [string]$OnlyIfCpuRegex = "",
    [switch]$NoRestart
)

$ErrorActionPreference = "Stop"

try {
    $targetName = ""
    if (-not [string]::IsNullOrWhiteSpace($NewPcNameB64)) {
        $rawBytes = [Convert]::FromBase64String($NewPcNameB64.Trim())
        $targetName = [System.Text.Encoding]::UTF8.GetString($rawBytes)
    } elseif (-not [string]::IsNullOrWhiteSpace($NewPcName)) {
        $targetName = $NewPcName
    }

    $targetName = ($targetName -replace '[\r\n\t"`$;|<>\\/:*?]', ' ') -replace '\s+', ' '
    $targetName = $targetName.Trim()
    if ($targetName.Length -lt 2 -or $targetName.Length -gt 48) {
        throw "Nama PC baru tidak valid ('$targetName'). Minimal 2 karakter, maksimal 48 karakter."
    }

    Write-Output "=== RENAME PC HOST -> '$targetName' (0% SENTUH VM) ==="

    # Optional safety guard: rename ONLY if this physical PC's CPU matches OnlyIfCpuRegex (anti-collision!)
    if (-not [string]::IsNullOrWhiteSpace($OnlyIfCpuRegex)) {
        $cpuName = ""
        try {
            $cpuName = [string](Get-CimInstance Win32_Processor -ErrorAction SilentlyContinue | Select-Object -First 1 -ExpandProperty Name)
        } catch {}
        if ($cpuName -notmatch $OnlyIfCpuRegex) {
            Write-Output "[SKIP AMAN] CPU PC ini ('$cpuName') tidak cocok filter '$OnlyIfCpuRegex' -> batal rename!"
            exit 0
        }
        Write-Output "[GUARD OK] CPU cocok '$OnlyIfCpuRegex' ('$cpuName') -> lanjut rename ke '$targetName'..."
    }

    # 1. Locate active HostSheetBridge.exe & config.ini
    $hostExe = ""
    $proc = Get-Process -Name "HostSheetBridge" -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($proc) {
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
        throw "HostSheetBridge.exe tidak ditemukan di PC ini!"
    }

    $hostDir = Split-Path -Parent $hostExe
    $cfgPath = Join-Path $hostDir "config.ini"
    Write-Output "[1/3] Folder Host: $hostDir"

    # 2. Update PcName= in config.ini (UTF-8 without BOM, preserving all other keys)
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    $oldPcName = ""
    $lines = New-Object 'System.Collections.Generic.List[string]'
    if (Test-Path -LiteralPath $cfgPath) {
        $rawText = [System.IO.File]::ReadAllText($cfgPath, [System.Text.Encoding]::UTF8)
        $split = $rawText -split "\r?\n"
        $replaced = $false
        foreach ($ln in $split) {
            if ($ln -match '^\s*PcName\s*=\s*(.*)$') {
                if (-not $replaced) {
                    $oldPcName = $Matches[1].Trim()
                    $lines.Add("PcName=$targetName")
                    $replaced = $true
                }
            } else {
                $lines.Add($ln)
            }
        }
        if (-not $replaced) {
            $lines.Insert(0, "PcName=$targetName")
        }
    } else {
        $lines.Add("PcName=$targetName")
    }

    # Trim trailing blank lines cleanly
    while ($lines.Count -gt 0 -and [string]::IsNullOrWhiteSpace($lines[$lines.Count - 1])) {
        $lines.RemoveAt($lines.Count - 1)
    }
    $newContent = ($lines.ToArray() -join "`r`n") + "`r`n"
    [System.IO.File]::WriteAllText($cfgPath, $newContent, $utf8NoBom)

    # Verify written config.ini
    $verifyText = [System.IO.File]::ReadAllText($cfgPath, [System.Text.Encoding]::UTF8)
    if ($verifyText -notmatch ("(?m)^\s*PcName\s*=\s*" + [regex]::Escape($targetName) + "\s*$")) {
        throw "Verifikasi penulisan PcName=$targetName ke config.ini gagal!"
    }
    Write-Output "[2/3] [OK] config.ini diperbarui: '$oldPcName' -> '$targetName'"

    if ($NoRestart) {
        Write-Output "[3/3] Skip restart HostSheetBridge (-NoRestart aktif)."
        exit 0
    }

    # 3. Ensure PB_HostSheetBridge_Guard runs in Interactive User Session (NEVER Session 0!) so Intip Layar always works!
    Write-Output "[3/3] Menjadwalkan restart HostSheetBridge.exe di Sesi Interaktif (0% VM tersentuh)..."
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

    $taskReady = $false
    try {
        if ($activeUser -and $activeUser -notmatch 'SYSTEM|LOCAL SERVICE|NETWORK SERVICE') {
            $principal = New-ScheduledTaskPrincipal -UserId $activeUser -LogonType Interactive -RunLevel Highest
            $settings  = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable -ExecutionTimeLimit (New-TimeSpan -Seconds 0) -MultipleInstances IgnoreNew
            $tLogon    = New-ScheduledTaskTrigger -AtLogOn -User $activeUser
            $tRepeat   = New-ScheduledTaskTrigger -Once -At (Get-Date).AddMinutes(1) -RepetitionInterval (New-TimeSpan -Minutes 5) -RepetitionDuration (New-TimeSpan -Days 3650)
            $hAction   = New-ScheduledTaskAction -Execute $hostExe -Argument "--noupdate" -WorkingDirectory $hostDir
            Register-ScheduledTask -TaskName "PB_HostSheetBridge_Guard" -Action $hAction -Trigger @($tLogon, $tRepeat) -Principal $principal -Settings $settings -Force | Out-Null
            $taskReady = $true
        }
    } catch {}

    $fullTemp = [System.IO.Path]::GetFullPath($env:TEMP)
    $batPath = Join-Path $fullTemp ("pb_rename_host_" + (Get-Date -Format "yyyyMMdd_HHmmss") + "_" + (Get-Random -Maximum 9999) + ".cmd")
    $batBody = @(
        "@echo off",
        "ping -n 3 127.0.0.1 >nul",
        "taskkill /F /IM HostSheetBridge.exe >nul 2>&1",
        "ping -n 2 127.0.0.1 >nul",
        "schtasks /Run /TN `"PB_HostSheetBridge_Guard`" >nul 2>&1",
        "if errorlevel 1 (",
        "  cd /d `"$hostDir`"",
        "  start `"`" `"$hostExe`" --noupdate",
        ")",
        "del /F /Q `"%~f0`" >nul 2>&1"
    ) -join "`r`n"
    [System.IO.File]::WriteAllText($batPath, $batBody, [System.Text.Encoding]::Default)

    $launched = $false
    try {
        $r = Invoke-CimMethod -ClassName Win32_Process -MethodName Create -Arguments @{ CommandLine = "cmd.exe /c `"$batPath`"" } -ErrorAction Stop
        if ($r -and $r.ReturnValue -eq 0) { $launched = $true }
    } catch {}
    if (-not $launched) {
        Start-Process -FilePath "cmd.exe" -ArgumentList "/c `"$batPath`"" -WindowStyle Hidden
    }

    Write-Output "[DONE] Rename PC ke '$targetName' berhasil! HostSheetBridge akan tersambung ulang (Sesi Interaktif=$($taskReady)) ~3-5 detik lagi."
    exit 0
} catch {
    Write-Output "[ERROR] $($_.Exception.Message)"
    exit 1
}
