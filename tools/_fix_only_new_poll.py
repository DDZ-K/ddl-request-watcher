# -*- coding: utf-8 -*-
from pathlib import Path
import json
import subprocess

p = Path(r"E:\Download\AI\projects\ddl-request-watcher\Watch-DDL-Request.ps1")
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

# defaults
t = t.replace(
    "StartupScan                = $true",
    "StartupScan                = $false  # 不扫历史；只跟启动后的更新",
)
t = t.replace(
    "PollIntervalSec            = 0",
    "PollIntervalSec            = 1     # 秒；1=每秒扫；0=仅事件(本地盘)",
)

# insert OnlyNewAfterStart into DefaultConfig after StartupScan line
if "OnlyNewAfterStart" not in t:
    t = t.replace(
        "StartupScan                = $false  # 不扫历史；只跟启动后的更新\r\n",
        "StartupScan                = $false  # 不扫历史；启动全量扫仅当 true\r\n"
        "    OnlyNewAfterStart         = $true  # 只处理启动时刻之后新建/修改的文件\r\n"
        "    NewFileGraceSec           = 1     # 时钟偏差宽限（秒）\r\n",
    )

# bool coerce list
t = t.replace(
    "'IncludeSubfoldersUnderPart', 'SkipIfSameSizeExists', 'StartupScan'",
    "'IncludeSubfoldersUnderPart', 'SkipIfSameSizeExists', 'StartupScan', 'OnlyNewAfterStart'",
)
# int list
t = t.replace(
    "'MaxRetries', 'DebounceMs', 'MinFileBytes', 'PollIntervalSec', 'MaxLogLines'",
    "'MaxRetries', 'DebounceMs', 'MinFileBytes', 'PollIntervalSec', 'MaxLogLines', 'NewFileGraceSec'",
)

# UNC auto poll 15 -> 1 when unset/0... user wants 1s. If they set PollIntervalSec explicitly keep it.
# Current: if PollIntervalSec -le 0 then set 15. Change to: if le 0 set 1 for UNC
t = t.replace(
    "$script:Cfg['PollIntervalSec'] = 15\r\n        Write-Host '[CONF] PollIntervalSec auto=15s for UNC reliability' -ForegroundColor DarkCyan",
    "$script:Cfg['PollIntervalSec'] = 1\r\n        Write-Host '[CONF] PollIntervalSec auto=1s for UNC reliability' -ForegroundColor DarkCyan",
)

# Session start variable near other script: vars
if "$script:SessionStart" not in t:
    t = t.replace(
        "$script:OutputRootFull = $null\r\n",
        "$script:OutputRootFull = $null\r\n$script:SessionStart = $null\r\n",
    )

# After path conf printed, set SessionStart
marker = "Write-Host (\"[CONF] OutputRoot= {0}\" -f $script:OutputRootFull) -ForegroundColor DarkGray"
if marker in t and "SessionStart =" not in t[t.find(marker) : t.find(marker) + 400]:
    t = t.replace(
        marker,
        marker
        + "\r\n$script:SessionStart = Get-Date\r\n"
        + "Write-Host (\"[CONF] SessionStart={0:yyyy-MM-dd HH:mm:ss} OnlyNew={1} StartupScan={2} Poll={3}s\" -f $script:SessionStart, $script:Cfg['OnlyNewAfterStart'], $script:Cfg['StartupScan'], $script:Cfg['PollIntervalSec']) -ForegroundColor DarkGray",
    )

# Gate in Invoke-ProcessFile after Test-IsTargetFile
old = """    if (-not (Test-IsTargetFile -FullPath $full)) { return }
    $key = $full.ToLowerInvariant()
"""
if old not in t:
    # try without extra spaces
    old = "    if (-not (Test-IsTargetFile -FullPath $full)) { return }\r\n    $key = $full.ToLowerInvariant()\r\n"
new = """    if (-not (Test-IsTargetFile -FullPath $full)) { return }

    # 只拷贝本脚本启动之后新建/修改的文件（不回溯历史）
    if ([bool]$script:Cfg['OnlyNewAfterStart'] -and $null -ne $script:SessionStart) {
        try {
            $item = Get-Item -LiteralPath $full -Force
            $ft = $item.LastWriteTime
            if ($item.CreationTime -gt $ft) { $ft = $item.CreationTime }
            $grace = [int]$script:Cfg['NewFileGraceSec']
            if ($grace -lt 0) { $grace = 0 }
            $cutoff = $script:SessionStart.AddSeconds(-$grace)
            if ($ft -lt $cutoff) {
                return
            }
        } catch {
            return
        }
    }

    $key = $full.ToLowerInvariant()
"""
new = new.replace("\n", "\r\n")
if old not in t:
    raise SystemExit("process gate anchor missing")
t = t.replace(old, new, 1)

# Startup scan message when disabled
# already returns early if StartupScan false - good
# When StartupScan true but OnlyNewAfterStart, gate still applies - good

# Log line at service start already exists

p.write_text(t, encoding="utf-8-sig")
print("OnlyNewAfterStart in file", "OnlyNewAfterStart" in t)
print("SessionStart set", "$script:SessionStart = Get-Date" in t)
print("Poll auto 1", "auto=1s" in t)
print("StartupScan false default", "StartupScan                = $false" in t)

r = subprocess.run(
    [
        "powershell.exe",
        "-NoProfile",
        "-ExecutionPolicy",
        "Bypass",
        "-File",
        str(p.parent / "tools" / "_parse_check.ps1"),
    ],
    capture_output=True,
    text=True,
    encoding="utf-8",
    errors="replace",
)
print(r.stdout, r.stderr, r.returncode)
if r.returncode != 0:
    raise SystemExit(1)

# config
cfg = {
    "WatchRoot": r"\\10.179.248.17\alr\logfiles\DirectDataLink_Underfill\XML_Sorted\Line_192",
    "OutputRoot": "C:/VI/VIxml",
    "StationIds": ["0100_1_1_1"],
    "StationIdMode": "list",
    "PartFolderName": "partReceived",
    "FileNamePrefix": "Request_",
    "FileExtensions": [".xml"],
    "PreserveRelativePath": True,
    "CopyNotMove": True,
    "UseDateFolders": False,
    "IncludeSubfoldersUnderPart": True,
    "SkipIfSameSizeExists": True,
    "ReadyBudgetMs": 800,
    "SizeStableChecks": 2,
    "SizeStableIntervalMs": 80,
    "RetryDelayMs": 100,
    "MaxRetries": 12,
    "DebounceMs": 300,
    "MinFileBytes": 16,
    "StartupScan": False,
    "OnlyNewAfterStart": True,
    "NewFileGraceSec": 1,
    "PollIntervalSec": 1,
    "MaxLogLines": 300,
}
for n in ["config.json", "config.example.json"]:
    Path(r"E:\Download\AI\projects\ddl-request-watcher" / Path(n)).write_text(
        json.dumps(cfg, indent=2, ensure_ascii=False) + "\n", encoding="utf-8"
    )
print("config written")
