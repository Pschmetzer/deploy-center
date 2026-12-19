#!/usr/bin/env python3
"""The table "iPhone defaults" in docs/SECURITY-MODEL.md (and its German twin) against the app's code (IDEEN-74 1497).

Each row names an @AppStorage key and on/off; the code must declare that key with the same default everywhere, or
(for keys read with UserDefaults.bool) not declare it at all, which is off. Exit 1 on a mismatch.
"""
import pathlib, re, sys

root = pathlib.Path(__file__).resolve().parent.parent
code = "\n".join(p.read_text(encoding="utf-8") for p in sorted((root / "ios" / "App").glob("*.swift")))
bad = []
for doc, on, off in (("docs/SECURITY-MODEL.md", "on", "off"), ("docs/SECURITY-MODEL.de.md", "an", "aus")):
    text = (root / doc).read_text(encoding="utf-8")
    rows = re.findall(r"^\| [^|]+ \| `([A-Za-z]+)` \| (\w+) \|$", text, re.M)
    if not rows:
        bad.append(f"{doc}: no defaults table")
    for key, word in rows:
        if word not in (on, off):
            bad.append(f"{doc}: {key}: '{word}' is neither {on} nor {off}")
            continue
        want = "true" if word == on else "false"
        found = set(re.findall(r'@AppStorage\("' + key + r'"\)[^=\n]*=\s*(true|false)', code))
        if not found and want == "true":
            bad.append(f"{doc}: {key} is said to be {word}, but the app declares no default (that is off)")
        elif found and found != {want}:
            bad.append(f"{doc}: {key} is said to be {word}, the app has {', '.join(sorted(found))}")
for b in bad:
    print("FAIL", b)
print("ok   iPhone defaults match the docs" if not bad else f"{len(bad)} mismatch(es)")
sys.exit(1 if bad else 0)
