#!/usr/bin/env python3
"""The weekly report of the iPhone app has the sections of `deploys report`, in the same order (IDEEN-74 N 1017, 1018).

The CLI's sections are the "  <Label>:" lines of report_print in lib/x-report.sh; the app's are WeeklyReport.sections in
ios/App/WeeklyReport.swift, whose first entries must be the CLI's in its order (the app may add more after them).

  python3 -I scripts/check-report-sections.py      exit 1 when they differ
"""
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent


def cli_sections(text):
    body = text.split("report_print() {", 1)[1].split("\n}\n", 1)[0]
    seen = []
    for m in re.finditer(r'"  ([A-Z][a-z]+(?: [a-z]+)?)(?::| by )', body):
        if m.group(1) not in seen:
            seen.append(m.group(1))
    return seen


def app_sections(text):
    m = re.search(r"static let sections = \[(.*?)\]", text, flags=re.S)
    return re.findall(r'"([^"]+)"', m.group(1)) if m else []


def main():
    cli = cli_sections((ROOT / "lib" / "x-report.sh").read_text(encoding="utf-8"))
    app = app_sections((ROOT / "ios" / "App" / "WeeklyReport.swift").read_text(encoding="utf-8"))
    if not cli or not app:
        print("check-report-sections: could not read the sections (CLI %d, app %d)" % (len(cli), len(app)))
        return 1
    if app[:len(cli)] != cli:
        print("check-report-sections: the app's first sections %s differ from deploys report %s" % (app[:len(cli)], cli))
        return 1
    print("check-report-sections: %d sections of deploys report, in the same order in the app (%d in all)" % (len(cli), len(app)))
    return 0


if __name__ == "__main__":
    sys.exit(main())
