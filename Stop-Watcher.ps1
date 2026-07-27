# 停止本机正在运行的 DDL Request 监控进程（仅匹配主脚本名）

$ErrorActionPreference = 'SilentlyContinue'

$targets = @(Get-CimInstance Win32_Process -Filter "Name = 'powershell.exe' OR Name = 'pwsh.exe'" |

    Where-Object { $_.CommandLine -and ($_.CommandLine -match 'Watch-DDL-Request\.ps1') })



if (-not $targets -or $targets.Count -eq 0) {

    Write-Host '未发现运行中的 Watch-DDL-Request.ps1' -ForegroundColor Yellow

    exit 0

}



foreach ($p in $targets) {

    Write-Host ("结束 PID={0}" -f $p.ProcessId) -ForegroundColor Cyan

    Stop-Process -Id $p.ProcessId -Force

}

Write-Host '已停止。' -ForegroundColor Green

