#!/usr/bin/env python3
"""Compact dev helper for Track-Neon-iOS to cut agent token usage.

Replaces verbose `gh run watch` spinner logs (~100 KB/build), multi-turn
push/watch/pull/log-failed loops, and large full-file reads with 1-line output.

Usage:
  python scripts/dev.py ship "Commit message"   # add, commit, push, wait silently, pull source.json or print concise errors
  python scripts/dev.py wait [run_id]           # silently wait for latest (or given) CI run and sync source.json
  python scripts/dev.py status                  # 1-line check of latest CI run, HEAD, dirty count, and live version
  python scripts/dev.py sym <regex>             # compact file:line symbol search across Swift sources
  python scripts/dev.py audit                   # fast static check (templates, privacy/secrets, git status)
"""

from __future__ import annotations

import json
import re
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def run(cmd: list[str], check: bool = True) -> subprocess.CompletedProcess[str]:
    return subprocess.run(cmd, cwd=ROOT, text=True, capture_output=True, check=check)


def latest_run() -> dict:
    out = run(["gh", "run", "list", "--limit", "1", "--json", "databaseId,status,conclusion,headSha,displayTitle"]).stdout
    runs = json.loads(out)
    return runs[0] if runs else {}


def wait_run(run_id: int | None = None, poll_sec: int = 15) -> int:
    if run_id is None:
        info = latest_run()
        if not info:
            print("ERROR: no GitHub Actions runs found")
            return 1
        run_id = int(info["databaseId"])

    t0 = time.monotonic()
    while True:
        p = run(["gh", "run", "view", str(run_id), "--json", "status,conclusion"], check=False)
        if p.returncode != 0 or not p.stdout.strip():
            time.sleep(poll_sec)
            continue
        data = json.loads(p.stdout)
        if data.get("status") == "completed":
            elapsed = int(time.monotonic() - t0)
            conclusion = data.get("conclusion", "unknown")
            if conclusion == "success":
                run(["git", "pull", "--rebase", "origin", "main"], check=False)
                ver = read_live_version()
                print(f"OK {ver} (run {run_id}, {elapsed // 60}m{elapsed % 60:02d}s) — source.json synced")
                return 0
            print(f"FAIL run {run_id} ({conclusion}, {elapsed // 60}m{elapsed % 60:02d}s)")
            print_failed_lines(run_id)
            return 1
        time.sleep(poll_sec)


def print_failed_lines(run_id: int) -> None:
    p = run(["gh", "run", "view", str(run_id), "--log-failed"], check=False)
    pat = re.compile(r"(error:|XCTAssert|Test Case .* failed|FAILED)", re.IGNORECASE)
    hits = [line.strip() for line in p.stdout.splitlines() if pat.search(line)]
    for line in hits[:25]:
        print("  " + line[-220:])


def read_live_version() -> str:
    src = ROOT / "source.json"
    if not src.exists():
        return "?"
    m = re.search(r'"version"\s*:\s*"([^"]+)"', src.read_text(encoding="utf-8"))
    return f"v{m.group(1)}" if m else "?"


def cmd_ship(msg: str) -> int:
    run(["git", "add", "-A"])
    c = run(["git", "commit", "-m", msg], check=False)
    if c.returncode != 0:
        print("COMMIT FAILED:", (c.stderr or c.stdout).strip())
        return c.returncode
    p = run(["git", "push", "origin", "main"], check=False)
    if p.returncode != 0:
        print("PUSH FAILED:", (p.stderr or p.stdout).strip())
        return p.returncode
    sha = run(["git", "rev-parse", "--short", "HEAD"]).stdout.strip()
    time.sleep(4)
    # Wait for the run matching our pushed SHA
    for _ in range(10):
        info = latest_run()
        if info.get("headSha", "").startswith(sha):
            return wait_run(int(info["databaseId"]))
        time.sleep(2)
    return wait_run(None)


