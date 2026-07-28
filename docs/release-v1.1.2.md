# ddl-request-watcher v1.1.2

## Fix
- After a successful transfer (or same-size skip), the **source file is marked handled for this session**.
- Deleting the file under `OutputRoot` (or any downstream tool removing it) will **not** cause re-copy on the next poll.
- Only a **newer rewrite** of the same source path can be transferred again.
- Restart the watcher clears handled memory.

## Why
v1.1.1 polled source folders every second and re-copied whenever destination was missing, which interfered with other programs operating on `OutputRoot`.
