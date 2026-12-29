# ============================================================================
# DIAG_MCR_LOGIC.ps1 — 2-second HOST-ONLY read-only audit of _Single X-Code AIO.mcr
# Inspects:
#   1. File size, SHA256, LastWriteTime of _Single X-Code AIO.mcr
#   2. Exact macro sections for 9_Limit, M11, FAIL, GAGALSWITCHWINDOWPB, LOG, 3R, DEL, id_Kelar, StopPB
#   3. Also checks Host Config.zpt & HostSheetBridge version
# ============================================================================
$ErrorActionPreference = 'SilentlyContinue'
$mcr = "C:\Users\Administrator\Documents\_Single X-Code AIO.mcr"
Write-Output "=== DIAG_MCR_LOGIC | HOST=$env:COMPUTERNAME | $(Get-Date -Format 'HH:mm:ss') ==="
if (-not (Test-Path $mcr)) {
    Write-Output "MCR NOT FOUND at $mcr"
    Get-ChildItem "C:\Users\Administrator\Documents" -Filter "*.mcr" | ForEach-Object { Write-Output "  FOUND: $($_.FullName) ($($_.Length)B)" }
    exit 0
}
$fi = Get-Item $mcr
$sha = (Get-FileHash $mcr -Algorithm SHA256).Hash
Write-Output "MCR: $($fi.FullName) | Size=$($fi.Length)B | Mod=$($fi.LastWriteTime.ToString('yyyy-MM-dd HH:mm:ss')) | SHA256=$sha"

$lines = @(Get-Content $mcr)
Write-Output "Total lines: $($lines.Count)"

# 1. Print all LABEL lines in the macro
Write-Output "`n--- [1] ALL LABELS ---"
for ($i = 0; $i -lt $lines.Count; $i++) {
    if ($lines[$i] -match '^\s*LABEL\s*:') {
        Write-Output ("  L{0,5}: {1}" -f ($i+1), $lines[$i].Trim())
    }
}

# 2. Print around FAIL, GAGALSWITCHWINDOWPB, 9_Limit, M11, DEL, idMCR, StopPB, notepad
Write-Output "`n--- [2] KEY LOGIC HITS (FAIL / GAGALSWITCHWINDOWPB / M11 / DEL / StopPB / LOG / 3R) ---"
$pats = @('C:\\Ssc\\FAIL', 'GAGALSWITCHWINDOWPB', 'C:\\Ssc\\DEL', 'idMCR\.vbs', 'StopPB\.vbs', 'LABEL\s*:\s*9_Limit', '\*M11\*', '\*LOG\*', 'Conv\.vbs', 'notepad')
foreach ($pat in $pats) {
    Write-Output "`n  >>> PATTERN: $pat <<<"
    $matched = @()
    for ($i = 0; $i -lt $lines.Count; $i++) {
        if ($lines[$i] -match $pat) { $matched += $i }
    }
    Write-Output "  Count=$($matched.Count) (lines: $(($matched | Select-Object -First 10 | ForEach-Object { $_ + 1 }) -join ','))"
    foreach ($idx in ($matched | Select-Object -First 3)) {
        $s = [Math]::Max(0, $idx - 3)
        $e = [Math]::Min($lines.Count - 1, $idx + 8)
        Write-Output "  --- Block @ L$($idx+1) ---"
        for ($j = $s; $j -le $e; $j++) {
            $ln = $lines[$j]
            if ($ln.Length -gt 140) { $ln = $ln.Substring(0, 140) + "...[TRIM]" }
            Write-Output ("    L{0,5}: {1}" -f ($j+1), $ln)
        }
    }
}

# 3. Also check C:\Zepetto\PointBlank ID\Config.zpt (all settings)
Write-Output "`n--- [3] HOST PB CONFIG.ZPT ---"
$zpt = "C:\Zepetto\PointBlank ID\Config.zpt"
if (Test-Path $zpt) {
    Get-Content $zpt | Select-Object -First 40 | ForEach-Object { Write-Output "  $_" }
} else {
    Write-Output "  Config.zpt not found in C:\Zepetto\PointBlank ID"
    Get-ChildItem "C:\Zepetto\PointBlank ID" -Filter "*Config*" | ForEach-Object { Write-Output "  FOUND: $($_.Name) ($($_.Length)B)" }
}
Write-Output "=== DIAG_MCR_LOGIC DONE ==="
