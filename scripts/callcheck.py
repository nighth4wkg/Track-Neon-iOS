"""Finds, without a Mac, two mistakes that can't compile: a wrong, missing or extra argument in a call to the app's
own code, and `Type.member` where the app's own Type has no such member.

Only code declared in this repository is judged; whatever could come from Apple is left alone.
`python scripts/dev.py eval` replays it on past builds (scripts/eval_cases.json).
"""

from __future__ import annotations

import re
from bisect import bisect_right
from functools import lru_cache
from typing import NamedTuple

# What Swift gives every type, or adds for the protocols in PLAIN.
BUILT_IN = {"self", "init", "Type", "Protocol", "allCases", "none", "some"}
PLAIN = {
    "String", "Int", "Double", "CGFloat", "CaseIterable", "Codable", "Decodable", "Encodable", "Hashable", "Equatable",
    "Comparable", "Sendable", "Identifiable", "Error", "CodingKey", "AnyObject", "LocalizedError",
}
BRACKET = re.compile(r"[()\[\]{}]")
QUOTE = re.compile(r'(#*)("""|")')
TYPE = re.compile(r"\b(class|struct|enum|actor|protocol|extension)\s+([A-Z][\w.]*)([^{}]*)\{")
FUNC = re.compile(r"(?<![\w.])(?:func\s+(\w+)|(init)[?!]?)\s*(?:<[^()]*>)?\s*\(")
NAME = re.compile(r"\b(?:var|let|typealias|associatedtype|class|struct|enum|actor|protocol)\s+`?(\w+(?:\s*,\s*\w+)*)")
CASE = re.compile(r"\bcase\s+((?:[^\n{]|(?<=,)\n)*)")
FIELD = re.compile(r"([^\n;]*)\b(let|var)\s+([^\n;]+)")
USE = re.compile(r"(?<![\w.@#])((?:[A-Z]\w*\.)*[A-Z]\w*)(\.shared)?(?:\.([a-z_]\w*))?(\()?")
BARE = re.compile(r"(?<![\w.@#`])([a-z_]\w*)\(")
TAIL = re.compile(r"[ \t]*(?:\w+\s*:\s*)?\{")


class Param(NamedTuple):
    label: str | None
    optional: bool
    many: bool


def blank(s: str) -> str:
    """Comments and the text inside strings become spaces; code in \\( ) stays, and so does every position."""
    out = list(s)
    i, n = 0, len(s)
    open_: list[list] = []   # for each open string: its closing quote, and how deep we are in a \( )

    def wipe(a: int, b: int) -> None:
        for k in range(a, min(b, n)):
            if out[k] != "\n":
                out[k] = " "

    while i < n:
        if open_ and open_[-1][1] == 0:
            quote = open_[-1][0]
            hashes = quote.lstrip('"')
            if s.startswith(quote, i):
                wipe(i + 1, i + len(quote))
                i += len(quote)
                open_.pop()
            elif s.startswith("\\" + hashes + "(", i):
                wipe(i, i + 1 + len(hashes))
                i += 2 + len(hashes)
                open_[-1][1] = 1
            else:
                step = 2 if s[i] == "\\" and not hashes else 1
                wipe(i, i + step)
                i += step
        elif s.startswith(("//", "/*"), i):
            j = s.find("\n", i) if s[i + 1] == "/" else s.find("*/", i) + 2
            j = j if j > i else n
            wipe(i, j)
            i = j
        elif s[i] in '"#' and (m := QUOTE.match(s, i)):
            wipe(i, m.start(2))
            wipe(m.start(2) + 1, m.end())
            open_.append([m[2] + m[1], 0])
            i = m.end()
        else:
            if open_:
                open_[-1][1] += (s[i] in "([{") - (s[i] in ")]}")
            i += 1
    return "".join(out)


class File:
    """One file without its texts, with the partner of every bracket and the { } depth at every place."""

    def __init__(self, source: str) -> None:
        self.s = blank(source)
        self.close: dict[int, int] = {}
        self.marks: list[int] = []
        self.levels = [0]
        self.spans: list[tuple[int, int, str]] = []   # each type's body and full name, outer ones first
        waiting: list[int] = []
        for m in BRACKET.finditer(self.s):
            if m[0] in "([{":
                waiting.append(m.start())
            elif waiting:
                self.close[waiting.pop()] = m.start()
            if m[0] in "{}":
                self.marks.append(m.start())
                self.levels.append(self.levels[-1] + (1 if m[0] == "{" else -1))
        self.close.update((i, len(self.s) - 1) for i in waiting)

    def level(self, i: int) -> int:
        return self.levels[bisect_right(self.marks, i)]

    def body(self, i: int) -> tuple[int, int, str] | None:
        return next((x for x in reversed(self.spans) if x[0] < i < x[1]), None)

    def inside(self, i: int) -> str | None:
        return body[2] if (body := self.body(i)) else None


