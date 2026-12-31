<#
.SYNOPSIS
    PROBE_VM_BY_MAC_TB.ps1 v1.0 — Lightweight read-only MAC/VM resolver for Rule Paten TB DC Auto-Swap (>1x/15m).
    1) Resolves TargetMac (e.g. VM-00_000C29AABBCC or 000C29AABBCC) or TargetVmName to the exact running .vmx.
    2) If clearly a JOB VM (by displayName/baseName without TB), exits in <0.5s with ZERO guest calls!
    3) If a TB VM (or ambiguous name confirmed via C:\*TB* folder), reads C:\ID\idpw.txt and C:\* kode folder
       read-only to report exact OLD_ID, OLD_PW, SERVER, STAGE, and KODE.
    Output line:
      PROBE_RESULT|FOUND=1|ROLE=TB|MAC=...|VM=...|BASE=...|OLD_ID=...|OLD_PW=...|SERVER=...|STAGE=...|KODE=...
      PROBE_RESULT|FOUND=1|ROLE=JOB|MAC=...|VM=...|BASE=...
      PROBE_RESULT|FOUND=0|MAC=...
#>
param(
    [string]$TargetMac = "",
    [string]$TargetVmName = "",
    [switch]$ForceKodeCheck
)

$ErrorActionPreference = "Continue"

function Clean-Field([string]$s) {
    if (-not $s) { return "" }
    return ($s -replace '[\r\n|]+', ' ').Trim()
}

function Normalize-MacHex([string]$raw) {
    if (-not $raw) { return "" }
    $s = $raw.Trim().ToUpper()
    if ($s -match '([0-9A-F]{12})$') { return $Matches[1] }
    $hex = ($s -replace '[^0-9A-F]', '')
    if ($hex.Length -ge 12) { return $hex.Substring($hex.Length - 12) }
    return $hex
}

$vmrun = @(
    "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe",
    "C:\Program Files\VMware\VMware Workstation\vmrun.exe",
    "C:\Program Files (x86)\VMware\VMware VIX\vmrun.exe",
    "C:\Program Files\VMware\VMware VIX\vmrun.exe"
) | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1

$wantMacHex = Normalize-MacHex $TargetMac
if (-not $wantMacHex -and $TargetVmName -match '(?i)VM-\d+_([0-9A-F]{12})') {
    $wantMacHex = $Matches[1].ToUpper()
}
$wantName = $TargetVmName.Trim()

if (-not $vmrun) {
    Write-Output ("PROBE_RESULT|FOUND=0|REASON=NO_VMRUN|MAC={0}" -f $wantMacHex)
    exit 0
}

function Invoke-VmrunProc([string]$argStr, [int]$timeoutMs = 12000) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $vmrun
    $psi.Arguments = $argStr
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $p = [System.Diagnostics.Process]::Start($psi)
    $outT = $p.StandardOutput.ReadToEndAsync()
    $errT = $p.StandardError.ReadToEndAsync()
    $ok = $p.WaitForExit($timeoutMs)
    if (-not $ok) { try { $p.Kill() } catch {} }
    $ec = if ($ok) { $p.ExitCode } else { -99 }
    $outStr = ""; $errStr = ""
    try { $outStr = $outT.GetAwaiter().GetResult() } catch {}
    try { $errStr = $errT.GetAwaiter().GetResult() } catch {}
    try { $p.Dispose() } catch {}
    return [PSCustomObject]@{ ExitCode = $ec; Out = $outStr; Err = $errStr }
}

$listOut = & $vmrun -T ws list 2>&1
$running = @($listOut | Where-Object { $_ -match '(?i)\.vmx$' } | ForEach-Object { ([string]$_).Trim() })
if ($running.Count -eq 0) {
    Write-Output ("PROBE_RESULT|FOUND=0|REASON=NO_RUNNING_VMS|MAC={0}" -f $wantMacHex)
    exit 0
}

