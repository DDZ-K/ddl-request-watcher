# -*- coding: utf-8 -*-
from pathlib import Path
import json
import subprocess

root = Path(r"E:\Download\AI\projects\ddl-request-watcher")
p = root / "Watch-DDL-Request.ps1"
t = p.read_text(encoding="utf-8-sig")
lines = [ln for ln in t.splitlines() if ln.strip() != ""]
out = []
for ln in lines:
    if ln.startswith("function ") and out:
        out.append("")
    if ln.startswith("# =====") and out and out[-1] != "":
        out.append("")
    if ln.startswith("# --------------------") and out:
        out.append("")
    out.append(ln)
t = "\r\n".join(out) + "\r\n"


def replace_func(text: str, name: str, new_body: str) -> str:
    key = f"function {name}"
    s = text.find(key)
    if s < 0:
        raise SystemExit(f"missing {name}")
    brace = text.find("{", s)
    depth = 0
    e = None
    for j in range(brace, len(text)):
        if text[j] == "{":
            depth += 1
        elif text[j] == "}":
            depth -= 1
            if depth == 0:
                e = j + 1
                break
    nb = new_body.replace("\n", "\r\n")
    if not nb.endswith("\r\n"):
        nb += "\r\n"
    return text[:s] + nb + text[e:]


# Rename logic: Invoke-StartupScan becomes general scan; StartupScan only gates initial call
t = replace_func(
    t,
    "Invoke-StartupScan",
    r"""function Invoke-FolderScan {
    param(
        [string]$Reason = 'scan'
    )
    $prefix = [string]$script:Cfg['FileNamePrefix']
    $part = [string]$script:Cfg['PartFolderName']
    $count = 0
    $matched = 0

    if (-not (Test-Path -LiteralPath $script:WatchRootFull -PathType Container)) {
        Write-WatchLog -Status '信息' -Message ("{0}: WatchRoot not ready" -f $Reason)
        return
    }

    $partDirs = @()
    try {
        $partDirs = @(Get-ChildItem -LiteralPath $script:WatchRootFull -Directory -Recurse -ErrorAction SilentlyContinue |
                Where-Object { $_.Name.Equals($part, [System.StringComparison]::OrdinalIgnoreCase) })
    } catch {
        Write-WatchLog -Status '失败' -Message ("{0}: list partReceived failed: {1}" -f $Reason, $_.Exception.Message)
        return
    }

    foreach ($partDir in $partDirs) {
        $station = $partDir.Parent.Name
        if (-not (Test-StationAllowed -StationId $station)) { continue }

        $files = @()
        try {
            $files = @(Get-ChildItem -LiteralPath $partDir.FullName -File -Recurse:([bool]$script:Cfg['IncludeSubfoldersUnderPart']) -ErrorAction SilentlyContinue |
                Where-Object {
                    $_.Name.StartsWith($prefix, [System.StringComparison]::OrdinalIgnoreCase) -and
                    $script:ExtSet.ContainsKey($_.Extension.ToLowerInvariant())
                })
        } catch { continue }

        foreach ($f in $files) {
            $count++
            if (Test-IsTargetFile -FullPath $f.FullName) {
                Invoke-ProcessFile -Path $f.FullName
                $matched++
            }
        }
    }
    # 轮询时少刷日志：仅有匹配或每 60 次打印
    if ($matched -gt 0 -or $Reason -eq 'startup') {
        Write-WatchLog -Status '信息' -Message ("{0} done; candidates={1}; matched={2}; partDirs={3}" -f $Reason, $count, $matched, $partDirs.Count)
    }
}

function Invoke-StartupScan {
    if (-not [bool]$script:Cfg['StartupScan']) {
        Write-WatchLog -Status '信息' -Message 'startup scan skipped (StartupScan=false; only new files after start)'
        return
    }
    Invoke-FolderScan -Reason 'startup'
}""",
)

# Fix main loop: call Invoke-FolderScan for poll instead of Invoke-StartupScan
t = t.replace(
    "Invoke-StartupScan\r\n            }\r\n        }\r\n        if (((Get-Date) - $script:LastGc)",
    "Invoke-FolderScan -Reason 'poll'\r\n            }\r\n        }\r\n        if (((Get-Date) - $script:LastGc)",
)
# also replace any remaining poll call
if "Invoke-StartupScan" in t[t.find("$pollSec") :]:
    # replace in poll block only - already tried
    t = t.replace(
        "$lastPoll = Get-Date\r\n                Invoke-StartupScan",
        "$lastPoll = Get-Date\r\n                Invoke-FolderScan -Reason 'poll'",
    )

