#!/bin/bash
# deploys since (lib/x-since.sh): what happened since the last look, from a made-up journal; the mark moves unless --peek.
. "$(dirname "$0")/lib.sh"
set +e
now=1790000000; h=3600
export DEPLOYS_NOW=$now
at() { date -u -d "@$1" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -r "$1" +%Y-%m-%dT%H:%M:%SZ; }
ln() { printf '{"at":"%s","platform":"%s","name":"%s","result":"%s","detail":"x"}\n' "$(at "$1")" "$2" "$3" "$4"; }
{ ln $((now - 30*h)) Vercel old live
  ln $((now - 20*h)) Vercel web live; ln $((now - 10*h)) Render api failed; ln $((now - 9*h)) Vercel web rollback
  ln $((now - 8*h)) cli api note; ln $((now - 1*h)) cli disk live;ln $((now - 2*h)) Vercel shop live; ln $((now + 5*h)) Vercel future live; } > "$DEPLOYS_JOURNAL"
j="$(cli since --peek --json)"
expect "the first look: the last 24 hours" "$(jq -c '[.hours, .lines]' <<<"$j")" "[24,5]"
expect "the counts" "$(jq -c '[.live, .failed, .rollbacks, .notes]' <<<"$j")" "[2,1,1,1]"
expect "the projects" "$(jq -c '[.deployed, .failedProjects, .rolledBack]' <<<"$j")" '[["shop","web"],["api"],["web"]]'
expect "what fails now" "$(jq -c .failingNow <<<"$j")" '["Render/api"]'
[ ! -e "$DEPLOYS_CONFIG/since-mark" ] && ok "--peek leaves the mark alone" || fail "--peek" "a mark was written"
o="$(cli since)"
has "text: the deploys" "$o" "2 deploy(s) went live: shop, web"
has "text: the failure" "$o" "1 failed: api"
has "text: fails now" "$o" "Fails now: Render/api"
expect "the mark moved to now" "$(cat "$DEPLOYS_CONFIG/since-mark")" "$now"
export DEPLOYS_NOW=$((now + 3*h))
j="$(cli since --json)"
expect "the next look starts at the mark" "$(jq -c '[.hours, .lines]' <<<"$j")" "[3,0]"
has "nothing happened" "$(DEPLOYS_NOW=$((now + 4*h)) bash ./deploys since)" "nothing happened"
expect "--hours looks back that far" "$(cli since --hours 12 --json | jq -c '[.hours, .live, .failed]')" "[12,1,0]"
expect "--hours leaves the mark" "$(cat "$DEPLOYS_CONFIG/since-mark")" "$((now + 4*h))"
echo $((now + 999*h)) > "$DEPLOYS_CONFIG/since-mark"
expect "a mark in the future counts as none" "$(cli since --peek --json | jq .hours)" "24"
cli since --hours x >/dev/null 2>&1; expect "--hours must be a number" "$?" "2"
cli since --bogus >/dev/null 2>&1; expect "an unknown option: usage" "$?" "2"
# a start from a terminal counts, unless a later line says how it ended; disk upkeep is no deploy
export DEPLOYS_NOW=$now
st() { printf '{"at":"%s","platform":"%s","name":"%s","result":"%s","detail":"%s"}\n' "$(at "$1")" "$2" "$3" "$4" "$5"; }
{ st $((now - 3*h)) vercel web other "Started from the terminal"; st $((now - 2*h)) Vercel web live ""
  st $((now - 2*h)) render api other "Started by deploy-changed from the terminal"
  st $((now - h)) cli disk live "Freed 2 GB"; } > "$DEPLOYS_JOURNAL"
expect "live once, the other one started, no upkeep" "$(cli since --peek --json | jq -c '[.live, .started, .startedProjects, .deployed]')" '[1,1,["api"],["web"]]'
has "text: started" "$(cli since --peek)" "1 deploy(s) started, no outcome in the journal: api"
has "more lists it" "$(cli more)" "since"
exit "$fails"
