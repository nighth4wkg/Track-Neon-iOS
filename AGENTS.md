# Track Neon iOS — Workspace Workflow Rules

Use `python scripts/dev.py` to keep token usage low and avoid verbose CI/shell logs:
- **Ship & wait for CI:** `python scripts/dev.py ship "Commit message"` (replaces `git add/commit/push` + `gh run watch` + `git pull` + `--log-failed`). Add `[tour]` to the message only when UI screenshots are needed.
- **Wait for a running build:** `python scripts/dev.py wait [run_id]`
- **Find symbols before reading large files:** `python scripts/dev.py sym "<regex>"`
- **Quick repo/template check:** `python scripts/dev.py audit`

Core invariants:
- Keep background I/O helpers (`TrackStore`, `NSItemProvider.loadObject`) `nonisolated static` for Swift 6 `@MainActor` safety.
- Never edit/commit/push inside read-only reference repos (`Track-flagship`, `Track-iOS`).
