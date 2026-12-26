#!/usr/bin/env python3
"""Every key of docs/deploy-center.schema.json has a description (English; the German text is in docs/TEAM.de.md), and
docs/TEAM.md and its German twin keep up with it: every key of the file (top level and a
project's entry) is named there in backticks, and every JSON block that is a whole file (it has "$schema", "version" or
"projects") passes the schema, checked with scripts/check-schema.py (the standard library only, no jsonschema). The
JSON blocks of docs/POLICY.md and its twin are checked the same way. Exit 1 on a problem."""
import importlib.util, json, re, sys
from pathlib import Path

root = Path(__file__).resolve().parent.parent
spec = importlib.util.spec_from_file_location("check_schema", root / "scripts/check-schema.py")
cs = importlib.util.module_from_spec(spec); spec.loader.exec_module(cs)
schema = json.loads((root / "docs/deploy-center.schema.json").read_text(encoding="utf-8"))
keys = sorted((set(schema["properties"]) | set(schema["$defs"]["project"]["properties"])) - {"$schema"})
problems = []
def described(v):
    while "description" not in v and "$ref" in v:
        v = schema["$defs"][v["$ref"].rsplit("/", 1)[-1]]
    return bool(str(v.get("description", "")).strip())
# The English text of a key is its description here (`deploys team explain` prints it); the German one is in docs/TEAM.de.md,
# whose naming every key is checked below.
for where, props in (("", schema["properties"]), ("projects.<name>.", schema["$defs"]["project"]["properties"])):
    problems += [f"docs/deploy-center.schema.json: {where}{k} has no description" for k, v in props.items() if not described(v)]
for name in ("docs/TEAM.md", "docs/TEAM.de.md"):
    text = (root / name).read_text(encoding="utf-8")
    for k in keys:
        if f"`{k}`" not in text and not re.search(rf"`[^`\n]*\b{re.escape(k)}\b[^`\n]*`", text):
            problems.append(f"{name}: the key {k} of the schema is not named")
blocks = 0
for name in ("docs/TEAM.md", "docs/TEAM.de.md", "docs/POLICY.md", "docs/POLICY.de.md"):
    text = (root / name).read_text(encoding="utf-8")
    for n, block in enumerate(re.findall(r"```json\n(.*?)```", text, re.S), 1):
        try:
            value = json.loads(block)
        except ValueError:
            continue   # a fragment, not a file
        whole = isinstance(value, dict) and ({"$schema", "version", "projects"} & set(value) or name.startswith("docs/POLICY"))
        if not whole:
            continue
        blocks += 1
        errors = []
        cs.check(value, schema, schema, "$", errors)
        problems += [f"{name}: JSON block {n}: {e}" for e in errors]
for p in problems:
    print("check-team-schema:", p)
print(f"check-team-schema: {len(keys)} keys, {blocks} whole files checked, {len(problems)} problems")
sys.exit(1 if problems else 0)
