$ErrorActionPreference = "Continue"
$pb = "C:\Zepetto\PointBlank ID"
Write-Host "=== C:\Zepetto\PointBlank ID\CB (or CB files) ==="
$cbDir = Join-Path $pb "CB"
if (Test-Path $cbDir) {
    $ro = @(Get-ChildItem $cbDir -Recurse -File -EA SilentlyContinue | Where-Object { $_.IsReadOnly })
    Write-Host "CB dir exists | files=$(@(Get-ChildItem $cbDir -Recurse -File -EA SilentlyContinue).Count) | ReadOnly=$($ro.Count)"
    if ($ro.Count -gt 0) {
        $ro | ForEach-Object { Write-Host "  [RO] $($_.FullName)"; $_.IsReadOnly = $false }
        Write-Host "  [FIXED] Cleared ReadOnly flag on $($ro.Count) file(s) in CB!"
    }
    Get-ChildItem $cbDir -File -EA SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 12 | ForEach-Object {
        Write-Host ("  {0,-32} {1,9}B  {2}  Attr={3}" -f $_.Name, $_.Length, $_.LastWriteTime.ToString("yyyy-MM-dd HH:mm:ss"), $_.Attributes)
    }
    Write-Host "CB ACL: $((icacls $cbDir 2>&1) -join ' | ')"
} else {
    Write-Host "No CB subdir; listing *cb* in PB dir:"
    Get-ChildItem $pb -Filter "*cb*" -EA SilentlyContinue | ForEach-Object { Write-Host "  $($_.Name) ($($_.Length)B, $($_.Attributes))" }
}
Write-Host "`n=== CB-FIX / OPEN_VM_V85 PROGRESS ==="
Write-Host "VMX=$(@(Get-Process -Name 'vmware-vmx' -EA SilentlyContinue).Count) | GUI=$(@(Get-Process -Name 'vmware' -EA SilentlyContinue).Count)"
Get-Content "C:\Users\Administrator\Documents\VMwareBot\Host\open_vm_v8_test.log" -Tail 15 -EA SilentlyContinue | ForEach-Object { Write-Host "  $_" }
Get-Content "C:\Users\Administrator\Documents\VMwareBot\Host\bridge.log" -Tail 8 -EA SilentlyContinue | ForEach-Object { Write-Host "  [B] $_" }
