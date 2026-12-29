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
$sampleLck = ""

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
    $hasGuiOwner = $false
    $files = @(Get-ChildItem -LiteralPath $lckDir -File -Filter "*.lck" -EA SilentlyContinue)
    foreach ($lf in $files) {
        try {
            $txt = [System.IO.File]::ReadAllText($lf.FullName)
            if (-not $sampleLck -and $txt) { $sampleLck = ($txt -replace '\r?\n', ' ').Trim().Substring(0, [Math]::Min(120, ($txt -replace '\r?\n', ' ').Trim().Length)) }
            # VMware lock format: "4560\n...\n(vmware.exe)\n..." or PID line matching live vmware.exe
            if ($txt -match '(?i)vmware\.exe') {
                if ($txt -match '(?m)^\s*(\d+)\s*$') {
                    if ($guiPids.Contains([int]$Matches[1])) { $hasGuiOwner = $true }
                } else {
                    $hasGuiOwner = $true
                }
            } else {
                foreach ($gpId in $guiPids) {
                    if ($txt -match "(?m)\b$gpId\b") { $hasGuiOwner = $true; break }
                }
            }
        } catch {}
    }
    if ($hasGuiOwner) { $lckWithGui++ } else { $lckNoGui++ }
}

$pipeBatch = 0
foreach ($root in @("C:\VMwareBot", "C:\Users\Administrator\Documents\VMwareBot", "C:\PBCommandAgent")) {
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
elseif ($vmxProcs.Count -gt 0 -and $lckWithGui -eq 0 -and ($lckNoGui -gt 0 -or $lckMissing -gt 0)) { $status = "DETACHED_OR_NO_GUI_LOCK" }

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
    sampleLck  = $sampleLck
}
Write-Output ("GUI_AUDIT_JSON:" + ($obj | ConvertTo-Json -Compress))
exit 0
