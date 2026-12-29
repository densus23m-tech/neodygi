# ============================================================================
# DIAG_JASLOG1_DEEP.ps1 — 100% READ-ONLY deep guest & host audit for PC JASLOG 1
# ============================================================================
$ErrorActionPreference = 'SilentlyContinue'
$ProgressPreference = 'SilentlyContinue'

$vmrun = "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe"
$tmpRoot = "C:\Windows\Temp\diag_jaslog1"
if (Test-Path $tmpRoot) { Remove-Item $tmpRoot -Recurse -Force }
New-Item -ItemType Directory -Path $tmpRoot -Force | Out-Null

function Run-Vmrun([string]$argStr, [int]$timeoutMs = 15000) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $vmrun
    $psi.Arguments = $argStr
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.CreateNoWindow = $true
    $p = New-Object System.Diagnostics.Process
    $p.StartInfo = $psi
    $p.Start() | Out-Null
    if (-not $p.WaitForExit($timeoutMs)) {
        try { $p.Kill() } catch {}
        return @{ Exit = -1; Out = "TIMEOUT" }
    }
    $out = $p.StandardOutput.ReadToEnd() + $p.StandardError.ReadToEnd()
    return @{ Exit = $p.ExitCode; Out = $out.Trim() }
}

function Mask-Creds([string]$s) {
    # Mask password in lines like "user pass" or "user:pass" or "user|pass" inside idpb
    if ($s -match '^\s*([A-Za-z0-9_.\-]+)\s*[:|\s]\s*\S+(.*)$') {
        return "$($Matches[1]) [MASKED]$($Matches[2])"
    }
    return $s
}

Write-Output "======================================================================"
Write-Output "  DIAG_JASLOG1_DEEP | $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')"
Write-Output "======================================================================"

# 1. Host NIC Advanced Properties
Write-Output "`n--- [1] HOST ETHERNET ADVANCED PROPERTIES ---"
$nic = Get-NetAdapter -Name 'Ethernet'
if ($nic) {
    Write-Output "NIC: $($nic.Name) | $($nic.InterfaceDescription) | Status=$($nic.Status) | Speed=$($nic.LinkSpeed)"
    Get-NetAdapterAdvancedProperty -Name 'Ethernet' | Where-Object { $_.RegistryKeyword -match 'EEE|Green|Power|Speed|Interrupt|Flow|Energy' } | ForEach-Object {
        Write-Output ("  {0,-32} ({1,-28}) = {2}" -f $_.DisplayName, $_.RegistryKeyword, $_.DisplayValue)
    }
}

# 2. Host bridge.log non-heartbeat/DC lines since 10:40
Write-Output "`n--- [2] HOST BRIDGE.LOG KEY EVENTS (2026-12-29 10:40-now) ---"
$bLog = "C:\Users\Administrator\Documents\VMwareBot\Host\bridge.log"
if (Test-Path $bLog) {
    $lines = Get-Content $bLog -ErrorAction SilentlyContinue
    Write-Output "bridge.log total lines: $($lines.Count)"
    $interesting = $lines | Where-Object {
        $_ -notmatch 'Heartbeat OK|DC Telemetry terkirim|\[PING\]' -and
        $_ -match '2026-12-29 (10:4|10:5|11:|12:|13:|14:|15:|16:|17:|18:|19:|20:|21:|22:|23:)'
    }
    Write-Output "Non-heartbeat/DC lines since 10:40: $($interesting.Count)"
    $interesting | Select-Object -Last 65 | ForEach-Object { Write-Output "  $_" }
}

# 3. Host PB folder & Crash logs
Write-Output "`n--- [3] HOST PB FOLDER & CRASH LOGS ---"
$pbDir = "C:\Zepetto\PointBlank ID"
if (Test-Path $pbDir) {
    Get-ChildItem $pbDir -File | Where-Object { $_.Name -match 'BC\.log|Crash|Error|dmp|PointBlank\.exe|zFileList|PBConfig|lwsi' } |
        Sort-Object LastWriteTime -Descending | Select-Object -First 15 |
        ForEach-Object { Write-Output ("  {0,-35} {1,10}B  {2}" -f $_.Name, $_.Length, $_.LastWriteTime.ToString('yyyy-MM-dd HH:mm:ss')) }
    $bcLog = Join-Path $pbDir "BC.log"
    if (Test-Path $bcLog) {
        Write-Output "  [BC.log errors/asserts/disconnects (last 15)]:"
        Select-String -Path $bcLog -Pattern 'error|fail|crash|assert|disconnect|terminate|hack|illegal|ban|close|exit|invalid|limit|0x' -CaseSensitive:$false |
            Select-Object -Last 15 | ForEach-Object { Write-Output "    $($_.Line)" }
    }
}

# 4. List all running VMs
$listRes = Run-Vmrun "list" 15000
$vmxList = @($listRes.Out -split "`r?`n" | Where-Object { $_ -match '\.vmx$' })
Write-Output "`n--- [4] RUNNING VMX COUNT: $($vmxList.Count) ---"

