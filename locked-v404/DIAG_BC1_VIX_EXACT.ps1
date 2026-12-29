$ErrorActionPreference = 'Continue'
Write-Host "=== DIAG_BC1_VIX_EXACT ==="
$p1 = "C:\Users\Administrator\Documents\Virtual Machines\VM 1\VM 1.vmx"
$p14 = "C:\Users\Administrator\Documents\Virtual Machines\VM 14\VM 14.vmx"

Write-Host "--- VM 1.vmxf ---"
Get-Content -LiteralPath "C:\Users\Administrator\Documents\Virtual Machines\VM 1\VM 1.vmxf" -EA SilentlyContinue
Write-Host "--- VM 14.vmxf ---"
Get-Content -LiteralPath "C:\Users\Administrator\Documents\Virtual Machines\VM 14\VM 14.vmxf" -EA SilentlyContinue

Write-Host "`n--- VM 1.vmsd ---"
Get-Content -LiteralPath "C:\Users\Administrator\Documents\Virtual Machines\VM 1\VM 1.vmsd" -EA SilentlyContinue
Write-Host "--- VM 14.vmsd ---"
Get-Content -LiteralPath "C:\Users\Administrator\Documents\Virtual Machines\VM 14\VM 14.vmsd" -EA SilentlyContinue

Write-Host "`n--- Check parent 00\00.vmdk & VM 14 vmdk ---"
Get-ChildItem "C:\Users\Administrator\Documents\Virtual Machines\00" -Force -EA SilentlyContinue | Select-Object Name, Length, Attributes, LastWriteTime | Format-Table -AutoSize | Out-String
$fs14 = [System.IO.File]::OpenRead("C:\Users\Administrator\Documents\Virtual Machines\VM 14\00-cl1.vmdk")
$buf = New-Object byte[] 4096; $n = $fs14.Read($buf, 0, 4096); $fs14.Close()
([System.Text.Encoding]::ASCII.GetString($buf, 0, $n) -split "`n") | Where-Object { $_ -match 'parentFileNameHint|CID|createType|RW ' } | ForEach-Object { Write-Host "  VM14_VMDK: $($_.Trim())" }

Write-Host "`n--- Check VM 1 dir ACL vs VM 14 dir ACL ---"
Write-Host "VM 1 DIR ACL:"
(Get-Acl "C:\Users\Administrator\Documents\Virtual Machines\VM 1").AccessToString
Write-Host "VM 14 DIR ACL:"
(Get-Acl "C:\Users\Administrator\Documents\Virtual Machines\VM 14").AccessToString

Write-Host "`n--- Check VM 1.vmx hidden/alternate streams & ReadOnly on ALL files in VM 1 ---"
Get-ChildItem "C:\Users\Administrator\Documents\Virtual Machines\VM 1" -Recurse -Force -EA SilentlyContinue | ForEach-Object {
    Write-Host ("  {0} | {1} | {2}" -f $_.FullName, $_.Attributes, $_.Length)
}

Write-Host "`n--- Run vmrun and read LATEST vmware-Administrator vix/vmrun log ---"
$vmrun = "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe"
$env:VIX_LOG_LEVEL = "10"
$out = & $vmrun -T ws start $p1 nogui 2>&1
Write-Host "vmrun out: $out"
foreach ($logRoot in @("C:\Users\Administrator\AppData\Local\Temp\vmware-Administrator", "C:\Windows\Temp\vmware-SYSTEM", "C:\ProgramData\VMware")) {
    if (Test-Path $logRoot) {
        Get-ChildItem $logRoot -Filter "*.log" -Recurse -EA SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 4 | ForEach-Object {
            Write-Host "=== LOG: $($_.FullName) ($($_.LastWriteTime)) ==="
            Get-Content -LiteralPath $_.FullName -Tail 25 -EA SilentlyContinue | Where-Object { $_ -match 'VM 1|error|fail|access|lock|open|vmdk|vmx' } | Select-Object -Last 20 | ForEach-Object { Write-Host "  $_" }
        }
    }
}
exit 0
