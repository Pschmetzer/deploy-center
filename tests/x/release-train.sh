#!/bin/bash
# deploys release-train (lib/x-release-train.sh): every case of ios/Tests/fixtures/release-train/cases.json (the table the
# iPhone's ReleaseTrain.swift is checked with too: zones, summer time, freezes in other zones, both ends included), the
# text, the checks of releaseTrain in deploys team check, and that it never starts anything.
. "$(dirname "$0")/lib.sh"
cases=ios/Tests/fixtures/release-train/cases.json
expect "fixture: 17 cases" "$(jq length "$cases")" "17"
while IFS= read -r c; do
  name="$(jq -r .case <<<"$c")"
  jq -c .file <<<"$c" > "$tmp/deploy-center.json"
  have="$(DEPLOYS_RELEASE_TRAIN_NOW="$(jq -r .now <<<"$c")" cli release-train --file "$tmp/deploy-center.json" --next "$(jq -r .count <<<"$c")" --json \
    | jq -c '{projects, want: [.departures[] | {date, epoch, skipped}]}')"
  expect "release train: $name" "$have" "$(jq -c '{projects, want}' <<<"$c")"
done < <(jq -c '.[]' "$cases")

cat > "$tmp/deploy-center.json" <<'EOF'
{"version": 1, "projects": {"shop-web": {}, "shop-api": {}},
 "releaseTrain": {"days": ["wed"], "at": "14:00", "tz": "Europe/Berlin"},
 "freeze": {"from": "2026-12-29", "to": "2027-01-01", "reason": "Year end", "tz": "Europe/Berlin"}}
EOF
export DEPLOYS_RELEASE_TRAIN_NOW=1797847200   # Monday 2026-12-21 10:00 UTC
t="$(cli release-train --file "$tmp/deploy-center.json")"
has "text: the heading" "$t" "Release train: wed at 14:00 Europe/Berlin"
has "text: the projects" "$t" "Projects (2): shop-api, shop-web"
has "text: the next one" "$t" "wed 2026-12-23 14:00  in 2 days"
has "text: a skipped one" "$t" "wed 2026-12-30 14:00  skipped (freeze: Year end)"
has "text: only shows" "$t" "It only shows"
expect "--next 1" "$(cli release-train --file "$tmp/deploy-center.json" --next 1 --json | jq '.departures | length')" "1"
[ ! -s "$DEPLOYS_JOURNAL" ] && ok "the journal stays empty" || fail "the journal stays empty" "written"
(cd "$tmp" && bash "$OLDPWD/deploys" release-train --json >/dev/null) && ok "the file of the current folder" || fail "the file of the current folder" "not read"

expect "--next 0 is refused" "$(cli release-train --file "$tmp/deploy-center.json" --next 0 >/dev/null 2>&1; echo $?)" "2"
expect "a missing file is refused" "$(cli release-train --file "$tmp/nope.json" >/dev/null 2>&1; echo $?)" "2"
echo '{"version": 1}' > "$tmp/plain.json"
has "no releaseTrain" "$(cli release-train --file "$tmp/plain.json" 2>&1)" 'has no "releaseTrain"'
echo '{"releaseTrain": {"days": ["friday"], "at": "25:00", "colour": "red", "projects": "shop"}}' > "$tmp/bad.json"
bad="$(cli team validate "$tmp/bad.json" 2>&1)"
has "team validate: a wrong day" "$bad" "releaseTrain.days: friday is not mon"
has "team validate: a wrong time" "$bad" "releaseTrain.at: must be HH:MM"
has "team validate: an unknown key" "$bad" "releaseTrain.colour: unknown key"
has "team validate: projects is a list" "$bad" "releaseTrain.projects: must be a list"
has "release-train refuses the same file" "$(cli release-train --file "$tmp/bad.json" 2>&1)" "has problems"
echo '{"releaseTrain": {"days": ["wed"]}}' > "$tmp/noat.json"
has "team validate: at is needed" "$(cli team validate "$tmp/noat.json" 2>&1)" "releaseTrain.at: must be HH:MM"
echo '{"releaseTrain": {"days": ["wed"], "at": "14:00", "tz": "Mars/Olympus"}}' > "$tmp/zone.json"
has "an unknown zone is refused" "$(cli release-train --file "$tmp/zone.json" 2>&1)" "unknown time zone"
python3 -I scripts/check-schema.py "$tmp/deploy-center.json" >/dev/null && ok "the schema takes releaseTrain" || fail "the schema takes releaseTrain" "refused"
python3 -I scripts/check-schema.py "$tmp/bad.json" >/dev/null 2>&1 && fail "the schema refuses a wrong releaseTrain" "took it" || ok "the schema refuses a wrong releaseTrain"
exit "$fails"
