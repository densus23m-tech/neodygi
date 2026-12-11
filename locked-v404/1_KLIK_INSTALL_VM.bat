@echo off
setlocal
set "SRC_VM=%~dp0VM"
if not exist "%SRC_VM%\VMQueueAgent.exe" set "SRC_VM=%~dp0"
if not exist "%SRC_VM%\VMQueueAgent.exe" set "SRC_VM=\\vmware-host\Shared Folders\Documents\VMwareBot\VM"
if not exist "%SRC_VM%\VMQueueAgent.exe" set "SRC_VM=Z:\Documents\VMwareBot\VM"
set "DST_VM=C:\VMQueueAgent"

if not exist "%SRC_VM%\VMQueueAgent.exe" (
    echo [ERROR] VMQueueAgent.exe tidak ditemukan di "%SRC_VM%"
    exit /b 1
)

echo === 1-Klik Install VMQueueAgent v3.9.5 + Unlock vmrun + Reset Clipboard VMware ===
if not exist "%DST_VM%" mkdir "%DST_VM%"
taskkill /im VMQueueAgent.exe /f >nul 2>&1

:: 1. Buka izin vmrun blank password (LimitBlankPasswordUse = 0)
reg add "HKLM\SYSTEM\CurrentControlSet\Control\Lsa" /v LimitBlankPasswordUse /t REG_DWORD /d 0 /f >nul 2>&1

:: 2. Copy VMQueueAgent v3.9.5 & config
copy /y "%SRC_VM%\VMQueueAgent.exe" "%DST_VM%\VMQueueAgent.exe" >nul
copy /y "%SRC_VM%\install_autostart.bat" "%DST_VM%\install_autostart.bat" >nul
if not exist "%DST_VM%\config.ini" copy /y "%SRC_VM%\config.ini" "%DST_VM%\config.ini" >nul

:: 3. Backup C:\ID\idpw.txt dulu (100% anti-hilang!), lalu kembalikan id_Kelar/id_ERROR -> idpb: via WriteThrough flush
if not exist "C:\ID\idpw.txt" goto :skip_idpw
if not exist "C:\ID\idpw.last_backup.txt" copy /y "C:\ID\idpw.txt" "C:\ID\idpw.last_backup.txt" >nul 2>&1
powershell -NoProfile -ExecutionPolicy Bypass -Command "$p='C:\ID\idpw.txt'; $lines=[System.IO.File]::ReadAllLines($p); $out=New-Object System.Collections.Generic.List[string]; $seen=@{}; $chg=0; foreach($l in $lines){ $t=$l.Trim(); if(!$t){continue}; $f=$l -replace '^\s*(id_Kelar|id_ERROR|id_RED|id_MINPOIN|id_NoNick)\s*:?\s*','idpb:	'; if($f -ne $l){$chg++}; $sp=($f.Trim() -split '\s+'); $k=if($sp.Length -ge 2){$sp[1].ToLower()}else{$f.Trim().ToLower()}; if(!$seen.ContainsKey($k)){ $seen[$k]=$true; $out.Add($f) } }; if($chg -gt 0 -and $out.Count -gt 0){ $tmp=$p+'.tmp'; $bytes=(New-Object System.Text.UTF8Encoding($false)).GetBytes(($out -join [Environment]::NewLine)+[Environment]::NewLine); $fs=New-Object System.IO.FileStream($tmp,[System.IO.FileMode]::Create,[System.IO.FileAccess]::Write,[System.IO.FileShare]::None,4096,[System.IO.FileOptions]::WriteThrough); $fs.Write($bytes,0,$bytes.Length); $fs.Flush($true); $fs.Close(); Copy-Item $p 'C:\ID\idpw.last_backup.txt' -Force; Move-Item $tmp $p -Force }" >nul 2>&1
:skip_idpw

:: 4. Restart SEGAR VMware Tools User Clipboard Daemon (kill HANYA user-session vmtoolsd yg hang, JANGAN sentuh SYSTEM service!)
taskkill /F /FI "USERNAME ne NT AUTHORITY\SYSTEM" /IM vmtoolsd.exe >nul 2>&1
ping -n 2 127.0.0.1 >nul
if exist "C:\Program Files\VMware\VMware Tools\vmtoolsd.exe" goto :start_tools64
if exist "C:\Program Files (x86)\VMware\VMware Tools\vmtoolsd.exe" goto :start_tools32
goto :after_tools
:start_tools64
start "" "C:\Program Files\VMware\VMware Tools\vmtoolsd.exe" -n vmusr >nul 2>&1
goto :after_tools
:start_tools32
start "" "C:\Program Files (x86)\VMware\VMware Tools\vmtoolsd.exe" -n vmusr >nul 2>&1
:after_tools

if /i "%~1"=="--from-macro" (
    call "%DST_VM%\install_autostart.bat" --nopause --from-macro
) else (
    call "%DST_VM%\install_autostart.bat" --nopause
)
echo installed_v395 > "%DST_VM%\v395.ok"
"%DST_VM%\VMQueueAgent.exe" --check --quiet

echo [OK] Selesai!
if /i not "%~1"=="--from-macro" ping -n 2 127.0.0.1 >nul
