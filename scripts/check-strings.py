#!/usr/bin/env python3
"""Checks every L("English", "Deutsch") pair in the Swift sources:
- neither text is empty
- both interpolate the same values: \\(n) in one needs \\(n) in the other (string literals inside
  an interpolation, such as n == 1 ? "commit" : "commits", may differ: they are translated too)
- a text of more than three words is not the same in both languages (a German text left out)

    python3 -I scripts/check-strings.py [--unparsed] [file.swift …]    default: app/ shared/ widgets/ ios/App/
A call whose arguments are not two one-line literals (plural(…), a variable) is counted and not checked; --unparsed
lists those calls.
Without file arguments it also checks the German docs pages: a docs/X.de.md under half the size of docs/X.md is a
short version and has to link X.md in its first ten lines, so a reader knows there is more.
Exits 1 and lists each problem. Standard library only.
"""
import glob
import json
import os
import re
import sys

ROOT = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))  # -I leaves the script folder out
from swiftstrings import pairs, skip_expr  # noqa: E402
def interpolations(text):
    """The expressions of every \\( … ) in a literal's text."""
    out, i = [], 0
    while True:
        i = text.find("\\(", i)
        if i < 0:
            return out
        if (i - len(text[:i].rstrip("\\"))) % 2:  # an escaped backslash before it: not an interpolation
            i += 1
            continue
        e = skip_expr(text, i + 2)
        if e is None:
            return out
        out.append(text[i + 2:e - 1])
        i = e


def values(text):
    """The interpolated expressions, with the string literals inside them blanked out. One that only picks between
    two literals (n == 1 ? "wartet" : "warten", a German verb form) is a choice of words, not a value."""
    blanked = (re.sub(r'"(?:[^"\\]|\\.)*"', '""', e).replace(" ", "") for e in interpolations(text))
    return sorted(e for e in blanked if not re.fullmatch(r'[^?"]*\?"":""', e))


def check(path, problems, unparsed):
    src = open(path, encoding="utf-8").read()
    rel = os.path.relpath(path, ROOT)
    count = 0
    for pos, _end, pair in pairs(src):
        line = src.count("\n", 0, pos) + 1
        if pair is None:
            # An expression, not two literals (L(en, de) passed on, plural(…)): there is nothing to compare.
            unparsed.append(f"{rel}:{line}: {src[pos:pos + 80].splitlines()[0]}")
            continue
        count += 1
        en, de = pair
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


args = sys.argv[1:]
show_unparsed = "--unparsed" in args
def check_phone_intents(problems):
    """Every title and description of an iPhone action or widget setting has a German entry in the catalog of each
    target that compiles it (ios/Common is compiled into both; widgets do not see the app's catalog)."""
    for catalog, dirs in (("ios/App/Localizable.xcstrings", ("ios/App", "ios/Common")),
                          ("widgets/Localizable.xcstrings", ("widgets", "ios/Common"))):
        path = os.path.join(ROOT, catalog)
        if not os.path.exists(path):
            continue
        with open(path, encoding="utf-8") as f:
            known = json.load(f)["strings"]
        src = "".join(open(p, encoding="utf-8").read() for d in dirs for p in sorted(glob.glob(os.path.join(ROOT, d, "*.swift"))))
        wanted = re.findall(r'(?:static (?:let|var) title: LocalizedStringResource = |IntentDescription\(|@Parameter\(title: )"([^"\\]+)"', src)
        for w in dict.fromkeys(wanted):
            if w not in ("Mac", "Deploy Center") and w not in known:
                problems.append(f"{catalog}: no German entry for \"{w}\"")


def check_siri_words(problems):
    """App Store Connect refuses a build whose Siri phrases or action descriptions name an Apple product (90626)."""
    def bad(where, text):
        if re.search(r"\b(mac|macs|iphone|ipad|apple|siri)\b", text, re.I):
            problems.append(f"{where}: Apple refuses this Siri text, say \"computer\" or \"device\": \"{text}\"")
    src = "".join(open(p, encoding="utf-8").read() for d in ("ios/App", "ios/Common", "widgets") for p in sorted(glob.glob(os.path.join(ROOT, d, "*.swift"))))
    descriptions = set(re.findall(r'IntentDescription\(\s*"([^"\\]+)"', src))
    for text in sorted(descriptions):
        bad("IntentDescription", text)
    for phrases in re.findall(r"phrases: \[(.*?)\]", src, re.S):
        for text in re.findall(r'"((?:[^"\\]|\\.)+)"', phrases):
            bad("AppShortcut", text)
    for catalog in ("ios/App/AppShortcuts.xcstrings", "ios/App/Localizable.xcstrings", "widgets/Localizable.xcstrings"):
        path = os.path.join(ROOT, catalog)
        if not os.path.exists(path):
            continue
        with open(path, encoding="utf-8") as f:
            strings = json.load(f)["strings"]
        for key, entry in strings.items():
            if catalog.endswith("AppShortcuts.xcstrings") or key in descriptions:
                for loc in entry.get("localizations", {}).values():
                    bad(catalog, loc.get("stringUnit", {}).get("value", ""))


args = [a for a in args if a != "--unparsed"]
files = args or sorted(sum((glob.glob(os.path.join(ROOT, d, "*.swift")) for d in ("app", "shared", "widgets", "ios/App")), []))
problems, unparsed = [], []
pairs_n = sum(check(f, problems, unparsed) for f in files)
if not args:
    check_intents(problems)
    check_phone_intents(problems)
    check_siri_words(problems)
    check_short_docs(problems)
for p in problems:
    print(p)
if show_unparsed:
    for u in unparsed:
        print("not checked: " + u)
print(f"{pairs_n} L(en, de) pairs in {len(files)} files, {len(problems)} problems; "
      f"{len(unparsed)} L(…) calls take expressions, not two literals, and are not checked"
      + ("" if show_unparsed else " (--unparsed lists them)"))
sys.exit(1 if problems else 0)
