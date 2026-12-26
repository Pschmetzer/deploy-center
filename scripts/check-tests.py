#!/usr/bin/env python3
"""The tests of the enterprise logic stay honest:

- every fixture in tests/fixtures/shared/, tests/fixtures/team/ and ios/Tests/fixtures/ is used by a test: its path, its
  file name or its folder is named in tests/, ios/Tests/ or scripts/ (a test that reads a whole folder names the folder)
- the Swift tests never reach the network: a file in ios/Tests/ that makes a URLSession also sets protocolClasses (the
  stub that answers instead of a host), and URLSession.shared is not used at all
- every suite in tests/suites.txt has a floor in tests/ok-baseline.txt, or tests/all.sh would accept a single `ok` line
  from it (not asked of `nook` suites, and of `mac` suites, which only a Mac can measure)
- every tests/*-tests.sh is in tests/suites.txt and every suite there has a row in tests/suites-map.txt
- --coverage: a rough share of the functions in the pure files of ios/Tests/team-rules.sh that a test calls by name, and
  with --list the ones no test names. An estimate (a name used twice counts for both), good for finding gaps.

    python3 -I scripts/check-tests.py [--coverage [--list] [--min PERCENT]]
Exits 1 and lists each problem. Standard library only.
"""
import os
import re
import sys

ROOT = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
FIXTURES = ["tests/fixtures/shared", "tests/fixtures/team", "ios/Tests/fixtures"]
SOURCES = ["tests", "ios/Tests", "scripts"]


def read(path):
    with open(path, encoding="utf-8", errors="replace") as f:
        return f.read()


def test_text():
    """The text of every test and script, fixtures left out (a fixture naming itself does not count)."""
    parts = []
    for top in SOURCES:
        for d, dirs, files in os.walk(os.path.join(ROOT, top)):
            dirs[:] = [x for x in dirs if x != "fixtures"]
            for f in files:
                if f.endswith((".sh", ".py", ".swift", ".mjs", ".js")) or "." not in f:
                    parts.append(read(os.path.join(d, f)))
    return "\n".join(parts)


def unused_fixtures(text):
    problems = []
    for top in FIXTURES:
        base = os.path.join(ROOT, top)
        for d, _, files in os.walk(base):
            for f in sorted(files):
                rel = os.path.relpath(os.path.join(d, f), ROOT)
                inner = os.path.relpath(os.path.join(d, f), base)
                names = {rel, inner, f, os.path.splitext(f)[0]}
                # a folder a test reads as a whole (fixtures/audit, "team/files" …), up to the fixture root
                sub = os.path.relpath(d, base)
                while sub not in (".", ""):
                    names.add(sub + "/")
                    names.add('"' + sub + '"')
                    names.add(sub.split(os.sep)[-1] + "/")
                    sub = os.path.dirname(sub)
                if not any(n in text for n in names):
                    problems.append(f"{rel}: no test names it (remove it, or use it in a test)")
    return problems


def network_in_tests():
    problems = []
    for f in sorted(os.listdir(os.path.join(ROOT, "ios/Tests"))):
        if not f.endswith(".swift"):
            continue
        t = read(os.path.join(ROOT, "ios/Tests", f))
        for i, line in enumerate(t.splitlines(), 1):
            if "URLSession.shared" in line:
                problems.append(f"ios/Tests/{f}:{i}: URLSession.shared reaches the network; use the stub session")
        if re.search(r"URLSession\(", t) and "protocolClasses" not in t:
            problems.append(f"ios/Tests/{f}: makes a URLSession without protocolClasses (a stub), so it could reach a host")
    return problems


def suites_without_floor(root=ROOT):
    def rows(name):
        return [l.split() for l in read(os.path.join(root, name)).splitlines() if l.strip() and not l.startswith("#")]
    have = {r[0] for r in rows("tests/ok-baseline.txt") if len(r) > 1 and r[1].isdigit()}
    return [f"{r[0]}: no line in tests/ok-baseline.txt (add \"{r[0]} N\", N = 80 % of the `ok` lines of a good run)"
            for r in rows("tests/suites.txt") if r[0] not in have and not {"nook", "mac"} & set(r[1:])]


def unlisted_suites(root=ROOT):
    def first(name):
        return {l.split()[0] for l in read(os.path.join(root, name)).splitlines() if l.strip() and not l.startswith("#")}
    listed, mapped = first("tests/suites.txt"), first("tests/suites-map.txt")
    problems = []
    for f in sorted(os.listdir(os.path.join(root, "tests"))):
        rel = "tests/" + f
        # cli-tests.sh runs inside script-tests.sh
        if f.endswith("-tests.sh") and f != "cli-tests.sh" and rel not in listed:
            problems.append(f"{rel}: not in tests/suites.txt, so tests/all.sh never runs it")
    problems += [f"{s}: no row in tests/suites-map.txt (all.sh --changed)" for s in sorted(listed - mapped)]
    return problems


def coverage(show, floor):
    rules = read(os.path.join(ROOT, "ios/Tests/team-rules.sh"))
    m = re.search(r'^swiftc -swift-version 5 -o "\$out/team-tests" (.*) \\$', rules, re.M)
    files = [f for f in (m.group(1).split() if m else []) if f.startswith(("ios/App/", "shared/"))]
    tests = "\n".join(read(os.path.join(ROOT, "ios/Tests", f)) for f in os.listdir(os.path.join(ROOT, "ios/Tests")) if f.endswith(".swift"))
    total, hit, missing = 0, 0, []
    for f in files:
        for name in sorted(set(re.findall(r"^\s*(?:@\w+\s+)*(?:static |public |mutating |private\(set\) )*func (\w+)", read(os.path.join(ROOT, f)), re.M))):
            if name.startswith("_"):
                continue
            total += 1
            if re.search(r"\b" + re.escape(name) + r"\s*[(<{]", tests) or re.search(r"\." + re.escape(name) + r"\b", tests):
                hit += 1
            else:
                missing.append(f"{f}: {name}")
    share = 100.0 * hit / total if total else 100.0
    print(f"check-tests: {hit} of {total} functions in {len(files)} pure files are called by a test ({share:.0f} %)")
    if show:
        for x in missing:
            print("  no test: " + x)
    return [] if floor is None or share >= floor else [f"coverage {share:.0f} % is under {floor:g} %"]


def main():
    args = sys.argv[1:]
    problems = unused_fixtures(test_text()) + network_in_tests() + suites_without_floor() + unlisted_suites()
    if "--coverage" in args:
        floor = float(args[args.index("--min") + 1]) if "--min" in args else None
        problems += coverage("--list" in args, floor)
    for p in problems:
        print(p)
    print(f"check-tests: {len(problems)} problems")
    sys.exit(1 if problems else 0)


if __name__ == "__main__":
    main()
