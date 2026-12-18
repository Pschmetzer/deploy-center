---
name: dc-nightly-check
description: Nightly look at the computer and the Claude sessions (read-only)
---

1. Run `deploys sys-watch --json` and `deploys stuck-checks --json`.
2. Run `deploys notify check` (it sends a notice once per finding).
3. Report in five lines: the status (ok, warn, crit), the disk and memory figures, runs that are stuck (pid, tool, minutes), and the first suggestion of sys-watch. Do not run any suggestion.

Rules for this task: only run the read-only commands named here. Do not delete, stop or kill anything, do not start a
build, a deploy or a rollback, do not change a setting, and do not commit or push. If something needs one of those, say
what and why in your report and leave it to the human.
