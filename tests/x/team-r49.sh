#!/bin/bash
# Round 49: calendar, owners, agenda, pairs, checklist, overdue. Made-up projects and windows only.
. "$(dirname "$0")/lib.sh"
set +e
cal() { DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; calendar_from "$@"' _ "$@"; }
# Sunday 17:00 in Los Angeles is Monday 01:00 UTC: tonight's freeze is an hour away.
now=1797210000   # 2026-12-14T01:00:00Z
off="$(DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; calendar_offsets "$1" 4 America/Los_Angeles' _ "$((now - 86400))")"
first="$(cal "$now" 7 America/Los_Angeles "[]" "$off" <<<'{"deny":[{"days":["sun"],"from":"18:00","to":"20:00"}]}' | tr -d '\r' | grep -m1 '^DTSTART')"
expect "calendar: tonight in the window's zone, west of UTC" "$first" "DTSTART:20261214T020000Z"
expect "calendar: day names in any case, as the window reads them (the Sunday just ended, next weekend)" "$(cal "$now" 7 "" <<<'{"deny":[{"days":["Sat","Sun"]}]}' | tr -d '\r' | grep -c '^BEGIN:VEVENT')" "3"
expect "calendar: an empty day list is no day" "$(cal "$now" 7 "" <<<'{"deny":[{"days":[]}]}' | tr -d '\r' | grep -c '^BEGIN:VEVENT')" "0"
cli owners set "Vercel:api" team-api >/dev/null
cli owners set "vercel:shop-*" "web rota" >/dev/null
expect "owners: the platform is stored as the lookup reads it" "$(jq -c '.owners | keys' "$DEPLOYS_CONFIG/owners.json")" '["vercel:api","vercel:shop-*"]'
# (the JSON and the expected value in variables: bash 3.2 brace-expands {a,b} written inside "$( )")
export ROWS='[{"platform":"Vercel","name":"shop-web"},{"platform":"Vercel","name":"api"},{"platform":"render","name":"shop-web"}]'
want='["web rota","team-api",null]'
expect "owners: a platform:prefix* entry matches" "$(DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; jq -nr --argjson o "$(jq -c .owners "$DEPLOYS_CONFIG/owners.json")" --argjson rows "$ROWS" "$OWNERS_JQ"'"'"'$rows | map(owner($o)) | @json'"'"'' 2>&1)" "$want"
echo '{"x":"y"}' > "$DEPLOYS_CONFIG/deploy-at.json"
cli agenda >/dev/null 2>&1; expect "agenda: a damaged deploy-at.json is no plan, not a silent exit" "$?" "0"
rm -f "$DEPLOYS_CONFIG/deploy-at.json"
cli pairs --within 00m >/dev/null 2>&1; expect "pairs --within 00m" "$?" "2"
cli pairs --within 1440m >/dev/null 2>&1; expect "pairs --within 1440m (24h)" "$?" "0"
cli overdue --factor 99999 >/dev/null 2>&1; expect "overdue: too large is a usage error" "$?" "2"
exit "$fails"
