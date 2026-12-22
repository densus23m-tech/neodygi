<#
.SYNOPSIS
    COLLECT_HW_FINGERPRINT.ps1 v1.0 — Rekam Sidik Jari Hardware Permanen ("KTP Fisik PC") ke PB Command Center Hub
    - Hanya jalan ~0.3 detik di Host, 0% sentuh VM, 0% beban CPU/SSD saat GB!
    - Membaca 4 ID fisik yang 100% bertahan walau Windows diformat / instal ulang:
      1. BIOS/Motherboard UUID
      2. Motherboard Serial Number
      3. MAC Address LAN Fisik (non-VMware / non-Virtual)
      4. Serial Number SSD Utama (non-USB)
#>
param(
    [string]$PcName = "",
    [string]$HubHttpUrl = "",
    [string]$HubSecret = ""
)

$ErrorActionPreference = "Continue"
try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch {}

function Clean-HwId([string]$v, [bool]$isMac = $false) {
    if ([string]::IsNullOrWhiteSpace($v)) { return "" }
    $s = $v.Trim()
    if ($isMac) {
        $m = ($s -replace '[^0-9A-Fa-f]', '').ToUpperInvariant()
        if ($m.Length -ne 12 -or $m -match '^0{12}$|^F{12}$') { return "" }
        return $m
    }
    $s = ($s -replace '\s+', ' ').Trim().ToUpperInvariant()
    if ($s.Length -lt 4) { return "" }
    if ($s -match '^(NONE|N/A|NULL|UNKNOWN|DEFAULT(\s+STRING)?)$|TO\s+BE\s+FILLED|NOT\s+SPECIFIED|SYSTEM\s+SERIAL|BASE\s+BOARD|O\.?E\.?M\.?|^0+([-:]0+)*$|^F+([-:]F+)*$|^123456789|^00020003-0004-0005-0006-000700080009$') {
        return ""
    }
    return $s
}

function Get-Sha256Hex([string]$txt) {
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $bytes = [System.Text.Encoding]::UTF8.GetBytes($txt)
        $hash = $sha.ComputeHash($bytes)
        return ([BitConverter]::ToString($hash) -replace '-', '').ToLowerInvariant()
    } finally { $sha.Dispose() }
}

$docsDir = [Environment]::GetFolderPath("MyDocuments")
$cfgPath = Join-Path $docsDir "VMwareBot\Host\config.ini"
$cfgWs = ""; $cfgSec = ""; $cfgPc = ""
if (Test-Path -LiteralPath $cfgPath) {
    foreach ($ln in [System.IO.File]::ReadAllLines($cfgPath, [System.Text.Encoding]::UTF8)) {
        $t = $ln.Trim()
        if ($t -match '^(PcName|PCName|HostName|HostLabel)\s*=\s*(.+)$' -and -not $cfgPc) { $cfgPc = $Matches[2].Trim() }
        elseif ($t -match '^HubWsUrl\s*=\s*(.+)$') { $cfgWs = $Matches[1].Trim() }
        elseif ($t -match '^(HubSecret|SecretToken)\s*=\s*(.+)$') {
            if (-not $cfgSec -or $Matches[1] -eq "HubSecret") { $cfgSec = $Matches[2].Trim() }
        }
    }
}
if (-not $PcName) { $PcName = if ($cfgPc) { $cfgPc } else { $env:COMPUTERNAME } }
if (-not $HubSecret) { $HubSecret = if ($cfgSec) { $cfgSec } else { "50f189b187faec6ad5981c2f7f3bcd86" } }
if (-not $HubHttpUrl -and $cfgWs) {
    $u = $cfgWs -replace '^wss://', 'https://' -replace '^ws://', 'http://'
    $HubHttpUrl = ($u -replace '/ws/agent.*$', '').TrimEnd('/')
}
if (-not $HubHttpUrl) { $HubHttpUrl = "https://pb.kasirdygi.xyz" }

# 1. BIOS UUID
$biosUuid = ""
try {
    $csp = Get-CimInstance Win32_ComputerSystemProduct -EA SilentlyContinue | Select-Object -First 1
    if ($csp) { $biosUuid = Clean-HwId ([string]$csp.UUID) $false }
} catch {}

# 2. Motherboard Serial
$moboSerial = ""
try {
    $bb = Get-CimInstance Win32_BaseBoard -EA SilentlyContinue | Select-Object -First 1
    if ($bb) { $moboSerial = Clean-HwId ([string]$bb.SerialNumber) $false }
} catch {}

# 3. Physical LAN MAC (utamakan NIC PCI onboard, abaikan VMware/Virtual/Bluetooth/USB)
$lanMac = ""
try {
    $nics = @(Get-CimInstance Win32_NetworkAdapter -Filter "PhysicalAdapter=True" -EA SilentlyContinue |
        Where-Object {
            $_.MACAddress -and
            ([string]$_.Name) -notmatch '(?i)VMware|Virtual|Hyper-V|TAP|VPN|Bluetooth|Loopback|WAN Miniport|Pseudo|WireGuard|Tailscale|ZeroTier' -and
            ([string]$_.PNPDeviceID) -notmatch '(?i)^(ROOT|SWD|BTH)\\'
        } | Sort-Object @{ Expression = { if ([string]$_.PNPDeviceID -match '^PCI\\') { 0 } else { 1 } } }, DeviceID)
    foreach ($n in $nics) {
        $cand = Clean-HwId ([string]$n.MACAddress) $true
        if ($cand) { $lanMac = $cand; break }
    }
} catch {}

# 4. Primary Internal SSD/Disk Serial (abaikan flashdisk USB)
$ssdSerial = ""
try {
    $disks = @(Get-CimInstance Win32_DiskDrive -EA SilentlyContinue |
        Where-Object {
            ([string]$_.InterfaceType) -notmatch '(?i)USB' -and
            ([string]$_.PNPDeviceID) -notmatch '(?i)^USBSTOR' -and
            ([string]$_.MediaType) -notmatch '(?i)Removable'
        } | Sort-Object Index)
    foreach ($d in $disks) {
        $cand = Clean-HwId ([string]$d.SerialNumber) $false
        if ($cand) { $ssdSerial = $cand; break }
    }
} catch {}

$fpSeed = "$biosUuid|$moboSerial|$lanMac|$ssdSerial"
$fpHash = if ($fpSeed.Replace("|", "").Length -ge 6) { Get-Sha256Hex $fpSeed } else { "" }

$payload = @{
    action     = "register"
    pcName     = $PcName
    biosUuid   = $biosUuid
    moboSerial = $moboSerial
    lanMac     = $lanMac
    ssdSerial  = $ssdSerial
    fpHash     = $fpHash
} | ConvertTo-Json -Compress

try {
    $headers = @{ "x-hub-secret" = $HubSecret }
    $resp = Invoke-RestMethod -Uri "$HubHttpUrl/api/agent/identify" -Method Post -Headers $headers -ContentType "application/json; charset=utf-8" -Body $payload -TimeoutSec 20
    if ($resp -and $resp.ok) {
        $shortFp = if ($fpHash.Length -ge 12) { $fpHash.Substring(0, 12) } else { "-" }
        Write-Output "[OK] Sidik jari hardware '$PcName' terekam (MAC=$lanMac | UUID=$biosUuid | SSD=$ssdSerial | Hash=$shortFp)"
        exit 0
    } else {
        Write-Output "[WARN] Server menolak registrasi fingerprint: $($resp | ConvertTo-Json -Compress)"
        exit 1
    }
} catch {
    Write-Output "[ERROR] Gagal kirim fingerprint ke Hub: $($_.Exception.Message)"
    exit 1
}
