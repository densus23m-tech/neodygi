$ErrorActionPreference = 'Continue'
Write-Host "=== DIFF VM 1 (FAIL) vs VM 14 (OK) ==="
$p1 = "C:\Users\Administrator\Documents\Virtual Machines\VM 1\VM 1.vmx"
$p14 = "C:\Users\Administrator\Documents\Virtual Machines\VM 14\VM 14.vmx"

Write-Host "`n--- Can we open VM 1.vmx & 00-cl1.vmdk exclusively (FileShare.None)? ---"
foreach ($f in @($p1, "C:\Users\Administrator\Documents\Virtual Machines\VM 1\00-cl1.vmdk", "C:\Users\Administrator\Documents\Virtual Machines\VM 1\VM 1.vmxf", "C:\Users\Administrator\Documents\Virtual Machines\VM 1\VM 1.vmsd")) {
    try {
        $fs = [System.IO.File]::Open($f, 'Open', 'ReadWrite', 'None')
        $fs.Close()
        Write-Host "  OPEN_EXCLUSIVELY OK: $f"
    } catch {
        Write-Host "  OPEN_LOCKED/ERR: $f -> $($_.Exception.Message)"
    }
}

Write-Host "`n--- VM 1.vmx FULL CONTENT ---"
Get-Content -LiteralPath $p1

Write-Host "`n--- VM 14.vmx DIFF LINES (lines not in VM 1) ---"
$c1 = Get-Content -LiteralPath $p1
$c14 = Get-Content -LiteralPath $p14
Compare-Object $c1 $c14 | ForEach-Object { Write-Host ("  {0} {1}" -f $_.SideIndicator, $_.InputObject) }

Write-Host "`n--- VM 1 00-cl1.vmdk parentFileNameHint ---"
$fs2 = [System.IO.File]::OpenRead("C:\Users\Administrator\Documents\Virtual Machines\VM 1\00-cl1.vmdk")
$buf = New-Object byte[] 4096
$n = $fs2.Read($buf, 0, 4096)
$fs2.Close()
$hdr = [System.Text.Encoding]::ASCII.GetString($buf, 0, $n)
foreach ($ln in ($hdr -split "`n")) {
    if ($ln -match 'parentFileNameHint|CID|createType|RW ') { Write-Host "  $($ln.Trim())" }
}

Write-Host "`n--- Check VM 1.vmx raw bytes (BOM/encoding/nulls) ---"
$b1 = [System.IO.File]::ReadAllBytes($p1)
$b14 = [System.IO.File]::ReadAllBytes($p14)
Write-Host ("  VM 1 first 16 bytes:  " + (($b1[0..15] | ForEach-Object { $_.ToString("X2") }) -join " "))
Write-Host ("  VM 14 first 16 bytes: " + (($b14[0..15] | ForEach-Object { $_.ToString("X2") }) -join " "))

Write-Host "`n--- Check VM 1 vs VM 14 vmware.exe / VIX logs ---"
$vmrun = "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe"
$out = & $vmrun -T ws start $p1 nogui 2>&1
Write-Host "  vmrun exit=$LASTEXITCODE out=$out"
Write-Host "`n--- Check VMware authd/vix log in Temp ---"
Get-ChildItem "$env:TEMP\vmware-*" -Recurse -File -EA SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 6 | ForEach-Object {
    Write-Host "  LOG: $($_.FullName) ($($_.LastWriteTime))"
    Get-Content -LiteralPath $_.FullName -Tail 8 -EA SilentlyContinue | ForEach-Object { Write-Host "    $_" }
}
exit 0
