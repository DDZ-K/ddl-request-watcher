@echo off
chcp 65001 >nul 2>nul
cd /d "%~dp0"
title Uninstall DDL-Request-Watcher Service
color 0E

echo ========================================
echo  卸载 Windows 服务: DDL-Request-Watcher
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

set "SERVICE_NAME=DDL-Request-Watcher"

if not exist "%~dp0tools\nssm.exe" (
  echo [WARN] 无 nssm.exe，尝试 sc 删除...
  sc stop "%SERVICE_NAME%" >nul 2>&1
  sc delete "%SERVICE_NAME%"
  goto :also_kill
)

sc query "%SERVICE_NAME%" >nul 2>&1
if errorlevel 1 (
  echo [INFO] 服务不存在，无需卸载。
) else (
  echo [1/2] stop ...
  "%~dp0tools\nssm.exe" stop "%SERVICE_NAME%" confirm
  timeout /t 2 /nobreak >nul
  echo [2/2] remove ...
  "%~dp0tools\nssm.exe" remove "%SERVICE_NAME%" confirm
)

:also_kill
echo.
echo 清理可能残留的前台/静默 powershell 监控进程...
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Stop-Watcher.ps1"

echo.
echo ----------------------------------------
echo 卸载完成。
echo ----------------------------------------
pause
exit /b 0
