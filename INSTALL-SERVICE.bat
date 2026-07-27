@echo off
cd /d "%~dp0"
title Install DDL-Request-Watcher Service
color 0B

echo ========================================
echo  Install Windows Service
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

if not exist "%~dp0Watch-DDL-Request.ps1" (
  echo [ERROR] Missing Watch-DDL-Request.ps1
  pause
  exit /b 1
)
if not exist "%~dp0tools\nssm.exe" (
  echo [ERROR] Missing tools\nssm.exe
  pause
  exit /b 1
)
if not exist "%~dp0config.json" (
  echo [WARN] config.json not found, script defaults will be used
)

set "SERVICE_NAME=DDL-Request-Watcher"
set "DISPLAY_NAME=DDL Request XML Watcher"
set "PS_EXE=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
set "PS1=%~dp0Watch-DDL-Request.ps1"
set "APPDIR=%~dp0"
set "OUT_LOG=%~dp0logs\service-stdout.log"
set "ERR_LOG=%~dp0logs\service-stderr.log"

if not exist "%~dp0logs" mkdir "%~dp0logs"

sc query "%SERVICE_NAME%" >nul 2>&1
if not errorlevel 1 (
  echo [INFO] Service exists, stop and remove first...
  "%~dp0tools\nssm.exe" stop "%SERVICE_NAME%" confirm >nul 2>&1
  timeout /t 2 /nobreak >nul
  "%~dp0tools\nssm.exe" remove "%SERVICE_NAME%" confirm >nul 2>&1
  timeout /t 1 /nobreak >nul
)

echo [1/4] nssm install ...
"%~dp0tools\nssm.exe" install "%SERVICE_NAME%" "%PS_EXE%"
if errorlevel 1 (
  echo [ERROR] nssm install failed
  pause
  exit /b 1
)

echo [2/4] set parameters ...
"%~dp0tools\nssm.exe" set "%SERVICE_NAME%" AppParameters -NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "%PS1%"
"%~dp0tools\nssm.exe" set "%SERVICE_NAME%" AppDirectory "%APPDIR%"
"%~dp0tools\nssm.exe" set "%SERVICE_NAME%" DisplayName "%DISPLAY_NAME%"
"%~dp0tools\nssm.exe" set "%SERVICE_NAME%" Description "Monitor station partReceived Request_*.xml and copy to output. Config: config.json"
"%~dp0tools\nssm.exe" set "%SERVICE_NAME%" Start SERVICE_AUTO_START
"%~dp0tools\nssm.exe" set "%SERVICE_NAME%" AppStdout "%OUT_LOG%"
"%~dp0tools\nssm.exe" set "%SERVICE_NAME%" AppStderr "%ERR_LOG%"
"%~dp0tools\nssm.exe" set "%SERVICE_NAME%" AppRotateFiles 1
"%~dp0tools\nssm.exe" set "%SERVICE_NAME%" AppRotateBytes 1048576
"%~dp0tools\nssm.exe" set "%SERVICE_NAME%" AppStopMethodSkip 0
"%~dp0tools\nssm.exe" set "%SERVICE_NAME%" AppStopMethodConsole 5000
"%~dp0tools\nssm.exe" set "%SERVICE_NAME%" AppExit Default Restart
"%~dp0tools\nssm.exe" set "%SERVICE_NAME%" AppRestartDelay 3000
"%~dp0tools\nssm.exe" set "%SERVICE_NAME%" ObjectName LocalSystem

echo [3/4] start service ...
"%~dp0tools\nssm.exe" start "%SERVICE_NAME%"
timeout /t 2 /nobreak >nul

echo [4/4] status:
sc query "%SERVICE_NAME%"
echo.
echo ----------------------------------------
echo Install done.
echo  - Service: %SERVICE_NAME%
echo  - Config:  %~dp0config.json
echo  - Log:     %~dp0watch_log.txt
echo  - Stdout:  %OUT_LOG%
echo Uninstall: UNINSTALL-SERVICE.bat (Admin)
echo ----------------------------------------
pause
exit /b 0
