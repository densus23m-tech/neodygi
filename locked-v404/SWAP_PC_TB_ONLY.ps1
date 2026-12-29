<#
.SYNOPSIS
    SWAP_PC_TB_ONLY.ps1 v2.0 — Ganti ID/PW KHUSUS VM TB (Tumbal) saja tanpa menyentuh VM JOB & TANPA memutus thumbnail!
    - Tidak menyimpan password di script (diterima via -TbPairsB64 saat runtime).
    - Tulis C:\ID\idpw.txt & C:\ID\idpw.last_backup.txt via Native VBScript + vmrun (verifikasi baca balik!).
    - ANTI-LAYAR GELAP / ANTI-EXCLUSIVE-LOCK (v2.0):
      Memakai IN-GUEST REBOOT (vmrun reset soft / shutdown /r) di dalam proses vmware-vmx.exe yang SAMA!
      TIDAK PERNAH stop/hapus .lck/start nogui saat vmware.exe terbuka -> 0% thumbnail abu-abu/gelap,
      0% error "Failed to get exclusive lock", 0% sentuh 32 VM JOB!
#>
param(
    [Parameter(Mandatory = $true)]
    [string]$TbPairsB64,
    [switch]$NoRestart
)

$ErrorActionPreference = "Continue"
function Log([string]$m) { [Console]::WriteLine("[" + (Get-Date -Format "HH:mm:ss") + "] " + $m) }

$vmrun = @(
    "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe",
    "C:\Program Files\VMware\VMware Workstation\vmrun.exe"
) | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
if (-not $vmrun) { Log "[ERROR] vmrun.exe tidak ditemukan!"; exit 1 }

try {
    $jsonStr = [System.Text.Encoding]::UTF8.GetString([System.Convert]::FromBase64String($TbPairsB64))
    $rawParsed = ConvertFrom-Json -InputObject $jsonStr
    if ($rawParsed -is [System.Array]) { $pairs = $rawParsed } else { $pairs = @($rawParsed) }
} catch {
    Log ("[ERROR] Gagal decode TbPairsB64: " + $_.Exception.Message)
    exit 1
}
if ($pairs.Count -eq 0) { Log "[ERROR] Daftar TB kosong!"; exit 1 }

# 1. Kumpulkan seluruh VM yang sedang berjalan + petakan nomor slot (9, 18, 27, 36)
$runningBySlot = @{}
$runningAll = @()
foreach ($p in @(Get-CimInstance Win32_Process -Filter "Name='vmware-vmx.exe' OR Name='vmware-vmx-debug.exe'" -EA SilentlyContinue)) {
    $cl = [string]$p.CommandLine
    $m = [regex]::Match($cl, '"?([A-Za-z]:\\[^"\r\n]+?\.vmx)"?', 'IgnoreCase')
    if (-not $m.Success) { continue }
    $vp = [System.IO.Path]::GetFullPath($m.Groups[1].Value)
    $runningAll += $vp
    $bn = [System.IO.Path]::GetFileNameWithoutExtension($vp)
    $dn = Split-Path -Leaf (Split-Path -Parent $vp)
    $slot = 0
    if ($bn -match '(\d+)') { $slot = [int]$Matches[1] }
    elseif ($dn -match '(\d+)') { $slot = [int]$Matches[1] }
    $mac = ""
    try {
        foreach ($ln in [System.IO.File]::ReadAllLines($vp)) {
            if ($ln -match '^\s*ethernet0\.(?:generatedAddress|address)\s*=\s*"([0-9A-Fa-f:\-]{12,17})"') {
                $mac = ($Matches[1] -replace '[:\-]', '').ToUpperInvariant(); break
            }
        }
    } catch {}
    if ($slot -gt 0 -and (-not $runningBySlot.ContainsKey($slot))) {
        $runningBySlot[$slot] = [PSCustomObject]@{ Slot = $slot; VmxPath = $vp; BaseName = $bn; Mac = $mac }
    }
}

Log "======================================================================"
Log ("  SWAP_PC_TB_ONLY v1.0 | Total VM Hidup=$($runningAll.Count) | Target TB=$($pairs.Count) VM")
Log "======================================================================"

$docsDir  = [Environment]::GetFolderPath("MyDocuments")
$batchDir = Join-Path $docsDir "VMwareBot\queue\batches"
$tmpWork  = Join-Path ([System.IO.Path]::GetFullPath($env:TEMP)) ("pb_swap_tb_" + (Get-Date -Format "yyyyMMdd_HHmmss"))
New-Item -ItemType Directory -Path $tmpWork -Force | Out-Null

