$ErrorActionPreference = "Continue"
$invPath = Join-Path ([Environment]::GetFolderPath("ApplicationData")) "VMware\inventory.vmls"
$hostDir = Join-Path ([Environment]::GetFolderPath("MyDocuments")) "VMwareBot\Host"
$pcName = $env:COMPUTERNAME
try {
    $cfgP = Join-Path $hostDir "config.ini"
    if (Test-Path -LiteralPath $cfgP) {
        foreach ($ln in [System.IO.File]::ReadAllLines($cfgP, [System.Text.Encoding]::UTF8)) {
            if ($ln.Trim() -match '^PcName\s*=\s*(.+)$') { $pcName = $Matches[1].Trim(); break }
        }
    }
} catch {}

$runningSet = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
foreach ($p in @(Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe' OR Name='vmware-vmx-debug.exe'" -EA SilentlyContinue)) {
    $cl = [string]$p.CommandLine
    if ($cl -match '"([A-Za-z]:\\[^"]+\.vmx)"') { $null = $runningSet.Add([System.IO.Path]::GetFullPath($Matches[1])) }
    elseif ($cl -match '([A-Za-z]:\\[^\r\n"]+?\.vmx)') { $null = $runningSet.Add([System.IO.Path]::GetFullPath($Matches[1])) }
}

if (-not (Test-Path -LiteralPath $invPath)) {
    Write-Output "INV_SUMMARY|PC=$pcName|ERR=NO_INVENTORY|Run=$($runningSet.Count)"
    exit 0
}

$entries = @{}
foreach ($ln in [System.IO.File]::ReadAllLines($invPath, [System.Text.Encoding]::Default)) {
    if ($ln -match '^(vmlist\d+)\.([A-Za-z0-9_]+)\s*=\s*"(.*)"\s*$') {
        $id = $Matches[1]; $k = $Matches[2]; $v = $Matches[3]
        if (-not $entries.ContainsKey($id)) { $entries[$id] = @{} }
        $entries[$id][$k] = $v
    }
}
$folderMap = @{}
foreach ($e in $entries.Values) {
    $cfg = [string]$e["config"]; $typ = [string]$e["Type"]; $iid = [string]$e["ItemID"]; $dn = [string]$e["DisplayName"]; $uu = [string]$e["UUID"]
    $isF = ($typ -eq "2") -or ($cfg -match '^folder') -or ($uu -match '^folder:') -or (-not $cfg)
    if ($isF -and $iid -and $dn) { $folderMap[$iid] = $dn }
}

$byFolder = @{}
foreach ($e in $entries.Values) {
    $cfg = ([string]$e["config"]).Trim()
    if (-not $cfg -or -not $cfg.EndsWith(".vmx", [System.StringComparison]::OrdinalIgnoreCase)) { continue }
    if (-not (Test-Path -LiteralPath $cfg)) { continue }
    $fp = [System.IO.Path]::GetFullPath($cfg)
    $pid0 = [string]$e["ParentID"]
    $fname = if ($pid0 -and $folderMap.ContainsKey($pid0)) { $folderMap[$pid0] } else { "(ROOT)" }
    if (-not $byFolder.ContainsKey($fname)) { $byFolder[$fname] = @() }
    $isOn = $runningSet.Contains($fp)
    $dn = [string]$e["DisplayName"]
    if (-not $dn) { $dn = [System.IO.Path]::GetFileNameWithoutExtension($fp) }
    $byFolder[$fname] += [PSCustomObject]@{ Name = $dn; On = $isOn; Path = $fp }
}

$parts = @()
foreach ($fk in ($byFolder.Keys | Sort-Object { -$byFolder[$_].Count }, { $_ })) {
    $arr = $byFolder[$fk]
    $onC = @($arr | Where-Object { $_.On }).Count
    $sample = (@($arr | Sort-Object Name | Select-Object -First 3 | ForEach-Object { $_.Name }) -join ",")
    $parts += "$fk=$($arr.Count)(ON:$onC)[$sample..]"
}
Write-Output ("INV_SUMMARY|PC=$pcName|Run=$($runningSet.Count)|Folders=" + ($parts -join " ; "))
exit 0
