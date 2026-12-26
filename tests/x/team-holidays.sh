#!/bin/bash
# freeze {"holidays": "DE-BY"} in deploy-center.json (lib/teamholidays.sh): every public holiday there closes, in every
# command that reads a freeze. No network: the shared file is a cached copy. Made-up names only.
. "$(dirname "$0")/lib.sh"
export DEPLOYS_NO_GITHUB=1 DEPLOYS_NOW="thu 10:00 2027-05-27"   # Corpus Christi, a holiday in Bavaria, not all over Germany
mkdir -p "$DEPLOYS_CONFIG/team-cache"; chmod 700 "$DEPLOYS_CONFIG/team-cache"
echo 'acme/shop' > "$DEPLOYS_CONFIG/team-repos"
file() { jq -nc --argjson c "$1" '{repo:"acme/shop", path:"deploy-center.json", fetchedAt:4000000000, config:$c}' > "$DEPLOYS_CONFIG/team-cache/acme_shop.json"; rm -f "$DEPLOYS_CONFIG"/team-cache/eff.*; }
denied() { DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; team_window_denied web'; }
web='"projects":{"web":{}}'

file "{\"freeze\":{\"holidays\":\"DE-BY\"},$web}"
has "DE-BY: Corpus Christi closes, named" "$(denied)" 'freeze "Corpus Christi" (until 2027-05-27'
expect "DE-BY: an ordinary day is open" "$(DEPLOYS_NOW='fri 10:00 2027-05-28' denied)" ""
has "DE-BY: next year's holidays are there" "$(DEPLOYS_NOW='sat 10:00 2028-01-01' denied)" "New Year"
file "{\"freeze\":[{\"holidays\":\"de\"}],$web}"
expect "DE: a regional day is open" "$(denied)" ""
file "{\"projects\":{\"web\":{\"freeze\":{\"holidays\":\"DE-BY\",\"reason\":\"office closed\",\"tz\":\"Europe/Berlin\"}}}}"
has "a project's entry, with its reason and zone" "$(denied)" 'freeze "office closed" (until 2027-05-27 Europe/Berlin'
for bad in '{"holidays":"DE-XX"}' '{"holidays":"DE-BY","from":"2030-01-01","to":"2030-01-02"}' '{"holidays":true}' '{"holidays":"DE\\n"}' '{"holidays":"DE","reason":123}'; do
  file "{\"freeze\":$bad,$web}"
  has "cannot be read: closed, not open ($bad)" "$(DEPLOYS_NOW='fri 10:00 2027-05-28' denied)" "cannot be read"
done

printf '{"freeze":{"holidays":"DE-BY"}}' > "$tmp/ok.json"
expect "team validate: a good entry" "$(cli team validate "$tmp/ok.json")" "$tmp/ok.json: ok"
printf '{"freeze":{"holidays":"XY","to":"2030-01-01"}}' > "$tmp/bad.json"
out="$(cli team validate "$tmp/bad.json")"
has "team validate: the region" "$out" "freeze.holidays: DE, DE-<Land>"
has "team validate: from and to do not go with it" "$out" "freeze.to: unknown key"

printf '{"releaseTrain":{"days":["thu"],"at":"10:00","tz":"UTC"},"freeze":{"holidays":"DE-BY"}}' > "$tmp/train.json"
expect "release-train skips Corpus Christi" "$(DEPLOYS_RELEASE_TRAIN_NOW=1810857600 cli release-train --file "$tmp/train.json" --next 2 --json | jq -r '.departures[0] | "\(.date) \(.skipped)"')" "2027-05-27 freeze: Corpus Christi"
printf '{"at":"2027-01-01T12:00:00Z","platform":"vercel","name":"web","result":"live"}\n' > "$DEPLOYS_JOURNAL"
printf '{"freeze":{"holidays":"DE"},%s}' "$web" > "$tmp/fb.json"
has "freeze-breaches sees a deploy on New Year's Day" "$(DEPLOYS_FREEZE_BREACHES_NOW=1810857600 cli freeze-breaches --file "$tmp/fb.json" --days 400 --exit-zero --json | jq -r '.breaches[].freeze')" "New Year"
printf '{"at":"2024-07-04T12:00:00Z","platform":"vercel","name":"web","result":"live"}\n' > "$DEPLOYS_JOURNAL"
printf '{"freeze":{"holidays":"US"},%s}' "$web" > "$tmp/fb.json"
has "freeze-breaches expands every year of --days" "$(DEPLOYS_FREEZE_BREACHES_NOW=1810857600 cli freeze-breaches --file "$tmp/fb.json" --days 1100 --exit-zero --json | jq -r '.breaches[].freeze')" "Independence"

file "{$web}"
printf '{"freeze":{"holidays":"DE-BY"}}' > "$DEPLOYS_CONFIG/overrides.json"; rm -f "$DEPLOYS_CONFIG"/team-cache/eff.*
has "overrides.json: a holiday entry closes its days" "$(denied)" "Corpus Christi"
expect "overrides.json: …and only those" "$(DEPLOYS_NOW='fri 10:00 2027-05-28' denied)" ""
rm "$DEPLOYS_CONFIG/overrides.json"
printf '{"freeze":{"holidays":"DE","tz":[]}}' > "$tmp/tz.json"
has "team validate: tz is text" "$(cli team validate "$tmp/tz.json")" "freeze.tz"
printf '{"freeze":{"holidays":"DE\\n","reason":123}}' > "$tmp/nl.json"
out="$(cli team validate "$tmp/nl.json")"
has "team validate: no newline after the region" "$out" "freeze.holidays: DE, DE-<Land>"
has "team validate: the reason is text" "$out" "freeze.reason: a text"
file "{\"freeze\":{\"holidays\":\"DE\"},$web}"
has "calendar --month: holidays of a later year" "$(cli calendar --month 2031-12 --json | jq -r '.days[24].freeze[].reason')" "Christmas"
file '{"projects":{"web":{"window":{"days":["mon"]}}},"exceptions":[{"project":"web","rule":"window","until":"2027-05-10","reason":"launch"}]}'
expect "calendar --month: a window exception opens its days, then ends" \
  "$(cli calendar --month 2027-05 --json | jq -c '[.days[] | select(.date == "2027-05-07" or .date == "2027-05-11") | .noWindow]')" '[[],["web"]]'
exit "$fails"
