$ErrorActionPreference = "Continue"
Write-Output "=== SEARCH ALL .MCR FILES ON $env:COMPUTERNAME ==="
$roots = @("C:\Users\$env:USERNAME\Documents", "C:\Users\$env:USERNAME\Desktop", "C:\Users\$env:USERNAME\Downloads", "C:\ID", "D:\")
foreach ($rt in $roots) {
    if (Test-Path $rt) {
        Get-ChildItem -Path $rt -Filter "*.mcr*" -Recurse -Depth 3 -ErrorAction SilentlyContinue | ForEach-Object {
            $first = (Get-Content -LiteralPath $_.FullName -TotalCount 1 -ErrorAction SilentlyContinue)
            Write-Output ("  {0} | {1} B | {2} | L1={3}" -f $_.FullName, $_.Length, $_.LastWriteTime.ToString("yyyy-MM-dd HH:mm:ss"), $first)
        }
    }
}
# Cek juga C:\$Recycle.Bin kalau ada file .mcr terhapus yg > 50KB!
try {
    Get-ChildItem -Path 'C:\$Recycle.Bin' -Recurse -Force -ErrorAction SilentlyContinue | Where-Object { -not $_.PSIsContainer -and $_.Length -gt 50000 -and $_.Length -lt 2000000 -and $_.LastWriteTime -gt (Get-Date).AddDays(-2) } | ForEach-Object {
        $l1 = (Get-Content -LiteralPath $_.FullName -TotalCount 1 -ErrorAction SilentlyContinue)
        if ($l1 -match 'COMMENT\s*:|GOTO\s*:|Revisi') {
            Write-Output ("  [RECYCLE_BIN!] {0} | {1} B | {2} | L1={3}" -f $_.FullName, $_.Length, $_.LastWriteTime.ToString("yyyy-MM-dd HH:mm:ss"), $l1)
        }
    }
} catch {}
