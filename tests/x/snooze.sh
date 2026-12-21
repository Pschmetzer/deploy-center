#!/bin/bash
# deploys snooze (lib/x-snooze.sh): a project leaves `changed` for a while and comes back by itself.
. "$(dirname "$0")/lib.sh"
inst="$tmp/inst"; mkdir -p "$inst"; cp -R deploys lib providers VERSION "$inst/"
cat > "$inst/providers/fake.sh" <<'P'
fake_meta() { printf '{"id":"fake","label":"Fake","noun":"project","defaultOn":false,"keyEnv":["FAKE_KEY"],"keychain":"deploy-center-fake","caps":{"off":false,"sha":false,"cancel":false,"rollback":false,"logs":false,"preview":false}}\n'; }
fake_ready() { return 0; }
fake_json() { printf '%s\n' '[{"name":"blog","id":"b1","deployable":true,"changed":true,"repo":"acme/blog","ref":"main","lastSha":"a1","headSha":"b2","headAt":1700000000},{"name":"shop","id":"s1","deployable":true,"changed":true,"repo":"acme/shop","ref":"main","lastSha":"c3","headSha":"d4","headAt":1700000000}]'; }
fake_has() { case "$1" in blog) echo b1;; shop) echo s1;; *) return 1;; esac; }
P
printf '{"enabled":["fake"]}' > "$DEPLOYS_CONFIG/providers.json"
printf 'blog\nshop\n' > "$DEPLOYS_CONFIG/names"
c() { bash "$inst/deploys" "$@" 2>&1; }
names() { bash "$inst/deploys" changed --json 2>/dev/null | jq -c '[.[].name] | sort'; }
export DEPLOYS_NOW=1800000000 DEPLOYS_NO_GITHUB=1
expect "both are changed" "$(names)" '["blog","shop"]'
has "nothing snoozed yet" "$(c snooze)" "Nothing is snoozed."
has "snooze for two days" "$(c snooze blog 2d)" "blog is left out of changed"
expect "the time is stored" "$(jq -c . "$DEPLOYS_CONFIG/snoozed.json")" '{"blog":1800172800}'
expect "changed leaves it out" "$(names)" '["shop"]'
has "list names it" "$(c snooze --list)" "blog"
expect "list --json" "$(c snooze --list --json | jq -c '.[0] | [.name, .left]')" '["blog",172800]'
export DEPLOYS_NOW=1800172801
expect "after the time it is back" "$(names)" '["blog","shop"]'
has "and the list is empty" "$(c snooze)" "Nothing is snoozed."
c snooze shop 6h >/dev/null
expect "the old entry is dropped at the next write" "$(jq -c 'keys' "$DEPLOYS_CONFIG/snoozed.json")" '["shop"]'
has "undo" "$(c snooze shop --undo)" "shop is counted again"
has "undo of a name not snoozed says so" "$(c snooze shop --undo)" "shop was not snoozed."
expect "undo empties it" "$(names)" '["blog","shop"]'
c snooze blog soon >/dev/null; expect "no duration: exit 2" "$?" "2"
c snooze blog 31d >/dev/null; expect "over 30 days: exit 2" "$?" "2"
c snooze blog >/dev/null; expect "a name without a time: exit 2" "$?" "2"
c snooze typo 2d >/dev/null; expect "a name never seen: exit 1" "$?" "1"
echo 'not json' > "$DEPLOYS_CONFIG/snoozed.json"
expect "a damaged file snoozes nothing" "$(names)" '["blog","shop"]'
c snooze blog 1h >/dev/null; expect "and is rewritten by the next snooze" "$(jq -c 'keys' "$DEPLOYS_CONFIG/snoozed.json")" '["blog"]'
has "listed in more" "$(c more)" "snooze"
exit "$fails"
