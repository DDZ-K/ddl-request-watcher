# -*- coding: utf-8 -*-
"""Support Line_192\\yyyy\\MM\\dd\\station\\partReceived\\... layout."""
from pathlib import Path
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


# Add helper after Normalize-FsPath
helper = r'''
function Get-RelParts {
    param([string]$FullPath)
    $full = Normalize-FsPath -Path $FullPath
    $root = $script:WatchRootFull.TrimEnd([char]92, [char]47)
    if (-not $full.StartsWith($root, [System.StringComparison]::OrdinalIgnoreCase)) {
        return @()
    }
    $rel = $full.Substring($root.Length).TrimStart([char]92, [char]47)
    if ([string]::IsNullOrWhiteSpace($rel)) { return @() }
    return @($rel -split '[\\/]' | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
}

function Test-IsDateFolderName {
    param([string]$Name)
    if ([string]::IsNullOrWhiteSpace($Name)) { return $false }
    # yyyy or MM or dd
    if ($Name -match '^\d{4}$') { return $true }
    if ($Name -match '^\d{2}$') { return $true }
    if ($Name -match '^\d{4}-\d{2}-\d{2}$') { return $true }
    return $false
}

function Find-PartReceivedIndex {
    param([string[]]$Parts, [string]$PartName)
    for ($i = 0; $i -lt $Parts.Count; $i++) {
        if ($Parts[$i].Equals($PartName, [System.StringComparison]::OrdinalIgnoreCase)) {
            return $i
        }
    }
    return -1
}

function Get-StationIdFromParts {
    param([string[]]$Parts, [string]$PartName)
    # 期望: [可选日期段...] \ <StationId> \ partReceived \ ...
    $pi = Find-PartReceivedIndex -Parts $Parts -PartName $PartName
    if ($pi -lt 1) { return $null }
    return $Parts[$pi - 1]
}
'''

if "function Get-RelParts" not in t:
    # insert before Get-StationIdFromPath
    anchor = "function Get-StationIdFromPath"
    if anchor not in t:
        raise SystemExit("no Get-StationIdFromPath")
    t = t.replace(anchor, helper.replace("\n", "\r\n") + "\r\n" + anchor, 1)

t = replace_func(
    t,
    "Get-StationIdFromPath",
    r"""function Get-StationIdFromPath {
    param([string]$FullPath)
    try {
        $parts = @(Get-RelParts -FullPath $FullPath)
        if ($parts.Count -lt 2) { return $null }
        $partName = [string]$script:Cfg['PartFolderName']
        return (Get-StationIdFromParts -Parts $parts -PartName $partName)
    } catch {
        return $null
    }
}""",
)

t = replace_func(
    t,
    "Test-IsTargetFile",
    r"""function Test-IsTargetFile {
    param([string]$FullPath)
    if ([string]::IsNullOrWhiteSpace($FullPath)) { return $false }
    if (Test-IsUnderPath -Child $FullPath -Parent $script:OutputRootFull) { return $false }

    $name = [System.IO.Path]::GetFileName($FullPath)
    $ext = [System.IO.Path]::GetExtension($FullPath).ToLowerInvariant()
    $prefix = [string]$script:Cfg['FileNamePrefix']
    if (-not $name.StartsWith($prefix, [System.StringComparison]::OrdinalIgnoreCase)) {
        return $false
    }
    if (-not $script:ExtSet.ContainsKey($ext)) { return $false }

    $parts = @(Get-RelParts -FullPath $FullPath)
    $partName = [string]$script:Cfg['PartFolderName']
    $pi = Find-PartReceivedIndex -Parts $parts -PartName $partName
    # 需要: ...\station\partReceived\file 或 ...\station\partReceived\sub\file
    # 即 partReceived 后至少还有文件名一段
    if ($pi -lt 1) { return $false }
    if ($parts.Count -lt ($pi + 2)) { return $false }

    $station = $parts[$pi - 1]
    if (-not (Test-StationAllowed -StationId $station)) { return $false }

    if (-not [bool]$script:Cfg['IncludeSubfoldersUnderPart']) {
        # station\partReceived\file.xml only (no subfolder under part)
        if ($parts.Count -ne ($pi + 2)) { return $false }
    }
    return $true
}""",
)

t = replace_func(
    t,
    "Invoke-StartupScan",
    r"""function Invoke-StartupScan {
    if (-not [bool]$script:Cfg['StartupScan']) { return }
    $prefix = [string]$script:Cfg['FileNamePrefix']
    $part = [string]$script:Cfg['PartFolderName']
    $count = 0
    $matched = 0

    Write-WatchLog -Status '信息' -Message 'startup scan begin'

    if (-not (Test-Path -LiteralPath $script:WatchRootFull -PathType Container)) {
        Write-WatchLog -Status '信息' -Message 'startup scan done; WatchRoot missing'
        return
    }

    # 递归找所有 partReceived 目录（支持 Line_192\yyyy\MM\dd\站位\partReceived）
    $partDirs = @(Get-ChildItem -LiteralPath $script:WatchRootFull -Directory -Recurse -ErrorAction SilentlyContinue |
            Where-Object { $_.Name.Equals($part, [System.StringComparison]::OrdinalIgnoreCase) })

    foreach ($partDir in $partDirs) {
        # 站位 = partReceived 的父目录名
        $station = $partDir.Parent.Name
        if (-not (Test-StationAllowed -StationId $station)) { continue }

        $files = Get-ChildItem -LiteralPath $partDir.FullName -File -Recurse:([bool]$script:Cfg['IncludeSubfoldersUnderPart']) -ErrorAction SilentlyContinue |
            Where-Object {
                $_.Name.StartsWith($prefix, [System.StringComparison]::OrdinalIgnoreCase) -and
                $script:ExtSet.ContainsKey($_.Extension.ToLowerInvariant())
            }
        foreach ($f in $files) {
            $count++
            if (Test-IsTargetFile -FullPath $f.FullName) {
                Invoke-ProcessFile -Path $f.FullName
                $matched++
            }
        }
    }
    Write-WatchLog -Status '信息' -Message ("startup scan done; candidates={0}; matched={1}; partDirs={2}" -f $count, $matched, $partDirs.Count)
}""",
)

# PreserveRelativePath: keep relative from WatchRoot including date folders - already does via Get-DestDirectory
# Good.

p.write_text(t, encoding="utf-8-sig")
print("written", p.stat().st_size)
print("Get-RelParts", "function Get-RelParts" in t)
print("partDirs", "partDirs" in t)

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
