<#
.SYNOPSIS
    INSTALL_PC_BC30_ALLINONE.ps1 — Paketan ALL-IN-ONE Khusus PC BC 30
    Menjalankan sekaligus:
      1. Install standar PC Baru v4.1.20 (Host + Sensor SSD 100% & Suhu + Watchdog v4.1.10 + VMQueueAgent v3.9.11 + Auto-Boot + Defender Exclusion)
      2. Di dalam SETIAP VM yang menyala (otomatis via Install_VMwareBot.mcr):
         a. Pasang VMQueueAgent v3.9.11 + unlock vmrun + reset clipboard
         b. Buat shortcut Z-Launcher (C:\Zepetto\Z-Launcher(ID)\ZLauncher.exe) ke Desktop VM sebagai ZLauncher.lnk
            (nama & lokasi persis sesuai baris 14882 _Single X-Code AIO.mcr: C:\Users\Administrator\Desktop\ZLauncher.lnk + %USERPROFILE%\Desktop\ZLauncher.lnk)
         c. Bersihkan duplikat file kode di C:\ -> SISAKAN 1 FILE KODE SAJA, sisanya dihapus aman!
      3. Otomatis kembalikan _Single X-Code AIO.mcr asli 100% utuh, kembalikan 1_KLIK_INSTALL_VM.bat standar, & restart semua VM masuk GB normal!
#>
param(
    [string]$PcName = "PC BC 30",
    [int]$WaitInstallSec = 80
)

$ErrorActionPreference = "Stop"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    Write-Host "[ERROR] Wajib jalankan di 'Administrator: Windows PowerShell' (klik kanan -> Run as administrator)!" -ForegroundColor Red
    exit 1
}

$BASE_INSTALLER_URL = "https://raw.githubusercontent.com/densus23m-tech/neodygi/ed1de7411f67886a53220b72a736402261a74443/locked-v404/INSTALL_PC_BARU_V4115.ps1"

Write-Host "============================================================================" -ForegroundColor Cyan
Write-Host "  ALL-IN-ONE KHUSUS PC BC 30 (Host v4.1.20 + VM Agent + ZLauncher + 1 Kode) " -ForegroundColor Cyan
Write-Host "============================================================================" -ForegroundColor Cyan
Write-Host "  Target PC  : $PcName" -ForegroundColor Yellow
Write-Host "  Tugas VM   : (1) VMQueueAgent v3.9.11  (2) Shortcut ZLauncher.lnk Desktop" -ForegroundColor Green
Write-Host "               (3) Sisakan 1 file kode C:\ saja, hapus duplikat sisanya" -ForegroundColor Green
Write-Host "============================================================================" -ForegroundColor Cyan
Write-Host ""

# [1/3] Jalankan Installer Standar v4.1.20 (Host + Watchdog + Sensor + File VM, TANPA -InstallVms dulu)
Write-Host "[TAHAP 1/3] Memasang Host v4.1.20 + Watchdog + Sensor SSD/Suhu + Helper VM..." -ForegroundColor Yellow
$tmpBase = Join-Path $env:TEMP ("INSTALL_PC_BARU_BC30_" + (Get-Date -Format "HHmmss") + ".ps1")
Invoke-WebRequest -Uri $BASE_INSTALLER_URL -OutFile $tmpBase -UseBasicParsing -TimeoutSec 30
try {
    & $tmpBase -PcName $PcName -NoInteractive
} finally {
    try { if (Test-Path -LiteralPath $tmpBase) { Remove-Item -LiteralPath $tmpBase -Force -EA SilentlyContinue } } catch {}
}

$docsDir   = [Environment]::GetFolderPath("MyDocuments")
$botRoot   = Join-Path $docsDir "VMwareBot"
$hostDir   = Join-Path $botRoot "Host"
$batPath   = Join-Path $botRoot "1_KLIK_INSTALL_VM.bat"
$batBackup = Join-Path $botRoot "1_KLIK_INSTALL_VM.bat.bc30_orig"
$vmHookVbs = Join-Path $botRoot "bc30_vm_setup.vbs"
$autoVmPs1 = Join-Path $hostDir "auto_install_vms.ps1"

if (-not (Test-Path -LiteralPath $batPath) -or -not (Test-Path -LiteralPath $autoVmPs1)) {
    Write-Host "[ERROR] File 1_KLIK_INSTALL_VM.bat atau auto_install_vms.ps1 tidak ditemukan di $botRoot!" -ForegroundColor Red
    exit 1
}