def cmd_sym(pattern: str) -> int:
    rx = re.compile(pattern)
    hits = 0
    for base in ("TrackNeon/Sources", "TrackNeonWidgets", "TrackNeonTests"):
        for path in sorted((ROOT / base).rglob("*.swift")):
            rel = path.relative_to(ROOT).as_posix()
            for i, line in enumerate(path.read_text(encoding="utf-8", errors="ignore").splitlines(), 1):
                if rx.search(line):
                    print(f"{rel}:{i}: {line.strip()}")
                    hits += 1
                    if hits >= 80:
                        print("... (truncated at 80 matches)")
                        return 0
    if hits == 0:
        print("No matches.")
    return 0


def cmd_audit() -> int:
    issues: list[str] = []
    # 1. Verify SplitTemplates names exist in exercises.json
    ex_json = ROOT / "TrackNeon/Resources/exercises.json"
    te_swift = ROOT / "TrackNeon/Sources/Core/TrainingEngine.swift"
    if ex_json.exists() and te_swift.exists():
        lib = {re.sub(r"[^a-z0-9]+", " ", n.lower()).strip() for n in json.loads(ex_json.read_text(encoding="utf-8"))}
        block = te_swift.read_text(encoding="utf-8").split("static func makeSplit")[0]
        for m in re.finditer(r'Template\(name:\s*"([^"]+)",\s*exercises:\s*\[([^\]]+)\]', block, re.S):
            tname, body = m.group(1), m.group(2)
            for ex in re.findall(r'"([^"]+)"', body):
                key = re.sub(r"[^a-z0-9]+", " ", ex.lower()).strip()
                if key not in lib:
                    issues.append(f"Template '{tname}' has non-library exercise: '{ex}'")

    # 2. Privacy/secret scan on tracked text files
    secret_pats = [
        ("API_KEY", re.compile(r"AIza[0-9A-Za-z_-]{20,}|sk-[0-9A-Za-z]{20,}|ghp_[0-9A-Za-z]{20,}|gho_[0-9A-Za-z]{20,}")),
        ("LOCAL_PATH", re.compile(r"C:\\\\Users|C:/Users|DESKTOP-", re.I)),
        ("EMAIL", re.compile(r"[A-Za-z0-9._%+-]+@(?!local\b|anthropic\.com\b|users\.noreply\.github\.com\b)[A-Za-z0-9.-]+\.[A-Za-z]{2,}")),
    ]
    for f in run(["git", "ls-files"]).stdout.splitlines():
        if f == "scripts/dev.py":
            continue
        p = ROOT / f
        if not p.exists() or p.suffix.lower() in {".png", ".jpg", ".jpeg", ".mov", ".ipa", ".zip"}:
            continue
        txt = p.read_text(encoding="utf-8", errors="ignore")
        for tag, rx in secret_pats:
            if rx.search(txt):
                issues.append(f"Privacy ({tag}) hit in {f}")

    # 3. Check git cleanliness + live version
    st = run(["git", "status", "-s"]).stdout.strip()
    dirty = len(st.splitlines()) if st else 0
    print(f"Live: {read_live_version()} | Dirty files: {dirty} | Issues: {len(issues)}")
    for iss in issues:
        print("  - " + iss)
    return 1 if issues else 0


def cmd_status() -> int:
    info = latest_run()
    sha = run(["git", "rev-parse", "--short", "HEAD"]).stdout.strip()
    st = run(["git", "status", "-s"]).stdout.strip()
    dirty = len(st.splitlines()) if st else 0
    rid = info.get("databaseId", "?")
    status = info.get("status", "?")
    concl = info.get("conclusion") or "running"
    print(f"HEAD {sha} | Live {read_live_version()} | Dirty {dirty} | CI #{rid}: {status} ({concl})")
    return 0


def main() -> int:
    if len(sys.argv) < 2:
        print(__doc__)
        return 1
    cmd = sys.argv[1]
    if cmd == "ship" and len(sys.argv) >= 3:
        return cmd_ship(" ".join(sys.argv[2:]))
    if cmd == "wait":
        return wait_run(int(sys.argv[2]) if len(sys.argv) >= 3 else None)
    if cmd == "status":
        return cmd_status()
    if cmd == "sym" and len(sys.argv) >= 3:
        return cmd_sym(sys.argv[2])
    if cmd == "audit":
        return cmd_audit()
    print(__doc__)
    return 1


if __name__ == "__main__":
    raise SystemExit(main())
