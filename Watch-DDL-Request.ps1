# ============================================================================
# DDL Request XML Watcher (Windows 10 / PowerShell 5.1)
# ----------------------------------------------------------------------------
# Watch Line_192 \ [optional yyyy\MM\dd] \ station \ partReceived \ ** \ Request_*.xml
# Copy completed files to OutputRoot (source kept). Optional Windows service.
#
# Config: config.json next to this script
# Log:    watch_log.txt (ring buffer)
# Does NOT register startup unless you install the service yourself
# ============================================================================

#Requires -Version 5.1
$ErrorActionPreference = 'Continue'
Set-StrictMode -Version Latest

# ============================================================================
# Defaults (overridden by config.json)
# ============================================================================
$DefaultConfig = @{
    WatchRoot                  = ''
    OutputRoot                 = ''
    StationIds                 = @('0100_1_1_1')
    # list = only StationIds; all = every station folder under WatchRoot
    StationIdMode              = 'list'
    PartFolderName             = 'partReceived'
    FileNamePrefix             = 'Request_'
    FileExtensions             = @('.xml')
    PreserveRelativePath       = $true
    CopyNotMove                = $true

    IncludeSubfoldersUnderPart = $true
    SkipIfSameSizeExists       = $true
    ReadyBudgetMs              = 800
    SizeStableChecks           = 2
    SizeStableIntervalMs       = 80
    RetryDelayMs               = 100
    MaxRetries                 = 12
    DebounceMs                 = 300
    MinFileBytes               = 16
    StartupScan                = $false  # do not copy history on start
    OnlyNewAfterStart          = $true   # only files created/modified after start
    NewFileGraceSec            = 1
    PollIntervalSec            = 1       # seconds; UNC should stay >= 1
    MaxLogLines                = 300
}

# ============================================================================
# Internals
# ============================================================================
$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
if ([string]::IsNullOrWhiteSpace($ScriptDir)) { $ScriptDir = (Get-Location).Path }
$ConfigPath = Join-Path $ScriptDir 'config.json'
$LogFile = Join-Path $ScriptDir 'watch_log.txt'
$script:LogWriteSinceTrim = 0
$script:DebounceMap = @{}
# Source path (lower) -> LastWriteTimeUtc.Ticks when successfully transferred once this session.
# Destination delete must NOT trigger re-copy; only a newer source rewrite may reprocess.
$script:HandledMap = @{}
$script:LastGc = Get-Date
$script:Cfg = $null
$script:ExtSet = $null
$script:StationSet = $null
$script:WatchRootFull = $null
$script:OutputRootFull = $null
$script:SessionStart = $null
$script:UseWatcher = $false

function ConvertTo-Hashtable {
    param([Parameter(ValueFromPipeline = $true)] $InputObject)
    process {
        if ($null -eq $InputObject) { return $null }
        if ($InputObject -is [System.Collections.IDictionary]) {
            $h = @{}
            foreach ($k in $InputObject.Keys) {
                $h[$k] = ConvertTo-Hashtable $InputObject[$k]
            }
            return $h
        }
        if ($InputObject -is [System.Collections.IEnumerable] -and -not ($InputObject -is [string])) {
            $arr = @()
            foreach ($item in $InputObject) { $arr += ,(ConvertTo-Hashtable $item) }
            return $arr
        }
        if ($InputObject -is [pscustomobject]) {
            $h = @{}
            foreach ($prop in $InputObject.PSObject.Properties) {
                $h[$prop.Name] = ConvertTo-Hashtable $prop.Value
            }
            return $h
        }
        return $InputObject
    }
}

function Repair-JsonBackslashes {
    param([string]$Raw)
    if ([string]::IsNullOrEmpty($Raw)) { return $Raw }
    $bs = [string][char]92
    $dbl = $bs + $bs
    $ph = [string]([char]0xE000)
    $s = $Raw.Replace($dbl, $ph)
    $s = $s.Replace($bs, $dbl)
    $s = $s.Replace($ph, $dbl)
    return $s
}

