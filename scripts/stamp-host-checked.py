#!/usr/bin/env python3
"""Adds "Checked against <host> docs on <date>" under the "Last updated" line of the English host guides.

The date comes only from docs/host-docs-checklist.json (a person sets it after reading the host's docs);
a host with "checked": null is left alone. Idempotent: an existing line is replaced. Run with -I.
  python3 -I scripts/stamp-host-checked.py [--root DIR]"""
import datetime, html, json, os, re, sys

root = sys.argv[sys.argv.index("--root") + 1] if "--root" in sys.argv else os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
data = json.load(open(os.path.join(root, "docs", "host-docs-checklist.json"), encoding="utf-8"))
META = re.compile(r'(<p class="meta">Last updated .*?</p>)(\n<p class="meta checked">.*?</p>)?', re.S)
problems, changed = [], 0
for host, e in data["hosts"].items():
    if not e.get("checked"):
        continue
    try:
        day = datetime.date.fromisoformat(e["checked"])
    except ValueError:
        problems.append(f"{host}: bad date {e['checked']!r}"); continue
    if day > datetime.date.today():
        problems.append(f"{host}: date {day} is in the future"); continue
    line = (f'<p class="meta checked">Checked against <a href="{html.escape(e["docs"])}" rel="noopener">{html.escape(host)} docs</a> on '
            f'<time datetime="{day}">{day.day} {day:%B} {day.year}</time></p>')
    for slug in e["guides"]:
        page = os.path.join(root, "site", "guides", slug, "index.html")
        if not os.path.isfile(page):
            problems.append(f"{host}: no guide {slug}"); continue
        text = open(page, encoding="utf-8").read()
        new, n = META.subn(lambda m: m.group(1) + "\n" + line, text, count=1)
        if n == 0:
            problems.append(f"{slug}: no 'Last updated' line"); continue
        if new != text:
            open(page, "w", encoding="utf-8").write(new); changed += 1
for p in problems:
    print("stamp-host-checked:", p, file=sys.stderr)
print(f"stamp-host-checked: {changed} guides changed, {len(problems)} problems")
sys.exit(1 if problems else 0)
