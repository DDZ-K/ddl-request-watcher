@echo off
cd /d "%~dp0.."
title Stop DDL Request Watcher
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Stop.ps1"
echo.
pause
exit /b 0
