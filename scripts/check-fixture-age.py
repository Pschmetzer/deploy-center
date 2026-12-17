#!/usr/bin/env python3
"""Names the recorded host answers (tests/fixtures/<provider>/) that are older than six months.

    python3 -I scripts/check-fixture-age.py [--days 183] [--strict] [--dir tests/fixtures]

Platform APIs change quietly, and a fixture that is a year old tests the API of a year ago. The date is the line in
<provider>/RECORDED (scripts/record-fixture.py writes it); without it the date of the last commit that touched the folder
is used. Only folders with a HOST file (a recording) count. Says what it finds and exits 0; --strict exits 1 when any is old.
Only the standard library.
"""
import argparse
import datetime
import os
import subprocess
import sys


def recorded(folder):
    f = os.path.join(folder, "RECORDED")
    if os.path.isfile(f):
        try:
            return datetime.date.fromisoformat(open(f, encoding="utf-8").read().strip()), "RECORDED"
        except ValueError:
            return None, "RECORDED is not a date (YYYY-MM-DD)"
    try:
        out = subprocess.run(["git", "log", "-1", "--format=%cs", "--", folder], capture_output=True, text=True, timeout=30).stdout.strip()
        if out:
            return datetime.date.fromisoformat(out), "last commit"
    except (OSError, ValueError, subprocess.SubprocessError):
        pass
    return None, "no date"


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--days", type=int, default=183)
    ap.add_argument("--dir", default="tests/fixtures")
    ap.add_argument("--strict", action="store_true")
    ap.add_argument("--today", help="YYYY-MM-DD, for tests")
    a = ap.parse_args(argv)
    today = datetime.date.fromisoformat(a.today) if a.today else datetime.date.today()
    if not os.path.isdir(a.dir):
        sys.exit(f"check-fixture-age: no folder {a.dir}")
    old = []
    n = 0
    for name in sorted(os.listdir(a.dir)):
        folder = os.path.join(a.dir, name)
        if not os.path.isfile(os.path.join(folder, "HOST")):
            continue
        n += 1
        day, how = recorded(folder)
        if day is None:
            old.append(f"  {name}: {how}")
        elif (today - day).days > a.days:
            old.append(f"  {name}: {day} ({(today - day).days} days, from {how})")
    if old:
        print(f"check-fixture-age: {len(old)} of {n} recorded fixtures are older than {a.days} days (record them again: scripts/record-fixture.py):")
        print("\n".join(old))
        return 1 if a.strict else 0
    print(f"check-fixture-age: all {n} recorded fixtures are younger than {a.days} days")
    return 0


if __name__ == "__main__":
    sys.exit(main())