# Probe VM 1 structure
$vm1 = $vmxList | Where-Object { (Split-Path (Split-Path $_ -Parent) -Leaf) -eq 'VM 1' } | Select-Object -First 1
if (-not $vm1) { $vm1 = $vmxList[0] }
$probeOut = Join-Path $tmpRoot "probe_vm1.txt"
$r1 = Run-Vmrun ("-T ws -gu Administrator -gp `"`" runProgramInGuest `"{0}`" `"C:\Windows\System32\cmd.exe`" /c `"dir C:\ /b > C:\probe.txt & echo ===DESKTOP=== >> C:\probe.txt & dir `"C:\Users\Administrator\Desktop`" /b >> C:\probe.txt & echo ===VMWAREBOT=== >> C:\probe.txt & dir `"C:\VMwareBot`" /b >> C:\probe.txt`"" -f $vm1) 20000
$r2 = Run-Vmrun ("-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"{0}`" `"C:\probe.txt`" `"{1}`"" -f $vm1, $probeOut) 15000
Write-Output "`n[PROBE VM 1] runExit=$($r1.Exit) copyExit=$($r2.Exit)"
if (Test-Path $probeOut) {
    Get-Content $probeOut | Select-Object -First 60 | ForEach-Object { Write-Output "  $_" }
}

