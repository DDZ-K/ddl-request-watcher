#Requires -Version 5.1
# 服务入口：捕获异常，避免 NSSM 一启动就 STOPPED
$ErrorActionPreference = 'Continue'
$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$Main = Join-Path $ScriptDir 'Watch-DDL-Request.ps1'
$Log = Join-Path $ScriptDir 'logs\service-wrapper.log'

function Write-WrapLog([string]$Msg) {
    try {
        $dir = Split-Path -Parent $Log
        if (-not (Test-Path -LiteralPath $dir)) {
            New-Item -ItemType Directory -Path $dir -Force | Out-Null
        }
        $line = '[{0}] {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Msg
        Add-Content -LiteralPath $Log -Value $line -Encoding UTF8 -ErrorAction SilentlyContinue
    } catch { }
}

if (-not (Test-Path -LiteralPath $Main -PathType Leaf)) {
    Write-WrapLog ("missing main script: {0}" -f $Main)
    Start-Sleep -Seconds 30
    exit 1
}

Write-WrapLog 'service wrapper start'
while ($true) {
    try {
        Write-WrapLog 'launch Watch-DDL-Request.ps1'
        # 同进程点用主脚本（. 点源），这样服务内保持一个 powershell 常驻
        # 若主脚本正常 while 循环，不会返回；若 throw/exit 则捕获后重启
        & $Main
        $code = $LASTEXITCODE
        Write-WrapLog ("main returned exit={0}" -f $code)
    } catch {
        Write-WrapLog ("main exception: {0}" -f $_.Exception.Message)
    }
    Write-WrapLog 'restart in 5s'
    Start-Sleep -Seconds 5
}