same_file = lru_cache(maxsize=None)(File)   # builds share most of their files, which keeps a replay quick


def split(s: str) -> list[str]:
    """Parts between top-level commas; <A, B> stays whole."""
    parts, depth, start = [], 0, 0
    for j, ch in enumerate(s):
        if ch in "([{" or (ch == "<" and j and s[j - 1].isalnum() and s[j + 1 : j + 2].isalnum()):
            depth += 1
        elif ch in ")]}" or (ch == ">" and depth and s[j - 1] not in "- "):
            depth -= 1
        elif ch == "," and depth == 0:
            parts.append(s[start:j])
            start = j + 1
    return [p for p in parts + [s[start:]] if p.strip()]


def params(s: str) -> list[Param]:
    out = []
    for p in split(s):
        m = re.match(r"\s*(?:@\w+\s+)*`?(\w+)`?(?:\s+\w+)?\s*:", p)
        out.append(Param(m[1] if m and m[1] != "_" else None, bool(re.search(r"(?<![=!<>])=(?!=)", p)), p.rstrip().endswith("...")))
    return out


def fits(want: list[Param], got: list[str | None], closures: int) -> bool:
    i = 0
    for label in got:
        if label is None and i and want[i - 1].many:
            continue
        while i < len(want) and want[i].label != label:
            if not (want[i].optional or want[i].many):
                return False
            i += 1
        if i == len(want):
            return False
        i += 1
    rest = want[i:]
    return len(rest) >= closures and sum(not (p.optional or p.many) for p in rest) <= closures


class Kind:
    def __init__(self) -> None:
        self.what = ""
        self.members: set[str] = set()
        self.funcs: dict[str, list[list[Param]]] = {}
        self.fields: list[Param] = []
        self.supers: set[str] = set()


class Code:
    def __init__(self, sources: dict[str, str]) -> None:
        self.files = {name: same_file(source) for name, source in sources.items()}
        self.kinds: dict[str, Kind] = {}
        self.free: dict[str, list[list[Param]]] = {}
        for f in self.files.values():
            self._read(f)

    def _read(self, f: File) -> None:
        s = f.s
        found = []
        f.spans = []
        for m in TYPE.finditer(s):
            start = m.end() - 1
            outer = f.inside(m.start())
            name = m[2] if m[1] == "extension" or not outer else f"{outer}.{m[2]}"
            f.spans.append((start, f.close[start], name))
            found.append((m, *f.spans[-1]))

        for m, start, end, name in found:
            k = self.kinds.setdefault(name, Kind())
            if m[1] != "extension":
                k.what = m[1]
            head = re.sub(r"<[^>]*>", "", m[3].split(" where ")[0])
            if ":" in head:
                k.supers |= {x.strip().split(" ")[-1] for x in head.split(":", 1)[1].split(",")}
            own = lambda x: f.level(x.start()) == f.level(start)
            for x in filter(own, NAME.finditer(s, start, end)):
                k.members.update(re.findall(r"\w+", x[1]))
            for x in filter(own, CASE.finditer(s, start, end)) if m[1] == "enum" else ():
                for c in map(str.strip, split(x[1])):
                    if cn := re.match(r"`?(\w+)`?\s*(?:\((.*)\))?", c, re.S):
                        k.members.add(cn[1])
                        k.funcs.setdefault(cn[1], []).append(params(cn[2] or ""))
            for x in filter(own, FIELD.finditer(s, start, end)) if m[1] == "struct" else ():
                k.fields += self._fields(s, x)

        for m in FUNC.finditer(s):
            name = m[1] or m[2]
            p = params(s[m.end() : f.close[m.end() - 1]])
            body = f.body(m.start())
            if body and f.level(m.start()) == f.level(body[0]):
                self.kinds[body[2]].members.add(name)
                self.kinds[body[2]].funcs.setdefault(name, []).append(p)
            elif not body and f.level(m.start()) == 0:
                self.free.setdefault(name, []).append(p)

    def _fields(self, s: str, x: re.Match[str]) -> list[Param]:
        """What a stored property adds to the init Swift writes for a struct."""
        line = x[3].split("{")[0]
        computed = "{" in x[3] and "=" not in line and not re.search(r"\{\s*(didSet|willSet)", s[x.start() : x.end() + 40])
        if computed or re.search(r"\b(static|lazy)\b", x[1]):
            return []
        out = []
        for part in split(line):
            value = "=" in part
            name = re.match(r"\s*`?(\w+)", part)
            if name and not (x[2] == "let" and value):
                out.append(Param(name[1], value or (x[2] == "var" and part.rstrip().endswith(("?", "!"))), False))
        return out

    def resolve(self, path: str, inside: str | None) -> str | None:
        """The full name of an own type, seen from inside another."""
        around = inside.split(".") if inside else []
        for n in range(len(around), -1, -1):
            full = ".".join(around[:n] + [path])
            if full in self.kinds and self.kinds[full].what:
                return full
            if n and path.split(".")[0] in self.kinds.get(".".join(around[:n]), Kind()).members:
                return None
        return None

    def family(self, name: str) -> tuple[list[Kind], bool]:
        """The type and all it inherits; True when none of it is Apple's."""
        out, known, todo, seen = [], True, [name], set()
        while todo:
            t = todo.pop()
            if t in seen:
                continue
            seen.add(t)
            if full := self.resolve(t, name):
                out.append(self.kinds[full])
                todo += self.kinds[full].supers
            elif t not in PLAIN:
                known = False
        return out, known


