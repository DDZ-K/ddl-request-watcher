# -*- coding: utf-8 -*-
import json
import shutil
import subprocess
import time
from pathlib import Path

root = Path(r"E:\Download\AI\projects\ddl-request-watcher")
watch = root / "_t_watch"
out = root / "_t_out"
watch.mkdir(exist_ok=True)
out.mkdir(exist_ok=True)
cfg_path = root / "config.json"
bak = cfg_path.read_text(encoding="utf-8")


def run_watcher(seconds=2.5):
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
    time.sleep(seconds)
    ps.terminate()
    try:
        text, _ = ps.communicate(timeout=5)
    except subprocess.TimeoutExpired:
        ps.kill()
        text, _ = ps.communicate(timeout=3)
    return text or ""


cfg_ok = {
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
    "ReadyBudgetMs": 500,
    "MinFileBytes": 16,
}
cfg_path.write_text(json.dumps(cfg_ok, indent=2), encoding="utf-8")
out1 = run_watcher()
print("--- OK cfg ---")
print("\n".join(out1.splitlines()[:25]))
assert "E:\\path\\to" not in out1, out1
assert "loaded config.json" in out1
assert "_t_watch" in out1

w = str(watch)
o = str(out)
broken = (
    "{\n"
    f'  "WatchRoot": "{w}",\n'
    f'  "OutputRoot": "{o}",\n'
    '  "StationIds": ["0100_1_1_1"],\n'
    '  "StationIdMode": "list",\n'
    '  "PartFolderName": "partReceived",\n'
    '  "FileNamePrefix": "Request_",\n'
    '  "FileExtensions": [".xml"],\n'
    '  "StartupScan": false\n'
    "}\n"
)
cfg_path.write_text(broken, encoding="utf-8")
print("broken head:", broken[:120])
out2 = run_watcher()
print("--- broken cfg ---")
print("\n".join(out2.splitlines()[:30]))
assert "E:\\path\\to" not in out2
assert ("auto-repaired" in out2) or ("loaded config.json" in out2)
assert "_t_watch" in out2

cfg_path.write_text(bak, encoding="utf-8")
shutil.rmtree(watch, ignore_errors=True)
shutil.rmtree(out, ignore_errors=True)
print("TEST_PASS")
