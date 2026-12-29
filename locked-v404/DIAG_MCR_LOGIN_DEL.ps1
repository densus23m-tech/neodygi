$mcr = "C:\Users\Administrator\Documents\_Single X-Code AIO.mcr"
$lines = @(Get-Content $mcr)
function Show-Range($title, $s, $e) {
    Write-Output "`n=== $title (L$s..L$e) ==="
    for ($i = $s - 1; $i -lt [Math]::Min($e, $lines.Count); $i++) {
        $ln = $lines[$i]
        if ($ln.Length -gt 125) { $ln = $ln.Substring(0, 125) + "..." }
        Write-Output ("L{0,5}: {1}" -f ($i+1), $ln)
    }
}
Show-Range "9_Persen" 11920 12045
Show-Range "0_KelarID & 0_ResetNP" 14415 14510
Show-Range "1___LOG-IN..1_id-Save" 14820 15220