function Get-MergedConfig {
    $cfg = @{}
    foreach ($k in $DefaultConfig.Keys) { $cfg[$k] = $DefaultConfig[$k] }

    if (-not (Test-Path -LiteralPath $ConfigPath -PathType Leaf)) {
        Write-Host ("[ERROR] missing config.json: {0}" -f $ConfigPath) -ForegroundColor Red
        Write-Host "Copy config.example.json to config.json and edit paths." -ForegroundColor Yellow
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
            Write-Host "[CONF] Prefer: C:/path or \\\\server\\share\\path in JSON" -ForegroundColor DarkYellow
        } catch {
            Write-Host "[ERROR] config.json is invalid JSON (no silent E: defaults)." -ForegroundColor Red
            Write-Host ("  error: {0}" -f $parseErr) -ForegroundColor Red
            Write-Host '  UNC example:  "WatchRoot": "//10.179.248.17/share/Line_192"' -ForegroundColor Yellow
            Write-Host '  Local example: "OutputRoot": "C:/VI/VIxml"' -ForegroundColor Yellow
            throw "config.json parse failed"
        }
    }

    $j = ConvertTo-Hashtable $obj
    foreach ($k in $j.Keys) { $cfg[$k] = $j[$k] }
    Write-Host ("[CONF] loaded config.json -> {0}" -f $ConfigPath) -ForegroundColor DarkGray

    if ($cfg['StationIds'] -isnot [System.Array]) {
        if ($null -eq $cfg['StationIds'] -or [string]::IsNullOrWhiteSpace([string]$cfg['StationIds'])) {
            $cfg['StationIds'] = @()
        } else {
            $cfg['StationIds'] = @([string]$cfg['StationIds'])
        }
    } else {
        $cfg['StationIds'] = @($cfg['StationIds'] | ForEach-Object { [string]$_ })
    }

    if ($cfg['FileExtensions'] -isnot [System.Array]) {
        $cfg['FileExtensions'] = @([string]$cfg['FileExtensions'])
    } else {
        $cfg['FileExtensions'] = @($cfg['FileExtensions'] | ForEach-Object {
                $e = ([string]$_).Trim().ToLowerInvariant()
                if (-not $e.StartsWith('.')) { $e = ".$e" }
                $e
            })
    }

    foreach ($bk in @(
            'PreserveRelativePath', 'CopyNotMove',
            'IncludeSubfoldersUnderPart', 'SkipIfSameSizeExists', 'StartupScan', 'OnlyNewAfterStart'
        )) {
        if ($cfg.ContainsKey($bk)) {
            $v = $cfg[$bk]
            if ($v -is [string]) {
                $cfg[$bk] = ($v -match '^(1|true|yes|on)$')
            } else {
                $cfg[$bk] = [bool]$v
            }
        }
    }
    foreach ($ik in @(
            'ReadyBudgetMs', 'SizeStableChecks', 'SizeStableIntervalMs', 'RetryDelayMs',
            'MaxRetries', 'DebounceMs', 'MinFileBytes', 'PollIntervalSec', 'MaxLogLines', 'NewFileGraceSec'
        )) {
        if ($cfg.ContainsKey($ik)) {
            $cfg[$ik] = [int]$cfg[$ik]
        }
    }
    return $cfg
}

function Normalize-FsPath {
    param([string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path)) { return $Path }
    $p = $Path.Trim().Trim('"')
    $bs = [string][char]92
    $p = $p.Replace('/', $bs)
    # JSON "\\server\share" may become \server\share - fix to UNC
    if ($p.Length -ge 2 -and $p[0] -eq [char]92 -and $p[1] -ne [char]92) {
        $p = $bs + $p
    }
    if ($p.StartsWith($bs + $bs)) {
        $rest = $p.Substring(2)
        while ($rest.Contains($bs + $bs)) {
            $rest = $rest.Replace($bs + $bs, $bs)
        }
        return ($bs + $bs + $rest.TrimEnd([char]92))
    }
    try {
        return [System.IO.Path]::GetFullPath($p)
    } catch {
        return $p
    }
}