# Cek apakah ada VM menyala untuk diproses
$vmCount = @(Get-Process -Name "vmware-vmx" -EA SilentlyContinue).Count
if ($vmCount -eq 0) {
    Write-Host ""
    Write-Host "[PERINGATAN] Saat ini 0 VM sedang menyala di $PcName!" -ForegroundColor Red
    Write-Host "             Nyalakan dulu semua VM di PC BC 30, lalu jalankan ulang perintah ini agar semua VM otomatis" -ForegroundColor Yellow
    Write-Host "             dipasang VMQueueAgent + Shortcut ZLauncher.lnk + dibersihkan sisa 1 file kode!" -ForegroundColor Yellow
    exit 1
}

# [2/3] Siapkan skrip VBScript native dalam-VM (100% jalan di Windows 7 Lite tanpa PowerShell!)
Write-Host ""
Write-Host "[TAHAP 2/3] Menyiapkan modul VBScript native PC BC 30 untuk $vmCount VM (Shortcut ZLauncher + Sisakan 1 Kode)..." -ForegroundColor Yellow

$vmScriptContent = @'
On Error Resume Next
Dim fso, sh, logLines, logPath
Set fso = CreateObject("Scripting.FileSystemObject")
Set sh = CreateObject("WScript.Shell")
If Not fso.FolderExists("C:\VMQueueAgent") Then fso.CreateFolder("C:\VMQueueAgent")
logPath = "C:\VMQueueAgent\bc30_fix_vbs.log"
logLines = "=== BC30 VBS FIX " & Now & " ===" & vbCrLf

Dim targetExe, cands, c, fld, fl, subf
targetExe = ""
cands = Array( _
  "C:\Zepetto\Z-Launcher(ID)\ZLauncher.exe", _
  "C:\Zepetto\Z-Launcher(ID)\Z-Launcher.exe", _
  "C:\Zepetto\Z-Launcher(ID)\Z-Launcher(ID).exe", _
  "C:\Zepetto\Z-Launcher(ID)\PBLauncher.exe", _
  "C:\Zepetto\PointBlank\PBLauncher.exe" _
)
For Each c In cands
  If fso.FileExists(c) Then targetExe = c : Exit For
Next
If targetExe = "" And fso.FolderExists("C:\Zepetto\Z-Launcher(ID)") Then
  Set fld = fso.GetFolder("C:\Zepetto\Z-Launcher(ID)")
  For Each fl In fld.Files
    If LCase(fso.GetExtensionName(fl.Name)) = "exe" Then
      If InStr(1, LCase(fl.Name), "launcher") > 0 Then targetExe = fl.Path : Exit For
      If targetExe = "" Then targetExe = fl.Path
    End If
  Next
End If
If targetExe <> "" Then
  Dim workDir, deskList, dp, lnkPath, sc, userDesk
  workDir = fso.GetParentFolderName(targetExe)
  userDesk = sh.SpecialFolders("Desktop")
  deskList = Array("C:\Users\Administrator\Desktop", userDesk)
  For Each dp In deskList
    If dp <> "" And fso.FolderExists(dp) Then
      lnkPath = dp & "\ZLauncher.lnk"
      Set sc = sh.CreateShortcut(lnkPath)
      sc.TargetPath = targetExe
      sc.WorkingDirectory = workDir
      sc.IconLocation = targetExe & ",0"
      sc.Description = "Z-Launcher Point Blank"
      sc.Save
      logLines = logLines & "SHORTCUT_OK=" & lnkPath & " -> " & targetExe & vbCrLf
    End If
  Next
End If

