#!/usr/bin/env python3
"""Policy for .github/workflows/*.yml, so the hardening cannot be undone by a later edit:
every `uses:` of an outside action is pinned to a 40-character commit SHA, every job has timeout-minutes,
every actions/checkout sets persist-credentials: false, and the file has a top-level permissions block.
No workflow uses pull_request_target (it runs a fork's PR with this repo's secrets and a write token), and no
`run:` script holds a ${{ }} expression: a PR title, branch name or input put there is pasted into the script as
code (script injection); values reach a script through `env:` instead. The run: rule also covers the composite
GitHub Action (integrations/action/action.yml).
The example workflows people copy (examples/, integrations/*/examples/, docs/*.yml) follow the same rules for
pinning, pull_request_target and run: scripts; this repo's own action may be pinned to a release tag (vX.Y.Z,
which scripts/bump.sh moves), never to a branch such as @main.
Usage: check-workflows.py [repo-root]. Stdlib only (a line scan, not a YAML parser)."""
import re
import sys
from pathlib import Path

root = Path(sys.argv[1]) if len(sys.argv) > 1 else Path(__file__).resolve().parent.parent
files = sorted((root / ".github" / "workflows").glob("*.yml"))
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
for f in files:
    text = f.read_text(encoding="utf-8")
    name = f.name
    if not re.search(r"^permissions:", text, re.M):
        problems.append(f"{name}: no top-level permissions block")
    if uses_target(text):
        problems.append(f"{name}: pull_request_target trigger (a fork's code with this repo's secrets)")
    problems += run_expressions(name, text)
    head, _, body = text.partition("\njobs:\n")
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