$matched = $null
$pcHasExplicitTbVm = $false
foreach ($vmx in $running) {
    $base = [System.IO.Path]::GetFileNameWithoutExtension($vmx)
    $disp = $base
    $macs = New-Object 'System.Collections.Generic.List[string]'
    try {
        $txt = [System.IO.File]::ReadAllText($vmx)
        if ($txt -match '(?m)^displayName\s*=\s*"([^"]+)"') { $disp = $Matches[1].Trim() }
        foreach ($mm in [Regex]::Matches($txt, '(?mi)^ethernet\d+\.(?:generatedAddress|address)\s*=\s*"([^"]+)"')) {
            $hx = Normalize-MacHex $mm.Groups[1].Value
            if ($hx) { $macs.Add($hx) }
        }
    } catch {}

    $vmNumLoop = 0
    if ($disp -match '(?i)\b(?:VM|VMP)\s*(\d+)\b') { $vmNumLoop = [int]$Matches[1] }
    elseif ($base -match '(?i)\b(?:VM|VMP)\s*(\d+)\b') { $vmNumLoop = [int]$Matches[1] }
    elseif ($base -match '(\d+)') { $vmNumLoop = [int]$Matches[1] }
    if (($disp -match '(?i)(^|[\s\-_|])TB\d*($|[\s\-_|])') -or ($base -match '(?i)(^|[\s\-_|])TB\d*($|[\s\-_|])') -or ($vmNumLoop -gt 0 -and ($vmNumLoop % 9 -eq 0))) {
        $pcHasExplicitTbVm = $true
    }

    $hit = $false
    if ($wantMacHex -and $macs.Contains($wantMacHex)) {
        $hit = $true
    } elseif ($wantName -and (-not $wantMacHex) -and ($disp -ieq $wantName -or $base -ieq $wantName)) {
        $hit = $true
    }

    if ($hit -and -not $matched) {
        $matched = [PSCustomObject]@{
            VmxPath     = $vmx
            BaseName    = $base
            DisplayName = $disp
            VmNum       = $vmNumLoop
            MacHex      = if ($wantMacHex) { $wantMacHex } elseif ($macs.Count -gt 0) { $macs[0] } else { "" }
        }
    }
}

if (-not $matched) {
    Write-Output ("PROBE_RESULT|FOUND=0|REASON=MAC_NOT_FOUND|MAC={0}|SCANNED={1}" -f $wantMacHex, $running.Count)
    exit 0
}

$hasTbToken = ($matched.DisplayName -match '(?i)(^|[\s\-_|])TB\d*($|[\s\-_|])') -or ($matched.BaseName -match '(?i)(^|[\s\-_|])TB\d*($|[\s\-_|])')
$isMultiple9 = ($matched.VmNum -gt 0 -and ($matched.VmNum % 9 -eq 0))
$isClearJobNum = (-not $ForceKodeCheck) -and $pcHasExplicitTbVm -and (-not $hasTbToken) -and ($matched.VmNum -gt 0) -and (-not $isMultiple9) -and ($matched.DisplayName -match '(?i)^(?:VM|VMP)\s*\d+\b' -or $matched.BaseName -match '(?i)^(?:VM|VMP)\s*\d+\b')

# Fast exit for clear JOB VMs (zero guest vmrun calls!)
if ($isClearJobNum) {
    Write-Output ("PROBE_RESULT|FOUND=1|ROLE=JOB|MAC={0}|VM={1}|BASE={2}" -f $matched.MacHex, (Clean-Field $matched.DisplayName), (Clean-Field $matched.BaseName))
    exit 0
}

# For TB candidates or ambiguous VM names: read C:\ID\idpw.txt and C:\ root kode folder
$tmpDir = Join-Path $env:TEMP ("probe_tb_" + (Get-Date -Format "yyyyMMdd_HHmmss_fff"))
New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null

$idpwDst = Join-Path $tmpDir "idpw.txt"
$rId = Invoke-VmrunProc "-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$($matched.VmxPath)`" `"C:\ID\idpw.txt`" `"$idpwDst`"" 12000
if ($rId.ExitCode -ne 0 -or -not (Test-Path -LiteralPath $idpwDst)) {
    $rId = Invoke-VmrunProc "-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$($matched.VmxPath)`" `"C:\Users\Administrator\Desktop\idpw.txt`" `"$idpwDst`"" 10000
}

$oldId = ""
$oldPw = ""
$idStatus = "EMPTY"
if (Test-Path -LiteralPath $idpwDst) {
    try {
        foreach ($ln in (Get-Content -LiteralPath $idpwDst -EA SilentlyContinue)) {
            $t = ([string]$ln).Trim()
            if (-not $t) { continue }
            if ($t -match '^(?i)idpb\s*:?\s*(\S+)\s+(\S+)') {
                $oldId = $Matches[1].Trim()
                $oldPw = $Matches[2].Trim()
                $idStatus = "ACTIVE"
                break
            } elseif (-not $oldId -and $t -match '^(?i)id_[A-Za-z]+\s*:?\s*(\S+)(?:\s+(\S+))?') {
                $oldId = $Matches[1].Trim()
                if ($Matches[2]) { $oldPw = $Matches[2].Trim() }
                $idStatus = "NON_ACTIVE"
            }
        }
    } catch {}
}

