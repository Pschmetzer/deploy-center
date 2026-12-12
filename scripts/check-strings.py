#!/usr/bin/env python3
"""Checks every L("English", "Deutsch") pair in the Swift sources:
- neither text is empty
- both interpolate the same values: \\(n) in one needs \\(n) in the other (string literals inside
  an interpolation, such as n == 1 ? "commit" : "commits", may differ: they are translated too)
- a text of more than three words is not the same in both languages (a German text left out)

    python3 -I scripts/check-strings.py [file.swift …]    default: app/ shared/ widgets/ ios/App/
Without file arguments it also checks the German docs pages: a docs/X.de.md under half the size of docs/X.md is a
short version and has to link X.md in its first ten lines, so a reader knows there is more.
Exits 1 and lists each problem. Standard library only.
"""
import glob
import os
import re
import sys

ROOT = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
# A one-line Swift string literal; an interpolation may hold parentheses and literals of its own.
LIT = r'"((?:[^"\\\n]|\\\((?:[^()"]|"(?:[^"\\]|\\.)*"|\((?:[^()"]|"(?:[^"\\]|\\.)*")*\))*\)|\\.)*)"'
PAIR = re.compile(r"\bL\(\s*" + LIT + r"\s*,\s*" + LIT + r"\s*\)")
INTERP = re.compile(r'\\\(((?:[^()"]|"(?:[^"\\]|\\.)*"|\((?:[^()"]|"(?:[^"\\]|\\.)*")*\))*)\)')


def values(text):
    """The interpolated expressions, with the string literals inside them blanked out."""
    return sorted(re.sub(r'"(?:[^"\\]|\\.)*"', '""', e).replace(" ", "") for e in INTERP.findall(text))


def check(path, problems):
    src = open(path, encoding="utf-8").read()
    rel = os.path.relpath(path, ROOT)
    count = 0
    for m in PAIR.finditer(src):
        count += 1
        en, de = m.group(1), m.group(2)
        line = src.count("\n", 0, m.start()) + 1
        if not en.strip() or not de.strip():
            problems.append(f"{rel}:{line}: an empty text in L(…)")
        elif values(en) != values(de):
            problems.append(f"{rel}:{line}: English and German interpolate different values: {values(en)} vs {values(de)}")
        elif en == de and len(en.split()) > 3:
            problems.append(f"{rel}:{line}: the German text is the English one: {en[:60]}")
    return count


def check_intents(problems):
    """Every title of a Shortcuts action (app/AppIntents.swift, app/MacIntents.swift, app/FocusFilter.swift) has a German line in the app's
    Localizable.strings."""
    paths = [os.path.join(ROOT, "app", f) for f in ("AppIntents.swift", "MacIntents.swift", "FocusFilter.swift", "LogIntent.swift")]
    table = os.path.join(ROOT, "app", "Localizable", "de.lproj", "Localizable.strings")
    src = "".join(open(p, encoding="utf-8").read() for p in paths if os.path.exists(p))
    if not src:
        return
    keys = set(re.findall(r'^"((?:[^"\\]|\\.)*)"\s*=\s*"(?:[^"\\]|\\.)+"\s*;', open(table, encoding="utf-8").read(), re.M)) if os.path.exists(table) else set()
    wanted = re.findall(r'(?:LocalizedStringResource = |IntentDescription\(|@Parameter\(title: |shortTitle: |TypeDisplayRepresentation = )"([^"\\]+)"', src)
    wanted += [re.sub(r'\\\(\\\.\$(\w+)\)', r'${\1}', m) for m in re.findall(r'Summary\("((?:[^"\\]|\\.)*)"\)', src)]
    # The cases of an AppEnum: .name: "Title" inside caseDisplayRepresentations.
    for block in re.findall(r'caseDisplayRepresentations[^=]*= \[(.*?)\]', src, re.S):
        wanted += re.findall(r'\.\w+: "([^"\\]+)"', block)
    for w in dict.fromkeys(wanted):
        if w not in keys:
            problems.append(f"app/Localizable/de.lproj/Localizable.strings: no German line for the Shortcuts text \"{w}\"")


def check_short_docs(problems):
    """A German page much shorter than its English one says so: it links the English page near the top."""
    for path in sorted(glob.glob(os.path.join(ROOT, "docs", "*.de.md"))):
        english = path[:-len(".de.md")] + ".md"
        if not os.path.exists(english) or os.path.getsize(path) * 2 >= os.path.getsize(english):
            continue
        with open(path, encoding="utf-8") as f:
            head = "".join(f.readlines()[:10])
        name = os.path.basename(english)
        if f"]({name})" not in head and f"](./{name})" not in head:
            problems.append(f"{os.path.relpath(path, ROOT)}: under half the size of {name}: link {name} in the first 10 lines")


files = sys.argv[1:] or sorted(sum((glob.glob(os.path.join(ROOT, d, "*.swift")) for d in ("app", "shared", "widgets", "ios/App")), []))
problems = []
pairs = sum(check(f, problems) for f in files)
if not sys.argv[1:]:
    check_intents(problems)
    check_short_docs(problems)
for p in problems:
    print(p)
print(f"{pairs} L(en, de) pairs in {len(files)} files, {len(problems)} problems")
sys.exit(1 if problems else 0)
