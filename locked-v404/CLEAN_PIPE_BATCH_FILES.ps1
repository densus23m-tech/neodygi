$ErrorActionPreference = "Continue"
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
$docsDir = [Environment]::GetFolderPath("MyDocuments")
$roots = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
foreach ($r in @("C:\VMwareBot", "C:\Users\Administrator\Documents\VMwareBot", "C:\PBCommandAgent")) { $null = $roots.Add($r) }
if ($docsDir) { $null = $roots.Add((Join-Path $docsDir "VMwareBot")) }

$scanned = 0; $fixed = 0
foreach ($root in $roots) {
    if (-not (Test-Path -LiteralPath $root)) { continue }
    $bd = Join-Path $root "queue\batch_cmds"
    if (-not (Test-Path -LiteralPath $bd)) { continue }
    foreach ($bf in @(Get-ChildItem -LiteralPath $bd -Filter "*.batch" -File -EA SilentlyContinue)) {
        $scanned++
        $txt = [System.IO.File]::ReadAllText($bf.FullName)
        if ($txt -notmatch '(?ms)\[ManualAccounts\][^\[]*\|') { continue }
        $lines = $txt -split "`r?`n"
        $inMan = $false; $changed = $false
        for ($i = 0; $i -lt $lines.Count; $i++) {
            if ($lines[$i].Trim() -eq "[ManualAccounts]") { $inMan = $true; continue }
            if ($lines[$i].Trim() -match '^\[.*\]$') { $inMan = $false; continue }
            if ($inMan -and $lines[$i] -match '^([^|\s]+)\|(.+)$') {
                $lines[$i] = "$($Matches[1])`t$($Matches[2])"
                $changed = $true
            }
        }
        if ($changed) {
            [System.IO.File]::WriteAllText($bf.FullName, ($lines -join "`r`n"), $utf8NoBom)
            $fixed++
        }
    }
}
Write-Output "[CLEAN_PIPE_BATCH] Scanned=$scanned | FixedPipeToTab=$fixed"
exit 0
