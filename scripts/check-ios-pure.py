#!/usr/bin/env python3
"""A file in ios/App that imports only Foundation holds logic ios/test.sh can run on a Mac: it must be in the list there,
so new pure code is not left untested. A file that only extends the store (`extension PhoneStore`, which needs UIKit) cannot be
compiled without it and is left out. Every ios/Tests file whose run…Tests() main.swift calls must be in the list too, or the
Mac build of the tests fails. Comment lines of ios/test.sh do not count: only what swiftc is given."""
import re, sys
from pathlib import Path

root = Path(__file__).resolve().parent.parent
test_sh = "\n".join(l for l in (root / "ios/test.sh").read_text(encoding="utf-8").splitlines() if not l.lstrip().startswith("#"))
ui = re.compile(r"^import (?!Foundation$)", re.M)
problems = []
files = sorted((root / "ios/App").glob("*.swift"))
for f in files:
    text = f.read_text(encoding="utf-8")
    if ui.search(text):
        continue
    # Top-level declarations only `extension PhoneStore`: the store needs UIKit, so ios/test.sh cannot compile the file.
    tops = re.findall(r"^(?:@\w+ )*(?:(?:private|fileprivate|public) )?(struct|enum|class|extension|func|let|var|protocol|actor) ?(\w*)", text, re.M)
    if tops and all(kind == "extension" and name == "PhoneStore" for kind, name in tops):
        continue
    if f"ios/App/{f.name}" not in test_sh:
        problems.append(f"ios/App/{f.name} imports only Foundation but is not compiled by ios/test.sh")
main_swift = (root / "ios/Tests/main.swift").read_text(encoding="utf-8")
called = set(re.findall(r"^(run\w+Tests)\(", main_swift, re.M))
for t in sorted((root / "ios/Tests").glob("*.swift")):
    if t.name == "main.swift":
        continue
    defined = set(re.findall(r"^func (run\w+Tests)\(", t.read_text(encoding="utf-8"), re.M))
    if defined & called and f"ios/Tests/{t.name}" not in test_sh:
        problems.append(f"ios/Tests/{t.name} holds {', '.join(sorted(defined & called))}, which ios/Tests/main.swift calls, but ios/test.sh does not compile it")
for p in problems:
    print("FAIL", p)
print(f"{len(files)} files in ios/App looked at, {len(problems)} problems")
sys.exit(1 if problems else 0)
