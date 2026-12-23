---
description: What the builds cost so far this month, where the month ends, and what the next deploy of the waiting projects would cost (deploys forecast, deploys plan). Read-only, estimates.
disable-model-invocation: true
allowed-tools: Bash(deploys forecast *) Bash(deploys plan *)
---

Both commands are read-only:

1. `deploys forecast --json`: cost so far this month, the projection to month end, and the budget if one is set.
   Exit code 1 means over budget, not a failure.
2. `deploys plan --json`: what deploying everything that waits would start, with a price per project.

Answer with the month so far and the projection, then one line per project the next deploy would start,
with its price, then the sum. Say that these are estimates. If a number is missing, say it is not known.

Do not deploy anything and do not set or change a budget.
