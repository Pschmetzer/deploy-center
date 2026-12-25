#!/usr/bin/env python3
"""Writes the example outputs in docs/*.md that the deploys CLI can print itself, from tests/fixtures/examples.

    python3 scripts/build-examples.py           run the commands and write their output into the docs
    python3 scripts/build-examples.py --check   exit 1 when an example is not what the CLI prints now

An example is a code block right after a line of its own that names the command:

    <!-- example: deploys guard status --json -->
    ```json

Only the commands in COMMANDS run: they read files and ask no host. Each one gets a copy of the fixture folder as its
config, an empty home, no keys and a stand-in launchctl, so nothing of this machine shows up and nothing can start.
"""
import glob
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
FIXTURES = os.path.join(ROOT, "tests", "fixtures", "examples")
COMMANDS = {"deploys guard status --json", "deploys autodeploy allowed --json"}
EXAMPLE = re.compile(r"^<!-- example: (.+?) -->\n```(\w*)\n(.*?)^```$", re.M | re.S)


def layout(value, indent=0):
    """JSON as people write it in docs: what fits on one line stays on one."""
    flat = json.dumps(value, ensure_ascii=False)
    if not isinstance(value, (dict, list)) or not value or (indent and len(flat) <= 175 - indent):
        return flat
    pad = " " * (indent + 2)
    if isinstance(value, dict):
        rows = [f"{pad}{json.dumps(k)}: {layout(v, indent + 2)}" for k, v in value.items()]
        return "{\n" + ",\n".join(rows) + "\n" + " " * indent + "}"
    return "[\n" + ",\n".join(pad + layout(v, indent + 2) for v in value) + "\n" + " " * indent + "]"


def run(command):
    if command not in COMMANDS:
        sys.exit(f"build-examples: '{command}' is not in COMMANDS (only commands that read files may run)")
    with tempfile.TemporaryDirectory() as tmp:
        config = os.path.join(tmp, "config")
        shutil.copytree(FIXTURES, config)
        os.makedirs(os.path.join(tmp, "bin"))
        fake = os.path.join(tmp, "bin", "launchctl")
        with open(fake, "w", encoding="utf-8") as f:
            f.write("#!/bin/sh\nexit 0\n")
        os.chmod(fake, 0o755)
        env = {"HOME": tmp, "DEPLOYS_CONFIG": config, "DEPLOYS_LAUNCH_DIR": os.path.join(config, "agents"),
               "PATH": os.path.join(tmp, "bin") + os.pathsep + os.environ["PATH"], "LC_ALL": "C"}
        done = subprocess.run(["/bin/bash", os.path.join(ROOT, "deploys"), *command.split()[1:]], env=env, cwd=tmp,
                              stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=60)
    if done.returncode:
        sys.exit(f"build-examples: {command} ended with {done.returncode}: {done.stderr.strip()[-300:]}")
    return layout(json.loads(done.stdout)) if "--json" in command else done.stdout.rstrip("\n")


def main():
    if set(sys.argv[1:]) - {"--check"}:
        print(__doc__.strip())
        sys.exit(0 if "--help" in sys.argv else 2)
    stale, count, seen = [], 0, {}
    for path in sorted(glob.glob(os.path.join(ROOT, "docs", "*.md"))):
        with open(path, encoding="utf-8") as f:
            text = f.read()

        def fresh(m):
            nonlocal count
            count += 1
            if m[1] not in seen:
                seen[m[1]] = run(m[1])
            return f"<!-- example: {m[1]} -->\n```{m[2]}\n{seen[m[1]]}\n```"

        new = EXAMPLE.sub(fresh, text)
        if new != text:
            stale.append(os.path.relpath(path, ROOT))
            if "--check" not in sys.argv:
                with open(path, "w", encoding="utf-8") as f:
                    f.write(new)
    if stale and "--check" in sys.argv:
        sys.exit(f"build-examples: out of date in {', '.join(stale)}: run python3 scripts/build-examples.py")
    print(f"build-examples: {count} examples, {len(stale)} files written")


if __name__ == "__main__":
    main()
