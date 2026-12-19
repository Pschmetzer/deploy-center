#!/usr/bin/env python3
"""The reason codes of the policy (docs/POLICY.md) are the same in the iPhone app (ios/App/Policy.swift, Policy.codes), the CLI
(lib/x-policy.sh, POLICY_CODES) and both docs pages: the same codes, stages and sources, the same English text and what to do,
and each a German text and what to do that is not the English one. The stages are the order the app checks in. Also: every
case of the decision table (tests/fixtures/shared/policy-table.json) only names codes that exist, and every code but
is met by at least one case. Exit 1 on a difference."""
import json, re, sys
from pathlib import Path

root = Path(__file__).resolve().parent.parent
problems = []
swift = (root / "ios/App/Policy.swift").read_text(encoding="utf-8")
app = {m[0]: m[1:] for m in re.findall(
    r'Code\(code: "([^"]+)", stage: "([^"]*)", source: "([^"]+)", en: "([^"]+)", de: "([^"]+)",\s*todoEn: "([^"]+)", todoDe: "([^"]+)"\)', swift)}
order = re.search(r'static let order = \[([^\]]*)\]', swift)
order = re.findall(r'"([^"]+)"', order.group(1)) if order else []
sh = (root / "lib/x-policy.sh").read_text(encoding="utf-8")
block = re.search(r"POLICY_CODES='(.*?)'\n", sh, re.S)
cli = {}
for line in (block.group(1).splitlines() if block else []):
    p = line.split("|")
    if len(p) == 5:
        cli[p[0]] = p[1:]
    else:
        problems.append(f"lib/x-policy.sh: a POLICY_CODES line is not code|stage|source|text|todo: {line}")
sh_order = re.search(r'^POLICY_ORDER="([^"]*)"', sh, re.M)
if not order or (sh_order and sh_order.group(1).split() != order):
    problems.append(f"the order differs: Policy.swift {order}, lib/x-policy.sh {sh_order.group(1).split() if sh_order else None}")

def doc(name):
    rows = {}
    for m in re.finditer(r"^\| `([a-z.]+)` \| ([^|]+) \| ([^|]+) \| ([^|]+) \| ([^|]+) \|$", (root / "docs" / name).read_text(encoding="utf-8"), re.M):
        rows[m.group(1)] = [x.strip() for x in m.groups()[1:]]
    return rows
en_doc, de_doc = doc("POLICY.md"), doc("POLICY.de.md")

if not app:
    problems.append("ios/App/Policy.swift: no Code(...) entries found")
for name, where in (("lib/x-policy.sh", cli), ("docs/POLICY.md", en_doc), ("docs/POLICY.de.md", de_doc)):
    for c in sorted(set(app) - set(where)):
        problems.append(f"{name}: the code {c} of Policy.swift is missing")
    for c in sorted(set(where) - set(app)):
        problems.append(f"{name}: the code {c} is not in Policy.swift")
for c, (stage, source, en, de, todo_en, todo_de) in app.items():
    if stage and stage not in order:
        problems.append(f"Policy.swift: {c} has the stage {stage}, which is not in the order")
    if de == en or todo_de == todo_en or not todo_en:
        problems.append(f"Policy.swift: {c} needs a German text and what to do of its own (en/de)")
    if c in cli and cli[c] != [stage, source, en, todo_en]:
        problems.append(f"lib/x-policy.sh: {c} differs from Policy.swift ({cli[c]} vs {[stage, source, en, todo_en]})")
    if c in en_doc and en_doc[c] != [stage or "(any)", source, en, todo_en]:
        problems.append(f"docs/POLICY.md: the row of {c} differs from Policy.swift")
    if c in de_doc and de_doc[c] != [stage or "(jede)", source, de, todo_de]:
        problems.append(f"docs/POLICY.de.md: the row of {c} differs from Policy.swift")

table = json.loads((root / "tests/fixtures/shared/policy-table.json").read_text(encoding="utf-8"))
met = set()
for case in table.get("cases", []):
    for c in case.get("want", []):
        met.add(c)
        if c not in app:
            problems.append(f"policy-table.json: the case \"{case.get('case')}\" wants {c}, which is no code")
for c in sorted(set(app) - met):
    problems.append(f"policy-table.json: no case refuses with {c}")

for p in problems:
    print("check-policy-codes:", p)
print(f"check-policy-codes: {len(app)} codes, {len(table.get('cases', []))} cases, {len(problems)} problems")
sys.exit(1 if problems else 0)
