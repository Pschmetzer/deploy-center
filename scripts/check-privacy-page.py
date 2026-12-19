#!/usr/bin/env python3
"""The privacy pages name every kind of data the iPhone app keeps (IDEEN-74 J763), and the app's inventory lists every
file the code writes (J781). ios/App/DataInventory.swift is the inventory: each kind has a word that site/privacy.html
and site/datenschutz.html must contain, and `files` must be the files the code writes (appendingPathComponent("x.json"),
fileName = "x.json").

    python3 -I scripts/check-privacy-page.py
"""
import re
import sys
from pathlib import Path

root = Path(__file__).resolve().parent.parent


def main():
    inv = (root / "ios/App/DataInventory.swift").read_text(encoding="utf-8")
    kinds = re.findall(r'Kind\(id: "([^"]+)".*?pageWord: "([^"]+)", pageWordDE: "([^"]+)"\)', inv, re.S)
    block = re.search(r"static let files = \[([^\]]*)\]", inv)
    if not kinds or not block:
        print("FAIL ios/App/DataInventory.swift: no kinds or no files list found"); return 1
    problems = []
    pages = {"site/privacy.html": 1, "site/datenschutz.html": 2}
    for page, col in pages.items():
        text = (root / page).read_text(encoding="utf-8").lower()
        for k in kinds:
            if k[col].lower() not in text:
                problems.append(f"{page} does not name \"{k[col]}\" (DataInventory kind {k[0]})")
    listed = set(re.findall(r'"([^"]+)"', block.group(1)))
    written = set()
    for d in ("ios/App", "shared", "widgets"):
        for f in sorted((root / d).rglob("*.swift")):
            t = f.read_text(encoding="utf-8")
            written |= set(re.findall(r'appendingPathComponent\("([\w.-]+\.json)"\)', t))
            written |= set(re.findall(r'\bfileName\s*=\s*"([\w.-]+\.json)"', t))
    for f in sorted(written - listed):
        problems.append(f"{f} is written by the app but not in DataInventory.files")
    for f in sorted(listed - written):
        problems.append(f"{f} is in DataInventory.files but the app writes no such file")
    for p in problems:
        print("FAIL " + p)
    if problems:
        return 1
    print(f"ok   the privacy pages name the {len(kinds)} kinds of DataInventory; its {len(listed)} files are the app's")
    return 0


if __name__ == "__main__":
    sys.exit(main())
