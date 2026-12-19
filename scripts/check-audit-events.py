#!/usr/bin/env python3
"""The events of the iPhone audit log are named the same everywhere (IDEEN-74 items 288-290):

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

    written = set()
    for f in sorted((ROOT / "ios/App").glob("*.swift")):
        text = f.read_text(encoding="utf-8")
        # The first event: of each call, also when the call spans lines.
        for call in re.finditer(r"AuditTrail\.record\(", text):
            name = re.search(r"event: \.(\w+)", text[call.end():call.end() + 400])
            if name and name.group(1) in cases:
                written.add(cases[name.group(1)])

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