function Limit-WatchLog {
    try {
        if (-not (Test-Path -LiteralPath $LogFile -PathType Leaf)) { return }
        $len = [int64](Get-Item -LiteralPath $LogFile -Force).Length
        if ($len -lt 2048) { return }
        $lines = Get-Content -LiteralPath $LogFile -Encoding UTF8 -ErrorAction Stop
        if ($null -eq $lines) { return }
        $arr = @($lines)
        $max = [int]$script:Cfg['MaxLogLines']
        if ($max -lt 50) { $max = 50 }
        if ($arr.Count -le $max) { return }
        $keep = $arr[($arr.Count - $max)..($arr.Count - 1)]
        $utf8 = New-Object System.Text.UTF8Encoding $false
        [System.IO.File]::WriteAllLines($LogFile, $keep, $utf8)
    } catch { }
}

function Write-WatchLog {
    param(
        [ValidateSet('OK', 'SKIP', 'FAIL', 'INFO')]
        [string]$Status,
        [string]$SourcePath = '',
        [string]$DestPath = '',
        [string]$Message = ''
    )
    try {
        $ts = Get-Date -Format 'yyyy-MM-dd HH:mm:ss.fff'
        $line = "[{0}] status={1} | src={2} | dst={3} | {4}" -f $ts, $Status, $SourcePath, $DestPath, $Message
        Add-Content -LiteralPath $LogFile -Value $line -Encoding UTF8 -ErrorAction SilentlyContinue
        $script:LogWriteSinceTrim++
        if ($script:LogWriteSinceTrim -ge 15) {
            $script:LogWriteSinceTrim = 0
            Limit-WatchLog
        }
    } catch { }
    if ($Host.Name -ne 'ServerRemoteHost') {
        $color = switch ($Status) {
            'OK' { 'Green' }
            'SKIP' { 'DarkYellow' }
            'FAIL' { 'Red' }
            default { 'Gray' }
        }
        Write-Host $line -ForegroundColor $color
    }
}

function Test-IsUnderPath {
    param([string]$Child, [string]$Parent)
    try {
        $bs = [string][char]92
        $c = (Normalize-FsPath -Path $Child).TrimEnd([char]92, [char]47) + $bs
        $p = (Normalize-FsPath -Path $Parent).TrimEnd([char]92, [char]47) + $bs
        return $c.StartsWith($p, [System.StringComparison]::OrdinalIgnoreCase)
    } catch {
        return $false
    }
}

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

function Find-PartReceivedIndex {
    param([string[]]$Parts, [string]$PartName)
    for ($i = 0; $i -lt $Parts.Count; $i++) {
        if ($Parts[$i].Equals($PartName, [System.StringComparison]::OrdinalIgnoreCase)) {
            return $i
        }
    }
    return -1
}

function Test-StationAllowed {
    param([string]$StationId)
    if ([string]::IsNullOrWhiteSpace($StationId)) { return $false }
    $mode = ([string]$script:Cfg['StationIdMode']).ToLowerInvariant()
    if ($mode -eq 'all') {
        if ($StationId -match '^(?i)(datauploadrequired|processed|_invalid|invalid)$') {
            return $false
        }
        return $true
    }
    return $script:StationSet.ContainsKey($StationId.ToLowerInvariant())
}

function Get-StationIdFromPath {
    param([string]$FullPath)
    try {
        $parts = @(Get-RelParts -FullPath $FullPath)
        if ($parts.Count -lt 2) { return $null }
        $partName = [string]$script:Cfg['PartFolderName']
        $pi = Find-PartReceivedIndex -Parts $parts -PartName $partName
        if ($pi -lt 1) { return $null }
        return $parts[$pi - 1]
    } catch {
        return $null
    }
}

function Test-IsTargetFile {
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
    # ...\station\partReceived\file or ...\station\partReceived\sub\file
    if ($pi -lt 1) { return $false }
    if ($parts.Count -lt ($pi + 2)) { return $false }

    $station = $parts[$pi - 1]
    if (-not (Test-StationAllowed -StationId $station)) { return $false }

    if (-not [bool]$script:Cfg['IncludeSubfoldersUnderPart']) {
        if ($parts.Count -ne ($pi + 2)) { return $false }
    }
    return $true
}

