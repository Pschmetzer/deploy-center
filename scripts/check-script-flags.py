#!/usr/bin/env python3
"""Every scripts/*.sh sets `set -e` or `set -u` (any flag group containing e or u, or -o errexit/nounset), so a typo
or a failed step cannot slip through silently. A script that must not may say why with a line `# check-script-flags: skip <reason>`.
Usage: check-script-flags.py [repo-root]. Stdlib only."""
import re
import sys
from pathlib import Path

root = Path(sys.argv[1]) if len(sys.argv) > 1 else Path(__file__).resolve().parent.parent
files = sorted((root / "scripts").glob("*.sh"))
if not files:
    print("check-script-flags: no scripts found", file=sys.stderr)
    sys.exit(2)
problems = []
for f in files:
    text = f.read_text(encoding="utf-8")
    if re.search(r"^\s*#\s*check-script-flags:\s*skip[ \t]+\S", text, re.M):
        continue
    ok = False
    for m in re.finditer(r"^[ \t]*set((?:[ \t]+-[A-Za-z]+(?:[ \t]+(?:errexit|nounset|pipefail|xtrace))?)+)", text, re.M):
        opts = m.group(1)
        if re.search(r"-[A-Za-z]*[eu]", opts) or re.search(r"-o[ \t]+(errexit|nounset)", opts):
            ok = True
    if not ok:
        problems.append(f"scripts/{f.name}: no `set -e` / `set -u` (or a `# check-script-flags: skip <reason>` line)")
for p in problems:
    print(p, file=sys.stderr)
sys.exit(1 if problems else 0)
