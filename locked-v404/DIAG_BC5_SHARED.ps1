$ErrorActionPreference = "Continue"
$docs = [Environment]::GetFolderPath("MyDocuments")
Write-Output "=== DIAG PC BC 5 (0 VM RESTART) ==="
Write-Output "USER=$env:USERNAME | DOCS=$docs"
Write-Output "--- DOCS *.mcr ---"
Get-ChildItem -LiteralPath $docs -Filter "*.mcr*" -EA SilentlyContinue | ForEach-Object { Write-Output "$($_.Name) | $($_.Length) B | $($_.LastWriteTime)" }
Write-Output "--- VMwareBot root ---"
$root = Join-Path $docs "VMwareBot"
Get-ChildItem -LiteralPath $root -EA SilentlyContinue | ForEach-Object { Write-Output "$($_.Name) | dir=$($_.PSIsContainer) | $($_.Length)" }
Write-Output "--- VMwareBot\VM ---"
Get-ChildItem -LiteralPath (Join-Path $root "VM") -EA SilentlyContinue | ForEach-Object { Write-Output "$($_.Name) | $($_.Length)" }
Write-Output "--- VMwareBot\queue\pongs ---"
$pongs = Join-Path $root "queue\pongs"
Write-Output "pongsExists=$(Test-Path -LiteralPath $pongs) count=$((@(Get-ChildItem -LiteralPath $pongs -EA SilentlyContinue)).Count)"
Write-Output "--- Host\config.ini (non-secret) ---"
$cfg = Join-Path $root "Host\config.ini"
if (Test-Path -LiteralPath $cfg) {
    Get-Content -LiteralPath $cfg | Where-Object { $_ -notmatch 'Secret|Token' } | ForEach-Object { Write-Output $_ }
}
Write-Output "--- VMP 1 & VMP 2 sharedFolder & displayName lines ---"
$wmiVms = Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe'" -EA SilentlyContinue | Select-Object -First 3
foreach ($wp in $wmiVms) {
    $cl = [string]$wp.CommandLine
    if ($cl -match '"([^"]+\.vmx)"' -or $cl -match '([^\s"]+\.vmx)') {
        $vp = $Matches[1]
        Write-Output "VMX: $vp"
        if (Test-Path -LiteralPath $vp) {
            Get-Content -LiteralPath $vp | Where-Object { $_ -match 'sharedFolder|isolation\.tools\.hgfs|displayName' } | ForEach-Object { Write-Output "  $_" }
        }
    }
}
exit 0