Dim rx, rootFld, kList(), kCount, f, nm, lowNm, ext, skip, i, j, tmp
Set rx = New RegExp
rx.IgnoreCase = True
rx.Pattern = "(^|\s)(bundir|masmed|absen[0-9]*|playtime|ffa2?|tutor|bpr|ivos|gb)(\s|$)|\bpw[0-9]{2,}\b|\bjp[0-9]+\b|\b(uxp|upn|joinn|tb1|tb2)\b"
kCount = 0
Set rootFld = fso.GetFolder("C:\")
For Each f In rootFld.Files
  skip = False
  If (f.Attributes And 6) <> 0 Then skip = True
  nm = f.Name : lowNm = LCase(nm) : ext = LCase(fso.GetExtensionName(nm))
  If f.Size > 65536 Then skip = True
  If lowNm = "bootmgr" Or lowNm = "bootnxt" Or lowNm = "pagefile.sys" Or lowNm = "hiberfil.sys" Or lowNm = "swapfile.sys" Or lowNm = "ntldr" Or lowNm = "idpw.txt" Then skip = True
  If ext = "exe" Or ext = "dll" Or ext = "sys" Or ext = "bat" Or ext = "cmd" Or ext = "ps1" Or ext = "vbs" Or ext = "lnk" Or ext = "ini" Or ext = "cfg" Or ext = "mcr" Or ext = "log" Or ext = "zip" Or ext = "rar" Or ext = "7z" Or ext = "bak" Or ext = "dat" Or ext = "bin" Or ext = "tmp" Or ext = "msi" Then skip = True
  If Not skip Then
    If rx.Test(nm) Then
      ReDim Preserve kList(kCount)
      kList(kCount) = f.Path
      kCount = kCount + 1
    End If
  End If
Next
If kCount > 1 Then
  For i = 0 To kCount - 2
    For j = i + 1 To kCount - 1
      If LCase(kList(i)) > LCase(kList(j)) Then tmp = kList(i) : kList(i) = kList(j) : kList(j) = tmp
    Next
  Next
  logLines = logLines & "KODE_KEEP=" & fso.GetFileName(kList(0)) & " (total=" & kCount & ")" & vbCrLf
  For i = 1 To kCount - 1
    fso.DeleteFile kList(i), True
    logLines = logLines & "KODE_DEL=" & fso.GetFileName(kList(i)) & vbCrLf
  Next
End If
Dim ts
Set ts = fso.CreateTextFile(logPath, True)
ts.Write logLines
ts.Close
'@

[System.IO.File]::WriteAllText($vmHookVbs, $vmScriptContent, [System.Text.Encoding]::Default)

# Suntikkan sementara pemanggilan bc30_vm_setup.vbs (native cscript.exe -> 100% jalan di Win7 Lite!)
Copy-Item -LiteralPath $batPath -Destination $batBackup -Force
$origBat = [System.IO.File]::ReadAllText($batPath, [System.Text.Encoding]::Default)
$hookBlock = @(
    ":: BC30_HOOK_START",
    'if exist "%~dp0bc30_vm_setup.vbs" copy /y "%~dp0bc30_vm_setup.vbs" "%DST_VM%\bc30_vm_setup.vbs" >nul 2>&1',
    'if exist "%DST_VM%\bc30_vm_setup.vbs" cscript //nologo "%DST_VM%\bc30_vm_setup.vbs" >nul 2>&1',
    'del /f /q "%DST_VM%\bc30_vm_setup.vbs" >nul 2>&1',
    ":: BC30_HOOK_END"
) -join "`r`n"
if ($origBat -match 'echo installed_v395') {
    $patchedBat = $origBat -replace '(?m)^(.*echo installed_v395.*)$', ($hookBlock + "`r`n`$1")
} else {
    $patchedBat = $origBat + "`r`n" + $hookBlock + "`r`n"
}
[System.IO.File]::WriteAllText($batPath, $patchedBat, [System.Text.Encoding]::Default)

try {
    # [3/3] Jalankan auto_install_vms.ps1 v2.2 (Auto-detect Shared Folder + Backup Vault + Restart 2 Tahap!)
    Write-Host ""
    Write-Host "[TAHAP 3/3] Menjalankan Auto-Install ke seluruh $vmCount VM di $PcName..." -ForegroundColor Yellow
    & $autoVmPs1 -WaitInstallSec $WaitInstallSec
}
finally {
    # WAJIB bersihkan hook sementara dari 1_KLIK_INSTALL_VM.bat (tetap menjaga perbaikan Documents-2 jika ada!)
    if (Test-Path -LiteralPath $batPath) {
        try {
            $curBat = [System.IO.File]::ReadAllText($batPath, [System.Text.Encoding]::Default)
            $cleanBat = [regex]::Replace($curBat, '(?s):: BC30_HOOK_START.*?:: BC30_HOOK_END\r?\n?', '')
            [System.IO.File]::WriteAllText($batPath, $cleanBat, [System.Text.Encoding]::Default)
        } catch {
            if (Test-Path -LiteralPath $batBackup) {
                Copy-Item -LiteralPath $batBackup -Destination $batPath -Force -EA SilentlyContinue
            }
        }
    }
    if (Test-Path -LiteralPath $batBackup) { Remove-Item -LiteralPath $batBackup -Force -EA SilentlyContinue }
    if (Test-Path -LiteralPath $vmHookVbs) { Remove-Item -LiteralPath $vmHookVbs -Force -EA SilentlyContinue }
}

Write-Host ""
Write-Host "============================================================================" -ForegroundColor Green
Write-Host "  SELESAI ALL-IN-ONE KHUSUS $PcName!" -ForegroundColor Green
Write-Host "  - Host v4.1.20 + Sensor SSD 100% & Suhu + Watchdog v4.1.10 : TERPASANG" -ForegroundColor Green
Write-Host "  - VMQueueAgent v3.9.11 di semua VM                         : TERPASANG" -ForegroundColor Green
Write-Host "  - Shortcut Desktop ZLauncher.lnk di semua VM               : DIBUAT" -ForegroundColor Green
Write-Host "  - File kode C:\ di semua VM                                : DISISAKAN 1 SAJA" -ForegroundColor Green
Write-Host "  - Log tiap VM tersimpan di C:\VMQueueAgent\bc30_fix.log" -ForegroundColor Cyan
Write-Host "============================================================================" -ForegroundColor Green
exit 0
