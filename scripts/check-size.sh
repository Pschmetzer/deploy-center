#!/bin/bash
# Keeps the big files from growing without anyone noticing: `deploys` and the Swift files have a line ceiling.
# Raise a ceiling on purpose (in the same PR, with a reason) or, better, move code out into lib/ or a new file.
set -euo pipefail
cd "$(dirname "$0")/.."
max_script=5235   # deploys (5235: +31 for `journal head` and `verify --expect`, `--plain` and `--fields` (the helpers are in lib/insights.sh) and the bash keyEnv reader, +10 main was already over while CI was off; 5194: main was already at 5188 while CI was off, +6 for the help and dispatch lines of `guard report`, `autofix never` and `autofix groups`, the rest is in lib/guardreport.sh and lib/autofixcfg.sh; 5131: +25 for the per-platform lines of `metrics`, the filters of `list` and `logs --errors`; 5106: +1 for the help line of `video`; 5105: +1 for the help line of `logins`; 5104: +50 for lines main gained while CI was off; 5054: lines main gained while CI was off; +19 over the earlier ceiling; +1 for the help line of `recurring` and +1 for the autofix line that adds an earlier fix of the same error to the hand-over; +1 for the help line of `worklog`; +1 for the help line of `state` and +1 for the autofix line that writes a merged fix into the project memory; +11 for lines main gained while CI was off (guard: autodeploy allow forever and after); +1 for `sim`; +2 for lines main gained while CI was off; +20 for lines main gained while CI was off; +2 for `where --support` and its usage check; +1 net for the dispatch lines of `vercel promote` and `vercel unpause`; +1 for the explain line of a monorepo project its commits leave alone (the rest is in lib/risk.sh); +2 for the help lines of `details` and `github-budget`, so `--help` answers for every command; +60 for round 33 welle2: now, --why, --only-green-risk, --ref, prs-usage and their help lines; +110 for the fixes of ideas round 33, cli-kern and cli-lib; +45 for the help lines of ideas round 33 (window next, list and log filters, more); +10 for lines main gained over the limit while CI was off; +1 for the help line of `shortcuts`; +2 for the help lines of `merges` and `shipped`, +2 for the PR list a start writes to the journal; +1 for the help line of `report`; +35 for the help lines of claude/dazzling-mccarthy-t1rkph after merging main; +3 for the help lines of claude/disk-history after merging main; +2 for one autofix session per project at a time; +1 for the dry-run line of `rollback`; +1 for the help line of `limit`; +1 for the help line of `owners`; +1 for the help line of `team-budget`; +1 for the help line of `tips`; +1 for the help line of `zones`; +1 for the help line of `deploy-at`; +1 for the help line of `snooze`; +1 for `journal-check`; +1 for `ack`; +1 for `failing`; +1 for `pairs`; +1 for `bursts`; +1 for `by-platform`; +1 for `after-hours`; +1 for `buildtimes`; +1 for `overdue`; +1 for `slo`; +1 for `besttime`; +1 for `flaky`; +1 for `handover`; +1 for `trend`; +1 for `heatmap`; +2 for `journal backup`: its help line and its case line; +1 for the help line of `claim`; +1 for the help line of `oncall`; +2 for `window test`: its help line and its dispatch line; +1 for the help line of `agenda`; +2 for the help lines of `slowbuilds` and `settings`; +1 for `compare`; +1 for the help line of `desktop-sessions`; +1 for the help line of `repos`, round 13; 4800 until round 12 part B; watch, verify, completion, the risk rules and hook_run moved to lib/). It was raised to 4650 after the window and self-update fixes (main was at 4605), then step by step to 4900 by the additions listed above, and to 4960 for round 33 welle2; raise it only with a reason, or move more to lib/
max_lib=858       # each lib/*.sh and providers/*.sh (858: providers/vercel.sh grew to it while CI was off; 831: lib/desktopsessions.sh)
max_swift=2529    # each app/*.swift (2529: +1 for the hint line of a search that matches only on a switched-off platform, the rest lives in ListExtras.swift; 2528: MainWindow.swift gained the ControlRoom line, stage 1 of the control room; the tile code lives in ControlRoom.swift)
# The iPhone app, the shared code and the widgets: a ceiling at today's longest file, so none grows unnoticed.
max_ios=1150      # each ios/App/*.swift (PhoneStore.swift is the longest)
max_shared=360    # each shared/*.swift
max_widgets=260   # each widgets/*.swift
bad=0
check() { # file limit
  local n; n=$(wc -l < "$1")
  if [ "$n" -gt "$2" ]; then echo "check-size: $1 has $n lines (limit $2)" >&2; bad=1; fi
}
check deploys "$max_script"
for f in lib/*.sh providers/*.sh; do check "$f" "$max_lib"; done
for f in app/*.swift; do check "$f" "$max_swift"; done
for f in ios/App/*.swift; do [ -e "$f" ] && check "$f" "$max_ios"; done
for f in shared/*.swift; do [ -e "$f" ] && check "$f" "$max_shared"; done
for f in widgets/*.swift; do [ -e "$f" ] && check "$f" "$max_widgets"; done
[ "$bad" = 0 ] && echo "check-size: ok"
exit "$bad"
