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
Show-Range "GAGALSWITCHWINDOWPB" 11375 11428
Show-Range "9_LmM11" 11755 11772
Show-Range "9___SELESAI..9_Next-ID" 5430 5565
Show-Range "0_KillPB" 16610 16695
Show-Range "4_DC-Relog" 16370 16440
Show-Range "3_CorectPw" 12565 12645
Show-Range "5_BM-NextR (3R logic)" 780 830
Show-Range "4_M-Play / 4_M-Cancel" 4110 4158
Show-Range "0_Mula" 16710 16775
