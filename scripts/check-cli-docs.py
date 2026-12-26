#!/usr/bin/env python3
"""Checks that docs/CLI.md and `deploys help` name the same commands, and that docs/CLI.de.md has them too. No network.

    python3 -I scripts/check-cli-docs.py [repo-dir]    exits 1 and lists the problems

- every command word in the "Commands:" block of `deploys help` appears as `deploys <word>` in docs/CLI.md
- every `deploys <word>` in a code span of docs/CLI.md is a command of the help, a provider, or a known alias
- every command line `deploys <word> [<subword>]` of docs/CLI.md has a line with the same words in docs/CLI.de.md
- every DEPLOYS_* variable the scripts read is named in some docs page
- the table of docs/providers/README.md has one row per provider with the caps `deploys providers --json` reports
Provider verbs (`deploys vercel list`) are not checked here; tests/contract-json.sh covers them.
"""
import os
import re
import subprocess
import sys

root = os.path.abspath(sys.argv[1] if len(sys.argv) > 1 else os.path.join(os.path.dirname(__file__), ".."))
problems = []

help_text = subprocess.run(["bash", os.path.join(root, "deploys"), "help"], capture_output=True, text=True,
                           env={**os.environ, "DEPLOYS_CONFIG": "/nonexistent"}).stdout
block = help_text.split("Commands:", 1)[-1].split("Exit codes:", 1)[0]
help_cmds = set(re.findall(r"^  deploys ([a-z][a-z0-9-]*)", block, flags=re.M))
help_cmds -= {"p"}
providers = {os.path.basename(f)[:-3] for f in os.listdir(os.path.join(root, "providers")) if f.endswith(".sh")}
# An extra command (lib/x-<name>.sh) needs no line in the help header: `deploys help <name>` and `deploys more` read its
# x-command comment. It counts as a command all the same.
extra_cmds = set()
for f in os.listdir(os.path.join(root, "lib")):
    if f.startswith("x-") and f.endswith(".sh"):
        m = re.search(r"^# x-command: ([a-z][a-z0-9-]*) \|", open(os.path.join(root, "lib", f), encoding="utf-8").read(), flags=re.M)
        if m:
            extra_cmds.add(m.group(1))

if len(help_cmds) < 20:
    problems.append(f"could not read the command list of `deploys help` ({len(help_cmds)} found)")

for rel in ("docs/CLI.md",):
    text = open(os.path.join(root, rel), encoding="utf-8").read()
    mentioned = set(re.findall(r"deploys ([a-z][a-z0-9-]*)", text))
    coded = set(re.findall(r"(?:`|^|\$\(|[|&;] ?)deploys ([a-z][a-z0-9-]*)", text, flags=re.M))
    for c in sorted(help_cmds - mentioned):
        problems.append(f"{rel}: the help lists `deploys {c}`, the page never names it")
    if rel == "docs/CLI.md":
        for c in sorted(coded - help_cmds - extra_cmds - providers - {"help", "exit-codes", "completion", "deploys"}):
            problems.append(f"{rel}: names `deploys {c}`, which is not a command in `deploys help`")

# The German reference has a line for every command line of the English one (also the lib/x-*.sh commands and
# subcommands such as `perf history`, which the help's command block does not list).
def _lines(rel):
    with open(os.path.join(root, rel), encoding="utf-8") as fh:
        return set(re.findall(r"^deploys ([a-z][a-z0-9-]*(?: [a-z][a-z0-9-]*(?![^ \n|]))?)", fh.read(), flags=re.M))

de_lines = _lines("docs/CLI.de.md")
de_words = {c.split()[0] for c in de_lines}
for c in sorted(_lines("docs/CLI.md")):
    if c not in de_lines and not (" " not in c and c in de_words):
        problems.append(f"docs/CLI.de.md: no line for `deploys {c}`, which docs/CLI.md has")

# docs/providers/README.md lists the caps each provider reports (`deploys providers --json`)
try:
    import json
    meta = json.loads(subprocess.run(["bash", os.path.join(root, "deploys"), "providers", "--json"], capture_output=True,
                                     text=True, env={**os.environ, "DEPLOYS_CONFIG": "/nonexistent"}).stdout)
    caps = {m["id"]: m["caps"] for m in meta}
except Exception as e:  # noqa: BLE001
    caps = {}
    problems.append(f"could not read `deploys providers --json`: {e}")
cols = ["off", "sha", "cancel", "rollback", "logs", "preview"]
table = open(os.path.join(root, "docs", "providers", "README.md"), encoding="utf-8").read()
seen = set()
for line in table.splitlines():
    m = re.match(r"\| \[[^\]]+\]\(([a-z0-9-]+)\.md\) \|(.*)\|\s*$", line)
    if not m or m.group(1) not in caps:
        continue
    pid = m.group(1)
    seen.add(pid)
    cells = [c.strip() for c in m.group(2).split("|")]
    if len(cells) != len(cols):
        problems.append(f"docs/providers/README.md: the row of {pid} has {len(cells)} cells, {len(cols)} expected")
        continue
    for col, cell in zip(cols, cells):  # noqa: B905 (lengths compared above; strict= needs Python 3.10)
        want = "yes" if caps[pid].get(col) else "no"
        if cell != want:
            problems.append(f"docs/providers/README.md: {pid} / {col} says {cell}, `deploys providers --json` says {want}")
for pid in sorted(set(caps) - seen):
    problems.append(f"docs/providers/README.md: no row for the provider {pid}")