$hostVbs = Join-Path $tmpWork "pb_swap_tb.vbs"
$vbsTxt = @'
On Error Resume Next
Dim fso, sh, args, expectedId, tsIn, tsOut, srcText, verifyTxt, wOk, wTry, f, sf, staleFlags
Set fso = CreateObject("Scripting.FileSystemObject")
Set sh  = CreateObject("WScript.Shell")
Set args = WScript.Arguments
expectedId = ""
If args.Count >= 1 Then expectedId = Trim(args(0))

If Not fso.FolderExists("C:\ID") Then fso.CreateFolder("C:\ID")
If Not fso.FolderExists("C:\VMQueueAgent") Then fso.CreateFolder("C:\VMQueueAgent")

sh.Run "taskkill /F /IM MacroRecorder.exe /IM MacroRecorder64.exe /IM notepad.exe /IM PointBlank.exe /IM PBlackout.exe /IM ZLauncher.exe /T", 0, True
WScript.Sleep 400

staleFlags = Array("C:\Ssc\iDPwErr", "C:\Ssc\DEL", "C:\Ssc\RDNT", "C:\Ssc\NON", "C:\Ssc\MINPOIN")
For Each sf In staleFlags
  If fso.FileExists(sf) Then
    Err.Clear
    fso.DeleteFile sf, True
  End If
Next

If Not fso.FileExists("C:\Windows\Temp\_swap_tb_idpw.txt") Then WScript.Quit 11
Set tsIn = fso.OpenTextFile("C:\Windows\Temp\_swap_tb_idpw.txt", 1)
srcText = ""
If Not tsIn.AtEndOfStream Then srcText = tsIn.ReadAll
tsIn.Close
If Trim(Replace(Replace(srcText, vbCr, ""), vbLf, "")) = "" Then WScript.Quit 12

If fso.FileExists("C:\ID\idpw.txt") Then
  Set f = fso.GetFile("C:\ID\idpw.txt")
  If (f.Attributes And 7) <> 0 Then f.Attributes = 0
  fso.CopyFile "C:\ID\idpw.txt", "C:\ID\idpw.pre_swap_tb.bak", True
End If
If fso.FileExists("C:\ID\idpw.last_backup.txt") Then
  Set f = fso.GetFile("C:\ID\idpw.last_backup.txt")
  If (f.Attributes And 7) <> 0 Then f.Attributes = 0
End If

wOk = False
For wTry = 1 To 3
  Err.Clear
  Set tsOut = fso.CreateTextFile("C:\ID\idpw.txt", True)
  tsOut.Write srcText
  tsOut.Close
  If Err.Number = 0 And fso.FileExists("C:\ID\idpw.txt") Then
    Set tsIn = fso.OpenTextFile("C:\ID\idpw.txt", 1)
    verifyTxt = ""
    If Not tsIn.AtEndOfStream Then verifyTxt = tsIn.ReadAll
    tsIn.Close
    If Len(Trim(verifyTxt)) > 0 And (expectedId = "" Or InStr(1, LCase(verifyTxt), LCase(expectedId), 1) > 0) Then
      wOk = True
      Exit For
    End If
  End If
  WScript.Sleep 400
Next

If Not wOk Then WScript.Quit 13

Set tsOut = fso.CreateTextFile("C:\ID\idpw.last_backup.txt", True)
tsOut.Write srcText
tsOut.Close
fso.DeleteFile "C:\Windows\Temp\_swap_tb_idpw.txt", True
WScript.Quit 0
'@
[System.IO.File]::WriteAllText($hostVbs, $vbsTxt, [System.Text.Encoding]::Default)

function Invoke-Vmrun([string]$argsStr, [int]$timeoutMs = 25000) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $vmrun
    $psi.Arguments = $argsStr
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $pr = [System.Diagnostics.Process]::Start($psi)
    $tO = $pr.StandardOutput.ReadToEndAsync(); $tE = $pr.StandardError.ReadToEndAsync()
    $ex = $pr.WaitForExit($timeoutMs)
    if (-not $ex) { try { $pr.Kill() } catch {} }
    $out = if ($ex) { try { (($tO.GetAwaiter().GetResult()) + " " + ($tE.GetAwaiter().GetResult())).Trim() } catch { "" } } else { "TIMEOUT_${timeoutMs}ms" }
    $ec = if ($ex) { $pr.ExitCode } else { -99 }
    try { $pr.Dispose() } catch {}
    return [PSCustomObject]@{ ExitCode = $ec; Output = $out }
}

$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
$swappedVms = @()
$failCount = 0

