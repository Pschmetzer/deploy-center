#!/bin/bash
# "freeze": {"holidays": "DE-BY"} of deploy-center.json (lib/x-holidays.sh HOLIDAY_FREEZE_JQ, lib/team.sh): the days of
# ios/Tests/fixtures/team/holiday-freeze-cases.json (the iPhone app is checked with the same), and the team file.
. "$(dirname "$0")/lib.sh"
fix=ios/Tests/fixtures/team/holiday-freeze-cases.json
. lib/x-holidays.sh
while IFS= read -r c; do
  expect "holiday freeze: $(jq -r .name <<<"$c")" \
    "$(jq -c "$HOLIDAYS_JQ$HOLIDAY_FREEZE_JQ"'. as $c | [{holidays, reason, tz:"UTC"} | with_entries(select(.value != null)) | holiday_freeze($c.first; $c.last) | [.from, .to, .reason]]' <<<"$c")" \
    "$(jq -c .want <<<"$c")"
done < <(jq -c '.cases[]' "$fix")
while IFS= read -r code; do
  expect "holiday freeze: [$code] closes for good" \
    "$(jq -nc --arg h "$code" "$HOLIDAYS_JQ$HOLIDAY_FREEZE_JQ"'{holidays:$h} | holiday_freeze("2027-01-01"; "2027-12-31") | [has("from"), has("to"), (.reason | startswith("holidays not understood"))]')" \
    '[false,false,true]'
done < <(jq -r '.refused[]' "$fix")

export DEPLOYS_NOW="sat 10:00 2026-12-26" DEPLOYS_NO_GITHUB=1
mkdir -p "$DEPLOYS_CONFIG/team-cache"
printf 'acme/shop\n' > "$DEPLOYS_CONFIG/team-repos"
cache="$(DEPLOYS_LIB=1 bash -c '. ./deploys; cache_name acme/shop' 2>/dev/null)"
file() { jq -nc --argjson c "$1" '{repo:"acme/shop", path:"deploy-center.json", fetchedAt:4102444800, config:$c}' > "$DEPLOYS_CONFIG/team-cache/$cache.json"; }
denied() { bash -c 'DEPLOYS_LIB=1 . ./deploys; set +e; team_window_denied web'; }
file '{"freeze":{"holidays":"DE-BY","tz":"UTC"},"projects":{"web":{}}}'
has "holiday freeze: closed on the 26th, with both days" "$(denied)" 'the shared deploy freeze "Christmas Day, St Stephen'"'"'s Day" (until 2026-12-26 UTC'
expect "holiday freeze: open on the 27th" "$(DEPLOYS_NOW="sun 10:00 2026-12-27" denied)" ""
file '{"freeze":{"holidays":"DE-XX"},"projects":{"web":{}}}'
has "holiday freeze: an unknown state closes" "$(denied)" "holidays not understood: DE-XX"

v() { printf '%s' "$1" > "$tmp/deploy-center.json"; cli team validate "$tmp/deploy-center.json" 2>&1; }
has "validate: holidays is a freeze" "$(v '{"freeze":{"holidays":"DE-NW","reason":"Feiertag"}}')" ": ok"
has "validate: an unknown state" "$(v '{"freeze":{"holidays":"DE-XX"}}')" "freeze.holidays: DE, DE-<Land>"
has "validate: not with from" "$(v '{"freeze":{"holidays":"DE","from":"2026-01-01"}}')" "freeze.from: unknown key"
# A past holiday counts for freeze-breaches, and the release train skips one.
printf '%s' '{"freeze":{"holidays":"DE"},"releaseTrain":{"days":["thu","fri","mon"],"at":"10:00","projects":["web"]}}' > "$tmp/deploy-center.json"
printf '%s\n' '{"at":"2026-10-03T12:00:00Z","platform":"vercel","name":"web","result":"live"}' '{"at":"2026-10-05T12:00:00Z","platform":"vercel","name":"web","result":"live"}' > "$DEPLOYS_JOURNAL"
export DEPLOYS_FREEZE_BREACHES_NOW=1794000000   # 2026-11-06
expect "freeze-breaches: the holiday is a breach, the Monday after is not" \
  "$(cli freeze-breaches --file "$tmp/deploy-center.json" --json --exit-zero | jq -c '[.breaches[].at]')" '["2026-10-03T12:00:00Z"]'
export DEPLOYS_RELEASE_TRAIN_NOW=1797984000   # Wednesday 2026-12-23
has "release train: skips a holiday" "$(cli release-train --file "$tmp/deploy-center.json" --next 2)" "freeze: Christmas Day"
[ "$fails" = 0 ]