# every DEPLOYS_* variable the scripts read is in some docs page, except the ones that only pass a value between our own calls
INTERNAL = {"DEPLOYS_OUT_PARTIAL", "DEPLOYS_ASK_SHA", "DEPLOYS_BASE_CONFIG", "DEPLOYS_VERCEL_ENV", "DEPLOYS_WATCH_ROUNDS", "DEPLOYS_LOG_STAMP", "DEPLOYS_DEV_WAIT", "DEPLOYS_DISPATCH_LIMIT_SECS", "DEPLOYS_DISK_BG", "DEPLOYS_PERF_ROUND_SECS", "DEPLOYS_MAC_DRY", "DEPLOYS_NOTIFY_FIXTURE", "DEPLOYS_NOTIFY_LOCAL_DONE", "DEPLOYS_NOTIFY_SH", "DEPLOYS_SYSWATCH_FIXTURE", "DEPLOYS_SYSWATCH_ROOTS", "DEPLOYS_STUCK_FIXTURE", "DEPLOYS_MEMHOG_PS", "DEPLOYS_IDLEARCH_GH", "DEPLOYS_IDLEARCH_PS", "DEPLOYS_LOGINITEMS_FIXTURE", "DEPLOYS_TEST_WEEKDAY", "DEPLOYS_CLAUDE_BROWSER_DIR", "DEPLOYS_CLAUDE_BROWSER_NOAPP", "DEPLOYS_DESKTOP_SESSIONS_MIDNIGHT", "DEPLOYS_WTDEPS_CP", "DEPLOYS_TASKS_LOCK_TRIES", "DEPLOYS_WTDEPS_OS", "DEPLOYS_PRSCHECK_STATUS_LOG", "DEPLOYS_FORCE_REASON", "DEPLOYS_REMOTE_DEV", "DEPLOYS_JOURNAL_NAME", "DEPLOYS_ONLY", "DEPLOYS_ONLY_ID", "DEPLOYS_ONLY_PLATFORM","DEPLOYS_REF", "DEPLOYS_SAVINGS_LIB", "DEPLOYS_SELF", "DEPLOYS_TEAM_LIB",
            "DEPLOYS_LIB", "DEPLOYS_NO_JOURNAL", "DEPLOYS_PAGED", "DEPLOYS_DISK_DEDUPE_OS", "DEPLOYS_DISK_COMPRESS_OS", "DEPLOYS_ETAG_DIR", "DEPLOYS_ROOTS_DIR", "DEPLOYS_PRS_REMOTE", "DEPLOYS_PRS_BRAKE", "DEPLOYS_PRS_PREVIEW", "DEPLOYS_DOCKER_BIN", "DEPLOYS_CALLER", "DEPLOYS_VERCEL_NO_KEYCHAIN",
            # the performance guard's test seams and knobs, described in docs/PERF.md where they matter
            "DEPLOYS_PERF_FIXTURE", "DEPLOYS_PERF_NOW", "DEPLOYS_PERF_NORECORD", "DEPLOYS_PERF_KILL_AFTER", "DEPLOYS_PERF_DB_WAIT",
            "DEPLOYS_PERF_LABEL", "DEPLOYS_PERF_NOTIFY_CMD", "DEPLOYS_PERF_LIB", "DEPLOYS_PERF_MAX_WAIT", "DEPLOYS_PERF_GATE",
            # a test seam of deploys disk and a value handed to jq inside the Netlify provider, not settings
            "DEPLOYS_DISK_FREE_KB", "DEPLOYS_NETLIFY_HOOK",
            # test seams of deploys disk: the process list and the open files a scan reads instead of ps and lsof
            "DEPLOYS_DISK_PS", "DEPLOYS_DISK_LSOF", "DEPLOYS_BG_LIMITED",
            # lib/x-single.sh: off switch, test limit and the marker of the run itself
            "DEPLOYS_SINGLE", "DEPLOYS_SINGLE_KEY", "DEPLOYS_SINGLE_LIMIT",
            # the shared MCP server (integrations/mcp/http.mjs, lib/x-mcp-shared.sh)
            "DEPLOYS_MCP_PORT", "DEPLOYS_MCP_TOKEN_FILE", "DEPLOYS_MCP_WATCH_MS", "DEPLOYS_MCPSHARED_JSON",
            # a test seam of deploys tasks: the saved Claude logins instead of reading the profile folders
            "DEPLOYS_TASKS_LOGINS",
            # a test seam of deploys disk apps trash: launchctl, so a test never unloads a real launch agent
            "DEPLOYS_LAUNCHCTL",
            # test seams of deploys updates (brew and mas) and deploys startup (a folder in place of / for /Library)
            "DEPLOYS_BREW", "DEPLOYS_MAS", "DEPLOYS_STARTUP_ROOT"}
def _read_all(paths):
    out = ""
    for pth in paths:
        with open(pth, encoding="utf-8") as fh:
            out += fh.read()
    return out
_scripts = [os.path.join(root, "deploys")] + [os.path.join(root, d, f) for d in ("lib", "providers")
                                                   for f in sorted(os.listdir(os.path.join(root, d))) if f.endswith(".sh")]
_docs = [os.path.join(root, f) for f in ("README.md", "README-CLI.md")]
for _d in ("docs", os.path.join("docs", "providers")):
    _docs += [os.path.join(root, _d, f) for f in sorted(os.listdir(os.path.join(root, _d)))
              if f.endswith(".md") and f != "ROADMAP.md"]
_doc_text = _read_all(_docs)
for _v in sorted(set(re.findall(r"\b(DEPLOYS_[A-Z0-9_]+)\b", _read_all(_scripts))) - INTERNAL):
    if not re.search(r"\b" + _v + r"\b", _doc_text):
        problems.append(f"{_v} is read by the scripts and named in no docs page (add it to docs/CLI.md, or to INTERNAL in scripts/check-cli-docs.py)")

for line in problems:
    print(line)
print(f"check-cli-docs: {len(problems)} problems")
sys.exit(1 if problems else 0)
