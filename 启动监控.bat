@echo off
chcp 65001 >nul 2>nul
cd /d "%~dp0"
title DDL Request Watcher - RUNNING
color 0A

echo ========================================
echo   DDL Request XML Watcher (window mode)
echo   Close window or Ctrl+C = stop
echo   Service install: 安装服务.bat (Admin)
echo ========================================
echo.

if not exist "%~dp0Watch-DDL-Request.ps1" (
  echo [ERROR] Watch-DDL-Request.ps1 not found
  pause
  exit /b 1
)

REM already running? Status-Watcher exit 0 = running
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Status-Watcher.ps1" >nul 2>&1
if not errorlevel 1 (
  echo [!] Monitor already running. Stop it first.
  echo     Double-click: 停止监控.vbs  or  Stop-Watcher.ps1
  echo.
  pause
  exit /b 2
)

echo [START] Loading... keep this window open while monitoring.
echo [CONF]  Edit config.json  (WatchRoot / OutputRoot / StationIds)
echo.

powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%~dp0Watch-DDL-Request.ps1"
set ERR=%ERRORLEVEL%

echo.
echo ----------------------------------------
echo Monitor exited. code=%ERR%
echo ----------------------------------------
pause
exit /b %ERR%