def check(sources: dict[str, str]) -> list[str]:
    code = Code(sources)
    out: list[str] = []
    for path, f in code.files.items():
        s = f.s
        say = lambda i, text: out.append(f"{path}:{s.count(chr(10), 0, i) + 1}: {text}")

        def call(i: int, open_: int, what: str, options: list[list[Param]]) -> None:
            end = f.close[open_]
            args = split(s[open_ + 1 : end])
            if re.fullmatch(r"\s*(?:\w+\s*:\s*)+", s[open_ + 1 : end]) or any(re.match(r"\s*(?:let|var)\s", a) for a in args):
                return   # foo(_:) only names a function; case x(let y) takes a value apart
            got = [m[1] if (m := re.match(r"\s*`?([A-Za-z_]\w*)`?\s*:(?!:)", a)) else None for a in args]
            closures, j = 0, end + 1
            while m := TAIL.match(s, j):
                closures += 1
                j = f.close[m.end() - 1] + 1
            # `if foo(x) {`: the brace may belong to the if, so either reading will do
            if not any(fits(o, got, n) for o in options for n in {0, closures}):
                shown = " or ".join("(" + ", ".join((p.label or "_") + "?" * p.optional for p in o) + ")" for o in options[:3])
                say(i, f"{what}({', '.join(g or '_' for g in got)}) doesn't match {shown}")

        for m in USE.finditer(s):
            if re.search(r"\b(?:class|struct|enum|extension|protocol|actor|typealias)\s+$", s[max(0, m.start() - 12) : m.start()]):
                continue
            here = f.inside(m.start())
            name = here if m[1] == "Self" else code.resolve(m[1], here)
            if not name or code.kinds[name].what in ("", "protocol"):
                continue
            member = m[3]
            kinds, known = code.family(name)
            if member and member not in BUILT_IN:
                if known and not any(member in k.members for k in kinds):
                    say(m.start(), f"{name} has no '{member}'")
                options = [o for k in kinds for o in k.funcs.get(member, [])]
                if m[4] and options:
                    call(m.start(), m.end() - 1, f"{name}.{member}", options)
            elif m[4] and not m[2] and member in (None, "init"):
                k = kinds[0]
                options = list(k.funcs.get("init", []))
                if k.what == "struct":
                    options.append(k.fields)
                elif k.what == "enum" or not options:
                    continue
                elif not known:
                    options.append([])   # UIView() and the like
                call(m.start(), m.end() - 1, name, options)

        for m in BARE.finditer(s):
            name = m[1]
            here = f.inside(m.start())
            if name not in code.free or s[: m.start()].endswith("func ") or (here and any(name in k.members for k in code.family(here)[0])):
                continue
            if not re.search(rf"\b(?:let|var)\s+{name}\b|[(,]\s*(?:\w+\s+)?{name}\s*:", s):   # else a local thing of that name
                call(m.start(), m.end() - 1, name, code.free[name])
    return out
