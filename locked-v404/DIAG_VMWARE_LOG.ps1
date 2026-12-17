$ErrorActionPreference = "Continue"
$docs = [Environment]::GetFolderPath("MyDocuments")
Write-Output "HOST=$env:COMPUTERNAME | USER=$env:USERNAME | DOCS=$docs"

Write-Output "=== MACRO FILES IN DOCUMENTS ==="
Get-ChildItem -Path $docs -Filter "*Single*" -ErrorAction SilentlyContinue | ForEach-Object {
    Write-Output ("  {0} | Size={1} bytes | Modified={2}" -f $_.Name, $_.Length, $_.LastWriteTime.ToString("yyyy-MM-dd HH:mm:ss"))
    Write-Output "    First 4 lines:"
    Get-Content -LiteralPath $_.FullName -TotalCount 4 -ErrorAction SilentlyContinue | ForEach-Object { Write-Output "      $_" }
}
Get-ChildItem -Path $docs -Filter "*.mcr*" -ErrorAction SilentlyContinue | ForEach-Object {
    Write-Output ("  [MCR] {0} | Size={1} bytes | Modified={2}" -f $_.Name, $_.Length, $_.LastWriteTime.ToString("yyyy-MM-dd HH:mm:ss"))
}

Write-Output "=== VMwareBot\queue\pongs (newest 10 & count) ==="
$pongsDir = Join-Path $docs "VMwareBot\queue\pongs"
if (Test-Path $pongsDir) {
    $pongs = Get-ChildItem -Path $pongsDir -Filter "*.pong" -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending
    Write-Output "  TOTAL_PONGS=$($pongs.Count)"
    foreach ($pg in ($pongs | Select-Object -First 8)) {
        $txt = (Get-Content -LiteralPath $pg.FullName -Raw -ErrorAction SilentlyContinue) -replace "`r?`n", " | "
        if ($txt.Length -gt 140) { $txt = $txt.Substring(0, 140) }
        Write-Output ("  {0} [{1}] => {2}" -f $pg.Name, $pg.LastWriteTime.ToString("HH:mm:ss"), $txt)
    }
}

Write-Output "=== VMwareBot\Host & VM files ==="
foreach ($sub in @("VMwareBot", "VMwareBot\Host", "VMwareBot\VM")) {
    $fp = Join-Path $docs $sub
    if (Test-Path $fp) {
        Write-Output "  [$sub]"
        Get-ChildItem -Path $fp -File -ErrorAction SilentlyContinue | Select-Object Name, Length, LastWriteTime | ForEach-Object {
            Write-Output ("    {0} | {1} B | {2}" -f $_.Name, $_.Length, $_.LastWriteTime.ToString("yyyy-MM-dd HH:mm:ss"))
        }
    }
}

Write-Output "=== VMwareBot\queue\requests & responses ==="
foreach ($sub in @("requests", "responses", "vm_anomalies")) {
    $fp = Join-Path $docs "VMwareBot\queue\$sub"
    if (Test-Path $fp) {
        $cnt = @(Get-ChildItem -Path $fp -File -ErrorAction SilentlyContinue).Count
        Write-Output "  queue\$sub : $cnt files"
    }
}
