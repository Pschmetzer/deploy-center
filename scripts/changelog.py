#!/usr/bin/env python3
"""Moves the changelog fragments (changes/*.md, without README.md) under "## Unreleased" and removes the files.

  scripts/changelog.py          merge (scripts/bump.sh runs this at release time)
  scripts/changelog.py --check  only check the fragments: "- " lines and their indented continuations
"""
import os
import sys

ROOT = os.environ.get("CHANGELOG_ROOT") or os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def fragments():
    d = os.path.join(ROOT, "changes")
    if not os.path.isdir(d):
        return []
    return [os.path.join(d, n) for n in sorted(os.listdir(d)) if n.endswith(".md") and n != "README.md"]


def main():
    lines, bad = [], []
    for path in fragments():
        with open(path, encoding="utf-8") as f:
            own = [l for l in f.read().splitlines() if l.strip()]
        if not own or not own[0].startswith("- ") or any(not l.startswith(("- ", "  ")) for l in own):
            bad.append("%s: only \"- \" lines (and their indented continuations)" % os.path.relpath(path, ROOT))
        lines += own
    if bad:
        sys.exit("\n".join(bad))
    if "--check" in sys.argv[1:] or not lines:
        return
    log = os.path.join(ROOT, "CHANGELOG.md")
    with open(log, encoding="utf-8") as f:
        text = f.read()
    head = "## Unreleased\n"
    if head not in text:
        sys.exit('CHANGELOG.md has no "## Unreleased"')
    before, after = text.split(head, 1)
    with open(log, "w", encoding="utf-8") as f:
        f.write(before + head + "\n" + "\n".join(lines) + "\n" + ("" if after.startswith("\n- ") else "\n") + after.lstrip("\n"))
    for path in fragments():
        os.remove(path)
    print("%d changelog lines from changes/" % len(lines))


if __name__ == "__main__":
    main()
