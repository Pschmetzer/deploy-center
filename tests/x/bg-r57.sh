#!/bin/bash
# Round 57 (docs/IDEEN-57.md): schedule, nightly, price, group, lock and texts of the background commands.
# A stand-in launchctl; no network, nothing is deployed.
. "$(dirname "$0")/lib.sh"
mkdir -p "$tmp/lc"; printf '#!/bin/bash\n# print: the job is not loaded (job_off keeps the file of a job that is still loaded)\n[ "$1" != print ] || exit 113\nexit 0\n' > "$tmp/lc/launchctl"; chmod +x "$tmp/lc/launchctl"; export PATH="$tmp/lc:$PATH"

# schedule: a named daily deploy also turns the interval one off (two jobs would both deploy).
cli schedule every 1h >/dev/null 2>&1
cli schedule daily 03:00 --name night >/dev/null 2>&1
expect "schedule daily --name: the interval deploy is off" "$([ -f "$DEPLOYS_CONFIG/schedule-every.json" ] && echo on || echo off)" "off"
has "schedule status: names the named one" "$(cli schedule status 2>&1)" 'daily "night" at 03:00'
expect "schedule daily --only without a name: a wrong call" "$(cli schedule daily --only >/dev/null 2>&1; echo $?)" 2

# nightly: a damaged settings file is kept, not replaced by the defaults.
printf '{"at":"02:00","skip":["acme/secret-repo"],"review":true,' > "$DEPLOYS_CONFIG/nightly.json"
cp "$DEPLOYS_CONFIG/nightly.json" "$tmp/n.keep"
cli nightly fix on >/dev/null 2>&1; rc=$?
expect "nightly: a damaged file is refused" "$rc" 1
expect "nightly: and left as it was" "$(cmp -s "$tmp/n.keep" "$DEPLOYS_CONFIG/nightly.json" && echo same)" "same"
expect "nightly skip: not a repo is a wrong call" "$(cli nightly skip foo >/dev/null 2>&1; echo $?)" 2

# price: a damaged prices.json is not reported as set.
printf '{"vercelUsd' > "$DEPLOYS_CONFIG/prices.json"
out="$(cli price set vercel 0.02 2>&1)"; rc=$?
expect "price set: a damaged file is an error" "$rc" 1
expect "price set: no success line" "$(grep -c 'costs' <<<"$out")" 0
expect "price set: no temp file left" "$(ls "$DEPLOYS_CONFIG" | grep -c '^prices\.')" 1

# group: a member with a space is one project.
has "group add: a name with a space stays one member" "$(cli group add g "my api" web 2>&1)" "Group g: my api -> web"
out="$(cli group run g 2>&1)"
has "group run: listed as one" "$out" "1. my api"
has "group run: and the next" "$out" "2. web"

[ "$fails" -eq 0 ] && echo "All round 57 tests passed." || { echo "$fails failed"; exit 1; }
