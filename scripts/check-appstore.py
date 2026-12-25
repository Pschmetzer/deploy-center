#!/usr/bin/env python3
"""The App Store texts of the iPhone app (ios/AppStore/en.md and de.md) fit Apple's limits: every section headed
"## <field> (<limit>)" holds at most that many characters (name 30, subtitle 30, promotional text 170, keywords 100,
description 4000). Both languages have the same limited fields, the name, subtitle and keywords leave out third-party
names (see "Note on names" in en.md), and ios/AppStore/whatsnew.<lang>.md is written for the MARKETING_VERSION of
ios/DeployCenter.xcodeproj and fits the 4000 characters of "What's New", and a feature the texts name (a freeze, on call,
certificates, the budget) is one the iPhone app shows (BUILT below), and the "App Privacy" answer agrees with
ios/App/PrivacyInfo.xcprivacy. Run before pasting the texts into App Store
Connect; scripts/precheck.sh runs it too.
  python3 -I scripts/check-appstore.py"""
import plistlib, re, sys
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
    # IT teams search for this: the description says the app takes Managed App Configuration.
    desc = next((t for h, (lim, t) in found.items() if lim == 4000), "")
    if "Managed App Configuration" not in desc:
        problems.append(f"{lang}.md: the description does not say \"Managed App Configuration\"")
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

# Features the texts may name only once the iPhone app has them: (words in the texts, file, what it must hold).
# The phone feed's parts reach the screen through FeedWords.lines, which FeedViews.swift shows.
BUILT = [
    (r"\bfreeze\b|deploy-sperre|gesperrt", "ios/App/FeedWords.swift", "f.closed(at: now)"),
    (r"\bon call\b|bereitschaft", "ios/App/FeedWords.swift", "f.oncall?.name"),
    (r"\bcertificates?\b|zertifikat", "ios/App/FeedWords.swift", 'kind == "tls" ? L("Certificate", "Zertifikat")'),
    (r"\bbudget\b|monatsbudget", "ios/App/FeedWords.swift", "f.budget?"),
    (r"\bsecrets? in waiting\b|geheimnisse? in wartenden", "ios/App/FeedWords.swift", "f.secrets?.found"),
    (r"\binsights\b|rückblick", "ios/App/InsightsView.swift", "FeedWords.lines"),
    (r"\bfreeze\b|deploy-sperre|bereitschaft|\bon call\b|zertifikat|\bcertificates?\b", "ios/App/FeedViews.swift", "FeedWords.lines"),
]
texts = {p.name: p.read_text(encoding="utf-8") for p in sorted(store.glob("*.md"))}
for words, path, marker in BUILT:
    hit = next(((name, m.group(0)) for name, t in texts.items() for m in [re.search(words, t, re.I)] if m), None)
    if not hit:
        continue
    f = root / path
    if not f.exists() or marker not in f.read_text(encoding="utf-8"):
        problems.append(f"{hit[0]} names \"{hit[1]}\", but {path} does not hold {marker!r}: name it once it is built")

# The privacy answer on the store page agrees with the privacy manifest (K798): "Data Not Collected" needs a manifest
# without collected data types, without tracking and without tracking domains.
manifest = root / "ios/App/PrivacyInfo.xcprivacy"
label = sections(store / "en.md").get("App Privacy (nutrition label)", (None, ""))[1] if (store / "en.md").exists() else ""
if "Data Not Collected" in label:
    m = plistlib.loads(manifest.read_bytes()) if manifest.exists() else {}
    if not manifest.exists():
        problems.append("ios/App/PrivacyInfo.xcprivacy is missing")
    elif m.get("NSPrivacyTracking") is not False or m.get("NSPrivacyTrackingDomains") or m.get("NSPrivacyCollectedDataTypes"):
        problems.append("en.md answers \"Data Not Collected\", but PrivacyInfo.xcprivacy declares tracking or collected data")

for p in problems:
    print(f"FAIL {p}")
if problems:
    sys.exit(1)
print(f"ok   App Store texts fit their limits, What's New is for {version}")
