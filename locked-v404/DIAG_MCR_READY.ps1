$mcr = "C:\Users\Administrator\Documents\_Single X-Code AIO.mcr"
$lines = @(Get-Content $mcr)
function Show-Range($title, [int]$s, [int]$e) {
    Write-Output "`n=== $title (L$s..L$e) ==="
    for ($i = $s - 1; $i -lt [Math]::Min($e, $lines.Count); $i++) {
        $ln = $lines[$i]
        if ($ln.Length -gt 125) { $ln = $ln.Substring(0, 125) + "..." }
        Write-Output ("L{0,5}: {1}" -f ($i+1), $ln)
    }
}
Show-Range "4___READY" 3782 3860
Show-Range "BEFORE GAGALSWITCHWINDOWPB" 11290 11380
Show-Range "0_Pre" 16695 16715
Show-Range "5_BM-zPlay (end of round)" 1236 1312
Show-Range "3_FR01..3_FR03" 12822 12872
