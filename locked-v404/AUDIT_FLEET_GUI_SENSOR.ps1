$ErrorActionPreference = "SilentlyContinue"
$vmxProcs = @(Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe' OR Name='vmware-vmx-debug.exe'" -EA SilentlyContinue)
$guiProcs = @(Get-Process -Name "vmware" -EA SilentlyContinue)
$guiPids = New-Object 'System.Collections.Generic.HashSet[int]'
$guiVis = 0
$guiSessList = @()
foreach ($g in $guiProcs) {
    $null = $guiPids.Add([int]$g.Id)
    if ($g.MainWindowHandle -ne [IntPtr]::Zero) { $guiVis++ }
    $guiSessList += [string]$g.SessionId
}

$lckWithGui = 0
$lckNoGui = 0
$lckMissing = 0

foreach ($vp in $vmxProcs) {
    $cl = [string]$vp.CommandLine
    $vmxPath = ""
    if ($cl -match '"([^"]+\.vmx)"') { $vmxPath = $Matches[1].Trim() }
    elseif ($cl -match '([^\s"]+\.vmx)') { $vmxPath = $Matches[1].Trim() }
    if (-not $vmxPath) { continue }
    $lckDir = "$vmxPath.lck"
    if (-not (Test-Path -LiteralPath $lckDir)) {
        $lckMissing++
        continue
    }
    $hasLiveGuiOwner = $false
    $files = @(Get-ChildItem -LiteralPath $lckDir -File -Filter "*.lck" -EA SilentlyContinue)
    foreach ($lf in $files) {
        try {
            $txt = [System.IO.File]::ReadAllText($lf.FullName)
            foreach ($m in [regex]::Matches($txt, '(?i)(\d+)-\d+\(vmware\.exe\)')) {
                if ($guiPids.Contains([int]$m.Groups[1].Value)) {
                    $hasLiveGuiOwner = $true
                    break
                }
            }
            if ($hasLiveGuiOwner) { break }
        } catch {}
    }
    if ($hasLiveGuiOwner) { $lckWithGui++ } else { $lckNoGui++ }
}

$pipeBatch = 0
$docsDir = [Environment]::GetFolderPath("MyDocuments")
$candRoots = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
foreach ($r in @("C:\VMwareBot", "C:\Users\Administrator\Documents\VMwareBot", "C:\PBCommandAgent")) { $null = $candRoots.Add($r) }
if ($docsDir) { $null = $candRoots.Add((Join-Path $docsDir "VMwareBot")) }
foreach ($root in $candRoots) {
    if (-not (Test-Path -LiteralPath $root)) { continue }
    $bd = Join-Path $root "queue\batch_cmds"
    if (Test-Path -LiteralPath $bd) {
        foreach ($bf in @(Get-ChildItem -LiteralPath $bd -Filter "*.batch" -File -EA SilentlyContinue)) {
            $t = [System.IO.File]::ReadAllText($bf.FullName)
            if ($t -match '(?ms)\[ManualAccounts\][^\[]*\|') { $pipeBatch++ }
        }
    }
}

$status = "OK"
if ($vmxProcs.Count -gt 0 -and $guiProcs.Count -eq 0) { $status = "NO_GUI_HEADLESS" }
elseif ($vmxProcs.Count -gt 0 -and $guiVis -eq 0) { $status = "GUI_HIDDEN_SESS0" }
elseif ($vmxProcs.Count -gt 0 -and $lckWithGui -eq 0) { $status = "ALL_BLACKSCREEN_DETACHED" }
elseif ($vmxProcs.Count -gt 0 -and ($lckNoGui -gt 0 -or $lckMissing -gt 0)) { $status = "PARTIAL_DETACHED" }

$obj = [ordered]@{
    vmx        = $vmxProcs.Count
    gui        = $guiProcs.Count
    guiVis     = $guiVis
    guiSess    = ($guiSessList -join ",")
    lckWithGui = $lckWithGui
    lckNoGui   = $lckNoGui
    lckMissing = $lckMissing
    pipeBatch  = $pipeBatch
    status     = $status
}
Write-Output ("GUI_AUDIT_JSON:" + ($obj | ConvertTo-Json -Compress))
exit 0
