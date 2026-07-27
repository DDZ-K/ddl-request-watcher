#Requires -Version 5.1
# Service wrapper: keep process alive if main script exits/throws
$ErrorActionPreference = 'Continue'
$Root = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$Main = Join-Path $Root 'Watch-DDL-Request.ps1'
$Log = Join-Path $Root 'logs\service-wrapper.log'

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

Set-Location -LiteralPath $Root
Write-WrapLog ("service wrapper start root={0}" -f $Root)

while ($true) {
    try {
        Write-WrapLog 'launch Watch-DDL-Request.ps1'
        & $Main
        Write-WrapLog ("main returned exit={0}" -f $LASTEXITCODE)
    } catch {
        Write-WrapLog ("main exception: {0}" -f $_.Exception.Message)
    }
    Write-WrapLog 'restart in 5s'
    Start-Sleep -Seconds 5
}
