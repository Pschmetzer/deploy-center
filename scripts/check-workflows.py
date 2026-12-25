#!/usr/bin/env python3
"""Policy for .github/workflows/*.yml, so the hardening cannot be undone by a later edit:
every `uses:` of an outside action is pinned to a 40-character commit SHA, every job has timeout-minutes,
every actions/checkout sets persist-credentials: false, and the file has a top-level permissions block.
No workflow uses pull_request_target (it runs a fork's PR with this repo's secrets and a write token), and no
`run:` script holds a ${{ }} expression: a PR title, branch name or input put there is pasted into the script as
code (script injection); values reach a script through `env:` instead. The run: rule also covers the composite
GitHub Action (integrations/action/action.yml). Every composite action.yml of the repo pins the actions it uses
to a SHA as well, and .github/dependabot.yml (github-actions) lists its folder: `directory: /` alone never
updates a SHA pinned outside .github/workflows.
The example workflows people copy (examples/, integrations/*/examples/, docs/*.yml) follow the same rules for
pinning, pull_request_target and run: scripts; this repo's own action may be pinned to a release tag (vX.Y.Z,
which scripts/bump.sh moves), never to a branch such as @main.
The version comment behind a SHA (`@<sha> # v1.2.3`) is the same wherever that SHA stands, and one version of an action
has one SHA: a pin swapped by hand under an old comment shows up. (Whether a SHA really is that tag needs the network;
Dependabot writes both together.)
Usage: check-workflows.py [repo-root]. Stdlib only (a line scan, not a YAML parser)."""
import re
import sys
from pathlib import Path

root = Path(sys.argv[1]) if len(sys.argv) > 1 else Path(__file__).resolve().parent.parent
# .yml and .yaml: GitHub runs both, and a gate that reads one spelling passes a workflow in the other.
files = sorted(list((root / ".github" / "workflows").glob("*.yml")) + list((root / ".github" / "workflows").glob("*.yaml")))
if not files:
    print("check-workflows: no workflows found", file=sys.stderr)
    sys.exit(2)
problems = []


def run_expressions(name, text):
    """`${{` inside a run: script (a one-line run: or the indented block under `run: |`)."""
    found = []
    lines = text.split("\n")
    block = None  # the indent of the run: key while inside its block
    for i, line in enumerate(lines, 1):
        stripped = line.lstrip()
        indent = len(line) - len(stripped)
        if block is not None:
            if stripped and indent <= block:
                block = None
            else:
                if "${{" in line:
                    found.append(f"{name}:{i}: ${{{{ }}}} in a run: script (pass it through env: instead)")
                continue
        m = re.match(r"(-\s+)?run:\s*(.*)$", stripped)
        if not m:
            continue
        rest = m.group(2)
        if rest[:1] in ("|", ">"):
            block = indent + (len(m.group(1)) if m.group(1) else 0)
        elif "${{" in rest:
            found.append(f"{name}:{i}: ${{{{ }}}} in a run: script (pass it through env: instead)")
    return found


def uses_target(text):
    """A pull_request_target trigger: as a key (`  pull_request_target:`), or in a list after on: (not in a comment)."""
    code = "\n".join(l.split(" #")[0] for l in text.split("\n") if not l.lstrip().startswith("#"))
    return bool(re.search(r"^\s*-?\s*pull_request_target\s*:?\s*$", code, re.M)
                or re.search(r"^on:.*\bpull_request_target\b", code, re.M))


examples = sorted(list(root.glob("examples/*.yml")) + list(root.glob("integrations/*/examples/*.yml")) + list(root.glob("docs/*.yml")))
for f in examples:
    text = f.read_text(encoding="utf-8")
    name = str(f.relative_to(root))
    if uses_target(text):
        problems.append(f"{name}: pull_request_target trigger (a fork's code with the secrets of whoever copies this)")
    problems += run_expressions(name, text)
    for m in re.finditer(r"^\s*-?\s*uses:\s*(\S+)", text, re.M):
        ref = m.group(1)
        if ref.startswith("./") or ref.startswith("docker://") or re.search(r"@[0-9a-f]{40}$", ref):
            continue
        if ref.startswith("Pschmetzer/deploy-center/") and re.search(r"@v\d+\.\d+\.\d+$", ref):
            continue
        problems.append(f"{name}: {ref} is not pinned (a commit SHA; this repo's action may use a release tag vX.Y.Z)")

action = root / "integrations" / "action" / "action.yml"
if action.is_file():
    problems += run_expressions("integrations/action/action.yml", action.read_text(encoding="utf-8"))


def dependabot_action_dirs(text):
    """The folders Dependabot's github-actions entry watches (directory: or directories:), or None without one."""
    m = re.search(r"^\s*-\s*package-ecosystem:\s*[\"']?github-actions[\"']?\s*$(.*?)(?=^\s*-\s*package-ecosystem:|\Z)", text, re.M | re.S)
    if not m:
        return None
    block, dirs = m.group(1), set()
    for d in re.findall(r"^\s*directory:\s*[\"']?([^\"'\s#]+)", block, re.M):
        dirs.add(d.rstrip("/") or "/")
    inline = re.search(r"^\s*directories:\s*\[([^\]]*)\]", block, re.M)
    if inline:
        dirs.update((d.strip().strip("\"'").rstrip("/") or "/") for d in inline.group(1).split(",") if d.strip())
    listed = re.search(r"^(\s*)directories:\s*\n((?:\1\s+-\s*[^\n]*\n?)+)", block, re.M)
    if listed:
        dirs.update((d.strip().strip("\"'").rstrip("/") or "/") for d in re.findall(r"-\s*([^\n#]+)", listed.group(2)))
    return dirs


