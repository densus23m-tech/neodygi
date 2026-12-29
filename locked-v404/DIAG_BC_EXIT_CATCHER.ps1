# ============================================================================
# DIAG_BC_EXIT_CATCHER.ps1 — 20-second HOST-ONLY READ-ONLY BC.log watcher
# Polls C:\Zepetto\PointBlank ID\BC.log every 150ms for 25s (since 29 VMs exit
# every ~4.5m = ~1 exit every 9s!) and dumps the FULL non-redundant log of up to
# 3 sessions that hit MsgBox / GotoNextStage(Exit) / Disconnect / Error!
# Also checks CrashTrace.log & CB logs in C:\Zepetto!
# ============================================================================
$ErrorActionPreference = 'SilentlyContinue'
$pbDir = "C:\Zepetto\PointBlank ID"
$bcPath = Join-Path $pbDir "BC.log"

Write-Output "=== DIAG_BC_EXIT_CATCHER | HOST=$env:COMPUTERNAME | $(Get-Date -Format 'HH:mm:ss') ==="

# 1. Check any CB / CheatBlocker / ZLauncher logs in C:\Zepetto
Write-Output "`n--- [1] RECENT LOGS IN C:\Zepetto ---"
Get-ChildItem "C:\Zepetto" -Recurse -File -Include "*.log","*.txt","*.err","*.dmp" |
    Where-Object { $_.LastWriteTime -gt (Get-Date).AddHours(-12) } |
    Sort-Object LastWriteTime -Descending | Select-Object -First 20 |
    ForEach-Object { Write-Output ("  {0} | {1}B | {2}" -f $_.FullName, $_.Length, $_.LastWriteTime.ToString('HH:mm:ss')) }

# Check Z-Launcher latest log tail if any
$zLog = Get-ChildItem "C:\Zepetto\Z-Launcher(ID)" -Recurse -File -Include "*.log","*.txt" | Sort-Object LastWriteTime -Descending | Select-Object -First 1
if ($zLog) {
    Write-Output "`n[ZLauncher log: $($zLog.FullName) tail 12]:"
    Get-Content $zLog.FullName -Tail 12 | ForEach-Object { Write-Output "  $_" }
}

# 2. Poll BC.log every 150ms for 25s to catch Exit / MsgBox / Disconnect / Error BEFORE another VM overwrites it!
Write-Output "`n--- [2] POLLING BC.LOG FOR 25 SECONDS (150ms interval) ---"
$caughtCount = 0
$seenKeys = @{}
$sw = [System.Diagnostics.Stopwatch]::StartNew()
while ($sw.Elapsed.TotalSeconds -lt 25 -and $caughtCount -lt 3) {
    try {
        # Open with FileShare.ReadWrite so we never block PointBlank.exe!
        $fs = [System.IO.File]::Open($bcPath, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
        $sr = New-Object System.IO.StreamReader($fs)
        $txt = $sr.ReadToEnd()
        $sr.Close(); $fs.Close()
        if ($txt -and ($txt -match 'GotoNextStage\(\s*Exit|CMsgBox|Disconnect|ForceExit|Terminate|Hack|Illegal|Abuse|Kick|Timeout|GiveUp|AuthFail|ErrCode|Error\(|MsgBox')) {
            $lines = @($txt -split "`r?`n")
            $clean = @($lines | Where-Object {
                $_.Trim() -ne '' -and
                $_ -notmatch 'PrintErrorMessage_RedundantResourceFile|is newer and shall be selected|\[LogFileMD5\]|\[_PrivateFontFullyCollides\]'
            })
            $sig = ($clean | Select-Object -Last 3) -join '|'
            if ($clean.Count -ge 2 -and -not $seenKeys.ContainsKey($sig)) {
                $seenKeys[$sig] = $true
                $caughtCount++
                Write-Output "`n>>> CATCH #$caughtCount @ $([math]::Round($sw.Elapsed.TotalSeconds,1))s (totalLines=$($lines.Count), clean=$($clean.Count)) <<<"
                $clean | Select-Object -Last 60 | ForEach-Object { Write-Output "  $_" }
            }
        }
    } catch {}
    Start-Sleep -Milliseconds 150
}
Write-Output "`nCaught $caughtCount exit/error BC.log snapshots in $([math]::Round($sw.Elapsed.TotalSeconds,1))s."
Write-Output "=== DIAG_BC_EXIT_CATCHER DONE ==="
