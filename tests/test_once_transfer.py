# -*- coding: utf-8 -*-
"""Regression: successful copy once; deleting destination must not re-copy same source version."""
from __future__ import annotations

import json
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path


def write_xml(p: Path, body: str = "<root/>") -> None:
    p.parent.mkdir(parents=True, exist_ok=True)
    p.write_text(f'<?xml version="1.0"?>\n{body}\n', encoding="utf-8")


def main() -> int:
    root = Path(__file__).resolve().parents[1]
    script = root / "Watch-DDL-Request.ps1"
    if not script.is_file():
        print("FAIL: missing", script)
        return 2

    tmp = Path(tempfile.mkdtemp(prefix="ddl-once-"))
    watch = tmp / "watch"
    out = tmp / "out"
    station = "0100_1_1_1"
    src = watch / "2026" / "07" / "28" / station / "partReceived" / "ES-1" / "Request_once.xml"
    write_xml(src, "<partReceived identifier='x'/>")

    cfg = {
        "WatchRoot": str(watch).replace("\\", "/"),
        "OutputRoot": str(out).replace("\\", "/"),
        "StationIds": [station],
        "StationIdMode": "list",
        "PartFolderName": "partReceived",
        "FileNamePrefix": "Request_",
        "FileExtensions": [".xml"],
        "PreserveRelativePath": True,
        "CopyNotMove": True,
        "IncludeSubfoldersUnderPart": True,
        "SkipIfSameSizeExists": True,
        "ReadyBudgetMs": 500,
        "SizeStableChecks": 1,
        "SizeStableIntervalMs": 30,
        "RetryDelayMs": 30,
        "MaxRetries": 5,
        "DebounceMs": 50,
        "MinFileBytes": 8,
        "StartupScan": False,
        "OnlyNewAfterStart": True,
        "NewFileGraceSec": 2,
        "PollIntervalSec": 1,
        "MaxLogLines": 100,
    }
    cfg_path = tmp / "config.json"
    cfg_path.write_text(json.dumps(cfg, indent=2), encoding="utf-8")

    # Run watcher from tmp with config next to a copy of script? Script looks for config next to itself.
    # So copy script into tmp.
    work = tmp / "app"
    work.mkdir()
    shutil.copy2(script, work / "Watch-DDL-Request.ps1")
    (work / "config.json").write_text(json.dumps(cfg, indent=2), encoding="utf-8")

    # Ensure source dir exists but write the file AFTER watcher session starts
    # so OnlyNewAfterStart accepts it.
    src.parent.mkdir(parents=True, exist_ok=True)
    out.mkdir(parents=True, exist_ok=True)

    ps = [
        "powershell.exe",
        "-NoProfile",
        "-ExecutionPolicy",
        "Bypass",
        "-File",
        str(work / "Watch-DDL-Request.ps1"),
    ]
    log = work / "watch_log.txt"
    proc = subprocess.Popen(ps, cwd=str(work), stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    try:
        time.sleep(1.5)
        write_xml(src, "<partReceived identifier='x'/>")
        dest = out / station / "partReceived" / "ES-1" / "Request_once.xml"
        deadline = time.time() + 20
        while time.time() < deadline and not dest.is_file():
            time.sleep(0.25)
        if not dest.is_file():
            print("FAIL: first copy did not appear", dest)
            if log.is_file():
                print("--- watch_log ---")
                print(log.read_text(encoding="utf-8", errors="replace")[-2000:])
            return 1
        print("PASS: first copy present")

        dest.unlink()
        time.sleep(3.5)  # > one poll cycle
        if dest.is_file():
            print("FAIL: destination was re-copied after delete")
            return 1
        print("PASS: no re-copy after destination delete")

        # Rewrite source (newer mtime) should allow re-copy
        time.sleep(0.3)
        write_xml(src, "<partReceived identifier='y'/>")
        # bump mtime explicitly on Windows
        try:
            import os
            now = time.time()
            os.utime(src, (now, now))
        except Exception:
            pass
        deadline = time.time() + 20
        while time.time() < deadline and not dest.is_file():
            time.sleep(0.25)
        if not dest.is_file():
            print("FAIL: rewrite of source should re-copy")
            if log.is_file():
                print("--- watch_log ---")
                print(log.read_text(encoding="utf-8", errors="replace")[-2000:])
            return 1
        print("PASS: rewritten source re-copied once")
        return 0
    finally:
        proc.terminate()
        try:
            proc.wait(timeout=5)
        except Exception:
            proc.kill()
        shutil.rmtree(tmp, ignore_errors=True)


if __name__ == "__main__":
    sys.exit(main())
