#!/bin/bash
# deploys lint checks the fields of limits, oncall, snoozed, deploy-at and owners (lib/x-lint.sh, IDEEN-23-cli-b #6).
. "$(dirname "$0")/lib.sh"
C="${DEPLOYS_CONFIG:?}"; find "${C:?}" -maxdepth 1 -name '*.json' -type f -delete
probs() { cli --json lint 2>/dev/null | jq -r --arg f "$1" '.files[] | select(.file == $f) | .problems[]'; }
# what the commands write is fine
cli limit shop 3/h >/dev/null 2>&1
cli oncall set Alex --from 2026-12-01 >/dev/null 2>&1; cli oncall swap 2026-12-24 Sam >/dev/null 2>&1
cli snooze shop 2d >/dev/null 2>&1
cli owners set shop team-web >/dev/null 2>&1
echo '[{"platform":"Vercel","name":"shop","headSha":null,"at":1800000000,"sha":null,"grace":600,"agreedAt":1799990000}]' > "$C/deploy-at.json"
out="$(cli lint 2>&1)"; rc=$?
expect "the files the commands write pass" "$rc" "0"
for f in limits oncall snoozed owners deploy-at; do has "$f.json checked" "$out" "ok       $f.json"; done
# broken fields
echo '{"shop":{"max":0,"per":"w"},"api":"3/h"}' > "$C/limits.json"
p="$(probs limits.json)"
has "limits: max" "$p" '"shop": "max" must be a whole number of 1 or more'
has "limits: per" "$p" '"shop": "per" must be "h" or "d"'
has "limits: not an object" "$p" '"api" must be an object with max and per'
echo '{"oncall":[{"from":"2026-13-01","name":"Alex"},{"from":"2026-12-02"}],"swaps":{"24.12.":"Sam","2026-12-25":""}}' > "$C/oncall.json"
p="$(probs oncall.json)"
has "oncall: a bad date" "$p" 'entry 1: "from" must be YYYY-MM-DD'
has "oncall: no name" "$p" 'entry 2: "name" must be a text'
has "oncall: a bad swap key" "$p" 'swap "24.12.": the key must be YYYY-MM-DD'
has "oncall: an empty swap name" "$p" 'swap 2026-12-25: the name must be a text'
echo '{"shop":"tomorrow"}' > "$C/snoozed.json"
has "snoozed: not a number" "$(probs snoozed.json)" '"shop": the end must be a number (epoch seconds)'
echo '[{"name":"shop","platform":"Vercel","at":"18:00"},"x"]' > "$C/deploy-at.json"
p="$(probs deploy-at.json)"
has "deploy-at: at" "$p" 'entry 1: "at" must be a number (epoch seconds)'
has "deploy-at: not an object" "$p" 'entry 2 must be an object'
echo '{"owners":{"shop":""}}' > "$C/owners.json"
has "owners: empty" "$(probs owners.json)" '"shop": the owner must be a text'
echo '{"shop":"team"}' > "$C/owners.json"
has "owners: no owners object" "$(probs owners.json)" 'must be an object with an "owners" object'
cli lint >/dev/null 2>&1; expect "problems: exit 1" "$?" "1"
exit "$fails"
