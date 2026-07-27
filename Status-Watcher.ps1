# 查询 DDL Request 监控是否在跑

$ErrorActionPreference = 'SilentlyContinue'

$targets = @(Get-CimInstance Win32_Process -Filter "Name = 'powershell.exe' OR Name = 'pwsh.exe'" |

    Where-Object { $_.CommandLine -and ($_.CommandLine -match 'Watch-DDL-Request\.ps1') })



if (-not $targets -or $targets.Count -eq 0) {

    Write-Host '[STATUS] NOT running' -ForegroundColor Yellow

    exit 1

}



Write-Host ("[STATUS] RUNNING count={0}" -f $targets.Count) -ForegroundColor Green

foreach ($p in $targets) {

    Write-Host ("  PID={0}" -f $p.ProcessId)

    if ($p.CommandLine) {

        Write-Host ("  CMD={0}" -f $p.CommandLine)

    }

}

exit 0

