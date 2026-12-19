#!/usr/bin/env python3
"""Every place the iPhone app keeps data is in the table "Data on the iPhone" of docs/IPHONE-DATA.md (and its German
twin), so a data protection impact assessment built on that table misses nothing. IDEEN-74-ios-enterprise I721, I722.

Collected from ios/App, shared and widgets (full-line comments left out):
- UserDefaults keys: `forKey: "x"`, `@AppStorage("x")` and string constants named …Key or key (`static let onKey = "x", toKey = "y"`);
- files: `appendingPathComponent("x.json")` and `fileName = "x"`.
Each must be written in backticks in the table (a row may name several). A key in the table that is no longer in the
code is named too, so the table does not grow stale.

    python3 -I scripts/check-device-data.py [--warn] [repo root]

--warn prints the gaps as warnings and exits 0: scripts/precheck.sh uses it, so a new setting in another pull request
does not turn main red before its row is written; ios/test.sh runs it strictly.
"""
import pathlib
import re
import sys

FOLDERS = ["ios/App", "ios/Common", "shared", "widgets"]
PATTERNS = [
    r'(?<!removeValue\()forKey:\s*"([^"\\]+)"',
    r'AppStorage\("([^"\\]+)"',
    r'\b\w*(?:Key|key)\s*(?::\s*String\s*)?=\s*"([^"\\]+)"',
    r'appendingPathComponent\("([^"\\]+\.\w+)"\)',
    r'\bfileName\s*=\s*"([^"\\]+)"',
]
# Apple's own keys: read, never written by the app.
APPLE = {"com.apple.configuration.managed", "com.apple.feedback.managed"}


def collect(root):
    found = {}
    for folder in FOLDERS:
        for path in sorted((root / folder).rglob("*.swift")):
            for number, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
                if line.lstrip().startswith("//"):
                    continue
                for pattern in PATTERNS:
                    for name in re.findall(pattern, line):
                        found.setdefault(name, f"{path.relative_to(root)}:{number}")
    return found


def table_names(text):
    """Names in backticks in the rows of the section that starts with '## Data on the iPhone' / '## Daten auf dem iPhone'."""
    m = re.search(r"^## (?:Data on the iPhone|Daten auf dem iPhone)\b.*?(?=^## |\Z)", text, re.M | re.S)
    if not m:
        return None
    names = set()
    for line in m.group(0).splitlines():
        if line.startswith("|"):
            names.update(re.findall(r"`([^`]+)`", line))
    return names


def main():
    args = sys.argv[1:]
    warn = "--warn" in args
    args = [a for a in args if a != "--warn"]
    root = pathlib.Path(args[0] if args else pathlib.Path(__file__).resolve().parents[1])
    code = collect(root)
    bad = []
    for doc in ("docs/IPHONE-DATA.md", "docs/IPHONE-DATA.de.md"):
        path = root / doc
        names = table_names(path.read_text(encoding="utf-8")) if path.exists() else None
        if names is None:
            bad.append(f"{doc}: no section 'Data on the iPhone' with a table")
            continue
        for name, where in sorted(code.items()):
            if name not in names:
                bad.append(f"{where}: {name} is not in the table of {doc}")
        # Only names that look like keys or files: a row also names folders and classes in backticks.
        for name in sorted(names):
            if re.fullmatch(r"[a-z][A-Za-z0-9]*(?:\.v[0-9]+|\.limits)?|[a-z0-9-]+\.json", name) and name not in code and name not in APPLE:
                bad.append(f"{doc}: {name} is in the table but not in the code")
    for problem in bad:
        print("warning:" if warn else "FAIL", problem)
    if not bad:
        print(f"ok   every place the iPhone app keeps data is in docs/IPHONE-DATA.md ({len(code)} keys and files)")
    return 1 if bad and not warn else 0


if __name__ == "__main__":
    sys.exit(main())
