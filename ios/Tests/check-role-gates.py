#!/usr/bin/env python3
"""Every way the iPhone app writes to a host asks the role first (ideas 74 B102, B142).

A write is a call of a client's deploy, rollback, cancel, service, setAutoDeploy or promote (`.deploy(`, `.cancel(`, …
on a Vercel or Render client). The Swift function that makes it must call `refusedByRole(` before it, so the role of
the phone and the MDM (ios/App/Roles.swift) are asked on every path. The clients themselves (Client*.swift) only
send. A write outside PhoneStore*.swift fails here: new paths go through the store. Each action that refusedByRole
names must have a check in ios/Tests (a Roles.may or refusal test for it), so a new path comes with a test.
"""
import os
import re
import sys

root = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..")
WRITE = re.compile(r"try await (?:[\w.]*\b(?:vercel\(\)|client|v|r)|(?:Render|Vercel)\(.*\))\.(deploy|rollback|rollBack|cancel|service|setAutoDeploy|promote|advanceRolling)\(")
FUNC = re.compile(r"^\s*(?:@\w+\s+)*(?:private |fileprivate |public |internal )?(?:static )?func (\w+)")
bad = []
writes = 0
for folder in ("ios/App", "widgets", "shared"):
    for name in sorted(os.listdir(os.path.join(root, folder))):
        if not name.endswith(".swift") or name.startswith("Client"):
            continue
        path = os.path.join(root, folder, name)
        func, gated = None, False
        for n, line in enumerate(open(path, encoding="utf-8"), 1):
            if line.lstrip().startswith("//"):
                continue
            m = FUNC.match(line)
            if m:
                func, gated = m.group(1), False
            if "refusedByRole(" in line and func and func != "refusedByRole":
                gated = True
            for w in WRITE.finditer(line):
                writes += 1
                where = "%s/%s:%d" % (folder, name, n)
                if not name.startswith("PhoneStore"):
                    bad.append("%s: %s outside PhoneStore: a write goes through the store and its role check" % (where, w.group(1)))
                elif not gated:
                    bad.append("%s: %s in %s() without refusedByRole( before it" % (where, w.group(1), func))
tests = "".join(open(os.path.join(root, "ios/Tests", f), encoding="utf-8").read() for f in os.listdir(os.path.join(root, "ios/Tests")) if f.endswith(".swift"))
store = "".join(open(os.path.join(root, "ios/App", f), encoding="utf-8").read() for f in os.listdir(os.path.join(root, "ios/App")) if f.startswith("PhoneStore"))
for action in sorted(set(re.findall(r"refusedByRole\(\.(\w+)", store))):
    if not re.search(r"\.%s\b" % action, tests) or "Roles." not in tests:
        bad.append("refusedByRole(.%s) has no check in ios/Tests" % action)
# The other way to a host: a command for the Mac. The function that writes it asks the role and the MDM first.
outbox = open(os.path.join(root, "ios/App/RemoteOutbox.swift"), encoding="utf-8").read()
send = outbox[outbox.find("func send("):]
ask, write = send.find("await remoteRefusal("), send.find("PhoneLink.writeItem(")
if ask < 0 or write < 0 or ask > write or "Roles.remoteRefusal(" not in outbox:
    bad.append("ios/App/RemoteOutbox.swift: send() must ask remoteRefusal (Roles.remoteRefusal) before it writes the command")
if writes == 0:
    bad.append("no write found: the pattern no longer matches the store")
for b in bad:
    print("FAIL check-role-gates:", b)
if bad:
    sys.exit(1)
print("ok   check-role-gates: %d writes, each after refusedByRole" % writes)
