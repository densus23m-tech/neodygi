@echo off
title PAKETAN PC BARU ALL-IN-ONE (AUTO-LATEST -> pb.kasirdygi.xyz)
:: Otomatis minta Run as Administrator jika dibuka biasa
net session >nul 2>&1
if %errorlevel% neq 0 (
    echo Meminta izin Administrator...
    powershell -NoProfile -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
    exit /b
)
:: Selalu cek versi installer terbaru dari GitHub (anti-cache) supaya SSD tidak pernah menjalankan versi lama; fallback lokal jika offline
powershell -NoProfile -ExecutionPolicy Bypass -Command "[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12; $localPs = Join-Path '%~dp0' 'INSTALL_PC_BARU_V4115.ps1'; $runPs = $localPs; try { $ts = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds(); $dl = Join-Path $env:TEMP 'INSTALL_PC_BARU_LATEST.ps1'; Invoke-WebRequest ('https://raw.githubusercontent.com/densus23m-tech/neodygi/main/locked-v404/INSTALL_PC_BARU_V4115.ps1?t=' + $ts) -OutFile $dl -UseBasicParsing -TimeoutSec 20; if ((Get-Item $dl).Length -gt 5000) { $runPs = $dl; Write-Host '[AUTO-FRESH] Memakai installer terbaru dari GitHub!' -ForegroundColor Cyan } } catch { Write-Host '[OFFLINE] Memakai installer lokal di folder ini.' -ForegroundColor Yellow }; & $runPs"
echo.
pause
