#!/usr/bin/env python3
"""Since which release each `deploys` command is there: docs/COMMAND-VERSIONS.md and its German twin.

The commands of a release are read from its git tag: the case labels and the help lines of `deploys`, and the
`# x-command:` lines of lib/x-*.sh. No network; the tags must be in the clone (git fetch --tags).

    python3 scripts/command-versions.py           write both pages (after a release, see docs/RELEASING.md)
    python3 scripts/command-versions.py --check   exit 1 when a page differs from what the tags say
"""
import os
import re
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = {"en": "docs/COMMAND-VERSIONS.md", "de": "docs/COMMAND-VERSIONS.de.md"}
TEXT = {
    "en": ("# Since which version", "An older `deploys` does not know every command of these pages. This list says with which release each command came. "
           "`deploys --version` shows yours, `deploys self-update --check` whether there is a newer one.\n\n"
           "Read from the release tags up to {last}. A command that is not in the list is newer than that. "
           "Options can be newer than their command: `deploys help <command>` shows what your version takes.",
           "Version", "Commands"),
    "de": ("# Seit welcher Version", "Ein älteres `deploys` kennt nicht jeden Befehl dieser Seiten. Diese Liste sagt, mit welcher Version ein Befehl kam. "
           "`deploys --version` zeigt deine, `deploys self-update --check`, ob es eine neuere gibt.\n\n"
           "Gelesen aus den Release-Tags bis {last}. Ein Befehl, der nicht in der Liste steht, ist neuer. "
           "Optionen können neuer sein als ihr Befehl: `deploys help <befehl>` zeigt, was deine Version nimmt.",
           "Version", "Befehle"),
}


def git(*args):
    return subprocess.run(["git", "-C", ROOT, *args], capture_output=True, text=True, check=True).stdout


def key(tag):
    return tuple(int(x) for x in tag[1:].split("."))


def commands(tag):
    """The first words `deploys` answers to in this release."""
    files = git("ls-tree", "-r", "--name-only", tag).split("\n")
    if "deploys" not in files:
        return set()
    text = git("show", f"{tag}:deploys")
    labels = set()
    for line in re.findall(r'^  ("[a-z].*?)\)', text, re.M):
        labels.update(re.findall(r'"([a-z][a-z0-9-]*)[ "]', line))
    helped = set(re.findall(r"^#   deploys ([a-z][a-z0-9-]*)", text, re.M))
    for f in files:
        if re.fullmatch(r"lib/x-[a-z0-9-]+\.sh", f):
            helped.update(re.findall(r"^# x-command: ([a-z][a-z0-9-]*) ", git("show", f"{tag}:{f}"), re.M))
    return labels | helped


def documented():
    """The commands docs/CLI.md shows today: what a reader may look for."""
    with open(os.path.join(ROOT, "docs/CLI.md"), encoding="utf-8") as f:
        return set(re.findall(r"^deploys ([a-z][a-z0-9-]*)", f.read(), re.M))


def pages():
    tags = sorted((t for t in git("tag").split() if re.fullmatch(r"v\d+\.\d+\.\d+", t)), key=key)
    if not tags:
        sys.exit("command-versions: no release tags in this clone (git fetch --tags)")
    since, known = {}, documented()
    for t in tags:
        for c in commands(t) & known:
            since.setdefault(c, t[1:])
    out = {}
    for lang, (head, intro, col, what) in TEXT.items():
        rows = [f"| {t[1:]} | " + ", ".join(f"`{c}`" for c in sorted(since) if since[c] == t[1:]) + " |"
                for t in reversed(tags) if t[1:] in since.values()]
        out[lang] = "\n".join([head, "", intro.format(last=tags[-1][1:]), "", f"| {col} | {what} |", "| --- | --- |", *rows, ""])
    return out


def main():
    wrong = 0
    for lang, text in pages().items():
        path = os.path.join(ROOT, OUT[lang])
        if "--check" in sys.argv[1:]:
            now = open(path, encoding="utf-8").read() if os.path.exists(path) else ""
            if now != text:
                wrong = 1
                print(f"{OUT[lang]} differs from the tags: run python3 scripts/command-versions.py")
        else:
            with open(path, "w", encoding="utf-8") as f:
                f.write(text)
            print(f"wrote {OUT[lang]}")
    return wrong


if __name__ == "__main__":
    sys.exit(main())
