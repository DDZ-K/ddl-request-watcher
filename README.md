# ddl-request-watcher

Windows 10 tool: watch industrial DDL folders and **copy** `Request_*.xml` to a local output directory.

## Layout

```text
ddl-request-watcher/
  Watch-DDL-Request.ps1     # main program
  config.json               # your settings (edit this)
  config.example.json       # template
  START.bat                 # quick start (calls scripts\START.bat)
  README.md
  scripts/                  # interactive start/stop/status
  service/                  # Windows service install/uninstall
  tools/bin/nssm.exe        # NSSM for service mode
  docs/                     # notes / release notes
  tests/                    # optional self-checks
  logs/                     # created at runtime
```

## Source path shape

```text
\\IP\share\...\Line_192\yyyy\MM\dd\STATION\partReceived\ES-1\Request_*.xml
```

`WatchRoot` must point to **Line_192** (date folders under it are OK).

## Quick start

1. Edit **`config.json`** (or copy `config.example.json`).
2. Double-click **`START.bat`** (or `scripts\START.bat`).
3. New `Request_*.xml` after start are copied to `OutputRoot`.
4. Stop: close the window / Ctrl+C, or `scripts\STOP.bat`.

### Recommended config

```json
{
  "WatchRoot": "//10.179.248.17/alr/logfiles/DirectDataLink_Underfill/XML_Sorted/Line_192",
  "OutputRoot": "C:/VI/VIxml",
  "StationIds": ["0100_1_1_1"],
  "StartupScan": false,
  "OnlyNewAfterStart": true,
  "PollIntervalSec": 1
}
```

Use **forward slashes** in JSON, or UNC as `"\\\\server\\share\\path"`.

| Key | Meaning |
|-----|---------|
| `WatchRoot` | Line_192 root (local, mapped drive, or `//IP/share/...`) |
| `OutputRoot` | Copy destination (must not be under WatchRoot) |
| `StationIds` | Stations to include when `StationIdMode=list` |
| `StartupScan` | `false` = do not bulk-copy history on start |
| `OnlyNewAfterStart` | `true` = only files created/modified after process start |
| `PollIntervalSec` | Poll interval seconds (1 recommended on UNC) |

## Behavior

- Event + poll (UNC: poll-only if FileSystemWatcher fails)
- Readiness: min size + stable size + unlock + XML magic
- Default **copy** (source kept)
- Relative path under output begins at the station folder; source `yyyy\MM\dd` folders are not copied
- Same-size skip; conflict names `name (1).xml`
- **One-shot per source version (session):** after a successful transfer (or same-size skip), the source path is marked handled. Polling will **not** re-copy if you delete the file under `OutputRoot`. Only a **newer rewrite** of the same source file can be transferred again. Restart the watcher to clear handled memory.

## Windows service

```text
service\INSTALL-SERVICE.bat      (Run as Administrator)
service\UNINSTALL-SERVICE.bat    (Run as Administrator)
```

If service stays **STOPPED** on UNC:

1. Open `services.msc` → **DDL-Request-Watcher** → Properties → **Log On**
2. Use a Windows account that can open `\\IP\share\...` (not only LocalSystem)
3. Check `logs\service-stderr.log`, `logs\service-wrapper.log`, `watch_log.txt`

## Requirements

- Windows 10 + PowerShell 5.1
- Service mode: `tools\bin\nssm.exe` (bundled)

## License

MIT. NSSM: see https://nssm.cc/
