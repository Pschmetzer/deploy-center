---
name: dc-cleanup-proposal
description: Weekly cleanup proposal from deploys sys-watch (proposes only)
---

1. Run `deploys sys-watch --json --top 15`.
2. List the folders in `folders.list` with their size and say which one can be made again by `npm install` or the next build.
3. Write the commands for the human to run as a list in your answer. Do not run them.

Rules for this task: only run the read-only commands named here. Do not delete, stop or kill anything, do not start a
build, a deploy or a rollback, do not change a setting, and do not commit or push. If something needs one of those, say
what and why in your report and leave it to the human.
