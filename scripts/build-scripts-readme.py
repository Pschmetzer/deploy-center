#!/usr/bin/env python3
"""Writes scripts/README.md: one line per script, taken from the comment at the top of each file.

    python3 scripts/build-scripts-readme.py           write scripts/README.md
    python3 scripts/build-scripts-readme.py --check   exit 1 when scripts/README.md is not what the scripts say now

The line is the first sentence of the header comment (shell, Swift) or of the docstring (Python). Edit the
comment in the script, not the README. Standard library only, no network.
"""
import ast
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DIR = os.path.join(ROOT, "scripts")
OUT = os.path.join(DIR, "README.md")
EXTS = (".sh", ".py", ".swift")


def header(path):
    with open(path, encoding="utf-8") as f:
        text = f.read()
    lines = text.splitlines()
    if path.endswith(".py"):
        try:
            raw = ast.get_docstring(ast.parse(text)) or ""
        except SyntaxError:
            raw = ""
        raw = re.split(r"\n\s*\n", raw)[0]
    else:
        out = []
        for ln in lines:
            if ln.startswith("#!"):
                continue
            if ln.startswith("//") or ln.startswith("#"):
                out.append(ln.lstrip("/# ").rstrip())
            elif out:
                break
            elif ln.strip():
                break
        raw = "\n".join(out)
        raw = re.split(r"\n\s*\n|\n\s{2,}", raw)[0]
    flat = " ".join(raw.split())
    m = re.match(r"(.+?[.?])(\s|$)", flat)
    sent = m.group(1) if m else flat
    if len(sent) > 230:
        sent = sent[:227].rsplit(" ", 1)[0] + "..."
    return sent.replace("|", "\\|")


def build():
    rows = []
    for name in sorted(os.listdir(DIR)):
        if name.endswith(EXTS) and not name.startswith("_"):
            rows.append((name, header(os.path.join(DIR, name))))
    out = [
        "# scripts/",
        "",
        "One line per script, written by `python3 scripts/build-scripts-readme.py` from the comment at the top of",
        "each file (`--check` is part of `scripts/check-docs.py`). Edit the comment in the script, not this table.",
        "Where to start: `precheck.sh` before a pull request, `ci-local.sh` before a merge, `install-hooks.sh` once per clone.",
        "",
        "| Script | What it does |",
        "| --- | --- |",
    ]
    for n, d in rows:
        out.append(f"| `{n}` | {d or '(no header comment yet)'} |")
    return "\n".join(out) + "\n"


def main():
    text = build()
    if "--check" in sys.argv[1:]:
        cur = open(OUT, encoding="utf-8").read() if os.path.exists(OUT) else ""
        if cur != text:
            print("scripts/README.md is out of date: run python3 scripts/build-scripts-readme.py")
            return 1
        return 0
    with open(OUT, "w", encoding="utf-8") as f:
        f.write(text)
    return 0


sys.exit(main())