# Composite actions of this repo (any action.yml outside node_modules and examples): an outside action they use is
# pinned to a commit SHA too, and Dependabot watches their folder. Its github-actions entry with `directory: /`
# reads .github/workflows and a root action.yml only, so a SHA pinned in integrations/action/action.yml would
# never get an update (a security fix included) unless that folder is listed.
dependabot = root / ".github" / "dependabot.yml"
watched = dependabot_action_dirs(dependabot.read_text(encoding="utf-8")) if dependabot.is_file() else None
for f in sorted(list(root.rglob("action.yml")) + list(root.rglob("action.yaml"))):
    rel = f.relative_to(root)
    if any(part in ("node_modules", "examples", ".git") for part in rel.parts):
        continue
    outside = []
    for m in re.finditer(r"^\s*-?\s*uses:\s*(\S+)", f.read_text(encoding="utf-8"), re.M):
        ref = m.group(1)
        if ref.startswith("./") or ref.startswith("docker://"):
            continue
        outside.append(ref)
        if not re.search(r"@[0-9a-f]{40}$", ref):
            problems.append(f"{rel}: {ref} is not pinned to a commit SHA")
    folder = "/" + str(rel.parent).replace("\\", "/") if str(rel.parent) != "." else "/"
    if outside and watched is not None and folder not in watched:
        problems.append(f"{rel}: uses {outside[0]}, but .github/dependabot.yml (github-actions) does not watch {folder}: add it under directories")
# The comment and the SHA say the same everywhere.
pins = {}  # (action, sha) -> {version: file}, and (action, version) -> {sha: file}
composites = [f for f in list(root.rglob("action.yml")) + list(root.rglob("action.yaml"))
              if not any(part in ("node_modules", ".git") for part in f.relative_to(root).parts)]
for f in files + examples + sorted(composites):
    for m in re.finditer(r"uses:\s*([^\s@]+)@([0-9a-f]{40})[ \t]*#[ \t]*(v[0-9][^\s]*)", f.read_text(encoding="utf-8")):
        name = str(f.relative_to(root))
        pins.setdefault((m.group(1), "the SHA " + m.group(2)[:12]), {}).setdefault(m.group(3), name)
        pins.setdefault((m.group(1), m.group(3)), {}).setdefault("the SHA " + m.group(2)[:12], name)
for (action_name, what), said in sorted(pins.items()):
    if len(said) > 1:
        problems.append(f"{action_name}: {what} is " + " and ".join(f"{k} ({v})" for k, v in sorted(said.items())) + ": comment and pin do not match")

for f in files:
    text = f.read_text(encoding="utf-8")
    name = f.name
    if not re.search(r"^permissions:", text, re.M):
        problems.append(f"{name}: no top-level permissions block")
    if uses_target(text):
        problems.append(f"{name}: pull_request_target trigger (a fork's code with this repo's secrets)")
    problems += run_expressions(name, text)
    # "jobs:" with a comment, a trailing space or CRLF: every job is still checked, and none read is a problem.
    text = text.replace("\r\n", "\n")
    jm0 = re.search(r"^jobs:[ \t]*(#.*)?$", text, re.M)
    body = text[jm0.end() + 1:] if jm0 else ""
    if not jm0 or not re.search(r"^  [A-Za-z0-9_-]+:", body, re.M):
        problems.append(f"{name}: no jobs could be read")
    for m in re.finditer(r"^\s*-?\s*uses:\s*(\S+)", text, re.M):
        ref = m.group(1)
        if ref.startswith("./") or ref.startswith("docker://"):
            continue
        if not re.search(r"@[0-9a-f]{40}$", ref):
            problems.append(f"{name}: {ref} is not pinned to a commit SHA")
    for job in re.split(r"\n  (?=[A-Za-z0-9_-]+:[ ]*\n)", "\n" + body):
        jm = re.match(r"([A-Za-z0-9_-]+):", job)
        if not jm:
            continue
        jn = jm.group(1)
        if "uses: ./" in job.split("steps:")[0] or re.search(r"^    uses:", job, re.M):
            continue  # a reusable-workflow call has no steps or timeout of its own
        if not re.search(r"^    timeout-minutes:", job, re.M):
            problems.append(f"{name}: job {jn} has no timeout-minutes")
        for c in re.finditer(r"uses:\s*actions/checkout@[^\n]*\n(.*?)(?=\n\s*- |\Z)", job, re.S):
            if "persist-credentials: false" not in c.group(1):
                problems.append(f"{name}: job {jn}: actions/checkout without persist-credentials: false")
for p in problems:
    print(f"check-workflows: {p}", file=sys.stderr)
print(f"check-workflows: {len(files)} workflows, {len(examples)} examples, {len(problems)} problems")
sys.exit(1 if problems else 0)
