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
if not exist "%~dp0Watch-DDL-Request-Service.ps1" (
  echo [ERROR] Missing Watch-DDL-Request-Service.ps1
  pause
  exit /b 1
)
if not exist "%~dp0tools\nssm.exe" (
  echo [ERROR] Missing tools\nssm.exe
  pause
  exit /b 1
)
if not exist "%~dp0config.json" (
  echo [ERROR] Missing config.json - copy config.example.json first
  pause
  exit /b 1
)

set "SERVICE_NAME=DDL-Request-Watcher"
set "DISPLAY_NAME=DDL Request XML Watcher"
set "PS_EXE=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
set "PS1=%~dp0Watch-DDL-Request-Service.ps1"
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
REM Use service wrapper so process never dies on first throw
"%~dp0tools\nssm.exe" set "%SERVICE_NAME%" Application "%PS_EXE%"
"%~dp0tools\nssm.exe" set "%SERVICE_NAME%" AppDirectory "%APPDIR%"
"%~dp0tools\nssm.exe" set "%SERVICE_NAME%" AppParameters -NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "%PS1%"
"%~dp0tools\nssm.exe" set "%SERVICE_NAME%" DisplayName "%DISPLAY_NAME%"
"%~dp0tools\nssm.exe" set "%SERVICE_NAME%" Description "DDL Request XML watcher (UNC poll). Config: config.json"
"%~dp0tools\nssm.exe" set "%SERVICE_NAME%" Start SERVICE_AUTO_START
"%~dp0tools\nssm.exe" set "%SERVICE_NAME%" AppStdout "%OUT_LOG%"
"%~dp0tools\nssm.exe" set "%SERVICE_NAME%" AppStderr "%ERR_LOG%"
"%~dp0tools\nssm.exe" set "%SERVICE_NAME%" AppRotateFiles 1
"%~dp0tools\nssm.exe" set "%SERVICE_NAME%" AppRotateBytes 2097152
"%~dp0tools\nssm.exe" set "%SERVICE_NAME%" AppStopMethodSkip 0
"%~dp0tools\nssm.exe" set "%SERVICE_NAME%" AppStopMethodConsole 5000
"%~dp0tools\nssm.exe" set "%SERVICE_NAME%" AppExit Default Restart
"%~dp0tools\nssm.exe" set "%SERVICE_NAME%" AppRestartDelay 3000
"%~dp0tools\nssm.exe" set "%SERVICE_NAME%" AppThrottle 1500

echo.
echo IMPORTANT for UNC path \IP\share :
echo   LocalSystem often cannot read network shares.
echo   After install, open services.msc -^> DDL-Request-Watcher -^> Properties
echo   -^> Log On -^> This account = your Windows domain/local user that can open the share
echo   -^> enter password -^> OK -^> Start
echo.

echo [3/4] start service ...
"%~dp0tools\nssm.exe" start "%SERVICE_NAME%"
timeout /t 3 /nobreak >nul

echo [4/4] status:
sc query "%SERVICE_NAME%"
echo.

findstr /i /c:"RUNNING" >nul 2>&1
sc query "%SERVICE_NAME%" | findstr /i "RUNNING" >nul
if errorlevel 1 (
  echo [WARN] Service not RUNNING. Check logs:
  echo   %OUT_LOG%
  echo   %ERR_LOG%
  echo   %~dp0logs\service-wrapper.log
  echo   %~dp0watch_log.txt
  echo.
  if exist "%ERR_LOG%" (
    echo --- service-stderr.log tail ---
    powershell -NoProfile -Command "if(Test-Path '%ERR_LOG%'){Get-Content -LiteralPath '%ERR_LOG%' -Tail 30}"
  )
  if exist "%~dp0logs\service-wrapper.log" (
    echo --- service-wrapper.log tail ---
    powershell -NoProfile -Command "Get-Content -LiteralPath '%~dp0logs\service-wrapper.log' -Tail 20"
  )
)

echo ----------------------------------------
echo Install finished.
echo  - Service: %SERVICE_NAME%
echo  - Config:  %~dp0config.json
echo  - Log:     %~dp0watch_log.txt
echo  - Stdout:  %OUT_LOG%
echo Uninstall: UNINSTALL-SERVICE.bat (Admin)
echo ----------------------------------------
pause
exit /b 0
