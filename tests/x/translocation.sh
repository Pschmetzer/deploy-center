#!/bin/bash
# No background job from an app that macOS runs out of a temporary AppTranslocation folder.
. "$(dirname "$0")/lib.sh"
fake_launchctl
inst="$tmp/AppTranslocation/1234/d/Resources"; mkdir -p "$inst"
cp -R deploys lib providers "$inst/"
out="$(bash "$inst/deploys" evening schedule on 2>&1)"; rc=$?
expect "refused" "$rc" "1"
has "with the app's sentence" "$out" "Drag Deploy Center to Applications and open it again."
expect "no job file" "$(ls "$tmp/agents")" ""
cli evening schedule on >/dev/null 2>&1; expect "from a normal folder it is installed" "$(ls "$tmp/agents")" "app.deploycenter.evening.plist"
exit "$fails"
