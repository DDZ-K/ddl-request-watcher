@echo off
cd /d "%~dp0"
title Uninstall DDL-Request-Watcher Service
color 0E

echo ========================================
echo  Uninstall Windows Service
echo  Name: DDL-Request-Watcher
echo  Need: Run as Administrator
echo ========================================
echo.

net session >nul 2>&1
if errorlevel 1 (
  echo [!] Please right-click and Run as administrator
  echo.
  pause
  exit /b 1
)

set "SERVICE_NAME=DDL-Request-Watcher"

if not exist "%~dp0tools\nssm.exe" (
  echo [WARN] nssm.exe missing, try sc delete...
  sc stop "%SERVICE_NAME%" >nul 2>&1
  sc delete "%SERVICE_NAME%"
  goto also_kill
)

sc query "%SERVICE_NAME%" >nul 2>&1
if errorlevel 1 (
  echo [INFO] Service not found.
) else (
  echo [1/2] stop ...
  "%~dp0tools\nssm.exe" stop "%SERVICE_NAME%" confirm
  timeout /t 2 /nobreak >nul
  echo [2/2] remove ...
  "%~dp0tools\nssm.exe" remove "%SERVICE_NAME%" confirm
)

:also_kill
echo.
echo Kill leftover powershell watcher if any...
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Stop-Watcher.ps1"

echo.
echo ----------------------------------------
echo Uninstall done.
echo ----------------------------------------
pause
exit /b 0
