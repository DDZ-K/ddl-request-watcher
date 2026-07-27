# ============================================================================
# DDL Request XML Watcher (Win10 / PowerShell 5.1)

# ----------------------------------------------------------------------------
# 从 Line_192 起监控：站位号\partReceived\ 下的 Request_*.xml
# 写完后复制到输出目录（源文件不动），可做成 Windows 服务
#
# 配置：同目录 config.json（优先）或下方【默认配置】
# 日志：watch_log.txt（环缓冲，默认 300 行）
# 不自动写入开机启动项

# ============================================================================
#Requires -Version 5.1
$ErrorActionPreference = 'Continue'
Set-StrictMode -Version Latest

# ============================================================================
# 【默认配置】config.json 存在时会覆盖同名项

# ============================================================================
$DefaultConfig = @{
    WatchRoot                  = ''  # must set in config.json
    OutputRoot                 = ''  # must set in config.json
    StationIds                 = @('0100_1_1_1')
    # list = 仅 StationIds；all = Line_192 下一级子目录（排除少量非站位名）
    StationIdMode              = 'list'
    PartFolderName             = 'partReceived'
    FileNamePrefix             = 'Request_'
    FileExtensions             = @('.xml')
    # 输出是否保留 站位\partReceived\子目录 相对结构
    PreserveRelativePath       = $true
    CopyNotMove                = $true
    UseDateFolders             = $false
    DateFolderFrom             = 'Now'   # LastWriteTime | Now
    DateFolderStyle            = 'ymd'   # ymd | dash
    IncludeSubfoldersUnderPart = $true
    SkipIfSameSizeExists       = $true
    ReadyBudgetMs              = 800
    SizeStableChecks           = 2
    SizeStableIntervalMs       = 80
    RetryDelayMs               = 100
    MaxRetries                 = 12
    DebounceMs                 = 300
    MinFileBytes               = 16
    StartupScan                = $false  # 不扫历史；启动全量扫仅当 true
    OnlyNewAfterStart         = $true  # 只处理启动时刻之后新建/修改的文件
    NewFileGraceSec           = 1     # 时钟偏差宽限（秒）
    # >0 时额外定时全量扫描（秒）；0=仅事件
    PollIntervalSec            = 1     # 秒；1=每秒扫；0=仅事件(本地盘)
    MaxLogLines                = 300
}

# ============================================================================
# 内部

