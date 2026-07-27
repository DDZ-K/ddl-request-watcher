# -*- coding: utf-8 -*-
from pathlib import Path
import re
import subprocess

ROOT = Path(__file__).resolve().parents[1]
p = ROOT / "Watch-DDL-Request.ps1"
text = p.read_text(encoding="utf-8-sig")

# Drop pure-empty lines (file was double-spaced)
lines = [ln for ln in text.splitlines() if ln.strip() != ""]
out_lines = []
for ln in lines:
    if ln.startswith("function ") and out_lines:
        out_lines.append("")
    if ln.startswith("# =====") and out_lines and out_lines[-1] != "":
        out_lines.append("")
    if ln.startswith("# --------------------") and out_lines:
        out_lines.append("")
    out_lines.append(ln)
text = "\r\n".join(out_lines) + "\r\n"
print("collapsed lines", len(out_lines))

text = text.replace(
    "WatchRoot                  = 'E:\\path\\to\\logfiles\\DirectDataLink_Underfill\\XML_Sorted\\Line_192'",
    "WatchRoot                  = ''  # must set in config.json",
)
text = text.replace(
    "OutputRoot                 = 'E:\\Download\\AI\\TestOut\\ddl-request'",
    "OutputRoot                 = ''  # must set in config.json",
)

# Replace Get-MergedConfig via brace match
start = text.find("function Get-MergedConfig {")
if start < 0:
    raise SystemExit("no Get-MergedConfig")
brace_at = text.find("{", start)
depth = 0
end = None
for j in range(brace_at, len(text)):
    c = text[j]
    if c == "{":
        depth += 1
    elif c == "}":
        depth -= 1
        if depth == 0:
            end = j + 1
            break
if end is None:
    raise SystemExit("brace fail")

body = text[start:end]
idx = body.find("if ($cfg['StationIds']")
if idx < 0:
    raise SystemExit("stationids part missing")
tail = body[idx:]  # includes final }

new_head = r'''function Repair-JsonBackslashes {
    param([string]$Raw)
    # JSON requires \\ for a single backslash. Shop PCs often write C:\VI\... which breaks ConvertFrom-Json.
    if ([string]::IsNullOrEmpty($Raw)) { return $Raw }
    return [regex]::Replace($Raw, '(?<!\\)\\(?![\\/"bfnrtu])', '\\$&')
}

function Get-MergedConfig {
    $cfg = @{}
    foreach ($k in $DefaultConfig.Keys) { $cfg[$k] = $DefaultConfig[$k] }

    if (-not (Test-Path -LiteralPath $ConfigPath -PathType Leaf)) {
        Write-Host ("[ERROR] missing config.json: {0}" -f $ConfigPath) -ForegroundColor Red
        Write-Host "Edit config.json next to this script. Paths: use \\\\ or /" -ForegroundColor Yellow
        throw "config.json required"
    }

    $raw = Get-Content -LiteralPath $ConfigPath -Raw -Encoding UTF8
    if ([string]::IsNullOrWhiteSpace($raw)) { throw "config.json is empty" }

    $obj = $null
    $parseErr = $null
    try {
        $obj = $raw | ConvertFrom-Json -ErrorAction Stop
    } catch {
        $parseErr = $_.Exception.Message
        try {
            $fixed = Repair-JsonBackslashes -Raw $raw
            $obj = $fixed | ConvertFrom-Json -ErrorAction Stop
            Write-Host "[CONF] config.json had unescaped backslashes; auto-repaired for this run." -ForegroundColor Yellow
            Write-Host "[CONF] Tip: write C:\\\\VI\\\\out or C:/VI/out in JSON" -ForegroundColor DarkYellow
        } catch {
            Write-Host "[ERROR] config.json is invalid JSON (will NOT fall back to E: defaults)." -ForegroundColor Red
            Write-Host ("  error: {0}" -f $parseErr) -ForegroundColor Red
            Write-Host '  Example UNC:   "WatchRoot": "\\\\10.179.248.17\\share\\Line_192"' -ForegroundColor Yellow
            Write-Host '  Example local: "OutputRoot": "C:\\\\VI\\\\VIxml"' -ForegroundColor Yellow
            Write-Host '  Or slashes:    "OutputRoot": "C:/VI/VIxml"' -ForegroundColor Yellow
            throw "config.json parse failed"
        }
    }

    $j = ConvertTo-Hashtable $obj
    foreach ($k in $j.Keys) { $cfg[$k] = $j[$k] }
    Write-Host ("[CONF] loaded config.json -> {0}" -f $ConfigPath) -ForegroundColor DarkGray

    '''
new_head = new_head.replace("\n", "\r\n")
new_body = new_head + tail
text = text[:start] + new_body + text[end:]

# Path assignment
old1 = (
    "$script:WatchRootFull = [System.IO.Path]::GetFullPath([string]$script:Cfg['WatchRoot'])\r\n"
    "$script:OutputRootFull = [System.IO.Path]::GetFullPath([string]$script:Cfg['OutputRoot'])"
)
new_paths = r'''$wr = [string]$script:Cfg['WatchRoot']
$or = [string]$script:Cfg['OutputRoot']
if ([string]::IsNullOrWhiteSpace($wr) -or [string]::IsNullOrWhiteSpace($or)) {
    Write-Host '[ERROR] WatchRoot and OutputRoot must be set in config.json' -ForegroundColor Red
    throw 'WatchRoot/OutputRoot empty'
}
# allow C:/VI/...
$wr = $wr.Trim().Replace('/', '\')
$or = $or.Trim().Replace('/', '\')
$script:Cfg['WatchRoot'] = $wr
$script:Cfg['OutputRoot'] = $or
try {
    $script:WatchRootFull = [System.IO.Path]::GetFullPath($wr)
    $script:OutputRootFull = [System.IO.Path]::GetFullPath($or)
} catch {
    Write-Host ("[ERROR] invalid path in config.json: {0}" -f $_.Exception.Message) -ForegroundColor Red
    throw
}
Write-Host ("[CONF] WatchRoot = {0}" -f $script:WatchRootFull) -ForegroundColor DarkGray
Write-Host ("[CONF] OutputRoot= {0}" -f $script:OutputRootFull) -ForegroundColor DarkGray'''
new_paths = new_paths.replace("\n", "\r\n")
if old1 not in text:
    raise SystemExit("path assign not found")
text = text.replace(old1, new_paths, 1)

p.write_text(text, encoding="utf-8-sig")
print("written", p.stat().st_size)

r = subprocess.run(
    [
        "powershell.exe",
        "-NoProfile",
        "-Command",
        (
            "$e=$null;$t=$null;"
            "[void][System.Management.Automation.Language.Parser]::ParseFile("
            f"'{p.as_posix()}',[ref]$t,[ref]$e);"
            "if($e -and $e.Count){$e|ForEach-Object{$_.ToString()}; exit 1} else {'PARSE_OK'}"
        ),
    ],
    capture_output=True,
    text=True,
    encoding="utf-8",
    errors="replace",
)
print(r.stdout)
print(r.stderr)
raise SystemExit(r.returncode)
