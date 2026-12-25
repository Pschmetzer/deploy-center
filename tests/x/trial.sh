#!/bin/bash
# deploys trial (lib/x-trial.sh): off for a week and back to exactly what was on; a stand-in deploys, no account.
. "$(dirname "$0")/lib.sh"
set +e
cat > "$tmp/self" <<'SH'
#!/bin/bash
case "$*" in
  "list --auto --json") [ -z "${LISTFAIL:-}" ] || exit 1; echo '[{"platform":"vercel","name":"web","auto":true},{"platform":"render","name":"api","auto":true}]' ;;
  *autodeploy-*) echo "$*" >> "$CALLS"; [ "$3" != "${BROKEN:-}" ] ;;
  ledger*) jq -nc --arg d "$(date -u +%F)" '{total:{}, projects:[{platform:"vercel",name:"web",usdPerBuild:0.5,skippedDays:[{day:$d,n:4},{day:"2020-01-01",n:50}]},{platform:"vercel",name:"other",usdPerBuild:1,skippedDays:[{day:$d,n:9}]}]}' ;;
  changed*) echo '[{},{}]' ;;
  "guard status --json") echo "{\"enabled\":${GUARD:-false}}" ;;
esac
SH
chmod +x "$tmp/self"; export CALLS="$tmp/calls"; : > "$CALLS"
run() { DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e; SELF="$1"; shift; x_trial_main "$@"' _ "$tmp/self" "$@" 2>/dev/null; }
N="$DEPLOYS_CONFIG/trial.json"
has "no trial" "$(run)" "No trial runs"
has "start only lists" "$(run start)" "vercel/web"
expect "and changes nothing" "$(wc -c < "$CALLS" | tr -d ' '):$([ -e "$N" ] && echo note)" "0:"
LISTFAIL=1 run start --yes >/dev/null; expect "not every project read: refused" "$?:$([ -e "$N" ] && echo note)" "1:"
DEPLOYS_READONLY=1 run start --yes >/dev/null; expect "observer mode: refused" "$?:$(wc -c < "$CALLS" | tr -d ' ')" 1:0
BROKEN=api run start --days 5 --yes >/dev/null; expect "a project that did not go off: exit 1" "$?" 1
expect "and is not on the list for the way back" "$(jq -c '[.days, .projects]' "$N")" '[5,[{"platform":"vercel","name":"web"}]]'
run start --yes >/dev/null; expect "no second trial over the first" "$?" 1
o="$(run status)"
has "status: the day" "$o" "Day 1 of 5 without auto-deploy (1 project)."
has "status: only its own projects since its first day" "$o" "Builds not run: 4, about \$2 (estimate)"
has "status: what waits" "$o" "Waiting to go live: 2"
jq '.startedAt -= 6 * 86400' "$N" > "$N.t" && mv "$N.t" "$N"; has "status: over" "$(run status)" "The trial of 5 days is over."
: > "$CALLS"; has "end only lists" "$(run end)" "Do it: deploys trial end --yes"; expect "and switches nothing" "$(wc -c < "$CALLS" | tr -d ' ')" 0
BROKEN=web run end --yes >/dev/null; expect "what did not come back stays on the list" "$?:$(jq -c '.projects | length' "$N")" 1:1
has "end: the guard is named, not touched" "$(GUARD=true run end --yes)" "The guard is on"
expect "end: exactly what was on, and the note is gone" "$(tail -n 1 "$CALLS"):$([ -e "$N" ] && echo note)" "vercel autodeploy-on web:"
echo '{broken' > "$N"; run end --yes >/dev/null; expect "a damaged note is kept" "$?:$(cat "$N")" "1:{broken"
rm "$N"; run start --yes >/dev/null; run keep >/dev/null; expect "keep: the note goes, nothing is turned on" "$([ -e "$N" ] && echo note):$(tail -n 1 "$CALLS")" ":render autodeploy-off api"
[ "$fails" = 0 ]
