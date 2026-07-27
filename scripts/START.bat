@echo off
cd /d "%~dp0.."
title DDL Request Watcher - RUNNING
color 0A

echo ========================================
echo   DDL Request XML Watcher (window mode)
echo   Close window or Ctrl+C = stop
echo ========================================
echo.

if not exist "%~dp0..\Watch-DDL-Request.ps1" (
  echo [ERROR] Watch-DDL-Request.ps1 not found in project root
  pause
  exit /b 1
)

powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Status.ps1" >nul 2>&1
if not errorlevel 1 (
  echo [!] Already running. Stop first: scripts\STOP.bat
  echo.
  pause
  exit /b 2
)

echo [START] Keep this window open while monitoring.
echo [CONF]  Edit config.json in project root.
echo.

powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%~dp0..\Watch-DDL-Request.ps1"
set ERR=%ERRORLEVEL%
echo.
echo ----------------------------------------
echo Exited. code=%ERR%
echo ----------------------------------------
pause
exit /b %ERR%
