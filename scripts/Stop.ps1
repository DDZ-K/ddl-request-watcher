# Stop interactive / silent watcher processes (not the Windows service)
$ErrorActionPreference = 'SilentlyContinue'
$targets = @(Get-CimInstance Win32_Process -Filter "Name = 'powershell.exe' OR Name = 'pwsh.exe'" |
    Where-Object {
        $_.CommandLine -and (
            ($_.CommandLine -match 'Watch-DDL-Request\.ps1') -and
            ($_.CommandLine -notmatch 'Watch-DDL-Request-Service\.ps1')
        )
    })

if (-not $targets -or $targets.Count -eq 0) {
    Write-Host 'No running Watch-DDL-Request.ps1 process found.' -ForegroundColor Yellow
    exit 0
}

foreach ($p in $targets) {
    Write-Host ("Stopping PID={0}" -f $p.ProcessId) -ForegroundColor Cyan
    Stop-Process -Id $p.ProcessId -Force
}
Write-Host 'Stopped.' -ForegroundColor Green
