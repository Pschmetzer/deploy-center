#!/usr/bin/env python3
""""Hand the device back" (ios/App/Wipe.swift) deletes every setting of the iPhone app (ideas 74 A62).

The standard settings go as one domain, so a new key needs nothing here. A UserDefaults suite does not go with it: every
`UserDefaults(suiteName: "…")` in the app, its widgets and shared/ must be named in Wipe.suites, and a suite named by a
variable instead of a text fails too, so it cannot slip past. And "Remove all keys" must not delete Wipe.ownData."""
import glob
import os
import re
import sys

root = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..")
wipe = open(os.path.join(root, "ios/App/Wipe.swift"), encoding="utf-8").read()
m = re.search(r"static let suites: \[String\] = \[(.*?)\]", wipe, re.S)
if not m:
    print("FAIL check-wipe: Wipe.suites not found")
    sys.exit(1)
listed = set(re.findall(r'"([^"]+)"', m.group(1)))
bad, seen = [], 0
for f in sorted(glob.glob(os.path.join(root, "ios/App/*.swift")) + glob.glob(os.path.join(root, "widgets/*.swift"))
                + glob.glob(os.path.join(root, "shared/*.swift"))):
    for n, line in enumerate(open(f, encoding="utf-8"), 1):
        if line.lstrip().startswith("//"):
            continue
        for s in re.finditer(r'UserDefaults\(suiteName:\s*([^)]*)\)', line):
            seen += 1
            arg = s.group(1).strip()
            lit = re.fullmatch(r'"([^"]+)"', arg)
            if not lit:
                bad.append("%s:%d: a suite named by %s, not a text Wipe.suites can list" % (os.path.relpath(f, root), n, arg))
            elif lit.group(1) not in listed:
                bad.append("%s:%d: the suite %s is not in Wipe.suites" % (os.path.relpath(f, root), n, lit.group(1)))
# "Remove all keys" keeps what the person typed or chose (Wipe.ownData).
own = re.search(r"static let ownData = \[(.*?)\]", wipe, re.S)
store = open(os.path.join(root, "ios/App/PhoneStore.swift"), encoding="utf-8").read()
traces = re.search(r"func wipeTraces\(\) \{(.*?)\n    \}", store, re.S)
if not own or not traces:
    bad.append("Wipe.ownData or PhoneStore.wipeTraces not found")
else:
    for name in re.findall(r'"([^"]+)"', own.group(1)):
        if re.search(r"(?<![\w.])%s\b" % re.escape(name.removeprefix("Self.")), traces.group(1).replace("Self.", "")):
            bad.append("wipeTraces deletes %s: the person's own data stays on \"Remove all keys\"" % name)
for b in bad:
    print("FAIL check-wipe:", b)
if bad:
    sys.exit(1)
print("ok   check-wipe: the settings domain goes whole, %d suites in the app, all in Wipe.suites" % seen)
