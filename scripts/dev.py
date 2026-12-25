#!/usr/bin/env python3
"""Compact dev helper for Track-Neon-iOS to cut agent token usage.

Replaces verbose `gh run watch` spinner logs (~100 KB/build), multi-turn
push/watch/pull/log-failed loops, and large full-file reads with 1-line output.

Usage:
  python scripts/dev.py ship "Title" ["Body"]   # precheck + lint, then commit, push, wait for CI
  python scripts/dev.py precheck                # duplicate types, UI test labels, and new undeclared names
  python scripts/dev.py wait [run_id]           # silently wait for latest (or given) CI run and sync source.json
  python scripts/dev.py status                  # 1-line check of latest CI run, HEAD, dirty count, and live version
  python scripts/dev.py sym <regex>             # compact file:line symbol search across Swift sources
  python scripts/dev.py ctx <file> <regex> [r]  # show merged +/-r line windows around matches (default r=12)
  python scripts/dev.py diff [range]            # triage summary of changed files + touched Swift signatures (default HEAD~1..HEAD)
  python scripts/dev.py lint                    # fast invariant check (templates, privacy, CsvImport calendar, UI smells)
  python scripts/dev.py audit                   # alias for lint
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


def cmd_ship(title: str, body: str | None = None) -> int:
    if cmd_precheck() != 0:
        print("SHIP STOPPED: precheck failed.")
        return 1
    if cmd_audit() != 0:
        print("SHIP STOPPED: lint failed.")
        return 1
    run(["git", "add", "-A"])
    commit_cmd = ["git", "commit", "-m", title]
    if body:
        commit_cmd += ["-m", body]
    c = run(commit_cmd, check=False)
    if c.returncode != 0:
        print("COMMIT FAILED:", (c.stderr or c.stdout).strip())
        return c.returncode
    branch = run(["git", "branch", "--show-current"]).stdout.strip() or "main"
    p = run(["git", "push", "origin", branch], check=False)
    if p.returncode != 0:
        print("PUSH FAILED:", (p.stderr or p.stdout).strip())
        return p.returncode
    if branch != "main":
        print(f"Pushed branch '{branch}' (no automatic release on non-main).")
        return 0
    sha = run(["git", "rev-parse", "--short", "HEAD"]).stdout.strip()
    time.sleep(4)
    # Wait for the run matching our pushed SHA
    for _ in range(10):
        info = latest_run()
        if info.get("headSha", "").startswith(sha):
            return wait_run(int(info["databaseId"]))
        time.sleep(2)
    return wait_run(None)


def _last_green_sha() -> str:
    p = run(["gh", "run", "list", "--branch", "main", "--status", "completed", "--json", "conclusion,headSha", "--limit", "20"], check=False)
    if p.returncode == 0 and p.stdout.strip():
        for r in json.loads(p.stdout):
            if r.get("conclusion") == "success" and r.get("headSha"):
                return r["headSha"]
    return run(["git", "rev-parse", "HEAD"]).stdout.strip()


def _strip_swift(s: str) -> str:
    s = re.sub(r'"""[\s\S]*?"""', '""', s)
    s = re.sub(r'"(?:[^"\\\n]|\\.)*"', '""', s)
    return re.sub(r"//.*", "", s)


def _namecheck_warnings(base_sha: str) -> list[str]:
    W = r"[A-Za-z_]\w*"
    work: dict[str, str] = {}
    for mod in ("TrackNeon/Sources", "TrackNeonWidgets", "TrackNeonTests", "TrackNeonUITests"):
        base_dir = ROOT / mod
        if not base_dir.exists():
            continue
        for f in sorted(base_dir.rglob("*.swift")):
            rel = f.relative_to(ROOT).as_posix()
            work[rel] = _strip_swift(f.read_text(encoding="utf-8", errors="ignore"))

    base: dict[str, str] = {}
    tree = run(["git", "ls-tree", "-r", "--name-only", base_sha], check=False).stdout
    for rel in tree.splitlines():
        if rel.endswith(".swift"):
            show = run(["git", "show", f"{base_sha}:{rel}"], check=False)
            if show.returncode == 0:
                base[rel] = _strip_swift(show.stdout)

    def decls(src: dict[str, str]) -> set[str]:
        d: set[str] = set()
        for s in src.values():
            d |= set(re.findall(r"\b(?:func|var|let|class|struct|enum|protocol|actor|typealias|associatedtype)\s+(" + W + ")", s))
            for l in re.findall(r"\bcase\s+([^\n:{]+)", s):
                d |= set(re.findall(W, l))
            for p in re.findall(r"\b(?:func\s+\w+(?:<[^>]*>)?|init\??)\s*\(([\s\S]*?)\)\s*(?:async|throws|->|\{|where|\n)", s):
                d |= set(re.findall(r"(" + W + r")\s*(?:" + W + r"\s*)?:", p))
        return d

    def uses(src: dict[str, str]) -> set[tuple[str, str]]:
        u: set[tuple[str, str]] = set()
        for s in src.values():
            u |= {(".", m) for m in re.findall(r"\.(" + W + ")", s)}
            u |= {("(", m) for m in re.findall(r"(?<![.\w])([a-z]\w*)\(", s)}
            u |= {(":", m) for m in re.findall(r"[(,]\s*(" + W + r")\s*:", s)}
        return u

    def labels(src: dict[str, str]) -> dict[str, set[str]]:
        L: dict[str, set[str]] = {}
        for s in src.values():
            for m in re.finditer(r"\bfunc\s+(" + W + r")(?:<[^>]*>)?\s*\(", s):
                i = m.end()
                dep = 1
                j = i
                while j < len(s) and dep:
                    dep += (s[j] in "([{") - (s[j] in ")]}")
                    j += 1
                L.setdefault(m[1], set()).update(re.findall(r"(?:^|,)\s*(" + W + r")(?:\s+" + W + r")?\s*:", s[i : j - 1]))
        return L

    D = decls(work)
    new_uses = uses(work) - uses(base)
    out: list[str] = []
    for k, n in sorted(new_uses):
        if n not in D and n not in ("self", "init"):
            out.append(f"{k}{n}")
    types = set().union(*[set(re.findall(r"\b(?:class|struct|enum)\s+(" + W + ")", s)) for s in work.values()]) if work else set()
    L = labels(work)
    for f, s in work.items():
        if base.get(f) == s:
            continue
        for t, fn, lbl in re.findall(r"\b([A-Z]\w*)\.(" + W + r")\(\s*(" + W + r")\s*:", s):
            if t in types and fn in L and lbl not in L[fn]:
                out.append(f"{t}.{fn}({lbl}:)")
    return out


def cmd_precheck() -> int:
    errors: list[str] = []

    # 1. Duplicate top-level type in one module (nested types are indented so re.match skips them)
    type_rx = re.compile(r"(?:(?:public|private|fileprivate|internal|final)\s+)*(?:struct|class|enum|protocol|actor|typealias)\s+(\w+)")
    for mod in ("TrackNeon/Sources", "TrackNeonWidgets", "TrackNeonTests", "TrackNeonUITests"):
        seen: dict[str, str] = {}
        mod_dir = ROOT / mod
        if not mod_dir.exists():
            continue
        for f in sorted(mod_dir.rglob("*.swift")):
            rel = f.relative_to(ROOT).as_posix()
            for n, line in enumerate(f.read_text(encoding="utf-8", errors="ignore").splitlines(), 1):
                m = type_rx.match(line)
                if not m:
                    continue
                if m[1] in seen:
                    errors.append(f"{mod}: {m[1]} declared twice: {seen[m[1]]} and {rel}:{n}")
                else:
                    seen[m[1]] = f"{rel}:{n}"

    # 2. Every exact label a UI test asks for must exist in app source strings or fixture/resource JSON
    patterns: list[re.Pattern[str]] = []
    for f in (ROOT / "TrackNeon/Sources").rglob("*.swift"):
        for lit in re.findall(r'"((?:[^"\\\n]|\\.)*)"', f.read_text(encoding="utf-8", errors="ignore")):
            parts = re.split(r"\\\((?:[^()]|\([^()]*\))*\)", lit)
            if len(parts) > 1:
                fixed = re.sub(r"\\.", "", "".join(parts))
                if len(re.findall(r"[A-Za-z]", fixed)) < 3:
                    continue
            if any(parts):
                patterns.append(re.compile(".+".join(re.escape(p) for p in parts)))
    data_chunks = []
    for rel_json in ("TrackNeonUITests/Fixtures/demo.json", "TrackNeon/Resources/exercises.json", "TrackNeon/Resources/lifts.json"):
        jp = ROOT / rel_json
        if jp.exists():
            data_chunks.append(jp.read_text(encoding="utf-8", errors="ignore"))
    data = "\n".join(data_chunks)
    for f in sorted((ROOT / "TrackNeonUITests").rglob("*.swift")):
        rel = f.relative_to(ROOT).as_posix()
        for n, line in enumerate(f.read_text(encoding="utf-8", errors="ignore").splitlines(), 1):
            code = line.split("//", 1)[0]
            for label in re.findall(r'\.(?:buttons|staticTexts|textFields)\["([^"\\]+)"\]', code):
                if f'"{label}"' not in data and not any(p.fullmatch(label) for p in patterns):
                    errors.append(f'{rel}:{n}: "{label}" is not a label the app has')

    # 3. Block copy-pasted TrackStore.shared.state save/restore in tests (use shared beginIsolatedStore helper)
    raw_save_rx = re.compile(r"let\s+savedState\s*=\s*TrackStore\.shared\.state\b")
    for p in sorted((ROOT / "TrackNeonTests").rglob("*.swift")):
        rel = p.relative_to(ROOT).as_posix()
        for ln, line in enumerate(p.read_text(encoding="utf-8", errors="ignore").splitlines(), 1):
            if raw_save_rx.search(line):
                errors.append(f"{rel}:{ln}: copy-pasted TrackStore save/restore — use beginIsolatedStore() so demo mode is restored safely")

    # 4. Warnings only: new undeclared names since last green commit
    base_sha = _last_green_sha()
    warnings = _namecheck_warnings(base_sha)

    print(f"Precheck (vs {base_sha[:7]}): Errors: {len(errors)} | Warnings: {len(warnings)}")
    for e in errors:
        print("  ERROR: " + e)
    for w in warnings[:40]:
        print("  WARN:  " + w)
    if len(warnings) > 40:
        print(f"  ... ({len(warnings) - 40} more warnings)")
    return 1 if errors else 0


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

    # 3. CsvImport.swift must never use Calendar.current or a default .current calendar (Thai Buddhist calendar bug)
    csv_swift = ROOT / "TrackNeon/Sources/Core/CsvImport.swift"
    if csv_swift.exists():
        cal_rx = re.compile(r"\bCalendar\.current\b|\bCalendar\s*=\s*\.current\b")
        for i, raw_line in enumerate(csv_swift.read_text(encoding="utf-8", errors="ignore").splitlines(), 1):
            code = raw_line.split("//", 1)[0]
            if cal_rx.search(code):
                issues.append(f"CsvImport.swift:{i}: CSV years are Gregorian. Use Calendar(identifier: .gregorian).")

    # 4. Swift / UI hygiene warnings (comment-stripped, app sources only; non-blocking so legit code is never blocked)
    warnings: list[str] = []
    smell_pats = [
        ("raw .suggest == true (use resolvedSuggest)", re.compile(r"\.suggest\s*==\s*true")),
        ("unconverted endFrame.minY (use view.convert)", re.compile(r"view\.bounds\.height\s*-\s*endFrame\.minY")),
        ("slow dismiss before present (use dismissQuickly)", re.compile(r"\.dismiss\(animated:\s*true\)\s*\{[^}]*\.present\(")),
    ]
    for base in ("TrackNeon/Sources", "TrackNeonWidgets"):
        for path in sorted((ROOT / base).rglob("*.swift")):
            rel = path.relative_to(ROOT).as_posix()
            for i, raw_line in enumerate(path.read_text(encoding="utf-8", errors="ignore").splitlines(), 1):
                code = raw_line.split("//", 1)[0]
                for label, rx in smell_pats:
                    if rx.search(code):
                        warnings.append(f"{rel}:{i}: {label}")

    # 5. Everything that moves goes through Motion.swift, so it all shares one pace, one curve and Reduce Motion
    raw_motion = re.compile(r"\bUIView\.(?:animate|transition)\b|\bUIViewPropertyAnimator\(|\bCA(?:Basic|Keyframe|Spring)Animation\b|\bCAAnimationGroup\b|\bCATransition\b|\bCAEmitter\w+|\bsetSymbolImage\b|\baddSymbolEffect\b")
    for path in sorted((ROOT / "TrackNeon/Sources").rglob("*.swift")):
        if path.name == "Motion.swift":
            continue
        for i, raw_line in enumerate(path.read_text(encoding="utf-8", errors="ignore").splitlines(), 1):
            if raw_motion.search(raw_line.split("//", 1)[0]):
                issues.append(f"{path.relative_to(ROOT).as_posix()}:{i}: raw animation; use Motion")

    # 6. Check git cleanliness + live version
    st = run(["git", "status", "-s"]).stdout.strip()
    dirty = len(st.splitlines()) if st else 0
    print(f"Live: {read_live_version()} | Dirty: {dirty} | Errors: {len(issues)} | Warnings: {len(warnings)}")
    for iss in issues:
        print("  ERROR: " + iss)
    for w in warnings[:20]:
        print("  WARN:  " + w)
    if len(warnings) > 20:
        print(f"  ... ({len(warnings) - 20} more warnings)")
    return 1 if issues else 0


def cmd_ctx(file_arg: str, pattern: str, radius: int = 12) -> int:
    path = Path(file_arg)
    if not path.is_absolute():
        path = ROOT / file_arg
    if not path.exists():
        print(f"File not found: {file_arg}")
        return 1
    lines = path.read_text(encoding="utf-8", errors="ignore").splitlines()
    rx = re.compile(pattern)
    hits = [i for i, l in enumerate(lines) if rx.search(l)]
    if not hits:
        print(f"No matches in {file_arg} ({len(lines)} lines).")
        return 0
    # Merge overlapping [lo, hi] windows so lines are never duplicated or cut awkwardly
    windows: list[list[int]] = []
    for h in hits:
        lo, hi = max(0, h - radius), min(len(lines) - 1, h + radius)
        if windows and lo <= windows[-1][1] + 1:
            windows[-1][1] = max(windows[-1][1], hi)
        else:
            windows.append([lo, hi])
    print(f"{path.relative_to(ROOT).as_posix()} ({len(lines)} lines, {len(hits)} match(es)):")
    shown = 0
    for lo, hi in windows:
        if shown >= 160:
            print(f"... (truncated; use read_file for full context)")
            break
        print(f"--- lines {lo + 1}-{hi + 1} ---")
        for idx in range(lo, hi + 1):
            mark = ">" if idx in hits else " "
            print(f"{mark}{idx + 1:4d}: {lines[idx]}")
            shown += 1
    return 0


def cmd_diff(rev_range: str = "HEAD~1..HEAD") -> int:
    stat = run(["git", "diff", "--stat", rev_range], check=False)
    if stat.returncode != 0:
        print((stat.stderr or stat.stdout).strip())
        return stat.returncode
    print(stat.stdout.strip())
    raw = run(["git", "diff", "-U0", rev_range], check=False).stdout
    sig_rx = re.compile(r"^[+-]\s*(?:(?:public|private|fileprivate|internal|final|override|static|nonisolated|@MainActor)\s+)*(?:func|struct|class|enum|var|let)\s+\w+")
    cur_file = ""
    sigs: list[str] = []
    for line in raw.splitlines():
        if line.startswith("+++ b/"):
            cur_file = line[6:]
        elif sig_rx.match(line):
            sigs.append(f"  {cur_file}: {line[:120]}")
    if sigs:
        print("Touched declarations:")
        for s in sigs[:40]:
            print(s)
        if len(sigs) > 40:
            print(f"  ... ({len(sigs) - 40} more)")
    return 0


def cmd_lift(name: str) -> int:
    import unicodedata

    lifts_path = ROOT / "TrackNeon" / "Resources" / "lifts.json"
    table = json.loads(lifts_path.read_text(encoding="utf-8"))

    def compute_name_key(s: str) -> str:
        s = unicodedata.normalize("NFKD", s).lower()
        s = re.sub(r"[\u0300-\u036f]", "", s)
        s = s.replace("'", "").replace("\u2019", "").replace("`", "")
        out = []
        for ch in s:
            cat = unicodedata.category(ch)
            out.append(ch if (cat and cat[0] in ("L", "M", "N")) else " ")
        s = re.sub(r" +", " ", "".join(out))
        return s.strip()

    key = f" {compute_name_key(name)} "
    for pair in table.get("phrases", []):
        if len(pair) == 2:
            fk = compute_name_key(pair[0])
            if fk:
                key = key.replace(fk, f" {pair[1]} ")
    words = table.get("words", {})
    mkey = " ".join(words.get(w, w) for w in key.split())

    body_only = bool(re.search(table["bodyOnly"]["match"], mkey)) and not bool(
        re.search(table["bodyOnly"]["unless"], mkey)
    )
    if re.search(table["ignore"], mkey):
        matched = "ignore"
        bw = body_only
    else:
        dumbbell = bool(re.search(table["gear"]["dumbbell"], mkey))
        found = None
        for lift in table["lifts"]:
            if (not lift.get("gear") or dumbbell) and re.search(lift["match"], mkey):
                found = lift
                break
        if found:
            matched = f"{found['id']} ({found['name']}, part={found['part']})"
            bw = body_only or (found.get("bodyweight") is not None)
        else:
            matched = "unknown"
            bw = body_only

    kind = "body-only" if body_only else ("bodyweight" if bw else ("unknown" if matched == "unknown" else "weighted"))
    print(f"{name!r} -> matchKey={mkey!r} | lift={matched} | kind={kind} (isBodyweight={bw}, isBodyOnly={body_only})")
    return 0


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
        args = sys.argv[2:]
        body = None
        if len(args) >= 3 and args[-2] in ("--body", "-b"):
            body = args[-1]
            title = " ".join(args[:-2])
        elif len(args) == 2:
            title, body = args[0], args[1]
        else:
            title = " ".join(args)
        return cmd_ship(title, body)
    if cmd == "precheck":
        return cmd_precheck()
    if cmd == "wait":
        return wait_run(int(sys.argv[2]) if len(sys.argv) >= 3 else None)
    if cmd == "status":
        return cmd_status()
    if cmd == "sym" and len(sys.argv) >= 3:
        return cmd_sym(sys.argv[2])
    if cmd == "ctx" and len(sys.argv) >= 4:
        r = int(sys.argv[4]) if len(sys.argv) >= 5 else 12
        return cmd_ctx(sys.argv[2], sys.argv[3], r)
    if cmd == "diff":
        return cmd_diff(sys.argv[2] if len(sys.argv) >= 3 else "HEAD~1..HEAD")
    if cmd in ("audit", "lint"):
        return cmd_audit()
    if cmd == "lift" and len(sys.argv) >= 3:
        return cmd_lift(" ".join(sys.argv[2:]))
    print(__doc__)
    return 1


if __name__ == "__main__":
    raise SystemExit(main())