function Test-FileUnlocked {
    param([string]$Path)
    try {
        $fs = [System.IO.File]::Open($Path, [System.IO.FileMode]::Open,
            [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
        $fs.Close()
        return $true
    } catch {
        return $false
    }
}

function Test-XmlMagic {
    param([string]$Path)
    try {
        $fs = [System.IO.File]::Open($Path, [System.IO.FileMode]::Open,
            [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
        try {
            $buf = New-Object byte[] 64
            $n = $fs.Read($buf, 0, 64)
            if ($n -lt 1) { return $false }
            $i = 0
            if ($n -ge 3 -and $buf[0] -eq 0xEF -and $buf[1] -eq 0xBB -and $buf[2] -eq 0xBF) { $i = 3 }
            while ($i -lt $n -and ($buf[$i] -eq 0x20 -or $buf[$i] -eq 0x09 -or $buf[$i] -eq 0x0D -or $buf[$i] -eq 0x0A)) {
                $i++
            }
            if ($i -ge $n) { return $false }
            return ($buf[$i] -eq 0x3C)
        } finally {
            $fs.Close()
        }
    } catch {
        return $false
    }
}

function Wait-FileReady {
    param([string]$Path)
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $budget = [int]$script:Cfg['ReadyBudgetMs']
    $checks = [int]$script:Cfg['SizeStableChecks']
    $interval = [int]$script:Cfg['SizeStableIntervalMs']
    $minBytes = [int64]$script:Cfg['MinFileBytes']
    $retryDelay = [int]$script:Cfg['RetryDelayMs']
    $maxRetries = [int]$script:Cfg['MaxRetries']
    $retries = 0
    $lastSize = -1
    $stable = 0

    while ($sw.ElapsedMilliseconds -lt $budget -and $retries -le $maxRetries) {
        if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
            Start-Sleep -Milliseconds $retryDelay
            $retries++
            continue
        }
        try {
            $size = [int64](Get-Item -LiteralPath $Path -Force).Length
        } catch {
            Start-Sleep -Milliseconds $retryDelay
            $retries++
            continue
        }
        if ($size -lt $minBytes) {
            Start-Sleep -Milliseconds $retryDelay
            $retries++
            continue
        }
        if ($size -eq $lastSize) { $stable++ } else { $stable = 0; $lastSize = $size }
        if ($stable -ge $checks) {
            if ((Test-FileUnlocked -Path $Path) -and (Test-XmlMagic -Path $Path)) {
                return @{ Ok = $true; ReadyMs = [int]$sw.ElapsedMilliseconds; Size = $size }
            }
        }
        Start-Sleep -Milliseconds $interval
    }
    if (Test-Path -LiteralPath $Path -PathType Leaf) {
        try {
            $size = [int64](Get-Item -LiteralPath $Path -Force).Length
            if ($size -ge $minBytes -and (Test-FileUnlocked -Path $Path) -and (Test-XmlMagic -Path $Path)) {
                return @{ Ok = $true; ReadyMs = [int]$sw.ElapsedMilliseconds; Size = $size }
            }
        } catch { }
    }
    return @{ Ok = $false; ReadyMs = [int]$sw.ElapsedMilliseconds; Size = $lastSize }
}

function Get-DestDirectory {
    param([string]$SourcePath)
    $destDir = $script:OutputRootFull

    if ([bool]$script:Cfg['PreserveRelativePath']) {
        $parts = @(Get-RelParts -FullPath $SourcePath)
        $partName = [string]$script:Cfg['PartFolderName']
        $pi = Find-PartReceivedIndex -Parts $parts -PartName $partName
        if ($pi -ge 1) {
            $relativeParts = @($parts[($pi - 1)..($parts.Count - 2)])
            if ($relativeParts.Count -gt 0) {
                $destDir = Join-Path $destDir ([System.IO.Path]::Combine([string[]]$relativeParts))
            }
        }
    }
    return $destDir
}

function Get-PrimaryOutputPath {
    param([string]$SourcePath)
    $name = [System.IO.Path]::GetFileName($SourcePath)
    $destDir = Get-DestDirectory -SourcePath $SourcePath
    if (-not (Test-Path -LiteralPath $destDir -PathType Container)) {
        New-Item -ItemType Directory -Path $destDir -Force | Out-Null
    }
    return (Join-Path $destDir $name)
}

function Get-OutputPath {
    param([string]$SourcePath)
    $name = [System.IO.Path]::GetFileName($SourcePath)
    $destDir = Get-DestDirectory -SourcePath $SourcePath
    if (-not (Test-Path -LiteralPath $destDir -PathType Container)) {
        New-Item -ItemType Directory -Path $destDir -Force | Out-Null
    }
    $dest = Join-Path $destDir $name
    if (-not (Test-Path -LiteralPath $dest -PathType Leaf)) { return $dest }

    $base = [System.IO.Path]::GetFileNameWithoutExtension($name)
    $ext = [System.IO.Path]::GetExtension($name)
    for ($i = 1; $i -lt 1000; $i++) {
        $candidate = Join-Path $destDir ("{0} ({1}){2}" -f $base, $i, $ext)
        if (-not (Test-Path -LiteralPath $candidate -PathType Leaf)) { return $candidate }
    }
    return (Join-Path $destDir ("{0}_{1}{2}" -f $base, [Guid]::NewGuid().ToString('N').Substring(0, 8), $ext))
}

function Invoke-ProcessFile {
    param([string]$Path)
    $swAll = [System.Diagnostics.Stopwatch]::StartNew()
    try {
        $full = Normalize-FsPath -Path $Path
    } catch {
        return
    }

    if (-not (Test-IsTargetFile -FullPath $full)) { return }

    $key = $full.ToLowerInvariant()
    $srcWriteTicks = 0L
    try {
        $srcWriteTicks = [int64](Get-Item -LiteralPath $full -Force).LastWriteTimeUtc.Ticks
    } catch {
        return
    }

    # Already transferred successfully this session (same or older source version).
    # Even if OutputRoot file was deleted by another program, do NOT re-copy.
    if ($script:HandledMap.ContainsKey($key)) {
        $prev = [int64]$script:HandledMap[$key]
        if ($srcWriteTicks -le $prev) { return }
        # Source was rewritten after prior transfer — allow one more pass.
    }

    # Only files created/modified after this session started
    if ([bool]$script:Cfg['OnlyNewAfterStart'] -and $null -ne $script:SessionStart) {
        try {
            $item = Get-Item -LiteralPath $full -Force
            $grace = [int]$script:Cfg['NewFileGraceSec']
            if ($grace -lt 0) { $grace = 0 }
            $cutoff = $script:SessionStart.AddSeconds(-$grace)
            # Skip only if BOTH times are before session start (history).
            # On Windows, CreationTime of a just-created test file can be "now"
            # while LastWriteTime was backdated - still treat as history if mtime old.
            $mtime = $item.LastWriteTime
            $ctime = $item.CreationTime
            if ($mtime -lt $cutoff -and $ctime -lt $cutoff) { return }
            # If file existed before start and was not modified after start, skip.
            if ($mtime -lt $script:SessionStart -and $ctime -lt $script:SessionStart) { return }
        } catch {
            return
        }
    }

    $now = Get-Date
    if ($script:DebounceMap.ContainsKey($key)) {
        $last = [datetime]$script:DebounceMap[$key]
        if (($now - $last).TotalMilliseconds -lt [int]$script:Cfg['DebounceMs']) { return }
    }

    $ready = Wait-FileReady -Path $full
    if (-not $ready.Ok) { return }

    $destPrimary = Get-PrimaryOutputPath -SourcePath $full
    if ([bool]$script:Cfg['SkipIfSameSizeExists'] -and (Test-Path -LiteralPath $destPrimary -PathType Leaf)) {
        try {
            $ds = [int64](Get-Item -LiteralPath $destPrimary -Force).Length
            if ($ds -eq [int64]$ready.Size) {
                $script:DebounceMap[$key] = Get-Date
                if ($srcWriteTicks -gt 0) { $script:HandledMap[$key] = $srcWriteTicks }
                $msgSkip = "same-size; ready={0}ms; total={1}ms; once=1" -f $ready.ReadyMs, $swAll.ElapsedMilliseconds
                Write-WatchLog -Status 'SKIP' -SourcePath $full -DestPath $destPrimary -Message $msgSkip
                return
            }
        } catch { }
    }

    $dest = Get-OutputPath -SourcePath $full
    try {
        if ([bool]$script:Cfg['CopyNotMove']) {
            [System.IO.File]::Copy($full, $dest, $false)
        } else {
            [System.IO.File]::Move($full, $dest)
        }
        $ok = $false
        if (Test-Path -LiteralPath $dest -PathType Leaf) {
            $ds = [int64](Get-Item -LiteralPath $dest -Force).Length
            if ($ds -eq [int64]$ready.Size -and (Test-XmlMagic -Path $dest)) { $ok = $true }
        }
        if ($ok) {
            $script:DebounceMap[$key] = Get-Date
            if ($srcWriteTicks -gt 0) { $script:HandledMap[$key] = $srcWriteTicks }
            $msgOk = "copy={0}; ready={1}ms; total={2}ms; size={3}; once=1" -f ([bool]$script:Cfg['CopyNotMove']), $ready.ReadyMs, $swAll.ElapsedMilliseconds, $ready.Size
            Write-WatchLog -Status 'OK' -SourcePath $full -DestPath $dest -Message $msgOk
        } else {
            $msgBad = "post-check failed; ready={0}ms" -f $ready.ReadyMs
            Write-WatchLog -Status 'FAIL' -SourcePath $full -DestPath $dest -Message $msgBad
        }
    } catch {
        $msgEx = "exception: {0}" -f $_.Exception.Message
        Write-WatchLog -Status 'FAIL' -SourcePath $full -DestPath $dest -Message $msgEx
    }
}

function Invoke-FolderScan {
    param([string]$Reason = 'scan')
    $prefix = [string]$script:Cfg['FileNamePrefix']
    $part = [string]$script:Cfg['PartFolderName']
    $count = 0
    $matched = 0

    if (-not (Test-Path -LiteralPath $script:WatchRootFull -PathType Container)) {
        Write-WatchLog -Status 'INFO' -Message ("{0}: WatchRoot not ready" -f $Reason)
        return
    }

    $partDirs = @()
    try {
        $partDirs = @(Get-ChildItem -LiteralPath $script:WatchRootFull -Directory -Recurse -ErrorAction SilentlyContinue |
                Where-Object { $_.Name.Equals($part, [System.StringComparison]::OrdinalIgnoreCase) })
    } catch {
        Write-WatchLog -Status 'FAIL' -Message ("{0}: list partReceived failed: {1}" -f $Reason, $_.Exception.Message)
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
    if ($matched -gt 0 -or $Reason -eq 'startup') {
        Write-WatchLog -Status 'INFO' -Message ("{0} done; candidates={1}; matched={2}; partDirs={3}" -f $Reason, $count, $matched, $partDirs.Count)
    }
}

function Invoke-StartupScan {
    if (-not [bool]$script:Cfg['StartupScan']) {
        Write-WatchLog -Status 'INFO' -Message 'startup scan skipped (StartupScan=false; only new files after start)'
        return
    }
    Invoke-FolderScan -Reason 'startup'
}

function Clear-OldDebounce {
    $cut = (Get-Date).AddMinutes(-10)
    $keys = @($script:DebounceMap.Keys)
    foreach ($k in $keys) {
        if ([datetime]$script:DebounceMap[$k] -lt $cut) {
            $script:DebounceMap.Remove($k)
        }
    }
    # HandledMap is intentionally kept for the whole session so deleted destinations
    # are never re-copied. Cap size only if extremely large (unlikely for Request XML).
    if ($script:HandledMap.Count -gt 50000) {
        $script:HandledMap.Clear()
        Write-WatchLog -Status 'INFO' -Message 'HandledMap cleared (cap 50000); destinations may re-copy until next success'
    }
}

# -------------------- main --------------------
$script:Cfg = Get-MergedConfig

$wr = [string]$script:Cfg['WatchRoot']
$or = [string]$script:Cfg['OutputRoot']
if ([string]::IsNullOrWhiteSpace($wr) -or [string]::IsNullOrWhiteSpace($or)) {
    Write-Host '[ERROR] WatchRoot and OutputRoot must be set in config.json' -ForegroundColor Red
    throw 'WatchRoot/OutputRoot empty'
}
$wr = Normalize-FsPath -Path $wr
$or = Normalize-FsPath -Path $or
$script:Cfg['WatchRoot'] = $wr
$script:Cfg['OutputRoot'] = $or
$script:WatchRootFull = $wr
$script:OutputRootFull = $or
Write-Host ("[CONF] WatchRoot = {0}" -f $script:WatchRootFull) -ForegroundColor DarkGray
Write-Host ("[CONF] OutputRoot= {0}" -f $script:OutputRootFull) -ForegroundColor DarkGray

$script:SessionStart = Get-Date
Write-Host ("[CONF] SessionStart={0:yyyy-MM-dd HH:mm:ss} OnlyNew={1} StartupScan={2} Poll={3}s" -f `
        $script:SessionStart, $script:Cfg['OnlyNewAfterStart'], $script:Cfg['StartupScan'], $script:Cfg['PollIntervalSec']) -ForegroundColor DarkGray

if ($script:WatchRootFull.StartsWith('\\')) {
    Write-Host '[CONF] UNC WatchRoot enabled (no drive letter needed)' -ForegroundColor DarkCyan
    if ([int]$script:Cfg['PollIntervalSec'] -le 0) {
        $script:Cfg['PollIntervalSec'] = 1
        Write-Host '[CONF] PollIntervalSec auto=1s for UNC reliability' -ForegroundColor DarkCyan
    }
}

$script:ExtSet = @{}
foreach ($e in @($script:Cfg['FileExtensions'])) {
    $script:ExtSet[$e.ToLowerInvariant()] = $true
}
$script:StationSet = @{}
foreach ($s in @($script:Cfg['StationIds'])) {
    if (-not [string]::IsNullOrWhiteSpace($s)) {
        $script:StationSet[$s.ToLowerInvariant()] = $true
    }
}

if (-not (Test-Path -LiteralPath $script:WatchRootFull -PathType Container)) {
    Write-Host ("[ERROR] WatchRoot not found: {0}" -f $script:WatchRootFull) -ForegroundColor Red
    Write-WatchLog -Status 'FAIL' -Message ("WatchRoot missing: {0}" -f $script:WatchRootFull)
    Write-Host "[WAIT] waiting for WatchRoot (Ctrl+C to stop)..." -ForegroundColor Yellow
    while (-not (Test-Path -LiteralPath $script:WatchRootFull -PathType Container)) {
        Start-Sleep -Seconds 5
    }
    Write-Host "[OK] WatchRoot appeared." -ForegroundColor Green
}

if (Test-IsUnderPath -Child $script:OutputRootFull -Parent $script:WatchRootFull) {
    throw "OutputRoot must NOT be inside WatchRoot (loop risk)."
}
if ($script:WatchRootFull.TrimEnd('\') -ieq $script:OutputRootFull.TrimEnd('\')) {
    throw "OutputRoot must differ from WatchRoot."
}
if (-not (Test-Path -LiteralPath $script:OutputRootFull -PathType Container)) {
    New-Item -ItemType Directory -Path $script:OutputRootFull -Force | Out-Null
}

Limit-WatchLog

Write-Host "========================================" -ForegroundColor Cyan
Write-Host " DDL Request XML Watcher" -ForegroundColor Cyan
Write-Host "========================================" -ForegroundColor Cyan
Write-Host (" WatchRoot : {0}" -f $script:WatchRootFull)
Write-Host (" OutputRoot: {0}" -f $script:OutputRootFull)
Write-Host (" Stations  : mode={0} list={1}" -f $script:Cfg['StationIdMode'], (($script:Cfg['StationIds']) -join ','))
Write-Host (" Filter    : {0}*{1} under \{2}\" -f $script:Cfg['FileNamePrefix'], (($script:Cfg['FileExtensions']) -join '/'), $script:Cfg['PartFolderName'])
Write-Host (" Copy      : {0}  PreserveRel={1}" -f $script:Cfg['CopyNotMove'], $script:Cfg['PreserveRelativePath'])
Write-Host (" Log       : {0}" -f $LogFile)
Write-Host " Close window / Ctrl+C / service stop = exit"
Write-Host "========================================" -ForegroundColor Cyan

Write-WatchLog -Status 'INFO' -Message ("service start watch={0} out={1}" -f $script:WatchRootFull, $script:OutputRootFull)

Invoke-StartupScan

$watcher = $null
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
        Write-WatchLog -Status 'INFO' -Message 'FileSystemWatcher ON'
    }
} catch {
    $script:UseWatcher = $false
    Write-Host ("[CONF] FileSystemWatcher OFF: {0}" -f $_.Exception.Message) -ForegroundColor Yellow
    Write-WatchLog -Status 'INFO' -Message ("FileSystemWatcher OFF, poll-only: {0}" -f $_.Exception.Message)
}

$lastPoll = Get-Date
$pollSec = [int]$script:Cfg['PollIntervalSec']
if (-not $script:UseWatcher -and $pollSec -le 0) {
    $pollSec = 1
    $script:Cfg['PollIntervalSec'] = 1
    Write-Host '[CONF] poll forced to 1s (no FileSystemWatcher)' -ForegroundColor Yellow
}

Write-WatchLog -Status 'INFO' -Message ("loop start watcher={0} poll={1}s" -f $script:UseWatcher, $pollSec)

try {
    while ($true) {
        $evt = Wait-Event -Timeout 1
        if ($null -ne $evt) {
            try {
                $sid = $evt.SourceIdentifier
                $ea = $evt.SourceEventArgs
                if ($sid -eq 'DDL.Error') {
                    Write-WatchLog -Status 'FAIL' -Message ("watcher error: {0}" -f $ea.GetException().Message)
                } else {
                    $p = $ea.FullPath
                    if (Test-IsTargetFile -FullPath $p) {
                        Invoke-ProcessFile -Path $p
                    }
                }
            } catch {
                Write-WatchLog -Status 'FAIL' -Message ("event handler: {0}" -f $_.Exception.Message)
            } finally {
                Remove-Event -EventIdentifier $evt.EventIdentifier -ErrorAction SilentlyContinue
            }
        }

        if ($pollSec -gt 0) {
            if (((Get-Date) - $lastPoll).TotalSeconds -ge $pollSec) {
                $lastPoll = Get-Date
                Invoke-FolderScan -Reason 'poll'
            }
        }

        if (((Get-Date) - $script:LastGc).TotalMinutes -ge 5) {
            Clear-OldDebounce
            [GC]::Collect()
            $script:LastGc = Get-Date
        }
    }
} finally {
    Write-WatchLog -Status 'INFO' -Message 'service stop'
    try { if ($null -ne $watcher) { $watcher.EnableRaisingEvents = $false } } catch { }
    try { if ($null -ne $watcher) { $watcher.Dispose() } } catch { }
    Unregister-Event -SourceIdentifier 'DDL.Created' -ErrorAction SilentlyContinue
    Unregister-Event -SourceIdentifier 'DDL.Changed' -ErrorAction SilentlyContinue
    Unregister-Event -SourceIdentifier 'DDL.Renamed' -ErrorAction SilentlyContinue
    Unregister-Event -SourceIdentifier 'DDL.Error' -ErrorAction SilentlyContinue
    Get-Event -ErrorAction SilentlyContinue | Remove-Event -ErrorAction SilentlyContinue
}
