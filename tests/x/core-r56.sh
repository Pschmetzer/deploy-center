#!/bin/bash
# Round 56 (docs/IDEEN-56.md): wrong calls exit 2, deploy-json is journaled, journal report by local month.
# A stand-in provider in a copy of the tool; no network, no real account.
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
set +e
inst="$tmp/inst"; mkdir -p "$inst"; cp -R deploys lib providers VERSION "$inst/"
unset DEPLOYS_CALLER DEPLOYS_NO_JOURNAL
cat > "$inst/providers/fake.sh" <<'P'
fake_meta() { printf '{"id":"fake","label":"FakeHost","noun":"service","defaultOn":false,"keyEnv":["X_KEY"],"keychain":"deploy-center-x","caps":{"off":false,"sha":true,"cancel":true,"rollback":true,"logs":false,"preview":true}}\n'; }
fake_ready() { return 0; }
fake_json() { printf '[{"name":"shop","id":"srv-1","deployable":true}]\n'; }
fake_has() { case "$1" in shop|srv-1) echo srv-1;; *) return 1;; esac; }
fake_deploy_json() { printf '{"id":"d7","state":"building"}\n'; }
P
printf '{"enabled":["fake"]}' > "$DEPLOYS_CONFIG/providers.json"
c() { env -u DEPLOYS_LIB bash "$inst/deploys" "$@"; }

: > "$DEPLOYS_JOURNAL"
out="$(c fake deploy-json shop 2>/dev/null)"
expect "deploy-json: the answer is still the JSON" "$(jq -r .id <<<"$out")" "d7"
expect "deploy-json: journaled with the name and the id" "$(jq -c '[.name, .result, .detail]' "$DEPLOYS_JOURNAL")" '["shop","other","Started from the terminal (d7)"]'
: > "$DEPLOYS_JOURNAL"; c fake deploy-json shop --preview >/dev/null 2>&1
expect "deploy-json --preview: no journal line" "$(wc -l < "$DEPLOYS_JOURNAL" | tr -d ' ')" "0"
: > "$DEPLOYS_JOURNAL"; DEPLOYS_CALLER=app c fake deploy-json shop >/dev/null 2>&1
expect "deploy-json from the app: the app journals it itself" "$(wc -l < "$DEPLOYS_JOURNAL" | tr -d ' ')" "0"

# Wrong calls: exit 2 (docs/CLI.md, Exit codes).
expect "journal report --month: a wrong month is a wrong call" "$(c journal report --month 12 >/dev/null 2>&1; echo $?)" 2
expect "journal export: an unknown option" "$(c journal export --bogus >/dev/null 2>&1; echo $?)" 2
expect "watch: an unknown option" "$(c watch shop --bogus >/dev/null 2>&1; echo $?)" 2

# journal report: the month is the local one.
printf '{"at":"2026-11-30T23:30:00.5Z","result":"other","name":"a","platform":"p"}\n' > "$DEPLOYS_JOURNAL"
expect "journal report: 23:30 UTC on Nov 30 is December in Berlin" "$(TZ=Europe/Berlin c journal report --month 2026-12 | sed -n 3p)" "1 entry."
expect "journal report: and November in UTC" "$(TZ=UTC c journal report --month 2026-12 | sed -n 3p)" "Nothing in this month."

[ "$fails" -eq 0 ] && echo "All round 56 core tests passed." || { echo "$fails failed"; exit 1; }
