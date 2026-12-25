#!/bin/bash
# Keeps the big files from growing without anyone noticing: `deploys` and the Swift files have a line ceiling.
# Raise a ceiling on purpose (in the same PR, with a reason) or, better, move code out into lib/ or a new file.
set -euo pipefail
cd "$(dirname "$0")/.."
max_script=4084   # deploys (3906 lines after the merge: the body of `deploy` is in lib/cmd-deploy.sh, with its --yes check; the ceiling stays at main's 4084: autofix, scan, guard and the security check moved to lib/, their shared helpers stayed; main's 5282 before the move: +3 for `github host` and +5 net for DEPLOYS_PROFILE, the approval skip and the export --check help of the backlog bundle; 5235: +31 for `journal head`, `verify --expect`, `--plain`, `--fields` and the bash keyEnv reader; 5194: +6 for `guard report`, `autofix never` and `autofix groups`; 5131: +25 for `metrics`, `list` and `logs --errors`; 5054: lines main gained while CI was off; +1 to +110 for the help and dispatch lines of many commands (round 33, cli-kern, cli-lib, round 13) and the helpers moved to lib/; 4800 until round 12 part B; 4650 after the window and self-update fixes, 4900 by the additions listed above, 4960 for round 33 welle2; raise it only with a reason, or move more to lib/)
max_lib=878       # each lib/*.sh and providers/*.sh (878: lib/team.sh, as it stands on main; 866: lib/team.sh, 862 on main plus changeClasses; 831: lib/desktopsessions.sh)
max_swift=2553    # each app/*.swift (2553: SessionControl.swift, as it stands on main; 2529: +1 for the hint line of a search that matches only on a switched-off platform, the rest lives in ListExtras.swift; 2528: MainWindow.swift gained the ControlRoom line, stage 1 of the control room; the tile code lives in ControlRoom.swift)
# The iPhone app, the shared code and the widgets: a ceiling at today's longest file, so none grows unnoticed.
max_ios=1154      # each ios/App/*.swift (PhoneStore.swift is the longest, 1154 as it stands on main)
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
