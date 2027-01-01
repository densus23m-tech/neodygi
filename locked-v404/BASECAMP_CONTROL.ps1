param(
  [ValidateSet("RefreshIp", "StartActive", "StopStandby", "AutoLogin", "TuneConfig")]
  [string]$Action = "RefreshIp",
  [string]$AccountIdB64 = "",
  [string]$AccountPwB64 = "",
  [int]$RefreshPeriodMin = 10,
  [string]$InstallDir = ""
)

$ErrorActionPreference = "Continue"

function Decode-B64([string]$b64) {
  if (-not $b64) { return "" }
  try { return [System.Text.Encoding]::UTF8.GetString([System.Convert]::FromBase64String($b64)).Trim() } catch { return "" }
}

function Find-PcCafeDir([string]$preferred) {
  if ($preferred -and (Test-Path -LiteralPath (Join-Path $preferred "PCCafeHost.exe"))) { return $preferred }
  try {
    $svc = Get-CimInstance Win32_Service -Filter "Name='PCCafeHostService'" -ErrorAction SilentlyContinue
    if ($svc -and $svc.PathName) {
      $p = $svc.PathName.Trim()
      if ($p.StartsWith('"')) { $p = ($p -split '"')[1] } else { $p = ($p -split '\s+')[0] }
      if ($p -and (Test-Path -LiteralPath $p)) { return (Split-Path -Parent $p) }
    }
  } catch {}
  try {
    $proc = Get-CimInstance Win32_Process -Filter "Name='PCCafeHost.exe' OR Name='PCCafeHostUI.exe'" -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($proc -and $proc.ExecutablePath -and (Test-Path -LiteralPath $proc.ExecutablePath)) {
      return (Split-Path -Parent $proc.ExecutablePath)
    }
  } catch {}
  foreach ($cand in @(
    "C:\PCCafeBasecamp",
    "C:\Users\Administrator\Downloads\PB",
    "C:\Users\Administrator\Downloads\pbw",
    "C:\Users\Administrator\Downloads",
    "C:\Users\Administrator\Desktop"
  )) {
    if (Test-Path -LiteralPath (Join-Path $cand "PCCafeHost.exe")) { return $cand }
  }
  return ""
}

function Set-IniKey([string]$path, [string]$section, [string]$key, [string]$value) {
  $lines = if (Test-Path -LiteralPath $path) { @(Get-Content -LiteralPath $path -ErrorAction SilentlyContinue) } else { @() }
  $out = New-Object System.Collections.Generic.List[string]
  $inSec = $false
  $secFound = $false
  $keySet = $false
  $escKey = [regex]::Escape($key)
  foreach ($ln in $lines) {
    if ($ln -match '^\s*\[([^\]]+)\]\s*$') {
      if ($inSec -and -not $keySet) {
        $out.Add("$key=$value")
        $keySet = $true
      }
      $cur = $Matches[1].Trim()
      $inSec = ($cur -ieq $section)
      if ($inSec) { $secFound = $true }
      $out.Add($ln)
      continue
    }
    if ($inSec -and $ln -match "^\s*$escKey\s*=") {
      $out.Add("$key=$value")
      $keySet = $true
      continue
    }
    $out.Add($ln)
  }
  if ($inSec -and -not $keySet) {
    $out.Add("$key=$value")
    $keySet = $true
  }
  if (-not $secFound) {
    $out.Add("")
    $out.Add("[$section]")
    $out.Add("$key=$value")
  }
  Set-Content -LiteralPath $path -Value $out -Encoding Default
}

