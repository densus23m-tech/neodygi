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

echo === 1-Klik Install VMQueueAgent v3.9.3 + Unlock vmrun + Fix idpb ===
if not exist "%DST_VM%" mkdir "%DST_VM%"
taskkill /im VMQueueAgent.exe /f >nul 2>&1

:: 1. Buka izin vmrun blank password (LimitBlankPasswordUse = 0) agar Host bisa Audit/Fix/X-Ray langsung!
reg add "HKLM\SYSTEM\CurrentControlSet\Control\Lsa" /v LimitBlankPasswordUse /t REG_DWORD /d 0 /f >nul 2>&1

:: 2. Copy VMQueueAgent terbaru & config
copy /y "%SRC_VM%\VMQueueAgent.exe" "%DST_VM%\VMQueueAgent.exe" >nul
copy /y "%SRC_VM%\install_autostart.bat" "%DST_VM%\install_autostart.bat" >nul
if not exist "%DST_VM%\config.ini" copy /y "%SRC_VM%\config.ini" "%DST_VM%\config.ini" >nul

:: 3. Sekalian kembalikan id_Kelar / id_ERROR -> idpb: di C:\ID\idpw.txt (UTF-8 tanpa BOM, aman untuk Win7 & makro)
if exist "C:\ID\idpw.txt" (
    powershell -NoProfile -ExecutionPolicy Bypass -Command "$p='C:\ID\idpw.txt'; $lines=[System.IO.File]::ReadAllLines($p); $out=New-Object System.Collections.Generic.List[string]; $seen=@{}; foreach($l in $lines){ $t=$l.Trim(); if(!$t){continue}; $f=$l -replace '^\s*(id_Kelar|id_ERROR|id_RED|id_MINPOIN|id_NoNick)\s*:?\s*','idpb:	'; $sp=($f.Trim() -split '\s+'); $k=if($sp.Length -ge 2){$sp[1].ToLower()}else{$f.Trim().ToLower()}; if(!$seen.ContainsKey($k)){ $seen[$k]=$true; $out.Add($f) } }; if($out.Count -gt 0){ [System.IO.File]::WriteAllLines($p, $out.ToArray(), (New-Object System.Text.UTF8Encoding($false))) }" >nul 2>&1
)

if /i "%~1"=="--from-macro" (
    call "%DST_VM%\install_autostart.bat" --nopause --from-macro
) else (
    call "%DST_VM%\install_autostart.bat" --nopause
)
echo installed_v393 > "%DST_VM%\v393.ok"
"%DST_VM%\VMQueueAgent.exe" --check --quiet

echo [OK] Selesai!
if /i not "%~1"=="--from-macro" ping -n 2 127.0.0.1 >nul