# Replace watcher init with resilient version
old_w = """$watcher = New-Object System.IO.FileSystemWatcher
$watcher.Path = $script:WatchRootFull
$watcher.IncludeSubdirectories = $true
$watcher.Filter = '*.*'
$watcher.NotifyFilter = [IO.NotifyFilters]::FileName -bor [IO.NotifyFilters]::DirectoryName -bor [IO.NotifyFilters]::LastWrite -bor [IO.NotifyFilters]::Size
$watcher.InternalBufferSize = 65536
$watcher.EnableRaisingEvents = $true
Register-ObjectEvent $watcher Created -SourceIdentifier 'DDL.Created' | Out-Null
Register-ObjectEvent $watcher Changed -SourceIdentifier 'DDL.Changed' | Out-Null
Register-ObjectEvent $watcher Renamed -SourceIdentifier 'DDL.Renamed' | Out-Null
Register-ObjectEvent $watcher Error   -SourceIdentifier 'DDL.Error'   | Out-Null
$lastPoll = Get-Date
$pollSec = [int]$script:Cfg['PollIntervalSec']
try {
    while ($true) {
"""
old_w = old_w.replace("\n", "\r\n")

new_w = r"""$watcher = $null
$script:UseWatcher = $false
try {
    if (Test-Path -LiteralPath $script:WatchRootFull -PathType Container) {
        $watcher = New-Object System.IO.FileSystemWatcher
        $watcher.Path = $script:WatchRootFull
        $watcher.IncludeSubdirectories = $true
        $watcher.Filter = '*.*'
        $watcher.NotifyFilter = [IO.NotifyFilters]::FileName -bor [IO.NotifyFilters]::DirectoryName -bor [IO.NotifyFilters]::LastWrite -bor [IO.NotifyFilters]::Size
        $watcher.InternalBufferSize = 65536
        $watcher.EnableRaisingEvents = $true
        Register-ObjectEvent $watcher Created -SourceIdentifier 'DDL.Created' | Out-Null
        Register-ObjectEvent $watcher Changed -SourceIdentifier 'DDL.Changed' | Out-Null
        Register-ObjectEvent $watcher Renamed -SourceIdentifier 'DDL.Renamed' | Out-Null
        Register-ObjectEvent $watcher Error   -SourceIdentifier 'DDL.Error'   | Out-Null
        $script:UseWatcher = $true
        Write-Host '[CONF] FileSystemWatcher ON' -ForegroundColor DarkGray
        Write-WatchLog -Status '信息' -Message 'FileSystemWatcher ON'
    }
} catch {
    $script:UseWatcher = $false
    Write-Host ("[CONF] FileSystemWatcher OFF: {0}" -f $_.Exception.Message) -ForegroundColor Yellow
    Write-WatchLog -Status '信息' -Message ("FileSystemWatcher OFF, poll-only: {0}" -f $_.Exception.Message)
}

$lastPoll = Get-Date
$pollSec = [int]$script:Cfg['PollIntervalSec']
# 服务/UNC：无监视器时强制至少 1 秒轮询，避免空转后进程被误判
if (-not $script:UseWatcher -and $pollSec -le 0) {
    $pollSec = 1
    $script:Cfg['PollIntervalSec'] = 1
    Write-Host '[CONF] poll forced to 1s (no FileSystemWatcher)' -ForegroundColor Yellow
}

Write-WatchLog -Status '信息' -Message ("loop start watcher={0} poll={1}s" -f $script:UseWatcher, $pollSec)

try {
    while ($true) {
"""
new_w = new_w.replace("\n", "\r\n")
if old_w not in t:
    # fuzzy find
    a = t.find("$watcher = New-Object System.IO.FileSystemWatcher")
    b = t.find("try {\r\n    while ($true) {")
    if a < 0 or b < 0:
        raise SystemExit(f"watcher block missing a={a} b={b}")
    # include through try {
    b2 = b + len("try {\r\n    while ($true) {")
    t = t[:a] + new_w + t[b2:]
else:
    t = t.replace(old_w, new_w, 1)

# finally block already disposes watcher - OK with null checks

# Top-level: wrap throws after config with less fatal for service? Keep throws for bad config.

# Write-Host under service redirected - OK

p.write_text(t, encoding="utf-8-sig")
print("FolderScan", "function Invoke-FolderScan" in t)
print("poll FolderScan", "Invoke-FolderScan -Reason 'poll'" in t)
print("UseWatcher", "$script:UseWatcher" in t)

r = subprocess.run(
    [
        "powershell.exe",
        "-NoProfile",
        "-ExecutionPolicy",
        "Bypass",
        "-File",
        str(root / "tools" / "_parse_check.ps1"),
    ],
    capture_output=True,
    text=True,
    encoding="utf-8",
    errors="replace",
)
print(r.stdout, r.returncode)
if r.returncode != 0:
    print(r.stderr)
    raise SystemExit(1)
