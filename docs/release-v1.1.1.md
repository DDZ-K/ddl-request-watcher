## v1.1.1 — omit source date folders from copied output

### Changed
- Copied `Request_*.xml` output paths now begin at the station folder.
- Source date levels such as `yyyy\MM\dd` are no longer copied into `OutputRoot`.
- Removed the obsolete date-output configuration fields: `UseDateFolders`, `DateFolderFrom`, and `DateFolderStyle`.

### Example

```text
Source: Line_192\2026\07\27\0100_1_1_1\partReceived\ES-1\Request_new.xml
Output: OutputRoot\0100_1_1_1\partReceived\ES-1\Request_new.xml
```

### Unchanged
- The source tree may still contain date folders; they are supported for discovery.
- UNC monitoring, only-new-after-start filtering, file readiness checks, duplicate-size skipping, and Windows service support are unchanged.

### Use
1. Replace the old package with this release.
2. Edit `config.json` if needed.
3. Start with `START.bat`, or install the service through `service\INSTALL-SERVICE.bat` as Administrator.
