# -*- coding: utf-8 -*-
import json
import shutil
import subprocess
import time
from datetime import datetime, timedelta
from pathlib import Path

root = Path(r"E:\Download\AI\projects\ddl-request-watcher")
watch = root / "_t_line" / "Line_192"
out = root / "_t_out"
shutil.rmtree(watch.parent, ignore_errors=True)
shutil.rmtree(out, ignore_errors=True)

req = watch / "2026" / "07" / "27" / "0100_1_1_1" / "partReceived" / "ES-1"
req.mkdir(parents=True)

old = req / "Request_old.xml"
old.write_text('<?xml version="1.0"?><r>old</r>\n', encoding="utf-8")
# backdate
import os
past = time.time() - 3600
os.utime(old, (past, past))

cfg_path = root / "config.json"
bak = cfg_path.read_text(encoding="utf-8")
cfg = {
    "WatchRoot": watch.as_posix(),
    "OutputRoot": out.as_posix(),
    "StationIds": ["0100_1_1_1"],
    "StationIdMode": "list",
    "PartFolderName": "partReceived",
    "FileNamePrefix": "Request_",
    "FileExtensions": [".xml"],
    "PreserveRelativePath": True,
    "CopyNotMove": True,
    "StartupScan": False,
    "OnlyNewAfterStart": True,
    "NewFileGraceSec": 1,
    "PollIntervalSec": 1,
    "ReadyBudgetMs": 800,
    "MinFileBytes": 16,
    "IncludeSubfoldersUnderPart": True,
    "SkipIfSameSizeExists": True,
}
cfg_path.write_text(json.dumps(cfg, indent=2), encoding="utf-8")

ps = subprocess.Popen(
    [
        "powershell.exe",
        "-NoLogo",
        "-NoProfile",
        "-ExecutionPolicy",
        "Bypass",
        "-File",
        str(root / "Watch-DDL-Request.ps1"),
    ],
    cwd=str(root),
    stdout=subprocess.PIPE,
    stderr=subprocess.STDOUT,
    text=True,
    encoding="utf-8",
    errors="replace",
)
time.sleep(2.5)
# drop new file after start
newf = req / "Request_new.xml"
newf.write_text('<?xml version="1.0"?><r>new</r>\n', encoding="utf-8")
time.sleep(3)
ps.terminate()
try:
    o, _ = ps.communicate(timeout=5)
except subprocess.TimeoutExpired:
    ps.kill()
    o, _ = ps.communicate(timeout=3)
print(o)

old_out = list(out.rglob("Request_old.xml"))
new_out = list(out.rglob("Request_new.xml"))
print("old copied?", old_out)
print("new copied?", new_out)
print("poll conf in out?", "Poll=" in o or "PollInterval" in o or "Poll=1" in o or "auto=1s" in o or "Poll=1s" in o)

cfg_path.write_text(bak, encoding="utf-8")
shutil.rmtree(watch.parent, ignore_errors=True)
shutil.rmtree(out, ignore_errors=True)

ok = (not old_out) and bool(new_out)
print("PASS" if ok else "FAIL")
raise SystemExit(0 if ok else 1)
