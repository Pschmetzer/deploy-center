#!/bin/bash
# deploys compare (lib/x-compare.sh): two projects side by side, from a stand-in provider in a copy of the install.
. "$(dirname "$0")/lib.sh"
inst="$tmp/inst"; mkdir -p "$inst"; cp -R deploys lib providers VERSION "$inst/"
cat > "$inst/providers/fake.sh" <<'P'
fake_meta() { printf '{"id":"fake","label":"Fake","noun":"project","defaultOn":false,"keyEnv":["FAKE_KEY"],"keychain":"deploy-center-fake","caps":{"off":false,"sha":false,"cancel":false,"rollback":false,"logs":false,"preview":false}}\n'; }
fake_ready() { return 0; }
fake_json() { printf '%s\n' '[{"name":"shop-staging","id":"s1","auto":true,"repo":"acme/shop","ref":"develop","lastSha":"aaaaaaa1111","lastState":"ready","lastAt":1700000000,"headSha":"bbbbbbb2222"},{"name":"shop-prod","id":"s2","auto":false,"repo":"acme/shop","ref":"main","lastSha":"ccccccc3333","lastState":"failed","lastAt":1700000000,"headSha":"bbbbbbb2222"}]'; }
fake_has() { case "$1" in shop-staging) echo s1;; shop-prod) echo s2;; *) return 1;; esac; }
P
printf '{"enabled":["fake"]}' > "$DEPLOYS_CONFIG/providers.json"
c() { bash "$inst/deploys" "$@" 2>&1; }
out="$(c compare shop-staging shop-prod --json)"
expect "json: the two names" "$(jq -c '[.a, .b, .same]' <<<"$out")" '["shop-staging","shop-prod",false]'
expect "json: differing fields" "$(jq -c '[.rows[] | select(.differs) | .field]' <<<"$out")" '["branch","auto-deploy","live commit","state"]'
expect "json: a commit is cut to 7" "$(jq -r '.rows[] | select(.field == "live commit") | .a' <<<"$out")" "aaaaaaa"
txt="$(c compare shop-staging shop-prod)"
has "text: a differing row is marked" "$txt" "branch *"
has "text: the footer" "$txt" "* differs"
expect "text: an equal row is not marked" "$(grep -c 'repo \*' <<<"$txt")" "0"
same="$(c compare shop-prod shop:nosuch 2>&1 | head -n 1)"; has "an unknown project is named" "$same" "nosuch"
c compare shop-prod shop-prod >/dev/null; expect "the same project twice: exit 1" "$?" "1"
c compare shop-prod >/dev/null; expect "one name: usage, exit 2" "$?" "2"
c compare --bad a b >/dev/null; expect "unknown option: exit 2" "$?" "2"
# the rows are built without a provider, with a fixed clock
r="$(. "$inst/lib/x-compare.sh"; compare_rows '{"platform":"p","lastAt":0}' '{"platform":"p","lastAt":259200}' 259200 | jq -c '[.[] | select(.field=="last deploy") | .a, .b]')"
expect "age: days and under an hour" "$r" '["3 days","under 1 h"]'
exit "$fails"
