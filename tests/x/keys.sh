#!/bin/bash
# deploys keys (lib/x-keys.sh): the inventory (environment, keychain, login, missing; age), the review (due, old keys,
# changed since), confirm (needs --yes, writes access-review.json and a journal note). The keychain is a fake.
. "$(dirname "$0")/lib.sh"
export DEPLOYS_NO_GITHUB=1
printf '{"enabled":["vercel","render","netlify"]}' > "$DEPLOYS_CONFIG/providers.json"
# shellcheck source=../../deploys
DEPLOYS_LIB=1 . ./deploys >/dev/null 2>&1
set +e   # deploys turns on -e; the checks below look at exit codes themselves
json=0
unset VERCEL_TOKEN RENDER_API_KEY NETLIFY_AUTH_TOKEN
KC_HAS="render"; KC_AGE=120
keys_keychain_has() { case " $KC_HAS " in *" $1 "*) return 0 ;; esac; return 1; }
keys_keychain_age() { echo "$KC_AGE"; }

inv="$(keys_inventory)"
expect "inventory: one entry per platform that is on" "$(jq length <<<"$inv")" "3"
expect "inventory: Vercel without a key here: login" "$(jq -r '.[] | select(.platform == "vercel") | .source' <<<"$inv")" "login"
expect "inventory: a keychain key and its age" "$(jq -c '.[] | select(.platform == "render") | [.source, .ageDays]' <<<"$inv")" '["keychain",120]'
expect "inventory: a keychain platform without its key" "$(jq -r '.[] | select(.platform == "netlify") | .source' <<<"$inv")" "missing"
expect "inventory: never a value" "$(grep -c 'value\|secret' <<<"$inv")" "0"
VERCEL_TOKEN="made-up-not-a-key" ; export VERCEL_TOKEN
expect "inventory: a key from the environment" "$(keys_inventory | jq -r '.[] | select(.platform == "vercel") | .source')" "environment"
expect "inventory: the value is not in it" "$(keys_inventory | grep -c 'made-up-not-a-key')" "0"
has "age: text" "$(x_keys_main age)" "Render          keychain, 120 days old"
expect "age --json" "$(json=1; x_keys_main age | jq length)" "3"

r="$(json=1; x_keys_main review)"; rc=$?
expect "review: never confirmed is due" "$(jq -c '[.due, .lastConfirmed, .old]' <<<"$r")" '[true,null,["render"]]'
expect "review: due means exit 1" "$rc" "1"
x_keys_main review --exit-zero >/dev/null; expect "review --exit-zero" "$?" "0"
has "review: text" "$(x_keys_main review)" "Never confirmed."
has "review: an old key" "$(x_keys_main review)" "(older than 90 days: rotate it)"

( x_keys_main confirm ) >/dev/null 2>&1; expect "confirm without --yes: usage error" "$?" "2"
expect "confirm without --yes: nothing written" "$([ -e "$DEPLOYS_CONFIG/access-review.json" ] && echo yes || echo no)" "no"
out="$(DEPLOYS_BY=dev-one x_keys_main confirm --yes --note "quarterly review Q4")"
has "confirm: says who" "$out" "Confirmed by dev-one: 3 key(s)"
expect "confirm: the record" "$(jq -c '.confirmed[0] | [.by, .note, (.keys | length)]' "$DEPLOYS_CONFIG/access-review.json")" '["dev-one","quarterly review Q4",3]'
expect "confirm: the file is private" "$(ls -l "$DEPLOYS_CONFIG/access-review.json" | cut -c1-10)" "-rw-------"
has "confirm: a note in the journal" "$(tail -n 1 "$DEPLOYS_JOURNAL")" "Access review confirmed: Netlify (missing), Render (keychain), Vercel (environment) — quarterly review Q4"
KC_AGE=10
r="$(json=1; x_keys_main review)"; rc=$?
expect "review after confirm: not due" "$(jq -c '[.due, .daysSince, .dueIn, .changed]' <<<"$r")" '[false,0,90,false]'
expect "review after confirm: exit 0" "$rc" "0"
has "review: the next one" "$(x_keys_main review)" "the next review in 90 days"
printf '{"enabled":["vercel","render"]}' > "$DEPLOYS_CONFIG/providers.json"
expect "review: a platform taken off since" "$(json=1; x_keys_main review | jq -c '[.changed, .removed]')" '[true,["netlify"]]'
# An old confirmation: due again.
jq '.confirmed[0].at = "2026-01-01T00:00:00Z"' "$DEPLOYS_CONFIG/access-review.json" > "$tmp/ar.json" && mv "$tmp/ar.json" "$DEPLOYS_CONFIG/access-review.json"
expect "review: an old confirmation is due" "$(json=1; x_keys_main review --every 30 | jq '.due')" "true"
( x_keys_main review --every 0 ) >/dev/null 2>&1; expect "review: bad --every" "$?" "2"
( x_keys_main confirm --yes --note "$(printf 'x%.0s' $(seq 1 301))" ) >/dev/null 2>&1; expect "confirm: a note too long" "$?" "2"
expect "keeps the last 50 confirmations" "$(for i in $(seq 1 52); do x_keys_main confirm --yes >/dev/null; done; jq '.confirmed | length' "$DEPLOYS_CONFIG/access-review.json")" "50"
has "listed in more" "$(cli more)" "keys"
exit "$fails"
