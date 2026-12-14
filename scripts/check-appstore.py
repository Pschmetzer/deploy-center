#!/usr/bin/env python3
"""The App Store texts of the iPhone app (ios/AppStore/en.md and de.md) fit Apple's limits: every section headed
"## <field> (<limit>)" holds at most that many characters (name 30, subtitle 30, promotional text 170, keywords 100,
description 4000). Both languages have the same limited fields, the name, subtitle and keywords leave out third-party
names (see "Note on names" in en.md), and ios/AppStore/whatsnew.<lang>.md is written for the MARKETING_VERSION of
ios/DeployCenter.xcodeproj and fits the 4000 characters of "What's New". Run before pasting the texts into App Store
Connect; scripts/precheck.sh runs it too.
  python3 -I scripts/check-appstore.py"""
import re, sys
from pathlib import Path

root = Path(__file__).resolve().parent.parent
store = root / "ios/AppStore"
problems = []
THIRD_PARTY = re.compile(r"\b(vercel|render|github|netlify|anthropic|claude)\b", re.I)
# The fields that must stay free of other companies' names, by their English and German headings.
NO_NAMES = {"name", "subtitle", "untertitel", "keywords", "schlüsselwörter"}


def sections(path):
    """{heading: (limit or None, text)} of one store page."""
    out, head, limit, lines = {}, None, None, []
    for line in path.read_text(encoding="utf-8").splitlines() + ["## end"]:
        m = re.match(r"^## (.+?)(?: \((\d+)\))?\s*$", line)
        if m:
            if head is not None:
                out[head] = (limit, "\n".join(lines).strip())
            head, limit, lines = m.group(1), int(m.group(2)) if m.group(2) else None, []
        elif head is not None:
            lines.append(line)
    return out


limits = {}
for lang in ("en", "de"):
    page = store / f"{lang}.md"
    if not page.exists():
        problems.append(f"{page.relative_to(root)} is missing")
        continue
    found = sections(page)
    limits[lang] = sorted(v[0] for v in found.values() if v[0])
    for head, (limit, text) in found.items():
        if not limit:
            continue
        # The name has a note in brackets after it on the English page; only the first paragraph is the field.
        field = text.split("\n\n")[0] if head.lower() == "name" else text
        if not field:
            problems.append(f"{lang}.md: {head} is empty")
        if len(field) > limit:
            problems.append(f"{lang}.md: {head} has {len(field)} characters, at most {limit}")
        if head.lower() in NO_NAMES and THIRD_PARTY.search(field):
            problems.append(f"{lang}.md: {head} names {THIRD_PARTY.search(field).group(0)} (Guideline 2.3.7, see the note on names)")
        if head.lower() in ("keywords", "schlüsselwörter"):
            words = [w.strip() for w in field.split(",")]
            if any(not w for w in words):
                problems.append(f"{lang}.md: {head} has an empty keyword")
            if len({w.lower() for w in words}) != len(words):
                problems.append(f"{lang}.md: {head} repeats a keyword")
if len(limits) == 2 and limits["en"] != limits["de"]:
    problems.append(f"en.md and de.md limit different fields: {limits['en']} and {limits['de']}")

pbx = (root / "ios/DeployCenter.xcodeproj/project.pbxproj").read_text(encoding="utf-8")
versions = set(re.findall(r"MARKETING_VERSION = ([0-9.]+);", pbx))
if len(versions) != 1:
    problems.append(f"project.pbxproj: MARKETING_VERSION differs between configurations: {sorted(versions)}")
version = sorted(versions)[0] if versions else "?"
for lang in ("en", "de"):
    note = store / f"whatsnew.{lang}.md"
    if not note.exists():
        problems.append(f"{note.relative_to(root)} is missing")
        continue
    lines = note.read_text(encoding="utf-8").splitlines()
    m = re.match(r"^# ([0-9.]+)\s*$", lines[0]) if lines else None
    if not m:
        problems.append(f"whatsnew.{lang}.md: the first line must be '# <version>'")
    elif m.group(1) != version:
        problems.append(f"whatsnew.{lang}.md is for {m.group(1)}, the project is at {version}: write the notes of this version")
    body = "\n".join(lines[1:]).strip()
    if not body:
        problems.append(f"whatsnew.{lang}.md is empty")
    if len(body) > 4000:
        problems.append(f"whatsnew.{lang}.md has {len(body)} characters, at most 4000")

for p in problems:
    print(f"FAIL {p}")
if problems:
    sys.exit(1)
print(f"ok   App Store texts fit their limits, What's New is for {version}")
