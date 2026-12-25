#!/usr/bin/env python3
"""Prints the software of others inside the Mac app, with version and license (Markdown).

    python3 -I scripts/third-party-notices.py > THIRD-PARTY-NOTICES.md

build.sh writes it into the app (Contents/Resources/licenses). It is not kept in git: a version bump of a package would
leave it behind.

Read from the pins, no network: Sparkle from scripts/sparkle.sh, the packages of the MCP server from
integrations/mcp/package-lock.json (without development packages, which the app does not carry).
The license texts travel with the app: build.sh puts Sparkle's next to this list, and every package keeps its own.
"""
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def notices():
    sparkle = re.search(r"^SPARKLE_VERSION=(\S+)", (ROOT / "scripts" / "sparkle.sh").read_text(encoding="utf-8"), re.M).group(1)
    lock = json.loads((ROOT / "integrations" / "mcp" / "package-lock.json").read_text(encoding="utf-8"))
    rows = set()
    for path, p in lock["packages"].items():
        if path and not p.get("dev"):
            rows.add((path.split("node_modules/")[-1], p["version"], p.get("license") or "see the package"))
    lines = [
        "# Third-party software in Deploy Center",
        "",
        "Deploy Center itself is under the MIT License (`Deploy-Center.txt` in this folder). The Mac app also contains the software below. The full",
        "license texts are next to this file (`Sparkle.txt`), and for each package in its own folder in",
        "`Contents/Resources/mcp/node_modules/<package>/`. The `deploys` CLI contains no software of others.",
        "",
        "| Software | Version | License | Part of |",
        "|---|---|---|---|",
        f"| [Sparkle](https://github.com/sparkle-project/Sparkle) | {sparkle} | MIT, with parts under BSD-2-Clause, MIT and zlib licenses | the app's updater |",
    ]
    for name, version, lic in sorted(rows):
        lines.append(f"| [{name}](https://www.npmjs.com/package/{name}) | {version} | {lic} | the MCP server |")
    return "\n".join(lines) + "\n"


if __name__ == "__main__":
    sys.stdout.write(notices())
