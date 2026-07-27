# -*- coding: utf-8 -*-
"""Ad-hoc verify + UTF-8 BOM for ddl-request-watcher."""
from __future__ import annotations

import json
import shutil
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(r"E:\Download\AI\projects\ddl-request-watcher")
TEST = ROOT / "_test_sandbox"
WATCH = TEST / "XML_Sorted" / "Line_192"
OUT = TEST / "out"
CFG_BAK = ROOT / "config.json.bak_verify"
CFG = ROOT / "config.json"


def bom_ps1() -> None:
    for p in ROOT.glob("*.ps1"):
        data = p.read_bytes()
        text = data.decode("utf-8-sig")
        p.write_text(text, encoding="utf-8-sig")
        assert p.read_bytes()[:3] == b"\xef\xbb\xbf", p
        print("BOM OK", p.name)


def parse_ps1() -> None:
    root = str(ROOT).replace("'", "''")
    ps = f"""
$files = Get-ChildItem -LiteralPath '{root}' -Filter '*.ps1' -File
$err = $false
foreach ($f in $files) {{
  $tokens = $null; $errors = $null
  [void][System.Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$tokens, [ref]$errors)
  if ($errors -and $errors.Count -gt 0) {{
    $err = $true
    Write-Host ("PARSE FAIL " + $f.Name)
    $errors | ForEach-Object {{ Write-Host $_.ToString() }}
  }} else {{
    Write-Host ("PARSE OK " + $f.Name)
  }}
}}
if ($err) {{ exit 1 }} else {{ exit 0 }}
"""
    r = subprocess.run(
        ["powershell.exe", "-NoProfile", "-ExecutionPolicy", "Bypass", "-Command", ps],
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="replace",
    )
    print(r.stdout)
    print(r.stderr)
    if r.returncode != 0:
        raise SystemExit("ParseFile failed")


def write_xml(path: Path, body: str = "hello") -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    # simulate 0-byte then write
    path.write_bytes(b"")
    time.sleep(0.05)
    path.write_text(f'<?xml version="1.0"?><root>{body}</root>\n', encoding="utf-8")


def main() -> None:
    bom_ps1()
    parse_ps1()

    if TEST.exists():
        shutil.rmtree(TEST, ignore_errors=True)
    shutil.rmtree(OUT, ignore_errors=True)

    # tree
    req_dir = WATCH / "0100_1_1_1" / "partReceived" / "ES-1"
    other = WATCH / "0100_1_1_1" / "partReceived" / "ES-1"
    write_xml(req_dir / "Request_10.179.215.155_testguid-aaa.xml", "A")
    write_xml(other / "Response_10.179.215.155_testguid-aaa.xml", "R")  # should NOT copy
    write_xml(WATCH / "0070_1_1_1" / "partReceived" / "ES-1" / "Request_other-station.xml", "B")  # list mode skip
    write_xml(WATCH / "0100_1_1_1" / "dataUploadRequired" / "Request_wrongfolder.xml", "C")  # wrong folder

    orig = CFG.read_text(encoding="utf-8")
    CFG_BAK.write_text(orig, encoding="utf-8")
    cfg = {
        "WatchRoot": str(WATCH),
        "OutputRoot": str(OUT),
        "StationIds": ["0100_1_1_1"],
        "StationIdMode": "list",
        "PartFolderName": "partReceived",
        "FileNamePrefix": "Request_",
        "FileExtensions": [".xml"],
        "PreserveRelativePath": True,
        "CopyNotMove": True,
        "UseDateFolders": False,
        "StartupScan": True,
        "ReadyBudgetMs": 1000,
        "SizeStableChecks": 2,
        "SizeStableIntervalMs": 40,
        "DebounceMs": 100,
        "MinFileBytes": 16,
        "SkipIfSameSizeExists": True,
        "MaxLogLines": 300,
        "PollIntervalSec": 0,
        "IncludeSubfoldersUnderPart": True,
    }
    CFG.write_text(json.dumps(cfg, ensure_ascii=False, indent=2), encoding="utf-8")

    # run watcher briefly with startup scan only then kill — use job
    ps1 = ROOT / "Watch-DDL-Request.ps1"
    proc = subprocess.Popen(
        [
            "powershell.exe",
            "-NoLogo",
            "-NoProfile",
            "-ExecutionPolicy",
            "Bypass",
            "-File",
            str(ps1),
        ],
        cwd=str(ROOT),
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        text=True,
        encoding="utf-8",
        errors="replace",
    )
    try:
        time.sleep(3.5)
        # drop a new request while running
        write_xml(req_dir / "Request_live_drop.xml", "LIVE")
        time.sleep(2.5)
    finally:
        proc.terminate()
        try:
            out, _ = proc.communicate(timeout=5)
        except subprocess.TimeoutExpired:
            proc.kill()
            out, _ = proc.communicate(timeout=3)
        print("--- watcher output (tail) ---")
        print("\n".join((out or "").splitlines()[-40:]))

    # restore config
    CFG.write_text(orig, encoding="utf-8")
    if CFG_BAK.exists():
        CFG_BAK.unlink()

    # checks
    expected1 = OUT / "0100_1_1_1" / "partReceived" / "ES-1" / "Request_10.179.215.155_testguid-aaa.xml"
    expected2 = OUT / "0100_1_1_1" / "partReceived" / "ES-1" / "Request_live_drop.xml"
    bad1 = list(OUT.rglob("Response_*.xml"))
    bad2 = list(OUT.rglob("*other-station*"))
    bad3 = list(OUT.rglob("*wrongfolder*"))

    print("exists startup?", expected1.is_file(), expected1)
    print("exists live?", expected2.is_file(), expected2)
    print("response leaked?", bad1)
    print("other station leaked?", bad2)
    print("wrong folder leaked?", bad3)
    print("source kept?", (req_dir / "Request_live_drop.xml").is_file())

    fails = []
    if not expected1.is_file():
        fails.append("startup Request not copied")
    if not expected2.is_file():
        fails.append("live Request not copied")
    if bad1:
        fails.append("Response should not copy")
    if bad2:
        fails.append("other station should not copy in list mode")
    if bad3:
        fails.append("non-partReceived should not copy")
    if not (req_dir / "Request_live_drop.xml").is_file():
        fails.append("source not kept")

    # status script
    r = subprocess.run(
        [
            "powershell.exe",
            "-NoProfile",
            "-ExecutionPolicy",
            "Bypass",
            "-File",
            str(ROOT / "Status-Watcher.ps1"),
        ],
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="replace",
    )
    print("status after stop:", r.returncode, r.stdout.strip())
    if r.returncode == 0:
        fails.append("status should be NOT running after kill")

    if fails:
        print("FAIL:", fails)
        # keep sandbox for debug
        raise SystemExit(1)
    print("ADHOC PASS")
    shutil.rmtree(TEST, ignore_errors=True)


if __name__ == "__main__":
    main()
