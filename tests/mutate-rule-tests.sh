#!/bin/bash
# Mutation test of the "waiting" rule of `deploys` (CHANGED_RULE): each mutant (one condition dropped or one comparison turned
# around, in a copy of the rule text) must make at least one case of tests/fixtures/changed-rule/cases.json disagree. A mutant that
# no case notices means a case is missing. The Swift rule has the same for itself in ios/Tests/mutate.sh. No third-party tool: jq.
#   tests/mutate-rule-tests.sh
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
cases=tests/fixtures/changed-rule/cases.json
fails=0
rule="$(DEPLOYS_LIB=1 DEPLOYS_CONFIG="$(mktemp -d)" bash -c '. ./deploys >/dev/null 2>&1; printf "%s" "$CHANGED_RULE"')"
[ -n "$rule" ] || { echo "FAIL CHANGED_RULE not found in deploys"; exit 1; }
# The shared cases (also run by the iPhone app's rule), and cases only the script's rule has: a root that was not touched, the time of
# what is live against the time of the newest attempt, a queued build, and a head SHA with nothing live whose times say "not newer".
extra='[
  {"name": "script only: the app root was not touched", "deployable": true, "liveSha": "a", "headSha": "b", "rootUntouched": true, "want": false},
  {"name": "script only: head newer than what is live, though a later attempt failed", "deployable": true, "liveAt": 100, "lastAt": 300, "headAt": 200, "want": true},
  {"name": "script only: queued is building", "deployable": true, "phase": "queued", "liveSha": "a", "headSha": "b", "want": false},
  {"name": "script only: a head SHA, nothing live, the head is not newer", "deployable": true, "headSha": "b", "liveAt": 200, "headAt": 100, "want": false}
]'
all="$(jq -s '.[0] + .[1]' "$cases" <(printf '%s' "$extra"))"
input="$(printf '%s' "$all" | jq '[.[] | {deployable, paused, fetchError, compareStatus, rootUntouched, lastSha: .liveSha, headSha, headAt, liveAt,
                lastAt: (.lastAt // .liveAt), phase: (.phase // (if .building then "building" else "ready" end))}]')"
want="$(printf '%s' "$all" | jq -c '[.[] | .want]')"
run() { printf '%s' "$input" | jq -c "$1 | map(.changed)" 2>/dev/null; }
[ "$(run "$rule")" = "$want" ] && echo "ok   the unchanged rule passes every case" || { echo "FAIL the unchanged rule does not pass its own cases"; echo "$(run "$rule")"; echo "$want"; exit 1; }

# mutant <text in the rule> <replacement>: literal text, first occurrence
mutant() {
  local mut
  mut="$(FROM="$1" TO="$2" perl -0pe 's/\Q$ENV{FROM}\E/$ENV{TO}/' <<<"$rule")"
  if [ "$mut" = "$rule" ]; then echo "FAIL not found in the rule: $1"; fails=$((fails + 1)); return; fi
  if [ "$(run "$mut")" = "$want" ]; then echo "FAIL survived (no case notices): $1 -> $2"; fails=$((fails + 1)); else echo "ok   killed: $1 -> $2"; fi
}
mutant '(.deployable // false) and' ''
mutant '((.paused // false) | not)' 'true'
mutant '(.headSha != null or .headAt != null)' '(.headSha != null)'
mutant '(.headSha != null or .headAt != null)' '(.headAt != null)'
mutant '(.building | not)' 'true'
mutant '(.fetchError == null)' 'true'
mutant '((.rootUntouched // false) | not)' 'true'
mutant '(.compareStatus != "behind")' 'true'
mutant '.lastSha != .headSha' '.lastSha == .headSha'
mutant '(.headAt // 0) > (.liveAt // .lastAt // 0)' '(.headAt // 0) >= (.liveAt // .lastAt // 0)'
mutant '(.liveAt // .lastAt // 0)' '(.lastAt // 0)'
mutant '.phase == "queued" or .phase == "building"' '.phase == "building"'
mutant 'if .lastSha and .headSha' 'if .headSha'
[ "$fails" = 0 ] && echo "All mutants of the waiting rule were killed." || { echo "$fails failed."; exit 1; }
