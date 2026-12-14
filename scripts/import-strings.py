#!/usr/bin/env python3
"""Puts edited German texts back into the Swift sources: the way back of scripts/export-strings.py (IDEEN-14 #13).

    python3 -I scripts/import-strings.py strings.tsv            dry run: lists what would change, writes nothing
    python3 -I scripts/import-strings.py strings.tsv --write    writes the changed files

The input is the TSV of export-strings.py (file, line, English, Deutsch) after a translator edited the last column.
A row changes a pair only where the same file still has an L("English", …) with exactly that English, so a source that
moved on since the export is left alone and reported. The line number is a hint only: the English decides. A new
German text must keep the interpolations of the old one (\\(name) …), or the row is refused. Exit 1 when a row was
refused or did not match, so a script can stop. Standard library only.
"""
import os
import re
import sys

ROOT = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))  # -I leaves the script folder out
from swiftstrings import CALL, parse_lit, skip_space, skip_expr  # noqa: E402


def interpolations(lit):
    """The \\( … ) parts of a literal's text, in order."""
    out, i = [], 0
    while True:
        j = lit.find("\\(", i)
        if j < 0:
            return out
        e = skip_expr(lit, j + 2)
        if e is None:
            return out
        out.append(lit[j:e])
        i = e


def to_literal(cell):
    """A TSV cell (quotes plain, line breaks as \\n) as the inside of a Swift literal."""
    return re.sub(r'(?<!\\)"', '\\\\"', cell.replace("\t", " "))


def from_literal(lit):
    """The inside of a Swift literal as export-strings.py writes it into a cell."""
    return lit.replace('\\"', '"')


def pair_spans(src):
    """Each L("en", "de") of a source: (english literal, german literal, start, end of the german literal)."""
    for m in CALL.finditer(src):
        i = skip_space(src, m.end())
        a = parse_lit(src, i) if src.startswith('"', i) else None
        if not a:
            continue
        k = skip_space(src, a[1])
        if not src.startswith(",", k):
            continue
        k = skip_space(src, k + 1)
        b = parse_lit(src, k) if src.startswith('"', k) else None
        if b and src.startswith(")", skip_space(src, b[1])):
            yield a[0], b[0], k + 1, b[1] - 1


def read_rows(path):
    rows = []
    with open(path, encoding="utf-8") as f:
        for n, line in enumerate(f, 1):
            cells = line.rstrip("\n").rstrip("\r").split("\t")
            if n == 1 and cells[:1] == ["file"]:
                continue
            if len(cells) < 4 or not line.strip():
                rows.append((n, None))
                continue
            rows.append((n, {"file": cells[0], "line": cells[1], "en": cells[2], "de": "\t".join(cells[3:])}))
    return rows


def main(argv):
    if any(a in ("-h", "--help") for a in argv) or not [a for a in argv if not a.startswith("-")]:
        print(__doc__)
        return 0 if argv else 2
    write = "--write" in argv
    tsv = [a for a in argv if not a.startswith("-")][0]
    changes, problems, files = 0, 0, {}
    for n, row in read_rows(tsv):
        if row is None:
            print(f"{tsv}:{n}: not a row of four columns, left out")
            problems += 1
            continue
        rel = os.path.normpath(row["file"])
        path = os.path.join(ROOT, rel)
        if rel.startswith("..") or os.path.isabs(rel) or not rel.endswith(".swift") or not os.path.isfile(path):
            print(f"{tsv}:{n}: no such Swift file in the repo: {row['file']}")
            problems += 1
            continue
        if rel not in files:
            files[rel] = open(path, encoding="utf-8").read()
        src = files[rel]
        en, de = to_literal(row["en"]), to_literal(row["de"])
        hits = [(old, s, e) for e_lit, old, s, e in pair_spans(src) if e_lit == en]
        if not hits:
            print(f"{rel}: the English text is not there any more (changed since the export?): {row['en'][:60]}")
            problems += 1
            continue
        todo = [(old, s, e) for old, s, e in hits if old != de]
        if not todo:
            continue
        if any(interpolations(old) != interpolations(de) for old, _s, _e in todo):
            print(f"{rel}: refused, the interpolations differ from the source: {row['de'][:60]}")
            problems += 1
            continue
        for old, s, e in sorted(todo, key=lambda t: -t[1]):
            src = src[:s] + de + src[e:]
            print(f"{rel}: {from_literal(old)[:50]!r} -> {row['de'][:50]!r}")
            changes += 1
        files[rel] = src
    if write:
        for rel, src in files.items():
            path = os.path.join(ROOT, rel)
            if open(path, encoding="utf-8").read() != src:
                tmp = path + ".import-tmp"
                with open(tmp, "w", encoding="utf-8") as f:
                    f.write(src)
                os.replace(tmp, path)
    print(f"{changes} text(s) {'changed' if write else 'would change (dry run: --write writes them)'}, {problems} row(s) not used")
    return 1 if problems else 0


sys.exit(main(sys.argv[1:]))
