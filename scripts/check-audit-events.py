#!/usr/bin/env python3
"""The events of the iPhone audit log are named the same everywhere:

- ios/App/AuditLog.swift (`enum Event`, the raw values),
- docs/AUDIT.md and docs/AUDIT.de.md (the event tables, one row each),
- lib/x-audit.sh (the map from an event to its `deploys audit` action; "note" is the fallback there).

The action column of both tables must be the action lib/x-audit.sh gives the event, and the "Written now" column must say
yes (ja) exactly for the events some `AuditTrail.record(` call in ios/App writes.

    python3 -I scripts/check-audit-events.py
"""
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent


def read(rel):
    return (ROOT / rel).read_text(encoding="utf-8")


def main():
    problems = []
    swift = read("ios/App/AuditLog.swift")
    block = re.search(r"enum Event: String, CaseIterable \{(.*?)var result", swift, re.S)
    body = block.group(1) if block else ""
    cases = dict(re.findall(r"case (\w+) = \"([a-z.]+)\"", body))
    events = set(cases.values())
    if not events:
        print("check-audit-events: no events found in ios/App/AuditLog.swift")
        return 1

    jq = read("lib/x-audit.sh")
    m = re.search(r"def jaction:.*?\(\{(.*?)\}\[\$e\]", jq, re.S)
    actions = dict(re.findall(r'"([a-z.]+)":"([a-z]+)"', m.group(1))) if m else {}
    actions.setdefault("note", "note")
    for e in sorted(events - set(actions)):
        problems.append(f"lib/x-audit.sh: {e} has no action (deploys audit would show it as a note)")
    for e in sorted(set(actions) - events):
        problems.append(f"lib/x-audit.sh: {e} is no event of ios/App/AuditLog.swift")

    # Entries are also built elsewhere and passed to record as a variable: `if let e = Type.build(...) { record(e) }`.
    sources = {f: f.read_text(encoding="utf-8") for f in sorted((ROOT / "ios/App").glob("*.swift"))}
    names, todo = set(), []
    for text in sources.values():
        for call in re.finditer(r"AuditTrail\.record\(", text):
            var = re.match(r"(\w+)\)", text[call.end():])
            if var:
                line = text[text.rfind("\n", 0, call.start()) + 1:call.start()]
                todo += re.findall(r"\blet " + var.group(1) + r" = [A-Z]\w*\.(\w+)\(", line)
            else:
                # The first event: of the call, also when it spans lines.
                first = re.search(r"event: \.(\w+)", text[call.end():call.end() + 400])
                if first:
                    names.add(first.group(1))
    seen_funcs = set()
    while todo:
        func = todo.pop()
        if func in seen_funcs:
            continue
        seen_funcs.add(func)
        # The builder's body (every static func of that name), and the builders it calls.
        for text in sources.values():
            for body in re.findall(r"^    static func " + func + r"\(.*?^    \}", text, re.S | re.M):
                names.update(re.findall(r"event: \.(\w+)", body))
                todo += re.findall(r"\b[A-Z]\w*\.(\w+)\(", body)
    written = {cases[n] for n in names if n in cases}

    for doc, yes in (("docs/AUDIT.md", "yes"), ("docs/AUDIT.de.md", "ja")):
        rows = re.findall(r"^\| `([a-z.]+)` \| `([a-z]+)` \| ([^|]+?) \|", read(doc), re.M)
        seen = {}
        for e, a, w in rows:
            if e in seen:
                problems.append(f"{doc}: {e} is in the table twice")
            seen[e] = (a, w.strip())
        for e in sorted(events - set(seen)):
            problems.append(f"{doc}: the event {e} has no row")
        for e in sorted(set(seen) - events):
            problems.append(f"{doc}: {e} is no event of ios/App/AuditLog.swift")
        for e, (a, w) in sorted(seen.items()):
            if e in actions and actions[e] != a:
                problems.append(f"{doc}: {e} says the action {a}, lib/x-audit.sh gives {actions[e]}")
            if (w == yes) != (e in written):
                problems.append(f"{doc}: {e} says \"{w}\" in the written column, but the app "
                                + ("writes it" if e in written else "does not write it (no AuditTrail.record with it)"))

    for p in problems:
        print(p)
    print(f"check-audit-events: {len(events)} events, {len(written)} written now, {len(problems)} problems")
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
