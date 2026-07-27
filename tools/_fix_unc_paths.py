# -*- coding: utf-8 -*-
from pathlib import Path

p = Path(r"E:\Download\AI\projects\ddl-request-watcher\Watch-DDL-Request.ps1")
t = p.read_text(encoding="utf-8-sig")
# collapse double spacing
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
    if e is None:
        raise SystemExit(f"brace {name}")
    nb = new_body.replace("\n", "\r\n")
    if not nb.endswith("\r\n"):
        nb += "\r\n"
    return text[:s] + nb + text[e:]


t = replace_func(
    t,
    "Test-IsUnderPath",
    r"""function Test-IsUnderPath {
    param([string]$Child, [string]$Parent)
    try {
        $bs = [string][char]92
        $c = (Normalize-FsPath -Path $Child).TrimEnd([char]92, [char]47) + $bs
        $p = (Normalize-FsPath -Path $Parent).TrimEnd([char]92, [char]47) + $bs
        return $c.StartsWith($p, [System.StringComparison]::OrdinalIgnoreCase)
    } catch {
        return $false
    }
}""",
)

t = replace_func(
    t,
    "Get-StationIdFromPath",
    r"""function Get-StationIdFromPath {
    param([string]$FullPath)
    try {
        $full = Normalize-FsPath -Path $FullPath
        $root = $script:WatchRootFull.TrimEnd([char]92, [char]47)
        if (-not $full.StartsWith($root, [System.StringComparison]::OrdinalIgnoreCase)) {
            return $null
        }
        $rel = $full.Substring($root.Length).TrimStart([char]92, [char]47)
        if ([string]::IsNullOrWhiteSpace($rel)) { return $null }
        $parts = $rel -split '[\\/]'
        if ($parts.Count -lt 1) { return $null }
        return $parts[0]
    } catch {
        return $null
    }
}""",
)

# replace remaining Path::GetFullPath for file paths (keep none needed except maybe none)
# Leave File.Copy paths as-is once normalized
t = t.replace(
    "$full = [System.IO.Path]::GetFullPath($FullPath)",
    "$full = Normalize-FsPath -Path $FullPath",
)
t = t.replace(
    "$full = [System.IO.Path]::GetFullPath($Path)",
    "$full = Normalize-FsPath -Path $Path",
)
t = t.replace(
    "$full = [System.IO.Path]::GetFullPath($SourcePath)",
    "$full = Normalize-FsPath -Path $SourcePath",
)

# Ensure Normalize-FsPath exists
if "function Normalize-FsPath" not in t:
    raise SystemExit("Normalize missing")

p.write_text(t, encoding="utf-8-sig")
print("GetFullPath left", t.count("[System.IO.Path]::GetFullPath"))
print("Test-IsUnderPath uses Normalize", "Normalize-FsPath -Path $Child" in t)
i = t.find("function Test-IsUnderPath")
print(t[i : i + 280])
