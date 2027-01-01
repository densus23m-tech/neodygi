<#
.SYNOPSIS
    DIAG_VRAM_DIFF_RO.ps1 — 3-second 100% READ-ONLY compare of VMX graphics lines, PB Config.zpt, NVIDIA 3D settings & live VRAM.
#>
$ErrorActionPreference = "Continue"
function Log([string]$m) { [Console]::WriteLine($m) }
$docs = [Environment]::GetFolderPath("MyDocuments")
$vm1 = Join-Path $docs "Virtual Machines\VM 1\VM 1.vmx"
Log "=== DIAG_VRAM_DIFF_RO | HOST=$($env:COMPUTERNAME) ==="
$nv = (nvidia-smi --query-gpu=driver_version,pstate,temperature.gpu,memory.used,memory.total,utilization.gpu,clocks.gr,clocks.mem --format=csv,noheader 2>&1) -join ""
Log "nvidia-smi: $nv"
if (Test-Path -LiteralPath $vm1) {
    Log "VM 1.vmx graphics/mem lines:"
    Get-Content -LiteralPath $vm1 -EA SilentlyContinue | Where-Object { $_ -match '(?i)svga|mks|3d|mem|vcpu|priority|guestOS|virtualHW|display' } | ForEach-Object { Log "  $_" }
}
$pbDir = "C:\Zepetto\PointBlank ID"
if (Test-Path $pbDir) {
    $cfgFiles = @(Get-ChildItem $pbDir -File -Filter "*.zpt" -EA SilentlyContinue) + @(Get-ChildItem $pbDir -File -Filter "*config*" -EA SilentlyContinue)
    Log "PB Config files: $(($cfgFiles | Select-Object -Unique | ForEach-Object { "$($_.Name)($($_.Length)B,$($_.LastWriteTime.ToString('MM-dd HH:mm')))" }) -join ', ')"
    $envSet = Join-Path $pbDir "EnvSet.env"
    if (Test-Path $envSet) { Log "EnvSet.env: $([System.IO.File]::ReadAllText($envSet) -replace '\r?\n',' | ')" }
    $cfgZpt = Join-Path $pbDir "Config.zpt"
    if (Test-Path $cfgZpt) {
        $b = [System.IO.File]::ReadAllBytes($cfgZpt)
        $sha = ([System.Security.Cryptography.SHA256]::Create().ComputeHash($b) | ForEach-Object { $_.ToString("x2") }) -join ""
        Log "Config.zpt: $($b.Length)B sha256=$($sha.Substring(0,16))"
        $txt = [System.Text.Encoding]::ASCII.GetString($b)
        if ($txt -match '[\x20-\x7E]{20,}') { Log "Config.zpt ascii sample: $(($txt -replace '[^\x20-\x7E\r\n]+',' ') -replace '\s+',' ')" }
    }
}
$vmxCnt = @(Get-Process -Name "vmware-vmx" -EA SilentlyContinue).Count
$gui = @(Get-Process -Name "vmware" -EA SilentlyContinue)
Log "VMX=$vmxCnt | vmware.exe=$($gui.Count) (Win='$(($gui | ForEach-Object {$_.MainWindowTitle}) -join ';')')"
$gp = Get-Counter "\GPU Process Memory(*)\Dedicated Usage","\GPU Process Memory(*)\Shared Usage" -EA SilentlyContinue
if ($gp) {
    $dedSum = 0.0; $shaSum = 0.0; $vmxN = 0; $byP = @{}
    foreach ($c in $gp.CounterSamples) {
        if ($c.Path -match 'pid_(\d+)_') {
            $id = [int]$Matches[1]
            if (-not $byP.ContainsKey($id)) { $byP[$id] = @{ D=0.0; S=0.0 } }
            if ($c.Path -like '*\Dedicated Usage') { $byP[$id].D += $c.CookedValue }
            if ($c.Path -like '*\Shared Usage') { $byP[$id].S += $c.CookedValue }
        }
    }
    foreach ($kv in $byP.GetEnumerator()) {
        $pn = try { (Get-Process -Id $kv.Key -EA Stop).ProcessName } catch { "?" }
        if ($pn -eq "vmware-vmx") { $vmxN++; $dedSum += $kv.Value.D; $shaSum += $kv.Value.S }
    }
    Log ("ALL vmware-vmx GPU ($vmxN procs): SumDed={0:N0}MB (avg={1:N0}MB) | SumSha={2:N0}MB (avg={3:N0}MB)" -f ($dedSum/1MB), $(if($vmxN){($dedSum/1MB)/$vmxN}else{0}), ($shaSum/1MB), $(if($vmxN){($shaSum/1MB)/$vmxN}else{0}))
}
Log "=== DONE ==="
exit 0
