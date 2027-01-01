param(
  [switch]$Quiet
)

$ErrorActionPreference = "Continue"

function Get-ServiceInstallDir {
  try {
    $svc = Get-CimInstance Win32_Service -Filter "Name='PCCafeHostService'" -ErrorAction SilentlyContinue
    if ($svc -and $svc.PathName) {
      $p = $svc.PathName.Trim()
      if ($p.StartsWith('"')) {
        $p = ($p -split '"')[1]
      } else {
        $p = ($p -split '\s+')[0]
      }
      if ($p -and (Test-Path -LiteralPath $p)) {
        return (Split-Path -Parent $p)
      }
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
    if (Test-Path -LiteralPath (Join-Path $cand "PCCafeHost.exe")) {
      return $cand
    }
  }
  return ""
}

$res = [ordered]@{
  ok = $true
  host = $env:COMPUTERNAME
  checkedAt = (Get-Date).ToString("yyyy-MM-dd HH:mm:ss")
  installDir = ""
  installed = $false
  serviceStatus = "NOT_INSTALLED"
  serviceStartType = ""
  hostPid = 0
  uiPid = 0
  uiRunning = $false
  uiState = "UNKNOWN"
  loginId = ""
  cafeId = ""
  cafeName = ""
  activatedIp = ""
  expireTime = ""
  statusLabel = ""
  autoRun = $null
  ipRefreshMin = $null
  hasTempKey = $false
  logLoginCode = $null
  logUsingIp = ""
  logLastLine = ""
  lanIp = ""
  gatewayIp = ""
  gatewayMac = ""
  publicIp = ""
  ipMatch = $false
  error = ""
}

try {
  $dir = Get-ServiceInstallDir
  $res.installDir = $dir
  $res.installed = [bool]($dir -and (Test-Path -LiteralPath (Join-Path $dir "PCCafeHost.exe")))

  $svc = Get-Service -Name "PCCafeHostService" -ErrorAction SilentlyContinue
  if ($svc) {
    $res.serviceStatus = [string]$svc.Status
    try {
      $cimSvc = Get-CimInstance Win32_Service -Filter "Name='PCCafeHostService'" -ErrorAction SilentlyContinue
      if ($cimSvc) { $res.serviceStartType = [string]$cimSvc.StartMode }
    } catch {}
  }

  $pHost = Get-Process -Name "PCCafeHost" -ErrorAction SilentlyContinue | Select-Object -First 1
  if ($pHost) { $res.hostPid = [int]$pHost.Id }

  $pUi = Get-Process -Name "PCCafeHostUI" -ErrorAction SilentlyContinue | Select-Object -First 1
  if ($pUi) {
    $res.uiPid = [int]$pUi.Id
    $res.uiRunning = $true
  }

  # Read PCCafeHost_USER.ini (never expose LoginTempKey value)
  if ($dir) {
    $userIni = Join-Path $dir "PCCafeHost_USER.ini"
    if (Test-Path -LiteralPath $userIni) {
      foreach ($ln in (Get-Content -LiteralPath $userIni -ErrorAction SilentlyContinue)) {
        if ($ln -match '^\s*Auto\s*Run\s*=\s*(\d+)') { $res.autoRun = [int]$Matches[1] }
        elseif ($ln -match '^\s*Previous\s*LoginID\s*=\s*(.+)$') { $res.loginId = $Matches[1].Trim() }
        elseif ($ln -match '^\s*LoginTempKey\s*=\s*(.+)$') { $res.hasTempKey = ($Matches[1].Trim().Length -gt 8) }
        elseif ($ln -match '^\s*IP\s*Refresh\s*Period\(Min\)\s*=\s*(\d+)') { $res.ipRefreshMin = [int]$Matches[1] }
      }
    }

    # Read latest Log\Log_*.txt (UTF-16LE or UTF-8)
    $logDir = Join-Path $dir "Log"
    if (Test-Path -LiteralPath $logDir) {
      $latestLog = Get-ChildItem -LiteralPath $logDir -Filter "Log_*.txt" -File -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTime -Descending | Select-Object -First 1
      if ($latestLog) {
        try {
          $fs = [System.IO.File]::Open($latestLog.FullName, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
          $ms = New-Object System.IO.MemoryStream
          $fs.CopyTo($ms); $fs.Close()
          $rawBytes = $ms.ToArray(); $ms.Close()
          $txt = if ($rawBytes.Length -ge 2 -and $rawBytes[1] -eq 0) {
            [System.Text.Encoding]::Unicode.GetString($rawBytes)
          } else {
            [System.Text.Encoding]::UTF8.GetString($rawBytes)
          }
          $txt = $txt -replace "`0", ""
          $logLines = $txt -split "`r?`n" | Where-Object { $_.Trim().Length -gt 0 }
          if ($logLines.Count -gt 0) {
            $res.logLastLine = $logLines[-1].Trim()
          }
          for ($i = $logLines.Count - 1; $i -ge 0; $i--) {
            $line = $logLines[$i]
            if ($line -match 'ID Login Response\s*\((-?\d+)\).*?Cafe\s*:\s*(\d+).*?Using IP\s*:\s*([0-9.]+)') {
              $res.logLoginCode = [int]$Matches[1]
              if (-not $res.cafeId) { $res.cafeId = $Matches[2] }
              $res.logUsingIp = $Matches[3]
              break
            }
            if ($line -match 'IP Refresh.*?Response\s*\((-?\d+)\).*?Using IP\s*:\s*([0-9.]+)') {
              $res.logLoginCode = [int]$Matches[1]
              $res.logUsingIp = $Matches[2]
              break
            }
            if ($line -match 'Response\s*\((-?\d+)\)' -and $null -eq $res.logLoginCode) {
              $res.logLoginCode = [int]$Matches[1]
            }
          }
        } catch {}
      }
    }
  }

  # Read WPF UIAutomation from PCCafeHostUI.exe if running
  if ($res.uiRunning -and $res.uiPid -gt 0) {
    try {
      Add-Type -AssemblyName UIAutomationClient -ErrorAction SilentlyContinue
      Add-Type -AssemblyName UIAutomationTypes -ErrorAction SilentlyContinue
      $cond = New-Object System.Windows.Automation.PropertyCondition(
        [System.Windows.Automation.AutomationElement]::ProcessIdProperty,
        [int]$res.uiPid
      )
      $wins = [System.Windows.Automation.AutomationElement]::RootElement.FindAll(
        [System.Windows.Automation.TreeScope]::Children, $cond
      )
      foreach ($w in $wins) {
        $desc = $w.FindAll([System.Windows.Automation.TreeScope]::Descendants, [System.Windows.Automation.Condition]::TrueCondition)
        $hasLogout = $false
        $hasLoginBtn = $false
        foreach ($d in $desc) {
          $aid = [string]$d.Current.AutomationId
          $nm = [string]$d.Current.Name
          if ($aid -eq "textBlock_IPList_ID_Value" -and $nm) { $res.loginId = $nm.Trim() }
          elseif ($aid -eq "CIDDataType" -and $nm) { $res.cafeId = $nm.Trim() }
          elseif ($aid -eq "NameTitleDataType" -and $nm) { $res.cafeName = $nm.Trim() }
          elseif ($aid -eq "IPDataType" -and $nm) { $res.activatedIp = $nm.Trim() }
          elseif ($aid -eq "ExpireDataType" -and $nm) { $res.expireTime = $nm.Trim() }
          elseif ($aid -eq "LogoutButton") { $hasLogout = $true }
          elseif ($aid -match '(?i)login' -and $d.Current.ControlType.ProgrammaticName -eq 'ControlType.Button') { $hasLoginBtn = $true }
          elseif (-not $aid -and $nm -match '(?i)Activated IP|Expired|Waiting|Deactivated|Not Activated|Fail') {
            $res.statusLabel = $nm.Trim()
          }
        }
        if ($hasLogout -and $res.activatedIp) {
          $res.uiState = "LOGGED_IN"
        } elseif ($hasLoginBtn) {
          $res.uiState = "LOGIN_SCREEN"
        } elseif ($desc.Count -gt 0) {
          $res.uiState = "WINDOW_OPEN"
        }
      }
    } catch {}
  } else {
    $res.uiState = "UI_CLOSED"
  }

  # Fallback activatedIp from log if UI is closed
  if (-not $res.activatedIp -and $res.logUsingIp) {
    $res.activatedIp = $res.logUsingIp
  }

  # Network info (LAN + Gateway MAC + Public IP)
  try {
    $cfg = Get-NetIPConfiguration -ErrorAction SilentlyContinue | Where-Object { $_.IPv4DefaultGateway -ne $null } | Select-Object -First 1
    if ($cfg) {
      $res.lanIp = [string](($cfg.IPv4Address | Select-Object -First 1).IPAddress)
      $res.gatewayIp = [string](($cfg.IPv4DefaultGateway | Select-Object -First 1).NextHop)
      if ($res.gatewayIp) {
        $nb = Get-NetNeighbor -IPAddress $res.gatewayIp -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($nb) { $res.gatewayMac = [string]$nb.LinkLayerAddress }
      }
    }
  } catch {}

  foreach ($pubUrl in @("https://api.ipify.org?format=text", "https://ifconfig.me/ip", "https://icanhazip.com")) {
    try {
      $p = (Invoke-RestMethod -Uri $pubUrl -TimeoutSec 5 -ErrorAction Stop).ToString().Trim()
      if ($p -match '^\d{1,3}(\.\d{1,3}){3}$') {
        $res.publicIp = $p
        break
      }
    } catch {}
  }

  $res.ipMatch = [bool]($res.activatedIp -and $res.publicIp -and ($res.activatedIp -eq $res.publicIp))
} catch {
  $res.ok = $false
  $res.error = $_.Exception.Message
}

$json = $res | ConvertTo-Json -Compress -Depth 4
if (-not $Quiet) {
  Write-Output "BASECAMP_STATUS_OK: host=$($res.host) svc=$($res.serviceStatus) id=$($res.loginId) cafe=$($res.cafeName) activatedIp=$($res.activatedIp) pubIp=$($res.publicIp) expire=$($res.expireTime) refreshMin=$($res.ipRefreshMin) gwMac=$($res.gatewayMac)"
}
Write-Output "BASECAMP_JSON:$json"
