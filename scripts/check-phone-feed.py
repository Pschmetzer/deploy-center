#!/usr/bin/env python3
"""The phone feed's Swift model (shared/PhoneFeed.swift) reads only fields `deploys phone-feed --json` sends.

Compared with the golden file ios/Tests/fixtures/phonefeed-v1.json (written by tests/x/phone-feed.sh). No swiftc needed: the
model is read as text.

A field of the model the feed never sends is a problem (a typo, or a renamed field: it would always decode as nil, silently).
A field the feed sends that the model does not read yet is only listed: the model may lag behind the CLI (every field is
optional), and docs/IDEEN-72-ios.md "Offen für Mac (Brücke)" names what the iPhone still has to read.

  python3 -I scripts/check-phone-feed.py            problems; exit 1 if any
  python3 -I scripts/check-phone-feed.py --unread   also list the feed's fields the model does not read
  python3 -I scripts/check-phone-feed.py --model <file.swift>   another model (tests)
"""
import json
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
MODEL = ROOT / "shared" / "PhoneFeed.swift"
GOLDEN = ROOT / "ios" / "Tests" / "fixtures" / "phonefeed-v1.json"

STRUCT = re.compile(r"^\s*struct\s+(\w+)\s*:[^{]*\{(.*)\}\s*$")
VAR = re.compile(r"\bvar\s+(\w+)\s*:\s*([^;=]+?)\s*(?:;|=|$)")
STATIC = re.compile(r"^\s*(?:@\w+\s+)*(?:static|private|fileprivate|func|init|//|///)")


def parse(text):
    """{struct name: {field: type}} for the one-line nested structs, and the top-level stored properties as "PhoneFeed"."""
    structs, top, depth = {}, {}, 0
    for line in text.splitlines():
        m = STRUCT.match(line)
        if m and depth == 1:
            structs[m.group(1)] = {v: t.strip() for v, t in VAR.findall(m.group(2))}
        elif depth == 1 and not STATIC.match(line):
            for v, t in VAR.findall(line):
                if "{" not in line:          # a computed property ("var x: T { ... }") is not decoded
                    top[v] = t.strip()
        depth += line.count("{") - line.count("}")
    structs["PhoneFeed"] = top
    return structs


def inner(t):
    """The element type: "[Domain]?" -> "Domain", "Int?" -> "Int"."""
    return t.rstrip("?").strip("[]").rstrip("?")


def walk(structs, name, value, path, missing, unread):
    fields = structs.get(name)
    if fields is None or not isinstance(value, dict):
        return
    for f, t in sorted(fields.items()):
        if f not in value:
            missing.append(".".join(path + [f]))
            continue
        v = value[f]
        sub = inner(t)
        if isinstance(v, list):
            for item in v:
                walk(structs, sub, item, path + [f + "[]"], missing, unread)
        else:
            walk(structs, sub, v, path + [f], missing, unread)
    for f in sorted(set(value) - set(fields)):
        unread.append(".".join(path + [f]))


def main():
    global MODEL
    args = sys.argv[1:]
    show_unread = "--unread" in args
    if "--model" in args:
        i = args.index("--model")
        if i + 1 >= len(args):
            print("usage: check-phone-feed.py [--unread] [--model <file.swift>]")
            return 2
        MODEL = pathlib.Path(args[i + 1]).resolve()
    problems = []
    if not MODEL.is_file() or not GOLDEN.is_file():
        print("check-phone-feed: %s or %s is missing" % (MODEL, GOLDEN.relative_to(ROOT)))
        return 1
    structs = parse(MODEL.read_text(encoding="utf-8"))
    golden = json.loads(GOLDEN.read_text(encoding="utf-8"))
    if not structs["PhoneFeed"]:
        problems.append("no stored property of PhoneFeed found in %s (the model's layout changed?)" % MODEL.name)
    if golden.get("format") != "deploy-center-phone-feed":
        problems.append("the golden file's format is not deploy-center-phone-feed")
    m = re.search(r'static let format = "([^"]+)"', MODEL.read_text(encoding="utf-8"))
    if not m or m.group(1) != golden.get("format"):
        problems.append("PhoneFeed.format does not match the golden file's format")
    missing, unread = [], []
    walk(structs, "PhoneFeed", golden, [], missing, unread)
    for f in missing:
        problems.append("the model reads %s, which the feed never sends (always nil)" % f)
    for p in problems:
        print("check-phone-feed: " + p)
    if show_unread:
        for f in unread:
            print("unread: " + f)
    print("check-phone-feed: %d problems, %d fields of the feed the model does not read yet" % (len(problems), len(unread)))
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