# Read root C:\ kode folder name cleanly via 1-line bat (avoids cmd /c quote/redirect escaping issues!)
$kodeText = ""
$kodeDst = Join-Path $tmpDir "croot.txt"
$batLocal = Join-Path $tmpDir "_probe_croot.bat"
[System.IO.File]::WriteAllText($batLocal, "@echo off`r`ndir /b C:\ > C:\Windows\Temp\_probe_croot.txt`r`n", [System.Text.Encoding]::ASCII)
$rBat = Invoke-VmrunProc "-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$($matched.VmxPath)`" `"$batLocal`" `"C:\Windows\Temp\_probe_croot.bat`"" 10000
if ($rBat.ExitCode -eq 0) {
    $rDir = Invoke-VmrunProc "-T ws -gu Administrator -gp `"`" runProgramInGuest `"$($matched.VmxPath)`" `"C:\Windows\System32\cmd.exe`" /c C:\Windows\Temp\_probe_croot.bat" 12000
    if ($rDir.ExitCode -eq 0) {
        $rCp = Invoke-VmrunProc "-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"$($matched.VmxPath)`" `"C:\Windows\Temp\_probe_croot.txt`" `"$kodeDst`"" 10000
        if ($rCp.ExitCode -eq 0 -and (Test-Path -LiteralPath $kodeDst)) {
            try {
                $lines = @(Get-Content -LiteralPath $kodeDst -EA SilentlyContinue)
                foreach ($l in $lines) {
                    $c = ([string]$l).Trim()
                    if ($c -match '(?i)\b(BUNDIR|GB|IVOS|JASLOG|MASMED|TUTOR|TB1|TB2|JOB|PUBLIC|TRAINING|BEGINNER|CLAN)\b') {
                        if ($c.Length -ge 8) { $kodeText = $c; break }
                    }
                }
            } catch {}
        }
    }
}

try { Remove-Item -LiteralPath $tmpDir -Recurse -Force -EA SilentlyContinue } catch {}

$kodeIsTb = ($kodeText -match '(?i)\bTB\d*\b')
$kodeIsJob = ($kodeText -match '(?i)\bJOB\b') -and (-not $kodeIsTb)
$finalRole = if ($kodeIsTb) { "TB" } elseif ($kodeIsJob) { "JOB" } elseif ($hasTbToken -or $isMultiple9) { "TB" } else { "JOB" }

if ($finalRole -ne "TB") {
    Write-Output ("PROBE_RESULT|FOUND=1|ROLE=JOB|MAC={0}|VM={1}|BASE={2}|KODE={3}" -f $matched.MacHex, (Clean-Field $matched.DisplayName), (Clean-Field $matched.BaseName), (Clean-Field $kodeText))
    exit 0
}

$server = "public"
if ($kodeText -match '(?i)\btraining\b') { $server = "training" }
elseif ($kodeText -match '(?i)\bbeginner\b') { $server = "beginner" }
elseif ($kodeText -match '(?i)\bclan\b') { $server = "clan" }
elseif ($kodeText -match '(?i)\bpublic\b') { $server = "public" }
elseif ($kodeText -match '(?i)\bexpert\b') { $server = "expert" }

$stage = ""
if ($server -eq "training" -or $kodeText -match '(?i)\bLIMIT\s+V2') { $stage = "V2" }
elseif ($server -eq "beginner" -or $kodeText -match '(?i)\bLIMIT\s+D1') { $stage = "D1" }
elseif ($server -eq "clan") { $stage = "CLAN" }
elseif ($kodeText -match '(?i)\bLIMIT\s+M1') { $stage = "M1" }
elseif ($kodeText -match '(?i)\bLIMIT\s+(?:M35|B1)') { $stage = "B1" }

Write-Output ("PROBE_RESULT|FOUND=1|ROLE=TB|MAC={0}|VM={1}|BASE={2}|OLD_ID={3}|OLD_PW={4}|ID_STATUS={5}|SERVER={6}|STAGE={7}|KODE={8}" -f `
    $matched.MacHex, `
    (Clean-Field $matched.DisplayName), `
    (Clean-Field $matched.BaseName), `
    (Clean-Field $oldId), `
    (Clean-Field $oldPw), `
    $idStatus, `
    $server, `
    $stage, `
    (Clean-Field $kodeText))
exit 0
