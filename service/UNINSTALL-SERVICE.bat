@echo off
cd /d "%~dp0.."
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
  echo [!] Right-click and Run as administrator
  echo.
  pause
  exit /b 1
)

set "SERVICE_NAME=DDL-Request-Watcher"
set "NSSM=%~dp0..\tools\bin\nssm.exe"

if not exist "%NSSM%" (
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
  "%NSSM%" stop "%SERVICE_NAME%" confirm
  timeout /t 2 /nobreak >nul
  echo [2/2] remove ...
  "%NSSM%" remove "%SERVICE_NAME%" confirm
)

:also_kill
echo.
echo Stop leftover interactive watcher if any...
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0..\scripts\Stop.ps1"

echo.
echo ----------------------------------------
echo Uninstall done.
echo ----------------------------------------
pause
exit /b 0
