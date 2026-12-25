#!/bin/bash
# deploys handover (lib/x-handover.sh): made-up journal, fixed clock, a made-up deploy window.
. "$(dirname "$0")/lib.sh"
DEPLOYS_LIB=1 . ./deploys 2>/dev/null; set +e
now=1790000000; h=3600
at() { date -u -d "@$1" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -r "$1" +%Y-%m-%dT%H:%M:%SZ; }
ln() { printf '{"at":"%s","platform":"%s","name":"%s","result":"%s","detail":"%s"}\n' "$(at "$1")" "$2" "$3" "$4" "$5"; }
j="$(
  ln $((now - 20*h)) vercel web live "Started"
  ln $((now - 6*h)) vercel web failed "build error"
  ln $((now - 5*h)) render api failed "oops"
  ln $((now - 4*h)) render api live "ok"
  ln $((now - 3*h)) cli web note "waiting for the schema fix"
  ln $((now - 90*h)) vercel old failed "far back"
  ln $((now - 2*h)) vercel web rollback "not a start"
)"
w='{"configured":true,"denied":true,"reason":"Friday","next":{"at":"sat 00:00 2026-09-26","closes":false,"reason":null}}'
o="$(handover_from "$now" 24 "$w" <<<"$j")"
expect "web and old still fail, newest first (api recovered)" "$(jq -c '[.open[].project]' <<<"$o")" '["vercel/web","vercel/old"]'
expect "counts of the period" "$(jq -c '[.deploys,.failures]' <<<"$o")" "[2,2]"
expect "the note, with its project" "$(jq -r '.notes[0] | .project + ": " + .text' <<<"$o")" "web: waiting for the schema fix"
expect "window closed" "$(jq -c '.window | [.closed, .reason]' <<<"$o")" '[true,"Friday"]'
txt="$(handover_print <<<"$o")"
has "text: failing" "$txt" "vercel/web  since"
has "text: window and when it opens" "$txt" "Deploy window: CLOSED now (Friday); opens sat 00:00 2026-09-26"
pj="$(
  ln $((now - 9*h)) github "acme/shop#7" failed "merge conflict"
  ln $((now - 8*h)) github "acme/shop#7" merged "merged on the second try"
  ln $((now - 7*h)) vercel parked failed "left alone"
)"
expect "a merge that worked later is not failing" "$(handover_from "$now" 24 "$w" <<<"$pj" | jq -c '[.open[].project]')" '["vercel/parked"]'
ignored_list() { echo '["parked"]'; }
expect "an ignored project is not listed" "$(handover_from "$now" 24 "$w" <<<"$pj" | jq -c '[.open[].project]')" '[]'
unset -f ignored_list
expect "empty journal" "$(handover_from "$now" 24 '{}' </dev/null | handover_print | sed -n 2p)" "  Failing now: nothing"
has "no window set" "$(handover_from "$now" 24 '{}' </dev/null | handover_print)" "Deploy window: none set"
# the next change of the window: only the start and end of each rule are asked
wf="$tmp/w.json"
printf '%s' '{"deny":[{"days":["fri"],"from":"15:00","reason":"Friday"},{"days":["mon"],"from":"22:00","to":"06:00","reason":"night"}]}' > "$wf"
expect "next: Friday afternoon closes" "$(handover_next "$wf" "fri 08:49 2026-12-11")" '{"at":"fri 15:00 2026-12-11","closes":true,"reason":"Friday"}'
expect "next: inside it, it opens at midnight" "$(handover_next "$wf" "fri 16:00 2026-12-11" | jq -c '[.at, .closes]')" '["sat 00:00 2026-12-12",false]'
expect "next: over midnight, Monday night" "$(handover_next "$wf" "sat 10:00 2026-12-12" | jq -r .at)" "mon 22:00 2026-12-14"
expect "next: the night ends Tuesday 06:00" "$(handover_next "$wf" "tue 01:00 2026-12-15" | jq -c '[.at, .closes]')" '["tue 06:00 2026-12-15",false]'
printf '%s' '{"deny":[]}' > "$wf"
expect "next: no rule, no change" "$(handover_next "$wf" "fri 08:49 2026-12-11")" "null"
# the command
cli handover --hours 0 >/dev/null 2>&1; expect "cli: --hours 0 refused" "$?" "2"
cli handover --hours 99999999999999999999 >/dev/null 2>&1; expect "cli: a huge --hours refused" "$?" "2"
cli handover --bad >/dev/null 2>&1; expect "cli: unknown option, usage" "$?" "2"
has "cli: runs on an empty journal" "$(cli handover)" "Deploy window: none set"
expect "cli: json" "$(cli handover --json | jq -c '.open')" "[]"
printf '%s' '{"deny":[{"days":["fri"],"from":"15:00","reason":"Friday"}]}' > "$DEPLOYS_CONFIG/window.json"
has "cli: the window and the next change" "$(DEPLOYS_NOW="fri 16:00 2026-12-11" cli handover)" "CLOSED now (Friday); opens sat 00:00 2026-12-12"
has "cli: open, closes" "$(DEPLOYS_NOW="thu 16:00 2026-12-10" cli handover)" "open; closes fri 15:00 2026-12-11 (Friday)"
# the budget bridge (IDEEN-16 #27): a line when the month's forecast is near or over the budget
b='{"warning":"near","spentUsd":40,"projectedUsd":45,"limitUsd":50}'
has "text: budget near" "$(handover_from "$now" 24 '{}' </dev/null | jq -c --argjson b "$b" '. + {budget:$b}' | handover_print)" "Budget: near the end: the month ends at about \$45 of the \$50 budget, \$40 spent"
case "$(handover_from "$now" 24 '{}' </dev/null | jq -c '. + {budget:{warning:null}}' | handover_print)" in *Budget*) fail "no warning: no budget line" "shown" ;; *) ok "no warning: no budget line" ;; esac
expect "no budget file: null" "$(BUDGET="$tmp/none.json" handover_budget "$(date +%s)" /dev/null)" "null"
printf '{"monthlyUsd":50}' > "$tmp/b.json"
expect "lib/plan.sh is loaded on demand" "$(BUDGET=none handover_budget "$(date +%s)" /dev/null >/dev/null; ( handover_budget 0 /dev/null >/dev/null; declare -F budget_limit ))" "budget_limit"
load_savings
budget_spent() { echo '{"spentUsd":45}'; }
d="$(date -u +%d)"; d=$((10#$d))
expect "spent 45 of 50: near or over by the end of the month" "$(BUDGET="$tmp/b.json" handover_budget "$(date +%s)" /dev/null | jq -r '.warning // "none"' | grep -cE '^(near|over)$')" "1"
budget_spent() { echo '{"spentUsd":null}'; }
expect "spend unknown: null" "$(BUDGET="$tmp/b.json" handover_budget "$(date +%s)" /dev/null)" "null"
unset -f budget_spent
cp "$tmp/b.json" "$DEPLOYS_CONFIG/budget.json"
expect "cli --json: no billing here, budget null" "$(cli handover --json | jq -c .budget)" "null"
expect "cli --no-budget" "$(cli handover --no-budget --json | jq -c .budget)" "null"
cli handover --nope >/dev/null 2>&1; expect "unknown option: exit 2" "$?" "2"
# held back now (IDEEN-21-cli-b #1): a lock, a snooze, a project closed by its limit
rm -f "$DEPLOYS_CONFIG/window.json" "$DEPLOYS_CONFIG/budget.json"
expect "nothing held: an empty list" "$(cli handover --no-budget --json | jq -c .held)" "[]"
case "$(cli handover --no-budget)" in *"Held back"*) fail "nothing held: no line" "shown" ;; *) ok "nothing held: no line" ;; esac
printf '{"web":{"reason":"migration running","at":"2026-12-11T08:00:00Z","by":"x"}}' > "$DEPLOYS_CONFIG/project-locks.json"
printf '{"blog":%s,"old":1000}' "$(( $(date +%s) + 7200 ))" > "$DEPLOYS_CONFIG/snoozed.json"
printf '{"api":{"max":1,"per":"h"}}' > "$DEPLOYS_CONFIG/limits.json"
printf '{"at":"%s","platform":"Render","name":"api","result":"other","detail":"Started from the terminal"}\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" > "$DEPLOYS_JOURNAL"
h="$(cli handover --no-budget --json)"
expect "held: lock, snooze, limit; a snooze that is over is not" "$(jq -c '.held | map([.project, .kind])' <<<"$h")" '[["api","limit"],["blog","snooze"],["web","lock"]]'
expect "the lock's reason" "$(jq -r '.held[] | select(.kind == "lock") | .why' <<<"$h")" "migration running"
txt="$(cli handover --no-budget)"
has "text: held back" "$txt" "Held back:"
has "text: the lock" "$txt" "web  lock: migration running"
has "text: the limit" "$txt" "api  limit: api had 1 production start(s) in the last hour"
has "text: the snooze with its end" "$txt" "blog  snooze (until "
printf '{"*":{"max":1,"per":"h"}}' > "$DEPLOYS_CONFIG/limits.json"
expect "a limit for all projects is one entry, not a file name" "$(cli handover --no-budget --json | jq -c '[.held[] | select(.kind == "limit") | .project]')" '["*"]'
rm -f "$DEPLOYS_CONFIG/project-locks.json" "$DEPLOYS_CONFIG/snoozed.json" "$DEPLOYS_CONFIG/limits.json"
has "more lists it" "$(cli more)" "handover"
exit "$fails"
