#!/usr/bin/env python3
"""Which version added which command and option of the CLI, for docs/VERSIONS.md and VERSIONS.de.md.

Read from the CLI's own help at every release commit (the commits that changed VERSION), so nothing is
typed by hand: the "#   deploys ..." lines at the top of `deploys` and the x-command lines of lib/x-*.sh.
What the working tree has and no release had yet is listed under the version in VERSION, or "next release"
while VERSION still names a released one. Needs the full git history.

    python3 -I scripts/since.py           # rewrite the two pages
    python3 -I scripts/since.py --check   # exit 1 when they are out of date
"""
import os
import re
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
FLAG = re.compile(r"--[a-z][a-z0-9-]*")


def git(*args):
    return subprocess.run(["git", "-C", ROOT, *args], check=True, capture_output=True, text=True).stdout


def usages(script, extras):
    """{command: set of options} of one state of the CLI."""
    lines = []
    cur = None
    for line in script.split("\n")[1:]:
        if not line.startswith("#"):
            break
        if cur is not None and re.match(r"#     +\[", line):
            cur += " " + re.sub(r"  .*", "", re.sub(r"^# +", "", line))
            continue
        if cur:
            lines.append(cur)
        cur = re.sub(r"  .*", "", line[12:]) if re.match(r"#   deploys [a-z]", line) else None
    if cur:
        lines.append(cur)
    lines += re.findall(r"(?m)^# x-command: [a-z0-9-]+ \| [^|]* \| deploys (.*)$", extras)
    found = {}
    for u in lines:
        name = u.split()[0]
        if re.fullmatch(r"[a-z][a-z0-9-]*", name):
            found.setdefault(name, set()).update(FLAG.findall(u))
    return found


def at_commit(sha):
    files = [f for f in git("ls-tree", "-r", "--name-only", sha, "--", "lib").split("\n")
             if re.fullmatch(r"lib/x-[^/]*\.sh", f)]
    extras = "".join(git("show", f"{sha}:{f}") for f in files)
    return usages(git("show", f"{sha}:deploys"), extras)


def working_tree():
    def read(path):
        with open(os.path.join(ROOT, path), encoding="utf-8") as fh:
            return fh.read()
    lib = sorted(f for f in os.listdir(os.path.join(ROOT, "lib")) if re.fullmatch(r"x-.*\.sh", f))
    return usages(read("deploys"), "".join(read("lib/" + f) for f in lib)), read("VERSION").strip()


def releases():
    """[(version, {command: options})], oldest first."""
    out, seen = [], set()
    for sha in git("log", "--reverse", "--format=%H", "--", "VERSION").split():
        version = git("show", f"{sha}:VERSION").strip()
        if version not in seen:
            seen.add(version)
            out.append((version, at_commit(sha)))
    now, version = working_tree()
    out.append((None if version in seen else version, now))
    return out, now


def history():
    """[(version or None, new commands, new options of older commands)], newest first; only what still exists."""
    states, now = releases()
    have, rows = {}, []
    for version, state in states:
        commands, options = [], []
        for name in sorted(state):
            if name not in now:
                continue
            flags = sorted(state[name] & now[name])
            if name not in have:
                commands.append(name)
                have[name] = set(flags)
                continue
            options += [f"{name} {f}" for f in flags if f not in have[name]]
            have[name].update(flags)
        if commands or options:
            rows.append((version, commands, options))
    return rows[::-1]


TEXT = {
    "en": {
        "file": "docs/VERSIONS.md",
        "head": "# Which version has what\n\nThe pages here describe the newest version. When a command or an option is missing on your machine,\n"
                "`deploys --version` says which version you have; this page says which one added it. To update:\n"
                "[Upgrading](UPGRADING.md). Written by `scripts/since.py` from the CLI's own help, and updated with each release.\n",
        "next": "Next release (not out yet)", "commands": "New commands", "options": "New options",
    },
    "de": {
        "file": "docs/VERSIONS.de.md",
        "head": "# Welche Version was kann\n\nDie Seiten hier beschreiben die neueste Version. Fehlt bei dir ein Befehl oder eine Option, nennt\n"
                "`deploys --version` deine Version; diese Seite nennt die, die ihn gebracht hat. Aktualisieren:\n"
                "[Upgrading](UPGRADING.de.md). Geschrieben von `scripts/since.py` aus der Hilfe der CLI, mit jedem Release erneuert.\n",
        "next": "Nächstes Release (noch nicht erschienen)", "commands": "Neue Befehle", "options": "Neue Optionen",
    },
}


def page(lang, rows):
    t = TEXT[lang]
    out = [t["head"]]
    for version, commands, options in rows:
        out.append(f"\n## {version or t['next']}\n")
        if commands:
            out.append(f"\n**{t['commands']}:** " + ", ".join(f"`deploys {c}`" for c in commands) + "\n")
        if options:
            out.append(f"\n**{t['options']}:** " + ", ".join(f"`{o}`" for o in options) + "\n")
    return "".join(out)


def main():
    if git("rev-parse", "--is-shallow-repository").strip() == "true":
        sys.exit("since.py: this clone has no history (git fetch --unshallow)")
    check = "--check" in sys.argv[1:]
    rows = history()
    stale = []
    for lang, t in TEXT.items():
        path = os.path.join(ROOT, t["file"])
        text = page(lang, rows)
        old = open(path, encoding="utf-8").read() if os.path.exists(path) else ""
        if old != text:
            stale.append(t["file"])
            if not check:
                with open(path, "w", encoding="utf-8") as fh:
                    fh.write(text)
    if check and stale:
        sys.exit(f"since.py: out of date: {', '.join(stale)} (python3 -I scripts/since.py)")
    print(f"since.py: {'ok' if not stale else 'wrote ' + ', '.join(stale)}")


if __name__ == "__main__":
    main()
