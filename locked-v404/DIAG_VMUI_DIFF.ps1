<#
.SYNOPSIS
    DIAG_VMUI_DIFF.ps1 — Read-Only dump of exact lines 45..115 of failed vs working vmware-ui logs + check vmware.exe environment/process token + running VMs count
#>
$ErrorActionPreference = "Continue"
function Log([string]$m) { [Console]::WriteLine($m) }

function Dump-LogSlice([string]$path, [int]$from, [int]$to) {
    if (-not (Test-Path -LiteralPath $path)) { Log "  NOT FOUND: $path"; return }
    $lines = @()
    try {
        $fs = New-Object System.IO.FileStream($path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
        $sr = New-Object System.IO.StreamReader($fs)
        while (-not $sr.EndOfStream) { $lines += $sr.ReadLine() }
        $sr.Close(); $fs.Close()
    } catch { Log "  ERR: $_"; return }
    Log "=== $path (TotalLines=$($lines.Count)) L$from..$to ==="
    for ($i = $from - 1; $i -lt [Math]::Min($to, $lines.Count); $i++) {
        $ln = $lines[$i]
        if ($ln -match 'CDS_UNKNOWN_PRODUCT_ERROR') { continue }
        Log ("  L{0}: {1}" -f ($i + 1), $ln)
    }
}

$uDir = Join-Path $env:LOCALAPPDATA "Temp\vmware-Administrator"
Log "=== DIAG_VMUI_DIFF ($env:COMPUTERNAME) @ $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') ==="
Log ("RUNNING vmware-vmx.exe = " + @(Get-Process -Name "vmware-vmx" -EA SilentlyContinue).Count)
Log ("RUNNING vmware.exe     = " + @(Get-Process -Name "vmware" -EA SilentlyContinue).Count)

# Also check if VMware\inventory.vmls.lck or anything hidden exists
$vmwApp = Join-Path ([Environment]::GetFolderPath("ApplicationData")) "VMware"
Log "APPDATA\VMware items:"
Get-ChildItem -LiteralPath $vmwApp -Force -EA SilentlyContinue | ForEach-Object {
    Log ("  {0,-30} {1,8} B  Attr={2}  MTime={3}" -f $_.Name, $_.Length, $_.Attributes, $_.LastWriteTime.ToString("yyyy-MM-dd HH:mm:ss"))
}

# Check C:\ProgramData\VMware too
Log "ProgramData\VMware items:"
Get-ChildItem -LiteralPath "C:\ProgramData\VMware" -Force -EA SilentlyContinue | ForEach-Object {
    Log ("  {0,-30} {1,8} B  MTime={2}" -f $_.Name, $_.Length, $_.LastWriteTime.ToString("yyyy-MM-dd HH:mm:ss"))
}

if ($env:COMPUTERNAME -match '832B3TI0FBH') {
    Dump-LogSlice (Join-Path $uDir "vmware-ui-13656.log") 48 96
    Dump-LogSlice (Join-Path $uDir "vmware-ui-7268.log") 48 115
    Dump-LogSlice (Join-Path $uDir "vmware-ui-4372.log") 48 115
} else {
    Dump-LogSlice (Join-Path $uDir "vmware-ui-9304.log") 48 115
    Dump-LogSlice (Join-Path $uDir "vmware-ui-3940.log") 48 115
    Dump-LogSlice (Join-Path $uDir "vmware-ui-11120.log") 48 100
}
Log "=== DIAG_VMUI_DIFF END ==="
exit 0
