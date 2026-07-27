@echo off
chcp 65001 >nul 2>nul
cd /d "%~dp0"
title Install DDL-Request-Watcher Service
color 0B

echo ========================================
echo  安装 Windows 服务: DDL-Request-Watcher
echo  需要管理员权限
echo ========================================
echo.

net session >nul 2>&1
if errorlevel 1 (
  echo [!] 请右键「以管理员身份运行」本 bat
  echo.
  pause
  exit /b 1
)

if not exist "%~dp0Watch-DDL-Request.ps1" (
  echo [ERROR] 缺少 Watch-DDL-Request.ps1
  pause
  exit /b 1
)
if not exist "%~dp0tools\nssm.exe" (
  echo [ERROR] 缺少 tools\nssm.exe
  pause
  exit /b 1
)
if not exist "%~dp0config.json" (
  echo [WARN] 未找到 config.json，将使用脚本内默认配置
)

set "SERVICE_NAME=DDL-Request-Watcher"
set "DISPLAY_NAME=DDL Request XML Watcher"
set "PS_EXE=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
set "PS1=%~dp0Watch-DDL-Request.ps1"
set "APPDIR=%~dp0"
set "OUT_LOG=%~dp0logs\service-stdout.log"
set "ERR_LOG=%~dp0logs\service-stderr.log"

if not exist "%~dp0logs" mkdir "%~dp0logs"

REM 若已存在先停再删，便于重复安装
sc query "%SERVICE_NAME%" >nul 2>&1
if not errorlevel 1 (
  echo [INFO] 服务已存在，先停止并移除...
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

echo [2/4] set AppParameters / AppDirectory ...
"%~dp0tools\nssm.exe" set "%SERVICE_NAME%" AppParameters -NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "%PS1%"
"%~dp0tools\nssm.exe" set "%SERVICE_NAME%" AppDirectory "%APPDIR%"
"%~dp0tools\nssm.exe" set "%SERVICE_NAME%" DisplayName "%DISPLAY_NAME%"
"%~dp0tools\nssm.exe" set "%SERVICE_NAME%" Description "Monitor Line station partReceived Request_*.xml and copy to output. Config: config.json"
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
echo 安装完成。
echo  - 服务名: %SERVICE_NAME%
echo  - 配置:   %~dp0config.json
echo  - 日志:   %~dp0watch_log.txt
echo  - 控制台: %OUT_LOG%
echo 卸载请双击: 卸载服务.bat （管理员）
echo ----------------------------------------
pause
exit /b 0
