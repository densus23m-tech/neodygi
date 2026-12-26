<#
.SYNOPSIS
    SCAN_REAL_VMWARE_VER.ps1 v1.0 — Baca versi VMware Workstation ASLI langsung dari vmware.exe / vmware-vmx.exe fisik di disk
    (<0.2 detik, 0% beban VM, anti tertipu Registry WOW6432Node bekas VMware 10!).
#>
param(
    [string]$HubHttpUrl = "",
    [string]$HubSecret = "",
    [string]$PcName = ""
)

$ErrorActionPreference = "Continue"
try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch {}

$docsDir = [Environment]::GetFolderPath("MyDocuments")
$hostDir = Join-Path $docsDir "VMwareBot\Host"
$cfgPath = Join-Path $hostDir "config.ini"

$cfgPc = ""; $cfgHubWs = ""; $cfgSecret = ""; $cfgVmrun = ""
if (Test-Path -LiteralPath $cfgPath) {
    foreach ($ln in [System.IO.File]::ReadAllLines($cfgPath, [System.Text.Encoding]::UTF8)) {
        $t = $ln.Trim()
        if ($t -match '^PcName\s*=\s*(.+)$') { $cfgPc = $Matches[1].Trim() }
        elseif ($t -match '^HubWsUrl\s*=\s*(.+)$') { $cfgHubWs = $Matches[1].Trim() }
        elseif ($t -match '^(HubSecret|SecretToken)\s*=\s*(.+)$') {
            if (-not $cfgSecret -or $Matches[1] -eq "HubSecret") { $cfgSecret = $Matches[2].Trim() }
        }
        elseif ($t -match '^VmrunPath\s*=\s*(.+)$') { $cfgVmrun = $Matches[1].Trim() }
    }
}
if (-not $PcName) { $PcName = if ($cfgPc) { $cfgPc } else { $env:COMPUTERNAME } }
if (-not $HubSecret) { $HubSecret = $cfgSecret }
if (-not $HubHttpUrl -and $cfgHubWs) {
    $u = ($cfgHubWs -replace '^wss://', 'https://' -replace '^ws://', 'http://') -replace '/ws/agent.*$', ''
    $HubHttpUrl = $u.TrimEnd('/')
}
if (-not $HubHttpUrl) { $HubHttpUrl = "https://pb.kasirdygi.xyz" }

# 1. Cari file vmware.exe / vmware-vmx.exe fisik di disk (100% akurat sesuai binary terpasang!)
$exeCandidates = New-Object 'System.Collections.Generic.List[string]'
if ($cfgVmrun) {
    try {
        $vDir = Split-Path -Parent $cfgVmrun
        if ($vDir) { $exeCandidates.Add((Join-Path $vDir "vmware.exe")) }
    } catch {}
}
$exeCandidates.Add("C:\Program Files (x86)\VMware\VMware Workstation\vmware.exe")
$exeCandidates.Add("C:\Program Files\VMware\VMware Workstation\vmware.exe")
$exeCandidates.Add("C:\Program Files (x86)\VMware\VMware Workstation\x64\vmware-vmx.exe")
$exeCandidates.Add("C:\Program Files\VMware\VMware Workstation\x64\vmware-vmx.exe")

$realExePath = ""
$rawVer = ""
$source = ""

foreach ($ep in $exeCandidates) {
    if ($ep -and (Test-Path -LiteralPath $ep)) {
        try {
            $vi = [System.Diagnostics.FileVersionInfo]::GetVersionInfo($ep)
            $pv = if ($vi.ProductVersion) { $vi.ProductVersion.Trim() } else { ($vi.FileVersion + "").Trim() }
            if ($pv) {
                $realExePath = $ep
                $rawVer = $pv
                $source = "EXE"
                break
            }
        } catch {}
    }
}

# Baca juga Registry (hanya pembanding diagnostik & fallback terakhir jika exe tidak ketemu)
$regNative = ""
$regWow = ""
try { $regNative = [string](Get-ItemProperty -Path "HKLM:\SOFTWARE\VMware, Inc.\VMware Workstation" -Name "ProductVersion" -EA SilentlyContinue).ProductVersion } catch {}
try { $regWow = [string](Get-ItemProperty -Path "HKLM:\SOFTWARE\WOW6432Node\VMware, Inc.\VMware Workstation" -Name "ProductVersion" -EA SilentlyContinue).ProductVersion } catch {}

if (-not $rawVer) {
    if ($regNative) { $rawVer = $regNative.Trim(); $source = "REG_64" }
    elseif ($regWow) { $rawVer = $regWow.Trim(); $source = "REG_WOW32" }
}

$vmwLabel = ""
if ($rawVer -match '^(\d+\.\d+(?:\.\d+)?)') {
    $vmwLabel = "VMware " + $Matches[1]
} elseif ($rawVer) {
    $vmwLabel = "VMware " + $rawVer
}

$staleReg = ($source -eq "EXE" -and $regWow -and ($regWow -notmatch ('^' + [regex]::Escape(($rawVer -split '\.')[0]) + '\.')))
Write-Output ("PC={0} | REAL_VMWARE={1} (src={2}) | REG_WOW32={3} | REG_64={4} | STALE_REG={5}" -f `
    $PcName, $(if ($vmwLabel) { $vmwLabel } else { "-" }), $source, `
    $(if ($regWow) { $regWow } else { "-" }), $(if ($regNative) { $regNative } else { "-" }), $staleReg)

if ($HubSecret -and $vmwLabel) {
    try {
        $payload = @{
            pcName        = $PcName
            vmwareVersion = $vmwLabel
            exePath       = $realExePath
            source        = $source
            regWow32      = $regWow
            regNative     = $regNative
            staleRegistry = [bool]$staleReg
        }
        $json = $payload | ConvertTo-Json -Compress -Depth 4
        $url = "$HubHttpUrl/api/agent/vmware-version?token=$([System.Uri]::EscapeDataString($HubSecret))"
        $headers = @{ "x-hub-secret" = $HubSecret }
        $resp = Invoke-RestMethod -Uri $url -Method Post -Headers $headers -ContentType "application/json; charset=utf-8" -Body ([System.Text.Encoding]::UTF8.GetBytes($json)) -TimeoutSec 20
        Write-Output "[OK] Versi VMware asli ($vmwLabel) terkirim ke Hub (ok=$($resp.ok))."
    } catch {
        Write-Output "[WARN] Gagal kirim versi VMware ke Hub: $($_.Exception.Message)"
    }
}
exit 0
