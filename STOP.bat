@echo off
cd /d "%~dp0"
title Stop DDL Request Watcher
echo Stopping watcher...
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Stop-Watcher.ps1"
echo.
pause
exit /b 0
