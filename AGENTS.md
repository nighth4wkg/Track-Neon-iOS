# Track iOS — Workspace Workflow Rules

Use `python scripts/dev.py` to keep token usage low and avoid verbose CI/shell logs:
- **Ship & wait for CI:** `python scripts/dev.py ship "Title" ["Body"]` (runs `precheck` + `lint` first; put `[shot:testName]` or `[tour]` in the body, not the title, because the title is the SideStore release note).
- **Precheck before push:** `python scripts/dev.py precheck` (blocks duplicate top-level types and unknown UI test labels; read every new-name warning and confirm it exists before pushing).
- **Screenshot proof for visible fixes:** add a short `TourAndMotionTests` test that performs the action, asserts visibility, and calls `snap()`; run it via `[shot:testName]` in the commit body and inspect the screenshot before reporting done.
- **Prove new tests fail without their fix:** before shipping a fix batch, run the new tests with the fixes undone on a throwaway branch (`gh workflow run build.yml --ref <branch>`), confirm each test fails on its own assertion, then delete the branch.
- **Check CI / repo snapshot:** `python scripts/dev.py status` or `python scripts/dev.py wait [run_id]`
- **Locate code before reading whole files:** `python scripts/dev.py sym "<regex>"` and `python scripts/dev.py ctx <file> "<regex>" [radius]` (use `read_file` when editing complex functions so context is never missed).
- **Triage commit ranges:** `python scripts/dev.py diff <from..to>` (then inspect risky files directly).
- **Static invariant & privacy check:** `python scripts/dev.py lint` (or `audit`).

Core invariants:
- Keep background I/O helpers (`TrackStore`, `NSItemProvider.loadObject`, off-main renders) `nonisolated static` for Swift 6 `@MainActor` safety.
- Never edit/commit/push inside read-only reference repos (`Track-flagship`, `Track-iOS`).

Operating rules:
- **Proceed, then present:** never ask "should I?" on reversible work. Ask first before a push that publishes a release (unless my message already says to ship), deleting user data, removing a feature, or changing how the app looks.
- **Prove it works:** never claim done without real evidence (the test run, screenshot, value, or diff). Say what you did not check.
- **Attack the premise:** after 2 failed fixes on the same bug, write down the shared assumption and test it before trying fix 3.
- **Smallest change & root causes:** make the smallest change that fully works, and fix the fault at its source and every copy of it. Delete code only when you have checked that nothing uses it.
- **Guard context & encode lessons:** delegate bulk reads to a subagent (keep short summaries here), and turn any repeated correction into a check or rule.
