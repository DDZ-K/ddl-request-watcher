@echo off
cd /d "%~dp0.."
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
  echo [!] Right-click and Run as administrator
  echo.
  pause
  exit /b 1
)

if not exist "%~dp0..\Watch-DDL-Request.ps1" (
  echo [ERROR] Missing Watch-DDL-Request.ps1
  pause
  exit /b 1
)
if not exist "%~dp0Watch-DDL-Request-Service.ps1" (
  echo [ERROR] Missing service\Watch-DDL-Request-Service.ps1
  pause
  exit /b 1
)
if not exist "%~dp0..\tools\bin\nssm.exe" (
  echo [ERROR] Missing tools\bin\nssm.exe
  pause
  exit /b 1
)
if not exist "%~dp0..\config.json" (
  echo [ERROR] Missing config.json - copy config.example.json first
  pause
  exit /b 1
)

set "SERVICE_NAME=DDL-Request-Watcher"
set "DISPLAY_NAME=DDL Request XML Watcher"
set "PS_EXE=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
set "PS1=%~dp0Watch-DDL-Request-Service.ps1"
set "APPDIR=%~dp0.."
set "OUT_LOG=%~dp0..\logs\service-stdout.log"
set "ERR_LOG=%~dp0..\logs\service-stderr.log"
set "NSSM=%~dp0..\tools\bin\nssm.exe"

if not exist "%~dp0..\logs" mkdir "%~dp0..\logs"

sc query "%SERVICE_NAME%" >nul 2>&1
if not errorlevel 1 (
  echo [INFO] Service exists, stop and remove first...
  "%NSSM%" stop "%SERVICE_NAME%" confirm >nul 2>&1
  timeout /t 2 /nobreak >nul
  "%NSSM%" remove "%SERVICE_NAME%" confirm >nul 2>&1
  timeout /t 1 /nobreak >nul
)

echo [1/4] nssm install ...
"%NSSM%" install "%SERVICE_NAME%" "%PS_EXE%"
if errorlevel 1 (
  echo [ERROR] nssm install failed
  pause
  exit /b 1
)

echo [2/4] set parameters ...
"%NSSM%" set "%SERVICE_NAME%" Application "%PS_EXE%"
"%NSSM%" set "%SERVICE_NAME%" AppDirectory "%APPDIR%"
"%NSSM%" set "%SERVICE_NAME%" AppParameters -NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "%PS1%"
"%NSSM%" set "%SERVICE_NAME%" DisplayName "%DISPLAY_NAME%"
"%NSSM%" set "%SERVICE_NAME%" Description "DDL Request XML watcher. Config: config.json"
"%NSSM%" set "%SERVICE_NAME%" Start SERVICE_AUTO_START
"%NSSM%" set "%SERVICE_NAME%" AppStdout "%OUT_LOG%"
"%NSSM%" set "%SERVICE_NAME%" AppStderr "%ERR_LOG%"
"%NSSM%" set "%SERVICE_NAME%" AppRotateFiles 1
"%NSSM%" set "%SERVICE_NAME%" AppRotateBytes 2097152
"%NSSM%" set "%SERVICE_NAME%" AppStopMethodSkip 0
"%NSSM%" set "%SERVICE_NAME%" AppStopMethodConsole 5000
"%NSSM%" set "%SERVICE_NAME%" AppExit Default Restart
"%NSSM%" set "%SERVICE_NAME%" AppRestartDelay 3000
"%NSSM%" set "%SERVICE_NAME%" AppThrottle 1500

echo.
echo IMPORTANT for UNC paths \\IP\share :
echo   LocalSystem often cannot read network shares.
echo   services.msc -^> DDL-Request-Watcher -^> Properties -^> Log On
echo   Use a Windows account that can open the share, then Start.
echo.

echo [3/4] start service ...
"%NSSM%" start "%SERVICE_NAME%"
timeout /t 3 /nobreak >nul

echo [4/4] status:
sc query "%SERVICE_NAME%"
echo.

sc query "%SERVICE_NAME%" | findstr /i "RUNNING" >nul
if errorlevel 1 (
  echo [WARN] Service not RUNNING. Check:
  echo   %OUT_LOG%
  echo   %ERR_LOG%
  echo   %~dp0..\logs\service-wrapper.log
  echo   %~dp0..\watch_log.txt
  if exist "%ERR_LOG%" (
    echo --- stderr tail ---
    powershell -NoProfile -Command "if(Test-Path '%ERR_LOG%'){Get-Content -LiteralPath '%ERR_LOG%' -Tail 30}"
  )
)

echo ----------------------------------------
echo Install finished.
echo  Service: %SERVICE_NAME%
echo  Config:  %~dp0..\config.json
echo Uninstall: service\UNINSTALL-SERVICE.bat (Admin)
echo ----------------------------------------
pause
exit /b 0