foreach ($item in $pairs) {
    $slot = [int]$item.vmNum
    $newId = ([string]$item.id).Trim()
    $newPw = ([string]$item.pw).Trim()
    if (-not $runningBySlot.ContainsKey($slot)) {
        Log "  [FAIL] Slot VM $slot tidak ditemukan sedang berjalan!"
        $failCount++
        continue
    }
    $vm = $runningBySlot[$slot]
    $idFile = Join-Path $tmpWork ("idpw_vm" + $slot + ".txt")
    $lineContent = "idpb:`t$newId`t$newPw`r`n"
    [System.IO.File]::WriteAllText($idFile, $lineContent, $utf8NoBom)

    Log ("[1/2] Menulis TB baru Room $($item.room) -> VM $slot ($($vm.BaseName)) : $newId ...")
    $r1 = Invoke-Vmrun "-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$($vm.VmxPath)`" `"$hostVbs`" `"C:\Windows\Temp\_pb_swap_tb.vbs`"" 20000
    if ($r1.ExitCode -ne 0) {
        Log "      [FAIL] Copy VBS gagal (EC=$($r1.ExitCode)): $($r1.Output)"
        $failCount++; continue
    }
    $r2 = Invoke-Vmrun "-T ws -gu Administrator -gp `"`" copyFileFromHostToGuest `"$($vm.VmxPath)`" `"$idFile`" `"C:\Windows\Temp\_swap_tb_idpw.txt`"" 20000
    if ($r2.ExitCode -ne 0) {
        Log "      [FAIL] Copy idpw gagal (EC=$($r2.ExitCode)): $($r2.Output)"
        $failCount++; continue
    }
    $r3 = Invoke-Vmrun "-T ws -gu Administrator -gp `"`" runProgramInGuest `"$($vm.VmxPath)`" `"C:\Windows\System32\cscript.exe`" //nologo `"C:\Windows\Temp\_pb_swap_tb.vbs`" `"$newId`"" 25000
    if ($r3.ExitCode -ne 0) {
        Log "      [FAIL] Exec VBS gagal (EC=$($r3.ExitCode)): $($r3.Output)"
        $failCount++; continue
    }

    # Hapus stale .batch jika ada
    if ($vm.Mac -and (Test-Path -LiteralPath $batchDir)) {
        $staleB = Join-Path $batchDir ("MAC_" + $vm.Mac + ".batch")
        if (Test-Path -LiteralPath $staleB) { Remove-Item -LiteralPath $staleB -Force -EA SilentlyContinue }
    }
    Log "      [OK] C:\ID\idpw.txt terverifikasi ditulis & dibaca balik ($newId)!"
    $swappedVms += [PSCustomObject]@{ Slot = $slot; Room = $item.room; VmxPath = $vm.VmxPath; NewId = $newId }
}

if (-not $NoRestart -and $swappedVms.Count -gt 0) {
    Log ("[2/2] IN-GUEST REBOOT KHUSUS $($swappedVms.Count) VM TB (proses vmware-vmx.exe tetap hidup -> 0% layar gelap/exclusive lock, 0% sentuh VM JOB)...")
    foreach ($sv in $swappedVms) {
        # Prioritas 1: vmrun reset soft (reboot Windows di dalam proses vmware-vmx.exe yang SAMA -> MKS thumbnail tetap LIVE!)
        $rr = Invoke-Vmrun "-T ws reset `"$($sv.VmxPath)`" soft" 30000
        if ($rr.ExitCode -eq 0) {
            Log "      [REBOOT OK] VM $($sv.Slot) ($($sv.NewId)) -> in-guest reset soft sukses (thumbnail tetap live!)"
        } else {
            # Fallback aman: perintah reboot langsung di dalam guest Windows (tetap di proses vmware-vmx.exe yang SAMA!)
            Log "      [FALLBACK] reset soft EC=$($rr.ExitCode) -> kirim shutdown /r /t 1 /f ke dalam guest VM $($sv.Slot)..."
            $rg = Invoke-Vmrun "-T ws -gu Administrator -gp `"`" runProgramInGuest `"$($sv.VmxPath)`" `"C:\Windows\System32\shutdown.exe`" /r /t 1 /f" 20000
            Log "      [REBOOT GUEST] VM $($sv.Slot) ($($sv.NewId)) -> EC=$($rg.ExitCode) $($rg.Output)"
        }
        Start-Sleep -Seconds 2
    }
}

Start-Sleep -Seconds 3
$finalVmxCnt = @(Get-Process -Name "vmware-vmx" -EA SilentlyContinue).Count
$finalGuiCnt = @(Get-Process -Name "vmware" -EA SilentlyContinue).Count
try { Remove-Item -LiteralPath $tmpWork -Recurse -Force -EA SilentlyContinue } catch {}

Log "======================================================================"
Log ("  SELESAI SWAP TB: Sukses=$($swappedVms.Count)/$($pairs.Count) | Gagal=$failCount | Total VM Hidup=$finalVmxCnt | GUI=$finalGuiCnt")
Log "======================================================================"
if ($failCount -gt 0) { exit 1 }
exit 0
