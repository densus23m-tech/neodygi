@echo off
setlocal
set "APP_DIR=%~dp0"
if "%APP_DIR:~-1%"=="\" set "APP_DIR=%APP_DIR:~0,-1%"
set "EXE_PATH=%APP_DIR%\VMQueueAgent.exe"

if not exist "%EXE_PATH%" (
    echo [ERROR] VMQueueAgent.exe tidak ditemukan di "%APP_DIR%"
    pause
    exit /b 1
)

schtasks /create /tn "VMQueueAgent" /tr "\"%EXE_PATH%\"" /sc ONLOGON /rl HIGHEST /f >nul 2>&1
if %errorlevel%==0 goto :sch_ok

echo [INFO] Task Scheduler gagal, membuat shortcut di Startup folder...
set "VBS_TMP=%TEMP%\mk_vmqueue_lnk.vbs"
> "%VBS_TMP%" echo Set sh = CreateObject("WScript.Shell")
>> "%VBS_TMP%" echo Set lnk = sh.CreateShortcut("%APPDATA%\Microsoft\Windows\Start Menu\Programs\Startup\VMQueueAgent.lnk")
>> "%VBS_TMP%" echo lnk.TargetPath = "%EXE_PATH%"
>> "%VBS_TMP%" echo lnk.WorkingDirectory = "%APP_DIR%"
>> "%VBS_TMP%" echo lnk.Save
cscript //nologo "%VBS_TMP%" >nul 2>&1
del /f /q "%VBS_TMP%" >nul 2>&1
echo [OK] Shortcut Startup dibuat.
goto :run_agent

:sch_ok
echo [OK] Autostart terdaftar di Task Scheduler ^(VMQueueAgent^).

:run_agent
taskkill /im VMQueueAgent.exe /f >nul 2>&1
if /i "%~2"=="--from-macro" (
    start "" "%EXE_PATH%" --from-macro
) else (
    start "" "%EXE_PATH%"
)
echo [OK] VMQueueAgent.exe berjalan di System Tray.
if /i not "%~1"=="--nopause" pause
