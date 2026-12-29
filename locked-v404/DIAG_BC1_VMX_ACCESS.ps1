$ErrorActionPreference = 'Continue'
Write-Host "=== DIAG_BC1_VMX_ACCESS (WHOAMI: $(whoami)) ==="

# 1. Check inventory.vmls exact paths
$invPath = "C:\Users\Administrator\AppData\Roaming\VMware\inventory.vmls"
if (Test-Path -LiteralPath $invPath) {
    Write-Host "--- inventory.vmls entries ---"
    $lines = Get-Content -LiteralPath $invPath
    $cfgs = @{}
    $disps = @{}
    foreach ($l in $lines) {
        if ($l -match '^\s*(vmlist\d+)\.config\s*=\s*"([^"]+)"') { $cfgs[$Matches[1]] = $Matches[2] -replace '\\\\','\' }
        if ($l -match '^\s*(vmlist\d+)\.DisplayName\s*=\s*"([^"]+)"') { $disps[$Matches[1]] = $Matches[2] }
    }
    foreach ($k in ($cfgs.Keys | Sort-Object)) {
        $p = $cfgs[$k]
        $ex = Test-Path -LiteralPath $p
        $sz = if ($ex) { (Get-Item -LiteralPath $p).Length } else { -1 }
        $att = if ($ex) { (Get-Item -LiteralPath $p).Attributes } else { "MISSING" }
        Write-Host ("  {0}: {1} | path={2} | size={3} | attr={4}" -f $k, $disps[$k], $p, $sz, $att)
    }
}

# 2. Check running vmware-vmx.exe processes
Write-Host "`n--- Running vmware-vmx.exe ---"
$runVmx = @(Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe'" -EA SilentlyContinue)
Write-Host "Count: $($runVmx.Count)"
foreach ($p in $runVmx) { Write-Host "  PID $($p.ProcessId): $($p.CommandLine)" }

# 3. Deep inspect VM 1 (failing) vs VM 14 (working) + all 15 failing VMs
$failNames = @("VM 1","VM 2","VM 3","VM 4","VM 5","VM 6","VM 9","VM 10","VM 11","VM 12","VM 13","VM 19","VM 20","VM 21","VM 22")
Write-Host "`n--- Deep Check Failing 15 VMs ---"
foreach ($nm in $failNames) {
    $dir = "C:\Users\Administrator\Documents\Virtual Machines\$nm"
    $vmx = Join-Path $dir "$nm.vmx"
    if (-not (Test-Path -LiteralPath $dir)) {
        Write-Host "  $nm : DIR MISSING ($dir)"
        continue
    }
    $fi = if (Test-Path -LiteralPath $vmx) { Get-Item -LiteralPath $vmx -Force } else { $null }
    $acl = if ($fi) { try { (Get-Acl -LiteralPath $vmx).Owner } catch { "ACL_ERR" } } else { "-" }
    $lcks = @(Get-ChildItem -LiteralPath $dir -Force -EA SilentlyContinue | Where-Object { $_.Name -match '\.(lck|vmss|old_|tmp)$' } | Select-Object -ExpandProperty Name)
    $vmdkLine = if ($fi -and $fi.Length -gt 0) { (Get-Content -LiteralPath $vmx -EA SilentlyContinue | Select-String 'fileName\s*=.*\.vmdk' | Select-Object -First 1).Line } else { "EMPTY_OR_MISSING" }
    $vmdkExists = "N/A"
    if ($vmdkLine -match '"([^"]+\.vmdk)"') {
        $vp = $Matches[1]
        if (-not [System.IO.Path]::IsPathRooted($vp)) { $vp = Join-Path $dir $vp }
        $vmdkExists = if (Test-Path -LiteralPath $vp) { "OK($([math]::Round((Get-Item -LiteralPath $vp).Length/1MB,1))MB)" } else { "MISSING:$vp" }
    }
    Write-Host ("  {0}: vmxSize={1} attr={2} owner={3} locks=[{4}] vmdk={5}" -f $nm, $(if($fi){$fi.Length}else{-1}), $(if($fi){$fi.Attributes}else{"-"}), $acl, ($lcks -join ','), $vmdkExists)
}

# 4. Inspect VM 1 folder full file listing & vmware.log tail & ACL details
Write-Host "`n--- VM 1 Full Folder Listing ---"
Get-ChildItem -LiteralPath "C:\Users\Administrator\Documents\Virtual Machines\VM 1" -Force -EA SilentlyContinue | ForEach-Object {
    Write-Host ("  {0,-42} {1,12} {2} {3}" -f $_.Name, $_.Length, $_.Attributes, $_.LastWriteTime)
}
Write-Host "`n--- VM 1 ACL ---"
try { (Get-Acl -LiteralPath "C:\Users\Administrator\Documents\Virtual Machines\VM 1\VM 1.vmx").AccessToString } catch { $_.Exception.Message }

Write-Host "`n--- VM 1 vmware.log tail (last 20 lines) ---"
$vlog = "C:\Users\Administrator\Documents\Virtual Machines\VM 1\vmware.log"
if (Test-Path -LiteralPath $vlog) { Get-Content -LiteralPath $vlog -Tail 20 } else { Write-Host "(no vmware.log)" }

Write-Host "`n--- VM 14 (working) ACL & Size for comparison ---"
$vm14 = "C:\Users\Administrator\Documents\Virtual Machines\VM 14\VM 14.vmx"
if (Test-Path -LiteralPath $vm14) {
    $f14 = Get-Item -LiteralPath $vm14 -Force
    Write-Host "  VM 14: size=$($f14.Length) attr=$($f14.Attributes) owner=$((Get-Acl -LiteralPath $vm14).Owner)"
}
exit 0