# 5. Deep inspect sample anomaly VMs: VM 2 (dialog), VM 3 (bare desktop), VM 11 & VM 15 (white notepad!), VM 9 (TB 1), VM 18 (TB 2)
Write-Output "`n--- [5] INSPECT SAMPLE VMs (VM 1, VM 2, VM 3, VM 11, VM 15, VM 9, VM 18) ---"
$sampleNames = @('VM 1', 'VM 2', 'VM 3', 'VM 11', 'VM 15', 'VM 9', 'VM 18')
foreach ($sn in $sampleNames) {
    $vmx = $vmxList | Where-Object { (Split-Path (Split-Path $_ -Parent) -Leaf) -eq $sn } | Select-Object -First 1
    if (-not $vmx) { continue }
    $safe = $sn -replace '\s+', '_'
    $outFile = Join-Path $tmpRoot "inspect_$safe.txt"
    $cmd = "echo ===WINDOWS=== > C:\insp.txt & tasklist /v /fo csv >> C:\insp.txt & echo ===WMIC=== >> C:\insp.txt & wmic process where `"name='notepad.exe' or name='PointBlank.exe' or name='ZLauncher.exe'`" get Name,ProcessId,CommandLine >> C:\insp.txt"
    $ra = Run-Vmrun ("-T ws -gu Administrator -gp `"`" runProgramInGuest `"{0}`" `"C:\Windows\System32\cmd.exe`" /c `"{1}`"" -f $vmx, $cmd) 20000
    $rb = Run-Vmrun ("-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"{0}`" `"C:\insp.txt`" `"{1}`"" -f $vmx, $outFile) 15000
    Write-Output "`n=== SAMPLE $sn (run=$($ra.Exit) copy=$($rb.Exit)) ==="
    if (Test-Path $outFile) {
        $rawLines = Get-Content $outFile
        foreach ($l in $rawLines) {
            if ($l -match '===|notepad|PointBlank|ZLauncher|Macro|AutoHotkey|GB|VMQueue|Crash|Error|cmd\.exe' -or ($l -match '^"[^"]+","[^"]+","Console"' -and $l -notmatch '"N/A"$')) {
                Write-Output "  $l"
            }
        }
    }
    # Also inspect C:\*.txt (masking idpb) and C:\VMwareBot\config*
    $fListLocal = Join-Path $tmpRoot "flist_$safe.txt"
    Run-Vmrun ("-T ws -gu Administrator -gp `"`" runProgramInGuest `"{0}`" `"C:\Windows\System32\cmd.exe`" /c `"dir /b C:\*.txt > C:\flist.txt`"" -f $vmx) 10000 | Out-Null
    Run-Vmrun ("-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"{0}`" `"C:\flist.txt`" `"{1}`"" -f $vmx, $fListLocal) 10000 | Out-Null
    if (Test-Path $fListLocal) {
        $txts = Get-Content $fListLocal | Where-Object { $_ -and $_ -notmatch '^(LogPB|probe|insp|flist|kchk)\.txt$' }
        foreach ($tf in $txts) {
            $locTf = Join-Path $tmpRoot ("${safe}_" + ($tf -replace '[^A-Za-z0-9._-]','_'))
            Run-Vmrun ("-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"{0}`" `"C:\$tf`" `"{1}`"" -f $vmx, $locTf) 10000 | Out-Null
            if (Test-Path $locTf) {
                $cLines = @(Get-Content $locTf)
                $preview = ($cLines | Select-Object -First 4 | ForEach-Object {
                    if ($tf -match 'idpb|akun|id\.txt|pass') { Mask-Creds $_ } else { $_ }
                }) -join ' || '
                Write-Output "  [C:\$tf] ($($cLines.Count) lines): $preview"
            }
        }
    }
}

# 6. Check LogPB.txt & agent.log around 13:30-15:30 on VM 1 and VM 17 (EXACT onset of DC explosion!)
Write-Output "`n--- [6] VM 1 & VM 17 LogPB.txt + agent.log TRANSITION (13:30-15:30) ---"
foreach ($sn in @('VM 1', 'VM 17')) {
    $vmx = $vmxList | Where-Object { (Split-Path (Split-Path $_ -Parent) -Leaf) -eq $sn } | Select-Object -First 1
    if (-not $vmx) { continue }
    $safe = $sn -replace '\s+', '_'
    $lpLocal = Join-Path $tmpRoot "LogPB_$safe.txt"
    $agLocal = Join-Path $tmpRoot "agent_$safe.txt"
    Run-Vmrun ("-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"{0}`" `"C:\LogPB.txt`" `"{1}`"" -f $vmx, $lpLocal) 15000 | Out-Null
    Run-Vmrun ("-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"{0}`" `"C:\VMwareBot\agent.log`" `"{1}`"" -f $vmx, $agLocal) 15000 | Out-Null
    Write-Output "=== $sn LogPB.txt ==="
    if (Test-Path $lpLocal) {
        $lpLines = Get-Content $lpLocal
        Write-Output "  Total lines: $($lpLines.Count)"
        Write-Output "  [Lines 10:45-15:30]:"
        $lpLines | Where-Object { $_ -match '29 Desember 2026 \| (10:4|10:5|11:|12:|13:|14:|15:0|15:1)' } | Select-Object -Last 45 | ForEach-Object { Write-Output "    $_" }
        Write-Output "  [Unique event types in LogPB]:"
        $lpLines | ForEach-Object {
            if ($_ -match '\|\s*\d\d:\d\d:\d\d\s*\|\s*(.+)$') {
                $ev = $Matches[1].Trim()
                if ($ev -match '^id_Login:') { 'id_Login' } else { $ev }
            }
        } | Group-Object | Sort-Object Count -Descending | Select-Object -First 15 | ForEach-Object {
            Write-Output ("    {0,5}x  {1}" -f $_.Count, $_.Name)
        }
    }
    if (Test-Path $agLocal) {
        Write-Output "=== $sn agent.log (10:45-15:30) ==="
        Get-Content $agLocal | Where-Object { $_ -match '2026-12-29 (10:4|10:5|11:|12:|13:|14:|15:0)' } | Select-Object -First 40 | ForEach-Object { Write-Output "    $_" }
    }
}

# 7. Fast audit of ALL 36 VMs: live Kode file + PB/Notepad running status
Write-Output "`n--- [7] ALL 36 VMs LIVE KODE + PB/NOTEPAD STATUS ---"
$sortedVmx = $vmxList | Sort-Object {
    $n = Split-Path (Split-Path $_ -Parent) -Leaf
    if ($n -match '(\d+)') { [int]$Matches[1] } else { 999 }
}
foreach ($vmx in $sortedVmx) {
    $vname = Split-Path (Split-Path $vmx -Parent) -Leaf
    $safe = $vname -replace '\s+', '_'
    $kOut = Join-Path $tmpRoot "k_$safe.txt"
    $cmd = "echo VM=$vname > C:\kchk.txt & for %f in (C:\*kode*.txt C:\*Kode*.txt C:\*KODE*.txt) do (if exist `"%f`" (echo KFILE=%f >> C:\kchk.txt & type `"%f`" >> C:\kchk.txt & echo. >> C:\kchk.txt)) & tasklist /nh /fi `"imagename eq PointBlank.exe`" | find /i `"PointBlank`" >nul && echo PB=ON >> C:\kchk.txt || echo PB=OFF >> C:\kchk.txt & tasklist /nh /fi `"imagename eq notepad.exe`" | find /i `"notepad`" >nul && echo NP=ON >> C:\kchk.txt || echo NP=OFF >> C:\kchk.txt"
    Run-Vmrun ("-T ws -gu Administrator -gp `"`" runProgramInGuest `"{0}`" `"C:\Windows\System32\cmd.exe`" /c `"{1}`"" -f $vmx, $cmd) 12000 | Out-Null
    $rc = Run-Vmrun ("-T ws -gu Administrator -gp `"`" copyFileFromGuestToHost `"{0}`" `"C:\kchk.txt`" `"{1}`"" -f $vmx, $kOut) 10000
    if (Test-Path $kOut) {
        $txt = ((Get-Content $kOut) | Where-Object { $_.Trim() -ne '' }) -join ' | '
        Write-Output "  $txt"
    } else {
        Write-Output "  VM=$vname | ERR=$($rc.Out)"
    }
}

Remove-Item $tmpRoot -Recurse -Force -ErrorAction SilentlyContinue
Write-Output "`n=== DIAG_JASLOG1_DEEP DONE @ $(Get-Date -Format 'HH:mm:ss') ==="