function Ensure-PcCafeService([string]$dir) {
  $exe = Join-Path $dir "PCCafeHost.exe"
  $svc = Get-Service -Name "PCCafeHostService" -ErrorAction SilentlyContinue
  if (-not $svc) {
    & sc.exe create PCCafeHostService binPath= "`"$exe`"" start= auto | Out-Null
    Start-Sleep -Milliseconds 700
  } else {
    & sc.exe config PCCafeHostService start= auto | Out-Null
  }
}

function Launch-PcCafeUiIfNeeded([string]$dir) {
  $uiProc = Get-Process -Name "PCCafeHostUI" -ErrorAction SilentlyContinue | Select-Object -First 1
  if ($uiProc) { return $uiProc }
  $uiExe = Join-Path $dir "PCCafeHostUI.exe"
  if (-not (Test-Path -LiteralPath $uiExe)) { return $null }
  $rnd = [string](Get-Random -Minimum 1000000000 -Maximum 9999999999) + [string](Get-Random -Minimum 100000000 -Maximum 999999999)
  try {
    Start-Process -FilePath $uiExe -ArgumentList $rnd -WorkingDirectory $dir -WindowStyle Minimized -ErrorAction Stop | Out-Null
    Start-Sleep -Seconds 3
    return (Get-Process -Name "PCCafeHostUI" -ErrorAction SilentlyContinue | Select-Object -First 1)
  } catch {
    return $null
  }
}

function Try-UiaAutoLogin([string]$accId, [string]$accPw) {
  if (-not $accId -or -not $accPw) { return @{ attempted = $false; note = "Kredensial tidak dikirim" } }
  try {
    Add-Type -AssemblyName UIAutomationClient -ErrorAction Stop
    Add-Type -AssemblyName UIAutomationTypes -ErrorAction Stop
    Add-Type -AssemblyName System.Windows.Forms -ErrorAction SilentlyContinue
    $uiProc = Get-Process -Name "PCCafeHostUI" -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $uiProc) { return @{ attempted = $false; note = "PCCafeHostUI tidak berjalan" } }

    $cond = New-Object System.Windows.Automation.PropertyCondition(
      [System.Windows.Automation.AutomationElement]::ProcessIdProperty,
      [int]$uiProc.Id
    )
    $wins = [System.Windows.Automation.AutomationElement]::RootElement.FindAll(
      [System.Windows.Automation.TreeScope]::Children, $cond
    )
    foreach ($w in $wins) {
      $desc = $w.FindAll([System.Windows.Automation.TreeScope]::Descendants, [System.Windows.Automation.Condition]::TrueCondition)
      $logoutBtn = $null
      $idBox = $null
      $pwBox = $null
      $loginBtn = $null
      $autoChk = $null
      foreach ($d in $desc) {
        $aid = [string]$d.Current.AutomationId
        $ct = [string]$d.Current.ControlType.ProgrammaticName
        $nm = [string]$d.Current.Name
        if ($aid -eq "LogoutButton") { $logoutBtn = $d }
        elseif ($ct -eq "ControlType.Edit" -and ($aid -match '(?i)id|user' -or -not $idBox) -and ($aid -notmatch '(?i)pass|pw')) {
          if (-not $idBox) { $idBox = $d }
        } elseif ($ct -eq "ControlType.Edit" -and ($aid -match '(?i)pass|pw' -or $d.Current.IsPassword)) {
          $pwBox = $d
        } elseif ($ct -eq "ControlType.CheckBox" -and ($aid -match '(?i)auto|save' -or $nm -match '(?i)auto')) {
          $autoChk = $d
        } elseif ($ct -eq "ControlType.Button" -and ($aid -match '(?i)login|ok|sign' -or $nm -match '(?i)login|masuk')) {
          $loginBtn = $d
        }
      }
      if ($logoutBtn) {
        return @{ attempted = $false; note = "Sudah dalam kondisi logged in" }
      }
      if ($idBox -and $pwBox -and $loginBtn) {
        try {
          $vp = $idBox.GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern)
          $vp.SetValue($accId)
        } catch {}
        try {
          $vp2 = $pwBox.GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern)
          $vp2.SetValue($accPw)
        } catch {
          try {
            $pwBox.SetFocus()
            Start-Sleep -Milliseconds 150
            [System.Windows.Forms.SendKeys]::SendWait("^a{BACKSPACE}")
            Start-Sleep -Milliseconds 100
            [System.Windows.Forms.SendKeys]::SendWait($accPw)
          } catch {}
        }
        if ($autoChk) {
          try {
            $tp = $autoChk.GetCurrentPattern([System.Windows.Automation.TogglePattern]::Pattern)
            if ($tp.Current.ToggleState -ne [System.Windows.Automation.ToggleState]::On) { $tp.Toggle() }
          } catch {}
        }
        Start-Sleep -Milliseconds 250
        try {
          $ip = $loginBtn.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern)
          $ip.Invoke()
        } catch {}
        Start-Sleep -Seconds 4
        return @{ attempted = $true; note = "UIAutomation login dikirim" }
      }
    }
    return @{ attempted = $false; note = "Form login UIA tidak ditemukan" }
  } catch {
    return @{ attempted = $false; note = "UIA err: $($_.Exception.Message)" }
  }
}

$accId = Decode-B64 $AccountIdB64
$accPw = Decode-B64 $AccountPwB64
$dir = Find-PcCafeDir $InstallDir

Write-Output "=== BASECAMP_CONTROL Action=$Action Host=$env:COMPUTERNAME Dir=$dir ==="

if (-not $dir) {
  $errObj = @{ ok = $false; action = $Action; host = $env:COMPUTERNAME; error = "PCCafeHost.exe tidak ditemukan di PC ini." }
  Write-Output "BASECAMP_CTRL_JSON:$($errObj | ConvertTo-Json -Compress)"
  exit 1
}

$userIni = Join-Path $dir "PCCafeHost_USER.ini"
$note = ""

if ($Action -eq "StopStandby") {
  try { Stop-Process -Name "PCCafeHostUI" -Force -ErrorAction SilentlyContinue } catch {}
  try {
    $svc = Get-Service -Name "PCCafeHostService" -ErrorAction SilentlyContinue
    if ($svc -and $svc.Status -ne "Stopped") {
      Stop-Service -Name "PCCafeHostService" -Force -ErrorAction SilentlyContinue
      Start-Sleep -Seconds 2
    }
    & sc.exe config PCCafeHostService start= demand | Out-Null
    $note = "PCCafeHostService dihentikan (mode STANDBY)"
  } catch { $note = "StopStandby err: $($_.Exception.Message)" }
}
elseif ($Action -eq "TuneConfig") {
  $clamped = [math]::Max(5, [math]::Min(60, $RefreshPeriodMin))
  Set-IniKey $userIni "Application" "Auto Run" "1"
  Set-IniKey $userIni "System" "IP Refresh Period(Min)" "$clamped"
  Ensure-PcCafeService $dir
  $note = "Config dituning: Auto Run=1, IP Refresh Period(Min)=$clamped"
}
elseif ($Action -in @("RefreshIp", "StartActive", "AutoLogin")) {
  $clamped = [math]::Max(5, [math]::Min(60, $RefreshPeriodMin))
  Set-IniKey $userIni "Application" "Auto Run" "1"
  Set-IniKey $userIni "System" "IP Refresh Period(Min)" "$clamped"
  Ensure-PcCafeService $dir

  # Clean bounce PCCafeHostService so it immediately re-registers current Public IP to zptpccafe.pointblank.id:45010
  if ($Action -eq "RefreshIp") {
    try { Stop-Process -Name "PCCafeHostUI" -Force -ErrorAction SilentlyContinue } catch {}
    try { Stop-Service -Name "PCCafeHostService" -Force -ErrorAction SilentlyContinue } catch {}
    Start-Sleep -Seconds 2
  }
  try { Start-Service -Name "PCCafeHostService" -ErrorAction Stop } catch {
    Start-Sleep -Seconds 1
    try { Start-Service -Name "PCCafeHostService" -ErrorAction SilentlyContinue } catch {}
  }
  Start-Sleep -Seconds 3

  # Ensure UI is open so WPF status & Auto-Run handshake complete cleanly
  $null = Launch-PcCafeUiIfNeeded $dir
  Start-Sleep -Seconds 3

  # If AutoLogin requested (or UI dropped to login screen) and creds supplied, perform UIA login
  if ($accId -and $accPw) {
    $loginRes = Try-UiaAutoLogin $accId $accPw
    $note = "$Action selesai ($($loginRes.note))"
  } else {
    $note = "$Action selesai (Auto Run=1, IP Refresh=$clamped mnt)"
  }
}

Write-Output "ACTION_NOTE: $note"

# Emit fresh status right after action so Hub updates SQLite immediately!
$statusScript = Join-Path $PSScriptRoot "BASECAMP_STATUS_RO.ps1"
if (Test-Path -LiteralPath $statusScript) {
  & $statusScript
} else {
  # Inline minimal status probe if downloaded standalone via RUN_REPO_SCRIPT
  try {
    $svc = Get-Service -Name "PCCafeHostService" -ErrorAction SilentlyContinue
    $pUi = Get-Process -Name "PCCafeHostUI" -ErrorAction SilentlyContinue | Select-Object -First 1
    $res = [ordered]@{
      ok = $true
      action = $Action
      note = $note
      host = $env:COMPUTERNAME
      checkedAt = (Get-Date).ToString("yyyy-MM-dd HH:mm:ss")
      installDir = $dir
      installed = $true
      serviceStatus = if ($svc) { [string]$svc.Status } else { "NOT_INSTALLED" }
      uiRunning = [bool]$pUi
      uiState = if ($pUi) { "WINDOW_OPEN" } else { "UI_CLOSED" }
      loginId = ""
      cafeId = ""
      cafeName = ""
      activatedIp = ""
      expireTime = ""
      statusLabel = ""
      autoRun = $null
      ipRefreshMin = $null
      logLoginCode = $null
      logUsingIp = ""
      lanIp = ""
      gatewayIp = ""
      gatewayMac = ""
      publicIp = ""
      ipMatch = $false
    }
    if (Test-Path -LiteralPath $userIni) {
      foreach ($ln in (Get-Content -LiteralPath $userIni -ErrorAction SilentlyContinue)) {
        if ($ln -match '^\s*Auto\s*Run\s*=\s*(\d+)') { $res.autoRun = [int]$Matches[1] }
        elseif ($ln -match '^\s*Previous\s*LoginID\s*=\s*(.+)$') { $res.loginId = $Matches[1].Trim() }
        elseif ($ln -match '^\s*IP\s*Refresh\s*Period\(Min\)\s*=\s*(\d+)') { $res.ipRefreshMin = [int]$Matches[1] }
      }
    }
    $logDir = Join-Path $dir "Log"
    if (Test-Path -LiteralPath $logDir) {
      $latestLog = Get-ChildItem -LiteralPath $logDir -Filter "Log_*.txt" -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
      if ($latestLog) {
        try {
          $fs = [System.IO.File]::Open($latestLog.FullName, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
          $ms = New-Object System.IO.MemoryStream
          $fs.CopyTo($ms); $fs.Close()
          $rawBytes = $ms.ToArray(); $ms.Close()
          $txt = if ($rawBytes.Length -ge 2 -and $rawBytes[1] -eq 0) { [System.Text.Encoding]::Unicode.GetString($rawBytes) } else { [System.Text.Encoding]::UTF8.GetString($rawBytes) }
          $logLines = ($txt -replace "`0", "") -split "`r?`n" | Where-Object { $_.Trim().Length -gt 0 }
          for ($i = $logLines.Count - 1; $i -ge 0; $i--) {
            if ($logLines[$i] -match 'ID Login Response\s*\((-?\d+)\).*?Cafe\s*:\s*(\d+).*?Using IP\s*:\s*([0-9.]+)') {
              $res.logLoginCode = [int]$Matches[1]; $res.cafeId = $Matches[2]; $res.logUsingIp = $Matches[3]; break
            }
          }
        } catch {}
      }
    }
    if ($pUi) {
      try {
        Add-Type -AssemblyName UIAutomationClient -ErrorAction SilentlyContinue
        Add-Type -AssemblyName UIAutomationTypes -ErrorAction SilentlyContinue
        $cond = New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::ProcessIdProperty, [int]$pUi.Id)
        $wins = [System.Windows.Automation.AutomationElement]::RootElement.FindAll([System.Windows.Automation.TreeScope]::Children, $cond)
        foreach ($w in $wins) {
          $desc = $w.FindAll([System.Windows.Automation.TreeScope]::Descendants, [System.Windows.Automation.Condition]::TrueCondition)
          $hasLogout = $false
          foreach ($d in $desc) {
            $aid = [string]$d.Current.AutomationId; $nm = [string]$d.Current.Name
            if ($aid -eq "textBlock_IPList_ID_Value" -and $nm) { $res.loginId = $nm.Trim() }
            elseif ($aid -eq "CIDDataType" -and $nm) { $res.cafeId = $nm.Trim() }
            elseif ($aid -eq "NameTitleDataType" -and $nm) { $res.cafeName = $nm.Trim() }
            elseif ($aid -eq "IPDataType" -and $nm) { $res.activatedIp = $nm.Trim() }
            elseif ($aid -eq "ExpireDataType" -and $nm) { $res.expireTime = $nm.Trim() }
            elseif ($aid -eq "LogoutButton") { $hasLogout = $true }
            elseif (-not $aid -and $nm -match '(?i)Activated IP|Expired|Waiting|Deactivated|Not Activated|Fail') { $res.statusLabel = $nm.Trim() }
          }
          if ($hasLogout -and $res.activatedIp) { $res.uiState = "LOGGED_IN" }
        }
      } catch {}
    }
    if (-not $res.activatedIp -and $res.logUsingIp) { $res.activatedIp = $res.logUsingIp }
    try {
      $cfg = Get-NetIPConfiguration -ErrorAction SilentlyContinue | Where-Object { $_.IPv4DefaultGateway -ne $null } | Select-Object -First 1
      if ($cfg) {
        $res.lanIp = [string](($cfg.IPv4Address | Select-Object -First 1).IPAddress)
        $res.gatewayIp = [string](($cfg.IPv4DefaultGateway | Select-Object -First 1).NextHop)
        $nb = Get-NetNeighbor -IPAddress $res.gatewayIp -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($nb) { $res.gatewayMac = [string]$nb.LinkLayerAddress }
      }
    } catch {}
    try { $res.publicIp = (Invoke-RestMethod -Uri "https://api.ipify.org?format=text" -TimeoutSec 5).Trim() } catch {}
    $res.ipMatch = [bool]($res.activatedIp -and $res.publicIp -and ($res.activatedIp -eq $res.publicIp))
    Write-Output "BASECAMP_JSON:$($res | ConvertTo-Json -Compress -Depth 4)"
  } catch {}
}
