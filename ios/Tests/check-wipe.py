#!/usr/bin/env python3
"""Every settings key the iPhone app, its widgets and shared/ use is named in ios/App/Wipe.swift (ideas 74 A62), so
"Hand the device back" deletes it. Reads the Swift sources: string literals given to @AppStorage, forKey: and to
constants whose name contains "key"."""
import glob, os, re, sys

root = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..")
wipe = open(os.path.join(root, "ios/App/Wipe.swift"), encoding="utf-8").read()
listed = set(re.findall(r'"([^"\\]+)"', wipe))
used = {}
for f in sorted(glob.glob(os.path.join(root, "ios/App/*.swift")) + glob.glob(os.path.join(root, "widgets/*.swift"))
                + glob.glob(os.path.join(root, "shared/*.swift"))):
    if f.endswith("Wipe.swift"):
        continue
    for n, line in enumerate(open(f, encoding="utf-8"), 1):
        for pat in (r'\b\w*[Kk]ey\w*\s*(?::\s*String\s*)?=\s*"([^"\\]+)"', r'@AppStorage\("([^"]+)"', r'forKey:\s*"([^"]+)"'):
            for m in re.finditer(pat, line):
                used.setdefault(m.group(1), "%s:%d" % (os.path.relpath(f, root), n))
missing = sorted(k for k in used if k not in listed)
for k in missing:
    print("FAIL check-wipe: %s (%s) is not in ios/App/Wipe.swift" % (k, used[k]))
if missing:
    sys.exit(1)
print("ok   check-wipe: all %d settings keys are in Wipe.swift" % len(used))
