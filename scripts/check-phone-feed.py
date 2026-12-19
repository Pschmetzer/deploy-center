#!/usr/bin/env python3
"""The phone feed is written in three places that must agree: `deploys phone-feed --json` (lib/x-phone-feed.sh), its schema
(docs/phone-feed.schema.json) and the Swift model the Mac and the iPhone decode it with (shared/DeploySnapshotPhoneFeed.swift).
No network: the CLI runs with a made-up config.

    python3 -I scripts/check-phone-feed.py [repo root]

- every struct of the Swift model has the same fields as its object in the schema
- the CLI's answer (empty config, and a filled one with --mask) and ios/Tests/fixtures/phone-feed-v1.json fit the schema
- the feed stays under 4 KB (iCloud Keychain item)
"""
import json
import os
import pathlib
import re
import subprocess
import sys
import tempfile

ROOT = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else pathlib.Path(__file__).resolve().parents[1])
SWIFT = ROOT / "shared/DeploySnapshotPhoneFeed.swift"
SCHEMA = ROOT / "docs/phone-feed.schema.json"
FIXTURE = ROOT / "ios/Tests/fixtures/phone-feed-v1.json"
# Swift struct -> path of its object in the schema
PLACES = {"PhoneFeed": [], "Deploys": ["deploys"], "Day": ["deploys", "week", "[]"], "Freeze": ["freeze"], "OnCall": ["oncall"],
          "Claude": ["claude"], "Cost": ["cost"], "TLS": ["tls"], "Domain": ["tls", "soonest", "[]"]}
MAX_BYTES = 4096
problems = []


def swift_fields():
    """struct name -> its stored properties (`let x:` / `var x:` at the struct's own depth)."""
    out, stack = {}, []
    for line in SWIFT.read_text(encoding="utf-8").splitlines():
        code = re.sub(r"//.*$", "", line)
        m = re.match(r"^(\s*)struct (\w+)", code)
        if m:
            stack.append((len(m.group(1)), m.group(2)))
            out.setdefault(m.group(2), set())
            continue
        indent = len(code) - len(code.lstrip())
        while stack and code.strip() == "}" and indent <= stack[-1][0]:
            stack.pop()
            break
        p = re.match(r"^\s*(?:let|var) (\w+)\s*:", code)
        if p and stack and indent == stack[-1][0] + 4 and "{" not in code.split(":", 1)[1]:
            out[stack[-1][1]].add(p.group(1))
    return out


def schema_at(schema, path):
    node = schema
    for part in path:
        node = node["items"] if part == "[]" else node["properties"][part]
    return node


def types_of(node):
    t = node.get("type", [])
    return t if isinstance(t, list) else [t]


def validate(value, node, where):
    kinds = types_of(node)
    pytype = {dict: "object", list: "array", str: "string", bool: "boolean", type(None): "null"}.get(type(value))
    if pytype is None:
        pytype = "integer" if isinstance(value, int) else "number"
    if not (pytype in kinds or (pytype == "integer" and "number" in kinds)):
        problems.append(f"{where}: {pytype}, the schema says {kinds}")
        return
    if pytype == "object":
        for k in node.get("required", []):
            if k not in value:
                problems.append(f"{where}: no {k}")
        for k, v in value.items():
            if k not in node.get("properties", {}):
                problems.append(f"{where}.{k}: not in the schema")
            else:
                validate(v, node["properties"][k], f"{where}.{k}")
    elif pytype == "array":
        if "maxItems" in node and len(value) > node["maxItems"]:
            problems.append(f"{where}: {len(value)} items, at most {node['maxItems']}")
        for i, item in enumerate(value):
            validate(item, node["items"], f"{where}[{i}]")
    elif pytype == "string":
        if "pattern" in node and not re.search(node["pattern"], value):
            problems.append(f"{where}: {value!r} does not match {node['pattern']}")
        if "maxLength" in node and len(value) > node["maxLength"]:
            problems.append(f"{where}: longer than {node['maxLength']}")


