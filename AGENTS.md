# Track Neon iOS — Workspace Workflow Rules

Use `python scripts/dev.py` to keep token usage low and avoid verbose CI/shell logs:
- **Ship & wait for CI:** `python scripts/dev.py ship "Commit message"` (add `[tour]` only when UI screenshots are needed).
- **Check CI / repo snapshot:** `python scripts/dev.py status` or `python scripts/dev.py wait [run_id]`
- **Locate code before reading whole files:** `python scripts/dev.py sym "<regex>"` and `python scripts/dev.py ctx <file> "<regex>" [radius]` (use `read_file` when editing complex functions so context is never missed).
- **Triage commit ranges:** `python scripts/dev.py diff <from..to>` (then inspect risky files directly).
- **Static invariant & privacy check:** `python scripts/dev.py lint` (or `audit`).

Core invariants:
- Keep background I/O helpers (`TrackStore`, `NSItemProvider.loadObject`, off-main renders) `nonisolated static` for Swift 6 `@MainActor` safety.
- Never edit/commit/push inside read-only reference repos (`Track-flagship`, `Track-iOS`).
