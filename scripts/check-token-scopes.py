#!/usr/bin/env python3
"""The permissions to give a token, in the docs and in the iPhone app, are the same (IDEEN-74 G 518).

docs/KEYS.md and docs/KEYS.de.md have a table `| Host | Permission |` (German: `| Host | Recht |`) with one row per
permission; ios/App/KeyPolicy.swift has `recommendedScopes`. Both must list the same permissions per host, in the same
order, and no GitHub permission may write.

    python3 -I scripts/check-token-scopes.py [repo root]
"""
import pathlib
import re
import sys


def from_swift(text):
    block = re.search(r"static let recommendedScopes[^=]*=\s*\[(.*?)\n    \]", text, re.S)
    if not block:
        return None
    out = {}
    for host, items in re.findall(r'\("(\w+)",\s*\[(.*?)\]\)', block.group(1), re.S):
        out[host] = re.findall(r'"([^"]*)"', items)
    return out


def from_doc(text):
    out = {}
    for host, perm in re.findall(r"^\|\s*(github|vercel|render)\s*\|\s*(.+?)\s*\|\s*$", text, re.M):
        out.setdefault(host, []).append(perm)
    return out


def main():
    root = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else pathlib.Path(__file__).resolve().parents[1])
    bad = []
    app = from_swift((root / "ios/App/KeyPolicy.swift").read_text(encoding="utf-8"))
    if not app:
        print("FAIL KeyPolicy.recommendedScopes not found")
        return 1
    for doc in ("docs/KEYS.md", "docs/KEYS.de.md"):
        got = from_doc((root / doc).read_text(encoding="utf-8"))
        if got != app:
            bad.append(f"{doc}: the permission table differs from KeyPolicy.recommendedScopes ({got} vs {app})")
    for perm in app.get("github", []):
        if re.search(r"(?i)write|admin", perm):
            bad.append(f"KeyPolicy.swift: the GitHub permission '{perm}' writes; the app only reads GitHub")
    for problem in bad:
        print("FAIL", problem)
    if not bad:
        print(f"ok   token permissions: docs and app agree ({sum(len(v) for v in app.values())} rows)")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