def run_cli(config, extra):
    env = {k: v for k, v in os.environ.items() if not k.startswith("DEPLOYS_")}
    env.update({"DEPLOYS_CONFIG": str(config), "HOME": str(config), "DEPLOYS_JOURNAL": str(config / "journal.jsonl"),
                "DEPLOYS_TESTING": "1", "NO_COLOR": "1", "TZ": "UTC"})
    r = subprocess.run(["bash", str(ROOT / "deploys"), "phone-feed", "--json", *extra], capture_output=True, text=True, env=env,
                       stdin=subprocess.DEVNULL, timeout=60)
    if r.returncode != 0:
        problems.append(f"deploys phone-feed {' '.join(extra)}: exit {r.returncode}: {r.stderr.strip()[:200]}")
        return None
    return r.stdout


def main():
    schema = json.loads(SCHEMA.read_text(encoding="utf-8"))
    fields = swift_fields()
    for struct, path in PLACES.items():
        if struct not in fields:
            problems.append(f"{SWIFT.name}: no struct {struct}")
            continue
        want = set(schema_at(schema, path).get("properties", {}))
        have = fields[struct]
        for f in sorted(want - have):
            problems.append(f"{SWIFT.name}: {struct} has no field {f} (the schema has it)")
        for f in sorted(have - want):
            problems.append(f"{SWIFT.name}: {struct}.{f} is not in the schema")
    for struct in sorted(set(fields) - set(PLACES)):
        problems.append(f"{SWIFT.name}: struct {struct} has no place in this check (add it to PLACES)")

    with tempfile.TemporaryDirectory() as tmp:
        empty = pathlib.Path(tmp) / "empty"
        empty.mkdir()
        out = run_cli(empty, [])
        if out:
            validate(json.loads(out), schema, "empty config")
        full = pathlib.Path(tmp) / "full"
        full.mkdir()
        (full / "journal.jsonl").write_text("".join(
            json.dumps({"at": f"2020-01-0{d}T10:00:00Z", "platform": "vercel", "name": f"demo-{d}", "result": r, "detail": "x"}) + "\n"
            for d in range(1, 8) for r in ("live", "failed")), encoding="utf-8")
        (full / "window.json").write_text(json.dumps({"deny": [{"from": "00:00", "to": "24:00", "reason": "x" * 200}]}), encoding="utf-8")
        (full / "oncall.json").write_text(json.dumps({"oncall": [{"from": "2020-01-01", "name": "A. Person"}]}), encoding="utf-8")
        import time
        now = int(time.time())
        (full / "phone-feed-cache.json").write_text(json.dumps({
            "costAt": now, "cost": {"since": "2020-01-01", "days": 12.5, "total": {"usd": 12.34, "skipped": 9, "usdComplete": True}},
            "tlsAt": now, "tls": {"warnDays": 30, "problems": 1, "domains": [
                {"name": f"demo-{i}", "host": f"www.demo-{i}.example.com" + "x" * 80, "kind": "custom", "daysLeft": i} for i in range(9)]}}),
            encoding="utf-8")
        for extra in ([], ["--mask"]):
            out = run_cli(full, extra)
            if not out:
                continue
            feed = json.loads(out)
            validate(feed, schema, "filled config " + " ".join(extra))
            if len(out.encode("utf-8")) > MAX_BYTES:
                problems.append(f"the feed is {len(out.encode('utf-8'))} bytes, more than {MAX_BYTES}")
            if extra and ("A. Person" in out or "demo-" in out):
                problems.append("--mask leaves a name or a host in the feed")
    validate(json.loads(FIXTURE.read_text(encoding="utf-8")), schema, FIXTURE.name)

    for p in problems:
        print("FAIL", p)
    if not problems:
        print(f"ok   phone feed: Swift model, schema and CLI agree ({len(PLACES)} objects)")
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