# ============================================================================
$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
if ([string]::IsNullOrWhiteSpace($ScriptDir)) { $ScriptDir = (Get-Location).Path }
$ConfigPath = Join-Path $ScriptDir 'config.json'
$LogFile = Join-Path $ScriptDir 'watch_log.txt'
$script:LogWriteSinceTrim = 0
$script:DebounceMap = @{}
$script:LastGc = Get-Date
$script:Cfg = $null
$script:ExtSet = $null
$script:StationSet = $null
$script:WatchRootFull = $null
$script:OutputRootFull = $null
$script:SessionStart = $null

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
        if ($InputObject -is [System.Collections.IEnumerable] -and
            -not ($InputObject -is [string])) {
            $arr = @()
            foreach ($item in $InputObject) { $arr += ,(ConvertTo-Hashtable $item) }
            return $arr
        }
        if ($InputObject -is [pscustomobject]) {
            $h = @{}
            foreach ($p in $InputObject.PSObject.Properties) {
                $h[$p.Name] = ConvertTo-Hashtable $p.Value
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
            Write-Host '  Or slashes:    "WatchRoot": "//10.179.248.17/alr/logfiles/.../Line_192"  "OutputRoot": "C:/VI/VIxml"' -ForegroundColor Yellow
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
            'PreserveRelativePath', 'CopyNotMove', 'UseDateFolders',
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
        [ValidateSet('成功', '跳过', '失败', '信息')]
        [string]$Status,
        [string]$SourcePath = '',
        [string]$DestPath = '',
        [string]$Message = ''
    )
    try {
        $ts = Get-Date -Format 'yyyy-MM-dd HH:mm:ss.fff'
        $line = "[{0}] 状态={1} | 源={2} | 目标={3} | {4}" -f $ts, $Status, $SourcePath, $DestPath, $Message
        Add-Content -LiteralPath $LogFile -Value $line -Encoding UTF8 -ErrorAction SilentlyContinue
        $script:LogWriteSinceTrim++
        if ($script:LogWriteSinceTrim -ge 15) {
            $script:LogWriteSinceTrim = 0
            Limit-WatchLog
        }
    } catch { }
    if ($Host.Name -ne 'ServerRemoteHost') {
        $color = switch ($Status) {
            '成功' { 'Green' }
            '跳过' { 'DarkYellow' }
            '失败' { 'Red' }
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

function Get-StationIdFromPath {
    param([string]$FullPath)
    try {
        $parts = @(Get-RelParts -FullPath $FullPath)
        if ($parts.Count -lt 2) { return $null }
        $partName = [string]$script:Cfg['PartFolderName']
        return (Get-StationIdFromParts -Parts $parts -PartName $partName)
    } catch {
        return $null
    }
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
}

function Test-FileUnlocked {
    param([string]$Path)
    try {
        $fs = [System.IO.File]::Open($Path, [System.IO.FileMode]::Open,
            [System.IO.FileAccess]::Read,
            [System.IO.FileShare]::ReadWrite)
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
            if ($buf[$i] -eq 0x3C) { return $true }
            return $false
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
            $item = Get-Item -LiteralPath $Path -Force
            $size = [int64]$item.Length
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
        if ($size -eq $lastSize) {
            $stable++
        } else {
            $stable = 0
            $lastSize = $size
        }
        if ($stable -ge $checks) {
            if ((Test-FileUnlocked -Path $Path) -and (Test-XmlMagic -Path $Path)) {
                return @{ Ok = $true; ReadyMs = [int]$sw.ElapsedMilliseconds; Size = $size }
            }
        }
        Start-Sleep -Milliseconds $interval
    }
    if ((Test-Path -LiteralPath $Path -PathType Leaf)) {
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
    param(
        [string]$SourcePath,
        [datetime]$Stamp
    )
    $destDir = $script:OutputRootFull
    if ([bool]$script:Cfg['UseDateFolders']) {
        $from = ([string]$script:Cfg['DateFolderFrom']).ToLowerInvariant()
        $dt = if ($from -eq 'lastwritetime') {
            try { (Get-Item -LiteralPath $SourcePath -Force).LastWriteTime } catch { $Stamp }
        } else { $Stamp }
        $style = ([string]$script:Cfg['DateFolderStyle']).ToLowerInvariant()
        if ($style -eq 'dash') {
            $destDir = Join-Path $destDir ($dt.ToString('yyyy-MM-dd'))
        } else {
            $destDir = Join-Path $destDir ($dt.ToString('yyyy'))
            $destDir = Join-Path $destDir ($dt.ToString('MM'))
            $destDir = Join-Path $destDir ($dt.ToString('dd'))
        }
    }
    if ([bool]$script:Cfg['PreserveRelativePath']) {
        $root = $script:WatchRootFull.TrimEnd('\', '/')
        $full = Normalize-FsPath -Path $SourcePath
        $rel = $full.Substring($root.Length).TrimStart('\', '/')
        $relDir = [System.IO.Path]::GetDirectoryName($rel)
        if (-not [string]::IsNullOrWhiteSpace($relDir)) {
            $destDir = Join-Path $destDir $relDir
        }
    }
    return $destDir
}

function Get-PrimaryOutputPath {
    param(
        [string]$SourcePath,
        [datetime]$Stamp
    )
    $name = [System.IO.Path]::GetFileName($SourcePath)
    $destDir = Get-DestDirectory -SourcePath $SourcePath -Stamp $Stamp
    if (-not (Test-Path -LiteralPath $destDir -PathType Container)) {
        New-Item -ItemType Directory -Path $destDir -Force | Out-Null
    }
    return (Join-Path $destDir $name)
}

function Get-OutputPath {
    param(
        [string]$SourcePath,
        [datetime]$Stamp
    )
    $name = [System.IO.Path]::GetFileName($SourcePath)
    $destDir = Get-DestDirectory -SourcePath $SourcePath -Stamp $Stamp
    if (-not (Test-Path -LiteralPath $destDir -PathType Container)) {
        New-Item -ItemType Directory -Path $destDir -Force | Out-Null
    }
    $dest = Join-Path $destDir $name
    if (-not (Test-Path -LiteralPath $dest -PathType Leaf)) {
        return $dest
    }
    $base = [System.IO.Path]::GetFileNameWithoutExtension($name)
    $ext = [System.IO.Path]::GetExtension($name)
    for ($i = 1; $i -lt 1000; $i++) {
        $candidate = Join-Path $destDir ("{0} ({1}){2}" -f $base, $i, $ext)
        if (-not (Test-Path -LiteralPath $candidate -PathType Leaf)) {
            return $candidate
        }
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
    $now = Get-Date
    if ($script:DebounceMap.ContainsKey($key)) {
        $last = [datetime]$script:DebounceMap[$key]
        if (($now - $last).TotalMilliseconds -lt [int]$script:Cfg['DebounceMs']) {
            return
        }
    }
    $ready = Wait-FileReady -Path $full
    if (-not $ready.Ok) {
        return
    }
    $destPrimary = Get-PrimaryOutputPath -SourcePath $full -Stamp (Get-Date)
    if ([bool]$script:Cfg['SkipIfSameSizeExists'] -and (Test-Path -LiteralPath $destPrimary -PathType Leaf)) {
        try {
            $ds = [int64](Get-Item -LiteralPath $destPrimary -Force).Length
            if ($ds -eq [int64]$ready.Size) {
                $script:DebounceMap[$key] = Get-Date
                $msgSkip = "same-size; ready={0}ms; total={1}ms" -f $ready.ReadyMs, $swAll.ElapsedMilliseconds
                Write-WatchLog -Status '跳过' -SourcePath $full -DestPath $destPrimary -Message $msgSkip
                return
            }
        } catch { }
    }
    $dest = Get-OutputPath -SourcePath $full -Stamp (Get-Date)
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
            $msgOk = "copy={0}; ready={1}ms; total={2}ms; size={3}" -f ([bool]$script:Cfg['CopyNotMove']), $ready.ReadyMs, $swAll.ElapsedMilliseconds, $ready.Size
            Write-WatchLog -Status '成功' -SourcePath $full -DestPath $dest -Message $msgOk
        } else {
            $msgBad = "post-check failed; ready={0}ms" -f $ready.ReadyMs
            Write-WatchLog -Status '失败' -SourcePath $full -DestPath $dest -Message $msgBad
        }
    } catch {
        $msgEx = "exception: {0}" -f $_.Exception.Message
        Write-WatchLog -Status '失败' -SourcePath $full -DestPath $dest -Message $msgEx
    }
}

function Invoke-FolderScan {
    param(
        [string]$Reason = 'scan'
    )
    $prefix = [string]$script:Cfg['FileNamePrefix']
    $part = [string]$script:Cfg['PartFolderName']
    $count = 0
    $matched = 0
    if (-not (Test-Path -LiteralPath $script:WatchRootFull -PathType Container)) {
        Write-WatchLog -Status '信息' -Message ("{0}: WatchRoot not ready" -f $Reason)
        return
    }
    $partDirs = @()
    try {
        $partDirs = @(Get-ChildItem -LiteralPath $script:WatchRootFull -Directory -Recurse -ErrorAction SilentlyContinue |
                Where-Object { $_.Name.Equals($part, [System.StringComparison]::OrdinalIgnoreCase) })
    } catch {
        Write-WatchLog -Status '失败' -Message ("{0}: list partReceived failed: {1}" -f $Reason, $_.Exception.Message)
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
    # 轮询时少刷日志：仅有匹配或每 60 次打印
    if ($matched -gt 0 -or $Reason -eq 'startup') {
        Write-WatchLog -Status '信息' -Message ("{0} done; candidates={1}; matched={2}; partDirs={3}" -f $Reason, $count, $matched, $partDirs.Count)
    }
}

function Invoke-StartupScan {
    if (-not [bool]$script:Cfg['StartupScan']) {
        Write-WatchLog -Status '信息' -Message 'startup scan skipped (StartupScan=false; only new files after start)'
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
}

function Normalize-FsPath {
    param([string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path)) { return $Path }
    $p = $Path.Trim().Trim('"')
    $bs = [string][char]92
    # 正斜杠 -> 反斜杠；支持 //10.1.2.3/share/... 
    $p = $p.Replace('/', $bs)
    # JSON "\server\share" 解析后常变成 \server\share —— 补成 UNC \server\share
    if ($p.Length -ge 2 -and $p[0] -eq [char]92 -and $p[1] -ne [char]92) {
        $p = $bs + $p
    }
    if ($p.StartsWith($bs + $bs)) {
        # UNC: collapse repeated separators in the body
        $serverAndRest = $p.Substring(2)
        while ($serverAndRest.Contains($bs + $bs)) {
            $serverAndRest = $serverAndRest.Replace($bs + $bs, $bs)
        }
        $p = $bs + $bs + $serverAndRest.TrimEnd([char]92)
        return $p
    }
    try {
        return [System.IO.Path]::GetFullPath($p)
    } catch {
        return $p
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
Write-Host ("[CONF] SessionStart={0:yyyy-MM-dd HH:mm:ss} OnlyNew={1} StartupScan={2} Poll={3}s" -f $script:SessionStart, $script:Cfg['OnlyNewAfterStart'], $script:Cfg['StartupScan'], $script:Cfg['PollIntervalSec']) -ForegroundColor DarkGray
if ($script:WatchRootFull.StartsWith('\')) {
    Write-Host '[CONF] UNC WatchRoot enabled (no drive letter needed)' -ForegroundColor DarkCyan
    # 网络路径上 FileSystemWatcher 常丢事件：未配置轮询时自动 15 秒扫一次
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
    Write-WatchLog -Status '失败' -Message ("WatchRoot missing: {0}" -f $script:WatchRootFull)
    Write-Host "[WAIT] waiting for WatchRoot to appear (Ctrl+C to stop)..." -ForegroundColor Yellow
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
Write-WatchLog -Status '信息' -Message ("服务启动 watch={0} out={1}" -f $script:WatchRootFull, $script:OutputRootFull)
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
        Write-WatchLog -Status '信息' -Message 'FileSystemWatcher ON'
    }
} catch {
    $script:UseWatcher = $false
    Write-Host ("[CONF] FileSystemWatcher OFF: {0}" -f $_.Exception.Message) -ForegroundColor Yellow
    Write-WatchLog -Status '信息' -Message ("FileSystemWatcher OFF, poll-only: {0}" -f $_.Exception.Message)
}
$lastPoll = Get-Date
$pollSec = [int]$script:Cfg['PollIntervalSec']
# 服务/UNC：无监视器时强制至少 1 秒轮询，避免空转后进程被误判
if (-not $script:UseWatcher -and $pollSec -le 0) {
    $pollSec = 1
    $script:Cfg['PollIntervalSec'] = 1
    Write-Host '[CONF] poll forced to 1s (no FileSystemWatcher)' -ForegroundColor Yellow
}
Write-WatchLog -Status '信息' -Message ("loop start watcher={0} poll={1}s" -f $script:UseWatcher, $pollSec)
try {
    while ($true) {
        $evt = Wait-Event -Timeout 1
        if ($null -ne $evt) {
            try {
                $sid = $evt.SourceIdentifier
                $ea = $evt.SourceEventArgs
                if ($sid -eq 'DDL.Error') {
                    Write-WatchLog -Status '失败' -Message ("watcher error: {0}" -f $ea.GetException().Message)
                } else {
                    $p = $ea.FullPath
                    if (Test-IsTargetFile -FullPath $p) {
                        Invoke-ProcessFile -Path $p
                    }
                }
            } catch {
                Write-WatchLog -Status '失败' -Message ("event handler: {0}" -f $_.Exception.Message)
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
    Write-WatchLog -Status '信息' -Message '服务停止'
    try { $watcher.EnableRaisingEvents = $false } catch { }
    try { $watcher.Dispose() } catch { }
    Unregister-Event -SourceIdentifier 'DDL.Created' -ErrorAction SilentlyContinue
    Unregister-Event -SourceIdentifier 'DDL.Changed' -ErrorAction SilentlyContinue
    Unregister-Event -SourceIdentifier 'DDL.Renamed' -ErrorAction SilentlyContinue
    Unregister-Event -SourceIdentifier 'DDL.Error' -ErrorAction SilentlyContinue
    Get-Event -ErrorAction SilentlyContinue | Remove-Event -ErrorAction SilentlyContinue
}
