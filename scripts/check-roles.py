#!/usr/bin/env python3
"""The role matrix (who may do what) is the same in docs/TEAM.md, docs/TEAM.de.md and ios/App/Roles.swift.

docs/TEAM.md has `| Action | Viewer | Deployer | Admin |` with yes/no; TEAM.de.md the same rows in the same order with
ja/nein; Roles.swift `matrix` the same actions (in English) with true/false. An admin may do everything a deployer may.

    python3 -I scripts/check-roles.py [repo root]
"""
import json
import pathlib
import re
import sys


def table(text, head, yes, no):
    m = re.search(r"^\| " + re.escape(head) + r" \|.*\n\|[ -|]+\n((?:\|.*\n)+)", text, re.M)
    if not m:
        return None
    rows = []
    for line in m.group(1).splitlines():
        cells = [c.strip() for c in line.strip().strip("|").split("|")]
        if len(cells) != 4 or any(c not in (yes, no) for c in cells[1:]):
            return None
        rows.append((cells[0], *(c == yes for c in cells[1:])))
    return rows


def main():
    root = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else pathlib.Path(__file__).resolve().parents[1])
    swift = (root / "ios/App/Roles.swift").read_text(encoding="utf-8")
    block = re.search(r"static let matrix[^=]*=\s*\[(.*?)\n    \]", swift, re.S)
    app = [(a, v == "true", d == "true", ad == "true") for a, v, d, ad in
           re.findall(r'\("([^"]+)",\s*(true|false),\s*(true|false),\s*(true|false)\)', block.group(1) if block else "")]
    bad = []
    if not app:
        bad.append("ios/App/Roles.swift: matrix not found")
    en = table((root / "docs/TEAM.md").read_text(encoding="utf-8"), "Action", "yes", "no")
    de = table((root / "docs/TEAM.de.md").read_text(encoding="utf-8"), "Aktion", "ja", "nein")
    if en != app:
        bad.append(f"docs/TEAM.md: the role table differs from Roles.matrix ({en} vs {app})")
    if de is None or [r[1:] for r in de] != [r[1:] for r in app]:
        bad.append("docs/TEAM.de.md: the role table differs from Roles.matrix (row by row)")
    shared = json.loads((root / "docs/roles.json").read_text(encoding="utf-8"))["actions"]
    if [(r["action"], r["viewer"], r["deployer"], r["admin"]) for r in shared] != app:
        bad.append("docs/roles.json: the actions differ from Roles.matrix")
    for a, v, d, ad in app:
        if (d and not ad) or (v and not d):
            bad.append(f"Roles.swift: '{a}': a higher role may not do less than a lower one")
    for problem in bad:
        print("FAIL", problem)
    if not bad:
        print(f"ok   role matrix: docs and app agree ({len(app)} actions)")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
