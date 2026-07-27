# -*- coding: utf-8 -*-
import json
import shutil
import subprocess
import time
from pathlib import Path

root = Path(r"E:\Download\AI\projects\ddl-request-watcher")
watch = root / "_t_line" / "Line_192"
out = root / "_t_out"
shutil.rmtree(watch.parent, ignore_errors=True)
shutil.rmtree(out, ignore_errors=True)

req = watch / "2026" / "07" / "27" / "0100_1_1_1" / "partReceived" / "ES-1"
req.mkdir(parents=True)
(req / "Request_testguid.xml").write_text(
    '<?xml version="1.0"?><r>ok</r>\n', encoding="utf-8"
)
(req / "Response_testguid.xml").write_text(
    '<?xml version="1.0"?><r>no</r>\n', encoding="utf-8"
)
req2 = watch / "2026" / "07" / "27" / "0070_1_1_1" / "partReceived" / "ES-1"
req2.mkdir(parents=True)
(req2 / "Request_other.xml").write_text(
    '<?xml version="1.0"?><r>x</r>\n', encoding="utf-8"
)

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
    "StartupScan": True,
    "ReadyBudgetMs": 800,
    "MinFileBytes": 16,
    "IncludeSubfoldersUnderPart": True,
    "SkipIfSameSizeExists": True,
    "PollIntervalSec": 0,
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
time.sleep(4)
ps.terminate()
try:
    o, _ = ps.communicate(timeout=5)
except subprocess.TimeoutExpired:
    ps.kill()
    o, _ = ps.communicate(timeout=3)
print(o)

dest = (
    out
    / "2026"
    / "07"
    / "27"
    / "0100_1_1_1"
    / "partReceived"
    / "ES-1"
    / "Request_testguid.xml"
)
print("dest exists", dest.is_file(), dest)
print("response leaked", list(out.rglob("Response_*")))
print("other station", list(out.rglob("*other*")))

cfg_path.write_text(bak, encoding="utf-8")
ok = (
    dest.is_file()
    and not list(out.rglob("Response_*"))
    and not list(out.rglob("*other*"))
)
shutil.rmtree(watch.parent, ignore_errors=True)
shutil.rmtree(out, ignore_errors=True)
print("PASS" if ok else "FAIL")
raise SystemExit(0 if ok else 1)
