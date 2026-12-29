<#
.SYNOPSIS
    CHECK_V2D1_TB_KELAR.ps1 v1.0 — Lightweight read-only detector untuk TB id_kelar pada PC TERNAK GO V2 & GO D1.
    Mengecek 2 sumber:
    1) bridge.log tail (60 menit terakhir) apakah HostSheetBridge mencatat "TB Auto-Restore: skip ambil stok & instruksikan id_Kelar -> idpb untuk <VM>"
    2) Isi idpw.txt live pada setiap VM TB (maks 4 VM) apakah terdapat baris id_kelar / id_ERROR tanpa idpb aktif.
    Output terstruktur: TB_KELAR_HIT|VM=<displayName>|BASE=<baseName>|ID=<oldId>|REASON=<reason>
#>
param(
    [int]$LogLookbackMinutes = 15
)

$ErrorActionPreference = "Continue"
$docs = [Environment]::GetFolderPath("MyDocuments")
$botRoot = Join-Path $docs "VMwareBot"
$bLog = Join-Path $botRoot "Host\bridge.log"
$vmrun = @(
    "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe",
    "C:\Program Files\VMware\VMware Workstation\vmrun.exe"
) | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1

$cutoff = (Get-Date).AddMinutes(-1 * [Math]::Max(3, $LogLookbackMinutes))
$logTriggeredVms = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)

if (Test-Path -LiteralPath $bLog) {
    try {
        foreach ($ln in (Get-Content -LiteralPath $bLog -Tail 250 -EA SilentlyContinue)) {
            if ($ln -match '^\[(\d{4}-\d{2}-\d{2}\s+\d{2}:\d{2}:\d{2})\].*TB Auto-Restore:.*untuk\s+(.+?)\s*$') {
                $dt = $null
                if ([datetime]::TryParseExact($Matches[1], "yyyy-MM-dd HH:mm:ss", $null, [System.Globalization.DateTimeStyles]::None, [ref]$dt)) {
                    if ($dt -ge $cutoff) {
                        $vmRaw = $Matches[2].Trim()
                        # Strip PC prefix e.g. "PC BC 35 - VM TB 1" -> "VM TB 1"
                        if ($vmRaw -match '^.+?\s+-\s+(.+)$') { $vmRaw = $Matches[1].Trim() }
                        [void]$logTriggeredVms.Add($vmRaw)
                    }
                }
            }
        }
    } catch {}
}

$hits = 0
if ($vmrun) {
    $running = @(& $vmrun -T ws list 2>&1 | Where-Object { $_ -match '(?i)\.vmx$' } | ForEach-Object { ([string]$_).Trim() })
    foreach ($vmx in $running) {
        $base = [System.IO.Path]::GetFileNameWithoutExtension($vmx)
        $disp = $base
        try {
            $txt = [System.IO.File]::ReadAllText($vmx)
            if ($txt -match '(?m)^displayName\s*=\s*"([^"]+)"') { $disp = $Matches[1].Trim() }
        } catch {}
        $isTb = ($base -match '(?i)(?:^|[\s\-_|])TB\d*(?:$|[\s\-_|])') -or ($disp -match '(?i)(?:^|[\s\-_|])TB\d*(?:$|[\s\-_|])')
        if (-not $isTb) { continue }

        $tmpF = Join-Path $env:TEMP ("chk_tb_" + ($base -replace '\W','_') + ".txt")
        if (Test-Path -LiteralPath $tmpF) { Remove-Item -LiteralPath $tmpF -Force -EA SilentlyContinue }
        & $vmrun -T ws -gu Administrator -gp "" copyFileFromGuestToHost "$vmx" "C:\ID\idpw.txt" "$tmpF" 2>$null | Out-Null
        if (-not (Test-Path -LiteralPath $tmpF)) {
            & $vmrun -T ws -gu Administrator -gp "" copyFileFromGuestToHost "$vmx" "C:\Users\Administrator\Desktop\idpw.txt" "$tmpF" 2>$null | Out-Null
        }
        $lines = if (Test-Path -LiteralPath $tmpF) { @(Get-Content -LiteralPath $tmpF -EA SilentlyContinue) } else { @() }
        if (Test-Path -LiteralPath $tmpF) { Remove-Item -LiteralPath $tmpF -Force -EA SilentlyContinue }

        $oldId = ""
        $hasKelar = $false
        $hasActiveIdpb = $false
        foreach ($l in $lines) {
            $t = $l.Trim()
            if (-not $t) { continue }
            if ($t -match '^(?i)id_kelar\s*:?\s*(\S+)') {
                $hasKelar = $true
                if (-not $oldId) { $oldId = $Matches[1].Trim() }
            } elseif ($t -match '^(?i)idpb\s*:?\s*(\S+)') {
                $hasActiveIdpb = $true
                if (-not $oldId) { $oldId = $Matches[1].Trim() }
            }
        }

        $matchedLog = $false
        foreach ($lv in $logTriggeredVms) {
            if ($lv -ieq $disp -or $lv -ieq $base -or $disp.IndexOf($lv, [System.StringComparison]::OrdinalIgnoreCase) -ge 0 -or $lv.IndexOf($base, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) {
                $matchedLog = $true; break
            }
        }

        if ($hasKelar -or $matchedLog) {
            $reason = if ($hasKelar -and $matchedLog) { "ID_KELAR+BRIDGE_AUTORESTORE" } elseif ($hasKelar) { "ID_KELAR_IN_IDPW" } else { "BRIDGE_TB_AUTORESTORE_LOOP" }
            Write-Output ("TB_KELAR_HIT|VM=$disp|BASE=$base|ID=$oldId|REASON=$reason")
            $hits++
        }
    }
}
Write-Output ("TB_KELAR_SCAN_DONE|HITS=$hits")
exit 0
