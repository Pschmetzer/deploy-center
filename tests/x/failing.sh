#!/bin/bash
# deploys failing (lib/x-failing.sh): made-up journal, fixed clock through the functions.
. "$(dirname "$0")/lib.sh"
DEPLOYS_LIB=1 . ./deploys 2>/dev/null; set +e
now=1790000000; h=3600
at() { date -u -d "@$1" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -r "$1" +%Y-%m-%dT%H:%M:%SZ; }
ln() { printf '{"at":"%s","platform":"%s","name":"%s","result":"%s","detail":"%s"}\n' "$(at "$1")" "$2" "$3" "$4" "${5:-x}"; }
j="$(
  ln $((now - 30*h)) vercel web live; ln $((now - 6*h)) vercel web failed "build error"
  ln $((now - 5*h)) render api failed; ln $((now - 4*h)) render api live
  ln $((now - 72*h)) vercel docs failed "old"; ln $((now - 2*h)) vercel docs rollback   # a rollback is no start
  ln $((now - 1*h)) cli web note "looking at it"
  ln $((now + 9*h)) render api failed "from the future"                                 # later than now: left out
)"
o="$(failing_from "$now" <<<"$j")"
expect "web and docs fail, newest first; api recovered" "$(jq -c '[.projects[].project]' <<<"$o")" '["vercel/web","vercel/docs"]'
expect "since and reason" "$(jq -c '.projects[0] | [.sinceHours, .detail, .name]' <<<"$o")" '[6,"build error","web"]'
txt="$(failing_print <<<"$o")"
has "text: count" "$txt" "2 project(s) fail now:"
has "text: days" "$txt" "vercel/docs  for 3 days  (old)"
has "text: nothing" "$(failing_from "$now" </dev/null | failing_print)" "Nothing fails"
cli failing >/dev/null 2>&1; expect "cli: an empty journal exits 0" "$?" "0"
cli failing --bad >/dev/null 2>&1; expect "cli: unknown option, usage" "$?" "2"
echo "$j" > "$DEPLOYS_JOURNAL"
cli failing >/dev/null 2>&1; expect "cli: a failing project exits 1" "$?" "1"
expect "cli: --json" "$(cli failing --json | jq -c '.failing')" "3"
# A project its host no longer has (names.json: the newest list read) is left out and named; --all shows it. A platform
# that was never read leaves its projects in.
printf '[{"name":"web","platform":"vercel","id":"p1"},{"name":"api","platform":"netlify","id":"n1"}]' > "$DEPLOYS_CONFIG/names.json"
expect "gone at the host: left out" "$(cli failing --json | jq -c '[.failing, .gone]')" '[2,["vercel/docs"]]'
has "text: names it" "$(cli failing)" "no longer at their host: vercel/docs"
expect "--all: still there" "$(cli failing --all --json | jq -c '[.failing, .gone]')" '[3,null]'
echo 'broken' > "$DEPLOYS_CONFIG/names.json"; expect "names.json unreadable: all stay" "$(cli failing --json | jq -c .failing)" "3"
rm -f "$DEPLOYS_CONFIG/names.json"
# owners and on call (IDEEN-21-cli-b #2)
expect "no owners, nobody on call: null" "$(cli failing --json | jq -c '[(.projects | map(.owner) | unique), .onCall]')" '[[null],null]'
printf '{"owners":{"web":"team-web"}}' > "$DEPLOYS_CONFIG/owners.json"
printf '{"oncall":[{"from":"2020-01-01","name":"sam"}]}' > "$DEPLOYS_CONFIG/oncall.json"
j2="$(cli failing --json)"
expect "the owner of web" "$(jq -r '.projects[] | select(.name == "web") | .owner' <<<"$j2")" "team-web"
expect "on call today" "$(jq -r .onCall <<<"$j2")" "sam"
t2="$(cli failing)"
has "text: owner" "$t2" "owner: team-web"
has "text: on call" "$t2" "On call today: sam"
# A stand-in for today (deploys deputies) is named with the owner; one that ended is not.
printf '{"deputies":{"team-web":{"deputy":"kim","until":"2099-01-01"}}}' > "$DEPLOYS_CONFIG/deputies.json"
expect "the stand-in of web's owner" "$(cli failing --json | jq -r '.projects[] | select(.name == "web") | .deputy')" "kim"
has "text: whom to ask instead" "$(cli failing)" "owner: team-web (away: ask kim)"
has "owners lists the stand-in" "$(cli owners)" "team-web (away: kim)"
printf '{"deputies":{"team-web":{"deputy":"kim","until":"2000-01-01"}}}' > "$DEPLOYS_CONFIG/deputies.json"
expect "an ended stand-in is not named" "$(cli failing --json | jq -r '.projects[] | select(.name == "web") | .deputy')" "null"
rm -f "$DEPLOYS_CONFIG/owners.json" "$DEPLOYS_CONFIG/oncall.json" "$DEPLOYS_CONFIG/deputies.json"
has "more lists it" "$(cli more)" "failing"
exit "$fails"
