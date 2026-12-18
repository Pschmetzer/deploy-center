---
name: dc-daily-report
description: End-of-day report of deploys (read-only)
---

1. Run `deploys evening` and `deploys sys-watch --no-folders`.
2. Summarise in a short list: merged, live, failed, still open, and the state of the computer. Name anything that needs a human decision.

Rules for this task: only run the read-only commands named here. Do not delete, stop or kill anything, do not start a
build, a deploy or a rollback, do not change a setting, and do not commit or push. If something needs one of those, say
what and why in your report and leave it to the human.
