#!/usr/bin/env python3
"""The CLI and the iPhone app say the same things about approvals (IDEEN-74 item 214).

`deploys deploy` refuses with texts from lib/team.sh (team_gate, team_ask_text); the app locks the Deploy button with
texts from ios/App/ApprovalLock.swift and asks with texts from ios/App/Approvals.swift. Someone who reads both should
recognise the same words, so each key phrase below must appear on both sides (case ignored):

- "changes requested by" names who blocks it,
- "<have> of <need>" is how the count is written (never "1/2" or "1 out of 2"),
- "your own ... do not count" says that the deployer's own reviews do not count.

The German texts of the app say "von" for the count and "verlangt von" for the change request.

    python3 -I scripts/check-approval-texts.py
"""
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
CLI = ["lib/team.sh"]
APP = ["ios/App/ApprovalLock.swift", "ios/App/Approvals.swift"]

# (what, CLI pattern, app pattern)
RULES = [
    ("names who requested changes", r"changes requested by", r"changes requested by"),
    ("writes the count as '<have> of <need>'", r"\$\{?n\}? of \$\{?need\}?", r"\\\(\w+\) of \\\(\w+\) approvals"),
    ("says the deployer's own reviews do not count", r"your own reviews[^\"\n]*do not count",
     r"your own reviews[^\"\n]*do not count"),
]
GERMAN = [
    ("counts with 'von' in German", r"\\\(\w+\) von \\\(\w+\) Freigaben"),
    ("says 'verlangt von' in German", r"verlangt von"),
]
# Ways of writing the count that the rule above rules out.
OTHER_COUNTS = [r"\\\(\w+\)/\\\(\w+\) approv", r"\$\{?n\}?/\$\{?need\}? approv", r"out of \$\{?need", r"out of \\\(need"]


def read(paths):
    return "\n".join((ROOT / p).read_text(encoding="utf-8") for p in paths)


def main():
    cli, app = read(CLI), read(APP)
    problems = []
    for what, cli_re, app_re in RULES:
        if not re.search(cli_re, cli, re.I):
            problems.append(f"the CLI ({', '.join(CLI)}) no longer {what}")
        if not re.search(app_re, app, re.I):
            problems.append(f"the app ({', '.join(APP)}) no longer {what}")
    for what, app_re in GERMAN:
        if not re.search(app_re, app):
            problems.append(f"the app no longer {what}")
    for pattern in OTHER_COUNTS:
        for name, text in (("CLI", cli), ("app", app)):
            m = re.search(pattern, text, re.I)
            if m:
                problems.append(f"the {name} writes an approval count as '{m.group(0)}': write '<have> of <need>'")
    for p in problems:
        print(f"check-approval-texts: {p}")
    print(f"check-approval-texts: {len(RULES)} phrases, {len(problems)} problem(s)")
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
