@echo off
title PAKETAN PC BARU ALL-IN-ONE v4.1.15 (pb.kasirdygi.xyz)
:: Otomatis minta Run as Administrator jika dibuka biasa
net session >nul 2>&1
if %errorlevel% neq 0 (
    echo Meminta izin Administrator...
    powershell -NoProfile -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
    exit /b
)
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0INSTALL_PC_BARU_V4115.ps1"
echo.
pause
