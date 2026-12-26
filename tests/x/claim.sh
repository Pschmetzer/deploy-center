#!/bin/bash
# deploys claim (lib/x-claim.sh): "I am on it" for a failure; runs out by itself; outages show it.
. "$(dirname "$0")/lib.sh"
export DEPLOYS_NOW=1800000000
has "nobody yet" "$(cli claim)" "Nobody has claimed"
has "claim" "$(cli claim shop "looking at the build")" "shop is claimed until"
expect "stored for 4 h" "$(jq -c '.shop | [.note, .until - .at]' "$DEPLOYS_CONFIG/claims.json")" '["looking at the build",14400]'
expect "list --json" "$(cli claim list --json | jq -c 'map(.project)')" '["shop"]'
out="$(cli claim shop "rolling back" --for 1h 2>&1)"
has "a second claim says it replaces the first" "$out" "was claimed already (looking at the build)"
expect "and replaces it" "$(jq -r .shop.note "$DEPLOYS_CONFIG/claims.json")" "rolling back"
# outages show the claim next to an open outage
now="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
printf '{"at":"%s","platform":"Vercel","name":"shop","result":"failed","detail":"build"}\n{"at":"%s","platform":"Vercel","name":"blog","result":"failed","detail":"build"}\n' "$now" "$now" > "$DEPLOYS_JOURNAL"
export DEPLOYS_NOW="$(date +%s)"
cli claim shop "on it" >/dev/null
has "outages: the claim" "$(cli outages)" "OPEN since"
has "outages: the note" "$(cli outages)" "claimed: on it"
expect "outages --json" "$(cli outages --json | jq -c '[.outages[] | {name, c:(.claim.note // null)}] | sort_by(.name)')" '[{"name":"blog","c":null},{"name":"shop","c":"on it"}]'
# it runs out by itself
export DEPLOYS_NOW="$((DEPLOYS_NOW + 14401))"
has "after 4 h nobody has it" "$(cli claim)" "Nobody has claimed"
case "$(cli outages)" in *claimed*) fail "outages: a claim that ran out is not shown" "shown" ;; *) ok "outages: a claim that ran out is not shown" ;; esac
cli claim blog "x" >/dev/null
has "done" "$(cli claim --done blog)" "blog is free again"
cli claim --done blog >/dev/null 2>&1; expect "done twice: exit 1" "$?" "1"
cli claim blog >/dev/null 2>&1; expect "no note: exit 2" "$?" "2"
cli claim blog x --for 2d >/dev/null 2>&1; expect "over 24 h: exit 2" "$?" "2"
cli claim "../x" note >/dev/null 2>&1; expect "a path is no project: exit 2" "$?" "2"
# platform:name, as the outage list shows it: accepted like in ci-rerun, a wrong one still refused
crun() { DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e
  all_json() { echo "[{\"platform\":\"Vercel\",\"name\":\"twin\"},{\"platform\":\"Render\",\"name\":\"twin\"}]"; }
  x_claim_main "$@"' _ "$@" 2>&1; }
has "platform:name is a project" "$(crun vercel:twin "on it")" "vercel:twin is claimed"
has "a name no host has is refused" "$(crun netlify:twin "on it")" "No such project"
# another day: the date is said, the same day: the time alone (1800000000 is 2027-01-15 08:00 UTC)
export TZ=UTC DEPLOYS_NOW=1800000000
has "today: the time alone" "$(cli claim shop "x" --for 4h)" "shop is claimed until 12:00"
has "tomorrow: with the date" "$(cli claim shop "x" --for 24h)" "shop is claimed until 2027-01-16 08:00"
has "list: with the date" "$(cli claim)" "(until 2027-01-16 08:00)"
printf '{"at":"2026-01-15T07:00:00Z","platform":"Vercel","name":"shop","result":"failed","detail":"build"}\n' > "$DEPLOYS_JOURNAL"
has "failing: with the date" "$(cli failing)" "(until 2027-01-16 08:00)"
has "handover: with the date" "$(cli handover)" "(until 2027-01-16 08:00)"
has "listed in more" "$(cli more)" "claim"
exit "$fails"
